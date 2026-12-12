import Foundation
import Testing
@testable import AmistadCore

/// La tabla de los iconos (`AmistadIcon`, generada por scripts/generate_icons.py) contra sus archivos: cada caso con su
/// SVG en `Design/Icons/` y su conjunto en el catálogo de `AmistadDesign`, los rellenos que dice tener y ninguno más.
@Suite("Iconos: la tabla y sus archivos")
struct IconTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let design = repository.appendingPathComponent("Design/Icons")
    private static let catalog = repository.appendingPathComponent(
        "Packages/AmistadKit/Sources/AmistadDesign/Resources/Icons.xcassets"
    )

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func svg(_ name: String) -> URL {
        design.appendingPathComponent(name + ".svg")
    }

    private static func imageset(_ name: String) -> URL {
        catalog.appendingPathComponent("\(name).imageset/\(name).svg")
    }

    @Test func everyIconHasItsSVGAndItsImageSet() {
        for icon in AmistadIcon.allCases {
            #expect(Self.exists(Self.svg(icon.assetName)), "Falta Design/Icons/\(icon.assetName).svg")
            #expect(Self.exists(Self.imageset(icon.assetName)), "Falta el conjunto \(icon.assetName) en el catálogo")
        }
    }

    @Test func theFillsItDeclaresExistAndNoOthers() {
        for icon in AmistadIcon.allCases {
            let fill = icon.assetName + "-relleno"
            #expect(Self.exists(Self.svg(fill)) == icon.hasFill, "\(icon): hasFill = \(icon.hasFill)")
            #expect(Self.exists(Self.imageset(fill)) == icon.hasFill, "\(icon): el conjunto \(fill)")
            #expect(icon.filledAssetName == (icon.hasFill ? fill : nil))
        }
    }

    @Test func everySVGBelongsToAnIcon() throws {
        let names = Set(AmistadIcon.allCases.map(\.assetName) + AmistadIcon.allCases.compactMap(\.filledAssetName))
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.design.path).filter { $0.hasSuffix(".svg") }
        #expect(!files.isEmpty)
        for file in files {
            #expect(names.contains(String(file.dropLast(".svg".count))), "Design/Icons/\(file) no es de ningún caso")
        }
        let sets = try FileManager.default.contentsOfDirectory(atPath: Self.catalog.path).filter { $0.hasSuffix(".imageset") }
        #expect(Set(sets.map { String($0.dropLast(".imageset".count)) }) == names)
    }

    @Test func theSetHasNinetyOneIconsAndThirtyFills() {
        #expect(AmistadIcon.allCases.count == 91)
        #expect(AmistadIcon.allCases.filter(\.hasFill).count == 30)
        #expect(AmistadIcon.allCases.count + AmistadIcon.allCases.filter(\.hasFill).count == 121)
        #expect(Set(AmistadIcon.allCases.map(\.assetName)).count == AmistadIcon.allCases.count)
    }

    /// La tabla del juego (`Design/Icons/icons.json`, la misma que lee el programa que dibuja los SVG) nombra los mismos
    /// iconos que el tipo, con el mismo caso y el mismo relleno.
    @Test func theTableOfTheSetListsTheSameIcons() throws {
        let data = try Data(contentsOf: Self.design.appendingPathComponent("icons.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(json["icons"] as? [[String: Any]])
        var table: [String: (code: String, fill: Bool)] = [:]
        for row in rows {
            let name = try #require(row["name"] as? String)
            let code = try #require(row["code"] as? String)
            let fill = try #require(row["fill"] as? Bool)
            table[name] = (code: code, fill: fill)
        }
        #expect(table.count == AmistadIcon.allCases.count)
        for icon in AmistadIcon.allCases {
            let row = try #require(table[icon.assetName], "icons.json no tiene \(icon.assetName)")
            #expect(row.code == "\(icon)", "\(icon.assetName): el caso en icons.json es \(row.code)")
            #expect(row.fill == icon.hasFill, "\(icon.assetName): fill")
        }
    }

    /// La pestaña elegida va en relleno: las de las dos apps lo tienen, menos «Más» (`menu`), que no lo tiene a propósito.
    @Test func theTabsHaveTheirFill() {
        for icon: AmistadIcon in [.home, .events, .messages, .groups, .sun, .person] {
            #expect(icon.hasFill, "\(icon)")
        }
        #expect(!AmistadIcon.menu.hasFill)
    }

    @Test func theErrorIconsAreTheOnesOfTheSet() {
        #expect(AppError(.offline).icon == .offline)
        #expect(AppError(.unauthenticated).icon == .signOut)
        #expect(AppError(.sessionUnverified).icon == .signOut)
        #expect(AppError(.maintenance).icon == .maintenance)
        #expect(AppError(.updateRequired).icon == .download)
        #expect(AppError(.failed, code: "rate_limited").icon == .hourglass)
        #expect(AppError(.failed, code: "feature_disabled").icon == .unavailable)
        #expect(AppError(.failed, code: "not_configured").icon == .unavailable)
        #expect(AppError(.failed).icon == .warning)
    }
}
