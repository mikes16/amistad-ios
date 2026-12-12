#!/usr/bin/env python3
"""Revisa que el código respete las reglas de docs/ARQUITECTURA.md. Falla la compilación si no.

Revisa los `import` de cada archivo .swift según dónde vive:

- un archivo de `Domain/` importa algo que no sea `Foundation` o `AmistadCore`;
- un archivo de `Presentation/` importa `AmistadAPI`;
- una funcionalidad importa a otra;
- un archivo del paquete importa SwiftUI (o cualquier otra pieza de interfaz: UIKit, `AmistadDesign`…)
  fuera de `AmistadDesign` o de una carpeta `Presentation/Views/`. Las apps (`Apps/`) son interfaz;
- una librería externa se importa fuera de su archivo envoltorio.

Un `import` cuenta con modificador de acceso (`private import`…), con atributos (`@testable`,
`@preconcurrency`…, también en la línea anterior) y aunque comparta la línea con otro (`import A; import B`).

Además, cada capa solo importa lo que dice la tabla de capas del documento (lo que no está en la lista
de una capa no se permite ahí), y cada funcionalidad tiene la misma forma: `Domain/`, `Data/Operations/`,
`Presentation/Views/`, `Preview/` y `<Funcionalidad>.swift`. Y, por nombre (heurísticas):

- nada en `Domain/` ni en `AmistadCore` menciona `Codable`, `Decodable` o `Encodable`;
- los tipos declarados en `Data/` de una funcionalidad no aparecen en su `Domain/` ni en su
  `Presentation/` (`<Funcionalidad>.swift` y `Preview/` sí pueden nombrarlos);
- ningún archivo de `Presentation/Views/` nombra un tipo `…Repository`: la vista habla con su view model;
- la carpeta de pruebas de cada funcionalidad tiene al menos una prueba (`@Test` o `func test…`);
- dentro de un mismo módulo (cada carpeta de `Sources/` y de `Tests/`, y cada app con `Apps/Shared/Sources`) no hay
  dos archivos `.swift` con el mismo nombre, estén en la carpeta que estén: Xcode no compila ese módulo («Filename
  used twice») y en Linux no se ve, porque ahí las vistas no se compilan;
- `UserDefaults`, `FileManager` y lo demás que guarda en el teléfono (`STORAGE`: archivos, `OutputStream`, `fopen`, la
  caché en disco de `URLCache`, iCloud) solo aparecen en los almacenes (`STORES`, la tabla de lo que se guarda en el
  teléfono): lo que se guarda tiene dueño y reglas, y un archivo nuevo que guarda algo se agrega a la lista a
  propósito (y a la tabla de privacidad);
- ningún archivo de producción (el paquete y las apps, fuera de una carpeta `Preview/`) nombra un tipo declarado en
  una carpeta `Preview/`: los falsos y los ejemplos son solo para vistas previas y pruebas;
- `Packages/AmistadKit/Package.resolved` solo fija lo que usa Linux (`LINUX_PINS`): Xcode lo reescribe con todos los
  paquetes de las apps al resolverlas, y ese cambio no se commitea;
- el cobro en línea es solo con tarjeta (Apple Pay cuenta como tarjeta): la hoja de pago de Stripe pone
  `allowsDelayedPaymentMethods = false`, ningún archivo le asigna otra cosa que el literal `false` (tampoco con
  `toggle()` ni con un valor que sigue en el renglón siguiente; la escritura por key path queda fuera), y ningún texto
  entre comillas de las apps promete OXXO, SPEI, transferencia, depósito ni pago en tienda.

Los comentarios y el texto entre comillas no cuentan para ninguna regla (salvo la última, que es de los textos).

    python3 scripts/check_architecture.py               # revisa el repositorio
    python3 scripts/check_architecture.py --self-test   # prueba el propio script con casos armados
"""
from __future__ import annotations

import dataclasses
import json
import pathlib
import re
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

BASE_MODULES = {"AmistadCore", "AmistadAPI", "AmistadDesign"}

# Librerías externas y el único archivo que puede importarlas.
WRAPPERS = {
    "FirebaseCore": "Apps/Shared/Sources/PushManager.swift",
    "FirebaseMessaging": "Apps/Shared/Sources/PushManager.swift",
    # supabase-swift, solo su producto Auth: el inicio de sesión.
    "Auth": "Apps/Shared/Sources/SupabaseAuthenticator.swift",
    # stripe-ios, solo su producto StripePaymentSheet (y lo que exporta): el pago con tarjeta, solo en Amistad.
    "StripePaymentSheet": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "StripeCore": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "StripePayments": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "StripePaymentsUI": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "StripeApplePay": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "StripeUICore": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    "Stripe": "Apps/Amistad/Sources/Payments/StripeCardSheet.swift",
    # YouTubePlayerKit: el reproductor de los mensajes, solo en Amistad. Mensajes deja el hueco; lo llena este archivo.
    "YouTubePlayerKit": "Apps/Amistad/Sources/Player/YouTubePlayerSlot.swift",
    # swift-crypto, solo en Linux: las huellas (operaciones registradas, llave de la cuenta, códigos de boleto) y las
    # firmas de los boletos.
    "Crypto": "Packages/AmistadKit/Sources/AmistadAPI/Cryptography.swift",
    # CryptoKit es de Apple, pero no existe en Linux: va en el mismo archivo que su reemplazo.
    "CryptoKit": "Packages/AmistadKit/Sources/AmistadAPI/Cryptography.swift",
}

# Marcos de Apple que viven en un solo archivo: la hoja de Apple Wallet, la de «Agendar», saber si hay red en
# Servidores, la cámara que lee los boletos y el sonido de la puerta.
SINGLE_FILE = {
    "PassKit": "Packages/AmistadKit/Sources/RegistrationFeature/Presentation/Views/WalletPass.swift",
    "EventKit": "Packages/AmistadKit/Sources/EventsFeature/Presentation/Views/AddToCalendarSheet.swift",
    "EventKitUI": "Packages/AmistadKit/Sources/EventsFeature/Presentation/Views/AddToCalendarSheet.swift",
    "Network": "Apps/Servidores/Sources/NetworkWatch.swift",
    "AVFoundation": "Packages/AmistadKit/Sources/StaffFeature/Presentation/Views/QRCamera.swift",
    "AudioToolbox": "Packages/AmistadKit/Sources/StaffFeature/Presentation/Views/DoorSound.swift",
}

# Los almacenes: los únicos archivos de producción que leen o escriben `UserDefaults` o archivos (`FileManager`). Es la
# tabla de lo que se guarda en el teléfono (docs/ARQUITECTURA.md, «Lo que se guarda en el teléfono»).
STORES = {
    # Los archivos protegidos de todos los almacenes en archivos, y su carpeta en Application Support.
    "Packages/AmistadKit/Sources/AmistadCore/Storage/ProtectedFiles.swift",
    # Boletos (Amistad); listas, permisos, entradas marcadas y cobros sin confirmar (Servidores).
    "Packages/AmistadKit/Sources/RegistrationFeature/Data/FileTicketStore.swift",
    "Packages/AmistadKit/Sources/StaffFeature/Data/FileRosterStore.swift",
    "Packages/AmistadKit/Sources/StaffFeature/Data/FileScanStore.swift",
    "Packages/AmistadKit/Sources/StaffFeature/Data/FilePendingChargeStore.swift",
    # Preferencias del teléfono: funciones encendidas, «Seguir viendo», el aviso de versión pospuesto y cuándo entró
    # cada cuenta en Servidores.
    "Packages/AmistadKit/Sources/HomeFeature/Data/DefaultsFeaturesMemory.swift",
    "Packages/AmistadKit/Sources/MessagesFeature/Data/DefaultsWatchProgressStore.swift",
    "Packages/AmistadKit/Sources/AccountFeature/Data/DefaultsUpdateReminders.swift",
    "Packages/AmistadKit/Sources/StaffFeature/Data/DefaultsAccountPresence.swift",
    # El id de esta instalación y la marca de que esta instalación ya limpió el llavero.
    "Apps/Shared/Sources/AppInfo.swift",
    "Apps/Shared/Sources/SupabaseAuthenticator.swift",
}
# Lo que lee o escribe en el teléfono: `UserDefaults` (también por `@AppStorage`/`@SceneStorage`), archivos y sus
# carpetas (`FileManager`, `FileHandle`, `OutputStream`, `fopen`, `NSTemporaryDirectory()`, `URL.documentsDirectory`…,
# `write(to:)`), la caché de `URLSession` en disco (`URLCache`) e iCloud (`NSUbiquitousKeyValueStore`, CloudKit).
STORAGE = re.compile(
    r"\b(UserDefaults|FileManager|AppStorage|SceneStorage|FileHandle|NSTemporaryDirectory|NSHomeDirectory|"
    r"NSKeyedArchiver|documentsDirectory|cachesDirectory|applicationSupportDirectory|temporaryDirectory|"
    r"homeDirectory|createFile|OutputStream|fopen|fwrite|URLCache|NSUbiquitousKeyValueStore|ubiquityIdentityToken|"
    r"CKContainer|CKDatabase)\b|(\.write\((?:to|toFile|atomically):)"
)
# Un `extension` al principio de una línea, y un miembro estático de un tipo (los de Preview/: `.preview`, `.sample`…).
EXTENSION = re.compile(r"^(?:(?:public|package|internal|fileprivate|private)\s+)?extension\s+([A-Za-z_][\w.]*)")
STATIC_MEMBER = re.compile(
    r"^\s+(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private|nonisolated)\s+)*"
    r"(?:static|class)\s+(?:let|var|func)\s+([A-Za-z_]\w*)"
)
# Los nombres de los ejemplos: también se buscan sin el tipo (`legal: .sample`).
PREVIEW_MEMBER = re.compile(r"^(?:preview|sample)\w*$")
# Un tipo declarado al principio de una línea (no anidado), con sus atributos y modificadores.
TOP_LEVEL_DECLARATION = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private|open|final|nonisolated|indirect)\s+)*"
    r"(?:struct|class|enum|actor|typealias|protocol)\s+([A-Za-z_]\w*)"
)

