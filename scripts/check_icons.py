#!/usr/bin/env python3
"""Revisa que las apps usen los iconos propios de Amistad (`Design/Icons/`, ver su README).

Falla si:

- un archivo de las apps o del paquete (`Apps/`, `Packages/AmistadKit/Sources/`; las pruebas no dibujan) nombra un
  símbolo del sistema: `systemName:`, `systemImage:`, `systemImageName:` o `systemSymbolName:` (`Image(systemName:)`,
  `Label(_:systemImage:)`, `UIImage(systemName:)`…, también con el nombre o los dos puntos en otro renglón), o usa un
  atajo que dibuja uno sin nombrarlo: `UIImage.add`, `.remove`, `.actions`, `.checkmark`, `.strokedCheckmark`; un botón
  del sistema de UIKit (`UIBarButtonItem(systemItem:)`, `UIButton(type: .close)`…); un `Button` con `role: .close` o
  `.confirm` (o `ButtonRole.close`); `ContentUnavailableView.search`; `ShareLink` sin etiqueta propia (ni clausura
  final ni `label:`: dibuja `square.and.arrow.up`). No ve los atajos que solo se distinguen por el tipo
  (`let a: UIImage = .checkmark`, `UIImageView(image: .actions)`, `let r: ImageResource = .inicio`). Tampoco un
  modificador que solo sirve con ellos (`symbolVariant`, `symbolRenderingMode`, `symbolEffect`, `imageScale`). Solo se
  permite en un archivo que la lista de los que se quedan («kept» de `Design/Icons/icons.json`) nombre con su motivo;
  hoy ninguno. **Lo que iOS dibuja por su cuenta** (el regreso, un `Picker` de menú, el campo de búsqueda…) no lo nombra
  el código y esta revisión no lo ve: va en esa lista y se revisa a mano;
- un texto entre comillas (sin los espacios de las orillas) es uno de los símbolos que el juego reemplaza y que tiene
  un punto (`"checkmark.circle.fill"`, `"person.2"`…): es un nombre de símbolo guardado para dibujarlo después. Los de
  una sola palabra (`calendar`, `phone`) también son palabras de la API y no se buscan;
- un archivo nombra a mano un conjunto del catálogo de iconos (`Image("inicio")`, `Image(decorative: "…")`,
  `UIImage(named: "…")`, `image: "…"`, `ImageResource(name: "…")`; se compara el texto del argumento, no los demás
  del renglón), salvo el que los dibuja (`DRAWING`): las pantallas piden el icono por su caso (`IconImage(.home)`).
  Otras imágenes (un logo, una dirección) no son de esta regla. Dentro de `AmistadDesign`, donde está el catálogo,
  tampoco el recurso que genera Xcode (`Image(.inicio)`, `ImageResource.inicio`) ni una imagen por un nombre en una
  variable (`Image(nombre, bundle: .module)`) fuera de `DRAWING`;
- un caso de `AmistadIcon` no tiene su conjunto en el catálogo (ni su relleno, si dice tenerlo) o un conjunto del
  catálogo no tiene caso;
- el catálogo, el tipo o la tabla del README no son lo que genera `scripts/generate_icons.py` a partir de los SVG y de
  `icons.json` (un SVG cambiado, uno de más o de menos, un Contents.json distinto): se arregla corriéndolo. También si
  en `Design/Icons/` hay algo que el generador no usa (los archivos ocultos del sistema no cuentan, ni ahí ni en el
  catálogo).

Los comentarios y el texto entre comillas no cuentan (salvo para las reglas de los textos y de los nombres).

    python3 scripts/check_icons.py               # revisa el repositorio
    python3 scripts/check_icons.py --self-test   # prueba el propio script con casos armados
"""
from __future__ import annotations

