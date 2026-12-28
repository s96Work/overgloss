import OverglossCore
import SwiftUI

/// Holds a setup step's controls, all as wide as the page.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .labeledContentStyle(SpreadRow())
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}

/// The label at the left edge and its control at the right one, as in settings.
private struct SpreadRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
        }
    }
}

struct StepDots: View {
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { step in
                Circle().fill(step == index ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Step \(index + 1) of \(count)"))
    }
}

/// A checkbox before its name, also inside forms, where macOS would put a switch after it. In columns nobody
/// could tell which name such a switch belongs to.
struct CheckRow<Label: View>: View {
    let title: String
    @Binding var isOn: Bool
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
            label.onTapGesture { isOn.toggle() }.accessibilityHidden(true)
        }
    }
}

extension CheckRow where Label == Text {
    init(title: String, isOn: Binding<Bool>) {
        self.init(title: title, isOn: isOn) { Text(title) }
    }
}
