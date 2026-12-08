import Foundation
import Testing
@testable import AmistadCore

/// Los enlaces que se escriben en el panel (atajos de Inicio) y las direcciones dentro de un texto (el cuerpo de un aviso).
@Suite("Enlaces del panel y del texto")
struct PanelLinkTests {
    private let site = URL(string: "https://somosamistad.org")!

    private func target(_ link: String, signedIn: Bool = true) -> LinkTarget? {
        LinkTarget(link: link, site: site, isSignedIn: signedIn)
    }

    @Test func aRouteOfTheAppOpensInTheAppWithOrWithoutSchemeOrSlash() {
        #expect(target("https://somosamistad.org/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("somosamistad.org/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target(" /familia ") == .family)
        #expect(target("/familia", signedIn: false) == .web(URL(string: "https://somosamistad.org/familia")!))
    }

    @Test func anAddressWithoutSchemeOpensWithHttps() {
        #expect(target("ejemplo.org/dar") == .web(URL(string: "https://ejemplo.org/dar")!))
        #expect(target("www.ejemplo.org") == .web(URL(string: "https://www.ejemplo.org")!))
        // Una página del sitio que la app no tiene: el sitio, en el navegador.
        #expect(target("dar?monto=100") == .web(URL(string: "https://somosamistad.org/dar?monto=100")!))
        #expect(target("mailto:hola@somosamistad.org") == .web(URL(string: "mailto:hola@somosamistad.org")!))
    }

    @Test func withNowhereToGoThereIsNoTarget() {
        for link in ["", "   ", "javascript:alert(1)", "https://", "dos palabras", "//ejemplo.org", "ftp://ejemplo.org/x", "localhost:3000"] {
            #expect(target(link) == nil, "\(link)")
        }
    }

    @Test func theAddressesOfATextCanBeTouched() {
        let parts = textParts("Inscríbete en https://somosamistad.org/eventos/1. ¡Te esperamos! (Más en www.ejemplo.org)")
        #expect(parts == [
            .text("Inscríbete en "),
            .link("https://somosamistad.org/eventos/1", URL(string: "https://somosamistad.org/eventos/1")!),
            .text(". ¡Te esperamos! (Más en "),
            .link("www.ejemplo.org", URL(string: "https://www.ejemplo.org")!),
            .text(")"),
        ])
        #expect(textParts("Sin enlaces, solo texto.") == [.text("Sin enlaces, solo texto.")])
        #expect(textParts("") == [])
        // Lo que parece el principio de una dirección dentro de una palabra, o sin servidor, se queda como texto.
        #expect(textParts("xhttps://a.org y https://") == [.text("xhttps://a.org y https://")])
    }
}
