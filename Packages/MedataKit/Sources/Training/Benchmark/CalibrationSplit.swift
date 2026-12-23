import CryptoKit
import Foundation

/// Which side of the calibration split a capture is on: a capture used to fit a calibration is
/// never scored (training 7.6).
public enum CalibrationSplit: String, Sendable, Codable, CaseIterable {
    case fit, score

    /// Fit when the first byte of SHA-256(`calibration-split-1:` + the attempt's identity in upper
    /// case) is even. A capture whose weighed record is partial cannot be scored, so it is on the
    /// fit side. The same identity has the same side in every build, on the phone and on the Mac.
    public static func side(attempt: UUID, isComplete: Bool = true) -> CalibrationSplit {
        guard isComplete else { return .fit }
        let hash = SHA256.hash(data: Data("calibration-split-1:\(attempt.uuidString)".utf8))
        return hash.first { _ in true }!.isMultiple(of: 2) ? .fit : .score
    }
}
