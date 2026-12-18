import Records
import SwiftUI
import UIKit

/// The Records timeline as a `UICollectionView` list. A SwiftUI `List` moves the rows on screen
/// down when rows are inserted above them; this list restores the topmost visible row's offset
/// after each update, so it keeps its place while the list is scrolled away from its top (9.5;
/// records design, Risks).
///
/// Hosted cells do not receive the SwiftUI environment, so a row acts through `action`, which the
/// page gives for the rows that open something (9.6).
struct TimelineList<Content: View>: UIViewRepresentable {
    let rows: [TimelineRow]
    let content: (TimelineRow) -> Content
    /// What a tap on the row does; nil for a row that opens nothing.
    let action: (TimelineRow) -> (() -> Void)?
    /// Called as the last rows come on screen, to load older days.
    let nearEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewCompositionalLayout.list(using: UICollectionLayoutListConfiguration(appearance: .plain))
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.accessibilityIdentifier = "RecordsPage"
        view.delegate = context.coordinator
        context.coordinator.connect(view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.show(rows, in: view)
    }

    final class Coordinator: NSObject, UICollectionViewDelegate {
        var parent: TimelineList
        private var dataSource: UICollectionViewDiffableDataSource<Int, TimelineRow.ID>?
        private var shown: [TimelineRow] = []
        private var byID: [TimelineRow.ID: TimelineRow] = [:]

        init(parent: TimelineList) {
            self.parent = parent
        }

        func connect(_ view: UICollectionView) {
            let registration = UICollectionView.CellRegistration<UICollectionViewListCell, TimelineRow.ID> { [unowned self] cell, _, id in
                guard let row = byID[id] else { return }
                cell.contentConfiguration = UIHostingConfiguration { parent.content(row) }
            }
            dataSource = UICollectionViewDiffableDataSource(collectionView: view) { view, indexPath, id in
                view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
            }
        }

        /// Applies `rows` with no animation. While the list is scrolled away from its top, the
        /// topmost visible row is put back at the distance below the top it had before, unless it
        /// was removed.
        func show(_ rows: [TimelineRow], in view: UICollectionView) {
            guard rows != shown, let dataSource else { return }
            let previous = byID
            shown = rows
            byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })

            var snapshot = NSDiffableDataSourceSnapshot<Int, TimelineRow.ID>()
            snapshot.appendSections([0])
            snapshot.appendItems(rows.map(\.id))
            snapshot.reconfigureItems(rows.filter { row in previous[row.id].map { $0 != row } ?? false }.map(\.id))

            let anchor = topRow(in: view)
            dataSource.apply(snapshot, animatingDifferences: false)
            guard let anchor, let indexPath = dataSource.indexPath(for: anchor.id) else { return }
            view.layoutIfNeeded()
            if let frame = view.layoutAttributesForItem(at: indexPath)?.frame {
                view.contentOffset.y = frame.minY - anchor.offset
            }
        }

        /// The topmost row on screen and its distance below the content offset, or nil at the top
        /// of the list.
        private func topRow(in view: UICollectionView) -> (id: TimelineRow.ID, offset: CGFloat)? {
            let top = view.contentOffset.y + view.adjustedContentInset.top
            guard top > 0.5, let dataSource else { return nil }
            let visible = view.indexPathsForVisibleItems.compactMap { indexPath -> (id: TimelineRow.ID, frame: CGRect)? in
                guard let id = dataSource.itemIdentifier(for: indexPath),
                      let frame = view.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
                return (id, frame)
            }
            guard let first = visible.filter({ $0.frame.maxY > top }).min(by: { $0.frame.minY < $1.frame.minY }) else { return nil }
            return (first.id, first.frame.minY - view.contentOffset.y)
        }

        private func action(at indexPath: IndexPath) -> (() -> Void)? {
            guard let id = dataSource?.itemIdentifier(for: indexPath), let row = byID[id] else { return nil }
            return parent.action(row)
        }

        func collectionView(_ view: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
            action(at: indexPath) != nil
        }

        func collectionView(_ view: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            view.deselectItem(at: indexPath, animated: true)
            action(at: indexPath)?()
        }

        func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            if indexPath.item >= shown.count - 10 {
                parent.nearEnd()
            }
        }
    }
}
