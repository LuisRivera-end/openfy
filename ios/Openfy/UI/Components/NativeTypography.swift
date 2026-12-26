import SwiftUI
#if os(macOS)
struct NavigationTitleFont: View {
    var body: some View { EmptyView() }
}

struct FontAwareSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(values, id: \.self) { value in
                Text(LocalizedStringKey(title(value))).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}
#else
import UIKit

/// Keep the system navigation bar's large-to-inline transition. Apply fonts to
/// this navigation stack only, including changes made while the page is open.
struct NavigationTitleFont: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.choice = context.environment.openfyFontChoice
        controller.apply()
    }

    final class Controller: UIViewController {
        var choice = AppearancePreferences.FontChoice.openfy

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        func apply() {
            guard let bar = navigationController?.navigationBar else { return }
            let inline = AppearancePreferences.uiFont(choice, size: 17, weight: .semibold)
            let large = AppearancePreferences.uiFont(choice, size: 34, weight: .bold)
            var title = bar.titleTextAttributes ?? [:]
            var expanded = bar.largeTitleTextAttributes ?? [:]
            if (title[.font] as? UIFont) != inline {
                title[.font] = inline
                bar.titleTextAttributes = title
            }
            if (expanded[.font] as? UIFont) != large {
                expanded[.font] = large
                bar.largeTitleTextAttributes = expanded
            }
        }
    }
}

/// Segmented Picker ignores SwiftUI's font environment. Keep native tracking
/// and accessibility, with the selected family for both segment states.
struct FontAwareSegments<Value: Hashable>: UIViewRepresentable {
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: values.map(title))
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.parent = self
        let choice = context.environment.openfyFontChoice
        for (index, value) in values.enumerated() {
            let label = String(localized: String.LocalizationValue(title(value)), locale: context.environment.locale)
            if control.titleForSegment(at: index) != label { control.setTitle(label, forSegmentAt: index) }
        }
        control.setTitleTextAttributes([.font: AppearancePreferences.uiFont(choice, size: 13, weight: .regular)],
                                       for: .normal)
        control.setTitleTextAttributes([.font: AppearancePreferences.uiFont(choice, size: 13, weight: .semibold)],
                                       for: .selected)
        control.selectedSegmentIndex = values.firstIndex(of: selection) ?? UISegmentedControl.noSegment
    }

    final class Coordinator: NSObject {
        var parent: FontAwareSegments
        init(_ parent: FontAwareSegments) { self.parent = parent }

        @objc func changed(_ sender: UISegmentedControl) {
            let index = sender.selectedSegmentIndex
            if parent.values.indices.contains(index) { parent.selection = parent.values[index] }
        }
    }
}
#endif
