#!/usr/bin/env python3
"""Revisa el manifiesto de privacidad (`PrivacyInfo.xcprivacy`) de cada app contra su código.

Falla si:

- falta el manifiesto de una app (`Apps/<App>/Resources/PrivacyInfo.xcprivacy`), no es un plist válido o le falta una
  de las cuatro llaves que pide Apple (`NSPrivacyTracking`, `NSPrivacyTrackingDomains`, `NSPrivacyCollectedDataTypes`,
  `NSPrivacyAccessedAPITypes`);
- declara rastreo (`NSPrivacyTracking` verdadero o dominios de rastreo);
- una categoría, una razón, un tipo de dato o un propósito no está en las listas de Apple, o la razón es de otra
  categoría;
- un dato recolectado no está ligado a la identidad, es para rastreo o no dice para qué es;
- el código que entra a esa app usa una API de «razón obligatoria» que el manifiesto no declara, o el manifiesto
  declara una que el código no usa. El código de la app es `Apps/Shared/Sources`, `Apps/<App>/Sources` y los módulos
  de `Packages/AmistadKit/Sources`, menos los que según `project.yml` solo usa la otra app (un módulo que no es
  producto de ninguna cuenta para las dos). Lo de Firebase, Supabase y Stripe lo declaran sus propios manifiestos.

Los comentarios y el texto entre comillas no cuentan.

    python3 scripts/check_privacy.py               # revisa el repositorio
    python3 scripts/check_privacy.py --self-test   # prueba el propio script con casos armados
"""
from __future__ import annotations

import pathlib
import plistlib
import re
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from check_architecture import code  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS = ("Amistad", "Servidores")
# Lo que entra a todas las apps aunque `project.yml` no lo nombre como producto (lo importan los demás).
BASE_MODULES = ("AmistadCore", "AmistadAPI", "AmistadDesign")

# Las API de «razón obligatoria» de Apple, por categoría: los nombres que las delatan en Swift.
REQUIRED_REASON = {
    "NSPrivacyAccessedAPICategoryUserDefaults": re.compile(r"\bUserDefaults\b|\bNSUserDefaults\b"),
    "NSPrivacyAccessedAPICategoryFileTimestamp": re.compile(
        r"\b(?:creationDate|modificationDate|contentModificationDate|contentAccessDate|creationDateKey|"
        r"contentModificationDateKey|contentAccessDateKey|attributesOfItem|fileModificationDate|fileCreationDate|"
        r"getattrlist|fgetattrlist|getattrlistbulk|fstat|lstat|fstatat)\b"
        r"|\bstat\s*\("
    ),
    "NSPrivacyAccessedAPICategorySystemBootTime": re.compile(r"\b(?:systemUptime|mach_absolute_time)\b"),
    "NSPrivacyAccessedAPICategoryDiskSpace": re.compile(
        r"\b(?:volumeAvailableCapacity\w*|volumeTotalCapacity\w*|systemFreeSize|systemSize|statfs|statvfs|fstatfs)\b"
    ),
    "NSPrivacyAccessedAPICategoryActiveKeyboards": re.compile(r"\bactiveInputModes\b"),
}

PURPOSE_APP = "NSPrivacyCollectedDataTypePurposeAppFunctionality"

# Las listas de Apple («Describing use of required reason API» y «Describing data use in privacy manifests»).
REASONS = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "NSPrivacyAccessedAPICategoryActiveKeyboards": {"3EC4.1", "54BD.1"},
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
}
DATA_TYPES = {"NSPrivacyCollectedDataType" + name for name in (
    "Name", "EmailAddress", "PhoneNumber", "PhysicalAddress", "OtherUserContactInfo",
    "Health", "Fitness",
    "PaymentInfo", "CreditInfo", "OtherFinancialInfo",
    "PreciseLocation", "CoarseLocation",
    "SensitiveInfo", "Contacts",
    "EmailsOrTextMessages", "PhotosorVideos", "AudioData", "GameplayContent", "CustomerSupport", "OtherUserContent",
    "BrowsingHistory", "SearchHistory",
    "UserID", "DeviceID",
    "PurchaseHistory",
    "ProductInteraction", "AdvertisingData", "OtherUsageData",
    "CrashData", "PerformanceData", "OtherDiagnosticData",
    "EnvironmentScanning", "Hands", "Head",
    "OtherDataTypes",
)}
PURPOSES = {"NSPrivacyCollectedDataTypePurpose" + name for name in (
    "ThirdPartyAdvertising", "DeveloperAdvertising", "Analytics", "ProductPersonalization", "AppFunctionality", "Other",
)}
REQUIRED_KEYS = ("NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes", "NSPrivacyAccessedAPITypes")


