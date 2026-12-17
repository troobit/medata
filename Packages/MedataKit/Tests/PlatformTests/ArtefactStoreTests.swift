import Foundation
import Testing
@testable import Platform

@Test func secondWriteToTheSameNameThrowsAndKeepsTheFirstBytes() throws {
    let store = ArtefactStore(directory: temporaryDirectory())
    let meal = UUID()
    try store.write(Data([1, 2, 3]), meal: meal, name: "image.heic")

    #expect(throws: (any Error).self) { try store.write(Data([9]), meal: meal, name: "image.heic") }

    let url = try #require(store.url(meal: meal, name: "image.heic"))
    #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    #expect(try contents(of: url.deletingLastPathComponent()) == ["image.heic"])
}

@Test func filesAreInTheMealsOwnFolder() throws {
    let directory = temporaryDirectory()
    let meal = UUID()
    try ArtefactStore(directory: directory).write(Data([1]), meal: meal, name: "mask.png")

    let expected = directory.appending(path: "meals").appending(path: meal.uuidString).appending(path: "mask.png")
    #expect(FileManager.default.fileExists(atPath: expected.path))
}

@Test func urlIsNilForAMissingFile() throws {
    let store = ArtefactStore(directory: temporaryDirectory())
    let meal = UUID()
    try store.write(Data([1]), meal: meal, name: "image.heic")

    #expect(store.url(meal: meal, name: "depth.bin") == nil)
    #expect(store.url(meal: UUID(), name: "image.heic") == nil)
}

@Test func deleteAllRemovesThatMealsFolderAndNoOther() throws {
    let store = ArtefactStore(directory: temporaryDirectory())
    let deleted = UUID()
    let kept = UUID()
    try store.write(Data([1]), meal: deleted, name: "image.heic")
    try store.write(Data([2]), meal: kept, name: "image.heic")

    try store.deleteAll(meal: deleted)

    #expect(store.url(meal: deleted, name: "image.heic") == nil)
    #expect(store.url(meal: kept, name: "image.heic") != nil)
    #expect(store.mealsWithFiles() == [kept])
}

@Test func deleteAllOfAMealWithNoFilesDoesNothing() throws {
    try ArtefactStore(directory: temporaryDirectory()).deleteAll(meal: UUID())
}

@Test func mealsWithFilesListsTheMealsThatHaveAFolder() throws {
    let store = ArtefactStore(directory: temporaryDirectory())
    #expect(store.mealsWithFiles().isEmpty)

    let meals = [UUID(), UUID()]
    for meal in meals {
        try store.write(Data([1]), meal: meal, name: "image.heic")
    }

    #expect(Set(store.mealsWithFiles()) == Set(meals))
}
