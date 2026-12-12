// swift-tools-version: 5.9
import PackageDescription

// En Linux no existe SwiftUI. Ahí se compila y se prueba todo menos `AmistadDesign` y la carpeta
// `Presentation/Views` de cada funcionalidad: dominio, datos y view models no importan SwiftUI.
// Ver docs/ARQUITECTURA.md, «Compilar y probar sin Mac».
#if os(Linux)
let withUI = false
#else
let withUI = true
#endif

/// Una funcionalidad por módulo. Ninguna importa a otra; la app las une.
let features = [
    "HomeFeature",
    "AnnouncementsFeature",
    "EventsFeature",
    "RegistrationFeature",
    "MessagesFeature",
    "GroupsFeature",
    "FamilyFeature",
    "AccountFeature",
    "StaffFeature",
]

// Modo de lenguaje 5 con las advertencias de concurrencia encendidas (docs/ARQUITECTURA.md,
// «Herramientas y versiones»). Cada módulo pasa a modo 6 cuando compile limpio.
let swiftSettings: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

var dependencies: [Package.Dependency] = []
var apiDependencies: [Target.Dependency] = ["AmistadCore"]
if !withUI {
    // CryptoKit es de Apple; en Linux su equivalente es swift-crypto. Solo lo usa `AmistadAPI/Cryptography.swift`:
    // las huellas (operaciones registradas, llave de la cuenta, códigos de boleto) y las firmas de los boletos.
    dependencies.append(.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"))
    apiDependencies.append(.product(name: "Crypto", package: "swift-crypto"))
}

var products: [Product] = [
    .library(name: "AmistadCore", targets: ["AmistadCore"]),
    .library(name: "AmistadAPI", targets: ["AmistadAPI"]),
]

var targets: [Target] = [
    .target(name: "AmistadCore", swiftSettings: swiftSettings),
    .target(name: "AmistadAPI", dependencies: apiDependencies, swiftSettings: swiftSettings),
    .testTarget(name: "AmistadCoreTests", dependencies: ["AmistadCore"], swiftSettings: swiftSettings),
    .testTarget(
        name: "AmistadAPITests",
        dependencies: ["AmistadAPI", "AmistadCore", "AmistadTestSupport"],
        // Una operación de prueba para el cliente; las de la app viven en cada funcionalidad.
        resources: [.process("Operations")],
        swiftSettings: swiftSettings
    ),
    // Un cliente de la API sin red, para probar los repositorios reales. Solo lo usan las pruebas: no es
    // un producto y vive junto a ellas.
    .target(
        name: "AmistadTestSupport",
        dependencies: ["AmistadAPI", "AmistadCore"],
        path: "Tests/AmistadTestSupport",
        swiftSettings: swiftSettings
    ),
]

if withUI {
    products.append(.library(name: "AmistadDesign", targets: ["AmistadDesign"]))
    // Depende de AmistadCore por el tipo de los iconos (`AmistadIcon`, que guardan también los view models); el
    // catálogo de los iconos (`Resources/Icons.xcassets`) lo genera scripts/generate_icons.py.
    targets.append(.target(
        name: "AmistadDesign",
        dependencies: ["AmistadCore"],
        resources: [.process("Resources")],
        swiftSettings: swiftSettings
    ))
}

for feature in features {
    products.append(.library(name: feature, targets: [feature]))
    targets.append(.target(
        name: feature,
        dependencies: ["AmistadCore", "AmistadAPI"] + (withUI ? ["AmistadDesign"] : []),
        exclude: withUI ? [] : ["Presentation/Views"],
        resources: [.process("Data/Operations")],
        swiftSettings: swiftSettings
    ))
    targets.append(.testTarget(
        name: "\(feature)Tests",
        dependencies: [.target(name: feature), "AmistadCore", "AmistadAPI", "AmistadTestSupport"],
        // Respuestas de ejemplo de cada operación, generadas del schema de la API con
        // scripts/operations/check_operations.mjs.
        resources: [.copy("Responses")],
        swiftSettings: swiftSettings
    ))
}

let package = Package(
    name: "AmistadKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
