import Foundation

@main
struct SearchBenchmark {
    static func main() {
        var slow = false
        for prefix in ["example-project-", "開発プロジェクト-"] {
            let folders = (0..<20_000).map { Candidate("\(prefix)\($0)", action: .settings) }
            let scope = SearchScope.launcher(commands: [], applications: [], folders: folders, web: .off)
            for query in [prefix + "15000", "15", "プト", "abc"] {
                var samples: [Duration] = []
                var hits = 0
                for _ in 0..<20 {
                    let elapsed = ContinuousClock().measure { hits = scope.matches(query).count }
                    samples.append(elapsed)
                }
                samples.sort()
                let p95 = samples[18]
                print("\(prefix) \(query): \(hits) results, p50 \(samples[9]), p95 \(p95)")
                if p95 > .milliseconds(50) { slow = true }
            }
        }
        if slow { exit(1) }
    }
}
