import Estimation
import SwiftUI
import Tokens
import UIKit

/// The top-down photo with each food's areas outlined, not filled, and numbered to match its row
/// (estimation 9.2, 9.3; `visual/components.md`, Photo with outlines and numbered badges). Tapping
/// an outlined area selects its food and dims the rest of the photo; tapping elsewhere clears the
/// selection. A food a remote model added is drawn by the outline it gave (12.12). With no photo it
/// shows a placeholder, and with no mask the photo alone (8.4).
struct OutlinedPhoto: View {
    /// Nil where the meal has no photo.
    let photo: UIImage?
    let outlines: PhotoOutlines?
    /// By row number: the outline of each food a model added, in the photo's unit square.
    let added: [Int: [OutlinePoint]]
    /// Drawn dimmed (10.10).
    let removed: Set<Int>
    @Binding var selected: Int?

    var body: some View {
        Group {
            if let photo, let outlines {
                canvas(photo, outlines)
            } else {
                placeholder
            }
        }
        .accessibilityIdentifier("MealPhoto")
    }

    private func canvas(_ photo: UIImage, _ outlines: PhotoOutlines) -> some View {
        GeometryReader { geometry in
            let place = outlines.placement(in: CGRect(origin: .zero, size: geometry.size))
            Canvas { context, _ in
                context.draw(Image(uiImage: photo), in: place.rect)
                if let selected, let areas = outlines.areas[selected] {
                    var scrim = Path(place.rect)
                    for area in areas {
                        scrim.addPath(Self.path(area.path, outlines, place.transform))
                    }
                    context.fill(scrim, with: .color(.captureScrim), style: FillStyle(eoFill: true))
                }
                for (number, areas) in outlines.areas.sorted(by: { $0.key < $1.key }) {
                    let opacity = removed.contains(number) ? 0.4 : 1
                    for area in areas {
                        let path = Self.path(area.path, outlines, place.transform)
                        context.stroke(path, with: .color(Color.captureChromeText.opacity(opacity)), lineWidth: 2)
                        badge(number, at: outlines.photoPoint(area.badge).applying(place.transform), opacity: opacity, in: &context)
                    }
                }
                for (number, outline) in added.sorted(by: { $0.key < $1.key }) {
                    let opacity = removed.contains(number) ? 0.4 : 1
                    let points = outline.map { outlines.photoPoint(unit: $0).applying(place.transform) }
                    var path = Path()
                    path.addLines(points)
                    path.closeSubpath()
                    context.stroke(path, with: .color(Color.captureChromeText.opacity(opacity)), lineWidth: 2)
                    badge(number, at: PhotoOutlines.centre(of: points), opacity: opacity, in: &context)
                }
            }
            .contentShape(.rect)
            .onTapGesture { location in
                let pixel = location.applying(place.transform.inverted())
                selected = outlines.food(at: pixel)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Photo")
        .accessibilityValue(selected.map { "food \($0) selected" } ?? "none selected")
        .accessibilityAddTraits(.isImage)
    }

    private var placeholder: some View {
        Image(systemName: "photo")
            .font(.largeTitle)
            .foregroundStyle(Color.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.surfaceElevated)
            .accessibilityElement()
            .accessibilityLabel("No photo")
            .accessibilityValue("no photo")
    }

    private func badge(_ number: Int, at point: CGPoint, opacity: Double, in context: inout GraphicsContext) {
        let side = Spacing.l - Spacing.xs
        let circle = Path(ellipseIn: CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side))
        context.fill(circle, with: .color(.captureScrim))
        context.stroke(circle, with: .color(Color.captureChromeText.opacity(opacity)), lineWidth: 1)
        let digit = Text("\(number)").font(.badgeDigit.monospacedDigit()).foregroundStyle(Color.captureChromeText.opacity(opacity))
        context.draw(digit, at: point)
    }

    /// A closed outline from mask pixels to the view.
    private static func path(_ points: [PixelPoint], _ outlines: PhotoOutlines, _ transform: CGAffineTransform) -> Path {
        var path = Path()
        path.addLines(points.map { outlines.photoPoint($0).applying(transform) })
        path.closeSubpath()
        return path
    }
}

/// The outlines of a meal's foods on its top-down photo, made once for a page (9.2). Outlines are
/// traced in the mask, in sensor orientation; the photo is drawn upright by its display orientation.
struct PhotoOutlines {
    /// The photo's size in pixels, in sensor orientation.
    let photoSize: PixelSize
    let orientation: Estimation.Orientation
    /// By food number: each of its areas.
    let areas: [Int: [OutlineArea]]
    private let mask: FoodMask?
    /// The food number of each class in the mask.
    private let numbers: [Int: Int]

