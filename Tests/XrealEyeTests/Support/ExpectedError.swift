import Testing

/// `work` が `expected` を投げることを確かめます。数でない値どうしは等しくならないため、文字列にして比べます。
func expectError(_ expected: some Error, sourceLocation: SourceLocation = #_sourceLocation, from work: () throws -> some Any) {
    do {
        _ = try work()
        Issue.record("誤りを投げませんでした。", sourceLocation: sourceLocation)
    } catch {
        #expect(String(reflecting: error) == String(reflecting: expected), sourceLocation: sourceLocation)
    }
}
