import SwiftUI

/// One form that the shared session describes and SwiftUI draws, on the iPhone and on the Mac.
/// Mirrors social/native/forms/model.ts. The rules stay in the session: here there are only controls.
struct FriendsFormView: Equatable, Sendable {
    let route: String, visit: Int, title: String, back: String, busy: Bool
    let nodes: [FormNode], sheet: FormSheet?

    init?(_ data: [String: Any]) {
        guard let route = data["route"] as? String, let visit = data["visit"] as? Int else { return nil }
        self.route = route
        self.visit = visit
        title = data["title"] as? String ?? ""
        back = data["back"] as? String ?? ""
        busy = data["busy"] as? Bool == true
        nodes = (data["nodes"] as? [[String: Any]] ?? []).compactMap(FormNode.init)
        sheet = (data["sheet"] as? [String: Any]).flatMap(FormSheet.init)
    }
}

struct FormSheet: Equatable, Sendable {
    let key: String, title: String, locked: Bool, nodes: [FormNode]
    init?(_ data: [String: Any]) {
        guard let key = data["key"] as? String else { return nil }
        self.key = key
        title = data["title"] as? String ?? ""
        locked = data["locked"] as? Bool == true
        nodes = (data["nodes"] as? [[String: Any]] ?? []).compactMap(FormNode.init)
    }
}

struct FormOption: Equatable, Sendable { let value: String, label: String, icon: String? }

/// A small button inside a row or in a group of them.
struct FormAction: Equatable, Identifiable, Sendable {
    var id: String { key }
    let key: String, label: String, icon: String?, tone: String, disabled: Bool
    init?(_ data: [String: Any]) {
        guard let key = data["key"] as? String else { return nil }
        self.key = key
        label = data["label"] as? String ?? ""
        icon = data["icon"] as? String
        tone = data["tone"] as? String ?? "outline"
        disabled = data["disabled"] as? Bool == true
    }
}

/// A person inside a row. The picture is asked for like the ones of the form.
struct FormPerson: Equatable, Sendable {
    let owner: String, name: String, avatar: String?, color: String?
    init?(_ data: [String: Any]) {
        guard let owner = data["owner"] as? String else { return nil }
        self.owner = owner
        name = data["name"] as? String ?? ""
        avatar = data["avatar"] as? String
        color = data["color"] as? String
    }
}

struct FormNode: Equatable, Identifiable, Sendable {
    /// A node that changes its kind is another control.
    var id: String { kind + "/" + key }
    let kind: String, key: String, label: String, text: String, style: String, tone: String, icon: String?
    let disabled: Bool, live: Bool, submit: Bool, on: Bool, written: String?, seq: Int
    let input: String, placeholder: String?, max: Double?, complete: String?, options: [FormOption], segmented: Bool
    let owner: String, name: String, avatar: String?, banner: String?, color: String?, only: String?, media: String
    let detail: String?, art: [String], end: String?, fixed: Bool, face: FormPerson?, actions: [FormAction], items: [FormAction]
    let size: Int, bits: String
    let number: Double, min: Double, step: Double, length: Double, duration: Double, elapsed: Double?, shown: String

    init?(_ data: [String: Any]) {
        guard let kind = data["kind"] as? String, let key = data["key"] as? String else { return nil }
        func text(_ name: String, _ other: String = "") -> String { data[name] as? String ?? other }
        func flag(_ name: String) -> Bool { data[name] as? Bool == true }
        func number(_ name: String) -> Double? { (data[name] as? NSNumber)?.doubleValue }
        self.kind = kind
        self.key = key
        label = text("label"); self.text = text("text"); style = text("style", "body"); tone = text("tone", "outline")
        icon = data["icon"] as? String
        disabled = flag("disabled"); live = flag("live"); submit = flag("submit"); on = flag("value")
        written = data["value"] as? String; seq = data["seq"] as? Int ?? 0; input = text("input", "text")
        placeholder = data["placeholder"] as? String; max = number("max"); complete = data["complete"] as? String
        options = (data["options"] as? [[String: Any]] ?? []).compactMap { row in
            guard let value = row["value"] as? String else { return nil }
            return FormOption(value: value, label: row["label"] as? String ?? "", icon: row["icon"] as? String)
        }
        segmented = flag("segmented")
        owner = text("owner"); name = text("name"); avatar = data["avatar"] as? String; banner = data["banner"] as? String
        color = data["color"] as? String; only = data["only"] as? String; media = text("media")
        detail = data["detail"] as? String; art = data["art"] as? [String] ?? []; end = data["end"] as? String; fixed = flag("fixed")
        face = (data["face"] as? [String: Any]).flatMap(FormPerson.init)
        actions = (data["actions"] as? [[String: Any]] ?? []).compactMap(FormAction.init)
        items = (data["items"] as? [[String: Any]] ?? []).compactMap(FormAction.init)
        size = data["size"] as? Int ?? 0; bits = text("bits")
        self.number = number("value") ?? 0; min = number("min") ?? 0; step = number("step") ?? 1; length = number("length") ?? 0
        duration = number("duration") ?? 0; elapsed = number("elapsed"); shown = text("shown")
    }

