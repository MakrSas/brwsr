import Foundation

public enum NameMode: String, Codable, CaseIterable, Sendable {
    case original = "Как на сайте"
    case context = "По контексту"
    case intelligent = "Apple Intelligence"

    public init(from decoder: Decoder) throws {
        // Old previews used an automatic default, not an explicit opt-in.
        let name = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: name) ?? .context
    }
}

public struct NamingPolicy: Sendable {
    public let offersIntelligence: Bool
    private let isPrivate: Bool

    public init(available: Bool, localeSupported: Bool, isPrivate: Bool) {
        self.isPrivate = isPrivate
        offersIntelligence = available && localeSupported && !isPrivate
    }

    /// The persisted value is a preference, never proof that the model can run.
    public func effective(_ preference: NameMode) -> NameMode {
        if isPrivate { return .original }
        if preference == .intelligent && !offersIntelligence { return .context }
        return preference
    }
}
