#!/usr/bin/env python3
"""Convierte los iconos propios de Amistad (`Design/Icons/`: los SVG e `icons.json`) en lo que usan las apps.

Escribe:

- `Packages/AmistadKit/Sources/AmistadDesign/Resources/Icons.xcassets`: un conjunto por SVG, con el vector conservado
  y como plantilla (toma el color de quien lo usa). Lo que sobre en el catálogo se borra. En la copia del catálogo
  `currentColor` pasa a negro: como plantilla el color no cuenta, y así no depende de que el lector de SVG de iOS
  entienda `currentColor`. Nada más cambia.
- `Packages/AmistadKit/Sources/AmistadCore/Icons/AmistadIcon.generated.swift`: el tipo de los iconos, un caso por
  icono, sin SwiftUI (lo guardan el dominio y los view models; lo dibuja `IconImage`, en `AmistadDesign`).
- La tabla de `Design/Icons/README.md`, entre sus dos marcas.

`icons.json` es la única tabla del juego: la lee también el programa que dibuja los SVG (`Design/Icons/tools/iconos.py`,
que revisa su familia, tanda, relleno, significado y usos contra la geometría). Aquí se revisa lo demás.

No escribe nada y falla si `icons.json` no tiene la forma que se espera (también una llave desconocida o mal
escrita, como `replace` por `replaces`; una familia, una tanda o un uso que no existe; un `fill` que no coincide con su
`-relleno.svg`, o `fillWhen` sin relleno o al revés), si un SVG no tiene su fila o una fila no
tiene su SVG, si un relleno no tiene su contorno, si dos iconos repiten nombre en el código o el nombre no sirve en
Swift, o si un SVG no es como lo pide el juego: 24 × 24, comillas dobles, solo `svg` y figuras simples (`path`,
`circle`, `ellipse`, `rect`, `line`, `polyline`, `polygon`), solo sus atributos de geometría y de pintura, color
`currentColor` o `none`, trazo de 1.75 con remates y uniones redondos; sin `transform`, `style`, `opacity`, `id`,
`class`, grupos, imágenes ni enlaces, DOCTYPE, entidades o comentarios.

Avisa (sin fallar) de lo que hay en `Design/Icons/` y no usa: otro tipo de archivo, `.SVG` en mayúsculas, subcarpetas
(salvo `tools/`, el programa que dibuja el juego).
Los archivos ocultos del sistema (`.DS_Store`…) no cuentan, ni ahí ni en el catálogo: no se avisan ni se borran.

Volver a correrlo no cambia nada: la compilación automática lo revisa.

    python3 scripts/generate_icons.py               # escribe lo generado
    python3 scripts/generate_icons.py --self-test   # prueba el propio script con casos armados
"""
from __future__ import annotations

import dataclasses
import json
import pathlib
import re
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent

DESIGN = "Design/Icons"
MANIFEST = DESIGN + "/icons.json"
README = DESIGN + "/README.md"
CATALOG = "Packages/AmistadKit/Sources/AmistadDesign/Resources/Icons.xcassets"
SWIFT = "Packages/AmistadKit/Sources/AmistadCore/Icons/AmistadIcon.generated.swift"

FILL_SUFFIX = "-relleno"
TABLE_START = "<!-- Desde aquí lo escribe scripts/generate_icons.py a partir de icons.json: no se edita a mano. -->"
TABLE_END = "<!-- Hasta aquí lo generado. -->"

