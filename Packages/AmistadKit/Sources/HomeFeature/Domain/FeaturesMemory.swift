import AmistadCore
import Foundation

/// Las funciones encendidas (`Features`) de la última configuración que llegó, guardadas en el teléfono: la app
/// las usa al arrancar mientras llega la nueva. Así una función apagada no aparece un momento en cada arranque, ni
/// se queda a la vista si Inicio no carga.
public protocol FeaturesMemory: Sendable {
    /// Las de la última configuración que llegó (de esta corrida o de una anterior); `nil` si nunca llegó una.
    func remembered() -> Features?
    func remember(_ features: Features)
}
