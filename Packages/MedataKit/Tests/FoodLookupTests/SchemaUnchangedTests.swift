import FoodLookup
import MedataKit
import Testing

/// A looked-up food is kept in an event's `detail`, so the lookup adds no table and an install
/// erases no records (lookup 2.7).
struct SchemaUnchangedTests {
    @Test func theLookupHasNoSchemaFunction() {
        #expect(Schema.all.count == 5)
    }
}
