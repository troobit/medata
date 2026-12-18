import Records
import SwiftUI
import Tokens

/// A number typed from the right against fixed decimal places (records 2.3–2.5). The row shows the
/// entry's text beside a hidden number-pad `TextField` and forwards each keystroke to
/// `NumberEntry`, which decides what the field holds. Tapping the row brings up the number pad.
struct NumberField: View {
    private let title: String
    private let unit: String
    @Binding private var entry: NumberEntry
    private let focusOnAppear: Bool

    @FocusState private var focused: Bool
    @State private var keys = Self.padding

    /// What the hidden field holds when it gains focus. It is never written while it has focus: a
    /// write reaches the `UITextField` a moment later, and a key pressed before it lands would be
    /// read against the wrong text. The padding lets a delete with nothing typed still change it.
    private static let padding = String(repeating: "\u{200B}", count: 500)

    /// `focusOnAppear` shows the number pad as the field appears (records 2.3).
    init(_ title: String, unit: String, entry: Binding<NumberEntry>, focusOnAppear: Bool = false) {
        self.title = title
        self.unit = unit
        _entry = entry
        self.focusOnAppear = focusOnAppear
    }

    var body: some View {
        LabeledContent(title) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(entry.text.isEmpty ? "–" : entry.text)
                    .font(.row.monospacedDigit())
                    .foregroundStyle(entry.text.isEmpty ? Color.textSecondary : Color.textPrimary)
                // Its text is invisible; its caret marks the field the number pad types into.
                TextField("", text: $keys)
                    .keyboardType(.numberPad)
                    .focused($focused)
                    .foregroundStyle(.clear)
                    .frame(width: 2)
                    .accessibilityHidden(true)
                Text(unit)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(entry.text.isEmpty ? "" : "\(entry.text) \(unit)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { focused = true }
        .onChange(of: keys) { old, new in forward(from: old, to: new) }
        .onChange(of: focused) {
            if !focused { keys = Self.padding }
        }
        .onAppear {
            if focusOnAppear { focused = true }
        }
    }

    /// Reads the change in the hidden field as keystrokes: each character removed is a delete and
    /// each digit added is typed, in that order.
    private func forward(from old: String, to new: String) {
        guard focused else { return }
        let old = Array(old), new = Array(new)
        let kept = zip(old, new).prefix { $0 == $1 }.count
        for _ in kept ..< old.count {
            entry.delete()
        }
        for digit in new[kept...].compactMap(\.wholeNumberValue) where (0 ... 9).contains(digit) {
            entry.type(digit)
        }
    }
}
