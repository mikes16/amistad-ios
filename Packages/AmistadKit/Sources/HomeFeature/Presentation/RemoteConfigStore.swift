import AmistadCore
import Foundation
import Observation

/// La configuración remota de la app: la trae Inicio (`received(_:)`) y la leen las demás pantallas (funciones
/// encendidas, textos legales).
///
/// Las funciones encendidas se recuerdan entre arranques (`FeaturesMemory`): mientras no llega la configuración de
/// esta corrida, valen las de la última que llegó. Sin nada recordado, como antes: el registro y los grupos se ven y
/// la billetera no, hasta que llegue la configuración.
@MainActor
@Observable
public final class RemoteConfigStore {
    /// La configuración que llegó en esta corrida.
    public private(set) var value: RemoteConfig?

    @ObservationIgnored private let memory: any FeaturesMemory
    /// Las funciones de la última configuración de una corrida anterior.
    @ObservationIgnored private let remembered: Features?

    public init(memory: any FeaturesMemory) {
        self.memory = memory
        remembered = memory.remembered()
    }

    /// Llegó la configuración: se usa y sus funciones se recuerdan para el siguiente arranque.
    public func received(_ config: RemoteConfig) {
        value = config
        memory.remember(config.features)
    }

    /// Las funciones encendidas de ahora o, mientras no llega la configuración, las recordadas.
    public var features: Features? { value?.features ?? remembered }

    /// El registro a eventos (`features.registration`).
    public var isRegistrationEnabled: Bool { features?.registration ?? true }

    /// Apple Wallet (`features.wallet`).
    public var isWalletEnabled: Bool { features?.wallet ?? false }

    /// El directorio de grupos (`features.groups`).
    public var isGroupsEnabled: Bool { features?.groups ?? true }

    /// Familia compartida: invitar a otro adulto y aceptar una invitación (`features.familySharing`). Sin
    /// configuración ni recuerdo, apagada: como Apple Wallet, se ofrece solo cuando la API dice que está encendida
    /// (si no, crear la invitación fallaría con `feature_disabled`).
    public var isFamilySharingEnabled: Bool { features?.familySharing ?? false }
}
