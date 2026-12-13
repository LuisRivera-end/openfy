import SwiftUI

/// Native modal sheet for filtering and sorting the Library songs list.
struct LibraryFilterSheet: View {
    @Binding var filters: LibraryFilters

    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    @State private var draft: LibraryFilters

    init(filters: Binding<LibraryFilters>) {
        self._filters = filters
        self._draft = State(initialValue: filters.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Filtrar por") {
                    LabeledContent("Artista") {
                        TextField(
                            "Artista",
                            text: $draft.artist,
                            prompt: Text("Artista").foregroundStyle(colors.secondaryForeground)
                        )
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .listRowBackground(colors.surface)

                    LabeledContent("Álbum") {
                        TextField(
                            "Álbum",
                            text: $draft.album,
                            prompt: Text("Álbum").foregroundStyle(colors.secondaryForeground)
                        )
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .listRowBackground(colors.surface)

                    LabeledContent("Género") {
                        TextField(
                            "Género",
                            text: $draft.genre,
                            prompt: Text("Género").foregroundStyle(colors.secondaryForeground)
                        )
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    .listRowBackground(colors.surface)
                }

                Section("Origen") {
                    Picker("Origen", selection: $draft.source) {
                        ForEach(LibrarySourceFilter.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(colors.surface)
                }

                Section("Estado") {
                    Toggle("Solo descargadas", isOn: $draft.onlyDownloaded)
                        .tint(colors.accent)
                        .listRowBackground(colors.surface)

                    Toggle("Solo favoritas", isOn: $draft.onlyFavorites)
                        .tint(colors.accent)
                        .listRowBackground(colors.surface)
                }

                Section("Orden") {
                    Picker("Orden", selection: $draft.sortOrder) {
                        ForEach(LibrarySortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .listRowBackground(colors.surface)

                    Toggle("Orden descendente", isOn: $draft.descending)
                        .tint(colors.accent)
                        .listRowBackground(colors.surface)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(OpenfyScreenBackground())
            .navigationTitle("Filtros y orden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Restablecer") {
                        let reset = LibraryFilters.default
                        draft = reset
                        filters = reset
                        reset.save()
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        filters = draft
                        draft.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(themeStore.preferredColorScheme)
        .tint(colors.accentText)
    }
}
