import SwiftUI
import Tokens

/// The brand's three-stroke mark, drawn stroke by stroke and repeated: shown only while an estimate
/// is computed (platform 9.6). Every other wait uses `ProgressView`. Give it a frame; it keeps itself square.
struct EstimatingMark: View {
    var body: some View {
        // The phase is how many of the three strokes are drawn. From three it starts again from none.
        PhaseAnimator([0, 1, 2, 3]) { drawn in
            ZStack {
                MarkStroke(line: Self.bowl, drawn: drawn >= 1 ? 1 : 0)
                MarkStroke(line: Self.stem, drawn: drawn >= 2 ? 1 : 0)
                MarkStroke(line: Self.dot, drawn: 1)
                    .opacity(drawn >= 3 ? 1 : 0)
            }
            .foregroundStyle(Color.medataAccent)
        } animation: { drawn in
            drawn == 0 ? Motion.presentExit : Motion.presentEnter
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityIdentifier("estimatingMark")
    }

    // The three strokes of specs/platform/visual/brand/icon.svg, in its 128-unit square.
    private static let bowl = Path { path in
        path.move(to: CGPoint(x: 24, y: 24))
        path.addCurve(
            to: CGPoint(x: 24, y: 104), control1: CGPoint(x: 130, y: 24), control2: CGPoint(x: 130, y: 104)
        )
        path.addLine(to: CGPoint(x: 24, y: 64))
    }
    private static let stem = Path { path in
        path.move(to: CGPoint(x: 104, y: 64))
        path.addLine(to: CGPoint(x: 104, y: 104))
    }
    /// A stroke of no length; the round cap makes it a dot. It fades in, since there is no length to draw along.
    private static let dot = Path { path in
        path.move(to: CGPoint(x: 64, y: 64))
        path.addLine(to: CGPoint(x: 64, y: 64))
    }
}

/// One stroke of the mark, drawn from its start as far as `drawn` (0 to 1), scaled to the space given.
private nonisolated struct MarkStroke: Shape {
    let line: Path
    var drawn: Double

    var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 128
        let part = drawn >= 1 ? line : line.trimmedPath(from: 0, to: drawn)
        return part
            .strokedPath(StrokeStyle(lineWidth: 24, lineCap: .round, lineJoin: .round))
            .applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}