    /// A food with no volume is not outlined, and unsupported liquid has no food (9.2); a food a remote
    /// model set after a refusal is, as the request numbered it (12.8).
    init(mask: FoodMask?, foods: [EstimatedFood], photoSize: PixelSize, orientation: Estimation.Orientation) {
        var numbers: [Int: Int] = [:]
        for food in foods where food.volume != nil || food.origin == .remote {
            numbers[food.classIndex] = food.number
        }
        var areas: [Int: [OutlineArea]] = [:]
        if let mask {
            for (classIndex, number) in numbers {
                areas[number] = Outlines.areas(of: classIndex, in: mask)
            }
        }
        self.photoSize = photoSize
        self.orientation = orientation
        self.areas = areas
        self.mask = mask
        self.numbers = numbers
    }

    /// The outlined food under a photo pixel, in sensor orientation; nil off every outline.
    func food(at pixel: CGPoint) -> Int? {
        guard let mask, mask.scale > 0 else { return nil }
        let x = Int((pixel.x / mask.scale).rounded(.down)), y = Int((pixel.y / mask.scale).rounded(.down))
        guard x >= 0, y >= 0, x < mask.size.width, y < mask.size.height else { return nil }
        return numbers[mask.classAt(x: x, y: y)]
    }

    /// A point in mask pixels as a photo pixel.
    func photoPoint(_ point: PixelPoint) -> CGPoint {
        let scale = mask?.scale ?? 1
        return CGPoint(x: point.x * scale, y: point.y * scale)
    }

    /// A point in the photo's unit square, in sensor orientation, as a photo pixel.
    func photoPoint(unit point: OutlinePoint) -> CGPoint {
        CGPoint(x: point.x * Double(photoSize.width), y: point.y * Double(photoSize.height))
    }

    /// The outlines of the rows a model added, by number; a removed one is drawn dimmed.
    static func added(_ rows: [MealRow]) -> [Int: [OutlinePoint]] {
        Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.added ? row.outline.map { (row.number, $0) } : nil })
    }

    /// Where an added outline's badge sits: the mean of its points.
    static func centre(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let count = CGFloat(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
    }

    /// Where the upright photo fits in `bounds`, keeping its aspect, and the transform from a photo
    /// pixel in sensor orientation to a point there.
    func placement(in bounds: CGRect) -> (rect: CGRect, transform: CGAffineTransform) {
        let (width, height) = (CGFloat(photoSize.width), CGFloat(photoSize.height))
        let upright: (size: CGSize, turn: CGAffineTransform) = switch orientation {
        case .up: (CGSize(width: width, height: height), .identity)
        case .down: (CGSize(width: width, height: height), CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height))
        case .right: (CGSize(width: height, height: width), CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0))
        case .left: (CGSize(width: height, height: width), CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width))
        }
        guard upright.size.width > 0, upright.size.height > 0 else { return (bounds, .identity) }
        let scale = min(bounds.width / upright.size.width, bounds.height / upright.size.height)
        let size = CGSize(width: upright.size.width * scale, height: upright.size.height * scale)
        let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        let transform = upright.turn
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
        return (CGRect(origin: origin, size: size), transform)
    }

    /// The photo as drawn: decoded, and turned upright by the display orientation.
    static func image(_ data: Data?, orientation: Estimation.Orientation) -> UIImage? {
        data.flatMap { CapturedPhoto.image($0, orientation: orientation) }
    }
}
