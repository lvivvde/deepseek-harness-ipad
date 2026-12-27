import Foundation
import HarnessCore

/// Opt-in device benchmark. No free-form fields, document names or input values leave the UI.
@MainActor
final class LaunchMetrics {
    enum Stage: String { case model, input, projects, allProjects, web, worker, workbench }
    private let start = ProcessInfo.processInfo.environment["HARNESS_CANDIDATE_STARTUP"] == "1"
        ? MeasureProbe.processStart() : nil
    private var elapsed: [String: Int] = [:]
    private let queue = DispatchQueue(label: "app.launch.metrics", qos: .utility)
    var logs: URL?

    func mark(_ stage: Stage) {
        guard let start, elapsed[stage.rawValue] == nil else { return }
        elapsed[stage.rawValue] = Int(Date().timeIntervalSince(start) * 1_000)
        guard let target = logs?.appendingPathComponent("startup.json") else { return }
        queue.async { [elapsed] in
            try? JSONEncoder().encode(elapsed).write(to: target, options: .atomic)
        }
    }
}
