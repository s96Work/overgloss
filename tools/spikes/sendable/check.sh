#!/bin/bash
# Which ways of holding a TranslationSession compile in Swift 6 mode? Spike S2.
# The check needs a real compile: -typecheck alone skips the data-race analysis.
set -u
W=$(mktemp -d)
try() { # name, extra swiftc flags; source on stdin
  local name=$1; shift
  cat > "$W/$name.swift"
  if xcrun swiftc -c -o "$W/x.o" -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 "$@" "$W/$name.swift" 2> "$W/log"
  then echo "compiles: $name $*"; grep -E "warning:" "$W/log" | sort -u | head -5
  else echo "FAILS:    $name $*"; grep -E "error:" "$W/log" | sort -u | head -5; fi
}
body='
  func run(_ texts: [String]) async throws -> [String] {
    let s = session ?? TranslationSession(installedSource: .init(identifier: "ko"), target: .init(identifier: "en"))
    session = s
    let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: "\($0)") }
    var out: [String] = []
    for try await r in s.translate(batch: requests) { out.append(r.targetText) }
    out.append(try await s.translate("x").targetText)
    return out
  }
  func stop() { session?.cancel(); session = nil }
  private var session: TranslationSession?
}'
printf 'import Translation\nactor Engine {%s\n' "$body" | try actor_stored
printf '@preconcurrency import Translation\nactor Engine {%s\n' "$body" | try actor_stored_preconcurrency
printf 'import Translation\nactor Engine {%s\n' "$body" | try actor_stored_nonsending -enable-upcoming-feature NonisolatedNonsendingByDefault
printf 'import Translation\n@MainActor final class Engine {%s\n' "$body" | try mainactor_stored
printf '@preconcurrency import Translation\n@MainActor final class Engine {%s\n' "$body" | try mainactor_stored_preconcurrency
printf 'import Translation\nfinal class Box {%s\n' "$body" | try nonisolated_class
availability='
  func check() async -> Int { await a.supportedLanguages.count }
  private let a = LanguageAvailability()
}'
printf 'import Translation\nactor Checker {%s\n' "$availability" | try availability_actor_stored
printf '@preconcurrency import Translation\nactor Checker {%s\n' "$availability" | try availability_actor_stored_preconcurrency
printf 'import Translation\nactor Checker {%s\n' "$availability" | try availability_actor_stored_nonsending -enable-upcoming-feature NonisolatedNonsendingByDefault
printf 'import Translation\nfunc check() async -> Int { let a = LanguageAvailability(); return await a.supportedLanguages.count }\n' | try availability_local
printf 'import Translation\nactor Engine {\n  func run(_ t: String) async throws -> String {\n    let s = TranslationSession(installedSource: .init(identifier: "ko"), target: nil)\n    return try await s.translate(t).targetText\n  }\n}\n' | try session_local_in_actor
printf 'import Translation\nactor Engine {\n  private nonisolated(unsafe) var session: TranslationSession?\n  func run(_ t: String) async throws -> String {\n    let s = session ?? TranslationSession(installedSource: .init(identifier: "ko"), target: nil)\n    session = s\n    return try await s.translate(t).targetText\n  }\n}\n' | try session_unsafe_stored
printf 'import Translation\nstruct Holder: @unchecked Sendable { let session: TranslationSession }\nactor Engine {\n  private var held: Holder?\n  func run(_ t: String) async throws -> String {\n    let h = held ?? Holder(session: TranslationSession(installedSource: .init(identifier: "ko"), target: nil))\n    held = h\n    return try await h.session.translate(t).targetText\n  }\n}\n' | try session_in_unchecked_box
exit 0
