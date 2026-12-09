import Foundation
import Testing
@testable import AccountFeature

/// Qué identidades tiene una cuenta, leídas del usuario de la sesión de Supabase. Los usuarios de `Responses/Supabase/`
/// son respuestas de GoTrue con la forma de Supabase, leídas y vueltas a escribir con el codificador de supabase-swift
/// 2.55.8 (`AuthClient.Configuration.jsonEncoder`), que es lo que codifica `SupabaseAuthenticator`.
@Suite("Cuenta: las identidades de la sesión")
struct SessionIdentitiesTests {
    private let appleId = "001234.5d1e7a9c0b2f4e6a8c1d3f5b7e9a0c2d.1234"

    private func user(_ name: String) throws -> AccountIdentities {
        let url = try #require(Bundle.module.url(forResource: "User.\(name)", withExtension: "json", subdirectory: "Responses/Supabase"))
        return AccountFeature.identities(ofSessionUser: try Data(contentsOf: url))
    }

    private func read(_ json: String) -> AccountIdentities {
        AccountFeature.identities(ofSessionUser: Data(json.utf8))
    }

    @Test func onlyApple() throws {
        let identities = try user("solo-apple")
        #expect(identities.providers == [.apple])
        #expect(identities.hasApple)
        #expect(identities.appleUserIds == [appleId])
        #expect(identities.isAppleAccount(appleId))
    }

    @Test func onlyGoogle() throws {
        let identities = try user("solo-google")
        #expect(identities.providers == [.google])
        #expect(!identities.hasApple, "Borrar no pide nada a Apple")
        #expect(identities.appleUserIds.isEmpty)
    }

    @Test func bothEvenIfItWasCreatedWithGoogle() throws {
        let identities = try user("las-dos")
        #expect(identities.providers == [.apple, .google])
        #expect(identities.hasApple)
        #expect(identities.isAppleAccount(appleId))
        #expect(!identities.isAppleAccount("109876543210987654321"), "El de Google no es un Apple ID")
    }

    @Test func withoutIdentitiesAppleStillCountsButItsAppleIDIsUnknown() throws {
        let identities = try user("sin-identities")
        #expect(identities.hasApple, "`app_metadata` lo dice")
        #expect(identities.appleUserIds.isEmpty)
        #expect(!identities.isAppleAccount(appleId), "Sin el identificador no se puede saber: no")
        #expect(!identities.isAppleAccount(""))
    }

    @Test func unknownProvidersAreIgnored() throws {
        let identities = try user("otros-proveedores")
        #expect(identities.providers.isEmpty)
        #expect(identities.appleUserIds.isEmpty)
    }

    @Test func whatIsNotUnderstoodIsIgnoredWithoutLosingTheRest() {
        #expect(read("no es JSON") == .none)
        #expect(read("[]") == .none)
        #expect(read(#"{"identities": {"provider": "apple"}, "app_metadata": "apple"}"#) == .none)
        // Una identidad que no se entiende no tira las demás; un proveedor que no es texto, tampoco.
        let mixed = read(#"""
        {"identities": [{"provider": 7}, "apple", {"id": "x"}, {"provider": "apple", "id": 9, "identity_data": {"sub": "sub.1"}}],
         "app_metadata": {"provider": null, "providers": ["google", 3, null]}}
        """#)
        #expect(mixed.providers == [.apple, .google])
        #expect(mixed.appleUserIds == ["sub.1"])
        // Un identificador vacío no cuenta.
        #expect(read(#"{"identities": [{"provider": "apple", "id": "", "identity_data": {"sub": ""}}]}"#).appleUserIds.isEmpty)
    }
}
