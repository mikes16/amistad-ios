# Amistad para iPhone

Las dos apps de Amistad Saltillo para iPhone, en SwiftUI:

- **Amistad**, para toda la iglesia: Inicio, eventos, mensajes, grupos, avisos y boletos.
- **Servidores**, para quienes reciben a la gente en la entrada: mis permisos (o pedirlos), «Hoy», mis eventos y, con el permiso de Entrada, la lista de asistentes guardada en el teléfono para buscar y escanear boletos en la puerta, con o sin señal; con Taquilla, vender y cobrar en puerta; los totales del evento y los permisos del equipo.

Las dos hablan con la misma API de GraphQL (`amistad-api`) y comparten los componentes del design system «Amistad SLW».

## Cómo abrirlo

Necesitas Xcode 27: desde abril de 2027 el App Store solo acepta apps compiladas con el SDK de iOS 27, y la compilación automática usa Xcode 27.1. El proyecto de Xcode no se commitea: se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partir de `project.yml`.

```sh
brew install xcodegen
cp Config/Local.example.xcconfig Config/Local.xcconfig   # y llénalo con lo tuyo (no se commitea)
xcodegen generate
open Amistad.xcodeproj
```

Las llaves de compilación viven en `Config/`: `Shared.xcconfig` (las direcciones de la API, del sitio y del aviso de privacidad; se commitea) y `Local.xcconfig` (Supabase, Stripe y tu `DEVELOPMENT_TEAM`; no se commitea, su ejemplo es `Local.example.xcconfig`). En un `.xcconfig`, `//` empieza un comentario: las direcciones se escriben `https:/$()/…`. Un valor del ejemplo sin llenar (`<…>`) cuenta como vacío. En Debug todo puede ir vacío (se entra con un token de desarrollo); **Release no compila** sin lo que la tienda necesita, y el error dice qué falta y dónde va. Los `GoogleService-Info.plist` (no se commitean) entran a la app solo si existían al generar: después de ponerlos, vuelve a correr `xcodegen generate` (Release se detiene si no quedaron dentro). Las versiones de los paquetes están fijas: las directas son exactas (`project.yml`) y todas, también las transitivas, están en `Apps/Package.resolved` (abajo, «Cambiar la versión de un paquete de las apps»).

> **Al generar el proyecto, `Packages/AmistadKit/Package.resolved` queda modificado, y no se commitea.** `xcodegen generate` copia ahí `Apps/Package.resolved` (las 23 versiones: es donde Xcode 27 lee la resolución de las apps), en tu Mac y en el CI, así lo que se compila y se archiva lleva esas versiones. Ese cambio no se commitea: el archivo commiteado del paquete es el de Linux (swift-crypto y swift-asn1), y el trabajo «Reglas y archivos generados» del CI falla si fija algo más (`scripts/check_architecture.py`). Si quieres el árbol limpio, `git checkout -- Packages/AmistadKit/Package.resolved`, y vuelve a generar antes de compilar. Antes de archivar, comprueba en tu Mac que se compiló con las versiones fijas: `python3 scripts/package_versions.py --check <DerivedData>/SourcePackages/workspace-state.json` (la carpeta de DerivedData del proyecto, en Xcode: *Settings › Locations*).

Elige el esquema **Amistad** o **Servidores** y un simulador con iOS 17 o más nuevo. Para instalar en un teléfono, pon tu `DEVELOPMENT_TEAM` en `Config/Local.xcconfig` (o elige tu equipo en *Signing & Capabilities*).

Cada vez que agregues o muevas archivos, vuelve a correr `xcodegen generate`.

## Cómo está armado

La arquitectura (capas, módulos por funcionalidad, inyección de dependencias, navegación y librerías) está en [`docs/ARQUITECTURA.md`](docs/ARQUITECTURA.md) y el código la sigue. En corto: las apps solo arman las piezas y la navegación; todo lo demás vive en el paquete `AmistadKit`, un módulo por funcionalidad, y ninguna funcionalidad importa a otra.

