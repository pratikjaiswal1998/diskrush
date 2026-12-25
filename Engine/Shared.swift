import Foundation
import os

/// A value that several threads use, one at a time. (Synchronization's Mutex and Atomic need macOS 15.)
final class Guarded<Value>: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Value>
    init(_ value: Value) { lock = OSAllocatedUnfairLock(uncheckedState: value) }
    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R { try lock.withLockUnchecked(body) }
    func withLockIfAvailable<R>(_ body: (inout Value) throws -> R) rethrows -> R? { try lock.withLockIfAvailableUnchecked(body) }
    var value: Value {
        get { lock.withLockUnchecked { $0 } }
        set { lock.withLockUnchecked { $0 = newValue } }
    }
}

extension Guarded where Value: AdditiveArithmetic {
    @discardableResult func add(_ more: Value) -> Value { withLock { $0 += more; return $0 } }
}

/// One number per kind of file, stored in place: a scan makes hundreds of thousands of these.
/// (InlineArray needs macOS 26.)
struct KindBytes: Sendable {
    private var all: (Int64, Int64, Int64, Int64, Int64, Int64, Int64, Int64, Int64) = (0, 0, 0, 0, 0, 0, 0, 0, 0)
    private static let count = 9
    subscript(_ i: Int) -> Int64 {
        get { precondition(0..<Self.count ~= i); return withUnsafeBytes(of: all) { $0.load(fromByteOffset: i * 8, as: Int64.self) } }
        set { precondition(0..<Self.count ~= i); withUnsafeMutableBytes(of: &all) { $0.storeBytes(of: newValue, toByteOffset: i * 8, as: Int64.self) } }
    }
}

enum AppInfo {
    /// Set in Config/App.xcconfig.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "This app"
}
