# Iconos de Amistad

El juego propio de iconos de Amistad SLW, aprobado por el dueño: 75 iconos, el mismo para el panel, las apps de iPhone y Android. Esta carpeta es la fuente: un SVG por icono (`<nombre>.svg`, el contorno; `<nombre>-relleno.svg`, el relleno, en los que lo tienen) e `icons.json`, que dice por icono su nombre en el código, qué significa y qué símbolo del sistema reemplaza. Los SVG no se editan aquí: se copian del juego, como `Design/tokens.json`.

Después de cambiar algo:

```sh
python3 scripts/generate_icons.py
```

Escribe el catálogo de imágenes de `AmistadDesign` (`Resources/Icons.xcassets`: un conjunto por SVG, vector conservado, como plantilla), el tipo `AmistadIcon` (`AmistadCore/Icons/AmistadIcon.generated.swift`: un caso por icono) y la tabla de abajo. `scripts/check_icons.py` revisa que nada de eso se aparte de esta carpeta y que ninguna pantalla use un símbolo del sistema fuera de la lista de los que se quedan.

## Las reglas del juego

- **Rejilla de 24, área viva de 20 × 20.** Formas guía: círculo de 20, cuadrado de 18, vertical de 16 × 20 y horizontal de 20 × 16.
- **Trazo de 1.75**, remates y uniones redondos; las rectas caen en píxel entero. En las apps siempre 1.75 (el SVG ya lo trae). Tres dibujos van a 45° (teléfono, llave y linterna) y dos a 12° (el megáfono y la mano).
- **Radios** en la línea media: 3 por fuera, 1 en los detalles y 2 en las esquinas agudas (60° o menos). **Aire** de al menos 1.5 entre piezas sueltas.
- **Un punto es un disco lleno** de 2.25 (la i, el signo de alerta, el wifi); los tres puntos, de 2.5.
- **Contorno = sin elegir; relleno = elegido o estado.** El relleno es la misma silueta, con los detalles abiertos como recortes del grosor del trazo, y se dibuja igual con `evenodd` que con `nonzero`. Las barras de pestañas van en contorno y la pestaña elegida en relleno; las señales de interfaz (flechas, más, buscar, menú…) no tienen relleno.
- **La insignia** (campana, sobre, vencido, evento terminado): un disco de radio 4 con centro en (18, 6), 1.5 de aire con el icono de base, y la marca (palomita o equis) recortada del disco.
- **Color:** solo `currentColor`. El icono toma el color de quien lo usa; el estado lo dice el relleno, no el color.
- **Archivos:** SVG de 24 × 24 con comillas dobles, solo figuras simples (`path`, `circle`…) con sus atributos de geometría y de pintura; sin `transform`, `style`, `opacity`, `id`, grupos ni imágenes. El generador lo revisa y no escribe nada si uno no cumple.

## En las apps de iPhone

- Una pantalla pide un icono por su caso, nunca por un nombre de archivo: `IconImage(.events)`, `Label("Compartir", icon: .share)`, `IconImage(.done, filled: true)`. El nombre del icono (`inicio`) es el del juego, igual en el panel y en Android; el del código (`.home`) va en inglés, como todo el código.
- **Tamaño:** sigue al texto de al lado, como lo hacían los símbolos del sistema: 1.4 veces el tamaño de la letra del estilo de texto que lo rodea (`textStyle`), y crece con el tamaño de letra del teléfono. Un símbolo del sistema dibuja su círculo a unas 1.18 veces su letra y el círculo guía del juego mide 20 de 24, así que el icono ocupa aproximadamente lo mismo que el símbolo que reemplaza (el icono es un cuadro y el símbolo era tan ancho como su dibujo: el texto de al lado puede correrse unos puntos). Donde no hay texto al lado tiene tamaño propio: la barra de pestañas (30), la barra superior (26), el estado vacío o de error (58), el galón de las filas (20) y los que lo dicen en su pantalla.
- **Accesibilidad:** decorativo; cuando el icono va solo, lleva su etiqueta (`IconImage(.flashlight, label: "Prender la linterna")`) o la pone el botón.
- **El círculo de una fila** («Agregar a alguien», «Agregar a otra persona») no es del icono: lo pone la fila con `IconCircle(.add, style: .ring)`, un aro del tamaño que tenía `plus.circle` y del mismo trazo que el icono.
- **Lo que sí se ve distinto** de los símbolos del sistema:
  - las pestañas van en contorno y la elegida en relleno (antes, todas rellenas);
  - `tres-puntos` no lleva círculo (antes `ellipsis.circle`): el menú de Mensajes y el de una invitación de la familia;
  - el trazo es fijo: junto a una letra seminegrita (los botones) el icono se ve más ligero que el símbolo, que engrosaba con la letra;
  - VoiceOver ya no lee el nombre del símbolo: el icono es decorativo y lo dice el texto o el botón.

## Iconos

<!-- Desde aquí lo escribe scripts/generate_icons.py a partir de icons.json: no se edita a mano. -->

