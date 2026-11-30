import Foundation

/// How a capture is written for the AI: PNG when it fits the budget, JPEG otherwise (`LOOK.md` 3.4).
enum LookImageEncoding: Hashable, Sendable {
    case png
    case jpeg(quality: Double)

    /// Lossless first, then each rung lossier; past the last, the Look fails rather than shrinks.
    static let ladder: [LookImageEncoding] = [.png] + [0.85, 0.7, 0.55, 0.4].map { .jpeg(quality: $0) }

    var mimeType: String {
        switch self {
        case .png: "image/png"
        case .jpeg: "image/jpeg"
        }
    }

    /// The first rung whose bytes fit `budget`; later rungs are never encoded.
    static func first(
        fitting budget: Int, encode: (LookImageEncoding) throws -> Data
    ) rethrows -> (encoding: LookImageEncoding, data: Data)? {
        for encoding in ladder {
            let data = try encode(encoding)
            if data.count <= budget { return (encoding, data) }
        }
        return nil
    }
}
