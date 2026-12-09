import AmistadCore
import Foundation
import Observation

/// Un boleto a pantalla completa: el QR grande, quién entra con él, la función y su estado; compartirlo y
/// guardarlo en Apple Wallet.
///
/// Abre con lo que ya se tiene (también lo guardado, sin señal) y pregunta a la API cómo está: con red, la API
/// manda (un boleto anulado deja de verse como válido, también en lo guardado). La pantalla dibuja el QR del
/// `code` y sube el brillo mientras se ve.
@MainActor
@Observable
public final class TicketViewModel {
    /// Algo que se le dice a la persona.
    public struct Notice: Equatable, Sendable {
        public let title: String
        public let message: String
    }

    /// El pase de Apple Wallet recién bajado, mientras se presenta la hoja de la billetera.
    public struct WalletPass: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let data: Data
    }

    public private(set) var ticket: Ticket
    public var notice: Notice?
    /// No se pudo preguntar a la API cómo está: se ve lo que había (lo guardado, sin señal).
    public private(set) var isOffline = false
    public private(set) var isSharing = false
    /// La dirección para compartir, mientras está abierta la hoja de compartir. La API la da una sola vez: no se
    /// guarda en ningún lado y se olvida al cerrarse la hoja (`shareClosed()`).
    public private(set) var shareURL: URL?
    public private(set) var isAddingToWallet = false
    /// El pase, mientras se presenta la hoja de Apple Wallet; se olvida al cerrarse (`walletClosed()`).
    public private(set) var walletPass: WalletPass?

    private let repository: any TicketsRepository
    private let passes: any WalletPassRepository
    private let offline: OfflineTickets
    private let session: any SessionStatus
    private let isWalletEnabled: @MainActor () -> Bool
    private let registrations: (any MyRegistrationsRepository)?
    private let now: @Sendable () -> Date
    /// La sesión con que se abrió: lo que llegue con otra no se muestra.
    private let generation: Int
    /// Su registro dice que la iglesia ya canceló la función (`sessionCancelled`), aunque la API todavía no anule el
    /// boleto: no sirve, no se comparte ni va a Wallet.
    public private(set) var sessionCancelled = false

    /// - Parameters:
    ///   - isWalletEnabled: si Apple Wallet está encendido en la configuración remota (`features.wallet`).
    ///   - registrations: para leer el registro de un boleto de mi familia con función: dice si la iglesia ya la canceló
    ///     (el boleto no lo dice hasta que la API lo anula). Sin él no se pregunta.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        ticket: Ticket,
        repository: any TicketsRepository,
        passes: any WalletPassRepository,
        offline: OfflineTickets,
        session: any SessionStatus,
        isWalletEnabled: @escaping @MainActor () -> Bool,
        registrations: (any MyRegistrationsRepository)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.ticket = ticket
        self.repository = repository
        self.passes = passes
        self.offline = offline
        self.session = session
        self.isWalletEnabled = isWalletEnabled
        self.registrations = registrations
        self.now = now
        generation = session.generation
    }

    /// La sesión cambió desde que se abrió: el boleto ya no es de esta cuenta y no se muestra.
    public var sessionChanged: Bool {
        !session.isSignedIn || session.generation != generation
    }

    public var content: TicketContent {
        TicketContent(ticket, now: now(), sessionCancelled: sessionCancelled)
    }

    /// El título de la pantalla: «Pase de Ana López», o solo «Boleto» si la sesión cambió (ya no se nombra a
    /// nadie).
    public var navigationTitle: String {
        sessionChanged ? "Boleto" : content.kind
    }

    /// «Compartir»: solo un boleto activo de mi familia, de un evento que no se canceló ni ha terminado. Uno que
    /// me compartieron no se vuelve a compartir.
    public var canShare: Bool {
        !sessionChanged && isUsable && !ticket.shared
    }

    /// «Agregar a Apple Wallet»: con la billetera encendida y un boleto activo de un evento que no se canceló ni
    /// ha terminado. Si el teléfono puede agregar pases lo decide la pantalla.
    public var showsWallet: Bool {
        !sessionChanged && isWalletEnabled() && isUsable
    }

    /// Activo, de un evento (y una función) que no se canceló ni terminó.
    private var isUsable: Bool {
        ticket.status == .active && !ticket.event.cancelled && !sessionCancelled && !ticket.eventEnded(now: now())
    }

    /// Pregunta a la API cómo está el boleto. Sin respuesta, se queda lo que había. Un boleto activo de mi familia, con
    /// función, pregunta además por su registro: si la iglesia ya canceló la función, se dice (`sessionCancelled`).
    public func refresh() async {
        guard !sessionChanged else { return }
        do {
            let fresh = try await repository.ticket(id: ticket.id)
            guard !sessionChanged else { return }
            ticket = fresh
            isOffline = false
            await offline.update(fresh, generation: generation)
        } catch {
            guard !sessionChanged else { return }
            isOffline = AppError(error).reason == .offline
            return
        }
        guard let registrations, !ticket.shared, ticket.sessionId != nil, ticket.status == .active, !ticket.event.cancelled,
              let registration = try? await registrations.registration(id: ticket.registrationId),
              !sessionChanged else { return }
        sessionCancelled = registration.sessionCancelled
    }

    /// «Compartir boleto»: pide el enlace y abre la hoja de compartir. Tocar dos veces no pide dos enlaces.
    public func share() async {
        guard canShare, !isSharing, shareURL == nil else { return }
        isSharing = true
        defer { isSharing = false }
        do {
            let link = try await repository.share(ticketId: ticket.id)
            guard !sessionChanged else { return }
            shareURL = link.url
        } catch {
            guard !sessionChanged else { return }
            notice = Notice(title: "No pudimos compartir el boleto", message: Self.shareText(for: AppError(error)))
        }
    }

    /// Se cerró la hoja de compartir: la dirección se olvida.
    public func shareClosed() {
        shareURL = nil
    }

    /// «Agregar a Apple Wallet»: baja el pase con la sesión y lo entrega a la pantalla.
    public func addToWallet() async {
        guard showsWallet, !isAddingToWallet, walletPass == nil else { return }
        isAddingToWallet = true
        defer { isAddingToWallet = false }
        do {
            let data = try await passes.applePass(ticketId: ticket.id)
            guard !sessionChanged else { return }
            walletPass = WalletPass(data: data)
        } catch {
            guard !sessionChanged else { return }
            notice = Notice(title: "No pudimos agregar el boleto a Apple Wallet", message: Self.walletText(for: AppError(error)))
        }
    }

    /// Ya quedó en Apple Wallet (la hoja lo dijo al cerrarse).
    public private(set) var isInWallet = false

    /// Se cerró la hoja de Apple Wallet: el pase se olvida.
    /// - Parameter added: si el pase quedó en la billetera.
    public func walletClosed(added: Bool = false) {
        walletPass = nil
        if added {
            isInWallet = true
        }
    }

    /// El teléfono no pudo abrir el pase que llegó.
    public func walletFailed() {
        walletPass = nil
        notice = Notice(title: "No pudimos agregar el boleto a Apple Wallet", message: "El pase no se pudo abrir. Inténtalo de nuevo.")
    }

    static func shareText(for error: AppError) -> String {
        switch (error.reason, error.code) {
        case (.offline, _):
            return "Sin conexión. Para compartir el boleto necesitas internet."
        case (_, "not_found"):
            return "Este boleto no se puede compartir desde tu cuenta: solo los adultos de la familia que lo registró."
        case (_, "validation_failed"):
            return "Solo se puede compartir un boleto activo de un evento que no ha terminado."
        default:
            return error.message
        }
    }

    static func walletText(for error: AppError) -> String {
        switch (error.reason, error.code) {
        case (.offline, _):
            return "Sin conexión. El pase se baja de internet; tu boleto sigue abriendo aquí sin señal."
        case (_, "not_found"):
            return "Este boleto ya no está en tu cuenta."
        case (_, "not_configured"), (_, "feature_disabled"):
            return "Apple Wallet todavía no está disponible para los boletos de Amistad."
        case (_, "invalid_pass"):
            return "Lo que llegó no es un pase de Apple Wallet. Inténtalo más tarde."
        default:
            return error.message
        }
    }
}

