import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

private let open = ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: nil)

private func update(required: Bool = false, recommended: Bool = false, remindAfterDays: Int = 3, store: String? = "https://apps.apple.com/app/id1") -> AppUpdate {
    AppUpdate(
        required: required,
        recommended: recommended,
        minVersion: "1.0.0",
        recommendedVersion: "2.0.0",
        latestVersion: "2.1.0",
        remindAfterDays: remindAfterDays,
        storeUrl: store,
        message: LocalizedText(es: "Ya salió la 2")
    )
}

private let maintenance = AppError(.maintenance, code: "maintenance", serverMessage: "Volvemos a las 8")
private let maintenanceStatus = ServiceStatus(maintenance: Maintenance(active: true, message: LocalizedText(es: "Ajustes")), update: nil)

/// Lo que el cliente avisa de una respuesta: su error de compuerta (o que pasó) y el orden en que salió.
private func answer(_ error: AppError?, sent: UInt64) -> GateSignal {
    GateSignal(error: error, sent: sent)
}

@MainActor
@Suite("Mantenimiento y versión: la compuerta de toda la app")
struct ServiceGateTests {
    private let repository = FakeServiceStatusRepository()
    private let reminders = MemoryUpdateReminders()
    private let clock = TestClock()
    private let reopened = Counter()
    private let checks = Counter()

    private func gate(
        fallbackStoreURL: URL? = nil,
        appName: String = "la app",
        savedTickets: @escaping @MainActor () async -> Bool = { false },
        wait: @escaping @Sendable (Duration) async throws -> Void = { _ in throw CancellationError() }
    ) -> ServiceGateViewModel {
        ServiceGateViewModel(
            check: { [repository, checks] in
                checks.count += 1
                return try await repository.serviceStatus()
            },
            reminders: reminders,
            now: { [clock] in clock.now },
            reopened: { [reopened] in reopened.count += 1 },
            fallbackStoreURL: fallbackStoreURL,
            appName: appName,
            savedTickets: savedTickets,
            wait: wait
        )
    }

