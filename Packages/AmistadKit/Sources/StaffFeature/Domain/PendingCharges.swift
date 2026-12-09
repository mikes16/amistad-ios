import AmistadCore
import Foundation

/// Un cobro en puerta que salió y todavía no tiene respuesta del servidor: una venta o un pago, con su
/// `Idempotency-Key` y exactamente lo que se mandó.
public struct PendingCharge: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Vender en puerta (`staffBoxOfficeSale`).
        case sale(BoxOfficeRequest, expectedTotalCents: Int, payment: DoorPaymentInput)
        /// Cobrar lo que le falta a un registro (`staffRecordPayment`). `names`: a nombre de quién, para decirlo (no se
        /// manda).
        case payment(PaymentRequest, names: [String])
    }

    /// La cuenta que lo mandó (`SessionAccount.accountKey`): solo ella lo ve y lo vuelve a mandar. La llave vale para
    /// esa cuenta: mandada con otra, sería otro cobro.
    public let owner: String
    public let eventId: String
    public let key: UUID
    public let content: Content
    /// La primera vez que salió: el plazo para volver a mandarlo se cuenta desde ahí.
    public let sentAt: Date
    /// La última vez que salió («Revisar»).
    public var lastSentAt: Date
    /// La hora más tarde que se vio con este cobro guardado (al mandarlo, al leerlo, al irse la app al fondo). El plazo
    /// se mide hasta `max(ahora, seenAt)`: reabrir la app con el reloj atrasado no lo rejuvenece.
    public var seenAt: Date
    /// Cuántas veces salió, contando la que va en camino.
    public var attempts: Int
    /// El servidor dijo que la llave ya se usó con otro contenido: reenviarlo no lo confirma.
    public var keyConflict: Bool

    public init(
        owner: String,
        eventId: String,
        key: UUID,
        content: Content,
        sentAt: Date,
        lastSentAt: Date? = nil,
        seenAt: Date? = nil,
        attempts: Int = 0,
        keyConflict: Bool = false
    ) {
        self.owner = owner
        self.eventId = eventId
        self.key = key
        self.content = content
        self.sentAt = sentAt.wholeMilliseconds
        self.lastSentAt = max(lastSentAt ?? sentAt, sentAt).wholeMilliseconds
        self.seenAt = max(seenAt ?? sentAt, sentAt).wholeMilliseconds
        self.attempts = attempts
        self.keyConflict = keyConflict
    }

    /// Cuánto se cobraba.
    public var amountCents: Int {
        switch content {
        case .sale(_, let total, _): total
        case .payment(let request, _): request.amountCents
        }
    }

    /// Cómo se pagaba.
    public var payment: DoorPaymentInput {
        switch content {
        case .sale(_, _, let payment): payment
        case .payment(let request, _): request.payment
        }
    }

    /// A quiénes.
    public var names: [String] {
        switch content {
        case .sale(let request, _, _): request.people.map(\.name)
        case .payment(_, let names): names
        }
    }

    public var isSale: Bool {
        if case .sale = content { true } else { false }
    }
}

/// Lo guardado de una cuenta en un evento.
public enum SavedCharge: Equatable, Sendable {
    case none
    case charge(PendingCharge)
    /// Hay un archivo que esta versión no entiende: puede ser un cobro sin confirmar.
    case unreadable
    /// Hay un archivo y no se pudo leer ahora (antes del primer desbloqueo, un error del disco): no se sabe qué tiene.
    /// Se vuelve a intentar.
    case unavailable
}

/// Dónde se anota que cambió lo que hay sin confirmar (se guardó, se mandó, se resolvió), como `ScanChanges`. La
/// implementación que la presentación observa es `ChargeLog`: así otra pantalla del mismo evento se pone al día.
@MainActor
public protocol ChargeChanges: AnyObject {
    var version: Int { get }
    func record()
}

/// Donde se guardan los cobros sin confirmar: uno por cuenta y evento. No decide nada: qué se guarda, a quién se
/// entrega y cuándo se borra lo decide `PendingCharges`.
public protocol PendingChargeStore: Sendable {
    func load(owner: String, eventId: String) async -> SavedCharge
    /// Los eventos con algo guardado de esa cuenta.
    func eventIds(owner: String) async -> [String]
    /// Las cuentas con algo guardado en este teléfono.
    func owners() async -> [String]
    /// `false` si no se pudo escribir (sin espacio): se queda lo anterior.
    func save(_ charge: PendingCharge) async -> Bool
    func remove(owner: String, eventId: String) async -> Bool
}

