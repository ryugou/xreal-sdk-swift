/// 手の関節です。
///
/// 手首と手のひらのほかに、指ごとに、手首に近い方から順に並べます。OpenXRと、UnityのXR Handsの26か所と同じです。
public enum HandJoint: CaseIterable, Sendable {
    /// 手首です。
    case wrist
    /// 手のひらの真ん中です。
    case palm

    /// 親指の、手首に近い関節です。
    case thumbMetacarpal
    /// 親指の、付け根の関節です。
    case thumbProximal
    /// 親指の、先に近い関節です。
    case thumbDistal
    /// 親指の先です。
    case thumbTip

    /// 人差し指につながる手のひらの骨の、手首に近い端です。
    case indexMetacarpal
    /// 人差し指の、付け根の関節です。
    case indexProximal
    /// 人差し指の、真ん中の関節です。
    case indexIntermediate
    /// 人差し指の、先に近い関節です。
    case indexDistal
    /// 人差し指の先です。
    case indexTip

    /// 中指につながる手のひらの骨の、手首に近い端です。
    case middleMetacarpal
    /// 中指の、付け根の関節です。
    case middleProximal
    /// 中指の、真ん中の関節です。
    case middleIntermediate
    /// 中指の、先に近い関節です。
    case middleDistal
    /// 中指の先です。
    case middleTip

    /// 薬指につながる手のひらの骨の、手首に近い端です。
    case ringMetacarpal
    /// 薬指の、付け根の関節です。
    case ringProximal
    /// 薬指の、真ん中の関節です。
    case ringIntermediate
    /// 薬指の、先に近い関節です。
    case ringDistal
    /// 薬指の先です。
    case ringTip

    /// 小指につながる手のひらの骨の、手首に近い端です。
    case littleMetacarpal
    /// 小指の、付け根の関節です。
    case littleProximal
    /// 小指の、真ん中の関節です。
    case littleIntermediate
    /// 小指の、先に近い関節です。
    case littleDistal
    /// 小指の先です。
    case littleTip
}

extension HandJoint {
    /// ``allCases`` の中での番号です。
    var index: Int { Self.indexes[self]! }
    private static let indexes = Dictionary(uniqueKeysWithValues: zip(allCases, 0...))
}