    var symbol: String? { icon.flatMap(Self.symbol) }
    static func symbol(_ name: String) -> String? {
        ["back": "chevron.left", "next": "arrow.right", "retry": "arrow.clockwise", "lock": "lock.fill", "globe": "globe",
         "mail": "envelope.fill", "check": "checkmark", "close": "xmark", "search": "magnifyingglass", "share": "square.and.arrow.up",
         "copy": "doc.on.doc", "play": "play.fill", "trash": "trash", "stop": "stop.fill", "camera": "camera.fill", "image": "photo.badge.plus",
         "eye": "eye", "heart": "heart.fill", "music": "music.note", "plus": "plus", "reset": "arrow.counterclockwise",
         "up": "chevron.up", "down": "chevron.down", "qr": "qrcode", "flag": "flag.fill", "bookmark": "bookmark.fill", "shuffle": "shuffle",
         "edit": "pencil", "download": "arrow.down.circle", "logout": "rectangle.portrait.and.arrow.right"][name]
    }
}

/// Colours of the surface under the form: the app theme or the palette of the visible profile.
struct FormInk: Equatable {
    let text: Color, muted: Color, lift: Color, hair: Color, accent: Color, onAccent: Color, danger: Color
    let surface: Color, minimal: Bool
    func radius(_ value: CGFloat) -> CGFloat { minimal ? 4 : value }
}

/// What a control sends back. The owner adds the route and the visit.
typealias FormInput = @MainActor (_ key: String, _ value: Any?, _ seq: Int?) -> Void

struct FriendsFormNodes: View {
    let form: FriendsFormView, ink: FormInk, host: any FormHost
    /// A system picker is still on screen. Two presentations at once would lose the second one.
    var waiting = false
    let input: FormInput
    /// Runs when the dialog has left the screen.
    var closed: @MainActor () -> Void = {}
    @State private var last: FormSheet?

    var body: some View {
        FormList(nodes: form.nodes, route: form.route, ink: ink, host: host, input: input)
            .onChange(of: form.sheet, initial: true) { _, next in if let next { last = next } }
            .sheet(isPresented: Binding(get: { form.sheet != nil && !waiting }, set: { if !$0, form.sheet != nil { input("@dismiss", nil, nil) } }),
                   onDismiss: closed) {
                // The last content stays while the dialog leaves.
                if let sheet = form.sheet ?? last {
                    FormSheetPage(sheet: sheet, route: form.route, ink: ink, host: host, input: input)
                        .interactiveDismissDisabled(sheet.locked)
                }
            }
    }
}

