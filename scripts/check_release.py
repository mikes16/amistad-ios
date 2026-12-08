#!/usr/bin/env python3
"""Revisa, antes de compilar una app en Release, que tenga lo que necesita para publicarse. La llama la fase
«Revisar lo de la tienda» de cada app (`project.yml`), con las llaves de compilación en el entorno.

En Debug no revisa nada: se entra con tokens de desarrollo y sin cobro con tarjeta. En Release falla si:

- falta `SUPABASE_URL` (o no es `https`) o `SUPABASE_ANON_KEY` (las dos apps: sin ellas nadie puede entrar);
- falta `STRIPE_PUBLISHABLE_KEY` en Amistad, o no es una llave publicable (`pk_…`; nunca la secreta);
- la dirección de la API (`AMISTAD_API_URL`) no es `https`;
- falta `Apps/<App>/Resources/GoogleService-Info.plist`, no es un plist o es de otra app (sin él no hay
  notificaciones).

Cada falla dice qué falta y dónde se pone.

    python3 scripts/check_release.py --app Amistad   # con CONFIGURATION, SUPABASE_URL… en el entorno
    python3 scripts/check_release.py --self-test     # prueba el propio script con casos armados
"""
import os
import pathlib
import plistlib
import re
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
PLACEHOLDER = re.compile(r"^<.*>$")


def is_https(value: str) -> bool:
    url = urlparse(value)
    return url.scheme == "https" and bool(url.netloc)


def value(env: dict[str, str], key: str) -> str:
    return env.get(key, "").strip()


def check(root: pathlib.Path, app: str, env: dict[str, str]) -> list[str]:
    """Lo que falta para publicar `app`, con dónde se pone. Vacío si nada (o si no es Release)."""
    if value(env, "CONFIGURATION") != "Release":
        return []
    if app not in APPS:
        return [f"{app} no es una de las apps ({', '.join(APPS)})"]
    problems: list[str] = []

    supabase = value(env, "SUPABASE_URL")
    if not supabase or PLACEHOLDER.match(supabase):
        problems.append(f"Falta SUPABASE_URL (el proyecto de Supabase Auth): ponlo en {LOCAL}.")
    elif not is_https(supabase):
        problems.append(f"SUPABASE_URL tiene que ser https (en {LOCAL}, escrito https:/$()/…).")
    anon = value(env, "SUPABASE_ANON_KEY")
    if not anon or PLACEHOLDER.match(anon):
        problems.append(f"Falta SUPABASE_ANON_KEY (la llave pública `anon` de Supabase): ponla en {LOCAL}.")

    if "STRIPE_PUBLISHABLE_KEY" in APPS[app]:
        stripe = value(env, "STRIPE_PUBLISHABLE_KEY")
        if not stripe or PLACEHOLDER.match(stripe):
            problems.append(f"Falta STRIPE_PUBLISHABLE_KEY (la llave publicable de Stripe, pk_…): ponla en {LOCAL}.")
        elif stripe.startswith(("sk_", "rk_")):
            problems.append(f"STRIPE_PUBLISHABLE_KEY es una llave secreta: nunca va en la app. Usa la publicable (pk_…) en {LOCAL}.")
        elif not stripe.startswith("pk_"):
            problems.append(f"STRIPE_PUBLISHABLE_KEY no es una llave publicable de Stripe (pk_…): revísala en {LOCAL}.")

    api = value(env, "AMISTAD_API_URL")
    if not is_https(api):
        problems.append(f"La dirección de la API (AMISTAD_API_URL = {api or 'vacía'}) tiene que ser https: revísala en {LOCAL} o en Config/Shared.xcconfig.")

    firebase = root / "Apps" / app / "Resources" / "GoogleService-Info.plist"
    where = f"Apps/{app}/Resources/GoogleService-Info.plist"
    if not firebase.is_file():
        problems.append(f"Falta {where}: bájalo de la consola de Firebase (la app de iOS de {app}) y ponlo ahí. No se commitea.")
    else:
        try:
            plist = plistlib.loads(firebase.read_bytes())
        except Exception:
            plist = None
        if not isinstance(plist, dict):
            problems.append(f"{where} no es un plist: vuelve a bajarlo de la consola de Firebase.")
        else:
            bundle = value(env, "PRODUCT_BUNDLE_IDENTIFIER")
            if bundle and plist.get("BUNDLE_ID") and plist.get("BUNDLE_ID") != bundle:
                problems.append(f"{where} es de otra app ({plist.get('BUNDLE_ID')}, y esta es {bundle}): baja el de {app}.")
    return problems


