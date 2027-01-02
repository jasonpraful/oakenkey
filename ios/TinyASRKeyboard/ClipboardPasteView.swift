import SwiftUI

/// Tap pastes the newest text. Touch and hold opens the history. The label says
/// what a tap will insert, as far as iOS allows without reading the clipboard.
struct PasteButton: View {
    let preview: ClipboardHistory.PastePreview
    /// Only the icon, when something else needs the room.
    var isCompact = false
    let onPaste: () -> Void
    let onShowHistory: () -> Void

    @GestureState private var isPressed = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 16, weight: .medium))
            if !isCompact {
                label
                    .font(.system(size: 14.5))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: KeyboardChrome.keyFill))
        )
        .opacity(isPressed ? 0.65 : 1)
        .contentShape(Rectangle())
        // The hold is tried first. A separate tap gesture would win and paste.
        .gesture(
            LongPressGesture(minimumDuration: 0.35)
                .updating($isPressed) { pressing, isPressed, _ in isPressed = pressing }
                .onEnded { _ in onShowHistory() }
                .exclusively(before: TapGesture().onEnded(onPaste))
        )
        .accessibilityElement()
        .accessibilityLabel("Paste")
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onPaste)
        .accessibilityAction(named: "Show clipboard history", onShowHistory)
    }

    private var label: Text {
        let quiet = Color(uiColor: KeyboardChrome.inkSecondary)
        switch preview {
        case .text(let text):
            return Text("Paste ").fontWeight(.semibold) + Text("“\(text)”").foregroundColor(quiet)
        case .copied:
            return Text("Paste ").fontWeight(.semibold) + Text("copied text").foregroundColor(quiet)
        case .nothing:
            return Text("Nothing to paste").foregroundColor(quiet)
        }
    }

    private var spoken: String {
        switch preview {
        case .text(let text): return text
        case .copied: return "Copied text"
        case .nothing: return "Nothing to paste"
        }
    }
}

struct ClipboardHistoryView: View {
    @ObservedObject var history: ClipboardHistory
    let onPick: (ClipboardHistory.Item) -> Void
    let onClose: () -> Void

    @State private var confirmingClear = false
    @Environment(\.keyTick) private var keyTick

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: onClose) {
                    Label("Back", systemImage: "chevron.left")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer()
                Text("Clipboard history").font(.subheadline.weight(.semibold))
                Spacer()
                Button(confirmingClear ? "Delete all?" : "Clear all", role: .destructive) {
                    // A keyboard cannot present an alert, so the second tap confirms.
                    if confirmingClear { history.clear() }
                    confirmingClear.toggle()
                }
                .frame(minHeight: 44)
                .disabled(history.items.isEmpty)
            }
            .font(.subheadline)
            .padding(.horizontal, 6)
            .frame(height: 44)

            if history.items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(history.sortedItems) { item in row(item) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text(history.isEnabled ? "Nothing here yet" : "Clipboard history is off")
                .font(.subheadline.weight(.semibold))
            Text(history.isEnabled
                ? "Your dictations\(history.scope == .everything ? " and copied text" : "") appear here. They stay on this device for \(history.lifetimeText)."
                : "Turn it on in the Oakenkey app.")
                .font(.footnote)
                .foregroundStyle(Color(uiColor: KeyboardChrome.inkSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ item: ClipboardHistory.Item) -> some View {
        HStack(spacing: 0) {
            Button {
                keyTick()
                onPick(item)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.source == .dictation ? "mic.fill" : "doc.on.doc")
                        .font(.footnote)
                        .foregroundStyle(Color(uiColor: KeyboardChrome.inkSecondary))
                        .frame(width: 18)
                    Text(item.text)
                        .font(.subheadline)
                        .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(item.source == .dictation ? "Dictation" : "Copied"): \(item.text)")
            .accessibilityHint("Pastes this text")

            iconButton(item.isPinned ? "pin.fill" : "pin", label: item.isPinned ? "Unpin" : "Pin") {
                history.togglePin(item)
            }
            iconButton("trash", label: "Delete") { history.delete(item) }
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: KeyboardChrome.keyFill))
        )
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(Color(uiColor: KeyboardChrome.inkSecondary))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}