```
project.yml                        Las dos apps, sus Info.plist y sus dependencias (versiones exactas)
Config/                            Llaves de compilación: Shared, Debug y Release (commiteados) y
                                   Local.xcconfig (lo del dueño, no se commitea; ver su ejemplo)
Apps/
  Shared/Sources/                  Lo que comparten las dos: arranque (AppDelegate), inicio de sesión
                                   (SupabaseAuthenticator, el único archivo que importa Supabase),
                                   llavero y notificaciones (PushManager, el único que importa Firebase)
  Amistad/Sources/                 AppContainer, rutas (AppRoute), enlaces (AppLinks) y barra inferior;
                                   Preview/ con el contenedor de las vistas previas
  Amistad/Resources/               Imágenes, el manifiesto de privacidad (PrivacyInfo.xcprivacy) y el
                                   GoogleService-Info.plist (no se commitea)
  Servidores/Sources/              AppContainer, rutas (StaffRoute), enlaces (StaffLinks) y pestañas;
                                   Preview/
  Servidores/Resources/            Igual que en Amistad
  Package.resolved                 Las versiones de todos los paquetes de las apps (23, también las
                                   transitivas); el CI compila con ellas y falla si difieren
Packages/AmistadKit/
  Sources/AmistadCore/             Dominio compartido: entidades, CalendarDay, LocalizedText, Page,
                                   ViewState, AppError, enlaces, formato de fechas y los archivos de
                                   los almacenes (ProtectedFiles) y el tipo de los iconos (AmistadIcon,
                                   generado). Solo Foundation
  Sources/AmistadAPI/              Transporte de GraphQL: cliente, encabezados, errores y operaciones
                                   registradas. Sin modelos de negocio
  Sources/AmistadDesign/           Tokens, componentes y los iconos del design system (IconImage y el
                                   catálogo Resources/Icons.xcassets, generado)
  Sources/<Funcionalidad>Feature/  Home, Announcements, Events, Registration, Messages, Groups, Family,
                                   Account y Staff (Servidores):
    Domain/                        Protocolos de repositorio y entidades propias
    Data/Operations/*.graphql      Una operación por archivo
    Data/                          DTO internos, mapeo a entidades y repositorio real
    Presentation/                  View models (@Observable, sin SwiftUI)
    Presentation/Views/            Pantallas: lo único de la funcionalidad que importa SwiftUI
    Preview/                       Repositorios falsos para vistas previas y pruebas
    <Funcionalidad>Feature.swift   Los repositorios reales que arma la app
  Tests/                           Pruebas por módulo; Responses/ trae las respuestas de ejemplo
  Tests/AmistadTestSupport/        Cliente de la API sin red para probar los repositorios reales
Design/tokens.json                 Copia de los tokens del design system
Design/Icons/                      Los iconos propios: un SVG por icono, icons.json (la tabla) y su README
Design/Icons/tools/                El programa que dibuja los SVG desde su geometría, y cómo se hizo el juego
scripts/generate_tokens.py         tokens.json → Tokens.generated.swift
scripts/generate_icons.py          Design/Icons/ → catálogo de AmistadDesign, AmistadIcon y la tabla del README
scripts/check_icons.py             Ningún símbolo del sistema fuera de la lista; el catálogo igual a los SVG
scripts/trusted_documents.py       Data/Operations/*.graphql → trusted-documents/apps-ios.json
scripts/check_architecture.py      Revisa las reglas del documento de arquitectura
scripts/check_privacy.py           Revisa el manifiesto de privacidad de cada app contra su código
scripts/check_release.py           Lo que una app necesita para compilar en Release (llaves, direcciones
                                   https, GoogleService-Info.plist, también dentro de la app); lo llaman
                                   dos fases de la compilación
scripts/copy_package_resolved.sh   Apps/Package.resolved → donde Xcode lo lee, al generar (lo corre XcodeGen)
scripts/package_versions.py        Compara lo que Xcode resolvió con Apps/Package.resolved
scripts/operations/                Valida las operaciones contra el schema de la API y genera
                                   las respuestas de ejemplo (Node y graphql-js)
trusted-documents/apps-ios.json    Lo que la API necesita para aceptar a estas apps
```

