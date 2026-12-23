import Estimation
import Foundation
import Platform
import Testing
@testable import MedataTools

/// `medata food-db build`: the bundled food database from its source tables (7.8 to 7.11, 2.6).
struct FoodDatabaseBuildTests {
    private let fixture: SourceFixture

    init() throws {
        fixture = try SourceFixture()
    }

    // MARK: The file

    @Test func twoBuildsFromTheSameInputsAreTheSameBytes() throws {
        let first = try fixture.build()
        // The order of a table's rows is not part of its content.
        fixture.composition.reverse()
        fixture.densities.reverse()
        fixture.servings.reverse()
        let second = try fixture.build()
        #expect(first.file == second.file)
        #expect(first.database.edition == second.database.edition)
    }

    @Test func aChangedValueChangesTheEdition() throws {
        let before = try fixture.build().database.edition
        fixture.setComposition("pasta", ["cofid,11-3,boiled,monosaccharide,600,33,5,0.5,2"])
        #expect(try fixture.build().database.edition != before)
    }

    @Test func theEditionIsTheStartOfTheChecksumOfTheFileWithNoEdition() throws {
        let build = try fixture.build()
        let text = String(decoding: build.file, as: UTF8.self)
        let line = "\"edition\" : \"\(build.database.edition)\""
        #expect(text.contains(line))
        #expect(build.database.edition == Data(text.replacing(line, with: "\"edition\" : \"\"").utf8).sha256.prefix(12))
    }

    @Test func theFileLoadsAndHoldsItsFoodsInOrder() throws {
        let build = try fixture.build()
        let loaded = try FoodDatabase.load(build.file)
        #expect(loaded == build.database)
        #expect(loaded.foods.map(\.id) == FoodList.foods.map(\.key))
        #expect(loaded.foods[0].name == "White rice")
        #expect(loaded.sources == [SourceTable(dataset: "cofid", version: "2021"), SourceTable(dataset: "tables", version: "1")])
        #expect(loaded.calibration == nil)
        let text = String(decoding: build.file, as: UTF8.self)
        #expect(text.hasSuffix("}\n") && !text.hasSuffix("\n\n") && !text.contains("\r"))
    }

    // MARK: What fails

    @Test func aFoodListThatIsNotTheEstimatorsFails() throws {
        fixture.setComposition("wine", [])
        #expect(throws: Refusal("composition.csv: its foods are not the food list's: no wine")) { try fixture.build() }
        fixture.setComposition("paella", ["cofid,11-99,as sold,monosaccharide,600,33,5,0.5,2"])
        #expect(throws: Refusal("composition.csv: its foods are not the food list's: no wine; not in the list: paella")) { try fixture.build() }

        let other = try SourceFixture()
        other.densities.removeFirst()
        #expect(throws: Refusal("densities.csv: its foods are not the food list's: no white_rice")) { try other.build() }
    }

    @Test(arguments: ["code_commit", "datasets", "samples_sha256", "split_seed", "estimator_commit"])
    func aCalibrationWithAnIncompleteLineageFails(member: String) throws {
        fixture.calibration = SourceFixture.calibration()
        #expect(throws: Never.self) { try fixture.build() }
        var lineage = try #require(fixture.calibration?["lineage"] as? [String: Any])
        lineage[member] = nil
        fixture.calibration?["lineage"] = lineage
        #expect(throws: Refusal("calibration.json: no lineage.\(member)")) { try fixture.build() }
    }

    @Test func aFactorForAFoodTheListLacksFails() throws {
        fixture.calibration = SourceFixture.calibration([("white rice", "depth", 1.2, 1)])
        #expect(throws: Refusal("calibration.json: its foods are not the food list's: not in the list: white rice")) { try fixture.build() }
    }

    @Test func aDatasetWithNoDescriptionFails() throws {
        fixture.setComposition("pasta", ["afcd,F1,boiled,monosaccharide,600,33,5,0.5,2"])
        #expect(throws: Refusal("afcd: no description")) { try fixture.build() }
    }

    // MARK: Calibration

