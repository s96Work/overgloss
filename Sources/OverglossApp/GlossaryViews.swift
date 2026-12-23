import OverglossCore
import SwiftUI
import UniformTypeIdentifiers

/// The settings page with the user's own fixed translations.
struct GlossarySettings: View {
    let model: AppModel
    @State private var query = ""
    @State private var selection: Set<UUID> = []
    @State private var edited: GlossaryEntry?
    @State private var isImporting = false
    @State private var exported: GlossaryDocument?
    @State private var message: String?

    private var entries: [GlossaryEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return model.settings.glossary.entries }
        return model.settings.glossary.entries.filter { entry in
            let text = "\(entry.term) \(entry.translation)".lowercased()
            return words.allSatisfy(text.contains)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your own translations for names and terms. Apple Translation uses an entry only when it is the whole text, such as a button. The local AI also uses it inside sentences, most of the time.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.settings.glossary.entries.isEmpty {
                TextField("Search", text: $query, prompt: Text("Search"))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search the glossary")
            }
            list
            HStack {
                Button("Add…") { edited = GlossaryEntry(term: "", target: model.settings.target) }
                    .keyboardShortcut("n")
                Button("Edit…") { edited = chosen.first }.disabled(chosen.count != 1)
                Button("Remove") { remove(selection) }.disabled(chosen.isEmpty)
                Spacer()
                Button("Import…") { isImporting = true }
                Menu("Export") {
                    Button("As CSV…") { export(.csv) }
                    Button("As TSV…") { export(.tsv) }
                }
                .fixedSize()
                .disabled(model.settings.glossary.entries.isEmpty)
            }
            if let message { Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(20)
        .sheet(item: $edited) { entry in
            GlossaryEditor(entry: entry, languages: model.translatable) { save($0) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            if case .success(let file) = result { read(file) }
        }
        .fileExporter(
            isPresented: Binding { exported != nil } set: { if !$0 { exported = nil } }, document: exported,
            contentType: exported?.kind == .tsv ? .tabSeparatedText : .commaSeparatedText, defaultFilename: "Overgloss Glossary"
        ) { result in
            if case .failure = result { say("The file couldn’t be saved. Choose another folder and try again.") }
        }
    }

    private var chosen: [GlossaryEntry] { entries.filter { selection.contains($0.id) } }

    @ViewBuilder private var list: some View {
        if entries.isEmpty {
            Text(query.isEmpty ? "No entries yet. Add one, or import a CSV or TSV file with a term, its translation and a language code in each row." : "No matches.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
        } else {
            List(entries, selection: $selection) { entry in GlossaryRow(entry: entry) }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if ids.count == 1, let entry = entries.first(where: { ids.contains($0.id) }) { Button("Edit…") { edited = entry } }
                    if !ids.isEmpty { Button("Remove", role: .destructive) { remove(ids) } }
                } primaryAction: { ids in
                    // A double click, or Return.
                    edited = entries.first { ids.contains($0.id) }
                }
                .onDeleteCommand { remove(selection) }
                .accessibilityLabel("Glossary entries")
        }
    }

    private func remove(_ ids: Set<UUID>) {
        let visible = Set(entries.map(\.id))
        model.settings.glossary.entries.removeAll { ids.contains($0.id) && visible.contains($0.id) }
        selection = []
    }

    /// A changed entry keeps its place; one with the same term and language as another takes that one's place.
    private func save(_ entry: GlossaryEntry) {
        var glossary = model.settings.glossary
        if let index = glossary.entries.firstIndex(where: { $0.id == entry.id }) {
            glossary.entries[index] = entry.tidy
            glossary.entries.removeAll { $0.id != entry.id && $0.tidy.term == entry.tidy.term && $0.target == entry.target }
        } else if glossary.merge([entry]).refused > 0 {
            return say("The glossary is full. It holds \(Glossary.maxEntries) entries. Remove some first.")
        }
        model.settings.glossary = glossary
        message = nil
    }

    private func export(_ kind: GlossaryFile.Kind) { exported = GlossaryDocument(glossary: model.settings.glossary, kind: kind) }

    private func read(_ file: URL) {
        let isOpen = file.startAccessingSecurityScopedResource()
        defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= GlossaryFile.maxBytes else { return say(GlossaryFile.Problem.tooLarge.userMessage) }
        guard let data = FileManager.default.contents(atPath: file.path) else {
            return say("The file couldn’t be opened. Copy it to another folder and try again.")
        }
        do {
            let content = try GlossaryFile.read(data)
            say(Self.summary(model.settings.glossary.merge(content.entries), skipped: content.skipped))
        } catch {
            say(error.userMessage)
        }
    }

    static func summary(_ change: Glossary.Change, skipped: Int) -> String {
        var parts = ["\(change.added) added", "\(change.replaced) replaced"]
        if skipped > 0 { parts.append("\(skipped) skipped, because the term, its translation or a known language code is missing") }
        if change.refused > 0 { parts.append("\(change.refused) left out, because the glossary holds \(Glossary.maxEntries)") }
        return parts.joined(separator: ", ") + "."
    }

    private func say(_ text: String) {
        message = text
        announce(text)
    }
}

private struct GlossaryRow: View {
    let entry: GlossaryEntry

    var body: some View {
        HStack(spacing: 12) {
            Text(entry.term).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if entry.isKept { Text("Keep as it is").foregroundStyle(.secondary) } else { Text(entry.translation) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if entry.isForWholeTextOnly { Text("Whole text only").font(.caption).foregroundStyle(.secondary) }
            Text(entry.target?.displayName() ?? "Every language").foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 130, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Adds or changes one entry.
struct GlossaryEditor: View {
    @State private var entry: GlossaryEntry
    private let languages: [LanguageTag]
    private let isNew: Bool
    private let save: (GlossaryEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    init(entry: GlossaryEntry, languages: [LanguageTag], save: @escaping (GlossaryEntry) -> Void) {
        _entry = State(initialValue: entry)
        self.languages = languages
        isNew = entry.term.isEmpty
        self.save = save
    }

    /// Also a language that isn't on the list, from an imported file.
    private var choices: [LanguageTag] {
        guard let target = entry.target, !languages.contains(target) else { return languages }
        return [target] + languages
    }

    private var isTooLong: Bool { max(entry.term.count, entry.translation.count) > GlossaryEntry.maxLength }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Term", text: $entry.term)
                    Toggle("Keep as it is", isOn: $entry.isKept)
                    if !entry.isKept { TextField("Translation", text: $entry.translation) }
                    Toggle("Also use inside sentences", isOn: Binding { !entry.isForWholeTextOnly } set: { entry.isForWholeTextOnly = !$0 })
                    Picker("When translating into", selection: $entry.target) {
                        Text("Every language").tag(LanguageTag?.none)
                        Divider()
                        ForEach(choices, id: \.self) { Text($0.displayName()).tag(LanguageTag?.some($0)) }
                    }
                } footer: {
                    Text(isTooLong
                        ? "That is too long. Use up to \(GlossaryEntry.maxLength) letters."
                        : "Found as a whole word. A term in small letters is also found with capitals. Turn “inside sentences” off for words with several meanings, such as “run”: the AI would use your word for all of them.")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(isTooLong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    save(entry)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!entry.isUsable)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460, height: 370)
    }
}

/// The glossary on its way into a file the user picked.
struct GlossaryDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .tabSeparatedText]
    let glossary: Glossary
    let kind: GlossaryFile.Kind

    init(glossary: Glossary, kind: GlossaryFile.Kind) {
        self.glossary = glossary
        self.kind = kind
    }

    init(configuration: ReadConfiguration) throws {
        glossary = Glossary(try GlossaryFile.read(configuration.file.regularFileContents ?? Data()).entries)
        kind = configuration.contentType == .tabSeparatedText ? .tsv : .csv
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: GlossaryFile.write(glossary, as: kind))
    }
}