/// Los cobros en puerta (ventas y pagos) que salieron y no tienen respuesta, guardados en el teléfono por cuenta y
/// evento. Es lo que impide el doble cobro aunque se salga de la pantalla, se abra otra pestaña o se reinicie la app.
///
/// **Primero en el teléfono.** Un cobro nuevo se escribe (su llave, exactamente lo que se manda y cuándo) **antes** de
/// mandarlo: si no se pudo escribir, no sale. Con respuesta del servidor (vendido, cobrado, un rechazo, un error que
/// dice que no cobró) se borra. Sin respuesta (sin red, tiempo agotado, una falla suya) se queda.
///
/// **Uno a la vez por evento.** Mientras haya uno sin confirmar en un evento, ahí no se empieza otra venta ni otro
/// cobro (`blocked`), venga de donde venga (la taquilla, un registro, el escáner, después de reiniciar). «Revisar» lo
/// manda otra vez con la misma llave y lo mismo que se mandó: el servidor contesta lo que pasó la primera vez (o, si no
/// le llegó, lo hace ahora: el dinero ya se recibió). Si dos pantallas lo revisan a la vez, sale una sola vez y las dos
/// reciben la misma respuesta.
///
/// **6 horas.** La llave vale 24 h en el servidor desde que salió; pasado ese plazo, mandarla otra vez sería otro
/// cobro, y el teléfono no sabe la hora del servidor. Por eso se deja de reenviar a las 6 h (`window`, nunca más de la
/// mitad de lo que vive la llave): un cobro sin confirmar se resuelve en el turno, y para que el reloj haga daño
/// tendría que estar mal por más de 18 h. Se mide con la hora que no va hacia atrás (la de la entrada de Servidores) y
/// con la más tarde que se vio con el cobro (`seenAt`, guardada con él): reabrir la app con el reloj atrasado no lo
/// rejuvenece, y un reloj más de 10 min atrás de esa hora no se cree. Igual si el servidor dice que la llave ya se usó
/// con otro contenido. Entonces queda «No se pudo confirmar», con lo necesario para revisarlo en el panel, y solo sale
/// con un descarte explícito (`discard`). Un archivo que esta versión no entiende cuenta igual; uno que no se pudo
/// leer ahora bloquea y se vuelve a intentar leer.
///
/// **Qué dice el servidor.** Lo que se decide antes de correr la operación (`unauthenticated`, `update_required`,
/// `rate_limited`, `maintenance`) no dice nada de un envío anterior con la misma llave: solo resuelve el primero.
///
/// **Dueño.** Cada uno lleva la cuenta que lo mandó: otra cuenta en el mismo teléfono no lo ve ni lo manda (la sesión
/// se revisa otra vez justo antes de mandarlo), y no se borra al salir. La respuesta que llega con otra sesión no se
/// muestra ni toca nada: lo guardado se queda para esa cuenta.
@MainActor
public final class PendingCharges {
    /// Cuánto después de salir se sigue preguntando con la misma llave: 6 h (la llave vale 24 h en el servidor; nunca
    /// más de la mitad).
    public static let window: TimeInterval = 6 * 3600
    /// Un reloj atrás de la hora más tarde que se vio con el cobro por más que esto no se cree.
    static let clockSlack: TimeInterval = 600

    /// Lo que hay sin confirmar en un evento.
    public enum State: Equatable, Sendable {
        /// Se puede revisar con la misma llave.
        case unconfirmed(PendingCharge)
        /// Ya no se puede preguntar al servidor (pasó el plazo, o no reconoce la llave): hay que revisarlo en el
        /// panel. `nil`: un archivo que esta versión no entiende.
        case cannotConfirm(PendingCharge?)
        /// Hay uno guardado que no se pudo leer ahora: no se sabe qué tiene. Se vuelve a intentar (`load`).
        case unavailable
    }