SVG_NS = "{http://www.w3.org/2000/svg}"
# Lo que puede llevar un SVG del juego (lo demás no lo usa, y el lector de SVG de iOS no tiene por qué entenderlo).
GEOMETRY = {
    "path": {"d"},
    "circle": {"cx", "cy", "r"},
    "ellipse": {"cx", "cy", "rx", "ry"},
    "rect": {"x", "y", "width", "height", "rx", "ry"},
    "line": {"x1", "y1", "x2", "y2"},
    "polyline": {"points"},
    "polygon": {"points"},
}
PAINT = {"fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "fill-rule"}
ROOT_ATTRIBUTES = {"width", "height", "viewBox", "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin"}
# Los únicos colores: el icono toma el de quien lo usa.
COLORS = {"none", "currentColor"}
# Los valores que admite cada atributo de pintura: el trazo del juego, siempre igual.
PAINT_VALUES = {
    "fill": COLORS,
    "stroke": COLORS,
    "stroke-width": {"1.75"},
    "stroke-linecap": {"round"},
    "stroke-linejoin": {"round"},
    "fill-rule": {"evenodd", "nonzero"},
}
# Lo que el generador usa de Design/Icons/, además de los SVG. `tools/` es el programa que dibuja el juego (con su
# README): no es del generador, y no se avisa.
KNOWN_FILES = {"icons.json", "README.md"}
KNOWN_FOLDERS = {"tools"}
# Las llaves de icons.json: una mal escrita (`replace` por `replaces`) no se ignora, es un error.
MANIFEST_KEYS = ("about", "fields", "icons", "kept")
ICON_KEYS = ("name", "code", "family", "batch", "meaning", "fill", "fillWhen", "uses", "replaces", "wouldReplace",
             "replacesDrawings", "note")
KEPT_KEYS = ("what", "symbols", "why", "path")
# Las familias del juego (las mismas claves que usa tools/iconos.py) y dónde puede usarse un icono.
FAMILIES = {"areas": "Áreas", "senales": "Señales", "estado": "Estado", "objetos": "Objetos"}
USES = ("panel", "Amistad", "Servidores", "sitio")
NAME = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
IDENTIFIER = re.compile(r"^[a-z][A-Za-z0-9]*$")
# Palabras de Swift que no sirven como caso sin comillas invertidas.
SWIFT_KEYWORDS = {
    "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init", "inout",
    "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public", "rethrows", "static",
    "struct", "subscript", "typealias", "var", "break", "case", "catch", "continue", "default", "defer", "do", "else",
    "fallthrough", "for", "guard", "if", "in", "repeat", "return", "throw", "switch", "where", "while", "as", "false",
    "is", "nil", "self", "super", "throws", "true", "try", "await", "async", "any", "some", "consume", "borrowing",
    "consuming", "copy", "discard", "each", "macro", "package", "isolated", "nonisolated", "sending", "type",
}
# Nombres que el tipo ya usa para otra cosa.
RESERVED = {"allCases", "rawValue", "hasFill", "assetName", "filledAssetName", "init"}


class IconError(Exception):
    """Lo que impide generar: una lista de problemas."""

    def __init__(self, problems: list[str]):
        super().__init__("\n".join(problems))
        self.problems = problems


@dataclasses.dataclass(frozen=True)
class Icon:
    name: str
    code: str
    meaning: str
    replaces: tuple
    has_fill: bool
    family: str = "objetos"
    batch: int = 1
    fill_when: str = ""
    uses: tuple = ()
    note: str = ""
    # La equivalencia propuesta con SF Symbols de un icono que ninguna pantalla usa todavía (no un reemplazo hecho).
    would_replace: tuple = ()


@dataclasses.dataclass(frozen=True)
class Kept:
    what: str
    symbols: tuple
    why: str
    path: str | None


@dataclasses.dataclass(frozen=True)
class Spec:
    icons: tuple
    kept: tuple
    # Cada SVG de Design/Icons por su nombre de archivo, tal cual.
    svgs: dict


def svg_problems(name: str, text: str) -> list[str]:
    """Lo que no cumple el juego en un SVG."""
    problems = []
    if re.search(r"=\s*'", text):
        problems.append(f"{name}: usa comillas simples; el juego las usa dobles (la copia del catálogo cambia "
                        "\"currentColor\" y con otras comillas no lo vería)")
    if "<!" in text:
        problems.append(f"{name}: trae DOCTYPE, entidades o comentarios; el juego no los usa")
    try:
        root = ET.fromstring(text)
    except ET.ParseError as error:
        return problems + [f"{name}: no es XML válido ({error})"]
    if root.tag != SVG_NS + "svg":
        problems.append(f"{name}: la raíz no es <svg> de SVG")
    for key, value in (("width", "24"), ("height", "24"), ("viewBox", "0 0 24 24")):
        if root.get(key) != value:
            problems.append(f"{name}: {key} tiene que ser «{value}» (es «{root.get(key)}»)")
    for element in root.iter():
        tag = element.tag.replace(SVG_NS, "")
        if element is root:
            allowed = ROOT_ATTRIBUTES
        elif tag in GEOMETRY:
            allowed = GEOMETRY[tag] | PAINT
        else:
            what = "un grupo (<g>)" if tag == "g" else f"<{tag}>"
            problems.append(f"{name}: tiene {what}; el juego solo usa figuras simples ({', '.join(sorted(GEOMETRY))})")
            continue
        if (element.text or "").strip() or (element.tail or "").strip():
            problems.append(f"{name}: <{tag}> lleva texto dentro; el juego no lo usa")
        for attribute, value in element.attrib.items():
            local = re.sub(r"^\{[^}]*\}", "", attribute)
            if attribute not in allowed:
                problems.append(f"{name}: <{tag}> tiene «{local}»; el juego no lo usa")
            elif attribute in PAINT_VALUES and value not in PAINT_VALUES[attribute]:
                problems.append(f"{name}: <{tag}> {attribute}=«{value}»; el juego usa "
                                + " o ".join(sorted(PAINT_VALUES[attribute])))
    return problems


def ignored_files(root: pathlib.Path) -> list[str]:
    """Lo que hay en Design/Icons/ y el generador no usa (los archivos ocultos del sistema no cuentan)."""
    folder = root / DESIGN
    if not folder.is_dir():
        return []
    found = []
    for path in sorted(folder.rglob("*")):
        relative = path.relative_to(folder)
        if any(part.startswith(".") for part in relative.parts) or path.is_dir():
            continue
        if len(relative.parts) == 1 and (path.suffix == ".svg" or path.name in KNOWN_FILES):
            continue
        if len(relative.parts) > 1 and relative.parts[0] in KNOWN_FOLDERS:
            continue
        found.append(f"{DESIGN}/{relative.as_posix()}: el generador no lo usa (solo <nombre>.svg, icons.json, "
                     "README.md y tools/)")
    return found


def unknown_keys(entry: dict, known: tuple, where: str, problems: list[str]) -> None:
    for key in entry:
        if key not in known:
            problems.append(f"{where}: la llave «{key}» no se conoce (son {', '.join(known)})")


def text_field(entry: dict, key: str, where: str, problems: list[str]) -> str:
    value = entry.get(key)
    if isinstance(value, str):
        return value
    problems.append(f"{where}: «{key}» tiene que ser texto")
    return ""


def symbol_list(entry: dict, key: str, where: str, problems: list[str]) -> tuple:
    value = entry.get(key, [])
    if isinstance(value, list) and all(isinstance(item, str) and item for item in value):
        return tuple(value)
    problems.append(f"{where}: «{key}» es una lista de símbolos del sistema (puede ir vacía)")
    return ()


def load(root: pathlib.Path) -> Spec:
    """Lee `icons.json` y los SVG, y revisa que se correspondan."""
    problems: list[str] = []
    folder = root / DESIGN
    try:
        manifest = json.loads((root / MANIFEST).read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise IconError([f"{MANIFEST}: no existe"])
    except json.JSONDecodeError as error:
        raise IconError([f"{MANIFEST}: no es JSON válido ({error})"])
    if not isinstance(manifest, dict):
        raise IconError([f"{MANIFEST}: tiene que ser un objeto con «icons» (y «kept»)"])
    unknown_keys(manifest, MANIFEST_KEYS, MANIFEST, problems)
    svgs = {path.name: path.read_text(encoding="utf-8")
            for path in sorted(folder.glob("*.svg")) if not path.name.startswith(".")}
    for name, text in svgs.items():
        problems += svg_problems(f"{DESIGN}/{name}", text)

    icons: list[Icon] = []
    names: set[str] = set()
    codes: dict[str, str] = {}
    rows = manifest.get("icons")
    if not isinstance(rows, list):
        problems.append(f"{MANIFEST}: «icons» tiene que ser una lista de iconos")
        rows = []
    for index, entry in enumerate(rows, start=1):
        if not isinstance(entry, dict):
            problems.append(f"{MANIFEST}: el icono {index} de «icons» no es un objeto")
            continue
        where = f"{MANIFEST}: el icono {index}"
        unknown_keys(entry, ICON_KEYS, where, problems)
        name = text_field(entry, "name", where, problems)
        code = text_field(entry, "code", where, problems)
        meaning = text_field(entry, "meaning", where, problems)
        replaces = symbol_list(entry, "replaces", where, problems)
        would_replace = symbol_list(entry, "wouldReplace", where, problems)
        family = entry.get("family")
        batch = entry.get("batch")
        fill = entry.get("fill")
        fill_when = entry.get("fillWhen", "")
        uses = entry.get("uses")
        note = entry.get("note", "")
        drawings = entry.get("replacesDrawings", [])
        where = f"{MANIFEST}: «{name}»"
        if family not in FAMILIES:
            problems.append(f"{where}: «family» es una de {', '.join(FAMILIES)}")
        if not isinstance(batch, int) or isinstance(batch, bool) or batch < 1:
            problems.append(f"{where}: «batch» es el número de la tanda (1, 2, 3…)")
        if not isinstance(fill, bool):
            problems.append(f"{where}: «fill» es true o false")
        elif fill != (name + FILL_SUFFIX + ".svg" in svgs):
            state = "existe" if not fill else "no existe"
            problems.append(f"{where}: «fill» dice {str(fill).lower()} y {DESIGN}/{name}{FILL_SUFFIX}.svg {state}")
        if not isinstance(fill_when, str) or (fill is True and not fill_when.strip()) or (fill is False and fill_when):
            problems.append(f"{where}: «fillWhen» dice cuándo va el relleno: texto si lo tiene, y nada si no")
        if not isinstance(uses, list) or any(item not in USES for item in uses):
            problems.append(f"{where}: «uses» es una lista de {', '.join(USES)}")
            uses = []
        if not isinstance(note, str):
            problems.append(f"{where}: «note» tiene que ser texto")
            note = ""
        if not isinstance(drawings, list) or not all(isinstance(item, str) and item for item in drawings):
            problems.append(f"{where}: «replacesDrawings» es una lista de dibujos (puede ir vacía)")
        if replaces and would_replace:
            problems.append(f"{where}: «wouldReplace» es solo para un icono que todavía no reemplaza nada; este ya "
                            "tiene «replaces»")
        if not NAME.match(name) or name.endswith(FILL_SUFFIX):
            problems.append(f"{where}: el nombre va en minúsculas con guiones y sin «{FILL_SUFFIX}»")
            continue
        if name in names:
            problems.append(f"{where}: está dos veces")
            continue
        names.add(name)
        if not IDENTIFIER.match(code) or code in SWIFT_KEYWORDS or code in RESERVED:
            problems.append(f"{where}: «{code}» no sirve como caso de Swift (camelCase, sin palabras de Swift)")
        elif code in codes:
            problems.append(f"{where}: el nombre en el código «{code}» ya es de «{codes[code]}»")
        codes.setdefault(code, name)
        if not meaning.strip():
            problems.append(f"{where}: falta qué significa")
        if name + ".svg" not in svgs:
            problems.append(f"{where}: no tiene su SVG ({DESIGN}/{name}.svg)")
        icons.append(Icon(name, code, " ".join(meaning.split()), replaces, name + FILL_SUFFIX + ".svg" in svgs,
                          family if family in FAMILIES else "objetos", batch if isinstance(batch, int) else 0,
                          " ".join(str(fill_when).split()), tuple(uses), " ".join(note.split()), would_replace))
    for file in svgs:
        base = file[: -len(".svg")]
        outline = base[: -len(FILL_SUFFIX)] if base.endswith(FILL_SUFFIX) else base
        if outline not in names:
            if base != outline and outline + ".svg" in svgs:
                continue  # el contorno ya avisó que no tiene fila
            what = "un relleno sin su contorno ni su fila" if base != outline else "un SVG sin su fila"
            problems.append(f"{DESIGN}/{file}: {what} en {MANIFEST}")

    kept: list[Kept] = []
    entries = manifest.get("kept", [])
    if not isinstance(entries, list):
        problems.append(f"{MANIFEST}: «kept» tiene que ser una lista")
        entries = []
    for index, entry in enumerate(entries, start=1):
        where = f"{MANIFEST}: el símbolo que se queda {index}"
        if not isinstance(entry, dict):
            problems.append(f"{where} no es un objeto")
            continue
        unknown_keys(entry, KEPT_KEYS, where, problems)
        what = entry.get("what") if isinstance(entry.get("what"), str) else ""
        why = entry.get("why") if isinstance(entry.get("why"), str) else ""
        symbols = symbol_list(entry, "symbols", where, problems)
        path = entry.get("path")
        if not what.strip() or not why.strip():
            problems.append(f"{MANIFEST}: cada símbolo que se queda dice qué es y por qué («what», «why»)")
            continue
        if path is not None and not isinstance(path, str):
            problems.append(f"{where}: «path» es la ruta de un archivo")
            continue
        if path is not None and not (root / path).is_file():
            problems.append(f"{MANIFEST}: «{what}» nombra {path}, que no existe")
        kept.append(Kept(" ".join(what.split()), symbols, " ".join(why.split()), path))
    if problems:
        raise IconError(problems)
    return Spec(tuple(icons), tuple(kept), svgs)


# MARK: - Lo que se genera

def catalog_svg(text: str) -> str:
    """La copia del catálogo: igual, con `currentColor` en negro (como plantilla el color no cuenta)."""
    return text.replace('"currentColor"', '"#000000"')


def contents(value: dict) -> bytes:
    """Un Contents.json como lo escribe Xcode."""
    return (json.dumps(value, indent=2, sort_keys=True, separators=(",", " : "), ensure_ascii=False) + "\n").encode("utf-8")


def imageset(name: str, svg: str) -> dict[str, bytes]:
    folder = f"{CATALOG}/{name}.imageset"
    return {
        f"{folder}/Contents.json": contents({
            "images": [{"filename": name + ".svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
        }),
        f"{folder}/{name}.svg": catalog_svg(svg).encode("utf-8"),
    }


def swift_list(cases: list[str], indent: str) -> str:
    """`.a, .b, …` partido en renglones de hasta 120 columnas."""
    lines, line = [], ""
    for case in cases:
        piece = "." + case
        if line and len(indent) + len(line) + len(piece) + 2 > 120:
            lines.append(line + ",")
            line = piece
        else:
            line = f"{line}, {piece}" if line else piece
    lines.append(line)
    return ("\n" + indent + "     ").join(lines)


def symbols(names: tuple) -> str:
    quoted = [f"`{name}`" for name in names]
    return quoted[0] if len(quoted) == 1 else ", ".join(quoted[:-1]) + " y " + quoted[-1]


def sentence(text: str) -> str:
    """El texto con su punto final."""
    text = text.strip()
    return text if text.endswith((".", "?", "!", "»")) else text + "."


def swift(spec: Spec) -> str:
    out = [
        "// Generado por scripts/generate_icons.py a partir de Design/Icons/ (los SVG e icons.json).",
        "// No editar a mano: cambia los SVG o icons.json y vuelve a generar.",
        "",
        "/// Un icono del juego propio de Amistad (`Design/Icons/`): un caso por icono.",
        "///",
        "/// No depende de SwiftUI: lo guardan el dominio y los view models (`AppError.icon`). Lo dibuja `IconImage`, de",
        "/// `AmistadDesign`, con su conjunto del catálogo: `assetName` es el contorno (sin elegir) y `filledAssetName`, el",
        "/// relleno (elegido o estado), si lo tiene.",
        "public enum AmistadIcon: String, CaseIterable, Sendable {",
    ]
    for icon in spec.icons:
        note = sentence(icon.meaning)
        if icon.note:
            note += " " + sentence(icon.note)
        if icon.fill_when:
            note += " Relleno — " + sentence(icon.fill_when)
        if icon.replaces:
            note += f" Equivale a {symbols(icon.replaces)} de SF Symbols."
        if icon.would_replace:
            note += (f" Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es "
                     f"{symbols(icon.would_replace)}.")
        out.append(f"    /// {note}")
        out.append(f'    case {icon.code} = "{icon.name}"')
    filled = [icon.code for icon in spec.icons if icon.has_fill]
    plain = [icon.code for icon in spec.icons if not icon.has_fill]
    out += [
        "",
        f"    /// Si tiene versión rellena (`<nombre>{FILL_SUFFIX}`). Las señales de interfaz (flechas, más, buscar…) no la",
        "    /// tienen.",
        "    public var hasFill: Bool {",
        "        switch self {",
    ]
    for cases, value in ((filled, "true"), (plain, "false")):
        if cases:
            out.append("        case " + swift_list(cases, "        ") + ":")
            out.append(f"            return {value}")
    out += [
        "        }",
        "    }",
        "",
        "    /// El conjunto del catálogo con el contorno: el nombre de su SVG en `Design/Icons/`.",
        "    public var assetName: String { rawValue }",
        "",
        "    /// El conjunto del catálogo con el relleno; `nil` si no lo tiene.",
        f'    public var filledAssetName: String? {{ hasFill ? rawValue + "{FILL_SUFFIX}" : nil }}',
        "}",
        "",
    ]
    return "\n".join(out)


def table(spec: Spec) -> str:
    filled = sum(1 for icon in spec.icons if icon.has_fill)
    by_family = ", ".join(f"{title.lower()} {sum(1 for icon in spec.icons if icon.family == key)}"
                          for key, title in FAMILIES.items())
    batches = sorted({icon.batch for icon in spec.icons})
    by_batch = ", ".join(f"{sum(1 for icon in spec.icons if icon.batch == batch)} en la {batch}" for batch in batches)
    out = [
        TABLE_START,
        "",
        f"**{len(spec.icons)} iconos, {filled} con relleno ({len(spec.svgs)} archivos).** Por familia: {by_family}. "
        f"Por tanda: {by_batch}.",
        "",
        "La última columna dice los símbolos del sistema que el icono reemplazó en las pantallas de iPhone. Un icono que "
        "ninguna pantalla usa todavía no reemplaza nada: entre paréntesis va la equivalencia propuesta (`wouldReplace`), "
        "para cuando se use.",
        "",
        "| Icono | En el código | Familia | Qué significa | Relleno | Dónde | SF Symbols que reemplaza |",
        "|---|---|---|---|---|---|---|",
    ]
    for icon in spec.icons:
        replaces = ", ".join(f"`{name}`" for name in icon.replaces) or "—"
        if icon.would_replace:
            replaces = "— (sin usar; propuesta: " + ", ".join(f"`{name}`" for name in icon.would_replace) + ")"
        meaning = sentence(icon.meaning) + (" " + sentence(icon.note) if icon.note else "")
        fill = icon.fill_when if icon.has_fill else "—"
        uses = ", ".join(icon.uses) or "—"
        out.append(f"| `{icon.name}` | `.{icon.code}` | {FAMILIES[icon.family]} | {meaning} | {fill} | {uses} | {replaces} |")
    out += [
        "",
        "### Símbolos del sistema que se quedan",
        "",
        "Lo dibuja iOS (o una hoja de Apple, de Google o de Stripe) y la app no le pasa un nombre. "
        "`scripts/check_icons.py` falla si el código nombra cualquier otro (o usa un atajo que lo dibuja, como "
        "`UIImage.checkmark` o `ShareLink` sin etiqueta); lo que iOS dibuja por su cuenta no lo ve, y esta lista se "
        "revisa a mano.",
        "",
        "| Qué | Símbolos | Por qué |",
        "|---|---|---|",
    ]
    for item in spec.kept:
        names = ", ".join(f"`{name}`" for name in item.symbols) or "los de cada uno"
        where = f" Solo en `{item.path}`." if item.path else ""
        out.append(f"| {item.what} | {names} | {item.why}{where} |")
    out += ["", TABLE_END]
    return "\n".join(out)


def readme(root: pathlib.Path, spec: Spec) -> str:
    path = root / README
    if not path.is_file():
        raise IconError([f"{README}: no existe (las reglas van a mano; la tabla, entre sus marcas)"])
    text = path.read_text(encoding="utf-8")
    start, end = text.find(TABLE_START), text.find(TABLE_END)
    if start == -1 or end == -1 or end < start:
        raise IconError([f"{README}: le faltan las marcas de la tabla generada:\n    {TABLE_START}\n    {TABLE_END}"])
    return text[:start] + table(spec) + text[end + len(TABLE_END):]


def plan(root: pathlib.Path) -> dict[str, bytes]:
    """Cada archivo generado, por su ruta desde la raíz, con su contenido."""
    spec = load(root)
    files: dict[str, bytes] = {f"{CATALOG}/Contents.json": contents({"info": {"author": "xcode", "version": 1}})}
    for name, text in spec.svgs.items():
        files.update(imageset(name[: -len(".svg")], text))
    files[SWIFT] = swift(spec).encode("utf-8")
    files[README] = readme(root, spec).encode("utf-8")
    return files


def hidden(path: pathlib.Path, base: pathlib.Path) -> bool:
    """Un archivo oculto del sistema (`.DS_Store`…), o lo que está dentro de una carpeta oculta."""
    return any(part.startswith(".") for part in path.relative_to(base).parts)


def catalog_files(root: pathlib.Path) -> list[str]:
    """Los archivos del catálogo, sin los ocultos del sistema: esos no se revisan ni se borran."""
    folder = root / CATALOG
    if not folder.is_dir():
        return []
    return sorted(str(path.relative_to(root)) for path in folder.rglob("*")
                  if path.is_file() and not hidden(path, folder))


def differences(root: pathlib.Path) -> list[str]:
    """Lo que no es como lo genera este script a partir de Design/Icons/."""
    try:
        files = plan(root)
    except IconError as error:
        return error.problems
    found = []
    for relative, data in files.items():
        path = root / relative
        if not path.is_file():
            found.append(f"{relative}: falta")
        elif path.read_bytes() != data:
            found.append(f"{relative}: no es lo que genera scripts/generate_icons.py")
    for relative in catalog_files(root):
        if relative not in files:
            found.append(f"{relative}: sobra (no sale de ningún SVG de {DESIGN})")
    return found


def write(root: pathlib.Path) -> tuple[int, int]:
    """Escribe lo generado y borra lo que sobra en el catálogo. Devuelve cuántos archivos cambió y cuántos borró."""
    files = plan(root)
    changed = removed = 0
    for relative, data in files.items():
        path = root / relative
        if path.is_file() and path.read_bytes() == data:
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        changed += 1
    for relative in catalog_files(root):
        if relative not in files:
            (root / relative).unlink()
            removed += 1
    folder = root / CATALOG
    for path in sorted(folder.rglob("*"), key=lambda item: len(item.parts), reverse=True):
        if path.is_dir() and not any(path.iterdir()):
            path.rmdir()
    return changed, removed


def main() -> None:
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return
    if sys.argv[1:]:
        sys.exit("uso: python3 scripts/generate_icons.py [--self-test]")
    try:
        changed, removed = write(ROOT)
        spec = load(ROOT)
    except IconError as error:
        for problem in error.problems:
            print(problem, file=sys.stderr)
        sys.exit(f"{len(error.problems)} problema(s) en {DESIGN}: no se escribió nada.")
    for warning in ignored_files(ROOT):
        print("aviso: " + warning, file=sys.stderr)
    filled = sum(1 for icon in spec.icons if icon.has_fill)
    print(f"iconos: {len(spec.icons)} ({filled} con relleno, {len(spec.svgs)} SVG); "
          f"{changed} archivo(s) escrito(s), {removed} borrado(s)")


# MARK: - Autoprueba

OUTLINE = ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" '
           'stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">'
           '<path d="M12 5L12 19"/><circle cx="12" cy="16" r="1" fill="currentColor" stroke="none"/></svg>\n')
FILLED = ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="currentColor">'
          '<path fill-rule="evenodd" d="M4 4L20 4L20 20L4 20Z"/></svg>\n')
README_TEXT = f"# Iconos\n\nLas reglas, a mano.\n\n{TABLE_START}\nviejo\n{TABLE_END}\n\nAl final, a mano.\n"


def manifest(icons: list[dict], kept: list[dict] | None = None) -> str:
    return json.dumps({"icons": icons, "kept": kept if kept is not None else [
        {"what": "El regreso", "symbols": ["chevron.backward"], "why": "Lo dibuja el sistema."},
    ]}, ensure_ascii=False)


BASE_ICONS = [
    {"name": "inicio", "code": "home", "family": "areas", "batch": 1, "meaning": "Inicio.", "fill": True,
     "fillWhen": "elegido", "uses": ["panel", "Amistad"], "replaces": ["house"], "replacesDrawings": ["panel 32"],
     "note": "La pestaña."},
    {"name": "mas", "code": "add", "family": "senales", "batch": 2, "meaning": "Agregar.", "fill": False,
     "uses": ["Amistad"], "replaces": ["plus.circle", "plus"]},
]


def base_tree() -> dict[str, str]:
    return {
        f"{DESIGN}/inicio.svg": OUTLINE,
        f"{DESIGN}/inicio-relleno.svg": FILLED,
        f"{DESIGN}/mas.svg": OUTLINE,
        MANIFEST: manifest(BASE_ICONS),
        README: README_TEXT,
    }


def setting(path: str, value: str | None):
    def change(tree: dict[str, str]) -> None:
        if value is None:
            tree.pop(path, None)
        else:
            tree[path] = value
    return change


def with_icons(icons: list[dict]):
    return setting(MANIFEST, manifest(icons))


ERROR_CASES = [
    ("un SVG sin su fila", setting(f"{DESIGN}/nuevo.svg", OUTLINE), "nuevo.svg: un SVG sin su fila"),
    ("un relleno sin su contorno", setting(f"{DESIGN}/otro-relleno.svg", FILLED), "un relleno sin su contorno"),
    ("una fila sin su SVG", setting(f"{DESIGN}/mas.svg", None), "no tiene su SVG (Design/Icons/mas.svg)"),
    ("dos iconos con el mismo nombre en el código",
     with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], code="home")]), "«home» ya es de «inicio»"),
    ("un nombre en el código que es palabra de Swift",
     with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], code="default")]), "«default» no sirve como caso de Swift"),
    ("un nombre en el código con mayúscula inicial",
     with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], code="Add")]), "«Add» no sirve como caso de Swift"),
    ("un icono que se llama como relleno",
     with_icons(BASE_ICONS + [{"name": "x-relleno", "code": "x", "meaning": "X.", "replaces": []}]), "sin «-relleno»"),
    ("un icono sin significado",
     with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], meaning=" ")]), "falta qué significa"),
    ("un SVG con transform", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path ", '<path transform="rotate(45)" ')),
     "tiene «transform»"),
    ("un SVG con grupo", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path", "<g><path").replace("/><circle", "/></g><circle")),
     "tiene un grupo"),
    ("un SVG con style", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path ", '<path style="opacity:.5" ')), "tiene «style»"),
    ("un SVG con id", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path ", '<path id="a" ')), "tiene «id»"),
    ("un SVG de otro tamaño", setting(f"{DESIGN}/mas.svg", OUTLINE.replace('width="24"', 'width="20"')),
     "width tiene que ser «24»"),
    ("un SVG con un color fijo", setting(f"{DESIGN}/inicio-relleno.svg", FILLED.replace("currentColor", "#233f8f")),
     "el juego usa currentColor o none"),
    ("un SVG con comillas simples", setting(f"{DESIGN}/mas.svg", OUTLINE.replace('stroke="currentColor"', "stroke='currentColor'")),
     "usa comillas simples"),
    ("un SVG con un elemento <style>", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path", "<style>path{stroke:red}</style><path", 1)),
     "tiene <style>"),
    ("un SVG con una imagen externa", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path", '<image href="https://ejemplo.org/x.png"/><path', 1)),
     "tiene <image>"),
    ("un SVG con un enlace xlink", setting(f"{DESIGN}/mas.svg", OUTLINE.replace(
        'xmlns="http://www.w3.org/2000/svg"', 'xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"').replace(
        "<path ", '<path xlink:href="#a" ', 1)), "tiene «href»"),
    ("un SVG con opacity", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path ", '<path opacity="0.5" ', 1)), "tiene «opacity»"),
    ("un SVG con otro trazo", setting(f"{DESIGN}/mas.svg", OUTLINE.replace('stroke-width="1.75"', 'stroke-width="2"')),
     "stroke-width=«2»; el juego usa 1.75"),
    ("un SVG con remates cuadrados", setting(f"{DESIGN}/mas.svg", OUTLINE.replace("<path ", '<path stroke-linecap="square" ', 1)),
     "stroke-linecap=«square»"),
    ("un SVG con DOCTYPE", setting(f"{DESIGN}/mas.svg", '<!DOCTYPE svg>' + OUTLINE), "trae DOCTYPE"),
    ("icons.json que no es un objeto", setting(MANIFEST, "[]"), "tiene que ser un objeto con «icons»"),
    ("icons.json con «icons» que no es lista", setting(MANIFEST, '{"icons": {"inicio": 1}}'), "«icons» tiene que ser una lista"),
    ("icons.json con un icono que no es objeto", setting(MANIFEST, manifest(BASE_ICONS + ["mas"])),
     "el icono 3 de «icons» no es un objeto"),
    ("icons.json con un nombre que no es texto", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], name=7)]),
     "«name» tiene que ser texto"),
    ("icons.json con «replaces» nulo", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], replaces=None)]),
     "«replaces» es una lista de símbolos"),
    ("icons.json con una llave mal escrita en un icono", with_icons(BASE_ICONS[:1] + [
        dict(BASE_ICONS[1], replace=["plus"])]), "el icono 2: la llave «replace» no se conoce (son name, code, family"),
    ("una familia que no existe", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], family="señales")]),
     "«family» es una de areas, senales, estado, objetos"),
    ("una tanda que no es número", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], batch="2")]), "«batch» es el número"),
    ("«fill» sin su relleno", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], fill=True, fillWhen="elegido")]),
     "«fill» dice true y Design/Icons/mas-relleno.svg no existe"),
    ("un relleno que «fill» no declara", with_icons([dict(BASE_ICONS[0], fill=False, fillWhen="")] + BASE_ICONS[1:]),
     "«fill» dice false y Design/Icons/inicio-relleno.svg existe"),
    ("un relleno sin «fillWhen»", with_icons([dict(BASE_ICONS[0], fillWhen=" ")] + BASE_ICONS[1:]),
     "«fillWhen» dice cuándo va el relleno"),
    ("«fillWhen» sin relleno", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], fillWhen="elegido")]),
     "«fillWhen» dice cuándo va el relleno"),
    ("un uso que no existe", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], uses=["Android"])]),
     "«uses» es una lista de panel, Amistad, Servidores, sitio"),
    ("dibujos que no son lista", with_icons(BASE_ICONS[:1] + [dict(BASE_ICONS[1], replacesDrawings="panel 1")]),
     "«replacesDrawings» es una lista de dibujos"),
    ("una equivalencia propuesta en un icono que ya reemplaza", with_icons(BASE_ICONS[:1] + [
        dict(BASE_ICONS[1], wouldReplace=["plus.square"])]), "«wouldReplace» es solo para un icono que todavía no reemplaza"),
    ("una equivalencia propuesta que no es lista", with_icons(BASE_ICONS[:1] + [
        dict(BASE_ICONS[1], replaces=[], wouldReplace="minus")]), "«wouldReplace» es una lista de símbolos"),
    ("icons.json con una llave desconocida arriba", setting(MANIFEST, json.dumps({"icons": BASE_ICONS, "kep": []})),
     "la llave «kep» no se conoce (son about, fields, icons, kept)"),
    ("icons.json con una llave mal escrita en lo que se queda", setting(MANIFEST, manifest(BASE_ICONS, [
        {"what": "X", "symbol": ["x"], "why": "Y."}])), "el símbolo que se queda 1: la llave «symbol» no se conoce"),
    ("un SVG con texto dentro de una figura", setting(f"{DESIGN}/mas.svg", OUTLINE.replace('<path d="M12 5L12 19"/>',
                                                                                         '<path d="M12 5L12 19">hola</path>')),
     "<path> lleva texto dentro"),
    ("icons.json con «symbols» nulo", setting(MANIFEST, manifest(BASE_ICONS, [{"what": "X", "symbols": None, "why": "Y."}])),
     "«symbols» es una lista de símbolos"),
    ("icons.json con un símbolo que se queda que no es objeto", setting(MANIFEST, manifest(BASE_ICONS, ["x"])),
     "el símbolo que se queda 1 no es un objeto"),
    ("un SVG que no es XML", setting(f"{DESIGN}/mas.svg", "<svg><path></svg>"), "no es XML válido"),
    ("icons.json que no es JSON", setting(MANIFEST, "{"), "no es JSON válido"),
    ("un símbolo que se queda sin motivo", setting(MANIFEST, manifest(BASE_ICONS, [{"what": "X", "symbols": []}])),
     "dice qué es y por qué"),
    ("un símbolo que se queda en un archivo que no existe", setting(MANIFEST, manifest(BASE_ICONS, [
        {"what": "X", "symbols": ["x"], "why": "Porque sí.", "path": "Apps/No.swift"}])), "nombra Apps/No.swift, que no existe"),
    ("el README sin sus marcas", setting(README, "# Iconos\n"), "le faltan las marcas"),
]


