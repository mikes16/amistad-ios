#!/usr/bin/env python3
"""Genera el manifiesto de operaciones registradas de las apps de iOS.

La API en producción solo ejecuta operaciones registradas (TRUSTED_DOCUMENTS=enforce). Este script
lee las operaciones de todas las funcionalidades, Packages/AmistadKit/Sources/*/Data/Operations/*.graphql,
y escribe trusted-documents/apps-ios.json en el formato de manifiesto de Apollo que la API acepta,
ordenadas por nombre de operación. Ese archivo
se copia a la carpeta trusted-documents/ del repositorio amistad-api, y la API se despliega con él
antes de publicar una versión de la app que cambie alguna operación.

    python3 scripts/trusted_documents.py           escribe el manifiesto
    python3 scripts/trusted_documents.py --check   falla si el manifiesto no está al día
"""
import hashlib
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Packages" / "AmistadKit" / "Sources"
MANIFEST = ROOT / "trusted-documents" / "apps-ios.json"


def build() -> str:
    operations = []
    seen: dict[str, pathlib.Path] = {}
    for path in SOURCES.glob("*/Data/Operations/*.graphql"):
        where = path.relative_to(ROOT)
        # El mismo recorte que hace GraphQLDocuments.text(named:in:) en Swift.
        body = path.read_text(encoding="utf-8").strip()
        if not body.isascii():
            sys.exit(f"{where}: solo ASCII, para que el texto sea idéntico byte por byte")
        match = re.match(r"(query|mutation)\s+(\w+)", body)
        if not match or match.group(2) != path.stem:
            sys.exit(f"{where}: la operación debe llamarse {path.stem}")
        if path.stem in seen:
            sys.exit(f"{where}: ya existe una operación {path.stem} en {seen[path.stem]}")
        seen[path.stem] = where
        operations.append(
            {
                "id": hashlib.sha256(body.encode("utf-8")).hexdigest(),
                "name": match.group(2),
                "type": match.group(1),
                "body": body,
            }
        )
    operations.sort(key=lambda operation: operation["name"])
    manifest = {"format": "apollo-persisted-query-manifest", "version": 1, "operations": operations}
    return json.dumps(manifest, indent=2, ensure_ascii=True) + "\n"


def main() -> None:
    text = build()
    if "--check" in sys.argv:
        current = MANIFEST.read_text(encoding="utf-8") if MANIFEST.exists() else ""
        if current != text:
            sys.exit("trusted-documents/apps-ios.json no está al día: corre scripts/trusted_documents.py")
        print("manifiesto al día")
        return
    MANIFEST.parent.mkdir(exist_ok=True)
    MANIFEST.write_text(text, encoding="utf-8")
    print(f"escrito {MANIFEST.relative_to(ROOT)} con {text.count(chr(34) + 'id' + chr(34))} operaciones")


if __name__ == "__main__":
    main()
