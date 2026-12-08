// Generado por scripts/generate_tokens.py a partir de Design/tokens.json.
// No editar a mano: cambia el design system, copia su tokens.json y vuelve a generar.

import SwiftUI

/// Colores de un tema. `Palette.amistad` es la app de la iglesia; `Palette.servidores`, la de la entrada.
public struct Palette: Sendable {
    /// Fondo de toda pantalla y de las hojas inferiores. Crema en Amistad; casi negro en Servidores, para escanear en la entrada con poca luz.
    public let bg: Color
    /// Tarjetas, filas de lista y campos, siempre sobre `bg`.
    public let surface: Color
    /// Botones de icono, mosaicos de fecha, avatares sin color, el campo de búsqueda, el fondo del mapa y las líneas que separan filas dentro de una tarjeta.
    public let surfaceTile: Color
    /// Contorno de tarjetas y chips sin elegir, línea superior de la barra inferior, riel de las barras de avance y fondo de un botón deshabilitado. Decorativo: nunca es lo único que separa dos cosas.
    public let border: Color
    /// Contorno de campos y de casillas sin marcar, y riel del interruptor apagado. Cumple 3:1 sobre `bg` y `surface` en los dos temas.
    public let borderStrong: Color
    /// Texto principal e iconos sobre `bg`, `surface` y `surface-tile`.
    public let ink: Color
    /// Texto secundario, etiquetas en mono, marcadores de campo y chevrons, sobre `bg`, `surface`, `surface-tile` y `border`.
    public let inkMuted: Color
    /// Azul de marca como relleno: botón principal, interruptor encendido, casilla marcada, avatar propio y pin del mapa. Lleva `on-brand` encima.
    public let brand: Color
    /// Texto e iconos sobre `brand`, `success` y los colores de grupo; perilla del interruptor.
    public let onBrand: Color
    /// Azul de marca como texto: enlaces (Ver todos, Editar), etiqueta del chip elegido, icono del aviso informativo, punto de sin leer y anillo de foco, sobre `bg`, `surface` y `brand-tint`.
    public let brandText: Color
    /// Tinte de los controles del sistema: pestaña elegida, botones de la barra, botones sin estilo e indicadores de carga, sobre `bg` y `surface`. En Servidores es `brand-text`: el azul de relleno no se lee sobre el fondo oscuro.
    public let tint: Color
    /// Fondo del chip de opción elegido, del aviso informativo, de la zona aproximada en el mapa y de la píldora de acción dentro de una fila (Invitar).
    public let brandTint: Color
    /// Rojo de marca, escaso: botón Ver en vivo, etiquetas Nuevo, Aviso y Cambio, y el punto de avisos sin leer. Nunca significa error.
    public let accent: Color
    /// Texto sobre `accent`.
    public let onAccent: Color
    /// Relleno de resultado correcto en Servidores: sello de pase válido, casilla de entrega marcada y botón Registrar llegada. Lleva `on-brand` encima.
    public let success: Color
    /// Fondo de etiquetas de estado favorable: Sin costo, Precio de hoy, Lista descargada.
    public let successTint: Color
    /// Texto e icono sobre `success-tint`.
    public let successText: Color
    /// Fondo de etiquetas de atención: pago pendiente, boleto ya usado, evento lleno.
    public let warningTint: Color
    /// Texto e icono sobre `warning-tint`, y los errores de un campo y las acciones destructivas sobre `bg` y `surface`. Un valor por tema: el café de Amistad no se lee sobre el fondo oscuro de Servidores. Acompáñalo siempre de palabras; el color solo no avisa.
    public let warningText: Color
    /// Riel del interruptor encendido, en los dos temas, con la perilla `on-brand` encima. Desde un solo lugar (`amistadSwitch()`): el tinte de Servidores (`tint`, claro) dejaba la perilla blanca sin contraste.
    public let switchOn: Color
    /// Fondo opaco del veredicto «Pasa» del escáner, a pantalla completa encima de la cámara. Propio: no cambia con los tintes.
    public let doorPass: Color
    /// Texto e iconos sobre `door-pass`.
    public let onDoorPass: Color
    /// Fondo opaco del veredicto de atención del escáner («Ya entró», «Falta pagar», «No se puede comprobar»). Opaco a propósito: va encima de la cámara y se lee a un brazo de distancia.
    public let doorCaution: Color
    /// Texto e iconos sobre `door-caution`.
    public let onDoorCaution: Color
    /// Fondo opaco del veredicto «No pasa» del escáner.
    public let doorStop: Color
    /// Texto e iconos sobre `door-stop`.
    public let onDoorStop: Color
    /// Relleno de lo elegido en navegación y filtros: píldora del destino activo en la barra inferior de Android, chip de filtro elegido y día elegido en Servidores.
    public let inverse: Color
    /// Texto e icono sobre `inverse`.
    public let onInverse: Color
    /// Fondo oscuro detrás de fotos y miniaturas mientras cargan, de tarjetas oscuras sin foto y del visor de la cámara.
    public let media: Color
    /// Texto principal sobre `media` y sobre fotos con velo.
    public let onMedia: Color
    /// Texto secundario sobre `media` y sobre fotos con velo.
    public let onMediaMuted: Color
    /// Etiquetas en mono sobre `media`.
    public let onMediaLabel: Color
    /// Velo parejo sobre una miniatura para que el icono de reproducir y las etiquetas se lean.
    public let scrim: Color
    /// Lo que queda de la pantalla detrás de una hoja inferior.
    public let backdrop: Color
    /// Asa de arrastre de la hoja inferior. Decorativa.
    public let handle: Color
    /// Punto dorado que marca a la iglesia en el mapa de grupos. Solo como marca pequeña sobre `inverse`, nunca como texto.
    public let gold: Color
    /// Mosaico de Matrimonios en el estante de Grupos. Lleva `on-brand` encima.
    public let groupMatrimonios: Color
    /// Mosaico de Mujeres en el estante de Grupos. Lleva `on-brand` encima.
    public let groupMujeres: Color
    /// Mosaico de LIFE en el estante de Grupos. Lleva `on-brand` encima.
    public let groupLife: Color
    /// Mosaico de Hombres en el estante de Grupos. Lleva `on-brand` encima.
    public let groupHombres: Color
    /// Mosaico de Kids en el estante de Grupos. Lleva `on-brand` encima.
    public let groupKids: Color
}