def manifest_path(root: pathlib.Path, app: str) -> pathlib.Path:
    return root / "Apps" / app / "Resources" / "PrivacyInfo.xcprivacy"


def app_products(root: pathlib.Path, app: str) -> set[str]:
    """Los productos de AmistadKit que usa la app según `project.yml`: los del template `App` y los del target."""
    text = (root / "project.yml").read_text(encoding="utf-8")
    sections: dict[str, str] = {}
    current = None
    for line in text.splitlines():
        top = re.match(r"^(\w+):", line)
        if top:
            current = top.group(1)
            continue
        entry = re.match(r"^  (\w+):\s*$", line)
        if entry and current in ("targetTemplates", "targets"):
            sections[entry.group(1)] = ""
            last = entry.group(1)
            continue
        if current in ("targetTemplates", "targets") and sections and line.startswith("    "):
            sections[last] += line + "\n"
    products: set[str] = set()
    for name in ("App", app):
        block = sections.get(name, "")
        products |= set(re.findall(r"- package: AmistadKit\s+product: (\w+)", block))
    return products


def app_modules(root: pathlib.Path, app: str) -> list[str]:
    """Los módulos del paquete que cuentan para `app`: todos menos los que solo usa otra app según `project.yml` (uno
    que no es producto de ninguna, o que nadie nombra, cuenta para las dos)."""
    sources = root / "Packages" / "AmistadKit" / "Sources"
    modules = sorted(path.name for path in sources.iterdir() if path.is_dir()) if sources.is_dir() else []
    mine = app_products(root, app) | set(BASE_MODULES)
    others: set[str] = set()
    for other in APPS:
        if other != app:
            others |= app_products(root, other)
    return [module for module in modules if module in mine or module not in others]


def app_sources(root: pathlib.Path, app: str) -> list[pathlib.Path]:
    folders = [root / "Apps" / "Shared" / "Sources", root / "Apps" / app / "Sources"]
    for module in app_modules(root, app):
        folders.append(root / "Packages" / "AmistadKit" / "Sources" / module)
    files: list[pathlib.Path] = []
    for folder in folders:
        if folder.is_dir():
            files += sorted(path for path in folder.rglob("*.swift") if "Preview" not in path.parts)
    return files


def used_categories(root: pathlib.Path, app: str) -> dict[str, str]:
    """Cada categoría que usa el código de la app, con el primer lugar donde aparece."""
    used: dict[str, str] = {}
    for path in app_sources(root, app):
        for number, line in enumerate(code(path).splitlines(), start=1):
            for category, pattern in REQUIRED_REASON.items():
                if category not in used and pattern.search(line):
                    used[category] = f"{path.relative_to(root)}:{number}"
    return used