    /// Cómo terminó mandar (o revisar) un cobro.
    public enum Outcome: Sendable {
        case sold(BoxOfficeSale)
        case saleRefused(BoxOfficeRefusal)
        case recorded(PaymentRecorded)
        case paymentRefused(PaymentRefusal)
        /// La API contestó con un error: no cobró nada.
        case rejected(any Error)
        /// Sin respuesta: se queda guardado para «Revisar».
        case unknown
        /// Ya no se puede confirmar reenviándolo.
        case cannotConfirm
        /// No se pudo escribir en el teléfono antes de mandarlo: no salió.
        case notSaved
        /// Ya hay uno sin confirmar en el evento: no salió.
        case blocked
        /// No hay nada que revisar (otra pantalla ya lo resolvió).
        case nothingPending
        /// Lo guardado no se pudo leer: no salió.
        case unavailable
        /// La respuesta llegó con otra sesión, o ya no hay sesión: no se muestra.
        case sessionChanged
    }

    private struct FileKey: Hashable {
        let owner: String
        let eventId: String
    }

    /// Lo leído de cada cuenta y evento (o lo que se escribió después).
    private var saved: [FileKey: SavedCharge] = [:] {
        didSet { changes.record() }
    }
    /// El envío en camino de cada cuenta y evento.
    private var sending: [FileKey: Task<Outcome, Never>] = [:] {
        didSet { changes.record() }
    }
    private let changes: any ChargeChanges
    private let store: any PendingChargeStore
    private let session: any SessionAccount
    private let repository: any BoxOfficeRepository
    private let rosters: OfflineRosters
    private let now: @MainActor () -> Date
    private let makeKey: () -> UUID

    /// - Parameters:
    ///   - changes: dónde se anota cada cambio (la presentación lo observa).
    ///   - now: la hora que no va hacia atrás (la de la entrada de Servidores).
    ///   - makeKey: la llave de cada cobro nuevo; las pruebas la fijan.
    public init(
        store: any PendingChargeStore,
        session: any SessionAccount,
        repository: any BoxOfficeRepository,
        rosters: OfflineRosters,
        changes: any ChargeChanges,
        now: @escaping @MainActor () -> Date = { Date() },
        makeKey: @escaping () -> UUID = { UUID() }
    ) {
        self.changes = changes
        self.store = store
        self.session = session
        self.repository = repository
        self.rosters = rosters
        self.now = now
        self.makeKey = makeKey
    }

    // MARK: - Lo que hay

    /// Cambia con cada cambio a lo que hay sin confirmar.
    public var version: Int { changes.version }

    /// Lo que hay sin confirmar en el evento para la cuenta con sesión, de lo ya leído (`load`). `nil`: nada.
    public func state(eventId: String) -> State? {
        _ = changes.version
        guard let key = fileKey(eventId), let file = saved[key] else { return nil }
        switch file {
        case .none: return nil
        case .unreadable: return .cannotConfirm(nil)
        case .unavailable: return .unavailable
        case .charge(let charge): return canResend(charge) ? .unconfirmed(charge) : .cannotConfirm(charge)
        }
    }

    /// Cuántos eventos tienen algo sin confirmar de la cuenta con sesión (de lo leído con `loadAll`).
    public var count: Int {
        _ = changes.version
        guard session.isSignedIn, let owner = session.accountKey else { return 0 }
        return saved.filter { $0.key.owner == owner && $0.value != .none }.count
    }

    /// Los eventos con algo sin confirmar de la cuenta con sesión (de lo leído con `loadAll`), en orden: para llevar a
    /// cada uno desde «Mi cuenta».
    public var eventIds: [String] {
        _ = changes.version
        guard session.isSignedIn, let owner = session.accountKey else { return [] }
        return saved.filter { $0.key.owner == owner && $0.value != .none }.map(\.key.eventId).sorted()
    }

    /// Los cobros sin confirmar de cada otra cuenta en este teléfono (no se ven ni se mandan con esta sesión), con la
    /// hora en que salieron (uno que no se pudo leer cuenta sin hora).
    public func othersUnconfirmed() async -> [String: OthersItems] {
        let mine = session.isSignedIn ? session.accountKey : nil
        var result: [String: OthersItems] = [:]
        for owner in await store.owners() where owner != mine {
            for eventId in await store.eventIds(owner: owner) {
                switch await store.load(owner: owner, eventId: eventId) {
                case .none: continue
                case .charge(let charge): result[owner, default: OthersItems()].add(charges: 1, dates: [charge.sentAt])
                case .unreadable, .unavailable: result[owner, default: OthersItems()].add(charges: 1, dates: [])
                }
            }
        }
        return result
    }

