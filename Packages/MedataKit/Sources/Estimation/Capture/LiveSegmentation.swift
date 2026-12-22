/// What one run of the live segmenter found (1.5, 2.1): the highest-scoring class at each pixel, as
/// step 1 of `FoodFinder` gives it. The merging steps are left out: the live view needs only where
/// food is, several times a second.
public enum LiveSegmentation {
    /// The mask of the run, or nil where no pixel is food area.
    public static func food(in scores: ClassScores) -> FoodMask? {
        let mask = FoodFinder.classPerPixel(scores)
        return mask.classes.contains { FoodList.isFoodArea(Int($0)) } ? mask : nil
    }
}
