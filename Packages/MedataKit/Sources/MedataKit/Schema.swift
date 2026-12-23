import Dosing
import Estimation
import Glucose
import GRDB
import Records
import Training

/// Every module's schema function, which `Storage` runs as its one migration (platform design,
/// Storage). Each module that defines tables adds its function here.
public enum Schema {
    public static let all: [@Sendable (Database) throws -> Void] = [EventLog.schema, GlucoseSchema.schema, DosingSchema.create, EstimationSchema.create, TrainingSchema.create]
}
