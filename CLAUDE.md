# Amistad para iPhone

Antes de escribir código lee `docs/ARQUITECTURA.md`. Es la referencia; si un cambio la contradice, cambia el documento en el mismo PR y explica por qué.

Desde el paso 1 de su plan todo el código sigue esa estructura; lo que quedó distinto está en sus secciones «Cómo quedó el paso 1» y «Cómo quedó el paso 2».

## Trabajo con agentes

Cuando se construye con agentes (ejecutores, revisores, verificación), se sigue la skill `trabajo-eficiente-con-agentes`. Si la sesión no la tiene, se aplican estas mismas reglas:

- Un ejecutor nuevo por paso, con su encargo en un archivo autocontenido. Se reanuda solo para corregir ese mismo paso.
- Pasos chicos: un PR que se revise en una sola ronda. Una ronda de revisión independiente por PR; el modelo más caro, solo en la revisión final de una corrida.
- Esfuerzo `high` en lo rutinario; `xhigh` solo en dinero, permisos, migraciones de datos, concurrencia y seguridad.
- Las pruebas escriben su salida completa a un archivo y al contexto entra solo el resumen.
- A lo más 2 o 3 frentes pesados a la vez.
- No se recorta: la revisión independiente de cada PR, la verificación en copia limpia antes de fusionar, ni ninguna prueba (no se salta ni se debilita).

## Reglas que no se rompen

- SwiftUI y MVVM: una vista y un view model `@Observable` por pantalla. La vista no llama a repositorios ni a la API.
- Solo `AmistadDesign` y las carpetas `Presentation/Views/` importan SwiftUI. Los view models no: así compilan y se prueban en Linux.
- Tres capas por funcionalidad: `Domain/`, `Data/`, `Presentation/`. El dominio solo importa `Foundation` y `AmistadCore`; la presentación nunca importa `AmistadAPI`.
- Una funcionalidad no importa a otra. Lo compartido vive en `AmistadCore` (dominio) o `AmistadDesign` (interfaz).
- Dependencias por inicializador, como protocolos, armadas en `AppContainer`. Sin singletons y sin librería de inyección.
- Primero lo de Apple. Una librería externa nueva se propone antes de agregarla y se importa en un solo archivo envoltorio.
- Colores, tamaños y componentes salen de `AmistadDesign`; ninguna pantalla los escribe a mano.
- Los iconos son los propios de Amistad (`Design/Icons/`): `IconImage(.events)` o `Label("…", icon: .share)`. Ningún símbolo del sistema ni nombre de imagen escrito a mano; lo que dibuja iOS solo está en la lista de los que se quedan (`Design/Icons/README.md`). Un icono nuevo o cambiado se dibuja con el programa de `Design/Icons/tools/` (cómo, paso a paso, en `Design/Icons/tools/README.md`), nunca editando el SVG; después, `iconos.py --check` y `python3 scripts/generate_icons.py`.
- Cada operación de GraphQL es un archivo `.graphql`; después de tocar una, corre `python3 scripts/trusted_documents.py`.

## Idioma

Código, tipos y nombres de archivo en inglés. Textos de la app, comentarios, commits y documentación en español. Los iconos guardan su nombre del juego, en español, igual que en el panel y en Android (`Design/Icons/inicio.svg` y su conjunto del catálogo); su caso en el código va en inglés (`AmistadIcon.home`). El programa que dibuja los iconos (`Design/Icons/tools/`) es la otra excepción: sus archivos, funciones y opciones van en español, como llegó del juego (sus funciones se llaman como los iconos). Se trajo sin traducir para no tocar la geometría que dibuja; traducirlo sería otro cambio, con su propio riesgo. Los scripts de `scripts/` siguen en inglés.

## Cómo verificar

```sh
python3 scripts/check_architecture.py --self-test && python3 scripts/check_architecture.py
python3 scripts/trusted_documents.py --check
python3 scripts/generate_tokens.py && git diff --exit-code -- Packages/AmistadKit/Sources/AmistadDesign/Tokens.generated.swift
python3 Design/Icons/tools/iconos.py --self-test && python3 Design/Icons/tools/iconos.py --check   # los SVG, idénticos a su geometría
python3 scripts/generate_icons.py --self-test && python3 scripts/generate_icons.py
git status --porcelain -- Design/Icons Packages/AmistadKit/Sources/AmistadDesign/Resources Packages/AmistadKit/Sources/AmistadCore/Icons   # sin salida
python3 scripts/check_icons.py --self-test && python3 scripts/check_icons.py
npm ci --prefix scripts/operations && node scripts/operations/check_operations.mjs   # con --schema <ruta> si tienes el de amistad-api
swift test --package-path Packages/AmistadKit                                        # en Linux
```

En una Mac, el paquete se prueba en el simulador (en `Packages/AmistadKit`) y las apps se compilan con el proyecto generado:

```sh
xcodebuild test -scheme AmistadKit-Package -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
xcodegen generate && xcodebuild build -project Amistad.xcodeproj -scheme Amistad \
  -destination 'generic/platform=iOS Simulator' \
  -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO
```

Sin una Mac: `sudo bash scripts/install_swift_linux.sh` instala Swift en Linux, y `swift test` compila y prueba ahí todo lo que no es SwiftUI. Las pantallas y las dos apps solo las compila la compilación automática de GitHub (`.github/workflows/ci.yml`). Para los archivos que no compilan en Linux, `swiftc -frontend -parse <archivo>` al menos revisa la sintaxis.
