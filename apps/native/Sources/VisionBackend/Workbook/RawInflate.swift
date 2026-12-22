import CryptoKit
import Foundation

/// Raw DEFLATE (RFC 1951) in plain Swift, for the ZIP entries of a workbook. It runs the same
/// on every platform, stops at a stated output limit, and reports how much input the stream
/// used, so a caller can tell a stream followed by other bytes.
enum RawInflate {
    struct Failure: Error, Equatable, Sendable {}

    struct Output: Equatable, Sendable {
        var bytes: [UInt8]
        /// Input bytes up to the end of the final block.
        var consumed: Int
    }

    private struct Reader {
        let input: [UInt8]
        var position = 0
        var buffer: UInt32 = 0
        var count = 0

        mutating func bits(_ need: Int) throws -> Int {
            while count < need {
                guard position < input.count else { throw Failure() }
                buffer |= UInt32(input[position]) << UInt32(count)
                position += 1
                count += 8
            }
            let value = Int(buffer & ((1 << UInt32(need)) - 1))
            buffer >>= UInt32(need)
            count -= need
            return value
        }
    }

    /// A canonical Huffman code: how many codes each length has, and the symbols in code order.
    private struct Code {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        /// More codes than the lengths allow.
        var oversubscribed = false
        /// Fewer codes than the lengths allow.
        var incomplete = false

        init(lengths: ArraySlice<Int>) {
            for length in lengths { counts[length] += 1 }
            var left = 1
            for length in 1...15 {
                left = (left << 1) - counts[length]
                if left < 0 {
                    oversubscribed = true
                    return
                }
            }
            incomplete = left > 0
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }

        func decode(_ reader: inout Reader) throws -> Int {
            var code = 0
            var first = 0
            var index = 0
            for length in 1...15 {
                code |= try reader.bits(1)
                let count = counts[length]
                if code - count < first { return symbols[index + (code - first)] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure()
        }
    }

    private static let lengthBase = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    private static let lengthExtra = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]
    private static let distanceBase = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
        8193, 12289, 16385, 24577,
    ]
    private static let distanceExtra = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    ]
    private static let fixedLiterals: Code = {
        var lengths = [Int](repeating: 8, count: 288)
        for symbol in 144..<256 { lengths[symbol] = 9 }
        for symbol in 256..<280 { lengths[symbol] = 7 }
        return Code(lengths: lengths[...])
    }()
    private static let fixedDistances = Code(lengths: [Int](repeating: 5, count: 30)[...])
    private static let lengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static func codes(_ reader: inout Reader, literals: Code, distances: Code, into out: inout [UInt8], limit: Int)
        throws
    {
        while true {
            let symbol = try literals.decode(&reader)
            if symbol < 256 {
                guard out.count < limit else { throw Failure() }
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let slot = symbol - 257
                guard slot < 29 else { throw Failure() }
                let length = lengthBase[slot] + (try reader.bits(lengthExtra[slot]))
                let distanceSymbol = try distances.decode(&reader)
                guard distanceSymbol < 30 else { throw Failure() }
                let distance = distanceBase[distanceSymbol] + (try reader.bits(distanceExtra[distanceSymbol]))
                guard distance <= out.count, out.count + length <= limit else { throw Failure() }
                var from = out.count - distance
                for _ in 0..<length {
                    out.append(out[from])
                    from += 1
                }
            }
        }
    }

    private static func dynamic(_ reader: inout Reader) throws -> (Code, Code) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeCount = try reader.bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw Failure() }
        var lengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeCount { lengths[lengthOrder[index]] = try reader.bits(3) }
        let lengthCode = Code(lengths: lengths[...])
        guard !lengthCode.oversubscribed, !lengthCode.incomplete else { throw Failure() }
        lengths = [Int](repeating: 0, count: literalCount + distanceCount)
        var index = 0
        while index < literalCount + distanceCount {
            let symbol = try lengthCode.decode(&reader)
            if symbol < 16 {
                lengths[index] = symbol
                index += 1
                continue
            }
            var previous = 0
            var times: Int
            switch symbol {
            case 16:
                guard index > 0 else { throw Failure() }
                previous = lengths[index - 1]
                times = 3 + (try reader.bits(2))
            case 17: times = 3 + (try reader.bits(3))
            default: times = 11 + (try reader.bits(7))
            }
            guard index + times <= literalCount + distanceCount else { throw Failure() }
            while times > 0 {
                lengths[index] = previous
                index += 1
                times -= 1
            }
        }
        guard lengths[256] != 0 else { throw Failure() }
        let literals = Code(lengths: lengths[..<literalCount])
        // zlib: an incomplete code is allowed only as one code of one bit (or, for distances, none).
        func single(_ code: Code, of count: Int) -> Bool { count - code.counts[0] == 1 && code.counts[1] == 1 }
        guard !literals.oversubscribed, !literals.incomplete || single(literals, of: literalCount) else {
            throw Failure()
        }
        let distances = Code(lengths: lengths[literalCount...])
        guard !distances.oversubscribed,
            !distances.incomplete || distanceCount == distances.counts[0] || single(distances, of: distanceCount)
        else { throw Failure() }
        return (literals, distances)
    }

    /// Inflates one stream. Fails on a damaged or cut-off stream and when the output would
    /// pass `limit` bytes.
    static func inflate(_ input: [UInt8], limit: Int = .max) throws -> Output {
        var reader = Reader(input: input)
        var out: [UInt8] = []
        var last = false
        while !last {
            last = try reader.bits(1) == 1
            switch try reader.bits(2) {
            case 0:
                reader.buffer = 0
                reader.count = 0
                guard reader.position + 4 <= input.count else { throw Failure() }
                let length = Int(input[reader.position]) | Int(input[reader.position + 1]) << 8
                let check = Int(input[reader.position + 2]) | Int(input[reader.position + 3]) << 8
                guard length == (~check & 0xFFFF) else { throw Failure() }
                reader.position += 4
                guard reader.position + length <= input.count, out.count + length <= limit else { throw Failure() }
                out.append(contentsOf: input[reader.position..<reader.position + length])
                reader.position += length
            case 1: try codes(&reader, literals: fixedLiterals, distances: fixedDistances, into: &out, limit: limit)
            case 2:
                let (literals, distances) = try dynamic(&reader)
                try codes(&reader, literals: literals, distances: distances, into: &out, limit: limit)
            default: throw Failure()
            }
        }
        return Output(bytes: out, consumed: reader.position)
    }
}

/// SHA-256 as lower-case hexadecimal.
enum SHA256Digest {
    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(
            decoding: SHA256.hash(data: bytes).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }
}
