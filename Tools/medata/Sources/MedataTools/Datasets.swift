import CryptoKit
import Foundation
import PDFKit
import Platform

/// An input a command does not take, with what to print. It ends the command with status 1.
struct Refusal: Error, Equatable, CustomStringConvertible {
    var description: String

    init(_ description: String) {
        self.description = description
    }
}

/// The dataset descriptions and the files they name, as `Tools/datasets/datasets.py` reads them
/// (training design, Datasets and licence records).
struct Datasets {
    struct Description: Decodable {
        struct File: Decodable {
            var path: String
            var sha256: String
        }

        var id: String
        var name: String
        var version: String
        var files: [File]
        var licence: String
        var attribution: String
    }

    /// `Tools/` in the checkout the tool is built from.
    static let tools = URL(filePath: #filePath).appending(path: "../../../..").standardized

    var descriptions: URL
    var data: URL

    /// `$MEDATA_DATA` sets where the files are; the default is `data/` at the repository root.
    init(
        descriptions: URL = tools.appending(path: "datasets"),
        data: URL = ProcessInfo.processInfo.environment["MEDATA_DATA"].map { URL(filePath: $0) } ?? tools.appending(path: "../data").standardized
    ) {
        self.descriptions = descriptions
        self.data = data
    }

    func describe(_ id: String) throws -> Description {
        let file = descriptions.appending(path: "\(id)/dataset.json")
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { throw Refusal("\(id): no description") }
        return try JSONDecoder().decode(Description.self, from: Data(contentsOf: file))
    }

    /// The licence record of what derives from these datasets and from what `other` lists, by name
    /// (2.5): `strictest` is every licence at the highest rank present. One outside the order
    /// ranks above all of it (2.4).
    func licenceRecord(_ datasets: [Description], with other: LicenceRecord?) throws -> LicenceRecord {
        let order = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: descriptions.appending(path: "licence_order.json")))
        func rank(_ source: LicenceRecord.Source) -> Int { order.firstIndex { $0.contains(source.licence) } ?? order.count }

        var sources = datasets.map {
            LicenceRecord.Source(name: $0.name, kind: "dataset", version: $0.version, licence: $0.licence, attribution: $0.attribution)
        }
        for source in other?.sources ?? [] where !sources.contains(source) { sources.append(source) }
        sources.sort { ($0.name, $0.version) < ($1.name, $1.version) }
        let highest = sources.map(rank).max()
        return LicenceRecord(sources: sources, strictest: Set(sources.filter { rank($0) == highest }.map(\.licence)).sorted())
    }

    /// The content of a dataset's files in the description's order, or nothing where one is not on
    /// this Mac (2.8). A file that is not the one described is refused (2.1).
    private func content(of dataset: Description) throws -> [Data]? {
        guard !dataset.files.isEmpty else { return nil }
        var content: [Data] = []
        for file in dataset.files {
            let url = data.appending(path: file.path)
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
            let bytes = try Data(contentsOf: url)
            guard bytes.sha256 == file.sha256 else {
                throw Refusal("\(dataset.id): checksum mismatch: \(file.path)")
            }
            content.append(bytes)
        }
        return content
    }

    /// Every food of CoFID, in the workbook's order.
    func cofidRecords() throws -> [CoFIDRecord] {
        let dataset = try describe("cofid")
        guard try content(of: dataset) != nil else { throw Refusal("cofid: groups.csv needs its workbook, \(dataset.files.map(\.path).joined())") }
        return try Workbook(data.appending(path: dataset.files[0].path)).rows(of: "1.3 Proximates").compactMap(CoFIDRecord.init)
    }

    /// The grams of one of each household portion of FoodData Central, by its record and name: `SR Legacy 18293, small`.
    func portions() throws -> [String: Double] {
        let dataset = try describe("usda_fdc")
        guard let content = try content(of: dataset) else {
            throw Refusal("usda_fdc: servings.csv needs its files, \(dataset.files.map(\.path).joined(separator: ", "))")
        }
        return try Dictionary(content.flatMap(FoodDataCentral.portions)) { first, _ in first }
    }

    /// What a dataset says of the records cited from it.
    enum Lookup {
        case absent
        /// The files are here and nothing reads their records.
        case unread
        case missing([String])
    }

    /// Looks each record up in the dataset's own files.
    func look(up records: [String], in dataset: Description) throws -> Lookup {
        guard let content = try content(of: dataset) else { return .absent }
        let holds: (String) -> Bool
        switch dataset.id {
        case "cofid":
            holds = try Workbook(data.appending(path: dataset.files[0].path)).firstColumn(of: "1.3 Proximates").contains
        case "afcd":
            let profiles = dataset.files.first { $0.path.hasSuffix("Nutrient profiles.xlsx") } ?? dataset.files[0]
            holds = try Workbook(data.appending(path: profiles.path)).firstColumn(of: "All solids & liquids per 100 g").contains
        case "usda_fdc":
            holds = try Set(content.flatMap(FoodDataCentral.records)).contains
        case "metafood3d_nutrition":
            holds = try Workbook(data.appending(path: dataset.files[0].path)).firstColumn(of: "Sheet1").contains
        case "usda_hg72", "fao_infoods_density", "iuna_portion_sizes":
            let text = content.compactMap { PDFDocument(data: $0)?.string }.joined(separator: " ").singleSpaced
            holds = { text.contains($0.singleSpaced) }
        default:
            return .unread
        }
        return .missing(records.filter { !holds($0) })
    }
}