public extension Palette {
    static let amistad = Palette(
        bg: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        surface: Color(.sRGB, red: 255 / 255, green: 253 / 255, blue: 249 / 255, opacity: 1),
        surfaceTile: Color(.sRGB, red: 236 / 255, green: 230 / 255, blue: 219 / 255, opacity: 1),
        border: Color(.sRGB, red: 221 / 255, green: 213 / 255, blue: 200 / 255, opacity: 1),
        borderStrong: Color(.sRGB, red: 141 / 255, green: 135 / 255, blue: 124 / 255, opacity: 1),
        ink: Color(.sRGB, red: 28 / 255, green: 26 / 255, blue: 23 / 255, opacity: 1),
        inkMuted: Color(.sRGB, red: 92 / 255, green: 87 / 255, blue: 78 / 255, opacity: 1),
        brand: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        onBrand: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        brandText: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        tint: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        brandTint: Color(.sRGB, red: 238 / 255, green: 241 / 255, blue: 250 / 255, opacity: 1),
        accent: Color(.sRGB, red: 200 / 255, green: 16 / 255, blue: 46 / 255, opacity: 1),
        onAccent: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        success: Color(.sRGB, red: 30 / 255, green: 107 / 255, blue: 69 / 255, opacity: 1),
        successTint: Color(.sRGB, red: 223 / 255, green: 238 / 255, blue: 229 / 255, opacity: 1),
        successText: Color(.sRGB, red: 20 / 255, green: 82 / 255, blue: 47 / 255, opacity: 1),
        warningTint: Color(.sRGB, red: 246 / 255, green: 231 / 255, blue: 200 / 255, opacity: 1),
        warningText: Color(.sRGB, red: 107 / 255, green: 67 / 255, blue: 0 / 255, opacity: 1),
        switchOn: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        doorPass: Color(.sRGB, red: 30 / 255, green: 107 / 255, blue: 69 / 255, opacity: 1),
        onDoorPass: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        doorCaution: Color(.sRGB, red: 246 / 255, green: 231 / 255, blue: 200 / 255, opacity: 1),
        onDoorCaution: Color(.sRGB, red: 107 / 255, green: 67 / 255, blue: 0 / 255, opacity: 1),
        doorStop: Color(.sRGB, red: 200 / 255, green: 16 / 255, blue: 46 / 255, opacity: 1),
        onDoorStop: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        inverse: Color(.sRGB, red: 28 / 255, green: 26 / 255, blue: 23 / 255, opacity: 1),
        onInverse: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        media: Color(.sRGB, red: 35 / 255, green: 32 / 255, blue: 32 / 255, opacity: 1),
        onMedia: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        onMediaMuted: Color(.sRGB, red: 217 / 255, green: 211 / 255, blue: 200 / 255, opacity: 1),
        onMediaLabel: Color(.sRGB, red: 185 / 255, green: 178 / 255, blue: 166 / 255, opacity: 1),
        scrim: Color(.sRGB, red: 20 / 255, green: 18 / 255, blue: 16 / 255, opacity: 0.38),
        backdrop: Color(.sRGB, red: 22 / 255, green: 20 / 255, blue: 18 / 255, opacity: 1),
        handle: Color(.sRGB, red: 207 / 255, green: 198 / 255, blue: 184 / 255, opacity: 1),
        gold: Color(.sRGB, red: 233 / 255, green: 185 / 255, blue: 73 / 255, opacity: 1),
        groupMatrimonios: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        groupMujeres: Color(.sRGB, red: 163 / 255, green: 50 / 255, blue: 74 / 255, opacity: 1),
        groupLife: Color(.sRGB, red: 44 / 255, green: 90 / 255, blue: 69 / 255, opacity: 1),
        groupHombres: Color(.sRGB, red: 110 / 255, green: 74 / 255, blue: 52 / 255, opacity: 1),
        groupKids: Color(.sRGB, red: 138 / 255, green: 93 / 255, blue: 18 / 255, opacity: 1)
    )