### Design system

`Design/tokens.json` es una copia del design system «Amistad SLW». Si el sistema cambia, copia su `tokens.json` aquí y corre:

```sh
python3 scripts/generate_tokens.py
```

Eso reescribe `Tokens.generated.swift` con los colores de los dos temas (`Palette.amistad`, `Palette.servidores`), espacios, radios, tamaños y estilos de texto. Las pantallas nunca escriben un color o un tamaño a mano: piden `palette.brand`, `Space.s20`, `.textStyle(.titleLg)`.

Los componentes siguen la regla del sistema, «nativo primero»: la barra inferior es `TabView`, la navegación es `NavigationStack`, los interruptores son `Toggle` y compartir es `ShareLink`. Solo se dibuja lo que el sistema no trae (`Shelf`, `Tile`, `MediaThumb`, `StatusTag`, `DateTile`, `Banner`).

Por ahora los textos usan la fuente del sistema. Para empaquetar Inter, Inter Tight y JetBrains Mono solo cambia `TextStyle.font(size:)` en `Theme.swift`.

### Iconos

Las apps usan los iconos propios de Amistad, no los símbolos del sistema. La fuente es `Design/Icons/`: un SVG por icono, `icons.json` (la tabla del juego) y `tools/`, el programa que dibuja los SVG desde su geometría; las reglas y la tabla de equivalencias están en su README, y cómo se hizo el juego y cómo se hace un icono nuevo, en `Design/Icons/tools/README.md`. Después de cambiar algo ahí:

```sh
python3 Design/Icons/tools/iconos.py --check
python3 scripts/generate_icons.py
```

Escribe el catálogo de `AmistadDesign` (`Resources/Icons.xcassets`, un conjunto por SVG, vector y plantilla), el tipo `AmistadIcon` (en `AmistadCore`, sin SwiftUI, para que lo guarden también los view models) y la tabla del README. Una pantalla pide el icono por su caso: `IconImage(.events)`, `IconImage(.done, filled: true)`, `Label("Compartir", icon: .share)`; en la barra de pestañas, `Image.tab(.home, selected:)`. El icono sigue al texto de al lado, como lo hacía el símbolo del sistema, y ocupa aproximadamente lo mismo; lo que sí se ve distinto (las pestañas en contorno con la elegida en relleno, `tres-puntos` sin círculo, el trazo fijo junto a letra gruesa, VoiceOver sin el nombre del símbolo) está en el README de `Design/Icons/`. `scripts/check_icons.py` falla si queda un símbolo del sistema fuera de la lista de los que se quedan (lo que dibuja iOS solo: el regreso, el campo de búsqueda…) o si el catálogo no es lo que sale de los SVG.

### API

`GraphQLClient` manda cada operación a `POST /graphql` con los encabezados que pide la API (`X-App`, `X-Platform`, `X-App-Version`, `Authorization` cuando hay sesión e `Idempotency-Key` en las mutaciones que lo requieren). Los errores llegan como `APIError` y los view models los convierten en `AppError` (de `AmistadCore`): la app decide por su `reason`, que sale del `code` de la API (`unauthenticated`, `maintenance`, `update_required`…), nunca por el mensaje.

**Operaciones registradas.** En producción la API solo ejecuta operaciones que conoce. Por eso cada operación vive en un archivo `.graphql` dentro de `Data/Operations/` de su funcionalidad, y la app manda exactamente ese texto. Cuando agregues o cambies una operación:

1. Edita o crea el archivo `.graphql` (solo ASCII; el nombre del archivo es el de la operación), su DTO y su `GraphQLOperation` en el repositorio de la funcionalidad.
2. Valídala y genera sus respuestas de ejemplo con el schema de `amistad-api`, y agrega la prueba que las decodifica:

   ```sh
   npm ci --prefix scripts/operations
   node scripts/operations/check_operations.mjs --schema <ruta al schema.graphql de amistad-api>
   ```

