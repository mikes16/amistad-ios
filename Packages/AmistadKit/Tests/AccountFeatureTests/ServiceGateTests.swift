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

@MainActor
@Suite("Mantenimiento y versión: la compuerta de toda la app")
struct ServiceGateTests {
    private let repository = FakeServiceStatusRepository()
    private let reminders = MemoryUpdateReminders()
    private let clock = TestClock()
    private let reopened = Counter()

    private func gate() -> ServiceGateViewModel {
        ServiceGateViewModel(
            check: { [repository] in try await repository.serviceStatus() },
            reminders: reminders,
            now: { [clock] in clock.now },
            reopened: { [reopened] in reopened.count += 1 }
        )
    }

    @Test func maintenanceFromTheAPICoversWithThePanelMessageUntilAnAnswerGetsThrough() {
        let gate = gate()
        gate.observed(AppError(.maintenance, code: "maintenance", serverMessage: "Volvemos a las 8"))
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Volvemos a las 8")))

        // Un error que no es de las compuertas, sin respuesta: sigue tapada.
        gate.observed(AppError(.offline))
        #expect(gate.block != nil)
        #expect(reopened.count == 0)

        gate.observed(nil)
        #expect(gate.presentation(keepsWorking: false) == .none)
        #expect(reopened.count == 1, "Al destaparse, lo pendiente se sube")
        gate.observed(nil)
        #expect(reopened.count == 1)
    }

    @Test func updateRequiredCoversWithTheStore() {
        let gate = gate()
        let store = URL(string: "https://apps.apple.com/app/id1")
        gate.observed(AppError(.updateRequired, code: "update_required", serverMessage: "Ya salió la 2", storeURL: store))
        #expect(gate.presentation(keepsWorking: false) == .cover(.updateRequired(message: "Ya salió la 2", storeURL: store)))
    }

    @Test func workThatMustNotBeCoveredOnlyGetsABanner() {
        let gate = gate()
        gate.observed(AppError(.maintenance, code: "maintenance"))
        #expect(gate.presentation(keepsWorking: true) == .banner(.maintenance(message: "Estamos haciendo ajustes. Vuelve en unos minutos.")))
        #expect(gate.presentation(keepsWorking: false) == .cover(.maintenance(message: "Estamos haciendo ajustes. Vuelve en unos minutos.")))
    }

    @Test func theConfigurationAlsoCoversAndUncovers() {
        let gate = gate()
        gate.received(ServiceStatus(maintenance: Maintenance(active: true, message: LocalizedText(es: "Ajustes")), update: nil))
        #expect(gate.block == .maintenance(message: "Ajustes"))
        gate.received(open)
        #expect(gate.block == nil)
        #expect(reopened.count == 1)

        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true)))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: URL(string: "https://apps.apple.com/app/id1")))
        // Una respuesta que pasa no quita lo que dijo la configuración: solo otra configuración.
        gate.observed(nil)
        #expect(gate.block != nil)
    }

    @Test func aStoreLinkThatIsNotTheWebIsNotOffered() {
        let gate = gate()
        gate.received(ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: update(required: true, store: "javascript:alert(1)")))
        #expect(gate.block == .updateRequired(message: "Ya salió la 2", storeURL: nil))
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

    @Test func theOperationAsksOnlyForMaintenanceAndVersion() async throws {
        let api = RecordingAPI(responding: try sample("ServiceStatus.full"), app: .servidores)
        let status = try await AccountFeature.liveServiceStatus(api: api.client).serviceStatus()
        let request = try #require(api.requests.first)
        #expect(request.operationName == "ServiceStatus")
        #expect(request.variables == [:])
        #expect(request.header("X-App") == "servidores")
        #expect(status.maintenance.active)
        #expect(status.update?.required == true)
        #expect(status.update?.storeLink == URL(string: "https://example.org/appupdate/storeUrl"))
        #expect(!request.query.contains("features") && !request.query.contains("settings") && !request.query.contains("home"))
        // Servidores no tiene otra configuración: el aviso de privacidad del panel llega por aquí.
        #expect(status.texts == LegalTexts(privacyUrl: "https://example.org/legaltexts/privacyUrl", termsUrl: "https://example.org/legaltexts/termsUrl"))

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
