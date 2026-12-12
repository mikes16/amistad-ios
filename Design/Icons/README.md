# Iconos de Amistad

El juego propio de iconos de Amistad SLW: 91 iconos, 30 con relleno (los 75 de las tandas 1 y 2, aprobados por el dueño, y los 16 de la tanda 3, que faltaban), el mismo para el panel, las apps de iPhone y Android. **Esta carpeta es la fuente:**

- un SVG por icono (`<nombre>.svg`, el contorno; `<nombre>-relleno.svg`, el relleno, en los que lo tienen);
- `icons.json`, la tabla del juego, la única: por icono, su caso en el código, su familia y su tanda, qué significa, si tiene relleno y cuándo va, dónde se usa y qué símbolo del sistema reemplazó (o, si todavía no lo usa ninguna pantalla, la equivalencia propuesta) (la llave `fields` explica cada campo);
- `tools/`, el programa que dibuja los SVG desde su geometría, y **[`tools/README.md`](tools/README.md): cómo se hizo el juego, sus reglas con números y cómo se hace un icono nuevo, paso a paso.**

Los SVG no se editan a mano: los escribe `tools/iconos.py`. Después de cambiar algo, en la raíz del repositorio:

```sh
python3 Design/Icons/tools/iconos.py --check   # cada SVG es lo que dibuja su geometría; la tabla; las reglas
python3 scripts/generate_icons.py              # el catálogo, el tipo AmistadIcon y la tabla de abajo
python3 scripts/check_icons.py
```

`generate_icons.py` escribe el catálogo de imágenes de `AmistadDesign` (`Resources/Icons.xcassets`: un conjunto por SVG, vector conservado, como plantilla), el tipo `AmistadIcon` (`AmistadCore/Icons/AmistadIcon.generated.swift`: un caso por icono) y la tabla de abajo. `scripts/check_icons.py` revisa que nada de eso se aparte de esta carpeta y que ninguna pantalla use un símbolo del sistema fuera de la lista de los que se quedan. La compilación automática corre los tres.

**Los 16 de la tanda 3** (`menos`, `cancelar`, `abrir-fuera`, `copiar`, `pantalla-completa`, `entrar`, `lista`, `celular`, `vibrar`, `tarjeta`, `terminal`, `caja`, `libro`, `guardar`, `idioma`, `grafica`) ya tienen su caso y su conjunto, pero todavía no los usa ninguna pantalla de iPhone, así que no reemplazan ningún símbolo. En la tabla de abajo su última columna dice, entre paréntesis, la equivalencia que se propone para cuando una pantalla los use (`wouldReplace`): una propuesta, no un reemplazo hecho.

## Las reglas del juego

En corto; con sus números, sus excepciones y por qué, en [`tools/README.md`](tools/README.md).

- **Rejilla de 24, área viva de 20 × 20.** Formas guía: círculo de 20, cuadrado de 18, vertical de 16 × 20 y horizontal de 20 × 16.
- **Trazo de 1.75**, remates y uniones redondos; las rectas caen en píxel entero. En las apps siempre 1.75 (el SVG ya lo trae). Tres dibujos van a 45° (teléfono, llave y linterna) y dos a 12° (el megáfono y la mano).
- **Radios** en la línea media: 3 por fuera, 1 en los detalles y 2 en las esquinas agudas (60° o menos). **Aire** de al menos 1.5 entre piezas sueltas.
- **Un punto es un disco lleno** de 2.25 (la i, el signo de alerta, el wifi); los tres puntos, de 2.5.
- **Contorno = sin elegir; relleno = elegido o estado.** El relleno es la misma silueta, con los detalles abiertos como recortes del grosor del trazo, y se dibuja igual con `evenodd` que con `nonzero`. Las barras de pestañas van en contorno y la pestaña elegida en relleno; las señales de interfaz (flechas, más, buscar, menú…) no tienen relleno.
- **La insignia** (campana, sobre, vencido, evento terminado): un disco de radio 4 con centro en (18, 6), 1.5 de aire con el icono de base, y la marca (palomita o equis) recortada del disco.
- **Color:** solo `currentColor`. El icono toma el color de quien lo usa; el estado lo dice el relleno, no el color.
- **Archivos:** SVG de 24 × 24 con comillas dobles, solo figuras simples (`path`, `circle`…) con sus atributos de geometría y de pintura; sin `transform`, `style`, `opacity`, `id`, grupos ni imágenes. Los escribe `tools/iconos.py`; el generador los revisa y no escribe nada si uno no cumple.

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

**91 iconos, 30 con relleno (121 archivos).** Por familia: áreas 16, señales 27, estado 14, objetos 34. Por tanda: 16 en la 1, 59 en la 2, 16 en la 3.

