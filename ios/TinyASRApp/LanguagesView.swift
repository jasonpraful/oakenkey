import SwiftUI

struct LanguagesView: View {
    @EnvironmentObject private var store: ModelStore
    @State private var query: String = ""
    @State private var pendingPack: LanguagePack?
    @State private var confirmDownloadAll = false

    private var filteredDownloaded: [LanguagePack] {
        filter(store.downloadedPacks)
    }

    private var filteredAvailable: [LanguagePack] {
        // The update has its own section, which a search hides.
        filter(store.availablePacks).filter { !query.isEmpty || $0.id != store.betterPack?.id }
    }

    private var remainingDownloadMB: Double {
        store.availablePacks.reduce(0) { $0 + $1.sizeMB }
    }

    var body: some View {
        NavigationStack {
            List {
                if let err = store.lastError {
                    Section {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                if query.isEmpty, let pack = store.betterPack {
                    Section {
                        packRow(pack, codes: pack.langs, downloaded: false)
                    } header: {
                        Text("Update")
                    } footer: {
                        Text("A newer \(pack.name) model that makes fewer mistakes than the one you have. It takes over as soon as it is downloaded.")
                    }
                }

                if !filteredDownloaded.isEmpty {
                    Section {
                        ForEach(filteredDownloaded) { pack in
                            packRow(pack, codes: store.languageChoices.codes(of: pack), downloaded: true)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.delete(pack)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    } header: {
                        Text("Downloaded (\(store.downloadedPacks.count) of \(LanguageCatalog.allPacks.count))")
                    } footer: {
                        Text(String(format: "%.1f MB on disk · Only 1 pack is loaded into memory on demand.", store.totalDownloadedMB))
                    }
                }

                if !filteredAvailable.isEmpty {
                    Section {
                        ForEach(filteredAvailable) { pack in
                            packRow(pack, codes: Self.catalogChoices.codes(of: pack), downloaded: false)
                        }
                    } header: {
                        Text("Available Languages (\(LanguageCatalog.totalLanguageCount) languages)")
                    } footer: {
                        Text("Each pack is about 30–38 MB and downloads from Hugging Face only after you confirm. Downloading every remaining pack is about \(String(format: "%.0f", remainingDownloadMB)) MB.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaPadding(.bottom, 64)
            .navigationTitle("Languages")
            .searchable(text: $query, prompt: "Search 75 languages")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if store.isDownloadingAll {
                        Button("Cancel", role: .destructive) {
                            store.cancelDownloadAll()
                        }
                    } else if !store.availablePacks.isEmpty {
                        Button("Download All") {
                            confirmDownloadAll = true
                        }
                    }
                }
            }
            .alert(
                pendingPack.map { "Download \($0.name)?" } ?? "Download language pack?",
                isPresented: Binding(
                    get: { pendingPack != nil },
                    set: { if !$0 { pendingPack = nil } }
                )
            ) {
                Button(pendingPack.map { String(format: "Download %.1f MB", $0.sizeMB) } ?? "Download") {
                    if let pack = pendingPack {
                        store.download(pack)
                    }
                    pendingPack = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingPack = nil
                }
            } message: {
                Text(pendingPack.map {
                    String(format: "This downloads %.1f MB from Hugging Face and stores it on this device. Speech stays on your device.", $0.sizeMB)
                } ?? "This downloads a language pack from Hugging Face.")
            }
            .alert(
                "Download all remaining language packs?",
                isPresented: $confirmDownloadAll
            ) {
                Button(String(format: "Download %.0f MB", remainingDownloadMB)) {
                    store.downloadAllPacks()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(String(format: "This downloads %d packs, about %.0f MB total, from Hugging Face and stores them on this device.", store.availablePacks.count, remainingDownloadMB))
            }
            .onAppear {
                store.refreshDownloadedPacks()
            }
        }
    }

    @ViewBuilder
    private func packRow(_ pack: LanguagePack, codes: [String], downloaded: Bool) -> some View {
        let isActive = store.selectedLanguage != "auto" && codes.contains(store.selectedLanguage)

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(pack.name)
                    .font(.body)
                    .foregroundStyle(.primary)

                Text("\(codes.prefix(6).joined(separator: ", "))\(codes.count > 6 ? "…" : "") · \(String(format: "%.1f MB", pack.sizeMB))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let progress = store.activeDownloads[pack.id] {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                    Button {
                        store.cancelDownload(pack)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            } else if downloaded {
                Button {
                    store.selectLanguage(of: pack)
                } label: {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.title3)
                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    pendingPack = pack
                } label: {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: "Download %@, %.1f megabytes", pack.name, pack.sizeMB))
            }
        }
        .contentShape(Rectangle())
    }

    private static let catalogChoices = LanguageCatalog.choices(in: LanguageCatalog.allPacks)

    private func filter(_ packs: [LanguagePack]) -> [LanguagePack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return packs }
        return packs.filter { pack in
            pack.name.lowercased().contains(trimmed)
                || pack.id.lowercased().contains(trimmed)
                || pack.langs.contains(where: { $0.lowercased().contains(trimmed) })
        }
    }
}

private extension [LanguageCatalog.Choice] {
    /// The languages a pack serves. One that a newer pack took over is left out.
    func codes(of pack: LanguagePack) -> [String] {
        filter { $0.pack.id == pack.id }.map(\.code)
    }
}
