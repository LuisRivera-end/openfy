import SwiftUI
#if os(macOS)
import AppKit

struct NavigationTitleFont: View {
    var body: some View { EmptyView() }
}

/// A segmented Picker leaks its selection storage every time its window closes and ignores the chosen font.
struct FontAwareSegments<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: values.map(title), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        for (index, value) in values.enumerated() {
            let label = String(localized: String.LocalizationValue(title(value)), locale: context.environment.locale)
            if control.label(forSegment: index) != label { control.setLabel(label, forSegment: index) }
        }
        let font = AppearancePreferences.uiFont(context.environment.openfyFontChoice, size: 13, weight: .regular)
        if control.font != font { control.font = font }
        control.isEnabled = context.environment.isEnabled
        control.selectedSegment = values.firstIndex(of: selection) ?? -1
    }

    final class Coordinator: NSObject {
        var parent: FontAwareSegments
        init(_ parent: FontAwareSegments) { self.parent = parent }

        @MainActor @objc func changed(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            if parent.values.indices.contains(index) { parent.selection = parent.values[index] }
        }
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