**75 iconos, 29 con relleno (104 archivos).**

| Icono | En el código | Relleno | Qué significa | Reemplaza en iPhone |
|---|---|---|---|---|
| `inicio` | `.home` | sí | Inicio: la pestaña de Amistad. | `house` |
| `eventos` | `.events` | sí | Eventos y fechas: la pestaña, un campo de fecha, el horario de un grupo. | `calendar` |
| `boletos` | `.tickets` | sí | Boletos y registros. | `ticket` |
| `avisos` | `.announcements` | sí | Avisos (el megáfono). | `bell` |
| `formularios` | `.forms` | sí | Formularios (panel). | — |
| `grupos` | `.groups` | sí | Grupos: la pestaña y la lista. | `person.2` |
| `contenido` | `.content` | sí | Contenido (panel). | — |
| `mensajes` | `.messages` | sí | Mensajes: la pestaña y la lista. | `play.rectangle` |
| `personas` | `.person` | sí | Una persona: la cuenta, la pestaña Yo, quien dirige un grupo. | `person.crop.circle`, `person`, `person.2` |
| `familia` | `.family` | sí | Mi familia y sus invitaciones. | `person.2` |
| `bitacora` | `.auditLog` | sí | Bitácora (panel). | — |
| `ajustes` | `.settings` | sí | Ajustes (panel). | — |
| `en-vivo` | `.live` | sí | En vivo. | — |
| `escanear` | `.scan` | sí | Escanear boletos. | `qrcode.viewfinder` |
| `dar` | `.give` | sí | Dar (atajo de Inicio). | — |
| `soy-nuevo` | `.newHere` | sí | Soy nuevo (atajo de Inicio). | — |
| `mas` | `.add` | — | Agregar, nuevo. En las filas «Agregar a alguien» y «Agregar a otra persona» el círculo lo pone la fila (IconCircle con aro), no el icono. | `plus.circle`, `plus` |
| `cerrar` | `.close` | — | Cerrar un diálogo o quitar una selección. | — |
| `palomita` | `.checkmark` | — | Listo, guardado, incluido. | `checkmark` |
| `flecha-arriba` | `.arrowUp` | — | Subir de lugar en una lista ordenada. | — |
| `flecha-abajo` | `.arrowDown` | — | Bajar de lugar en una lista ordenada. | — |
| `flecha-izquierda` | `.arrowLeft` | — | Regresar (panel). | — |
| `flecha-derecha` | `.arrowRight` | — | Seguir, ir. | `arrow.right` |
| `galon-abajo` | `.chevronDown` | — | Abrir una sección plegable. | — |
| `galon-izquierda` | `.chevronLeft` | — | Atrás, en un paso de un flujo. | `chevron.left` |
| `galon-derecha` | `.chevronRight` | — | Lleva a otra pantalla (al final de una fila). | `chevron.right` |
| `tres-puntos` | `.ellipsis` | — | Más acciones. | `ellipsis.circle` |
| `menu` | `.menu` | — | Menú; la pestaña Más (sin relleno: elegida usa el mismo dibujo). | `line.3.horizontal` |
| `buscar` | `.search` | — | Buscar. | `magnifyingglass` |
| `filtrar` | `.filter` | — | Filtros. | — |
| `subir` | `.upload` | — | Subir un archivo (foto, imagen). | — |
| `descargar` | `.download` | — | Bajar un archivo; actualizar la app. | `arrow.down.app` |
| `compartir` | `.share` | — | Compartir. | `square.and.arrow.up` |
| `recargar` | `.reload` | — | Reintentar, volver a traer. | — |
| `intercambiar` | `.swap` | — | Intercambiar dos elementos. | — |
| `enviar` | `.send` | — | Enviar un aviso ahora. | — |
| `salir` | `.signOut` | — | Cerrar sesión; la sesión terminó. | `person.crop.circle.badge.exclamationmark` |
| `hecho` | `.done` | sí | Hecho, confirmado; relleno: elegido. | `checkmark.circle.fill`, `checkmark.circle` |
| `elegir` | `.unselected` | — | Opción sin elegir; al elegirla pasa a hecho con relleno. | `circle` |
| `alerta` | `.warning` | sí | Atención, algo salió mal. | `exclamationmark.triangle` |
| `informacion` | `.info` | sí | Información. | `info.circle` |
| `error` | `.error` | sí | Error de un dato. | — |
| `protegido` | `.protected` | sí | Permiso concedido. | `checkmark.shield` |
| `candado` | `.lock` | — | Privado, sin acceso. | `lock` |
| `reloj` | `.clock` | — | Hora. | `clock` |
| `reloj-de-arena` | `.hourglass` | sí | En espera, pendiente. | `hourglass` |
| `vencido` | `.expired` | sí | Oferta vencida (reloj con insignia de equis). | `clock.badge.xmark` |
| `sin-conexion` | `.offline` | — | Sin internet. | `wifi.exclamationmark`, `wifi.slash` |
| `estrella` | `.star` | sí | Lugar ofrecido (lista de espera). | `star.circle.fill` |
| `no-disponible` | `.unavailable` | — | Función no disponible. | `nosign` |
| `mantenimiento` | `.maintenance` | — | En mantenimiento. | `wrench.and.screwdriver` |
| `basura` | `.trash` | — | Quitar, borrar. | — |
| `documento` | `.document` | — | Solicitud, documento. | `doc.text` |
| `imagen` | `.image` | — | Bloque de imagen (panel). | — |
| `enlace` | `.link` | — | Enlace (el bloque Botón del panel). | — |
| `titulo` | `.title` | — | Bloque de título (panel). | — |
| `texto` | `.text` | — | Bloque de texto (panel). | — |
| `lugar` | `.place` | — | Lugar, dirección. | `mappin.and.ellipse` |
| `telefono` | `.phone` | — | Llamar; el celular. | `phone` |
| `sobre` | `.envelope` | — | Correo, invitación (la base de su insignia). | — |
| `sobre-insignia` | `.envelopeBadge` | — | Invitación que ya no sirve. | `envelope.badge` |
| `campana` | `.bell` | — | Notificación del teléfono. | — |
| `campana-insignia` | `.bellBadge` | — | Ajustes de notificaciones. | `bell.badge` |
| `billete` | `.cash` | — | Efectivo, vender en puerta, pagos. | `banknote` |
| `credencial` | `.credential` | — | Pase con nombre; acceso de Servidores. | `person.text.rectangle` |
| `linterna` | `.flashlight` | sí | Linterna apagada (el botón para prenderla). | `flashlight.off.fill` |
| `linterna-encendida` | `.flashlightOn` | sí | Linterna prendida. | `flashlight.on.fill` |
| `sol` | `.sun` | sí | Hoy: la pestaña de Servidores. | `sun.max` |
| `series` | `.series` | — | Series de mensajes. | `rectangle.stack` |
| `reproducir` | `.play` | sí | Reproducir (sobre una miniatura). | `play.fill` |
| `reproducir-circulo` | `.playCircle` | sí | Reproducir un episodio o un video. | `play.circle.fill`, `play.circle` |
| `video` | `.video` | — | Bloque de video (panel). | — |
| `persona-mas` | `.addPerson` | — | Gente nueva, invitar a alguien. | — |
| `eventos-hecho` | `.eventsDone` | — | Evento que ya terminó (calendario con insignia de palomita). | `calendar.badge.checkmark` |
| `interruptor` | `.toggle` | — | Funciones encendidas (panel). | — |

