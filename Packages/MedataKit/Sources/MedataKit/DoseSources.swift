import Dosing
import Glucose
import WidgetShared

extension DoseSources {
    /// What the app's suggested doses read: the current glucose as glucose selects it for any
    /// instant, which is the one place a current reading is chosen (glucose 8.1).
    public init(glucose: GlucoseService) {
        self.init { db, instant in
            try glucose.current(at: instant, in: db).flatMap { GlucoseReading($0.point) }
        }
    }
}

extension GlucoseReading {
    /// Nil for a point that is not a stored reading: a snapshot names the reading it used.
    init?(_ point: GlucosePoint) {
        guard let seq = point.seq else { return nil }
        let provenance: Provenance = switch point.provenance {
        case .cgm: .cgm
        case .bgl: .bgl
        }
        self.init(seq: seq, value: Tenths(raw: Int((point.mmol * 10).rounded())), time: point.time, provenance: provenance)
    }
}
