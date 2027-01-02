import SwiftUI

/// Three words above the keys, laid out like the system keyboard: what was typed
/// on the left in quotes, and the word about to replace it highlighted.
struct SuggestionBar: View {
    let suggestions: [TypingAssistant.Suggestion]
    let onPick: (TypingAssistant.Suggestion) -> Void

    private var willCorrect: Bool { suggestions.contains { $0.role == .correction } }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                if index > 0, suggestion.role != .detail {
                    Rectangle()
                        .fill(Color(uiColor: KeyboardChrome.ink).opacity(0.15))
                        .frame(width: 1, height: 22)
                }
                Button { onPick(suggestion) } label: {
                    Text(suggestion.role == .typed && willCorrect ? "“\(suggestion.text)”" : suggestion.text)
                        .font(.system(size: suggestion.role == .detail ? 15 : 17))
                        .lineLimit(1)
                        .truncationMode(suggestion.role == .detail ? .middle : .tail)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if suggestion.role == .correction || suggestion.role == .detail {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color(uiColor: KeyboardChrome.keyFill))
                            }
                        }
                        .padding(.horizontal, 3)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(suggestion.role == .detail ? "From My Details" : "")
            }
        }
        .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
    }
}
