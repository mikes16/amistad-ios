#!/usr/bin/env python3
"""Compara las versiones con que se compilaron las apps con las fijas (`Apps/Package.resolved`).

Xcode guarda lo que resolvió en `workspace-state.json` (en DerivedData, `SourcePackages/`). Cada paquete de ahí tiene
que estar en `Apps/Package.resolved` con la misma versión y la misma revisión, y cada uno de `Apps/Package.resolved`
tiene que estar resuelto: si no, sale con 1 y dice cuál difiere (`::error::` para el CI). Los paquetes locales
(`AmistadKit`) no cuentan. Así un cambio de versión, también de una transitiva, es siempre un commit de ese archivo.

    python3 scripts/package_versions.py --check <workspace-state.json>   # contra Apps/Package.resolved
    python3 scripts/package_versions.py --check <workspace-state.json> --resolved <otro Package.resolved>
    python3 scripts/package_versions.py --self-test                     # prueba el script (y copy_package_resolved.sh)

En la Mac, antes de archivar: `python3 scripts/package_versions.py --check <DerivedData>/SourcePackages/workspace-state.json`.
"""
from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESOLVED = "Apps/Package.resolved"


def pinned(resolved: dict) -> dict[str, tuple[str, str]]:
    """Lo fijo: identidad → (versión, revisión)."""
    return {
        str(pin["identity"]).lower(): (str(pin["state"].get("version") or pin["state"].get("branch") or "-"),
                                       str(pin["state"].get("revision", "-")))
        for pin in resolved.get("pins", [])
    }


def built(state: dict) -> dict[str, tuple[str, str]]:
    """Lo que Xcode resolvió (sin los paquetes locales): identidad → (versión, revisión)."""
    found = {}
    for dependency in state["object"]["dependencies"]:
        reference = dependency["packageRef"]
        if reference.get("kind") in ("fileSystem", "localSourceControl"):
            continue
        checkout = dependency.get("state", {}).get("checkoutState", {})
        found[str(reference["identity"]).lower()] = (
            str(checkout.get("version") or checkout.get("branch") or "-"), str(checkout.get("revision", "-"))
        )
    return found


def compare(resolved: dict, state: dict) -> list[str]:
    """Lo que difiere, en palabras. Vacío si todo coincide."""
    fixed, used = pinned(resolved), built(state)
    problems = []
    for name in sorted(set(fixed) | set(used)):
        if name not in used:
            problems.append(f"{name} está en {RESOLVED} ({fixed[name][0]}) pero no se resolvió")
        elif name not in fixed:
            problems.append(f"{name} {used[name][0]} se resolvió y no está en {RESOLVED}")
        elif fixed[name] != used[name]:
            problems.append(
                f"{name}: {RESOLVED} fija {fixed[name][0]} ({fixed[name][1]}) y se resolvió {used[name][0]} ({used[name][1]})"
            )
    return problems


def check(state_path: pathlib.Path, resolved_path: pathlib.Path) -> int:
    resolved = json.loads(resolved_path.read_text(encoding="utf-8"))
    state = json.loads(state_path.read_text(encoding="utf-8"))
    problems = compare(resolved, state)
    if problems:
        for problem in problems:
            print(f"::error::{problem}")
        print(f"Xcode resolvió otras versiones que las de {RESOLVED}: si el cambio es a propósito, commitea la resolución nueva.")
        return 1
    print(f"Las {len(built(state))} versiones resueltas son las de {RESOLVED}.")
    return 0


def main() -> None:
    args = sys.argv[1:]
    if args == ["--self-test"]:
        self_test()
        return
    if len(args) == 2 and args[0] == "--check":
        sys.exit(check(pathlib.Path(args[1]), ROOT / RESOLVED))
    if len(args) == 4 and args[0] == "--check" and args[2] == "--resolved":
        sys.exit(check(pathlib.Path(args[1]), pathlib.Path(args[3])))
    sys.exit("uso: python3 scripts/package_versions.py --check <workspace-state.json> [--resolved <Package.resolved>] | --self-test")


# MARK: - Autoprueba

def pin(identity: str, version: str, revision: str) -> dict:
    return {"identity": identity, "kind": "remoteSourceControl", "location": f"https://github.com/x/{identity}.git",
            "state": {"revision": revision, "version": version}}


def dependency(identity: str, version: str | None, revision: str, kind: str = "remoteSourceControl") -> dict:
    checkout = {"revision": revision}
    if version:
        checkout["version"] = version
    state = {"name": "sourceControlCheckout", "checkoutState": checkout} if kind == "remoteSourceControl" else {"name": "fileSystem"}
    return {"basedOn": None, "packageRef": {"identity": identity, "kind": kind, "location": "x", "name": identity}, "state": state}


