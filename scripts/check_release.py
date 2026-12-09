#!/usr/bin/env python3
"""Revisa, antes y después de compilar una app en Release, que tenga lo que necesita para publicarse. Lo llaman dos
fases de cada app (`project.yml`): «Revisar lo de la tienda», antes de compilar, con las llaves de compilación en el
entorno, y «Revisar lo que va dentro», al final, con la app ya armada (`--bundle`).

En Debug no revisa nada: se entra con tokens de desarrollo y sin cobro con tarjeta. En Release falla si:

- falta `SUPABASE_URL` (o no es `https` con servidor) o `SUPABASE_ANON_KEY` (las dos apps: sin ellas nadie puede
  entrar), o la llave es la de servicio (`service_role`, `sb_secret_…`), que nunca va en una app;
- falta `STRIPE_PUBLISHABLE_KEY` en Amistad, o no es una llave publicable (`pk_…`; nunca la secreta);
- una llave trae el marcador del ejemplo sin llenar (`<proyecto>`, `<pk_…>`): cuenta como que falta;
- una dirección (`AMISTAD_API_URL`, `AMISTAD_SITE_URL`, `AMISTAD_PRIVACY_URL`, y `AMISTAD_TERMS_URL` y
  `AMISTAD_STORE_URL` si tienen valor) no es `https` con servidor: un `//` escrito tal cual en un `.xcconfig` corta el
  valor en `https:` (se escribe `https:/$()/…`);
- falta `Apps/<App>/Resources/GoogleService-Info.plist`, no es un plist o es de otra app (sin él no hay
  notificaciones);
- con `--bundle`: ese plist no quedó dentro de la app (se agregó después de generar el proyecto: hay que volver a
  correr `xcodegen generate`).

Cada falla dice qué falta y dónde se pone, con `error:` para que Xcode la muestre como error de la compilación.

    python3 scripts/check_release.py --app Amistad                       # con CONFIGURATION, SUPABASE_URL… en el entorno
    python3 scripts/check_release.py --app Amistad --bundle <ruta>.app   # lo que quedó dentro de la app
    python3 scripts/check_release.py --self-test                         # prueba el script, también como proceso
"""
from __future__ import annotations

import base64
import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlparse

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS = {
    # La app y las llaves que necesita además de las de todas.
    "Amistad": ("STRIPE_PUBLISHABLE_KEY",),
    "Servidores": (),
}
LOCAL = "Config/Local.xcconfig"
SHARED = "Config/Shared.xcconfig"
FIREBASE_FILE = "GoogleService-Info.plist"
# Las direcciones: la llave, si es obligatoria y dónde se pone.
ADDRESSES = (
    ("AMISTAD_API_URL", True, f"{LOCAL} o {SHARED}"),
    ("AMISTAD_SITE_URL", True, SHARED),
    ("AMISTAD_PRIVACY_URL", True, SHARED),
    ("AMISTAD_TERMS_URL", False, SHARED),
    ("AMISTAD_STORE_URL", False, f"{SHARED} (AMISTAD_STORE_URL_<APP>)"),
)


def is_placeholder(value: str) -> bool:
    """Trae el marcador del ejemplo (`<proyecto>`, `<pk_…>`): la misma regla que `BuildSetting` en la app."""
    return any(mark in value for mark in ("<", ">", "…"))


def is_https(value: str) -> bool:
    url = urlparse(value)
    return url.scheme == "https" and bool(url.hostname)


def value(env: dict[str, str], key: str) -> str:
    return env.get(key, "").strip()


def is_service_key(key: str) -> bool:
    """La llave de servicio de Supabase: `sb_secret_…`, o un JWT con `role: service_role`."""
    if key.startswith("sb_secret_"):
        return True
    parts = key.split(".")
    if len(parts) != 3:
        return False
    try:
        payload = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
    except Exception:
        return False
    return isinstance(payload, dict) and payload.get("role") == "service_role"


