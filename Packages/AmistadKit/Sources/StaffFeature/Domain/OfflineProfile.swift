import AmistadCore
import Foundation

/// Mis permisos de Servidores como los contestó el servidor la última vez, guardados en el teléfono para entrar sin
/// red: la persona, los eventos con sus permisos y vencimientos, y las llaves de los boletos (el escáner del 7b las
/// necesita sin red).
public struct StoredStaffProfile: Hashable, Sendable {
    /// La llave de la cuenta (`SessionAccount.accountKey`): solo se entrega a esa cuenta.
    public let owner: String
    /// Tal como lo contestó el servidor, con sus vencimientos.
    public let profile: StaffProfile
    /// Cuándo contestó (la hora del teléfono): «permisos de hace 3 h».
    public let savedAt: Date
    /// La hora más tarde del teléfono que ya se vio usando estos permisos (al menos `savedAt`). Lo guardado se compara
    /// contra `max(ahora, seenAt)`: un reloj movido hacia atrás no revive un permiso vencido ni rejuvenece el perfil.
    public let seenAt: Date

    public init(owner: String, profile: StaffProfile, savedAt: Date, seenAt: Date? = nil) {
        self.owner = owner
        self.profile = profile
        self.savedAt = savedAt.wholeMilliseconds
        self.seenAt = max(seenAt ?? savedAt, savedAt).wholeMilliseconds
    }
}

/// Donde se guarda mi perfil. Como `RosterStore`: solo guarda, lee y borra.
public protocol StaffProfileStore: Sendable {
    /// `nil` si no hay, no se entiende (y entonces lo quita) o está marcado para borrar.
    func load() async -> StoredStaffProfile?
    /// De una vez (escritura atómica). `false` si no se pudo. Guardarlo quita la marca de borrar.
    func save(_ profile: StoredStaffProfile) async -> Bool
    /// `true` si ya no queda nada que leer. Si no se pudo, queda marcado para borrar: no se vuelve a entregar.
    func remove() async -> Bool
}

/// Las reglas de mi perfil guardado, las mismas que las de la lista (`OfflineRosters`): lleva dueño, solo se entrega
/// a esa cuenta (el de otra se borra sin mostrarse), y se borra al terminar la sesión y al arrancar sin sesión (salvo
/// antes del primer desbloqueo). Un borrado que falla se vuelve a intentar en la siguiente operación.
@MainActor
public final class OfflineProfile {
    private let store: any StaffProfileStore
    private let session: any SessionAccount
    private let queue = InOrder()
    /// La última sesión que se vio.
    private var seen: (generation: Int, isSignedIn: Bool)
    private var needsClear = false

    public init(store: any StaffProfileStore, session: any SessionAccount) {
        self.store = store
        self.session = session
        seen = (session.generation, session.isSignedIn)
    }

    /// Al arrancar. Sin sesión, lo guardado era de una sesión que ya terminó. Antes del primer desbloqueo no se toca.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard !session.isSignedIn, protectedDataAvailable else { return }
        await clear()
    }

    /// La sesión cambió. Si había sesión, terminó: lo guardado era suyo y se borra.
    public func sessionChanged() async {
        await checkSession()
    }

    /// Guarda lo que acaba de contestar el servidor, para la cuenta con sesión.
    public func save(_ profile: StaffProfile, at date: Date) async {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return }
        let stored = StoredStaffProfile(owner: owner, profile: profile, savedAt: date)
        // Uno nuevo reemplaza al que no se pudo borrar: lo de antes ya no está.
        if await queue.value({ [store] in await store.save(stored) }) { needsClear = false }
    }

    /// Anota que a esa hora se vieron estos permisos (si es más tarde que lo anotado).
    public func seen(at date: Date) async {
        guard let stored = await saved(), date > stored.seenAt else { return }
        let updated = StoredStaffProfile(owner: stored.owner, profile: stored.profile, savedAt: stored.savedAt, seenAt: date)
        await queue.run { [store] in _ = await store.save(updated) }
    }

    /// Ya no sirve (pasó demasiado tiempo sin respuesta del servidor): se borra.
    public func remove() async {
        await clear()
    }

    /// Lo guardado de la cuenta con sesión. El de otra cuenta no se entrega y se borra.
    public func saved() async -> StoredStaffProfile? {
        // Uno cuyo borrado falló no se entrega: el almacén lo deja marcado (`StaffProfileStore.remove`).
        await checkSession()
        let generation = session.generation
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        let stored = await queue.value { [store] in await store.load() }
        guard session.isSignedIn, session.generation == generation, let stored else { return nil }
        guard stored.owner == owner else {
            await queue.run { [store] in _ = await store.remove() }
            return nil
        }
        return stored
    }

    private func checkSession() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        if current.generation != seen.generation {
            let ended = seen.isSignedIn
            seen = current
            if ended {
                await clear()
                return
            }
        }
        if needsClear {
            await clear()
        }
    }

    private func clear() async {
        let cleared = await queue.value { [store] in await store.remove() }
        needsClear = !cleared
    }
}
