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
        #expect(database.food("white_bread")?.serving == Serving(unit: "slice", plural: "slices", gramsPerUnit: 36, step: 0.5, source: "Tables 1, Bread"))
        #expect(database.food("white_bread")?.usual == nil)
        #expect(database.food("wine")?.serving == nil)
    }

    @Test func aRowCanHoldAUsualServingWithAUnitOrAlone() throws {
        fixture.servings = ["white_rice,spoon,spoons,50,1,tables,Rice,173,tables,Rice eaten", "pasta,,,,,,,199,tables,Pasta eaten"]
        let database = try fixture.build().database
        #expect(database.food("white_rice")?.serving?.source == "Tables 1, Rice")
        #expect(database.food("white_rice")?.usual == Sourced(value: 173, source: "Tables 1, Rice eaten"))
        #expect(database.food("pasta")?.usual == Sourced(value: 199, source: "Tables 1, Pasta eaten"))
        #expect(database.food("pasta")?.serving == nil)
    }

    @Test func aFurtherFoodCanHaveAServingAndAnUnknownOneIsRefused() throws {
        fixture.servings = ["cofid_15_1,naan,naans,160,0.5,tables,Naan"]
        #expect(try furtherBuild().database.food("cofid_15_1")?.serving?.gramsPerUnit == 160)
        fixture.servings.append("cofid_99_1,naan,naans,160,0.5,tables,Naan")
        #expect(throws: Refusal("servings.csv: the database has no cofid_99_1")) { try furtherBuild() }
    }

    @Test(arguments: [
        ("pasta,spoon,spoons,50,1,tables,", "pasta has no record"), ("pasta,,,,,,,199,tables,", "pasta has no usual_record"),
        ("pasta,spoon,spoons,50,1,,Pasta", "pasta has no dataset"), ("pasta,,spoons,50,1,tables,Pasta", "pasta has no unit"),
        ("pasta,spoon,spoons,50,,tables,Pasta", "pasta has no step"), ("pasta,spoon,spoons,,1,tables,Pasta", "pasta: grams_per_unit is not a weight"),
        ("pasta,,,,,,,0,tables,Pasta", "pasta: usual_grams is not a weight"), ("pasta", "pasta has neither a unit nor a usual serving"),
        ("pasta,spoon,spoons,50,1,usda_fdc,SR Legacy 20", "pasta: grams_per_unit is read from FoodData Central's file"),
    ])
    func aServingWithoutItsWeightOrItsRecordIsRefused(row: String, reason: String) {
        fixture.servings = [row]
        #expect(throws: Refusal("servings.csv: \(reason)")) { try fixture.build() }
    }

    @Test func twoRowsForOneFoodAreRefused() {
        fixture.servings.append("white_rice,,,,,,,173,tables,Rice eaten")
        #expect(throws: Refusal("servings.csv: more than one row for white_rice")) { try fixture.build() }
    }

    @Test func aServingOfFoodDataCentralTakesItsWeightFromTheFile() throws {
        fixture.servings = ["pasta,tomato,tomatoes,,0.5,usda_fdc,\"SR Legacy 20, medium, whole\",,usda_fdc,\"Foundation Foods 30, cup\""]
        try fixture.describe("usda_fdc")
        #expect(throws: Refusal("usda_fdc: servings.csv needs its files, ")) { try fixture.build() }

        let cup = #"{"amount": 0.5, "gramWeight": 60, "modifier": "", "measureUnit": {"name": "cup"}}"#
        let medium = #"{"amount": 2, "gramWeight": 246, "modifier": "medium, whole"}"#
        try fixture.describe("usda_fdc", name: "USDA FoodData Central", files: [
            "foundation.json": Data(#"{"FoundationFoods": [{"ndbNumber": 30, "foodPortions": [\#(cup)]}]}"#.utf8),
            "legacy.json": Data(#"{"SRLegacyFoods": [{"ndbNumber": 20, "foodPortions": [\#(medium)]}]}"#.utf8),
        ])
        let build = try fixture.build()
        let tomato = Serving(unit: "tomato", plural: "tomatoes", gramsPerUnit: 123, step: 0.5, source: "USDA SR Legacy, 20, medium, whole")
        #expect(build.database.food("pasta")?.serving == tomato)
        #expect(build.database.food("pasta")?.usual == Sourced(value: 120, source: "USDA Foundation Foods, 30, cup"))
        #expect(fixture.found("records the dataset does not hold", by: build) == "")

        for record in ["SR Legacy 21, medium, whole", "SR Legacy 20, small", "SR Legacy 20"] {
            fixture.servings = ["pasta,tomato,tomatoes,,0.5,usda_fdc,\"\(record)\""]
            #expect(throws: Refusal("servings.csv: usda_fdc has no \(record)")) { try fixture.build() }
        }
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

    // MARK: Further foods (estimation 5.3, 5.5)

    /// CoFID's rows as the sheet holds them: a number, or text after an apostrophe.
    private static let rows = [
        ["A": "'Food Code", "B": "'Food Name", "D": "'Group"],
        cofid("15-1", "Bread,  naan", "AF", carbohydrate: "50.199999999999996"),
        cofid("15-2", "Bread, rye", "AF", fat: "'Tr", fibre: nil),
        cofid("15-3", "Bread mix", "AF"), cofid("15-4", "Flour, bread", "AA"), cofid("15-5", "Porridge", "A", fibre: "'N"),
        cofid("17-1", "apple juice", "PE"), cofid("17-2", "Apple juice, mystery", "PE", carbohydrate: "'N"),
    ]

    private static func cofid(
        _ code: String, _ name: String, _ group: String, carbohydrate: String = "10", fat: String = "1.5", fibre: String? = "'2.5",
        alcohol: String? = nil
    ) -> [String: String] {
        var cells = ["A": "'" + code, "B": "'" + name, "C": "'as sold", "D": "'" + group, "J": "'7.8", "K": fat, "L": carbohydrate, "M": "9", "N": "1206"]
        cells["Z"] = fibre
        cells["X"] = alcohol
        return cells
    }

    /// Breads take the middle of three densities, juice a density of its own, and mixes and flours are left out.
    private func furtherBuild(_ rows: [[String: String]] = rows, groups: [String]? = nil) throws -> FoodDatabaseBuild {
        fixture.setDensity("white_bread", "0.4,,,tables,a cup")
        fixture.setDensity("wholemeal_bread", "0.38,,,tables,a cup")
        fixture.setDensity("flatbread", "0.6,,,tables,a cup")
        fixture.groups = groups ?? [
            ",mix;flour,left out,,,,,,,not eaten as it is", "PE,,liquid,,,104,100,tables,juice,", "AF,,solid,flatbread white_bread wholemeal_bread",
            "A,porridge,solid,white_bread wholemeal_bread", "A,,solid,pasta",
        ]
        try fixture.addWorkbook(rows)
        return try fixture.build()
    }

    private func further(_ build: FoodDatabaseBuild) -> [Food] {
        Array(build.database.foods.dropFirst(FoodList.foods.count))
    }

    @Test func furtherFoodsFollowTheListsByNameWithTheirRecordsOwnValues() throws {
        let build = try furtherBuild()
        #expect(try FoodDatabase.load(build.file) == build.database)
        #expect(build.database.foods.prefix(FoodList.foods.count).map(\.id) == FoodList.foods.map(\.key))
        #expect(further(build).map(\.name) == ["apple juice", "Bread, naan", "Bread, rye", "Porridge"])
        #expect(further(build).map(\.id) == ["cofid_17_1", "cofid_15_1", "cofid_15_2", "cofid_15_5"])
        func value(_ value: Double) -> Sourced<Double> { Sourced(value: value, source: "CoFID 2021, 15-1") }
        #expect(further(build)[1] == Food(
            id: "cofid_15_1", name: "Bread, naan", kind: .solid,
            density: Sourced(value: 0.4, source: "middle density of White bread, Wholemeal bread, Flatbread"),
            energy: value(1206), carbohydrate: value(50.2), protein: value(7.8), fat: value(1.5), fibre: value(2.5), serving: nil,
            usual: nil, calibration: [:]
        ))
        // `Tr` is 0. A cell that is empty or holds `N` is no value.
        #expect(further(build)[2].fat.value == 0 && further(build)[2].fibre == nil && further(build)[3].fibre == nil)
        #expect(try furtherBuild().file == build.file)
    }

    /// A trace is 0. Only that of a drink that holds alcohol is marked, since the lookup does not answer from it (lookup 2.8, 2.9).
    @Test func aDrinkWithAlcoholHoldsItAndItsTraceOfCarbohydrateIsMarked() throws {
        fixture.setComposition("beer", ["cofid,17-5,as sold,monosaccharide,1,2.2,1,1,1"])
        fixture.setComposition("wine", ["cofid,17-6,as sold,monosaccharide,1,0,1,1,1"])
        let build = try furtherBuild([
            Self.cofid("17-5", "Beer, bitter", "PE", carbohydrate: "2.2", alcohol: "2.9"),
            Self.cofid("17-6", "Wine, dry", "PE", carbohydrate: "'Tr", alcohol: "9.1"),
            Self.cofid("17-749", "Lager, standard", "PE", carbohydrate: "'Tr", alcohol: "3.2"),
            Self.cofid("17-3", "Cider", "PE", carbohydrate: "2.6", alcohol: "3.8"),
            Self.cofid("17-4", "Shandy", "PE", alcohol: "'Tr"), Self.cofid("17-7", "Squash", "PE", alcohol: "'N"),
            Self.cofid("17-8", "Spirit, mystery", "PE", carbohydrate: "'N", alcohol: "31.7"),
            Self.cofid("18-1", "Cheddar", "A", carbohydrate: "'Tr", alcohol: "0"), Self.cofid("18-2", "Ham, boiled", "A", carbohydrate: "0.0"),
        ])
        let foods = build.database
        #expect(foods.food("cofid_17_749")?.carbohydrate == Sourced(value: 0, source: "CoFID 2021, 17-749", trace: true))
        #expect(foods.food("cofid_17_749")?.alcohol == Sourced(value: 3.2, source: "CoFID 2021, 17-749"))
        #expect(foods.food("cofid_17_3")?.alcohol?.value == 3.8 && foods.food("cofid_17_3")?.carbohydrate.trace == nil)
        for id in ["cofid_17_4", "cofid_17_7", "cofid_18_1", "cofid_18_2"] {
            #expect(try #require(foods.food(id)).alcohol == nil && foods.food(id)?.carbohydrate.trace == nil, "\(id)")
        }
        #expect(foods.food("cofid_18_1")?.carbohydrate.value == 0)
        #expect(foods.food("cofid_17_8") == nil)
        // The list's own drinks take both from the record their carbohydrate is from.
        #expect(foods.food("beer")?.alcohol == Sourced(value: 2.9, source: "CoFID 2021, 17-5") && foods.food("beer")?.carbohydrate.trace == nil)
        #expect(foods.food("wine")?.carbohydrate == Sourced(value: 0, source: "CoFID 2021, 17-6", trace: true))
        #expect(fixture.found("carbohydrate a trace, in a drink with alcohol", by: build) == "wine, cofid_17_749")
        #expect(!String(decoding: build.file, as: UTF8.self).contains("\"trace\" : false"))
    }

    @Test func theFirstRowThatFitsGivesTheKindAndTheDensity() throws {
        let foods = try furtherBuild()
        #expect(foods.database.food("cofid_17_1")?.kind == .liquid)
        #expect(foods.database.food("cofid_17_1")?.density == Sourced(value: 1.04, source: "Tables 1, juice"))
        // An even number of foods gives the mean of the two in the middle.
        #expect(foods.database.food("cofid_15_5")?.density == Sourced(value: 0.39, source: "middle density of White bread, Wholemeal bread"))
        // A phrase is whole words side by side, in a row's group and those beneath it.
        let others = try furtherBuild(groups: ["PE,,left out", "A,rea;naan rye;bread rye,solid,pasta", "A,,left out"])
        #expect(further(others).map(\.name) == ["Bread, rye"])
        #expect(further(others)[0].density.source == "density of Pasta")
    }

    @Test func whatEachGroupGaveAndLeftOutIsPrinted() throws {
        let table = try #require(try furtherBuild().report.tables.first { $0.title == "further foods" })
        #expect(table.rows.map { $0.map(\.text) } == [["A", "1", "0"], ["AA", "0", "1"], ["AF", "2", "1"], ["PE", "1", "1"], ["all", "4", "3"]])
    }

    @Test func aRecordThatIsAFoodOfTheListIsLeftOutAndOneMixedIntoAFoodIsNot() throws {
        fixture.setComposition("flatbread", ["cofid,15-1,as sold,monosaccharide,1,1,1,1,1"])
        fixture.setComposition("cereal", ["cofid,15-5,as sold,monosaccharide,1,1,1,1,1", "cofid,90-1,as sold,monosaccharide,1,1,1,1,1"], grams: ["50", "50"])
        // CoFID gives one code to two foods, and the list's is the first.
        let build = try furtherBuild(Self.rows + [Self.cofid("15-1", "Watercress", "A")])
        #expect(further(build).map(\.name) == ["apple juice", "Bread, rye", "Porridge", "Watercress"])
        #expect(build.database.food("cofid_15_1")?.name == "Watercress")
    }

    @Test func groupsThatCannotBeBuiltFail() throws {
        #expect(throws: Refusal("groups.csv: no row for PE, apple juice")) { try furtherBuild(groups: ["A,,left out"]) }
        #expect(throws: Refusal("groups.csv: more than one food is bread, rye")) {
            try furtherBuild(Self.rows + [Self.cofid("15-9", "Bread, Rye", "AF")])
        }
        #expect(throws: Refusal("groups.csv: more than one food is cofid_15_2")) {
            try furtherBuild(Self.rows + [Self.cofid("15-2", "Bread, oat", "AF")])
        }
        #expect(throws: Refusal("groups.csv: its foods are not the food list's: not in the list: naan")) { try furtherBuild(groups: [",,solid,pasta naan"]) }
        for row in ["A,,solid", "A,,liqid,water", "A,,solid,pasta,0.5,,,tables,a cup", "A,,solid,,0.5"] {
            #expect(throws: Refusal("groups.csv: A : neither left out nor a kind with one density")) { try furtherBuild(groups: [row]) }
        }
    }

    @Test func groupsWithNoWorkbookToReadFail() throws {
        fixture.groups = [",,solid,pasta"]
        #expect(throws: Refusal("cofid: groups.csv needs its workbook, ")) { try fixture.build() }
    }

    // MARK: The committed tables

    /// The food list's foods from `Tools/food_db/sources`. The further foods need CoFID's workbook, a serving
    /// of FoodData Central its file, and the rest no dataset.
    private func committed() throws -> FoodDatabaseBuild {
        let sources = fixture.data.appending(path: "sources")
        try FileManager.default.copyItem(at: Datasets.tools.appending(path: "food_db/sources"), to: sources)
        let groups = sources.appending(path: "groups.csv")
        try Data(String(contentsOf: groups, encoding: .utf8).prefix { $0 != "\n" }.utf8).write(to: groups)
        let servings = sources.appending(path: "servings.csv")
        let rows = try String(contentsOf: servings, encoding: .utf8).split(separator: "\n")
        try Data(rows.filter { !$0.hasPrefix("cofid_") && !$0.contains("usda_fdc") }.joined(separator: "\n").utf8).write(to: servings)
        return try FoodDatabaseBuild(sources: sources, calibration: nil, datasets: Datasets(data: fixture.data.appending(path: "none")))
    }

    private static let cofidIsHere = FileManager.default.fileExists(atPath: Datasets().data.appending(path: "cofid/cofid2021.xlsx").path())

    @Test(.enabled(if: cofidIsHere, "CoFID's workbook is not on this Mac"))
    func theCommittedGroupsLeaveOutWhatIsNotEatenAsItsRecordDescribesIt() throws {
        let build = try FoodDatabaseBuild(sources: Datasets.tools.appending(path: "food_db/sources"), calibration: nil, datasets: Datasets())
        let database = try FoodDatabase.load(build.file)
        #expect((1900...2300).contains(further(build).count))
        for kept in [
            "Apricots, dried", "Oysters, raw", "Butter, salted", "Jam, stone fruit", "Bread, naan, retail", "Watercress, raw", "Tomato ketchup",
            "Fruit gums/jellies", "Almonds, toasted", "Porridge, made with water",
        ] { #expect(database.foods.contains { $0.name == kept }, "\(kept)") }
        for leftOut in [
            "Beef, mince, raw", "Cod, flesh only, raw", "Eggs, chicken, whole, raw", "Flour, rye", "Pasta, white, dried, raw", "Salt",
            "Lentils, red, split, dried, raw", "Cocoa powder", "Milk, human, mature", "Stock cubes, beef", "Aubergine, flesh and skin, roasted in rapeseed oil",
        ] { #expect(!database.foods.contains { $0.name == leftOut }, "\(leftOut)") }
        #expect(!further(build).contains { $0.name.contains("weighed with") })
        // A dry cereal is not measured with the milk of the list's cereal.
        let cornflakes = try #require(database.foods.first { $0.name == "Breakfast cereal, cornflakes, fortified" })
        #expect(cornflakes.density == Sourced(
            value: 0.117, source: "FAO/INFOODS Density Database v2.0 (2012), Breakfast cereal, cornflakes (dry cereal)"
        ))
        #expect(database.foods.first { $0.name == "Soup, minestrone, homemade" }?.kind == .liquid)
        #expect(fixture.found("records the dataset does not hold", by: build) == "")
        let traces = database.foods.filter { $0.carbohydrate.trace == true }
        #expect(traces.contains { $0.name == "Lager, standard" && $0.alcohol?.value == 3.2 })
        #expect(traces.allSatisfy { $0.kind == .liquid && $0.carbohydrate.value == 0 && $0.alcohol != nil })
        #expect(fixture.found("carbohydrate a trace, in a drink with alcohol", by: build)?.split(separator: ", ").count == traces.count)
        #expect(database.food("tomato")?.serving?.gramsPerUnit == 123)
        #expect(database.food("tomato")?.serving?.source == "USDA SR Legacy, 11529, medium whole (2-3/5\" dia)")
    }

    @Test func theCommittedTablesGiveAFoodDatabaseThatLoads() throws {
        let database = try FoodDatabase.load(committed().file)
        #expect(database.foods.map(\.id) == FoodList.foods.map(\.key))
        for food in database.foods {
            #expect(food.density.value > 0)
            for value in try [food.energy, food.carbohydrate, food.protein, food.fat, #require(food.fibre)] {
                #expect(value.source.wholeMatch(of: /(CoFID 2021|Australian Food Composition Database Release 3|USDA SR Legacy), .+/) != nil, "\(food.id): \(value.source)")
            }
            #expect(food.serving == nil || food.kind == .solid || food.id == "milk", "\(food.id)")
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
    var groups: [String] = []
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
        try addWorkbook(codes.enumerated().map { row, code in
            row < others.count ? ["A": "'" + code, "B": "'" + others[row]] : ["A": "'" + code]
        }, as: id, sheet: sheet)
    }

    /// A workbook of rows of cells by their columns' letters: a number, or text after an apostrophe, which the file shares.
    func addWorkbook(_ rows: [[String: String]], as id: String = "cofid", sheet: String = "1.3 Proximates") throws {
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
        var strings: [String] = []
        let written = rows.enumerated().map { row, cells in
            "<row r=\"\(row + 1)\">" + cells.sorted { $0.key < $1.key }.map { column, value in
                guard value.hasPrefix("'") else { return "<c r=\"\(column)\(row + 1)\"><v>\(value)</v></c>" }
                strings.append(String(value.dropFirst()))
                return "<c r=\"\(column)\(row + 1)\" t=\"s\"><v>\(strings.count - 1)</v></c>"
            }.joined() + "</row>"
        }
        try write("<sst xmlns=\"\(main)\">" + strings.map { "<si><t>\($0)</t></si>" }.joined() + "</sst>", "xl/sharedStrings.xml")
        try write("<worksheet xmlns=\"\(main)\"><sheetData>\(written.joined())</sheetData></worksheet>", "xl/worksheets/sheet2.xml")
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", "../\(id).xlsx", "."]
        zip.currentDirectoryURL = parts
        try zip.start()()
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
            "densities": "food,density,grams,millilitres,dataset,record", 
            "servings": "food,unit,plural,grams_per_unit,step,dataset,record,usual_grams,usual_dataset,usual_record",
            "groups": "group,words,kind,like,density,grams,millilitres,dataset,record,note",
        ]
        for (name, rows) in ["composition": composition, "densities": densities, "servings": servings, "groups": groups] {
            let columns = headers[name, default: ""].count { $0 == "," }
            let lines = rows.map { row in
                // A comma between quotation marks divides no cells.
                let commas = row.replacing(/"[^"]*"/, with: "").count { $0 == "," }
                return row + String(repeating: ",", count: columns - commas)
            }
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
