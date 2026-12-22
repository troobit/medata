import CoreGraphics
import CoreVideo
import Estimation
import Vision

/// Finds a card in a frame with Vision's rectangle detector (estimation design, The card). Vision's
/// aspect ratio is the shorter side over the longer; an ID-1 card's is 0.63. Which quadrilateral is
/// the card is `CardFilter`'s choice; whether it is a whole card lying flat is `CardPose`'s check.
nonisolated enum CardDetector {
    static let minimumAspectRatio: Float = 0.55
    static let maximumAspectRatio: Float = 0.72
    static let minimumSize: Float = 0.04
    static let maximumObservations = 8

    /// The card in a camera frame, in its pixels, as the sensor gives it.
    static func card(in buffer: CVPixelBuffer) -> CardCorners? {
        let size = PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        return card(VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up), size: size)
    }

    /// The card in an image, in its pixels.
    static func card(in image: CGImage) -> CardCorners? {
        card(VNImageRequestHandler(cgImage: image, orientation: .up), size: PixelSize(width: image.width, height: image.height))
    }

    private static func card(_ handler: VNImageRequestHandler, size: PixelSize) -> CardCorners? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = minimumAspectRatio
        request.maximumAspectRatio = maximumAspectRatio
        request.minimumSize = minimumSize
        request.maximumObservations = maximumObservations
        guard (try? handler.perform([request])) != nil else { return nil }
        let found = (request.results ?? []).map { observation in
            FoundQuadrilateral(
                corners: CardCorners(
                    topLeft: pixel(observation.topLeft, size: size), topRight: pixel(observation.topRight, size: size),
                    bottomRight: pixel(observation.bottomRight, size: size), bottomLeft: pixel(observation.bottomLeft, size: size)
                ),
                confidence: observation.confidence
            )
        }
        return CardFilter.card(among: found, frameWidth: size.width)
    }

    /// Vision's normalised point, with its origin at the bottom left, in pixels from the top left.
    private static func pixel(_ point: CGPoint, size: PixelSize) -> PixelPoint {
        PixelPoint(x: Double(point.x) * Double(size.width), y: (1 - Double(point.y)) * Double(size.height))
    }
}
