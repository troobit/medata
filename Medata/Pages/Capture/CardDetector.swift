import CoreGraphics
import Estimation
import Vision

/// Finds the card in a frame with the system's rectangle detector (estimation design, The card).
/// It is here, beside `CaptureSession`, because it uses Vision. Which quadrilateral is the card is
/// `CardFilter`'s choice, and whether it is a valid card is `CardPose`'s.
nonisolated enum CardDetector {
    /// The card's corners in the image's pixels, in order round its outline; nothing where none is found.
    static func detect(in image: CGImage) -> CardCorners? {
        let request = VNDetectRectanglesRequest()
        // Vision's ratio is the shorter side over the longer: an ID-1 card's is 0.63.
        request.minimumAspectRatio = 0.55
        request.maximumAspectRatio = 0.72
        request.minimumSize = 0.04
        request.maximumObservations = 8
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil, let found = request.results else { return nil }
        let (width, height) = (Double(image.width), Double(image.height))
        // Vision's positions are in the unit square from the bottom-left corner.
        let candidates = found.map { rectangle in
            let corners = [rectangle.topLeft, rectangle.topRight, rectangle.bottomRight, rectangle.bottomLeft]
            return CardCandidate(
                corners: CardCorners(points: corners.map { PixelPoint(x: Double($0.x) * width, y: (1 - Double($0.y)) * height) }),
                confidence: Double(rectangle.confidence)
            )
        }
        return CardFilter.best(candidates, frameWidth: width)
    }
}
