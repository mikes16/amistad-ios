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