3. Corre `python3 scripts/trusted_documents.py`.
4. Copia `trusted-documents/apps-ios.json` a la carpeta `trusted-documents/` de `amistad-api` y despliega la API **antes** de publicar la versión de la app que usa la operación nueva.

La compilación automática falla si el manifiesto no está al día.

**Direcciones.** `AMISTAD_API_URL` y `AMISTAD_SITE_URL` están en `Config/Shared.xcconfig`. Para probar contra una API local, ponlas en `Config/Local.xcconfig` (por ejemplo `AMISTAD_API_URL = http:/$()/localhost:4000/graphql`; Debug acepta `http`, Release no). `AMISTAD_STORE_URL_AMISTAD` y `AMISTAD_STORE_URL_SERVIDORES`, también ahí, son la página de cada app en la tienda para «Actualiza la app» cuando la regla de versión del panel no trae `storeUrl`; se llenan cuando cada app tenga su ficha (solo `https:/$()/apps.apple.com/…`). Vacías, la pantalla dice dónde buscar la app.

### Sesión

Se entra con Apple o con Google, por Supabase Auth: el mismo proyecto que valida la API. `SupabaseAuthenticator` (en `Apps/Shared/Sources/`) es el único archivo que importa su SDK (`supabase-swift`, solo el producto `Auth`); Supabase guarda la sesión en el llavero, la restaura al abrir la app y renueva el token antes de cada llamada. La API nunca cierra la sesión: si rechaza el token, la app le pide a Supabase una renovación y solo cierra si Supabase dice que la sesión ya no existe. Todo lo demás (esa regla completa, el orden con el registro del teléfono, «Completar perfil», «Mi cuenta») vive en `AccountFeature` y está explicado en «Sesión», en `docs/ARQUITECTURA.md`.

- **Apple:** el botón nativo de «Iniciar sesión con Apple». La app pide el token con un nonce y se lo pasa a Supabase.
- **Google:** la hoja web del sistema (`ASWebAuthenticationSession`), sin el SDK de Google; Google siempre deja escoger la cuenta. Vuelve a la app por `org.somosamistad.amistad://auth-callback` o `org.somosamistad.servidores://auth-callback`, que recibe la hoja misma. (Amistad sí registra su esquema en el Info.plist, pero para el regreso del banco en un pago con tarjeta: ver «Pago con tarjeta».)

Una instalación nueva empieza sin sesión: en la primera apertura (con el teléfono ya desbloqueado) la app borra lo que haya quedado en el llavero de una instalación anterior.

Sin `SUPABASE_URL` y `SUPABASE_ANON_KEY` la app (en Debug) no ofrece Apple ni Google y funciona sin sesión, como antes; en Release no compila. En compilaciones de desarrollo se sigue pudiendo entrar con un token `dev:<uuid>` contra una API local que tenga `AUTH_DEV_TOKENS=true`: desde «Más → Iniciar sesión» (o la entrada de Servidores), o con la variable de entorno `AMISTAD_DEV_TOKEN` en el esquema.

Para encenderla hace falta, una sola vez:

