import Foundation
import Testing
@testable import AmistadCore

/// Las llaves de compilación como las lee la app: vacía, con espacios o con el marcador del ejemplo cuenta como que
/// falta; una dirección cortada por un `//` crudo del `.xcconfig` no es dirección.
@Suite("Las llaves de compilación")
struct BuildSettingTests {
    @Test func anExampleValueOrAnEmptyOneIsMissing() {
        #expect(BuildSetting.value("  pk_test_123 ") == "pk_test_123")
        for missing: Any? in [nil, "", "   ", "<pk_…>", "<llave anon>", "https://<proyecto>.supabase.co", "pk_…", 3] {
            #expect(BuildSetting.value(missing) == nil, "\(String(describing: missing))")
        }
    }

    @Test func aWebAddressNeedsItsServer() {
        #expect(BuildSetting.webURL("https://abc.supabase.co") == URL(string: "https://abc.supabase.co"))
        #expect(BuildSetting.webURL("http://localhost:4000/graphql") != nil, "Debug acepta http")
        for broken in ["https:", "https://", "abc.supabase.co", "ftp://abc.org", "https://<proyecto>.supabase.co"] {
            #expect(BuildSetting.webURL(broken) == nil, "\(broken)")
        }
        #expect(BuildSetting.url("org.somosamistad.amistad://auth-callback") == URL(string: "org.somosamistad.amistad://auth-callback"))
        #expect(BuildSetting.url("auth-callback") == nil)
    }

    @Test func anAddressWrittenButUnreadableIsAnErrorNotAnotherAddress() throws {
        // Un `//` crudo en un `.xcconfig` deja `http:`: la app no debe caer a la API de producción en silencio.
        let broken = BuildSetting.requiredWebURL("http:", key: "AMISTAD_API_URL")
        guard case .failure(let unreadable) = broken else {
            Issue.record("Debía ser un error: \(broken)")
            return
        }
        #expect(unreadable.text == "http:")
        #expect(unreadable.message.hasPrefix("AMISTAD_API_URL no se puede leer: «http:»."))
        #expect(unreadable.message.contains("http:/$()/localhost:4000/graphql"))
        // Sin escribir (o con el marcador del ejemplo): no hay, y la app usa la suya.
        for missing in [nil, "", "  ", "https://<api>/graphql"] as [String?] {
            #expect(try BuildSetting.requiredWebURL(missing, key: "K").get() == nil, "\(String(describing: missing))")
        }
        #expect(try BuildSetting.requiredWebURL("http://localhost:4000/graphql", key: "K").get() == URL(string: "http://localhost:4000/graphql"))
    }
}

/// La carpeta de cada almacén, dentro de `Application Support`.
@Suite("Archivos protegidos: la carpeta de un almacén")
struct SupportDirectoryTests {
    @Test func eachStoreHasItsOwnFolder() {
        let tickets = ProtectedFiles.supportDirectory("Tickets")
        let rosters = ProtectedFiles.supportDirectory("Rosters")
        #expect(tickets.lastPathComponent == "Tickets")
        #expect(rosters.lastPathComponent == "Rosters")
        #expect(tickets.deletingLastPathComponent() == rosters.deletingLastPathComponent())
        #expect(tickets.hasDirectoryPath)
    }
}
