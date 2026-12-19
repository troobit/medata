import Foundation
import Testing
@testable import Platform

/// `ArtefactStore` against a temporary directory standing in for `Application Support/Medata/`
/// (platform 1.2, 1.3).
final class ArtefactStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "ArtefactStoreTests-\(UUID())")
    private let store: ArtefactStore
    private let meal = UUID()

    init() {
        store = ArtefactStore(directory: directory)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aWrittenFileIsInItsMealsFolder() throws {
        try store.write(Data([1, 2, 3]), meal: meal, name: "photo.heic")
        let url = try #require(store.url(meal: meal, name: "photo.heic"))
        #expect(url == directory.appending(path: "meals/\(meal)/photo.heic"))
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    }

    @Test func aSecondWriteToTheSameNameThrowsAndLeavesTheFirstFilesBytes() throws {
        try store.write(Data([1, 2, 3]), meal: meal, name: "photo.heic")
        #expect(throws: (any Error).self) { try store.write(Data([9, 9]), meal: meal, name: "photo.heic") }
        #expect(try Data(contentsOf: directory.appending(path: "meals/\(meal)/photo.heic")) == Data([1, 2, 3]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "meals/\(meal)").path) == ["photo.heic"])
    }

    @Test func urlIsNilForAMissingFile() throws {
        #expect(store.url(meal: meal, name: "photo.heic") == nil)
        try store.write(Data([1]), meal: meal, name: "photo.heic")
        #expect(store.url(meal: meal, name: "mask.png") == nil)
    }

    @Test func filesListsTheMealsWrittenFilesAndNothingForAMealWithNone() throws {
        try store.write(Data([1]), meal: meal, name: "photo.heic")
        try store.write(Data([2]), meal: meal, name: "mask.png")
        try Data([3]).write(to: directory.appending(path: "meals/\(meal)/.partial"))
        #expect(store.files(meal: meal).map(\.lastPathComponent).sorted() == ["mask.png", "photo.heic"])
        #expect(store.files(meal: UUID()).isEmpty)
    }

    @Test func deleteAllRemovesThatMealsFolderAndNoOther() throws {
        let other = UUID()
        try store.write(Data([1]), meal: meal, name: "photo.heic")
        try store.write(Data([2]), meal: meal, name: "mask.png")
        try store.write(Data([3]), meal: other, name: "photo.heic")

        try store.deleteAll(meal: meal)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "meals/\(meal)").path))
        #expect(store.url(meal: other, name: "photo.heic") != nil)
    }

    @Test func deleteAllOfAMealWithNoFilesSucceeds() throws {
        try store.deleteAll(meal: meal)
    }

    @Test func mealsWithFilesListsTheMealsThatHaveAFolder() throws {
        #expect(store.mealsWithFiles().isEmpty)
        let other = UUID()
        try store.write(Data([1]), meal: meal, name: "photo.heic")
        try store.write(Data([2]), meal: other, name: "photo.heic")
        #expect(Set(store.mealsWithFiles()) == [meal, other])

        try store.deleteAll(meal: other)
        #expect(store.mealsWithFiles() == [meal])
    }
}