# Qué funcionalidades entran en cada app. Lo de Servidores no entra en Amistad; lo que es solo de Amistad (toda
# funcionalidad que no esté en estas dos listas) no entra en Servidores ni en Apps/Shared, que compila en las dos.
SHARED_FEATURES = {"AccountFeature", "AnnouncementsFeature"}
SERVIDORES_FEATURES = {"StaffFeature"}

# Lo que compila también en Linux.
PORTABLE = {"Foundation", "FoundationNetworking", "Observation", "Dispatch"}

# Piezas de interfaz y marcos de Apple que no existen en Linux: solo en AmistadDesign,
# en Presentation/Views/ y en las apps.
INTERFACE = {
    "AmistadDesign",
    "SwiftUI",
    "UIKit",
    "CoreImage",
    "UserNotifications",
    "Security",
    "PassKit",
    "EventKit",
    "EventKitUI",
    "MapKit",
    "AVFoundation",
    "AudioToolbox",
    "VisionKit",
    "AuthenticationServices",
    "SafariServices",
    "Combine",
    "Network",
}

TESTING = {"Testing", "XCTest"}

# Ayuda para las pruebas (un cliente de la API sin red), en Packages/AmistadKit/Tests/: solo la importan las pruebas.
TEST_SUPPORT = {"AmistadTestSupport"}

ATTRIBUTE = r"@\w+(?:\([^)]*\))?"
MODIFIER = r"(?:public|package|internal|fileprivate|private|open)"
# Una línea que solo trae atributos o modificadores: se junta con la siguiente.
DANGLING = re.compile(rf"^(?:(?:{ATTRIBUTE}|{MODIFIER})\s*)+$")
IMPORT = re.compile(
    rf"^(?:(?:{ATTRIBUTE}|{MODIFIER})\s+)*import\s+"
    r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([\w.]+)"
)
STRING_START = re.compile(r'(#*)("""|")')
CODING = re.compile(r"\b(Codable|Decodable|Encodable)\b")
DECLARATION = re.compile(r"\b(?:struct|class|enum|actor|typealias)\s+([A-Za-z_]\w*)")
NOT_A_NAME = {"func", "var", "let", "subscript", "init", "case"}
IDENTIFIER = re.compile(r"\b[A-Za-z_]\w*\b")
REPOSITORY = re.compile(r"\b[A-Z]\w*Repository\b")
TEST = re.compile(r"@Test\b|\bfunc\s+test\w*\s*\(")


@dataclasses.dataclass(frozen=True)
class Layout:
    """Dónde está cada cosa. La autoprueba arma el mismo árbol en una carpeta temporal."""

    root: pathlib.Path
    # Los almacenes (`STORES`); la autoprueba nombra los de su árbol.
    stores: frozenset = frozenset(STORES)

    @property
    def sources(self) -> pathlib.Path:
        return self.root / "Packages" / "AmistadKit" / "Sources"

    @property
    def tests(self) -> pathlib.Path:
        return self.root / "Packages" / "AmistadKit" / "Tests"

    @property
    def apps(self) -> pathlib.Path:
        return self.root / "Apps"

    def swift(self, folder: pathlib.Path) -> list[pathlib.Path]:
        return sorted(folder.rglob("*.swift")) if folder.is_dir() else []

    def name(self, path: pathlib.Path) -> str:
        return str(path.relative_to(self.root))


def features(layout: Layout) -> list[str]:
    return sorted(p.name for p in layout.sources.iterdir() if p.is_dir() and p.name.endswith("Feature"))


def code(path: pathlib.Path) -> str:
    """El archivo sin comentarios ni texto entre comillas (las interpolaciones sí quedan).

    Conserva los saltos de línea, así que los números de línea siguen valiendo.
    """
    return scan(path.read_text(encoding="utf-8"))[0]


def quoted(path: pathlib.Path) -> list[tuple[int, str]]:
    """El texto entre comillas del archivo (sin las interpolaciones), con la línea donde empieza cada uno."""
    return scan(path.read_text(encoding="utf-8"))[1]


def scan(text: str) -> tuple[str, list[tuple[int, str]]]:
    """El código sin comentarios ni texto entre comillas, y el texto entre comillas aparte (con su línea)."""
    out: list[str] = []
    found: list[tuple[int, str]] = []
    # El texto entre comillas abierto: su línea y lo que lleva.
    literal: list = []
    line = 1
    # Pila: una cadena abierta es (cierre, escape); una interpolación es su profundidad de paréntesis.
    stack: list = []
    i, n = 0, len(text)
    while i < n:
        top = stack[-1] if stack else None
        if isinstance(top, tuple):
            closing, escape = top
            if text.startswith(closing, i):
                stack.pop()
                out.append('"')
                i += len(closing)
                if literal and not any(isinstance(item, tuple) for item in stack):
                    found.append((literal[0], "".join(literal[1:])))
                    literal = []
            elif text.startswith(escape + "(", i):
                stack.append(0)
                out.append("(")
                i += len(escape) + 1
            elif text.startswith(escape, i):
                i += len(escape)
                if i < n and text[i] == "\n":
                    out.append("\n")
                    line += 1
                elif i < n and literal:
                    literal.append(text[i])
                i += 1
            else:
                if text[i] == "\n":
                    out.append("\n")
                    line += 1
                if literal:
                    literal.append(text[i])
                i += 1
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end == -1 else end
            continue
        if text.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif text.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    if text[i] == "\n":
                        out.append("\n")
                        line += 1
                    i += 1
            out.append(" ")
            continue
        start = STRING_START.match(text, i)
        if start:
            hashes, quote = start.groups()
            stack.append((quote + hashes, "\\" + hashes))
            out.append('"')
            i = start.end()
            # Solo el de afuera: el de una interpolación es parte de su texto.
            if not any(isinstance(item, tuple) for item in stack[:-1]):
                literal = [line]
            continue
        char = text[i]
        if char == "\n":
            line += 1
        if isinstance(top, int):
            if char == "(":
                stack[-1] += 1
            elif char == ")":
                if top == 0:
                    stack.pop()
                else:
                    stack[-1] -= 1
        out.append(char)
        i += 1
    return "".join(out), found


def lines(path: pathlib.Path) -> list[tuple[int, str]]:
    return list(enumerate(code(path).splitlines(), start=1))


def imports(path: pathlib.Path) -> list[tuple[int, str]]:
    found = []
    pending = ""
    for number, line in lines(path):
        for statement in line.split(";"):
            statement = statement.strip()
            if not statement:
                continue
            if pending:
                statement, pending = f"{pending} {statement}", ""
            if DANGLING.match(statement):
                pending = statement
                continue
            match = IMPORT.match(statement)
            if match:
                found.append((number, match.group(1).split(".")[0]))
    return found


