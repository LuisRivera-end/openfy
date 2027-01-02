import SwiftUI

/// A form that the shared session describes, with the controls that the iPhone also uses.
struct SocialNativeForm: View {
    let model: SocialModel, view: SocialView, route: String
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let form = model.forms[route] {
                MacActionPill(LocalizedStringKey(form.back), systemImage: "chevron.left") { model.command("back") }
                HStack(spacing: 10) {
                    Text(verbatim: form.title).appFont(.social(23, .bold)).foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    if form.busy { ProgressView().controlSize(.small).accessibilityLabel(Text(verbatim: "Actualizando")) }
                }
                SocialNotices(model: model, view: view)
                FriendsFormNodes(form: form, ink: ink, host: model, input: { key, value, seq in model.input(route, key, value, seq) })
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 60)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("social.form.\(route)")
    }

    private var ink: FormInk {
        FormInk(text: colors.text, muted: colors.secondaryForeground, lift: colors.text.opacity(0.08), hair: colors.line,
                accent: colors.accent, onAccent: colors.onAccent, danger: colors.danger, surface: colors.surface, minimal: colors.style == .minimal)
    }
}
