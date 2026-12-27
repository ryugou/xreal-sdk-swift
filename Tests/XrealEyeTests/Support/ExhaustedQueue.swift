import Foundation
import Metal
import ObjectiveC

/// GPUの資源が足りないときと同じく、命令の入れ物を作れなくした列です。ほかの列には影響しません。
struct ExhaustedQueue: @unchecked Sendable {
    private let queue: any MTLCommandQueue
    private let original: AnyClass

    /// - Parameter queue: 作れなくする列です。
    init(_ queue: any MTLCommandQueue) {
        let original: AnyClass = object_getClass(queue)!
        object_setClass(queue, Self.exhausted(original))
        self.queue = queue
        self.original = original
    }

    /// 作れるように戻します。
    func recover() { object_setClass(queue, original) }

    /// 入れ物を求められても、何も返さない列の型です。
    private static func exhausted(_ original: AnyClass) -> AnyClass {
        let name = "Exhausted\(NSStringFromClass(original))"
        if let made = objc_lookUpClass(name) { return made }
        let made: AnyClass = objc_allocateClassPair(original, name, 0)!
        let giveNothing: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        class_addMethod(made, NSSelectorFromString("commandBuffer"), imp_implementationWithBlock(giveNothing), "@@:")
        objc_registerClassPair(made)
        return made
    }
}