    @Test func aCalibrationsLineageAndFactorsAreRecorded() throws {
        fixture.calibration = SourceFixture.calibration([("pasta", "depth", 1.2, 1), ("pasta", "own", 0.8, 1)])
        let database = try fixture.build().database
        #expect(database.calibration == CalibrationLineage(
            codeCommit: "abc", datasets: ["nutrition5k"], samplesSHA256: "123", splitSeed: 7, estimatorCommit: "def"
        ))
        #expect(database.food("pasta")?.calibration == [
            "depth": CalibrationFactor(factor: 1.2, status: .calibrated, deviceVerified: true),
            "own": CalibrationFactor(factor: 0.8, status: .calibrated, deviceVerified: true),
        ])
        #expect(database.food("chips")?.calibration == [:])
    }

    @Test func aFoodFittedWithAnotherDensityHasEveryFactorSetTo1AndIsPrinted() throws {
        fixture.calibration = SourceFixture.calibration([("pasta", "depth", 1.2, 0.99), ("pasta", "own", 0.8, 0.99), ("chips", "depth", 1.1, 1)])
        let build = try fixture.build()
        let unfitted = CalibrationFactor(factor: 1, status: .uncalibrated, deviceVerified: false)
        #expect(build.database.food("pasta")?.calibration == ["depth": unfitted, "own": unfitted])
        #expect(build.database.food("chips")?.calibration["depth"]?.factor == 1.1)
        #expect(fixture.found("factors set to 1, fitted with another density", by: build) == "pasta")
    }

    // MARK: Licences

    @Test func theLicenceRecordHoldsEveryDatasetTheRowsNameWithTheStrictest() throws {
        let licence = try #require(try fixture.build().database.licence.first)
        #expect(licence == LicenceRecord(
            sources: [
                .init(name: "CoFID", kind: "dataset", version: "2021", licence: "OGL v3", attribution: "The cofid people"),
                .init(name: "Tables", kind: "dataset", version: "1", licence: "CC0 1.0", attribution: "The tables people"),
            ],
            strictest: ["OGL v3"]
        ))
    }

    @Test func theCalibrationsLicenceRecordIsMergedIn() throws {
        let cofid: [String: Any] = ["name": "CoFID", "kind": "dataset", "version": "2021", "licence": "OGL v3", "attribution": "The cofid people"]
        let other: [String: Any] = ["name": "Nutrition5k", "kind": "dataset", "version": "1", "licence": "ODbL 1.0", "attribution": "Google"]
        let another: [String: Any] = ["name": "Another", "kind": "weights", "version": "2", "licence": "not recorded", "attribution": ""]
        fixture.calibration = SourceFixture.calibration()
        fixture.calibration?["licence"] = ["sources": [other, another, cofid], "strictest": ["ODbL 1.0", "not recorded"]]
        let database = try fixture.build().database
        #expect(database.licence.count == 1)
        #expect(database.licence[0].sources.map(\.name) == ["Another", "CoFID", "Nutrition5k", "Tables"])
        // Two licences outside the order both rank above all of it.
        #expect(database.licence[0].strictest == ["ODbL 1.0", "not recorded"])
    }

    // MARK: Composition

    @Test func theFirstSourceInTheOrderWinsAndTheNextGivesWhatItLeavesEmpty() throws {
        for id in ["afcd", "usda_fdc", "openfoodfacts"] { try fixture.describe(id) }
        fixture.setComposition("pasta", [
            "openfoodfacts,1,boiled,monosaccharide,5,5,5,5,5",
            "usda_fdc,SR Legacy 20,boiled,monosaccharide,4,4,4,4,4",
            "usda_fdc,Foundation Foods 30,boiled,monosaccharide,3,3,3,3,",
            "afcd,F1,boiled,monosaccharide,2,2,2,,",
            "cofid,11-3,boiled,monosaccharide,1,1,,,",
        ])
        let pasta = try #require(try fixture.build().database.food("pasta"))
        #expect(pasta.energy == Sourced(value: 1, source: "CoFID 2021, 11-3"))
        #expect(pasta.carbohydrate == Sourced(value: 1, source: "CoFID 2021, 11-3"))
        #expect(pasta.protein == Sourced(value: 2, source: "AFCD 1, F1"))
        #expect(pasta.fat == Sourced(value: 3, source: "USDA Foundation Foods, 30"))
        #expect(pasta.fibre == Sourced(value: 4, source: "USDA SR Legacy, 20"))
    }

    @Test func aValueNoSourceGivesFailsNamingTheFood() throws {
        fixture.setComposition("pasta", ["cofid,11-3,boiled,monosaccharide,1,1,1,1,"])
        #expect(throws: Refusal("composition.csv: pasta has no fibre_g")) { try fixture.build() }
    }

    @Test func aSourceOutsideTheOrderFails() throws {
        try fixture.describe("usda_fdc")
        fixture.setComposition("pasta", ["usda_fdc,20,boiled,monosaccharide,1,1,1,1,1"])
        #expect(throws: Refusal("composition.csv: pasta: usda_fdc 20 is of no source composition comes from")) { try fixture.build() }
    }

    @Test func rowsWithGramsAreMixedByWeight() throws {
        fixture.setComposition("cereal", [
            "cofid,11-1,as sold,monosaccharide,1412,72.7,10.5,1.9,9.7", "cofid,12-1,as sold,monosaccharide,195,4.7,3.5,1.7,0",
        ], grams: ["37.5", "128.75"])
        let cereal = try #require(try fixture.build().database.food("cereal"))
        let source = "CoFID 2021, 37.5 g of 11-1 with 128.75 g of 12-1"
        #expect(cereal.energy == Sourced(value: 469.5, source: source))
        #expect(cereal.carbohydrate == Sourced(value: 20, source: source))
        #expect(cereal.protein == Sourced(value: 5.1, source: source))
        #expect(cereal.fat == Sourced(value: 1.7, source: source))
        #expect(cereal.fibre == Sourced(value: 2.2, source: source))
    }

    @Test(arguments: [
        ("monosaccharide,600,33,5,0.5,2,,,", 33, nil),
        ("by_weight,600,30,5,0.5,2,20,4,5", 31.2, "starch × 1.10 + disaccharides × 1.05 + monosaccharides"),
        // 31 g with 2 g of fibre is 29 g; less 9 g of sugars, 20 g of it is starch.
        ("by_difference,600,31,5,0.5,2,,4,5", 31.2, "less fibre; starch × 1.10 + disaccharides × 1.05 + monosaccharides"),
    ] as [(String, Double, String?)])
    func eachConventionConvertsAsStated(row: String, value: Double, conversion: String?) throws {
        fixture.setComposition("pasta", ["cofid,11-3,boiled,\(row)"])
        let carbohydrate = try #require(try fixture.build().database.food("pasta")).carbohydrate
        #expect(abs(carbohydrate.value - value) < 1e-9)
        #expect(carbohydrate.conversion == conversion)
    }

    @Test(arguments: [
        ("by_weight,600,30,5,0.5,2,,4,5", "by_weight needs starch_g"),
        ("by_weight,600,30,5,0.5,2,20,,5", "by_weight needs disaccharides_g"),
        ("by_difference,600,30,5,0.5,,20,4,5", "by_difference needs fibre_g"),
        ("by_difference,600,30,5,0.5,2,20,4,", "by_difference needs monosaccharides_g"),
        (",600,30,5,0.5,2,,,", "no convention for its carbohydrate"),
    ])
    func aRowLackingThePartsItsRuleNeedsFailsNamingTheFood(row: String, reason: String) throws {
        fixture.setComposition("pasta", ["cofid,11-3,boiled,\(row)"])
        #expect(throws: Refusal("composition.csv: pasta, 11-3: \(reason)")) { try fixture.build() }
    }

    // MARK: Densities and servings

    @Test func aMeasureGivesGramsDividedByMillilitres() throws {
        fixture.setDensity("pasta", ",105,150,tables,a cup")
        #expect(try fixture.build().database.food("pasta")?.density == Sourced(value: 0.7, source: "Tables 1, a cup"))
    }

    @Test func aDensityWithNoRecordNamesItsTableAndIsPrinted() throws {
        fixture.setDensity("pasta", "0.6,,,tables,")
        let build = try fixture.build()
        #expect(build.database.food("pasta")?.density == Sourced(value: 0.6, source: "Tables 1"))
        #expect(fixture.found("values whose row names no record", by: build) == "density of pasta")
    }

    @Test func aRowWithNeitherADensityNorAMeasureFails() throws {
        fixture.setDensity("pasta", ",105,,tables,a cup")
        #expect(throws: Refusal("densities.csv: pasta has neither a density nor a measure")) { try fixture.build() }
    }

    @Test func aFoodWithNoServingHasNone() throws {
        let database = try fixture.build().database
        #expect(database.food("white_bread")?.serving == Serving(unit: "slice", plural: "slices", gramsPerUnit: 36, step: 0.5))
        #expect(database.food("wine")?.serving == nil)
    }

    // MARK: What is printed

    @Test func aFoodWhoseRowIsNotAServedFormIsPrinted() throws {
        fixture.setComposition("pasta", ["cofid,11-3,dried,monosaccharide,1,1,1,1,1"])
        fixture.setComposition("chicken", ["cofid,18-1,raw,monosaccharide,1,1,1,1,1"])
        for food in ["apple", "cucumber"] { fixture.setComposition(food, ["cofid,14-1,raw,monosaccharide,1,1,1,1,1"]) }
        #expect(fixture.found("not a served form", by: try fixture.build()) == "pasta (dried), chicken (raw)")
    }

    @Test func anAbsentDatasetIsReportedAndTheBuildGoesOn() throws {
        #expect(fixture.found("datasets absent", by: try fixture.build()) == "cofid, tables")
    }

    @Test func aRecordTheWorkbookDoesNotHoldIsReported() throws {
        // Every other food's code is in the workbook; a code in another column is not a record.
        try fixture.addWorkbook(codes: (0..<FoodList.foods.count).filter { $0 != 2 }.map { "11-\($0)" }, others: ["11-2"])
        let build = try fixture.build()
        #expect(fixture.found("datasets absent", by: build) == "tables")
        #expect(fixture.found("records the dataset does not hold", by: build) == "cofid 11-2")
    }

    @Test func aRecordFoodDataCentralDoesNotHoldIsReported() throws {
        try fixture.describe("usda_fdc", files: [
            "foundation.json": Data(#"{"FoundationFoods": [{"ndbNumber": 30}]}"#.utf8), "legacy.json": Data(#"{"SRLegacyFoods": [{"ndbNumber": 20}]}"#.utf8),
        ])
        fixture.setComposition("pasta", [
            "cofid,11-2,boiled,monosaccharide,1,1,1,,", "usda_fdc,Foundation Foods 20,boiled,,,,,1,", "usda_fdc,SR Legacy 20,boiled,,,,,,1",
        ])
        #expect(fixture.found("records the dataset does not hold", by: try fixture.build()) == "usda_fdc Foundation Foods 20")
    }

    /// Each workbook's records are in the first column of a sheet of its own name.
    @Test(arguments: [("metafood3d_nutrition", "Sheet1"), ("afcd", "All solids &amp; liquids per 100 g")])
    func aRecordAnotherWorkbookDoesNotHoldIsReported(id: String, sheet: String) throws {
        try fixture.addWorkbook(codes: ["Pizza"], others: ["Lasagna"], as: id, sheet: sheet)
        fixture.setDensity("pasta", "0.6,,,\(id),Lasagna")
        fixture.setDensity("chips", "0.6,,,\(id),Pizza")
        #expect(fixture.found("records the dataset does not hold", by: try fixture.build()) == "\(id) Lasagna")
    }

    @Test func aDatasetWhoseChecksumDiffersFails() throws {
        try fixture.describe("tables", files: ["tables.txt": Data("a cup".utf8)])
        try Data("another".utf8).write(to: fixture.data.appending(path: "tables.txt"))
        #expect(throws: Refusal("tables: checksum mismatch: tables.txt")) { try fixture.build() }
    }

    @Test func aDatasetNoReaderIsWrittenForSaysItsRecordsWereNotLookedUp() throws {
        try fixture.describe("tables", files: ["tables.txt": Data("a cup".utf8)])
        #expect(fixture.found("datasets whose records were not looked up", by: try fixture.build()) == "tables")
    }

    // MARK: The committed tables

    /// The build of `Tools/food_db/sources`, with no dataset on hand, which changes no value.
    private func committed() throws -> FoodDatabaseBuild {
        let datasets = Datasets(data: fixture.data.appending(path: "none"))
        return try FoodDatabaseBuild(sources: Datasets.tools.appending(path: "food_db/sources"), calibration: nil, datasets: datasets)
    }

    @Test func theCommittedTablesGiveAFoodDatabaseThatLoads() throws {
        let database = try FoodDatabase.load(committed().file)
        #expect(database.foods.map(\.id) == FoodList.foods.map(\.key))
        for food in database.foods {
            #expect(food.density.value > 0)
            for value in [food.energy, food.carbohydrate, food.protein, food.fat, food.fibre] {
                #expect(value.source.wholeMatch(of: /(CoFID 2021|Australian Food Composition Database Release 3|USDA SR Legacy), .+/) != nil, "\(food.id): \(value.source)")
            }
            #expect(food.serving == nil || food.kind == .solid, "\(food.id)")
        }
        #expect(database.food("mixed_vegetables")?.fibre == Sourced(value: 4.4, source: "USDA SR Legacy, 11584"))
        #expect(database.food("cordon_bleu")?.carbohydrate.source == "CoFID 2021, 938.6 g of 19-641 with 113 g of 19-496 with 84 g of 12-493")
        #expect(database.food("kiwi")?.density.source == "USDA SR Legacy, 9148")
        #expect(database.food("white_rice")?.density.source == "FAO/INFOODS Density Database v2.0 (2012), Rice, white, boiled")
        #expect(database.sources.map(\.dataset) == database.sources.map(\.dataset).sorted())
        #expect(database.licence.count == 1 && database.licence[0].sources.count == database.sources.count)
    }

    /// CoFID works energy out from the other three, so a value from another record shows here.
    @Test func energyFollowsFromTheOtherValues() throws {
        for food in try committed().database.foods where !["beer", "wine"].contains(food.id) {
            let energy = 17 * food.protein.value + 37 * food.fat.value + 16 * food.carbohydrate.value
            #expect(abs(food.energy.value - energy) <= max(4, 0.03 * energy), "\(food.id): \(food.energy.value) kJ, worked out \(energy)")
        }
    }

    @Test func cerealIsWheatBiscuitsWithMilk() throws {
        let cereal = try #require(try committed().database.food("cereal"))
        #expect(cereal.carbohydrate == Sourced(value: 20, source: "CoFID 2021, 37.5 g of 11-773 with 128.75 g of 12-313"))
    }
}

