import Estimation
import SwiftUI
import Tokens
import UIKit

/// The outlines of a meal's foods, traced once from the mask its volumes were measured from
/// (estimation 3.9, 9.2). A food with no volume and unsupported liquid have none.
nonisolated struct PhotoOutlines: Sendable {
    struct Food: Sendable {
        let number: Int
        /// The food's class in the mask; nil for one a remote model added.
        let classIndex: Int?
        let areas: [FoodArea]
    }

    var foods: [Food] = []
    var mask: FoodMask?
    var photo = PixelSize(width: 1, height: 1)

    init() {}

    /// With no mask the photo shows without outlines (8.4).
    init(estimate: Estimate) {
        photo = estimate.photoSize
        guard estimate.top.size.count > 0 else { return }
        mask = estimate.top
        foods = estimate.foods.compactMap { food in
            guard food.volume != nil else { return nil }
            let index = food.food.flatMap(FoodList.index) ?? FoodList.unknownFood
            return Food(number: food.number, classIndex: index, areas: Outlines.areas(of: index, in: estimate.top))
        }
    }

    /// The numbered food whose area holds a point of the photo, in photo pixels.
    func food(at point: CGPoint) -> Int? {
        guard let mask else { return nil }
        let (x, y) = (Int(point.x / mask.scale), Int(point.y / mask.scale))
        guard x >= 0, y >= 0, x < mask.size.width, y < mask.size.height else { return nil }
        let index = mask.classIndex(x: x, y: y)
        return foods.first { $0.classIndex == index }?.number
    }
}

/// The top-down photo with each food outlined, not filled, and numbered to match its row
/// (estimation 9.2, 9.3). Tapping an area selects its food and dims the rest; tapping elsewhere
/// clears the selection. With no photo it shows a placeholder, and neither blocks anything (8.4).
struct OutlinedPhoto: View {
    let image: UIImage?
    let outlines: PhotoOutlines
    /// How the sensor-orientation photo is turned to be shown upright.
    let orientation: Estimation.Orientation
    let rows: [MealState.Row]
    @Binding var selection: Int?
    /// The size the photo is drawn at.
    @State private var drawn = CGSize(width: 1, height: 1)

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay {
                        Canvas { context, size in draw(in: &context, size: size) }
                            .allowsHitTesting(false)
                    }
                    .onGeometryChange(for: CGSize.self, of: \.size) { drawn = $0 }
                    .contentShape(.rect)
                    .onTapGesture { location in selection = outlines.food(at: photoPoint(location, in: drawn)) }
                    .clipShape(.rect(cornerRadius: Spacing.s))
                    .accessibilityElement()
                    .accessibilityIdentifier("OutlinedPhoto")
                    .accessibilityValue(value)
            } else {
                Image(systemName: "photo")
                    .font(.largeNumber)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.surfaceElevated, in: .rect(cornerRadius: Spacing.s))
                    .accessibilityIdentifier("PhotoPlaceholder")
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// What is drawn, for a reader that cannot see it: the outlined foods and the one selected.
    private var value: String {
        let numbers = (outlines.foods.filter { !$0.areas.isEmpty }.map(\.number) + rows.filter { $0.outline != nil }.map(\.number))
            .map(String.init).joined(separator: " ")
        return "outlined \(numbers.isEmpty ? "none" : numbers), selected \(selection.map(String.init) ?? "none")"
    }

    // MARK: drawing

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        var paths: [(number: Int, path: Path, badge: CGPoint?)] = []
        for food in outlines.foods {
            for area in food.areas {
                paths.append((food.number, path(area.path, in: size), place(area.badge, in: size)))
            }
        }
        // A food a remote model added draws the outline its correction holds, in the photo's unit square.
        for row in rows {
            guard let outline = row.outline, outline.count >= 3 else { continue }
            let (width, height) = (Double(outlines.photo.width), Double(outlines.photo.height))
            let points = outline.map { PixelPoint(x: $0.x * width, y: $0.y * height) }
            let centre = PixelPoint(x: points.map(\.x).reduce(0, +) / Double(points.count), y: points.map(\.y).reduce(0, +) / Double(points.count))
            paths.append((row.number, path(points, in: size), place(centre, in: size)))
        }
        if let selection {
            // The selected food's areas stay clear; a dimming layer covers the rest.
            var rest = Path(CGRect(origin: .zero, size: size))
            for item in paths where item.number == selection { rest.addPath(item.path) }
            context.fill(rest, with: .color(.captureScrim), style: FillStyle(eoFill: true))
        }
        for item in paths {
            let removed = rows.first { $0.number == item.number }?.removed ?? false
            context.opacity = removed ? 0.4 : 1
            context.stroke(item.path, with: .color(.captureChromeText), lineWidth: 2)
            if let badge = item.badge {
                let disc = CGRect(x: badge.x - Spacing.s, y: badge.y - Spacing.s, width: Spacing.m, height: Spacing.m)
                context.fill(Path(ellipseIn: disc), with: .color(.captureChromeText))
                context.draw(Text("\(item.number)").font(.badgeDigit).foregroundStyle(Color.captureBackground), at: badge)
            }
        }
    }

    private func path(_ points: [PixelPoint], in size: CGSize) -> Path {
        var path = Path()
        path.addLines(points.map { place($0, in: size) })
        path.closeSubpath()
        return path
    }

    // MARK: the turn

    private var turned: Bool { orientation == .right || orientation == .left }

    /// The size of a photo pixel as drawn.
    private func scale(in size: CGSize) -> Double {
        size.width / Double(turned ? outlines.photo.height : outlines.photo.width)
    }

    /// A point of the photo, in its own pixels, as it is drawn.
    private func place(_ point: PixelPoint, in size: CGSize) -> CGPoint {
        let (width, height) = (Double(outlines.photo.width), Double(outlines.photo.height))
        let upright: (x: Double, y: Double) = switch orientation {
        case .up: (point.x, point.y)
        case .right: (height - point.y, point.x)
        case .down: (width - point.x, height - point.y)
        case .left: (point.y, width - point.x)
        }
        let scale = scale(in: size)
        return CGPoint(x: upright.x * scale, y: upright.y * scale)
    }

    /// The photo pixel under a point as drawn.
    private func photoPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let (width, height) = (Double(outlines.photo.width), Double(outlines.photo.height))
        let scale = scale(in: size)
        let (x, y) = (point.x / scale, point.y / scale)
        return switch orientation {
        case .up: CGPoint(x: x, y: y)
        case .right: CGPoint(x: y, y: height - x)
        case .down: CGPoint(x: width - x, y: height - y)
        case .left: CGPoint(x: width - y, y: x)
        }
    }
}

extension UIImage {
    /// A meal's photo, turned as its file records (`PhotoEncoder`).
    convenience init?(mealPhoto data: Data) {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        let orientation: UIImage.Orientation = switch Estimation.Orientation(ofPhoto: data) {
        case .up: .up
        case .right: .right
        case .down: .down
        case .left: .left
        }
        self.init(cgImage: image, scale: 1, orientation: orientation)
    }
}
