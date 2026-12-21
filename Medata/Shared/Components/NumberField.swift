import Records
import SwiftUI
import Tokens

/// The number field of the entry forms and gram editors (records 2.3–2.5; `visual/components.md`,
/// Number field). It shows a `NumberEntry` and its unit, and a narrow number-pad text field that
/// holds no number of its own: each key it receives goes to the `NumberEntry`, which decides what
/// the field reads. It is a whole row: its title, then the number and unit, and a tap anywhere on
/// it brings up the number pad.
struct NumberField: View {
    let title: String
    @Binding var entry: NumberEntry
    let unit: String
    /// Whether the number pad shows as the field appears, with no tap (2.3).
    let focusedOnAppear: Bool
    /// Runs as the field loses the number pad, for a row that stores what was typed with no Save. The
    /// field then has `Done` above the number pad, which has no return key.
    let editingEnded: (() -> Void)?

    init(
        _ title: String, entry: Binding<NumberEntry>, unit: String, focusedOnAppear: Bool = false, editingEnded: (() -> Void)? = nil
    ) {
        self.title = title
        _entry = entry
        self.unit = unit
        self.focusedOnAppear = focusedOnAppear
        self.editingEnded = editingEnded
    }

    /// What the text field holds before any key: characters that draw nothing, so the delete key
    /// always has something to remove and so is always reported. The field's text is never set
    /// while it has focus; a key is read from how the text changed.
    private static let rest = String(repeating: "\u{200B}", count: 256)

    @State private var keys = NumberField.rest
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(title)
                .accessibilityHidden(true)
            Spacer()
            Text(entry.text.isEmpty ? "–" : entry.text)
                .font(.row.monospacedDigit())
                .foregroundStyle(entry.text.isEmpty ? Color.textSecondary : Color.textPrimary)
                .accessibilityHidden(true)
            TextField("", text: $keys)
                .keyboardType(.numberPad)
                .focused($focused)
                .foregroundStyle(.clear)
                .frame(width: Spacing.xs)
                .accessibilityLabel(title)
                .accessibilityValue(entry.text)
            Text(unit)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .onChange(of: keys) { old, new in forwardKeys(from: old, to: new) }
        .onChange(of: focused) {
            if !focused {
                keys = Self.rest
                editingEnded?()
            }
        }
        .onAppear { focused = focusedOnAppear }
        .toolbar {
            // A page has many fields, and each adds its own: only the one typed into shows `Done`.
            if focused, editingEnded != nil {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                        .accessibilityIdentifier("NumberFieldDone")
                }
            }
        }
    }

    /// Hands the entry the keys that changed the text: each digit added at its end, or one
    /// delete for each character removed.
    private func forwardKeys(from old: String, to new: String) {
        if new.count > old.count {
            for digit in new.dropFirst(old.count).compactMap(\.wholeNumberValue) {
                entry.type(digit)
            }
        } else if focused {
            for _ in new.count..<old.count {
                entry.delete()
            }
        }
    }
}
