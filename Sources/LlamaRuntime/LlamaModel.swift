import Foundation
import HelperCore
import LlamaNative

/// Hy-MT3, or any GGUF model, through llama.cpp.
public final class LlamaModel: NativeModel {
    private let native: OpaquePointer
    private let contextTokens: Int

    /// Reads the file through the open handle. The model stays usable after the handle is closed.
    public init(_ file: FileHandle, _ spec: ModelSpec, threads: Int32? = nil) throws {
        guard let size = Int32(exactly: spec.contextTokens), size > 0 else { throw HelperFailure.loadFailed }
        let options = og_open_options(
            context_tokens: size, threads: threads ?? Self.fastCores, use_gpu: spec.useGPU)
        guard let native = og_llama_open(file.fileDescriptor, options) else { throw HelperFailure.loadFailed }
        self.native = native
        contextTokens = spec.contextTokens
    }

    deinit { og_llama_close(native) }

    public var isOnGPU: Bool { og_llama_is_on_gpu(native) }

    public func countTokens(_ text: String) -> Int { Int(og_llama_count(native, text)) }

    /// The fast cores only: waiting for a slow one makes every token slower.
    private static var fastCores: Int32 {
        #if canImport(Darwin)
        var count: Int32 = 0, size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 { return count }
        #endif
        return Int32(max(1, ProcessInfo.processInfo.activeProcessorCount))
    }

    private final class Calls {
        let shouldStop: () -> Bool
        let wrote: (String) -> Void
        var text = ""
        init(_ shouldStop: @escaping () -> Bool, _ wrote: @escaping (String) -> Void) {
            self.shouldStop = shouldStop
            self.wrote = wrote
        }
    }

    public func generate(
        _ request: GenerateRequest, shouldStop: @escaping () -> Bool, wrote: @escaping (String) -> Void
    ) throws -> GenerateResult {
        let calls = Calls(shouldStop, wrote)
        // Taking megabytes apart into tokens would block the helper for minutes, and they can't fit anyway.
        for part in [request.before, request.text, request.after, request.measured] where part.utf8.count > contextTokens * 16 {
            throw HelperFailure.tooLong
        }
        let wanted = Double(countTokens(request.measured)) * request.lengthFactor + Double(request.extraTokens)
        let limit = Int32(max(1, min(wanted, Double(contextTokens))))
        var stats = og_stats()
        let status = request.before.withCString { before in
            request.after.withCString { after in
                request.text.withCString { text in
                    let native = og_request(
                        before: before, after: after, text: text, max_tokens: limit,
                        temperature: request.sampling.temperature, top_p: request.sampling.topP,
                        repeat_penalty: request.sampling.repeatPenalty, top_k: request.sampling.topK,
                        seed: request.sampling.seed)
                    return og_llama_generate(
                        self.native, native, Unmanaged.passUnretained(calls).toOpaque(),
                        { user in user.map { Unmanaged<Calls>.fromOpaque($0).takeUnretainedValue().shouldStop() } ?? true },
                        { user, bytes, length in
                            guard let user else { return }
                            let calls = Unmanaged<Calls>.fromOpaque(user).takeUnretainedValue()
                            let piece = String(
                                decoding: UnsafeRawBufferPointer(start: bytes, count: length), as: UTF8.self)
                            calls.text += piece
                            calls.wrote(piece)
                        }, &stats)
                }
            }
        }
        switch status {
        case OG_OK:
            return GenerateResult(
                text: calls.text, isComplete: stats.ended, promptTokens: Int(stats.prompt_tokens),
                newTokens: Int(stats.new_tokens), firstMilliseconds: stats.first_ms, writeMilliseconds: stats.write_ms)
        case OG_TOO_LONG: throw HelperFailure.tooLong
        case OG_STOPPED: throw HelperFailure.cancelled
        default: throw HelperFailure.failed
        }
    }
}
