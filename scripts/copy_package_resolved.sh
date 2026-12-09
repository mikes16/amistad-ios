#!/bin/sh
# Lo llama XcodeGen al terminar (`postGenCommand` en project.yml): copia las versiones fijas de los paquetes
# (Apps/Package.resolved, commiteado) al proyecto recién generado. Así Xcode y el CI usan exactamente esas versiones,
# también las transitivas, y un cambio de versión es siempre un commit de ese archivo.
set -e
if [ -f Apps/Package.resolved ]; then
    mkdir -p Amistad.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
    cp Apps/Package.resolved Amistad.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
    echo "Versiones de los paquetes: Apps/Package.resolved"
else
    echo "warning: falta Apps/Package.resolved; Xcode resolverá las versiones (las exactas de project.yml y lo que pidan)"
fi