struct FormList: View {
    let nodes: [FormNode], route: String, ink: FormInk, host: any FormHost
    let input: FormInput
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(nodes) { node in
                // The buttons of a row keep working when the row itself does not.
                control(node).disabled(node.disabled && node.kind != "row").accessibilityIdentifier("friends.form." + node.key)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func control(_ node: FormNode) -> some View {
        switch node.kind {
        case "button": FormButton(label: node.label, symbol: node.symbol, tone: node.tone, ink: ink) {
            if node.submit { focus = nil }
            input(node.key, nil, nil)
        }
        case "field": FormField(node: node, ink: ink, focus: $focus, last: fields.last == node.key, input: input) { next(node.key) }
        case "toggle":
            Toggle(isOn: Binding(get: { node.on }, set: { input(node.key, $0, nil) })) {
                caption(node.label, ink.text, 15)
            }
            .toggleStyle(.switch).tint(ink.accent)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
        case "select": if node.segmented { segments(node) } else { menu(node) }
        case "details":
            DisclosureGroup { caption(node.text, ink.muted, 14).padding(.top, 6) } label: { caption(node.label, ink.text, 15, bold: true) }
                .disclosureGroupStyle(FormDisclosure(ink: ink))
        case "progress": ProgressView().progressViewStyle(.linear).tint(ink.accent).accessibilityLabel(Text(verbatim: node.label))
        case "portrait": FormPortrait(node: node, ink: ink, host: host, input: input)
        case "crop": FormCrop(node: node, route: route, ink: ink, host: host)
        case "row": FormRow(node: node, ink: ink, host: host, input: input)
        case "actions": FormActions(node: node, ink: ink, input: input)
        case "code": FormCode(node: node, ink: ink)
        case "qr": FormQr(node: node)
        case "cover": FormCover(node: node, ink: ink)
        case "slider": FormSlider(node: node, ink: ink, input: input)
        case "color": FormColor(node: node, ink: ink, input: input)
        case "clip": FormClip(node: node, ink: ink, input: input)
        default: words(node)
        }
    }

    private var fields: [String] { nodes.filter { $0.kind == "field" }.map(\.key) }

    /// Return goes to the next field, and from the last one runs the main action.
    private func next(_ key: String) {
        if let index = fields.firstIndex(of: key), index + 1 < fields.count { focus = fields[index + 1]; return }
        focus = nil
        if let submit = nodes.first(where: { $0.submit && !$0.disabled }) { input(submit.key, nil, nil) }
    }

    private func caption(_ text: String, _ color: Color, _ size: CGFloat, bold: Bool = false) -> some View {
        Text(verbatim: text).formFont(size, bold: bold).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func words(_ node: FormNode) -> some View {
        switch node.style {
        case "heading": caption(node.text, ink.text, 18, bold: true).accessibilityAddTraits(.isHeader)
        case "hint": caption(node.text, ink.muted, 13)
        case "error": caption(node.text, ink.danger, 14)
        case "note": caption(node.text, ink.text, 14).padding(14)
            .background(ink.lift, in: RoundedRectangle(cornerRadius: ink.radius(13), style: .continuous))
        default: caption(node.text, ink.text, 15).accessibilityAddTraits(node.live ? .updatesFrequently : [])
        }
    }

    private func segments(_ node: FormNode) -> some View {
        HStack(spacing: 8) {
            ForEach(node.options, id: \.value) { option in
                let on = option.value == node.written
                let shape = RoundedRectangle(cornerRadius: ink.radius(14), style: .continuous)
                Button { input(node.key, option.value, nil) } label: {
                    HStack(spacing: 8) {
                        if let symbol = option.icon.flatMap(FormNode.symbol) { Image(systemName: symbol).accessibilityHidden(true) }
                        Text(verbatim: option.label)
                    }
                    .formFont(14, bold: true).foregroundStyle(on ? ink.onAccent : ink.text)
                    .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 8)
                    .background(on ? ink.accent : ink.lift, in: shape)
                    .overlay(shape.strokeBorder(on ? .clear : ink.hair, lineWidth: 1))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("friends.form." + node.key + "." + option.value)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: node.label))
    }

    private func menu(_ node: FormNode) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius(14), style: .continuous)
        let current = node.options.first { $0.value == node.written }?.label ?? ""
        return Menu {
            Picker(selection: Binding(get: { node.written ?? "" }, set: { input(node.key, $0, nil) })) {
                ForEach(node.options, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
            } label: { Text(verbatim: node.label) }
            .pickerStyle(.inline)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: node.label).formFont(12).foregroundStyle(ink.muted)
                    Text(verbatim: current).formFont(15, bold: true).foregroundStyle(ink.text).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(ink.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 52)
            .background(ink.lift, in: shape).overlay(shape.strokeBorder(ink.hair, lineWidth: 1)).contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: node.label)).accessibilityValue(Text(verbatim: current))
    }
}

struct FormButton: View {
    let label: String, symbol: String?, tone: String, ink: FormInk
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let link = tone == "link", primary = tone == "primary"
        let color = tone == "danger" ? ink.danger : primary ? ink.onAccent : link ? ink.accent : ink.text
        let shape = RoundedRectangle(cornerRadius: ink.radius(22), style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(verbatim: label).multilineTextAlignment(.center)
            }
            .formFont(15, bold: true).foregroundStyle(color)
            .frame(maxWidth: link ? nil : .infinity, minHeight: 44).padding(.horizontal, link ? 0 : 16)
            .background(link ? .clear : primary ? ink.accent : ink.lift, in: shape)
            .overlay(shape.strokeBorder(link || primary ? .clear : ink.hair, lineWidth: 1))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.52)
        }
        .buttonStyle(.plain)
    }
}

