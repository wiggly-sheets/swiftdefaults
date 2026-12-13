import Foundation
import XCTest
@testable import SwiftDefaults

/// `BatchExecutor.map` contract used by apply, reset, refresh and relaunch:
/// results come back in input order even though work runs in parallel batches.
/// Delays run in reverse (later items finish first), so a sequential or
/// completion-ordered implementation cannot pass by accident.
final class BatchExecutorTests: XCTestCase {

    func testEmptyInputReturnsEmpty() async {
        let result = await BatchExecutor.map([Int]()) { $0 * 2 }
        XCTAssertEqual(result, [])
    }

    func testSingleItem() async {
        let result = await BatchExecutor.map([21]) { $0 * 2 }
        XCTAssertEqual(result, [42])
    }

    func testResultsPreserveInputOrder() async {
        let result = await BatchExecutor.map(Array(0..<5)) { item in
            try? await Task.sleep(nanoseconds: UInt64(5 - item) * 10_000_000)
            return item * 10
        }
        XCTAssertEqual(result, [0, 10, 20, 30, 40])
    }

    /// More items than one batch (batchSize is 8) crosses a chunk boundary; order
    /// must still match input across the boundary.
    func testInputLargerThanBatchSizePreservesOrderAcrossChunks() async {
        let input = Array(0..<20)
        let result = await BatchExecutor.map(input) { item in
            try? await Task.sleep(nanoseconds: UInt64(20 - item) * 2_000_000)
            return item * 3
        }
        XCTAssertEqual(result, input.map { $0 * 3 })
    }

    /// Parallel, but bounded: with far more items than one batch the number in
    /// flight at once exceeds 1 (work really overlaps) and never exceeds the
    /// batch size (chunks stay bounded).
    func testConcurrencyIsParallelAndBoundedByBatchSize() async {
        let tracker = ConcurrencyTracker()
        let input = Array(0..<20)
        let result = await BatchExecutor.map(input) { item in
            await tracker.enter()
            try? await Task.sleep(nanoseconds: 30_000_000)
            await tracker.exit()
            return item
        }
        XCTAssertEqual(result, input)
        let maxSeen = await tracker.maxSeen
        XCTAssertGreaterThan(maxSeen, 1, "items must run in parallel")
        XCTAssertLessThanOrEqual(maxSeen, BatchExecutor.batchSize, "concurrency must stay within one batch")
    }
}

private actor ConcurrencyTracker {
    private var current = 0
    private(set) var maxSeen = 0

    func enter() {
        current += 1
        maxSeen = max(maxSeen, current)
    }

    func exit() {
        current -= 1
    }
}