1. **Supabase → Authentication → Providers → Apple:** activarlo y poner en *Client IDs* los dos identificadores, `org.somosamistad.amistad,org.somosamistad.servidores`. La app usa el inicio nativo, así que no hacen falta *Services ID* ni llave secreta.
2. **Google Cloud → APIs y servicios → Credenciales:** crear un cliente OAuth de tipo *Aplicación web* con la URI de redirección autorizada `https://<proyecto>.supabase.co/auth/v1/callback`. Su *Client ID* y su *Client Secret* van en **Supabase → Authentication → Providers → Google**.
3. **Supabase → Authentication → URL Configuration → Redirect URLs:** agregar `org.somosamistad.amistad://auth-callback` y `org.somosamistad.servidores://auth-callback`.
4. **Cuenta de Apple → Certificates, Identifiers & Profiles → Identifiers:** activar *Sign in with Apple* en `org.somosamistad.amistad` (como App ID principal) y en `org.somosamistad.servidores`, **agrupado con el de Amistad**, y volver a generar sus perfiles. Así una sola llave de *Sign in with Apple* (Keys, creada para el App ID de Amistad) le sirve a la API para revocar el token de las dos apps al borrar una cuenta (ver «Antes de publicar», paso 17, en `docs/ARQUITECTURA.md`). Los permisos ya los declara `project.yml`.
5. **`Config/Local.xcconfig`:** poner `SUPABASE_URL` (`https:/$()/<proyecto>.supabase.co`) y `SUPABASE_ANON_KEY` (la llave pública `anon` del proyecto; nunca la de servicio) y correr `xcodegen generate`. La llave `anon` es pública (viaja dentro de la app), pero vive fuera del repositorio con lo demás del dueño.

### Notificaciones

La API envía las notificaciones por Firebase Cloud Messaging, así que el teléfono se registra con el token de Firebase, no con el de Apple. `PushManager` hace todo el recorrido:

1. Pide el permiso cuando la persona toca «Activar notificaciones» (en «Más → Notificaciones»), nunca al abrir la app.
2. Recibe el token de Apple, se lo pasa a Firebase y recibe el token de FCM.
3. Registra el teléfono con `registerDevice`. La API lo pide con sesión: un teléfono sin cuenta no recibe notificaciones.
4. Al tocar una notificación lee `type`, `id` y `link`, y `AppLinks` decide qué se abre: un aviso abre su pantalla en una hoja; lo que todavía no tiene pantalla en la app abre su página en el sitio.
5. Al cerrar sesión da de baja el teléfono con `unregisterDevice`.

Para encenderlas hace falta, una sola vez:

- Crear en Firebase una app de iOS por cada identificador (`org.somosamistad.amistad` y `org.somosamistad.servidores`) y subir la llave de APNs de la cuenta de Apple.
- Bajar el `GoogleService-Info.plist` de cada una a `Apps/Amistad/Resources/` y `Apps/Servidores/Resources/`. No se commitean.
- Activar *Push Notifications* en el identificador de cada app en la cuenta de Apple.

Sin el `GoogleService-Info.plist` la app (en Debug) funciona igual; solo no recibe notificaciones. Release no compila sin él, ni con el de la otra app.

### Pago con tarjeta

Solo Amistad cobra con tarjeta (Servidores cobra en taquilla, en efectivo o con terminal: ver «Taquilla, totales y equipo»). La hoja de pago es la de Stripe (`stripe-ios`, solo el producto `StripePaymentSheet`), y `Apps/Amistad/Sources/Payments/StripeCardSheet.swift` es el único archivo que la importa. Lo demás vive en `RegistrationFeature`: crear el registro (que queda apartado unos minutos), abrir la hoja con el `clientSecret` que da la API y, al cerrarse, preguntarle a la API hasta que el registro cambie. La hoja nunca decide si se pagó: lo decide el registro, que la API cambia cuando Stripe le avisa. Detalle en «Cómo quedó el paso 3b», en `docs/ARQUITECTURA.md`.

Sin `STRIPE_PUBLISHABLE_KEY` la app (en Debug; Release no compila sin ella) funciona como antes: la tarjeta se ve sin poder elegirse («El pago con tarjeta todavía no está disponible») y se puede apartar para pagar en la iglesia. La API no entrega la llave publicable: va en la app.

Para encenderlo hace falta:

1. **Stripe → Desarrolladores → Claves de API:** copiar la llave **publicable** (`pk_live_…`, o `pk_test_…` para probar) de la misma cuenta que usa la API. Nunca la secreta (`sk_…`): esa solo la tiene la API.
2. **`Config/Local.xcconfig`:** poner `STRIPE_PUBLISHABLE_KEY` y correr `xcodegen generate`. La llave publicable viaja dentro de la app, pero vive fuera del repositorio con lo demás del dueño. Una llave secreta (`sk_…`) no compila.
3. **Stripe → Configuración → Métodos de pago:** dejar tarjeta (y Apple Pay, si se usa). La app no ofrece métodos que se pagan después (OXXO y similares): el apartado dura minutos.

