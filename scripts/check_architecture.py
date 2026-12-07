#!/usr/bin/env python3
"""Revisa que el código respete las reglas de docs/ARQUITECTURA.md. Falla la compilación si no.

Revisa los `import` de cada archivo .swift según dónde vive:

- un archivo de `Domain/` importa algo que no sea `Foundation` o `AmistadCore`;
- un archivo de `Presentation/` importa `AmistadAPI`;
- una funcionalidad importa a otra;
- un archivo del paquete importa SwiftUI (o cualquier otra pieza de interfaz: UIKit, `AmistadDesign`…)
  fuera de `AmistadDesign` o de una carpeta `Presentation/Views/`. Las apps (`Apps/`) son interfaz;
- una librería externa se importa fuera de su archivo envoltorio.

Además, cada capa solo importa lo que dice la tabla de capas del documento (lo que no está en la lista
de una capa no se permite ahí), y cada funcionalidad tiene la misma forma: `Domain/`, `Data/Operations/`,
`Presentation/Views/`, `Preview/` y `<Funcionalidad>.swift`.

    python3 scripts/check_architecture.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PACKAGE = ROOT / "Packages" / "AmistadKit"
SOURCES = PACKAGE / "Sources"
TESTS = PACKAGE / "Tests"
APPS = ROOT / "Apps"

BASE_MODULES = {"AmistadCore", "AmistadAPI", "AmistadDesign"}

# Librerías externas y el único archivo que puede importarlas.
WRAPPERS = {
    "FirebaseCore": "Apps/Shared/Sources/PushManager.swift",
    "FirebaseMessaging": "Apps/Shared/Sources/PushManager.swift",
    # swift-crypto, solo en Linux: la huella de las operaciones registradas.
    "Crypto": "Packages/AmistadKit/Sources/AmistadAPI/GraphQLOperation.swift",
    # CryptoKit es de Apple, pero no existe en Linux: va en el mismo archivo que su reemplazo.
    "CryptoKit": "Packages/AmistadKit/Sources/AmistadAPI/GraphQLOperation.swift",
}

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
    "MapKit",
    "AVFoundation",
    "VisionKit",
    "AuthenticationServices",
    "SafariServices",
    "Combine",
}

TESTING = {"Testing", "XCTest"}

IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([\w.]+)")


def features() -> list[str]:
    return sorted(p.name for p in SOURCES.iterdir() if p.is_dir() and p.name.endswith("Feature"))


def imports(path: pathlib.Path) -> list[tuple[int, str]]:
    found = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        match = IMPORT.match(line)
        if match:
            found.append((number, match.group(1).split(".")[0]))
    return found


def allowed_for(path: pathlib.Path, all_features: list[str]) -> tuple[str, set[str]] | None:
    """La capa de un archivo y lo que puede importar. `None` para lo que no se revisa por capa."""
    relative = path.relative_to(SOURCES)
    module = relative.parts[0]
    if module == "AmistadCore":
        return "AmistadCore (dominio compartido)", {"Foundation"}
    if module == "AmistadAPI":
        return "AmistadAPI (transporte)", {"Foundation", "FoundationNetworking", "AmistadCore"}
    if module == "AmistadDesign":
        return "AmistadDesign (design system)", (INTERFACE - {"AmistadDesign"}) | PORTABLE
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


def check_package(all_features: list[str], problems: list[str]) -> None:
    for path in sorted(SOURCES.rglob("*.swift")):
        relative = path.relative_to(ROOT)
        module = path.relative_to(SOURCES).parts[0]
        rule = allowed_for(path, all_features)
        for number, name in imports(path):
            where = f"{relative}:{number}"
            if name in WRAPPERS:
                if str(relative) != WRAPPERS[name]:
                    problems.append(f"{where}: {name} es una librería externa; solo se importa en {WRAPPERS[name]}")
                continue
            if name in all_features:
                if name != module:
                    who = module if module in all_features else f"{module}, que es base,"
                    problems.append(f"{where}: {who} importa {name}: una funcionalidad no depende de otra")
                continue
            if rule is None:
                continue
            layer, allowed = rule
            if name not in allowed:
                problems.append(f"{where}: {explain(name, layer)}")


def check_tests(all_features: list[str], problems: list[str]) -> None:
    for path in sorted(TESTS.rglob("*.swift")):
        relative = path.relative_to(ROOT)
        target = path.relative_to(TESTS).parts[0]
        own = target.removesuffix("Tests")
        for number, name in imports(path):
            if name in all_features and name != own:
                problems.append(f"{relative}:{number}: las pruebas de {own} importan {name}")
            elif name in INTERFACE:
                problems.append(f"{relative}:{number}: las pruebas importan {name}; deben correr en Linux")
            elif name in WRAPPERS:
                problems.append(f"{relative}:{number}: las pruebas importan la librería externa {name}")


def check_apps(problems: list[str]) -> None:
    for path in sorted(APPS.rglob("*.swift")):
        relative = path.relative_to(ROOT)
        for number, name in imports(path):
            if name in WRAPPERS and str(relative) != WRAPPERS[name]:
                problems.append(f"{relative}:{number}: {name} es una librería externa; solo se importa en {WRAPPERS[name]}")


def check_known_modules(all_features: list[str], problems: list[str]) -> None:
    """Un módulo que el script no conoce es una dependencia nueva: hay que decidir su regla aquí."""
    known = BASE_MODULES | set(all_features) | PORTABLE | INTERFACE | TESTING | set(WRAPPERS)
    for folder in (SOURCES, TESTS, APPS):
        for path in sorted(folder.rglob("*.swift")):
            for number, name in imports(path):
                if name not in known:
                    problems.append(
                        f"{path.relative_to(ROOT)}:{number}: {name} no está en scripts/check_architecture.py; "
                        "si es una librería externa, agrégala a WRAPPERS con su archivo envoltorio"
                    )


def check_anatomy(all_features: list[str], problems: list[str]) -> None:
    for feature in all_features:
        folder = SOURCES / feature
        for required in ("Domain", "Data/Operations", "Presentation/Views", "Preview"):
            if not (folder / required).is_dir():
                problems.append(f"{folder.relative_to(ROOT)}: falta la carpeta {required}/")
        if not (folder / f"{feature}.swift").is_file():
            problems.append(f"{folder.relative_to(ROOT)}: falta {feature}.swift, la entrada pública de la funcionalidad")
        for path in folder.iterdir():
            if path.is_file() and path.name != f"{feature}.swift":
                problems.append(f"{path.relative_to(ROOT)}: fuera de Domain/, Data/, Presentation/ o Preview/")
            if path.is_dir() and path.name not in ("Domain", "Data", "Presentation", "Preview"):
                problems.append(f"{path.relative_to(ROOT)}: carpeta que no está en la anatomía de una funcionalidad")
        for path in (folder / "Data" / "Operations").glob("*"):
            if path.suffix != ".graphql":
                problems.append(f"{path.relative_to(ROOT)}: en Data/Operations/ solo van archivos .graphql")
        if not (TESTS / f"{feature}Tests").is_dir():
            problems.append(f"{feature}: falta Packages/AmistadKit/Tests/{feature}Tests")


def main() -> None:
    all_features = features()
    if not all_features:
        sys.exit("No se encontró ninguna funcionalidad en Packages/AmistadKit/Sources.")
    problems: list[str] = []
    check_package(all_features, problems)
    check_tests(all_features, problems)
    check_apps(problems)
    check_known_modules(all_features, problems)
    check_anatomy(all_features, problems)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        sys.exit(f"{len(problems)} problema(s) de arquitectura. Ver docs/ARQUITECTURA.md.")
    print(f"arquitectura en orden: {len(all_features)} funcionalidades")


if __name__ == "__main__":
    main()
