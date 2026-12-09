import AmistadAPI
import AmistadCore
import Foundation

/// Servidores contra la API de GraphQL. Subir entradas, vender en puerta y cobrar piden `Idempotency-Key`: pedir
/// acceso dos veces regresa la misma solicitud pendiente, fijar los permisos de alguien da lo mismo dos veces, y las
/// demás solo leen.
struct GraphQLStaffRepository: StaffRepository, RosterRepository, CheckinRepository, BoxOfficeRepository, TotalsRepository, TeamRepository {
    let api: GraphQLClient

    /// Cuánto se espera la respuesta de un lote: la API los atiende de uno en uno por evento (un candado), así que uno
    /// puede esperar a los de otros teléfonos.
    static let checkinsTimeout: TimeInterval = 120

    func me() async throws -> StaffProfile {
        try await api.perform(Operations.staffMe).toDomain()
    }

    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        try await api.perform(Operations.staffAssignments, variables: ["date": .string(date.iso)]).toDomain()
    }

    func event(id: String) async throws -> StaffAssignment {
        try await api.perform(Operations.staffEvent, variables: ["eventId": .string(id)]).toDomain()
    }

    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        var input: [String: JSONValue] = [:]
        if let eventId { input["eventId"] = .string(eventId) }
        if let permission, permission != .unknown { input["permission"] = .string(permission.rawValue) }
        return try await rejecting(field: "input.eventId") {
            try await api.perform(Operations.staffRequestAccess, variables: ["input": .object(input)]).staffRequestAccess.toDomain()
        }
    }

    func search(eventId: String, query: String) async throws -> [RosterRegistration] {
        try await rejecting(field: "query") {
            try await api.perform(Operations.staffSearch, variables: ["eventId": .string(eventId), "query": .string(query)])
                .staffSearch.map { $0.toDomain() }
        }
    }

    /// Con `validation_failed`, el motivo que da la API («Ese evento ya terminó.», «Escribe al menos 2 letras.»):
    /// el de `field` si viene, si no el primero, y el de cada dato. Cualquier otro error sigue como llegó.
    private func rejecting<Value>(field: String?, _ operation: () async throws -> Value) async throws -> Value {
        do {
            return try await operation()
        } catch let error as APIError {
            let messages = error.fieldMessages
            guard let message = field.flatMap({ messages[$0] }) ?? messages.sorted(by: { $0.key < $1.key }).first?.value else {
                throw error
            }
            throw StaffRejected(message: message, fields: messages)
        }
    }

    // MARK: - Taquilla

    func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome {
        var input = Self.people(request)
        if let expectedTotalCents { input["expectedTotal"] = .int(expectedTotalCents) }
        return try await rejecting(field: nil) {
            try await api.perform(Operations.staffBoxOfficeQuote, variables: ["input": .object(input)]).toDomain()
        }
    }

    func sell(
        _ request: BoxOfficeRequest,
        expectedTotalCents: Int,
        payment: DoorPaymentInput,
        idempotencyKey: UUID
    ) async throws -> BoxOfficeSaleOutcome {
        try await sell(input: Self.input(.sale(request, expectedTotalCents: expectedTotalCents, payment: payment)), idempotencyKey: idempotencyKey)
    }

    func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome {
        try await recordPayment(input: Self.input(.payment(request, names: [])), idempotencyKey: idempotencyKey)
    }

    private func sell(input: JSONValue, idempotencyKey: UUID) async throws -> BoxOfficeSaleOutcome {
        try await rejecting(field: "input.payment.reference") {
            try await api.perform(Operations.staffBoxOfficeSale, variables: ["input": input], idempotencyKey: idempotencyKey).toDomain()
        }
    }

    private func recordPayment(input: JSONValue, idempotencyKey: UUID) async throws -> PaymentOutcome {
        try await rejecting(field: "input.reference") {
            try await api.perform(Operations.staffRecordPayment, variables: ["input": input], idempotencyKey: idempotencyKey).toDomain()
        }
    }

    func charge(eventId: String, key: UUID) async throws -> DoorCharge? {
        try await api.perform(
            Operations.staffPaymentByKey,
            variables: ["eventId": .string(eventId), "key": .string(key.uuidString.lowercased())]
        ).toDomain()
    }

    /// El `input` como texto JSON (llaves en orden): lo que se guarda con el cobro y se manda igual cada vez.
    func sentInput(for content: PendingCharge.Content) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(Self.input(content))).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Con lo guardado al cobrar (`sentInput`), exactamente eso: la API compara una huella de las variables tal cual
    /// llegan, y otra versión de la app podría armarlas distinto. Sin él (lo que guardó una versión anterior), se arma con
    /// lo guardado.
    func send(_ content: PendingCharge.Content, sentInput: String?, idempotencyKey: UUID) async throws -> ChargeAnswer {
        let input = sentInput.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) } ?? Self.input(content)
        switch content {
        case .sale: return .sale(try await sell(input: input, idempotencyKey: idempotencyKey))
        case .payment: return .payment(try await recordPayment(input: input, idempotencyKey: idempotencyKey))
        }
    }

    /// El `input` de la venta (`StaffBoxOfficeSaleInput`) o del pago (`StaffRecordPaymentInput`).
    static func input(_ content: PendingCharge.Content) -> JSONValue {
        switch content {
        case .sale(let request, let total, let payment):
            var input = people(request)
            input["expectedTotal"] = .int(total)
            input["payment"] = .object(Self.payment(payment))
            return .object(input)
        case .payment(let request, _):
            var input: [String: JSONValue] = [
                "eventId": .string(request.eventId),
                "registrationId": .string(request.registrationId),
                "amount": .int(request.amountCents),
            ]
            input.merge(payment(request.payment)) { _, new in new }
            return .object(input)
        }
    }

    /// Las personas de una venta como las pide `StaffBoxOfficeAttendeeInput`: siempre por nombre (la lista no da el
    /// `personId`), con fecha de nacimiento y celular si se dieron.
    static func people(_ request: BoxOfficeRequest) -> [String: JSONValue] {
        var input: [String: JSONValue] = [
            "eventId": .string(request.eventId),
            "attendees": .array(request.people.map { person in
                var item: [String: JSONValue] = ["name": .string(person.name)]
                if let birthDate = person.birthDate { item["birthDate"] = .string(birthDate.iso) }
                if let phone = person.phone, !phone.isEmpty { item["phone"] = .string(phone) }
                return .object(item)
            }),
        ]
        if let sessionId = request.sessionId { input["sessionId"] = .string(sessionId) }
        return input
    }

    /// Cómo se pagó: `method` y, con terminal, `reference` (el folio).
    static func payment(_ payment: DoorPaymentInput) -> [String: JSONValue] {
        var item: [String: JSONValue] = ["method": .string(payment.method.rawValue)]
        if let reference = payment.reference, !reference.isEmpty { item["reference"] = .string(reference) }
        return item
    }

    // MARK: - Totales y equipo

    func totals(eventId: String) async throws -> StaffTotals {
        try await api.perform(Operations.staffTotals, variables: ["eventId": .string(eventId)]).toDomain()
    }

    func team(eventId: String) async throws -> [TeamMember] {
        try await api.perform(Operations.staffPermissions, variables: ["eventId": .string(eventId)]).staffPermissions.map { $0.toDomain() }
    }

    func setPermissions(eventId: String, personId: String, permissions: [PermissionInput]) async throws -> TeamMember {
        let input: [String: JSONValue] = [
            "eventId": .string(eventId),
            "personId": .string(personId),
            "permissions": Self.permissions(permissions),
        ]
        return try await rejecting(field: nil) {
            try await api.perform(Operations.staffSetPermissions, variables: ["input": .object(input)]).staffSetPermissions.toDomain()
        }
    }

    /// Los permisos como los pide `StaffPermissionInput`.
    static func permissions(_ permissions: [PermissionInput]) -> JSONValue {
        .array(permissions.map { permission in
            var item: [String: JSONValue] = ["permission": .string(permission.permission.rawValue)]
            item["dayId"] = permission.dayId.map(JSONValue.string) ?? .null
            item["sessionId"] = permission.sessionId.map(JSONValue.string) ?? .null
            // Uno que no se tocó regresa exactamente como llegó.
            item["expiresAt"] = permission.expiresAt.map { .string(permission.expiresAtText ?? Self.dateTime($0)) } ?? .null
            return .object(item)
        })
    }

    func accessRequests(eventId: String) async throws -> [TeamAccessRequest] {
        try await api.perform(Operations.staffAccessRequests, variables: ["eventId": .string(eventId)]).staffAccessRequests.map { $0.toDomain() }
    }

    func approve(requestId: String, permissions: [PermissionInput]) async throws -> AccessDecision {
        let input: [String: JSONValue] = ["requestId": .string(requestId), "permissions": Self.permissions(permissions)]
        return try await rejecting(field: nil) {
            try await api.perform(Operations.staffApproveAccessRequest, variables: ["input": .object(input)]).toDomain()
        }
    }

    func reject(requestId: String) async throws -> AccessDecision {
        try await rejecting(field: nil) {
            try await api.perform(Operations.staffRejectAccessRequest, variables: ["requestId": .string(requestId)]).toDomain()
        }
    }

    func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> CheckinBatch {
        var input: [String: JSONValue] = [
            "eventId": .string(eventId),
            "checkins": .array(scans.map(Self.checkin)),
        ]
        if let deviceId { input["deviceId"] = .string(deviceId) }
        return try await rejecting(field: "input.checkins") {
            try await api.perform(
                Operations.staffSubmitCheckins,
                variables: ["input": .object(input)],
                idempotencyKey: idempotencyKey,
                timeout: Self.checkinsTimeout
            ).toDomain()
        }
    }

    /// Un escaneo como lo pide `StaffCheckinInput`. Siempre con las personas que entran (las que eligió la puerta);
    /// el código solo si se escaneó; nunca el día. Lo mismo cada vez: un lote que se reenvía con su llave debe ser
    /// idéntico.
    static func checkin(_ scan: DoorScan) -> JSONValue {
        var item: [String: JSONValue] = [
            "clientId": .string(scan.id),
            "attendeeIds": .array(scan.attendeeIds.map(JSONValue.string)),
            "scannedAt": .string(dateTime(scan.scannedAt)),
            "offline": .bool(scan.offline),
        ]
        if let code = scan.ticketCode { item["ticketCode"] = .string(code) }
        if let point = scan.point, !point.isEmpty { item["point"] = .string(point) }
        if let sessionId = scan.sessionId { item["sessionId"] = .string(sessionId) }
        // Sin `dayId`: la API lo saca de `scannedAt` y, si corrige la hora (`scannedAtAdjusted`), de la suya. Con el
        // del teléfono, uno con el reloj un día adelantado registraría la entrada de hoy como la de mañana.
        return .object(item)
    }

    func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        var variables: [String: JSONValue] = ["eventId": .string(eventId), "first": .int(first)]
        if let cursor { variables["after"] = .string(cursor) }
        if let since { variables["since"] = .string(Self.dateTime(since)) }
        return try await api.perform(Operations.staffRoster, variables: variables).toDomain()
    }

    /// Una hora como la lee la API (`DateTime`): ISO 8601 en UTC, con milisegundos.
    static func dateTime(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}

