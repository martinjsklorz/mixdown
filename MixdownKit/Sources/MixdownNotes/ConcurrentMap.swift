import Dispatch
import Synchronization

extension Array where Element: Sendable {
    /// Like `map(_:)`, with the work spread over the Mac's cores, for work that takes a while for
    /// each element, like reading a file. Blocks until it's done, so not for the main thread.
    func concurrentMap<Result: Sendable>(_ transform: @Sendable (Element) -> Result) -> [Result] {
        guard count > 1 else { return map(transform) }
        let results = Mutex([Result?](repeating: nil, count: count))
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let result = transform(self[index])
            results.withLock { $0[index] = result }
        }
        return results.withLock { $0.compactMap(\.self) }
    }
}