/// Typing shows at once. The session replaces it only when its answer already includes the last keystroke.
private struct FormField: View {
    let node: FormNode, ink: FormInk
    let focus: FocusState<String?>.Binding
    let last: Bool
    let input: FormInput
    let submit: () -> Void
    @State private var text = ""
    @State private var seq = 0
    @State private var shown = false

    private struct Answer: Equatable { let value: String?, seq: Int }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius(14), style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: node.label).formFont(13).foregroundStyle(ink.muted).accessibilityHidden(true)
            HStack(spacing: 8) {
                editor.textFieldStyle(.plain).formFont(16).foregroundStyle(ink.text).tint(ink.accent)
                    .focused(focus, equals: node.key).onSubmit(submit)
                    .accessibilityLabel(Text(verbatim: node.label))
                    .accessibilityIdentifier("friends.form." + node.key)
                if node.input == "password" {
                    Button { shown.toggle() } label: {
                        Image(systemName: shown ? "eye.slash" : "eye").foregroundStyle(ink.muted).frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: shown ? "Ocultar contraseña" : "Mostrar contraseña"))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 46)
            .background(ink.lift, in: shape)
            .overlay(shape.strokeBorder(focus.wrappedValue == node.key ? ink.accent : ink.hair, lineWidth: 1))
        }
        .onChange(of: Answer(value: node.written, seq: node.seq), initial: true) { _, answer in
            // A password comes without a value, so the field keeps what was typed.
            guard let value = answer.value, answer.seq >= seq else { return }
            seq = answer.seq
            if text != value { text = value }
        }
    }

    private var typed: Binding<String> {
        Binding(get: { text }, set: { value in
            let next = node.max.map { String(value.prefix(Int($0))) } ?? value
            guard next != text else { return }
            text = next
            seq += 1
            input(node.key, next, seq)
        })
    }

    @ViewBuilder private var editor: some View {
        let hint = node.placeholder.map { Text(verbatim: $0).foregroundStyle(ink.muted) }
        if node.input == "password", !shown {
            SecureField("", text: typed, prompt: hint).formKeyboard(node, last: last)
        } else if node.input == "multiline" {
            TextField("", text: typed, prompt: hint, axis: .vertical).lineLimit(3...8).formKeyboard(node, last: last)
        } else {
            TextField("", text: typed, prompt: hint).formKeyboard(node, last: last)
        }
    }
}

extension View {
    func formFont(_ size: CGFloat, bold: Bool = false) -> some View {
        font(OpenfyType.font(size: size, weight: bold ? .bold : .regular, relativeTo: size >= 15 ? .body : .footnote))
    }

    @ViewBuilder fileprivate func formKeyboard(_ node: FormNode, last: Bool) -> some View {
        #if os(iOS)
        let prose = node.input == "text" || node.input == "multiline"
        textInputAutocapitalization(prose ? .sentences : .never).autocorrectionDisabled(!prose)
            .keyboardType(node.input == "email" ? .emailAddress : .default)
            .textContentType(contentType(node)).submitLabel(last ? .go : .next)
        #else
        textContentType(contentType(node)).autocorrectionDisabled(node.input != "text" && node.input != "multiline")
        #endif
    }

    #if os(iOS)
    private func contentType(_ node: FormNode) -> UITextContentType? {
        switch node.complete {
        case "email": .emailAddress
        case "username": .username
        case "current-password": .password
        case "new-password": .newPassword
        default: nil
        }
    }
    #else
    private func contentType(_ node: FormNode) -> NSTextContentType? {
        switch node.complete {
        case "username": .username
        case "current-password": .password
        case "new-password": .newPassword
        default: nil
        }
    }
    #endif
}

/// The system arrow ignores the tint and turns black on dark backgrounds.
private struct FormDisclosure: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    let ink: FriendsColors

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(still ? nil : .easeOut(duration: 0.18)) { configuration.isExpanded.toggle() } } label: {
                HStack(spacing: 8) {
                    configuration.label
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.muted)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(configuration.isExpanded ? "Expandido" : "Contraído"))
            if configuration.isExpanded { configuration.content }
        }
    }
}
