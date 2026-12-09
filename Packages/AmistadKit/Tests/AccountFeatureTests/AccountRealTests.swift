@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// Respuestas reales del backend local (API `main`, en `Responses/Real/`): borrar la cuenta con el código de Apple, lo
/// que se revisa antes y la regla única del celular.
@Suite("Cuenta: respuestas reales del paso 9c")
struct AccountRealTests {
    private func real(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses/Real")))
    }

    @Test func whatIsCheckedBeforeDeletingIsWhatTheAPISays() async throws {
        // Ana tiene un apartado en la cena: la revisión lo ve, y la API, con el código de Apple, se niega igual.
        let checkA = RecordingAPI(responding: try real("AccountDeletionCheck.con-registro"))
        let withPlace = try await AccountFeature.liveRepository(api: checkA.client).deletionCheck()
        #expect(withPlace.blockingRegistrations == 1)
        #expect(withPlace.othersHaveAccount.isEmpty, "Sola en su familia: la API la lista, la app no se cuenta")
        let refused = RecordingAPI(responding: try real("DeleteMe.con-registro-y-codigo"))
        #expect(try await AccountFeature.liveRepository(api: refused.client).deleteMe(appleAuthorizationCode: AppleAuthorizationCode("c0de.de.prueba")) == .blocked(registrations: 1, waitlistEntries: 0))

        // Eli no tiene registros (su lugar en una lista de espera no cuenta para la API: está sola): se borra.
        let checkE = RecordingAPI(responding: try real("AccountDeletionCheck.sin-registros"))
        let free = try await AccountFeature.liveRepository(api: checkE.client).deletionCheck()
        #expect(free.blockingRegistrations == 0)
        let deleted = RecordingAPI(responding: try real("DeleteMe.con-codigo"))
        #expect(try await AccountFeature.liveRepository(api: deleted.client).deleteMe(appleAuthorizationCode: AppleAuthorizationCode("c0de.de.prueba")) == .deleted)
        #expect(deleted.requests.first?.variables == ["appleAuthorizationCode": .string("c0de.de.prueba")])
    }

    @Test func theAppsPhoneRuleIsTheAPIs() async throws {
        // La API rechaza un tabulador por dentro con el mismo texto que la app (`PhoneNumber.problem`), y acepta puntos,
        // que el perfil de antes no aceptaba.
        let tab = "844\t123\t4567"
        #expect(!PhoneNumber.isValid(tab))
        let rejected = RecordingAPI(responding: try real("UpdateMe.celular-con-tabulador"))
        do {
            _ = try await AccountFeature.liveRepository(api: rejected.client).updateMe(ProfileChanges(phone: .set(tab)))
            Issue.record("La API lo rechaza")
        } catch let error as ProfileRejected {
            // Llega junto a su campo, con el mismo texto que la app.
            #expect(error.fields == [.phone: PhoneNumber.problem])
        }

        #expect(PhoneNumber.isValid("844.123.4567"))
        let saved = RecordingAPI(responding: try real("UpdateMe.celular-con-puntos"))
        let me = try await AccountFeature.liveRepository(api: saved.client).updateMe(ProfileChanges(phone: .set("844.123.4567")))
        #expect(me.phone == "844.123.4567")
    }
}