def build(folder: pathlib.Path, tree: dict[str, str]) -> None:
    for relative, content in tree.items():
        path = folder / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")


def self_test() -> None:
    failures: list[str] = []
    checks = [0]

    def expect(condition: bool, title: str, detail: str = "") -> None:
        checks[0] += 1
        if not condition:
            failures.append(f"«{title}»" + (f": {detail}" if detail else ""))

    with tempfile.TemporaryDirectory() as temporary:
        base = pathlib.Path(temporary)

        root = base / "base"
        build(root, base_tree())
        changed, removed = write(root)
        expect(changed == 9 and removed == 0, "el árbol base genera el catálogo, el tipo y la tabla",
               f"escribió {changed} y borró {removed}")
        expect(differences(root) == [], "lo recién generado no tiene diferencias", "; ".join(differences(root)))
        snapshot = {path: path.read_bytes() for path in root.rglob("*") if path.is_file()}
        expect(write(root) == (0, 0), "volver a generar no cambia nada")
        expect(snapshot == {path: path.read_bytes() for path in root.rglob("*") if path.is_file()},
               "volver a generar deja los mismos archivos")

        svg = (root / CATALOG / "inicio.imageset" / "inicio.svg").read_text(encoding="utf-8")
        expect(svg == OUTLINE.replace("currentColor", "#000000"), "en el catálogo solo cambia currentColor", svg)
        imageset_json = json.loads((root / CATALOG / "inicio-relleno.imageset" / "Contents.json").read_text(encoding="utf-8"))
        expect(imageset_json["properties"] == {"preserves-vector-representation": True, "template-rendering-intent": "template"},
               "cada conjunto conserva el vector y es plantilla", str(imageset_json))
        expect(imageset_json["images"] == [{"filename": "inicio-relleno.svg", "idiom": "universal"}],
               "el conjunto nombra su SVG", str(imageset_json))
        expect(b'"preserves-vector-representation" : true' in (root / CATALOG / "mas.imageset" / "Contents.json").read_bytes(),
               "Contents.json con el formato de Xcode")

        code = (root / SWIFT).read_text(encoding="utf-8")
        expect('case home = "inicio"' in code and 'case add = "mas"' in code, "un caso por icono, con su nombre", code)
        expect(re.search(r"case \.home:\s*return true", code) is not None, "un icono con relleno dice que lo tiene", code)
        expect(re.search(r"case \.add:\s*return false", code) is not None, "uno sin relleno dice que no", code)
        expect("Equivale a `plus.circle` y `plus` de SF Symbols." in code, "el comentario dice qué símbolos reemplaza", code)
        expect("/// Inicio. La pestaña. Relleno — elegido. Equivale a `house` de SF Symbols." in code,
               "el comentario lleva la nota y cuándo va el relleno", code)
        expect("import" not in code, "el tipo no importa nada (ni SwiftUI)", code)

        text = (root / README).read_text(encoding="utf-8")
        expect(text.startswith("# Iconos\n\nLas reglas, a mano.") and text.endswith("Al final, a mano.\n"),
               "la tabla no toca lo escrito a mano", text)
        expect("| `inicio` | `.home` | Áreas | Inicio. La pestaña. | elegido | panel, Amistad | `house` |" in text
               and "viejo" not in text, "la tabla dice nombre, caso, familia, significado, relleno, usos y lo que reemplaza", text)
        expect("| El regreso | `chevron.backward` | Lo dibuja el sistema. |" in text,
               "la tabla trae los símbolos que se quedan", text)

        # Un icono que ninguna pantalla usa: su equivalencia propuesta se dice como propuesta, no como reemplazo.
        propuesta = base / "propuesta"
        tree = base_tree()
        tree[MANIFEST] = manifest(BASE_ICONS[:1] + [dict(BASE_ICONS[1], replaces=[], wouldReplace=["plus.square"])])
        build(propuesta, tree)
        write(propuesta)
        tabla = (propuesta / README).read_text(encoding="utf-8")
        tipo = (propuesta / SWIFT).read_text(encoding="utf-8")
        expect("| `mas` | `.add` | Señales | Agregar. | — | Amistad | — (sin usar; propuesta: `plus.square`) |" in tabla,
               "la tabla dice la equivalencia propuesta como propuesta", tabla)
        expect("Ninguna pantalla lo usa todavía; la equivalencia propuesta con SF Symbols es `plus.square`." in tipo
               and "Equivale a `plus.square`" not in tipo, "el comentario la dice como propuesta", tipo)

        (root / CATALOG / "viejo.imageset").mkdir()
        (root / CATALOG / "viejo.imageset" / "viejo.svg").write_text(OUTLINE, encoding="utf-8")
        expect(any("viejo.svg: sobra" in item for item in differences(root)), "un conjunto de más es una diferencia")
        write(root)
        expect(not (root / CATALOG / "viejo.imageset").exists(), "lo que sobra en el catálogo se borra")

        # Los archivos ocultos del sistema en el catálogo no son diferencias ni se borran.
        (root / CATALOG / ".DS_Store").write_bytes(b"\x00")
        (root / CATALOG / "mas.imageset" / ".DS_Store").write_bytes(b"\x00")
        expect(differences(root) == [], "los archivos ocultos del catálogo no son diferencias", "; ".join(differences(root)))
        write(root)
        expect((root / CATALOG / ".DS_Store").is_file() and (root / CATALOG / "mas.imageset" / ".DS_Store").is_file(),
               "volver a generar no borra los archivos ocultos del catálogo")

        # Lo que hay en Design/Icons/ y no se usa se avisa; lo oculto, no.
        (root / DESIGN / "Extra.SVG").write_text(OUTLINE, encoding="utf-8")
        (root / DESIGN / "sub").mkdir()
        (root / DESIGN / "sub" / "otro.svg").write_text(OUTLINE, encoding="utf-8")
        (root / DESIGN / "notas.txt").write_text("x", encoding="utf-8")
        (root / DESIGN / ".DS_Store").write_bytes(b"\x00")
        (root / DESIGN / "tools").mkdir()
        (root / DESIGN / "tools" / "iconos.py").write_text("# el programa que dibuja\n", encoding="utf-8")
        (root / DESIGN / "tools" / "README.md").write_text("# Cómo se hizo\n", encoding="utf-8")
        warnings = ignored_files(root)
        expect(len(warnings) == 3 and all(any(name in item for item in warnings)
                                          for name in ("Extra.SVG", "sub/otro.svg", "notas.txt")),
               "se avisa de lo que el generador no usa en Design/Icons/", "; ".join(warnings))
        expect(not any(".DS_Store" in item for item in warnings), "los archivos ocultos de Design/Icons/ no se avisan")
        expect(not any(item.startswith(f"{DESIGN}/tools/") for item in warnings),
               "tools/ (el programa que dibuja el juego) no se avisa", "; ".join(warnings))
        expect(differences(root) == [], "lo que no se usa no cambia lo generado", "; ".join(differences(root)))

        (root / DESIGN / "mas.svg").write_text(OUTLINE.replace("M12 5", "M12 6"), encoding="utf-8")
        expect(any("mas.imageset/mas.svg: no es lo que genera" in item for item in differences(root)),
               "un SVG cambiado sin volver a generar es una diferencia", "; ".join(differences(root)))

        for index, (title, change, expected) in enumerate(ERROR_CASES):
            root = base / f"caso-{index}"
            tree = base_tree()
            change(tree)
            build(root, tree)
            try:
                write(root)
            except IconError as error:
                if not any(expected in problem for problem in error.problems):
                    failures.append(f"«{title}»: se esperaba «{expected}» y hubo:\n    " + "\n    ".join(error.problems))
                if (root / CATALOG).exists() or (root / SWIFT).exists():
                    failures.append(f"«{title}»: con un problema no debía escribir nada")
            else:
                failures.append(f"«{title}»: debía fallar con «{expected}» y generó")
    total = len(ERROR_CASES) + checks[0]
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(f"autoprueba: {len(failures)} de {total} casos fallaron")
    print(f"autoprueba en orden: {total} casos")


if __name__ == "__main__":
    main()
