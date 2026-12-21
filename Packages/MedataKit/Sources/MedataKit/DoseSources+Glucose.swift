import Dosing
import Glucose
import WidgetShared

extension DoseSources {
    /// Dosing's glucose is the glucose service's current reading at the instant, read in the
    /// transaction dosing's own read runs in (glucose 8.1). The app builds this once at launch.
    public init(glucose: GlucoseService) {
        self.init { db, instant in
            try glucose.current(at: instant, in: db).flatMap { GlucoseReading($0.point) }
        }
    }
}

extension GlucoseReading {
    /// A stored point as dosing holds a reading: its `seq`, its value in tenths, its time and its
    /// provenance. A point with no `seq` is not a stored reading, and is no reading here.
    init?(_ point: GlucosePoint) {
        guard let seq = point.seq else { return nil }
        self.init(
            seq: seq, value: Tenths(raw: Int((point.mmol * 10).rounded())), time: point.time,
            provenance: point.provenance == .cgm ? .cgm : .bgl
        )
    }
}
