import Foundation
import HelperCore
import TesseractNative

/// Tesseract with one model. Use it from one thread at a time.
public final class TesseractReader: NativeReader {
    private let reader: OpaquePointer

    /// `name` is the model's own name, such as "ben".
    public init(name: String, model: Data) throws {
        let opened = model.withUnsafeBytes { og_reader_open(name, $0.baseAddress, Int64($0.count)) }
        guard let opened else { throw HelperFailure.loadFailed }
        reader = opened
    }

    deinit { og_reader_close(reader) }

    public func read(width: Int, height: Int, pixels: Data, isRaw: Bool) -> ReadLineResult {
        let rows = pixels.withUnsafeBytes { bytes -> String in
            guard let start = bytes.bindMemory(to: UInt8.self).baseAddress,
                let found = og_reader_read(reader, start, Int32(width), Int32(height), isRaw)
            else { return "" }
            defer { og_reader_free(found) }
            return String(cString: found)
        }
        return ReadLineResult(
            words: rows.split(separator: "\n").compactMap { row in
                let cells = row.split(separator: "\t", maxSplits: 3)
                guard cells.count == 4, let confidence = Int(cells[0]), let left = Int(cells[1]), let right = Int(cells[2])
                else { return nil }
                return ReadLineResult.Word(text: String(cells[3]), confidence: confidence, left: left, right: right)
            })
    }
}
