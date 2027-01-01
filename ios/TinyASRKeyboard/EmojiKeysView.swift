import SwiftUI

/// Emoji in the same space as the letters. The search text lives in the
/// keyboard, because the oak key types spaces into it while searching.
struct EmojiKeysView: View {
    @Binding var query: String
    @Binding var isSearching: Bool
    let onInsertText: (String) -> Void
    let onDelete: (DeletionUnit) -> Void

    @Environment(\.keyTick) private var keyTick

    /// What is left for three rows under the results.
    private static let searchKeyHeight = (KeyboardMetrics.contentHeight - 40 - 5 - 8) / 3

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 8)

    var body: some View {
        VStack(spacing: 8) {
            Button {
                isSearching.toggle()
                if !isSearching { query = "" }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text(query.isEmpty ? "Search emoji" : query).lineLimit(1)
                    Spacer(minLength: 0)
                    if isSearching { Image(systemName: "xmark") }
                }
                .font(.system(size: 15))
                .foregroundStyle(Color(uiColor: query.isEmpty ? KeyboardChrome.inkSecondary : KeyboardChrome.ink))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(uiColor: KeyboardChrome.keyFill))
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSearching ? "Close emoji search" : "Search emoji")

            Group {
                if isSearching {
                    VStack(spacing: 5) {
                        searchResults
                        searchKeyboard
                    }
                } else {
                    // The short list leaves the third row free, so delete sits
                    // exactly where it does on the letters.
                    emojiGrid
                        .overlay(alignment: .bottomTrailing) { DeleteKey(onDelete: delete) }
                }
            }
            .frame(height: KeyboardMetrics.contentHeight)
        }
    }

    private func delete(_ unit: DeletionUnit) {
        if isSearching, !query.isEmpty {
            query.removeLast(unit.count(before: query))
        } else {
            onDelete(unit)
        }
    }

    private var emojiGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(results) { item in
                    emojiButton(item, width: nil, height: 46)
                }
            }
        }
    }

    private var searchResults: some View {
        Group {
            if results.isEmpty {
                Text("No emoji")
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: KeyboardChrome.inkSecondary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 2) {
                        ForEach(results) { item in
                            emojiButton(item, width: 44, height: 40)
                        }
                    }
                }
            }
        }
        .frame(height: 40)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Emoji results")
    }

    private var searchKeyboard: some View {
        VStack(spacing: 4) {
            // Same columns as the letters, with a gap where shift would be.
            ForEach(["qwertyuiop", "asdfghjkl", "zxcvbnm"], id: \.self) { row in
                HStack(spacing: KeyboardMetrics.keyGap) {
                    if row == "zxcvbnm" { Color.clear.frame(width: 46, height: Self.searchKeyHeight) }
                    ForEach(row.map(String.init), id: \.self) { key in
                        Button(key) { query.append(key) }
                            .buttonStyle(KeyButtonStyle(height: Self.searchKeyHeight))
                    }
                    if row == "zxcvbnm" { DeleteKey(height: Self.searchKeyHeight, onDelete: delete) }
                }
                .padding(.horizontal, row == "asdfghjkl" ? 19 : 0)
            }
        }
    }

    private func emojiButton(_ item: EmojiItem, width: CGFloat?, height: CGFloat) -> some View {
        Button {
            keyTick()
            onInsertText(item.glyph)
        } label: {
            Text(item.glyph)
                .font(.system(size: 28))
                .frame(width: width, height: height)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
    }

    private var results: [EmojiItem] {
        EmojiCatalog.search(query)
    }
}