El regreso del banco después de autenticar un pago (3-D Secure) es `org.somosamistad.amistad://stripe-redirect`: Amistad registra su esquema (`CFBundleURLTypes`) y Stripe lo atiende. No hay que configurarlo en Stripe.

**Apple Pay**, preparado y apagado. Para encenderlo:

1. **Cuenta de Apple → Certificates, Identifiers & Profiles → Identifiers → Merchant IDs:** crear uno (por ejemplo `merchant.org.somosamistad`).
2. **Stripe → Configuración → Métodos de pago → Apple Pay → certificados de iOS:** crear el certificado con ese Merchant ID (Stripe da el CSR) y subirlo a la cuenta de Apple.
3. **Cuenta de Apple → Identifiers → `org.somosamistad.amistad`:** activar la capacidad *Apple Pay Payment Processing* con ese Merchant ID y volver a generar el perfil.
4. **`Config/Local.xcconfig`:** poner `APPLE_PAY_MERCHANT_ID`; en `project.yml`, agregar a los permisos de Amistad `com.apple.developer.in-app-payments: [<el Merchant ID>]` (todavía no está: con el ajuste vacío rompería la firma). Correr `xcodegen generate`.

Con el ajuste vacío la hoja de Stripe no ofrece Apple Pay.

### Boletos, Apple Wallet y enlaces

Los boletos con QR viven en `RegistrationFeature` y abren sin señal: los activos de eventos que no han terminado se guardan en el teléfono (`Application Support/Tickets`, protegidos hasta el primer desbloqueo y fuera de los respaldos), por cuenta, y se borran al cerrar sesión o cambiar de cuenta. Detalle en «Cómo quedó el paso 3c», en `docs/ARQUITECTURA.md`.

**Apple Wallet.** El botón «Agregar a Apple Wallet» aparece si la configuración remota trae `features.wallet` encendido y el teléfono puede agregar pases. La app solo baja el pase que firma la API (`GET /files/tickets/{id}/pass.pkpass`, con la sesión) y lo entrega a la hoja del sistema: no necesita permiso (entitlement) ni Pass Type ID propio. Lo que sí hace falta, del lado de la API: el certificado del Pass Type ID de Apple Wallet configurado en el servicio (`APPLE_WALLET_*`); sin él, la API contesta `not_configured` y la app dice que Apple Wallet todavía no está disponible.

**Enlaces universales.** Un enlace del sitio (`/boleto/<token>` de un boleto compartido, `/eventos/<id>`, `/registros/<id>`, `/a/<id>`, `/familia` y `/familia/invitacion/<token>` de una invitación a una familia) abre la app solo con el dominio asociado configurado. El código ya está listo (`RootView` los recibe con `onOpenURL` y `AppLinks` los vuelve ruta); falta lo del dueño, que no se agrega al repositorio con valores inventados:

1. **Apple Developer → Identifiers → `org.somosamistad.amistad`:** encender *Associated Domains*.
2. **`project.yml`, en el target Amistad:** agregar el archivo de permisos con `com.apple.developer.associated-domains: [applinks:somosamistad.org]` (y `applinks:www.somosamistad.org` si el sitio también contesta ahí).
3. **El sitio:** publicar `https://somosamistad.org/.well-known/apple-app-site-association` con el Team ID y el bundle id, y las rutas `/boleto/*`, `/eventos/*`, `/registros/*`, `/a/*`, `/familia` y `/familia/invitacion/*`.

Sin eso, los enlaces se siguen abriendo en el sitio, como hoy.

**En Servidores**, lo mismo para `/servidores` y `/servidores/eventos/<id>` (los que mandan las notificaciones de permisos): *Associated Domains* en `org.somosamistad.servidores`, el archivo de permisos del target Servidores con el mismo `applinks:` y esas dos rutas, con el bundle de Servidores, en el mismo `apple-app-site-association` (y fuera de las de Amistad). El código ya está listo (`StaffLinks`).