/// Un boleto, ya en textos.
public struct TicketContent: Equatable, Sendable {
    /// Si sirve para entrar.
    public enum Validity: Equatable, Sendable {
        case valid
        /// Se anuló (se canceló el registro, o la iglesia lo anuló).
        case void
        /// Ya entraron todos y el código ya no sirve para entrar (de un solo uso, o la función del boleto): el QR se
        /// ve atenuado. Por día no: se puede volver a entrar, y solo se dice («Hoy ya entró…», en `progress`).
        case used(String)
        /// El evento se canceló.
        case eventCancelled
        /// La iglesia canceló la función del boleto (lo dice su registro; la API lo anula después).
        case sessionCancelled
        /// El evento ya terminó (un boleto de un registro anterior).
        case eventEnded
        /// La API dio un estado que la app no conoce: ni válido ni anulado.
        case unconfirmed
    }

    public let title: String
    /// «Boleto» o «Pase de Ana López».
    public let kind: String
    /// «Sábado 12 de diciembre».
    public let date: String?
    /// «Función del viernes 18 de diciembre, 6:00 p.m.».
    public let time: String?
    /// «Daniel, Ana, Mateo y Emma».
    public let holders: String?
    /// El código firmado: la pantalla lo dibuja como QR.
    public let code: String
    public let validity: Validity
    /// Quién ya entró, sin atenuar el QR: «Ya entraron 1 de 3» mientras falta alguien, u «Hoy ya entraron
    /// todos…» por día.
    public let progress: String?
    /// Las entradas ya marcadas, de un pase: «Entró el viernes 23 de octubre, 6:42 p.m.».
    public let entries: [String]
    /// «Compartido contigo».
    public let sharedNote: String?

