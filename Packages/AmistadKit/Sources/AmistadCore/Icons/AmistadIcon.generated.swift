// Generado por scripts/generate_icons.py a partir de Design/Icons/ (los SVG e icons.json).
// No editar a mano: cambia los SVG o icons.json y vuelve a generar.

/// Un icono del juego propio de Amistad (`Design/Icons/`): un caso por icono.
///
/// No depende de SwiftUI: lo guardan el dominio y los view models (`AppError.icon`). Lo dibuja `IconImage`, de
/// `AmistadDesign`, con su conjunto del catálogo: `assetName` es el contorno (sin elegir) y `filledAssetName`, el
/// relleno (elegido o estado), si lo tiene.
public enum AmistadIcon: String, CaseIterable, Sendable {
    /// Inicio: la pestaña de Amistad. Reemplaza a `house`.
    case home = "inicio"
    /// Eventos y fechas: la pestaña, un campo de fecha, el horario de un grupo. Reemplaza a `calendar`.
    case events = "eventos"
    /// Boletos y registros. Reemplaza a `ticket`.
    case tickets = "boletos"
    /// Avisos (el megáfono). Reemplaza a `bell`.
    case announcements = "avisos"
    /// Formularios (panel).
    case forms = "formularios"
    /// Grupos: la pestaña y la lista. Reemplaza a `person.2`.
    case groups = "grupos"
    /// Contenido (panel).
    case content = "contenido"
    /// Mensajes: la pestaña y la lista. Reemplaza a `play.rectangle`.
    case messages = "mensajes"
    /// Una persona: la cuenta, la pestaña Yo, quien dirige un grupo. Reemplaza a `person.crop.circle`, `person` y `person.2`.
    case person = "personas"
    /// Mi familia y sus invitaciones. Reemplaza a `person.2`.
    case family = "familia"
    /// Bitácora (panel).
    case auditLog = "bitacora"
    /// Ajustes (panel).
    case settings = "ajustes"
    /// En vivo.
    case live = "en-vivo"
    /// Escanear boletos. Reemplaza a `qrcode.viewfinder`.
    case scan = "escanear"
    /// Dar (atajo de Inicio).
    case give = "dar"
    /// Soy nuevo (atajo de Inicio).
    case newHere = "soy-nuevo"
    /// Agregar, nuevo. En las filas «Agregar a alguien» y «Agregar a otra persona» el círculo lo pone la fila (IconCircle con aro), no el icono. Reemplaza a `plus.circle` y `plus`.
    case add = "mas"
    /// Cerrar un diálogo o quitar una selección.
    case close = "cerrar"
    /// Listo, guardado, incluido. Reemplaza a `checkmark`.
    case checkmark = "palomita"
    /// Subir de lugar en una lista ordenada.
    case arrowUp = "flecha-arriba"
    /// Bajar de lugar en una lista ordenada.
    case arrowDown = "flecha-abajo"
    /// Regresar (panel).
    case arrowLeft = "flecha-izquierda"
    /// Seguir, ir. Reemplaza a `arrow.right`.
    case arrowRight = "flecha-derecha"
    /// Abrir una sección plegable.
    case chevronDown = "galon-abajo"
    /// Atrás, en un paso de un flujo. Reemplaza a `chevron.left`.
    case chevronLeft = "galon-izquierda"
    /// Lleva a otra pantalla (al final de una fila). Reemplaza a `chevron.right`.
    case chevronRight = "galon-derecha"
    /// Más acciones. Reemplaza a `ellipsis.circle`.
    case ellipsis = "tres-puntos"
    /// Menú; la pestaña Más (sin relleno: elegida usa el mismo dibujo). Reemplaza a `line.3.horizontal`.
    case menu = "menu"
    /// Buscar. Reemplaza a `magnifyingglass`.
    case search = "buscar"
    /// Filtros.
    case filter = "filtrar"
    /// Subir un archivo (foto, imagen).
    case upload = "subir"
    /// Bajar un archivo; actualizar la app. Reemplaza a `arrow.down.app`.
    case download = "descargar"
    /// Compartir. Reemplaza a `square.and.arrow.up`.
    case share = "compartir"
    /// Reintentar, volver a traer.
    case reload = "recargar"
    /// Intercambiar dos elementos.
    case swap = "intercambiar"
    /// Enviar un aviso ahora.
    case send = "enviar"
    /// Cerrar sesión; la sesión terminó. Reemplaza a `person.crop.circle.badge.exclamationmark`.
    case signOut = "salir"
    /// Hecho, confirmado; relleno: elegido. Reemplaza a `checkmark.circle.fill` y `checkmark.circle`.
    case done = "hecho"
    /// Opción sin elegir; al elegirla pasa a hecho con relleno. Reemplaza a `circle`.
    case unselected = "elegir"
    /// Atención, algo salió mal. Reemplaza a `exclamationmark.triangle`.
    case warning = "alerta"
    /// Información. Reemplaza a `info.circle`.
    case info = "informacion"
    /// Error de un dato.
    case error = "error"
    /// Permiso concedido. Reemplaza a `checkmark.shield`.
    case protected = "protegido"
    /// Privado, sin acceso. Reemplaza a `lock`.
    case lock = "candado"
    /// Hora. Reemplaza a `clock`.
    case clock = "reloj"
    /// En espera, pendiente. Reemplaza a `hourglass`.
    case hourglass = "reloj-de-arena"
    /// Oferta vencida (reloj con insignia de equis). Reemplaza a `clock.badge.xmark`.
    case expired = "vencido"
    /// Sin internet. Reemplaza a `wifi.exclamationmark` y `wifi.slash`.
    case offline = "sin-conexion"
    /// Lugar ofrecido (lista de espera). Reemplaza a `star.circle.fill`.
    case star = "estrella"
    /// Función no disponible. Reemplaza a `nosign`.
    case unavailable = "no-disponible"
    /// En mantenimiento. Reemplaza a `wrench.and.screwdriver`.
    case maintenance = "mantenimiento"
    /// Quitar, borrar.
    case trash = "basura"
    /// Solicitud, documento. Reemplaza a `doc.text`.
    case document = "documento"
    /// Bloque de imagen (panel).
    case image = "imagen"
    /// Enlace (el bloque Botón del panel).
    case link = "enlace"
    /// Bloque de título (panel).
    case title = "titulo"
    /// Bloque de texto (panel).
    case text = "texto"
    /// Lugar, dirección. Reemplaza a `mappin.and.ellipse`.
    case place = "lugar"
    /// Llamar; el celular. Reemplaza a `phone`.
    case phone = "telefono"
    /// Correo, invitación (la base de su insignia).
    case envelope = "sobre"
    /// Invitación que ya no sirve. Reemplaza a `envelope.badge`.
    case envelopeBadge = "sobre-insignia"
    /// Notificación del teléfono.
    case bell = "campana"
    /// Ajustes de notificaciones. Reemplaza a `bell.badge`.
    case bellBadge = "campana-insignia"
    /// Efectivo, vender en puerta, pagos. Reemplaza a `banknote`.
    case cash = "billete"
    /// Pase con nombre; acceso de Servidores. Reemplaza a `person.text.rectangle`.
    case credential = "credencial"
    /// Linterna apagada (el botón para prenderla). Reemplaza a `flashlight.off.fill`.
    case flashlight = "linterna"
    /// Linterna prendida. Reemplaza a `flashlight.on.fill`.
    case flashlightOn = "linterna-encendida"
    /// Hoy: la pestaña de Servidores. Reemplaza a `sun.max`.
    case sun = "sol"
    /// Series de mensajes. Reemplaza a `rectangle.stack`.
    case series = "series"
    /// Reproducir (sobre una miniatura). Reemplaza a `play.fill`.
    case play = "reproducir"
    /// Reproducir un episodio o un video. Reemplaza a `play.circle.fill` y `play.circle`.
    case playCircle = "reproducir-circulo"
    /// Bloque de video (panel).
    case video = "video"
    /// Gente nueva, invitar a alguien.
    case addPerson = "persona-mas"
    /// Evento que ya terminó (calendario con insignia de palomita). Reemplaza a `calendar.badge.checkmark`.
    case eventsDone = "eventos-hecho"
    /// Funciones encendidas (panel).
    case toggle = "interruptor"

