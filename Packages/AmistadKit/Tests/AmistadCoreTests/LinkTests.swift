import Foundation
import Testing
@testable import AmistadCore

@Suite("Enlaces de notificaciones y del sitio")
struct LinkTests {
    private let site = URL(string: "https://somosamistad.org")!

    @Test func readsANotification() throws {
        let destination = try #require(PushDestination(userInfo: [
            "type": "event_reminder",
            "id": "ev_1",
            "link": "https://somosamistad.org/eventos/ev_1",
        ]))
        #expect(destination.kind == .eventReminder)
        #expect(destination.refId == "ev_1")
        #expect(destination.link?.absoluteString == "https://somosamistad.org/eventos/ev_1")
        #expect(destination.id == "event_reminder:ev_1")

        #expect(PushDestination(userInfo: ["type": "algo_nuevo", "id": "x"])?.kind == .unknown)
        #expect(PushDestination(userInfo: ["type": "announcement"]) == nil)
    }

    @Test func recognizesSitePages() {
        #expect(SiteLink(URL(string: "https://somosamistad.org/a/an_1")!, site: site) == .announcement(id: "an_1"))
        // Las formas que manda la API (`PublicLinksService`).
        #expect(SiteLink(URL(string: "https://somosamistad.org/eventos/ev_1")!, site: site) == .event(id: "ev_1"))
        #expect(SiteLink(URL(string: "https://somosamistad.org/registros/r_1")!, site: site) == .registration(id: "r_1"))
        #expect(SiteLink(URL(string: "https://somosamistad.org/boleto/tok_1")!, site: site) == .sharedTicket(token: "tok_1"))
        // La forma corta de un evento que la app ya leía.
        #expect(SiteLink(URL(string: "https://www.somosamistad.org/e/ev_1")!, site: site) == .event(id: "ev_1"))
        #expect(SiteLink(URL(string: "https://somosamistad.org/dar")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://otro.org/a/an_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/a/an_1/extra")!, site: site) == nil)
        // Las de Servidores (`PublicLinksService.staffEvent`): las lee Servidores, no Amistad.
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores/eventos/ev_1")!, site: site) == .staffEvent(id: "ev_1"))
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores")!, site: site) == .staffHome)
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores/eventos")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores/ev_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores/otra/ev_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/servidores/eventos/ev_1/extra")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://otro.org/servidores/eventos/ev_1")!, site: site) == nil)
        // Otras páginas del sitio que la app todavía no tiene.
        #expect(SiteLink(URL(string: "https://somosamistad.org/registro/token")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/boleto")!, site: site) == nil)
    }

    @Test func recognizesFamilyPages() {
        // `PublicLinksService.family()` y `familyInvitation(token)`.
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia")!, site: site) == .family)
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia/invitacion/tok_1")!, site: site)
            == .familyInvitation(token: "tok_1"))
        #expect(SiteLink(URL(string: "https://www.somosamistad.org/familia/invitacion/tok_1")!, site: site)
            == .familyInvitation(token: "tok_1"))
        // Otras formas no son una invitación.
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia/invitacion")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia/otra/tok_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia/tok_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/familia/invitacion/tok_1/extra")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/invitacion/familia/tok_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://otro.org/familia/invitacion/tok_1")!, site: site) == nil)
    }

    @Test func whatALinkOpens() {
        func target(_ path: String, signedIn: Bool = true) -> LinkTarget {
            LinkTarget(url: URL(string: "https://somosamistad.org\(path)")!, site: site, isSignedIn: signedIn)
        }
        #expect(target("/a/an_1") == .announcement(id: "an_1"))
        #expect(target("/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("/eventos/ev_1", signedIn: false) == .event(id: "ev_1"), "Un evento es público")
        #expect(target("/registros/r_1") == .registration(id: "r_1"))
        #expect(target("/registros/r_1", signedIn: false) == .web(URL(string: "https://somosamistad.org/registros/r_1")!),
                "Sin sesión, mi registro se ve en el sitio")
        #expect(target("/boleto/tok_1", signedIn: false) == .sharedTicket(token: "tok_1"), "Un boleto compartido se ve sin sesión")
        #expect(target("/servidores/eventos/ev_1") == .web(URL(string: "https://somosamistad.org/servidores/eventos/ev_1")!),
                "Lo de Servidores no se abre en Amistad")
        #expect(target("/servidores") == .web(URL(string: "https://somosamistad.org/servidores")!))
        #expect(target("/dar") == .web(URL(string: "https://somosamistad.org/dar")!))
        // Una invitación a una familia se ve sin sesión (aceptarla pide entrar); mi familia, solo con sesión.
        #expect(target("/familia/invitacion/tok_1", signedIn: false) == .familyInvitation(token: "tok_1"))
        #expect(target("/familia/invitacion/tok_1") == .familyInvitation(token: "tok_1"))
        #expect(target("/familia") == .family)
        #expect(target("/familia", signedIn: false) == .web(URL(string: "https://somosamistad.org/familia")!),
                "Sin sesión, mi familia se ve en el sitio")
    }

    @Test func whereItOpens() {
        // Lo que puede pedir «Iniciar sesión» y seguir solo, en la pila de Inicio (sin hoja de la raíz encima).
        #expect(LinkTarget.event(id: "ev_1").placement == .home)
        #expect(LinkTarget.registration(id: "r_1").placement == .home)
        #expect(LinkTarget.sharedTicket(token: "tok_1").placement == .home)
        // Aceptar una invitación pide entrar y sigue sola: también en Inicio.
        #expect(LinkTarget.familyInvitation(token: "tok_1").placement == .home)
        #expect(LinkTarget.family.placement == .home)
        // Un aviso, en su hoja; lo demás, en el navegador.
        #expect(LinkTarget.announcement(id: "an_1").placement == .sheet)
        #expect(LinkTarget.web(URL(string: "https://somosamistad.org/dar")!).placement == .browser)
    }

    @Test func whatANotificationOpens() {
        func push(_ kind: PushDestination.Kind, _ link: String?) -> PushDestination {
            PushDestination(kind: kind, refId: "x_1", link: link.flatMap(URL.init(string:)))
        }
        #expect(LinkTarget(push: push(.announcement, nil), site: site, isSignedIn: false) == .announcement(id: "x_1"))
        #expect(LinkTarget(push: push(.eventReminder, "https://somosamistad.org/eventos/ev_1"), site: site, isSignedIn: true)
            == .event(id: "ev_1"))
        #expect(LinkTarget(push: push(.eventChange, "https://somosamistad.org/eventos/ev_1"), site: site, isSignedIn: false)
            == .event(id: "ev_1"))
        #expect(LinkTarget(push: push(.registrationUpdate, "https://somosamistad.org/registros/r_1"), site: site, isSignedIn: true)
            == .registration(id: "r_1"))
        #expect(LinkTarget(push: push(.registrationUpdate, "https://somosamistad.org/registros/r_1"), site: site, isSignedIn: false)
            == .web(URL(string: "https://somosamistad.org/registros/r_1")!))
        // Las de familia («se unió», «salió») llevan a «Mi familia» con sesión; sin ella, al sitio.
        #expect(LinkTarget(push: push(.family, "https://somosamistad.org/familia"), site: site, isSignedIn: true) == .family)
        #expect(LinkTarget(push: push(.family, "https://somosamistad.org/familia"), site: site, isSignedIn: false)
            == .web(URL(string: "https://somosamistad.org/familia")!))
        #expect(LinkTarget(push: push(.eventReminder, nil), site: site, isSignedIn: true) == nil, "Sin enlace no hay nada que abrir")
    }

    @Test func theNoticeOfACancelledSessionLeadsToTheRegistration() throws {
        // Lo que guardó la API local al cancelar una función (paso 9b): su texto propio («Se canceló tu función de Obra
        // de prueba; te devolvemos lo que hayas pagado») va en la notificación; `data` lleva al registro.
        let id = "01a25b6c-48cf-704d-bcae-83d8d13381de"
        let push = try #require(PushDestination(userInfo: [
            "type": "registration_update", "id": id, "link": "https://somosamistad.org/registros/\(id)",
            "title": "Se canceló tu función de Obra de prueba; te devolvemos lo que hayas pagado",
        ]))
        #expect(push.kind == .registrationUpdate)
        #expect(LinkTarget(push: push, site: site, isSignedIn: true) == .registration(id: id))
        #expect(LinkTarget(push: push, site: site, isSignedIn: true)?.placement == .home)
    }

    @Test func whatServidoresOpens() {
        func target(_ address: String) -> StaffLinkTarget {
            StaffLinkTarget(url: URL(string: address)!, site: site)
        }
        #expect(target("https://somosamistad.org/servidores/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("https://www.somosamistad.org/servidores/eventos/ev_1") == .event(id: "ev_1"))
        #expect(target("https://somosamistad.org/servidores") == .home)
        // Lo que Servidores no tiene (un evento de Amistad, otra página, otro sitio) se abre en el navegador.
        #expect(target("https://somosamistad.org/eventos/ev_1") == .web(URL(string: "https://somosamistad.org/eventos/ev_1")!))
        #expect(target("https://somosamistad.org/familia") == .web(URL(string: "https://somosamistad.org/familia")!))
        #expect(target("https://otro.org/servidores/eventos/ev_1") == .web(URL(string: "https://otro.org/servidores/eventos/ev_1")!))

        // Las notificaciones de Servidores (`type: 'staff'`): permisos que cambiaron, una solicitud aprobada.
        let push = PushDestination(userInfo: [
            "type": "staff", "id": "ev_1", "link": "https://somosamistad.org/servidores/eventos/ev_1",
        ])
        #expect(push?.kind == .staff)
        #expect(push.flatMap { StaffLinkTarget(push: $0, site: site) } == .event(id: "ev_1"))
        #expect(StaffLinkTarget(push: PushDestination(kind: .staff, refId: "x", link: URL(string: "https://somosamistad.org/servidores")), site: site)
            == .home)
        #expect(StaffLinkTarget(push: PushDestination(kind: .staff, refId: "x", link: nil), site: site) == nil, "Sin enlace no hay nada que abrir")
    }

    @Test func webURLOnlyAcceptsAddresses() {
        #expect(webURL(nil) == nil)
        #expect(webURL("") == nil)
        #expect(webURL("no es una dirección") == nil)
        #expect(webURL("https://somosamistad.org")?.host == "somosamistad.org")
    }
}