def allowed_for(layout: Layout, path: pathlib.Path, all_features: list[str]) -> tuple[str, set[str]] | None:
    """La capa de un archivo y lo que puede importar. `None` para lo que no se revisa por capa."""
    relative = path.relative_to(layout.sources)
    module = relative.parts[0]
    if module == "AmistadCore":
        return "AmistadCore (dominio compartido)", {"Foundation"}
    if module == "AmistadAPI":
        return "AmistadAPI (transporte)", {"Foundation", "FoundationNetworking", "AmistadCore"}
    if module == "AmistadDesign":
        # AmistadCore, por el tipo de los iconos (`AmistadIcon`): lo guardan también los view models y el dominio.
        return "AmistadDesign (design system)", (INTERFACE - {"AmistadDesign"}) | PORTABLE | {"AmistadCore"}
    if module in all_features:
        layer = relative.parts[1] if len(relative.parts) > 2 else None
        if layer is None:
            return f"{module}/{relative.name}", {"Foundation", "AmistadCore", "AmistadAPI"}
        if layer == "Domain":
            return "Domain/", {"Foundation", "AmistadCore"}
        if layer == "Data":
            return "Data/", {"Foundation", "FoundationNetworking", "AmistadCore", "AmistadAPI"}
        if layer == "Presentation" and len(relative.parts) > 3 and relative.parts[2] == "Views":
            return "Presentation/Views/", PORTABLE | INTERFACE | {"AmistadCore"}
        if layer == "Presentation":
            return "Presentation/ (view models)", PORTABLE | {"AmistadCore"}
        if layer == "Preview":
            return "Preview/ (repositorios falsos)", PORTABLE | {"AmistadCore"}
        return f"{module}/{layer}/", set()
    return None


def explain(module: str, layer: str) -> str:
    if layer == "Domain/":
        return f"el dominio importa {module}: solo puede importar Foundation y AmistadCore"
    if layer.startswith("Presentation") and module == "AmistadAPI":
        return "la presentación importa AmistadAPI: habla con los repositorios del dominio, no con la API"
    if module in INTERFACE:
        return f"importa {module} fuera de AmistadDesign y de Presentation/Views/ (además, no compila en Linux)"
    return f"{layer} no puede importar {module}"