    /// Si tiene versión rellena (`<nombre>-relleno`). Las señales de interfaz (flechas, más, buscar…) no la
    /// tienen.
    public var hasFill: Bool {
        switch self {
        case .home, .events, .tickets, .announcements, .forms, .groups, .content, .messages, .person, .family, .auditLog,
             .settings, .live, .scan, .give, .newHere, .done, .warning, .info, .error, .protected, .hourglass, .expired,
             .star, .flashlight, .flashlightOn, .sun, .play, .playCircle:
            return true
        case .add, .close, .checkmark, .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .chevronDown, .chevronLeft,
             .chevronRight, .ellipsis, .menu, .search, .filter, .upload, .download, .share, .reload, .swap, .send, .signOut,
             .unselected, .lock, .clock, .offline, .unavailable, .maintenance, .trash, .document, .image, .link, .title,
             .text, .place, .phone, .envelope, .envelopeBadge, .bell, .bellBadge, .cash, .credential, .series, .video,
             .addPerson, .eventsDone, .toggle:
            return false
        }
    }

    /// El conjunto del catálogo con el contorno: el nombre de su SVG en `Design/Icons/`.
    public var assetName: String { rawValue }

    /// El conjunto del catálogo con el relleno; `nil` si no lo tiene.
    public var filledAssetName: String? { hasFill ? rawValue + "-relleno" : nil }
}
