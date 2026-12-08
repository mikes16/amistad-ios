import AudioToolbox

/// El sonido de la puerta, distinto para «pasa» y «no pasa». Es el único archivo que importa AudioToolbox
/// (`check_architecture.py` lo revisa). Son sonidos del sistema: respetan el interruptor de silencio del teléfono.
/// Que se oigan bien en una puerta con ruido solo se comprueba en un teléfono.
enum DoorSound {
    /// Los sonidos de confirmación y de rechazo del sistema.
    private static let passes: SystemSoundID = 1054
    private static let stops: SystemSoundID = 1053

    static func play(passes: Bool) {
        AudioServicesPlaySystemSound(passes ? Self.passes : Self.stops)
    }
}
