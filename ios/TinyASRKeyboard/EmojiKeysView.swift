import SwiftUI

struct EmojiKeysView: View {
    let onInsertText: (String) -> Void
    let onBackspace: () -> Void
    let onReturnToLetters: () -> Void

    @State private var query = ""
    @State private var isSearching = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)
    private let resultRowHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onReturnToLetters) {
                    Text("ABC")
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 32)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)

                Button {
                    isSearching.toggle()
                    if !isSearching { query = "" }
                } label: {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text(query.isEmpty ? "Search emoji" : query)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.footnote)
                    .foregroundStyle(query.isEmpty ? .secondary : .primary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(uiColor: .tertiarySystemFill))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search emoji")
            }

            if isSearching {
                searchResults
                searchKeyboard
            } else {
                emojiGrid
                bottomRow(insertsSpace: true)
            }
        }
        .padding(.horizontal, 6)
    }

    private var emojiGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(results) { item in
                    emojiButton(item, size: 26, width: nil, height: 36)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchResults: some View {
        Group {
            if results.isEmpty {
                Text("No emoji")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(results) { item in
                            emojiButton(item, size: 28, width: 40, height: resultRowHeight)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: resultRowHeight)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Emoji results")
    }

    private var searchKeyboard: some View {
        VStack(spacing: 4) {
            ForEach(Array(letterRows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { key in
                        Button(key) { query.append(key) }
                            .buttonStyle(EmojiSearchKeyStyle())
                    }
                }
            }
            bottomRow(insertsSpace: false)
        }
    }

    private func bottomRow(insertsSpace: Bool) -> some View {
        HStack(spacing: 6) {
            Button("space") {
                if insertsSpace {
                    onInsertText(" ")
                } else {
                    query.append(" ")
                }
            }
            .buttonStyle(EmojiSearchKeyStyle(wide: true))
            .frame(maxWidth: .infinity)

            Button {
                if insertsSpace || query.isEmpty {
                    onBackspace()
                } else {
                    query.removeLast()
                }
            } label: {
                Image(systemName: "delete.left")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(EmojiSearchKeyStyle(wide: true))
        }
    }

    private func emojiButton(_ item: EmojiItem, size: CGFloat, width: CGFloat?, height: CGFloat) -> some View {
        Button {
            onInsertText(item.glyph)
        } label: {
            Text(item.glyph)
                .font(.system(size: size))
                .frame(width: width, height: height)
                .frame(maxWidth: width == nil ? .infinity : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
    }

    private var results: [EmojiItem] {
        EmojiCatalog.search(query)
    }

    private var letterRows: [[String]] {
        [
            ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
            ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
            ["z", "x", "c", "v", "b", "n", "m"],
        ]
    }
}

private struct EmojiSearchKeyStyle: ButtonStyle {
    var wide: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
            .padding(.horizontal, wide ? 8 : 0)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
