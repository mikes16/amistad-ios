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

    @Test func theEdgesOfAPanelLink() {
        func url(_ link: String) -> String? { LinkTarget.url(fromLink: link, site: site)?.absoluteString }
        // Sin esquema y sin un servidor que se vea como uno: ante la duda, no hay a dónde ir.
        #expect(url("guia.pdf") == nil)
        #expect(url("foto.JPG") == nil)
        #expect(url("v1.2/notas") == nil, "un número no es dominio")
        #expect(url("v1.20/notas") == nil, "tampoco con dos o más dígitos al final")
        #expect(url("precio.450") == nil)
        // Sin lista de dominios: cualquier etiqueta de letras que no sea una extensión de archivo.
        #expect(url("bit.ly/amistad") == "https://bit.ly/amistad")
        #expect(url("forms.gle/abc") == "https://forms.gle/abc")
        #expect(url("youtu.be/xyz") == "https://youtu.be/xyz")
        #expect(url("www.ejemplo.pdf") == "https://www.ejemplo.pdf", "con www sí es servidor")
        #expect(url("ejemplo.org:8080/x") == "https://ejemplo.org:8080/x", "un servidor con puerto")
        #expect(url("tel:+528441234567") == "tel:+528441234567")
        #expect(LinkTarget(link: "HTTPS://SomosAmistad.org/eventos/ev_1", site: site, isSignedIn: true) == .event(id: "ev_1"))
        for link in ["data:text/html,x", "file:///etc/passwd", "amistad://eventos/1", "/eventos/ev 1", "ejemplo.org:http"] {
            #expect(url(link) == nil, "\(link)")
        }
    }

    @Test func giveIsTheSitePageWhateverItsCase() {
        func giving(_ text: String) -> Bool { SiteLink.isGiving(URL(string: text)!, site: site) }
        #expect(giving("https://somosamistad.org/dar"))
        #expect(giving("https://somosamistad.org/Dar"), "con mayúscula")
        #expect(giving("https://www.somosamistad.org/dar/en-linea"))
        #expect(!giving("https://somosamistad.org/darse"))
        #expect(!giving("https://ejemplo.org/dar"), "de otro servidor no es la página de «Dar»")
    }

    @Test func theEdgesOfTheAddressesInAText() {
        func links(_ text: String) -> [String] {
            textParts(text).compactMap { if case .link(_, let url) = $0 { return url.absoluteString } else { return nil } }
        }
        #expect(links("(https://a.org/x)") == ["https://a.org/x"])
        #expect(links("https://es.wikipedia.org/wiki/Saltillo_(Coahuila)") == ["https://es.wikipedia.org/wiki/Saltillo_(Coahuila)"],
                "un paréntesis que es de la dirección se queda")
        #expect(links("(ver https://es.wikipedia.org/wiki/Saltillo_(Coahuila))") == ["https://es.wikipedia.org/wiki/Saltillo_(Coahuila)"])
        #expect(links("escribe a hola@www.ejemplo.org") == [], "un correo no es una dirección web")
        #expect(links("https://a.org/x…") == ["https://a.org/x"])
        // Juntas, las partes forman el texto de nuevo.
        let text = "Uno https://a.org/x. Dos (www.b.org), tres…"
        let rebuilt = textParts(text).map { part -> String in
            switch part {
            case .text(let plain): return plain
            case .link(let shown, _): return shown
            }
        }.joined()
        #expect(rebuilt == text)
    }

    @Test func theStoreIsOnlyApple() {
        #expect(AppUpdate.storeLink("https://apps.apple.com/mx/app/id1") != nil)
        #expect(AppUpdate.storeLink("itms-apps://itunes.apple.com/app/id1") != nil)
        #expect(AppUpdate.storeLink("  https://testflight.apple.com/join/abc ") != nil)
        for text in ["https://", "https:///app", "https://evil.example/app", "https://apple.com.evil.example/app", "https://evilapple.com/app", "javascript:alert(1)"] {
            #expect(AppUpdate.storeLink(text) == nil, "\(text)")
        }
    }
}