### Símbolos del sistema que se quedan

Lo dibuja iOS (o una hoja de Apple, de Google o de Stripe) y la app no le pasa un nombre. `scripts/check_icons.py` falla si el código nombra cualquier otro (o usa un atajo que lo dibuja, como `UIImage.checkmark` o `ShareLink` sin etiqueta); lo que iOS dibuja por su cuenta no lo ve, y esta lista se revisa a mano.

| Qué | Símbolos | Por qué |
|---|---|---|
| El regreso de la navegación | `chevron.backward` | Lo dibuja NavigationStack en cada pantalla a la que se llega con regreso. Cambiarlo pide esconder el botón del sistema en todas y se pierden el gesto de deslizar para regresar y su menú. |
| La lupa y el borrar de un campo de búsqueda | `magnifyingglass`, `xmark.circle.fill` | Los dibuja el campo del sistema (.searchable) en Mensajes y en la lista de Servidores; la app no los pinta. |
| La flecha de las filas de «Más» | `chevron.forward` | La pone List en las filas NavigationLink de «Más» (Amistad): es la fila nativa, a propósito desde el paso 1. |
| El selector «Alcance» del equipo de Servidores | `chevron.up.chevron.down`, `checkmark` | Es un Picker sin estilo, que iOS dibuja como menú: la flecha doble del botón y la palomita de la opción elegida son suyas. El control se queda como está (los demás Picker son segmentados y no llevan símbolos). |
| El calendario de una fecha y el contador | `chevron.left`, `chevron.right`, `plus`, `minus` | Los dibujan DatePicker (las flechas del mes del calendario de «Vence», en el equipo de Servidores; las fechas de nacimiento van en rueda, sin símbolos) y Stepper (más y menos, al anotarse en la lista de espera). |
| El reproductor de YouTube y su pantalla completa | los de cada uno | Los controles del reproductor son los de YouTube (su condición de uso pide su reproductor oficial) y la pantalla completa es la del sistema. |
| Las hojas y los botones de Apple, de Google y de Stripe | los de cada uno | Compartir (la hoja de ShareLink), agendar un evento (EventKitUI), el botón de Apple Wallet, «Iniciar sesión con Apple», la hoja web de Google y la hoja de pago de Stripe son del sistema o de su librería; Apple pide sus botones tal cual. |

<!-- Hasta aquí lo generado. -->