    static let servidores = Palette(
        bg: Color(.sRGB, red: 18 / 255, green: 17 / 255, blue: 16 / 255, opacity: 1),
        surface: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 0.1),
        surfaceTile: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 0.14),
        border: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 0.18),
        borderStrong: Color(.sRGB, red: 141 / 255, green: 135 / 255, blue: 124 / 255, opacity: 1),
        ink: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        inkMuted: Color(.sRGB, red: 185 / 255, green: 178 / 255, blue: 166 / 255, opacity: 1),
        brand: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        onBrand: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        brandText: Color(.sRGB, red: 211 / 255, green: 220 / 255, blue: 245 / 255, opacity: 1),
        tint: Color(.sRGB, red: 211 / 255, green: 220 / 255, blue: 245 / 255, opacity: 1),
        brandTint: Color(.sRGB, red: 238 / 255, green: 241 / 255, blue: 250 / 255, opacity: 0.16),
        accent: Color(.sRGB, red: 200 / 255, green: 16 / 255, blue: 46 / 255, opacity: 1),
        onAccent: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        success: Color(.sRGB, red: 30 / 255, green: 107 / 255, blue: 69 / 255, opacity: 1),
        successTint: Color(.sRGB, red: 223 / 255, green: 238 / 255, blue: 229 / 255, opacity: 1),
        successText: Color(.sRGB, red: 20 / 255, green: 82 / 255, blue: 47 / 255, opacity: 1),
        warningTint: Color(.sRGB, red: 242 / 255, green: 196 / 255, blue: 109 / 255, opacity: 0.16),
        warningText: Color(.sRGB, red: 242 / 255, green: 196 / 255, blue: 109 / 255, opacity: 1),
        switchOn: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        doorPass: Color(.sRGB, red: 30 / 255, green: 107 / 255, blue: 69 / 255, opacity: 1),
        onDoorPass: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        doorCaution: Color(.sRGB, red: 246 / 255, green: 231 / 255, blue: 200 / 255, opacity: 1),
        onDoorCaution: Color(.sRGB, red: 107 / 255, green: 67 / 255, blue: 0 / 255, opacity: 1),
        doorStop: Color(.sRGB, red: 200 / 255, green: 16 / 255, blue: 46 / 255, opacity: 1),
        onDoorStop: Color(.sRGB, red: 255 / 255, green: 255 / 255, blue: 255 / 255, opacity: 1),
        inverse: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        onInverse: Color(.sRGB, red: 28 / 255, green: 26 / 255, blue: 23 / 255, opacity: 1),
        media: Color(.sRGB, red: 31 / 255, green: 29 / 255, blue: 27 / 255, opacity: 1),
        onMedia: Color(.sRGB, red: 245 / 255, green: 241 / 255, blue: 234 / 255, opacity: 1),
        onMediaMuted: Color(.sRGB, red: 217 / 255, green: 211 / 255, blue: 200 / 255, opacity: 1),
        onMediaLabel: Color(.sRGB, red: 185 / 255, green: 178 / 255, blue: 166 / 255, opacity: 1),
        scrim: Color(.sRGB, red: 20 / 255, green: 18 / 255, blue: 16 / 255, opacity: 0.38),
        backdrop: Color(.sRGB, red: 22 / 255, green: 20 / 255, blue: 18 / 255, opacity: 1),
        handle: Color(.sRGB, red: 207 / 255, green: 198 / 255, blue: 184 / 255, opacity: 1),
        gold: Color(.sRGB, red: 233 / 255, green: 185 / 255, blue: 73 / 255, opacity: 1),
        groupMatrimonios: Color(.sRGB, red: 35 / 255, green: 63 / 255, blue: 143 / 255, opacity: 1),
        groupMujeres: Color(.sRGB, red: 163 / 255, green: 50 / 255, blue: 74 / 255, opacity: 1),
        groupLife: Color(.sRGB, red: 44 / 255, green: 90 / 255, blue: 69 / 255, opacity: 1),
        groupHombres: Color(.sRGB, red: 110 / 255, green: 74 / 255, blue: 52 / 255, opacity: 1),
        groupKids: Color(.sRGB, red: 138 / 255, green: 93 / 255, blue: 18 / 255, opacity: 1)
    )
}

