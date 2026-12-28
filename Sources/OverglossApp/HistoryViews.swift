import OverglossCore
import OverglossMac
import SwiftUI

extension HistoryPolicy {
    static func title(_ days: Int) -> String { days == 1 ? tr("1 day") : tr("\(days) days") }
}

/// The part of the privacy settings about the history.
struct HistorySettings: View {
    let model: AppModel
    @State private var asksAboutOld = false
    @State private var asksAboutAll = false

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle(tr("Keep a history of translations"), isOn: Binding { model.settings.history.isOn } set: { isOn in
                model.settings.history.isOn = isOn
                asksAboutOld = !isOn && model.history.hasEntries
            })
            // On the switch, not on the section: that would ask once for each row.
            .confirmationDialog(tr("Delete the saved history too?"), isPresented: $asksAboutOld) {
                Button(tr("Delete All"), role: .destructive) { model.history.deleteAll() }
                Button(tr("Keep Until It Expires"), role: .cancel) {}
            } message: {
                Text(tr("Nothing new is saved from now on. What is there is deleted after \(HistoryPolicy.title(model.settings.history.days)), or now."))
            }
            Picker(tr("Delete entries after"), selection: $model.settings.history.days) {
                ForEach(HistoryPolicy.choices, id: \.self) { Text(HistoryPolicy.title($0)).tag($0) }
            }
            .disabled(!model.settings.history.isOn && !model.history.hasEntries)
            if model.settings.history.isOn || model.history.hasEntries {
                HStack {
                    Button(tr("Show History…")) { model.showHistory() }
                    Spacer()
                    Button(tr("Delete All…"), role: .destructive) { asksAboutAll = true }
                        .disabled(!model.history.hasEntries)
                        .confirmDeletingHistory($asksAboutAll, model.history)
                }
            }
            if model.history.hasProblem {
                Text(tr("The history couldn’t be changed. Check that the disk isn’t full, then try again.")).foregroundStyle(.red)
            }
        } header: {
            Text(tr("History"))
        } footer: {
            Text(tr("Off unless you turn it on. It saves the text and translation of everything you translate, in a file that only your user account can open. The file isn’t encrypted. Overgloss can’t recognise passwords or private messages, so they are saved too. Pictures and live areas are never saved. To leave out an app, use the window button in the toolbar."))
                .foregroundStyle(.secondary)
        }
    }
}

extension View {
    fileprivate func confirmDeletingHistory(_ isPresented: Binding<Bool>, _ history: HistoryModel) -> some View {
        confirmationDialog(tr("Delete the whole history?"), isPresented: isPresented) {
            Button(tr("Delete All"), role: .destructive) { history.deleteAll() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("You can’t undo this."))
        }
    }
}

/// The window with everything that was kept.
struct HistoryView: View {
    let model: AppModel
    let openSettings: () -> Void
    @State private var asksAboutAll = false
    private enum Place { case search, rows }
    @FocusState private var focus: Place?

    var body: some View {
        @Bindable var history = model.history
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField(tr("Search"), text: $history.query, prompt: Text(tr("Search")))
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .search)
                    .accessibilityLabel(tr("Search the history"))
                Button(tr("Delete All…")) { asksAboutAll = true }.disabled(history.entries.isEmpty)
            }
            .padding(12)
            Divider()
            if history.visible.isEmpty {
                empty
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 250)
                    Divider()
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if history.hasProblem {
                Divider()
                Text(tr("The history couldn’t be changed. Check that the disk isn’t full, then try again.")).foregroundStyle(.red).padding(8)
            }
        }
        .frame(minWidth: 560, idealWidth: 720, minHeight: 320, idealHeight: 460)
        .confirmDeletingHistory($asksAboutAll, model.history)
        .background {
            Button(tr("Search")) { focus = .search }.keyboardShortcut("f").hidden()
        }
    }

    private var list: some View {
        @Bindable var history = model.history
        return List(history.visible, selection: $history.selection) { entry in
            HistoryRow(entry: entry)
                .contextMenu {
                    Button(tr("Copy Translation")) { LocalPasteboard.copy(entry.translatedText) }
                    Button(tr("Copy Original")) { LocalPasteboard.copy(entry.originalText) }
                    Divider()
                    Button(tr("Delete"), role: .destructive) { history.delete([entry.id]) }
                }
        }
        .focused($focus, equals: .rows)
        .onDeleteCommand { history.delete(Set(history.chosen.map(\.id))) }
        .accessibilityLabel(tr("Saved translations"))
    }

    @ViewBuilder private var detail: some View {
        let chosen = model.history.chosen
        if chosen.isEmpty {
            Text(tr("Choose an entry to read it.")).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    // Lazy, because ⌘A can choose thousands.
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(chosen) { entry in
                            // One view for each entry: the numbers of its texts would come again in the next one,
                            // and a lazy stack shows what has the same number only once.
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        DirectedText(item.translation)
                                        DirectedText(item.original).font(.callout).foregroundStyle(.secondary)
                                    }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(BlockSpeech.text(translation: item.translation, original: item.original))
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                Divider()
                HStack {
                    Button(tr("Delete"), role: .destructive) { model.history.delete(Set(chosen.map(\.id))) }
                    Spacer()
                    Button(tr("Copy Original")) { copy(chosen.map(\.originalText)) }.keyboardShortcut("c", modifiers: [.command, .shift])
                    Button(tr("Copy Translation")) { copy(chosen.map(\.translatedText)) }
                        // In the search field, ⌘C belongs to the marked text.
                        .keyboardShortcut(focus == .search ? nil : KeyboardShortcut("c"))
                }
                .padding(12)
            }
        }
    }

    private func copy(_ texts: [String]) {
        LocalPasteboard.copy(texts.joined(separator: "\n"))
        announce(tr("Copied"))
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if !model.history.query.isEmpty {
                Text(tr("No matches."))
            } else if model.settings.history.isOn {
                Text(tr("Nothing here yet. What you translate from now on appears here."))
            } else {
                Text(tr("The history is off. Nothing you translate is saved."))
                Button(tr("Open Settings…"), action: openSettings)
            }
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry

    private var languages: String {
        let target = entry.target.displayName()
        return entry.source.map { tr("\($0.displayName()) to \(target)") } ?? target
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            DirectedText(entry.items.first?.translation ?? "").lineLimit(2)
            Text("\(entry.date.formatted(date: .abbreviated, time: .shortened))\n\(languages)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// Text from the screen or a translation: Arabic and Hebrew start at the right, whatever the rest of the list
/// does, and Korean words stay whole.
struct DirectedText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        let isRight = WritingDirection(of: text) == .rightToLeft
        Text(KoreanWords.glued(text))
            .multilineTextAlignment(isRight ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: isRight ? .trailing : .leading)
            .accessibilityLabel(text)
    }
}
