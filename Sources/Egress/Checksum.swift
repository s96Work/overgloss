import Foundation

#if canImport(CryptoKit)
import CryptoKit
#endif

/// SHA-256 of a file, read in pieces so that a 20 GB model needs no memory.
enum Checksum {
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = Hash()
        while true {
            try Task.checkCancellation()
            // Each piece is freed before the next is read.
            let isAtEnd = try pool {
                guard let part = try handle.read(upToCount: 8 << 20), !part.isEmpty else { return true }
                hash.update(data: part)
                return false
            }
            if isAtEnd { break }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func pool<T>(_ body: () throws -> T) rethrows -> T {
        #if canImport(ObjectiveC)
        try autoreleasepool(invoking: body)
        #else
        try body()
        #endif
    }
}

#if canImport(CryptoKit)
private typealias Hash = SHA256
#else
private typealias Hash = PlainSHA256

/// For Linux, where tests run without CryptoKit. FIPS 180-4, word for word.
struct PlainSHA256 {
    private static let constants: [UInt32] = {
        // The first 32 bits of the fractional parts of the cube roots of the first 64 primes.
        var primes: [Int] = [], candidate = 2
        while primes.count < 64 {
            if primes.allSatisfy({ candidate % $0 != 0 }) { primes.append(candidate) }
            candidate += 1
        }
        return primes.map { fraction(Foundation.cbrt(Double($0))) }
    }()
    private static let start: [UInt32] = [2, 3, 5, 7, 11, 13, 17, 19].map { fraction(Double($0).squareRoot()) }
    private static func fraction(_ value: Double) -> UInt32 { UInt32((value - value.rounded(.down)) * 4_294_967_296) }

    private var state = Self.start
    private var pending: [UInt8] = []
    private var length: UInt64 = 0

    mutating func update(data: Data) {
        length += UInt64(data.count)
        pending.append(contentsOf: data)
        var offset = 0
        while pending.count - offset >= 64 {
            block(pending[offset..<offset + 64])
            offset += 64
        }
        pending.removeFirst(offset)
    }

    mutating func finalize() -> [UInt8] {
        let bits = length * 8
        pending.append(0x80)
        while pending.count % 64 != 56 { pending.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { pending.append(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
        for offset in stride(from: 0, to: pending.count, by: 64) { block(pending[offset..<offset + 64]) }
        return state.flatMap { word in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: word >> UInt32($0)) } }
    }

    private mutating func block(_ bytes: ArraySlice<UInt8>) {
        var words = [UInt32](repeating: 0, count: 64)
        for index in 0..<16 {
            let at = bytes.startIndex + index * 4
            words[index] =
                UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
        }
        func turn(_ value: UInt32, _ count: UInt32) -> UInt32 { value >> count | value << (32 - count) }
        for index in 16..<64 {
            let a = words[index - 15], b = words[index - 2]
            let first = turn(a, 7) ^ turn(a, 18) ^ (a >> 3), second = turn(b, 17) ^ turn(b, 19) ^ (b >> 10)
            words[index] = words[index - 16] &+ first &+ words[index - 7] &+ second
        }
        var s = state
        for index in 0..<64 {
            let big1 = turn(s[4], 6) ^ turn(s[4], 11) ^ turn(s[4], 25)
            let choice = (s[4] & s[5]) ^ (~s[4] & s[6])
            let one = s[7] &+ big1 &+ choice &+ Self.constants[index] &+ words[index]
            let big0 = turn(s[0], 2) ^ turn(s[0], 13) ^ turn(s[0], 22)
            let majority = (s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2])
            s = [one &+ big0 &+ majority, s[0], s[1], s[2], s[3] &+ one, s[4], s[5], s[6]]
        }
        for index in 0..<8 { state[index] = state[index] &+ s[index] }
    }
}
#endif