def firebase_problems(plist_path: pathlib.Path, where: str, app: str, env: dict[str, str], missing: str) -> list[str]:
    """Lo que está mal del `GoogleService-Info.plist` en `plist_path`."""
    if not plist_path.is_file():
        return [missing]
    try:
        plist = plistlib.loads(plist_path.read_bytes())
    except Exception:
        plist = None
    if not isinstance(plist, dict):
        return [f"{where} no es un plist: vuelve a bajarlo de la consola de Firebase."]
    bundle = value(env, "PRODUCT_BUNDLE_IDENTIFIER")
    if bundle and plist.get("BUNDLE_ID") and plist.get("BUNDLE_ID") != bundle:
        return [f"{where} es de otra app ({plist.get('BUNDLE_ID')}, y esta es {bundle}): baja el de {app}."]
    return []


def check(root: pathlib.Path, app: str, env: dict[str, str]) -> list[str]:
    """Lo que falta para publicar `app`, con dónde se pone. Vacío si nada (o si no es Release)."""
    if value(env, "CONFIGURATION") != "Release":
        return []
    if app not in APPS:
        return [f"{app} no es una de las apps ({', '.join(APPS)})"]
    problems: list[str] = []

    supabase = value(env, "SUPABASE_URL")
    if not supabase or is_placeholder(supabase):
        problems.append(f"Falta SUPABASE_URL (el proyecto de Supabase Auth; el del ejemplo no cuenta): ponlo en {LOCAL}.")
    elif not is_https(supabase):
        problems.append(f"SUPABASE_URL tiene que ser https con su servidor (en {LOCAL}, escrito https:/$()/…).")
    anon = value(env, "SUPABASE_ANON_KEY")
    if not anon or is_placeholder(anon):
        problems.append(f"Falta SUPABASE_ANON_KEY (la llave pública `anon` de Supabase; la del ejemplo no cuenta): ponla en {LOCAL}.")
    elif is_service_key(anon):
        problems.append(f"SUPABASE_ANON_KEY es la llave de servicio de Supabase: nunca va en la app. Usa la pública (`anon`) en {LOCAL}.")

    if "STRIPE_PUBLISHABLE_KEY" in APPS[app]:
        stripe = value(env, "STRIPE_PUBLISHABLE_KEY")
        if not stripe or is_placeholder(stripe):
            problems.append(f"Falta STRIPE_PUBLISHABLE_KEY (la llave publicable de Stripe, pk_…; la del ejemplo no cuenta): ponla en {LOCAL}.")
        elif stripe.startswith(("sk_", "rk_")):
            problems.append(f"STRIPE_PUBLISHABLE_KEY es una llave secreta: nunca va en la app. Usa la publicable (pk_…) en {LOCAL}.")
        elif not stripe.startswith("pk_"):
            problems.append(f"STRIPE_PUBLISHABLE_KEY no es una llave publicable de Stripe (pk_…): revísala en {LOCAL}.")

    for key, required, place in ADDRESSES:
        address = value(env, key)
        if not address and not required:
            continue
        if not is_https(address) or is_placeholder(address):
            problems.append(
                f"La dirección {key} = {address or 'vacía'} tiene que ser https con su servidor (en {place}, escrita https:/$()/…)."
            )

    where = f"Apps/{app}/Resources/{FIREBASE_FILE}"
    problems += firebase_problems(
        root / "Apps" / app / "Resources" / FIREBASE_FILE, where, app, env,
        f"Falta {where}: bájalo de la consola de Firebase (la app de iOS de {app}) y ponlo ahí; luego vuelve a generar el proyecto (xcodegen generate). No se commitea.",
    )
    return problems


def check_bundle(bundle: pathlib.Path, app: str, env: dict[str, str]) -> list[str]:
    """Lo que falta dentro de la app ya armada. Vacío si nada (o si no es Release)."""
    if value(env, "CONFIGURATION") != "Release":
        return []
    return firebase_problems(
        bundle / FIREBASE_FILE, f"{FIREBASE_FILE} dentro de {bundle.name}", app, env,
        f"{FIREBASE_FILE} no quedó dentro de {bundle.name}: se agregó después de generar el proyecto. Corre `xcodegen generate` y vuelve a compilar.",
    )


