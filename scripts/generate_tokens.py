#!/usr/bin/env python3
"""Convierte Design/tokens.json (copia del design system "Amistad SLW") en Swift.

Uso: python3 scripts/generate_tokens.py
Escribe Packages/AmistadKit/Sources/AmistadDesign/Tokens.generated.swift
"""
import json
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "Design", "tokens.json")
OUT = os.path.join(ROOT, "Packages", "AmistadKit", "Sources", "AmistadDesign", "Tokens.generated.swift")


def camel(name):
    parts = re.split(r"[-_.]", name)
    return parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])


def parse_color(value):
    value = value.strip()
    m = re.fullmatch(r"#([0-9a-fA-F]{6})", value)
    if m:
        h = m.group(1)
        return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 1.0
    m = re.fullmatch(r"rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)", value)
    if m:
        return int(m.group(1)), int(m.group(2)), int(m.group(3)), float(m.group(4) or 1)
    raise ValueError("color no reconocido: " + value)


def main():
    with open(SRC, encoding="utf-8") as f:
        tokens = json.load(f)
    themes = [t["id"] for t in tokens["color"]["themes"]]
    colors = tokens["color"]["tokens"]
    by_name = {c["name"]: c for c in colors}

    def resolve(tok, theme, depth=0):
        value = tok["value"]
        if isinstance(value, dict):
            value = value.get(theme, value.get(themes[0]))
        alias = re.fullmatch(r"\{(.+)\}", value)
        if alias:
            if depth > 16:
                raise ValueError("alias en ciclo: " + tok["name"])
            return resolve(by_name[alias.group(1)], theme, depth + 1)
        return parse_color(value)

    out = []
    out.append("// Generado por scripts/generate_tokens.py a partir de Design/tokens.json.")
    out.append("// No editar a mano: cambia el design system, copia su tokens.json y vuelve a generar.")
    out.append("")
    out.append("import SwiftUI")
    out.append("")
    out.append("/// Colores de un tema. `Palette.amistad` es la app de la iglesia; `Palette.servidores`, la de la entrada.")
    out.append("public struct Palette: Sendable {")
    for c in colors:
        usage = " ".join(c.get("usage", "").split())
        out.append("    /// " + usage)
        out.append("    public let %s: Color" % camel(c["name"]))
    out.append("}")
    out.append("")
    out.append("public extension Palette {")
    for theme in themes:
        out.append("    static let %s = Palette(" % camel(theme))
        rows = []
        for c in colors:
            r, g, b, a = resolve(c, theme)
            rows.append("        %s: Color(.sRGB, red: %d / 255, green: %d / 255, blue: %d / 255, opacity: %s)"
                        % (camel(c["name"]), r, g, b, ("%g" % a)))
        out.append(",\n".join(rows))
        out.append("    )")
        out.append("")
    out[-1] = "}"
    out.append("")

    def px(value):
        return "%g" % float(str(value).replace("px", ""))

    for family, enum, strip in (("spacing", "Space", "space-"), ("radius", "Radius", "radius-"), ("size", "Size", "")):
        out.append("public enum %s {" % enum)
        for t in tokens[family]["tokens"]:
            name = t["name"][len(strip):] if strip and t["name"].startswith(strip) else t["name"]
            ident = camel(name)
            if ident == "2xl":
                ident = "xxl"
            elif ident[0].isdigit():
                ident = "s" + ident
            out.append("    /// " + " ".join(t.get("usage", "").split()))
            out.append("    public static let %s: CGFloat = %s" % (ident, px(t["value"])))
        out.append("}")
        out.append("")

    weights = {400: ".regular", 500: ".medium", 600: ".semibold", 700: ".bold"}
    relative = {"display": ".largeTitle", "title-lg": ".largeTitle", "title-md": ".title", "title-sm": ".title2",
                "heading": ".title3", "tile-title": ".headline", "button": ".body", "body-strong": ".body",
                "body": ".body", "label": ".subheadline", "callout": ".subheadline", "caption": ".footnote",
                "footnote": ".caption", "tab": ".caption2", "overline": ".caption2"}
    out.append("public extension TextStyle {")
    for group in tokens["type"]["groups"]:
        for s in group["styles"]:
            size = float(str(s["fontSize"]).replace("px", ""))
            lh = s.get("lineHeight", 1.2)
            if isinstance(lh, str):
                lh = float(lh.replace("px", "")) / size
            tracking = float(str(s.get("letterSpacing", "0")).replace("em", ""))
            out.append("    /// " + " ".join(s.get("usage", "").split()))
            out.append("    static let %s = TextStyle(family: .%s, size: %g, weight: %s, lineHeight: %g, tracking: %g, relativeTo: %s)"
                       % (camel(s["name"]), group["family"], size, weights[int(s["fontWeight"])], round(lh, 3), tracking,
                          relative.get(s["name"], ".body")))
    out.append("}")
    out.append("")
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(out))
    print("escrito", os.path.relpath(OUT, ROOT), "-", len(colors), "colores,", len(themes), "temas")


if __name__ == "__main__":
    main()