    /// Borra los cobros sin confirmar de esas otras cuentas (nunca los de la sesión), ya confirmado a mano por quien
    /// tiene sesión. Sin sesión no borra nada. Regresa cuántos eran.
    public func discardOthers(_ owners: Set<String>) async -> Int {
        guard session.isSignedIn, let mine = session.accountKey else { return 0 }
        var count = 0
        for owner in owners.sorted() where owner != mine {
            for eventId in await store.eventIds(owner: owner) {
                if await store.load(owner: owner, eventId: eventId) != .none { count += 1 }
                _ = await store.remove(owner: owner, eventId: eventId)
                saved[FileKey(owner: owner, eventId: eventId)] = nil
            }
        }
        return count
    }

    /// Va en camino un envío de ese evento (de cualquier pantalla).
    public func isSending(eventId: String) -> Bool {
        _ = changes.version
        return fileKey(eventId).map { sending[$0] != nil } ?? false
    }

    /// Lee lo guardado del evento para la cuenta con sesión (una vez: luego se tiene en memoria; lo que no se pudo leer
    /// se vuelve a intentar). La hora más tarde vista queda con el cobro.
    public func load(eventId: String) async {
        guard let key = fileKey(eventId), saved[key] == nil || saved[key] == .unavailable else { return }
        var found = await store.load(owner: key.owner, eventId: eventId)
        // Un cobro que empezó mientras se leía ya ocupa su lugar.
        guard saved[key] == nil || saved[key] == .unavailable else { return }
        if case .charge(var charge) = found, now() > charge.seenAt {
            charge.seenAt = now().wholeMilliseconds
            found = .charge(charge)
            saved[key] = found
            _ = await store.save(charge)
        } else {
            saved[key] = found
        }
    }

    /// Lee lo guardado de todos los eventos de la cuenta con sesión (al arrancar y al cambiar la sesión), para contarlo.
    public func loadAll() async {
        guard session.isSignedIn, let owner = session.accountKey else { return }
        for eventId in await store.eventIds(owner: owner) {
            await load(eventId: eventId)
        }
    }

    /// Anota la hora (al irse la app al fondo) en cada cobro sin confirmar de la cuenta con sesión: si después alguien
    /// atrasa el reloj, no rejuvenecen.
    public func noteTime() async {
        guard session.isSignedIn, let owner = session.accountKey else { return }
        let date = now().wholeMilliseconds
        for (key, file) in saved where key.owner == owner {
            guard case .charge(var charge) = file, date > charge.seenAt, sending[key] == nil else { continue }
            charge.seenAt = date
            saved[key] = .charge(charge)
            _ = await store.save(charge)
        }
    }

    // MARK: - Mandar

    /// Un cobro nuevo: si no hay otro sin confirmar en el evento, se escribe con una llave nueva y se manda.
    public func start(_ content: PendingCharge.Content, eventId: String) async -> Outcome {
        guard let key = fileKey(eventId) else { return .sessionChanged }
        let generation = session.generation
        await load(eventId: eventId)
        guard session.generation == generation else { return .sessionChanged }
        if let file = saved[key], file != .none { return .blocked }
        let charge = PendingCharge(owner: key.owner, eventId: eventId, key: makeKey(), content: content, sentAt: now())
        // Ocupa el lugar antes de escribir: otra pantalla que cobre en el mismo turno ya lo ve.
        saved[key] = .charge(charge)
        return await send(charge, key: key, generation: generation, isNew: true)
    }

    /// «Revisar»: el cobro sin confirmar del evento, otra vez con la misma llave y lo mismo que se mandó.
    public func review(eventId: String) async -> Outcome {
        guard let key = fileKey(eventId) else { return .sessionChanged }
        let generation = session.generation
        await load(eventId: eventId)
        guard session.generation == generation else { return .sessionChanged }
        if let running = sending[key] { return await running.value }
        if saved[key] == .unavailable { return .unavailable }
        guard case .charge(let charge) = saved[key] else { return saved[key] == .unreadable ? .cannotConfirm : .nothingPending }
        guard canResend(charge) else { return .cannotConfirm }
        return await send(charge, key: key, generation: generation, isNew: false)
    }

    /// Descarta, a mano y ya confirmado, uno que no se puede confirmar (revisado en el panel). Uno que todavía se puede
    /// revisar no se descarta: se revisa.
    @discardableResult
    public func discard(eventId: String) async -> Bool {
        guard let key = fileKey(eventId), case .cannotConfirm = state(eventId: eventId), sending[key] == nil else { return false }
        saved[key] = SavedCharge.none
        return await store.remove(owner: key.owner, eventId: eventId)
    }