def main() -> None:
    args = sys.argv[1:]
    if args == ["--self-test"]:
        self_test()
        return
    if len(args) not in (2, 4) or args[0] != "--app" or (len(args) == 4 and args[2] != "--bundle"):
        sys.exit("uso: python3 scripts/check_release.py --app <Amistad|Servidores> [--bundle <ruta>.app] | --self-test")
    app = args[1]
    env = dict(os.environ)
    if len(args) == 4:
        problems = check_bundle(pathlib.Path(args[3]), app, env)
        done = f"{app} en Release: {FIREBASE_FILE} va dentro de la app."
    else:
        problems = check(pathlib.Path(env.get("SRCROOT") or ROOT), app, env)
        done = f"{app} en Release: llaves, direcciones y Firebase en orden."
    if problems:
        for problem in problems:
            print(f"error: {app} en Release: {problem}")
        sys.exit(1)
    if value(env, "CONFIGURATION") == "Release":
        print(done)


# MARK: - Autoprueba

def jwt(payload: dict) -> str:
    """Un JWT armado (sin firma válida), para probar cómo se lee su `role`."""
    encode = lambda part: base64.urlsafe_b64encode(json.dumps(part).encode()).decode().rstrip("=")
    return f"{encode({'alg': 'HS256'})}.{encode(payload)}.firma"


GOOD = {
    "CONFIGURATION": "Release",
    "SUPABASE_URL": "https://abc.supabase.co",
    "SUPABASE_ANON_KEY": jwt({"role": "anon"}),
    "STRIPE_PUBLISHABLE_KEY": "pk_test_123",
    "AMISTAD_API_URL": "https://api.somosamistad.org/graphql",
    "AMISTAD_SITE_URL": "https://somosamistad.org",
    "AMISTAD_PRIVACY_URL": "https://somosamistad.org/privacidad",
    "AMISTAD_TERMS_URL": "",
    "AMISTAD_STORE_URL": "",
    "PRODUCT_BUNDLE_IDENTIFIER": "org.somosamistad.amistad",
}
FIREBASE = plistlib.dumps({"BUNDLE_ID": "org.somosamistad.amistad", "GOOGLE_APP_ID": "1:2:ios:3"})
AMISTAD_FIREBASE = f"Apps/Amistad/Resources/{FIREBASE_FILE}"


def with_env(**changes: str):
    return lambda env, files: env.update(changes)


