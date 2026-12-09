#!/bin/sh
# Lo llama XcodeGen al terminar (`postGenCommand` en project.yml), cada vez que se genera el proyecto: en la Mac y en
# el CI (XcodeGen solo corre en macOS: Linux nunca lo ve). Xcode 27 lee y escribe la resolución de los paquetes de las
# apps en el Package.resolved del paquete local (Packages/AmistadKit/Package.resolved), no en el proyecto generado ni
# en DerivedData: aquí se copia Apps/Package.resolved (todas las versiones, también las transitivas), así lo que se
# compila y se archiva lleva esas versiones. Después de generar, git muestra ese archivo modificado: ese cambio no se
# commitea (el commiteado es el de Linux, swift-crypto y swift-asn1). scripts/package_versions.py comprueba con qué
# versiones se compiló.
set -e
if [ ! -f Apps/Package.resolved ]; then
    echo "warning: falta Apps/Package.resolved; Xcode resolverá las versiones (las exactas de project.yml y lo que pidan)"
    exit 0
fi
cp Apps/Package.resolved Packages/AmistadKit/Package.resolved
echo "Versiones de los paquetes: Apps/Package.resolved, copiado a Packages/AmistadKit/Package.resolved (no commitees ese cambio)"