/// One of FoodData Central's two files. A record is cited by its table and number, as `SR Legacy 11584`.
private struct FoodDataCentral: Decodable {
    struct Food: Decodable {
        var ndbNumber: Int
        var foodPortions: [Portion]?
    }

    /// `amount` of a household measure and what it weighs. SR Legacy names the measure in `modifier`,
    /// Foundation Foods in `measureUnit`.
    struct Portion: Decodable {
        struct Unit: Decodable {
            var name: String
        }

        var amount: Double?
        var gramWeight: Double
        var modifier: String?
        var measureUnit: Unit?

        var name: String? { modifier.flatMap { $0.isEmpty ? nil : $0 } ?? measureUnit?.name }
    }

    var FoundationFoods: [Food]?
    var SRLegacyFoods: [Food]?

    private static func foods(in file: Data) throws -> [(record: String, food: Food)] {
        let file = try JSONDecoder().decode(Self.self, from: file)
        return (file.FoundationFoods ?? []).map { ("Foundation Foods \($0.ndbNumber)", $0) }
            + (file.SRLegacyFoods ?? []).map { ("SR Legacy \($0.ndbNumber)", $0) }
    }

    static func records(in file: Data) throws -> [String] {
        try foods(in: file).map(\.record)
    }

    static func portions(in file: Data) throws -> [(String, Double)] {
        try foods(in: file).flatMap { record, food in
            (food.foodPortions ?? []).compactMap { portion in
                guard let name = portion.name, let amount = portion.amount, amount > 0 else { return nil }
                return ("\(record), \(name)", portion.gramWeight / amount)
            }
        }
    }
}

/// An Excel workbook, which is a zip archive of XML parts.
private struct Workbook {
    var file: URL

    init(_ file: URL) {
        self.file = file
    }

    func firstColumn(of sheet: String) throws -> Set<String> {
        try Set(rows(of: sheet).compactMap { $0["A"] })
    }

    /// The cells of a sheet's rows that are not empty, by their columns' letters.
    func rows(of sheet: String) throws -> [[String: String]] {
        // An XPath string holds an ampersand as XML does.
        let name = sheet.replacing("&", with: "&amp;")
        let id = try part("xl/workbook.xml").nodes(forXPath: "//*[local-name()='sheet'][@name='\(name)']/@*[local-name()='id']").first?.stringValue
        let path = try part("xl/_rels/workbook.xml.rels").nodes(forXPath: "//*[@Id='\(id ?? "")']/@Target").first?.stringValue
        guard let path else { throw Refusal("\(file.lastPathComponent): no sheet \(sheet)") }
        let strings = try part("xl/sharedStrings.xml").nodes(forXPath: "/*/*[local-name()='si']").map { $0.stringValue ?? "" }
        return try part("xl/\(path)").nodes(forXPath: "//*[local-name()='row']").map { row in
            var cells: [String: String] = [:]
            for case let cell as XMLElement in row.children ?? [] {
                guard let place = cell.attribute(forName: "r")?.stringValue,
                      let value = cell.children?.first(where: { $0.localName == "v" })?.stringValue else { continue }
                // Text is kept by its number in the shared strings.
                let isShared = cell.attribute(forName: "t")?.stringValue == "s"
                cells[String(place.prefix { $0.isLetter })] = isShared ? Int(value).map { strings[$0] } : value
            }
            return cells
        }
    }

    private func part(_ name: String) throws -> XMLDocument {
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/unzip")
        unzip.arguments = ["-p", file.path(percentEncoded: false), name]
        let output = Pipe()
        unzip.standardOutput = output
        let wait = try unzip.start()
        let xml = output.fileHandleForReading.readDataToEndOfFile()
        wait()
        return try XMLDocument(data: xml)
    }
}

extension Data {
    /// The SHA-256 in hexadecimal, as `shasum -a 256` prints it.
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

extension String {
    /// Every run of white space as one space, so that a line's end in a PDF divides no name.
    fileprivate var singleSpaced: String {
        split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
