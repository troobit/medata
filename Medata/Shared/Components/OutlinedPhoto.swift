import Estimation
import SwiftUI
import Tokens
import UIKit

/// The outlines of a meal's foods, each by itself, traced once from the mask its volumes were measured from
/// (estimation 3.9, 9.2). A food with no volume and unsupported liquid have none.
nonisolated struct PhotoOutlines: Sendable {
    struct Food: Sendable {
        let number: Int
        /// The food's class in the mask.
        let classIndex: Int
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

    /// What the photo draws for the rows the page shows. It traces each merged row, so it is not for every redraw.
    func of(_ shown: [MealState.ShownRow]) -> ShownOutlines {
        ShownOutlines(foods: foods, mask: mask, photo: photo, rows: shown.map(row))
    }

    private func row(_ shown: MealState.ShownRow) -> ShownOutlines.Row {
        let foods = foods.filter { food in shown.parts.contains { $0.number == food.number } }
        let areas = if let mask, foods.count > 1 { Outlines.areas(of: Set(foods.map(\.classIndex)), in: mask) } else { foods.flatMap(\.areas) }
        let polygons = shown.parts.compactMap(polygon)
        var row = ShownOutlines.Row(
            number: shown.number, parts: shown.parts.map(\.number), areas: areas.map { .init(path: Path($0.path), badge: CGPoint($0.badge)) },
            badges: areas.map { CGPoint($0.badge) } + polygons.map(\.area.badge),
            partPaths: foods.flatMap(\.areas).map { Path($0.path) } + polygons.map(\.area.path), polygons: polygons
        )
        // A polygon has no pixels to trace, so its shape is joined to those of the row's other areas.
        if !polygons.isEmpty {
            let whole = polygons.reduce(row.areas.reduce(Path()) { $0.union($1.path) }) { $0.union($1.area.path) }
            row.areas = whole.cgPath.componentsSeparated().map { component in
                let path = Path(component)
                return .init(path: path, badge: row.badges.first { path.contains($0) } ?? row.badges[0])
            }
        }
        return row
    }

    /// The outline a remote model gave a part, which its correction holds in the photo's unit square.
    private func polygon(_ part: MealState.Row) -> ShownOutlines.Polygon? {
        guard let outline = part.outline, outline.count >= 3 else { return nil }
        let points = outline.map { PixelPoint(x: $0.x * Double(photo.width), y: $0.y * Double(photo.height)) }
        let count = Double(points.count)
        let centre = CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
        return .init(part: part.number, area: .init(path: Path(points), badge: centre))
    }
}

/// The outlines of the rows as the page shows them, a merged row's areas as one food, in photo pixels (9.10).
/// What is selected is the part tapped, and the row that holds it is the selected one.
nonisolated struct ShownOutlines: Sendable {
    struct Area: Sendable {
        let path: Path
        let badge: CGPoint
    }

    /// A part a remote model outlined.
    struct Polygon: Sendable {
        let part: Int
        let area: Area
    }

    struct Row: Sendable {
        let number: Int
        let parts: [Int]
        /// Each connected area of the whole row.
        var areas: [Area]
        let badges: [CGPoint]
        /// Each part's own outline.
        let partPaths: [Path]
        let polygons: [Polygon]
    }

    var foods: [PhotoOutlines.Food] = []
    var mask: FoodMask?
    var photo = PixelSize(width: 1, height: 1)
    var rows: [Row] = []

    /// The part under a point of the photo: its food in the mask, or else the last remote outline drawn there.
    func part(at point: CGPoint) -> Int? {
        food(at: point) ?? rows.flatMap(\.polygons).last { $0.area.path.contains(point) }?.part
    }

    private func food(at point: CGPoint) -> Int? {
        guard let mask else { return nil }
        let (x, y) = (Int((point.x / mask.scale).rounded(.down)), Int((point.y / mask.scale).rounded(.down)))
        guard x >= 0, y >= 0, x < mask.size.width, y < mask.size.height else { return nil }
        let index = mask.classIndex(x: x, y: y)
        return foods.first { $0.classIndex == index }?.number
    }

    func row(holding part: Int?) -> Row? {
        rows.first { row in part.map(row.parts.contains) ?? false }
    }

    /// The parts' own outlines while their merged row is selected, which show the line where two of them meet.
    func partLines(selecting part: Int?) -> [Path] {
        guard let row = row(holding: part), row.parts.count > 1 else { return [] }
        return row.partPaths
    }

    /// The photo without the selected row's areas, to fill by the even-odd rule; empty with none selected. An area is
    /// added where it turns what is there: a selected one on what is dimmed, another on what is clear. Each area comes
    /// before those it encloses, which start lower, so a food within the selected row is dimmed.
    func dimming(selecting part: Int?) -> Path {
        guard let selected = row(holding: part) else { return Path() }
        let areas = rows.flatMap { row in row.areas.map { (area: $0, isSelected: row.number == selected.number) } }
            .sorted { $0.area.path.boundingRect.minY < $1.area.path.boundingRect.minY }
        return areas.reduce(into: Path(CGRect(x: 0, y: 0, width: photo.width, height: photo.height))) { dimmed, item in
            if dimmed.contains(item.area.badge, eoFill: true) == item.isSelected { dimmed.addPath(item.area.path) }
        }
    }

    /// What is drawn, for a reader that cannot see it: each outlined row, the one selected, and its parts where it is merged.
    func value(selecting part: Int?) -> String {
        let numbers = rows.filter { !$0.areas.isEmpty }.map { "\($0.number)" }.joined(separator: " ")
        let selected = row(holding: part)
        let parts = selected.flatMap { $0.parts.count > 1 ? ", \($0.parts.count) parts" : nil } ?? ""
        return "outlined \(numbers.isEmpty ? "none" : numbers), selected \(selected.map { "\($0.number)" } ?? "none")\(parts)"
    }
}

/// The top-down photo with each food outlined, not filled, and numbered to match its row
/// (estimation 9.2, 9.3, 9.10). Tapping an area selects its row and dims the rest; tapping elsewhere
/// clears the selection. With no photo it shows a placeholder, and neither blocks anything (8.4).
struct OutlinedPhoto: View {
    /// What the outlines of the rows are worked out from, apart from the photo's own.
    private struct Part: Equatable {
        let number: Int
        let outline: [PixelPoint]?
    }

    let image: UIImage?
    let outlines: PhotoOutlines
    /// How the sensor-orientation photo is turned to be shown upright.
    let orientation: Estimation.Orientation
    let rows: [MealState.ShownRow]
    /// The number of the part tapped, which stays as its row merges and splits.
    @Binding var selection: Int?
    /// The outlines of `rows`, worked out again only when their parts change.
    @State private var shown = ShownOutlines()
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
                    .onTapGesture { location in selection = shown.part(at: photoPoint(location, in: drawn)) }
                    .clipShape(.rect(cornerRadius: Spacing.s))
                    .accessibilityElement()
                    .accessibilityIdentifier("OutlinedPhoto")
                    .accessibilityValue(shown.value(selecting: selection))
                    .onChange(of: rows.map { $0.parts.map { Part(number: $0.number, outline: $0.outline) } }, initial: true) {
                        shown = outlines.of(rows)
                    }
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

    // MARK: drawing

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let turn = turn(in: size)
        context.fill(shown.dimming(selecting: selection).applying(turn), with: .color(.captureScrim), style: FillStyle(eoFill: true))
        for line in shown.partLines(selecting: selection) {
            context.stroke(line.applying(turn), with: .color(.captureChromeText), lineWidth: 1)
        }
        for row in shown.rows {
            let removed = rows.first { $0.number == row.number }?.removed ?? false
            context.opacity = removed ? 0.4 : 1
            for area in row.areas {
                context.stroke(area.path.applying(turn), with: .color(.captureChromeText), lineWidth: 2)
            }
            for badge in row.badges.map({ $0.applying(turn) }) {
                let disc = CGRect(x: badge.x - Spacing.s, y: badge.y - Spacing.s, width: Spacing.m, height: Spacing.m)
                context.fill(Path(ellipseIn: disc), with: .color(.captureChromeText))
                context.draw(Text("\(row.number)").font(.badgeDigit).foregroundStyle(Color.captureBackground), at: badge)
            }
        }
    }

    // MARK: the turn

    /// The size of a photo pixel as drawn.
    private func scale(in size: CGSize) -> Double {
        size.width / Double(orientation.uprightSize(of: outlines.photo).width)
    }

    /// From the photo's own pixels to where they are drawn.
    private func turn(in size: CGSize) -> CGAffineTransform {
        func place(_ x: Double, _ y: Double) -> PixelPoint { orientation.upright(PixelPoint(x: x, y: y), in: outlines.photo) }
        let (origin, right, down, scale) = (place(0, 0), place(1, 0), place(0, 1), scale(in: size))
        return CGAffineTransform(
            a: right.x - origin.x, b: right.y - origin.y, c: down.x - origin.x, d: down.y - origin.y, tx: origin.x, ty: origin.y
        ).concatenating(CGAffineTransform(scaleX: scale, y: scale))
    }

    /// The photo pixel under a point as drawn.
    private func photoPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let scale = scale(in: size)
        return CGPoint(orientation.photo(PixelPoint(x: point.x / scale, y: point.y / scale), in: outlines.photo))
    }
}

private nonisolated extension CGPoint {
    init(_ point: PixelPoint) { self.init(x: point.x, y: point.y) }
}

private nonisolated extension Path {
    /// A closed path through the points.
    init(_ points: [PixelPoint]) {
        self.init()
        addLines(points.map { CGPoint($0) })
        closeSubpath()
    }
}

extension UIImage {
    /// A meal's photo, turned as its file records (`PhotoEncoder`).
    convenience init?(mealPhoto data: Data) {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        self.init(cgImage: image, scale: 1, orientation: .init(Estimation.Orientation(ofPhoto: data)))
    }
}

extension UIImage.Orientation {
    init(_ orientation: Estimation.Orientation) {
        self = switch orientation {
        case .up: .up
        case .right: .right
        case .down: .down
        case .left: .left
        }
    }
}
