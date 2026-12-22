// The app: App Sandbox with outgoing network only. It downloads models into its
// own container and hands them to the helper as open files. Spike S5.
//   app [--real]     --real also downloads Hy-MT3 1.8B (1.9 GB)
import AppKit
import CryptoKit

setvbuf(stdout, nil, _IOLBF, 0)

struct HelperFailure: Error { let text: String }

/// One request, one answer. The error handler and the reply can never both run.
@MainActor func ask<T: Sendable>(_ connection: NSXPCConnection,
                      _ body: (HelperProtocol, @escaping @Sendable (T) -> Void) -> Void) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        let proxy = connection.remoteObjectProxyWithErrorHandler { continuation.resume(throwing: HelperFailure(text: "\($0)")) }
        guard let helper = proxy as? HelperProtocol else {
            return continuation.resume(throwing: HelperFailure(text: "wrong proxy type"))
        }
        body(helper) { continuation.resume(returning: $0) }
    }
}

let folder = URL.applicationSupportDirectory.appending(path: "Models")

@MainActor func download(_ address: String, sha256: String) async throws -> URL {
    let url = URL(string: address)!
    let target = folder.appending(path: url.lastPathComponent)
    let start = ContinuousClock.now
    let (temporary, response) = try await URLSession.shared.download(from: url)
    var hash = SHA256()
    let file = try FileHandle(forReadingFrom: temporary)
    while let part = try file.read(upToCount: 8 << 20), !part.isEmpty { hash.update(data: part) }
    let got = hash.finalize().map { String(format: "%02x", $0) }.joined()
    guard got == sha256 else { throw HelperFailure(text: "checksum of \(target.lastPathComponent) is \(got)") }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: target)
    try FileManager.default.moveItem(at: temporary, to: target)
    let size = try file.seekToEnd()
    print("downloaded \(target.lastPathComponent), \(size >> 20) MB, \(ContinuousClock.now - start), from \(response.url?.host() ?? "?")")
    return target
}

let hugging = "https://huggingface.co", github = "https://raw.githubusercontent.com/tesseract-ocr"
let connection = NSXPCConnection(serviceName: "io.github.overgloss.spike.helper")
connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
connection.interruptionHandler = { print("!! the helper stopped") }
connection.invalidationHandler = { print("!! the connection is gone") }
connection.resume()

@MainActor func say(_ text: String, _ langs: String) async throws {
    let page = draw([text], scale: 2, dark: false)
    let gray = Data(grey(page.image))
    let answer: String = try await ask(connection) { helper, done in
        helper.readLine(gray, width: page.image.width, height: page.image.height, languages: langs) { done("'\($0)' at \($1)") }
    }
    print("tesseract \(langs): wanted '\(text)', got \(answer)")
}

@MainActor func use(_ file: URL, layers: Int, prompts: [(String, String)], maxTokens: Int) async throws {
    let handle = try FileHandle(forReadingFrom: file)
    let (ok, log): (Bool, String) = try await ask(connection) { helper, done in
        helper.openModel(handle, layers: layers) { done(($0, $1)) }
    }
    try handle.close()      // the helper holds its own copy
    print("== \(file.lastPathComponent), GPU layers \(layers): \(ok ? "loaded" : "FAILED") in \(log)")
    guard ok else { return }
    for (i, (label, prompt)) in prompts.enumerated() {
        let (text, report): (String, String) = try await ask(connection) { helper, done in
            helper.run(prompt, maxTokens: maxTokens) { done(($0, $1)) }
        }
        print("\(label) => \(text)")
        print("   \(i == 0 ? report : String(report.prefix(while: { $0 != "\n" })))")
    }
}

func prompt(_ text: String, to language: String) -> String {
    "Translate the following text into \(language). Note that you should only output the translated result without any additional explanation:\n\n\(text)"
}
func prompt(_ text: String, to language: String, background: String) -> String {
    "[Background Information]\n\(background)\n\nPlease translate the following text into \(language), taking the provided background information into consideration.\n\n[Source Text]\n\(text)"
}

