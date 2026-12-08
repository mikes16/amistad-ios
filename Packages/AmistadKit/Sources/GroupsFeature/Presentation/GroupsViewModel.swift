import AmistadCore
import Foundation
import Observation

/// El directorio de grupos: por tipo y por zona, la página que sigue al llegar al final y el detalle de cada uno.
///
/// Las cargas siguen las reglas de `PagedList`: cuenta como hecha solo la que llegó; una cancelada (la pestaña dejó
/// de verse, cambió el filtro) no es un error y se pide al volver; al cambiar de filtro lo de antes deja de verse;
/// la página que sigue va atada a su lista y, si no llega, «No se pudo cargar más · Reintentar». Volver de un
/// grupo no recarga ni pierde el lugar: recargar es jalar para refrescar.
///
/// La API no da la lista de zonas: salen de los grupos que ya llegaron (`zones`), y crece mientras llegan más.
@MainActor
@Observable
public final class GroupsViewModel {
    /// Los filtros de ahora.
    public private(set) var filter = GroupFilter.all
    /// Las zonas que se han visto en los grupos que llegaron, en orden alfabético. Una zona se compara sin
    /// distinguir mayúsculas (como la API): se queda la primera forma en que llegó.
    public private(set) var zones: [String] = []

    private let repository: any GroupsRepository
    private var list = PagedList<GroupSummary>() {
        didSet { learnZones() }
    }

    public init(repository: any GroupsRepository) {
        self.repository = repository
    }

    public var state: ViewState<PagedItems<GroupSummary>> { list.state }

    /// La página que seguía no llegó: el final de la lista dice «No se pudo cargar más · Reintentar».
    public var loadMoreFailed: Bool { list.loadMoreFailed }

    /// Hay más grupos que pedir al llegar al final.
    public var hasMore: Bool { list.hasMore }

    /// Los grupos con sus textos listos.
    public var rows: [GroupRow] {
        (state.value?.items ?? []).map(GroupRow.init)
    }

    /// Los tipos que se pueden elegir, en su orden.
    public var types: [GroupType] { GroupType.shown }

    /// Lo que se dice si no hay grupos.
    public var emptyText: String {
        switch (filter.type, filter.zone) {
        case (nil, nil):
            return "Todavía no hay grupos"
        case (let type?, nil):
            return "No hay \(GroupText.plural(type)) por ahora"
        case (nil, let zone?):
            return "No hay grupos en la zona \(zone)"
        case (let type?, let zone?):
            return "No hay \(GroupText.plural(type)) en la zona \(zone)"
        }
    }

    /// Al aparecer. Si la lista ya llegó (con grupos o vacía), no se pide de nuevo: se queda donde iba. Si no ha
    /// llegado (la carga se canceló o falló), se pide, salvo que ya vaya una en camino.
    public func loadIfNeeded() async {
        guard list.needsLoad else { return }
        await load()
    }

    /// Pide la primera página y reemplaza lo que había (refrescar): lo que había se queda mientras llega.
    public func load() async {
        await reload(resetting: false)
    }

    /// Un tipo (`nil`: todos). Lo de antes deja de verse y se vuelve a pedir.
    public func select(type: GroupType?) async {
        guard type != filter.type else { return }
        filter.type = type
        await reload(resetting: true)
    }

    /// Una zona (`nil`: todas). Lo de antes deja de verse y se vuelve a pedir.
    public func select(zone: String?) async {
        guard zone != filter.zone else { return }
        filter.zone = zone
        await reload(resetting: true)
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía y lo dice; al volver a llegar al final (o con
    /// «Reintentar») lo intenta de nuevo.
    public func loadMore() async {
        guard let more = list.beginMore() else { return }
        let filter = filter
        let result = await Result { try await repository.groups(after: more.cursor, filter: filter) }
        list.endMore(more, with: result)
    }

    private func reload(resetting: Bool) async {
        var again = await fetch(resetting: resetting)
        // Llegó tarde y la más nueva se canceló: se pide de nuevo (ver `PagedList`).
        while again, !Task.isCancelled {
            again = await fetch(resetting: false)
        }
    }

    private func fetch(resetting: Bool) async -> Bool {
        let load = list.begin(resetting: resetting)
        let filter = filter
        let result = await Result { try await repository.groups(after: nil, filter: filter) }
        return list.end(load, with: result)
    }

    /// Junta las zonas de los grupos que llegaron.
    private func learnZones() {
        let seen = (state.value?.items ?? []).compactMap { $0.zone?.trimmingCharacters(in: .whitespacesAndNewlines) }
        var known = Set(zones.map { $0.lowercased() })
        var added = false
        for zone in seen where !zone.isEmpty && !known.contains(zone.lowercased()) {
            known.insert(zone.lowercased())
            zones.append(zone)
            added = true
        }
        if added {
            zones.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }
}

/// Un grupo en el directorio.
public struct GroupRow: Identifiable, Equatable, Sendable {
    public let group: GroupSummary
    public let name: String
    /// «Miércoles · 8:00 p.m. · Grupos pequeños».
    public let detail: String
    /// La zona, si tiene.
    public let zone: String?

    public var id: String { group.id }

    init(_ group: GroupSummary) {
        self.group = group
        name = group.name
        detail = ([GroupText.schedule(group)] + [group.type.title]).compactMap { $0 }.joined(separator: " · ")
        zone = group.zone.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Los textos de un grupo que comparten el directorio y el detalle.
enum GroupText {
    private static let weekdays = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]

    /// «Miércoles · 8:00 p.m.»: el día (ISO, 1 = lunes) y la hora, lo que haya. `nil` si no tiene ninguno.
    static func schedule(_ group: GroupSummary) -> String? {
        let day = group.weekday.flatMap { (1...7).contains($0) ? weekdays[$0 - 1] : nil }
        let parts = [day, Fmt.time(clock: group.time)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «grupos pequeños», «ministerios», «clases», «otros grupos».
    static func plural(_ type: GroupType) -> String {
        switch type {
        case .smallGroup: return "grupos pequeños"
        case .ministry: return "ministerios"
        case .class: return "clases"
        case .other, .unknown: return "otros grupos"
        }
    }
}
