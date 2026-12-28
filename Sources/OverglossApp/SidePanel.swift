import AppKit
import Observation
import OverglossCore
import SwiftUI

/// The list of originals and translations beside the translated area.
@MainActor
@Observable
final class SidePanelModel {
    private(set) var list = BlockList()
    private(set) var isWorking = false
    var query = ""
    var selection: Set<Int> = [] {
        didSet { if selection != oldValue { onSelect(selection) } }
    }
    /// Goes up when the search field should get the focus. 0 when nobody asked since the list opened.
    private(set) var searchRequests = 0
    /// Goes up when the rows should get the focus.
    private(set) var rowRequests = 0
    @ObservationIgnored var onSelect: (Set<Int>) -> Void = { _ in }
    let speech: ReadAloudModel

    init(speech: ReadAloudModel = ReadAloudModel()) { self.speech = speech }

    var visible: [BlockList.Row] { list.matching(query) }

    func show(_ snapshot: JobSnapshot) {
        list = BlockList(snapshot)
        isWorking = !snapshot.phase.isFinished
        selection.formIntersection(list.rows.map(\.id))
    }

    func reset() {
        list = BlockList()
        isWorking = false
        query = ""
        closed()
    }

    func search() { searchRequests += 1 }

    /// From the search field into the rows, starting at the first.
    func goToRows() {
        if selection.isDisjoint(with: visible.map(\.id)), let first = visible.first { selection = [first.id] }
        rowRequests += 1
    }

    /// The list was hidden. Opened with the mouse next time, it leaves the focus where it is.
    func closed() {
        selection = []
        searchRequests = 0
        rowRequests = 0
    }

    /// The chosen rows, or all of them.
    func text(original: Bool) -> String { list.text(of: selection, visible: visible, original: original) }
    func parts(original: Bool) -> [SpeechPart] {
        // A search that found nothing must not read everything.
        visible.isEmpty ? [] : list.parts(of: selection, visible: visible, original: original)
    }
}

struct SidePanelView: View {
    enum Action {
        case close
        case copy(String)
        case read(original: Bool)
        case readRow(Int, original: Bool)
    }

    @Bindable var model: SidePanelModel
    let perform: (Action) -> Void
    private enum Place { case search, rows }
    @FocusState private var focus: Place?

    init(model: SidePanelModel, perform: @escaping (Action) -> Void) {
        self.model = model
        self.perform = perform
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField(tr("Search"), text: $model.query, prompt: Text(tr("Search")))
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .search)
                    .accessibilityLabel(tr("Search original and translation"))
                ReadAloudMenu(speech: model.speech) { perform(.read(original: $0)) }
                    .menuStyle(.borderlessButton)
                    .buttonStyle(.borderless)
                    .disabled(model.visible.isEmpty && !model.speech.isReading)
                Menu {
                    Button(tr("Copy Translation")) { perform(.copy(model.text(original: false))) }
                    Button(tr("Copy Original")) { perform(.copy(model.text(original: true))) }
                } label: {
                    Label(tr("Copy"), systemImage: "doc.on.doc").labelStyle(.iconOnly)
                } primaryAction: {
                    perform(.copy(model.text(original: false)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(model.visible.isEmpty)
                .help(model.selection.isEmpty ? tr("Copy all rows (⌘C)") : tr("Copy the chosen rows (⌘C)"))
                .accessibilityLabel(tr("Copy"))
                Button { perform(.close) } label: { Image(systemName: "sidebar.right") }
                    .buttonStyle(.borderless)
                    .help(tr("Hide the side panel"))
                    .accessibilityLabel(tr("Hide the side panel"))
            }
            .padding(12)
            Divider()
            rows
        }
        .floating(RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Originals and translations"))
        // A task also runs when the list has just appeared: ⌘F opens it and searches in one go.
        .task(id: model.searchRequests) { if model.searchRequests > 0 { focus = .search } }
        .task(id: model.rowRequests) { if model.rowRequests > 0 { focus = .rows } }
    }

    @ViewBuilder private var rows: some View {
        let visible = model.visible
        if visible.isEmpty {
            Group {
                if model.isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text(model.query.isEmpty ? tr("Nothing translated yet.") : tr("No matches.")).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(visible, selection: $model.selection) { row in
                SidePanelRow(row: row)
                    .contextMenu {
                        Button(tr("Copy Translation")) { perform(.copy(row.translation ?? row.original)) }
                        Button(tr("Copy Original")) { perform(.copy(row.original)) }
                        Divider()
                        if model.speech.isReading {
                            Button(tr("Stop Reading")) { model.speech.stop() }
                        } else {
                            Button(tr("Read Translation Aloud")) { perform(.readRow(row.id, original: false)) }
                                .disabled(row.translation == nil)
                            Button(tr("Read Original Aloud")) { perform(.readRow(row.id, original: true)) }
                        }
                    }
            }
            .focused($focus, equals: .rows)
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct SidePanelRow: View {
    let row: BlockList.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let translation = row.translation {
                line(translation)
            } else if let problem = row.problem {
                Text(problem).italic()
            } else {
                Text(tr("Translating…")).foregroundStyle(.secondary)
            }
            line(row.original).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            BlockSpeech.text(translation: row.translation ?? row.problem ?? tr("Translating…"), original: row.original))
    }

    private func line(_ text: String) -> some View { DirectedText(text).fixedSize(horizontal: false, vertical: true) }
}

/// Keeps scrolling past the end of the list from closing the overlay.
@MainActor
final class SidePanelHost: NSHostingView<SidePanelView> {
    override func scrollWheel(with event: NSEvent) {}
}