RESOLVED_SAMPLE = {"pins": [pin("firebase-ios-sdk", "12.19.3", "a" * 40), pin("nanopb", "2.30910.1", "b" * 40)], "version": 2}
SAME = [dependency("Firebase-iOS-SDK", "12.19.3", "a" * 40), dependency("nanopb", "2.30910.1", "b" * 40),
        dependency("amistadkit", None, "-", kind="fileSystem")]

CASES = [
    ("lo mismo, con el paquete local y otra capitalización", SAME, None),
    ("otra versión de una transitiva", [SAME[0], dependency("nanopb", "2.30910.2", "b" * 40)], "nanopb: Apps/Package.resolved fija 2.30910.1"),
    ("la misma versión con otra revisión", [SAME[0], dependency("nanopb", "2.30910.1", "c" * 40)], "se resolvió 2.30910.1 (cccc"),
    ("un paquete que no está fijo", SAME + [dependency("leveldb", "1.22.5", "d" * 40)], "leveldb 1.22.5 se resolvió y no está"),
    ("un paquete fijo que no se resolvió", [SAME[0]], "nanopb está en Apps/Package.resolved (2.30910.1) pero no se resolvió"),
]


def workspace(dependencies: list[dict]) -> dict:
    return {"object": {"artifacts": [], "dependencies": dependencies, "prebuilts": []}, "version": 7}


def run_check(folder: pathlib.Path, dependencies: list[dict]) -> tuple[int, str]:
    (folder / "Apps").mkdir(parents=True, exist_ok=True)
    (folder / RESOLVED).write_text(json.dumps(RESOLVED_SAMPLE), encoding="utf-8")
    state = folder / "workspace-state.json"
    state.write_text(json.dumps(workspace(dependencies)), encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(pathlib.Path(__file__).resolve()), "--check", str(state), "--resolved", str(folder / RESOLVED)],
        capture_output=True, text=True,
    )
    return result.returncode, result.stdout + result.stderr


def copy_cases(folder: pathlib.Path) -> list[str]:
    """`copy_package_resolved.sh` como lo corre XcodeGen: copia en la Mac y en el CI; sin Apps/Package.resolved, nada."""
    failures = []
    script = ROOT / "scripts" / "copy_package_resolved.sh"
    linux = json.dumps({"pins": [pin("swift-crypto", "3.15.1", "e" * 40)], "version": 2})
    environment = {key: value for key, value in os.environ.items() if key != "GITHUB_ACTIONS"}

    def tree(name: str, with_resolved: bool) -> pathlib.Path:
        root = folder / name
        (root / "Apps").mkdir(parents=True)
        (root / "Packages" / "AmistadKit").mkdir(parents=True)
        (root / "Packages" / "AmistadKit" / "Package.resolved").write_text(linux, encoding="utf-8")
        if with_resolved:
            (root / RESOLVED).write_text(json.dumps(RESOLVED_SAMPLE), encoding="utf-8")
        return root

    def package(root: pathlib.Path) -> str:
        return (root / "Packages" / "AmistadKit" / "Package.resolved").read_text(encoding="utf-8")

    for title, name, with_resolved, ci, expected in [
        ("en el CI copia la resolución al paquete", "ci", True, True, json.dumps(RESOLVED_SAMPLE)),
        ("en la Mac también la copia", "mac", True, False, json.dumps(RESOLVED_SAMPLE)),
        ("sin Apps/Package.resolved no toca nada", "sin", False, True, linux),
    ]:
        root = tree(name, with_resolved)
        env = {**environment, **({"GITHUB_ACTIONS": "true"} if ci else {})}
        result = subprocess.run(["sh", str(script)], cwd=root, capture_output=True, text=True, env=env)
        if result.returncode != 0 or package(root) != expected:
            failures.append(f"«{title}»: salió con {result.returncode} y el archivo del paquete quedó distinto:\n    {result.stdout}{result.stderr}")
    return failures


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        for index, (title, dependencies, expected) in enumerate(CASES):
            code, output = run_check(pathlib.Path(folder) / str(index), dependencies)
            if expected is None and code != 0:
                failures.append(f"«{title}»: debía salir con 0 y salió con {code}:\n    {output.strip()}")
            elif expected is not None and (code != 1 or "::error::" not in output or expected not in output):
                failures.append(f"«{title}»: se esperaba salir con 1 y «{expected}»; salió con {code}:\n    {output.strip()}")
        failures += copy_cases(pathlib.Path(folder) / "copia")
    total = len(CASES) + 3
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(f"autoprueba: {len(failures)} de {total} casos fallaron")
    print(f"autoprueba en orden: {total} casos")


if __name__ == "__main__":
    main()
