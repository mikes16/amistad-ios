import AmistadCore
import AmistadDesign
import SwiftUI

/// «Aviso de privacidad» y, si hay, «Términos y condiciones», como enlaces que abren el navegador.
public struct LegalLinksView: View {
    @Environment(\.palette) private var palette
    private let legal: LegalLinks

    public init(_ legal: LegalLinks) {
        self.legal = legal
    }

    public var body: some View {
        HStack(spacing: Space.s14) {
            if let privacy = legal.privacyURL {
                Link("Aviso de privacidad", destination: privacy)
            }
            if let terms = legal.termsURL {
                Link("Términos y condiciones", destination: terms)
            }
        }
        .textStyle(.footnote)
        .tint(palette.brandText)
        .frame(maxWidth: .infinity)
    }
}
