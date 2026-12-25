import Foundation
import Metal
import ObjectiveC

/// GPUの資源が足りないときと同じく、命令の入れ物を作れなくした列です。ほかの列には影響しません。
struct ExhaustedQueue: @unchecked Sendable {
    private let queue: any MTLCommandQueue
    private let original: AnyClass

    /// - Parameters:
    ///   - queue: 作れなくする列です。
    ///   - isOnce: `true` なら、次の1回だけ作れません。`false` なら、``recover()`` を呼ぶまで作れません。
    init(_ queue: any MTLCommandQueue, isOnce: Bool = false) {
        let original: AnyClass = object_getClass(queue)!
        object_setClass(queue, Self.exhausted(original, isOnce: isOnce))
        self.queue = queue
        self.original = original
    }

    /// 作れるように戻します。
    func recover() { object_setClass(queue, original) }

    /// 入れ物を求められても、何も返さない列の型です。
    private static func exhausted(_ original: AnyClass, isOnce: Bool) -> AnyClass {
        let name = "Exhausted\(isOnce ? "Once" : "")\(NSStringFromClass(original))"
        if let made = objc_lookUpClass(name) { return made }
        let made: AnyClass = objc_allocateClassPair(original, name, 0)!
        let giveNothing: @convention(block) (AnyObject) -> AnyObject? = { queue in
            if isOnce { object_setClass(queue, original) }
            return nil
        }
        class_addMethod(made, NSSelectorFromString("commandBuffer"), imp_implementationWithBlock(giveNothing), "@@:")
        objc_registerClassPair(made)
        return made
    }
}
