import Foundation

/// The root-level streams of an OLE2 compound file ([MS-CFB]), the container of a legacy XLS
/// workbook. It reads only; a chain that leaves the file or loops makes it unreadable.
struct CompoundFile {
    struct Unreadable: Error, Equatable, Sendable {
        let reason: String
    }

    private struct Entry {
        var name: [UInt16]
        var left: UInt32
        var right: UInt32
        var child: UInt32
        var start: UInt32
        var size: Int
    }

    private static let miniSectorSize = 64
    private static let miniStreamCutoff = 4096
    private static let headerFATSectors = 109

    private let bytes: [UInt8]
    private let sectorSize: Int
    private var fat: [UInt32] = []
    private var miniFAT: [UInt32] = []
    private var miniStream: [UInt8] = []
    private var entries: [[UInt16]: Entry] = [:]

    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        guard bytes.count >= 512 else { throw Unreadable(reason: "shorter than a header") }
        let version = LittleEndian.u16(bytes, 26)
        let shift = LittleEndian.u16(bytes, 30)
        guard (version == 3 && shift == 9) || (version == 4 && shift == 12), LittleEndian.u16(bytes, 32) == 6 else {
            throw Unreadable(reason: "unsupported sector size")
        }
        sectorSize = 1 << shift
        try readFAT()
        let directory = try chain(from: LittleEndian.u32(bytes, 48))
        let all = stride(from: 0, to: directory.count - directory.count % 128, by: 128).map { Self.entry(directory, $0) }
        guard let root = all.first else { throw Unreadable(reason: "no directory") }
        let miniFATStart = LittleEndian.u32(bytes, 60)
        if miniFATStart < UInt32(sectorCount) {
            miniFAT = Self.words(try chain(from: miniFATStart))
            miniStream = try chain(from: root.start, size: root.size)
        }
        // The entries directly under the root: its child and that entry's siblings. A storage
        // embedded in the workbook can hold a `Workbook` stream of its own, which is not this one.
        var pending = [root.child]
        var seen: Set<UInt32> = []
        while let id = pending.popLast() {
            guard id < UInt32(all.count) else { continue }
            guard seen.insert(id).inserted else { throw Unreadable(reason: "directory loop") }
            let entry = all[Int(id)]
            entries[Self.folded(entry.name)] = entry
            pending += [entry.left, entry.right]
        }
    }

    func contains(_ name: String) -> Bool { entries[Self.folded(Array(name.utf16))] != nil }

    func stream(_ name: String) throws -> [UInt8]? {
        guard let entry = entries[Self.folded(Array(name.utf16))] else { return nil }
        guard entry.size < Self.miniStreamCutoff else { return try chain(from: entry.start, size: entry.size) }
        var data: [UInt8] = []
        var sector = entry.start
        while data.count < entry.size {
            let offset = Int(sector) * Self.miniSectorSize
            guard Int(sector) < miniFAT.count, offset < miniStream.count else {
                throw Unreadable(reason: "short stream")
            }
            data += miniStream[offset..<min(offset + Self.miniSectorSize, miniStream.count)]
            sector = miniFAT[Int(sector)]
        }
        return Array(data.prefix(entry.size))
    }

    // MARK: - Sectors

    private var sectorCount: Int { (bytes.count + sectorSize - 1) / sectorSize - 1 }

    private func sector(_ index: UInt32) throws -> ArraySlice<UInt8> {
        let start = (Int(index) + 1) * sectorSize
        guard Int(index) < sectorCount, start < bytes.count else { throw Unreadable(reason: "sector outside the file") }
        return bytes[start..<min(start + sectorSize, bytes.count)]
    }

    private mutating func readFAT() throws {
        var table: [UInt32] = []
        let free = UInt32(sectorCount)
        for index in 0..<Self.headerFATSectors {
            let location = LittleEndian.u32(bytes, 76 + index * 4)
            if location >= free { break }
            table.append(location)
        }
        var next = LittleEndian.u32(bytes, 68)
        var visited = 0
        while next < free {
            visited += 1
            guard visited <= sectorCount else { throw Unreadable(reason: "sector loop") }
            let words = Self.words(Array(try sector(next)))
            guard words.count == sectorSize / 4, let link = words.last else { throw Unreadable(reason: "short sector") }
            table += words.dropLast().filter { $0 < free }
            next = link
        }
        guard table.count <= sectorCount else { throw Unreadable(reason: "sector loop") }
        for location in table { fat += Self.words(Array(try sector(location))) }
    }

    /// A chain of sectors to its end mark, or to `size` bytes when the length is known.
    private func chain(from start: UInt32, size: Int? = nil) throws -> [UInt8] {
        var data: [UInt8] = []
        var index = start
        var visited = 0
        while size.map({ data.count < $0 }) ?? (index < UInt32(sectorCount)) {
            visited += 1
            guard visited <= sectorCount, Int(index) < fat.count else { throw Unreadable(reason: "broken sector chain") }
            data += try sector(index)
            index = fat[Int(index)]
        }
        return size.map { Array(data.prefix($0)) } ?? data
    }

    private static func words(_ data: [UInt8]) -> [UInt32] {
        stride(from: 0, to: data.count - data.count % 4, by: 4).map { LittleEndian.u32(data, $0) }
    }

    private static func entry(_ data: [UInt8], _ at: Int) -> Entry {
        // The length counts the closing zero.
        let length = max(0, min(LittleEndian.u16(data, at + 64), 64) / 2 - 1)
        return Entry(
            name: (0..<length).map { UInt16(LittleEndian.u16(data, at + $0 * 2)) },
            left: LittleEndian.u32(data, at + 68), right: LittleEndian.u32(data, at + 72),
            child: LittleEndian.u32(data, at + 76), start: LittleEndian.u32(data, at + 116),
            size: Int(LittleEndian.u32(data, at + 120)))
    }

    /// Names compare without the case of ASCII letters, which is all a workbook's names use.
    private static func folded(_ name: [UInt16]) -> [UInt16] {
        name.map { $0 >= 0x61 && $0 <= 0x7A ? $0 - 0x20 : $0 }
    }
}

/// Little-endian fields of a buffer whose bounds the caller has checked.
enum LittleEndian {
    static func u16(_ bytes: [UInt8], _ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(u16(bytes, at)) | UInt32(u16(bytes, at + 2)) << 16
    }
}