do {
    print("app pid \(getpid()), sandboxed: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "no")")
    print("app network: \(networkAttempt())")
    print("helper: \(try await ask(connection) { $0.facts(reply: $1) } as String)")

    let small = try await download(
        "\(hugging)/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/09816acd5d99df7be770d85ea30822623dab342c/SmolLM2-135M-Instruct-Q4_0.gguf",
        sha256: "bcc3af2849ad6095af57e9b5cd43775256efdc66e306acb529172f92d0c04b03")
    print("helper opens the model by path: \(try await ask(connection) { $0.probe(path: small.path, reply: $1) } as String)")
    print("helper opens /etc/hosts: \(try await ask(connection) { $0.probe(path: "/etc/hosts", reply: $1) } as String)")
    let home = "/Users/\(NSUserName())/overgloss-probe.txt"      // made by run.sh
    print("\(home): app \(openAttempt(home)), helper \(try await ask(connection) { $0.probe(path: home, reply: $1) } as String)")
    let plain = try small.bookmarkData()
    print("helper opens it by bookmark: \(try await ask(connection) { $0.probe(bookmark: plain, reply: $1) } as String)")

    let question = [("small model", "What is the capital of France? Answer in one short sentence. <|im_start|>")]
    try await use(small, layers: 0, prompts: question, maxTokens: 24)
    try await use(small, layers: -1, prompts: question, maxTokens: 24)

    for (language, repo, sum) in [
        ("ben", "tessdata_best/e12c65a915945e4c28e237a9b52bc4a8f39a0cec", "1cd0129288d1f74f6661c35e638e487bd146a66bb732ecd9e011e48dcb0df623"),
        ("eng", "tessdata_fast/87416418657359cb625c412a48b6e1d6d41c29bd", "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2"),
    ] {
        let handle = try FileHandle(forReadingFrom: try await download("\(github)/\(repo)/\(language).traineddata", sha256: sum))
        let _: Int = try await ask(connection) { $0.addReader(language, file: handle, reply: $1) }
    }
    try await say("ফাইলটি খুঁজে পাওয়া যায়নি", "ben")
    try await say("Google অ্যাকাউন্ট দিয়ে প্রবেশ করুন", "ben+eng")

    if CommandLine.arguments.contains("--real") {
        let real = try await download(
            "\(hugging)/tencent/Hy-MT3-1.8B-GGUF/resolve/02969629feae5b30a9c084179517a5de188f8862/Hy-MT3-1.8B-Q8_0.gguf",
            sha256: "03e246991a57d31fe01ac203331e032eabd327ffd0098e570411b811f6119af8")
        // An earlier version made the samples in docs/spikes/S4.md. This one compares
        // ways of asking: do the instructions end up in the translation?
        let labels = ["Open", "Save", "Cancel", "Share", "Back", "View", "Edit", "Post", "Close", "Run"]
        let near = "Choose a file. New folder. Recent files."
        var prompts: [(String, String)] = []
        for (code, english, chinese) in [("ko", "Korean", "韩语"), ("bn", "Bengali", "孟加拉语")] {
            for label in labels {
                prompts.append(("\(code) \(label), plain", prompt(label, to: english)))
                prompts.append(("\(code) \(label), background", prompt(label, to: english, background: near)))
                prompts.append(("\(code) \(label), Chinese plain", "将以下文本翻译为 \(chinese)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(label)"))
                prompts.append(("\(code) \(label), Chinese background", "【背景信息】\n\(near)\n\n请结合背景信息将以下文本翻译为 \(chinese)。\n\n【待翻译文本】\n\(label)"))
            }
            for (i, group) in [Array(labels.prefix(5)), Array(labels.suffix(5)),
                               ["Do you want to save the changes?", "Don't Save", "File not found", "27.3 GB available", "Turn on Wi-Fi"]].enumerated() {
                let joined = group.joined(separator: "\n⟦#⟧\n")
                prompts.append(("\(code) five blocks \(i + 1)", "Please accurately translate the following text into \(english).\nYou must retain the exact same number of delimiters in the translation. Strictly do not omit, escape, or translate these symbols, and pay close attention to their placement.\n\n\(joined)"))
                prompts.append(("\(code) five blocks \(i + 1), Chinese", "请将以下文本准确翻译为 \(chinese)。\n你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。\n\n\(joined)"))
            }
        }
        try await use(real, layers: 0, prompts: prompts, maxTokens: 128)
        // The longest answer again, on the GPU, to compare the speed.
        try await use(real, layers: -1, prompts: Array(prompts.suffix(1)), maxTokens: 128)
    }
    print("DONE")
} catch {
    print("STOPPED: \(error)")
    exit(1)
}
