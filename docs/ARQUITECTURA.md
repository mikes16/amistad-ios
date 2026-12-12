# Arquitectura de las apps de iPhone

Cómo se construyen Amistad y Servidores para iPhone. Este documento manda sobre el código: si el código y el documento no coinciden, se corrige uno de los dos en el mismo cambio.

Estado: **vigente**. Desde el paso 1 del plan el código sigue esta estructura. Lo que se hizo distinto a lo escrito, o que el documento no decía, está en «Cómo quedó el paso N» de cada paso (del 1 al 8b). Lo que guarda el teléfono, la privacidad, los iconos, lo que le falta a la API y lo que queda antes de publicar tienen cada uno su sección, al final.

## En una página

| Tema | Decisión |
|---|---|
| Interfaz | SwiftUI. UIKit solo donde SwiftUI no llega (cámara, hoja de pago, pase de billetera) |
| Patrón de pantalla | MVVM: una vista y un view model por pantalla, con `@Observable` |
| Arquitectura | Clean Architecture en tres capas por funcionalidad: dominio, datos y presentación |
| Módulos | Un módulo de Swift Package por funcionalidad. Ninguna funcionalidad importa a otra |
| Inyección de dependencias | Por inicializador, con protocolos, armada en un solo lugar (`AppContainer`). Sin librería |
| Navegación | `NavigationStack` con rutas tipadas. La app decide a dónde se va; las funcionalidades solo avisan |
| Concurrencia | `async/await`. Los view models viven en el hilo principal (`@MainActor`) |
| Red | `URLSession` con el cliente de GraphQL propio que ya existe |
| Librerías externas | Solo donde Apple no trae la pieza: YouTubePlayerKit, Supabase, Stripe y Firebase, con versión exacta |
| iOS mínimo | iOS 17. Se compila con Xcode 27 |

## Las tres capas

Las dependencias siempre apuntan hacia el dominio. El dominio no sabe que existen SwiftUI, GraphQL ni ninguna librería.

```mermaid
flowchart LR
    P["Presentación<br/>vistas y view models"] --> D["Dominio<br/>entidades, protocolos<br/>y casos de uso"]
    X["Datos<br/>operaciones GraphQL,<br/>DTOs y repositorios"] --> D
    A["App<br/>AppContainer y rutas"] --> P
    A --> X
```

| Capa | Qué contiene | Puede importar | No puede importar |
|---|---|---|---|
| Dominio | Entidades, protocolos de repositorio, casos de uso | `Foundation`, `AmistadCore` | SwiftUI, `AmistadAPI`, librerías externas |
| Datos | Operaciones `.graphql`, DTOs, mapeo a entidades, repositorios reales | `AmistadAPI`, `AmistadCore` | SwiftUI |
| Presentación | Pantallas, componentes de esa funcionalidad y view models | SwiftUI, `AmistadDesign`, `AmistadCore` | `AmistadAPI` |

Así se cumplen los principios SOLID sin ceremonia:

- **Una sola responsabilidad.** La vista dibuja, el view model decide qué se muestra, el caso de uso aplica una regla, el repositorio trae y guarda.
- **Abierto a extensión.** Una funcionalidad nueva es un módulo nuevo; no se toca el de otra.
- **Sustitución e interfaces chicas.** Cada repositorio es un protocolo corto, propio de quien lo usa. En pruebas y en vistas previas se cambia por uno falso.
- **Inversión de dependencias.** La presentación y los casos de uso dependen del protocolo; la implementación con GraphQL se conecta desde fuera.

### Dónde se es pragmático

- **Caso de uso solo cuando hay una regla.** Si el view model solo pide una lista, llama al repositorio. Se escribe un caso de uso cuando combina repositorios o decide algo (registrarse a un evento, validar un boleto sin conexión, armar la cola de entradas).
- **Un DTO por operación, privado de la capa de datos.** El dominio nunca es `Decodable`. Cuesta un mapeo por operación y a cambio la API puede cambiar de forma sin tocar pantallas.
- **Las reglas de negocio viven en la API.** Cupo, precios y permisos no se recalculan en el teléfono. El dominio de la app es chico a propósito.

## Módulos

Todo vive en el paquete local `Packages/AmistadKit`. Las apps son delgadas: arman las dependencias y la navegación. El árbol es a dónde se va: `RegistrationFeature` llegó en el paso 3a, el pago con tarjeta en el 3b, los boletos, la billetera y la lista de espera en el 3c, `FamilyFeature` en el 6 y `StaffFeature` en el 7a, con escanear en el 7b y taquilla, totales y equipo en el 7c.

```
Packages/AmistadKit/Sources/
  AmistadDesign/            Design system: tokens, componentes (imágenes con AsyncImage), el QR
                            de un boleto y los iconos propios (IconImage y su catálogo, generado
                            de Design/Icons/)
  AmistadCore/              Dominio compartido: Event, Message, Group, Announcement, Person,
                            FamilyMember, PagedList (las cargas de una lista por páginas),
                            RegistrationChanges y FamilyChanges (quién cambió qué),
                            LocalizedText, CalendarDay, Page, AppError, ViewState,
                            RetryKey (una llave por acción), Money (pesos a centavos),
                            LinkTarget y SiteLink (a dónde lleva un enlace), NotificationInbox,
                            Hex, ProtectedFiles (los archivos de los almacenes) y AmistadIcon
                            (el tipo de los iconos, generado)
  AmistadAPI/               Transporte de GraphQL: cliente, encabezados, errores,
                            operaciones registradas. Sin modelos de negocio
  HomeFeature/
  EventsFeature/            Lista y detalle de eventos
  RegistrationFeature/      Registro, «Mis eventos», mi registro y cancelarlo, boletos;
                            pago con tarjeta, boletos (también sin señal), billetera y
                            lista de espera
  MessagesFeature/          Mensajes, series y reproductor
  GroupsFeature/            Directorio de grupos y «Quiero unirme»
  FamilyFeature/            «Mi familia»: agregar, editar, quitar, invitar, salir;
                            «¿Eres tú?» para aceptar una invitación
  AnnouncementsFeature/     Buzón de avisos y preferencias de notificación
  AccountFeature/           Sesión, perfil, «Más», «Mi cuenta», mantenimiento y versión
                            (ServiceGate) y el aviso de privacidad (LegalLinks)
  StaffFeature/             Servidores: la entrada (tres estados), «Hoy», mis eventos, un
                            evento según mis permisos, la lista guardada sin red y buscar
                            (7a); escanear (7b); taquilla, totales y equipo (7c), con los
                            cobros sin confirmar guardados por cuenta y evento
Apps/
  Shared/                   Lo que comparten las dos apps: arranque, inicio de sesión (Supabase),
                            notificaciones, llavero
  Amistad/                  AppContainer, rutas y barra inferior de Amistad; la hoja de pago
                            con tarjeta (Stripe), solo aquí; Resources/ con su manifiesto de
                            privacidad; Sources/Preview/ con el contenedor de vista previa
  Servidores/               AppContainer, rutas (StaffRoute), enlaces (StaffLinks) y
                            pestañas de Servidores; igual, Resources/ y Sources/Preview/
  Package.resolved          Las versiones de todos los paquetes de las apps (23)
Config/                     Las llaves de compilación (*.xcconfig; Local.xcconfig no se commitea)
```

Reglas entre módulos:

- Una funcionalidad depende de `AmistadCore`, `AmistadDesign` y `AmistadAPI`, nunca de otra funcionalidad.
- `AmistadDesign` depende de `AmistadCore` por el tipo de los iconos (`AmistadIcon`), que también guardan los view models: ver «Iconos».
- Una entidad que usan dos funcionalidades vive en `AmistadCore`. Si solo la usa una, vive en esa.
- Una librería externa se importa en **un solo archivo** que la envuelve. El resto de la app usa el envoltorio, no la librería.

## Anatomía de una funcionalidad

Todas se ven igual. El ejemplo es Avisos.

```
AnnouncementsFeature/
  Domain/
    AnnouncementsRepository.swift          protocolo
  Data/
    Operations/Announcements.graphql
    AnnouncementDTO.swift                  Decodable, interno
    GraphQLAnnouncementsRepository.swift   implementación real
  Presentation/
    AnnouncementsViewModel.swift           estado y acciones
    Views/
      AnnouncementsScreen.swift            vista: lo único que importa SwiftUI
  Preview/
    FakeAnnouncementsRepository.swift      datos de ejemplo para vistas previas y pruebas
  AnnouncementsFeature.swift               lo único público hacia la app
```

**Dominio.** Un protocolo que dice qué se necesita, no cómo se consigue.

```swift
public protocol AnnouncementsRepository: Sendable {
    func inbox(after cursor: String?) async throws -> Page<Announcement>
    func markRead(upTo id: Announcement.ID) async throws
}
```

**Datos.** La única capa que conoce GraphQL. Decodifica a un DTO y lo convierte a la entidad.

```swift
struct GraphQLAnnouncementsRepository: AnnouncementsRepository {
    let api: GraphQLClient

    func inbox(after cursor: String?) async throws -> Page<Announcement> {
        var variables: [String: JSONValue] = ["first": .int(20)]
        if let cursor { variables["after"] = .string(cursor) }
        let data = try await api.perform(Operations.announcements, variables: variables)
        return data.announcements.toDomain()
    }
}

enum Operations {
    static let announcements = GraphQLOperation<AnnouncementsDTO>("Announcements", bundle: .module)
}
```

`GraphQLClient` y `GraphQLOperation` son los que ya existen en `AmistadAPI`. Lo único que cambia es que la operación dice de qué módulo sale su archivo `.graphql`.

**Presentación.** El view model recibe el protocolo por el inicializador y expone un solo estado.

```swift
@MainActor @Observable
public final class AnnouncementsViewModel {
    public private(set) var state: ViewState<[Announcement]> = .loading
    private let repository: AnnouncementsRepository

    public init(repository: AnnouncementsRepository) {
        self.repository = repository
    }

    public func load() async {
        do {
            state = .loaded(try await repository.inbox(after: nil).nodes)
        } catch {
            state = .failed(AppError(error))
        }
    }
}
```

```swift
public struct AnnouncementsScreen: View {
    @State private var model: AnnouncementsViewModel

    public init(model: AnnouncementsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        content.task { await model.load() }
    }
}
```

Reglas de la presentación:

- La vista no llama a repositorios ni a la API. Solo lee `model.state` y llama métodos del view model.
- El view model no importa SwiftUI. Expone datos ya listos para pintar: textos, fechas con formato, qué botones se ven.
- Las vistas viven en `Presentation/Views/`. Es la única carpeta de una funcionalidad que importa SwiftUI.
- Un solo `ViewState` por pantalla: cargando, con datos, vacío o con error. Nada de tres banderas sueltas.
- Colores, tamaños y componentes salen de `AmistadDesign`. Ninguna pantalla escribe un color a mano.

## Inyección de dependencias

La inyección de dependencias es práctica normal en iOS. Lo que no es común es un contenedor como los de Android (Hilt, Koin): Apple no trae uno, y con SwiftUI no hace falta. Aquí se hace a mano, en tres piezas:

1. **Por inicializador.** Cada clase recibe lo que necesita como protocolo. No hay singletons ni `shared`.
2. **Un solo lugar que arma todo.** `AppContainer`, en cada app, crea el cliente, la sesión y los repositorios reales, y fabrica los view models.
3. **El entorno de SwiftUI para entregarlo.** El contenedor viaja por `@Environment`; es el mecanismo de Apple.

```swift
@MainActor
final class AppContainer {
    let api: GraphQLClient
    let session: any AccountSession

    private(set) lazy var announcements: AnnouncementsRepository =
        AnnouncementsFeature.liveRepository(api: api)

    func makeAnnouncementsViewModel() -> AnnouncementsViewModel {
        AnnouncementsViewModel(repository: announcements)
    }
}
```

Para vistas previas existe `AppContainer.preview`, armado con los repositorios falsos de cada funcionalidad, en la carpeta `Preview/` de cada app (el código de producción no usa nada de `Preview/`: lo revisa el script de reglas). Una pantalla se puede ver y probar sin red.

**Todo view model que fabrica el contenedor cae en un `@State`.** El de su pantalla (que lo recibe en su `init` con `State(initialValue:)`, como `TodayScreen` o `AccountScreen`) o el de un slot de la app (`GroupDetailSlot` en Amistad, `StaffSignInSlot` en Servidores). Nunca vive solo en un closure de `body`, pasado a una vista que lo recibe con `@Bindable` o `let`: cada redibujo de la raíz haría otro y se perdería lo que llevaba (revisión del PR #10: al volver de la hoja de Apple cambia `scenePhase`, la raíz se redibuja y la respuesta llegaba a un `SignInViewModel` nuevo, sin el `nonce` que se pidió: «No pudimos iniciar sesión»). Lo que vive lo que vive la app (la entrada de Servidores, «Completar perfil») lo guarda el contenedor.

No se usa librería de inyección (Factory, swift-dependencies, Swinject). Son buenas, pero funcionan como un registro global: esconden de qué depende cada clase, que es justo lo que el inicializador deja a la vista. Con menos de veinte repositorios, hacerlo a mano es más corto que configurarlas. Si el grafo crece, Factory se puede meter después sin tocar las funcionalidades.

## Navegación

- Cada pestaña tiene su `NavigationStack` con una lista de rutas tipadas.
- Las rutas de toda la app viven en la app (`AppRoute`), no en las funcionalidades.
- Una funcionalidad no sabe a dónde lleva un toque: avisa con un closure («tocaron este evento») y la app decide.
- Los enlaces de una notificación y los del sitio (`/a/<id>`, `/eventos/<id>`, `/registros/<id>`, `/boleto/<token>`, `/familia`, `/familia/invitacion/<token>`) se convierten a `AppRoute` en un solo lugar: qué abre cada uno lo decide `LinkTarget` (`AmistadCore`, con pruebas) y `AppLinks` lo vuelve ruta. En Servidores, igual: `/servidores` y `/servidores/eventos/<id>` los decide `StaffLinkTarget` y `StaffLinks` los vuelve `StaffRoute`.
- Elegir, confirmar y pagar van en hoja inferior (`.sheet`), como marca el design system.

## Datos

- **GraphQL.** Cada operación es un archivo `.graphql` dentro de la carpeta `Data/Operations` de su funcionalidad. La app manda ese texto exacto y `scripts/trusted_documents.py` recorre todas esas carpetas para armar el manifiesto que la API necesita.
- **Errores.** La capa de datos convierte los errores de la API a `AppError`. La app decide por el `code` (`unauthenticated`, `maintenance`, `update_required`), nunca por el mensaje. Con `validation_failed`, la API dice además qué dato está mal y por qué (`extensions.fields`): `ServerError.fields` lo trae y la capa de datos de cada funcionalidad lo convierte a los datos de su pantalla (Familia: `MemberRejected`), para mostrar el mensaje junto a su campo.
- **Reintentos.** Las mutaciones que registran, cobran o marcan una entrada llevan `Idempotency-Key`; la llave se crea en el caso de uso y se repite en el reintento.
- **Caché.** Cada view model se queda con lo último que cargó mientras vive su pantalla (o la app, como Inicio); los repositorios no guardan nada. En el teléfono solo se guarda lo que debe abrir sin señal o recordarse entre arranques, en sus almacenes: ver «Lo que se guarda en el teléfono». Las imágenes van por la caché del sistema (`URLCache`).
- **Sin conexión en Servidores.** La lista de asistentes de cada evento se guarda en un archivo por evento, detrás de un protocolo de dominio (`RosterStore`), con dueño, protegido y fuera de los respaldos; no en SwiftData ni GRDB. Mis permisos también se guardan, para entrar sin red (`OfflineProfile`). Por qué, con qué tiempos con 5 000 registros, y la regla de lo que vence sin red, en «Cómo quedó el paso 7a». Las entradas marcadas sin señal van en un archivo por cuenta y evento (`ScanStore`), con sus propias reglas: lo pendiente no se borra con la lista ni al cerrar sesión (ver «Cómo quedó el paso 7b»).

### Por qué no Apollo

Apollo iOS es la librería de GraphQL más usada y genera los tipos de Swift a partir del schema. No se adopta por ahora por tres razones: su generador de código solo corre en macOS, así que cada cambio de operación pediría un paso en una Mac; trae una caché normalizada que esta app no necesita; y el cliente propio ya manda las operaciones registradas como la API las espera.

Lo que se pierde es la revisión automática de tipos: si un DTO escrito a mano no coincide con la API, la app compila y falla al leer la respuesta. Se compensa con dos revisiones automáticas:

- `scripts/operations/check_operations.mjs` valida cada operación contra el schema de la API.
- El mismo script genera dos respuestas de ejemplo por operación a partir del schema y una prueba decodifica las dos con el DTO. La llena trae cada opcional con valor y cada lista con un elemento. La mínima trae cada opcional en `null` (una lista opcional también) y cada lista no nula con un elemento que a su vez es mínimo, así que los opcionales de lo que viene en listas también se prueban en `null`. Un campo mal escrito o un opcional mal declarado, en cualquier nivel, truena en la prueba, no en el teléfono. El script falla si una respuesta trae una lista vacía.

Lo que protege a las versiones ya instaladas no es Apollo: es que la API no rompa las operaciones registradas en `trusted-documents/`.

Como el cliente queda detrás de los repositorios, cambiar a Apollo más adelante toca solo la capa de datos.

## Sesión

**La API nunca destruye la sesión; solo Supabase decide si existe.** La API contesta `unauthenticated` también cuando ella no pudo verificar un token bueno, así que un rechazo, por sí solo, nunca cierra la sesión. Lo que pasa con una llamada a la que la API contesta `unauthenticated`:

1. **Token rechazado que no es el vigente ni el de la última renovación** (Supabase lo renovó mientras la llamada iba en camino, o era de una sesión anterior): la llamada falla con `sessionUnverified` y la sesión no se toca. **No** se repite con el token vigente: `tokenRejected` solo recibe el token, no sabe de quién era, y la llamada pudo salir con otra cuenta (salir y entrar con otra mientras iba en camino); repetirla con el token de ahora la haría a nombre de quien no la pidió.
2. **Token rechazado y vigente:** se le pide a Supabase una renovación de verdad (`refreshSession()`, aunque el token no haya vencido).
   - Supabase dice que la sesión ya no existe: se cierra con el aviso «Tu sesión terminó», una vez.
   - Renueva bien: `GraphQLClient` repite esa petición **una vez** con el token nuevo. Es seguro en mutaciones: es la misma petición, byte por byte, con la misma `Idempotency-Key`.
   - El token recién renovado también se rechaza: la llamada falla con `sessionUnverified` («No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.»). La sesión sigue abierta, sin aviso y sin más reintentos.
   - Falla la red o el servicio al renovar: igual, `sessionUnverified` y la sesión intacta.
   - La renovación devuelve el mismo token que se rechazó: no renovó. Cuenta como fallida (`sessionUnverified`, con su enfriamiento); si contara como renovada, cada rechazo de ese token se repetiría con él mismo para siempre.
3. **Sin token pero con sesión** (`.unavailable`: no hubo conexión para renovarlo, o el servicio tardó): la llamada va sin token y un `unauthenticated` es `sessionUnverified`, no «Tu sesión terminó».
4. **Una renovación a la vez, con enfriamiento de 30 segundos.** La última renovación se recuerda, con cómo terminó y cuándo:
   - en curso para ese token: los rechazos del mismo token la comparten;
   - terminó bien (de A a B): un rechazo tardío de A se repite con B, sin límite de tiempo; un rechazo de **B** dentro del enfriamiento es `sessionUnverified` sin pedir otra renovación (el token recién renovado tampoco pasó);
   - terminó mal (falló o pasó el tope): dentro del enfriamiento, un rechazo del mismo token es `sessionUnverified` sin volver a pedir; pasado el enfriamiento, el siguiente rechazo del token vigente lo intenta de nuevo.

   Sin el enfriamiento, una renovación fallida se quedaba recordada hasta reiniciar la app, y con la API rechazando también el token nuevo cada llamada costaba una renovación en Supabase.
5. **Tope de espera de 8 segundos.** Hay una sola petición de token en curso por sesión, compartida por todas las llamadas, y su tope cuenta desde que empezó: quien llega cuando ya lo pasó sigue de inmediato como `.unavailable`, sin esperar; cuando la petición termina, la siguiente llamada pide una nueva. Con Supabase colgado y el token vencido, solo la primera llamada espera, no cada pantalla. Una renovación que tarda más del tope cuenta como fallida (y entra al enfriamiento).

Cómo se arma:

- `AccessTokenProviding` (`AmistadAPI`): `accessToken()` devuelve `AccessToken` (`.bearer`, `.unavailable`, `.signedOut`) y `tokenRejected(_:)` devuelve `TokenRejection` (`.retry(with:)`, `.sessionEnded`, `.unverified`). Lo implementa `UserSession` (`credential()` y `tokenRejected(_:)`), a través de `AccountFeature.tokenProvider(for:)`. El enfriamiento y el reloj se inyectan (`UserSession(authenticator:timeout:cooldown:now:)`); las pruebas mueven el reloj a mano.
- `Authenticator.refresh()` es la renovación a la fuerza. `SupabaseAuthenticator` la hace con `refreshSession()`: Supabase borra la sesión guardada solo cuando su servidor dice que ya no existe (`session_not_found`, `refresh_token_not_found`, `refresh_token_already_used`…), y si solo falló la red la deja. Por eso, después de un error, «ya no hay sesión guardada» quiere decir «ya no existe». Una renovación que termina cuando la sesión ya cambió (se salió, o se entró con otra) Supabase no la guarda. Un token de desarrollo no se renueva: si la API lo rechaza, ya no sirve.
- Si al pedir el token Supabase ya no tiene la sesión, también se cierra con el aviso, una vez.
- Los topes los pone `withDeadline` (`AccountFeature/Presentation/Deadline.swift`): pasado el tiempo sigue sin esperar y **cancela** lo que tardaba. La cancelación es cooperativa: lo que siga después de una pausa revisa `Task.isCancelled` (las llamadas de red lo hacen solas).

**Generación.** `SessionStatus.generation` cambia en cada entrada y cada salida. Los view models que guardan datos de la cuenta (lo mío de Inicio, «Más», «Mi cuenta», «Completar perfil», la entrada de Servidores y sus pantallas, el buzón de avisos y las preferencias de notificaciones) anotan con qué generación pidieron cada cosa: una respuesta que llega con otra generación se descarta, y lo que ya tenían de otra generación no se muestra. Por lo mismo, toda pantalla con datos de la cuenta recarga cuando cambia la generación (`.task(id: model.sessionGeneration)`), no cuando cambia `isSignedIn`: un cambio de generación sin cambio de `isSignedIn` la dejaría en carga. Lo que muestra mis registros (Inicio, «Mis eventos», el detalle de un registro y la barra de registro de un evento) recarga también cuando me registro o cancelo, con `.task(id: model.reloadKey)`: ver «Mis registros cambian sin reiniciar» en «Cómo quedó el paso 3a». Lo que muestra mi familia («Mi familia» y la barra) recarga igual cuando cambia (`FamilyChanges`), y unirme a una familia o salir de una cuenta también como cambio de mis registros: ver «Cómo quedó el paso 6».

**Lo que se lanzó para una sesión no actúa sobre la siguiente.**

- Cerrar la sesión cancela su registro del teléfono (`deviceSync`), y `PushManager` no llama a la API si ya lo cancelaron: un registro de A que llegara cuando ya entró B le pasaría la instalación a A.
- La baja que pasa su tope se cancela, y el bloque de salida no da de baja si ya lo cancelaron o si la generación ya no es la suya. Si no, con el registro de A colgado: salir (pasa el tope), entrar con B y soltarse el registro daba de baja la instalación de B.

**Salir.** «Cerrar sesión» está siempre que hay sesión, también mientras cargan los datos o si fallaron («Mi cuenta», «Completar perfil» y la entrada de Servidores). «Borrar mi cuenta» sí necesita los datos cargados. Salir:

- es idempotente: un cierre en curso absorbe a los demás;
- nunca termina con el aviso de sesión vencida, aunque la sesión se estuviera cerrando sola;
- da de baja el teléfono primero, con tope de 8 segundos: si la baja falla o tarda, se sale igual;
- muestra «Cerrando sesión…» mientras tanto, y no deja tocar dos veces;
- deja sin efecto los rechazos y las renovaciones que lleguen mientras se sale o después: ya no renuevan, no avisan y no vuelven a guardar la sesión.

**Entrar.** El registro del teléfono va en segundo plano: no retrasa el fin del inicio de sesión, y salir lo espera antes de dar de baja. Si el primer `me` después de entrar falla, se reintenta con esperas de 2, 5, 15 y 30 segundos, y otra vez al volver al frente.

**«Completar perfil» y las hojas de la raíz.** Ninguno se presenta encima del otro, y ninguno espera para siempre:

- «Completar perfil» nunca se pide encima de otra hoja de la raíz: las hojas que se abren debajo de `.accountGate(_:)` van con `.gatedSheet(...)`, que le avisan al abrirse y al terminar de cerrarse, y el perfil espera. La hoja también suelta su retención si su vista desaparece y, como red de seguridad, un segundo después de que su binding vuelve a falso si SwiftUI no avisó que terminó de cerrarse (`onDismiss`).
- Al revés, mientras «Completar perfil» tapa la app (`isCovering`: se pide, o todavía se está cerrando), lo que abre una notificación espera en `RootView` y se abre cuando el perfil queda completo y la pantalla terminó de cerrarse; si en lugar de completarlo se salió de la cuenta, ya no se abre. Antes, abrir esa hoja retiraba la pantalla obligatoria. El aviso de la sesión también espera a que la pantalla termine de cerrarse. La misma red de seguridad de un segundo cubre la pantalla.

**Volver al frente.** El llavero no se abre hasta el primer desbloqueo del teléfono: si al arrancar no se pudo leer la sesión, la app la vuelve a buscar cada vez que vuelve al frente y, si la hay, la abre. Mientras hay un inicio de sesión en curso no abre nada: la sesión que Supabase acaba de guardar la abre la entrada (antes se abría dos veces, con dos generaciones y dos registros del teléfono).

**Instalación nueva.** El llavero sobrevive a desinstalar la app. En la primera apertura de una instalación (marca `session-storage-ready` en `UserDefaults`), `SupabaseAuthenticator` borra del llavero la sesión de Supabase, el verificador de PKCE, el token de desarrollo y el token del paso 1 (`access-token`). Solo lo hace con los datos protegidos disponibles (`UIApplication.shared.isProtectedDataAvailable`, en el hilo principal; el autenticador se crea desde `AppDelegate`). Antes del primer desbloqueo (la app puede arrancar en segundo plano) `UserDefaults` se lee vacío, así que faltaría la marca aunque la instalación no sea nueva, y no se puede confiar en que el llavero se niegue a borrar: el borrado puede funcionar sin descifrar el elemento y se llevaría una sesión válida. Entonces no borra nada ni deja la marca, y lo intenta en la siguiente apertura. Tampoco deja la marca si algún borrado falló.

## Librerías

Primero lo de Apple. Una librería externa entra solo si Apple no trae la pieza y escribirla a mano sería peor.

| Para qué | Qué se usa | De quién | Por qué |
|---|---|---|---|
| Interfaz | SwiftUI | Apple | |
| Estado de pantalla | Observation (`@Observable`) | Apple | Reemplaza a `ObservableObject` desde iOS 17 |
| Red | `URLSession` | Apple | |
| Imágenes | `AsyncImage` | Apple | Con la caché del sistema (`URLCache`). No precarga ni reduce la imagen al tamaño en que se pinta: si en estantes con muchas fotos se nota, Nuke es la candidata |
| Video | YouTubePlayerKit 2.0.5 (fija) | Externa | Los mensajes son videos de YouTube y sus condiciones obligan a usar su reproductor oficial. `AVPlayer` de Apple no puede reproducirlos. Vive en un solo archivo de la app (`Apps/Amistad/Sources/Player/YouTubePlayerSlot.swift`; el script de reglas lo revisa) |
| Inicio de sesión | Supabase (`Auth`, 2.55.8 exacta) y `AuthenticationServices` | Externa y Apple | La API valida tokens de Supabase. «Iniciar sesión con Apple» es nativo |
| Pago | Stripe (`stripe-ios` 27.0.0 exacta, solo `StripePaymentSheet`) con Apple Pay | Externa | La API crea el cobro en Stripe y entrega su `clientSecret`; la hoja de Stripe cobra con tarjeta (y 3-D Secure) sin que los datos pasen por la app. Solo ese producto: los demás (`Stripe`, `StripePaymentsUI`, `StripeIdentity`…) traen pantallas que la app no usa. La versión va fija (`exactVersion`), no «desde»: la app depende del orden interno de su hoja (ver «Cómo quedó el paso 3b») |
| Notificaciones | Firebase Messaging (12.19.3 exacta) | Externa | La API envía por Firebase |
| Billetera | PassKit | Apple | Solo bajar el pase que firma la API y entregarlo a la hoja del sistema, en un archivo (`WalletPass.swift`) |
| Agregar al calendario | EventKitUI | Apple | La hoja del sistema (`EKEventEditViewController`): desde iOS 17 no pide acceso al calendario. En un archivo (`AddToCalendarSheet.swift`) |
| Mapas | La app de Mapas, por el enlace `mapsUrl` del evento | Apple | No hay mapa dentro de la app |
| Leer el QR | AVFoundation | Apple | `AVCaptureMetadataOutput` con `.qr`, con linterna; en un solo archivo (`QRCamera.swift`). Por qué no VisionKit: «Cómo quedó el paso 7b» |
| Verificar boletos sin señal | CryptoKit (swift-crypto en Linux) | Apple | Los boletos van firmados con Ed25519; la firma y las huellas viven en un solo archivo (`AmistadAPI/Cryptography.swift`) |
| Llavero | Security | Apple | |
| Pruebas | Swift Testing y XCTest | Apple | |
| Formato del código | `swift format` | Apple | Viene con Xcode |

Todas las versiones son fijas, también las transitivas: las directas con `exactVersion` en `project.yml`, y las 23 que se resuelven (directas y transitivas) en `Apps/Package.resolved`. Un cambio de versión es siempre un commit de ese archivo (cómo: README, «Cambiar la versión de un paquete de las apps»). Xcode 27 lee y escribe la resolución de las apps en el `Package.resolved` del paquete local (`Packages/AmistadKit/Package.resolved`), no en el proyecto: cada vez que se genera el proyecto (en la Mac y en el CI; XcodeGen solo corre en macOS), `scripts/copy_package_resolved.sh` (lo llama XcodeGen) copia ahí `Apps/Package.resolved`, y en el CI las compilaciones corren con `-disableAutomaticPackageResolution`; después `scripts/package_versions.py` compara lo que Xcode resolvió (`workspace-state.json`) con lo commiteado y falla si alguna versión o revisión difiere («Apps» y «Release para iPhone»; en la Mac, a mano antes de archivar). Después de generar, git muestra ese archivo modificado: no se commitea (el commiteado del paquete es el de Linux: swift-crypto y swift-asn1). Ver «Cómo quedó el paso 8c».

Lo que **no** se usa y por qué:

- **Alamofire o Moya.** `URLSession` con `async/await` ya cubre lo que hacían.
- **The Composable Architecture (TCA).** Es una arquitectura completa, con curva de aprendizaje alta; MVVM con casos de uso da lo mismo para una app de este tamaño.
- **Combine o RxSwift.** `async/await` y `@Observable` los reemplazan.
- **Nuke, Kingfisher o SDWebImage.** `AsyncImage` con la caché del sistema alcanza hoy; si hiciera falta precargar o reducir imágenes, se elige una (Nuke).

Límite a saber: YouTube no permite seguir reproduciendo el audio con la app en segundo plano. No es una limitación de la librería, es de sus condiciones.

## Pruebas

| Qué | Cómo | Dónde corre |
|---|---|---|
| View models y casos de uso | Con repositorios falsos, sin red | Linux y simulador de iOS |
| Mapeo de DTO a entidad | Decodificando las respuestas de ejemplo generadas del schema | Linux y simulador de iOS |
| Repositorios reales | Capturando la petición sin red (`AmistadTestSupport`): operación, documento, cada variable, `Idempotency-Key`, y la respuesta de ejemplo convertida en entidad | Linux y simulador de iOS |
| Cliente de GraphQL | Encabezados, errores e idempotencia | Linux y simulador de iOS |
| Operaciones GraphQL | Validadas contra el schema de la API (`node scripts/operations/check_operations.mjs --schema <ruta>`) | Donde esté el schema |
| Pantallas y las dos apps | Compilan para el simulador, y en Release para iPhone | macOS (compilación automática) |
| Privacidad y Release | `check_privacy.py` (el manifiesto contra el código) y `check_release.py` (lo que Release necesita), con su autoprueba | Linux |
| Iconos | `IconTests` (la tabla de `AmistadIcon` contra los SVG y el catálogo); `Design/Icons/tools/iconos.py --check`, `generate_icons.py` y `check_icons.py`, con su autoprueba | Linux (y el simulador, `IconTests`) |

Cada funcionalidad nueva llega con las pruebas de su view model, de su mapeo y de su repositorio real.

### Compilar y probar sin Mac

Todo lo que no es SwiftUI compila y se prueba en Linux: `AmistadCore`, `AmistadAPI` y, de cada funcionalidad, el dominio, los datos y los view models. Eso es posible justo porque los view models no importan SwiftUI.

```sh
sudo bash scripts/install_swift_linux.sh
swift test --package-path Packages/AmistadKit
```

Cómo se logra:

- En Linux, `Package.swift` deja fuera `AmistadDesign` y la carpeta `Presentation/Views/` de cada funcionalidad.
- Donde Apple y Linux difieren se importa con condición: `CryptoKit` o `Crypto` (swift-crypto), y `FoundationNetworking` para `URLSession`.
- Las pantallas, las vistas previas y las dos apps solo compilan en macOS; eso lo cubre la compilación automática de GitHub.
- En una Mac el paquete se prueba en el simulador de iPhone (`xcodebuild test -scheme AmistadKit-Package`), no con `swift test`: este compila para macOS y las pantallas usan piezas que solo existen en iOS.

## Herramientas y versiones

- **iOS mínimo: 17.** Es lo que pide `@Observable`.
- **Xcode 27.** Desde abril de 2027 Apple solo acepta en el App Store apps compiladas con el SDK de iOS 27. La compilación automática corre con Xcode 27 (imagen `xcode-27` de GitHub).
- **Swift.** Modo de lenguaje 5 con las advertencias de concurrencia encendidas; cada módulo pasa a modo 6 cuando compile limpio.
- **Proyecto.** Se sigue generando con XcodeGen a partir de `project.yml`. Las llaves de compilación viven en `Config/*.xcconfig`: `Shared` (direcciones) se commitea y `Local` (lo del dueño) no. Debug funciona sin llaves; Release no compila sin lo que la tienda necesita.
- **Idioma.** Código, tipos y nombres de archivo en inglés. Textos de la app, comentarios y documentación en español. Dos excepciones, explicadas en «Iconos»: el nombre de cada icono y el programa que los dibuja (`Design/Icons/tools/`).

## Reglas que revisa la compilación automática

Un script (`scripts/check_architecture.py`) falla la compilación si:

- un archivo de `Domain/` importa algo que no sea `Foundation` o `AmistadCore`;
- un archivo de `Presentation/` importa `AmistadAPI`;
- una funcionalidad importa a otra;
- un archivo importa SwiftUI fuera de `AmistadDesign` o de una carpeta `Presentation/Views/`;
- una librería externa se importa fuera de su archivo envoltorio;
- PassKit, EventKit o EventKitUI se importan fuera de su único archivo (la hoja de Apple Wallet y la de «Agendar»), Network fuera de `NetworkWatch` (Servidores), AVFoundation fuera de la cámara del escáner (`QRCamera.swift`) o AudioToolbox fuera de su sonido (`DoorSound.swift`); CryptoKit y swift-crypto, fuera de `AmistadAPI/Cryptography.swift`;
- una app importa una funcionalidad que no es suya: lo de Servidores (`StaffFeature`) no entra en Amistad, y lo que es solo de Amistad (todo menos `AccountFeature`, `AnnouncementsFeature` y `StaffFeature`) no entra en Servidores ni en `Apps/Shared`, que compila en las dos.

Además aplica la tabla de capas completa (lo que no está en la lista de una capa no se permite ahí), revisa que las pruebas no importen interfaz ni otra funcionalidad, que todo módulo importado sea conocido (uno nuevo pide decidir su regla en el script) y que cada funcionalidad tenga la misma forma: `Domain/`, `Data/Operations/`, `Presentation/Views/`, `Preview/`, `<Funcionalidad>.swift` y su carpeta de pruebas. Como interfaz cuentan SwiftUI, `AmistadDesign` y los marcos de Apple que no existen en Linux (UIKit, CoreImage, UserNotifications, Security, Combine…). Un `import` cuenta escrito de cualquier forma: con modificador de acceso (`private import`…), con atributos (`@testable`, `@preconcurrency`…, también en la línea de arriba) o junto a otro en la misma línea (`import A; import B`).

Y cuatro revisiones por nombre (heurísticas; comentarios y texto entre comillas no cuentan):

- nada en `Domain/` ni en `AmistadCore` menciona `Codable`, `Decodable` o `Encodable`: la decodificación vive en los DTO;
- los tipos que declara el `Data/` de una funcionalidad (`struct`, `class`, `enum`, `actor`, `typealias`) no aparecen en su `Domain/` ni en su `Presentation/`, vistas incluidas. `<Funcionalidad>.swift` y `Preview/` sí pueden nombrarlos;
- ningún archivo de `Presentation/Views/` nombra un tipo `…Repository`: la vista solo habla con su view model, y un `#Preview` usa la fábrica `.preview` del view model (con `PreviewScenario`: ejemplos, vacío o sin conexión);
- la carpeta de pruebas de cada funcionalidad tiene al menos una prueba (`@Test` o `func test…`).

Y tres más:

- lo que lee o escribe en el teléfono solo en los almacenes (`STORES`: la tabla de «Lo que se guarda en el teléfono»): `UserDefaults`, `@AppStorage`, `@SceneStorage`, `FileManager`, `FileHandle`, `NSTemporaryDirectory()`, las carpetas de `URL` (`documentsDirectory`, `temporaryDirectory`…) y `write(to:)`; cada archivo de `STORES` existe (8b);
- ningún archivo de producción (el paquete y las apps, fuera de una carpeta `Preview/`) nombra un tipo declarado al principio de un archivo de `Preview/`, ni un miembro estático que `Preview/` le agrega a un tipo (`AppContainer.preview`, `RemoteConfig.sample`, y sin el tipo `.preview`, `.sample…`), salvo dentro de un `#Preview { … }`: los falsos y los ejemplos son solo para vistas previas y pruebas (8b);
- los nombres de archivo (del 8a): dentro de un mismo módulo (cada carpeta de `Sources/` y de `Tests/`, y cada app junto con `Apps/Shared/Sources`) no hay dos archivos `.swift` con el mismo nombre, estén en la carpeta que estén, sin importar mayúsculas. Xcode no compila ese módulo («Filename used twice») y en Linux no se ve, porque ahí las vistas no se compilan.

Aparte, `scripts/check_icons.py` y `Design/Icons/tools/iconos.py --check` (su autoprueba es `--self-test`) revisan los iconos (ver «Iconos»), `scripts/check_privacy.py` revisa el manifiesto de privacidad de cada app contra su código y contra las listas de Apple (ver «Privacidad») y `scripts/check_release.py` decide si una app se puede compilar en Release (antes de compilar y, al final, lo que quedó dentro de la app); todos con su autoprueba, que en `check_release.py` también lo corre como proceso. Los scripts corren con Python 3.9 (el `python3` de una Mac), y la compilación automática los corre con esa versión.

El script trae su propia autoprueba (`python3 scripts/check_architecture.py --self-test`), que la compilación automática corre antes: arma un árbol de ejemplo en una carpeta temporal y revisa que cada forma de romper una regla se detecte y que lo permitido pase.

## Lo que se guarda en el teléfono

Todo lo que la app guarda en el teléfono vive en un **almacén**: los únicos archivos de producción que usan `UserDefaults` (también `@AppStorage`), `FileManager` u otras formas de leer o escribir archivos (`STORES` en `scripts/check_architecture.py`; un archivo nuevo que guarde algo se agrega ahí a propósito y a esta tabla). Lo que guarda una cuenta lleva su llave adentro y solo se entrega a ella.

| Qué | Dónde | App | De quién | Protección | Se borra |
|---|---|---|---|---|---|
| Sesión de Supabase y verificador PKCE | Llavero (servicio = identificador de la app; `SupabaseAuthenticator`) | las dos | la cuenta | la del SDK | al salir, al borrar la cuenta y en la primera apertura de otra instalación |
| Token de desarrollo (`dev-token`) | Llavero (`Keychain`) | las dos, solo Debug | la cuenta | después del primer desbloqueo | al salir o entrar con Apple/Google |
| Id de esta instalación (`installation-id`) | `UserDefaults` (`AppInfo.swift`) | las dos | el teléfono | — (va al respaldo) | nunca: con él la API reconoce el teléfono |
| Marca de instalación (`session-storage-ready`) | `UserDefaults` (`SupabaseAuthenticator`) | las dos | la instalación | — | nunca |
| Aviso de versión pospuesto (`update.dismissed`) | `UserDefaults` (`DefaultsUpdateReminders`) | las dos | el teléfono | — | lo reemplaza el siguiente |
| Funciones encendidas (`config.features`) | `UserDefaults` (`DefaultsFeaturesMemory`) | Amistad | nadie (es pública) | — | la reemplaza la siguiente configuración |
| «Seguir viendo» (`messages.watchProgress`) | `UserDefaults` (`DefaultsWatchProgressStore`) | Amistad | la cuenta, o nadie sin sesión | — (va al respaldo) | al terminar la sesión, con otra cuenta y con «Borrar lo que vi» |
| Boletos con su QR | `Application Support/Tickets` (`FileTicketStore`) | Amistad | la cuenta | protegido hasta el primer desbloqueo, fuera del respaldo | al terminar la sesión, con otra cuenta y al arrancar sin sesión |
| Imágenes | `URLCache` del sistema (`AsyncImage`) | las dos | nadie (son públicas) | la del sistema | la purga iOS |
| Pase de Apple Wallet | Wallet | Amistad | el teléfono | — | solo a mano (sobrevive a salir y a borrar la cuenta) |
| Lista de asistentes | `Application Support/Rosters` (`FileRosterStore`) | Servidores | la cuenta | protegido, fuera del respaldo | al terminar la sesión, al perder el permiso, 24 h vencida, 7 días sin servidor |
| Mis permisos y las llaves de los boletos | `Application Support/Staff/profile.json` | Servidores | la cuenta | igual | al terminar la sesión, 7 días |
| Entradas marcadas (con el código del boleto mientras no suben) | `Application Support/Scans` (`FileScanStore`) | Servidores | la cuenta | igual | lo contestado: al terminar la sesión o a las 24 h; lo pendiente y lo retenido, solo a mano: «Descartar» de su cuenta, o «Descartar lo de otra cuenta» pasados 30 días sin que esa cuenta entre ni guarde nada (8a, 9b) |
| Cobros sin confirmar (nombres, celulares, fechas de nacimiento, folio) | `Application Support/Charges` (`FilePendingChargeStore`) | Servidores | la cuenta | igual | al resolverse o con «Descartar»; los de otra cuenta, como las entradas |
| Cuándo entró (o guardó una entrada o un cobro) cada cuenta (`staff.accounts.seen`) | `UserDefaults` (`DefaultsAccountPresence`) | Servidores | el teléfono (llave de la cuenta, un hash) | — | al descartar lo de esa cuenta |
| Lo de Firebase (token, id de instalación), Stripe y la hoja de Google | de cada SDK | las dos | el teléfono | la de cada SDK | no lo controla la app |

## Privacidad

Cada app lleva su manifiesto (`Apps/<App>/Resources/PrivacyInfo.xcprivacy`, paso 8b). `scripts/check_privacy.py` (con su autoprueba, en la compilación automática) falla si falta o no es un plist, si le falta una de las cuatro llaves que pide Apple, si declara rastreo, si una categoría, una razón (también una de otra categoría), un tipo de dato o un propósito no está en las listas de Apple, si un dato no va ligado a la cuenta o no es para que la app funcione, y si el código que entra a esa app (`Apps/Shared`, `Apps/<App>` y los módulos del paquete, menos los que según `project.yml` solo usa la otra app) usa una API de «razón obligatoria» que el manifiesto no declara, o al revés.

- **Rastreo:** no (`NSPrivacyTracking` falso, sin dominios).
- **API de razón obligatoria:** solo `UserDefaults`, con la razón **CA92.1** (lo lee y escribe la misma app), en las dos. Fechas de archivos, tiempo de arranque, espacio en disco y teclados: el código no los usa. Lo de Firebase, Supabase y Stripe lo declaran sus propios manifiestos.
- **Datos que la app manda al servidor:** los mismos tipos en las dos apps, todos ligados a la cuenta, ninguno para rastrear y todos para que la app funcione.

**Para el cuestionario de privacidad de App Store Connect** (App Privacy), igual en las dos apps:

| Categoría en App Store Connect | Dato | Qué es en la app | Ligado a la persona | Rastreo | Para qué |
|---|---|---|---|---|---|
| Contact Info | Name | Mi nombre, el de mi familia y el de las personas que registro (Amistad); el de quien se vende en puerta (Servidores) | Sí | No | App Functionality |
| Contact Info | Email Address | El correo de la cuenta (inicio de sesión) | Sí | No | App Functionality |
| Contact Info | Phone Number | Mi celular, el de mi familia, el de una solicitud a un grupo; el de quien se vende en puerta | Sí | No | App Functionality |
| Identifiers | User ID | La cuenta (Supabase) y la persona en la API | Sí | No | App Functionality |
| Identifiers | Device ID | El id de la instalación y el token de notificaciones | Sí | No | App Functionality |
| Purchases | Purchase History | Registros, pagos y boletos (Amistad); ventas, cobros y entradas en puerta (Servidores) | Sí | No | App Functionality |
| Other Data | Other Data Types | Fecha de nacimiento y los datos de la familia, que incluyen menores de edad | Sí | No | App Functionality |
| Financial Info | Payment Info | La tarjeta, solo en la hoja de Stripe (Amistad): no pasa por la app ni por la API. Declarar según el manifiesto y la guía de Stripe | — | No | App Functionality |

- **Decisión del dueño:** si se declara **«Sensitive Info» (creencias religiosas)**. La app es de una iglesia y saber que alguien se registra a sus eventos puede leerse como afiliación religiosa; no se decidió aquí.
- Lo que solo vive en el teléfono (tabla de arriba: «Seguir viendo», lo guardado sin señal) no se declara: no sale del teléfono.
- Diagnósticos y analítica: la app no manda ninguno propio.

## Iconos

Las dos apps usan el juego propio de iconos de Amistad en lugar de los símbolos del sistema (SF Symbols): 91 iconos, 30 con relleno, 121 SVG. Son los 75 de las tandas 1 y 2, aprobados por el dueño, y los 16 de la tanda 3, que faltaban; esos 16 tienen su caso y su conjunto, pero todavía no los usa ninguna pantalla.

- **La fuente es `Design/Icons/`**, como `Design/tokens.json`, y ahí está entera:
  - los SVG (`<nombre>.svg`, el contorno; `<nombre>-relleno.svg`, el relleno), una sola copia de cada uno;
  - `icons.json`, la única tabla del juego: por icono, su caso en el código, su familia y su tanda, qué significa, si tiene relleno y cuándo va, dónde se usa y qué símbolo del sistema reemplazó (`replaces`) o, si ninguna pantalla lo usa todavía, la equivalencia que se propone para cuando se use (`wouldReplace`: una propuesta, no un reemplazo hecho); y la lista de los símbolos que se quedan;
  - `tools/`, el programa que dibuja los SVG desde su geometría (`iconos.py` y `geo.py`, Python sin dependencias; `revisar.js`, opcional, las hojas de revisión con Chromium);
  - [`tools/README.md`](../Design/Icons/tools/README.md): cómo se hizo el juego, sus reglas con números, las comprobaciones y cómo se hace un icono nuevo, paso a paso, hasta lo que hay que correr en este repositorio;
  - su README: las reglas en corto y la tabla, que escribe el generador.
- **Los SVG son una salida del dibujo, no se editan a mano.** `python3 Design/Icons/tools/iconos.py --check` vuelve a dibujar el juego en memoria y lo compara byte por byte con los 121 SVG, revisa que `icons.json` describa lo que se dibuja (familia, tanda, relleno, significado, usos) y corre las comprobaciones del juego (área viva, aire, rectas en píxel entero, formato, relleno dentro del contorno, `evenodd` igual a `nonzero`). La compilación automática lo corre con Python 3.9: nadie cambia un SVG sin su geometría, ni la geometría sin sus SVG. Antes corre su autoprueba (`--self-test`): en una carpeta temporal, que detecte un SVG cambiado a mano, uno de más, uno de menos, una fila de la tabla que no corresponde y un argumento que no conoce (un error que sale con 2 sin escribir nada; `--help` solo imprime la ayuda).
- **Una sola tabla.** La tabla que traía el programa de dibujo se fundió con `icons.json`: el programa lee de ahí lo que sabe el dibujo y `generate_icons.py` lo demás (el caso en el código, lo que reemplaza), y los dos revisan que su parte cuadre con los SVG. `IconTests` comprueba además que la tabla y el tipo nombren los mismos iconos.
- **`scripts/generate_icons.py`** escribe tres cosas, y volver a correrlo no cambia nada (el CI lo revisa, como los tokens): el catálogo `AmistadDesign/Resources/Icons.xcassets` (un conjunto por SVG, con el vector conservado y como plantilla; en la copia `currentColor` pasa a negro: como plantilla el color no cuenta, y así no depende de que el lector de SVG de iOS lo entienda), el tipo `AmistadIcon` y la tabla del README. Antes revisa cada SVG contra las reglas del juego (comillas dobles, solo figuras simples con sus atributos, el trazo de 1.75, sin estilos, opacidad, imágenes ni enlaces) y la forma de `icons.json`, y si algo falla no escribe nada. Avisa de lo que hay en `Design/Icons/` y no usa; los archivos ocultos del sistema no cuentan, ni ahí ni en el catálogo.
- **Un solo tipo, `AmistadIcon`, en `AmistadCore`**, un caso por icono (`.home`, `.events`, `.done`…) con `hasFill`, `assetName` y `filledAssetName`. Vive en `AmistadCore` y no en `AmistadDesign` porque lo guardan el dominio y los view models (`AppError.icon`; antes `AppError.symbol`, el nombre de un símbolo) y porque así se prueba en Linux; no importa nada. Por eso `AmistadDesign` depende ahora de `AmistadCore` (el script de reglas lo permite).
- **Lo dibuja `AmistadDesign`** (`Components/Icons.swift`, el único archivo que nombra el catálogo): `IconImage(_:filled:size:label:)`, `Label(_:icon:)` y, en la barra de pestañas, `Image.tab(_:selected:)`; `IconCircle` (en `Components/Buttons.swift`) pone un icono en un círculo, con `IconImage`. Las pantallas piden el icono por su caso; ninguna nombra un archivo ni un símbolo.
  - **Tamaño.** Por omisión sigue al texto de al lado, como un símbolo del sistema sigue a su fuente: 1.4 veces la letra del estilo de texto que lo rodea (`textStyle(_:)` la deja en el entorno), o la del cuerpo si no hay, y crece con el tamaño de letra del teléfono. El 1.4 sale de que un símbolo del sistema dibuja su círculo a unas 1.18 veces su letra y el círculo guía del juego mide 20 de 24: ocupa aproximadamente lo mismo que el símbolo (el icono es un cuadro; el símbolo era tan ancho como su dibujo). Donde el símbolo tenía una fuente propia, el icono la traduce (`.system(size: 56)`, `.system(.title2)`); la barra superior (26), el estado vacío o de error (58), el galón de las filas (20) y la barra de pestañas (30, con el círculo guía de 25 que pide Apple) tienen su tamaño. `.tabItem` no respeta `.frame`: la imagen de la pestaña va dibujada a su tamaño, como plantilla, una sola vez por conjunto (se guarda). Como cada pestaña elige su dibujo según la elegida, `body` de la raíz lee la pestaña y se vuelve a evaluar al cambiarla; no se pierde nada (las fábricas del contenedor no tienen efectos y cada pantalla guarda su modelo en `@State`). En una fila alineada por la línea base, el centro del icono cae a media altura de las mayúsculas.
  - **Contorno sin elegir; relleno elegido o estado.** En las barras de pestañas, contorno y la elegida en relleno («Más» no tiene relleno: la distingue el tinte). Antes SwiftUI mostraba todos los símbolos de la barra rellenos; ahora el relleno dice cuál está elegida. Los selectores (`hecho` relleno y `elegir`), lo hecho y la lista de espera (en espera, ofrecido y vencido, los tres en relleno porque comparten renglón) también.
  - **Accesibilidad.** Decorativo por omisión (VoiceOver ya no lee el nombre del símbolo); con etiqueta cuando va solo y su botón no la tiene (la linterna del escáner).
  - **El círculo de `plus.circle`** («Agregar a alguien», «Agregar a otra persona») no es del icono: el inventario lo pone en la fila. Lo dibuja `IconCircle(.add, style: .ring)`: un aro del tamaño del que tenía el símbolo, del mismo trazo que el icono.
  - **Lo que sí se ve distinto:** las pestañas en contorno con la elegida en relleno; `tres-puntos` sin círculo (antes `ellipsis.circle`); el trazo fijo, más ligero que el símbolo junto a una letra seminegrita; VoiceOver sin el nombre del símbolo.
- **Lo que se queda con símbolos del sistema** lo dibuja iOS solo y la app no le pasa un nombre: el regreso de la navegación, la lupa y el borrar de `.searchable`, la flecha de las filas de «Más» (la fila nativa, desde el paso 1), el selector «Alcance» del equipo de Servidores (un `Picker` sin estilo, que iOS dibuja como menú), las flechas del calendario de `DatePicker` y el más y menos de `Stepper`, el reproductor de YouTube y su pantalla completa, y las hojas y botones de Apple, de Google y de Stripe. La lista, con el motivo de cada uno, está en `icons.json` y en el README de `Design/Icons/`. Un control del sistema nuevo se revisa a mano contra ella: la revisión automática no ve lo que iOS dibuja por su cuenta.
- **`scripts/check_icons.py`** (con su autoprueba, en el CI) falla si el código nombra un símbolo del sistema fuera de esa lista (`systemName:`, `systemImage:` y parecidos, aunque vayan partidos en dos renglones), si usa un atajo que lo dibuja sin nombrarlo (`UIImage.checkmark` y sus parecidos, los botones del sistema de UIKit, un `Button` con `role: .close`, `ContentUnavailableView.search`, `ShareLink` sin etiqueta) o un modificador que solo sirve con ellos, si un texto es uno de los símbolos reemplazados con punto (los de `replaces`; la equivalencia propuesta de un icono sin usar no cuenta), si un archivo nombra a mano un conjunto del catálogo de iconos (otras imágenes no son de esta regla), si un caso de `AmistadIcon` no tiene su conjunto (o su relleno) o un conjunto no tiene caso, o si el catálogo, el tipo o la tabla no son lo que genera el script (o hay en `Design/Icons/` algo que no usa). `IconTests` (Linux y simulador) revisa la tabla contra los archivos.
- **Nombres.** El icono guarda su nombre del juego (`inicio`, `reloj-de-arena`), en español, igual que en el panel y en Android: es el de su SVG y el de su conjunto del catálogo. Su caso en el código va en inglés, como todo el código.
- **El programa de dibujo, en español.** `Design/Icons/tools/` es la excepción a «Idioma» (ver «Herramientas y versiones»): sus archivos (`iconos.py`, `revisar.js`), funciones (`comprobar`, `revisar_tabla`; las que dibujan se llaman como su icono), variables y opciones (`--solo`, `--tanda`, `--comprobar`) van en español, como llegaron del juego. Se trajo sin traducir para no tocar la geometría: hoy dibuja todos los SVG idénticos byte por byte, y traducir el programa entero sería otro cambio, con el riesgo de mover un número sin que se note a simple vista. Los scripts de `scripts/` que leen lo que dibuja siguen en inglés.
- **Lo que no se probó aquí:** en Linux no compila SwiftUI; las pantallas y el catálogo solo los compila el CI de macOS, y cómo se ven solo se comprueba en un teléfono o un simulador (ver «Antes de publicar»).

## Cómo quedó el paso 1

El código ya sigue este documento. Esto es lo que se hizo distinto a lo escrito arriba, o lo que el documento no decía, y por qué.

**Módulos y capas**

- `AmistadAPI` depende de `AmistadCore` por dos cosas: `APIError` sabe convertirse en `AppError` (`AppErrorConvertible`), y los formatos de la API que comparten los DTO de todas las funcionalidades (fechas, textos localizados, páginas) viven en `AmistadAPI/WireFormats.swift`. Sigue sin modelos de negocio.
- «La capa de datos convierte los errores» se cumple sin código en cada repositorio: el repositorio deja pasar el `APIError` y el view model lo vuelve `AppError` con `AppError(error)` (lo hace `ViewState.fail(with:)`). La app decide por `reason`, que sale del `code`.
- En `AmistadCore` también viven `Me`, `MyRegistration` y `RemoteConfig` (los usan dos funcionalidades), la lectura de notificaciones y enlaces (`PushDestination`, `SiteLink`), los protocolos que las funcionalidades le piden a la app (`SessionStatus`, `SessionAccount` —la sesión con la llave de la cuenta, para lo que se guarda por cuenta—, `NotificationPermissions`) y, en `Preview/`, datos de ejemplo y versiones fijas de esos protocolos.
- `RemoteConfig` en el dominio no trae `settings`: ninguna pantalla lo usa. El DTO sí lo decodifica y su prueba lo revisa.
- «Mis eventos» y los boletos quedaron en `EventsFeature` hasta que exista `RegistrationFeature` (paso 3; se movieron en el 3a). La bienvenida de Servidores y la entrada a la cuenta viven en `AccountFeature` hasta `StaffFeature` (paso 7; se movió en el 7a).
- El registro del teléfono (`DeviceRegistry`) es de `AnnouncementsFeature` y lo usa `PushManager` en `Apps/Shared`, así que Servidores también enlaza esa funcionalidad.
- Además de los repositorios reales de `<Funcionalidad>.swift`, son públicos los protocolos, los view models, las pantallas y los falsos de `Preview/`: la app y las vistas previas los usan.
- El buzón devuelve `AnnouncementInbox` (la página más `unreadCount`), no `Page<Announcement>` como en el ejemplo de «Anatomía».

**Apps y navegación**

- `AppContainer` es `@Observable` aunque todo lo que guarda es constante: es lo que pide `.environment(_:)`. Arma los repositorios en su inicializador (`init(live:)` en la app, `preview` con los falsos) en vez de `lazy var`.
- El view model de Inicio vive en el contenedor lo que vive la app: «Mis eventos» lee de ahí mis registros, como antes (desde el paso 3a los pide a la API). La configuración remota que trae Inicio la guarda `RemoteConfigStore`; «Más» lee de ahí los textos legales. (Desde el paso 5 vive en `HomeFeature` y recuerda las funciones encendidas entre arranques: ver «Cómo quedó el paso 5».)
- «Más» usa filas `NavigationLink(value:)` con el valor de ruta que le da la app, en lugar de un closure: así conserva la fila nativa con su flecha. La pantalla sigue sin saber a dónde lleva.
- Una notificación abre su pantalla en una hoja con «Cerrar» (una `AppRoute` presentada), como antes. `AppLinks` es el único lugar que hace esa conversión. `/e/<id>` sigue abriendo el sitio: la app no tiene registrada la operación que pide un evento por id; llega con el paso 3 (desde el 3a, `/eventos/<id>` y `/registros/<id>`, las formas que manda la API, abren la app; ver «Rutas y enlaces» del paso 3a). Lo único nuevo: un enlace `/a/<id>` en una notificación que no es de aviso abre el aviso en la app y no en el sitio.
- Servidores tiene una sola pantalla y todavía no tiene `AppRoute`; llega con sus pantallas en el paso 7 (llegó en el 7a: `StaffRoute`).
- Diferencia visible mínima: las listas empiezan con el indicador de carga en lugar de mostrar un instante el estado vacío. Al jalar para refrescar se queda como antes: sin datos en pantalla (vacía o con error) vuelve el indicador (`ViewState.startLoading()`); con datos, se quedan mientras llega lo nuevo.
- Todavía sin caché: la app no la tenía y este paso no cambia comportamiento.
- `NotificationPermission` tiene un caso `.unknown` para un estado de permiso que iOS agregue después: como antes, en Notificaciones no se muestra nada (ni «Abrir Ajustes» ni el texto de notificaciones apagadas), Servidores no ofrece activarlas y no se manda el token. Qué ofrecer lo decide el view model (`permissionAction`), así que tiene prueba.

**Revisiones y pruebas**

- El script de operaciones vive en `scripts/operations/`, junto a su `package.json` (graphql-js). Las respuestas de ejemplo quedan en `Tests/<Funcionalidad>Tests/Responses/`. Sin el schema, la compilación automática solo revisa que cada operación tenga sus dos respuestas, que tengan la forma de su selección y que ninguna traiga una lista vacía.
- En una Mac el paquete se prueba en el simulador de iPhone, no con `swift test` (ver «Compilar y probar sin Mac»).
- Las pruebas son las mismas en Linux y en el simulador: ninguna toca SwiftUI.
- Las pruebas de los repositorios reales usan `AmistadTestSupport` (en `Tests/`, no es un producto): un `GraphQLClient` con su propia `URLSession` y un `URLProtocol` de prueba que guarda cada petición y la contesta con una respuesta de ejemplo. El cliente ya recibía la `URLSession` de fuera; no cambió. Ninguna de las mutaciones de hoy lleva `Idempotency-Key` (no crean registros, pagos, entradas ni ventas) y las pruebas lo revisan. Solo las pruebas pueden importar `AmistadTestSupport`; el script de reglas lo revisa.
- **Xcode 27.** Los trabajos de macOS (el paquete en el simulador y las apps) corren en la imagen `xcode-27` de GitHub (arm64, macOS 27) con su Xcode por omisión, 27.1; el trabajo falla si el Xcode no es 27. La imagen trae también Xcode 27.0 y 27.2, y simuladores de iOS 27.0 a 27.2: se elige el iPhone del iOS más nuevo que soporta el Xcode en uso. La etiqueta `macos-27` no existe (por eso, en el primer intento, los trabajos se quedaban en cola) y `macos-26` solo trae Xcode 26.

## Cómo quedó el paso 2

Sesión real con Supabase, «Completar perfil» y «Mi cuenta». Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Una sola sesión**

- La sesión es `UserSession` (en `AccountFeature/Presentation`, `@MainActor @Observable`): implementa `AccountSession`, que hereda `SessionStatus`. Las demás funcionalidades la siguen viendo como `SessionStatus`. Se borraron `SessionStore`, `TokenBox` y `AppSession` de `Apps/Shared`: ya no hay dos conceptos de sesión.
- El dominio de Cuenta define `Authenticator`: con qué se puede entrar, si hay sesión guardada, el token vigente, entrar con Apple, con Google o con un token de desarrollo, pedir el token y salir. La app lo implementa con `SupabaseAuthenticator` (`Apps/Shared/Sources/`), el único archivo que importa `Auth` de `supabase-swift` (el script de reglas lo revisa). Las pruebas y las vistas previas usan uno falso. `UserSession` no sabe de Supabase y `SupabaseAuthenticator` no sabe del teléfono ni de la API.
- Supabase guarda la sesión en el llavero y la restaura al arrancar (`hasSession`); `UserSession` empieza con sesión si la hay.
- **El token y `unauthenticated`.** `AccountFeature.tokenProvider(for:)` le da al `GraphQLClient` el token de la sesión antes de cada llamada; Supabase lo renueva si está por vencer. Lo que pasa cuando la API lo rechaza está en «Sesión»: en la revisión del PR se cambió la primera versión, que cerraba la sesión con cualquier rechazo del token vigente, por la regla de que la API nunca destruye la sesión.
- **Segunda revisión del PR.** Defectos confirmados con pruebas y cómo quedaron (detalle en «Sesión»):
  - una renovación fallida se quedaba recordada hasta reiniciar la app, y con la API rechazando también el token nuevo cada llamada costaba una renovación: ahora hay un enfriamiento de 30 segundos después de cada renovación;
  - cada llamada esperaba sus propios 8 segundos con Supabase colgado: ahora hay una sola petición de token por sesión, con el tope contado desde que empezó;
  - `withDeadline` dejaba huérfano lo que abandonaba: ahora lo cancela. Con eso, y con cerrar la sesión cancelando su registro del teléfono, una baja o un registro de la cuenta anterior ya no llega cuando entró otra;
  - la limpieza del llavero en la primera apertura suponía que el borrado falla con el teléfono bloqueado: ahora no se hace sin los datos protegidos disponibles;
  - algunas pantallas recargaban por `isSignedIn` y no por la generación, y volver al frente durante un inicio de sesión abría la sesión dos veces: ahora recargan por generación y volver al frente espera a que termine la entrada;
  - una notificación abierta con «Completar perfil» en pantalla retiraba la pantalla obligatoria: ahora espera, y las hojas de la raíz ya no pueden dejar al perfil esperando para siempre.
- **Tercera revisión del PR.** Una renovación que devolvía el mismo token rechazado se repetía con él para siempre: ahora cuenta como fallida. Dos protecciones que ninguna prueba sostenía (la petición de token no pasa de una sesión a otra; una entrada que terminó, bien o mal, no detiene a volver al frente) tienen ahora la suya. Y la compilación automática compila las dos apps en un solo trabajo («Apps»): cada cambio pedía tres runners de macOS a la vez y alguno no llegaba.
- **El orden con el teléfono.** Al entrar: Supabase, luego `isSignedIn`, luego registrar el teléfono, en segundo plano. Al salir: dar de baja el teléfono (con el token todavía vigente), luego `isSignedIn = false`, luego cerrar en Supabase. Al vencer la sesión o al borrar la cuenta no se da de baja: el token ya no sirve y, al borrar, la API borra los teléfonos con la cuenta. `PushManager` es el `SessionDevice` de la sesión; se conecta con `attach(device:)` al armar `LiveServices`, porque el registro necesita la API y la API necesita el token de la sesión. La sesión lo guarda débil.
- Cerrar sesión es solo en este teléfono (`signOut(scope: .local)`): si Supabase no contesta, la sesión se olvida aquí igual, y los otros teléfonos de la persona siguen con la suya.
- **Apple.** El botón nativo (`SignInWithAppleButton`). Cada intento lleva un nonce nuevo de 32 caracteres; Apple recibe su sha256 y Supabase el original. Antes de mandar el token a Supabase, la app confirma que trae la huella de este nonce. El nombre que Apple entrega la primera vez se usa para llenar «Completar perfil».
- **Google.** Decisión abierta cerrada: por la hoja web del sistema (`ASWebAuthenticationSession`, flujo PKCE de Supabase), sin el SDK de Google, con `prompt=select_account` para que Google deje escoger la cuenta. Vuelve por `<bundle id>://auth-callback`; la hoja recibe ese esquema ella misma, así que la app no declara `CFBundleURLTypes`.
- **Configuración.** `SUPABASE_URL` y `SUPABASE_ANON_KEY` son ajustes de `project.yml` que llegan al Info.plist, vacíos en el repositorio (ver «Sesión» en el README). Vacíos, `providers` queda vacío: no hay botones de Apple ni de Google y la app funciona sin sesión, como antes. En Debug un aviso dice que falta configurar y sigue la entrada con token `dev:<uuid>`, que `SupabaseAuthenticator` guarda en el llavero; entrar con Apple o Google la borra.
- **Nuevas dependencias.** Solo `supabase-swift` (producto `Auth`), que trae a su vez `swift-crypto`, `swift-http-types`, `swift-concurrency-extras`, `swift-clocks` y `xctest-dynamic-overlay`.

**Pantallas**

- «Iniciar sesión» es una hoja con Apple y Google (`SignInScreen`); los botones (`SignInButtons`) son los mismos en la entrada de Servidores. Cancelar no es error.
- «Completar perfil» se presenta a pantalla completa, sin poder cerrarse, mientras la cuenta no tenga nombre. Lo hace el modificador `.accountGate(_:)` en la raíz de cada app, que revisa al cambiar la sesión y al volver al frente, y que también muestra una vez el aviso de sesión vencida o cuenta borrada. Nunca se presenta encima de otra hoja (ver «Sesión»). Desde ahí se puede cerrar sesión.
- El perfil se valida con las mismas reglas que la API (`ProfileForm`): nombre obligatorio de hasta 200 caracteres; celular opcional (`+`, dígitos, espacios, guiones y paréntesis, de 7 a 25); fecha opcional entre 1900 y hoy. `updateMe` recibe solo lo que cambió (`ProfileChanges`): lo que no se manda no cambia y un `null` borra el celular o la fecha.
- «Mi cuenta» (`AccountScreen`) se abre desde la fila de la cuenta en «Más» (`AppRoute.account`) y, en Servidores, desde el botón de la barra (desde el 7a, la pestaña «Yo»). Cerrar sesión se movió de «Más» a «Mi cuenta», y está también mientras cargan los datos o si fallaron. Borrar la cuenta pide confirmación; si la API contesta `HasActiveRegistrations`, se explica cuántos registros y lugares en lista de espera lo impiden y qué hacer.
- Servidores tiene tres estados (`StaffWelcomeViewModel.stage`): sin sesión, la entrada; con sesión sin `hasStaffAccess`, la explicación con «Revisar de nuevo» y «Entrar con otra cuenta»; con acceso, la pantalla de hoy. Mientras carga o si falló, se puede cerrar sesión ahí mismo. (Desde el 7a es `StaffEntryViewModel`, en `StaffFeature`, con mis permisos de `staffMe`: ver «Cómo quedó el paso 7a».)

**Datos y pruebas**

- `Me` ahora pide `birthDate`; `Language` (`es`, `en`) vive en `AmistadCore` y un idioma desconocido se lee como español. Operaciones nuevas: `UpdateMe` y `DeleteMe` (sin `Idempotency-Key`: no crea nada). `DeleteMeResult` es una unión: el DTO decide por `__typename`.
- `check_operations.mjs` ahora entiende uniones e interfaces: genera un par de respuestas por cada tipo posible (`DeleteMe.AccountDeleted.full.json`…) y pide `__typename` y un fragmento para cada tipo.
- `AmistadAPITests` ahora depende de `AmistadCore` y `AmistadTestSupport`, para probar el aviso de token rechazado de punta a punta.
- La generación y la revisión del nonce, el sha256 y todo lo de la sesión se prueban en Linux. Las pantallas y `SupabaseAuthenticator` solo compilan en macOS; el inicio de sesión real con Apple y Google necesita un teléfono con los proveedores configurados.

**Inicio**

- Si un refresco de Inicio falla, `mine` se queda (antes se borraba el saludo y «Tu próximo evento»); lo de otra sesión no se muestra (ver «Generación» en «Sesión»). Era el único pendiente conocido.

**Pendientes conocidos**

Lo que solo se puede comprobar en un teléfono (las pruebas corren en Linux y en el simulador, sin pantallas ni proveedores reales):

- **Orden de presentación de hojas y cubierta:** que «Completar perfil» espere a que la hoja de «Iniciar sesión» termine de cerrarse, que una notificación espere a que la pantalla del perfil termine de cerrarse, y que la red de seguridad de un segundo baste cuando SwiftUI no avisa con `onDismiss`.
- **Llavero y `UserDefaults` antes del primer desbloqueo:** que con la app arrancada en segundo plano no se borre nada ni se deje la marca, y que la sesión se abra al volver al frente.
- **Apple y Google de verdad**, con los proveedores configurados en Supabase.
- **La hoja web de Google sin `CFBundleURLTypes`:** que vuelva a la app por `<bundle id>://auth-callback`.
- **La red de seguridad de un segundo (`AccountGate.swift`) no se adelanta a un cierre lento:** que una hoja o la pantalla del perfil que tarda más de un segundo en terminar de cerrarse no deje presentar la siguiente encima mientras todavía se cierra.
- **`UIApplication.shared` ya existe cuando `AppDelegate` crea los servicios:** los crea al inicializarse (`private let services = LiveServices()`, antes de `didFinishLaunching`), cuando SwiftUI arma el delegado de `@UIApplicationDelegateAdaptor`, y `SupabaseAuthenticator` consulta `UIApplication.shared.isProtectedDataAvailable` al crearse.

## Cómo quedó el paso 3a

Detalle de evento y registro, sin tarjeta. Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Módulos**

- `RegistrationFeature` es nuevo: la cotización, el registro, «Mis eventos», el detalle de un registro y cancelarlo. «Mis eventos» y los boletos se movieron ahí desde `EventsFeature`, que se queda con la lista y el detalle de eventos.
- Lo que usan Eventos y Registro vive en `AmistadCore`: `Event` (el evento completo: días, lugar, funciones, invitados y reglas), `EventRules` (registro, pago, precios y bloques), los formatos de `Fmt` (dinero en centavos, horas en la zona de Saltillo) y `RegistrationChanges`.
- Ninguna funcionalidad importa a otra. `EventDetailScreen` deja un hueco al pie (`registration: (Event) -> some View`) que pinta cuando ya llegó el evento completo; la app lo llena con la barra de Registro (`EventRegistrationSlot`, en `Apps/Amistad`). La barra es una sola mientras se ve el evento: si el evento vuelve a cargar con otros datos, los recibe (`update(_:)`) y conserva su hoja y lo que esperaba.

**El detalle del evento**

- Arriba van los días con su horario (`HH:MM`, en hora de Saltillo), el lugar con «Cómo llegar» (abre el mapa) y la descripción. Después, los bloques de `rules.display.blocks` en su orden: agenda, invitados, qué incluye y funciones. Un bloque vacío o desconocido no se pinta.
- El precio vigente, su etiqueta (`pricing.badge`) y el cupo (`available`) van en la barra de registro al pie, junto a «Registrarme». Si el evento no tiene registro, no hay barra.
- «Agendar» (agregar al calendario), que está en el lienzo, llega en el 3c, con EventKitUI.
- Si se llega desde una lista, se pinta de inmediato lo de la tarjeta y se pide el evento completo (`event(id)`); si falla, se queda la tarjeta con un aviso y «Reintentar».

**Registrarse**

- La barra (`RegistrationBarViewModel`) no aparece si el evento no tiene registro, si se canceló o si `features.registration` está apagado en la configuración remota; mientras no llega la configuración, sí aparece. Dice si el registro está abierto, cuándo abre, si cerró o se llenó, o que ya estoy registrado, con «Ver mi registro». Para saber si ya estoy registrado busca el evento en mis registros próximos: la API no lo dice en el evento.
- Antes de empezar, la barra revisa con `rules.payment` que haya una forma de pagar desde la app (`EventRules.inAppPaymentBlock`, con las mismas reglas que la API): gratis; apartar y pagar en la iglesia mientras no pase `payLater.payBy` y sin anticipo; o con tarjeta (todavía no). Si no la hay, no ofrece «Registrarme» y dice por qué: «Este evento se paga en la iglesia. Regístrate en taquilla.», que ya no se puede apartar, o que esta versión no cobra con tarjeta. En el resumen manda la cotización: si llega sin formas de pago que se puedan elegir, lo dice ahí.
- «Registrar a alguien más» aparece solo si se podría «Registrarme» (abierto, con lugar, con forma de pago en la app) y alguien de mi familia todavía no tiene lugar (en el evento, o en alguna función con lugar). Por eso la barra trae también mi familia.
- Registrarse pide cuenta; no hay registro como invitado. Sin sesión, «Registrarme» abre «Iniciar sesión». Si entra, el registro se abre solo cuando la cuenta queda lista (`CompleteProfileViewModel.isAccountReady`: perfil completo, ninguna hoja abierta) y mis registros ya cargaron con esa sesión; si ya tengo lugar o el registro ya no se puede, no se abre: la barra lo dice. Se olvida si se cierra «Iniciar sesión» sin entrar, si la sesión se cierra o cambia antes de quedar lista, si la carga de mis registros falla (la persona ve «Registrarme» y decide; no se abre después por un cambio cualquiera) y si ella toca «Registrarme» por su cuenta.
- El registro (`RegistrationFlowViewModel`) va en una hoja: la función (si el evento tiene funciones; sin funciones próximas lo dice), quiénes van, el resumen con la cotización y confirmar. Quiénes van: yo y mi familia (`family`), hasta `maxPartySize`, mandados por `personId`. «Agregar a otra persona» es un closure opcional; la app todavía no lo pasa (la familia es el paso 6), así que la fila no aparece.
- Quien ya tiene lugar no se puede elegir: su renglón se ve apagado con «Ya tiene lugar», y a mí no me elige de entrada. La regla es la de la API (`assertNotRegistered` y sus índices únicos): una persona tiene lugar mientras su renglón en un registro del evento está activo (se apaga al cancelar, vencer o quitarla), en el evento si no tiene funciones o en cada función por separado. La fuente son mis registros próximos, que ahora piden la función y quiénes van (`sessionId`, `attendees { personId active }`). Si todos ya tienen lugar, la hoja lo dice en lugar de la lista.
- Las formas de pago salen de la cotización. Gratis: queda confirmado. Apartar y pagar en la iglesia (efectivo o terminal, sin anticipo): queda en `pending_payment`, con la fecha límite. Con tarjeta (el total o el anticipo de un apartado): pasa por `CardPayments`, un protocolo del dominio que en este paso no tiene implementación; esas opciones se ven sin poder elegirse y se explica que esta versión todavía no puede cobrar con tarjeta.
- Cada respuesta de `createRegistration` tiene su manejo:
  - registrado;
  - ya registrado: nombra a la persona (`AlreadyRegistered.personId`), la quita de lo elegido y la marca (en esa función), con «Cambiar personas» y, si viene `registrationId`, «Ver mi registro». Si la API no dice quién, vuelve a pedir mis registros (para marcar quién ya tiene lugar), regresa a elegir y no deja mandar otra vez las mismas personas;
  - sin lugares: si quedan menos que las personas elegidas, «Solo quedan 2 lugares…» y «Cambiar personas»; si no queda ninguno, con o sin lista de espera;
  - no abierto: el texto de la API, que distingue evento o función cancelados, función empezada, sin precio vigente y fuera de fechas (las fechas solo si no manda texto);
  - el apartado venció; demasiadas personas (ajusta el máximo y ofrece cambiar personas);
  - forma de pago no permitida y precio cambiado: los dos vuelven a cotizar; el precio nuevo se muestra y se pide confirmar otra vez.

  `expectedTotal` es el total que se vio. Solo se confirma una cotización de lo que está elegido ahora.
- Una respuesta que llega con otra sesión no se muestra, y la hoja dice que la sesión cambió.
- Toda frase que puede terminar en una hora se cierra con `Fmt.sentence` (sin doblar el punto de «p.m.»), y `Fmt` fija «a.m.» y «p.m.», que cada versión de ICU escribe distinto.

**La llave de idempotencia**

- `RegisterForEvent` y `CancelRegistration` son casos de uso del dominio. Crean la `Idempotency-Key` al confirmar. Si la llamada falla sin respuesta (la red), el reintento con los mismos datos repite la llave. Una respuesta de la API, aunque sea un rechazo, la gasta: el siguiente intento lleva una nueva. Otros datos (otro total, otras personas) llevan otra llave, porque la API rechaza una llave repetida con otros datos.

**Mis registros cambian sin reiniciar**

- Registrarse no cambia la sesión, así que la generación no basta para recargar. La señal es `RegistrationChanges` (`AmistadCore`). La app arma una sola, `RegistrationLog` (`@Observable`, en `AppContainer`), y la pasa por inicializador a quien registra o cancela, que llama `record()` con la respuesta ya en la mano, y a quien muestra mis registros: Inicio, «Mis eventos», el detalle de un registro y la barra de un evento.
- Esos view models exponen `reloadKey` (la generación y la versión) y sus vistas recargan con `.task(id: model.reloadKey)`. Al pedir, anotan la versión; una respuesta pedida antes de un cambio se descarta, porque ya viene la nueva.
- También se avisa cuando no se sabe qué pasó o el registro ya cambió: si registrar o cancelar falla sin respuesta (pudo llegar), con «ya registrado» y con «ya no está activo» (`not_active`). Avisar no gasta la llave del reintento, y quien avisa ya tiene su respuesta en pantalla; lo que recarga es lo demás (y el detalle, que vuelve a pedir el registro).
- «Tu próximo evento» en Inicio cuenta también un apartado (`pending_payment`, evento no cancelado): «Apartado · paga antes del …», sin botón de boletos, y la tarjeta abre mi registro. Inicio pide `payBy` de mis registros. Si la fecha ya pasó y la API todavía no lo marca vencido, Inicio, «Mis eventos» y el detalle dicen que venció el plazo de pago en lugar de «paga antes del…».

**«Mis eventos» y mi registro**

- «Mis eventos» ya no lee lo que trajo Inicio: pide `registrations(scope:)`, próximos o anteriores, cada lista cuando se ve. Cada fila lleva a su registro.
- El detalle de un registro (`registration(id)`) muestra el estado, las personas (las que ya no ocupan lugar, atenuadas), el total, lo pagado, el saldo y la fecha límite, la forma de pago, las condiciones con que se hizo (`terms`) y «Ver boletos», que abre la pantalla de boletos de antes. Las condiciones dicen lo que hace la API: un apartado sin nada pagado se suelta cuando sea; un escalón de 0 horas es «antes de que empiece el evento».
- Cancelar: `cancellationQuote` dice si se puede y cuánto se devuelve. Se confirma con el diálogo del sistema y `cancelRegistration` contesta cancelado (con el reembolso) o no permitido (con su razón).

**Rutas y enlaces**

- `AppRoute.registration(MyRegistration)` abre un registro desde «Mis eventos» o desde la barra. `AppRoute.registrationID(_:)` abre el que se acaba de hacer, desde la hoja del registro, o el de un enlace. `AppRoute.eventID(_:)` abre un evento del que solo se sabe el id.
- Las hojas de «Iniciar sesión» y del registro van con `gatedSheet`.
- Los enlaces siguen a la API (`PublicLinksService`): `/eventos/<id>` abre el evento en la app (recordatorios y cambios de evento); `/registros/<id>`, mi registro en la app si hay sesión y el sitio si no; `/a/<id>`, el aviso. `/e/<id>` se sigue leyendo como evento. `/servidores/…` y lo demás van al sitio. Lo decide `LinkTarget` (`AmistadCore`), que se prueba sin la app; `AppLinks` solo lo vuelve ruta.

**Revisión del PR**

La revisión independiente encontró huecos de flujo, textos y pruebas; quedaron así (detalle arriba):

- «Registrar a alguien más» mandaba otra vez a quien ya tenía lugar y la API contestaba `AlreadyRegistered` sin decir quién: ahora no se puede elegir a quien ya tiene lugar, se nombra a la persona y, al entrar con una cuenta ya registrada, el registro no se abre solo.
- Un evento que solo se paga en la iglesia y ya no se aparta llevaba a un resumen sin formas de pago y sin explicación: ahora lo dice la barra antes de empezar y el resumen si la cotización llega así.
- Punto doble después de una hora; textos de condiciones, de lugares y de un evento cancelado.
- Una respuesta perdida o «ya no está activo» dejaba pantallas viejas: ahora se avisa el cambio.
- La marca de «seguir al registro» sobrevivía a cerrar sesión; «Registrar a alguien más» se ofrecía siempre; Inicio no mostraba un apartado.
- Nueve protecciones no tenían prueba; ahora cada una tiene la suya, comprobada quitándola. `Gate.requested()` tiene tope: una regresión falla la prueba en lugar de colgar la corrida.
- Segunda revisión: el registro podía abrirse solo mucho después si la primera carga de mis registros fallaba; «ya registrado» sin persona dejaba confirmar lo mismo otra vez; una fecha límite vencida se anunciaba como futura. Quedaron arreglados, con pruebas, igual que el rechazo recordado por función, la guarda de sesión al refrescar lugares y la hora límite exacta del apartado.

**Pendientes conocidos**

- Solo se puede comprobar en un teléfono: que después de «Iniciar sesión» (y de «Completar perfil», si se pidió) el registro se abra solo una vez cerrada la hoja.
- Sin familia en la cuenta (`family` es `null`), no se puede registrar a nadie desde la app: la hoja lo explica.
- La barra decide «se paga en la iglesia» con el precio de adulto (`currentTier`). Si el total fuera 0 (solo niños sin costo), la API lo aceptaría como gratis, pero la barra no ofrece «Registrarme».
- En la hoja, si fallan mis registros, el paso de personas muestra el error aunque la familia haya cargado; «Reintentar» lo resuelve.
- Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Eventos y registro»).

## Cómo quedó el paso 3b

Pago con tarjeta, solo en Amistad. Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Dónde vive cada cosa**

- Stripe vive en un solo archivo: `Apps/Amistad/Sources/Payments/StripeCardSheet.swift`. Es el único que importa `StripePaymentSheet` (el script de reglas lo revisa, con su caso en la autoprueba). Va en `Apps/Amistad` y no en `Apps/Shared` porque lo de `Shared` compila también en Servidores, y Servidores no cobra con tarjeta (taquilla es el paso 7).
- Ese archivo implementa `CardPaymentSheet`, un protocolo del dominio de Registro: presenta la hoja para un `clientSecret`, contesta `completed`, `canceled` o `failed(mensaje)` y la cierra si se le pide. No decide nada. `present` siempre regresa: Stripe (27.0.0) apaga el binding sin contestar si no encuentra desde dónde presentar, y tampoco contesta si se cierra una hoja que no llegó a presentarse; el archivo lo detecta sin adelantarse al resultado real (el porqué, con las líneas de Stripe, está en un comentario del archivo) y contesta `failed` con un texto. Cada presentación lleva su número: lo que Stripe conteste tarde de una no toca a la siguiente.
- `stripe-ios` va fijo en 27.0.0 (`exactVersion` en `project.yml`). Que `present` regrese sin adelantarse al resultado depende de cómo está escrita la hoja de Stripe en esa versión: el orden en que apaga su binding y entrega el resultado, y los casos en que no entrega nada. Antes de subirla hay que volver a leer las líneas que cita el comentario de `StripeCardSheet.swift` (`PaymentSheet+SwiftUI.swift` 281-283, 287-291 y 303-311; `PaymentSheet.swift` 124-134, 183 y 190-206; `PaymentSheetVerticalViewController.swift` 897-902), ajustar el comentario y el arreglo si cambiaron, y actualizar los stubs del arnés de tipos.
- Los resultados de Stripe (`PaymentSheetResult`) y del dominio (`CardSheetResult`) tienen casos con el mismo nombre (`.canceled`…): en ese archivo se escriben siempre con su tipo, y las funciones que reciben uno u otro se llaman distinto. En Linux, el arnés de tipos revisa ese archivo contra stubs con las firmas de la 27.0.0.
- La orquestación es de `RegistrationFeature` y se prueba en Linux: `CardCheckout` (dominio) espera el `clientSecret`, abre la hoja y, si termina, le pregunta a la API (`registration(id)`) hasta que el registro cambie. El resultado de la hoja nunca se toma como «pagado»: la verdad es el estado del registro, que la API cambia cuando Stripe le avisa (webhook). `CardPayments` (`registerAndPay`) se quitó: el 3a no queda con dos caminos.
- Las esperas (cada 2 s; el `clientSecret` hasta 10 s, la confirmación hasta 30 s y, si la hoja falla, 4 s), el reloj y el sueño se inyectan; las pruebas no esperan. Si se cancela una espera (nadie espera ya la respuesta) con la misma sesión, no se toma por cambio de sesión: antes de abrir la hoja no se pagó; después de que la hoja terminó, se está confirmando.

**Registrarse y pagar**

- Con tarjeta, `createRegistration` deja el registro en `pending_payment`, apartado unos minutos (`holdExpiresAt`), con su pago abierto. El registro sigue al paso de pago: el monto, el reloj del apartado («Tu lugar está apartado hasta las 6:42 p.m. · quedan 12 min») y la hoja de Stripe. Al apartar ya se avisa el cambio (`RegistrationChanges`): el registro existe.
- El `clientSecret` puede llegar `null` un momento (la API crea el cobro en Stripe después de guardar): se vuelve a pedir el registro hasta tenerlo.
- La hoja termina → se pregunta a la API. Confirmado → «¡Listo!» como el gratuito. Un anticipo pagado deja el registro apartado con su fecha límite: «Apartamos tus lugares. Paga $X en la iglesia antes del …». Si pasa el tope sin confirmarse → «Estamos confirmando tu pago»: el registro ya está en «Mis eventos» y su detalle se actualiza solo. Mientras la API no confirme un pago que la hoja dio por terminado, no se ofrece pagar otra vez (`SubmittedCardPayments`, uno para toda la app).
- La persona cierra la hoja → el registro sigue apartado: hasta cuándo, «Pagar ahora» (`payRegistration`: el mismo pago, la misma hoja) y «Cancelar registro» (suelta los lugares).
- La hoja falla → antes de decir que no se pagó se le pregunta a la API un par de veces («Revisando tu pago…»; «Confirmando tu pago…» queda para cuando la hoja sí terminó): el cobro pudo salir antes de que fallara (se cayó la red al volver), o la hoja se abrió sobre un pago que otra hoja ya terminó (tras reabrir la app, la lista de pagos «confirmándose» se vacía). Si el registro o ese pago ya cambiaron, se dice eso (pagado, vencido…); si no, el registro sigue apartado, con el texto de la hoja.
- Con la misma llave, la API contesta el registro como está ahora, no como quedó la primera vez (guarda la referencia, no una copia). Al confirmar otra vez después de perder la respuesta, el registro puede llegar vencido, cancelado o ya pagado: «¡Listo!» solo con lo que de verdad quedó (confirmado, o apartado para pagar en la iglesia, con su anticipo pagado si lo pedía); vencido o cancelado se dice así y se ofrece «Empezar de nuevo»; lista de espera o un estado que esta versión no conoce, con su texto y sin palomita. `DoneContent` tiene un texto por estado, sin un «todo lo demás está confirmado». Lo mismo con `payRegistration`: `CardCheckout` no abre la hoja para un registro que ya no es un apartado.
- El apartado vence (antes de abrir la hoja, con la hoja abierta o mientras se confirma): no se abre la hoja con un apartado vencido; se dice que venció y se ofrece «Empezar de nuevo» (si la API todavía guarda el apartado, se cancela para soltar los lugares). Si vence después de que la hoja terminó, se dice lo que hace la API: si el cobro entra y todavía hay lugar, el registro se confirma; si no, se devuelve completo.
- Pagar lo que falta desde el detalle de mi registro, si las reglas con que se hizo aceptan tarjeta: el saldo de un apartado, el anticipo pendiente o el mismo pago otra vez. `payRegistration` con `expectedBalanceDue` = el saldo que se vio; cada rama tiene su texto (`HoldExpired`, `PaymentFailed`, `PaymentMethodNotAllowed`, `PriceChanged`, el registro). Con `PriceChanged` se muestra el saldo nuevo y se pide confirmar otra vez.
- `payRegistration` lleva su propia llave (`PayRegistration`, con `RetryKey`, que en el 7c pasó a `AmistadCore`): el mismo registro con el mismo saldo esperado repite la llave tras un fallo sin respuesta; una respuesta la gasta; otro saldo lleva otra. Tocar dos veces «Pagar» no abre dos hojas ni manda dos llamadas.
- Todo anota la sesión: una respuesta o un resultado de la hoja que llega con otra sesión no se muestra ni avisa cambios, y si la sesión termina con la hoja abierta, la raíz la cierra (Stripe contesta `canceled`).

**El reloj del apartado**

- Se ve mientras falta pagar: en el paso de pago, en «Mis eventos» («Termina tu pago · quedan 12 min»), en el detalle del registro y en «Tu próximo evento» de Inicio. Un apartado de tarjeta no tiene `payBy`: se distingue del apartado para pagar en la iglesia («Apartado · paga antes del …») con `holdExpiresAt`, que Inicio y «Mis eventos» ahora piden. Las pantallas lo vuelven a pintar con `TimelineView` (cada 15 o 30 segundos en las listas; cada segundo en el detalle); `MyRegistration.paymentDue(at:)` decide qué decir.
- En el detalle, el botón «Pagar» sigue al mismo reloj: el view model decide con la hora que le pasa la pantalla (`payTitle(at:)`) y, al vencer el apartado o el plazo, el botón desaparece junto con el aviso. Tocarlo justo al vencer no cobra.

**La llave y Apple Pay**

- `STRIPE_PUBLISHABLE_KEY` y `APPLE_PAY_MERCHANT_ID` son ajustes de compilación vacíos que llegan al Info.plist de Amistad, como los de Supabase. Sin llave, la app se comporta como el 3a: la tarjeta se ve sin poder elegirse («El pago con tarjeta todavía no está disponible»). La lectura vive en `StripeSettings`, detrás de un cierre: mañana puede venir de la configuración remota.
- Apple Pay está preparado y apagado: con `APPLE_PAY_MERCHANT_ID` la hoja lo ofrece (país `MX`). El permiso `com.apple.developer.in-app-payments` no está (con el ajuste vacío rompería la firma); los pasos del dueño están en el README.
- `returnURL` es `org.somosamistad.amistad://stripe-redirect`, para regresar del banco en 3-D Secure. Amistad registra su esquema (`CFBundleURLTypes`) y la raíz pasa esas direcciones a Stripe (`onOpenURL`). El regreso de Google (`…://auth-callback`) lo recibe la hoja de autenticación misma, no pasa por ahí. Los métodos que se pagan después (OXXO y similares) están apagados: el apartado dura minutos.

**Lo que la API hace (leído en el backend)**

- `payRegistration` sobre un apartado de tarjeta sin `payBy` contesta `HoldExpired` en cuanto pasa `holdExpiresAt`. Reusa el pago abierto si cobra el saldo (o el anticipo que falta): mismo `clientSecret`. Un registro ya confirmado contesta el registro.
- `PriceChanged` trae el total nuevo, no el saldo: la app calcula el saldo (total nuevo menos lo pagado, que la API ya da neto de reembolsos pendientes, igual que lo compara). El nuevo precio no se guarda (la API lo descarta al rechazar), así que el registro y su pago abierto siguen mostrando el monto anterior hasta que se paga; el botón muestra el saldo nuevo.
- `expectedBalanceDue` solo se revisa cuando el precio cambió; si no cambió, la API cobra el saldo que tenga, sin compararlo.
- La API vence los apartados cada minuto, y nunca mientras Stripe tiene el cobro en proceso. Un cobro que entra con el registro ya vencido lo vuelve a confirmar si el evento sigue abierto y hay lugar; si no, se devuelve completo.

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono (Linux revisa los tipos de `StripeCardSheet.swift` contra stubs, no su comportamiento):

- La hoja real de Stripe con la llave de prueba: que se abra, cobre y conteste.
- Que la hoja de Stripe se presente encima de la hoja del registro (o del detalle) desde el ancla de la raíz.
- Que se cierre al terminar la sesión (y, con un cobro en curso, que Stripe lo termine antes de cerrarla).
- Que `present` regrese si Stripe no logra presentar: el arreglo se apoya en el orden en que Stripe apaga el binding y entrega el resultado, leído en su código.
- 3-D Secure con una tarjeta de prueba que lo pida: que el banco regrese a la app por `returnURL` (`stripe-redirect`) y que registrar el esquema no estorbe al regreso de Google.
- Apple Pay, una vez configurado.
- Que los relojes (y el botón «Pagar» del detalle) avancen solos en «Mis eventos», el detalle e Inicio.

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Pago con tarjeta»).

En la compilación automática, «Compilar Amistad» pasó de unos 7 a unos 14 minutos con Stripe; el trabajo «Apps» tiene un tope de 40. Cabe, pero si crece (otra biblioteca grande, Xcode más lento) conviene guardar en caché los paquetes resueltos antes de subir el tope.

## Cómo quedó el paso 3c

Boletos, Apple Wallet, lista de espera y «Agendar». Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Boletos**

- Se rehicieron en `RegistrationFeature`. «Mis boletos» (`TicketsViewModel`, alcance `.all`, desde el botón de «Mis eventos») los agrupa por evento; «Ver boletos» de un registro usa el mismo view model con alcance `.registration(id)`. Cada boleto se abre a pantalla completa (`TicketViewModel`): el QR grande, quién entra con él, la función y si sirve para entrar. El view model solo entrega el `code`: el QR lo dibuja la vista con CoreImage (`QRCodeImage`, que en el 7c pasó a `AmistadDesign` para que también lo use la taquilla de Servidores), sobre blanco. Mientras se ve un boleto, el brillo sube al máximo y regresa al salir (`FullBrightness`, en su propio archivo, con la pantalla de la ventana, no `UIScreen.main`). También regresa cuando la app deja de estar al frente (otra app, el centro de control, el bloqueo) y vuelve a subir al regresar con el boleto a la vista.
- Estado: activo; anulado («ya no sirve para entrar», sin QR); de un evento cancelado o que ya terminó (lo dice, sin QR); un estado que la app no conoce («No pudimos confirmar este boleto», nunca válido ni anulado); o ya usado, con el QR atenuado, solo cuando **ya entraron todos** y el código ya no sirve: de un solo uso, o en la función del boleto. Por día no se atenúa (un congreso deja volver a entrar): solo se dice «Hoy ya entraron todos…». Cómo cuenta lo dice el modo de entrada de cada `checkin` (`mode`, como en `staff-checkins.service.ts`): `single_use` (la «Función con boleto»: una entrada por persona en todo el evento, sin función ni día), `per_session` (por persona en la función del boleto) y `per_day` (por persona hoy, en hora de Saltillo). Las entradas se cuentan por persona (`attendeeId` en `holders` y en `checkins`): mientras falta alguien, «Ya entraron 1 de 3» y el QR se ve normal (`Ticket.entry(now:)`, probado con entradas como las guarda el servicio en cada modo). Un pase muestra además sus entradas una por una.
- La función se nombra con su día: «Función del viernes 18 de diciembre, 6:00 p.m.» (en la lista, el boleto y el boleto compartido).
- Operaciones: `Tickets`, `Ticket` (el boleto como está ahora), `ShareTicket`, `SharedTicket`, `ClaimSharedTicket`. El checador de operaciones no recorre fragmentos, así que la selección del boleto se repite en las tres que lo traen.

**Sin señal**

- `TicketStore` (dominio) solo guarda, lee y borra; las reglas son de `OfflineTickets` (dominio, probado en Linux): se guardan los activos de eventos que no han terminado cada vez que la API los da con esta sesión; solo se muestran con sesión; se borran cuando termina la sesión que los guardó (salir, vencer, borrar la cuenta, otra cuenta). La app avisa cada cambio de generación desde la raíz, y además cada lectura y cada guardado revisan antes si la generación cambió. Lo que se le pide al almacén va en orden (un guardado que salió antes de un borrado no puede quedar después). Al arrancar sin sesión se borra, salvo antes del primer desbloqueo (el archivo tampoco se lee entonces y la sesión puede abrirse al volver al frente).
- **Lo guardado lleva dueño** (revisión del PR #6). Borrar al terminar la sesión no basta: un borrado puede fallar, y la app puede cerrarse o arrancar antes del primer desbloqueo sin haber borrado. Por eso el archivo lleva la llave de la cuenta que lo guardó y la lectura la exige: lo que no tiene dueño, o no es de la cuenta de la sesión de ahora, no se entrega y se borra. La llave es `SessionAccount.accountKey` (`AmistadCore`; la da `UserSession`, así `RegistrationFeature` no sabe de Supabase): la huella sha256 del usuario de Supabase con un prefijo de la app (`AccountFeature.accountKey(for:)`), estable al renovar el token y al reiniciar, y que no se puede revertir. No es la generación, que cambia en cada arranque. Se guarda con el dueño de la sesión que pidió los boletos, y actualizar un boleto solo toca lo guardado por esa cuenta. Si la misma cuenta vuelve a entrar y el archivo sigue ahí, lo ve: es suyo.
- **Un borrado que falla no queda en silencio.** `TicketStore.clear()` dice si quedó algo que leer. `FileTicketStore` quita el archivo y, si no puede, escribe encima uno vacío y sin dueño (sin `.atomic`, que se puede aunque la carpeta no deje quitar archivos). Si tampoco puede, `OfflineTickets` lo vuelve a intentar en cada operación mientras no haya sesión; con sesión, la llave decide.
- **Desviación:** el archivo (`FileTicketStore`) vive en `RegistrationFeature/Data`, no en la app: así sus pruebas corren en Linux (con una carpeta temporal). La app solo le da la carpeta (`Application Support/Tickets`). Se escribe con `completeFileProtectionUntilFirstUserAuthentication` y fuera de los respaldos; el formato tiene versión (la 2 lleva dueño) y uno de otra versión, sin dueño o que no se entiende se descarta y se quita.
- **Al día sin abrir «Mis boletos»** (revisión del PR #6). Al arrancar, al volver al frente, al entrar o salir y cada vez que cambian mis registros (registro confirmado, pago, oferta aceptada, pase guardado: todos llaman `RegistrationChanges.record()`), la raíz pide mis boletos y los guarda en segundo plano (`OfflineTickets.refresh`, con las mismas reglas de generación y de dueño). Es una sola tarea de la raíz (`.task(id:)`, una vez al arrancar), `OfflineTickets` lleva uno solo a la vez: si se pide otro mientras uno va en camino (p. ej. se confirmó un pago mientras corría el de volver al frente), al terminar se pide una vez más (como mucho una, en una tarea propia que la cancelación de la raíz no corta). La respuesta de un refresco que salió antes de otro cambio a lo guardado (un pase que llegó, una lista más nueva) no lo pisa. Un pase guardado de un enlace se agrega en cuanto llega (`OfflineTickets.add`). Así «abre sin internet» es cierto aunque la persona nunca abra «Mis boletos» con red.
- «Ver boletos» de un registro anterior pide también los de eventos que ya terminaron (`tickets(includePast: true)`) y los marca «El evento ya terminó»; «Mis boletos» sigue mostrando solo los que sirven.
- Con red, la API manda: la lista que llega se muestra y reemplaza lo guardado, y un boleto anulado deja de verse como válido (también en lo guardado, al abrirlo). La respuesta (o el error) de una carga que ya se reemplazó, por otra sesión o por un cambio de mis registros, ni se muestra ni se guarda: no tapa a la más nueva aunque llegue después. Sin respuesta, se ve lo guardado con «Sin conexión. Son los boletos guardados el …» (o «No pudimos actualizar…» si fue otro error).

**Compartir y recibir**

- «Compartir boleto» pide `shareTicket` y abre la hoja de compartir del sistema con la URL. La URL vive en el view model solo mientras la hoja está abierta: no se guarda en el teléfono ni se escribe en ningún registro. `shareTicket` no pide `Idempotency-Key` (no crea registros ni cobra; revisado en el backend). Solo se ofrece para boletos activos de mi familia, de eventos que no han terminado (la API solo deja a los adultos de la familia que lo registró; el texto lo dice si contesta `not_found`). Uno que me compartieron no se vuelve a compartir.
- `/boleto/<token>` (la forma de `PublicLinksService`) abre en la app `SharedTicketScreen`: se ve sin cuenta (`sharedTicket` es pública) y «Guardar en mis boletos» (`claimSharedTicket`) pide cuenta, no el perfil completo: sin sesión abre «Iniciar sesión» con `gatedSheet` y, en cuanto se cierra con sesión, se guarda solo (`signInClosed()`, desde `SharedTicketSlot`). Antes de ofrecer guardar: si el enlace ya se guardó (`claimed`), lo dice (sin sesión, «Este pase ya se guardó en una cuenta», con «Iniciar sesión» para que quien lo guardó lo vea en sus boletos); con sesión, busca el `code` entre mis boletos: si ya está (guardado de un enlace) lo dice, y si es un boleto de mi familia (lo compartí yo) dice «Este pase es tuyo. Manda el enlace a quien lo va a usar.» y no deja guardarlo (la API le daría el enlace a quien lo compartió). Guardarlo avisa el cambio (`RegistrationChanges.record()`) y lo agrega a lo guardado en el teléfono (`OfflineTickets.add`).
- Los enlaces del sitio entran por `RootView.onOpenURL` → `AppLinks.appLink` → `LinkTarget`. **Dónde se abre** lo decide `LinkTarget.placement` (probado): un evento, un registro y un boleto compartido que llegan por notificación o enlace se abren en la pila de Inicio (se cambia a Inicio y se empuja la ruta), no en la hoja de la raíz: esa hoja retenía a «Completar perfil» y la cuenta nunca quedaba «lista», así que «Registrarme», «Anotarme» y «Guardar» no seguían solos después de entrar (justo el camino del aviso «se liberó un lugar»). Así la única hoja es la de «Iniciar sesión». Los avisos siguen en la hoja. Con «Completar perfil» en pantalla, o con otra hoja abierta en la raíz (un registro, un pago: `CompleteProfileViewModel.hasOpenSheet`), lo que llegó espera (`waiting`) y se muestra cuando se cierra; no se cierra la hoja de nadie. Abrir un enlace del sitio en la app pide el dominio asociado (Universal Links): el código está listo y el permiso no se agregó (sería con valores inventados); los pasos del dueño están en el README.

**Apple Wallet**

- «Agregar a Apple Wallet» es el botón oficial de PassKit (`PKAddPassButton`), solo con `features.wallet` encendido (mientras no llega la configuración, apagado) y si el teléfono puede agregar pases. El `.pkpass` se baja con el token de la sesión por el mismo cliente de la API (`GraphQLClient.file(at:)`: los mismos encabezados de la app y el mismo trato a un token rechazado que `perform`), detrás de `WalletPassRepository`. La petición siempre va al servidor de la API y bajo su raíz (la carpeta de `graphql`, con o sin «/» al final de la dirección): la ruta tiene que empezar con `files/` y ningún tramo puede estar vacío (`//`), ser `.` o `..` (tampoco codificados), llevar `/` o `\` codificados, ni caracteres que no van en una ruta (`:`, `?`, `#`, espacios); si no, falla sin pedir nada (`APIError.invalidPath`). El id del boleto va como un solo tramo (`GraphQLClient.pathSegment`). Lo que llega solo se le da a PassKit si es un pase: `Content-Type` `application/vnd.apple.pkpass` (como lo manda `apple-wallet.controller.ts`; sin importar mayúsculas ni parámetros), un ZIP (empieza con `PK`) y de 5 MB o menos; si no, «Lo que llegó no es un pase de Apple Wallet. Inténtalo más tarde.» (`invalid_pass`). PassKit vive en un solo archivo (`Presentation/Views/WalletPass.swift`; el script de reglas lo revisa). Cada error tiene su texto: sin red, boleto que ya no es mío (`not_found`), Apple Wallet no configurado en la API (`not_configured` o `feature_disabled`) y un pase que el teléfono no pudo abrir. La hoja del sistema lleva delegado: la documentación de `addPassesViewControllerDidFinish(_:)` dice que quien lo implementa cierra la hoja, así que la cierra la pantalla (con su estado) y sabe si el pase quedó en la billetera («Ya está en tu Apple Wallet»).

**Lista de espera**

- La barra del evento la ofrece cuando el evento tiene lista, el registro está abierto, no tengo registro y no hay lugar (en el evento o en alguna función próxima): «Anotarme en la lista de espera» pide cuenta (sin sesión, «Entrar» y sigue sola a la lista al quedar lista la cuenta) y abre una hoja (`WaitlistJoinViewModel`) con la función llena (si hay varias) y cuántos lugares, hasta `maxPartySize`. Cada rama de `joinWaitlist` tiene su texto: en la fila, ya estaba, no abierto, demasiados lugares (ajusta el máximo), sin lista, todavía hay lugares, ya no espera.
- Estados en la barra y en «Mis eventos»: en la fila («vas en el lugar 3»), lugar ofrecido («Tienes 2 lugares apartados hasta el …», con «Registrarme ahora»), y vencido por la hora. «Salir de la lista» libera el lugar. Anotarse, salir, aceptar y guardar un pase llaman `RegistrationChanges.record()`.
- «Registrarme ahora» abre el registro con la oferta (`WaitlistOffer`): la función es la de la oferta (no se elige ni se regresa a elegirla), se registra a lo más a tantas personas como lugares se apartaron y `createRegistration` lleva `waitlistEntryId`. Si la oferta venció, `HoldExpired` dice que el lugar pasó a la siguiente familia y ya no deja confirmar.
- «Mis eventos» pide mis entradas (`waitlistEntries`) y, como la entrada solo trae `eventId`, el nombre de cada evento con una operación propia (`WaitlistEvent`, el `event(id)` público). Si falla, la lista de registros no se afecta, y la entrada se ve igual sin el nombre («Evento con lista de espera»): un lugar ofrecido no se esconde. Con lugares en listas y sin registros no se pinta «Aún no tienes registros».
- Revisión del PR #6: la barra tiene reloj (a la hora en que vence el lugar ofrecido lo dice y vuelve a cargar; «Registrarme ahora» vencido también lo dice); si no se pudieron traer mis entradas, no ofrece anotarse ni sigue sola; nombra la función de la entrada y dice si hay otra entrada del mismo evento; un evento que solo se paga en la iglesia no ofrece la lista en la app. Con el evento lleno por su cupo total, la hoja ofrece todas las funciones próximas (la API calcula el lugar de cada función solo con su cupo); con una sola función, dice cuál. Cuando el registro dice «Solo quedan 2 lugares para 4 personas» (o ya no quedan) y el evento tiene lista, ofrece «Anotarme en la lista de espera» para todo el grupo en esa función, siempre que la API lo acepte (una entrada vigente por familia, evento y función: también con registro o en la lista de otra función); si ya estoy en la de esa función lo dice y no pinta el botón. «Mis eventos» nombra la función de cada entrada (`WaitlistEvent` trae la hora de cada función). Con un lugar ofrecido y un pago con tarjeta (todo o el anticipo), el resumen avisa que el lugar depende de terminar el pago a tiempo; si vence el apartado, no se ofrece «Empezar de nuevo» con la oferta (la API ya la dio por usada).
- Con `features.registration` apagado no hay lista de espera (la barra no se ve y «Mis eventos» no la muestra). El aviso de «se liberó un lugar» llega por notificación con el enlace del evento, que ya abría el evento en la app.

**«Agendar»**

- El detalle del evento ofrece «Agendar» con la hoja del sistema (EventKitUI), en un solo archivo (`EventsFeature/Presentation/Views/AddToCalendarSheet.swift`). Qué fechas van lo decide `EventDetailViewModel.calendarEntries` y `CalendarEntry.eventDates(in:)`, probado: con funciones, una por función que todavía no empieza (si hay varias se pregunta cuál; un fin anterior al inicio no se usa); sin funciones, del primer día a la hora en que empieza al último a la hora en que termina, en hora de Saltillo (sin hora de fin, dos horas después del último inicio). Si a cualquiera de los días le falta la hora, va de días completos del primero al último (nunca unas horas). Un evento cancelado o que ya pasó no la ofrece, y tampoco mientras no llega el evento completo (o si falló): sin él no se sabe si tiene funciones.
- Días completos (revisión del PR #6): van «flotantes», sin zona, con las fechas armadas con el calendario gregoriano en la zona del teléfono (no `Calendar.current`: con calendario budista o japonés el año se leería como otro; `CalendarEntry.eventDates(timeZone:)`, probado) (la documentación de `EKCalendarItem.timeZone` pide armar así las de un evento flotante), y el fin es el último día, no la medianoche siguiente: el fin de un evento de días completos incluye su día. La documentación de `EKEvent` no lo dice con todas sus letras; queda en los pendientes de teléfono.

**Otros cambios**

- `SiteLink` y `LinkTarget` (`AmistadCore`) conocen `/boleto/<token>`. El script de reglas conoce EventKit y EventKitUI (interfaz) y obliga a que PassKit, EventKit y EventKitUI vivan cada uno en su archivo.
- `AmistadTestSupport.RecordingAPI` registra también peticiones `GET` y contesta con un estado HTTP y un `Content-Type`, para probar la bajada del pase; da su `endpoint` para comprobar a dónde se pidió.
- Pantallas que no estaban en el lienzo: «Mis boletos» (la lista), el boleto compartido abierto desde su enlace, la hoja «Lista de espera» (función y lugares) y el aviso de un lugar ofrecido en «Mis eventos». El lienzo pone «Agregar al calendario», «Cómo llegar» y «No puedo ir» en «Más opciones» del boleto; aquí «Agendar» está en el detalle del evento (decisión 7) y el boleto solo trae Apple Wallet y «Compartir».

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- Que la app Servidores lea el QR (corrección `M`, ampliado sin suavizar, sobre blanco también en modo oscuro).
- Que el brillo suba al abrir un boleto, regrese al salir y al cambiar de app (o abrir el centro de control), y vuelva a subir al regresar.
- Que un evento, un registro o un pase compartido abierto desde una notificación o un enlace se abra en Inicio y que, sin sesión, «Registrarme», «Anotarme» y «Guardar» sigan solos después de entrar.
- «Agendar» de días completos: que del 18 al 19 quede del 18 al 19 (no al 20) con el teléfono en otra zona; y el orden «elegir función → hoja del calendario».
- Apple Wallet real con un pase firmado por la API: el botón, la hoja, y que el pase se actualice si el evento cambia.
- La hoja de calendario: que no pida permiso y que la hora quede en la de Saltillo aunque el teléfono esté en otra zona.
- Los enlaces universales, una vez configurado el dominio asociado, y que la app los reciba con la hoja de Stripe también escuchando enlaces (`onOpenURL` en la raíz).
- Que lo guardado abra sin señal después de reiniciar el teléfono (archivo protegido hasta el primer desbloqueo).

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Boletos y lista de espera»).

## Cómo quedó el paso 4

Mensajes con reproductor: ver un mensaje o una alabanza dentro de la app, seguir una serie y retomar lo que quedó a medias. Todo es público: no depende de la sesión, salvo el historial local.

**El reproductor**

- YouTubePlayerKit **2.0.5**, la versión estable más reciente, con la API confirmada en su código. Vive en un solo archivo de la app (`Apps/Amistad/Sources/Player/YouTubePlayerSlot.swift`, en `WRAPPERS` de `check_architecture.py`, con sus casos en la autoprueba). `MessagesFeature` no la importa: `MessageScreen` deja un hueco (`player`, como el de registro en el detalle de evento) que la app llena. El hueco recibe `PlaybackRequest` (video, segundo de inicio y una llave que cambia con «Empezar de nuevo») y avisa con `PlaybackEvent` (segundo, duración, reproduciendo, en pausa, terminó, falló). El archivo no decide nada: pasa los avisos al view model.
- **Versión fija**, como Stripe: el tiempo actual llega por `currentTimePublisher`, que la librería marca como no oficial (el evento `.videoProgress`). Antes de subirla hay que volver a revisar en su código esa API, `durationPublisher`, `playbackStatePublisher`, `statePublisher` (los errores) y los parámetros (`startTime`, `Configuration`).
- Privacidad y reglas de YouTube: el iframe oficial, sin reproducción en segundo plano, sin imagen en imagen, sin descargas, pantalla completa del sistema y datos del sitio que no se guardan entre sesiones (`useNonPersistentWebsiteDataStore`). La 2.0.5 no ofrece el dominio de privacidad mejorada (`youtube-nocookie.com`): queda anotado. La app no registra lo que se ve en ningún lado; el avance solo se guarda en el teléfono.
- Si el reproductor falla (no se permite embebido, no existe, falló la página), se dice «Este video no se puede ver aquí.» y se ofrece «Reintentar» (se vuelve a armar desde donde iba; si todavía no se reprodujo nada, desde el punto de retomar, para no pisar el avance guardado) y «Abrir en YouTube».
- **Pausa** (revisión del PR #7): la librería solo pausa al desmontar su vista, y una pantalla que queda en la pila (otra encima, otra pestaña, «En vivo» desde Inicio) seguiría sonando debajo, o habría dos reproductores a la vez.
  - Al dejar de verse la pantalla (`onDisappear`) se pausa. El view model lleva el estado (`PlaybackRequest.paused`) y el archivo de la app pausa al recibirlo; además, el hueco pausa por su cuenta en su propio `onDisappear` (es mecánico), para no depender de que el pedido llegue a una vista que ya no se ve. Se guarda dónde iba y deja de contar como reproduciendo; lo que el reproductor avise al volver cuenta de nuevo, aunque repita el último estado (si la pausa no llegó, sigue reproduciendo y lo dice otra vez). Volver a la pantalla no reanuda sola.
  - Al pasar la app a segundo plano **se guarda el avance de la pantalla que se ve, pero no se pide la pausa** (decisión del arquitecto en la segunda revisión). Una pantalla que quedó atrás ya guardó al dejar de verse; guardarla otra vez la pasaría al frente de «Seguir viendo» sin que nada cambiara. La app no declara audio en segundo plano (`UIBackgroundModes` solo tiene `remote-notification`), así que el sistema detiene la reproducción del teléfono por su cuenta; pedir la pausa solo lograba apagar la tele de quien manda el mensaje por AirPlay y bloquea el teléfono.
  - Con `fullscreenMode: .system` la pantalla completa la presenta el sistema sobre la misma vista (en la 2.0.5 el modo `.system` apaga el fullscreen del elemento HTML, `YouTubePlayerWebView.swift`): no hay `onDisappear`, así que no pausa.
- Las suscripciones del archivo de la app van en una sola `.task` (con `values` de cada publicador), no en `body`: no se vuelven a suscribir en cada evaluación. Un estado repetido (`playbackStatePublisher` repite el último al suscribirse) no guarda dos veces: lo filtra el view model.
- El arnés de tipos revisa el archivo contra stubs de Combine, SwiftUI y YouTubePlayerKit con las firmas de la 2.0.5.

**Pantallas**

- **La pestaña Mensajes** (`MessagesViewModel`) tiene «Seguir viendo», la entrada a «Series», mensajes o alabanza (`kind`), buscar por texto (`search`) y la página que sigue al llegar al final (si no llega, «No se pudo cargar más · Reintentar»). Buscar espera un momento después de la última tecla y cancela la búsqueda anterior; una respuesta vieja que llega tarde no pisa la nueva (cada carga lleva su número), y cancelar no es un error (`CancellationError`, `URLError.cancelled`). Al cambiar de tipo o de texto, lo de antes deja de verse: se ve cargando y, si falla, el error con «Reintentar». Al volver de un mensaje no se recarga desde la primera página: se queda donde iba; recargar es deslizar hacia abajo. Una lista que ya llegó (con mensajes o vacía) no se refresca sola: solo al deslizar, al cambiar de consulta o al reiniciar la app. Es por diseño. Si no hay nada: «No encontramos nada con «…».», «Todavía no hay mensajes» o «Todavía no hay alabanza».
- **Un mensaje** (`MessageViewModel`, `MessageScreen`) muestra el reproductor arriba, el título, la fecha y las vistas, la descripción con enlaces tocables (`TextPart`) y «Compartir» (la dirección de YouTube, con la hoja del sistema). Si se abrió desde una serie, muestra los episodios que siguen, y cada uno se abre con la misma serie (la cadena sigue episodio tras episodio). Al terminar ofrece el siguiente episodio, sin reproducirlo solo. El reproductor arranca con lo que traía la lista, sin esperar al mensaje completo. Mientras llega el mensaje completo se pinta lo que traía la lista; si falla (o ya no existe), se queda con eso. Lo que ya llegó (el mensaje completo y la serie) no se vuelve a pedir al volver a la pantalla; lo que no llegó (sin red, o la carga se canceló al cambiar de pestaña), sí.
- **Series**: la lista (`SeriesListViewModel`, paginada) y una serie (`SeriesViewModel`) con sus episodios en orden, cuáles ya se vieron en este teléfono y cuál sigue: el que va a medias o, si no hay, el primero sin ver después del último visto. Las dos se piden hasta que llegan; después, al volver, la lista se queda donde iba y la serie solo vuelve a marcar lo visto.
- **Una carga cuenta como hecha solo cuando llegó** (revisión del PR #7). Una carga cancelada (la pantalla dejó de verse, otra búsqueda la reemplazó) no es un error: no cambia lo que se ve, y al volver se pide de nuevo. Cancelar la página que sigue tampoco es que falló. Vale para la pestaña Mensajes, un mensaje, las series y «Seguir viendo».
  - En la pestaña Mensajes, en la lista de series (desde el paso 5) y en un mensaje, mientras una carga va en camino no se pide otra. Una serie y «Seguir viendo» no llevan esa guarda: a lo más se pide dos veces.
  - En la pestaña Mensajes, si una carga vieja llega tarde porque la más nueva se canceló (se jaló para refrescar y se salió), la lista se pide de nuevo en lugar de quedarse cargando. Solo pasa por una respuesta descartada, así que no hay bucle.
  - La página que sigue va atada a su lista: la de una lista anterior que siga en camino no detiene la de la nueva.
- **Inicio**:
  - El estante de mensajes y la serie actual ya no abren YouTube: se ven en la app (`HomeDestination.message` y `.series`).
  - «Seguir viendo» aparece debajo de la reunión. Es un hueco de `HomeScreen` que la app llena con `ContinueWatchingShelf`, porque Inicio no conoce Mensajes.
  - La tarjeta en vivo abre el reproductor con `live.youtubeVideoId` solo si la API dice que está en vivo (`isLive`) y el id viene (`.live`); si no, abre `watchUrl` fuera de la app. Es decisión de la app: fuera del aire, un id que quedó de antes no se abre. En vivo no se guarda avance.
- Pantallas que no estaban en el lienzo: la lista de series y el aviso de error del reproductor.

**«Seguir viendo» es del teléfono**

- La API no guarda el avance. `WatchHistory` (probado en Linux) tiene las reglas y guarda detrás de `WatchProgressStore`:
  - Mientras se reproduce se guarda cada 10 segundos, y también al pausar, al terminar y al salir de la pantalla.
  - Menos de 30 segundos no entra.
  - Desde el 95 % cuenta como visto, y en un video de 10 minutos o más también a menos de un minuto del final (en algo más corto, un minuto sería casi todo). Terminar de reproducirse cuenta aunque no se sepa la duración; una duración 0 no se usa. Sale de «Seguir viendo» y la serie lo marca. Visto se queda visto: volver a verlo, también con «Empezar de nuevo», no lo regresa a «Seguir viendo» ni lo desmarca.
  - El guardado cada 10 segundos se cuenta desde el último guardado; después de «Empezar de nuevo» o de regresar en el video, desde ahí.
  - Al abrir un mensaje con avance retoma donde iba («Retomas en 12:34», con «Empezar de nuevo»).
  - Se guardan los 50 más recientes y lo viejo se descarta.
- «Seguir viendo» (en Inicio y en la pestaña, un solo `ContinueWatchingViewModel`) pide cada video a la API (`message(id)`, a lo más 10), solo cuando cambió lo guardado (`WatchHistory.version`, observable): no en cada aparición. Una carga cuenta como hecha solo si llegó todo: si se cancela (otra pestaña, la lista se deslizó) no cambia lo que se ve, y si a alguno le faltó la red se queda lo que ya se sabía de él; en los dos casos se vuelve a pedir la siguiente vez que aparece. Se anota la versión de cuando empezó la carga: lo que cambió mientras tanto se vuelve a pedir. Quitar uno que ya no existe también cambia la versión: cuesta una carga más, y ahí termina. Si ya no existe (`not_found`), se quita sin decir nada; sin red no se quita nada.
- `WatchHistory` vive en la presentación porque es observable: necesita Observation, que el dominio no importa. Sus reglas no dependen de SwiftUI (se prueban en Linux), y sus tipos y `WatchProgressStore` están en el dominio.
- **Al cerrar sesión o cambiar de cuenta se borra**, para que quien entre después no vea lo que veía otra persona. La raíz avisa cada cambio de generación y además cada lectura lo revisa. Entrar sin haber tenido sesión no borra: es la misma persona que ya estaba viendo. «Borrar lo que vi» está en el menú de la pestaña Mensajes.
- **Lo guardado lleva de quién es** (revisión del PR #7), como los boletos sin señal: la llave de la cuenta (`SessionAccount.accountKey`), o «nadie» si se guardó sin sesión. Al leer, lo de una cuenta que no es la de ahora (o si ahora no hay sesión) no se entrega y se borra: así no aparece aunque la sesión haya terminado con la app cerrada. Lo de «nadie» con sesión se adopta. Con sesión pero sin la llave de la cuenta no se sabe de quién sería: no se guarda ni se entrega nada, y nada se borra (como los boletos). El formato anterior (versión 1, sin dueño) se descarta.
- Un mensaje abierto antes de que terminara una sesión no vuelve a escribir después del borrado. Entrar no cuenta: quien estaba viendo sin sesión y entra sigue guardando (lo suyo se adopta). Si hubo más de un cambio de sesión sin que nadie mirara, se toma como que una sesión terminó.
- **Desviación:** el almacén (`DefaultsWatchProgressStore`, en `UserDefaults` con un formato con versión) vive en `MessagesFeature/Data` y no en la app, para probarlo en Linux. La app solo le da el `UserDefaults`.

**Enlaces**: `PublicLinksService` de la API no manda enlaces a mensajes ni a series, así que `SiteLink` y `LinkTarget` no cambian.

**Operaciones**: son nuevas `Message`, `Series` y `SeriesList`, y `Messages` acepta `search` (37 en total, con sus respuestas de ejemplo y el manifiesto al día).

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- La reproducción real.
- Que la pantalla completa sea la del sistema.
- Que «Seguir viendo» retome en el segundo exacto (la librería arranca en el segundo entero).
- La rotación.
- Que el tiempo llegue mientras se reproduce: es un evento no oficial.
- Que un video sin permiso para embebido muestre «Abrir en YouTube».
- Que al cambiar de pestaña, tocar otro episodio o abrir «En vivo» desde Inicio, el audio de la pantalla anterior se detenga (no dos reproductores a la vez), y que la pantalla completa del sistema no lo pause.
- Al pasar a segundo plano o bloquear el teléfono: que el audio del teléfono se detenga (lo hace el sistema; la app no pide pausa), que AirPlay siga reproduciendo, y en qué estado está el reproductor al volver.

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Mensajes»).

## Cómo quedó el paso 5

Grupos: encontrar uno por tipo y zona, ver de qué se trata y pedir unirse desde la app. Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Lo compartido**

- **Las cargas de una lista por páginas viven en `AmistadCore` (`PagedList`)**, con lo aprendido en el paso 4. Lo usan la pestaña Mensajes, la lista de series y el directorio de grupos; antes cada uno llevaba su cuenta.
  - Una carga cuenta como hecha solo cuando llegó.
  - Una cancelada (la pestaña dejó de verse, otra consulta la reemplazó) no es un error: no cambia lo que se ve, y como no llegó, al volver se pide de nuevo (`needsLoad`). Mientras una va en camino no se pide otra.
  - Cada carga lleva su número: la respuesta de una anterior no se muestra. Si llega cuando la más nueva ya se canceló, la lista se pide de nuevo (sin bucle: solo por una respuesta descartada, y no desde una tarea cancelada).
  - Otra consulta deja de mostrar lo de antes; refrescar lo deja mientras llega lo nuevo.
  - La página que sigue va atada a su lista. Si no llega, «No se pudo cargar más · Reintentar»; cancelarla no es que falló.
  - Es un valor: el view model lo guarda en una propiedad observada y lo cambia antes y después de cada petición (`await Result(awaiting:)`, que corre donde lo llaman). Se prueba solo, en `AmistadCoreTests`, y con cada lista. `AmistadCore` no puede importar Observation; por eso no es una clase observable.
- `isCancellation(_:)` también pasó a `AmistadCore`: `CancellationError`, `URLError.cancelled` o cualquier error de una tarea ya cancelada (el cliente envuelve el de `URLSession` como `APIError.transport`).
- Pendiente del paso 4: la página que sigue de la lista de series ya va atada a su carga (es la de `PagedList`), con su prueba.
- `FieldBox` (el campo de formulario de Cuenta) y «No se pudo cargar más · Reintentar» (`LoadMoreFailedRow`, de Mensajes) pasaron a `AmistadDesign`: ahora los usan dos funcionalidades.
- `ContactPhone` (`AmistadCore`): la regla de la API para un celular con el que se puede contactar a la persona. La usan Grupos y Cuenta (ver «Quiero unirme»).
- `RemoteConfigStore` pasó de la app a `HomeFeature`, con `FeaturesMemory`: las funciones encendidas se recuerdan entre arranques (ver «La bandera…»).

**El directorio**

- Filtros por tipo y por zona, que se mandan a la API (`groups(type:zone:)`). Los tipos son los de la API (`GroupType`: grupos pequeños, ministerios, clases, otros). **La API no da la lista de zonas**: salen de los grupos que ya llegaron, crecen mientras llegan más y se comparan sin distinguir mayúsculas, como la API. Una zona que solo tienen grupos que todavía no se han cargado no aparece hasta que llegan.
- Cada fila dice día y hora («Miércoles · 8:00 p.m.», día ISO y `Fmt.time`), el tipo y la zona, y abre el detalle. Los textos de vacío dicen qué filtros no encontraron nada («No hay clases en la zona Norte»).
- Las cargas siguen `PagedList`. Volver de un grupo no recarga ni pierde el lugar; recargar es jalar para refrescar.

**El detalle**

- Se pinta de inmediato lo del directorio y se pide el grupo completo (`group(id)`) por la descripción: nombre, tipo, zona, día y hora, quién lo dirige, el lugar y de qué se trata. **Sin teléfono ni contacto** de quien lo dirige: la API no los da. El lugar es texto libre: no se ofrece mapa. Sin lugar, la zona, con «Al pedir unirte, quien dirige el grupo se pone en contacto contigo», que es lo que la API promete al recibir la solicitud. No se dice cada cuánto se reúne ni que la dirección se comparte: la API no da ninguna de las dos.
- Cuenta como cargado solo cuando llegó: cancelado no es error y se pide al volver; si falla, se queda lo del directorio con un aviso y «Reintentar». Un grupo que ya no está (`not_found`) lo dice y no ofrece unirse.

**«Quiero unirme»**

- **Pide cuenta**, como registrarse a un evento: sin sesión la API pide Turnstile, que es del sitio. Sin sesión abre «Iniciar sesión» y sigue sola a la confirmación cuando la hoja se cerró y la cuenta quedó lista (`isAccountReady`), en el orden en que la app avise las dos cosas. La marca de «seguir» se suelta si se cierra «Iniciar sesión» sin entrar, si la sesión se cierra o cambia antes de quedar lista, y si algo falla (el grupo ya no está, o los grupos se apagaron). Las hojas van con `gatedSheet`; como «Iniciar sesión» es de Cuenta, las pone la app (`GroupDetailSlot`). La barra de registro de un evento tenía el mismo orden frágil (solo seguía si «lista» llegaba después del cierre) y quedó igual de firme; el boleto compartido no depende de ese aviso (sigue al cerrarse la hoja).
- **La confirmación** (`GroupJoinSheet`) dice qué se comparte con quien dirige el grupo, mi nombre y mi celular, y los muestra de mi perfil (`me`, por `JoinProfileRepository`: la app lo da con el repositorio de Cuenta).
  - Si el perfil no tiene celular, se pide ahí y se manda en `phone`. Basta así: con sesión la API toma el perfil y el dato que se manda solo llena lo que falta. No se guarda en el perfil (no hace falta `updateMe`), y la hoja lo dice. Lo escrito se revisa con la regla exacta de la API y el aviso va bajo el campo.
  - **Desviación:** la API acepta la solicitud sin celular, pero entonces la solicitud no lleva cómo contactar a la persona. La app lo pide antes de mandar.
  - **El celular del perfil que no sirve** (revisión del PR #8). «Mi cuenta» acepta de 7 a 25 caracteres (`updateMe`), pero unirse pide de 10 a 15 dígitos y, con sesión, la API usa el del perfil aunque se escriba otro. Si el del perfil no le sirve, la hoja no ofrece mandar: dice «Tu celular en Mi cuenta no está completo…» y lleva a «Mi cuenta» (la pone la app); al volver, pide el perfil de nuevo.
  - **Una sola regla** (`ContactPhone`, en `AmistadCore`), la exacta de la API (`PHONE_PATTERN` y `isValidPhone`, con los espacios de JavaScript): la usan la confirmación (lo escrito y el número del perfil) y el perfil. «Mi cuenta» y «Completar perfil» piden con ella un celular **nuevo**; uno ya guardado que no la cumple no impide guardar lo demás, solo se pide corregirlo al editarlo.
- **Sin doble envío:** el botón se apaga mientras se manda; un fallo de red deja reintentar. La API contesta lo mismo si ya había una solicitud pendiente, así que el teléfono no las recuerda y no lleva `Idempotency-Key` (la API no la pide aquí).
- Después de mandar se muestra el `message` de la API, y el grupo dice «Solicitud enviada» mientras dure la pantalla y sea la misma sesión.
- Lo que se muestra del perfil y la respuesta anotan la generación: si la sesión cambió, no se muestran y la hoja lo dice.
- Textos propios para un grupo que ya no está, demasiadas solicitudes seguidas (`rate_limited`) y `validation_failed`. Como el nombre y el celular ya se revisaron con las reglas de la API, un `validation_failed` es que la solicitud salió sin token (ver abajo): se dice «No pudimos verificar tu sesión…».
- Si al mandar la API dice que el grupo ya no está, el detalle también deja de ofrecer «Quiero unirme».

**La bandera, los enlaces y las operaciones**

- Con `features.groups` apagado la pestaña Grupos no aparece (si estaba a la vista, se vuelve a Inicio) y el detalle no ofrece unirse. Inicio ya escondía su estante de grupos. «Más» no tiene entrada a grupos.
- **Las funciones encendidas se recuerdan entre arranques** (revisión del PR #8). Antes, con una función apagada, la pestaña aparecía en cada arranque hasta que llegaba la configuración, y si Inicio no cargaba se quedaba. `RemoteConfigStore` pasó de la app a `HomeFeature` (Inicio es quien la trae) y guarda las funciones de la última configuración que llegó detrás de `FeaturesMemory` (en `UserDefaults`, con versión; la app le da el suyo). Mientras no llega la de esta corrida, valen las recordadas; sin nada recordado, como antes: el registro y los grupos se ven y la billetera no. Vale para todas: registro, billetera y grupos.
- `PublicLinksService` no manda enlaces a grupos: `SiteLink` y `LinkTarget` no cambian.
- Operaciones nuevas: `Group` y `RequestToJoinGroup`; `Groups` acepta `type` y `zone`. Son 39, con sus respuestas de ejemplo y el manifiesto al día.

**Lo que hace la API (leído en el backend)**

- `requestToJoinGroup` con sesión toma nombre y celular del perfil; lo que se manda solo llena lo que falta. Sin nombre en ningún lado es `validation_failed`. Sin celular, la solicitud se guarda sin él. Lo escrito tiene que cumplir `PHONE_PATTERN` (`^[+\d\s().-]{7,25}$`), y el celular que se usa, de 10 a 15 dígitos.
- Una solicitud pendiente de la misma persona no crea otra y contesta lo mismo. No pide `Idempotency-Key`. Tiene el límite de formularios públicos: 5 por minuto por cuenta (o por dirección sin sesión), `rate_limited`.
- `group(id)` contesta `not_found` si el grupo no existe o no está activo. `groups` filtra por tipo exacto y por zona sin mayúsculas. El directorio y `group(id)` van en caché 60 segundos: un cambio en el panel tarda hasta un minuto en verse.

**Lo que no está en el lienzo, o está distinto**

- El lienzo muestra un mapa de zonas, filtros por edad y un formulario con familia, domicilio y tipo de matrimonio. La API no da nada de eso, así que no se hizo.
- Los tipos del lienzo (Matrimonios, Mujeres, LIFE…) no son los de la API: se usan los de la API.
- En el lienzo cada fila tiene «Unirme»; aquí la fila abre el detalle, y «Quiero unirme» está al pie del detalle, con la confirmación.
- Pantallas que no estaban en el lienzo: la confirmación tal como quedó, «Solicitud enviada» y los avisos de error.

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- Que después de «Iniciar sesión» (y de «Completar perfil», si se pidió) la confirmación se abra sola una vez cerrada la hoja.
- Que la pestaña Grupos desaparezca al apagarse `features.groups` con la app abierta.

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Grupos»).

## Cómo quedó el paso 6

Familia: armarla en la app (agregar a los hijos y a otros adultos, corregir sus datos, quitarlos), invitar a otro adulto a unir su cuenta, aceptar una invitación y salir. Registrar a la familia ya no depende de nada fuera de la app. Lo que se decidió aquí y lo que se hizo distinto, y por qué.

**Lo compartido**

- **Módulo nuevo `FamilyFeature`**: «Mi familia», agregar y editar, quitar, invitar, «¿Eres tú?» y salir. Registro sigue pidiendo su familia con su propia operación (`Family`, por `FamilyMembersRepository`) y Familia con la suya (`FamilyMembers`, con cuenta e invitación de cada quien): no se importan entre sí.
- **`FamilyMember` pasó de Registro a `AmistadCore`**: la usan las dos. Con `Relationship.title` («Cónyuge», «Hijo o hija»…) y `CalendarDay.age(on:)`. Familia la envuelve en `Family.Member`, con `hasAccount` y la invitación vigente.
- **`FamilyChanges`** (`AmistadCore`), como `RegistrationChanges`: la app arma uno (`FamilyLog`, `@Observable`) y lo pasa a quien cambia la familia y a quien la muestra. Ver «Los cambios avisan».
- **Errores por campo**: `ServerError.fields` lee `extensions.fields` de `validation_failed` (un renglón roto se ignora) y `APIError.fieldMessages` da el primero de cada dato. El repositorio de Familia lo convierte a `MemberRejected` (`name`, `role`, `relationship`, `birthDate`, y `person` para lo que es de la persona entera); si ningún campo es de la pantalla, el error sigue como llegó.
- **Enlaces**: `SiteLink` lee `/familia` y `/familia/invitacion/<token>` (las formas de `PublicLinksService`). `LinkTarget`: la invitación se abre en la app con o sin sesión; mi familia, con sesión (sin ella, el sitio). Las dos en la pila de Inicio, como un evento: así «Iniciar sesión» es la única hoja y aceptar sigue solo. Las notificaciones de familia («se unió», «salió», `/familia`) ya abren «Mi familia».
- **La bandera** `features.familySharing` sale de `RemoteConfigStore` (`isFamilySharingEnabled`), recordada entre arranques. Sin configuración ni recuerdo, apagada, como la billetera: si se ofreciera, crear la invitación fallaría con `feature_disabled`.

**«Mi familia»**

- Se abre desde «Más» (fila «Mi familia», solo con sesión) y desde una notificación o un enlace de familia.
- Adultos primero, luego hijos, en el orden de la API. De cada quien: nombre, «Tú» o su parentesco, la edad si hay fecha (al día de hoy en la hora de la iglesia; «Menos de 1 año»), y «Con cuenta», «Sin cuenta todavía» o «Invitación enviada · vence el sábado 12 de diciembre». Una invitación que ya venció se ve como sin invitación.
- A quien tiene cuenta (también a mí) no se le edita ni se le quita: la API solo deja que esa persona cambie sus datos o salga. Mis datos se cambian en «Mi cuenta».
- Recarga al aparecer, al cambiar la sesión y con cada cambio a la familia (`reloadKey`). Una respuesta pedida antes de un cambio o con otra sesión se descarta; lo de otra sesión no se muestra. Cancelada (se fue de la pantalla) no es un error. Si la sesión termina, la pantalla se cierra, como «Mi cuenta».

**Agregar y editar**

- En una hoja (`MemberFormSheet`): nombre, adulto o hijo, parentesco (los de la API menos `self`) y fecha de nacimiento con el selector de fecha del sistema, de 1900 a hoy. Para un hijo la fecha es obligatoria; para un adulto, opcional y se puede quitar.
- Se revisa antes de mandar con las reglas y los textos de la API (nombre sin espacios, de 1 a 200 caracteres contados como JavaScript; la fecha de un hijo; nada futuro ni antes de 1900). Lo que la API rechace igual se muestra bajo su campo; lo de la persona entera («Para cambiar tus datos usa tu perfil»), arriba.
- Editar manda solo lo que cambió; quitar la fecha manda `null`. Un rol o parentesco que esta versión no conoce y no se tocó no se manda ni se revisa.
- Lo guardado aparece de inmediato en la lista (un adulto nuevo, después de los adultos) y avisa a `FamilyChanges`.

**Quitar**

- Desde la hoja de editar, con confirmación. Si la API contesta `HasActiveRegistrations`, se muestra su texto y cada lugar que lo impide: los registros con el nombre de su evento (de mis registros próximos, que la app da con Registro por `UpcomingRegistrationsRepository`; sin ellos, «Un registro») y la lista de espera por cantidad. Tocar uno cierra la hoja y abre el detalle del registro, o «Mis eventos» para la lista de espera.
- Alguien que ya no está en la familia (`not_found`) lo dice y recarga.

**Invitar a otro adulto**

- Solo con `features.familySharing`, solo a un adulto sin cuenta. «Invitar» crea la invitación y abre la hoja de compartir del sistema con el enlace y un texto corto.
- **El enlace se entrega una sola vez**: vive en el view model mientras la hoja de compartir está abierta y se suelta al cerrarla. No se guarda, no se escribe en registros y la operación ni siquiera pide el token (basta el enlace). Una prueba revisa que, al cerrar la hoja, no quede en ninguna propiedad.
- Con invitación vigente, la fila tiene «Volver a invitar» (avisa que el enlace anterior deja de servir; la API lo cancela) y «Cancelar invitación». Si ya se usó, se dice («Esa invitación ya se usó») y la lista recarga: ahora tiene cuenta.
- Debajo de la lista, si hay un adulto sin cuenta, «Ana ya aparece en tus registros. Si le invitas…», como en el lienzo.

**«¿Eres tú?»: aceptar una invitación**

- El enlace abre la pantalla (`InvitationScreen`) con la vista previa pública: quién invita («Daniel te agregó a su familia») y con qué nombre («¿Eres Ana Torres?»), y hasta cuándo sirve.
- **Qué pasa al aceptar**, como lo hace la API (`family-merge.ts`):
  - mi cuenta toma el lugar de la persona invitada en esa familia, y el nombre con que me agregaron pasa a ser el de mi perfil en todos lados («Mi cuenta», mis registros, mis solicitudes); después lo puedo cambiar en «Mi cuenta» (`updateMe` cambia ese nombre);
  - mis registros, mis lugares en lista de espera y mis boletos pasan a la familia, y veo e inscribo a los suyos;
  - mi correo, mi idioma, mis avisos y mis solicitudes a grupos siguen siendo míos; mi celular y mi fecha de nacimiento solo se usan si la familia no los tenía;
  - para aceptar, mi cuenta no puede tener a otros familiares agregados, y la API avisa a los adultos de la familia.
- **Aceptar pide cuenta**: sin sesión, «Sí, soy yo» abre «Iniciar sesión» y sigue sola a la confirmación cuando la hoja se cerró y la cuenta quedó lista, en cualquier orden. La marca de «seguir» se suelta si se cierra «Iniciar sesión» sin entrar, si la sesión se cierra o cambia antes de quedar lista, y si ya no se puede aceptar (la invitación ya no sirve o la función se apagó). La hoja la pone la app (`FamilyInvitationSlot`, con `gatedSheet`).
- Cada respuesta con su texto (el de la API) y a dónde lleva: unido («Ya estás en la familia», con quiénes la forman, «Ver mis eventos» y «Ver mi familia»); `AlreadyInFamily` (lleva a «Mi familia»); `AlreadyRegistered` (lleva a «Mis eventos», donde se cancela uno de los dos lugares); `InvitationExpired` («Pide una nueva»). Una invitación que ya no sirve al abrirla (la API da `null`) lo dice sin ofrecer aceptar.
- Con la función apagada, la API contesta `feature_disabled` y la pantalla dice que no está disponible. Aquí no se usa la bandera recordada: quien abre el enlace puede estar recién instalando la app, sin configuración todavía.
- El token vive solo en la ruta (`AppRoute.familyInvitation`): no se guarda.
- **La respuesta que se pierde** (revisión del PR #9). Si la API une la cuenta y la respuesta no llega, la pantalla dice «no pudimos» y deja reintentar; el reintento recibe `InvitationExpired`, porque la API revisa «ya se usó» antes que «ya eres de esta familia». Por eso, si llega `InvitationExpired` después de un intento sin respuesta (sin conexión, o una respuesta que no se entendió; con un código, la API contestó y no unió nada) en la misma pantalla, se avisa a `FamilyChanges` y a `RegistrationChanges` y se pregunta por mi familia: si ya tiene a otros, «Ya eres parte de la familia» con «Ver mi familia»; si no, el texto de siempre.

**Salir de la familia**

- Al pie de «Mi familia», si hay alguien más, con confirmación: mi cuenta sigue igual y quedo en una familia propia; los hijos, los demás familiares y los registros (también los que hice) se quedan en la familia donde se dieron de alta, así que ya no los veo en «Mis eventos» ni los puedo pagar o cancelar desde mi cuenta. Mis boletos (los de los eventos a los que voy yo) los sigo viendo: la API muestra cada boleto a quien asiste (`tickets.service.ts`). `LastAdultInFamily` con su texto. Sola, no se ofrece: la API no cambiaría nada.

**El registro se conecta**

- «Agregar a otra persona», en «¿Quién va?», abre la hoja de Familia encima del registro (`RegistrationFlowSlot`, en la app). Al guardar, la lista del registro vuelve a cargar y la persona nueva queda elegida si cabe (`memberAdded`: sin lugar ya y sin pasar del máximo). También se ofrece cuando todos ya tienen lugar.
- La familia del registro lleva su número de carga: una carga vieja que llega tarde ya no pisa a la que trae a la persona nueva.
- Si esa recarga falla, el paso lo dice («La persona que agregaste ya está en tu familia, pero no pudimos actualizar esta lista») con «Reintentar»; lo ya elegido se queda, y al reintentar la persona nueva queda elegida si cabe.

**Los cambios avisan**

- Agregar, editar, quitar, invitar y cancelar avisan a `FamilyChanges`: «Mi familia» y la barra de registro de un evento (que mira quién de la familia ya tiene lugar) recargan, y descartan una respuesta pedida antes.
- **Unirme a una familia o salir** cambia además de quién son los registros y los boletos: avisa también a `RegistrationChanges`. Con eso Inicio, «Mis eventos», la barra y mis boletos recargan, y lo guardado sin señal se vuelve a pedir (`ticketsKey`).
- Abrir una notificación de familia («se unió», «salió»: cambió fuera de la app) avisa a los dos.

**Sesión y doble toque**

- Todo anota la generación; una respuesta que llega con otra sesión no se muestra, en cada espera (también la de los nombres de los eventos al quitar).
- Cada acción apaga su botón mientras va: guardar, quitar, invitar y cancelar (por persona), salir y aceptar.
- **Con `Idempotency-Key`** desde el 9a: las seis mutaciones que cambian a alguien o a la familia la mandan (opcional en la API), con `FamilyMutations` (sus dos reglas, en «Cómo quedó el paso 9b»).

**Operaciones**

- Nuevas: `FamilyMembers`, `AddFamilyMember`, `UpdateFamilyMember`, `RemoveFamilyMember`, `CreateFamilyInvitation`, `CancelFamilyInvitation`, `LeaveFamily`, `FamilyInvitation` y `AcceptFamilyInvitation`. Son 48, con sus respuestas de ejemplo (cada caso de cada unión) y el manifiesto al día.

**La compuerta de las pruebas**

- En la primera corrida del PR (corrida 47991795220, sobre `7270405`), en el simulador, falló una prueba que este paso no toca (`RegistrationFeatureTests/PayFromDetailTests/tappingPayTwiceOpensOneSheet()`): «La petición no llegó en 10 segundos». Si vuelve a aparecer, es esa. No se reprodujo en Linux (cientos de corridas, sola, con la suite completa y con la máquina cargada), y en el pago no se encontró una carrera: el segundo toque sale por `isPaying`, que se marca antes de la primera espera, y la hoja se pide sin esperas reales (están inyectadas).
- **La falla no se reprodujo, y el mecanismo exacto es una hipótesis, no algo demostrado.** Lo que sí dependía de un orden no garantizado es la prueba: `Gate.requested()` preguntaba en un ciclo ocupado con `Task.yield()`, en el actor de la compuerta, con cientos de pruebas en paralelo. Puede ser por prioridades (en Apple las tareas tienen prioridad y se escalan; en Linux no: si la prueba corría con más prioridad que la tarea que tenía que llegar a `wait()`, el ciclo podía no dejarla entrar) o solo por carga; no se pudo distinguir sin una Mac.
- Ahora `requested()` se suspende y `wait()` la despierta al llegar la petición, con el mismo tope de 10 segundos: no hay ciclo que gane el turno. Lo que comprueba cada prueba no cambia. La compuerta tiene sus propias pruebas (también con la tarea que llega con prioridad de fondo).

**Lo que hace la API (leído en el backend)**

- Toda cuenta nueva nace con su familia, sola. `family` es `null` solo si la cuenta no pertenece a ninguna; agregar sin familia es `not_found`.
- Solo los adultos administran (`permission_denied`). A quien tiene cuenta y a mí no se nos edita, quita ni invita (`validation_failed` en `personId`). Hacer hijo a un adulto cancela su invitación.
- `removeFamilyMember` se niega mientras la persona tenga lugar en un evento que no ha terminado (`HasActiveRegistrations`, con los ids).
- `createFamilyInvitation` pide la bandera, cancela la invitación anterior de esa persona y vence según un ajuste del panel (`family.invitation_valid_days`). `cancelFamilyInvitation` de una ya cancelada no hace nada; de una usada, `InvitationExpired`.
- `familyInvitation` es pública y devuelve `null` para todo lo que no se puede aceptar, sin decir por qué.
- Aceptar: mi cuenta toma el lugar de la persona invitada; mi familia de antes (sola) se disuelve y sus registros, entradas en lista de espera e invitaciones pasan a la nueva. Mi correo y mi idioma vienen conmigo; el celular y la fecha, solo si faltaban; mis preferencias de avisos ganan. Los dispositivos y los boletos compartidos siguen a la cuenta. Avisa por notificación a los demás adultos.
- Aceptar cambia el nombre de mi perfil por el que me puso la familia (`full_name` de la persona invitada se queda) y no me lo avisa; `updateMe` lo puede cambiar después.
- Salir: quedo en una familia nueva, sola; los hijos y los registros se quedan. Los boletos donde yo asisto los sigo viendo (se muestran a la familia del registro y a quien asiste). Avisa a los demás adultos.

**Lo que no está en el lienzo, o está distinto**

- La invitación del lienzo trae un QR y botones de WhatsApp y «Copiar enlace»: aquí es la hoja de compartir del sistema (WhatsApp y copiar están ahí). Un QR en pantalla dejaría el enlace a la vista más allá de compartirlo una vez.
- «¿Eres tú?» del lienzo muestra a los hijos de la familia y el parentesco («su esposa»): la vista previa de la API no los da (es pública), así que no se muestran.
- La salida dice, como el lienzo, que mis boletos se quedan conmigo, y además lo que el lienzo no dice: que el registro se queda en la familia y ya no lo veo en «Mis eventos» ni lo puedo pagar o cancelar desde mi cuenta. «Los hijos» del lienzo («por definir con la iglesia») es lo que hace la API: se quedan en la familia.
- Agregar tiene, además de parentesco, «¿Adulto o hijo?» (la API pide los dos) y los seis parentescos de la API, no tres.
- «Ya estás en la familia» no lista los eventos de la familia: lleva a «Mis eventos».
- Pantallas que no estaban en el lienzo: editar y quitar a alguien (con los lugares que lo impiden), cancelar y volver a invitar, «Esta invitación ya no sirve», «No disponible», y los avisos de cada respuesta.

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- Que el enlace `/familia/invitacion/<token>` abra la app (necesita el dominio asociado con esas rutas; ver el README) y que, sin sesión, después de «Iniciar sesión» (y de «Completar perfil», si se pidió) la confirmación se abra sola.
- Que la hoja de compartir aparezca al crear la invitación y que, al cerrarla, el enlace ya no se vea en ningún lado.
- Que «Agregar a otra persona» abra su hoja encima del registro y que, al guardar, la persona quede elegida.
- El selector de fecha: que no deje elegir días futuros en la hora de la iglesia.

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Familia»; la `Idempotency-Key` opcional, aceptar otra vez y el nombre del perfil ya los resolvió la API).

## Cómo quedó el paso 7a

El paso 7 (Servidores) va en tres partes: **7a** la base y la lista sin red, **7b** escanear y **7c** taquilla, totales y equipo. En el 7a Servidores dejó de ser una pantalla de bienvenida: es una app con su contenedor, sus rutas y sus pestañas, que sabe mis permisos de verdad (también sin red), baja la lista de asistentes de cada evento donde tengo Entrada y busca en ella con o sin señal. Lo que se decidió aquí y lo que se hizo distinto, y por qué. Al final, lo que cambió con la revisión del PR #10.

**Lo compartido**

- **Módulo nuevo `StaffFeature`**: la entrada, «Hoy», «Eventos», un evento, la lista y un registro, y lo guardado en el teléfono (la lista de cada evento y mis permisos). Amistad no lo enlaza: nada de Servidores entra en Amistad (`check_architecture.py` lo revisa).
- **La bienvenida se mudó** de `AccountFeature` a `StaffFeature` (`StaffWelcomeViewModel` y su pantalla se quitaron; ahora es `StaffEntryViewModel`). Los botones de «Iniciar sesión» (`SignInButtons`) se hicieron públicos para que la entrada de Servidores los use, dentro de su slot (`StaffSignInSlot`, ver «Inyección de dependencias»); «Mi cuenta» sigue siendo la de `AccountFeature` (pestaña «Yo»).
- **`CheckinMode` pasó de Registro a `AmistadCore`**: lo usan Registro (el pase) y Servidores (cómo es la entrada).
- **`ProtectedFiles`** (`AmistadCore`): cómo se escribe lo que abre sin señal (los boletos, la lista, mis permisos). Las opciones (`.atomic` y `completeFileProtectionUntilFirstUserAuthentication`) son datos y escribir, quitar y sacar del respaldo se inyectan: cada almacén tiene una prueba que revisa con qué se escribió y qué salió del respaldo (`FileLog`, en `AmistadTestSupport`). `FileTicketStore` se pasó a esto.
- **`FileQueue`** (`AmistadCore`): los tres almacenes en archivos (boletos, lista, perfil) leen y escriben en su propia cola, no dentro de un actor. La E/S es síncrona: dentro de un actor ocupa uno de los pocos hilos del grupo cooperativo de Swift (tantos como núcleos) mientras el disco contesta, y todo lo demás que corre con `async` espera. Su estado solo se toca dentro de su cola.
- **La app** (`Apps/Servidores`): `AppContainer` arma la sesión, los repositorios, los almacenes y los view models; `StaffRoute` (evento, lista, registro) y `StaffStack` son las pilas de «Hoy» y «Eventos»; `StaffLinks` convierte notificaciones y enlaces en rutas; `NetworkWatch` (el único archivo que importa `Network`) avisa cuando vuelve la red. La sesión de Cuenta llega a Servidores por un adaptador (`StaffAccountSession`: saber cuál es y salir) y mi correo por otro (`StaffAccountRepository`): `StaffFeature` no importa `AccountFeature`.
- **Enlaces y notificaciones.** `SiteLink` lee `/servidores` y `/servidores/eventos/<id>` (`PublicLinksService.staffEvent`). En Amistad (`LinkTarget`) se abren en el sitio; en Servidores, `StaffLinkTarget` (`AmistadCore`, con pruebas) los vuelve «Hoy» o el evento, que se abre en la pila de «Hoy» (no en una hoja). Las notificaciones de Servidores (`type: 'staff'`: me cambiaron los permisos, me aprobaron una solicitud) traen ese enlace. Si la app no está lista (sin sesión, cargando o con «Completar perfil» encima), el destino espera.
- **Operaciones nuevas**: `StaffMe` (con `ticketKeys`), `StaffAssignments`, `StaffRequestAccess`, `StaffRoster` y `StaffSearch`. Son 53, con sus respuestas de ejemplo y el manifiesto al día. Además, 17 **respuestas reales** del backend (la API levantada contra Postgres con datos de prueba inventados, pedida con el texto exacto del manifiesto) en `Responses/Real/`, con su prueba de decodificación y una que pasa la lista real por sincronizar, guardar, leer y buscar.

**La entrada: tres estados**

- **Sin sesión:** «Iniciar sesión».
- **Con sesión y sin permisos vigentes:** la explicación, «Pedir acceso» (`staffRequestAccess` sin evento), mis solicitudes con su estado (pendiente, aprobada, rechazada, cancelada) y cuándo las pedí, «Revisar de nuevo» y «Entrar con otra cuenta» (sale; con el correo de la cuenta con que entré). Con una solicitud de entrada pendiente no se ofrece pedir otra (la API regresaría la misma). La solicitud se suma a los permisos que se ven en ese momento: si mientras iba llegaron permisos nuevos, no se pisan.
- **Con permisos:** la app, con tres pestañas: «Hoy», «Eventos» y «Yo» («Mi cuenta»).
- Mis permisos (`staffMe`) se piden al abrir, al cambiar la sesión, al volver al frente, al volver la red y al jalar para refrescar («Hoy» y «Eventos»). Una sola petición a la vez por sesión: las que se piden mientras tanto se juntan a ella y, al terminar, se pide una vez más (como el refresco de los boletos); así la respuesta de una petición vieja nunca pisa la de una nueva. Si ya no tengo ninguno vigente, la app regresa a «sin permisos»; si eso sale de lo guardado (sin respuesta del servidor), se dice «Sin conexión: no pudimos revisar tus permisos» con «Reintentar».
- Mientras carga o si falló, se puede cerrar sesión ahí mismo.

**Mis permisos guardados: entrar sin red**

- Cada respuesta de `staffMe` se guarda en el teléfono (`OfflineProfile`, en `Application Support/Staff/profile.json`): la persona, los eventos con sus permisos y vencimientos, mis solicitudes y las llaves de los boletos (el escáner del 7b las necesita sin red). Con las mismas reglas que la lista: lleva dueño (la llave de la cuenta), protegido, fuera de los respaldos, escritura atómica, se borra al terminar la sesión y al arrancar sin sesión, y el de otra cuenta se descarta sin mostrarse.
- **Si el servidor no contesta** (sin red, una falla suya, mantenimiento, la sesión que no se pudo verificar), la app sigue con lo último que contestó en esta sesión (tal cual, con lo que dio por vigente: solo cambia de dónde viene) o, al arrancar, con lo guardado, y lo dice arriba («Sin conexión · permisos de hace 3 h»). No cuenta una respuesta que dice algo: la sesión terminó (`unauthenticated`), hay que actualizar u otro código de la API. Sin nada guardado, el error de siempre.
- **Lo guardado caduca a los 7 días** sin respuesta del servidor: ya no sirve para entrar sin red (se pide conexión: «Hace más de 7 días que no podemos revisar tus permisos») y se borran las listas de la cuenta y lo guardado. Un evento largo sin señal cabe en 7 días; un permiso que el servidor quitó no sigue entrando sin red para siempre.
- Sin respuesta del servidor, «Hoy» muestra los eventos de hoy según esos permisos (sin horarios, y lo dice), para llegar a la lista desde la puerta.

**Lo que vence sin red: una sola regla**

- **El servidor contestó** `staffMe`: un evento que ya no trae Entrada vigente pierde su lista guardada (`OfflineRosters.keep(only:)`). Lo que el servidor da está vigente (la API no da los vencidos); si el teléfono ya lo ve vencido al llegar (va adelantado), cuenta hasta la siguiente respuesta del servidor (`StaffProfile.confirmed(at:)`), también si después no contesta: una recarga fallida no lo tira. Al arrancar sin red, lo guardado entra igual: como lo contestó el servidor a esa hora (`confirmed(at: savedAt)`). Lo demás vence con el reloj del teléfono, aunque la app siga abierta.
- **El servidor no contestó:** no se borra nada por eso. Pero un permiso vencido según lo guardado y el reloj del teléfono **deja de mostrarse en el momento**: ni la lista ni la búsqueda (la pantalla del evento y la de la lista leen mis permisos en cada uso). Su lista se borra cuando el servidor lo confirme, o cuando lleve 24 h vencido según el teléfono (`forget(_:)`), salvo que en ese evento me quede otra Entrada vigente.
- **La hora que cuenta** es la del teléfono, pero nunca antes de la más tarde que ya se vio con estos permisos: la de la respuesta o lo guardado (`savedAt`) o una posterior, que se anota en lo guardado (`seenAt`) en cada carga sin respuesta y al irse la app al fondo. Cada permiso se compara contra esa hora (`StaffGrant.notBefore`), y la edad de lo guardado también: un reloj movido hacia atrás no revive un permiso vencido ni rejuvenece lo guardado. (Con solo `max(ahora, savedAt)`, atrasar el reloj a entre `savedAt` y un vencimiento posterior lo habría revivido.)
- Así, un reloj adelantado unos minutos no borra en la puerta la lista de un permiso vigente (cuando el servidor contesta, vuelve a verse sin bajarla otra vez), y una lista no se queda para siempre en un teléfono sin red.
- **Límite conocido:** un reloj adelantado más de 24 h y sin red borra la lista de un permiso vigente (la regla de 24 h no sabe que el reloj miente). Se acepta. Desde el 9a `staffMe` da la hora del servidor y la app avisa del reloj mal puesto, pero esta regla sigue con la del teléfono.

**«Hoy» y «Eventos»**

- **«Hoy»** pide `staffAssignments` con la fecha de la iglesia (no la del teléfono): los eventos de hoy donde tengo un permiso que alcanza hoy, con mis funciones («Funciones: 6:00 p.m. y 8:00 p.m.») o el horario del día, y qué puedo hacer («Entrada · Taquilla»). Un evento cancelado lo dice. Ofrece activar las notificaciones mientras no se ha preguntado. Vuelve a cargar al aparecer, al volver al frente, al jalar, cuando cambia la fecha de la iglesia con la app abierta (`keepCurrent`) y cuando mis permisos vuelven a venir del servidor (volvió la red): lo de ayer no se muestra como de hoy, ni «Sin conexión» con la red de vuelta.
- **«Eventos»** son todos los eventos donde tengo permisos (`staffMe.events`): los que no han terminado primero, por fecha; los que terminaron, al final. Sirve para abrir uno de otro día y bajar su lista antes de llegar. Jalar para refrescar vuelve a pedir mis permisos.

**Un evento, según mis permisos**

- Mis permisos y qué alcanza cada uno: «Todo el evento», «El sábado 12 de diciembre» o «Función del sábado 12 de diciembre, 6:00 p.m. · Auditorio A»; si vence, «Vence el…». Los nombres de días y funciones salen de `staffAssignments` en cada día del evento (hasta 14): `staffMe` solo da sus ids. Sin ellos se dice «Un día del evento» o «Una función del evento». De ahí sale también cómo es la entrada («Una entrada por función · Se permite reingreso · Se entrega: pulsera») y si el evento se canceló.
- **Con Entrada:** la lista guardada (cuántos registros y personas, de cuándo es) con «Ver la lista y buscar» y «Actualizar ahora». **Sin Entrada:** se explica y se ofrece «Pedir permiso de Entrada» (`staffRequestAccess` con el evento), o se dice que ya está pedido; en un evento que ya terminó no se ofrece («Este evento ya terminó.»). Si la API no acepta la solicitud, se dice su motivo (`validation_failed` en `input.eventId`: «Ese evento ya terminó.», que la app recibe como `StaffRejected`).
- La pantalla vuelve a cargar días, funciones y lista cada vez que cambian mis permisos en el evento (`.task(id: permissionKey)`): la notificación «te dieron Entrada» puede abrirla antes de que lleguen.
- **Solo lo que ya funciona en el 7a**: la lista y buscar. Escanear llegó en el 7b y taquilla, totales y equipo en el 7c; en el 7a no tenían botón.

**La lista sin red: la decisión del almacén**

La lista de asistentes de cada evento se guarda en **un archivo por evento** (`FileRosterStore`, en `StaffFeature/Data`), detrás de un protocolo de dominio (`RosterStore`: leer, guardar, quitar, listar, reintentar borrados). Las reglas viven en `OfflineRosters` (dominio, probado en Linux); el almacén solo guarda. No se usa SwiftData ni GRDB:

- **SwiftData** no existe en Linux: las reglas y sus pruebas (dueño, borrado, corte de escritura) solo correrían en una Mac.
- **GRDB** sería la primera dependencia externa del paquete en el teléfono (en Linux solo está `swift-crypto`, en lugar de CryptoKit), con soporte de Linux de la comunidad, para algo que no necesita consultas: la lista se lee entera, se busca en memoria y se escribe entera.
- **El tamaño no lo pide.** Con 5 000 registros (tres personas y tres pases cada uno; la prueba `fiveThousandRegistrations`), medido en Linux: el archivo pesa 3.8 MB; guardarlo, 0.14–0.23 s; abrirlo, 0.14–0.2 s; aplicar un cambio, 0.02 s; ordenar y normalizar los nombres una vez, 0.14–0.23 s; cada búsqueda, menos de 0.03 s. Nada es cuadrático: aplicar cambios va por diccionario y buscar recorre la lista una vez, con los nombres ya normalizados. Ordenar y normalizar se hace fuera del hilo principal y solo cuando cambian los registros; leer otra vez una lista ya leída en la sesión no abre el archivo (una copia en memoria, que se borra con la lista).
- **Lo que pide la privacidad sale igual que con los boletos** (`ProtectedFiles`): cada archivo lleva dueño (la llave de la cuenta) y versión; se escribe de una vez (`.atomic`: una escritura que se corta deja la anterior), con `completeFileProtectionUntilFirstUserAuthentication` y fuera de los respaldos, en `Application Support/Rosters`. Las fechas van en milisegundos enteros y el dominio las guarda así desde que llegan: lo que se lee es idéntico a lo guardado. Uno de otra versión, sin dueño, de otro evento o que no se entiende no se entrega y se quita. Un borrado que falla escribe encima un archivo sin dueño, que nadie lee; si tampoco se puede, la lista queda **marcada para borrar** (`pending-removals.json`): no se vuelve a entregar, tampoco a la misma cuenta ni después de reiniciar, y se reintenta en cada operación y al arrancar. El nombre del archivo solo admite ids seguros.

**Las reglas de la lista** (`OfflineRosters`)

- **Dueño.** La lista solo se entrega a la cuenta que la bajó; la de otra no se entrega y se borra. Al terminar la sesión (salir, vencer, otra cuenta) y al arrancar sin sesión se borran todas (salvo antes del primer desbloqueo, cuando no se pueden leer). Lo pedido con otra sesión no se guarda ni se muestra, tampoco un error.
- **Permisos.** Solo se entrega con la misma huella de Entrada con que se bajó (`saved(eventId:scope:)`); la de otra huella se queda sin mostrarse hasta que la siguiente sincronización la reemplace (se baja completa). Cuándo se borra por permisos: ver «Lo que vence sin red». Si la API contesta `permission_denied`, se borra la de ese evento. Una sincronización en camino cuando se borra su evento se detiene y no guarda nada.
- **Bajar.** La primera vez, completa, por páginas de 100. Mientras baja no se guarda ni se muestra (se dice «Descargando la lista… 240 registros.»; la cuenta no es observable página por página: se pone al día con el reloj de la tarjeta, cada 30 s, y al terminar). Si se corta, lo que llegó se queda en memoria y la siguiente vez sigue desde esa página, solo con la misma cuenta, la misma sesión y los mismos permisos; si no, se empieza de nuevo. Una página que dice «hay más» sin cursor es una bajada fallida. Nunca queda una lista a medias presentada como completa.
- **Actualizar.** Después, solo lo que cambió: `since` es el `serverTime` de la primera página de la bajada anterior (la API ya le resta un minuto). Lo que llega reemplaza; lo cancelado o vencido se quita (y lo de lista de espera, que la API no manda); aplicar lo mismo dos veces da lo mismo. Si se corta, no se aplica nada y la siguiente vez se pide desde el mismo `since`.
- **Un borrado que llega mientras se escribe** la lista (un `forget`, o el segundo evento de un `keep`) gana: el archivo se quita (va después en la fila) y la lista tampoco se queda en memoria.
- **Si no se puede guardar** (sin espacio), se dice («No pudimos guardar la lista en el teléfono») y se sigue con la que había: la pantalla nunca dice que hay lista sobre un archivo que no existe.
- **Una a la vez por evento.** Si se pide otra mientras una va en camino, al terminar esa se pide una vez más con lo último que se pidió, y quien pidió espera a esa última: no se pierde. Eventos distintos no se esperan. La sincronización va en su propia tarea: cancelar la pantalla no deja nada a medias. La pantalla del evento y la de la lista leen la huella y las llaves de mis permisos de ahora, así que no se provocan bajadas completas una a la otra.
- **Avisa.** Cada vez que se guarda o se borra la lista de un evento cambia `version(of:)` (`RosterChanges`, observado por `RosterLog`): la pantalla de la lista y la del evento vuelven a leerla aunque la sincronización la haya pedido otra.
- **Cuándo:** al abrir el evento, al volver al frente, al jalar para refrescar y cada 2 minutos a la vista, en el evento y en la lista.
- **Sin red** se usa lo guardado y se dice de cuándo es («Lista de hace 12 min», que avanza sola), en el evento y en la lista. Más de una hora es una lista vieja: se avisa («puede faltar quien se registró o pagó después»), con o sin red. Un error de la API lo dice y sigue con lo guardado.
- **Privacidad:** la lista trae nombres y los últimos 4 dígitos del celular de otras personas. No se escribe en registros ni en textos de error, y lo guardado no sobrevive a la sesión que lo bajó.

**Buscar**

- **Local e inmediato**, con y sin red: el nombre sin acentos ni mayúsculas (cada palabra, en un mismo nombre: el de contacto o el de una persona, también las que ya no van) o los últimos 4 dígitos del celular (se puede escribir el número completo, con espacios, guiones o paréntesis). Las mismas reglas que `staffSearch`: «Escribe al menos 2 letras.», «Escribe al menos 4 dígitos del celular.». Sin nada escrito, toda la lista por nombre. Cada búsqueda se recuerda mientras no cambien lo escrito ni la lista.
- Con red, con Entrada y sin resultados en la lista, se ofrece **«Buscar en el servidor»** (`staffSearch`; trae también cancelados y vencidos, que se marcan). Una respuesta para algo que ya se cambió, o de otra sesión, no se muestra. Sin red se dice que solo se busca en la lista guardada; si la API no acepta lo escrito, se dice su motivo.
- Cada resultado abre **el registro, solo para ver**: a nombre de quién, su estado, el pago («Falta pagar $250», «Reembolsado · puede entrar»), su función, cada persona (también las que ya no van) con su pase, sus entradas ya marcadas y lo que se le entregó, y el boleto del registro.

**Sesión y doble toque**

- Todo anota la generación: la entrada, «Hoy», el evento (sus días, su lista y su solicitud), la lista (su refresco y la búsqueda en el servidor) y lo guardado. Lo de otra sesión no se muestra (tampoco lo que ya se había cargado) y una carga vieja no detiene a la de la sesión nueva. Cancelada no es error.
- Pedir acceso, pedir Entrada, buscar en el servidor y refrescar no se piden dos veces mientras van.

**Lo que hace la API (leído en `modules/staff` del backend)**

- `staffRoster` exige Entrada en alguna parte del evento (`permission_denied` si no), da hasta 100 por página y solo lo que alcanzan mis permisos (con y sin `since`). Sin `since`, los confirmados y los apartados; con `since`, todo lo que cambió menos la lista de espera (así llegan los cancelados y vencidos). `serverTime` es la hora del servidor menos un minuto, en cada página.
- `staffSearch` busca por celular si lo escrito son dígitos (al menos 4) y si no por palabras (al menos 2 letras); hasta 30; incluye cancelados y vencidos.
- `staffRequestAccess`: una pendiente por persona, evento y permiso (regresa la que había); «No encontramos ese evento.», «Ese evento ya terminó.» (`validation_failed`, en `input.eventId`).
- `staffMe`: solo los permisos vigentes; las solicitudes decididas se muestran 30 días, hasta 50. `staffAssignments(date)`: por omisión la fecha de la iglesia; sin borradores; solo los días y funciones de mi alcance.
- Avisa por notificación (`type: 'staff'`, enlace `/servidores/eventos/<id>`) cuando cambian mis permisos y cuando me aprueban una solicitud; no cuando la rechazan.

**Lo que no está en el lienzo, o está distinto**

- «Eventos» del lienzo es «¿Qué vas a escanear?» (elegir función, con «Descargar lista» por función): eso es del 7b. Aquí «Eventos» son mis eventos, cada uno con su pantalla, y la lista se baja por evento con todo lo que alcanzan mis permisos.
- «Yo y mis permisos» del lienzo (mis permisos por tipo, quién me dio acceso, la lista descargada y «Vibrar y sonar al escanear») queda para el 7b y el 7c: «Yo» es «Mi cuenta», y mis permisos se ven en cada evento y en «Eventos». «Abrir la app Amistad» no se agregó.
- «Hoy» del lienzo trae «Ya entraron X de Y» y «Escanear»: son del 7b (los totales, del 7c).
- Pantallas que no estaban en el lienzo: un evento con mis permisos y su alcance, la tarjeta de la lista (de cuándo es, vieja, sin red, descargando, sin guardar), mis solicitudes en «sin permisos», «Pedir permiso de Entrada» en un evento, la lista completa con buscar y «Buscar en el servidor», el registro para ver, y el aviso «Sin conexión · permisos de hace…».

**Revisión del PR #10**

- **El inicio de sesión de Servidores** perdía su view model en cada redibujo (B1): ahora vive en `StaffSignInSlot`, y la regla de `@State` quedó escrita en «Inyección de dependencias».
- **Arranque en frío sin red** (B2): mis permisos se guardan y se entra con ellos (ver arriba).
- **Vencimiento y borrado sin red** (C1): la regla de arriba.
- **La lista** (C2): huella y llaves de mis permisos de ahora; no se entrega una lista de otra huella; se pone al día cuando otra pantalla sincroniza; edad, aviso de vieja, al volver al frente y cada 2 minutos.
- **El evento** vuelve a cargar con permisos nuevos (C3); **«Hoy»**, al volver al frente y con el cambio de fecha (C4); **pedir Entrada** dice el motivo de la API y no se ofrece en un evento terminado (C5).
- **`OfflineRosters`** (C6): un permiso perdido con la última página en camino no deja la lista guardada; no poder guardar se dice; una lista cuyo borrado falló no se entrega nunca; «hay más» sin cursor es una bajada fallida; pedir acceso se suma a los permisos de ahora.
- **El índice de búsqueda** (C7): fuera del hilo principal y solo con registros nuevos; las fechas vuelven idénticas del archivo.
- **Pruebas** (C8): una para cada mutación que sobrevivía, y las opciones de escritura de los tres almacenes como datos.
- **Reglas** (C9): `check_architecture.py` revisa qué funcionalidades importa cada app.

**Segunda revisión del PR #10**

- **N1.** Una recarga sin respuesta ya no tira lo que el servidor acababa de confirmar (con el reloj adelantado, la app salía a «sin permisos» y escondía la lista): se conserva y solo cambia de dónde viene. Al arrancar en frío, lo guardado entra como lo contestó el servidor a esa hora.
- **N2.** Una sola carga de mis permisos por sesión: las demás se juntan y se pide una vez más al terminar. La falla de una petición vieja ya no pisa la respuesta de una nueva, y cinco cargas seguidas son dos peticiones, no cinco.
- **N3.** Un borrado durante la escritura de la lista no la deja en memoria.
- **N4.** «Hoy» vuelve a cargar cuando mis permisos vuelven a venir del servidor.
- **N5.** Sin permisos según lo guardado: «Sin conexión: no pudimos revisar tus permisos» con «Reintentar».
- **N6.** La hora que cuenta (nunca antes de la más tarde vista), la caducidad de 7 días y el límite conocido del reloj adelantado más de 24 h.
- **N7.** Pruebas para la regla de 24 h con otra Entrada vigente, la cola de archivos en orden (`FileQueue`), la lista en memoria con otra huella y el escenario de N1.

**La falla del simulador (corrida de `570752a`)**

- En «Paquete en el simulador» vencieron tres esperas de la compuerta (`differentEventsDoNotWaitForEachOther`, `aListThatArrivesWithAnotherSessionIsNotShown`, `theFirstDownloadSaysHowFarItGoes`): la primera petición de una sincronización no llegó en 10 s. En Linux pasan siempre.
- **No es un defecto de orden.** Antes de la primera página, `OfflineRosters.sync` solo espera su propia tarea por evento, `checkSession()` (que solo espera si la sesión terminó o hay un borrado pendiente, y en esas pruebas no) y una lectura del almacén en la fila `InOrder`, que es común a los eventos pero no espera ninguna página: el segundo evento puede esperar la lectura del primero, nunca su red. En `StaffEventViewModel.open()` igual: leer lo guardado y sincronizar. Nada depende de que otra tarea avance primero.
- **No se reprodujo en Linux**: StaffFeature 10 veces en un núcleo, 15 compartiendo un núcleo con tres ciclos ocupados, 20 con el grupo cooperativo de un solo hilo (`LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`) y el paquete entero 5 veces en un núcleo: ninguna falla. No hay candados largos, `Thread.sleep` ni semáforos.
- **Lo que sí puede quitarles los hilos:** las tres pruebas usan el almacén en memoria; solo se retrasan si otras pruebas ocupan el grupo cooperativo. Y los almacenes en archivos (boletos, lista y, nuevo en esta ronda, perfil, con más pruebas que escriben) hacían E/S síncrona dentro de actores, en esos mismos hilos. Con un disco lento simulado (600 ms por lectura o escritura) y un solo hilo, StaffFeature tardó 12.6–13.1 s; con la E/S en su propia cola (`FileQueue`), 5.5–5.7 s, que es lo que tarda la prueba más larga sola. La prueba de 5 000 registros también hace su trabajo pesado en una cola propia. Que esto fuera exactamente lo que pasó en el simulador no está demostrado: es la causa que encaja con lo que se ve, y se quitó.
- **La próxima falla se explica sola:** una espera de la compuerta que vence dice cuántas peticiones llegaron, cuántas seguían sin contestar y cuántas se contestaron; si la petición llega después, se anota cuánto tardó («llegó tarde: 12.3 s después»), así se distingue lo que tardó de lo que se perdió. Y si «Paquete en el simulador» falla, la compilación automática escribe cada prueba que falló con sus mensajes y las 30 más lentas con su duración (`scripts/ci/test_durations.py`).
- **Sigue abierta.** La segunda revisión tampoco encontró un defecto de orden ni la reprodujo, y la E/S no la convence como causa principal: las tres pruebas usan el almacén en memoria, la misma espera ya había vencido en el paso 6 antes de que existieran estos almacenes, y ese trabajo tardó 13:43 contra unos 10–11 minutos de sus vecinos (un runner lento, mil pruebas en paralelo). `FileQueue` se queda porque quita un riesgo real. El tope de `Gate.requested()` subió de 10 s a 30 s: es el de una falla, no una espera (una prueba que pasa no tarda más), y el de una petición sin contestar, de 30 s a 60 s, para quedar por encima.
- **Cómo leer la próxima:** «llegó tarde: N s después» es lentitud del runner (la petición sí salió); «no llegó» sin un «llegó tarde» después es un defecto, y no se reintenta: se busca qué `await` no avanzó, con lo que dice el mensaje (cuántas llegaron y cuántas seguían sin contestar).

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- Que un enlace `/servidores/eventos/<id>` abra Servidores: necesita el dominio asociado en el target Servidores y esas rutas, con el bundle de Servidores, en el `apple-app-site-association` del sitio (ver el README).
- Que la notificación de permisos abra el evento en «Hoy», también con la app cerrada y sin sesión todavía.
- Que la lista y mis permisos guardados no se lean antes del primer desbloqueo ni aparezcan en un respaldo.
- Que «Lista de hace…» avance sola con la pantalla abierta y que la lista se actualice al volver al frente.
- Que, en modo avión, la app abra con «Sin conexión · permisos de hace…» y llegue a la lista desde «Hoy», y que al volver la red (`NetworkWatch`) vuelva a pedir mis permisos.
- Que «Iniciar sesión con Apple» termine bien en Servidores (el arreglo B1).
- El permiso de cámara es del 7b (ver «Cómo quedó el paso 7b»).

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Servidores: permisos y lista»).

## Cómo quedó el paso 7b

En el 7b Servidores escanea: quien tiene Entrada abre el escáner de un evento, elige dónde sirve y cada boleto se decide en el teléfono, con o sin señal, en un momento. La entrada se escribe en el teléfono antes de decir «pasa» y se sube cuando hay red; el servidor tiene la última palabra y lo que diga distinto queda a la vista en el historial del turno. Lo que se decidió aquí, lo que es distinto de lo que decide el servidor y lo que falta.

**Lo compartido**

- **La criptografía en un archivo** (`AmistadAPI/Cryptography.swift`): `Hashing` (que estaba en `GraphQLOperation.swift`) y `Signatures.isValidEd25519`, con CryptoKit en Apple y swift-crypto en Linux. Es el único archivo que los importa (`check_architecture.py`, con casos en su autoprueba). El dominio de Servidores no lo conoce: pide `TicketCrypto` (SHA-256 y Ed25519) y la capa de datos se lo da (`SystemTicketCrypto`).
- **`GraphQLClient.perform(…, timeout:)`**: un lote de entradas puede esperar a los de otros teléfonos (la API los atiende uno a la vez por evento, con un candado), así que se espera hasta 120 s.
- **«Mi cuenta» avisa antes de salir** (`AccountViewModel(signOutWarning:)`): la app le dice qué agregar al «¿Cerrar sesión?»; en Servidores, cuántas entradas no ha registrado la API (pendientes o retenidas) y si hay un archivo que no se pudo leer. Cuenta no sabe de qué se trata.
- **Operación nueva**: `StaffSubmitCheckins` (54 en el manifiesto), con sus respuestas de ejemplo.
- **Cámara y sonido, en un archivo cada uno**: `QRCamera.swift` (AVFoundation) y `DoorSound.swift` (AudioToolbox), vigilados por el script de reglas. El texto del permiso de cámara está en `project.yml` (`NSCameraUsageDescription` del target Servidores).

**Revisar un código sin red** (`TicketCode.swift`)

- **La forma**: `AMS1.<keyId>.<random>.<signature>`, con la misma expresión que la API (`keyId` de 1 a 8 de `[a-z0-9]`, 22 y 86 caracteres de base64url). Lo que no la tiene es «No es un boleto de Amistad». Los espacios alrededor de lo leído se quitan, como la API (`trim`).
- **La firma**: Ed25519 del texto `AMS1.<keyId>.<random>` con la llave de ese `keyId`, de las de mis permisos guardados (`staffMe.ticketKeys`, que sirven sin red hasta 7 días). Solo cuentan las llaves Ed25519 de 32 bytes. Sin la llave de ese `keyId` es **«No se puede comprobar»**, que no es lo mismo que **«Código falso»** (la firma no coincide). Con red, una llave desconocida vuelve a pedir mis permisos (puede ser una llave nueva) y se revisa otra vez. Si **el servidor contestó** (`StaffEntryViewModel.askServer()` dice si llegó su respuesta) y la llave sigue sin conocerse, la API no la da: es «Código falso» (también un `AMS1.dev…` cuando el servidor ya no manda la llave `dev`). Si no contestó (sin red, falló, se acabó el tiempo), no se sabe: sigue siendo «No se puede comprobar», con «Buscar a mano». Un boleto legítimo firmado con una llave nueva nunca sale «Código falso» por una red mala.
- **La huella**: `codeHash` es el SHA-256 del texto del código (UTF-8) en base64url, y con ella se busca el boleto en la lista guardada. Probado contra el código real de la API local y su `codeHash` en `staffRoster`, y contra vectores hechos con `node:crypto` como la API (la llave `dev`, una rotada, un carácter cambiado en cada parte, formas inválidas).
- **Si la huella no está en la lista**: «No está en la lista». Con red, antes de decirlo se actualiza la lista (lo que cambió) y se revisa otra vez, con un tope de 8 s y «Dejar de esperar»: con una red mala la fila no se detiene. El texto no afirma de más: la lista no trae los registros cancelados ni lo que no me toca, así que dice «No está en la lista de este evento: puede ser de otro evento, de una función que no te toca o un registro cancelado.» (sin señal, o si el servidor no contestó a tiempo, dice eso y que no se pudo revisar). No se manda el código a la API para que ella decida: si su respuesta se perdiera, la entrada podría quedar registrada en el servidor mientras la puerta decía que no.

**Las reglas de la puerta** (`Door`)

Una copia de `staff-checkins.service.ts`, en su mismo orden, con lo que sabe el teléfono: la lista guardada, las reglas del evento, mis permisos y lo que marcó este teléfono. Primero el lugar y mi alcance; luego el registro y el boleto; al final cada persona.

- **El lugar** (`target` de la API): la función del boleto y la del turno deben coincidir («El boleto es de otra función.», en cualquier modo); con una entrada por función hace falta una («Elige la función donde escaneas.») y no puede estar cancelada; con una por día, el día sale de la fecha de la iglesia de la hora del escaneo («Hoy no es día del evento.», «El boleto es de otro día.»). **Un boleto cuya función no está entre las que conozco nunca pasa**, en ningún modo: las reglas traen las funciones de ayer a hoy + 12 dentro de mi alcance, así que una que no conozco no es de hoy (ni me toca), y no se sabe su día ni si se canceló. El resultado es «El boleto es de otro día o función.», no «Pasa».
- **Mi alcance** (`canStaff`): un permiso de todo el evento, el de esa función o el de ese día (una función lleva su día). Si no, «Tu permiso es para otra función o día.».
- **El registro y el boleto**: cancelado, vencido, boleto anulado, falta pagar (con cuánto, de la lista) y lista de espera, en ese orden. Un boleto por registro trae a todas las personas activas («Nadie en este registro tiene lugar.» si no hay); un pase, a su dueño («Esa persona ya no tiene lugar.» si se quitó).
- **Cada persona**: si ya entró donde cuenta (la misma función, el mismo día o el evento, según el modo), es «Ya entró» con quién y cuándo, o «Ya entró, puede pasar» si el evento permite reingreso (no se registra otra). Si la entrada guardada tiene una hora posterior a la de ahora (el reloj de otro teléfono iba adelantado), gana la de ahora, como en la API. Lo que marcó este teléfono cuenta igual que la lista, también lo pendiente: «(en este teléfono)».
- **Primera llegada**: lo que la API anota sola (gafete, pulsera, kit) menos lo que ya se le entregó: «Primera llegada: entrega gafete y pulsera.».
- **A mano** (`attendeeIds`, sin código): las mismas reglas, sin revisar el boleto escaneado; la persona necesita algún boleto vigente del registro («Sin boleto»). Van a la puerta todas las personas del registro, como las mandaría la API: uno cancelado dice «Registro cancelado.», no «Nadie tiene lugar». Y las entradas que trae el registro elegido cuentan aunque la lista guardada todavía no las tenga (la búsqueda en el servidor lo trae más nuevo: otro teléfono ya lo marcó).

**Lo que es distinto de lo que decide el servidor** (y por qué no se puede evitar)

- **base64 no canónico.** El último carácter de la firma lleva 4 bits de relleno: Node lee igual «…BQ» y «…BR», así que la API valida esa firma, y después no encuentra ese texto en la base y contesta `unknown`. El teléfono solo acepta la forma que escribe la API y dice «Código falso» de una vez. El resultado es el mismo: no pasa.
- **Sin la llave**: el teléfono dice «No se puede comprobar»; la API, `unknown`.
- **Un código que no está en la lista**: el teléfono no distingue otro evento (`wrong_session`, «El boleto es de otro evento.»), un registro fuera de mi alcance (`wrong_session`), uno que no existe (`unknown`) ni **uno cancelado** (`void`, «Registro cancelado.»): la lista solo trae lo vigente de mi alcance (un cancelado se quita al actualizarla). Con la lista vieja y sin señal, un registro cancelado después de bajarla todavía pasa; al subir, la API contesta `void` y el historial lo dice. Guardar los cancelados como marcas en la lista lo arreglaría (queda como mejora).
- **El modo de cada entrada**: la API busca la que ya existe con el modo del evento (`c.mode`). Desde el 9a la lista trae el modo de cada entrada (`mode`) y la puerta cuenta igual; sin él (lo guardado antes, lo marcado aquí) se deduce de lo que trae (función, día o ninguno), que es como la API guarda cada modo.
- **Días y funciones que el teléfono no conoce**: las reglas salen de `staffAssignments`, que solo da lo de mi alcance, y se piden de ayer a hoy + 12. En un día del evento que no me toca, el teléfono dice «Hoy no es día del evento.» y la API «Tu permiso es para otra función o día.». Con un boleto de una función que el teléfono no conoce (de antes de ayer, de más de 12 días adelante o fuera de mi alcance), el teléfono dice «El boleto es de otro día o función.» y la API, según el caso, «El boleto es de otro día.», «El boleto es de otra función.» o «Tu permiso es para otra función o día.». El texto es distinto, el resultado no: no pasa en el teléfono ni en la API. Con la función de ayer, que sí conoce, dice lo mismo que la API («El boleto es de otro día.»).
- **Las entradas de otros teléfonos** solo se saben con la lista al día: sin señal, el teléfono puede dejar pasar a alguien que ya entró por otra puerta. Al subir, la API contesta `duplicate` («ya había entrado a las 5:42 p.m., con Laura») y queda en el historial como corregida.
- **El pago**: la API calcula lo que falta al subir (con reembolsos); el teléfono usa lo que dice la lista guardada.
- **La hora y el día**: la API cree la hora del teléfono dentro de un rango (5 min en el futuro, 24 h antes del primer día) y fuera de él usa la suya (`scannedAtAdjusted`). El teléfono decide el día local con la hora del escaneo, pero **no manda `dayId`**: la API lo saca de la hora, y si la corrige, de la suya. Con el `dayId` del teléfono, uno con el reloj un día adelantado registraba la entrada de hoy como la de mañana (la API se lo cree al corregir la hora; comprobado contra el servidor). Si el servidor corrige la hora, el historial lo dice como aviso de reloj mal puesto y **la app no anota el día (ni la hora) de aquí**: no lo escribe en la lista guardada, pide la lista al día (`OfflineRosters.update(eventId:)`) y toma lo que diga el servidor. Mientras no llega, esa entrada no cuenta en la puerta como «en este teléfono».
- **Un modo de entrada que esta versión no conoce**: el escáner no lo trata como una sola entrada; dice que hay que actualizar la app y no escanea.
- **Quiénes entran**: el teléfono siempre manda las personas que eligió (`attendeeIds`), también con un boleto por registro, así la API registra exactamente a las que dejó pasar la puerta.

**El resultado, a pantalla completa**

- Verde «Pasa» (con quiénes y, si toca, qué entregar), amarillo para fijarse («Ya entró», «Falta pagar» con cuánto, «No se puede comprobar») y rojo «No pasa» con el motivo («Código falso», «No está en la lista», «No es un boleto de Amistad»). Letras grandes, para leerse a un brazo de distancia.
- **Con un pase, o un registro de una sola persona, se marca de inmediato**. Con un boleto de varias, se eligen quiénes entran (por omisión, todas las que pueden) y «Registrar entrada de N». «Pasa» se quita solo a los 2.5 s; lo demás, con «Escanear otro». El mismo código no vuelve a contar hasta 10 s después de que se quitó su resultado: quien acaba de pasar y sigue con el teléfono enfrente no se lleva un «Ya entró» con sonido de error.
- Vibración (`sensoryFeedback`: éxito o error) y sonido del sistema distintos para pasa y no pasa (`DoorSound`).
- «Falta pagar» dice que pase a Taquilla; con Taquilla y red, el 7c agrega «Cobrar $250» ahí mismo (ver «Cómo quedó el paso 7c»).

**La cola: primero en el teléfono** (`ScanQueue`, `FileScanStore`)

- **Cada entrada se escribe antes de decir «pasa»**, con su `clientId` (un UUID del teléfono, en minúsculas), la hora del teléfono tal cual (no la «hora que cuenta» de los permisos), el punto, la función y si fue sin señal (`offline`: desde el 9a, si se decidió al escanear sin que el servidor pudiera contestar, aunque se confirme o se suba después con red). Un grupo de más de 50 personas va en varias entradas, escritas de una vez (9a). Si no se pudo escribir (sin espacio), dice «No se guardó» y no se marca. **El código del boleto es una credencial**: se guarda solo mientras hace falta para subirla; en cuanto la API contesta, lo guardado conserva lo del historial, sin el código (una retenida sí lo guarda, para volver a mandarla).
- **Un archivo por cuenta y evento** (`Application Support/Scans/scans-<evento>-<cuenta>.json`, la cuenta en hexadecimal), con las reglas del evento, el turno, las entradas y el lote en camino. Como los otros tres almacenes: `ProtectedFiles` (de una vez, protegido hasta el primer desbloqueo, fuera de los respaldos; la prueba afirma las opciones), `FileQueue` y fechas en milisegundos enteros. A diferencia de ellos, **un archivo que no se entiende no se borra** (cortado, de otra versión o con otro dueño adentro): se aparta (`…json.<hora>.unreadable`, sin pisar otro apartado), se empieza otro, y **cuenta como pendiente**: «Hay entradas de una versión anterior que no se pudieron leer» en el escáner, el historial, «Mi cuenta» y arriba en la app; nunca dice «Todo subido». Al arrancar se vuelve a intentar leer (una versión nueva puede entenderlo). Si ya se entiende, **sus entradas se juntan con las del archivo que ocupa su lugar** (lo normal: después de apartarlo se siguió escaneando), sin repetir ninguna (por su `clientId`; de las dos copias se queda la del archivo nuevo), y deja de estar apartado. Se junta al leer ese archivo (`FileScanStore.load`, también al arrancar): la cola lee cada archivo una vez por sesión y desde ahí lo tiene en memoria, así que nunca tiene una copia sin lo apartado que después pise lo juntado. Si sigue sin entenderse, se queda y sigue avisando; se puede descartar a mano en el historial («Descartar lo que no se pudo leer»), con la misma confirmación que lo retenido (cuántas parece traer y que ya no se suben). Solo descarta lo de la cuenta con sesión.
- **No sigue las reglas de borrado de la lista.** Perder el permiso (`rosters.keep(only:)`), la regla de 24 h (`forget`) y los 7 días sin servidor (`savedProfile.remove()`) borran listas y permisos guardados, nunca una entrada sin registrar. Las tres pruebas de esos caminos son **guardas**: la cola no está conectada a ellos, así que hoy no hay código que puedan hacer fallar; están para que nadie la conecte.
- **Al cerrar sesión no se borra lo pendiente ni lo retenido**: se avisa (en «¿Cerrar sesión?» de «Mi cuenta» y en la entrada, antes de «Entrar con otra cuenta») y se sube cuando **esa misma cuenta** vuelve a entrar. Lo que ya tiene respuesta sí se borra al terminar la sesión (trae nombres) y, con sesión, a las 24 h **de la respuesta** (no del escaneo: una entrada que se sube un día después también se ve).
- **Si entra otra cuenta**, no ve ni sube las entradas de la primera; solo sabe cuántas hay y lo dice arriba («Hay 3 entradas sin subir de otra cuenta en este teléfono. Se sube cuando esa cuenta vuelva a entrar.»). Nunca se suben con la sesión de otra persona: la sesión se revisa otra vez después de cada espera (leer, escribir la llave del lote) y justo antes de mandar; si cambió, el lote no sale. Ningún rechazo borra entradas de otro dueño. No caducan: el teléfono las guarda hasta que esa cuenta vuelva.
- **Tamaño**: cada entrada reescribe el archivo del evento (atómico). Con 2 000 entradas, medido en Linux: 0.87 MB, 0.04 s escribir y 0.04 s leer.

**Subir** (`staffSubmitCheckins`)

- Por lotes de hasta 100, en el orden en que se marcaron, **uno a la vez por evento** (como la lista: quien pide mientras tanto espera a la vuelta siguiente). Cada lote lleva su `Idempotency-Key`, que **se guarda con el lote antes de mandarlo**: si no hubo respuesta (sin red, tiempo agotado, la API falló, mantenimiento, `idempotency_in_progress`), se manda igual y con la misma llave, también después de cerrar la app; la API lo contesta igual sin guardar dos veces (y el `clientId` lo hace seguro aunque pasen las 24 h de la llave). Un lote a medias no pierde nada. **Una respuesta sin resultados para el lote no es respuesta**: el lote se queda con su llave, un intento por vez, y se espera 1, 2, 4… minutos (hasta 30) para volver a mandarlo; «Subir ahora» no espera.
- Lo que contesta la API queda en cada entrada (un resultado por persona) y se anota en la lista guardada: la entrada registrada, la que ya existía (con quién y cuándo) y las credenciales. `since` no cambia: la siguiente actualización trae la verdad del servidor.
- **Lo que la API rechaza queda retenido, no se pierde.** Por permiso (`permission_denied`: venció o se quitó antes de subir): sus entradas quedan **retenidas**, con «Tu permiso de Entrada venció o se quitó. Pide a Coordinación que te lo devuelva y se suben solas», cuentan como pendientes en todos los avisos (el contador, el historial, «Mi cuenta», cerrar sesión), no se mandan en cada ciclo (no se martilla un rechazo) y se vuelven a mandar cuando `staffMe` contesta con Entrada vigente en ese evento (`ScanQueue.permissionsAnswered`, que la app llama con cada respuesta de la entrada) o con «Subir ahora». Por sus datos (`validation_failed`): el lote se vuelve a mandar de una en una (cada una con su lote y su llave): solo la que la API no acepta queda retenida con su motivo, y las demás suben. `not_found` queda retenido también, con «No encontramos ese evento.». **Un desacuerdo**: si la API contesta `wrong_session` a una entrada que el teléfono dio por buena, no es una respuesta: queda retenida con el mensaje del servidor (cuenta como pendiente, el historial lo dice). Ese resultado no distingue «Tu permiso es para otra función o día.» (un permiso que se redujo: puede volver) de «El boleto es de otra función.»; por eso se trata como uno de permiso. `staffMe` con Entrada vigente en el evento suelta lo retenido por permiso y por desacuerdo, en un lote nuevo con otra llave; nunca lo rechazado por sus datos (`validation_failed`, `not_found`), que solo vuelve con «Subir ahora». Desde el 9a, **ninguna respuesta que la app no conozca da una entrada por contestada** (`out_of_scope`, `invalid` o un valor nuevo) y lo retenido por permiso se manda una vez sin Entrada vigente (ver «Cómo quedó el paso 9a»). **Lo retenido nunca se poda solo**, ni a las 24 h ni al cerrar sesión: la única salida sin subir es «Descartar» en el historial, con una confirmación que dice cuántas y por qué. `idempotency_conflict` (la llave ya se usó con otro lote) arma un lote nuevo. `unauthenticated` deja todo pendiente para cuando vuelva la sesión.
- **Cuándo**: en cuanto se marca una entrada con red, cada 2 minutos con el escáner a la vista y con la app abierta, al volver la red, al volver al frente, al entrar la cuenta y con «Subir ahora» en el historial (que también manda lo retenido). No sube con la app en el fondo.

**El turno**

- Al abrir el escáner (una vez por sesión: volver del historial o de un registro no lo repite) se baja la lista **completa** (`OfflineRosters.sync(…, full: true)`; mientras, la guardada sigue sirviendo) y las reglas del evento, que se guardan para escanear sin red. Así un registro que se movió fuera de mi alcance, o que cambió de nombre o celular, no se queda viejo (la lista con `since` no los trae). A la vista, se actualiza cada 2 minutos.
- **Las reglas, de ayer a hoy + 12** (`DoorRules.window`, 14 días): `staffAssignments` es por fecha, así que se piden de ayer a hoy + 12 (la fecha de la iglesia), dentro del evento, y se vuelven a pedir cada vez que hay red. Ayer, para decir bien que un boleto de la función de ayer es de otro día y para seguir en una función que empezó antes de la medianoche. Un evento dure lo que dure se puede escanear sin red cualquier día hasta 12 días después de la última vez que hubo señal; más allá, hace falta abrir el escáner con red. Antes del evento se piden sus primeros días; terminado, los últimos. La pantalla del evento usa la misma ventana para nombrar días y funciones (los de más allá se dicen «Un día del evento»).
- **Se elige el punto** (de los del evento) y, **si hace falta, la función** (con una entrada por función, o si mis permisos de Entrada son solo de funciones): de las de hoy y las de ayer que siguen abiertas, sin canceladas, dentro de mi alcance. El día sale de la fecha de la iglesia. **Con función, el turno es de esa función**: sirve mientras no termine (hasta 2 h después de su fin o, si no tiene fin, 6 h después de su inicio: `DoorRules.closing(of:)`), aunque cambie la fecha; la función de las 8 p.m. se sigue escaneando a las 12:30 a.m. y, si se vuelve a abrir el escáner, el turno sigue (y al cambiarlo se propone esa función). **Sin función, el turno es de una fecha**: al cambiar la fecha el escáner lo dice («Cambió la fecha: elige otra vez dónde estás sirviendo para seguir escaneando.») y vuelve a pedir el turno, con el punto ya puesto; lo mismo cuando termina la función del turno («La función de tu turno ya terminó…»). **Nunca se deja de leer en silencio**: el siguiente código leído (o la vuelta de cada 2 minutos) cambia la pantalla a elegir el turno con el aviso. La hora es la que cuenta para mis permisos (un reloj atrasado no revive un turno). Quedan a la vista («Puerta 1 · Función 6:00 p.m. · Sábado 12 de diciembre») con «Cambiar», que es explícito. El turno se guarda.
- «Ya entraron 86 de 240» («Llegaron hoy», con una entrada por día) y las entradas sin subir siempre a la vista; tocar estas abre el historial.
- «Terminar» sube lo pendiente y olvida el turno; si quedan sin subir, avisa cuántas.
- **A mano**: «Buscar por nombre» abre la búsqueda del 7a (`RosterScreen`) encima del escáner; el registro elegido pasa por las mismas reglas, se eligen quiénes entran y va a la misma cola.

**La cámara** (`QRCamera.swift`)

- **AVFoundation, no VisionKit.** `AVCaptureMetadataOutput` con `.qr` lo detecta el propio sistema de la cámara, rápido, en cualquier iPhone con iOS 17, y deja prender la linterna (`torchMode`), que en una puerta con poca luz hace falta. `DataScannerViewController` pide A12 o más nuevo, no expone la linterna y lo que agrega (texto, resaltar) aquí no se usa.
- No decide nada: entrega el texto de cada QR leído, y **solo lee con el escáner a la vista y sin nada encima** (la búsqueda, el historial, un registro, un aviso o la app en el fondo): un pase frente a la cámara no se marca sin que nadie vea el resultado. **El antirrebote** está en el view model: el mismo código leído varias veces seguidas (sin otro en medio y con menos de 3 s entre lecturas) es un solo escaneo; con un resultado a la vista, revisando en el servidor o escribiendo una entrada no se lee otro, y un código que llega en ese momento no cuenta para el antirrebote: se lee en cuanto se pueda (dos personas en fila rápida).
- Sin permiso de cámara se explica, con «Abrir Ajustes» y «Buscar por nombre». La pantalla no se apaga mientras el escáner está abierto (`isIdleTimerDisabled`).

**Sesión y permisos**

- Si mi Entrada se quita o vence a medio turno (también sin red), se deja de escanear en ese momento; lo pendiente se sigue subiendo, y lo que la API rechace queda retenido con su motivo. El vencimiento se mide con **la hora que cuenta** del 7a, **la misma de la entrada** (`StaffEntryViewModel.permissionTime()`: la del teléfono, nunca antes de la más tarde que ya se vio, y se guarda con mis permisos como `seenAt`): atrasar el reloj no revive una Entrada vencida, tampoco saliendo y volviendo a abrir el escáner.
- Lo de otra sesión no se muestra (el historial, el resultado).

**Lo que no está en el lienzo, o está distinto**

- «Registrar llegada» con «Gafete entregado» y «Pulsera puesta» para marcar: la API registra las credenciales sola en la primera llegada (no hay mutación para entregarlas), así que se dice qué entregar («Primera llegada: entrega gafete y pulsera.»), sin casillas.
- Un pase o un registro de una persona se marcan sin tocar «Registrar»: la fila no se detiene. «¿Quiénes entran?» queda para un boleto de varias personas (y a mano).
- «Cobrar $100 y dar entrada» es de Taquilla: el 7b dice cuánto falta y que pase a Taquilla; el 7c lo cobra ahí mismo y regresa a marcar la entrada.
- «¿Dónde estás sirviendo?» elige el día en el lienzo: aquí el día sale de la fecha (decisión del encargo). Los puntos no traen descripción (la API da solo su nombre).
- Pantallas que no estaban: elegir la función del turno (con «Cambió la fecha» o «La función de tu turno ya terminó» cuando hay que volver a elegir), el historial del turno (con lo retenido y «Descartar», y «Descartar lo que no se pudo leer»), sin permiso de cámara, «No se puede comprobar», «Código falso», «No está en la lista», «Revisando en el servidor…», «No se guardó», sin lista o sin reglas guardadas, «Terminar» con entradas sin subir, los avisos de entradas sin subir (en «Mi cuenta», en la entrada y de otra cuenta) y «Escanear boletos» en el evento.

**Pendientes conocidos**

Solo se pueden comprobar en un teléfono:

- Leer un QR real del boleto de Amistad (el de la app y el de Apple Wallet), también con el brillo bajo, la pantalla rota o poca luz (con y sin linterna).
- La velocidad: del QR frente a la cámara a «Pasa», y la fila con varios boletos seguidos (el antirrebote con el teléfono del asistente quieto frente a la cámara).
- Que la vibración y los dos sonidos se distingan (son sonidos del sistema: respetan el interruptor de silencio) y se oigan con ruido.
- Dos teléfonos sin señal marcando a la misma persona, y lo que dice el historial del que llega después.
- Que la pantalla no se apague con el escáner abierto, que la cámara se pause con un resultado a la vista y que al volver de Ajustes con el permiso dado aparezca la cámara.
- Que lo marcado sobreviva a cerrar la app a la fuerza justo después de «Pasa», y que se suba al volver a abrirla con red.

Lo que le falta a la API: en la lista única («Lo que le falta a la API», «Servidores: escanear»).

**Revisión del PR #11**

- **Lo rechazado se retenía mal** (A1): lo rechazado por permiso quedaba como contestado, no se volvía a mandar y se borraba a las 24 h y al cerrar sesión. Ahora queda retenido (ver «Subir»), y el historial cuenta 24 h desde la respuesta.
- **Eventos de más de 14 días** (A2): desde el día 15 no había reglas ni funciones para elegir. Ahora la ventana es de 14 días alrededor de hoy (en la segunda revisión: de ayer a hoy + 12) y se renueva con red.
- **La cuenta que cambia mientras se escribe la llave del lote** (M6): el lote salía con la sesión nueva. Ahora la sesión se revisa después de cada espera y antes de mandar.
- **El servidor y el teléfono** (M5): ya no se manda `dayId`; un registro cancelado ya no se presenta como «no es de este evento»; un modo desconocido no escanea.
- **La puerta** (M1–M4, B1, B4, B5, B8): a mano cuentan las entradas que trae lo buscado; «Revisando en el servidor…» tiene tope y salida; la cámara no lee tapada ni repite la apertura al volver; un código en fila rápida no se pierde; 10 s de silencio tras un resultado; la hora que cuenta también en el escáner; un turno es de una fecha; una llave que no se conoce después de pedir mis permisos es «Código falso».
- **La cola** (B2, B3, B6, B7): el código del boleto no se guarda después de la respuesta; un archivo apartado avisa, cuenta como pendiente y se vuelve a leer al arrancar; una respuesta sin resultados no hace un ciclo sin tope; un lote con datos inválidos se manda de una en una.
- **Pruebas** (B9): las tres de «la cola no sigue las reglas de la lista» se llaman guardas; pruebas nuevas para el archivo con otro dueño adentro, el `clientId` en minúsculas y el día local de la hora del escaneo. Las 31 respuestas reales de `staffSubmitCheckins` (API local, llave de desarrollo) están en `Responses/Real/` con su prueba de decodificación y dos casos por todo el camino (repositorio y cola).

**Segunda revisión del PR #11**

- **«Código falso» para un boleto legítimo** (R1): si pedir mis permisos fallaba, una llave nueva salía «Código falso». Ahora solo cuando el servidor contestó; si no, «No se puede comprobar» con «Buscar a mano».
- **Los días que pasaron** (R3): con la ventana desde hoy, el teléfono ya no conocía la función de ayer y dejaba pasar un boleto de otro día. Ahora la ventana es de ayer a hoy + 12, y un boleto de una función que no conoce nunca pasa.
- **Pasada la medianoche** (R4): el turno con función es de esa función, no de la fecha; al elegir se ofrecen las de ayer que siguen. Sin función, al cambiar la fecha se avisa y se vuelve a elegir.
- **Permiso reducido** (R2): `wrong_session` en una entrada que el teléfono dejó pasar queda retenida como desacuerdo (ver «Subir»).
- **La hora que cuenta** (R5): el escáner usa la de la entrada, que se guarda; antes cada escáner llevaba la suya.
- **Lo apartado** (R6): se junta con lo que ocupa su lugar en vez de esperar a que esté libre; lo que no se entiende se descarta a mano.
- **La hora corregida por el servidor** (R7): no se anota el día de aquí; se pide la lista.
- **Pruebas para cinco mutaciones que sobrevivían**: «Descartar» no toca lo pendiente; `not_found` queda retenido con su motivo; `staffMe` sin Entrada (o sin el evento) no suelta nada; `staffMe` no suelta lo rechazado por sus datos; «Subir ahora» del historial manda lo retenido.


## Cómo quedó el paso 7c

En el 7c Servidores vende y cobra en puerta, dice cómo va el evento y deja a quien coordina dar y quitar permisos a su equipo. Con esto se cierra el plan. Lo que se decidió, lo que es distinto del encargo o del lienzo, y lo que le falta a la API.

**Lo compartido**

- **`RetryKey` pasó a `AmistadCore`** (era de `RegistrationFeature`): la misma llave mientras una acción no tiene respuesta, una nueva cuando la tuvo (`isPending` dice si hay una sin respuesta). La usan el registro, la cancelación y el pago con tarjeta (Amistad). La venta y el cobro en puerta no: su llave se guarda en el teléfono con el cobro (`PendingCharges`, abajo).
- **`Money` en `AmistadCore`**: lo escrito en pesos («1,250.50», «250.5», «$1,250», «.50») a centavos sin flotantes: dígitos ASCII, comas de miles bien puestas, hasta dos decimales y hasta el tope de la API (1 000 000 de pesos). Lo demás (letras, negativos, tres decimales, comas mal puestas, desbordes) no es un monto. `Money.pesosText` lo escribe para editar; `Fmt.money`, para mostrar. El dinero va en centavos enteros de punta a punta.
- **`QRCodeImage` pasó a `AmistadDesign`** (era de `RegistrationFeature`): lo usan los boletos de Amistad y los de la venta en taquilla.
- **`StaffRejected` trae el motivo de cada dato** (`fields`, por su ruta: `input.payment.reference`, `input.attendees.1.name`, `input.permissions.0.expiresAt`): la pantalla lo muestra junto a lo que marca.
- **Las respuestas reales** de la revisión del PR #12 (97: cotizar, vender con la misma llave y con otra, cada rechazo, cobrar todo o una parte, cada motivo de un pago no aceptado, los totales por función y por día, el equipo de cada alcance y fijar permisos con cada error) están en `Tests/StaffFeatureTests/Responses/Real/` y pasan por el repositorio real con el estado HTTP con que llegaron (`RealBoxOfficeTests`); algunas, también por las pantallas.
- **Seis operaciones nuevas** (60 en el manifiesto), con sus respuestas de ejemplo (dos por cada caso de cada unión): `StaffBoxOfficeQuote`, `StaffBoxOfficeSale`, `StaffRecordPayment`, `StaffTotals`, `StaffPermissions` y `StaffSetPermissions`. Repositorios nuevos en el dominio (`BoxOfficeRepository`, `TotalsRepository`, `TeamRepository`), todos en `GraphQLStaffRepository`; `StaffAPI` los junta para el contenedor.

**Taquilla: vender en puerta** (`BoxOfficeViewModel`)

- **Solo con red.** Cobrar mueve dinero y lugares: sin red la pantalla lo dice («Taquilla necesita conexión… No se cobró nada.») y no se manda ni se guarda nada «para después». No hay cola de cobros.
- **Tres pasos.** Quiénes: la función y cada persona con nombre, celular opcional y fecha de nacimiento para el precio de niño, **vacía hasta que el cajero la pone** (en una hoja, con «Listo»; sin ella no se manda y es precio de adulto). Cada persona se edita por su identidad: quitar a otra con un campo en uso no cambia a quién se escribe. La cotización (`staffBoxOfficeQuote`): cada persona con su precio, el total, los lugares que quedan y las formas de pago que acepta el evento; no cobra ni aparta. El cobro: efectivo, o terminal con su folio (que se pide antes de mandar).
- **Las funciones.** Las de hoy, sin canceladas, que todavía venden (hasta su fin o, sin hora de fin, hasta que acaba su día) y dentro de mi Taquilla. **Si hoy no hay ninguna, las próximas** (el servidor vende hoy la función de mañana), o se dice que no hay. Lo de hoy se pide siempre al día; para los demás días se usan primero las funciones que ya se conocen (las de la pantalla del evento, o las reglas guardadas del escáner) y solo si no alcanzan se piden, día por día de ayer a hoy + 12, **hasta el primero con una función que vender** (antes, hasta 13 peticiones seguidas en cada evento sin función hoy). Si no se pudieron traer (sin red, una falla), se dice con «Reintentar». Si la API pide una función que no se conoce (`input.sessionId`), se muestra.
- **Sin doble cobro**: el cobro sin confirmar (abajo). Con el cobro en camino el botón no se puede tocar otra vez, ni desde otra pantalla del mismo evento.
- **El precio que cambió.** La venta manda `expectedTotal` = el total cotizado; con `priceChanged` se regresa a la cotización **sin total** y se vuelve a cotizar: con el precio nuevo a la vista («El precio cambió: ahora el total es $800. Revísalo antes de cobrar.»), o, si esa cotización falla, con «Ver el precio nuevo» y sin manera de cobrar el de antes. El siguiente cobro lleva otra llave.
- **Cada rechazo tiene su texto y su salida**: alguien que ya tiene lugar (a la lista, para cobrarle desde su registro) y demasiadas personas regresan a quiénes; sin lugar y el evento que ya no vende, a la cotización; una forma de pago que el evento no acepta, al cobro (dice cuáles sí). Lo que la API no acepta de una persona (`input.attendees.<i>.name`, `.phone`, `.birthDate`) se dice junto a esa persona; el folio repetido, junto al folio. **Lo que marca de un dato que no está a la vista** (el folio pagando en efectivo, una persona que ya no está) **se dice arriba**: ningún error del servidor se queda sin verse.
- **Después de vender**: el registro nuevo entra a la lista guardada con lo que contestó la venta (`OfflineRosters.insert`, sin esperar a la sincronización; mismas reglas de dueño y sesión que `record`), los boletos se muestran con su QR (el código solo vive en esa pantalla; la lista guarda su huella) y, con Entrada, «Marcar entrada ahora» abre el escáner con ese registro: pasa por la puerta a mano, con las mismas reglas y la misma cola del 7b (si todavía no hay turno, se marca al elegirlo).

**El cobro sin confirmar** (`PendingCharges`, `FilePendingChargeStore`; revisión del PR #12)

- **Primero en el teléfono.** Una venta o un cobro se escribe (su llave, exactamente lo que se manda y cuándo salió) **antes** de mandarlo, por cuenta y evento (`charge-<evento>-<cuenta>.json`, con las reglas de los demás almacenes: `ProtectedFiles`, su `FileQueue`, la cuenta dueña adentro y las fechas en milisegundos). Si no se pudo escribir, no sale. Con respuesta del servidor (vendido, cobrado, un rechazo, un error que dice que no cobró) se borra; sin respuesta (sin red, tiempo agotado, una falla suya, una respuesta que no se entiende, `idempotency_in_progress`, `auth_unavailable`) se queda.
- **Uno a la vez por evento.** Mientras haya uno sin confirmar en un evento, ahí no se empieza otra venta ni otro cobro, venga de donde venga: la taquilla y el cobro de un registro abren en **«Hay un cobro sin confirmar · Revisar»** (con qué fue, a quiénes, cuánto y cuándo salió) desde la pestaña, un enlace o después de reiniciar la app. «Revisar» lo manda otra vez con la misma llave y lo mismo que se mandó; el servidor contesta lo que pasó la primera vez (o, si no le llegó, lo hace ahora: el dinero ya se recibió) y la respuesta lo resuelve como siempre (vendido, rechazado). Dos pantallas que lo revisan a la vez mandan uno solo. Si «Revisar» tampoco tiene respuesta, se dice («Tampoco hubo respuesta esta vez», con la hora del último intento, y cuántos van). Resuelto donde se resuelva, una venta muestra lo vendido con sus boletos (en la taquilla, en el cobro de un registro o en la pantalla del evento). **Salir no lo olvida** («Salir sin revisar» solo sale de la pantalla) y siempre hay salida, salvo con el cobro en camino. Sin Taquilla (se quitó o venció) se sigue viendo, se puede revisar (la API contesta lo de la primera vez antes de revisar el permiso) y se puede salir.
- **6 horas** (segunda revisión del PR #12). La llave vale 24 h en el servidor desde que salió; pasado ese plazo, mandarla otra vez sería otro cobro, y el teléfono no sabe la hora del servidor: con 23 h, un reloj atrasado 3 h a las 25 h reales cobraba dos veces (se reprodujo contra el servidor). Por eso se deja de reenviar **a las 6 h** (`PendingCharges.window`; una prueba fija el número y que nunca pase de 12, la mitad de lo que vive la llave): un cobro sin confirmar se resuelve en el turno, y para que el reloj haga daño tendría que estar mal por más de 18 h. Se mide con la hora de la entrada de Servidores (no va hacia atrás) **y con la más tarde que se vio con el cobro** (`seenAt`, guardada con él al mandarlo, al leerlo y al irse la app al fondo): reabrir la app con el reloj atrasado no lo rejuvenece, y un reloj más de 10 min atrás de esa hora no se cree. Pasado el plazo, o si el servidor dice que la llave ya se usó con otro contenido (`idempotency_conflict`), queda **«No se pudo confirmar»** con los datos para revisarlo en el panel, y solo sale con «Descartar», confirmado («¿Ya lo revisaste en el panel?»). Un archivo que esta versión no entiende no se borra ni se ignora: cuenta igual (sin datos) hasta que se descarte. **Uno que existe y no se pudo leer ahora** (antes del primer desbloqueo, un error del disco) no cuenta como «no hay»: bloquea el evento, lo dice y se vuelve a intentar leer («Volver a intentar»; también al abrir).
- **Dónde se ve.** En la taquilla y en el cobro de un registro del evento, y **en la pantalla del evento, con o sin Taquilla** (se revisa o se descarta ahí aunque se haya quitado el permiso). «Mi cuenta» (antes de «Cerrar sesión») y la entrada de Servidores cuentan en cuántos eventos hay uno, junto a las entradas sin subir: no se borran al salir.
- **Lo que dice cada error** (`ChargeError`): `permission_denied`, `not_found`, `validation_failed` (también el de las variables, HTTP 400) y los datos que la API no acepta son respuesta: no cobró, y tampoco hay un envío anterior que sí (con la misma llave la API habría contestado lo de entonces). Lo que se decide antes de correr la operación (`unauthenticated`, `update_required`, `rate_limited`, `maintenance`) no dice nada de un envío anterior: resuelve solo el primer envío de esa llave; en un reintento, el cobro sigue sin confirmar.
- **Dueño.** La llave es de la cuenta que lo mandó (la API la guarda por cuenta: con otra sería otro cobro). Otra cuenta en el mismo teléfono no lo ve ni lo manda (la sesión se revisa justo antes de mandarlo), y no se borra al salir: espera a su cuenta. Lo que llega con otra sesión no se muestra ni toca nada; lo guardado se queda para su cuenta.

**Taquilla: cobrar lo que falta** (`CollectPaymentViewModel`)

- Desde el registro (la lista o la búsqueda: «Cobrar $250») y desde el resultado «Falta pagar» del escáner. Con Taquilla que alcanza el registro (uno a todo el evento lo alcanza cualquier Taquilla; uno de una función, la de esa función o la de su día) y con red.
- Por omisión cobra todo el saldo. «Cobrar solo una parte» se ofrece hasta que la API dice que ese registro se paga completo (`partial_not_allowed`: se explica y ya no se ofrece); un monto que no se entiende, en cero o más grande que el saldo no se manda. Efectivo, o terminal con su folio.
- Sin doble cobro, igual que la venta (`PendingCharges`): un cobro sin confirmar del evento, sea de este registro, de otro o una venta, también se ve y se revisa aquí. Cada motivo de `PaymentNotAccepted` tiene su texto; con `not_payable`, `nothing_due` y `no_room` solo queda cerrar; con `amount_too_large` se toma el saldo que dice la API. El monto que la API no acepta se dice junto al monto (o arriba, si no se está cobrando una parte).
- La ruta lleva las funciones que se conocen, para saber el día de la del registro: una Taquilla de ese día también cobra (desde el registro y desde «Buscar en la lista» de la taquilla).
- Al cobrar, el registro de la lista guardada queda con lo que contestó la API (`OfflineRosters.paid`: estado, lo que falta, pagado o no) y se dicen el total, lo pagado y lo que falta. **Si venía de un escaneo y quedó pagado, «Marcar entrada» regresa al escáner, que primero actualiza la lista** (con tope, y se puede dejar de esperar): un registro con pago pendiente no tiene boletos (se emiten al confirmarse) y la respuesta del pago no los trae. Mientras tanto dice «Pagado · Actualizando la lista para marcar la entrada…»; con la lista nueva, las personas del registro pasan por la puerta a mano; si no llegó a tiempo, «Pagado» con «Reintentar» y «Buscar a mano». Nunca un «No pasa» con sonido de error a quien acaba de pagar.
- «Marcar entrada ahora» después de vender pasa por la puerta una sola vez: volver al escáner (del historial, de un registro) no lo repite.

**Totales** (`TotalsViewModel`)

- Una pantalla de lectura: por función (o por día, con una entrada por día) y el total, cada uno con inscritos, llegadas y las que faltan, gafetes, pulseras y kits entregados, pagos por forma de pago (cuántos y cuánto) y cuántas personas deben y cuánto. Se piden al abrir, al jalar y cada minuto con la pantalla a la vista, y dicen de cuándo son («Actualizado a las 6:42 p.m. · hace 1 min», de `generatedAt`). Sin red se queda lo último con su hora. No se guardan entre sesiones ni en el teléfono.
- El nombre de cada fila sale de la etiqueta de la API («2026-12-12» es un día y «2026-12-12 18:00» una función, en la hora de la iglesia); lo que no se entienda se dice tal cual.

**Equipo** (`TeamViewModel`, `TeamMemberEditor`)

- Cada persona con sus permisos, su alcance (con el nombre del día o la función si se conoce: los de ayer a hoy + 12) y su vencimiento; los vencidos, marcados. Yo aparezco primero y sin poder editarme. Coordinación se ve con «La da la iglesia desde el panel.»; lo de fuera de mi alcance, con «Fuera de tu alcance.».
- **Cambiar los de una persona como conjunto**: se editan, agregan o quitan los que puedo cambiar y se manda el conjunto entero (`staffSetPermissions`). **Qué puedo cambiar lo dice la API** (`editable`, que ella misma revisa): no hay una regla de alcance local que lo contradiga (una función de un día que coordino y que el calendario no trajo se manda igual). Lo que no puedo cambiar no se manda (la API lo deja como está). Un permiso que no se tocó regresa con su vencimiento tal como llegó (el texto de la API); eso **no** arregla un vencimiento con milisegundos: la API lo entrega sin ellos (ver lo que le falta a la API). **Si la persona tiene un permiso que puedo cambiar y que esta versión no conoce, no se edita** («Actualiza la app»): mandar el conjunto sin él lo quitaría. Antes de mandar, las reglas de la API: nunca Coordinación (no se ofrece), los alcances para uno nuevo son los de mi Coordinación (todo el evento si la mía es de todo el evento; los días con sus funciones; las funciones), sin repetir uno, sin fechas pasadas (uno vencido se renueva o se quita) y **el vencimiento topado por el mío** (si mi Coordinación vence, cada permiso tiene que vencer a más tardar entonces; uno nuevo empieza con ese vencimiento). Lo que la API no acepte (`input.permissions.<i>.…`) se muestra junto a ese permiso.
- Una respuesta (la lista del equipo, o la de guardar) que llega con otra sesión no se muestra ni cierra la hoja.

**Permisos, sesión y privacidad**

- Cada sección del evento (Taquilla, Totales, Equipo) aparece solo con su permiso y dice su alcance. Si el permiso se quita o vence a medio uso, la pantalla se cierra con el aviso y nada queda a medias: no se manda nada más; un cobro sin confirmar se sigue viendo (con «Revisar») y siempre hay «Cerrar» o «Salir».
- Todo anota la generación de la sesión: una respuesta que llega con otra sesión no se muestra ni toca la lista guardada.
- Nombres, celulares y folios no van a registros ni a textos de error. Los datos de un cobro sin confirmar (a quiénes, cuánto, el folio, cuándo) se muestran aparte, como datos, para revisarlo en el panel; en el teléfono viven en su archivo protegido.

**`auth_unavailable`** (las dos apps)

- La API contesta **HTTP 503 `auth_unavailable`** (con `Retry-After`), desde el paso del token, cuando no puede comprobar un token porque Supabase no le da sus llaves. `APIError` lo convierte en `sessionUnverified` («No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.»): el cliente no le pregunta nada a la sesión (no renueva ni la cierra) y quien llamó lo reintenta como cualquier fallo pasajero. En Servidores cuenta como «el servidor no contestó»: se entra con los permisos guardados (`StaffEntryViewModel.serverDidNotAnswer`) y un lote de entradas queda pendiente, no retenido. `Retry-After` no se lee: las apps ya reintentan a su ritmo (la entrada al volver al frente o la red, la cola cada 2 minutos).

**Pendientes del 7b que entraron aquí**

- **Descartar lo apartado primero intenta juntarlo** (`FileScanStore.discardSetAside`): un apartado que ya se entiende y todavía no se juntó se junta, y solo se borra lo que sigue sin entenderse.
- **Un desacuerdo no se reenvía en cada respuesta de `staffMe`**: cada entrada retenida por desacuerdo guarda la huella de mi Entrada en el evento cuando se retuvo (`StaffEvent.checkinFingerprint`: mis permisos de Entrada vigentes, uno por uno; uno que se quita, se da o se devuelve es otro), y se vuelve a mandar sola solo si la huella cambió (o con «Subir ahora»). La huella se guarda con la entrada y sobrevive a cerrar la app.
- «Falta pagar» del escáner ya lleva a cobrar (arriba).

**Lo que es distinto del encargo o del lienzo, y por qué**

- **Siempre por nombre, nunca `personId`.** La lista no trae el `personId` de nadie (sus ids son de las personas del registro), así que la venta siempre manda nombre, celular y fecha; con nombre y celular iguales a los de una persona existente, la API toma esa persona. «Buscar en la lista» lleva a la lista para encontrar a quien ya tiene registro (y cobrarle lo que falta), no a agregarlo a la venta.
- **La fecha de nacimiento siempre es opcional** y empieza vacía («Agregar fecha de nacimiento (precio de niño)»): `staffAssignments` no dice si el evento tiene precio de niño.
- **Cobrar lo que falta muestra el saldo antes y el total y lo pagado después**: la lista solo trae lo que falta. Por lo mismo, el pago parcial se ofrece hasta que la API dice que no (no se sabe la fecha límite de pago), y se ofrecen las dos formas de pago (la API no revisa las del evento en un cobro).
- **Cobrar a un registro pide también Entrada**: la búsqueda (`staffSearch`) y la lista son de Entrada. Una Taquilla sin Entrada solo vende.
- **«Marcar entrada ahora»** pasa por el escáner a mano (con el turno y la puerta del 7b, eligiendo quiénes entran), no marca sola: así respeta las mismas reglas y la misma cola. Sin Entrada no se ofrece.
- **El equipo solo cambia a quien ya está en él**: la API no da cómo buscar a una persona ni las solicitudes de acceso (se aprueban en el panel).
- **Del lienzo**: la venta no es «Personas: de 1 a 6» con un solo nombre sino una persona por renglón (cada una con su precio y su fecha); «Se lo mandamos por WhatsApp» no se dice (la API no lo manda); «Volver a puntos» es «Vender a otra persona» o regresar; en Totales no hay «Ver inscritos» (la lista ya está en el evento) y «Llegaron hoy» es «Llegaron» por función o «Llegaron ese día» por día.

**Pantallas que no estaban en el lienzo**: la cotización, el cobro con folio, «Hay un cobro sin confirmar · Revisar» y «No se pudo confirmar · Descartar» (también en la pantalla del evento y en el cobro de un registro, donde una venta resuelta muestra lo vendido), la hoja de la fecha de nacimiento, «Pagado · Actualizando la lista…» en la puerta, los boletos vendidos con su QR, cobrar lo que falta (desde el registro y desde el escáner), el equipo y los permisos de una persona, las secciones del evento con su alcance y los avisos de permiso perdido.

**Lo que le falta a la API**: en la lista única («Lo que le falta a la API», «Servidores: taquilla y equipo»).

## Cómo quedó el paso 8a

El 8a cierra las dos apps en lo que ve la gente: lo que una auditoría de todo el repositorio encontró después de los siete pasos. Lo del proyecto y la App Store va en el 8b. Lo que se decidió, por punto, y lo que no se hizo.

**Decisiones nuevas**

- **Idioma.** En esta versión la interfaz es en español y el contenido también: `LocalizedText.localized` da el español y el inglés solo si falta el español (antes elegía por el idioma del teléfono, y un iPhone en inglés veía títulos en inglés dentro de pantallas en español). «Idioma» salió de «Mi cuenta»; el campo `language` del perfil se queda en la API, la app ya no lo pide ni lo manda. Cuando haya interfaz en inglés, el idioma vuelve como decisión de la app entera (textos y contenido juntos), no por pantalla.
- **Actualizar y mantenimiento** (`ServiceGateViewModel` y `serviceGate`, en `AccountFeature`, una vez para las dos apps).
  - Se entera por dos lados: el cliente de la API avisa en cada respuesta lo que dijeron las compuertas, con el orden en que salió la petición (`GraphQLClient(gateObserver:)` y `GateSignal`: el error de mantenimiento o de versión, o que la respuesta pasó), y la configuración (`maintenance` y `update`) de la operación propia y pequeña `ServiceStatus`, con el orden de su petición (desde el 8b la compuerta ya no toma la de Inicio, que no lo trae; las dos apps la piden al abrir, al volver al frente, con «Reintentar» o «Ya actualicé», cada minuto mientras el mantenimiento está a la vista y al destaparse; es la primera vez que Servidores pide `config`).
  - **Una sola regla: manda lo más nuevo.** Tapa una respuesta con mantenimiento (503 `maintenance`) o versión obligatoria (426 `update_required`), o una configuración que lo dice. Destapa una respuesta que pasó las compuertas y **salió después** de la que tapó, o una configuración que ya no lo dice. La configuración va en el orden de su petición, justo después de la señal de su misma respuesta (desde el 8b: una configuración vieja no destapa ni tapa, y «pasó» no quita la versión obligatoria que su configuración dijo); sin orden (vistas previas), cuenta como lo más nuevo que se había visto al llegar. Una respuesta que salió antes que la última que pasó no tapa: llegó tarde (un 503 viejo después de un 200). Lo que el cliente ve sin respuesta (sin red) no cuenta para nada.
  - Con mantenimiento una pantalla tapa la app con el mensaje del panel (`localizedMessage`) y «Reintentar», y vuelve a preguntar sola cada minuto (`keepChecking`, con la espera inyectada: se prueba en Linux). Con versión obligatoria, su mensaje, la tienda y «Ya actualicé» (vuelve a preguntar). **La tienda**: la del servidor (`storeUrl`, solo `https` o `itms-apps` a un servidor de Apple); si falta, la de la app (`AMISTAD_STORE_URL`, una llave de compilación por app, hoy vacía; desde el 8b, en `Config/Shared.xcconfig`); si faltan las dos, sin botón y con un texto que dice dónde buscarla («Busca «Amistad» en la App Store y actualízala.»).
  - Al destaparse se avisa (`reopened`: lo pendiente se sube sin esperar; desde el 8b, Inicio vuelve a cargar y la entrada de Servidores vuelve a pedir mis permisos si se veía lo guardado o un error: `serviceReopened`) y se vuelve a pedir la configuración (lo que no se supo mientras estaba tapada, como el aviso de versión recomendada).
  - Versión recomendada (`config.update.recommended`): un aviso arriba con «Actualizar» y «Ahora no»; pospuesto, vuelve a los `remindAfterDays` días (con 0, no vuelve para esa versión). Se recuerda en el teléfono por versión. No se ve con la app tapada, y una configuración que tapa no lo trae.
  - **Lo que no se tapa lo decide el paquete; la vista solo lo pinta** (`keepsWorking`). **En Servidores la compuerta nunca tapa lo que funciona sin red** (`StaffEntryViewModel.worksWithoutServer`): mantenimiento y versión obligatoria se tratan en la entrada como «el servidor no contestó» (igual que `auth_unavailable`), se entra con el perfil y las listas guardadas («Permisos guardados de…», sin «Sin conexión») y la compuerta queda como un aviso fijo arriba que dice qué pasa («En mantenimiento: lo que escanees se sube al terminar»; «Actualiza la app: lo que escanees se sube cuando actualices», con «Tienda» o dónde buscarla). Turno, escáner, cola e historial siguen; lo que necesita al servidor (taquilla, equipo, totales, bajar listas) muestra el mensaje al intentarlo. Solo tapa todo sin nada guardado con qué trabajar (sin sesión o sin perfil guardado). **En Amistad** la pantalla ofrece «Ver mis boletos guardados» cuando hay boletos guardados de la cuenta con sesión: desde el 8b los presenta en una hoja encima de la compuerta, que sigue tapando lo demás y sigue ahí al cerrarlos.
  - La pantalla es una capa encima de la raíz, no otra hoja: lo que ya esté abierto encima (una hoja) sigue, y sus llamadas reciben el mismo mensaje del servidor.
- **Lo pendiente de otra cuenta** (Servidores, `OthersPendingViewModel`). Las entradas sin subir y los cobros sin confirmar de otra cuenta esperan a su cuenta, pero no para siempre: pasados **30 días sin que esa cuenta entre en este teléfono**, quien tenga sesión puede descartarlos **a mano** («Descartar lo de otra cuenta»), con una confirmación que dice cuántas entradas y cobros son, de qué fechas y que no se van a subir. Nunca solo. Cada cuenta que entra queda anotada con la hora (al arrancar, al cambiar la sesión, al volver al frente y al irse al fondo, en `UserDefaults`, por su llave); una que no estaba anotada empieza a contar cuando se ve su pendiente. La hora es la de la entrada de Servidores y nunca antes de la más tarde anotada: atrasar el reloj no acerca el plazo ni lo reinicia. **Adelantarlo sí lo acerca**: con el reloj 31 días adelante se ofrece descartar (no hay hora del servidor todavía; se queda así y está anotado). Lo de la cuenta con sesión nunca se ofrece ni se borra, y sin sesión el dominio no borra nada aunque se le pida (`ScanQueue.discardOthers`, `PendingCharges.discardOthers`). Una confirmación sirve solo a la sesión que la vio, y al descartar se vuelve a revisar el plazo.

**Por punto**

1. **«Mis eventos» y «Mis boletos»** son filas fijas de «Más» con sesión (`MoreViewModel.showsMyRegistrations`), también sin red. Si Inicio no carga y hay boletos guardados en el teléfono, su error ofrece «Ver mis boletos guardados» (`HomeViewModel.offersSavedTickets`).
2. **Contraste.** Token nuevo `tint` (Amistad: `brand`; Servidores: `brand-text`) para el tinte de los controles del sistema (`amistadTheme` y las barras de avance); `warning-text` y `warning-tint` tienen un valor por tema (Servidores: `#f2c46d` sobre el oscuro). Se cambió `Design/tokens.json` y se regeneró. `DesignContrastTests` calcula el contraste de cada par texto/fondo (tinte, aviso y error, texto secundario, enlaces, rellenos) en los dos temas desde `tokens.json`: 4.5:1 para texto, 3:1 para controles. **Los veredictos del escáner tienen su propio par opaco** (`door-pass`, `door-caution`, `door-stop` y su `on-…`), que no cambia con los tintes de aviso: van a pantalla completa encima de la cámara y se leen a un brazo de distancia; la prueba revisa que sean opacos y su contraste. **Los interruptores** llevan su color de encendido (`switch-on`, el de marca, con la perilla `on-brand`) desde un solo lugar (`amistadSwitch()`); con el tinte de Servidores la perilla blanca quedaba a 1.37:1.
3. **Actualizar y mantenimiento**: arriba. `ServerError` trae `localizedMessage`, `storeUrl` y el `Retry-After` de la respuesta; `AppError` los lleva (`serverMessage`, `storeURL`, `retryAfter`).
4. **Una carga cancelada no es «No hay conexión»** en Inicio, Eventos, Avisos, un aviso, Notificaciones, «Mi cuenta», Boletos y el equipo de Servidores: no cuenta como error ni como hecha y al volver se pide de nuevo (`isCancellation`).
5. **Idioma**: arriba.
6. **Avisos.** Un aviso de un evento ofrece «Ver el evento» (en la app, por `LinkTarget`); las direcciones del cuerpo se pueden tocar (`textParts`: `https://`, `http://` y `www.`, sin la puntuación del final) y las que son de una pantalla de la app abren en la app; `link` (la página del aviso en el sitio) es «Compartir». Los atajos de Inicio leen su enlace con `LinkTarget(link:site:isSignedIn:)`: una ruta de la app (`/eventos/<id>`, `eventos/<id>`, `somosamistad.org/eventos/<id>`) abre en la app, una dirección sin esquema abre con `https://`, y uno sin a dónde ir (vacío, con espacios, `javascript:`…) no se pinta. Dos pruebas que faltaban: un refresco que falla no vuelve a marcar leídos los avisos y la página siguiente de otra sesión no se agrega.
7. **Errores.** `rate_limited` dice «Demasiados intentos. Espera un momento.» (o cuánto esperar, con `Retry-After`) desde `AppError.codeMessage`, igual que `feature_disabled` y `not_configured`; los textos propios de Servidores, Familia, «Mi cuenta» y Grupos lo usan antes del genérico. El título y el icono de un error salen de su tipo (`AppError.title` y `.symbol`; el Wi-Fi, solo sin conexión), también en `ListStatus`. **Taquilla**: lo que la API decide antes de correr la operación, en su orden (`HttpPipelineModule`: compuertas de mantenimiento y versión → token → límite por IP → límite por cuenta; `GraphqlRequestMiddleware`: `unknown_operation` e `invalid_operation`; los guardias), es «no se cobró» en el primer envío y no queda cobro guardado: `unauthenticated`, `update_required`, `rate_limited`, `maintenance`, `unknown_operation`, `invalid_operation`, y `feature_disabled` y `not_configured`. Estos dos cuentan como «antes de correr» porque hoy ninguna mutación de cobro puede lanzarlos después de guardar: **es una suposición sobre el backend**, ya pedida a la API como regla («Lo que le falta a la API», 57). El texto lo dice: «… No se cobró nada.». `auth_unavailable` (503, del paso del token) sigue como sin respuesta (decisión del 7c).
8. **Banderas.** Con `giving` apagada no se ofrece el atajo a `/dar` del sitio. Revisadas en enlaces y notificaciones: `registration` (la barra del evento y la lista de espera, también desde un enlace), `groups` (los grupos no tienen enlace ni notificación propia), `wallet` (el botón), `familySharing` (una invitación por enlace la decide la API al aceptar; `feature_disabled` ya tiene su texto), `guestRegistration` (la app no registra invitados).
9. **La notificación que abre la app** pasa por `NotificationInbox` (`AmistadCore`): lo que llega antes de que la raíz escuche se guarda y se entrega al escuchar (`listen`, en `onAppear`), una sola vez. Antes se perdía si llegaba antes del primer dibujo.
10. **Accesibilidad.** Los botones ya no se cortan en un renglón: crecen con el texto. El mosaico de fecha y el icono de `IconCircle` escalan con el tamaño de letra (`@ScaledMetric`).
11. **Lo pendiente de otra cuenta**: arriba.
12. **«Mi cuenta» lleva al cobro sin confirmar**: un botón por evento («Revisar el cobro sin confirmar · <evento>», `AccountViewModel.pendingReviews`) que abre el evento en «Hoy».
13. **Lo que se pedía y no se usaba** ya no se pide: `home.sections`, `shortcuts.icon`, `texts.supportPhone`, `config.settings`, `me.hasStaffAccess`, `me.hasPanelAccess`, `me.language` y `seriesList.youtubePlaylistId`. `config.update` y `config.maintenance` los usa el punto 3. Una operación nueva (`ServiceStatus`): 61 en el manifiesto.

**El nombre de archivo repetido** (revisión del PR #13). `AccountFeature` tenía `Domain/ServiceGate.swift` y `Presentation/Views/ServiceGate.swift`: en Linux compilaba (las vistas no entran) y Xcode lo rechazó. La vista se llama ahora `ServiceGateScreen.swift`, y `check_architecture.py` revisa que ningún módulo repita un nombre de archivo (con sus casos en la autoprueba), para que lo detenga Linux antes del simulador.

**La raíz de cada app, por partes** (revisión del CI). Con lo que se le sumó, el `body` de la raíz de Amistad ya no lo revisaba Xcode a tiempo («unable to type-check this expression in reasonable time»; en Linux la app no compila sus vistas). Ahora cada pestaña es una propiedad y lo encadenado son modificadores con nombre, pequeños y con los tipos de sus closures a la vista: en Amistad `ForegroundUpkeep`, `NotificationListener`, `RootReactions` y `Presentations`; en Servidores, igual antes de que fallara, `StaffUpkeep`, `NetworkFollow`, `StaffLinksListener`, `WhenReady` y `OthersDiscardDialog`. Sin lógica nueva en las vistas: lo que decide sigue en el paquete. Una raíz nueva sigue esta forma.

**Correcciones de la revisión del PR #13**

1. **Veredictos del escáner opacos**: arriba (punto 2). Revisados los demás tintes translúcidos: ningún otro es el único fondo encima de algo que no es un color liso (los avisos van sobre el fondo del tema).
2. **Servidores no tapa lo que funciona sin red**, y **3.** Amistad ofrece «Ver mis boletos guardados»: arriba («Actualizar y mantenimiento»). `isScanning`, `hasUnsentScans` y `StaffRoute.isScanner` salieron de la app: lo decide `worksWithoutServer`.
4. **La tienda** y «Ya actualicé»: arriba.
5. **Una sola regla para la compuerta**, que pregunta sola cada minuto con mantenimiento y pide la configuración al destaparse: arriba.
6. **Sin sesión el dominio no descarta** lo de otra cuenta; el límite del reloj adelantado, anotado arriba.
7. **Interruptores** con `switch-on`: arriba (punto 2).
8. **Enlaces, casos de borde** (`PanelLink`, `TextLinks`, `SiteLink`). Ante la duda de si algo sin esquema es una dirección, no se pinta: sin esquema, el primer segmento con punto o dos puntos es un servidor solo si se ve como uno (`www.…` o un dominio de la web conocido, con puerto o sin él: `ejemplo.org:8080/x` abre con `https://`; `guia.pdf` no va a ningún lado); lo de antes de `:` es esquema solo con letras, números, `+` y `-`. En un texto, una dirección empieza al principio o después de un espacio o de lo que abre (`(`, `«`, `"`, `¿`, `¡`): `hola@www.ejemplo.org` es un correo y no se pinta; un `)` final se queda si la dirección lo abrió (`…/Saltillo_(Coahuila)`). `/Dar` es «Dar» con mayúsculas o sin ellas, y solo en el sitio. La tienda es solo de Apple.
9. **Documento**: el orden real de la API y `auth_unavailable` (punto 7 y «`auth_unavailable`»), y la suposición sobre `feature_disabled` y `not_configured`.
10. **Pruebas que faltaban**: el cliente avisa `update_required` y el orden de cada petición; una cuenta nunca anotada no se descarta de inmediato; el almacén real de presencia guarda y lee; una notificación entregada no se repite; `discard` revisa el plazo otra vez y limpia la presencia; lo ilegible y lo apartado de otra cuenta cuentan; «No se cobró nada» al cobrar un registro; `eventIds` solo de la cuenta con sesión; `offersSavedTickets` con otra sesión; `isGiving` de otro servidor; la tienda sin servidor; la recomendada con mantenimiento u obligatoria; `refresh` una a la vez.

**Lo que no se hizo, y por qué**

- **El punto 10 no tiene prueba en Linux**: es diseño en SwiftUI (`AmistadDesign` no compila en Linux) y una regla nueva del script de arquitectura es del 8b. Se revisa en el teléfono con letra grande.
- **Que la pantalla de mantenimiento y la versión se vean, y que la notificación con la app cerrada abra lo suyo**, solo se comprueba en un teléfono: lo que decide está probado en Linux (`ServiceGateViewModel`, `NotificationInbox`); la vista, no.
- Amistad pide `ServiceStatus` además de Inicio (que ya trae la configuración): es lo que mantiene al día la compuerta al volver al frente sin recargar Inicio.

## Cómo quedó el paso 8b

El 8b cierra el proyecto: la configuración, las dependencias, el CI y lo que pide la App Store. No toca pantallas, salvo el aviso de privacidad.

**Por punto**

1. **Manifiesto de privacidad** en cada app (`Apps/<App>/Resources/PrivacyInfo.xcprivacy`): sin rastreo, `UserDefaults` con CA92.1 (la única API de razón obligatoria que usa el código: se buscó; fechas de archivos, arranque, disco y teclados no) y los datos que van al servidor. `scripts/check_privacy.py` lo revisa contra el código de cada app, con su autoprueba; el CI de Release comprueba además que cada `.app` lo lleve. La tabla para App Store Connect está en «Privacidad».
2. **El aviso de privacidad se ve en las dos apps**: al entrar (la hoja de Amistad y la entrada de Servidores), en «Más» (Amistad) y en «Mi cuenta» (Servidores). `LegalLinks.resolve`: el del servidor (`config.texts`) si lo manda; lo que no mande, el de la app (`AMISTAD_PRIVACY_URL`, por omisión `<sitio>/privacidad`; `AMISTAD_TERMS_URL`, vacía = sin términos). Servidores no tenía configuración propia: `ServiceStatus` pide ahora también `texts` (respuestas de ejemplo y manifiesto al día). El dueño confirma la dirección («Antes de publicar»).
3. **Llaves por configuración** (`Config/`): `Shared.xcconfig` (direcciones, commiteado), `Debug` y `Release` que lo incluyen, y `Local.xcconfig` (Supabase, Stripe, `DEVELOPMENT_TEAM`), que no se commitea, con su `Local.example.xcconfig`. `project.yml` ya no trae llaves (ganarían sobre los archivos); la tienda de cada app que agregó la revisión del 8a (`AMISTAD_STORE_URL`, por target) toma su valor de `AMISTAD_STORE_URL_AMISTAD` y `AMISTAD_STORE_URL_SERVIDORES`, también en `Shared.xcconfig` y vacías. Debug funciona con las llaves vacías. **Release no compila** si falta Supabase (las dos), Stripe (Amistad, y nunca una llave secreta), si la API no es `https` o si falta el `GoogleService-Info.plist` de la app (o es el de la otra): lo decide `scripts/check_release.py` (Linux, con autoprueba) y la fase «Revisar lo de la tienda» de cada app solo lo llama.
4. **El CI compila lo que se publica**: un trabajo nuevo, «Release para iPhone», compila las dos apps en Release para `generic/platform=iOS`, sin firmar y con llaves de relleno propias del CI (un proyecto de Supabase y una llave de Stripe que no existen, y `GoogleService-Info.plist` que no son de ningún proyecto), y revisa que cada app lleve su manifiesto y su texto de la cámara. Corre después de «Apps», para no pedir tres runners de macOS a la vez.
5. **Versiones fijas**: Firebase 12.19.3 y Supabase 2.55.8 exactas (las que resolvía `from:` al fijarlas: la bitácora del CI de `main` no las imprime, con `-quiet`; se leyeron de las etiquetas de cada repositorio), además de Stripe 27.0.0 y YouTubePlayerKit 2.0.5. **Las transitivas no quedaron fijas**: el plan era `Apps/Package.resolved`, que XcodeGen copia al proyecto al generarlo (`postGenCommand`, `scripts/copy_package_resolved.sh`), y con él el CI compila con `-disableAutomaticPackageResolution` y falla si Xcode resolviera otra cosa. Pero el archivo lo tenía que producir el CI de macOS y Xcode 27 no lo escribió en dos corridas (ni en el proyecto ni en DerivedData, aunque resolvió los paquetes). Se quedan las versiones exactas de las directas; el CI imprime todas las que resolvió, también las transitivas (de `workspace-state.json`), y las sube como artefacto («versiones-de-los-paquetes»). El mecanismo queda listo: cuando Xcode escriba el archivo (al abrir el proyecto en una Mac, en `Amistad.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`), se copia a `Apps/Package.resolved` y se commitea, y desde ahí el CI compila con esas versiones y falla si difieren. En Linux, `Packages/AmistadKit/Package.resolved` (swift-crypto) también se commitea y el CI compila con `--force-resolved-versions`.
6. **La cámara en Amistad**: la hoja de pago de Stripe 27.0.0 ofrece escanear la tarjeta solo si existe `NSCameraUsageDescription` (`STPCardScanner.cardScanningAvailable`; sin la llave oculta el botón, no truena). Se agregó con un texto honesto («Amistad usa la cámara solo si eliges escanear tu tarjeta al pagar.»): el código de cámara de Stripe va dentro de la app aunque no se use, la tienda pide el texto de lo que la app enlaza, y la hoja no trae cómo apagar el escaneo.
7. **Reglas nuevas** en `check_architecture.py`, con sus casos en la autoprueba: `UserDefaults` y `FileManager` solo en los almacenes («Lo que se guarda en el teléfono»), y nada de `Preview/` en producción. Para cumplirlas: las entradas de las funcionalidades ya no reciben un `UserDefaults` (el almacén usa el del teléfono), la carpeta de un almacén la da `ProtectedFiles.supportDirectory`, la lista de operaciones de un módulo (`GraphQLDocuments.names`) pasó a `AmistadTestSupport` (solo la usan las pruebas), `HomeViewModel` ya no toma un falso por omisión y el contenedor de vista previa de cada app vive en su `Preview/`.
8. **Sin repetir**: un solo `Hex` (`AmistadCore`) para la huella de un sha256 y la llave de una cuenta en un nombre de archivo (estaba en tres lugares); un solo `ChoiceRow` (`AmistadDesign`) para elegir una opción (el turno del escáner y la función de la taquilla tenían cada uno su `choice()`); fuera `FakeDeviceRegistry`, que nadie usaba.
9. **El documento al día**: lo de arriba de este documento revisado contra el código (estado, librerías, módulos, caché, imágenes, reglas), «Lo que se guarda en el teléfono», «Privacidad», una sola «Lo que le falta a la API» y «Antes de publicar» completo. Las secciones de cada paso cuentan lo que se hizo entonces; su lista de lo que le falta a la API ahora es una referencia a la lista única.

**Correcciones de la revisión del PR #14**

1. **El `GoogleService-Info.plist` dentro de la app.** Una fase al final de cada app («Revisar lo que va dentro», `check_release.py --bundle`) detiene Release si el plist no quedó dentro del `.app` (XcodeGen solo incluye lo que había al generar el proyecto); el CI también lo revisa, y el README y «Antes de publicar» dicen que hay que volver a generar el proyecto después de ponerlo.
2. **La fase de Release, probada de verdad.** La autoprueba de `check_release.py` corre el script como proceso (código de salida, `error:` para Xcode, `SRCROOT` y `--bundle`), y el trabajo de Release compila primero **sin** `Config/Local.xcconfig` y espera el fallo con su mensaje. Después imprime `AmistadAPIURL`, `AmistadPrivacyURL` y `SupabaseURL` del `Info.plist` compilado.
3. **Lo que `check_release.py` no veía.** Un valor del ejemplo sin llenar (`<…>`, también dentro de una dirección) cuenta como que falta, y en la app también (`BuildSetting`, en `AmistadCore`: lo usan `AppInfo` y el aviso de privacidad). Toda dirección (API, sitio, aviso, términos y tienda si tienen valor) se revisa como la de la API: `https` con servidor. La llave de servicio de Supabase (`service_role` o `sb_secret_…`) se rechaza.
4. **`Package.resolved`.** El CI lista dónde quedó (o no): la resolución sin `-quiet`, lo que git ve en el checkout (también lo ignorado) y lo que hay en el proyecto y en DerivedData. Resultado: Xcode no lo escribe en el proyecto ni en DerivedData, sino que **reescribe el del paquete local** (`Packages/AmistadKit/Package.resolved`); el CI imprime ese cambio y lo sube. El README y «Antes de publicar» (paso 19) dicen solo lo que se sabe. Generar `Apps/Package.resolved` va en un PR propio.
5. **«Antes de publicar», para el dueño.** Con generar, archivar y subir; App Store Connect (las dos apps, la dirección del aviso en su ficha, capturas, clasificación por edad); dónde va el icono (`AppIcon-1024.png`, que `Contents.json` ya nombra); cómo entra quien revisa en Apple (una cuenta de Google para eso, con permisos en un evento de demostración); el manifiesto que le falta a la API. `UIRequiresFullScreen` en las dos apps (solo iPhone y en vertical): se va el aviso de las orientaciones de Release.
6. **`check_privacy.py` contra las listas de Apple**: categorías, razones por categoría, tipos de dato, propósitos y las cuatro llaves; un módulo que no es producto de ninguna app cuenta para las dos; `fileModificationDate()` y `fgetattrlist` cuentan como fechas de archivos.
7. **Las reglas de los almacenes y de `Preview/`**, sin las formas comunes de burlarlas (arriba, «Reglas que revisa la compilación automática»), con sus casos en la autoprueba.
8. **Pruebas que faltaban**: los bordes de `LegalLinks` (términos del servidor, `https:` sin servidor, espacios, `isEmpty`) y la carpeta de cada almacén (`ProtectedFiles.supportDirectory`). `RemoteConfig.serviceStatus` salió: ya nadie lo usa (la compuerta toma su configuración de `ServiceStatus`, con orden).
9. **Python 3.9**: los scripts corren en 3.9 (`from __future__ import annotations`), y el trabajo de reglas los corre con esa versión.
10. **Pruebas sensibles a la velocidad de la máquina**: ver abajo.

**Pendientes del 8a, en esta rama**

1. **La configuración también manda por orden**: arriba, «Cómo quedó el paso 8a» (`performOrdered`, `ServiceStatus.requestOrder`).
2. **Botones y casillas encima de un veredicto** con el mismo par de colores del veredicto (`VerdictButtonStyle`; la casilla reemplaza al interruptor del sistema, cuyo riel no se leía sobre verde y rojo), y esos pares en la prueba de contraste.
3. **«Ver mis boletos guardados»** en una hoja encima de la compuerta; **4.** lo que se ve vuelve a cargar al destaparse: arriba.
5. **Atajos sin `https://`**: es una dirección si su servidor empieza con `www` o termina en una etiqueta de dos o más letras que no es una extensión de archivo conocida (`bit.ly`, `forms.gle`, `youtu.be` sí; `guia.pdf` no). Sin lista de dominios.
6. **Frases juntas, en un solo lugar** (`Sentences.join`): un mensaje del panel sin punto ya no queda «Actualiza Servidores No se cobró nada.».
7. **Pruebas que faltaban**: la espera cancelada de `keepChecking`, la tienda del 426 contra la de la app, `evilapple.com` y un error viejo que no cambia lo que se ve.
8. **Pruebas que dependían de la velocidad de la máquina**, ya sin márgenes de reloj: la cola de archivos (el segundo trabajo se pide cuando el primero avisa que entró, no tras 50 ms), `aRequestPastItsDeadlineDoesNotMakeEachCallWait` (ya no mide menos de 4 s: revisa que la petición colgada siga abierta), `inTimeTheOperationAnswers` (tope de una hora en vez de 5 s) y `aStuckUnregisterDoesNotBlockSigningOut` (ya no espera a que la baja colgada llegue a su espera: con la máquina cargada el tope vencía antes).

**Lo que no se hizo, y por qué**

- **El icono de cada app y las fuentes de la marca**: son del dueño (no hay arte en el repositorio). Sin el icono, la tienda no acepta la app («Antes de publicar», punto 8).
- **Revocar el token de Apple y borrar una cuenta con registros activos**: es del backend y una decisión del dueño («Lo que le falta a la API», 37 y 38).

## Cómo quedó el paso 9a

Las apps adoptan lo que la API ya tenía (sus pasos de permisos y familia, registro, avisos y entradas de Servidores). Todo fue aditivo en la API; en las apps, un caso perdía entradas. Lo que cambió con el dinero va en el 9b; taquilla, cobros, equipo y `staffEvent`, en el 9c.

**Servidores: que ninguna entrada se pierda**

1. **Ninguna respuesta que la app no conozca da una entrada por contestada** (`CheckinOutcome.hold(for:)`). `out_of_scope` (mi permiso no cubría ese escaneo a su hora) queda **retenida** con su motivo, guarda la huella de mi Entrada y vuelve cuando mi Entrada cambia, con «Subir ahora» o sale con «Descartar»; `invalid` queda retenida como lo rechazado por sus datos; un valor que esta versión no conoce, retenida hasta «Subir ahora» («Esta versión no entiende la respuesta del servidor…»). Un motivo de retención guardado que esta versión no conoce se lee como no reconocido: retenido, nunca pendiente ni contestado. Lo retenido conserva su código, cuenta como pendiente y sigue contando en la puerta (el mismo boleto no vuelve a pasar). **Lo que dejó el 8b en disco**: una entrada que esa versión dio por contestada con un resultado desconocido (`other`, que era `out_of_scope` o `invalid`) se lee como retenida, con «La versión anterior de la app no entendió la respuesta del servidor…»; ya sin su código (esa versión lo borró), se vuelve a mandar con sus personas. Los campos nuevos del archivo (`retriedWithoutEntry`, el lugar de cada resultado) faltan en los archivos de antes y se leen como `nil`. `busy` (las subidas del evento esperaron demasiado su turno) sigue como «sin respuesta»: el mismo lote con la misma llave.
2. **`offline` se decide al escanear** (`ScannerViewModel.present`: sin red, o el servidor no contestó a tiempo) y viaja así aunque la entrada se confirme o se suba horas después, ya con red.
3. **Más de 50 personas en un escaneo** (la API lo rechaza como `invalid`): la selección se parte en entradas de hasta 50 (`DoorScan.peoplePerScan`), con el mismo código y la misma hora, **escritas de una vez** (`ScanQueue.record(_:)` con una lista: o quedan todas o ninguna).
4. **Lo retenido por permiso se manda una vez aunque ya no haya Entrada vigente** (la API acepta un escaneo con el permiso que había a su hora hasta 72 h después de que terminó, `staff.offline_scan_grace_hours`): con la siguiente respuesta de `staffMe` sin Entrada en el evento, en un lote nuevo. Que ya se mandó así se guarda con la entrada (`retriedWithoutEntry`): ni otra respuesta ni volver a abrir la app lo repiten. **Lo que queda retenido de verdad después de eso**: lo escaneado sin ningún permiso de Entrada que lo cubriera a su hora, o con uno que terminó hace más de 72 h (la API vuelve a contestar `permission_denied` al lote, u `out_of_scope` al escaneo); lo rechazado por sus datos (`invalid`, `validation_failed`) o por el evento (`not_found`); un desacuerdo (`wrong_session`) mientras mi Entrada sea la misma; y lo que esta versión no entiende. Todo eso cuenta como pendiente, nunca se poda solo, y sale con su Entrada de vuelta (lo de permiso y desacuerdo), con «Subir ahora» o con «Descartar».
5. **El reloj del teléfono** (`ServerClock`): `serverTime` llega en `staffMe` (lo anota la entrada, con las horas del teléfono tal cual) y en la respuesta de cada lote **nuevo** (uno reenviado con su llave trae la hora de su primera respuesta: no sirve para medir). Se mide contra el punto medio entre cuando salió la petición y cuando llegó la respuesta: lo que tardó no cuenta como diferencia. Si la diferencia pasa de 2 minutos, «Hoy» y el escáner dicen «El reloj de este teléfono va 5 min atrasado: ajústalo.» (o adelantado; en min, h o días). La hora que se manda no se corrige. **«Lo pendiente de otra cuenta»**: «Descartar lo de otra cuenta» solo se ofrece con una hora del servidor medida en esta sesión de la app (de menos de 12 h, contada desde la medida con un reloj que no cambia con la hora del teléfono), y la marca guardada de «visto por última vez» solo avanza con hora confirmada por el servidor. Sin ella (al arrancar, antes de que conteste `staffMe`, o sin red) no se anota nada ni se ofrece descartar; cuando `staffMe` contesta se vuelve a revisar.
6. **Lo demás que ya llega**: `sessionId` y `dayId` de cada resultado (la lista guardada anota dónde quedó la entrada según la API, no según el teléfono); `mode` de cada entrada de la lista (la puerta cuenta como la API: solo las del modo del evento, y en ese modo su función, su día o cualquiera; sin modo, como antes); `totalCount` («Descargando la lista… 120 de 250 registros.»); el mensaje de `staffSearch` con menos de 4 dígitos (la app ya mostraba el de la API; prueba con la respuesta real); y una notificación de Servidores (`type: staff`, también «No se aprobó tu acceso a <evento>.»), al tocarla o al llegar con la app abierta (`NotificationInbox.arrived`, desde `willPresent`), vuelve a pedir mis permisos, así que el estado de la solicitud se ve al día.

**Amistad**

7. **La cotización**: `blockedReason` se dice en el resumen y no deja confirmar; `maxPartySize` de la cotización manda sobre el del evento (pudo cambiar desde que se abrió): al elegir personas, y en el resumen («Puedes registrar hasta 2 personas a la vez. Quita a alguien para continuar.»).
8. **Textos propios**: `PartyTooLarge` de un lugar ofrecido («El lugar que te ofrecieron es para 2 personas.», o «para una persona.»; el máximo del evento sigue con su texto) y `CancellationNotAllowed` con `checked_in` («Ya se marcó la entrada de este registro: ya no se puede cancelar.»). Una razón desconocida usa el texto general.
9. **La oferta que vuelve**: después de `HoldExpired` (al confirmar, al pagar, o un apartado que venció en el cobro) con un lugar ofrecido, se vuelve a pedir la lista de espera (`RegistrationFlowViewModel(waitlist:)`): si la misma entrada sigue ofrecida y vigente, se dice («…tu lugar de la lista de espera sigue: tienes 1 lugar apartado hasta…»), se usan sus lugares de ahora y se puede registrar otra vez con ella; si no, «pasó a la siguiente familia».
10. **«¿Eres tú?»** dice cuántos registros vigentes míos pasarían a verse en la familia que invita (`registrationsToShare`). Sin sesión la API no lo dice: al entrar se vuelve a pedir la vista previa, y la confirmación de «Sí, soy yo» espera a la de la sesión nueva. Y ya no dice que el nombre de la familia pisa el de mi perfil: la API conserva el mío si ya tenía uno (la respuesta real lo muestra).
11. **`Idempotency-Key` en las seis mutaciones de familia** (`FamilyMutations`, con `RetryKey`; una para toda la app): sin respuesta, la misma acción con los mismos datos repite la llave; con respuesta, la siguiente lleva otra. **Cualquier mutación de la familia que sí recibió respuesta gasta las llaves pendientes de las demás acciones** (también cancelar una invitación, que no lleva llave): invitar sin respuesta, cancelar e invitar otra vez es otra invitación, no la cancelada. Reintentar «Agregar» tras una respuesta perdida ya no duplica a la persona. (La regla cambió en el 9b: ver «Cómo quedó el paso 9b».)
12. **Aceptar otra vez** una invitación que ya acepté contesta la familia: tras un intento sin respuesta es «Ya eres parte de la familia». **Salir**: la confirmación dice lo que de verdad pasa (se van conmigo los registros donde soy la única persona con lugar y mis lugares en lista de espera para una persona; los demás se quedan y dejo de ver sus boletos), y de los boletos guardados en el teléfono se quitan ya los que tienen a alguien más (`OfflineTickets.leftFamily`; los que me pasaron por un enlace se quedan; uno que sí era mío vuelve con la lista de la API).
13. **Un mensaje retirado u oculto**: «Seguir viendo» ya lo soltaba (`not_found`); ahora también al abrirlo. Un enlace a un mensaje que ya no está dice «Este mensaje ya no está disponible» en lugar de un error, y abierto desde una lista vieja se queda lo de la lista con el mismo aviso, sin guardar su avance.

**Pendientes de la segunda ronda del 8b**

- En Debug, una dirección de la API escrita pero ilegible (`http:` de un `//` crudo) detiene la app con el motivo y cómo escribirla (`BuildSetting.requiredWebURL`); antes usaba producción en silencio. Un Release así no pasa `check_release.py`.
- Pruebas que faltaban: un paso viejo no mueve hacia atrás lo último que pasó en la compuerta; `--bundle` en Debug no revisa nada; un atajo cuya última etiqueta tiene dos o más dígitos no es dirección; el tope de `withDeadline` se suelta cuando gana la operación (su espera se inyecta). La revisión de sesión de `serviceReopened` salió: `load` ya la hace, y ninguna prueba podía distinguirlas; queda la prueba de que sin sesión no pide nada.
- `Packages/AmistadKit/Package.resolved`: el README lo avisa aparte, y `check_architecture.py` falla si fija algo más que lo de Linux (swift-crypto, swift-asn1), con sus casos en la autoprueba.
- Las reglas de los almacenes también ven `OutputStream`, `fopen`/`fwrite`, `URLCache` e iCloud (`NSUbiquitousKeyValueStore`, CloudKit), con sus casos.

**Correcciones de la revisión del PR #15**

1. **Lo de otra cuenta, solo con la hora del servidor** (arriba, punto 5): al arrancar se revisaba con la hora del teléfono antes de que contestara `staffMe`, y esa hora quedaba guardada. Ahora `OthersPendingViewModel` recibe solo la hora del servidor (`ServerClock.serverNow`), y la app lo vuelve a revisar cuando contesta `staffMe`.
2. **Las llaves de la familia, una para todas** (arriba, punto 11): una respuesta de cualquier mutación de la familia gasta la llave pendiente de otra acción.
3. **«¿Eres tú?» espera la vista previa con sesión** antes de abrir la confirmación (arriba, punto 10).
4. **El reloj mide contra el punto medio** de la petición (arriba, punto 5).
5. Un mensaje retirado abierto desde una lista vieja también dice que ya no está (arriba, punto 13), y el comentario de `recheck()` volvió a su lugar.
6. **Pruebas que faltaban**: un motivo de retención desconocido en el archivo (además se lee como no reconocido, no como «rechazado»); «Subir ahora» no borra la marca de «ya se mandó sin Entrada»; «el servidor no contestó a tiempo» cuenta como sin señal (`DoorText.Reach.decidedWithoutServer`); una retenida no se anota en la lista guardada; `staffMe` se mide con la hora del teléfono tal cual aunque se haya atrasado; la puerta no cuenta entradas guardadas con otro modo; una oferta ofrecida pero ya vencida no «vuelve»; y la misma acción de familia, con respuesta, lleva otra llave.

**Respuestas reales** (el backend local con un congreso de dos días, entrada por día, gratuito, con «Bebés» que no ocupan lugar; una servidora con Entrada solo mañana y otra en todo el evento), como pruebas de decodificación de cada operación que cambió: `StaffSubmitCheckins` (fuera de alcance, datos inválidos por escaneo, con su día y `serverTime`), `StaffMe` (`serverTime`), `StaffRoster` (`mode`, `totalCount`), `StaffSearch` (tres dígitos), `RegistrationQuote` (`blockedReason`, `maxPartySize`), `CancellationQuote` y `CancelRegistration` (`checked_in`), `FamilyInvitation` (con y sin sesión), `AcceptFamilyInvitation` (con su llave, la misma y otra vez), `LeaveFamily` (con su llave y la misma) y `Message` (`not_found`).

**El manifiesto**: cambian respecto de `main` `FamilyInvitation`, `RegistrationQuote`, `StaffMe`, `StaffRoster` y `StaffSubmitCheckins` (campos nuevos); ninguna se agrega ni se quita. Las mutaciones de familia mandan `Idempotency-Key` sin cambiar su texto. La API se sincroniza después («Lo que le falta a la API», «El manifiesto»).

**Lo que no se hizo, y por qué**

- Taquilla, cobros, totales, equipo y `staffEvent`: son del 9c, cuando la API fusione esos pasos.
- La regla de 24 h de las listas sigue con la hora del teléfono (abajo, «Límite conocido» del 7a): el 9a usa la del servidor para avisar del reloj y para lo de otra cuenta, como pide el encargo.

## Cómo quedó el paso 8c

Las versiones de todos los paquetes de las apps quedan fijas, no solo las directas. Ninguna versión cambió: se fijaron las que ya se resolvían.

- **`Apps/Package.resolved`**: la resolución que Xcode 27 escribió en la última corrida verde de `main` (48290102263), con sus 23 paquetes. Se reconstruyó del diff que esa corrida imprime: el artefacto no se pudo bajar desde la máquina de trabajo. Coincide paquete por paquete (versión, revisión y dirección) con el `workspace-state.json` de esa corrida, y las directas con `project.yml`.
- **Dónde la lee Xcode**: en el `Package.resolved` del paquete local. `scripts/copy_package_resolved.sh` (lo llama XcodeGen) la copia ahí cada vez que se genera el proyecto, en la Mac del dueño (donde se archiva lo que se publica) y en el CI; «Apps» y «Release para iPhone» compilan además con `-disableAutomaticPackageResolution`. Después de generar, git muestra ese archivo modificado: no se commitea (`check_architecture.py`, desde el 9a, pone el CI en rojo si fija algo más que lo de Linux).
- **La prueba** (corrida 48302251724): el paso de generar confirma la copia (`cmp`). Las dos apps compilan, en simulador y en Release, con la resolución automática apagada, y el único `Package.resolved` de las apps en el checkout es esa copia. Después de compilar, Xcode no la reescribió («sin cambios»). Lo que resolvió (`workspace-state.json`) es lo commiteado: «Las 23 versiones resueltas son las de Apps/Package.resolved.», en los dos trabajos. Ninguna corrida probó un pin distinto de lo que Xcode resolvería solo (eso pedía cambiar una versión).
- **La guarda**: `scripts/package_versions.py` compara `workspace-state.json` con `Apps/Package.resolved` y pone el CI en rojo si alguna versión o revisión difiere, si falta un paquete o si aparece otro. Así un cambio de versión transitiva es siempre un commit visible aunque Xcode dejara de respetar el archivo. Su autoprueba (en «Reglas») también corre el script de copia como proceso: copia en el CI y en la Mac, y sin `Apps/Package.resolved` no toca nada. En la Mac, antes de archivar: `python3 scripts/package_versions.py --check <DerivedData>/SourcePackages/workspace-state.json`.
- **Linux no cambia**: `Packages/AmistadKit/Package.resolved` commiteado sigue fijando solo swift-crypto y swift-asn1 (las mismas versiones que en la resolución de las apps).
- **Cómo se cambia una versión**: README, «Cambiar la versión de un paquete de las apps».

## Cómo quedó el paso 9b

Los pendientes de la revisión del 9a, y lo que cambió para las apps con el paso de dinero de la API (`0e55a27`, «Dinero: cancelaciones, reembolsos y conciliación»). La API no agregó campos para las apps: cambió lo que una misma llamada puede contestar. Ninguna operación del manifiesto cambia.

**Pendientes del 9a**

1. **Las llaves de familia, con dos reglas fijas** (`FamilyMutations`, ya sin `RetryKey`; corregido en las dos rondas de revisión del PR #17: las reglas que dependían de qué pantalla seguía abierta o de qué contestaba otra acción dejaban cruces, y un error que gastaba la llave de «Agregar» duplicaba a una persona). Ninguna regla mira pantallas ni respuestas de otras acciones, y las llaves van **por cuenta** (en memoria: las de una cuenta siguen ahí cuando vuelve a entrar; otra cuenta en el mismo teléfono no las gasta):
   - **«Agregar»** es la única acción que crea algo nuevo cada vez. Su llave va por sus datos exactos y **solo la gasta una respuesta con datos** (la persona agregada, la primera vez o la respuesta guardada). **Ningún error la gasta**: la API contesta mantenimiento, versión, límite o sesión antes de mirar la llave, así que esos códigos no dicen nada de un envío anterior (el caso probable de un despliegue: se pierde una respuesta y lo siguiente es mantenimiento), y cuando contesta un error no guarda nada. Reintentar con los mismos datos, desde la misma hoja o desde otra, repite la llave: un reintento nunca agrega dos veces a la misma persona. Con respuesta, agregar otra vez a alguien con los mismos datos es otra persona. Mientras un «Agregar» va en vuelo, otro con los mismos datos (de otra hoja) no se manda: espera el resultado del primero, el mismo para los dos, éxito o error.
   - **Las demás** (editar, quitar, invitar, cancelar una invitación, aceptar y salir) son inofensivas si se repiten; su riesgo es repetir una llave vieja y recibir una respuesta guardada que ya no es verdad (una invitación cancelada). Su llave va por acción, sujeto y datos (el sujeto es la persona; al aceptar y al salir, mi cuenta) y la gasta su propia respuesta (también un error con que la API dice que no lo hizo: sus datos, el permiso, `not_found`, o lo que decide antes de correr) o **el intento** (no la respuesta) de cualquier otra acción sobre el mismo sujeto, también la misma acción con otros datos. Cancelar una invitación no lleva llave, pero su intento cuenta: invitar y cancelar, aunque se pierdan las dos respuestas, e invitar otra vez es una invitación nueva. Salir, volver a entrar por invitación y salir otra vez; aceptar, salir y aceptar; o invitar, hacer hijo y adulto a esa persona e invitar: cada uno lleva llave nueva.
   - Reenviar exactamente lo mismo sin haber intentado otra cosa sobre ese sujeto repite la llave. Una petición en vuelo conserva la llave con que salió; su respuesta tardía solo gasta esa llave si todavía es la de su acción (no la de un intento posterior). Sin conexión, sin código, la sesión sin comprobar, `idempotency_in_progress`, `internal_error` o un código desconocido nunca gastan una llave.
   - **Límites conocidos, aceptados** (también en el comentario de `FamilyMutations`):
     - Las llaves viven en memoria: cerrar la app con un «Agregar» sin respuesta y volver a agregar a la misma persona al abrir manda llave nueva (al abrir, la familia se recarga y la persona ya se ve si se agregó).
     - Pasadas 24 h la API olvida la llave: un reintento tan tardío agrega otra vez.
     - «Agregar» sin respuesta y luego quitar o editar a esa persona y agregar otra con los datos originales: la llave se repite una vez (la API contesta lo guardado y no agrega a nadie); esa respuesta la gasta y el siguiente intento ya agrega.
     - Otro teléfono cancela la invitación (o hace hijo a la persona) mientras la mía quedó sin respuesta: el reintento repite la llave y comparte una vez un enlace que ya no sirve; esa respuesta gasta la llave y la pantalla se corrige al recargar.
     - Salir y volver a la misma familia no gasta las llaves de sus personas: invitar sin respuesta, salir, volver e invitar repite la llave (salir no cancela las invitaciones que hice; la repetida sigue siendo válida salvo el caso anterior).
2. **«Sí, soy yo» con sesión espera la vista previa de esa sesión** (la que dice cuántos de mis registros se comparten). Si no ha llegado, la confirmación no se abre: el botón se ve cargando y, si no viene en camino (la recarga falló), se vuelve a pedir; si falla, se dice («No pudimos revisar la invitación con tu cuenta…») con «Reintentar». Al llegar, sigue sola a la confirmación. La vista previa pedida con otra sesión (o sin ella) que llega tarde ya no se muestra.
3. **Lo de otra cuenta cuenta lo que esa cuenta guardó sin señal** (`OthersPendingViewModel`): la marca de su última actividad avanza también con la hora de cada entrada y cada cobro que dejó guardados (la del teléfono al guardarlos), y nunca va hacia atrás; el plazo de 30 días corre desde lo más reciente entre su última respuesta del servidor y su último guardado. Un reloj adelantado solo alarga el plazo; uno atrasado no lo acorta. Descartar sigue igual: solo con una hora del servidor medida en esta sesión de la app, nunca solo.
4. **Pruebas que faltaban**: en el escáner, una entrada decidida cuando el servidor no contestó a tiempo se guarda y se sube como sin señal (Q16); sin hora del servidor, lo que ya se ofrecía descartar deja de ofrecerse (N03); la cola manda lo que tardó el lote desde que salió y la hora del teléfono al recibirlo (N13).
5. **Lo que tarda una petición se mide con un reloj que no salta** (`ServerClock`): `staffMe` toma la marca con `mark()` al salir, y la cola mide cada lote con su propio reloj (`ScanQueue(elapsed:)`, `ContinuousClock`, inyectable). La diferencia se mide contra la hora del teléfono al recibir la respuesta menos la mitad de lo que tardó: un cambio de hora a media petición ya no se cuenta como lo que tardó, y la diferencia es la del reloj que se ve ahora.

**Lo que cambió con el dinero**

6. **Un registro que la iglesia canceló al cancelar su función.** Después del barrido del worker queda `cancelled`, con sus boletos anulados, `amountPaid` neto (0 si ya se devolvió todo o el reembolso en efectivo espera a entregarse) y `event.cancelled` en `false`. **El contrato no dice quién canceló un registro ni por qué** (la persona, el panel o la iglesia al cancelar la función; `Refund.reason` es texto libre y no hay reembolso sin pago), así que el detalle dice algo que es verdad en todos los casos: «Este registro se canceló y sus lugares quedaron libres. Si fue porque la iglesia canceló la función, lo que pagaste se te devuelve completo.» (con el evento cancelado: «La iglesia canceló el evento. Si tu registro seguía activo, lo que pagaste se te devuelve completo.»). Un registro cancelado, o de un evento cancelado, ya no muestra sus reglas de cancelación (su 50 %, «el anticipo no se devuelve»: lo que cancela la iglesia se devuelve completo), ni ofrece pagar, cancelar, boletos o Wallet. «Mis eventos» lo dice «Cancelado» sin nada que pagar; Inicio no lo toma como el próximo evento; `tickets` ya no trae su boleto, así que al guardar la lista deja de estar guardado, y abierto (anulado) no ofrece Wallet ni compartir. La notificación trae el texto de la API («Se canceló tu función de…; te devolvemos lo que hayas pagado») y lleva al registro (`registration_update` con su enlace). Lo que falta para decirlo exacto: «Lo que le falta a la API», 57 y 58.
7. **`payRegistration` contesta `HoldExpired` si la función o el evento se cancelaron** (con un `message` que lo dice), además de cuando venció. El detalle ya no dice «Venció el apartado»: «Ya no se puede pagar» con el `message` de la API, y no vuelve a ofrecer pagar; con el evento cancelado ni lo ofrece. Si el registro ya estaba cancelado, la API contesta «Venció el apartado. Empieza el registro de nuevo.»: el detalle vuelve a leer el registro y, cancelado, dice que se canceló (59). En el registro con un lugar ofrecido, «pasó a la siguiente familia» solo si al volver a leer el evento (`WaitlistEvent`, que omite las funciones canceladas) el evento y la función siguen en pie; si no (o si no se pudo leer), el `message` de la API.
8. **`cancellationQuote` de lo que la iglesia canceló da el 100 %**, aunque alguien ya haya entrado o el escalón diga otra cosa (respuesta real: 100 %, $250, con la entrada marcada). La app ya mostraba lo que contesta; no calcula ni oculta «Cancelar» por haber entrado. Lo único que suponía una retención eran las reglas del registro junto a uno cancelado (punto 6).
9. **El cobro en línea es solo con tarjeta** (Apple Pay cuenta como tarjeta): la hoja de Stripe ya tenía `allowsDelayedPaymentMethods = false`; ahora `check_architecture.py` falla si no lo tiene (también si solo está en un comentario), si cualquier archivo le asigna algo que no sea el literal `false` (también `= false` seguido de `= true` en la misma hoja, `toggle()` y un valor que sigue en el renglón siguiente, `= false` y abajo `|| x`; compararlo con `==` no cuenta, y la escritura por key path queda fuera de la regla), o si un texto entre comillas de las apps menciona OXXO, SPEI, transferencia, depósito o pago en tienda, con sus casos en la autoprueba.
10. **Servidores: cobrar en puerta lo que la iglesia canceló** contesta `not_payable` con saldo 0: «Se canceló; no debe nada.», y solo queda cerrar. Solo con saldo 0: `not_payable` con saldo (la API también lo contesta, por ejemplo, para un registro en lista de espera) dice «Este registro no recibe pagos.». Un cobro sin confirmar guardado para un registro así (también por la versión anterior) se resuelve al revisarlo como no cobrable, sin perder el aviso del intento: «El cobro que estaba sin confirmar no se registró: Se canceló; no debe nada. Si recibiste ese dinero, devuélvelo.». Sin respuesta, se queda guardado. Si la respuesta de un cobro dice que el registro quedó cancelado (`registrationStatus`), se dice que el cobro sí quedó y que después se canceló el registro, así que ese dinero se devuelve («Cancelado» en lugar de «Pagado»), y el registro sale de la lista guardada (`StoredRoster.paying`, como al aplicar cambios). Al repetir la llave, la API va a contestar el estado de hoy; mientras no lo haga, contesta el de cuando se cobró y se ve «Pagado» (60).

**Respuestas reales** (el backend local con una obra de dos funciones con tarjeta y efectivo, apartar para pagar después y 50 % hasta 24 h antes; la iglesia cancela la función del jueves, con un apartado de Ana y un registro de Bruno pagado en puerta y con su entrada, y cancela un concierto completo con otro apartado de Ana; antes y después del barrido del worker): `Registration` (antes del barrido, función cancelada con y sin pago, evento cancelado), `MyRegistrations`, `HomeMine`, `Ticket` (anulado) y `Tickets` (ya no lo trae), `PayRegistration` (función cancelada, evento cancelado, ya cancelado), `CancellationQuote` (100 % con la entrada marcada) y `StaffRecordPayment` (`not_payable` con saldo 0, función y evento), como pruebas.

**El manifiesto**: ninguna operación cambia.

**Lo que no se hizo, y por qué**

- Decir cuánto se devuelve y si ya se devolvió: las operaciones de la app no piden `refunds` (existe en el schema). Va con el 9c, si se decide cambiar el texto de `Registration`.
- Antes del barrido (segundos), y en un boleto guardado sin señal, la app no sabe que la función se canceló: el registro y el boleto no lo dicen (58). Pagar lo dice la API (punto 7), cancelar da el 100 % (punto 8) y el pase de Wallet lo anula la API.
- Una notificación `registration_update` que llega con la app abierta no recarga «Mis eventos»: al tocarla se abre el registro, que se lee al día.
- Taquilla, cobros, equipo, `staffEvent`, `staffPaymentByKey`, solicitudes de acceso y borrar la cuenta con Apple: 9c.

## Cómo quedó el paso 9c, parte Amistad

Las apps adoptan lo que la API estrenó con su paso de cuenta (`d2b76b1`, «Cuenta: revocar el token de Apple al borrarla, y menores de las apps») y con el motivo de cancelación (`ab4abe8`, «Registro: por qué se canceló»). Nada de esto le pidió cambios a la API. Taquilla, cobros, equipo y `staffEvent` van en la parte de Servidores del 9c.

**1. Borrar la cuenta con Apple** (la App Store pide revocar el token de «Iniciar sesión con Apple» al borrar la cuenta, regla 5.1.1(v))

- **Cuándo se pide.** Si la cuenta tiene Apple entre sus identidades (`AccountSession.linkedProviders`). `SupabaseAuthenticator` las lee de la sesión guardada: `identities` y `app_metadata` (`providers`, y `provider`, con la que se creó), lo mismo que la API lee del token. Cuenta Apple aunque esta vez se haya entrado con Google. Una cuenta solo de Google borra como antes, sin pedir nada a Apple; un token de desarrollo no tiene identidades.
- **Primero se sabe si se puede borrar.** Con el contrato de hoy solo se sabe intentando: `deleteMe` borra si puede. Antes de pedirle nada a Apple, la app pide `AccountDeletionCheck` (operación nueva, en Cuenta: mi persona, quién de mi familia tiene cuenta, y mis registros próximos con su estado, si su evento se canceló y quién tiene lugar). Con eso aplica una parte de la regla de la API (`activePlacesOfPerson` y `activeOfHousehold`), con sus mismos filtros: registros apartados, confirmados o en lista de espera, de eventos no cancelados que no han terminado (eso ya lo filtra `scope: upcoming` con la fecha de la API). Cuentan los registros donde tengo lugar y, si soy el último adulto con cuenta de una familia con más personas, todos los de la familia (`DeletionCheck.blockingRegistrations`).
  - Nunca es más estricta que la API: si dice que algo lo impide, la API también lo diría. Entonces se explica como `HasActiveRegistrations` («Tienes 1 registro en eventos que no han terminado…») y no se le pide nada a Apple.
  - Lo que no alcanza a ver lo dice la API después de Apple, como antes: un registro de otra familia en el que todavía tengo lugar (al salir de una familia, los de varias personas se quedan en ella) y los lugares en lista de espera (`WaitlistEntry` no dice si su evento se canceló o ya terminó). Solo en esos casos se confirma con Apple en balde. («Lo que le falta a la API», 61.)
  - La revisión es un ahorro, no un requisito: si falla sin conexión, sin sesión (o sin poder comprobarla), o con la app detenida por mantenimiento o por versión, se dice y no se pide nada a Apple (`deleteMe` tampoco podría); si falla por cualquier otra cosa, se sigue a Apple y la API decide (cierre del PR #18).
- **La confirmación.** `AccountViewModel.deleteAccount(confirmingWith:)` recibe la pieza de Apple detrás de un protocolo del dominio (`AppleReauthorizing`). La pantalla le da `AppleIDConfirmation` (en `Presentation/Views/`): una petición nueva de `ASAuthorizationAppleIDProvider`, sin nombre ni correo, con el `AuthorizationController` del entorno de SwiftUI, que sabe desde dónde presentar la hoja. Las pruebas usan una falsa que confirma, cancela o falla.
- **El Apple ID que confirma tiene que ser el de la cuenta** (cierre del PR #18): Apple dice cuál confirmó (`credential.user`) y se compara con el identificador de la identidad de Apple de la sesión (`AccountIdentities.isAppleAccount(_:)`). Si no coincide (un iPad de la familia, o alguien que entró con Google en un teléfono ajeno) o la sesión no lo trae, ese código no se manda, porque revocaría la autorización de otra persona y dejaría viva la de la cuenta: es como si Apple fallara («Ese no es el Apple ID de tu cuenta», con «Borrar de todos modos» y el aviso de Ajustes).
- **De dónde sale «esta cuenta tiene Apple»** (cierre del PR #18): `SupabaseAuthenticator` codifica el usuario de la sesión como lo guarda el SDK y el paquete lo lee (`AccountFeature.identities(ofSessionUser:)`, en `Data/SessionIdentities.swift`): los proveedores de `identities` y de `app_metadata`, y el identificador de Apple (`id` y `identity_data.sub` de su identidad). Las pruebas usan usuarios de GoTrue vueltos a escribir con el codificador de supabase-swift 2.55.8: solo Apple, solo Google, las dos, sin `identities`, otros proveedores y datos que no se entienden (que dan ninguna identidad, como sin sesión).
- **El código** (`AppleAuthorizationCode`; al describirlo no muestra el valor) va en una sola llamada a `deleteMe(appleAuthorizationCode:)` y vive solo en esa llamada. Ninguna propiedad lo guarda (una prueba lo revisa), no va al disco y la app no escribe bitácoras. Si `deleteMe` falla, el siguiente intento pide otra confirmación. Si la sesión cambia mientras la hoja de Apple está abierta, no se manda.
- **Cancelar la hoja de Apple** no borra nada ni se dice como error; se puede volver a intentar. **Si Apple falla o no está**: «No pudimos confirmar con Apple», con «Borrar de todos modos» (una vez, con esa sesión). Se borra sin código y el aviso de cuenta borrada agrega «Para quitarle a la app el acceso a tu Apple ID, ve a Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple.» (`SessionNotice.accountDeletedAppleAccessRemains`; la ruta de iOS 17 en adelante, `AppleSettings.signInWithApple`).
- «¿Borrar tu cuenta?» agrega «Te pediremos confirmar con Apple.» cuando aplica. Con registros activos la API se sigue negando (`HasActiveRegistrations`) y la app lo dice como antes.
- Las dos apps: «Mi cuenta» es la misma pantalla (`AccountScreen`), cada app con su `X-App`; la API revoca con el cliente de esa app. Para que una sola llave sirva a las dos, el dueño agrupa los identificadores en Apple («Antes de publicar», paso 17).

**2. Lo que se debe al pagar** (`PriceChanged.newBalanceDue`)

- `payRegistration` compara siempre `expectedBalanceDue` con lo que se debe ahora. Si cambió (el precio, o alguien pagó una parte en la puerta), no cobra y contesta `PriceChanged` con `newTotal` y `newBalanceDue`. La app mostraba `newTotal − amountPaid` con lo pagado que tenía y reintentaba con ese número para siempre.
- Ahora el detalle y el registro muestran y mandan `newBalanceDue`. Sin él (una API anterior), el total nuevo menos lo pagado del registro recién leído. El detalle vuelve a leer el registro siempre, para mostrar lo pagado de ahora, y dice «El precio cambió» o «Lo que debes cambió» según si cambió el total.
- Respuesta real: una cena de $1,000 con $400 pagados en la puerta. La app pide $1,000; la API contesta $600, la app dice «Ahora falta pagar $600» y el segundo intento manda $600 (la API abre el pago por $600).
- Si ya no falta nada (el precio bajó por debajo de lo pagado: `newBalanceDue` en 0), no hay «Pagar $0»: la app dice «Ya no falta nada por pagar…» y ofrece «Confirmar registro», que llama a `payRegistration` con 0 (la API lo confirma sin cobrar). Lo que dijo un `PriceChanged` no sobrevive a otra lectura del registro: se manda lo leído (cierre del PR #18).
- **Límite conocido**: si el precio cambió y además alguien pagó en la puerta, el aviso y el botón dicen lo que la API contestó (p. ej. $800), pero el detalle releído dice el total de antes y su «Por pagar» ($600): la API no guarda el precio nuevo hasta cobrarlo. Se cobra lo del aviso, que es lo correcto.

**3. Un boleto compartido que ya es mío** (`SharedTicket.mine`)

- Con sesión, la API dice si el boleto ya es mío (de mi familia, mi pase, o lo guardé de ese enlace); guardar uno mío no gasta el enlace. La app dice «Este boleto ya es tuyo: está en tus boletos.», lo muestra con su QR y «Ver mis boletos», y no ofrece guardarlo.
- Se quitó el rodeo: ya no busca el código entre mis boletos (`tickets(includePast: true)`) para saberlo. Al cerrar «Iniciar sesión» desde el enlace, se pide otra vez el enlace con la sesión.

**4. Lista de espera sin familia.** `joinWaitlist` contesta `WaitlistNotAvailable` con `no_family` (antes, un `not_found` genérico): «La lista de espera es por familia y tu cuenta todavía no tiene una. Pide ayuda en la iglesia para darla de alta.» Volver a intentar no cambia nada.

**5. «Quiero unirme»** (`requestToJoinGroup`)

- Desde las apps sin sesión, la API contesta `unauthenticated` (antes `validation_failed`). Si la sesión terminó con la hoja abierta, la hoja dice «Tu sesión terminó. Inicia sesión para mandar tu solicitud.» con «Iniciar sesión»: el detalle abre «Entrar» y, con la cuenta lista, vuelve a la confirmación (`GroupJoinViewModel.needsSignIn` y `signIn()`). Si la sesión sigue pero no se pudo comprobar, «No pudimos verificar tu sesión…» y se reintenta.
- El celular del perfil solo cuenta si cumple la regla única: uno guardado antes de la regla, la API ya no lo usa. Sin uno que sirva, se pide en la hoja (se manda con la solicitud y no se guarda en el perfil). Ya no se lleva a «Mi cuenta» a corregirlo: `GroupJoinSheet` ya no recibe esa pantalla.
- Si la API contesta `validation_failed` en `input.phone` (el perfil cambió entretanto), la capa de datos lo vuelve `JoinPhoneRejected` y el celular se pide ahí mismo, con el texto de la API.
- El nombre del perfil se manda hasta los 120 caracteres que acepta la API aquí (el perfil acepta 200), cortado entre letras.

**6. Una sola regla de celular:** `PhoneNumber` (`AmistadCore/Values/PhoneNumber.swift`; antes `ContactPhone`), la de la API (`isValidPhone`, en `common/util/phone.ts`).

- Recorta lo de alrededor como JavaScript; luego un `+` opcional solo al principio, dígitos y, como separadores, espacio, guion, punto y paréntesis; hasta 25 caracteres; de 10 a 15 dígitos.
- `PhoneNumber.isValid(_:)`, `PhoneNumber.trimmed(_:)` (lo que se manda) y `PhoneNumber.problem` (el texto de la API: «Escribe un celular válido (de 10 a 15 dígitos).»).
- La usan el perfil (`ProfileForm`: ahora acepta puntos; uno guardado que no la cumple, aunque traiga espacios alrededor, no impide guardar lo demás ni cuenta como cambio, igual que la API) y los grupos. Si la API no acepta un dato del perfil, el aviso va junto a su campo (`ProfileRejected`). Vive en `AmistadCore`, que usan las dos apps: la taquilla de Servidores la adopta en su parte.
- En Amistad no hay celular de invitado de un registro (registrarse desde la app pide cuenta); el único invitado con celular es el de la taquilla.

**8. Por qué se canceló un registro** (`Registration.cancellationReason`, `Registration.sessionCancelled`)

- El detalle dice lo que pasó: «Cancelaste este registro (tú o alguien de tu familia) y sus lugares quedaron libres.», «La iglesia canceló este registro y sus lugares quedaron libres.», «La iglesia canceló el evento y con él este registro. Lo que pagaste se te devuelve completo.» o «La iglesia canceló la función y con ella este registro. Lo que pagaste se te devuelve completo.». Sin motivo (cancelado antes de que la API lo guardara) o con uno que esta versión no conoce, el texto general del 9b.
- Con la función cancelada y el registro todavía vigente (el servicio de trabajos lo cancela segundos después):
  - el detalle dice «La iglesia canceló la función de este registro: ya no se usa ni se paga…» y no ofrece pagar, cancelar ni boletos, ni dice «Paga antes del…», «Por pagar» ni el reloj del apartado (lo mismo con el evento cancelado; cierre del PR #18);
  - «Mis eventos» dice «Función cancelada», sin «Falta pagar»; Inicio no lo toma como «Tu próximo evento»;
  - el boleto: `Ticket` no lo dice, así que un boleto de mi familia con función lee su registro al abrirse (`TicketViewModel(registrations:)`). Si la función se canceló, lo dice («La iglesia canceló esta función: este boleto ya no sirve para entrar.») y no ofrece Wallet ni compartir. Uno que me compartieron, o uno guardado sin señal, no lo sabe hasta que la API lo anula (58).
- `payRegistration` de un registro ya cancelado contesta un `message` verdadero («Este registro se canceló: ya no se paga.», o el de la función o el evento). Se quitó el rodeo del 9b (volver a leer el registro para no decir «Venció el apartado»): se muestra el `message` y el registro vuelve a cargar por `RegistrationChanges`.

**Respuestas reales** (la API `main` local, `ab4abe8`, con su servicio de trabajos y un Stripe local de mentira; datos inventados), como pruebas:

- Cuenta: `AccountDeletionCheck` (con un apartado y sin registros), `DeleteMe` con código (borrada, y negada por un apartado), `UpdateMe` (un tabulador por dentro rechazado con el texto de `PhoneNumber.problem`; con puntos, guardado).
- Saldo: `Registration` antes y después del pago en la puerta, `PayRegistration` con `PriceChanged` ($1,000 → $600) y con lo que se debe (el pago abierto por $600).
- Boletos y lista: `SharedTicket` (mío de mi familia, sin sesión, de otro, guardado por mí, mío ya guardado por otra cuenta), `ClaimSharedTicket` de uno mío (no gasta el enlace), `JoinWaitlist` sin familia.
- Grupos: `RequestToJoinGroup` sin sesión (`unauthenticated`), sin celular y con el del perfil de 7 dígitos (`validation_failed` en `input.phone`), con celular.
- Motivo: `Registration` cancelado por la persona y por el panel, `CancelRegistration`, `PayRegistration` de uno ya cancelado. Las del 9b se volvieron a pedir con las operaciones nuevas (la obra con una función cancelada, antes y después del barrido): `Registration`, `MyRegistrations`, `HomeMine`, `Ticket`, y además lo de antes del barrido (`sessionCancelled` con el registro vigente).

**El manifiesto**: 62 operaciones (antes 61). Nueva: `AccountDeletionCheck`. Cambian: `DeleteMe` (la variable `$appleAuthorizationCode`), `PayRegistration` (`newBalanceDue`, `cancellationReason`, `sessionCancelled`), `SharedTicket` (`mine`), `Registration`, `CreateRegistration` y `CancelRegistration` (`cancellationReason`, `sessionCancelled`), `MyRegistrations` y `HomeMine` (`sessionCancelled`). La API se sincroniza después.

**Pruebas**: cada corrección se quitó una por una (19 en total, de los siete puntos; 18 más en el cierre del PR #18) y con cada una falla alguna prueba.

**Lo que no se hizo, y por qué**

- Saber si se puede borrar sin intentarlo: el contrato no lo da; la revisión cubre lo que la app ve (61).
- Decir cuánto se devuelve de un registro cancelado (`refunds`): no se pidió; los textos dicen «se te devuelve completo» solo cuando lo canceló la iglesia.
- Lo que solo se comprueba en un teléfono (la hoja real de Apple, la revocación en Apple, la hoja de «Entrar» que reemplaza a «Quiero unirme»): en «Antes de publicar».

## Cómo quedó el paso 9c, parte Servidores

Servidores adopta lo que la API estrenó en sus dos pasos de Servidores (#13, el dinero en la puerta, y #14, el equipo y lo que la app baja; en `main` de `amistad-api` desde `a75cd71`, con el cierre del protocolo: toda respuesta de éxito a un reenvío trae el estado de hoy). Lo de Amistad del 9c va en su propia sección.

**A. Un cobro en puerta nunca queda en duda** (`PendingCharges`; reemplaza el plazo de 6 h del 7c)

1. **El protocolo del cobro sin confirmar.**
   - **Se reenvía lo mismo, byte por byte.** Antes de salir se guarda, con la llave, el texto exacto del `input` que se manda (`PendingCharge.sentInput`, JSON con las llaves ordenadas; `GraphQLStaffRepository.sentInput(for:)`). «Revisar» manda ese texto, no lo vuelve a armar: la API compara una huella de las variables tal como llegan, y un `null` contra un campo ausente o un espacio de más son otros datos, también si la app se actualizó entre los dos envíos. Un cobro que guardó la versión anterior (sin ese texto) se manda armado con lo guardado, como lo armaba ella.
   - **Sin plazo.** La llave queda con su cobro para siempre en el servidor: ya no existe «pasaron más de 6 horas» ni la revisión del reloj del teléfono.
   - **Lo que dice cada respuesta de un envío:**
     - éxito (`StaffBoxOfficeSold`, `StaffPaymentRecorded`) → cobró, con el estado de hoy: se borra lo guardado y se pone al día la lista (punto 3);
     - un rechazo tipado (`PaymentNotAccepted`, `EventFull`, `PriceChanged`…) → esa llave no cobró: se borra;
     - `permission_denied`, `not_found`, `validation_failed` → en el **primer** envío de la llave, no cobró (se borra: nada cobró antes con esa llave y la API no contesta eso después de guardar); en un **reenvío** siempre se pregunta por la llave antes de borrarlo (cuesta una llamada), también con un `validation_failed` sin `fields` de la entrada, que ni siquiera dice que no cobró;
     - lo que la API decide antes de correr (`unauthenticated`, `update_required`, `maintenance`, `rate_limited`, `unknown_operation`, `invalid_operation`, `feature_disabled`, `not_configured`) → en el primer envío, no cobró; en un reenvío no dice nada: queda;
     - `idempotency_conflict` → no dice nada del cobro: queda marcado (`keyConflict`, en disco), ya no se reenvía y se pregunta por la llave;
     - `busy`, `idempotency_in_progress`, `internal_error`, sin red o sin respuesta → no dice nada: queda, y «Revisar» vuelve a mandar lo mismo con la misma llave.
   - **Preguntar por la llave** (`staffPaymentByKey`, operación nueva; `ask` en `PendingCharges`):
     - un cobro con la operación y el registro del pendiente (en una venta, la operación y el monto) → cobró: se resuelve como si hubiera contestado la mutación; sin detalles (`limited`), «Cobrado» (punto 2);
     - otro cobro, o `idempotency_conflict` (esa llave cobró en el evento y no es de mi cuenta) → no es mi cobro y no dice nada de él: queda, marcado (`mismatch`), como «No se pudo confirmar» con sus datos para el panel, y solo sale con un descarte confirmado;
     - `null` (o `permission_denied`, que vale lo mismo) → no es definitivo todavía: se espera `PendingCharges.settle` (30 s: los 15 s del tope de la API y un margen) desde que terminó el envío que se acaba de hacer y se pregunta otra vez. Si sigue sin cobro, no cobró: «El cobro que estaba sin confirmar no se registró… Si recibiste el dinero, vuelve a cobrarlo» y se puede cobrar otra vez. La espera es inyectable (las pruebas no esperan);
     - cualquier otra cosa → queda.
   - Ningún camino borra un cobro guardado sin una respuesta que lo decida o un descarte confirmado, tampoco lo que guardó la versión anterior (con su marca de conflicto, se pregunta directo). `internal_error`, lo único que la API puede contestar después de guardar, conserva el pendiente también en el primer envío. Un cobro con mi llave que no es este (otra operación, otro registro u otro monto) nunca se da por mío. Los campos nuevos del archivo (`input`, `mismatch`) faltan en los de antes y se leen como `nil` / `false`.
   - **Desde el primer despliegue.** «La llave queda para siempre» vale desde el primer despliegue de la API (lo mismo dice la API): ni la API se ha desplegado ni la app se ha publicado, así que no existen cobros en puerta hechos con una API que no guardaba la llave (lo que el 9b cubría con el tope de 6 h). Decidido en la revisión del PR #19.
2. **`limited`.** Una respuesta (de la mutación o de la consulta) con `limited: true` es de una llave mía que cobró sobre un registro que mi Taquilla ya no cubre: se da por cobrado con «Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos.» y **nunca** se escribe en la lista guardada. Si el registro se canceló después, se dice también: «El cobro sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve.» (igual en una venta revisada cuyo registro se canceló: sin «Marcar entrada ahora» y sin los códigos anulados). En la taquilla, la venta se muestra sin personas ni «Marcar entrada ahora»; si solo se supo por la llave, empieza otra venta con ese aviso. Al cobrar, «Cobrado».
3. **Lo que regresa el cobro.** `staffRecordPayment` trae el registro como en la lista y sus boletos (sin `limited`): la lista guardada se pone al día con ese registro sin bajarla (`OfflineRosters.paid`), solo si ya estaba en ella (nunca agrega uno que puede ser de fuera de mi Entrada); uno que quedó cancelado o vencido sale (9b). La venta sigue entrando a la lista como en el 7c.
4. **`similarRecentSale`.** Si la venta trae una igual reciente, junto a lo vendido: «Hace poco se vendió algo igual (el …, por $…). Esta venta ya quedó: revisa que no se haya cobrado dos veces a las mismas personas.». No bloquea ni deshace nada. Como todo aviso de taquilla, sin nombres: a nombre de quién quedó la otra va aparte, como dato, si está en la lista guardada.
5. **Antes de cobrar.** `staffEvent` trae `doorMethods` y `doorPrices` (`kind` como enum): la taquilla los muestra antes de cotizar («Precios en puerta: General: $250 · Niños, de 3 a 12 años: $150») y ofrece solo efectivo o terminal de entre lo que el evento acepta en puerta; la cotización sigue decidiendo el precio y sus formas de pago. Cobrar a un registro ofrece solo esas formas (sin saberlas, las dos; la API decide); sin ninguna, «Este evento no acepta efectivo ni terminal en puerta: aquí no se le puede cobrar.» y no se cobra. `PaymentNotAccepted` con `method_not_allowed`: «Este evento no acepta esa forma de pago en puerta.».
6. **El folio de terminal** ya era obligatorio en la app (7c); los errores de la API llegan en `input.payment.reference` / `input.reference` y se muestran en su campo, con el mensaje de la API (único por evento, sin distinguir mayúsculas: «…agrégale una letra»). Una venta sin costo manda efectivo sin folio, aunque se haya elegido terminal.
7. **Buscar con solo Taquilla.** Sin Entrada no hay lista en el teléfono: la pantalla del evento ofrece «Buscar un registro para cobrar» y la lista busca en el servidor (`staffSearch`), con el aviso de que los resultados no traen boletos ni entradas. Vacío no se dice como «sin boleto». La lista trae `personId`, `totalCents`, `paidCents` y `payBy`: cobrar muestra «Total $500 · pagado $250» y ofrece cobrar solo una parte si la fecha límite de pago está por delante (en una lista guardada antes del 9c, que no lo dice, decide la API como antes).
8. **El celular en la taquilla**, con la regla única de la API (`PhoneNumber`, `AmistadCore`, de la parte de Amistad): antes de pedir el precio, un celular escrito que no la cumple se dice en su campo (`PhoneNumber.problem`) y no se manda nada; se manda recortado como lo recorta la API (`PhoneNumber.trimmed`). Si aun así la API lo rechaza, su error llega en `input.attendees.<i>.phone` y se muestra en su campo.

**B. Equipo**

9. **`staffSetPermissions` acepta el conjunto como llega.** El editor ya no revisa lo que no se tocó (mismo permiso, alcance y vencimiento): se manda como llegó, también vencido, de una función cancelada o sin vencimiento aunque mi Coordinación venza. Lo que se da o se cambia sigue pidiendo un vencimiento futuro, no después del de mi Coordinación; el error de la API llega en `input.permissions.<i>.expiresAt` y se muestra en su renglón.
10. **Solicitudes de acceso** (operaciones nuevas `StaffAccessRequests`, `StaffApproveAccessRequest`, `StaffRejectAccessRequest`). En la pantalla del equipo, con Coordinación: las pendientes, la más vieja primero, con qué pidió y cuándo. «Aprobar» abre el mismo editor con lo que pidió (o Entrada) dentro de mi alcance y hasta mi vencimiento, de 1 a 20 permisos; «Rechazar» pide confirmación. Sin llave de idempotencia: si al decidir ya no estaba pendiente (`AccessRequestNotPending`: la decidió otra persona, se canceló o se perdió la respuesta de este mismo intento), se dice cómo quedó y se vuelven a leer el equipo y las solicitudes; también después de aprobar (aprobar puede cerrar otras de la misma persona). `not_found` (no es de un evento que coordino, o mi Coordinación terminó) y `permission_denied` (es la mía) cierran con su texto y vuelven a leer; `validation_failed` en `input.requestId` (quien pidió ya no tiene cuenta) también; con `hasAccount: false` solo se ofrece rechazar. Borrar la cuenta cancela sus solicitudes (respuesta real).
11. **`staffEvent`** reemplaza los días de `staffAssignments` en la pantalla del evento, la taquilla, el escáner y el equipo: una consulta con todos los días y funciones de mi alcance (también las canceladas). **`staffMe.events[].cancelled`**: «Mis eventos» marca «Cancelado» y la pantalla del evento lo dice antes de que lleguen sus detalles; no se escanea, no se vende ni se cobra (`StaffEvent.canCollect` es `false`; la taquilla y el cobro abiertos se cierran con «La iglesia canceló este evento…»). La lista se puede ver y un cobro sin confirmar se sigue revisando.

**C. La lista de la puerta**

12. **`removed` y `fullSyncRequired`** (`OfflineRosters`, `StoredRoster.applying`).
    - `fullSyncRequired: true` → de esa respuesta no se aplica nada y `since` no avanza; se baja completa y la nueva **reemplaza** a la guardada al terminar. Mientras tanto la guardada sigue sirviendo (también para escanear sin red): si la bajada falla, se queda entera en el teléfono, la lista dice que está pendiente de renovarse («La lista guardada sigue sirviendo, pero el servidor pidió bajarla completa otra vez…», donde se dice el estado de la sincronización; `OfflineRosters.needsRenewal`) y cada sincronización la vuelve a bajar completa hasta lograrlo. Lo mismo cuando la pide `staffMe` con otros permisos de Entrada. (Corregido en la revisión del PR #19: antes se borraba la guardada antes de bajar la nueva, y si la bajada fallaba la puerta se quedaba sin lista.)
    - `false` → se aplican los registros y **después** `removed`. Cada salida guarda su motivo y las huellas de sus boletos, y la puerta dice por qué ese boleto ya no pasa, sin red: «Este registro se canceló.», «Este registro venció sin pagarse.», «Este registro se cambió a una función que no te toca.». Un `registrationId` que el teléfono no tenía se guarda solo con su motivo; la misma salida repetida no cambia nada; si vuelve en los registros, vale el registro y su salida se borra.
    - **El margen de 70 s** (`OfflineRosters.settleAfterFull`): la API sigue diciendo `fullSyncRequired` 60 s después de un cambio de permisos. Durante 70 s después de una bajada completa, ese aviso se ignora (se queda la lista recién bajada, sin aplicar nada de esa respuesta, y el `since` no avanza); una actualización sin el aviso sí se aplica. Pasado el margen, el aviso vuelve a bajarla completa. Así no se baja dos veces seguidas por el mismo cambio y nunca se pierde una actualización.
    - **Mis permisos de Entrada en `staffMe`**: la lista guarda la huella de los permisos con que se bajó (los ids de mis permisos de Entrada vigentes); si la de `staffMe` es otra, la siguiente sincronización la baja completa. Una lista guardada antes del 9c no tiene huella y no se baja por esto (lo dice la API).
    - `permission_denied` sigue siendo «ya no tengo Entrada». **Nada de esto toca la cola de escaneos**: la lista guardada y la cola son cosas distintas (prueba: dos entradas pendientes siguen igual después de una salida y una bajada completa).
13. **Escaneos.** `duplicate` contra una entrada **posterior** (la API ya no reemplaza si mi Entrada se dio después de la hora del escaneo): «Ya tenía otra entrada registrada a las …, con …; se queda esa.». `permission_denied` de quien no tiene ni tuvo Entrada sigue reteniendo las entradas, con «Tu permiso de Entrada ya no está vigente (venció, se quitó o no alcanza este evento). Pide a Coordinación que te lo dé y se suben solas.».

**Respuestas reales** (el backend local en `2914016`, el mismo árbol que `main` en `a75cd71`: una obra con dos funciones, efectivo, terminal y tarjeta, precio de niño y apartar para pagar después; un concierto que se cancela; una obra sin terminal; Servidores con Entrada, Taquilla y Coordinación): `StaffEvent` (con formas de pago y precios, sin terminal, cancelado), `StaffAssignments` (con lo de la puerta), `StaffMe` (un evento cancelado), `StaffRoster` (completa, con `removed` de un cancelado y de uno que se movió de función, y `fullSyncRequired` al ampliar la Entrada), `StaffSearch` (solo Taquilla), `StaffBoxOfficeSale` (vendida, una igual enseguida con `similarRecentSale`, el reenvío sin Taquilla con `limited`, el folio repetido en minúsculas), `StaffRecordPayment` (cobrado con registro y boletos, `limited`, otra vez la llave con otros datos, una forma de pago que no se acepta en puerta, `method_not_allowed`), `StaffPaymentByKey` (venta, pago, los dos con `limited`, ninguno y la llave de otra cuenta), las solicitudes (pendientes, aprobada, aprobada hasta mi vencimiento, sin permisos, después de mi vencimiento, ya decidida, de una cuenta borrada, no encontrada) y `StaffSetPermissions` (el conjunto igual).

**El manifiesto**: cinco operaciones nuevas (`StaffEvent`, `StaffPaymentByKey`, `StaffAccessRequests`, `StaffApproveAccessRequest`, `StaffRejectAccessRequest`) y seis que cambian (`StaffMe`: `cancelled`; `StaffAssignments`: `doorMethods`, `doorPrices`; `StaffRoster`: `removed`, `fullSyncRequired` y lo nuevo del registro; `StaffSearch`: `totalCents`, `paidCents`, `payBy`, `personId`; `StaffBoxOfficeSale`: `limited`, `similarRecentSale` y lo nuevo del registro; `StaffRecordPayment`: `limited`, `registration`, `tickets`). La API se sincroniza al final, con el manifiesto de las dos partes.

**Lo que no se hizo, y por qué**

- Buscar personas que todavía no están en el equipo: la API no lo tiene (53); se suman por su solicitud.
- La pantalla del registro abierto desde una búsqueda con solo Taquilla no se vuelve a leer después de cobrarle (no hay lista guardada); el cobro dice cómo quedó.

## Plan

1. **Pasar el código actual a esta estructura** (hecho; ver «Cómo quedó el paso 1»), sin cambiar lo que hace: separar `AmistadCore` de `AmistadAPI`, crear los módulos de Inicio, Avisos, Eventos, Mensajes, Grupos y Cuenta, el `AppContainer`, las rutas y el script de reglas. Compilar con Xcode 27 (hecho).
2. **Sesión real** con Supabase, «Iniciar sesión con Apple» y Google, y completar el perfil (hecho; ver «Cómo quedó el paso 2»).
3. **Eventos completos**, en tres partes:
   - **3a. Detalle de evento y registro, sin tarjeta** (hecho; ver «Cómo quedó el paso 3a»): el detalle según las reglas del evento; registrarme a mí y a mi familia en eventos gratuitos o que se apartan para pagar en la iglesia; «Mis eventos», el detalle de mi registro y cancelarlo.
   - **3b. Pago con tarjeta** (hecho; ver «Cómo quedó el paso 3b»): Stripe con Apple Pay preparado, pagar el total o el anticipo de un apartado, el saldo de un apartado y reintentar el cobro (`payRegistration`).
   - **3c. Boletos y billetera** (hecho; ver «Cómo quedó el paso 3c»): boletos sin señal, compartirlos, el pase de la billetera, la lista de espera y «Agendar».
4. **Mensajes:** reproductor y «Seguir viendo» (hecho; ver «Cómo quedó el paso 4»).
5. **Grupos:** detalle y «Quiero unirme» (hecho; ver «Cómo quedó el paso 5»).
6. **Familia** (hecho; ver «Cómo quedó el paso 6»).
7. **Servidores**, en tres partes:
   - **7a. La base y la lista sin red** (hecho; ver «Cómo quedó el paso 7a»): la entrada con mis permisos, «Hoy», mis eventos, un evento según mis permisos, la lista de asistentes guardada y buscar en ella.
   - **7b. Escanear**, con y sin señal (hecho; ver «Cómo quedó el paso 7b»): el escáner, las firmas de los boletos, marcar entradas (también a mano) y las credenciales de la primera llegada, la cola de lo marcado sin señal y su subida.
   - **7c. Taquilla, totales y equipo** (hecho; ver «Cómo quedó el paso 7c»): vender y cobrar en puerta (solo con red, sin doble cobro), los totales del evento y los permisos del equipo.

8. **Cierre**, en tres partes:
   - **8a. Lo que ve la gente** (hecho; ver «Cómo quedó el paso 8a»): «Actualiza la app» y mantenimiento, el idioma, los errores, los avisos, la accesibilidad y lo pendiente de otra cuenta.
   - **8b. El proyecto y la App Store** (hecho; ver «Cómo quedó el paso 8b»): privacidad, llaves por configuración, Release en el CI, versiones fijas y el documento al día.
   - **8c. Versiones fijas de todos los paquetes** (hecho; ver «Cómo quedó el paso 8c»): las 23, también las transitivas, en `Apps/Package.resolved`.

9. **Adoptar lo nuevo de la API**, en tres partes:
   - **9a. Entradas, registro, familia y mensajes** (hecho; ver «Cómo quedó el paso 9a»).
   - **9b. Los pendientes del 9a y lo que cambió con el dinero** (hecho; ver «Cómo quedó el paso 9b»).
   - **9c. Taquilla, cobros, equipo, `staffEvent` y borrar la cuenta con Apple** (hecho, en dos partes; ver «Cómo quedó el paso 9c, parte Amistad» y «Cómo quedó el paso 9c, parte Servidores»).

Los ocho pasos del plan original están cerrados. Lo que le falta a la API está en «Lo que le falta a la API»; lo que queda para publicar, en «Antes de publicar».

## Lo que le falta a la API

Una sola lista, sin repetidos (paso 8b): lo que cada paso fue encontrando y la auditoría del cierre. Se revisó contra el schema de `main` de `amistad-api` al escribirla; lo ya resuelto salió (la `Idempotency-Key` opcional en la familia, aceptar otra vez una invitación propia, el nombre del perfil al aceptar; y, con el paso de registro de la API, que `EventSession.available` respete el cupo total del evento y que el schema nombre la razón `not_active` de `CancellationNotAllowed`) y lo que cambió está dicho como queda. Cada sección «Cómo quedó el paso N» apunta aquí.

En el 9c (sus dos partes) se revisó contra el schema de `main` de `amistad-api` (`a75cd71`: el paso de cuenta, el motivo de cancelación, la taquilla y el equipo) y salieron 8, 9, 17, 19, 28 a 30, 37, 39 a 41, 44 a 52, 57, 59 y 60; el 53 se redujo a buscar personas, el 58 al boleto, y entraron 61 a 63. **Desde el 9c los números no se reusan**: lo que sale deja su hueco (el texto fuente lo anota en un comentario), así que las citas de este documento siguen apuntando a lo mismo. Antes del 9c sí se renumeró (en el 9a, con las referencias al día; en el 9b se reusó el 57): una cita de un paso anterior al 9a o al 9b es a la numeración de su momento.

En el 9b se revisó contra el schema con el paso de dinero de la API: salió el antiguo 57 (ninguna mutación de cobro lanza `feature_disabled` ni `not_configured` después de guardar: ahora es regla de la API para toda mutación idempotente, «solo salen antes de guardar nada») y entraron 57 a 60, de lo que cancela la iglesia (el 60, en la revisión del PR #17). Lo demás de pagos, taquilla y equipo sigue (`staffPaymentByKey` y `staffEvent` todavía no están en `main`).

En el 9a se volvió a revisar contra el schema y salió lo que los pasos de la API ya resolvieron y las apps ya usan: que `createRegistration` con un lugar ofrecido compare a los asistentes con los lugares (`PartyTooLarge` de la oferta), la oferta que se perdía al vencer el apartado (ahora vuelve; queda el punto 16), la hora del servidor (`serverTime` en `staffMe` y en el lote), cuántos registros trae la lista (`totalCount`), el aviso de una solicitud de acceso rechazada, el lote entero rechazado por un permiso que venció (ahora `out_of_scope` por escaneo, con 72 h de gracia), el lote entero rechazado por un escaneo inválido (ahora `invalid` por escaneo), el modo de cada entrada de la lista (`mode`) y el `dayId` del teléfono con la hora corregida (ahora el día lo decide el servidor). La numeración cambió: las referencias de este documento ya van con la nueva.

**El manifiesto**

Las apps registran 67 operaciones (`trusted-documents/apps-ios.json`). La API `main` ya tiene las 61 del 9b; le faltan las del 9c. **Nuevas (6):** `AccountDeletionCheck` (Amistad), `StaffEvent`, `StaffPaymentByKey`, `StaffAccessRequests`, `StaffApproveAccessRequest` y `StaffRejectAccessRequest` (Servidores). **Cambian de texto (14):** `DeleteMe`, `PayRegistration`, `SharedTicket`, `Registration`, `CreateRegistration`, `CancelRegistration`, `MyRegistrations` y `HomeMine` (Amistad); `StaffMe`, `StaffAssignments`, `StaffRoster`, `StaffSearch`, `StaffBoxOfficeSale` y `StaffRecordPayment` (Servidores). Se sincroniza una sola vez, después de los pasos de las apps, y va desplegado antes de publicar («Antes de publicar», paso 18).

**Eventos y registro**

1. El evento no dice si ya estoy registrado: la barra lo busca en mis registros próximos.
2. `registrationQuote` no marca a quien ya tiene lugar: la app lo calcula con mis registros.
3. `AlreadyRegistered.registrationId` puede venir `null`. La API sí dice quién ya tiene lugar (`AlreadyRegistered.personId`); lo que falta es de la app: sus operaciones de taquilla no lo piden.
4. `EventNotOpen` junta evento cancelado, función cancelada o empezada, sin precio vigente y fuera de fechas: solo el texto los distingue.
5. `EventFull` no dice cuántos lugares quedan: la app vuelve a cotizar para saberlo.
6. `Registration` no trae la hora de la función mientras no tiene boletos.

**Pago con tarjeta**

7. La llave publicable de Stripe no viaja en `config`: va en la app, como llave de compilación.

<!-- 8 y 9: resueltos en el 9c; los números no se reusan. -->

10. Una llave repetida contesta el registro como está ahora, no como quedó entonces.
11. `Payment.status` no distingue un cobro en proceso en Stripe de uno sin intentar (los dos `pending`).
12. No hay aviso a la app cuando el webhook confirma un pago: la app pregunta.

**Boletos y lista de espera**

13. `WaitlistEntry` no trae su evento ni su función, solo `eventId`.
14. `waitlistEntries` solo trae las vigentes: una oferta vencida desaparece.
15. `Ticket` no dice si quien lo ve puede compartirlo.
16. `HoldExpired` no dice si la oferta de la lista de espera volvió (la API la devuelve si el registro que nació de ella vence sin pagarse y seguía vigente): la app vuelve a pedir la lista.

<!-- 17: resuelto en el 9c; los números no se reusan. -->

18. `shareTicket` crea un enlace vivo por llamada, sin forma de listarlos ni cancelarlos.

**Mensajes**

20. El avance de reproducción no se guarda en la cuenta: «Seguir viendo» es solo de este teléfono.
21. `Message` no dice a qué serie pertenece.
22. No hay enlaces públicos (`PublicLinksService`) a mensajes, series ni grupos.
23. `views` llega como `Float`.
24. `live.youtubeVideoId` es manual e `isLive` va por horario: no dice si el id es el de la transmisión actual.
25. No hay `messages(ids:)`: «Seguir viendo» pide los videos de uno en uno.

**Grupos**

26. Una lista de zonas: hoy salen de los grupos que ya llegaron.
27. «Mis grupos» y el estado de mis solicitudes.

<!-- 28, 29 y 30: resueltos en el 9c; los números no se reusan. -->

31. El teléfono o contacto de quien dirige un grupo, y cada cuánto se reúne.

**Familia**

32. `familyInvitation` no distingue vencida, cancelada o usada (`null` para todo).
33. `HasActiveRegistrations` solo da ids: para nombrar los eventos la app pide mis registros próximos.
34. `AlreadyRegistered` al aceptar da un registro que puede ser de cualquiera de las dos familias.
35. Las mutaciones que devuelven `FamilyMember` o `Family` no dicen cuál soy yo (`isMe`).
36. Al salir, se van conmigo solo los registros donde la única persona con lugar soy yo: uno con más personas se queda en la familia aunque yo tenga lugar, y no se puede mover ni dividir.

**Cuenta**

38. `deleteMe` se niega con registros activos: si las reglas del evento no dejan cancelar, la persona no puede borrar su cuenta desde la app (decisión del dueño, en «Antes de publicar»).

**Servidores: escanear**

42. La API cree la hora del teléfono dentro de su rango.
43. Un resultado propio para «fuera de tu alcance» en la taquilla (en las entradas ya llega `out_of_scope`).

**Servidores: taquilla y equipo**

53. Buscar personas desde Servidores (las solicitudes de acceso, resueltas en el 9c: se suma a quien pidió).

**Inicio**

54. Tipos de grupo con color, «Invita», las tarjetas de «Conoce Amistad» y la serie actual (lo que pide el Inicio nuevo).

**Configuración**

55. `texts.privacyUrl` y `texts.termsUrl` nacen en `null`: desde el 8b la app muestra su propio aviso (`AMISTAD_PRIVACY_URL`) mientras el panel no los llene, así que ya no bloquea; queda llenarlos o confirmar la dirección de la app («Antes de publicar»).
56. Las reglas de versión sembradas traen `storeUrl` vacío: «Actualiza la app» sale sin botón a la tienda (con el texto de dónde buscarla) hasta que el panel lo llene o la app tenga su llave (`AMISTAD_STORE_URL_*`).

**Lo que cancela la iglesia**

58. `Ticket` no dice que su función se canceló (`Registration.sessionCancelled` sí, desde el 9c): un boleto de mi familia lee su registro al abrirse; uno que me compartieron, o uno guardado sin señal, no lo sabe hasta que la API lo anula.

**Cuenta (9c)**

61. No hay forma de saber, sin borrar, si `deleteMe` se negaría: la app revisa lo que ve (`AccountDeletionCheck`), y los lugares en lista de espera o un registro de otra familia donde todavía tengo lugar solo los dice `deleteMe` al intentarlo, después de confirmar con Apple.

**Servidores (9c)**

62. `staffSearch` no marca que un resultado vino sin boletos ni entradas por mi permiso (como `limited` en los cobros): la app lo sabe porque no tengo Entrada.
63. `fullSyncRequired` no dice si es el margen de un cambio que ya bajé o un cambio nuevo: durante los 70 s después de una bajada completa la app lo ignora, así que un cambio de permisos nuevo en esos segundos se baja al pasar el margen (o antes, si `staffMe` ya trae la huella nueva).

Lo que era de la app y no de la API salió de la lista: `waitlistOfferHours` (la app usa `offerExpiresAt`) y que `update_required` traiga la tienda y el mensaje del panel (la app ya los lee, 8a).

## Antes de publicar

Una lista que se puede seguir sin leer el resto. Nada de esto va al repositorio con valores reales; los pasos con detalle están en el README.

**Lo que el dueño hace, en orden**

1. **Equipo de firma.** Copiar `Config/Local.example.xcconfig` como `Config/Local.xcconfig` (no se commitea) y poner `DEVELOPMENT_TEAM` (el «Team ID» de la cuenta de Apple Developer). Sin él, el simulador funciona igual.
2. **Llaves**, en ese mismo `Config/Local.xcconfig`, reemplazando los valores del ejemplo (un valor con `<…>` cuenta como que falta, en Debug y en Release):
   - `SUPABASE_URL` y `SUPABASE_ANON_KEY` (las dos apps; la llave pública `anon` o `sb_publishable_…`, nunca la de servicio: Release la rechaza);
   - `STRIPE_PUBLISHABLE_KEY` (Amistad; la publicable `pk_live_…` de la misma cuenta de Stripe que usa la API, nunca la secreta).
   Las direcciones de la API, del sitio, del aviso de privacidad y de la tienda están en `Config/Shared.xcconfig` (commiteado). **Toda dirección se escribe `https:/$()/…`**: en un `.xcconfig`, `//` empieza un comentario y corta el valor en `https:`. **Release no compila si falta una llave que la app necesita, si trae la del ejemplo o si una dirección no es `https` con su servidor**: el error dice cuál y dónde va (`scripts/check_release.py`).
3. **Firebase y APNs.** Una app de iOS por identificador (`org.somosamistad.amistad`, `org.somosamistad.servidores`) en Firebase; la llave de APNs (`.p8`) de la cuenta de Apple subida a Firebase; el `GoogleService-Info.plist` de cada app en `Apps/Amistad/Resources/` y `Apps/Servidores/Resources/` (no se commitea). **Después de ponerlos, volver a correr `xcodegen generate`**: XcodeGen solo incluye lo que había al generar el proyecto. Release no compila sin el plist, con el de la otra app, ni si no quedó dentro de la app (la fase «Revisar lo que va dentro», al final de la compilación).
4. **Supabase Auth.** El proveedor de Apple con los dos identificadores (`org.somosamistad.amistad,org.somosamistad.servidores`); el cliente OAuth de Google (tipo *Aplicación web*, redirección `https://<proyecto>.supabase.co/auth/v1/callback`); las direcciones de regreso `org.somosamistad.amistad://auth-callback` y `org.somosamistad.servidores://auth-callback`. En la cuenta de Apple, *Sign in with Apple* en los dos identificadores.
5. **Stripe** (solo Amistad). La tarjeta como método de pago en la cuenta. El regreso de 3-D Secure (`org.somosamistad.amistad://stripe-redirect`) ya lo declara la app.
6. **Apple Pay** (opcional). Merchant ID y su certificado en Stripe, la capacidad en el identificador de Amistad, `APPLE_PAY_MERCHANT_ID` en `Config/Local.xcconfig` y el permiso `com.apple.developer.in-app-payments` en `project.yml`.
7. **Dominios asociados** (las dos apps). *Associated Domains* en los dos identificadores, `applinks:somosamistad.org` en los permisos de cada target (`project.yml`) y el `apple-app-site-association` del sitio con las rutas de cada app (las de Amistad, y `/servidores` y `/servidores/eventos/*` con el identificador de Servidores). Sin esto, un enlace del sitio (una invitación a la familia, un boleto compartido) se abre en el navegador.
8. **El icono de cada app.** Un PNG de 1024×1024, sin transparencia, llamado `AppIcon-1024.png`, en `Apps/Amistad/Resources/Assets.xcassets/AppIcon.appiconset/` y en `Apps/Servidores/Resources/Assets.xcassets/AppIcon.appiconset/` (su `Contents.json` ya lo nombra: solo falta el archivo). **Sin él la tienda no acepta la app.** También las fuentes de la marca (README, «Lo que falta»).
9. **El aviso de privacidad, publicado.** Las dos apps lo muestran al entrar y en «Más» (Amistad) o «Mi cuenta» (Servidores): el del panel (`texts.privacyUrl`) si lo llena, si no `https://somosamistad.org/privacidad` (`AMISTAD_PRIVACY_URL` en `Config/Shared.xcconfig`, escrita `https:/$()/…` como toda dirección: con `//` tal cual el valor queda en `https:` y Release no compila). **Confirmar esa dirección** (o cambiarla) y que la página exista y diga lo de la tabla de «Privacidad». Términos: si hay, `AMISTAD_TERMS_URL` o el panel; vacío, no se pintan.
10. **Versión.** `MARKETING_VERSION` y `CURRENT_PROJECT_VERSION` en `project.yml` (cada subida lleva un `CURRENT_PROJECT_VERSION` mayor); la mínima y la recomendada de cada app, en el panel (las usa «Actualiza la app»).
11. **`aps-environment`.** Los permisos dicen `development`; al exportar para la tienda, el perfil de distribución lo pasa a `production`. Revisar que ese perfil tenga *Push Notifications*.
12. **Las apps en App Store Connect**, una por identificador: nombre, idioma principal (español), SKU, categoría, descripción y dirección de soporte; **la dirección del aviso de privacidad en su ficha** (la misma del paso 9); capturas de iPhone (las medidas que pida App Store Connect para iPhone); y la **clasificación por edad** (el cuestionario: sin contenido para adultos; la app maneja datos de menores dentro de la familia). Cuando tengan su ficha, su página va en el `storeUrl` de cada regla de versión del panel (las sembradas lo traen vacío) o en `AMISTAD_STORE_URL_AMISTAD` y `AMISTAD_STORE_URL_SERVIDORES` (`Config/Shared.xcconfig`); sin ninguna, «Actualiza la app» dice dónde buscarla, sin botón.
13. **El cuestionario de privacidad** de App Store Connect, en las dos apps: la tabla de «Privacidad», más **la decisión de si se declara «creencias religiosas»** (información sensible).
14. **Compilar, archivar y subir**, desde una Mac: `xcodegen generate`, abrir `Amistad.xcodeproj`, elegir el esquema (Amistad o Servidores) y el destino *Any iOS Device*, *Product → Archive*, y en el organizador *Distribute App → App Store Connect → Upload*. La compilación es Release: si algo de los pasos 2 y 3 falta, se detiene y dice qué. Antes de subir, `python3 scripts/package_versions.py --check <DerivedData>/SourcePackages/workspace-state.json` (paso 19): **si falla, no subas**. Luego, en App Store Connect, probarla en TestFlight y mandarla a revisión.
15. **Cómo entra quien revisa en Apple.** Las apps solo entran con Apple o con Google: crear **una cuenta de Google para la revisión**, entrar con ella una vez en cada app (para que exista en la API), darle **permisos de Servidores (Entrada y Taquilla) en un evento de demostración** con registros y boletos (desde el panel), y poner el correo y la contraseña de esa cuenta en las notas de revisión de las dos apps, con cómo llegar a lo que se revisa (Amistad: un evento, su registro y los boletos; Servidores: la lista, el escáner que lee los QR de los boletos y que sin permisos la app pide acceso).
16. **Servidores en la tienda.** Es para el equipo de la iglesia: distribución **no listada** (*Unlisted App Distribution*, se pide a Apple) o solo **TestFlight**.
17. **Borrar la cuenta.** La tienda pide que se pueda borrar desde la app y que se revoque el token de «Iniciar sesión con Apple». Desde el 9c la app confirma con Apple antes de borrar y la API revoca el token con ese código. Lo que hace el dueño:
    - **En Apple Developer** (Certificates, Identifiers & Profiles → Identifiers), **agrupar el identificador de Servidores con el de Amistad en «Sign in with Apple»** (Amistad como App ID primario, Servidores agrupado con él) y crear la llave (Keys) de «Sign in with Apple» para ese App ID primario: así **una sola llave sirve a las dos apps** (`APPLE_TEAM_ID`, `APPLE_KEY_ID` y `APPLE_PRIVATE_KEY` en la API y en su servicio de trabajos; README de la API, «Desplegar»). Sin agruparlos, borrar desde Servidores no revoca el token.
    - **Probar con Apple real**, en las dos apps: entrar con Apple, borrar la cuenta confirmando con Apple y comprobar que la app desaparece de Ajustes → [tu nombre] → Inicio de sesión y seguridad → «Iniciar sesión con Apple» (iOS 17 en adelante). También cancelar la hoja de Apple (no se borra nada), una cuenta que entró con Google pero también tiene Apple, y confirmar con otro Apple ID (no se manda el código: «Ese no es el Apple ID de tu cuenta»).
    - La API se sigue negando mientras haya registros activos («Lo que le falta a la API», 38): **qué hacer con ellos lo decide el dueño.**
18. **El panel y la API.** Para la taquilla, cada evento que venda en puerta necesita un precio de taquilla vigente (canal `box_office`) y efectivo o terminal entre sus formas de pago; los permisos de Servidores se dan desde el panel (Coordinación, solo desde ahí). Apple Wallet: el certificado del Pass Type ID en la API (`APPLE_WALLET_*`). La API acepta tokens `dev:<uuid>` solo con `AUTH_DEV_TOKENS=true`, para desarrollo; en producción, nunca. **Antes de publicar, el manifiesto de esta versión (`trusted-documents/apps-ios.json`, 62 operaciones) va desplegado en la API**: hoy a la API le faltan las nueve del 9c, parte Amistad («Lo que le falta a la API», «El manifiesto»).
19. **Las versiones de los paquetes** (paso 8c). Las 23 están fijas en `Apps/Package.resolved`. `xcodegen generate` la copia a `Packages/AmistadKit/Package.resolved` (ahí lee Xcode 27 la resolución de las apps), así que lo que archivas en tu Mac lleva esas versiones; el CI compila con ellas y falla si Xcode resolviera otras. Después de generar, git muestra `Packages/AmistadKit/Package.resolved` modificado con las 23: **no lo commitees** (el commiteado es el de Linux, swift-crypto y swift-asn1, y el trabajo de reglas del CI falla si fija algo más: `check_architecture.py`, desde el 9a). Antes de archivar, comprueba que se compiló con las versiones fijas: `python3 scripts/package_versions.py --check <DerivedData>/SourcePackages/workspace-state.json` (la carpeta de DerivedData del proyecto, en Xcode: *Settings › Locations*); si falla, no subas (paso 14). Para cambiar una versión: README, «Cambiar la versión de un paquete de las apps».

**Lo que solo se comprueba en un teléfono** (las pruebas corren en Linux y en el simulador, sin cámara, sin proveedores reales y sin pantallas a la vista). Lo de cada paso está en su sección («Pendientes conocidos»); juntos:

- **Sesión (2)**: el orden de las hojas («Iniciar sesión», «Completar perfil», una notificación) y su red de seguridad de un segundo; el llavero y `UserDefaults` antes del primer desbloqueo; Apple y Google de verdad; la hoja web de Google de regreso a la app; `UIApplication.shared` al crear los servicios; «Iniciar sesión con Apple» en Servidores.
- **Registro y pago (3a, 3b)**: que el registro se abra solo después de «Iniciar sesión»; la hoja real de Stripe (que se abra encima de la del registro, cobre y conteste, se cierre al terminar la sesión y regrese si no logra presentarse), 3-D Secure y su regreso, Apple Pay, y los relojes de «Mis eventos».
- **Boletos (3c)**: que Servidores lea el QR (también desde Apple Wallet, con poco brillo o la pantalla rota), el brillo al abrir un boleto, los enlaces y notificaciones que abren en Inicio, «Agendar» (días completos y la hora de Saltillo), Apple Wallet con un pase real, los enlaces universales y lo guardado después de reiniciar el teléfono.
- **Mensajes (4)**: la reproducción real, la pantalla completa del sistema, «Seguir viendo» en el segundo exacto, la rotación, un video sin permiso de embebido, un solo reproductor a la vez y el audio en segundo plano y con AirPlay.
- **Grupos (5)**: la confirmación después de «Iniciar sesión» y la pestaña que se apaga con `features.groups`.
- **Familia (6)**: el enlace de invitación, la hoja de compartir, «Agregar a otra persona» encima del registro y el selector de fecha sin días futuros.
- **Servidores, la lista (7a)**: los enlaces `/servidores/eventos/<id>`, la notificación de permisos con la app cerrada, que lo guardado no se lea antes del primer desbloqueo ni quede en un respaldo, «Lista de hace…» que avanza, y la app en modo avión hasta la lista.
- **Servidores, escanear (7b)**: leer QR reales con y sin linterna, la velocidad de la fila y el antirrebote, la vibración y los sonidos, dos teléfonos sin señal, que la pantalla no se apague y la cámara se pause con un resultado, y lo marcado al cerrar la app a la fuerza.
- **Servidores, taquilla, totales y equipo (7c)**: una venta real en efectivo y con terminal contra la API (con el folio repetido y el precio que cambió); cortar la red a mitad de un cobro y que «Revisar» no cobre dos veces; **cerrar la app a la fuerza con un cobro en camino y que al volver la taquilla (y el cobro de cualquier registro del evento, y la pantalla del evento) abra en «Hay un cobro sin confirmar»**; atrasar el reloj del teléfono con un cobro sin confirmar y que no se reenvíe; reiniciar el teléfono y abrir la app antes de desbloquearlo con un cobro guardado; «Mi cuenta» con uno pendiente; la taquilla y un cobro abiertos en dos pestañas a la vez; que otro teléfono lea el QR de lo vendido; el teclado del monto y del celular, la hoja de la fecha de nacimiento y quitar a una persona con su campo en uso; «Marcar entrada ahora» hasta el escáner y volver del historial sin que se repita; cobrar desde «Falta pagar» con la hoja encima del resultado (la cámara en pausa) y regresar a marcar tras actualizar la lista; los totales que se refrescan cada minuto y al jalar; la hoja de permisos con el tope de vencimiento; y que la sesión siga cuando la API conteste `auth_unavailable`.
- **Servidores, lo del 9c**: cortar la red a mitad de un cobro, quitar la Taquilla desde el panel y «Revisar» (sale «Cobrado» sin boletos); «Revisar» un cobro que no llegó (espera unos 30 s y dice que no se registró); dos ventas iguales seguidas (el aviso de la parecida); un evento sin terminal en puerta; aprobar y rechazar solicitudes de acceso desde la app, también una que otra persona ya decidió; cancelar un registro y moverlo de función desde el panel y escanear su boleto sin red después de sincronizar (dice por qué no pasa); ampliar la Entrada desde el panel y ver que la lista se baja completa una sola vez.
- **El cierre (8a)**: la pantalla de mantenimiento y la de «Actualiza la app» (con una regla del panel y sin `storeUrl`: el texto de dónde buscarla), que vuelva a preguntar sola cada minuto, «Ya actualicé»; «Ver mis boletos guardados» en Amistad con el aviso arriba; que en Servidores, con lo guardado, la compuerta sea un aviso arriba (abrir la app durante un mantenimiento y empezar turno; arranque en frío con versión obligatoria) y que al terminar se suba lo marcado; los veredictos del escáner a un brazo de distancia con la cámara apuntando a algo claro; los interruptores de Servidores; el aviso de versión recomendada y «Ahora no»; tocar una notificación con la app cerrada; los botones, el mosaico de fecha y los iconos con la letra más grande; los colores de Servidores en el tema oscuro; «Descartar lo de otra cuenta» pasados 30 días.
- **Cuenta y lo que estrenó la API (9c, Amistad)**: la hoja real de Apple al borrar la cuenta (confirmar, cancelar, sin red) y que la app desaparezca de Ajustes → [tu nombre] → Inicio de sesión y seguridad → «Iniciar sesión con Apple», en las dos apps; confirmar con un Apple ID que no es el de la cuenta; «Borrar de todos modos» con Apple fallando; que «Entrar» reemplace a la hoja de «Quiero unirme» cuando la sesión terminó y que vuelva sola a la confirmación; el detalle, «Mis eventos», Inicio y el boleto de una función que la iglesia acaba de cancelar.
- **Iconos propios**: las filas «Agregar a alguien» y «Agregar a otra persona» con su aro; las barras de pestañas de las dos apps (contorno y la elegida en relleno, del tamaño de antes; «Más» con el mismo dibujo), los iconos junto al texto con la letra más grande y más chica (que crezcan con ella y queden centrados en el renglón), los estados vacíos y de error, los botones de la barra superior, la lista de espera, los selectores del registro y del escáner, la linterna, el galón de las filas, y en Servidores sobre el fondo oscuro. Que el catálogo de SVG se vea nítido y no salga vacío.
- **El proyecto (8b)**: una compilación de Release con las llaves reales en un teléfono (entrar con Apple y Google, recibir una notificación, cobrar con tarjeta); que el aviso de privacidad y los términos abran desde la entrada, «Más» y «Mi cuenta»; el permiso de la cámara al tocar «Escanear tarjeta» en la hoja de pago; el icono de cada app; y que App Store Connect acepte el manifiesto de privacidad al subir.

## Decisiones abiertas

- **Copia del schema en este repositorio.** `scripts/operations/check_operations.mjs` recibe la ruta del `schema.graphql` de la API y deja aquí solo las respuestas de ejemplo. Para que la compilación automática también valide las operaciones haría falta una copia del schema aquí; este repositorio es público, así que conviene agregarla cuando sea privado.
