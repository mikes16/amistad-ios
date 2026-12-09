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
    /// El `input` de la mutación tal cual salió la primera vez (JSON): cada reenvío manda exactamente esto, aunque la app
    /// se haya actualizado entre los dos envíos (la API compara una huella de las variables tal cual llegan). `nil` en lo
    /// que guardó una versión anterior: se arma con `content`.
    public let sentInput: String?
    /// La primera vez que salió.
    public let sentAt: Date
    /// La última vez que salió («Revisar»).
    public var lastSentAt: Date
    /// La hora más tarde que se vio con este cobro guardado (al mandarlo, al leerlo, al irse la app al fondo).
    public var seenAt: Date
    /// Cuántas veces salió, contando la que va en camino.
    public var attempts: Int
    /// El servidor contestó `idempotency_conflict` (la llave no es de este contenido, tal como llegó): reenviarlo no dice
    /// nada; se pregunta por la llave (`staffPaymentByKey`), que no mira el contenido.
    public var keyConflict: Bool
    /// Preguntar por la llave dio un cobro que no es este (otra operación, otro registro u otro monto): ya no se puede
    /// resolver solo; se revisa en el panel y se descarta a mano.
    public var mismatch: Bool

    public init(
        owner: String,
        eventId: String,
        key: UUID,
        content: Content,
        sentInput: String? = nil,
        sentAt: Date,
        lastSentAt: Date? = nil,
        seenAt: Date? = nil,
        attempts: Int = 0,
        keyConflict: Bool = false,
        mismatch: Bool = false
    ) {
        self.owner = owner
        self.eventId = eventId
        self.key = key
        self.content = content
        self.sentInput = sentInput
        self.sentAt = sentAt.wholeMilliseconds
        self.lastSentAt = max(lastSentAt ?? sentAt, sentAt).wholeMilliseconds
        self.seenAt = max(seenAt ?? sentAt, sentAt).wholeMilliseconds
        self.attempts = attempts
        self.keyConflict = keyConflict
        self.mismatch = mismatch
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

    /// El cobro que hizo la llave (`staffPaymentByKey`) es este: la misma operación y el mismo registro (en una venta, que
    /// todavía no tenía registro, el mismo monto).
    func matches(_ found: DoorCharge) -> Bool {
        switch content {
        case .sale(_, let total, _):
            return found.operation == .sale && (found.payment?.amountCents ?? 0) == total
        case .payment(let request, _):
            return found.operation == .payment && found.registrationId == request.registrationId
                && (found.payment.map { $0.amountCents == request.amountCents } ?? true)
        }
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
/// **Primero en el teléfono.** Un cobro nuevo se escribe (su llave, exactamente el `input` que se manda y cuándo)
/// **antes** de mandarlo: si no se pudo escribir, no sale. Con una respuesta que dice qué pasó con esa llave se borra.
/// Sin ella se queda.
///
/// **Uno a la vez por evento.** Mientras haya uno sin confirmar en un evento, ahí no se empieza otra venta ni otro
/// cobro (`blocked`), venga de donde venga (la taquilla, un registro, el escáner, después de reiniciar). «Revisar» lo
/// manda otra vez con la misma llave y exactamente el mismo `input` (`sentInput`): la API guarda la llave con el cobro
/// para siempre, así que reenviarla nunca cobra dos veces, también días después y aunque ya no tenga Taquilla. Si dos
/// pantallas lo revisan a la vez, sale una sola vez y las dos reciben la misma respuesta.
///
/// **Qué significa cada respuesta de un reenvío** (protocolo de la API):
/// - éxito (`sold`, `recorded`): cobró. Con `limited`, cobró y mi Taquilla ya no cubre ese registro: no se escribe en la
///   lista guardada;
/// - un rechazo tipado (`PaymentNotAccepted`, `EventFull`…): esa llave no cobró;
/// - `busy` e `idempotency_in_progress`: sin respuesta; se queda, con la misma llave;
/// - `idempotency_conflict`: no dice nada del cobro; se pregunta por la llave (`staffPaymentByKey`) y no se borra antes;
/// - `permission_denied`, `not_found` o `validation_failed` en un reenvío: antes de darlo por no cobrado se pregunta por
///   la llave (la API pudo cambiar entre los dos envíos);
/// - cualquier otra cosa (sesión, versión, mantenimiento, límite, operación, `internal_error`, sin red): no dice nada;
///   se queda.
///
/// En el **primer envío** (no hubo otro con esa llave), un error con que la API dice que no lo hizo es que no cobró.
///
/// **Preguntar por la llave.** Con dato, cobró (con el estado de hoy) si es la misma operación y el mismo registro (o
/// monto); si es otro cobro, queda para revisarlo en el panel y descartarlo a mano. `null` (o `permission_denied`) es
/// «no hay cobro con esa llave ahora»: definitivo solo cuando el último envío ya terminó para la app y pasaron más de
/// `settle` (30 s: los 15 s del tope de la API y un margen) desde ese final; antes, se espera y se pregunta otra vez.
///
/// **Dueño.** Cada uno lleva la cuenta que lo mandó: otra cuenta en el mismo teléfono no lo ve ni lo manda (la sesión
/// se revisa otra vez justo antes de mandarlo), y no se borra al salir. La respuesta que llega con otra sesión no se
/// muestra ni toca nada: lo guardado se queda para esa cuenta.
@MainActor
public final class PendingCharges {
    /// Cuánto después de que terminó el último envío con una llave es definitivo que no cobró (`null` al preguntar): los
    /// 15 s del tope de la API (`STAFF_DOOR_CHARGE_TIMEOUT_MS`) y un margen.
    public static let settle: Duration = .seconds(30)

    /// Lo que hay sin confirmar en un evento.
    public enum State: Equatable, Sendable {
        /// Se puede revisar con la misma llave (siempre: la API la guarda para siempre).
        case unconfirmed(PendingCharge)
        /// Preguntar por la llave dio otro cobro: hay que revisarlo en el panel. `nil`: un archivo que esta versión no
        /// entiende.
        case cannotConfirm(PendingCharge?)
        /// Hay uno guardado que no se pudo leer ahora: no se sabe qué tiene. Se vuelve a intentar (`load`).
        case unavailable
    }

    /// Cómo terminó mandar (o revisar) un cobro.
    public enum Outcome: Sendable {
        /// Vendido (con `limited`, sin personas ni boletos).
        case sold(BoxOfficeSale)
        case saleRefused(BoxOfficeRefusal)
        /// Cobrado (con `limited`, sin el registro ni sus boletos).
        case recorded(PaymentRecorded)
        case paymentRefused(PaymentRefusal)
        /// Al preguntar por la llave: cobró, y mi Taquilla ya no cubre ese registro (solo el cobro).
        case charged(DoorCharge)
        /// Al preguntar por la llave, pasado `settle`: no hay cobro con ella. No cobró.
        case notCharged
        /// La API contestó con un error: no cobró nada.
        case rejected(any Error)
        /// Sin respuesta: se queda guardado para «Revisar».
        case unknown
        /// Preguntar por la llave dio otro cobro: se revisa en el panel.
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
    private let sleep: @Sendable (Duration) async -> Void

    /// - Parameters:
    ///   - changes: dónde se anota cada cambio (la presentación lo observa).
    ///   - now: la hora que no va hacia atrás (la de la entrada de Servidores).
    ///   - makeKey: la llave de cada cobro nuevo; las pruebas la fijan.
    ///   - sleep: cómo se espera `settle` antes de dar por definitivo un `null`; las pruebas no esperan.
    public init(
        store: any PendingChargeStore,
        session: any SessionAccount,
        repository: any BoxOfficeRepository,
        rosters: OfflineRosters,
        changes: any ChargeChanges,
        now: @escaping @MainActor () -> Date = { Date() },
        makeKey: @escaping () -> UUID = { UUID() },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.changes = changes
        self.store = store
        self.session = session
        self.repository = repository
        self.rosters = rosters
        self.now = now
        self.makeKey = makeKey
        self.sleep = sleep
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
        case .charge(let charge): return charge.mismatch ? .cannotConfirm(charge) : .unconfirmed(charge)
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

    /// Un registro de la lista guardada del evento, si está (para nombrar a quién se le vendió algo igual).
    public func listed(registrationId: String, eventId: String) async -> RosterRegistration? {
        await rosters.registration(id: registrationId, eventId: eventId)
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
        let charge = PendingCharge(
            owner: key.owner, eventId: eventId, key: makeKey(), content: content, sentInput: repository.sentInput(for: content),
            sentAt: now()
        )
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
        guard !charge.mismatch else { return .cannotConfirm }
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
        // Ya se sabe que reenviarlo no dice nada (`idempotency_conflict`): se pregunta por la llave.
        if charge.keyConflict {
            guard isCurrent(key, generation) else { return .sessionChanged }
            return await ask(charge, key: key, generation: generation)
        }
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
            let answer = try await repository.send(charge.content, sentInput: charge.sentInput, idempotencyKey: charge.key)
            guard isCurrent(key, generation) else { return .sessionChanged }
            return await answered(answer, key: key, generation: generation)
        } catch {
            guard isCurrent(key, generation) else { return .sessionChanged }
            switch ChargeError.classify(error) {
            case .answered where charge.attempts == 1, .beforeRunning where charge.attempts == 1:
                // El primer envío con esta llave, y la API dijo que no lo hizo: no se cobró.
                await forget(key)
                return .rejected(error)
            case .answered:
                // Un reenvío: la API pudo cambiar entre los dos envíos (una regla de los datos más estricta). Se
                // confirma preguntando por la llave antes de darlo por no cobrado.
                return await ask(charge, key: key, generation: generation)
            case .keyConflict:
                charge.keyConflict = true
                saved[key] = .charge(charge)
                _ = await store.save(charge)
                return await ask(charge, key: key, generation: generation)
            case .beforeRunning, .noAnswer:
                return .unknown
            }
        }
    }

    /// Lo que contestó la mutación: se borra lo guardado y la lista guardada se pone al día (nunca con `limited`).
    private func answered(_ answer: ChargeAnswer, key: FileKey, generation: Int) async -> Outcome {
        await forget(key)
        switch answer {
        case .sale(.sold(let sale)):
            if !sale.limited { await rosters.insert(sale.registration, eventId: key.eventId) }
            guard isCurrent(key, generation) else { return .sessionChanged }
            return .sold(sale)
        case .sale(.refused(let refusal)):
            return .saleRefused(refusal)
        case .payment(.recorded(let recorded)):
            await rosters.paid(recorded, eventId: key.eventId)
            guard isCurrent(key, generation) else { return .sessionChanged }
            return .recorded(recorded)
        case .payment(.refused(let refusal)):
            return .paymentRefused(refusal)
        }
    }

    /// Lo que encontró preguntar por una llave.
    private enum Lookup {
        case charged(DoorCharge)
        /// Esa llave cobró otra cosa, o cobró y no es mía (`idempotency_conflict`).
        case other
        /// No hay cobro con esa llave ahora.
        case none
        /// No se supo.
        case noAnswer
    }

    /// Pregunta por la llave (`staffPaymentByKey`). Con dato, se resuelve; con `null`, se espera `settle` desde el final
    /// del último envío (el que acaba de terminar) y se pregunta otra vez: si sigue sin cobro, no cobró.
    private func ask(_ charge: PendingCharge, key: FileKey, generation: Int) async -> Outcome {
        var result = await lookup(charge, key: key)
        if case .none = result {
            await sleep(Self.settle)
            guard isCurrent(key, generation) else { return .sessionChanged }
            result = await lookup(charge, key: key)
        }
        guard isCurrent(key, generation) else { return .sessionChanged }
        switch result {
        case .charged(let found):
            if let sale = found.sale {
                return await answered(.sale(.sold(sale)), key: key, generation: generation)
            }
            if let recorded = found.recorded {
                return await answered(.payment(.recorded(recorded)), key: key, generation: generation)
            }
            await forget(key)
            return .charged(found)
        case .other:
            var marked = charge
            marked.mismatch = true
            saved[key] = .charge(marked)
            _ = await store.save(marked)
            return .cannotConfirm
        case .none:
            await forget(key)
            return .notCharged
        case .noAnswer:
            return .unknown
        }
    }

    private func lookup(_ charge: PendingCharge, key: FileKey) async -> Lookup {
        do {
            guard let found = try await repository.charge(eventId: key.eventId, key: charge.key) else { return .none }
            return charge.matches(found) ? .charged(found) : .other
        } catch {
            switch AppError(error).code {
            // Sin Taquilla y sin cobro mío con esa llave: lo mismo que `null`.
            case "permission_denied": return .none
            // Esa llave cobró en el evento y no es mía: no dice nada de mi cobro; queda para resolverlo a mano.
            case "idempotency_conflict": return .other
            default: return .noAnswer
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