La última columna dice los símbolos del sistema que el icono reemplazó en las pantallas de iPhone. Un icono que ninguna pantalla usa todavía no reemplaza nada: entre paréntesis va la equivalencia propuesta (`wouldReplace`), para cuando se use.

| Icono | En el código | Familia | Qué significa | Relleno | Dónde | SF Symbols que reemplaza |
|---|---|---|---|---|---|---|
| `inicio` | `.home` | Áreas | La pantalla de Inicio; pestaña Inicio. También la casa dentro del marcador del mapa de un grupo (domicilio): no hay icono aparte de casa. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad | `house` |
| `eventos` | `.events` | Áreas | Eventos, fechas y campos de fecha; pestaña Eventos. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad, Servidores, sitio | `calendar` |
| `boletos` | `.tickets` | Áreas | Boletos y registros, Mis eventos. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad, sitio | `ticket` |
| `avisos` | `.announcements` | Áreas | Avisos de la iglesia (megáfono). Megáfono inclinado 12°. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad | `bell` |
| `formularios` | `.forms` | Áreas | Formularios e inscripciones. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad | — |
| `grupos` | `.groups` | Áreas | Grupos de Amistad; pestaña Grupos. Un techo sobre tres personas, no una casa con gente adentro. | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad | `person.2` |
| `contenido` | `.content` | Áreas | Contenido y páginas del sitio. | elegido: el destino actual en la barra inferior o en el menú del panel | panel | — |
| `mensajes` | `.messages` | Áreas | Mensajes en video; pestaña Mensajes. Rehecho después de la tanda 1: la Biblia con el canto de las hojas (variante C). | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad | `play.rectangle` |
| `personas` | `.person` | Áreas | Una persona, la cuenta; pestaña Yo de Servidores, «Lo dirige» | elegido: el destino actual en la barra inferior o en el menú del panel | panel, Amistad, Servidores | `person.crop.circle`, `person`, `person.2` |
| `familia` | `.family` | Áreas | Mi familia e invitaciones a la familia. | elegido: el destino actual en la barra inferior o en el menú del panel | Amistad | `person.2` |
| `bitacora` | `.auditLog` | Áreas | Bitácora de cambios. | elegido: el destino actual en la barra inferior o en el menú del panel | panel | — |
| `ajustes` | `.settings` | Áreas | Ajustes. | elegido: el destino actual en la barra inferior o en el menú del panel | panel | — |
| `en-vivo` | `.live` | Áreas | Transmisión en vivo. | elegido: el destino actual en la barra inferior o en el menú del panel | panel | — |
| `escanear` | `.scan` | Áreas | Escanear boletos y pases. | elegido: el destino actual en la barra inferior o en el menú del panel | Amistad, Servidores | `qrcode.viewfinder` |
| `dar` | `.give` | Áreas | Dar. | elegido: el destino actual en la barra inferior o en el menú del panel | Amistad | — |
| `soy-nuevo` | `.newHere` | Áreas | Soy nuevo, primeros pasos. Mano inclinada 12°. | elegido: el destino actual en la barra inferior o en el menú del panel | Amistad | — |
| `mas` | `.add` | Señales | Agregar, nuevo. En iPhone, en las filas «Agregar a alguien» y «Agregar a otra persona» el círculo lo pone la fila (IconCircle con aro), no el icono. | — | panel, Amistad, Servidores, sitio | `plus.circle`, `plus` |
| `cerrar` | `.close` | Señales | Cerrar una hoja o un diálogo; quitar una selección o borrar lo escrito. | — | panel, Amistad, Servidores | — |
| `palomita` | `.checkmark` | Señales | Listo, guardado, incluido. | — | panel, Amistad, Servidores, sitio | `checkmark` |
| `flecha-arriba` | `.arrowUp` | Señales | Subir de lugar en una lista ordenada. | — | panel | — |
| `flecha-abajo` | `.arrowDown` | Señales | Bajar de lugar. | — | panel | — |
| `flecha-izquierda` | `.arrowLeft` | Señales | Regresar en el panel y en el sitio, junto al texto («Volver a eventos»). | — | panel, Amistad, Servidores, sitio | — |
| `flecha-derecha` | `.arrowRight` | Señales | Seguir, ir: al final de un botón. | — | Amistad, sitio | `arrow.right` |
| `galon-abajo` | `.chevronDown` | Señales | Abrir una sección plegable. | — | panel | — |
| `galon-izquierda` | `.chevronLeft` | Señales | Regresar en las apps (botón del encabezado). | — | Amistad | `chevron.left` |
| `galon-derecha` | `.chevronRight` | Señales | Lleva a otra pantalla. | — | Amistad, Servidores | `chevron.right` |
| `tres-puntos` | `.ellipsis` | Señales | Más acciones. | — | panel, Amistad | `ellipsis.circle` |
| `menu` | `.menu` | Señales | Menú; pestaña Más. Sin relleno: la pestaña Más elegida usa el mismo dibujo y la distingue el tinte. | — | panel, Amistad | `line.3.horizontal` |
| `buscar` | `.search` | Señales | Buscar. | — | panel, Amistad, Servidores | `magnifyingglass` |
| `filtrar` | `.filter` | Señales | Filtros. | — | panel | — |
| `subir` | `.upload` | Señales | Subir un archivo o lo pendiente. | — | panel, Servidores | — |
| `descargar` | `.download` | Señales | Bajar un archivo o una lista; actualizar la app. | — | panel, Amistad, Servidores, sitio | `arrow.down.app` |
| `compartir` | `.share` | Señales | Compartir con la hoja del sistema. | — | Amistad | `square.and.arrow.up` |
| `recargar` | `.reload` | Señales | Reintentar, volver a traer. | — | panel, Amistad | — |
| `intercambiar` | `.swap` | Señales | Intercambiar dos elementos. | — | panel | — |
| `enviar` | `.send` | Señales | Enviar un aviso ahora. | — | panel | — |
| `salir` | `.signOut` | Señales | Cerrar sesión; la sesión terminó. | — | panel, Amistad, Servidores | `person.crop.circle.badge.exclamationmark` |
| `hecho` | `.done` | Estado | Hecho, confirmado. | lo confirmado o ya registrado; la opción elegida | panel, Amistad, Servidores | `checkmark.circle.fill`, `checkmark.circle` |
| `elegir` | `.unselected` | Estado | Opción sin elegir (elegida pasa a hecho con relleno). Opción sin elegir; la elegida es hecho con relleno. | — | Amistad, Servidores | `circle` |
| `alerta` | `.warning` | Estado | Atención, algo salió mal. | resultado del escáner | panel, Amistad, Servidores | `exclamationmark.triangle` |
| `informacion` | `.info` | Estado | Información. | aviso destacado | panel, Amistad, Servidores | `info.circle` |
| `error` | `.error` | Estado | Error de un dato. | resultado del escáner | panel | — |
| `protegido` | `.protected` | Estado | Permiso concedido. | permiso concedido | Servidores | `checkmark.shield` |
| `candado` | `.lock` | Estado | Privado, sin acceso, pago seguro. | — | panel, Amistad, Servidores, sitio | `lock` |
| `reloj` | `.clock` | Estado | Hora. | — | panel, Amistad | `clock` |
| `reloj-de-arena` | `.hourglass` | Estado | En espera, pendiente. | en la lista de espera | Amistad, Servidores | `hourglass` |
| `vencido` | `.expired` | Estado | Oferta vencida (reloj con insignia de equis). Insignia de equis sobre el reloj. | en la lista de espera | Amistad | `clock.badge.xmark` |
| `sin-conexion` | `.offline` | Estado | Sin internet. | — | Amistad, Servidores | `wifi.exclamationmark`, `wifi.slash` |
| `estrella` | `.star` | Estado | Lugar ofrecido en la lista de espera. | en la lista de espera | Amistad | `star.circle.fill` |
| `no-disponible` | `.unavailable` | Estado | Función no disponible. | — | Amistad, Servidores | `nosign` |
| `mantenimiento` | `.maintenance` | Estado | En mantenimiento. Inclinado 45°. | — | Amistad, Servidores | `wrench.and.screwdriver` |
| `basura` | `.trash` | Objetos | Quitar, borrar. | — | panel | — |
| `documento` | `.document` | Objetos | Solicitud, documento. | — | Amistad, Servidores | `doc.text` |
| `imagen` | `.image` | Objetos | Bloque de imagen de una página del sitio. | — | panel | — |
| `enlace` | `.link` | Objetos | Bloque «Botón» de una página del sitio (un enlace). | — | panel | — |
| `titulo` | `.title` | Objetos | Bloque de título de una página del sitio. | — | panel | — |
| `texto` | `.text` | Objetos | Bloque de texto de una página del sitio. | — | panel | — |
| `lugar` | `.place` | Objetos | Lugar, dirección, cómo llegar. | — | panel, Amistad, sitio | `mappin.and.ellipse` |
| `telefono` | `.phone` | Objetos | Llamar. Inclinado 45°. | — | panel, Amistad | `phone` |
| `sobre` | `.envelope` | Objetos | Correo; base de su insignia. No se usa solo: es la base de sobre-insignia. | — | — | — |
| `sobre-insignia` | `.envelopeBadge` | Objetos | Invitación que ya no sirve. Insignia sin marca. | — | Amistad | `envelope.badge` |
| `campana` | `.bell` | Objetos | Notificación del teléfono, recordatorio. | — | panel, Amistad | — |
| `campana-insignia` | `.bellBadge` | Objetos | Elegir qué avisos recibir (ajustes de notificaciones). Insignia sin marca: hay algo nuevo. | — | Amistad | `bell.badge` |
| `billete` | `.cash` | Objetos | Efectivo, taquilla, pago pendiente. No admite el trazo de 2.25: solo va con 1.75. | — | panel, Amistad, Servidores, sitio | `banknote` |
| `credencial` | `.credential` | Objetos | Pase con nombre, gafete; acceso de Servidores. | — | panel, Amistad, Servidores | `person.text.rectangle` |
| `linterna` | `.flashlight` | Objetos | Linterna apagada (botón para prenderla). Inclinada 45°; la apagada y la encendida ocupan el mismo lugar. | botón de la linterna | Servidores | `flashlight.off.fill` |
| `linterna-encendida` | `.flashlightOn` | Objetos | Linterna prendida. Inclinada 45°; la apagada y la encendida ocupan el mismo lugar. | botón de la linterna | Servidores | `flashlight.on.fill` |
| `sol` | `.sun` | Objetos | Hoy; pestaña de Servidores. | destino actual (pestaña Hoy) | Servidores | `sun.max` |
| `series` | `.series` | Objetos | Series de mensajes. | — | Amistad | `rectangle.stack` |
| `reproducir` | `.play` | Objetos | Reproducir, sobre una miniatura. | sobre una miniatura | Amistad, Servidores | `play.fill` |
| `reproducir-circulo` | `.playCircle` | Objetos | Reproducir un episodio o un video. | sobre un video | panel, Amistad | `play.circle.fill`, `play.circle` |
| `video` | `.video` | Objetos | Bloque de video de una página del sitio. | — | panel | — |
| `persona-mas` | `.addPerson` | Objetos | Gente nueva; invitar a alguien. | — | panel, Amistad | — |
| `eventos-hecho` | `.eventsDone` | Objetos | Evento que ya terminó. Insignia de palomita sobre el calendario. | — | Servidores | `calendar.badge.checkmark` |
| `interruptor` | `.toggle` | Objetos | Funciones encendidas. | — | panel | — |
| `menos` | `.subtract` | Señales | Quitar uno (contador de la taquilla). | — | Servidores | — (sin usar; propuesta: `minus`) |
| `cancelar` | `.cancel` | Señales | Cancelar un registro («No puedo ir: cancelar registro»). | — | Amistad | — (sin usar; propuesta: `xmark.circle`) |
| `abrir-fuera` | `.openExternal` | Señales | Abre otra app o el navegador (al final de un botón o enlace). | — | Amistad, Servidores | — (sin usar; propuesta: `arrow.up.right`) |
| `copiar` | `.copyToClipboard` | Señales | Copiar un enlace o un número. | — | Amistad | — (sin usar; propuesta: `doc.on.doc`) |
| `pantalla-completa` | `.fullScreen` | Señales | Ver en pantalla completa (el mapa de un grupo). | — | Amistad | — (sin usar; propuesta: `arrow.up.left.and.arrow.down.right`) |
| `entrar` | `.enter` | Señales | Entrar a un lugar, acceso (pareja de salir). | — | Servidores | — |
| `lista` | `.list` | Objetos | Lista: ver la agenda, inscritos. | — | Amistad, Servidores | — (sin usar; propuesta: `list.bullet`) |
| `celular` | `.smartphone` | Objetos | El teléfono como aparato: «este teléfono», «¿tienes la app?» (llamar es telefono). El mismo cuerpo que vibrar. | — | Servidores, sitio | — (sin usar; propuesta: `iphone`) |
| `vibrar` | `.vibrate` | Objetos | Vibrar y sonar al escanear. | — | Servidores | — (sin usar; propuesta: `iphone.radiowaves.left.and.right`) |
| `tarjeta` | `.creditCard` | Objetos | Pagar con tarjeta de crédito o débito. | — | Amistad, sitio | — (sin usar; propuesta: `creditcard`) |
| `terminal` | `.cardTerminal` | Objetos | Cobro con terminal (taquilla). | — | Servidores | — |
| `caja` | `.offeringBox` | Objetos | Dar en persona, en las cajas de la iglesia. La caja de ofrendas con el corazón de dar. | — | Amistad | — |
| `libro` | `.book` | Objetos | Libro («El libro del pastor»). Abierto, para no confundirse con mensajes (la Biblia cerrada con el triángulo). | — | Amistad | — (sin usar; propuesta: `book`) |
| `guardar` | `.save` | Objetos | Guardar un mensaje; con relleno, guardado. | ya guardado | Amistad | — (sin usar; propuesta: `bookmark`, `bookmark.fill`) |
| `idioma` | `.language` | Objetos | Elegir idioma. | — | Amistad | — (sin usar; propuesta: `globe`) |
| `grafica` | `.chart` | Objetos | Totales: asistencia y pagos. | — | Servidores | — (sin usar; propuesta: `chart.bar`) |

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