CASES = [
    ("Amistad completa", "Amistad", lambda env, files: None, None),
    ("con términos y tienda", "Amistad", with_env(AMISTAD_TERMS_URL="https://somosamistad.org/terminos",
                                                AMISTAD_STORE_URL="https://apps.apple.com/mx/app/amistad/id1"), None),
    ("en Debug no se revisa nada", "Amistad", lambda env, files: (env.clear(), env.update({"CONFIGURATION": "Debug"}), files.clear()), None),
    ("Servidores no necesita Stripe", "Servidores", lambda env, files: (
        env.pop("STRIPE_PUBLISHABLE_KEY"), env.update({"PRODUCT_BUNDLE_IDENTIFIER": "org.somosamistad.servidores"}),
        files.update({f"Apps/Servidores/Resources/{FIREBASE_FILE}": plistlib.dumps({"BUNDLE_ID": "org.somosamistad.servidores"})})
    ), None),
    ("la llave nueva de Supabase (sb_publishable_)", "Amistad", with_env(SUPABASE_ANON_KEY="sb_publishable_abc"), None),
    ("sin Supabase", "Servidores", with_env(SUPABASE_URL="", SUPABASE_ANON_KEY=""), "Falta SUPABASE_URL"),
    ("sin la llave de Supabase", "Amistad", with_env(SUPABASE_ANON_KEY="  "), "Falta SUPABASE_ANON_KEY"),
    ("Supabase sin https", "Amistad", with_env(SUPABASE_URL="http://abc.supabase.co"), "SUPABASE_URL tiene que ser https"),
    ("Supabase cortado por un comentario del xcconfig", "Amistad", with_env(SUPABASE_URL="https:"), "SUPABASE_URL tiene que ser https"),
    ("lo del ejemplo sin llenar", "Amistad", with_env(SUPABASE_URL="<proyecto>", SUPABASE_ANON_KEY="<llave anon>"), "Falta SUPABASE_URL"),
    ("la dirección de Supabase del ejemplo", "Amistad", with_env(SUPABASE_URL="https://<proyecto>.supabase.co"), "Falta SUPABASE_URL"),
    ("la llave anon del ejemplo", "Amistad", with_env(SUPABASE_ANON_KEY="<llave anon>"), "Falta SUPABASE_ANON_KEY"),
    ("la llave de servicio de Supabase (JWT)", "Amistad", with_env(SUPABASE_ANON_KEY=jwt({"role": "service_role"})), "llave de servicio"),
    ("la llave secreta nueva de Supabase", "Servidores", with_env(SUPABASE_ANON_KEY="sb_secret_abc"), "llave de servicio"),
    ("Amistad sin Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY=""), "Falta STRIPE_PUBLISHABLE_KEY"),
    ("la llave de Stripe del ejemplo", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="<pk_…>"), "Falta STRIPE_PUBLISHABLE_KEY"),
    ("la llave de Stripe a medio llenar", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="pk_…"), "Falta STRIPE_PUBLISHABLE_KEY"),
    ("la llave secreta de Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="sk_live_123"), "es una llave secreta"),
    ("algo que no es de Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="123"), "no es una llave publicable"),
    ("la API sin https", "Amistad", with_env(AMISTAD_API_URL="http://localhost:4000/graphql"), "AMISTAD_API_URL = http://localhost"),
    ("la API cortada por un comentario del xcconfig", "Amistad", with_env(AMISTAD_API_URL="https:"), "AMISTAD_API_URL = https: tiene"),
    ("el sitio cortado", "Amistad", with_env(AMISTAD_SITE_URL="https:"), "AMISTAD_SITE_URL = https:"),
    ("el aviso de privacidad cortado", "Servidores", with_env(AMISTAD_PRIVACY_URL="https:"), "AMISTAD_PRIVACY_URL = https:"),
    ("sin aviso de privacidad", "Amistad", with_env(AMISTAD_PRIVACY_URL=""), "AMISTAD_PRIVACY_URL = vacía"),
    ("los términos cortados", "Amistad", with_env(AMISTAD_TERMS_URL="https:"), "AMISTAD_TERMS_URL = https:"),
    ("la tienda cortada", "Amistad", with_env(AMISTAD_STORE_URL="https:"), "AMISTAD_STORE_URL = https:"),
    ("sin GoogleService-Info.plist", "Amistad", lambda env, files: files.clear(), f"Falta {AMISTAD_FIREBASE}"),
    ("un GoogleService-Info.plist roto", "Amistad", lambda env, files: files.update({AMISTAD_FIREBASE: b"<plist><dict"}), "no es un plist"),
    ("el GoogleService-Info.plist de la otra app", "Amistad", lambda env, files: files.update(
        {AMISTAD_FIREBASE: plistlib.dumps({"BUNDLE_ID": "org.somosamistad.servidores"})}), "es de otra app"),
    ("una app que no existe", "Otra", lambda env, files: None, "no es una de las apps"),
]


def run(args: list[str], env: dict[str, str]) -> tuple[int, str]:
    """El script como lo corre Xcode: un proceso aparte, con las llaves en el entorno."""
    full = {key: item for key, item in os.environ.items() if key in ("PATH", "HOME", "LANG", "SYSTEMROOT")}
    full.update(env)
    result = subprocess.run([sys.executable, str(pathlib.Path(__file__).resolve()), *args],
                            env=full, capture_output=True, text=True)
    return result.returncode, result.stdout + result.stderr


def process_cases(folder: pathlib.Path) -> list[str]:
    """El script como proceso: el código de salida, `error:` para Xcode, `SRCROOT` y `--bundle`."""
    failures: list[str] = []
    root = folder / "proceso"
    (root / "Apps/Amistad/Resources").mkdir(parents=True)
    (root / AMISTAD_FIREBASE).write_bytes(FIREBASE)
    app = folder / "Amistad.app"
    app.mkdir()

    def expect(title: str, args: list[str], env: dict[str, str], code: int, text: str) -> None:
        got, output = run(args, env)
        if got != code or text not in output:
            failures.append(f"«{title}»: se esperaba salir con {code} y «{text}»; salió con {got}:\n    {output.strip() or '(nada)'}")

    good = {**GOOD, "SRCROOT": str(root)}
    expect("en orden sale con 0", ["--app", "Amistad"], good, 0, "llaves, direcciones y Firebase en orden")
    expect("un problema sale con 1 y error: para Xcode", ["--app", "Amistad"], {**good, "SUPABASE_URL": ""}, 1,
           "error: Amistad en Release: Falta SUPABASE_URL")
    expect("lee el GoogleService-Info.plist de SRCROOT", ["--app", "Amistad"], {**good, "SRCROOT": str(folder / "otra")}, 1,
           f"error: Amistad en Release: Falta {AMISTAD_FIREBASE}")
    expect("en Debug sale con 0 sin decir nada", ["--app", "Amistad"], {"CONFIGURATION": "Debug"}, 0, "")
    # Con `--bundle` en Debug tampoco revisa nada (la app de Debug no lleva el plist de Firebase): sale con 0 y callado.
    got, output = run(["--app", "Amistad", "--bundle", str(app)], {"CONFIGURATION": "Debug"})
    if got != 0 or output.strip():
        failures.append(f"«--bundle en Debug no revisa nada»: se esperaba salir con 0 y sin decir nada; salió con {got}:\n    {output.strip()}")
    expect("sin el plist dentro de la app", ["--app", "Amistad", "--bundle", str(app)], good, 1,
           f"error: Amistad en Release: {FIREBASE_FILE} no quedó dentro de Amistad.app")
    (app / FIREBASE_FILE).write_bytes(plistlib.dumps({"BUNDLE_ID": "org.somosamistad.servidores"}))
    expect("el plist de la otra app dentro de la app", ["--app", "Amistad", "--bundle", str(app)], good, 1, "es de otra app")
    (app / FIREBASE_FILE).write_bytes(FIREBASE)
    expect("con el plist dentro de la app", ["--app", "Amistad", "--bundle", str(app)], good, 0, "va dentro de la app")
    expect("sin argumentos", [], good, 1, "uso:")
    return failures


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        for index, (title, app, change, expected) in enumerate(CASES):
            root = pathlib.Path(folder) / str(index)
            env = dict(GOOD)
            files = {AMISTAD_FIREBASE: FIREBASE}
            change(env, files)
            for relative, content in files.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(content)
            problems = check(root, app, env)
            if expected is None and problems:
                failures.append(f"«{title}»: no debía haber problemas y hubo:\n    " + "\n    ".join(problems))
            elif expected is not None and not any(expected in problem for problem in problems):
                found = "\n    ".join(problems) or "(ninguno)"
                failures.append(f"«{title}»: se esperaba «{expected}» y hubo:\n    {found}")
        failures += process_cases(pathlib.Path(folder))
    total = len(CASES) + 8
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(f"autoprueba: {len(failures)} de {total} casos fallaron")
    print(f"autoprueba en orden: {total} casos")


if __name__ == "__main__":
    main()