/// Las operaciones de Servidores. Su texto vive en `Data/Operations`.
enum Operations {
    static let staffMe = GraphQLOperation<StaffMeResponse>("StaffMe", bundle: .module)
    static let staffAssignments = GraphQLOperation<StaffAssignmentsResponse>("StaffAssignments", bundle: .module)
    static let staffRequestAccess = GraphQLOperation<StaffRequestAccessResponse>("StaffRequestAccess", bundle: .module)
    static let staffRoster = GraphQLOperation<StaffRosterResponse>("StaffRoster", bundle: .module)
    static let staffSearch = GraphQLOperation<StaffSearchResponse>("StaffSearch", bundle: .module)
    static let staffSubmitCheckins = GraphQLOperation<StaffSubmitCheckinsResponse>("StaffSubmitCheckins", bundle: .module)
    static let staffBoxOfficeQuote = GraphQLOperation<StaffBoxOfficeQuoteResponse>("StaffBoxOfficeQuote", bundle: .module)
    static let staffBoxOfficeSale = GraphQLOperation<StaffBoxOfficeSaleResponse>("StaffBoxOfficeSale", bundle: .module)
    static let staffRecordPayment = GraphQLOperation<StaffRecordPaymentResponse>("StaffRecordPayment", bundle: .module)
    static let staffTotals = GraphQLOperation<StaffTotalsResponse>("StaffTotals", bundle: .module)
    static let staffPermissions = GraphQLOperation<StaffPermissionsResponse>("StaffPermissions", bundle: .module)
    static let staffSetPermissions = GraphQLOperation<StaffSetPermissionsResponse>("StaffSetPermissions", bundle: .module)
    static let staffEvent = GraphQLOperation<StaffEventResponse>("StaffEvent", bundle: .module)
    static let staffPaymentByKey = GraphQLOperation<StaffPaymentByKeyResponse>("StaffPaymentByKey", bundle: .module)
    static let staffAccessRequests = GraphQLOperation<StaffAccessRequestsResponse>("StaffAccessRequests", bundle: .module)
    static let staffApproveAccessRequest = GraphQLOperation<StaffApproveAccessRequestResponse>("StaffApproveAccessRequest", bundle: .module)
    static let staffRejectAccessRequest = GraphQLOperation<StaffRejectAccessRequestResponse>("StaffRejectAccessRequest", bundle: .module)
}
