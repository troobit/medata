/// The segmenter stub: white rice over a disc at the photo's centre with a radius of 20 % of its
/// width, and background elsewhere (estimation design, Model sources).
public struct StubSegmenter: SegmenterModel {
    public let identity = ModelIdentity.stub
    public let foodListVersion = FoodList.version
    public let inputSide: Int

    /// 641 is the bundled model's side.
    public init(inputSide: Int = 641) {
        self.inputSide = inputSide
    }

    public func scores(for input: LetterboxedImage) async throws -> ClassScores {
        let size = input.content
        let disc = StubDisc(in: size)
        var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let chosen = disc.reach(x: x, y: y) <= 1 ? 0 : FoodList.background
                scores[chosen * size.count + y * size.width + x] = 10
            }
        }
        return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
    }
}
