#!/usr/bin/env python3
"""Genera el manifiesto de operaciones registradas de las apps de iOS.

La API en producción solo ejecuta operaciones registradas (TRUSTED_DOCUMENTS=enforce). Este script
lee Packages/AmistadKit/Sources/AmistadAPI/Operations/*.graphql y escribe
trusted-documents/apps-ios.json en el formato de manifiesto de Apollo que la API acepta. Ese archivo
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
OPERATIONS = ROOT / "Packages" / "AmistadKit" / "Sources" / "AmistadAPI" / "Operations"
MANIFEST = ROOT / "trusted-documents" / "apps-ios.json"


def build() -> str:
    operations = []
    for path in sorted(OPERATIONS.glob("*.graphql")):
        # El mismo recorte que hace GraphQLDocuments.text(named:) en Swift.
        body = path.read_text(encoding="utf-8").strip()
        if not body.isascii():
            sys.exit(f"{path.name}: solo ASCII, para que el texto sea idéntico byte por byte")
        match = re.match(r"(query|mutation)\s+(\w+)", body)
        if not match or match.group(2) != path.stem:
            sys.exit(f"{path.name}: la operación debe llamarse {path.stem}")
        operations.append(
            {
                "id": hashlib.sha256(body.encode("utf-8")).hexdigest(),
                "name": match.group(2),
                "type": match.group(1),
                "body": body,
            }
        )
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
