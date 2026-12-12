// Generado por scripts/generate_icons.py a partir de Design/Icons/ (los SVG e icons.json).
// No editar a mano: cambia los SVG o icons.json y vuelve a generar.

/// Un icono del juego propio de Amistad (`Design/Icons/`): un caso por icono.
///
/// No depende de SwiftUI: lo guardan el dominio y los view models (`AppError.icon`). Lo dibuja `IconImage`, de
/// `AmistadDesign`, con su conjunto del catálogo: `assetName` es el contorno (sin elegir) y `filledAssetName`, el
/// relleno (elegido o estado), si lo tiene.
public enum AmistadIcon: String, CaseIterable, Sendable {
    /// La pantalla de Inicio; pestaña Inicio. También la casa dentro del marcador del mapa de un grupo (domicilio): no hay icono aparte de casa. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `house` de SF Symbols.
    case home = "inicio"
    /// Eventos, fechas y campos de fecha; pestaña Eventos. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `calendar` de SF Symbols.
    case events = "eventos"
    /// Boletos y registros, Mis eventos. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `ticket` de SF Symbols.
    case tickets = "boletos"
    /// Avisos de la iglesia (megáfono). Megáfono inclinado 12°. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `bell` de SF Symbols.
    case announcements = "avisos"
    /// Formularios e inscripciones. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case forms = "formularios"
    /// Grupos de Amistad; pestaña Grupos. Un techo sobre tres personas, no una casa con gente adentro. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `person.2` de SF Symbols.
    case groups = "grupos"
    /// Contenido y páginas del sitio. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case content = "contenido"
    /// Mensajes en video; pestaña Mensajes. Rehecho después de la tanda 1: la Biblia con el canto de las hojas (variante C). Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `play.rectangle` de SF Symbols.
    case messages = "mensajes"
    /// Una persona, la cuenta; pestaña Yo de Servidores, «Lo dirige» Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `person.crop.circle`, `person` y `person.2` de SF Symbols.
    case person = "personas"
    /// Mi familia e invitaciones a la familia. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `person.2` de SF Symbols.
    case family = "familia"
    /// Bitácora de cambios. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case auditLog = "bitacora"
    /// Ajustes. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case settings = "ajustes"
    /// Transmisión en vivo. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case live = "en-vivo"
    /// Escanear boletos y pases. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel. Equivale a `qrcode.viewfinder` de SF Symbols.
    case scan = "escanear"
    /// Dar. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case give = "dar"
    /// Soy nuevo, primeros pasos. Mano inclinada 12°. Relleno — elegido: el destino actual en la barra inferior o en el menú del panel.
    case newHere = "soy-nuevo"
    /// Agregar, nuevo. En iPhone, en las filas «Agregar a alguien» y «Agregar a otra persona» el círculo lo pone la fila (IconCircle con aro), no el icono. Equivale a `plus.circle` y `plus` de SF Symbols.
    case add = "mas"
    /// Cerrar una hoja o un diálogo; quitar una selección o borrar lo escrito.
    case close = "cerrar"
    /// Listo, guardado, incluido. Equivale a `checkmark` de SF Symbols.
    case checkmark = "palomita"
    /// Subir de lugar en una lista ordenada.
    case arrowUp = "flecha-arriba"
    /// Bajar de lugar.
    case arrowDown = "flecha-abajo"
    /// Regresar en el panel y en el sitio, junto al texto («Volver a eventos»).
    case arrowLeft = "flecha-izquierda"
    /// Seguir, ir: al final de un botón. Equivale a `arrow.right` de SF Symbols.
    case arrowRight = "flecha-derecha"
    /// Abrir una sección plegable.
    case chevronDown = "galon-abajo"
    /// Regresar en las apps (botón del encabezado). Equivale a `chevron.left` de SF Symbols.
    case chevronLeft = "galon-izquierda"
    /// Lleva a otra pantalla. Equivale a `chevron.right` de SF Symbols.
    case chevronRight = "galon-derecha"
    /// Más acciones. Equivale a `ellipsis.circle` de SF Symbols.
    case ellipsis = "tres-puntos"
    /// Menú; pestaña Más. Sin relleno: la pestaña Más elegida usa el mismo dibujo y la distingue el tinte. Equivale a `line.3.horizontal` de SF Symbols.
    case menu = "menu"
    /// Buscar. Equivale a `magnifyingglass` de SF Symbols.
    case search = "buscar"
    /// Filtros.
    case filter = "filtrar"
    /// Subir un archivo o lo pendiente.
    case upload = "subir"
    /// Bajar un archivo o una lista; actualizar la app. Equivale a `arrow.down.app` de SF Symbols.
    case download = "descargar"
    /// Compartir con la hoja del sistema. Equivale a `square.and.arrow.up` de SF Symbols.
    case share = "compartir"
    /// Reintentar, volver a traer.
    case reload = "recargar"
    /// Intercambiar dos elementos.
    case swap = "intercambiar"
    /// Enviar un aviso ahora.
    case send = "enviar"
    /// Cerrar sesión; la sesión terminó. Equivale a `person.crop.circle.badge.exclamationmark` de SF Symbols.
    case signOut = "salir"
    /// Hecho, confirmado. Relleno — lo confirmado o ya registrado; la opción elegida. Equivale a `checkmark.circle.fill` y `checkmark.circle` de SF Symbols.
    case done = "hecho"
    /// Opción sin elegir (elegida pasa a hecho con relleno). Opción sin elegir; la elegida es hecho con relleno. Equivale a `circle` de SF Symbols.
    case unselected = "elegir"
    /// Atención, algo salió mal. Relleno — resultado del escáner. Equivale a `exclamationmark.triangle` de SF Symbols.
    case warning = "alerta"
    /// Información. Relleno — aviso destacado. Equivale a `info.circle` de SF Symbols.
    case info = "informacion"
    /// Error de un dato. Relleno — resultado del escáner.
    case error = "error"
    /// Permiso concedido. Relleno — permiso concedido. Equivale a `checkmark.shield` de SF Symbols.
    case protected = "protegido"
    /// Privado, sin acceso, pago seguro. Equivale a `lock` de SF Symbols.
    case lock = "candado"
    /// Hora. Equivale a `clock` de SF Symbols.
    case clock = "reloj"
    /// En espera, pendiente. Relleno — en la lista de espera. Equivale a `hourglass` de SF Symbols.
    case hourglass = "reloj-de-arena"
    /// Oferta vencida (reloj con insignia de equis). Insignia de equis sobre el reloj. Relleno — en la lista de espera. Equivale a `clock.badge.xmark` de SF Symbols.
    case expired = "vencido"
    /// Sin internet. Equivale a `wifi.exclamationmark` y `wifi.slash` de SF Symbols.
    case offline = "sin-conexion"
    /// Lugar ofrecido en la lista de espera. Relleno — en la lista de espera. Equivale a `star.circle.fill` de SF Symbols.
    case star = "estrella"
    /// Función no disponible. Equivale a `nosign` de SF Symbols.
    case unavailable = "no-disponible"
    /// En mantenimiento. Inclinado 45°. Equivale a `wrench.and.screwdriver` de SF Symbols.
    case maintenance = "mantenimiento"
    /// Quitar, borrar.
    case trash = "basura"
    /// Solicitud, documento. Equivale a `doc.text` de SF Symbols.
    case document = "documento"
    /// Bloque de imagen de una página del sitio.
    case image = "imagen"
    /// Bloque «Botón» de una página del sitio (un enlace).
    case link = "enlace"
    /// Bloque de título de una página del sitio.
    case title = "titulo"
    /// Bloque de texto de una página del sitio.
    case text = "texto"
    /// Lugar, dirección, cómo llegar. Equivale a `mappin.and.ellipse` de SF Symbols.
    case place = "lugar"
    /// Llamar. Inclinado 45°. Equivale a `phone` de SF Symbols.
    case phone = "telefono"
    /// Correo; base de su insignia. No se usa solo: es la base de sobre-insignia.
    case envelope = "sobre"
    /// Invitación que ya no sirve. Insignia sin marca. Equivale a `envelope.badge` de SF Symbols.
    case envelopeBadge = "sobre-insignia"
    /// Notificación del teléfono, recordatorio.
    case bell = "campana"
    /// Elegir qué avisos recibir (ajustes de notificaciones). Insignia sin marca: hay algo nuevo. Equivale a `bell.badge` de SF Symbols.
    case bellBadge = "campana-insignia"
    /// Efectivo, taquilla, pago pendiente. No admite el trazo de 2.25: solo va con 1.75. Equivale a `banknote` de SF Symbols.
    case cash = "billete"
    /// Pase con nombre, gafete; acceso de Servidores. Equivale a `person.text.rectangle` de SF Symbols.
    case credential = "credencial"
    /// Linterna apagada (botón para prenderla). Inclinada 45°; la apagada y la encendida ocupan el mismo lugar. Relleno — botón de la linterna. Equivale a `flashlight.off.fill` de SF Symbols.
    case flashlight = "linterna"
    /// Linterna prendida. Inclinada 45°; la apagada y la encendida ocupan el mismo lugar. Relleno — botón de la linterna. Equivale a `flashlight.on.fill` de SF Symbols.
    case flashlightOn = "linterna-encendida"
    /// Hoy; pestaña de Servidores. Relleno — destino actual (pestaña Hoy). Equivale a `sun.max` de SF Symbols.
    case sun = "sol"
    /// Series de mensajes. Equivale a `rectangle.stack` de SF Symbols.
    case series = "series"
    /// Reproducir, sobre una miniatura. Relleno — sobre una miniatura. Equivale a `play.fill` de SF Symbols.
    case play = "reproducir"
    /// Reproducir un episodio o un video. Relleno — sobre un video. Equivale a `play.circle.fill` y `play.circle` de SF Symbols.
    case playCircle = "reproducir-circulo"
    /// Bloque de video de una página del sitio.
    case video = "video"
    /// Gente nueva; invitar a alguien.
    case addPerson = "persona-mas"
    /// Evento que ya terminó. Insignia de palomita sobre el calendario. Equivale a `calendar.badge.checkmark` de SF Symbols.
    case eventsDone = "eventos-hecho"
    /// Funciones encendidas.
    case toggle = "interruptor"
    /// Quitar uno (contador de la taquilla). Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `minus`.
    case subtract = "menos"
    /// Cancelar un registro («No puedo ir: cancelar registro»). Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `xmark.circle`.
    case cancel = "cancelar"
    /// Abre otra app o el navegador (al final de un botón o enlace). Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `arrow.up.right`.
    case openExternal = "abrir-fuera"
    /// Copiar un enlace o un número. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `doc.on.doc`.
    case copyToClipboard = "copiar"
    /// Ver en pantalla completa (el mapa de un grupo). Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `arrow.up.left.and.arrow.down.right`.
    case fullScreen = "pantalla-completa"
    /// Entrar a un lugar, acceso (pareja de salir).
    case enter = "entrar"
    /// Lista: ver la agenda, inscritos. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `list.bullet`.
    case list = "lista"
    /// El teléfono como aparato: «este teléfono», «¿tienes la app?» (llamar es telefono). El mismo cuerpo que vibrar. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `iphone`.
    case smartphone = "celular"
    /// Vibrar y sonar al escanear. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `iphone.radiowaves.left.and.right`.
    case vibrate = "vibrar"
    /// Pagar con tarjeta de crédito o débito. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `creditcard`.
    case creditCard = "tarjeta"
    /// Cobro con terminal (taquilla).
    case cardTerminal = "terminal"
    /// Dar en persona, en las cajas de la iglesia. La caja de ofrendas con el corazón de dar.
    case offeringBox = "caja"
    /// Libro («El libro del pastor»). Abierto, para no confundirse con mensajes (la Biblia cerrada con el triángulo). Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `book`.
    case book = "libro"
    /// Guardar un mensaje; con relleno, guardado. Relleno — ya guardado. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `bookmark` y `bookmark.fill`.
    case save = "guardar"
    /// Elegir idioma. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `globe`.
    case language = "idioma"
    /// Totales: asistencia y pagos. Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `chart.bar`.
    case chart = "grafica"

