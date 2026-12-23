import Testing
import Foundation
@testable import EditRunKit

/// The orderings read from an imported project.json, which can list any number of names.
@Suite struct ImportOrderingTests {
    @Test func preferredNamesComeFirstOnceEachThenTheRestSorted() {
        #expect(ImportMapper.ordered(["d", "b", "c", "a"], preferred: ["c", "missing", "a", "c"]) == ["c", "a", "b", "d"])
        #expect(ImportMapper.ordered(["b", "a"], preferred: []) == ["a", "b"])
        #expect(ImportMapper.ordered([String](), preferred: ["a"]) == [])
    }

    @Test func orderingComparesEachNameOnlyAFewTimes() {
        let count = 2_000
        let steps = Steps()
        let names = (0..<count).map { Name(value: $0, steps: steps) }
        // Half unknown names, then the known ones backwards, repeated.
        let preferred = (0..<count).map { Name(value: count + $0, steps: steps) } + names.reversed() + names.reversed()
        let ordered = ImportMapper.ordered(names, preferred: preferred)
        #expect(ordered.map(\.value) == names.map(\.value).reversed())
        #expect(steps.count < 4 * (names.count + preferred.count))
    }

    @Test func clashingSourceNamesAreRenamedInOrder() {
        #expect(ImportMapper.sourceNames(["A.swift", "a.swift", ".a.swift", "C.swift"])
                == ["A.swift", "a_2.swift", "a_3.swift", "C.swift"])
    }

    @Test func checkingSourceNamesLooksAtEachOnlyAFewTimes() {
        var keys = 0
        let names = (0..<300).map { "File\($0).swift" }
        let accepted = ImportMapper.sourceNames(names) { keys += 1; return ImportNames.collisionKey($0) }
        #expect(accepted == names)
        #expect(keys <= 2 * names.count)
    }
}

/// Counts comparisons, so a search through a list shows up whatever collection it uses.
private final class Steps { var count = 0 }

private struct Name: Hashable, Comparable {
    let value: Int
    let steps: Steps

    static func == (lhs: Name, rhs: Name) -> Bool {
        lhs.steps.count += 1
        return lhs.value == rhs.value
    }

    static func < (lhs: Name, rhs: Name) -> Bool { lhs.value < rhs.value }
    func hash(into hasher: inout Hasher) { hasher.combine(value) }
}
