import Estimation
import Foundation

/// The capture surface's words, from `specs/platform/visual/pages/capture.md` and `capture-error.md`.
enum CaptureCopy {
    static let deniedLine = "Camera access denied"
    static let estimating = "Estimating"
    static let torch = "Torch"
    static let nadir = "Nadir"
    static let target = "Target 25°"
    static let retry = "Retry"
    static let twoView = "2-view"
    static let cancel = "Cancel"
    static let noReason = "no reason given"
    /// The `error` hint's leading symbol, a shrug.
    static let errorSymbol = "figure.arms.open"

    static func path(_ path: CapturePath) -> String {
        switch path {
        case .oneView: "1-VIEW"
        case .twoView: "2-VIEW"
        }
    }

    /// The photo being waited for (2.4).
    static func awaited(_ role: PhotoRole, path: CapturePath) -> String {
        switch (path, role) {
        case (.oneView, _): "1-VIEW"
        case (.twoView, .topDown): "2-VIEW · NADIR"
        case (.twoView, .oblique): "2-VIEW · OBLIQUE"
        }
    }

    /// `tilt 1.8° · dist 34 cm`: the tilt to one decimal and the distance in whole centimetres (1.4);
    /// a dash for what is not measured yet.
    static func telemetry(tilt: Double?, distance: Double?) -> String {
        let degrees = tilt.map { String(format: "%.1f", $0) } ?? "–"
        let centimetres = distance.map { String(Int(($0 / 10).rounded())) } ?? "–"
        return "tilt \(degrees)° · dist \(centimetres) cm"
    }

    static func status(_ status: CaptureStatus) -> String {
        switch status {
        case .initialising: "Initialising"
        case .holdSteady: "hold steady"
        case .capturing: "Capturing"
        case .blocked(let condition): chip(condition)
        case .offTarget: target
        }
    }

    /// The chip a blocked tap shows (2.2).
    static func chip(_ condition: ShutterCondition) -> String {
        switch condition {
        case .tracking: "hold steady"
        case .busy: "wait"
        case .tooClose: "too close"
        case .tooFar: "too far"
        case .noFood: "No food in view"
        case .tilt: target
        case .noCard: "No card in view"
        }
    }

    /// A refusal's chip and hint (7.2). The `error` hint is the kind, or `no reason given`, after the symbol.
    static func refusal(_ refusal: Refusal) -> (chip: String, hint: String) {
        switch refusal {
        case .reason(let reason): reason.copy
        case .error(let kind): ("error", kind ?? noReason)
        }
    }
}

extension RefusalReason {
    fileprivate var copy: (chip: String, hint: String) {
        switch self {
        case .tooTilted: ("too tilted", CaptureCopy.target)
        case .trackingLost: ("tracking lost", "Retake second photo")
        case .noFood: ("no food", "Show the meal clearly")
        case .noSurface: ("no surface", "Use a flat surface")
        case .unevenSurface: ("uneven surface", "Use a flat surface")
        case .noScale: ("no scale", "Use two-view mode")
        case .noCard: ("no card", "Lay a card by the plate")
        case .noVolume: ("no volume", "Retake the photo")
        }
    }
}
