import Foundation

public struct TestFailure: Error, CustomStringConvertible {
    public let message: String
    public let file: String
    public let line: Int

    public var description: String {
        "\(URL(fileURLWithPath: file).lastPathComponent):\(line): \(message)"
    }
}

public final class TestRunner {
    private var passed = 0
    private var failed = 0

    public init() {}

    public func test(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            passed += 1
            print("  [PASS] \(name)")
        } catch {
            failed += 1
            print("  [FAIL] \(name) -> \(error)")
        }
    }

    public func expect(_ condition: @autoclosure () -> Bool, _ message: String = "Assertion failed", file: String = #file, line: Int = #line) throws {
        if !condition() {
            throw TestFailure(message: message, file: file, line: line)
        }
    }

    public func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #file, line: Int = #line) throws {
        if actual != expected {
            let prefix = message.isEmpty ? "" : "\(message): "
            throw TestFailure(message: "\(prefix)expected \(expected), got \(actual)", file: file, line: line)
        }
    }

    public func expectThrows<E: Error & Equatable>(_ expected: E, _ block: () throws -> Void, file: String = #file, line: Int = #line) throws {
        do {
            try block()
            throw TestFailure(message: "expected error \(expected), but succeeded", file: file, line: line)
        } catch let actual as E {
            if actual != expected {
                throw TestFailure(message: "expected error \(expected), got \(actual)", file: file, line: line)
            }
        } catch {
            throw TestFailure(message: "expected error \(expected), got \(error)", file: file, line: line)
        }
    }

    public func finish() -> Never {
        print("\nSummary: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}

public func withTempDirectory(_ body: (URL) async throws -> Void) async throws {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("skillscope-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try await body(base)
}

public func writeFixtureFile(at url: URL, content: String) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try content.write(to: url, atomically: true, encoding: .utf8)
}