/// Source tables, descriptions and datasets in a temporary folder: a CoFID row for every food of
/// the list, named by its place in it, a density of 1 g/cm³ and a serving of white bread.
private final class SourceFixture {
    private let folder: TemporaryFolder
    var composition: [String]
    var densities: [String]
    var servings = ["white_bread,slice,slices,36,0.5,tables,Bread", "white_rice,spoon,spoons,50,1,tables,Rice"]
    /// The calibration file's content, or no calibration.
    var calibration: [String: Any]?

    private var sources: URL { folder.url.appending(path: "sources") }
    private var descriptions: URL { folder.url.appending(path: "datasets") }
    var data: URL { folder.url.appending(path: "data") }

    init() throws {
        folder = try TemporaryFolder()
        composition = FoodList.foods.enumerated().map { "\($1.key),,cofid,11-\($0),boiled,monosaccharide,600,33,5,0.5,2" }
        densities = FoodList.foods.map { "\($0.key),1,,,tables,a cup" }
        for url in [sources, descriptions, data] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data(#"[["Public domain", "CC0 1.0"], ["OGL v3"], ["CC BY 4.0"]]"#.utf8).write(to: descriptions.appending(path: "licence_order.json"))
        try describe("cofid", name: "CoFID", version: "2021", licence: "OGL v3")
        try describe("tables", name: "Tables")
    }

    func setComposition(_ food: String, _ rows: [String], grams: [String] = []) {
        composition.removeAll { $0.hasPrefix("\(food),") }
        composition += rows.enumerated().map { "\(food),\(grams.isEmpty ? "" : grams[$0]),\($1)" }
    }

    func setDensity(_ food: String, _ row: String) {
        densities.removeAll { $0.hasPrefix("\(food),") }
        densities.append("\(food),\(row)")
    }

    func describe(
        _ id: String, name: String? = nil, version: String = "1", licence: String = "CC0 1.0", files: [String: Data] = [:]
    ) throws {
        for (path, content) in files { try content.write(to: data.appending(path: path)) }
        let described = files.sorted { $0.key < $1.key }.map { path, content in
            ["path": path, "bytes": content.count, "sha256": content.sha256] as [String: Any]
        }
        let description: [String: Any] = [
            "id": id, "name": name ?? id.uppercased(), "version": version, "source": "https://example.org", "files": described,
            "licence": licence, "attribution": "The \(id) people", "samples": 0, "classes": "classes.txt",
        ]
        try FileManager.default.createDirectory(at: descriptions.appending(path: id), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: description).write(to: descriptions.appending(path: "\(id)/dataset.json"))
    }

    /// A workbook, CoFID's unless named, with `codes` in the first column of the sheet its records are in and `others` in the second.
    func addWorkbook(codes: [String], others: [String], as id: String = "cofid", sheet: String = "1.3 Proximates") throws {
        let parts = folder.url.appending(path: "workbook")
        func write(_ xml: String, _ path: String) throws {
            let file = parts.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(xml.utf8).write(to: file)
        }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        try write("""
            <workbook xmlns="\(main)" xmlns:r="\(relations)"><sheets><sheet name="1.1 Notes" sheetId="1" r:id="rId1"/>\
            <sheet name="\(sheet)" sheetId="2" r:id="rId7"/></sheets></workbook>
            """, "xl/workbook.xml")
        try write("""
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId7" Target="worksheets/sheet2.xml"/></Relationships>
            """, "xl/_rels/workbook.xml.rels")
        try write("<worksheet xmlns=\"\(main)\"/>", "xl/worksheets/sheet1.xml")
        let strings = codes + others
        try write("<sst xmlns=\"\(main)\">" + strings.map { "<si><t>\($0)</t></si>" }.joined() + "</sst>", "xl/sharedStrings.xml")
        let rows = codes.indices.map { row in
            let other = row < others.count ? "<c r=\"B\(row + 1)\" t=\"s\"><v>\(codes.count + row)</v></c>" : ""
            return "<row r=\"\(row + 1)\"><c r=\"A\(row + 1)\" t=\"s\"><v>\(row)</v></c>\(other)</row>"
        }
        try write("<worksheet xmlns=\"\(main)\"><sheetData>\(rows.joined())</sheetData></worksheet>", "xl/worksheets/sheet2.xml")
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", "../\(id).xlsx", "."]
        zip.currentDirectoryURL = parts
        try zip.run()
        zip.waitUntilExit()
        let files = try ["\(id).xlsx": Data(contentsOf: folder.url.appending(path: "\(id).xlsx"))]
        if id == "cofid" {
            try describe(id, name: "CoFID", version: "2021", licence: "OGL v3", files: files)
        } else {
            try describe(id, files: files)
        }
    }

    /// A calibration file whose every lineage member is there. Each factor is a food, a method, its value and the density of the fit.
    static func calibration(_ factors: [(food: String, key: String, factor: Double, density: Double)] = []) -> [String: Any] {
        [
            "format": 1, "food_list_version": FoodList.version,
            "lineage": ["code_commit": "abc", "datasets": ["nutrition5k"], "samples_sha256": "123", "split_seed": 7, "estimator_commit": "def"],
            "licence": ["sources": [], "strictest": []],
            "factors": factors.map { [
                "food": $0.food, "key": $0.key, "factor": $0.factor, "status": "calibrated", "samples": 12, "standard_error": 0.1,
                "datasets": ["corpus"], "device_verified": true, "density": $0.density,
            ] },
        ]
    }

    func build() throws -> FoodDatabaseBuild {
        let headers = [
            "composition": "food,grams,dataset,record,form,convention,energy_kj,carbohydrate_g,protein_g,fat_g,fibre_g,starch_g,disaccharides_g,monosaccharides_g",
            "densities": "food,density,grams,millilitres,dataset,record", "servings": "food,unit,plural,grams_per_unit,step,dataset,record",
        ]
        for (name, rows) in ["composition": composition, "densities": densities, "servings": servings] {
            let columns = headers[name, default: ""].count { $0 == "," }
            let lines = rows.map { $0 + String(repeating: ",", count: columns - $0.count { $0 == "," }) }
            try Data(([headers[name, default: ""]] + lines).joined(separator: "\n").appending("\n").utf8)
                .write(to: sources.appending(path: "\(name).csv"))
        }
        let calibrationFile = folder.url.appending(path: "calibration.json")
        if let calibration { try JSONSerialization.data(withJSONObject: calibration).write(to: calibrationFile) }
        return try FoodDatabaseBuild(
            sources: sources, calibration: calibration == nil ? nil : calibrationFile, datasets: Datasets(descriptions: descriptions, data: data)
        )
    }

    /// What a build's table of checks lists for one of them.
    func found(_ check: String, by build: FoodDatabaseBuild) -> String? {
        build.report.tables.first { $0.title == "checks" }?.rows.first { $0[0].text == check }?.last?.text
    }
}
