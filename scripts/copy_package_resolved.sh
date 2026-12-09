#!/bin/sh
# Lo llama XcodeGen al terminar (`postGenCommand` en project.yml). Xcode 27 lee y escribe la resolución de los
# paquetes de las apps en el Package.resolved del paquete local (Packages/AmistadKit/Package.resolved), no en el
# proyecto generado ni en DerivedData. En el CI (GITHUB_ACTIONS=true) se copia ahí Apps/Package.resolved (todas las
# versiones, también las transitivas) y se compila con -disableAutomaticPackageResolution; después
# scripts/package_versions.py compara lo que se resolvió con lo commiteado. Fuera del CI no se toca nada: el archivo
# commiteado del paquete es el de Linux (swift-crypto y swift-asn1) y ese cambio no se commitea.
set -e
if [ ! -f Apps/Package.resolved ]; then
    echo "warning: falta Apps/Package.resolved; Xcode resolverá las versiones (las exactas de project.yml y lo que pidan)"
    exit 0
fi
if [ "$GITHUB_ACTIONS" = "true" ]; then
    cp Apps/Package.resolved Packages/AmistadKit/Package.resolved
    echo "Versiones de los paquetes: Apps/Package.resolved, copiado a Packages/AmistadKit/Package.resolved"
else
    echo "Versiones de los paquetes: en esta Mac las resuelve Xcode; el CI compila con Apps/Package.resolved y falla si difieren"
fi