import json
import pathlib
import re
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import generate_icons as generator  # noqa: E402
from check_architecture import scan  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Donde vive el código que dibuja (las pruebas no).
FOLDERS = ("Apps", "Packages/AmistadKit/Sources")
# El único archivo que nombra los conjuntos del catálogo.
DRAWING = "Packages/AmistadKit/Sources/AmistadDesign/Components/Icons.swift"

# Lo que nombra un símbolo del sistema o lo dibuja sin nombrarlo. Se busca en el archivo entero (sin comentarios ni
# textos), así que un argumento partido en dos renglones también cuenta.
SYSTEM_SYMBOL = (
    (re.compile(r"\bsystem(?:Name|Image|ImageName|SymbolName)\s*:"), "nombra un símbolo del sistema"),
    (re.compile(r"\bUIImage\s*\.\s*(?:add|remove|actions|checkmark|strokedCheckmark)\b"),
     "usa un símbolo del sistema de UIImage (add, remove, actions, checkmark…)"),
    (re.compile(r"\bUIBarButtonItem\s*\(\s*(?:systemItem|barButtonSystemItem)\s*:|\bUIBarButtonItem\s*\.\s*SystemItem\b"),
     "usa un botón del sistema de UIKit, que dibuja su símbolo"),
    (re.compile(r"\bUIButton\s*\(\s*type\s*:\s*\.(?:close|contactAdd|detailDisclosure|infoLight|infoDark)\b"
                r"|\bUIButton\s*\.\s*ButtonType\s*\.\s*(?:close|contactAdd|detailDisclosure|infoLight|infoDark)\b"),
     "usa un botón de UIKit que dibuja un símbolo del sistema"),
    (re.compile(r"\bButton\s*\((?:[^()]|\([^()]*\))*?\brole\s*:\s*\.(?:close|confirm)\b|\bButtonRole\s*\.\s*(?:close|confirm)\b"),
     "usa un botón con role: .close o .confirm, que dibujan su símbolo del sistema"),
    (re.compile(r"\bContentUnavailableView\s*\.\s*search\b"), "usa ContentUnavailableView.search, que dibuja la lupa del sistema"),
)
SYMBOL_ONLY = re.compile(r"\.(?:symbolVariant|symbolRenderingMode|symbolEffect|imageScale)\s*\(")
SHARE_LINK = re.compile(r"\bShareLink\s*\(")
# Un conjunto del catálogo nombrado a mano: se compara el texto que empieza en la comilla del argumento.
NAMED_IMAGE = (
    (re.compile(r"\b(?:Image|UIImage)\s*\(\s*(?:decorative\s*:\s*|named\s*:\s*)?(\")"), "Image(\"…\")"),
    (re.compile(r"\bImageResource\s*\(\s*name\s*:\s*(\")"), "ImageResource(name: \"…\")"),
    (re.compile(r"\bimage\s*:\s*(\")"), "image: \"…\""),
)
RESOURCE_IMAGE = re.compile(r"\b(?:Image|UIImage)\s*\(\s*(?:resource\s*:\s*)?\.(\w+)|\bImageResource\s*\.\s*(\w+)")
VARIABLE_IMAGE = re.compile(r"\b(?:Image|UIImage)\s*\((?:[^()]|\([^()]*\))*\b(?:bundle|in)\s*:")
DESIGN_MODULE = "Packages/AmistadKit/Sources/AmistadDesign/"
CASE = re.compile(r'^\s*case\s+(\w+)\s*=\s*"([^"]+)"', re.MULTILINE)


def swift_files(root: pathlib.Path) -> list[pathlib.Path]:
    files: list[pathlib.Path] = []
    for folder in FOLDERS:
        base = root / folder
        if base.is_dir():
            files += sorted(path for path in base.rglob("*.swift") if ".build" not in path.parts)
    return files


