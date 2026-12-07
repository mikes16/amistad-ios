# Amistad para iPhone

Las dos apps de Amistad Saltillo para iPhone, en SwiftUI:

- **Amistad**, para toda la iglesia: Inicio, eventos, mensajes, grupos, avisos y boletos.
- **Servidores**, para quienes reciben a la gente en la entrada. Hoy es la base (tema oscuro, sesión y notificaciones); sus pantallas se construyen sobre ella.

Las dos hablan con la misma API de GraphQL (`amistad-api`) y comparten los componentes del design system «Amistad SLW».

## Cómo abrirlo

Necesitas Xcode 16 o más nuevo. El proyecto de Xcode no se commitea: se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partir de `project.yml`.

```sh
brew install xcodegen
xcodegen generate
open Amistad.xcodeproj
```

Elige el esquema **Amistad** o **Servidores** y un simulador con iOS 17 o más nuevo. Para instalar en un teléfono, elige tu equipo en *Signing & Capabilities*.

Cada vez que agregues o muevas archivos, vuelve a correr `xcodegen generate`.

## Cómo está armado

La arquitectura a la que va el código (capas, módulos por funcionalidad, inyección de dependencias y librerías) está en [`docs/ARQUITECTURA.md`](docs/ARQUITECTURA.md). Lo de abajo describe el código como está hoy.

```
project.yml                      Las dos apps, sus Info.plist y sus dependencias
Apps/
  Shared/Sources/                Lo que comparten las dos: sesión, notificaciones, formato de fechas
  Amistad/Sources/               Pantallas de Amistad
  Servidores/Sources/            Pantallas de Servidores
Packages/AmistadKit/
  Sources/AmistadDesign/         Tokens y componentes del design system
  Sources/AmistadAPI/            Cliente de GraphQL, modelos y operaciones
    Operations/*.graphql         Una operación por archivo
  Tests/AmistadAPITests/         Pruebas del cliente y de los modelos
Design/tokens.json               Copia de los tokens del design system
scripts/generate_tokens.py       tokens.json → Tokens.generated.swift
scripts/trusted_documents.py     Operations/*.graphql → trusted-documents/apps-ios.json
trusted-documents/apps-ios.json  Lo que la API necesita para aceptar a estas apps
```

### Design system

`Design/tokens.json` es una copia del design system «Amistad SLW». Si el sistema cambia, copia su `tokens.json` aquí y corre:

```sh
python3 scripts/generate_tokens.py
```

Eso reescribe `Tokens.generated.swift` con los colores de los dos temas (`Palette.amistad`, `Palette.servidores`), espacios, radios, tamaños y estilos de texto. Las pantallas nunca escriben un color o un tamaño a mano: piden `palette.brand`, `Space.s20`, `.textStyle(.titleLg)`.

Los componentes siguen la regla del sistema, «nativo primero»: la barra inferior es `TabView`, la navegación es `NavigationStack`, los interruptores son `Toggle` y compartir es `ShareLink`. Solo se dibuja lo que el sistema no trae (`Shelf`, `Tile`, `MediaThumb`, `StatusTag`, `DateTile`, `Banner`).

Por ahora los textos usan la fuente del sistema. Para empaquetar Inter, Inter Tight y JetBrains Mono solo cambia `TextStyle.font(size:)` en `Theme.swift`.

### API

`GraphQLClient` manda cada operación a `POST /graphql` con los encabezados que pide la API (`X-App`, `X-Platform`, `X-App-Version`, `Authorization` cuando hay sesión e `Idempotency-Key` en las mutaciones que lo requieren). Los errores llegan como `APIError`, y la app decide por su `code` (`unauthenticated`, `maintenance`, `update_required`…), nunca por el mensaje.

**Operaciones registradas.** En producción la API solo ejecuta operaciones que conoce. Por eso cada operación vive en un archivo de `Operations/` y la app manda exactamente ese texto. Cuando agregues o cambies una operación:

1. Edita o crea el archivo `.graphql` (solo ASCII) y agrégalo a `GraphQLDocuments.names`.
2. Corre `python3 scripts/trusted_documents.py`.
3. Copia `trusted-documents/apps-ios.json` a la carpeta `trusted-documents/` de `amistad-api` y despliega la API **antes** de publicar la versión de la app que usa la operación nueva.

La compilación automática falla si el manifiesto no está al día.

**Direcciones.** `AMISTAD_API_URL` y `AMISTAD_SITE_URL` están en `project.yml`. Para probar contra una API local cámbialas ahí y vuelve a generar el proyecto.

### Sesión

El inicio de sesión es con Supabase Auth, el mismo proyecto que valida la API. **Todavía no está conectado:** faltan la dirección del proyecto de Supabase y su llave pública. `SessionStore` ya guarda el token en el llavero y lo entrega al cliente; ahí entra el SDK de Supabase.

Mientras tanto, en compilaciones de desarrollo se entra con un token `dev:<uuid>` contra una API local que tenga `AUTH_DEV_TOKENS=true`: desde «Más → Iniciar sesión», o con la variable de entorno `AMISTAD_DEV_TOKEN` en el esquema.

### Notificaciones

La API envía las notificaciones por Firebase Cloud Messaging, así que el teléfono se registra con el token de Firebase, no con el de Apple. `PushManager` hace todo el recorrido:

1. Pide el permiso cuando la persona toca «Activar notificaciones» (en «Más → Notificaciones»), nunca al abrir la app.
2. Recibe el token de Apple, se lo pasa a Firebase y recibe el token de FCM.
3. Registra el teléfono con `registerDevice`. La API lo pide con sesión: un teléfono sin cuenta no recibe notificaciones.
4. Al tocar una notificación lee `type`, `id` y `link`. Un aviso abre su pantalla; lo que todavía no tiene pantalla en la app abre su página en el sitio.
5. Al cerrar sesión da de baja el teléfono con `unregisterDevice`.

Para encenderlas hace falta, una sola vez:

- Crear en Firebase una app de iOS por cada identificador (`org.somosamistad.amistad` y `org.somosamistad.servidores`) y subir la llave de APNs de la cuenta de Apple.
- Bajar el `GoogleService-Info.plist` de cada una a `Apps/Amistad/Resources/` y `Apps/Servidores/Resources/`. No se commitean.
- Activar *Push Notifications* en el identificador de cada app en la cuenta de Apple.

Sin el `GoogleService-Info.plist` la app funciona igual; solo no recibe notificaciones.

## Compilación automática

Cada cambio corre en GitHub Actions (`.github/workflows/ci.yml`): las pruebas de `AmistadKit`, la revisión de que tokens y manifiesto estén al día, y la compilación de las dos apps para el simulador.

```sh
swift test --package-path Packages/AmistadKit
```

## Lo que falta

- Inicio de sesión con Supabase y completar el perfil.
- Registro a eventos y pago; detalle de grupo y «Quiero unirme»; familia.
- Reproductor de mensajes dentro de la app, con «Seguir viendo».
- Las pantallas de Servidores: Hoy, escanear, taquilla.
- Fuentes de la marca e icono de cada app.
- Lo que el Inicio nuevo pide y la API todavía no trae (tipos de grupo con color, «Invita», tarjetas de «Conoce Amistad», serie actual): está descrito en el documento de contratos del backend.
