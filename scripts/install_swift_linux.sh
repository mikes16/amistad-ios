#!/usr/bin/env bash
# Instala el compilador de Swift en Linux (Ubuntu 24.04, x86_64).
#
# Sirve para compilar y probar en Linux todo lo de AmistadKit que no es SwiftUI (dominio, datos y
# view models), sin una Mac. Las pantallas y las dos apps solo compilan en macOS.
#
#     sudo bash scripts/install_swift_linux.sh
#     swift test --package-path Packages/AmistadKit
#
# Baja la capa del compilador de la imagen oficial `swift:6.4.3-noble` de Docker Hub, a través del
# espejo de Google (mirror.gcr.io), porque download.swift.org no siempre está permitido en la red de
# una sesión en la nube. La huella de la capa está fija: si el archivo no coincide, no se instala.
set -euo pipefail

VERSION=6.4.3
LAYER=sha256:18fb6a7984c9022af3dd778424c7afb2eba7c74b0f64d40652d8fb8fb5afb28a
DEST=/opt/swift-$VERSION

if [ "$(uname -s)" != "Linux" ] || [ "$(uname -m)" != "x86_64" ]; then
    echo "Este script es para Linux x86_64." >&2
    exit 1
fi

if [ ! -x "$DEST/usr/bin/swift" ]; then
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --retry 4 --retry-delay 5 -o "$tmp/toolchain.tar.gz" \
        "https://mirror.gcr.io/v2/library/swift/blobs/$LAYER"
    echo "${LAYER#sha256:}  $tmp/toolchain.tar.gz" | sha256sum -c -
    mkdir -p "$DEST"
    tar -xzf "$tmp/toolchain.tar.gz" -C "$DEST"
fi

# Las librerías del sistema que instala la imagen oficial antes del compilador.
export DEBIAN_FRONTEND=noninteractive
apt-get -q update
apt-get -q install -y binutils git unzip libc6-dev libcurl4-openssl-dev libedit2 libgcc-13-dev \
    libpython3-dev libsqlite3-0 libstdc++-13-dev libxml2-dev libncurses-dev libz3-dev pkg-config \
    tzdata zlib1g-dev

ln -sf "$DEST/usr/bin/swift" /usr/local/bin/swift
ln -sf "$DEST/usr/bin/swiftc" /usr/local/bin/swiftc
swift --version