def check_package(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    for path in layout.swift(layout.sources):
        module = path.relative_to(layout.sources).parts[0]
        rule = allowed_for(layout, path, all_features)
        for number, name in imports(path):
            where = f"{layout.name(path)}:{number}"
            if name in WRAPPERS:
                if layout.name(path) != WRAPPERS[name]:
                    problems.append(f"{where}: {name} es una librería externa; solo se importa en {WRAPPERS[name]}")
                continue
            if name in SINGLE_FILE and layout.name(path) != SINGLE_FILE[name]:
                problems.append(f"{where}: {name} vive en un solo archivo; solo se importa en {SINGLE_FILE[name]}")
            if name in all_features:
                if name != module:
                    who = module if module in all_features else f"{module}, que es base,"
                    problems.append(f"{where}: {who} importa {name}: una funcionalidad no depende de otra")
                continue
            if name in TEST_SUPPORT:
                problems.append(f"{where}: importa {name}, que es solo para las pruebas")
                continue
            if rule is None:
                continue
            layer, allowed = rule
            if name not in allowed:
                problems.append(f"{where}: {explain(name, layer)}")


def check_tests(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    for path in layout.swift(layout.tests):
        own = path.relative_to(layout.tests).parts[0].removesuffix("Tests")
        for number, name in imports(path):
            where = f"{layout.name(path)}:{number}"
            if name in all_features and name != own:
                problems.append(f"{where}: las pruebas de {own} importan {name}")
            elif name in INTERFACE:
                problems.append(f"{where}: las pruebas importan {name}; deben correr en Linux")
            elif name in WRAPPERS:
                problems.append(f"{where}: las pruebas importan la librería externa {name}")


def check_apps(layout: Layout, problems: list[str]) -> None:
    for path in layout.swift(layout.apps):
        for number, name in imports(path):
            if name in WRAPPERS and layout.name(path) != WRAPPERS[name]:
                problems.append(
                    f"{layout.name(path)}:{number}: {name} es una librería externa; solo se importa en {WRAPPERS[name]}"
                )
            elif name in SINGLE_FILE and layout.name(path) != SINGLE_FILE[name]:
                problems.append(
                    f"{layout.name(path)}:{number}: {name} vive en un solo archivo; solo se importa en {SINGLE_FILE[name]}"
                )
            elif name in TEST_SUPPORT:
                problems.append(f"{layout.name(path)}:{number}: importa {name}, que es solo para las pruebas")


def check_app_features(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    """Cada app importa solo sus funcionalidades: Servidores no entra en Amistad, ni Amistad en Servidores."""
    for path in layout.swift(layout.apps):
        name = layout.name(path)
        if name.startswith("Apps/Amistad/"):
            allowed, owner = set(all_features) - SERVIDORES_FEATURES, "Amistad"
        elif name.startswith("Apps/Servidores/"):
            allowed, owner = SHARED_FEATURES | SERVIDORES_FEATURES, "Servidores"
        elif name.startswith("Apps/Shared/"):
            allowed, owner = set(SHARED_FEATURES), "Apps/Shared (compila en las dos apps)"
        else:
            continue
        for number, module in imports(path):
            if module in all_features and module not in allowed:
                only = "Servidores" if module in SERVIDORES_FEATURES else "Amistad"
                problems.append(f"{name}:{number}: {owner} importa {module}, que es solo de {only}")


def check_known_modules(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    """Un módulo que el script no conoce es una dependencia nueva: hay que decidir su regla aquí."""
    known = BASE_MODULES | set(all_features) | PORTABLE | INTERFACE | TESTING | TEST_SUPPORT | set(WRAPPERS)
    for folder in (layout.sources, layout.tests, layout.apps):
        for path in layout.swift(folder):
            for number, name in imports(path):
                if name not in known:
                    problems.append(
                        f"{layout.name(path)}:{number}: {name} no está en scripts/check_architecture.py; "
                        "si es una librería externa, agrégala a WRAPPERS con su archivo envoltorio"
                    )


def check_anatomy(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    for feature in all_features:
        folder = layout.sources / feature
        for required in ("Domain", "Data/Operations", "Presentation/Views", "Preview"):
            if not (folder / required).is_dir():
                problems.append(f"{layout.name(folder)}: falta la carpeta {required}/")
        if not (folder / f"{feature}.swift").is_file():
            problems.append(f"{layout.name(folder)}: falta {feature}.swift, la entrada pública de la funcionalidad")
        for path in folder.iterdir():
            if path.is_file() and path.name != f"{feature}.swift":
                problems.append(f"{layout.name(path)}: fuera de Domain/, Data/, Presentation/ o Preview/")
            if path.is_dir() and path.name not in ("Domain", "Data", "Presentation", "Preview"):
                problems.append(f"{layout.name(path)}: carpeta que no está en la anatomía de una funcionalidad")
        for path in (folder / "Data" / "Operations").glob("*"):
            if path.suffix != ".graphql":
                problems.append(f"{layout.name(path)}: en Data/Operations/ solo van archivos .graphql")


def check_coding(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    """El dominio no sabe de JSON: la decodificación vive en los DTO de `Data/`."""
    folders = [layout.sources / "AmistadCore"] + [layout.sources / f / "Domain" for f in all_features]
    for folder in folders:
        for path in layout.swift(folder):
            for number, line in lines(path):
                for match in CODING.finditer(line):
                    problems.append(
                        f"{layout.name(path)}:{number}: {match.group(1)} en el dominio; "
                        "la decodificación va en un DTO de Data/ que se traduce a la entidad"
                    )


def check_data_types(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    """Los tipos de `Data/` (DTO, repositorios reales, operaciones) no salen de `Data/`."""
    for feature in all_features:
        folder = layout.sources / feature
        declared: dict[str, str] = {}
        for path in layout.swift(folder / "Data"):
            for _, line in lines(path):
                for match in DECLARATION.finditer(line):
                    if match.group(1) not in NOT_A_NAME:
                        declared.setdefault(match.group(1), layout.name(path))
        for layer in ("Domain", "Presentation"):
            for path in layout.swift(folder / layer):
                for number, line in lines(path):
                    for name in sorted(set(IDENTIFIER.findall(line)) & declared.keys()):
                        problems.append(
                            f"{layout.name(path)}:{number}: nombra {name}, que es de Data/ ({declared[name]}); "
                            "el dominio y la presentación solo conocen las entidades y los protocolos del dominio"
                        )


def check_views(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    """La vista solo habla con su view model; un `#Preview` usa la fábrica `.preview` del view model."""
    for feature in all_features:
        for path in layout.swift(layout.sources / feature / "Presentation" / "Views"):
            for number, line in lines(path):
                for name in sorted(set(REPOSITORY.findall(line))):
                    problems.append(
                        f"{layout.name(path)}:{number}: la vista nombra {name}; habla solo con su view model "
                        "(en un #Preview, usa la fábrica .preview del view model)"
                    )


def check_test_folders(layout: Layout, all_features: list[str], problems: list[str]) -> None:
    for feature in all_features:
        folder = layout.tests / f"{feature}Tests"
        if not folder.is_dir():
            problems.append(f"{feature}: falta Packages/AmistadKit/Tests/{feature}Tests")
        elif not any(TEST.search(code(path)) for path in layout.swift(folder)):
            problems.append(f"{layout.name(folder)}: no tiene ninguna prueba (@Test o func test…)")


def check_file_names(layout: Layout, problems: list[str]) -> None:
    """Xcode compila cada archivo de un módulo a un objeto con su nombre: dos con el mismo nombre no compilan."""
    modules: dict[str, list[pathlib.Path]] = {}
    for root in (layout.sources, layout.tests):
        if root.is_dir():
            for folder in sorted(p for p in root.iterdir() if p.is_dir()):
                modules[layout.name(folder)] = layout.swift(folder)
    # Cada app compila sus fuentes junto con las compartidas (`project.yml`).
    shared = layout.swift(layout.apps / "Shared" / "Sources")
    if layout.apps.is_dir():
        for app in sorted(p for p in layout.apps.iterdir() if p.is_dir() and p.name != "Shared"):
            modules[f"{layout.name(app)} (con Apps/Shared)"] = layout.swift(app / "Sources") + shared
    for module, paths in modules.items():
        by_name: dict[str, list[pathlib.Path]] = {}
        for path in paths:
            by_name.setdefault(path.name.lower(), []).append(path)
        for repeated in sorted(by_name.values()):
            if len(repeated) > 1:
                names = ", ".join(layout.name(path) for path in repeated)
                problems.append(
                    f"{module}: el nombre {repeated[0].name} se repite en el módulo ({names}); "
                    "Xcode no compila dos archivos con el mismo nombre en un módulo, aunque estén en otra carpeta"
                )


def production(layout: Layout) -> list[pathlib.Path]:
    """Lo que entra a las apps: el paquete y las apps (sin pruebas)."""
    return layout.swift(layout.sources) + layout.swift(layout.apps)


def is_preview(path: pathlib.Path) -> bool:
    return "Preview" in path.parts


def check_storage(layout: Layout, problems: list[str]) -> None:
    """Lo que se guarda en el teléfono vive en sus almacenes, y solo ahí. Cada almacén de la lista existe."""
    for store in sorted(layout.stores):
        if not (layout.root / store).is_file():
            problems.append(f"STORES nombra {store}, que no existe: quítalo de la lista o corrige la ruta")
    for path in production(layout):
        if layout.name(path) in layout.stores:
            continue
        for number, line in lines(path):
            for match in STORAGE.finditer(line):
                problems.append(
                    f"{layout.name(path)}:{number}: {match.group(1) or match.group(2)} fuera de un almacén; lo que se "
                    "guarda en el teléfono va en un almacén de STORES (scripts/check_architecture.py) y en su tabla del "
                    "documento"
                )


def preview_blocks(numbered: list[tuple[int, str]]) -> set[int]:
    """Las líneas dentro de un `#Preview { … }`: ahí sí van los ejemplos de Preview/ (`.preview`, `.samples`)."""
    inside: set[int] = set()
    depth = 0
    for number, line in numbered:
        if depth == 0 and "#Preview" in line:
            depth = line.count("{") - line.count("}")
            inside.add(number)
            if depth <= 0:
                depth = 0 if "{" in line else 1
            continue
        if depth > 0:
            inside.add(number)
            depth += line.count("{") - line.count("}")
            depth = max(depth, 0)
    return inside


def check_preview_types(layout: Layout, problems: list[str]) -> None:
    """Los falsos y los ejemplos (`Preview/`) no entran al código de producción."""
    declared: dict[str, str] = {}
    # Los miembros estáticos que Preview/ agrega a un tipo (`AppContainer.preview`, `RemoteConfig.sample`).
    members: dict[str, str] = {}
    for path in production(layout):
        if is_preview(path):
            extended = None
            for _, line in lines(path):
                match = TOP_LEVEL_DECLARATION.match(line)
                if match:
                    declared.setdefault(match.group(1), layout.name(path))
                extension = EXTENSION.match(line)
                if extension:
                    extended = extension.group(1).split(".")[-1]
                elif line.startswith("}"):
                    extended = None
                member = STATIC_MEMBER.match(line)
                if extended and member:
                    members.setdefault(f"{extended}.{member.group(1)}", layout.name(path))
                    if PREVIEW_MEMBER.match(member.group(1)):
                        members.setdefault(f".{member.group(1)}", layout.name(path))
    member_patterns = {
        name: re.compile(rf"(?<![\w)\]]){re.escape(name)}\b" if name.startswith(".") else rf"\b{re.escape(name)}\b")
        for name in members
    }
    for path in production(layout):
        if is_preview(path):
            continue
        numbered = lines(path)
        previews = preview_blocks(numbered)
        for number, line in numbered:
            for name in sorted(set(IDENTIFIER.findall(line)) & declared.keys()):
                problems.append(
                    f"{layout.name(path)}:{number}: usa {name}, que es de Preview/ ({declared[name]}); los falsos y los "
                    "ejemplos son solo para vistas previas y pruebas"
                )
            if number in previews:
                continue
            for name, pattern in member_patterns.items():
                if pattern.search(line):
                    problems.append(
                        f"{layout.name(path)}:{number}: usa {name}, que es de Preview/ ({members[name]}); los falsos y "
                        "los ejemplos son solo para vistas previas y pruebas"
                    )


# Lo único que fija el `Package.resolved` del paquete: lo que usa en Linux. Xcode lo reescribe con todos los paquetes de
# las apps al resolverlas; ese cambio no se commitea (README, «Antes de publicar», paso 19).
LINUX_PINS = {"swift-crypto", "swift-asn1"}
PACKAGE_RESOLVED = "Packages/AmistadKit/Package.resolved"


def check_package_resolved(layout: Layout, problems: list[str]) -> None:
    """El `Package.resolved` del paquete solo fija lo que usa Linux (`LINUX_PINS`)."""
    path = layout.root / PACKAGE_RESOLVED
    if not path.is_file():
        return
    try:
        pins = json.loads(path.read_text(encoding="utf-8")).get("pins", [])
        names = {str(pin.get("identity", "")) for pin in pins}
    except (ValueError, AttributeError):
        problems.append(f"{PACKAGE_RESOLVED} no se puede leer")
        return
    for extra in sorted(names - LINUX_PINS):
        problems.append(
            f"{PACKAGE_RESOLVED} fija {extra}: es lo que Xcode escribe al resolver las apps, y no se commitea. El del "
            f"paquete solo lleva lo de Linux ({', '.join(sorted(LINUX_PINS))}): deshaz ese cambio con "
            f"git checkout -- {PACKAGE_RESOLVED}"
        )


# El cobro en línea es solo con tarjeta: un medio que confirma horas después no cabe en un apartado de minutos.
CARD_SHEET_FILE = "Apps/Amistad/Sources/Payments/StripeCardSheet.swift"
# Cada asignación (no `==`), con lo que se le asigna hasta el fin del renglón; los renglones que siguen la expresión
# (empiezan con un operador o con un punto: `|| x`) también cuentan. Y `toggle()`. La escritura por key path
# (`configuration[keyPath: \.allowsDelayedPaymentMethods] = …`) queda fuera de la regla.
DELAYED_SETTING = re.compile(r"\ballowsDelayedPaymentMethods\s*=(?!=)\s*([^\n;}]*)")
DELAYED_CONTINUATION = re.compile(r"[ \t]*(?:\n[ \t]*)+([|&.?:+\-*/%<>=!^~][^\n;}]*)")
DELAYED_TOGGLE = re.compile(r"\ballowsDelayedPaymentMethods\s*\.\s*toggle\s*\(")
DELAYED_PAYMENTS = re.compile(r"\b(oxxo|spei|transferencias?|dep[oó]sitos?|pago en tienda)\b", re.IGNORECASE)


def check_card_only(layout: Layout, problems: list[str]) -> None:
    """La hoja de pago no ofrece métodos que se pagan después, y ningún texto de las apps los promete."""
    sheet = layout.root / CARD_SHEET_FILE
    if sheet.is_file() and not DELAYED_SETTING.search(code(sheet)):
        problems.append(
            f"{CARD_SHEET_FILE}: la hoja de pago pone allowsDelayedPaymentMethods = false: el cobro en línea es solo con "
            "tarjeta (OXXO y similares confirman horas después; el apartado dura minutos)"
        )
    for path in production(layout):
        source = code(path)
        for match in DELAYED_TOGGLE.finditer(source):
            number = source.count("\n", 0, match.start()) + 1
            problems.append(
                f"{layout.name(path)}:{number}: allowsDelayedPaymentMethods.toggle(): solo se le asigna el literal false "
                "(el cobro en línea es solo con tarjeta)"
            )
        for match in DELAYED_SETTING.finditer(source):
            value, end = match.group(1).strip(), match.end()
            while more := DELAYED_CONTINUATION.match(source, end):
                value, end = f"{value} {more.group(1).strip()}", more.end()
            if value != "false":
                number = source.count("\n", 0, match.start()) + 1
                problems.append(
                    f"{layout.name(path)}:{number}: allowsDelayedPaymentMethods = {value[:40]}: solo se le asigna el "
                    "literal false (el cobro en línea es solo con tarjeta)"
                )
        for number, text in quoted(path):
            match = DELAYED_PAYMENTS.search(text)
            if match:
                problems.append(
                    f"{layout.name(path)}:{number}: el texto «{text.strip()[:80]}» menciona «{match.group(1)}»: el cobro en "
                    "línea es solo con tarjeta (en la iglesia, efectivo o terminal)"
                )


def run(layout: Layout) -> tuple[list[str], list[str]]:
    all_features = features(layout)
    problems: list[str] = []
    check_package(layout, all_features, problems)
    check_tests(layout, all_features, problems)
    check_apps(layout, problems)
    check_app_features(layout, all_features, problems)
    check_known_modules(layout, all_features, problems)
    check_anatomy(layout, all_features, problems)
    check_coding(layout, all_features, problems)
    check_data_types(layout, all_features, problems)
    check_views(layout, all_features, problems)
    check_test_folders(layout, all_features, problems)
    check_file_names(layout, problems)
    check_storage(layout, problems)
    check_preview_types(layout, problems)
    check_package_resolved(layout, problems)
    check_card_only(layout, problems)
    return all_features, problems


def main() -> None:
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return
    if sys.argv[1:]:
        sys.exit("uso: python3 scripts/check_architecture.py [--self-test]")
    all_features, problems = run(Layout(ROOT))
    if not all_features:
        sys.exit("No se encontró ninguna funcionalidad en Packages/AmistadKit/Sources.")
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        sys.exit(f"{len(problems)} problema(s) de arquitectura. Ver docs/ARQUITECTURA.md.")
    print(f"arquitectura en orden: {len(all_features)} funcionalidades")


# MARK: - Autoprueba

SOURCES = "Packages/AmistadKit/Sources"
TESTS = "Packages/AmistadKit/Tests"
VIEW_MODEL = f"{SOURCES}/DemoFeature/Presentation/ThingsViewModel.swift"
SCREEN = f"{SOURCES}/DemoFeature/Presentation/Views/ThingsScreen.swift"
DOMAIN = f"{SOURCES}/DemoFeature/Domain/Thing.swift"
CORE = f"{SOURCES}/AmistadCore/Day.swift"
DEMO_TESTS = f"{TESTS}/DemoFeatureTests/ThingsTests.swift"
APP = "Apps/Amistad/Sources/AmistadApp.swift"
AUTHENTICATOR = "Apps/Shared/Sources/SupabaseAuthenticator.swift"
CARD_SHEET = "Apps/Amistad/Sources/Payments/StripeCardSheet.swift"
PLAYER = "Apps/Amistad/Sources/Player/YouTubePlayerSlot.swift"
SERVIDORES = "Apps/Servidores/Sources/ServidoresApp.swift"


def feature_tree(feature: str, thing: str) -> dict[str, str]:
    base = f"{SOURCES}/{feature}"
    return {
        f"{base}/{feature}.swift": (
            "import AmistadAPI\nimport AmistadCore\n\n"
            f"public func liveRepository(api: GraphQLClient) -> any {thing}sRepository {{\n"
            f"    GraphQL{thing}sRepository(api: api)\n}}\n"
        ),
        f"{base}/Domain/{thing}.swift": (
            "import AmistadCore\nimport Foundation\n\n"
            "/// Se decodifica en Data/ (este Codable está en un comentario y no cuenta).\n"
            f"public struct {thing}: Hashable, Sendable {{\n    public let id: String\n}}\n\n"
            f"public protocol {thing}sRepository: Sendable {{\n    func all() async throws -> [{thing}]\n}}\n"
        ),
        f"{base}/Data/GraphQL{thing}sRepository.swift": (
            "import AmistadAPI\nimport AmistadCore\nimport Foundation\n\n"
            f"struct GraphQL{thing}sRepository: {thing}sRepository {{\n"
            "    let api: GraphQLClient\n\n"
            f"    func all() async throws -> [{thing}] {{ [] }}\n}}\n\n"
            f"struct {thing}DTO: Decodable {{\n    let id: String\n}}\n\n"
            f"enum {thing}Operations {{}}\n"
        ),
        f"{base}/Data/Operations/{thing}s.graphql": f"query {thing}s {{ all {{ id }} }}\n",
        f"{base}/Presentation/{thing}sViewModel.swift": (
            "import AmistadCore\nimport Observation\n\n"
            f"// {thing}DTO y GraphQL{thing}sRepository en un comentario no cuentan.\n"
            f"@MainActor @Observable public final class {thing}sViewModel {{\n"
            f"    let repository: any {thing}sRepository\n"
            f"    let label = \"{thing}DTO: \\(1 + 1)\"\n\n"
            f"    init(repository: any {thing}sRepository) {{ self.repository = repository }}\n}}\n"
        ),
        f"{base}/Presentation/Views/{thing}sScreen.swift": (
            "import AmistadDesign\nimport SwiftUI\n\n"
            f"struct {thing}sScreen: View {{\n    let model: {thing}sViewModel\n\n"
            f"    var body: some View {{ Text(\"Fake{thing}sRepository\") }}\n}}\n\n"
            f"/* Fake{thing}sRepository en un comentario no cuenta. */\n"
            f"#Preview {{ {thing}sScreen(model: .preview(repository: nil)) }}\n"
        ),
        f"{base}/Preview/Fake{thing}sRepository.swift": (
            "import AmistadCore\n\n"
            f"public actor Fake{thing}sRepository: {thing}sRepository {{\n"
            f"    public func all() async throws -> [{thing}] {{ [] }}\n}}\n\n"
            f"/// Preview/ puede nombrar tipos de Data/.\ntypealias Live = GraphQL{thing}sRepository\n\n"
            f"public extension {thing}sViewModel {{\n    static func preview(repository: Any?) -> {thing}sViewModel {{ fatalError() }}\n"
            f"    static let sample{thing} = 1\n}}\n"
        ),
        f"{TESTS}/{feature}Tests/{thing}sTests.swift": (
            f"@testable import {feature}\nimport Testing\n\n@Test func {thing.lower()}s() {{}}\n"
        ),
    }


def base_tree() -> dict[str, str]:
    tree = {
        CORE: "import Foundation\n\npublic struct Day: Hashable, Sendable {}\n",
        f"{SOURCES}/AmistadAPI/GraphQLClient.swift": "import AmistadCore\nimport Foundation\n\npublic struct GraphQLClient {}\n",
        f"{SOURCES}/AmistadAPI/Cryptography.swift": "#if canImport(CryptoKit)\nimport CryptoKit\n#else\nimport Crypto\n#endif\n",
        f"{SOURCES}/StaffFeature/Presentation/Views/QRCamera.swift": "import AVFoundation\nimport SwiftUI\n",
        f"{SOURCES}/StaffFeature/Presentation/Views/DoorSound.swift": "import AudioToolbox\n",
        f"{SOURCES}/AmistadDesign/Theme.swift": "import SwiftUI\n",
        f"{SOURCES}/AmistadCore/Storage/ProtectedFiles.swift": (
            "import Foundation\n\npublic struct ProtectedFiles {\n"
            "    public static let root = FileManager.default.temporaryDirectory\n}\n"
        ),
        f"{SOURCES}/AccountFeature/Data/DefaultsUpdateReminders.swift": (
            "import Foundation\n\nstruct DefaultsUpdateReminders {\n    let defaults: UserDefaults = .standard\n}\n"
        ),
        "Apps/Shared/Sources/AppInfo.swift": (
            "import Foundation\n\n/// Un comentario que dice UserDefaults no cuenta.\n"
            "enum AppInfo {\n    static let id = UserDefaults.standard.string(forKey: \"UserDefaults\")\n}\n"
        ),
        f"{TESTS}/AmistadTestSupport/RecordingAPI.swift": (
            "import AmistadAPI\nimport Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n"
        ),
        f"{TESTS}/AmistadAPITests/ClientTests.swift": (
            "@testable import AmistadAPI\nimport XCTest\n\nfinal class ClientTests: XCTestCase {\n    func testNothing() {}\n}\n"
        ),
        "Apps/Shared/Sources/PushManager.swift": "import FirebaseCore\nimport FirebaseMessaging\nimport UserNotifications\n",
        AUTHENTICATOR: "import Auth\nimport AuthenticationServices\nimport AccountFeature\n",
        SERVIDORES: "import AccountFeature\nimport StaffFeature\nimport SwiftUI\n",
        CARD_SHEET: (
            "import Observation\nimport DemoFeature\nimport StripePaymentSheet\nimport SwiftUI\n\n"
            "// Nada que se pague después (OXXO y similares): el comentario no cuenta.\n"
            "func configure(_ configuration: inout PaymentSheet.Configuration) {\n"
            "    configuration.allowsDelayedPaymentMethods = false\n}\n"
        ),
        PLAYER: "import Combine\nimport DemoFeature\nimport SwiftUI\nimport YouTubePlayerKit\n",
        APP: "import DemoFeature\nimport SwiftUI\n",
    }
    tree |= feature_tree("DemoFeature", "Thing")
    tree |= feature_tree("OtherFeature", "Item")
    tree |= feature_tree("AccountFeature", "Profile")
    tree |= feature_tree("StaffFeature", "Shift")
    return tree


def before(path: str, text: str):
    return lambda tree: tree.__setitem__(path, text + tree[path])


def after(path: str, text: str):
    return lambda tree: tree.__setitem__(path, tree[path] + text)


def replace(path: str, text: str):
    return lambda tree: tree.__setitem__(path, text)


PRESENTATION_API = "la presentación importa AmistadAPI"
APP_PREVIEW = "Apps/Amistad/Sources/Preview/AppContainer+Preview.swift"
CONTAINER_PREVIEW = "import SwiftUI\n\nextension AppContainer {\n    static var preview: AppContainer { fatalError() }\n}\n"
# Los almacenes del árbol de la autoprueba.
SELF_TEST_STORES = frozenset({
    f"{SOURCES}/AmistadCore/Storage/ProtectedFiles.swift",
    f"{SOURCES}/AccountFeature/Data/DefaultsUpdateReminders.swift",
    "Apps/Shared/Sources/AppInfo.swift",
})

def resolved(*names: str) -> str:
    pins = [{"identity": name, "kind": "remoteSourceControl", "location": f"https://github.com/x/{name}.git",
             "state": {"revision": "0" * 40, "version": "1.0.0"}} for name in names]
    return json.dumps({"pins": pins, "version": 3}, indent=2)


RESOLVED_LINUX = resolved("swift-asn1", "swift-crypto")
RESOLVED_XCODE = resolved("swift-asn1", "swift-crypto", "firebase-ios-sdk", "supabase-swift")

# (qué se prueba, cambio sobre el árbol base, texto que debe aparecer en algún problema; None = ninguno).
CASES = [
    ("el árbol base está en orden", lambda tree: None, None),
    # Punto 1: todas las formas de escribir un import.
    ("import simple", before(VIEW_MODEL, "import AmistadAPI\n"), PRESENTATION_API),
    ("private import", before(VIEW_MODEL, "private import AmistadAPI\n"), PRESENTATION_API),
    ("internal import", before(VIEW_MODEL, "internal import AmistadAPI\n"), PRESENTATION_API),
    ("public import", before(VIEW_MODEL, "public import AmistadAPI\n"), PRESENTATION_API),
    ("package import", before(VIEW_MODEL, "package import AmistadAPI\n"), PRESENTATION_API),
    ("fileprivate import", before(VIEW_MODEL, "fileprivate import AmistadAPI\n"), PRESENTATION_API),
    ("@testable import", before(VIEW_MODEL, "@testable import AmistadAPI\n"), PRESENTATION_API),
    ("@_exported import", before(VIEW_MODEL, "@_exported import AmistadAPI\n"), PRESENTATION_API),
    ("@preconcurrency import", before(VIEW_MODEL, "@preconcurrency import AmistadAPI\n"), PRESENTATION_API),
    ("atributo con argumentos y modificador", before(VIEW_MODEL, "@_spi(Testing) public import AmistadAPI\n"), PRESENTATION_API),
    ("atributo en la línea anterior", before(VIEW_MODEL, "@preconcurrency\nimport AmistadAPI\n"), PRESENTATION_API),
    ("dos imports en una línea", before(VIEW_MODEL, "import Foundation; import AmistadAPI\n"), PRESENTATION_API),
    ("tres imports pegados", before(VIEW_MODEL, "import Foundation;import Observation;private import AmistadAPI\n"), PRESENTATION_API),
    ("import de un solo tipo", before(VIEW_MODEL, "import struct AmistadAPI.GraphQLClient\n"), PRESENTATION_API),
    ("import con sangría", before(VIEW_MODEL, "    import AmistadAPI\n"), PRESENTATION_API),
    ("import en un comentario o en texto no cuenta", after(
        VIEW_MODEL, '// import AmistadAPI\n/* import AmistadAPI */\nlet sample = "import AmistadAPI"\n'), None),
    ("el dominio importa interfaz", before(DOMAIN, "import SwiftUI; import Foundation\n"), "el dominio importa SwiftUI"),
    ("AmistadDesign importa AmistadCore (el tipo de los iconos)", before(f"{SOURCES}/AmistadDesign/Theme.swift", "import AmistadCore\n"), None),
    ("AmistadDesign importa AmistadAPI", before(f"{SOURCES}/AmistadDesign/Theme.swift", "import AmistadAPI\n"),
     "AmistadDesign (design system) no puede importar AmistadAPI"),
    ("una funcionalidad importa otra", before(VIEW_MODEL, "private import OtherFeature\n"), "una funcionalidad no depende de otra"),
    ("las pruebas importan otra funcionalidad", before(DEMO_TESTS, "@testable import OtherFeature\n"), "las pruebas de DemoFeature importan OtherFeature"),
    ("las pruebas importan interfaz", before(DEMO_TESTS, "@preconcurrency import SwiftUI\n"), "deben correr en Linux"),
    ("la app importa Firebase fuera del envoltorio", before(APP, "@preconcurrency import FirebaseMessaging\n"), "es una librería externa"),
    ("el paquete importa swift-crypto fuera del envoltorio", before(CORE, "internal import Crypto\n"), "es una librería externa"),
    ("el cliente de la API importa CryptoKit fuera de su archivo", before(
        f"{SOURCES}/AmistadAPI/GraphQLClient.swift", "import CryptoKit\n"),
     "solo se importa en Packages/AmistadKit/Sources/AmistadAPI/Cryptography.swift"),
    ("el dominio de Servidores importa CryptoKit", before(DOMAIN, "import CryptoKit\n"), "es una librería externa"),
    ("la app importa Supabase fuera del envoltorio", before(APP, "import Auth\n"), "solo se importa en Apps/Shared/Sources/SupabaseAuthenticator.swift"),
    ("una funcionalidad importa Supabase", before(VIEW_MODEL, "import Auth\n"), "es una librería externa"),
    ("las pruebas importan Supabase", before(DEMO_TESTS, "import Auth\n"), "las pruebas importan la librería externa Auth"),
    ("la app importa Stripe fuera del envoltorio", before(APP, "import StripePaymentSheet\n"),
     "solo se importa en Apps/Amistad/Sources/Payments/StripeCardSheet.swift"),
    ("la app importa una pieza de Stripe fuera del envoltorio", before(APP, "@_spi(STP) import StripeCore\n"),
     "solo se importa en Apps/Amistad/Sources/Payments/StripeCardSheet.swift"),
    ("una funcionalidad importa Stripe", before(VIEW_MODEL, "import StripePaymentSheet\n"), "es una librería externa"),
    ("las pruebas importan Stripe", before(DEMO_TESTS, "import StripePaymentSheet\n"), "las pruebas importan la librería externa StripePaymentSheet"),
    ("Servidores importa Stripe", replace("Apps/Servidores/Sources/ServidoresApp.swift", "import StripePaymentSheet\nimport SwiftUI\n"),
     "solo se importa en Apps/Amistad/Sources/Payments/StripeCardSheet.swift"),
    ("la app importa el reproductor fuera de su archivo", before(APP, "import YouTubePlayerKit\n"),
     "solo se importa en Apps/Amistad/Sources/Player/YouTubePlayerSlot.swift"),
    ("una funcionalidad importa el reproductor", before(SCREEN, "import YouTubePlayerKit\n"), "es una librería externa"),
    ("una pantalla importa PassKit fuera de su archivo", before(SCREEN, "import PassKit\n"),
     "solo se importa en Packages/AmistadKit/Sources/RegistrationFeature/Presentation/Views/WalletPass.swift"),
    # Cada app, sus funcionalidades.
    ("Amistad importa StaffFeature", before(APP, "import StaffFeature\n"), "Amistad importa StaffFeature, que es solo de Servidores"),
    ("Servidores importa una de Amistad", before(SERVIDORES, "import DemoFeature\n"), "Servidores importa DemoFeature, que es solo de Amistad"),
    ("Apps/Shared importa StaffFeature", before(AUTHENTICATOR, "import StaffFeature\n"),
     "Apps/Shared (compila en las dos apps) importa StaffFeature, que es solo de Servidores"),
    ("Apps/Shared importa una de Amistad", before(AUTHENTICATOR, "import DemoFeature\n"),
     "Apps/Shared (compila en las dos apps) importa DemoFeature, que es solo de Amistad"),
    ("Amistad importa las compartidas", before(APP, "import AccountFeature\n"), None),
    ("Network fuera de su archivo", before(SERVIDORES, "import Network\n"),
     "solo se importa en Apps/Servidores/Sources/NetworkWatch.swift"),
    ("una pantalla importa la cámara fuera de su archivo", before(SCREEN, "import AVFoundation\n"),
     "solo se importa en Packages/AmistadKit/Sources/StaffFeature/Presentation/Views/QRCamera.swift"),
    ("la app importa la cámara", before(SERVIDORES, "import AVFoundation\n"),
     "solo se importa en Packages/AmistadKit/Sources/StaffFeature/Presentation/Views/QRCamera.swift"),
    ("una pantalla importa el sonido fuera de su archivo", before(SCREEN, "import AudioToolbox\n"),
     "solo se importa en Packages/AmistadKit/Sources/StaffFeature/Presentation/Views/DoorSound.swift"),
    ("un view model importa la cámara", before(VIEW_MODEL, "import AVFoundation\n"), "importa AVFoundation fuera de AmistadDesign"),
    ("la app importa EventKit", before(APP, "import EventKit\n"),
     "solo se importa en Packages/AmistadKit/Sources/EventsFeature/Presentation/Views/AddToCalendarSheet.swift"),
    ("un view model importa EventKitUI", before(VIEW_MODEL, "import EventKitUI\n"), "importa EventKitUI fuera de AmistadDesign"),
    ("módulo desconocido", before(VIEW_MODEL, "@_implementationOnly import Alamofire\n"), "no está en scripts/check_architecture.py"),
    ("las pruebas usan la ayuda de pruebas", before(DEMO_TESTS, "import AmistadTestSupport\n"), None),
    ("el paquete importa la ayuda de pruebas", before(VIEW_MODEL, "import AmistadTestSupport\n"), "que es solo para las pruebas"),
    ("la app importa la ayuda de pruebas", before(APP, "@testable import AmistadTestSupport\n"), "que es solo para las pruebas"),
    # Punto 3: Codable fuera del dominio.
    ("AmistadCore declara Codable", after(CORE, "extension Day: Codable {}\n"), "Codable en el dominio"),
    ("el dominio declara Decodable en varias líneas", after(
        DOMAIN, "public enum Kind: String,\n    Sendable,\n    Decodable { case a }\n"), "Decodable en el dominio"),
    ("el dominio declara Encodable", after(DOMAIN, "extension Thing: Encodable {}\n"), "Encodable en el dominio"),
    # Punto 3: los tipos de Data/ no salen de Data/.
    ("el dominio nombra un DTO", after(DOMAIN, "public func load(_ dto: ThingDTO) {}\n"), "nombra ThingDTO, que es de Data/"),
    ("el view model nombra el repositorio real", after(
        VIEW_MODEL, "func live() -> GraphQLThingsRepository? { nil }\n"), "nombra GraphQLThingsRepository, que es de Data/"),
    ("la vista nombra un tipo de Data/", after(SCREEN, "let operations = ThingOperations.self\n"), "nombra ThingOperations, que es de Data/"),
    ("Preview/ y <Funcionalidad>.swift sí nombran tipos de Data/", lambda tree: None, None),
    ("un tipo de Data/ de otra funcionalidad no cuenta", after(VIEW_MODEL, "let other: ItemDTO? = nil\n"), None),
    # Punto 3: la vista no nombra repositorios.
    ("un #Preview usa un repositorio falso", after(
        SCREEN, "#Preview { ThingsScreen(model: .preview(repository: FakeThingsRepository())) }\n"), "la vista nombra FakeThingsRepository"),
    ("la vista guarda el protocolo del repositorio", after(
        SCREEN, "struct Extra { let repository: any ThingsRepository }\n"), "la vista nombra ThingsRepository"),
    # Punto 3: cada funcionalidad tiene pruebas.
    ("la carpeta de pruebas no tiene pruebas", replace(
        DEMO_TESTS, "import Testing\n\n// @Test en un comentario no cuenta.\nstruct Helpers {\n    let name = \"func testThing()\"\n}\n"),
     "DemoFeatureTests: no tiene ninguna prueba"),
    ("una prueba de XCTest cuenta", replace(
        DEMO_TESTS, "import XCTest\n\nfinal class ThingsTests: XCTestCase {\n    func testThings() {}\n}\n"), None),
    ("falta la carpeta de pruebas", lambda tree: tree.pop(DEMO_TESTS), "falta Packages/AmistadKit/Tests/DemoFeatureTests"),
    # Un nombre de archivo por módulo (Xcode: «Filename used twice»).
    ("dos archivos con el mismo nombre en un módulo", lambda tree: tree.__setitem__(
        f"{SOURCES}/DemoFeature/Presentation/Views/Thing.swift", "import SwiftUI\n"), "el nombre Thing.swift se repite en el módulo"),
    ("el mismo nombre solo cambia mayúsculas", lambda tree: tree.__setitem__(
        f"{SOURCES}/DemoFeature/Preview/thing.swift", "import AmistadCore\n"), "se repite en el módulo"),
    ("el mismo nombre en dos módulos sí se puede", lambda tree: tree.__setitem__(
        f"{SOURCES}/OtherFeature/Domain/Thing.swift", "import Foundation\n"), None),
    ("en las pruebas de un módulo", lambda tree: tree.__setitem__(
        f"{TESTS}/DemoFeatureTests/Sub/ThingsTests.swift", "import Testing\n"), "el nombre ThingsTests.swift se repite"),
    ("una app y lo compartido", lambda tree: tree.__setitem__(
        "Apps/Amistad/Sources/Navigation/PushManager.swift", "import SwiftUI\n"), "el nombre PushManager.swift se repite"),
    ("dos apps con el mismo nombre sí se puede", lambda tree: tree.__setitem__(
        "Apps/Servidores/Sources/AmistadApp.swift", "import SwiftUI\n"), None),
    # Lo que se guarda en el teléfono, solo en sus almacenes.
    ("un view model usa UserDefaults", after(VIEW_MODEL, "let flag = UserDefaults.standard.bool(forKey: \"x\")\n"),
     "UserDefaults fuera de un almacén"),
    ("una app usa FileManager", after(APP, "let folder = FileManager.default.temporaryDirectory\n"), "FileManager fuera de un almacén"),
    ("la entrada de una funcionalidad nombra UserDefaults", after(
        f"{SOURCES}/DemoFeature/DemoFeature.swift", "public func memory(defaults: UserDefaults) {}\n"), "UserDefaults fuera de un almacén"),
    ("un falso de Preview/ tampoco", after(
        f"{SOURCES}/DemoFeature/Preview/FakeThingsRepository.swift", "let files = FileManager.default\n"), "FileManager fuera de un almacén"),
    ("los almacenes de la lista sí", lambda tree: None, None),
    ("@AppStorage en una vista", after(SCREEN, "struct Flag: View {\n    @AppStorage(\"x\") var x = false\n    var body: some View { EmptyView() }\n}\n"),
     "AppStorage fuera de un almacén"),
    ("escribir en Documents", after(VIEW_MODEL, "func save(_ data: Data) { try? data.write(to: URL.documentsDirectory.appending(path: \"x\")) }\n"),
     "documentsDirectory fuera de un almacén"),
    ("write(to:) con una carpeta de otro lado", after(VIEW_MODEL, "func save(_ data: Data, at url: URL) { try? data.write(to: url) }\n"),
     ".write(to: fuera de un almacén"),
    ("FileHandle en la temporal", after(APP, "let handle = FileHandle(forWritingAtPath: NSTemporaryDirectory() + \"x\")\n"),
     "FileHandle fuera de un almacén"),
    ("un OutputStream a un archivo", after(VIEW_MODEL, "let stream = OutputStream(url: URL(fileURLWithPath: \"/x\"), append: true)\n"),
     "OutputStream fuera de un almacén"),
    ("fopen de C", after(DOMAIN, "let file = fopen(\"/tmp/x\", \"w\")\n"), "fopen fuera de un almacén"),
    ("una caché de URLSession en disco", after(APP, "let cache = URLCache(memoryCapacity: 0, diskCapacity: 50_000_000)\n"),
     "URLCache fuera de un almacén"),
    ("iCloud con la llave y el valor", after(VIEW_MODEL, "func keep() { NSUbiquitousKeyValueStore.default.set(1, forKey: \"x\") }\n"),
     "NSUbiquitousKeyValueStore fuera de un almacén"),
    ("iCloud con CloudKit", after(SERVIDORES, "let cloud = CKContainer.default()\n"), "CKContainer fuera de un almacén"),
    ("STORES nombra un archivo que ya no existe", lambda tree: tree.pop(f"{SOURCES}/AccountFeature/Data/DefaultsUpdateReminders.swift"),
     "STORES nombra Packages/AmistadKit/Sources/AccountFeature/Data/DefaultsUpdateReminders.swift, que no existe"),
    # Lo de Preview/ no entra a producción.
    ("un view model usa un falso por omisión", after(
        VIEW_MODEL, "func make(repository: any ThingsRepository = FakeThingsRepository()) {}\n"),
     "usa FakeThingsRepository, que es de Preview/"),
    ("una app usa un falso", after(APP, "let fake = FakeItemsRepository()\n"), "usa FakeItemsRepository, que es de Preview/"),
    ("el Preview/ de una app sí", lambda tree: tree.__setitem__(
        "Apps/Amistad/Sources/Preview/AppContainer+Preview.swift", "import DemoFeature\n\nlet preview = FakeThingsRepository()\n"), None),
    ("un tipo anidado de Preview/ no cuenta", after(
        f"{SOURCES}/DemoFeature/Preview/FakeThingsRepository.swift", "public enum Samples {\n    public struct Thing2 {}\n}\n"
    ), None),
    ("el contenedor de vista previa fuera de un #Preview", lambda tree: (
        tree.__setitem__(APP_PREVIEW, CONTAINER_PREVIEW), after(APP, "let container = AppContainer.preview\n")(tree),
    ), "usa AppContainer.preview, que es de Preview/"),
    ("el contenedor de vista previa dentro de un #Preview sí", lambda tree: (
        tree.__setitem__(APP_PREVIEW, CONTAINER_PREVIEW),
        after(APP, "#Preview {\n    RootView()\n        .environment(AppContainer.preview)\n}\n")(tree),
    ), None),
    ("un ejemplo de Preview/ sin su tipo", after(VIEW_MODEL, "let first = .sampleThing\n"), "usa .sampleThing, que es de Preview/"),
    ("un ejemplo de Preview/ con su tipo", after(DOMAIN, "let first = ThingsViewModel.sampleThing\n"),
     "usa ThingsViewModel.sampleThing, que es de Preview/"),
    ("la fábrica .preview() fuera de un #Preview", after(
        f"{SOURCES}/DemoFeature/DemoFeature.swift", "let model = ThingsViewModel.preview(repository: nil)\n"),
     "usa ThingsViewModel.preview, que es de Preview/"),
    ("un tipo de Preview/ declarado al principio sí", lambda tree: (
        after(f"{SOURCES}/DemoFeature/Preview/FakeThingsRepository.swift", "@MainActor public final class CounterBox {}\n")(tree),
        after(DOMAIN, "let box: CounterBox? = nil\n")(tree),
    ), "usa CounterBox, que es de Preview/"),
    # El Package.resolved del paquete: solo lo de Linux.
    ("el Package.resolved del paquete con lo de Linux", lambda tree: tree.__setitem__(PACKAGE_RESOLVED, RESOLVED_LINUX), None),
    ("el Package.resolved del paquete reescrito por Xcode", lambda tree: tree.__setitem__(PACKAGE_RESOLVED, RESOLVED_XCODE),
     f"{PACKAGE_RESOLVED} fija firebase-ios-sdk"),
    ("un Package.resolved que no se entiende", lambda tree: tree.__setitem__(PACKAGE_RESOLVED, "{"), "no se puede leer"),
    # El cobro en línea, solo con tarjeta.
    ("la hoja de pago sin apagar los métodos diferidos", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("allowsDelayedPaymentMethods = false", "allowsDelayedPaymentMethods = true")
    ), "StripeCardSheet.swift:8: allowsDelayedPaymentMethods = true: solo se le asigna el literal false"),
    ("apagarlo y después encenderlo en la misma hoja", after(
        CARD_SHEET, "func reopen(_ configuration: inout PaymentSheet.Configuration) {\n"
        "    configuration.allowsDelayedPaymentMethods = true\n}\n"
    ), "StripeCardSheet.swift:11: allowsDelayedPaymentMethods = true: solo se le asigna el literal false"),
    ("asignarle algo que no es el literal false", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("allowsDelayedPaymentMethods = false", "allowsDelayedPaymentMethods = offersCash")
    ), "allowsDelayedPaymentMethods = offersCash: solo se le asigna el literal false"),
    ("encenderlo en otro archivo", after(VIEW_MODEL, "func sheet(_ c: inout Configuration) { c.allowsDelayedPaymentMethods = true }\n"),
     "allowsDelayedPaymentMethods = true: solo se le asigna el literal false"),
    ("cambiarlo con toggle()", after(
        CARD_SHEET, "func flip(_ c: inout PaymentSheet.Configuration) {\n    c.allowsDelayedPaymentMethods.toggle()\n}\n"
    ), "StripeCardSheet.swift:11: allowsDelayedPaymentMethods.toggle(): solo se le asigna el literal false"),
    ("un valor que sigue en el renglón siguiente", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("allowsDelayedPaymentMethods = false\n",
                                             "allowsDelayedPaymentMethods = false\n        || offersCash\n")
    ), "allowsDelayedPaymentMethods = false || offersCash: solo se le asigna el literal false"),
    ("la sentencia del renglón siguiente no es parte del valor", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("allowsDelayedPaymentMethods = false\n",
                                             "allowsDelayedPaymentMethods = false\n\n    configuration.returnURL = nil\n")
    ), None),
    ("compararlo no es asignarlo", after(
        CARD_SHEET, "let delayed = PaymentSheet.Configuration().allowsDelayedPaymentMethods == false\n"
    ), None),
    ("la hoja de pago que no dice nada de los métodos diferidos", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("    configuration.allowsDelayedPaymentMethods = false\n", "")
    ), "allowsDelayedPaymentMethods = false"),
    ("apagarlo solo en un comentario no cuenta", lambda tree: tree.__setitem__(
        CARD_SHEET, tree[CARD_SHEET].replace("    configuration.allowsDelayedPaymentMethods = false\n",
                                             "    // configuration.allowsDelayedPaymentMethods = false\n")
    ), "allowsDelayedPaymentMethods = false"),
    ("un texto que promete OXXO", after(VIEW_MODEL, 'let pay = "Paga en OXXO antes de 3 días."\n'), "menciona «OXXO»"),
    ("un texto que promete transferencia, en una interpolación", after(
        SCREEN, 'let text = "Total \\(total). También por transferencia."\n'
    ), "menciona «transferencia»"),
    ("un texto de varias líneas que promete SPEI", after(APP, 'let note = """\n    Puedes pagar con\n    SPEI.\n    """\n'),
     "menciona «SPEI»"),
    ("la palabra en un comentario o en un nombre no cuenta", after(
        VIEW_MODEL, "// Antes se pagaba en OXXO.\nlet transferencia = 1\nlet text = \"Con tarjeta\"\n"
    ), None),
    # La anatomía.
    ("falta Preview/", lambda tree: tree.pop(f"{SOURCES}/DemoFeature/Preview/FakeThingsRepository.swift"), "falta la carpeta Preview/"),
]


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        for index, (title, change, expected) in enumerate(CASES):
            root = pathlib.Path(folder) / str(index)
            tree = base_tree()
            change(tree)
            for relative, text in tree.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
            _, problems = run(Layout(root, stores=SELF_TEST_STORES))
            if expected is None and problems:
                failures.append(f"«{title}»: no debía haber problemas y hubo:\n    " + "\n    ".join(problems))
            elif expected is not None and not any(expected in problem for problem in problems):
                found = "\n    ".join(problems) or "(ninguno)"
                failures.append(f"«{title}»: se esperaba «{expected}» y hubo:\n    {found}")
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(f"autoprueba: {len(failures)} de {len(CASES)} casos fallaron")
    print(f"autoprueba en orden: {len(CASES)} casos")


if __name__ == "__main__":
    main()
