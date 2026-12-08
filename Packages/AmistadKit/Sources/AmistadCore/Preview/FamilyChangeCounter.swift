import Foundation

/// Cuenta los cambios a mi familia, sin avisar a ninguna vista. Para vistas previas y pruebas; la app usa uno
/// `@Observable`.
@MainActor
public final class FamilyChangeCounter: FamilyChanges {
    public private(set) var version = 0

    public init() {}

    public func record() {
        version += 1
    }
}
