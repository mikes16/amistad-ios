import AmistadCore
import Foundation
import Testing
@testable import HomeFeature

private func features(registration: Bool = true, wallet: Bool = true, groups: Bool = true, familySharing: Bool = false) -> Features {
    Features(familySharing: familySharing, giving: false, groups: groups, guestRegistration: false, registration: registration, wallet: wallet)
}

private func config(_ features: Features) -> RemoteConfig {
    let sample = RemoteConfig.sample
    return RemoteConfig(version: 2, maintenance: sample.maintenance, update: sample.update, features: features, home: sample.home, texts: sample.texts)
}

@MainActor
@Suite("La configuración remota y sus funciones recordadas")
struct RemoteConfigStoreTests {
    @Test func withNothingRememberedItIsAsBefore() {
        let store = RemoteConfigStore(memory: MemoryFeaturesMemory())
        #expect(store.features == nil)
        #expect(store.isRegistrationEnabled)
        #expect(store.isGroupsEnabled)
        #expect(!store.isWalletEnabled)
        #expect(!store.isFamilySharingEnabled, "Invitar a la familia solo cuando la API dice que está encendido")
    }

    @Test func familySharingFollowsWhatArrivesAndWhatWasRemembered() {
        let memory = MemoryFeaturesMemory(features(familySharing: true))
        let store = RemoteConfigStore(memory: memory)
        #expect(store.isFamilySharingEnabled, "Lo recordado cuenta desde el arranque")

        store.received(config(features(familySharing: false)))
        #expect(!store.isFamilySharingEnabled)
        #expect(!RemoteConfigStore(memory: memory).isFamilySharingEnabled, "Y se recuerda apagado")

        store.received(config(features(familySharing: true)))
        #expect(store.isFamilySharingEnabled)
    }

    @Test func whatWasRememberedCountsUntilTheNewOneArrives() {
        let memory = MemoryFeaturesMemory(features(registration: false, wallet: true, groups: false))
        let store = RemoteConfigStore(memory: memory)
        #expect(!store.isGroupsEnabled, "Grupos apagados desde el arranque, sin esperar a Inicio")
        #expect(!store.isRegistrationEnabled)
        #expect(store.isWalletEnabled)

        store.received(config(features(registration: true, wallet: false, groups: true)))
        #expect(store.isGroupsEnabled)
        #expect(store.isRegistrationEnabled)
        #expect(!store.isWalletEnabled)
        #expect(store.value?.version == 2)
    }

    @Test func whatArrivesIsRememberedForTheNextLaunch() {
        let memory = MemoryFeaturesMemory()
        let store = RemoteConfigStore(memory: memory)
        store.received(config(features(groups: false)))
        #expect(memory.remembered() == features(groups: false))

        let nextLaunch = RemoteConfigStore(memory: memory)
        #expect(!nextLaunch.isGroupsEnabled)
    }

    @Test func theDefaultsMemoryKeepsWhatItRemembers() throws {
        let suite = "features-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = HomeFeature.featuresMemory(defaults: defaults)
        #expect(memory.remembered() == nil)

        let saved = Features(familySharing: true, giving: false, groups: false, guestRegistration: true, registration: false, wallet: true)
        memory.remember(saved)
        #expect(HomeFeature.featuresMemory(defaults: defaults).remembered() == saved, "Otra corrida lee lo mismo")

        // Otro formato (otra versión, o algo roto) no se lee.
        let otherVersion = #"{"version":2,"familySharing":true,"giving":false,"groups":false,"guestRegistration":true,"registration":false,"wallet":true}"#
        defaults.set(Data(otherVersion.utf8), forKey: DefaultsFeaturesMemory.key)
        #expect(memory.remembered() == nil)
        defaults.set(Data("no".utf8), forKey: DefaultsFeaturesMemory.key)
        #expect(memory.remembered() == nil)
    }
}
