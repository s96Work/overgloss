import EngineLlama
import OverglossCore
import SwiftUI

/// One AI model with its state, and what can be done with it.
struct ModelRow: View {
    let ai: LocalAI
    let model: AIModel
    /// Settings also let the user choose and remove models.
    var isFull = false
    var choose: (AIModel) -> Void = { _ in }
    @State private var isAskingToRemove = false

    private var state: DownloadState { ai.state(of: model) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    // The name means something only to those who compare models.
                    Text(isFull ? "\(model.name), \(ByteText.short(model.bytes))" : tr("AI model, \(ByteText.short(model.bytes))"))
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                buttons
            }
            if case .downloading(let received, let total) = state {
                ProgressView(value: Double(received), total: Double(max(total, received, 1)))
                    .accessibilityLabel(tr("Download of \(model.name)"))
            }
            if let problem {
                Label(problem.message(for: tr("The AI model")), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(tr("Remove \(model.name)?"), isPresented: $isAskingToRemove) {
            Button(tr("Remove"), role: .destructive) { Task { await ai.remove(model) } }
        } message: {
            Text(tr("This frees \(ByteText.short(model.bytes)). You can download it again."))
        }
    }

    private var problem: DownloadProblem? {
        switch state {
        case .paused(_, _, let problem): problem
        case .failed(let problem): problem
        default: nil
        }
    }

    private var detail: String {
        guard state == .ready else {
            guard state == .notDownloaded else { return state.text }
            return isFull ? model.summary : "\(model.name). \(model.summary)"
        }
        var parts = [isFull && ai.inUse == model ? tr("In use") : tr("Ready")]
        if let speed = ai.speeds[model.id] {
            parts.append(speed < ModelAdvisor.comfortableSpeed ? tr("slow on this Mac") : tr("fast on this Mac"))
            if isFull { parts.append(tr("\(Int(speed.rounded())) tokens a second")) }
        } else if ai.isMeasuring {
            parts.append(tr("trying it out…"))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var buttons: some View {
        switch state {
        case .notDownloaded:
            Button(tr("Download")) { ai.download(model) }.accessibilityLabel(tr("Download \(model.name)"))
        case .downloading:
            Button(tr("Pause")) { ai.pause(model) }
        case .checking:
            ProgressView().controlSize(.small)
        case .paused:
            Button(tr("Resume")) { ai.download(model) }
            Button(tr("Delete"), role: .destructive) { Task { await ai.remove(model) } }
        case .failed:
            Button(tr("Try Again")) { ai.download(model) }
        case .ready:
            if isFull {
                if ai.inUse != model { Button(tr("Use This")) { choose(model) } }
                Button(tr("Remove…")) { isAskingToRemove = true }.accessibilityLabel(tr("Remove \(model.name)"))
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            }
        }
    }
}

struct EngineSettings: View {
    let model: AppModel
    @State private var isSettingUpCloud = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker(tr("Translate with"), selection: $model.settings.engine) {
                    Text(tr("Automatic")).tag(EnginePreference.automatic)
                    Text(tr("Local AI for everything")).tag(EnginePreference.preferAI)
                    if model.settings.cloud.isOn { Text(tr("Claude, in the cloud")).tag(EnginePreference.cloud) }
                }
            } footer: {
                Text(
                    model.settings.usesCloud
                        ? tr("The text of every area you translate is sent to Anthropic, except from the apps below. A failure is never repaired by another engine without asking you.")
                        : tr("Automatic uses Apple Translation, and the local AI for Chinese and for languages Apple doesn’t have. Both work on this Mac and send nothing anywhere.")
                )
                .foregroundStyle(.secondary)
            }
            if model.settings.cloud.isOn { CloudSections(model: model) }
            Section {
                ForEach(model.ai.listed) { entry in
                    ModelRow(ai: model.ai, model: entry, isFull: true) { model.settings.aiModel = $0.id }
                }
            } header: {
                Text(tr("Local AI models"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let suggestion = model.ai.suggestion {
                        Text(
                            suggestion == ModelCatalog.small
                                ? tr("Start with \(suggestion.name). The app then knows how fast this Mac is.")
                                : tr("This Mac is fast enough for \(suggestion.name), which translates better."))
                    }
                    Text(tr("Models come from huggingface.co. The site sees your internet address and which file you get, never your text."))
                }
                .foregroundStyle(.secondary)
            }
            if !model.settings.cloud.isOn { CloudOffer(model: model, isSettingUp: $isSettingUpCloud) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isSettingUpCloud) { CloudSetupView(model: model) }
    }
}

/// The small window behind the overlay's Download button, when the local AI is what's missing.
struct ModelDownloadView: View {
    let ai: LocalAI
    let model: AIModel
    let finished: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("The AI model")).font(.headline)
            Text(tr("It translates the languages Apple doesn’t have, on this Mac. It is downloaded once, from huggingface.co, and then works without a connection."))
                .fixedSize(horizontal: false, vertical: true)
            ModelRow(ai: ai, model: model)
            HStack {
                Text(tr("You can close this window. The download goes on.")).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Close")) { finished(false) }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { ai.download(model) }
        .onChange(of: ai.state(of: model), initial: true) { _, state in
            if state == .ready { finished(true) }
        }
    }
}