public enum Space {
    /// Entre una etiqueta y su título; entre el icono y la etiqueta de un destino.
    public static let s4: CGFloat = 4
    /// Entre el nombre de un campo y el campo; entre el campo y su ayuda.
    public static let s6: CGFloat = 6
    /// Entre chips; entre el icono y el texto de un botón.
    public static let s8: CGFloat = 8
    /// Entre tarjetas apiladas de una misma lista.
    public static let s10: CGFloat = 10
    /// Relleno de una tarjeta de fila; entre las piezas de un estante; entre el icono y el texto de una fila.
    public static let s12: CGFloat = 12
    /// Entre los bloques de una pantalla.
    public static let s14: CGFloat = 14
    /// Relleno de una tarjeta de texto.
    public static let s16: CGFloat = 16
    /// Margen lateral de toda pantalla y relleno de la tarjeta destacada.
    public static let s20: CGFloat = 20
    /// Entre secciones de Inicio y debajo del último bloque, sobre el indicador de inicio.
    public static let s28: CGFloat = 28
}

public enum Radius {
    /// Etiquetas de estado y chips informativos.
    public static let sm: CGFloat = 8
    /// Campos, mosaicos de fecha y miniaturas.
    public static let md: CGFloat = 14
    /// Filas sueltas, avisos y mosaicos del estante.
    public static let lg: CGFloat = 18
    /// Tarjetas, listas agrupadas y mapas.
    public static let xl: CGFloat = 22
    /// Tarjeta destacada y esquinas superiores de la hoja inferior.
    public static let xxl: CGFloat = 28
    /// Botones, chips, botones de icono y avatares: siempre con los extremos redondos.
    public static let pill: CGFloat = 999
}

