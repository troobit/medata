import Records
import SwiftUI
import UIKit

/// The timeline's list: a `UICollectionView` list whose rows are SwiftUI views (records 9.5).
///
/// A SwiftUI `List` moves its visible rows down by the height of rows inserted above them. This
/// list puts the topmost visible row back where it was in the same update, so a record that
/// arrives while the list is scrolled away from its top moves nothing on screen.
///
/// The rows do not inherit the SwiftUI environment, so a row acts through the closures it is given.
struct TimelineList<RowContent: View>: UIViewRepresentable {
    let rows: [TimelineRow]
    /// Called as the last row comes on screen.
    let reachedEnd: () -> Void
    /// Deletes a single record's row from its swipe; nil while no swipe is offered.
    let delete: ((TimelineRow) -> Void)?
    /// Opens `Save as quick-add` on a meal's or an intake's row from its swipe; nil while no swipe is offered.
    let quickAdd: ((Event) -> Void)?
    @ViewBuilder let content: (TimelineRow) -> RowContent

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.trailingSwipeActionsConfigurationProvider = { [coordinator = context.coordinator] indexPath in
            coordinator.swipeActions(at: indexPath)
        }
        configuration.leadingSwipeActionsConfigurationProvider = { [coordinator = context.coordinator] indexPath in
            coordinator.leadingSwipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.accessibilityIdentifier = "RecordsPage"
        view.allowsSelection = false
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.show(self, in: view)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate {
        private var list: TimelineList
        private var shown: [TimelineRow.ID: TimelineRow] = [:]
        private var source: UICollectionViewDiffableDataSource<Int, TimelineRow.ID>?

        init(_ list: TimelineList) {
            self.list = list
        }

        func attach(to view: UICollectionView) {
            let cell = UICollectionView.CellRegistration<UICollectionViewListCell, TimelineRow.ID> { [weak self] cell, _, id in
                guard let self, let row = shown[id] else { return }
                cell.contentConfiguration = UIHostingConfiguration { self.list.content(row) }
            }
            source = UICollectionViewDiffableDataSource(collectionView: view) { view, indexPath, id in
                view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
            }
            view.delegate = self
        }

        func show(_ list: TimelineList, in view: UICollectionView) {
            self.list = list
            guard let source, list.rows != source.snapshot().itemIdentifiers.compactMap({ shown[$0] }) else { return }
            let top = topRow(in: view)
            let changed = list.rows.filter { row in shown[row.id].map { $0 != row } ?? false }.map(\.id)
            shown = Dictionary(list.rows.map { ($0.id, $0) }) { first, _ in first }

            var snapshot = NSDiffableDataSourceSnapshot<Int, TimelineRow.ID>()
            snapshot.appendSections([0])
            snapshot.appendItems(list.rows.map(\.id))
            snapshot.reconfigureItems(changed)
            source.apply(snapshot, animatingDifferences: false)

            // The topmost visible row goes back to where it was, unless it was removed (9.5).
            guard let top, let indexPath = source.indexPath(for: top.id) else { return }
            view.layoutIfNeeded()
            if let frame = view.layoutAttributesForItem(at: indexPath)?.frame {
                view.contentOffset.y = frame.minY - top.offset
            }
        }

        /// A swipe reveals `Delete` on a single record's row and never deletes by itself; a run
        /// offers none (records 10.1).
        func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
            guard let delete = list.delete, let id = source?.itemIdentifier(for: indexPath), let row = shown[id] else { return nil }
            if case .run = row { return nil }
            let action = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
                delete(row)
                done(true)
            }
            let actions = UISwipeActionsConfiguration(actions: [action])
            actions.performsFirstActionWithFullSwipe = false
            return actions
        }

        /// A swipe from the leading edge reveals `Save as quick-add` on the row of a meal or an intake whose
        /// figures a quick add may have (voice 9.1). It is offered where `Delete` is, and never acts by itself.
        func leadingSwipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
            guard let quickAdd = list.quickAdd, let id = source?.itemIdentifier(for: indexPath),
                  case .record(let event) = shown[id], QuickAddName.allows(event) else { return nil }
            let action = UIContextualAction(style: .normal, title: "Save as quick-add") { _, _, done in
                quickAdd(event)
                done(true)
            }
            let actions = UISwipeActionsConfiguration(actions: [action])
            actions.performsFirstActionWithFullSwipe = false
            return actions
        }

        /// The topmost visible row and how far its top is below the content offset; nil while the
        /// list is at its top, where a new record takes the first place in view.
        private func topRow(in view: UICollectionView) -> (id: TimelineRow.ID, offset: CGFloat)? {
            let visibleTop = view.contentOffset.y + view.adjustedContentInset.top
            guard visibleTop > 0 else { return nil }
            let visible = view.indexPathsForVisibleItems.compactMap { view.layoutAttributesForItem(at: $0) }
            guard
                let top = visible.filter({ $0.frame.maxY > visibleTop }).min(by: { $0.frame.minY < $1.frame.minY }),
                let id = source?.itemIdentifier(for: top.indexPath)
            else { return nil }
            return (id, top.frame.minY - view.contentOffset.y)
        }

        func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            if indexPath.item == list.rows.count - 1 {
                list.reachedEnd()
            }
        }
    }
}