    /// Si tiene versión rellena (`<nombre>-relleno`). Las señales de interfaz (flechas, más, buscar…) no la
    /// tienen.
    public var hasFill: Bool {
        switch self {
        case .home, .events, .tickets, .announcements, .forms, .groups, .content, .messages, .person, .family, .auditLog,
             .settings, .live, .scan, .give, .newHere, .done, .warning, .info, .error, .protected, .hourglass, .expired,
             .star, .flashlight, .flashlightOn, .sun, .play, .playCircle, .save:
            return true
        case .add, .close, .checkmark, .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .chevronDown, .chevronLeft,
             .chevronRight, .ellipsis, .menu, .search, .filter, .upload, .download, .share, .reload, .swap, .send, .signOut,
             .unselected, .lock, .clock, .offline, .unavailable, .maintenance, .trash, .document, .image, .link, .title,
             .text, .place, .phone, .envelope, .envelopeBadge, .bell, .bellBadge, .cash, .credential, .series, .video,
             .addPerson, .eventsDone, .toggle, .subtract, .cancel, .openExternal, .copyToClipboard, .fullScreen, .enter,
             .list, .smartphone, .vibrate, .creditCard, .cardTerminal, .offeringBox, .book, .language, .chart:
            return false
        }
    }

    /// El conjunto del catálogo con el contorno: el nombre de su SVG en `Design/Icons/`.
    public var assetName: String { rawValue }

    /// El conjunto del catálogo con el relleno; `nil` si no lo tiene.
    public var filledAssetName: String? { hasFill ? rawValue + "-relleno" : nil }
}