def check_app(root: pathlib.Path, app: str, problems: list[str]) -> None:
    path = manifest_path(root, app)
    name = str(path.relative_to(root))
    if not path.is_file():
        problems.append(f"{name}: falta el manifiesto de privacidad de {app} (App Store Connect contesta ITMS-91053)")
        return
    try:
        manifest = plistlib.loads(path.read_bytes())
    except Exception as error:  # plistlib lanza varios tipos según lo que esté roto
        problems.append(f"{name}: no es un plist válido ({error})")
        return
    if not isinstance(manifest, dict):
        problems.append(f"{name}: no es un diccionario")
        return
    for key in REQUIRED_KEYS:
        if key not in manifest:
            problems.append(f"{name}: falta la llave {key} (Apple pide las cuatro, aunque vayan vacías)")
    if manifest.get("NSPrivacyTracking") is not False:
        problems.append(f"{name}: NSPrivacyTracking tiene que ser falso (la app no rastrea)")
    domains = manifest.get("NSPrivacyTrackingDomains")
    if domains is not None and domains != []:
        problems.append(f"{name}: no hay dominios de rastreo (NSPrivacyTrackingDomains vacío)")

    declared: dict[str, list[str]] = {}
    for entry in manifest.get("NSPrivacyAccessedAPITypes") or []:
        category = entry.get("NSPrivacyAccessedAPIType") if isinstance(entry, dict) else None
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons") if isinstance(entry, dict) else None
        if not isinstance(category, str) or not isinstance(reasons, list) or not reasons:
            problems.append(f"{name}: cada API declarada lleva su categoría y al menos una razón")
            continue
        if category not in REASONS:
            problems.append(f"{name}: {category} no es una categoría de Apple")
            continue
        for reason in reasons:
            if reason not in REASONS[category]:
                problems.append(f"{name}: {reason} no es una razón de {category} (son {', '.join(sorted(REASONS[category]))})")
        declared[category] = reasons
    used = used_categories(root, app)
    for category, place in sorted(used.items()):
        if category not in declared:
            problems.append(f"{name}: el código de {app} usa {category} ({place}) y el manifiesto no lo declara")
    for category in sorted(declared):
        if category not in used:
            problems.append(f"{name}: declara {category} y el código de {app} no lo usa")

    collected = manifest.get("NSPrivacyCollectedDataTypes")
    if not isinstance(collected, list) or not collected:
        problems.append(f"{name}: faltan los datos que la app manda al servidor (NSPrivacyCollectedDataTypes)")
        return
    for entry in collected:
        kind = entry.get("NSPrivacyCollectedDataType") if isinstance(entry, dict) else None
        if not isinstance(kind, str):
            problems.append(f"{name}: un dato recolectado sin NSPrivacyCollectedDataType")
            continue
        if kind not in DATA_TYPES:
            problems.append(f"{name}: {kind} no es un tipo de dato de Apple")
        for purpose in entry.get("NSPrivacyCollectedDataTypePurposes") or []:
            if purpose not in PURPOSES:
                problems.append(f"{name}: {purpose} no es un propósito de Apple")
        if entry.get("NSPrivacyCollectedDataTypeLinked") is not True:
            problems.append(f"{name}: {kind} va ligado a la identidad (la cuenta)")
        if entry.get("NSPrivacyCollectedDataTypeTracking") is not False:
            problems.append(f"{name}: {kind} no se usa para rastrear")
        if PURPOSE_APP not in (entry.get("NSPrivacyCollectedDataTypePurposes") or []):
            problems.append(f"{name}: {kind} es para que la app funcione ({PURPOSE_APP})")


def run(root: pathlib.Path) -> list[str]:
    problems: list[str] = []
    for app in APPS:
        check_app(root, app, problems)
    return problems


def main() -> None:
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return
    if sys.argv[1:]:
        sys.exit("uso: python3 scripts/check_privacy.py [--self-test]")
    problems = run(ROOT)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        sys.exit(f"{len(problems)} problema(s) de privacidad. Ver docs/ARQUITECTURA.md, «Privacidad».")
    print("privacidad en orden: " + ", ".join(APPS))


# MARK: - Autoprueba

PROJECT = """name: Amistad
targetTemplates:
  App:
    dependencies:
      - package: AmistadKit
        product: AccountFeature
targets:
  Amistad:
    templates: [App]
    dependencies:
      - package: AmistadKit
        product: HomeFeature
  Servidores:
    templates: [App]
    dependencies:
      - package: AmistadKit
        product: StaffFeature
"""


