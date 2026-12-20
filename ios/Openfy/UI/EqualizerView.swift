import SwiftUI
import UIKit

struct EqualizerView: View {
    @ObservedObject private var settings = EqualizerSettings.shared
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: EditorSheet?
    @State private var draft = ""
    @State private var errorText: String?
    @State private var deleting: EqualizerPreset?
    @State private var saved = false
    @State private var showConfirmation = false

    private enum EditorSheet: Identifiable {
        case presets, name(String?)
        var id: String {
            switch self {
            case .presets: return "presets"
            case .name(let id): return id ?? "new"
            }
        }
    }

    private let standalone: Bool

    init(standalone: Bool = false) {
        self.standalone = standalone
    }

    var body: some View {
        Group {
            if standalone {
                NavigationStack {
                    editor.toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { dismiss() }
                        }
                    }
                }
            } else {
                editor
            }
        }
        .tint(colors.accentText)
        .transaction { if reduceMotion { $0.animation = nil } }
    }

    private var editor: some View {
        Form {
            Section {
                Toggle("Ecualizador", isOn: $settings.enabled).frame(minHeight: 44)
            } header: {
                Text("Ajusta graves, medios y agudos con un preajuste o a tu gusto.")
                    .textCase(nil).appFont(.subheadline).foregroundStyle(colors.text)
            } footer: {
                Text("Se aplica a todo lo que suena en este dispositivo.")
            }
            .listRowBackground(colors.surface)

            Section {
                Button { sheet = .presets } label: {
                    HStack {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text("Preajuste").foregroundStyle(colors.text).fixedSize()
                                Spacer()
                                Text(settings.presetName).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Preajuste").foregroundStyle(colors.text)
                                Text(settings.presetName).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
            } footer: {
                Text("Elige un punto de partida o uno de tus preajustes.")
            }
            .listRowBackground(colors.surface)

            Section {
                EqualizerCurve(settings: settings)
                preamp
            } footer: {
                Text("Baja el nivel antes del ecualizador si notas distorsión.")
            }
            .listRowBackground(colors.surface)

            Section {
                Button { edit(nil) } label: {
                    Text("Guardar como preajuste").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(colors.accent)
                .foregroundStyle(colors.onAccent)
                if let preset = settings.activeCustom {
                    Button("Editar nombre") { edit(preset) }.frame(minHeight: 44)
                    Button("Eliminar", role: .destructive) { deleting = preset }.frame(minHeight: 44)
                }
                Button("Restablecer") { settings.reset() }.frame(minHeight: 44)
            }
            .listRowBackground(colors.surface)

            Section {
                Toggle("Ajustar volumen", isOn: $settings.normalizeVolume).frame(minHeight: 44)
            } footer: {
                Text("Reproduce todas las canciones a un volumen parecido.")
            }
            .listRowBackground(colors.surface)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(colors.bg)
        .foregroundStyle(colors.text)
        .navigationTitle("Ecualizador")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: opaque)
        .sheet(item: $sheet, onDismiss: {
            showConfirmation = saved
            saved = false
        }) { selection in
            NavigationStack {
                Group {
                    switch selection {
                    case .presets: picker
                    case .name(let id): nameEditor(id)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .openfyNavigationBarBackground(colors: colors, reduceTransparency: opaque)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { sheet = nil }
                    }
                }
            }
            .tint(colors.accentText)
        }
        .alert("Preajuste guardado.", isPresented: $showConfirmation) {
            Button("Aceptar", role: .cancel) {}
        }
        .alert("¿Eliminar «\(deleting?.name ?? "")»?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { preset in
            Button("Eliminar", role: .destructive) { settings.delete(preset.id) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Esta acción no se puede deshacer.")
        }
    }

    private var preamp: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Preamplificador").fixedSize()
                    Spacer()
                    Text(EqualizerCurve.gain(settings.preamp)).monospacedDigit().fixedSize()
                }
                VStack(alignment: .leading) {
                    Text("Preamplificador")
                    Text(EqualizerCurve.gain(settings.preamp)).monospacedDigit()
                }
            }
            Slider(value: Binding(get: { settings.preamp }, set: { settings.setPreamp($0) }),
                   in: -12...12, step: 0.5)
                .frame(minHeight: 44)
                .tint(settings.enabled ? colors.accentText : colors.secondaryForeground)
                .accessibilityLabel("Preamplificador")
                .accessibilityValue(EqualizerCurve.gain(settings.preamp))
            HStack {
                Text("−12 dB")
                Spacer()
                Text("0 dB")
                Spacer()
                Text("+12 dB")
            }
            .appFont(.caption.monospacedDigit())
            .foregroundStyle(colors.secondaryForeground)
            .accessibilityHidden(true)
        }
    }

    private var picker: some View {
        List {
            if !settings.customPresets.isEmpty {
                Section("Mis preajustes") { rows(settings.customPresets) }
            }
            Section("Preajustes") { rows(EqualizerPreset.builtIns) }
        }
        .scrollContentBackground(.hidden)
        .background(colors.bg)
        .navigationTitle("Preajuste")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
    }

    private func rows(_ presets: [EqualizerPreset]) -> some View {
        ForEach(presets) { preset in
            let selected = settings.presetId == preset.id
            Button {
                settings.select(preset)
                sheet = nil
            } label: {
                HStack {
                    Text(preset.name).foregroundStyle(colors.text)
                    Spacer()
                    if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .listRowBackground(colors.surface)
    }

    private func edit(_ preset: EqualizerPreset?) {
        draft = preset?.name ?? ""
        errorText = nil
        sheet = .name(preset?.id)
    }

    private func nameEditor(_ id: String?) -> some View {
        Form {
            Section {
                TextField("Mi preajuste", text: $draft)
                    .accessibilityLabel("Nombre")
                    .submitLabel(.done)
                    .onSubmit { save(id) }
                    .onChange(of: draft) { _, _ in errorText = nil }
            } header: {
                Text("Nombre")
            } footer: {
                if let errorText { Text(errorText).foregroundStyle(colors.danger) }
            }
            .listRowBackground(colors.surface)
            Button("Guardar") { save(id) }.frame(minHeight: 44)
                .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.bg)
        .navigationTitle(id == nil ? "Guardar preajuste" : "Cambiar nombre del preajuste")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .interactiveDismissDisabled(!draft.isEmpty)
    }

    private func save(_ id: String?) {
        do {
            try settings.save(draft, replacing: id)
            saved = id == nil
            sheet = nil
        } catch {
            errorText = error.localizedDescription
            AccessibilityNotification.Announcement(error.localizedDescription).post()
        }
    }
}
