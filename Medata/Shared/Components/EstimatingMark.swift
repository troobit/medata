import SwiftUI
import Tokens

/// The brand mark, drawn stroke by stroke over and over, shown while an estimate is computed
/// (platform 9.6). Every other wait uses `ProgressView`. The strokes are those of
/// `specs/platform/visual/brand/icon.svg`, in `Color.medataAccent`, fitted to the frame it is given.
struct EstimatingMark: View {
    /// How much of the mark is drawn: nothing, then the bowl, the stem and the dot in turn.
    private enum Phase: Int, CaseIterable {
        case none, bowl, stem, dot

        func shows(_ part: Phase) -> Bool { rawValue >= part.rawValue }
    }

    var body: some View {
        PhaseAnimator(Phase.allCases) { phase in
            ZStack {
                MarkStroke(part: .bowl, drawn: phase.shows(.bowl) ? 1 : 0)
                MarkStroke(part: .stem, drawn: phase.shows(.stem) ? 1 : 0)
                // A dot has no length to draw along, so it fades in.
                MarkStroke(part: .dot, drawn: 1)
                    .opacity(phase.shows(.dot) ? 1 : 0)
            }
            .foregroundStyle(Color.medataAccent)
        } animation: { phase in
            phase == .none ? Motion.presentExit : Motion.presentEnter
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// One stroke of the brand mark, from the icon's 128-unit square scaled to fit the frame, drawn
/// from its start to `drawn` (0 to 1) of its length.
nonisolated private struct MarkStroke: Shape {
    enum Part { case bowl, stem, dot }

    let part: Part
    var drawn: CGFloat

    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 128
        let placement = CGAffineTransform(translationX: rect.midX - 64 * scale, y: rect.midY - 64 * scale)
            .scaledBy(x: scale, y: scale)
        return Self.iconPath(part)
            .trimmedPath(from: 0, to: drawn)
            .applying(placement)
            .strokedPath(StrokeStyle(lineWidth: 24 * scale, lineCap: .round, lineJoin: .round))
    }

    /// The icon's three subpaths, in its own coordinates.
    private static func iconPath(_ part: Part) -> Path {
        Path { path in
            switch part {
            case .bowl:
                path.move(to: CGPoint(x: 24, y: 24))
                path.addCurve(
                    to: CGPoint(x: 24, y: 104), control1: CGPoint(x: 130, y: 24), control2: CGPoint(x: 130, y: 104)
                )
                path.addLine(to: CGPoint(x: 24, y: 64))
            case .stem:
                path.move(to: CGPoint(x: 104, y: 64))
                path.addLine(to: CGPoint(x: 104, y: 104))
            case .dot:
                path.move(to: CGPoint(x: 64, y: 64))
                path.addLine(to: CGPoint(x: 64, y: 64))
            }
        }
    }
}

#Preview {
    EstimatingMark()
        .frame(width: 96, height: 96)
}
