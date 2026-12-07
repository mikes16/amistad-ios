import Foundation

/// Convierte un texto de la API en dirección, si lo es.
public func webURL(_ text: String?) -> URL? {
    guard let text, !text.isEmpty, let url = URL(string: text), url.scheme != nil else {
        return nil
    }
    return url
}
