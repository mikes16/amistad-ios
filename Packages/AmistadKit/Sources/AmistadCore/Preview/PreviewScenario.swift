import Foundation

/// Qué muestra una vista previa: los ejemplos, una lista vacía o el error sin conexión.
///
/// Las fábricas `.preview` de los view models lo reciben; así los `#Preview` de las vistas no nombran
/// repositorios y la vista solo habla con su view model.
public enum PreviewScenario: Sendable {
    case samples
    case empty
    case offline
}