def manifest(categories: list[str], tracking: bool = False, collected: list[dict] | None = None) -> bytes:
    return plistlib.dumps({
        "NSPrivacyTracking": tracking,
        "NSPrivacyTrackingDomains": [],
        "NSPrivacyAccessedAPITypes": [
            {"NSPrivacyAccessedAPIType": category, "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]} for category in categories
        ],
        "NSPrivacyCollectedDataTypes": collected if collected is not None else [{
            "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeName",
            "NSPrivacyCollectedDataTypeLinked": True,
            "NSPrivacyCollectedDataTypeTracking": False,
            "NSPrivacyCollectedDataTypePurposes": [PURPOSE_APP],
        }],
    })


DEFAULTS = "NSPrivacyAccessedAPICategoryUserDefaults"
TIMESTAMP = "NSPrivacyAccessedAPICategoryFileTimestamp"
AMISTAD = "Apps/Amistad/Resources/PrivacyInfo.xcprivacy"
SERVIDORES = "Apps/Servidores/Resources/PrivacyInfo.xcprivacy"


def base_tree() -> dict[str, object]:
    return {
        "project.yml": PROJECT,
        "Apps/Shared/Sources/AppInfo.swift": "import Foundation\n\nlet id = UserDefaults.standard.string(forKey: \"id\")\n",
        "Apps/Amistad/Sources/Root.swift": "import Foundation\n\n// stat( en un comentario no cuenta.\nlet title = \"systemUptime\"\n",
        "Apps/Servidores/Sources/Root.swift": "import Foundation\n",
        "Packages/AmistadKit/Sources/HomeFeature/Data/Store.swift": "import Foundation\n",
        "Packages/AmistadKit/Sources/StaffFeature/Data/Store.swift": "import Foundation\n",
        AMISTAD: manifest([DEFAULTS]),
        SERVIDORES: manifest([DEFAULTS]),
    }


def setting(path: str, value: object):
    return lambda tree: tree.__setitem__(path, value)


CASES = [
    ("el árbol base está en orden", lambda tree: None, None),
    ("falta el manifiesto de una app", lambda tree: tree.pop(SERVIDORES), "falta el manifiesto de privacidad de Servidores"),
    ("no es un plist", setting(AMISTAD, b"<plist><dict><key>roto"), "no es un plist válido"),
    ("declara rastreo", setting(AMISTAD, manifest([DEFAULTS], tracking=True)), "NSPrivacyTracking tiene que ser falso"),
    ("una API sin razón", setting(AMISTAD, plistlib.dumps({
        "NSPrivacyTracking": False,
        "NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": DEFAULTS, "NSPrivacyAccessedAPITypeReasons": []}],
        "NSPrivacyCollectedDataTypes": [],
    })), "al menos una razón"),
    ("el código de una funcionalidad de la app usa fechas de archivos", setting(
        "Packages/AmistadKit/Sources/HomeFeature/Data/Store.swift",
        "import Foundation\n\nlet date = try? FileManager.default.attributesOfItem(atPath: \"x\")[.modificationDate]\n"),
     "el código de Amistad usa NSPrivacyAccessedAPICategoryFileTimestamp"),
    ("una funcionalidad que la otra app no usa no cuenta para ella", setting(
        "Packages/AmistadKit/Sources/StaffFeature/Data/Store.swift", "import Foundation\n\nlet up = ProcessInfo.processInfo.systemUptime\n"),
     "el código de Servidores usa NSPrivacyAccessedAPICategorySystemBootTime"),
    ("lo de Preview/ no cuenta", setting(
        "Packages/AmistadKit/Sources/HomeFeature/Preview/Fake.swift", "import Foundation\n\nlet up = mach_absolute_time()\n"), None),
    ("declara una que no se usa", setting(SERVIDORES, manifest([DEFAULTS, TIMESTAMP])),
     "declara NSPrivacyAccessedAPICategoryFileTimestamp y el código de Servidores no lo usa"),
    ("falta una que se usa", setting(SERVIDORES, manifest([])), "usa NSPrivacyAccessedAPICategoryUserDefaults"),
    ("sin datos recolectados", setting(AMISTAD, manifest([DEFAULTS], collected=[])), "faltan los datos que la app manda"),
    ("un dato para rastrear", setting(AMISTAD, manifest([DEFAULTS], collected=[{
        "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeEmailAddress",
        "NSPrivacyCollectedDataTypeLinked": True,
        "NSPrivacyCollectedDataTypeTracking": True,
        "NSPrivacyCollectedDataTypePurposes": [PURPOSE_APP],
    }])), "NSPrivacyCollectedDataTypeEmailAddress no se usa para rastrear"),
    ("una razón inventada", setting(AMISTAD, plistlib.dumps({
        "NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [], "NSPrivacyCollectedDataTypes": [],
        "NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": DEFAULTS, "NSPrivacyAccessedAPITypeReasons": ["ZZ99.9"]}],
    })), "ZZ99.9 no es una razón de NSPrivacyAccessedAPICategoryUserDefaults"),
    ("la razón de otra categoría", setting(AMISTAD, plistlib.dumps({
        "NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [], "NSPrivacyCollectedDataTypes": [],
        "NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": DEFAULTS, "NSPrivacyAccessedAPITypeReasons": ["35F9.1"]}],
    })), "35F9.1 no es una razón de NSPrivacyAccessedAPICategoryUserDefaults"),
    ("una categoría que no existe", setting(AMISTAD, plistlib.dumps({
        "NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [], "NSPrivacyCollectedDataTypes": [],
        "NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefault", "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}],
    })), "NSPrivacyAccessedAPICategoryUserDefault no es una categoría de Apple"),
    ("un tipo de dato mal escrito", setting(AMISTAD, manifest([DEFAULTS], collected=[{
        "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeEmail",
        "NSPrivacyCollectedDataTypeLinked": True,
        "NSPrivacyCollectedDataTypeTracking": False,
        "NSPrivacyCollectedDataTypePurposes": [PURPOSE_APP, "NSPrivacyCollectedDataTypePurposeAnalitycs"],
    }])), "NSPrivacyCollectedDataTypeEmail no es un tipo de dato de Apple"),
    ("un propósito mal escrito", setting(AMISTAD, manifest([DEFAULTS], collected=[{
        "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeName",
        "NSPrivacyCollectedDataTypeLinked": True,
        "NSPrivacyCollectedDataTypeTracking": False,
        "NSPrivacyCollectedDataTypePurposes": [PURPOSE_APP, "NSPrivacyCollectedDataTypePurposeAnalitycs"],
    }])), "NSPrivacyCollectedDataTypePurposeAnalitycs no es un propósito de Apple"),
    ("sin NSPrivacyTrackingDomains", setting(SERVIDORES, plistlib.dumps({
        key: item for key, item in plistlib.loads(manifest([DEFAULTS])).items() if key != "NSPrivacyTrackingDomains"
    })), "falta la llave NSPrivacyTrackingDomains"),
    ("fileModificationDate() cuenta como fecha de archivo", setting(
        "Packages/AmistadKit/Sources/HomeFeature/Data/Store.swift",
        "import Foundation\n\nlet date = (attributes as NSDictionary).fileModificationDate()\n"),
     "el código de Amistad usa NSPrivacyAccessedAPICategoryFileTimestamp"),
    ("fgetattrlist cuenta como fecha de archivo", setting(
        "Packages/AmistadKit/Sources/StaffFeature/Data/Store.swift", "import Darwin\n\nlet result = fgetattrlist(fd, &list, &buffer, size, 0)\n"),
     "el código de Servidores usa NSPrivacyAccessedAPICategoryFileTimestamp"),
    ("un módulo que no es producto de ninguna app cuenta para las dos", setting(
        "Packages/AmistadKit/Sources/NuevaFeature/Data/Uptime.swift", "import Foundation\n\nlet up = ProcessInfo.processInfo.systemUptime\n"),
     "el código de Servidores usa NSPrivacyAccessedAPICategorySystemBootTime"),
    ("un dato sin ligar ni propósito", setting(AMISTAD, manifest([DEFAULTS], collected=[{
        "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypePhoneNumber",
        "NSPrivacyCollectedDataTypeLinked": False,
        "NSPrivacyCollectedDataTypeTracking": False,
        "NSPrivacyCollectedDataTypePurposes": [],
    }])), "NSPrivacyCollectedDataTypePhoneNumber va ligado a la identidad"),
]


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        for index, (title, change, expected) in enumerate(CASES):
            root = pathlib.Path(folder) / str(index)
            tree = base_tree()
            change(tree)
            for relative, content in tree.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                if isinstance(content, bytes):
                    path.write_bytes(content)
                else:
                    path.write_text(str(content), encoding="utf-8")
            problems = run(root)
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
