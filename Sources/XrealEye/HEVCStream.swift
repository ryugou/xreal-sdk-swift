import Foundation

/// HEVCのNALの種類（ITU-T H.265 表7-1）です。
enum HEVCNAL {
    static let vps: UInt8 = 32
    static let sps: UInt8 = 33
    static let pps: UInt8 = 34
    /// これより小さい種類が、映像そのもの（VCL）です。
    static let firstNonVCL: UInt8 = 32
    /// 単独で復号を始められるコマ（IRAP）の範囲です。
    static let randomAccess: ClosedRange<UInt8> = 16...23
    /// NALの見出しの長さです。
    static let headerLength = 2

    static func type(of nal: Data) -> UInt8 {
        (nal[nal.startIndex] >> 1) & 0x3F
    }

    /// 映像のNALが、コマの最初の断片かどうかです（スライスの見出しの最初のビット first_slice_segment_in_pic_flag）。
    static func startsPicture(_ nal: Data) -> Bool {
        nal.count <= headerLength || nal[nal.startIndex + headerLength] & 0x80 != 0
    }

    /// Annex-B（開始符号 00 00 01 / 00 00 00 01 で区切る形）をNALに分けます。見出しに足りない断片は捨てます。
    static func split(annexB data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var units: [Data] = []
        var start: Int?
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                if let begin = start { appendTrimmed(bytes, begin..<index, to: &units) }
                index += 3
                start = index
            } else {
                index += 1
            }
        }
        if let begin = start { appendTrimmed(bytes, begin..<bytes.count, to: &units) }
        return units
    }

    /// 次の開始符号の前に付く0を外して足します。
    private static func appendTrimmed(_ bytes: [UInt8], _ range: Range<Int>, to units: inout [Data]) {
        var end = range.upperBound
        while end > range.lowerBound, bytes[end - 1] == 0 { end -= 1 }
        guard end - range.lowerBound >= headerLength else { return }
        units.append(Data(bytes[range.lowerBound..<end]))
    }
}

/// 復号に必要なVPS・SPS・PPSの組です。
struct HEVCParameterSets: Equatable, Sendable {
    let vps: Data
    let sps: Data
    let pps: Data

    var all: [Data] { [vps, sps, pps] }
}

/// 1コマ分の映像（VCLのNAL）です。
struct HEVCAccessUnit: Equatable, Sendable {
    /// VideoToolboxに渡すとき、各NALの前に付ける長さのバイト数です。
    static let lengthFieldSize = 4

    let nalUnits: [Data]

    /// 単独で復号を始められるコマかどうかです。
    var isRandomAccess: Bool {
        nalUnits.contains { HEVCNAL.randomAccess.contains(HEVCNAL.type(of: $0)) }
    }

    var byteCount: Int { nalUnits.reduce(0) { $0 + $1.count } }

    /// 各NALの前に4バイトの長さを付けた形です。VideoToolboxに渡すサンプルに使います。
    func lengthPrefixed() -> Data {
        var data = Data()
        data.reserveCapacity(byteCount + nalUnits.count * Self.lengthFieldSize)
        for nal in nalUnits {
            data.appendBigEndian(UInt32(nal.count))
            data.append(nal)
        }
        return data
    }
}

/// 映像メッセージを順に読み、パラメータの組とコマに分けます。1メッセージにはコマが丸ごと入っている前提で、
/// 複数のコマが入っていればスライスの見出しの最初のビットで分けます。
struct HEVCStreamParser: Sendable {
    private var vps: Data?
    private var sps: Data?
    private var pps: Data?
    private(set) var parameterSets: HEVCParameterSets?

    struct Output: Equatable, Sendable {
        /// このメッセージでパラメータの組がそろったか、変わったかどうかです。
        let parameterSetsChanged: Bool
        let accessUnits: [HEVCAccessUnit]
    }

    mutating func consume(annexB data: Data) -> Output {
        var units: [HEVCAccessUnit] = []
        var current: [Data] = []
        for nal in HEVCNAL.split(annexB: data) {
            let type = HEVCNAL.type(of: nal)
            switch type {
            case HEVCNAL.vps: vps = nal
            case HEVCNAL.sps: sps = nal
            case HEVCNAL.pps: pps = nal
            case _ where type < HEVCNAL.firstNonVCL:
                if HEVCNAL.startsPicture(nal), !current.isEmpty {
                    units.append(HEVCAccessUnit(nalUnits: current))
                    current = []
                }
                current.append(nal)
            default: continue
            }
        }
        if !current.isEmpty { units.append(HEVCAccessUnit(nalUnits: current)) }
        let previous = parameterSets
        if let vps, let sps, let pps { parameterSets = HEVCParameterSets(vps: vps, sps: sps, pps: pps) }
        return Output(parameterSetsChanged: parameterSets != nil && parameterSets != previous, accessUnits: units)
    }
}

/// 復号を待つコマの列です。件数とバイト数に上限を設け、超えたら次のIRAPまで捨てて遅れをためません。
struct HEVCDecodeQueue<Item: Sendable>: Sendable {
    struct Entry: Sendable {
        let unit: HEVCAccessUnit
        let item: Item
    }

    let maxCount: Int
    let maxBytes: Int
    private(set) var entries: [Entry] = []
    private(set) var byteCount = 0
    /// 上限を超えて捨てたあと、次のIRAPを待っています。
    private(set) var waitingForRandomAccess = false
    /// 捨てたコマの数です。
    private(set) var droppedCount = 0

    init(maxCount: Int, maxBytes: Int) {
        self.maxCount = maxCount
        self.maxBytes = maxBytes
    }

    var isEmpty: Bool { entries.isEmpty }

    mutating func push(_ unit: HEVCAccessUnit, item: Item) {
        if waitingForRandomAccess {
            guard unit.isRandomAccess else {
                droppedCount += 1
                return
            }
            waitingForRandomAccess = false
        }
        if unit.isRandomAccess, entries.count >= maxCount || byteCount + unit.byteCount > maxBytes {
            dropAll()
        } else if entries.count >= maxCount || byteCount + unit.byteCount > maxBytes {
            dropAll()
            waitingForRandomAccess = true
            droppedCount += 1
            return
        }
        entries.append(Entry(unit: unit, item: item))
        byteCount += unit.byteCount
    }

    mutating func popFirst() -> Entry? {
        guard !entries.isEmpty else { return nil }
        let entry = entries.removeFirst()
        byteCount -= entry.unit.byteCount
        return entry
    }

    mutating func removeAll() {
        entries.removeAll()
        byteCount = 0
        waitingForRandomAccess = false
    }

    private mutating func dropAll() {
        droppedCount += entries.count
        entries.removeAll()
        byteCount = 0
    }
}
