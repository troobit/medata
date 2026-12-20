import XCTest

/// The colours a glucose value can be drawn in (glucose 9.4). XCUITest reports no colour, so it is
/// read from the element's screenshot.
enum StatusHue: Hashable {
    case red, amber, green
}

extension XCUIElement {
    /// How many strongly coloured pixels of each hue the element's screenshot holds, leaving out
    /// its first `leading` points (a row's symbol). Red and amber are told apart by the ratio of
    /// green to red, which anti-aliasing does not change; grey, white and black are not counted.
    @MainActor
    func statusHues(skippingLeading leading: CGFloat = 0) -> [StatusHue: Int] {
        guard let image = screenshot().image.cgImage, frame.width > 0 else { return [:] }
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let firstColumn = Int((leading * CGFloat(width) / frame.width).rounded(.up))
        var counts: [StatusHue: Int] = [:]
        for row in 0..<height {
            for column in firstColumn..<width {
                let index = (row * width + column) * 4
                if let hue = Self.hue(red: Int(pixels[index]), green: Int(pixels[index + 1]), blue: Int(pixels[index + 2])) {
                    counts[hue, default: 0] += 1
                }
            }
        }
        return counts
    }

    private static func hue(red: Int, green: Int, blue: Int) -> StatusHue? {
        let high = max(red, green, blue)
        guard high > 120, high - min(red, green, blue) > 90 else { return nil }
        if green == high, green > red + 40 {
            return .green
        }
        guard red == high else { return nil }
        let ratio = Double(green) / Double(red)
        if ratio < 0.4 { return .red }
        if ratio > 0.45, ratio < 0.85 { return .amber }
        return nil
    }
}