    init(_ ticket: Ticket, now: Date, sessionCancelled: Bool = false) {
        title = ticket.event.title.localized
        let row = TicketRow(ticket, now: now)
        kind = row.title
        date = Fmt.eventDays(ticket.event)
        time = ticket.sessionStartsAt.map(Fmt.session)
        let names = ticket.holders.map(\.name)
        holders = names.isEmpty ? nil : Fmt.names(names)
        code = ticket.code
        sharedNote = ticket.shared ? "Compartido contigo" : nil
        let entry = ticket.entry(now: now)
        validity = Self.validity(ticket, entry: entry, now: now, sessionCancelled: sessionCancelled)
        progress = validity == .valid ? Self.progress(entry) : nil
        entries = ticket.kind == .pass
            ? ticket.checkins.sorted { $0.scannedAt < $1.scannedAt }.map { Fmt.sentence("Entró el \(Fmt.dayAndTimeInSentence($0.scannedAt))") }
            : []
    }

    private static func validity(_ ticket: Ticket, entry: TicketEntry, now: Date, sessionCancelled: Bool) -> Validity {
        switch ticket.status {
        case .void: return .void
        case .unknown: return .unconfirmed
        case .active: break
        }
        if ticket.event.cancelled { return .eventCancelled }
        if sessionCancelled { return .sessionCancelled }
        if ticket.eventEnded(now: now) { return .eventEnded }
        guard entry.everyone, let last = entry.last else { return .valid }
        let when = Fmt.dayAndTimeInSentence(last)
        switch entry.scope {
        case .event:
            return .used(Fmt.sentence("Ya se usó para entrar el \(when)"))
        case .session:
            return .used(Fmt.sentence("Ya se usó para entrar a esta función el \(when)"))
        case .today:
            return .valid
        }
    }

    private static func progress(_ entry: TicketEntry) -> String? {
        guard entry.entered > 0 else { return nil }
        // Con todos adentro solo se llega aquí por día: de un solo uso o en la función, el boleto ya es `used`.
        if entry.everyone, let last = entry.last {
            let who = entry.total == 1 ? "Hoy ya entró" : "Hoy ya entraron todos"
            return Fmt.sentence("\(who); la última entrada fue el \(Fmt.dayAndTimeInSentence(last))")
        }
        let count = "\(entry.entered) de \(entry.total)"
        switch entry.scope {
        case .event: return "Ya entraron \(count)"
        case .session: return "A esta función ya entraron \(count)"
        case .today: return "Hoy ya entraron \(count)"
        }
    }
}