def line_of(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def share_links_without_label(code: str) -> list[int]:
    """Dónde hay un `ShareLink` sin su etiqueta: ni la clausura después del paréntesis ni `label:` dentro de él."""
    found = []
    for match in SHARE_LINK.finditer(code):
        depth, index = 1, match.end()
        while index < len(code) and depth:
            depth += {"(": 1, ")": -1}.get(code[index], 0)
            index += 1
        arguments = code[match.end():index - 1]
        if re.search(r"\blabel\s*:", arguments) or code[index:].lstrip().startswith("{"):
            continue
        found.append(match.start())
    return found


def literal_starts(code: str) -> list[int]:
    """Dónde empieza (su comilla) cada texto de primer nivel del código sin textos, en el orden de `scan`.

    En ese código un texto queda como sus dos comillas, con las interpolaciones adentro entre paréntesis (y en ellas
    puede haber otros textos, que `scan` no cuenta aparte)."""
    starts: list[int] = []

    def skip(index: int) -> int:
        """Desde la comilla que abre un texto, el índice después de la que lo cierra."""
        depth, index = 0, index + 1
        while index < len(code):
            char = code[index]
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
            elif char == '"':
                if depth == 0:
                    return index + 1
                index = skip(index)
                continue
            index += 1
        return index

    index = 0
    while index < len(code):
        if code[index] == '"':
            starts.append(index)
            index = skip(index)
        else:
            index += 1
    return starts


def camel(name: str) -> str:
    """El nombre del recurso que Xcode genera para un conjunto (`reloj-de-arena` → `relojDeArena`)."""
    first, *rest = name.split("-")
    return first + "".join(part[:1].upper() + part[1:] for part in rest)


def check_code(root: pathlib.Path, spec: generator.Spec, problems: list[str]) -> None:
    allowed = {item.path for item in spec.kept if item.path}
    replaced = {name for icon in spec.icons for name in icon.replaces if "." in name}
    catalog = {name[: -len(".svg")] for name in spec.svgs}
    resources = {camel(name) for name in catalog}
    for path in swift_files(root):
        relative = str(path.relative_to(root))
        code, literals = scan(path.read_text(encoding="utf-8"))
        starts = literal_starts(code)
        # El texto que empieza en cada comilla. Si no cuadra con lo que contó `scan` (no debería), se mira cada texto
        # del renglón: más avisos, nunca menos.
        at = {start: text for start, (_, text) in zip(starts, literals)} if len(starts) == len(literals) else None
        by_line: dict[int, list[str]] = {}
        for number, text in literals:
            by_line.setdefault(number, []).append(text)
        if relative not in allowed:
            for pattern, what in SYSTEM_SYMBOL:
                for match in pattern.finditer(code):
                    problems.append(f"{relative}:{line_of(code, match.start())}: {what}; va el icono propio "
                                    "(IconImage, Label(_:icon:)) o, si lo dibuja iOS, en «kept» de Design/Icons/icons.json")
            for match in SYMBOL_ONLY.finditer(code):
                problems.append(f"{relative}:{line_of(code, match.start())}: un modificador de los símbolos del sistema "
                                "no hace nada con los iconos propios")
            for offset in share_links_without_label(code):
                problems.append(f"{relative}:{line_of(code, offset)}: ShareLink sin etiqueta propia dibuja "
                                "square.and.arrow.up; dale la suya con Label(_:icon: .share)")
            for number, text in literals:
                if text.strip() in replaced:
                    problems.append(f"{relative}:{number}: «{text.strip()}» es un símbolo del sistema que el juego "
                                    "reemplaza (ver Design/Icons/README.md)")
        if relative == DRAWING:
            continue
        for pattern, what in NAMED_IMAGE:
            for match in pattern.finditer(code):
                number = line_of(code, match.start(1))
                texts = [at.get(match.start(1), "")] if at is not None else by_line.get(number, [])
                for text in texts:
                    if text in catalog:
                        problems.append(f"{relative}:{number}: nombra a mano el conjunto «{text}» del catálogo de "
                                        f"iconos ({what}); el icono se pide por su caso (IconImage) y solo {DRAWING} "
                                        "nombra el catálogo")
        if relative.startswith(DESIGN_MODULE):
            # Los recursos que Xcode genera para el catálogo solo existen dentro de AmistadDesign; en otro módulo,
            # `Image(.error)` es una imagen de su propio catálogo.
            for match in RESOURCE_IMAGE.finditer(code):
                name = match.group(1) or match.group(2)
                if name in resources:
                    problems.append(f"{relative}:{line_of(code, match.start())}: nombra a mano el recurso «{name}» "
                                    f"del catálogo de iconos; el icono se pide por su caso (IconImage) y solo {DRAWING} "
                                    "nombra el catálogo")
            for match in VARIABLE_IMAGE.finditer(code):
                problems.append(f"{relative}:{line_of(code, match.start())}: en AmistadDesign una imagen por nombre es "
                                f"del catálogo de iconos; solo {DRAWING} la carga")


def check_type_and_catalog(root: pathlib.Path, problems: list[str]) -> None:
    """El tipo que está en el repositorio contra el catálogo que está en el repositorio."""
    swift = root / generator.SWIFT
    if not swift.is_file():
        problems.append(f"{generator.SWIFT}: falta (corre scripts/generate_icons.py)")
        return
    text = swift.read_text(encoding="utf-8")
    cases = dict(CASE.findall(text))
    fill_block = re.search(r"public var hasFill: Bool \{(.*?)return true", text, re.DOTALL)
    filled = set(re.findall(r"\.(\w+)", fill_block.group(1))) if fill_block else set()
    catalog = root / generator.CATALOG
    # Un conjunto cuenta si tiene algo más que archivos ocultos del sistema (`.DS_Store`).
    sets = {path.name[: -len(".imageset")] for path in catalog.glob("*.imageset")
            if any(not item.name.startswith(".") for item in path.iterdir())} if catalog.is_dir() else set()
    expected: set[str] = set()
    for code, name in sorted(cases.items()):
        names = [name] + ([name + generator.FILL_SUFFIX] if code in filled else [])
        for item in names:
            expected.add(item)
            if not (catalog / f"{item}.imageset" / f"{item}.svg").is_file():
                problems.append(f"AmistadIcon.{code}: no tiene su conjunto {item} en el catálogo")
    for item in sorted(sets - expected):
        problems.append(f"{generator.CATALOG}/{item}.imageset: ningún caso de AmistadIcon lo usa")


def run(root: pathlib.Path) -> list[str]:
    problems: list[str] = []
    try:
        spec = generator.load(root)
    except generator.IconError as error:
        return error.problems
    check_code(root, spec, problems)
    check_type_and_catalog(root, problems)
    problems += generator.differences(root)
    problems += generator.ignored_files(root)
    return problems


def main() -> None:
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return
    if sys.argv[1:]:
        sys.exit("uso: python3 scripts/check_icons.py [--self-test]")
    problems = run(ROOT)
    if problems:
        for problem in problems:
            print(problem, file=sys.stderr)
        sys.exit(f"{len(problems)} problema(s) con los iconos. Ver Design/Icons/README.md.")
    spec = generator.load(ROOT)
    print(f"iconos en orden: {len(spec.icons)} casos, {len(spec.svgs)} conjuntos en el catálogo, "
          f"{len(swift_files(ROOT))} archivos de Swift sin símbolos del sistema (se quedan {len(spec.kept)} que dibuja iOS)")


# MARK: - Autoprueba

SCREEN = "Packages/AmistadKit/Sources/DemoFeature/Presentation/Views/DemoScreen.swift"
VIEW_MODEL = "Packages/AmistadKit/Sources/DemoFeature/Presentation/DemoViewModel.swift"
TEST = "Packages/AmistadKit/Tests/DemoFeatureTests/DemoTests.swift"
KEPT_FILE = "Apps/Amistad/Sources/SystemSheet.swift"
OTHER = "Apps/Amistad/Sources/Brand.swift"
DESIGN_FILE = "Packages/AmistadKit/Sources/AmistadDesign/Components/Lists.swift"

ICONS = generator.BASE_ICONS + [
    {"name": "hecho", "code": "done", "family": "estado", "batch": 2, "meaning": "Hecho.", "fill": True,
     "fillWhen": "lo confirmado", "uses": ["Amistad", "Servidores"], "replaces": ["checkmark.circle.fill", "checkmark.circle"]},
]


def base_tree() -> dict[str, str]:
    tree = generator.base_tree()
    tree[f"{generator.DESIGN}/hecho.svg"] = generator.OUTLINE
    tree[f"{generator.DESIGN}/hecho-relleno.svg"] = generator.FILLED
    tree[generator.MANIFEST] = generator.manifest(ICONS)
    tree[DRAWING] = (
        "import SwiftUI\n\nstruct IconImage: View {\n    let name: String\n"
        "    var body: some View { Image(decorative: name, bundle: .module).resizable() }\n}\n"
        "let tab = UIImage(named: \"inicio\", in: .module, with: nil)\n"
    )
    tree[SCREEN] = (
        "import AmistadDesign\nimport SwiftUI\n\n"
        "// Antes: Image(systemName: \"house\"), Label(\"x\", systemImage: \"plus\"). En un comentario no cuenta.\n"
        "struct DemoScreen: View {\n"
        "    let watched: Bool\n"
        "    var body: some View {\n"
        "        VStack {\n"
        "            IconImage(watched ? .done : .home, filled: watched)\n"
        "            Label(\"Compartir\", icon: .add)\n"
        "            Text(\"Image(systemName:) en un texto no cuenta; tampoco calendar ni phone.\")\n"
        "        }\n"
        "    }\n"
        "}\n"
    )
    tree[VIEW_MODEL] = "import AmistadCore\n\nstruct DemoViewModel {\n    let icon: AmistadIcon = .done\n}\n"
    # Lo que no es del catálogo de iconos no es de esta revisión: un logo de la app, una dirección, ShareLink con etiqueta.
    tree[OTHER] = (
        "import SwiftUI\n\nstruct Brand: View {\n"
        "    let url: URL\n"
        "    var body: some View {\n"
        "        Image(\"logo\")\n"
        "        Image(.logo)\n"
        "        ShareLink(item: url) {\n            Label(\"Compartir\", icon: .share)\n        }\n"
        "        ShareLink(item: url, message: Text(\"Hola\")) { Text(\"Invitar\") }\n"
        "    }\n}\n"
        "let sample = Sample(image: \"https://ejemplo.org/foto.jpg\")\n"
    )
    tree[TEST] = "import Testing\n\n// Las pruebas no dibujan.\nlet name = \"checkmark.circle.fill\"\nlet x = \"systemName:\"\n"
    return tree


def generated(tree: dict[str, str], folder: pathlib.Path) -> None:
    generator.build(folder, tree)
    generator.write(folder)


def add(path: str, text: str):
    def change(folder: pathlib.Path) -> None:
        target = folder / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text((target.read_text(encoding="utf-8") if target.is_file() else "") + text, encoding="utf-8")
    return change


def remove(path: str):
    def change(folder: pathlib.Path) -> None:
        target = folder / path
        if target.is_dir():
            for item in sorted(target.rglob("*"), reverse=True):
                item.unlink() if item.is_file() else item.rmdir()
            target.rmdir()
        else:
            target.unlink()
    return change


def edit(path: str, old: str, new: str):
    def change(folder: pathlib.Path) -> None:
        target = folder / path
        text = target.read_text(encoding="utf-8")
        if old not in text:
            raise AssertionError(f"autoprueba: «{old}» no está en {path}")
        target.write_text(text.replace(old, new), encoding="utf-8")
    return change


def kept_in(path: str):
    """Un símbolo que se queda, en un archivo, con su motivo; luego se vuelve a generar la tabla."""
    def change(folder: pathlib.Path) -> None:
        manifest = json.loads((folder / generator.MANIFEST).read_text(encoding="utf-8"))
        manifest["kept"].append({"what": "Una hoja del sistema", "symbols": ["square.and.arrow.up"],
                                 "why": "La pide así Apple.", "path": path})
        (folder / generator.MANIFEST).write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")
        target = folder / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("import SwiftUI\n\nlet share = Image(systemName: \"square.and.arrow.up\")\n", encoding="utf-8")
        generator.write(folder)
    return change


def propose_and_mention(symbol: str):
    """`mas` pasa a no usarse, con `symbol` como equivalencia propuesta, y un view model escribe ese texto."""
    def change(folder: pathlib.Path) -> None:
        manifest = json.loads((folder / generator.MANIFEST).read_text(encoding="utf-8"))
        for icon in manifest["icons"]:
            if icon["name"] == "mas":
                icon["replaces"], icon["wouldReplace"] = [], [symbol]
        (folder / generator.MANIFEST).write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")
        generator.write(folder)
        add(VIEW_MODEL, f"let proposal = \"{symbol}\"\n")(folder)
    return change


CATALOG = generator.CATALOG
SYMBOL = "nombra un símbolo del sistema"
NAMED = "nombra a mano el conjunto «"
CASES = [
    ("el árbol base está en orden", lambda folder: None, None),
    ("Image(systemName:) en una pantalla", add(SCREEN, "let a = Image(systemName: \"house\")\n"), f"DemoScreen.swift:15: {SYMBOL}"),
    ("Label(_:systemImage:)", add(SCREEN, "let b = Label(\"Más\", systemImage: \"plus\")\n"), SYMBOL),
    ("UIImage(systemName:) en la app", add("Apps/Amistad/Sources/Root.swift", "let c = UIImage(systemName: name)\n"),
     f"Apps/Amistad/Sources/Root.swift:1: {SYMBOL}"),
    ("ContentUnavailableView con systemImage", add(SCREEN, "let d = ContentUnavailableView(\"x\", systemImage: symbol)\n"), SYMBOL),
    ("un argumento en el renglón siguiente", add(SCREEN, "let e = Label(\n    \"x\",\n    systemImage: \"plus\"\n)\n"),
     f"DemoScreen.swift:17: {SYMBOL}"),
    ("los dos puntos en el renglón siguiente", add(SCREEN, "let e2 = Image(systemName\n    : \"house\")\n"),
     f"DemoScreen.swift:15: {SYMBOL}"),
    ("un comentario entre el nombre y los dos puntos", add(SCREEN, "let e3 = Image(systemName /* el de hoy */ : \"house\")\n"),
     f"DemoScreen.swift:15: {SYMBOL}"),
    ("UIImage.checkmark", add("Apps/Servidores/Sources/Root.swift", "let f1 = UIImage.checkmark\n"),
     "usa un símbolo del sistema de UIImage"),
    ("UIImage.actions", add("Apps/Servidores/Sources/Root.swift", "let f2 = UIImage . actions\n"),
     "usa un símbolo del sistema de UIImage"),
    ("UIBarButtonItem(systemItem:)", add("Apps/Amistad/Sources/Root.swift", "let f3 = UIBarButtonItem(systemItem: .add)\n"),
     "usa un botón del sistema de UIKit"),
    ("UIButton(type: .close)", add("Apps/Amistad/Sources/Root.swift", "let f4 = UIButton(type: .close)\n"),
     "usa un botón de UIKit que dibuja un símbolo"),
    ("Button(role: .close)", add(SCREEN, "let f5 = Button(role: .close) { }\n"), "usa un botón con role: .close o .confirm"),
    ("un botón con título y role: .confirm", add(SCREEN, "let f5b = Button(\"Listo\", role: .confirm) { done() }\n"),
     "usa un botón con role: .close o .confirm"),
    ("role: .close fuera de un botón no cuenta", add(VIEW_MODEL, "let member = Member(name: \"Ana\", role: .close)\n"), None),
    ("un parámetro propio que se llama systemItem no cuenta",
     add(VIEW_MODEL, "func place(systemItem: Int) {}\nlet q = place(systemItem: 1)\n"), None),
    ("ContentUnavailableView.search", add(SCREEN, "let f6 = ContentUnavailableView.search\n"), "dibuja la lupa del sistema"),
    ("ShareLink sin etiqueta", add(SCREEN, "let f7 = ShareLink(item: url)\n    .buttonStyle(.plain)\n"),
     "DemoScreen.swift:15: ShareLink sin etiqueta propia"),
    ("ShareLink con título, que dibuja el símbolo", add(SCREEN, "let f8 = ShareLink(\"Compartir\", item: url)\n"),
     "ShareLink sin etiqueta propia"),
    ("ShareLink con la etiqueta como argumento", add(SCREEN, "let f9 = ShareLink(item: url, label: { Text(\"Invitar\") })\n"), None),
    ("un modificador de los símbolos", add(SCREEN, "let g = Text(\"x\").symbolVariant(.fill)\n"),
     "un modificador de los símbolos del sistema"),
    ("imageScale", add(SCREEN, "let g2 = Text(\"x\").imageScale(.large)\n"), "un modificador de los símbolos del sistema"),
    ("un view model guarda el nombre de un símbolo", add(VIEW_MODEL, "let symbol = \"checkmark.circle.fill\"\n"),
     "DemoViewModel.swift:6: «checkmark.circle.fill» es un símbolo del sistema que el juego reemplaza"),
    ("un símbolo en un texto de varios renglones", add(VIEW_MODEL, 'let symbol = """\n    checkmark.circle.fill\n    """\n'),
     "«checkmark.circle.fill» es un símbolo del sistema que el juego reemplaza"),
    ("la equivalencia propuesta de un icono sin usar no es un símbolo reemplazado", propose_and_mention("plus.square"), None),
    ("una palabra que también es símbolo no cuenta", add(VIEW_MODEL, "let key = \"phone\"\nlet plus = \"plus\"\n"), None),
    ("un símbolo que se queda, en su archivo y con su motivo", kept_in(KEPT_FILE), None),
    ("las pruebas no se revisan", add(TEST, "let image = \"Image(systemName:)\"\nlet b = UIImage.checkmark\n"), None),
    ("una pantalla nombra un conjunto", add(SCREEN, "let h = Image(\"inicio\")\n"), f"DemoScreen.swift:15: {NAMED}inicio»"),
    ("una pantalla nombra un conjunto decorativo", add(SCREEN, "let i = Image(decorative: \"inicio\", bundle: .module)\n"),
     f"{NAMED}inicio»"),
    ("el nombre del conjunto en el renglón siguiente", add(SCREEN, "let i2 = Image(\n    \"hecho-relleno\"\n)\n"),
     f"DemoScreen.swift:16: {NAMED}hecho-relleno»"),
    ("UIImage(named:) con un conjunto", add("Apps/Servidores/Sources/Root.swift", "let k = UIImage(named: \"inicio-relleno\")\n"),
     f"{NAMED}inicio-relleno»"),
    ("Label(_:image:) con un conjunto", add(SCREEN, "let l = Label(\"x\", image: \"inicio\")\n"), f"{NAMED}inicio»"),
    ("un conjunto con otro texto en el renglón", add(SCREEN, "let l1 = Image(\"inicio\").accessibilityLabel(\"Casa\")\n"),
     f"{NAMED}inicio»"),
    ("un conjunto en un texto con interpolación antes", add(SCREEN, "let l1b = Text(\"\\(n) \\(\"a\")\"); let l1c = Image(\"mas\")\n"),
     f"{NAMED}mas»"),
    ("ImageResource(name:) con un conjunto", add(SCREEN, "let l1d = Image(ImageResource(name: \"hecho\", bundle: .module))\n"),
     f"{NAMED}hecho»"),
    ("otro texto del renglón con el nombre de un conjunto no cuenta",
     add(OTHER, "let l4 = Image(\"logo\").accessibilityLabel(\"inicio\")\n"
                "let l5 = Block(image: \"https://example.org/a.jpg\", kind: \"mas\")\n"), None),
    ("el recurso que genera Xcode, en AmistadDesign", add(DESIGN_FILE, "let l2 = Image(.inicio)\n"),
     "nombra a mano el recurso «inicio»"),
    ("el recurso de un relleno, en AmistadDesign", add(DESIGN_FILE, "let l3 = ImageResource.inicioRelleno\n"),
     "nombra a mano el recurso «inicioRelleno»"),
    ("un recurso de otro módulo con el nombre de un conjunto no cuenta",
     add(SCREEN, "let l6 = Image(.inicio)\nlet l7 = ImageResource.mas\n"), None),
    ("una imagen de la app que no es del catálogo", add(OTHER, "let m = Image(\"logo-amistad\")\nlet n = UIImage(named: \"foto\")\n"),
     None),
    ("en AmistadDesign, una imagen por un nombre en una variable", add(DESIGN_FILE, "let o = Image(name, bundle: .module)\n"),
     "en AmistadDesign una imagen por nombre es del catálogo de iconos"),
    ("fuera de AmistadDesign, otra imagen con su paquete", add(SCREEN, "let o2 = Image(name, bundle: .main)\n"), None),
    ("falta un conjunto de un caso", remove(f"{CATALOG}/mas.imageset"), "AmistadIcon.add: no tiene su conjunto mas"),
    ("falta el relleno que dice tener", remove(f"{CATALOG}/hecho-relleno.imageset"),
     "AmistadIcon.done: no tiene su conjunto hecho-relleno"),
    ("un conjunto sin caso", add(f"{CATALOG}/viejo.imageset/viejo.svg", generator.OUTLINE),
     "viejo.imageset: ningún caso de AmistadIcon lo usa"),
    ("los archivos ocultos del catálogo no cuentan", add(f"{CATALOG}/.DS_Store", "x"), None),
    ("una carpeta del catálogo con solo archivos ocultos no cuenta", add(f"{CATALOG}/viejo.imageset/.DS_Store", "x"), None),
    ("un SVG del catálogo cambiado a mano", edit(f"{CATALOG}/inicio.imageset/inicio.svg", "M12 5", "M12 6"),
     "inicio.imageset/inicio.svg: no es lo que genera scripts/generate_icons.py"),
    ("un Contents.json cambiado a mano", edit(f"{CATALOG}/inicio.imageset/Contents.json", '"template"', '"original"'),
     "inicio.imageset/Contents.json: no es lo que genera"),
    ("un SVG de Design cambiado sin volver a generar", edit(f"{generator.DESIGN}/mas.svg", "M12 5", "M12 7"),
     "mas.imageset/mas.svg: no es lo que genera"),
    ("un SVG nuevo en Design sin su fila", add(f"{generator.DESIGN}/nuevo.svg", generator.OUTLINE), "nuevo.svg: un SVG sin su fila"),
    ("algo en Design que el generador no usa", add(f"{generator.DESIGN}/Extra.SVG", generator.OUTLINE),
     "Design/Icons/Extra.SVG: el generador no lo usa"),
    ("un caso quitado a mano del tipo", edit(generator.SWIFT, '    case add = "mas"\n', ""),
     "mas.imageset: ningún caso de AmistadIcon lo usa"),
    ("la tabla del README cambiada a mano", edit(generator.README, "| `inicio` |", "| `casa` |"),
     "Design/Icons/README.md: no es lo que genera"),
    ("falta el tipo", remove(generator.SWIFT), "AmistadIcon.generated.swift: falta"),
]


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as temporary:
        for index, (title, change, expected) in enumerate(CASES):
            folder = pathlib.Path(temporary) / str(index)
            generated(base_tree(), folder)
            change(folder)
            problems = run(folder)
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