public enum Size {
    /// Alto y ancho mínimos de cualquier cosa que se toca: botón de icono, chip, enlace de acción, fila.
    public static let touchMin: CGFloat = 44
    /// Alto del botón principal al pie de la pantalla o de la hoja.
    public static let buttonHeight: CGFloat = 56
    /// Alto de los botones dentro de una tarjeta destacada.
    public static let buttonHeightMd: CGFloat = 48
    /// Alto de campos de texto, de fecha y de búsqueda, y de una fila de selección compacta.
    public static let fieldHeight: CGFloat = 52
    /// Alto de una fila con avatar y dos líneas.
    public static let rowHeight: CGFloat = 64
    /// Icono de la barra inferior y de un botón de icono, en una caja de 24.
    public static let icon: CGFloat = 22
    /// Círculo con inicial en filas de personas.
    public static let avatar: CGFloat = 40
}

public extension TextStyle {
    /// El dato grande de la tarjeta destacada: el día de la próxima reunión. Uno por pantalla.
    static let display = TextStyle(family: .display, size: 44, weight: .semibold, lineHeight: 1, tracking: -0.03, relativeTo: .largeTitle)
    /// Título grande de una pantalla raíz de la barra inferior.
    static let titleLg = TextStyle(family: .display, size: 34, weight: .semibold, lineHeight: 1.294, tracking: -0.025, relativeTo: .largeTitle)
    /// Título de una hoja inferior o de una pantalla a la que se llega con regreso.
    static let titleMd = TextStyle(family: .display, size: 28, weight: .semibold, lineHeight: 1.1, tracking: -0.025, relativeTo: .title)
    /// Título compacto en el encabezado y totales a pagar.
    static let titleSm = TextStyle(family: .display, size: 22, weight: .semibold, lineHeight: 1.15, tracking: -0.02, relativeTo: .title2)
    /// Encabezado de cada sección de Inicio, junto a Ver todos.
    static let heading = TextStyle(family: .display, size: 20, weight: .semibold, lineHeight: 1.2, tracking: -0.012, relativeTo: .title3)
    /// Nombre dentro de un mosaico o de una tarjeta vertical del estante.
    static let tileTitle = TextStyle(family: .display, size: 17, weight: .semibold, lineHeight: 1.15, tracking: -0.01, relativeTo: .headline)
    /// Etiqueta del botón principal y subtítulo de bloque dentro de una pantalla.
    static let button = TextStyle(family: .sans, size: 16, weight: .semibold, lineHeight: 1.2, tracking: 0, relativeTo: .body)
    /// Título de una tarjeta o fila.
    static let bodyStrong = TextStyle(family: .sans, size: 15.5, weight: .semibold, lineHeight: 1.25, tracking: 0, relativeTo: .body)
    /// Texto corrido y texto dentro de un campo.
    static let body = TextStyle(family: .sans, size: 15, weight: .regular, lineHeight: 1.4, tracking: 0, relativeTo: .body)
    /// Chips, enlaces de acción, botones pequeños y nombre de un campo.
    static let label = TextStyle(family: .sans, size: 14, weight: .semibold, lineHeight: 1.3, tracking: 0, relativeTo: .subheadline)
    /// Descripción dentro de un aviso o de una tarjeta.
    static let callout = TextStyle(family: .sans, size: 14, weight: .regular, lineHeight: 1.4, tracking: 0, relativeTo: .subheadline)
    /// Segunda línea de una fila y ayuda debajo de un campo, en `ink-muted`.
    static let caption = TextStyle(family: .sans, size: 13, weight: .regular, lineHeight: 1.35, tracking: 0, relativeTo: .footnote)
    /// Nota legal o de seguridad al pie de una hoja.
    static let footnote = TextStyle(family: .sans, size: 12, weight: .regular, lineHeight: 1.35, tracking: 0, relativeTo: .caption)
    /// Etiqueta de un destino en la barra inferior. Es el texto más pequeño en Inter.
    static let tab = TextStyle(family: .sans, size: 11.5, weight: .medium, lineHeight: 1.2, tracking: 0, relativeTo: .caption2)
    /// Etiqueta en mayúsculas sobre un título: categoría, fecha, paso. 11px es el mínimo; nunca más chica.
    static let overline = TextStyle(family: .mono, size: 11, weight: .medium, lineHeight: 1.3, tracking: 0.08, relativeTo: .caption2)
}