    @Test func maintenanceFromTheAPICoversWithThePanelMessageUntilAnAnswerGetsThrough() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 1))
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Volvemos a las 8")))

        // Un error que no es de las compuertas, sin respuesta: sigue tapada.
        gate.observed(answer(AppError(.offline), sent: 2))
        #expect(gate.block != nil)
        #expect(reopened.count == 0)

        gate.observed(answer(nil, sent: 3))
        #expect(gate.presentation(keepsWorking: false) == .none)
        #expect(reopened.count == 1, "Al destaparse, lo pendiente se sube")
        gate.observed(answer(nil, sent: 4))
        #expect(reopened.count == 1)
    }

    @Test func updateRequiredCoversWithTheStore() {
        let gate = gate()
        let store = URL(string: "https://apps.apple.com/app/id1")
        gate.observed(answer(AppError(.updateRequired, code: "update_required", serverMessage: "Ya salió la 2", storeURL: store), sent: 1))
        #expect(gate.presentation(keepsWorking: false) == .cover(.updateRequired(message: "Ya salió la 2", storeURL: store)))
    }

    @Test func workThatMustNotBeCoveredOnlyGetsABanner() {
        let gate = gate()
        gate.observed(answer(AppError(.maintenance, code: "maintenance"), sent: 1))
        #expect(gate.presentation(keepsWorking: true) == .banner(.maintenance(message: "Estamos haciendo ajustes. Vuelve en unos minutos.")))
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Estamos haciendo ajustes. Vuelve en unos minutos.")))
    }

    /// Un 503 de una llamada que salió antes que otra que ya pasó llega tarde: no vuelve a tapar.
    @Test func anAnswerOlderThanTheLastOneThatPassedDoesNotCover() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 1))
        gate.observed(answer(nil, sent: 3))
        #expect(gate.block == nil)
        gate.observed(answer(maintenance, sent: 2))
        #expect(gate.block == nil, "Salió antes que la que pasó")
        gate.observed(answer(AppError(.updateRequired, code: "update_required"), sent: 3))
        #expect(gate.block == nil, "Salió con la que pasó: tampoco es más nueva")
        gate.observed(answer(maintenance, sent: 4))
        #expect(gate.block == .maintenance(message: "Volvemos a las 8"), "Una más nueva sí tapa")
    }

    /// Lo último que pasó es lo más nuevo que pasó: un paso viejo que llega tarde no lo hace retroceder (y no deja que un
    /// error que salió antes del más nuevo tape).
    @Test func aLatePassDoesNotMoveBackTheNewestThatPassed() {
        let gate = gate()
        gate.observed(answer(nil, sent: 5))
        gate.observed(answer(nil, sent: 2))
        gate.observed(answer(maintenance, sent: 4))
        #expect(gate.block == nil, "Salió antes que la 5, que ya pasó")
    }

    /// Y al revés: una que pasó pero salió antes de la que tapó no destapa.
    @Test func aPassOlderThanTheOneThatCoveredDoesNotUncover() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 5))
        gate.observed(answer(nil, sent: 4))
        #expect(gate.block != nil)
        #expect(reopened.count == 0)
        gate.observed(answer(nil, sent: 5))
        #expect(gate.block != nil)
        gate.observed(answer(nil, sent: 6))
        #expect(gate.block == nil)
    }

    /// La regla es la misma para la configuración: cuenta como lo más nuevo que se vio, y la destapa otra configuración
    /// o una respuesta que salió después.
    @Test func theConfigurationCoversAndTheNewestAnswerUncovers() {
        let gate = gate()
        gate.received(maintenanceStatus)
        #expect(gate.block == .maintenance(message: "Ajustes"))
        gate.received(open)
        #expect(gate.block == nil)
        #expect(reopened.count == 1)

        // La configuración llegó con la respuesta 2; la 1 (que salió antes) llega tarde.
        gate.observed(answer(nil, sent: 2))
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true)))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: URL(string: "https://apps.apple.com/app/id1")))
        gate.observed(answer(nil, sent: 1))
        gate.observed(answer(nil, sent: 2))
        #expect(gate.block != nil, "Salieron antes que la configuración")
        // Una que salió después y pasó: la API ya acepta esta versión.
        gate.observed(answer(nil, sent: 3))
        #expect(gate.block == nil)
        #expect(reopened.count == 2)
    }

    /// Y con lo de la API: 426, luego una que pasa (salió después) destapa; la configuración vieja no vuelve sola.
    @Test func aRequiredVersionFromTheAPIIsUncoveredByANewerPass() {
        let gate = gate()
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true)))
        gate.observed(answer(AppError(.updateRequired, code: "update_required"), sent: 1))
        gate.observed(answer(nil, sent: 2))
        #expect(gate.block == nil)
    }

    /// Una configuración que salió antes que el 503 que tapó llega después: no destapa.
    @Test func aStaleConfigurationDoesNotUncoverANewerBlock() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 6))
        gate.observed(answer(nil, sent: 5))
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: nil, requestOrder: 5))
        #expect(gate.block == .maintenance(message: "Volvemos a las 8"), "Salió antes que el 503")
        #expect(reopened.count == 0)
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: nil, requestOrder: 7))
        #expect(gate.block == nil, "Una más nueva sí destapa")
        // Y una configuración vieja que dice mantenimiento tampoco tapa lo que ya pasó después.
        gate.received(ServiceStatus(maintenance: Maintenance(active: true, message: nil), update: nil, requestOrder: 6))
        #expect(gate.block == nil)
    }

    /// La configuración va justo después de la señal de su misma respuesta: «pasó» no destapa la versión obligatoria
    /// que ella misma dijo, llegue antes o después.
    @Test func theConfigurationWinsOverThePassOfItsOwnResponse() {
        let gate = gate()
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true), requestOrder: 1))
        gate.observed(answer(nil, sent: 1))
        #expect(gate.block != nil, "La señal llegó después que su configuración")

        let before = self.gate()
        before.observed(answer(nil, sent: 1))
        before.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true), requestOrder: 1))
        #expect(before.block != nil, "La señal llegó antes")
        before.observed(answer(nil, sent: 2))
        #expect(before.block == nil, "Una respuesta más nueva que pasa sí destapa")
    }

    /// Con el cliente de verdad la señal de `ServiceStatus` llega a la compuerta después de su configuración (en la app
    /// salta al hilo principal): no destapa lo que la configuración tapó.
    @Test func withTheRealClientTheSignalOfTheSameResponseDoesNotUncover() async throws {
        let body = Data(#"{"data":{"config":{"maintenance":{"active":false,"message":null},"update":{"required":true,"recommended":false,"minVersion":"2.0.0","recommendedVersion":"2.0.0","latestVersion":"2.0.0","remindAfterDays":3,"storeUrl":null,"message":null},"texts":{"privacyUrl":null,"termsUrl":null}}}}"#.utf8)
        let signals = SignalLog()
        let api = RecordingAPI(gateObserver: { signals.add($0) }, respondFile: { _ in RecordedResponse(body: body) })
        let status = AccountFeature.liveServiceStatus(api: api.client)
        let gate = ServiceGateViewModel(check: { try await status.serviceStatus() }, reminders: reminders)
        await gate.refresh()
        #expect(gate.block != nil)
        for signal in signals.all { gate.observed(signal) }
        #expect(signals.all.map(\.sent) == [1])
        #expect(gate.block != nil)
    }

    /// Sin orden (vistas previas y pruebas), la configuración cuenta como lo más nuevo que se había visto al llegar.
    @Test func aConfigurationWithoutOrderCountsAsTheNewestSeen() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 3))
        gate.received(open)
        #expect(gate.block == nil)
        gate.received(maintenanceStatus)
        #expect(gate.block != nil)
        gate.observed(answer(nil, sent: 3))
        #expect(gate.block != nil, "Salió antes que la configuración")
        gate.observed(answer(nil, sent: 4))
        #expect(gate.block == nil)
    }

    /// Un error que salió antes que el que tapa no cambia lo que se ve, y lo que pasó entre los dos no destapa.
    @Test func anOlderErrorDoesNotReplaceANewerOne() {
        let gate = gate()
        gate.observed(answer(maintenance, sent: 6))
        gate.observed(answer(AppError(.updateRequired, code: "update_required"), sent: 4))
        #expect(gate.block == .maintenance(message: "Volvemos a las 8"))
        gate.observed(answer(nil, sent: 5))
        #expect(gate.block == .maintenance(message: "Volvemos a las 8"), "Pasó antes que el 503: no destapa")
    }

    /// La tienda que manda el 426 gana sobre la de la app.
    @Test func theStoreOfTheAnswerWinsOverTheApps() {
        let gate = gate(fallbackStoreURL: URL(string: "https://apps.apple.com/mx/app/amistad/id7"))
        let server = URL(string: "https://apps.apple.com/app/id1")
        gate.observed(answer(AppError(.updateRequired, code: "update_required", serverMessage: "Ya salió la 2", storeURL: server), sent: 1))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: server))
    }

    /// Una espera que termina con la tarea ya cancelada (la compuerta dejó de verse) no pregunta.
    @Test func aCancelledLoopDoesNotAskAgain() async {
        // La espera se cancela sin lanzar (como una que termina justo cuando la pantalla deja de verse). Con tope de
        // vueltas: si siguiera preguntando, la prueba falla en vez de quedarse dando vueltas.
        let waits = Waits(allowed: 3) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        let gate = gate(wait: { try waits.wait($0) })
        repository.set(maintenanceStatus)
        await gate.refresh()
        #expect(checks.count == 1)
        await gate.keepChecking()
        #expect(checks.count == 1, "Se canceló durante la espera")
    }

    @Test func aStoreLinkThatIsNotTheWebIsNotOffered() {
        let gate = gate()
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true, store: "javascript:alert(1)")))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: nil))
    }

    /// Sin tienda del servidor, la de la app (`AMISTAD_STORE_URL`); sin ninguna, sin botón y con dónde buscarla.
    @Test func withoutTheServersStoreItUsesTheAppsOrSaysWhereToLook() {
        let fallback = URL(string: "https://apps.apple.com/mx/app/amistad/id7")
        let gate = gate(fallbackStoreURL: fallback, appName: "Amistad")
        gate.observed(answer(AppError(.updateRequired, code: "update_required", serverMessage: "Ya salió la 2"), sent: 1))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: fallback))
        for store in [nil, "", "javascript:alert(1)", "https://evil.example/app"] {
            gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true, store: store)))
            #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: fallback), "\(store ?? "nil")")
        }
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true)))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: URL(string: "https://apps.apple.com/app/id1")), "Gana la del servidor")
        #expect(gate.storeHint == "Busca «Amistad» en la App Store y actualízala.")

        let recommended = self.gate(fallbackStoreURL: fallback)
        recommended.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(recommended: true, store: nil)))
        #expect(recommended.recommendation?.storeURL == fallback)
    }

    @Test func theBannerSaysWhatEachAppPassesIn() {
        let gate = ServiceGateViewModel(
            check: { open }, reminders: reminders, maintenanceBanner: "En mantenimiento: sigue escaneando.", updateBanner: "Actualiza la app."
        )
        #expect(gate.bannerText(.maintenance(message: "x")) == "En mantenimiento: sigue escaneando.")
        #expect(gate.bannerText(.updateRequired(message: "x", storeURL: URL(string: "https://apps.apple.com/app/id1"))) == "Actualiza la app.")
        #expect(gate.bannerText(.updateRequired(message: "x", storeURL: nil)) == "Actualiza la app. Busca «la app» en la App Store y actualízala.",
                "Sin enlace a la tienda, dónde buscarla")
    }

    @Test func aRecommendedVersionIsANoticeThatComesBackAfterItsDays() {
        let gate = gate()
        let status = ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(recommended: true, remindAfterDays: 3))
        gate.received(status)
        #expect(gate.block == nil, "Recomendada: no tapa")
        #expect(gate.recommendation?.message == "Ya salió la 2")

        gate.dismissRecommendation()
        #expect(gate.recommendation == nil)
        clock.advance(days: 2)
        gate.received(status)
        #expect(gate.recommendation == nil, "Pospuesta: no vuelve antes de sus días")
        clock.advance(days: 1)
        gate.received(status)
        #expect(gate.recommendation != nil)
    }

    @Test func withZeroDaysAPostponedVersionDoesNotComeBack() {
        let gate = gate()
        let status = ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(recommended: true, remindAfterDays: 0))
        gate.received(status)
        gate.dismissRecommendation()
        clock.advance(days: 400)
        gate.received(status)
        #expect(gate.recommendation == nil)
    }

    @Test func refreshAsksTheAPIAndKeepsWhatItHadWithoutAnAnswer() async {
        let gate = gate()
        repository.set(ServiceStatus(maintenance: Maintenance(active: true, message: nil), update: nil))
        await gate.refresh()
        #expect(gate.block == .maintenance(message: "Estamos haciendo ajustes. Vuelve en unos minutos."))
        repository.setFailure(URLError(.notConnectedToInternet))
        await gate.refresh()
        #expect(gate.block != nil)
        repository.set(open)
        await gate.refresh()
        #expect(gate.block == nil)
        #expect(!gate.isChecking)
    }

    /// Al destaparse vuelve a pedir la configuración: lo que no se supo mientras estaba tapada (el aviso de versión
    /// recomendada) llega sin esperar a la siguiente.
    @Test func whenItUncoversItAsksForTheConfigurationAgain() async {
        let gate = gate()
        repository.set(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(recommended: true)))
        gate.observed(answer(maintenance, sent: 1))
        #expect(gate.recommendation == nil)
        gate.observed(answer(nil, sent: 2))
        #expect(gate.block == nil)
        await gate.reopenRefresh?.value
        #expect(checks.count == 1)
        #expect(gate.recommendation?.message == "Ya salió la 2")

        // Si la destapó la configuración misma, ya está al día: no vuelve a preguntar.
        let byConfig = self.gate()
        byConfig.received(maintenanceStatus)
        byConfig.received(open)
        #expect(byConfig.reopenRefresh == nil)
        #expect(checks.count == 1)
    }

    /// Con la app tapada no hay aviso de versión recomendada; al destaparse vuelve el que había.
    @Test func theRecommendationIsNotShownWhileCovered() {
        let gate = gate()
        let status = ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(recommended: true))
        repository.set(status)
        gate.received(status)
        #expect(gate.recommendation != nil)
        gate.observed(answer(maintenance, sent: 1))
        #expect(gate.recommendation == nil)
        #expect(gate.presentation(keepsWorking: true) == .banner(.maintenance(message: "Volvemos a las 8")))
        #expect(gate.recommendation == nil, "Tampoco con el aviso arriba")
        gate.observed(answer(AppError(.updateRequired, code: "update_required"), sent: 2))
        #expect(gate.recommendation == nil)
        gate.observed(answer(nil, sent: 3))
        #expect(gate.recommendation?.version == "2.0.0")
    }

    /// Una configuración que tapa no trae aviso de recomendada, ni para después de destaparse.
    @Test func aConfigurationThatCoversBringsNoRecommendation() {
        for status in [
            ServiceStatus(maintenance: Maintenance(active: true, message: nil), update: update(recommended: true)),
            ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true, recommended: true)),
        ] {
            let gate = gate()
            gate.received(status)
            #expect(gate.block != nil)
            gate.observed(answer(nil, sent: 1))
            #expect(gate.block == nil)
            #expect(gate.recommendation == nil, "\(status)")
        }
    }

    /// Una pregunta a la vez: «Reintentar» mientras se pregunta no manda otra.
    @Test func onlyOneQuestionAtATime() async {
        let answers = Gate<ServiceStatus>()
        let gate = ServiceGateViewModel(
            check: { [checks] in
                checks.count += 1
                return try await answers.wait()
            },
            reminders: reminders
        )
        let first = Task { await gate.refresh() }
        await answers.requested()
        #expect(gate.isChecking)
        await gate.refresh()
        #expect(checks.count == 1)
        await answers.answer(maintenanceStatus)
        await first.value
        #expect(!gate.isChecking)
        #expect(gate.block == .maintenance(message: "Ajustes"))
        let second = Task { await gate.refresh() }
        await answers.requested()
        #expect(checks.count == 2, "Ya contestó: la siguiente sí sale")
        await answers.answer(open)
        await second.value
        #expect(gate.block == nil)
    }

    /// Con el mantenimiento a la vista vuelve a preguntar cada minuto, hasta que termina.
    @Test func duringMaintenanceItAsksAgainEveryMinuteUntilItEnds() async {
        let waits = Waits(allowed: 10) { [repository] count in
            if count == 3 { repository.set(open) }
        }
        let gate = gate(wait: { try waits.wait($0) })
        repository.set(maintenanceStatus)
        await gate.refresh()
        await gate.keepChecking()
        #expect(waits.all == Array(repeating: .seconds(60), count: 3))
        #expect(checks.count == 4)
        #expect(gate.block == nil)
        #expect(reopened.count == 1)
    }

    /// Deja de preguntar cuando la espera se cancela (la pantalla dejó de verse), y no pregunta con otra cosa tapando.
    @Test func itStopsAskingWhenTheWaitIsCancelledAndOnlyAsksDuringMaintenance() async {
        let waits = Waits(allowed: 2)
        let gate = gate(wait: { try waits.wait($0) })
        repository.set(maintenanceStatus)
        await gate.refresh()
        await gate.keepChecking()
        #expect(waits.all.count == 3, "La tercera se canceló")
        #expect(checks.count == 3)
        #expect(gate.block != nil)

        let required = self.gate(wait: { try waits.wait($0) })
        required.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true)))
        await required.keepChecking()
        #expect(waits.all.count == 3, "Con versión obligatoria no se pregunta sola: se espera «Ya actualicé»")
        let uncovered = self.gate(wait: { try waits.wait($0) })
        await uncovered.keepChecking()
        #expect(waits.all.count == 3)
        #expect(checks.count == 3)
    }

    /// Con la app tapada y boletos guardados de la cuenta con sesión, se ofrecen; al elegirlos se presentan encima de
    /// la compuerta, que sigue tapando lo demás y sigue ahí al cerrarlos.
    @Test func withTheAppCoveredItOffersTheSavedTickets() async {
        let gate = gate(savedTickets: { true })
        await gate.checkSavedTickets()
        #expect(!gate.offersSavedTickets, "Destapada no hay nada que ofrecer")
        gate.showSavedTickets()
        #expect(!gate.isShowingSavedTickets)

        gate.observed(answer(maintenance, sent: 1))
        await gate.checkSavedTickets()
        #expect(gate.offersSavedTickets)
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Volvemos a las 8")))
        gate.showSavedTickets()
        #expect(gate.isShowingSavedTickets)
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Volvemos a las 8")), "Lo demás sigue tapado")
        // Cambia lo que tapa mientras se ven: sigue tapando, con lo nuevo.
        gate.observed(answer(AppError(.updateRequired, code: "update_required"), sent: 2))
        #expect(gate.presentation(keepsWorking: false) == .cover(.updateRequired(message: "Actualiza la app para continuar.", storeURL: nil)))
        gate.closeSavedTickets()
        #expect(!gate.isShowingSavedTickets)
        #expect(gate.block != nil, "Al cerrarlos, la compuerta sigue ahí")

        gate.showSavedTickets()
        gate.observed(answer(nil, sent: 3))
        #expect(!gate.offersSavedTickets)
        #expect(!gate.isShowingSavedTickets, "Al destaparse se cierran")
        // La siguiente vez no se ofrecen hasta volver a revisar.
        gate.observed(answer(maintenance, sent: 4))
        gate.showSavedTickets()
        #expect(!gate.isShowingSavedTickets)
    }

    @Test func withoutSavedTicketsThereIsNothingToOffer() async {
        let gate = gate(savedTickets: { false })
        gate.observed(answer(maintenance, sent: 1))
        await gate.checkSavedTickets()
        #expect(!gate.offersSavedTickets)
        gate.showSavedTickets()
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Volvemos a las 8")))
    }

    /// Se destapó mientras se revisaban los boletos guardados: ya no se ofrecen.
    @Test func ifItUncoversWhileCheckingTheTicketsAreNotOffered() async {
        let saved = Gate<Bool>()
        let gate = gate(savedTickets: { (try? await saved.wait()) ?? false })
        gate.observed(answer(maintenance, sent: 1))
        let checking = Task { await gate.checkSavedTickets() }
        await saved.requested()
        gate.observed(answer(nil, sent: 2))
        await saved.answer(true)
        await checking.value
        #expect(!gate.offersSavedTickets)
    }

    @Test func theOperationAsksOnlyForMaintenanceAndVersion() async throws {
        let api = RecordingAPI(responding: try sample("ServiceStatus.full"), app: .servidores)
        let status = try await AccountFeature.liveServiceStatus(api: api.client).serviceStatus()
        let request = try #require(api.requests.first)
        #expect(request.operationName == "ServiceStatus")
        #expect(request.variables == [:])
        #expect(request.header("X-App") == "servidores")
        #expect(status.maintenance.active)
        #expect(status.update?.required == true)
        // La tienda solo es de Apple: el ejemplo del schema (`example.org`) no se abre.
        #expect(status.update?.storeUrl == "https://example.org/appupdate/storeUrl")
        #expect(status.update?.storeLink == nil)
        #expect(!request.query.contains("features") && !request.query.contains("settings") && !request.query.contains("home"))
        // Servidores no tiene otra configuración: el aviso de privacidad del panel llega por aquí.
        #expect(status.texts == LegalTexts(privacyUrl: "https://example.org/legaltexts/privacyUrl", termsUrl: "https://example.org/legaltexts/termsUrl"))
        #expect(status.requestOrder == 1, "Con el orden de su petición, el mismo de su señal")

        let minimal = RecordingAPI(responding: try sample("ServiceStatus.minimal"))
        let none = try await AccountFeature.liveServiceStatus(api: minimal.client).serviceStatus()
        #expect(none.update == nil)
    }

    @Test func theGateKeepsTheLegalTextsOfTheLastConfiguration() {
        let gate = gate()
        #expect(gate.texts == nil)
        let texts = LegalTexts(privacyUrl: "https://panel.org/privacidad", termsUrl: nil)
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: nil, texts: texts))
        #expect(gate.texts == texts)
        gate.received(open)
        #expect(gate.texts == texts, "Una configuración sin textos no borra los que llegaron")
    }

    @Test func aPostponedVersionIsRememberedOnThePhone() throws {
        let defaults = try #require(UserDefaults(suiteName: "update-\(UUID().uuidString)"))
        let reminders = DefaultsUpdateReminders(defaults: defaults)
        let date = Date(timeIntervalSince1970: 1_800_000_000.123)
        reminders.dismiss(version: "2.0.0", at: date)
        #expect(reminders.dismissedAt(version: "2.0.0")?.timeIntervalSince1970 == 1_800_000_000.123)
        #expect(reminders.dismissedAt(version: "2.1.0") == nil, "Otra versión vuelve a avisar")
    }
}

/// Lo que el cliente avisa de las compuertas, en orden.
private final class SignalLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [GateSignal] = []

    func add(_ signal: GateSignal) {
        lock.withLock { recorded.append(signal) }
    }

    var all: [GateSignal] {
        lock.withLock { recorded }
    }
}

/// Una hora que la prueba mueve.
@MainActor
private final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    func advance(days: Int) {
        now = now.addingTimeInterval(TimeInterval(days) * 86_400)
    }
}

@MainActor
private final class Counter {
    var count = 0
}

/// Las esperas entre preguntas durante el mantenimiento: anota cada una, avisa cuántas van (`then`) y, pasadas
/// `allowed`, se cancela (como cuando la pantalla deja de verse).
private final class Waits: @unchecked Sendable {
    private let lock = NSLock()
    private var durations: [Duration] = []
    private let allowed: Int
    private let then: @Sendable (Int) -> Void

    init(allowed: Int, then: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.allowed = allowed
        self.then = then
    }

    func wait(_ duration: Duration) throws {
        let count = lock.withLock {
            durations.append(duration)
            return durations.count
        }
        guard count <= allowed else { throw CancellationError() }
        then(count)
    }

    var all: [Duration] {
        lock.withLock { durations }
    }
}
