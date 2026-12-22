/// The segmenter's preprocessing (estimation design, Segmenter): scale the photo to fit the side
/// with its aspect kept, bilinear; place it at the top-left; subtract the mean and divide by the
/// deviation per channel; fill the rest with the value black takes after that.
public enum Letterbox {
    public static let mean: [Float] = [0.485, 0.456, 0.406]
    public static let deviation: [Float] = [0.229, 0.224, 0.225]

    /// The photo's part of a square of `side`: the longer edge takes the whole side.
    public static func content(of photo: PixelSize, side: Int) -> PixelSize {
        let longer = Double(max(photo.width, photo.height))
        func scaled(_ length: Int) -> Int {
            min(side, max(1, Int((Double(length) * Double(side) / longer).rounded())))
        }
        return PixelSize(width: scaled(photo.width), height: scaled(photo.height))
    }

    public static func make(_ photo: DecodedPhoto, side: Int) -> LetterboxedImage {
        let content = content(of: photo.size, side: side)
        var values = [Float](repeating: 0, count: 3 * side * side)
        for channel in 0..<3 {
            let black = (0 - mean[channel]) / deviation[channel]
            for index in 0..<(side * side) {
                values[channel * side * side + index] = black
            }
        }

        // Each output pixel's centre is mapped to the photo and read from the four pixels round it.
        let (source, width, height) = (photo.rgb, photo.size.width, photo.size.height)
        let columns = (0..<content.width).map { Sample(at: $0, of: content.width, in: width) }
        for y in 0..<content.height {
            let row = Sample(at: y, of: content.height, in: height)
            for x in 0..<content.width {
                let column = columns[x]
                for channel in 0..<3 {
                    func pixel(_ px: Int, _ py: Int) -> Float { Float(source[(py * width + px) * 3 + channel]) }
                    let upper = pixel(column.low, row.low) * (1 - column.fraction) + pixel(column.high, row.low) * column.fraction
                    let lower = pixel(column.low, row.high) * (1 - column.fraction) + pixel(column.high, row.high) * column.fraction
                    let value = (upper * (1 - row.fraction) + lower * row.fraction) / 255
                    values[(channel * side + y) * side + x] = (value - mean[channel]) / deviation[channel]
                }
            }
        }
        return LetterboxedImage(side: side, content: content, photo: photo.size, values: values)
    }
}

/// Where one output pixel reads along one axis of the source: two neighbours and the weight of the second.
struct Sample {
    let low: Int
    let high: Int
    let fraction: Float

    /// For output index `index` of `count`, in a source of `length`. Positions past either end repeat the edge.
    init(at index: Int, of count: Int, in length: Int) {
        let position = (Double(index) + 0.5) * Double(length) / Double(count) - 0.5
        let clamped = min(Double(length - 1), max(0, position))
        low = Int(clamped.rounded(.down))
        high = min(length - 1, low + 1)
        fraction = Float(clamped - Double(low))
    }
}