**«Agendar».** El detalle del evento agrega el evento (o la función que se elija) al calendario con la hoja del sistema (`EKEventEditViewController`). Desde iOS 17 esa hoja no pide acceso al calendario: no hay que agregar textos de permiso al Info.plist.

### La lista de Servidores sin red

Con el permiso de Entrada, Servidores guarda la lista de asistentes de cada evento en el teléfono (`Application Support/Rosters`, un archivo por evento, protegido hasta el primer desbloqueo y fuera de los respaldos), con la cuenta que la bajó, y la borra al cerrar sesión, cambiar de cuenta o perder el permiso. La primera vez baja completa; después, solo lo que cambió. También guarda mis permisos (`Application Support/Staff`), para abrir sin red: dice «Sin conexión · permisos de hace…» y vuelve a preguntar al volver la red. Detalle, la regla de lo que vence sin red, y por qué archivos y no SwiftData ni GRDB, en «Cómo quedó el paso 7a», en `docs/ARQUITECTURA.md`.

### Escanear en la puerta

Servidores lee el QR del boleto con la cámara (pide permiso con el texto de `NSCameraUsageDescription` del target; si se niega, ofrece Ajustes y buscar a mano) y decide en el teléfono, sin red: revisa la firma Ed25519 del código con las llaves de mis permisos guardados y busca su huella en la lista guardada. Cada entrada marcada se escribe primero en el teléfono (`Application Support/Scans`, un archivo por cuenta y evento, protegido y fuera de los respaldos) y se sube por lotes cuando hay red; lo pendiente (y lo que la API rechazó, que queda retenido) **no** se borra al cerrar sesión: se sube cuando esa misma cuenta vuelva a entrar. Para escanear sin señal hace falta haber abierto el escáner del evento con red en los 12 días anteriores (baja la lista y las reglas de entrada de ayer a hoy + 12). Detalle en «Cómo quedó el paso 7b», en `docs/ARQUITECTURA.md`.

### Taquilla, totales y equipo

Con su permiso en el evento, Servidores vende en puerta y cobra lo que le falta a un registro (Taquilla: efectivo, o terminal con su folio; solo las formas de pago que el evento acepta en puerta), muestra cómo va el evento (Totales: inscritos, llegadas, gafetes y pagos por forma de pago) y deja dar y quitar permisos al equipo y decidir las solicitudes de acceso (Coordinación, dentro de su alcance; nunca Coordinación ni los propios). Todo esto pide red: cobrar mueve dinero y lugares, y no hay ventas sin señal ni cola de cobros. Cada venta y cada cobro llevan su `Idempotency-Key` y se guardan en el teléfono, con los datos exactos que salen, antes de salir: si no hubo respuesta, quedan como «cobro sin confirmar» (también al salir de la pantalla o reiniciar la app), en ese evento no se cobra nada más y «Revisar» vuelve a mandar lo mismo con la misma llave, nunca con otra (la llave queda con su cobro para siempre en el servidor), o le pregunta al servidor por esa llave sin cobrar (`staffPaymentByKey`). Un cobro sin confirmar solo se borra con una respuesta que lo decide o con un descarte confirmado; si con esa llave hay otro cobro, se revisa en el panel. Detalle en «Cómo quedó el paso 7c» y «Cómo quedó el paso 9c, parte Servidores», en `docs/ARQUITECTURA.md`.

## Compilación automática

Cada cambio corre en GitHub Actions (`.github/workflows/ci.yml`):

