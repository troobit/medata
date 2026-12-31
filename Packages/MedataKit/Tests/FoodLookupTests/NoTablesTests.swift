import MedataKit
import Testing

/// The lookup keeps nothing in the database (lookup design, Data Models).
struct NoTablesTests {
    /// Records, glucose, dosing, estimation and training. A sixth erases every record on the phone.
    @Test func theLookupAddsNoTables() {
        #expect(Schema.all.count == 5)
    }
}
