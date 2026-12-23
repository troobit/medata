import Foundation

/// The segmenter's input: one square of `side` pixels, three channels of normalised 16-bit floats,
/// with the photo scaled into its top-left part.
public struct LetterboxedImage: Sendable {
    public var side: Int
    /// The photo's part of the square, from its top-left corner.
    public var content: PixelSize
    /// Photo pixels per square pixel: the one scale that maps the square back to the photo.
    public var scale: Double
    /// Channel-major (red, green, blue), then row-major.
    public var values: [Float16]

    public init(side: Int, content: PixelSize, scale: Double, values: [Float16]) {
        self.side = side
        self.content = content
        self.scale = scale
        self.values = values
    }
}

/// The segmenter's preprocessing (estimation design, Segmenter): the photo is scaled to fit the
/// side with its aspect kept, bilinear, and placed at the top-left; each channel has its mean
/// subtracted and is divided by its deviation; the rest is filled with the value black takes after
/// that normalisation.
public enum Letterbox {
    public static let mean = [0.485, 0.456, 0.406]
    public static let deviation = [0.229, 0.224, 0.225]

    /// Black after normalisation, one value a channel.
    public static var padding: [Float16] {
        (0..<3).map { Float16(-mean[$0] / deviation[$0]) }
    }

    public static func make(_ photo: DecodedPhoto, side: Int) -> LetterboxedImage {
        let (content, scale) = PhotoScaling.fit(photo.size, in: PixelSize(width: side, height: side))
        let plane = side * side
        var values = [Float16](repeating: 0, count: 3 * plane)
        for channel in 0..<3 {
            values.replaceSubrange(channel * plane..<(channel + 1) * plane, with: repeatElement(padding[channel], count: plane))
        }
        PhotoScaling.resample(photo, to: content, scale: scale) { x, y, channel, value in
            values[channel * plane + y * side + x] = Float16((value / 255 - mean[channel]) / deviation[channel])
        }
        return LetterboxedImage(side: side, content: content, scale: scale, values: values)
    }
}

/// A photo scaled with its aspect kept into the top-left of a model's input, bilinear. Every model's
/// input is made here.
enum PhotoScaling {
    /// The photo's part of an input of `size`, and photo pixels per input pixel.
    static func fit(_ photo: PixelSize, in size: PixelSize) -> (content: PixelSize, scale: Double) {
        let fit = min(Double(size.width) / Double(photo.width), Double(size.height) / Double(photo.height))
        let content = PixelSize(
            width: min(size.width, max(1, Int((Double(photo.width) * fit).rounded()))),
            height: min(size.height, max(1, Int((Double(photo.height) * fit).rounded())))
        )
        return (content, 1 / fit)
    }

    /// Gives `write` each input pixel's column, row, channel and value from 0 to 255.
    @inline(__always)
    static func resample(_ photo: DecodedPhoto, to content: PixelSize, scale: Double, write: (Int, Int, Int, Double) -> Void) {
        let (width, height) = (photo.size.width, photo.size.height)
        // Each input pixel's centre, taken back to the photo; the four nearest photo pixels.
        let columns = (0..<content.width).map { Sample(index: $0, scale: scale, length: width) }
        for y in 0..<content.height {
            let row = Sample(index: y, scale: scale, length: height)
            for x in 0..<content.width {
                let column = columns[x]
                for channel in 0..<3 {
                    let at = { (px: Int, py: Int) in Double(photo.rgb[(py * width + px) * 3 + channel]) }
                    let top = at(column.low, row.low) * (1 - column.weight) + at(column.high, row.low) * column.weight
                    let bottom = at(column.low, row.high) * (1 - column.weight) + at(column.high, row.high) * column.weight
                    write(x, y, channel, top * (1 - row.weight) + bottom * row.weight)
                }
            }
        }
    }

    /// Where one input pixel's centre falls along one axis of the photo, as the two photo pixels
    /// either side of it and the weight of the second.
    private struct Sample {
        let low: Int
        let high: Int
        let weight: Double

        init(index: Int, scale: Double, length: Int) {
            let position = min(max((Double(index) + 0.5) * scale - 0.5, 0), Double(length - 1))
            low = Int(position)
            high = min(low + 1, length - 1)
            weight = position - Double(low)
        }
    }
}
