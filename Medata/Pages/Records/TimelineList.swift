import Records
import SwiftUI
import UIKit

/// The Records timeline as a `UICollectionView` list. A SwiftUI `List` moves the rows on screen
/// down when rows are inserted above them; this list restores the topmost visible row's offset
/// after each update, so it keeps its place while the list is scrolled away from its top (9.5;
/// records design, Risks).
///
/// Hosted cells do not receive the SwiftUI environment, so a row acts through `action`, which the
/// page gives for the rows that open something (9.6), and through `delete`, its swipe action (10.1).
struct TimelineList<Content: View>: UIViewRepresentable {
    let rows: [TimelineRow]
    /// The marked rows while `Select` is on, nil otherwise. A change redraws every row; while it is
    /// set, no row has a swipe action.
    let marked: Set<TimelineRow.ID>?
    let content: (TimelineRow) -> Content
    /// What a tap on the row does; nil for a row that opens nothing.
    let action: (TimelineRow) -> (() -> Void)?
    /// What the row's `Delete` swipe action does; nil for a row with none.
    let delete: (TimelineRow) -> (() -> Void)?
    /// Called as the last rows come on screen, to load older days.
    let nearEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        let coordinator = context.coordinator
        configuration.trailingSwipeActionsConfigurationProvider = { [weak coordinator] indexPath in
            coordinator?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.accessibilityIdentifier = "RecordsPage"
        view.delegate = context.coordinator
        context.coordinator.connect(view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.show(rows, marked: marked, in: view)
    }

    final class Coordinator: NSObject, UICollectionViewDelegate {
        var parent: TimelineList
        private var dataSource: UICollectionViewDiffableDataSource<Int, TimelineRow.ID>?
        private var shown: [TimelineRow] = []
        private var shownMarks: Set<TimelineRow.ID>?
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

        /// Applies `rows` with no animation, redrawing every row when the marks changed. While the
        /// list is scrolled away from its top, the topmost visible row is put back at the distance
        /// below the top it had before, unless it was removed.
        func show(_ rows: [TimelineRow], marked: Set<TimelineRow.ID>?, in view: UICollectionView) {
            guard rows != shown || marked != shownMarks, let dataSource else { return }
            let previous = byID
            let marksChanged = marked != shownMarks
            shown = rows
            shownMarks = marked
            byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })

            var snapshot = NSDiffableDataSourceSnapshot<Int, TimelineRow.ID>()
            snapshot.appendSections([0])
            snapshot.appendItems(rows.map(\.id))
            let changed = marksChanged ? rows : rows.filter { row in previous[row.id].map { $0 != row } ?? false }
            snapshot.reconfigureItems(changed.map(\.id).filter { previous[$0] != nil })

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

        private func row(at indexPath: IndexPath) -> TimelineRow? {
            dataSource?.itemIdentifier(for: indexPath).flatMap { byID[$0] }
        }

        private func action(at indexPath: IndexPath) -> (() -> Void)? {
            row(at: indexPath).flatMap(parent.action)
        }

        /// A destructive `Delete` that only a tap runs: a full swipe deletes nothing (10.1).
        func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
            guard shownMarks == nil, let delete = row(at: indexPath).flatMap(parent.delete) else { return nil }
            let action = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
                delete()
                done(true)
            }
            let configuration = UISwipeActionsConfiguration(actions: [action])
            configuration.performsFirstActionWithFullSwipe = false
            return configuration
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
