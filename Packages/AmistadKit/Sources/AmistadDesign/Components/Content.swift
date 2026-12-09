import SwiftUI

/// Etiqueta corta en mono y mayúsculas que dice un estado. Ver la ficha `StatusTag`.
public struct StatusTag: View {
    public enum Tone: Sendable {
        case neutral, success, warning, accent, brand
        /// Sobre una foto o un fondo oscuro.
        case media
    }

    @Environment(\.palette) private var palette
    private let text: String
    private let tone: Tone

    public init(_ text: String, tone: Tone = .neutral) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        Text(text)
            .overlineStyle()
            .lineLimit(1)
            .foregroundStyle(labelColor)
            .padding(.horizontal, Space.s8)
            .frame(minHeight: 24)
            .background(fillColor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    private var fillColor: Color {
        switch tone {
        case .neutral: return palette.surfaceTile
        case .success: return palette.successTint
        case .warning: return palette.warningTint
        case .accent: return palette.accent
        case .brand: return palette.brandTint
        case .media: return palette.media
        }
    }

    private var labelColor: Color {
        switch tone {
        case .neutral: return palette.ink
        case .success: return palette.successText
        case .warning: return palette.warningText
        case .accent: return palette.onAccent
        case .brand: return palette.brandText
        case .media: return palette.onMedia
        }
    }
}

/// Mosaico con el mes y el día de un evento.
public struct DateTile: View {
    @Environment(\.palette) private var palette
    /// El mosaico crece con el tamaño de letra: su texto también crece.
    @ScaledMetric(relativeTo: .title3) private var width: CGFloat = 52
    @ScaledMetric(relativeTo: .title3) private var height: CGFloat = 56
    private let month: String
    private let day: String

    public init(month: String, day: String) {
        self.month = month
        self.day = day
    }

    public var body: some View {
        VStack(spacing: 0) {
            Text(month)
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            Text(day)
                .textStyle(.titleSm)
                .foregroundStyle(palette.ink)
        }
        .padding(.horizontal, Space.s4)
        .frame(minWidth: width, minHeight: height)
        .background(palette.surfaceTile, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Mosaico de color con un nombre, para entrar a un área desde un estante. Ver la ficha `Tile`.
public struct Tile: View {
    public enum Shape: Sendable {
        /// 128×88, para los grupos.
        case group
        /// 150×196, para «Conoce Amistad».
        case portrait
    }

    @Environment(\.palette) private var palette
    private let title: String
    private let overline: String?
    private let color: Color
    private let imageURL: URL?
    private let shape: Shape

    public init(_ title: String, overline: String? = nil, color: Color, imageURL: URL? = nil, shape: Shape = .group) {
        self.title = title
        self.overline = overline
        self.color = color
        self.imageURL = imageURL
        self.shape = shape
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            Spacer(minLength: 0)
            if let overline {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(palette.onMediaMuted)
            }
            Text(title)
                .textStyle(.tileTitle)
                .foregroundStyle(palette.onBrand)
                .multilineTextAlignment(.leading)
        }
        .padding(Space.s12)
        .frame(width: shape == .group ? 128 : 150, height: shape == .group ? 88 : 196, alignment: .bottomLeading)
        .background {
            ZStack {
                color
                if let imageURL {
                    AsyncImage(url: imageURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                    palette.scrim
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: shape == .group ? Radius.lg : Radius.xl, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Miniatura 16:9 de un mensaje en video. Ver la ficha `MediaCard`.
public struct MediaThumb: View {
    @Environment(\.palette) private var palette
    private let imageURL: URL?
    private let cornerRadius: CGFloat
    private let playSize: CGFloat
    private let topTag: String?
    private let bottomTag: String?
    private let progress: Double?

    public init(
        imageURL: URL?,
        cornerRadius: CGFloat = Radius.xl,
        playSize: CGFloat = 60,
        topTag: String? = nil,
        bottomTag: String? = nil,
        progress: Double? = nil
    ) {
        self.imageURL = imageURL
        self.cornerRadius = cornerRadius
        self.playSize = playSize
        self.topTag = topTag
        self.bottomTag = bottomTag
        self.progress = progress
    }

    public var body: some View {
        palette.media
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let imageURL {
                    AsyncImage(url: imageURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                }
            }
            .overlay { palette.scrim }
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: playSize * 0.36))
                    .foregroundStyle(palette.media)
                    .frame(width: playSize, height: playSize)
                    .background(palette.onMedia, in: Circle())
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topLeading) {
                if let topTag {
                    StatusTag(topTag, tone: .accent).padding(Space.s12)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let bottomTag {
                    StatusTag(bottomTag, tone: .media).padding(Space.s12)
                }
            }
            .overlay(alignment: .bottom) {
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(palette.onMedia)
                        .padding(Space.s8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Franja dentro de la pantalla que explica algo del momento. Ver la ficha `Banner`.
public struct Banner: View {
    public enum Tone: Sendable {
        case info, warning
    }

    @Environment(\.palette) private var palette
    private let text: String
    private let tone: Tone

    public init(_ text: String, tone: Tone = .info) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Space.s12) {
            Image(systemName: tone == .info ? "info.circle" : "exclamationmark.triangle")
                .foregroundStyle(tone == .info ? palette.brandText : palette.warningText)
                .accessibilityHidden(true)
            Text(text)
                .textStyle(.callout)
                .foregroundStyle(tone == .info ? palette.ink : palette.warningText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s14)
        .padding(.vertical, Space.s12)
        .background(
            tone == .info ? palette.brandTint : palette.warningTint,
            in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
        )
    }
}

/// Chip de filtro. Lo elegido usa `inverse`. Ver la ficha `Chip`.
public struct FilterChip: View {
    @Environment(\.palette) private var palette
    private let title: String
    private let isSelected: Bool

    public init(_ title: String, isSelected: Bool) {
        self.title = title
        self.isSelected = isSelected
    }

    public var body: some View {
        Text(title)
            .textStyle(.label)
            .lineLimit(1)
            .foregroundStyle(isSelected ? palette.onInverse : palette.ink)
            .padding(.horizontal, Space.s14)
            .frame(minHeight: Size.touchMin)
            .background(isSelected ? palette.inverse : palette.surface, in: Capsule())
            .overlay {
                if !isSelected {
                    Capsule().strokeBorder(palette.border, lineWidth: 1)
                }
            }
            .contentShape(Capsule())
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Círculo con las iniciales de la persona. Ver la ficha `Avatar`.
public struct Avatar: View {
    @Environment(\.palette) private var palette
    private let name: String

    public init(name: String) {
        self.name = name
    }

    public var body: some View {
        Text(initials)
            .textStyle(.label)
            .foregroundStyle(palette.onBrand)
            .frame(width: Size.avatar, height: Size.avatar)
            .background(palette.brand, in: Circle())
            .accessibilityHidden(true)
    }

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return String(letters).uppercased()
    }
}
