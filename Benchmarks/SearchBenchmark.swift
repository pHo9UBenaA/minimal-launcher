import Foundation

@main
struct SearchBenchmark {
    static func main() {
        let items = (0..<20_000).map { Candidate("example-project-\($0)", action: .settings) }
        for query in ["example-project-15000", "epr15", "not-present"] {
            var hits = 0
            let elapsed = ContinuousClock().measure {
                for _ in 0..<10 { hits += search(items, query: query).count }
            }
            print("\(query): \(hits / 10) results, mean \(elapsed / 10)")
        }
    }
}
