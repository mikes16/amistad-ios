import AmistadCore
import SwiftUI

/// Un evento en una lista: fecha, categoría, título y horario. La usan Inicio y Eventos.
///
/// Recibe los textos ya listos; no sabe qué es un evento.
public struct EventRow: View {
    @Environment(\.palette) private var palette
    private let month: String?
    private let day: String
    private let overline: String
    private let title: String
    private let detail: String
    private let warning: String?

    /// - Parameters:
    ///   - month: «Dic». Sin mes no se pinta el mosaico de fecha.
    ///   - overline: la categoría.
    ///   - detail: «Dom · 11:00 a.m. · Amistad Saltillo».
    ///   - warning: una etiqueta de aviso («Cancelado») en lugar del chevron.
    public init(month: String?, day: String, overline: String, title: String, detail: String, warning: String? = nil) {
        self.month = month
        self.day = day
        self.overline = overline
        self.title = title
        self.detail = detail
        self.warning = warning
    }

    public var body: some View {
        HStack(spacing: Space.s12) {
            if let month {
                DateTile(month: month, day: day)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Text(detail)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if let warning {
                StatusTag(warning, tone: .warning)
            } else {
                RowChevron()
            }
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

/// Lo que se ve mientras una lista carga, cuando falla o cuando viene vacía.
public struct ListStatus: View {
    private let isLoading: Bool
    private let errorTitle: String?
    private let errorMessage: String?
    private let errorIcon: AmistadIcon?
    private let emptyTitle: String
    private let emptyIcon: AmistadIcon
    private let retry: () -> Void

    /// - Parameters:
    ///   - errorTitle, errorIcon: el título y el icono del error (`AppError.title` y `.icon`): salen del tipo de
    ///     error. El de la red, solo sin conexión.
    public init(
        isLoading: Bool,
        errorTitle: String? = nil,
        errorMessage: String?,
        errorIcon: AmistadIcon? = nil,
        emptyTitle: String,
        emptyIcon: AmistadIcon,
        retry: @escaping () -> Void
    ) {
        self.isLoading = isLoading
        self.errorTitle = errorTitle
        self.errorMessage = errorMessage
        self.errorIcon = errorIcon
        self.emptyTitle = emptyTitle
        self.emptyIcon = emptyIcon
        self.retry = retry
    }

    public var body: some View {
        if let errorMessage {
            ContentUnavailableView {
                Label(errorTitle ?? "No se pudo cargar", icon: errorIcon ?? .warning, size: .emptyState)
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Reintentar", action: retry)
            }
        } else if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 48)
        } else {
            ContentUnavailableView {
                Label(emptyTitle, icon: emptyIcon, size: .emptyState)
            }
        }
    }
}

/// «No se pudo cargar más · Reintentar», al final de una lista cuya página siguiente no llegó.
public struct LoadMoreFailedRow: View {
    @Environment(\.palette) private var palette
    private let retry: () -> Void

    public init(retry: @escaping () -> Void) {
        self.retry = retry
    }

    public var body: some View {
        HStack(spacing: Space.s8) {
            Text("No se pudo cargar más")
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
            Button("Reintentar", action: retry)
                .buttonStyle(.amistad(.tint, height: .medium))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Una opción de una lista para elegir una sola: el texto y un círculo que se llena al elegirla, en una tarjeta con
/// 44 pt de alto para el dedo. El turno del escáner y la función de la taquilla la usan.
public struct ChoiceRow: View {
    @Environment(\.palette) private var palette
    private let title: String
    private let isSelected: Bool
    private let action: () -> Void

    public init(_ title: String, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .textStyle(.body)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Spacer()
                IconImage(isSelected ? .done : .unselected, filled: isSelected)
                    .foregroundStyle(isSelected ? palette.brandText : palette.inkMuted)
            }
            .frame(maxWidth: .infinity, minHeight: Size.touchMin, alignment: .leading)
            .amistadCard(padding: Space.s14)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
