import Foundation

/// Runs independent async operations in parallel batches, results in input order.
/// One place for the batch size and the spawn shape, so apply, reset and refresh agree.
enum BatchExecutor {
    static let batchSize = 8

    static func map<Item: Sendable, Output: Sendable>(
        _ items: [Item],
        _ operation: @escaping @Sendable (Item) async -> Output
    ) async -> [Output] {
        var outputs: [Output] = []
        outputs.reserveCapacity(items.count)
        for offset in stride(from: 0, to: items.count, by: batchSize) {
            let chunk = Array(items[offset..<min(offset + batchSize, items.count)])
            let chunkOutputs = await withTaskGroup(of: (Int, Output).self) { group in
                for (index, item) in chunk.enumerated() {
                    group.addTask { (index, await operation(item)) }
                }
                var collected: [(Int, Output)] = []
                for await result in group {
                    collected.append(result)
                }
                return collected.sorted { $0.0 < $1.0 }.map(\.1)
            }
            outputs.append(contentsOf: chunkOutputs)
        }
        return outputs
    }
}
