"""Lee `xcrun xcresulttool get test-results tests` (JSON, por la entrada estándar) y escribe las pruebas que fallaron,
con sus mensajes, y las más lentas, con lo que tardaron. Así una falla en el simulador dice si una prueba se quedó
esperando algo o si todo iba lento. No falla nunca: si el formato cambia, lo dice y termina.
"""
import json
import re
import sys


def seconds(node):
    value = node.get("durationInSeconds")
    if isinstance(value, (int, float)):
        return float(value)
    match = re.match(r"([\d.]+)\s*s", str(node.get("duration", "")))
    return float(match.group(1)) if match else None


def walk(node, path, cases):
    if isinstance(node, list):
        for item in node:
            walk(item, path, cases)
        return
    if not isinstance(node, dict):
        return
    name = node.get("name", "")
    kind = node.get("nodeType", "")
    if kind == "Test Case":
        messages = [child.get("name", "") for child in node.get("children", []) if "Message" in child.get("nodeType", "")]
        cases.append((" / ".join(path + [name]), node.get("result", ""), seconds(node), messages))
        return
    for key in ("testNodes", "children", "devices"):
        if key in node:
            walk(node[key], path + ([name] if name and kind in ("Test Suite", "Unit test bundle") else []), cases)


def main():
    try:
        data = json.load(sys.stdin)
    except ValueError as error:
        print(f"No se pudo leer el JSON de xcresulttool: {error}")
        return
    cases = []
    walk(data, [], cases)
    if not cases:
        print("No se encontraron pruebas en el JSON (¿cambió el formato?).")
        return
    failed = [case for case in cases if case[1] not in ("Passed", "Expected Failure", "Skipped")]
    print(f"{len(cases)} pruebas; {len(failed)} no pasaron.")
    for name, result, duration, messages in failed:
        print(f"\n✘ {name} ({result}, {duration} s)")
        for message in messages:
            print(f"    {message}")
    print("\nLas 30 más lentas:")
    timed = sorted((case for case in cases if case[2] is not None), key=lambda case: -case[2])
    for name, result, duration, _ in timed[:30]:
        print(f"  {duration:8.2f} s  {result:8}  {name}")


if __name__ == "__main__":
    main()