def main() -> None:
    args = sys.argv[1:]
    if args == ["--self-test"]:
        self_test()
        return
    if len(args) != 2 or args[0] != "--app":
        sys.exit("uso: python3 scripts/check_release.py --app <Amistad|Servidores> | --self-test")
    app = args[1]
    root = pathlib.Path(os.environ.get("SRCROOT") or ROOT)
    problems = check(root, app, dict(os.environ))
    if problems:
        # Con `error:` Xcode lo muestra como error de la compilación.
        for problem in problems:
            print(f"error: {app} en Release: {problem}")
        sys.exit(1)
    if value(dict(os.environ), "CONFIGURATION") == "Release":
        print(f"{app} en Release: llaves, API y Firebase en orden.")


# MARK: - Autoprueba

GOOD = {
    "CONFIGURATION": "Release",
    "SUPABASE_URL": "https://abc.supabase.co",
    "SUPABASE_ANON_KEY": "eyJ.prueba",
    "STRIPE_PUBLISHABLE_KEY": "pk_test_123",
    "AMISTAD_API_URL": "https://api.somosamistad.org/graphql",
    "PRODUCT_BUNDLE_IDENTIFIER": "org.somosamistad.amistad",
}
FIREBASE = plistlib.dumps({"BUNDLE_ID": "org.somosamistad.amistad", "GOOGLE_APP_ID": "1:2:ios:3"})


def with_env(**changes: str):
    return lambda env, files: env.update(changes)


CASES = [
    ("Amistad completa", "Amistad", lambda env, files: None, None),
    ("en Debug no se revisa nada", "Amistad", lambda env, files: (env.clear(), env.update({"CONFIGURATION": "Debug"}), files.clear()), None),
    ("Servidores no necesita Stripe", "Servidores", lambda env, files: (
        env.pop("STRIPE_PUBLISHABLE_KEY"), env.update({"PRODUCT_BUNDLE_IDENTIFIER": "org.somosamistad.servidores"}),
        files.update({"Apps/Servidores/Resources/GoogleService-Info.plist": plistlib.dumps({"BUNDLE_ID": "org.somosamistad.servidores"})})
    ), None),
    ("sin Supabase", "Servidores", with_env(SUPABASE_URL="", SUPABASE_ANON_KEY=""), "Falta SUPABASE_URL"),
    ("sin la llave de Supabase", "Amistad", with_env(SUPABASE_ANON_KEY="  "), "Falta SUPABASE_ANON_KEY"),
    ("Supabase sin https", "Amistad", with_env(SUPABASE_URL="http://abc.supabase.co"), "SUPABASE_URL tiene que ser https"),
    ("lo del ejemplo sin llenar", "Amistad", with_env(SUPABASE_URL="<proyecto>", SUPABASE_ANON_KEY="<llave anon>"), "Falta SUPABASE_URL"),
    ("Amistad sin Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY=""), "Falta STRIPE_PUBLISHABLE_KEY"),
    ("la llave secreta de Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="sk_live_123"), "es una llave secreta"),
    ("algo que no es de Stripe", "Amistad", with_env(STRIPE_PUBLISHABLE_KEY="123"), "no es una llave publicable"),
    ("la API sin https", "Amistad", with_env(AMISTAD_API_URL="http://localhost:4000/graphql"), "tiene que ser https"),
    ("la API cortada por un comentario del xcconfig", "Amistad", with_env(AMISTAD_API_URL="https:"), "tiene que ser https"),
    ("sin GoogleService-Info.plist", "Amistad", lambda env, files: files.clear(), "Falta Apps/Amistad/Resources/GoogleService-Info.plist"),
    ("un GoogleService-Info.plist roto", "Amistad", lambda env, files: files.update(
        {"Apps/Amistad/Resources/GoogleService-Info.plist": b"<plist><dict"}), "no es un plist"),
    ("el GoogleService-Info.plist de la otra app", "Amistad", lambda env, files: files.update(
        {"Apps/Amistad/Resources/GoogleService-Info.plist": plistlib.dumps({"BUNDLE_ID": "org.somosamistad.servidores"})}),
     "es de otra app"),
    ("una app que no existe", "Otra", lambda env, files: None, "no es una de las apps"),
]


def self_test() -> None:
    failures = []
    with tempfile.TemporaryDirectory() as folder:
        for index, (title, app, change, expected) in enumerate(CASES):
            root = pathlib.Path(folder) / str(index)
            env = dict(GOOD)
            files = {"Apps/Amistad/Resources/GoogleService-Info.plist": FIREBASE}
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
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(f"autoprueba: {len(failures)} de {len(CASES)} casos fallaron")
    print(f"autoprueba en orden: {len(CASES)} casos")


if __name__ == "__main__":
    main()