    // MARK: - Privado

    private func fileKey(_ eventId: String) -> FileKey? {
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        return FileKey(owner: owner, eventId: eventId)
    }

    /// Se puede mandar otra vez con la misma llave: dentro del plazo, medido hasta la hora más tarde que se vio con él.
    private func canResend(_ charge: PendingCharge) -> Bool {
        let date = now()
        // Un reloj más de 10 min atrás de lo último que se vio con el cobro no dice cuánto pasó de verdad: no se arriesga.
        guard !charge.keyConflict, date > charge.seenAt.addingTimeInterval(-Self.clockSlack) else { return false }
        return max(date, charge.seenAt).timeIntervalSince(charge.sentAt) < Self.window
    }

    /// Un envío a la vez por cuenta y evento, en una tarea propia: quien llega mientras va en camino recibe la misma
    /// respuesta, y cancelar la tarea de quien lo pidió no deja nada a medias.
    private func send(_ charge: PendingCharge, key: FileKey, generation: Int, isNew: Bool) async -> Outcome {
        if let running = sending[key] { return await running.value }
        let task = Task { await self.perform(charge, key: key, generation: generation, isNew: isNew) }
        sending[key] = task
        let outcome = await task.value
        sending[key] = nil
        return outcome
    }

    private func perform(_ initial: PendingCharge, key: FileKey, generation: Int, isNew: Bool) async -> Outcome {
        var charge = initial
        charge.attempts += 1
        let at = now().wholeMilliseconds
        if charge.attempts > 1 { charge.lastSentAt = max(charge.lastSentAt, at) }
        charge.seenAt = max(charge.seenAt, at)
        let written = await store.save(charge)
        if isNew, !written {
            // No quedó escrito: no sale (sin él, otra pantalla podría cobrarlo otra vez).
            saved[key] = SavedCharge.none
            return .notSaved
        }
        // En memoria, aunque no se haya podido escribir un reintento: el archivo dice menos veces y la siguiente ya no
        // cuenta como la primera.
        saved[key] = .charge(charge)
        // Justo antes de mandarlo: con la sesión de su cuenta, nunca con la de otra.
        guard isCurrent(key, generation) else { return .sessionChanged }
        do {
            switch charge.content {
            case .sale(let request, let total, let payment):
                let outcome = try await repository.sell(request, expectedTotalCents: total, payment: payment, idempotencyKey: charge.key)
                guard isCurrent(key, generation) else { return .sessionChanged }
                await forget(key)
                switch outcome {
                case .sold(let sale):
                    await rosters.insert(sale.registration, eventId: key.eventId)
                    guard isCurrent(key, generation) else { return .sessionChanged }
                    return .sold(sale)
                case .refused(let refusal):
                    return .saleRefused(refusal)
                }
            case .payment(let request, _):
                let outcome = try await repository.recordPayment(request, idempotencyKey: charge.key)
                guard isCurrent(key, generation) else { return .sessionChanged }
                await forget(key)
                switch outcome {
                case .recorded(let recorded):
                    await rosters.paid(recorded, eventId: key.eventId)
                    guard isCurrent(key, generation) else { return .sessionChanged }
                    return .recorded(recorded)
                case .refused(let refusal):
                    return .paymentRefused(refusal)
                }
            }
        } catch {
            guard isCurrent(key, generation) else { return .sessionChanged }
            switch ChargeError.classify(error) {
            case .answered:
                await forget(key)
                return .rejected(error)
            case .beforeRunning where charge.attempts == 1:
                // Decidido antes de correr, y no hubo otro envío con esta llave: no se cobró.
                await forget(key)
                return .rejected(error)
            case .keyConflict:
                charge.keyConflict = true
                saved[key] = .charge(charge)
                _ = await store.save(charge)
                return .cannotConfirm
            case .beforeRunning, .noAnswer:
                return .unknown
            }
        }
    }

    private func isCurrent(_ key: FileKey, _ generation: Int) -> Bool {
        session.isSignedIn && session.generation == generation && session.accountKey == key.owner
    }

    /// Ya tiene respuesta: se borra. Si no se pudo quitar el archivo, al reiniciar vuelve a salir y «Revisar» trae la
    /// misma respuesta.
    private func forget(_ key: FileKey) async {
        saved[key] = SavedCharge.none
        _ = await store.remove(owner: key.owner, eventId: key.eventId)
    }
}