- **Reglas y archivos generados** (Linux, con Python 3.9, el de una Mac): `check_architecture.py` y `check_privacy.py` (antes, sus autopruebas), la autoprueba de `check_release.py` (que también lo corre como proceso), que el manifiesto, los tokens y los iconos generados estén al día, que cada SVG de los iconos sea lo que dibuja su geometría (`Design/Icons/tools/iconos.py --check`, antes su autoprueba), `check_icons.py` y la autoprueba de `generate_icons.py` (ver «Iconos») y que cada operación tenga sus respuestas de ejemplo con la forma de su selección y sin listas vacías. El schema de la API no está en este repositorio, así que ahí no se validan las operaciones contra él.
- **Paquete en Linux**: compila y prueba `AmistadKit` sin SwiftUI, con las versiones de su `Package.resolved`.
- **Paquete en el simulador** (macOS, Xcode 27): las mismas pruebas, más las pantallas, en un iPhone del simulador.
- **Apps** (macOS, Xcode 27): compila Amistad y después Servidores para el simulador, en el mismo runner, con las versiones de `Apps/Package.resolved` (todas, también las transitivas) y sin resolver otras (`-disableAutomaticPackageResolution`); imprime y sube las que resolvió y falla si alguna versión o revisión difiere de las commiteadas (`scripts/package_versions.py`). Servidores se compila aunque Amistad falle, para ver los dos resultados.
- **Release para iPhone** (macOS, después de «Apps»): primero compila Release **sin** `Config/Local.xcconfig` y espera que falle con el mensaje de la fase; después las dos apps en Release para `generic/platform=iOS`, sin firmar y con llaves de relleno propias del CI (nunca reales), y revisa que cada una lleve su manifiesto de privacidad, su texto de la cámara y su `GoogleService-Info.plist`, e imprime sus direcciones. También con las versiones de `Apps/Package.resolved`, y falla si difieren.

**Cambiar la versión de un paquete de las apps**:

1. En `project.yml`, la `exactVersion` nueva del paquete directo (las transitivas no se piden: salen de él).
2. En tu Mac, `xcodegen generate` y en Xcode *File › Packages › Resolve Package Versions*: Xcode resuelve con la versión nueva y escribe la resolución en `Packages/AmistadKit/Package.resolved`. (O sube el cambio: el CI falla, y su artefacto «versiones-de-los-paquetes» trae esa resolución en `AmistadKit-Package.resolved`.)
3. Copia esa resolución a `Apps/Package.resolved` y deshaz el cambio de `Packages/AmistadKit/Package.resolved` (`git checkout -- Packages/AmistadKit/Package.resolved`: es el de Linux).
4. Commitea `project.yml` y `Apps/Package.resolved` juntos: el diff dice qué paquetes cambiaron, también los transitivos.

Lo mismo a mano:

```sh
python3 scripts/check_architecture.py --self-test && python3 scripts/check_architecture.py
python3 scripts/check_privacy.py --self-test && python3 scripts/check_privacy.py
python3 scripts/check_release.py --self-test
python3 scripts/trusted_documents.py --check
python3 Design/Icons/tools/iconos.py --self-test && python3 Design/Icons/tools/iconos.py --check
python3 scripts/generate_icons.py --self-test && python3 scripts/generate_icons.py   # sin cambios en git
python3 scripts/check_icons.py --self-test && python3 scripts/check_icons.py
swift test --package-path Packages/AmistadKit          # en Linux; en una Mac, con xcodebuild (ver CLAUDE.md)
```

## Lo que falta

- Lo que el dueño debe configurar y lo que solo se comprueba en un teléfono: la lista completa, para seguirla en orden, está en «Antes de publicar», en `docs/ARQUITECTURA.md`. Entre lo primero: las llaves y el equipo de firma (`Config/Local.xcconfig`), el `GoogleService-Info.plist` de cada app, el dominio asociado (sin él, una invitación a la familia se abre en el sitio, no en la app), el aviso de privacidad publicado y el cuestionario de privacidad.
- **El icono de cada app** (`AppIcon.appiconset` está vacío: sin un icono de 1024×1024 la tienda no acepta la app) y las fuentes de la marca.
- Lo que le falta a la API (también lo que pide el Inicio nuevo): una sola lista, en «Lo que le falta a la API», en `docs/ARQUITECTURA.md`.
