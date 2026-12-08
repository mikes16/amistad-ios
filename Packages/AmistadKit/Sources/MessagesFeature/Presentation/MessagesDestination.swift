import AmistadCore
import Foundation

/// Lo que se abre desde Mensajes (y desde «Seguir viendo» en Inicio). La app lo convierte en su ruta.
public enum MessagesDestination: Hashable, Sendable {
    /// Un mensaje; desde una serie, con la serie para ofrecer los episodios que siguen.
    case message(MessageSummary, seriesId: Series.ID?)
    case series(Series.ID)
    case seriesList
}
