import Foundation

/// Polls every provider in the background.
public actor Scanner {
    private let home: String
    private var adapters: [any AgentAdapter]
    /// Processes that may be agents, and their children.
    private var processes: [ProcessRow] = []
    private var processesRead: ContinuousClock.Instant?

    public init(home: String = NSHomeDirectory(), adapters: [any AgentAdapter]) {
        self.home = home
        self.adapters = adapters
    }

    /// The sessions, most urgent first, each time they change. Polling stops when the consumer does.
    public nonisolated func snapshots() -> AsyncStream<[Session]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let polling = Task(priority: .utility) {
                var last: [Session]?
                while !Task.isCancelled {
                    let sessions = await scan()
                    if sessions != last {
                        continuation.yield(sessions)
                        last = sessions
                    }
                    // The tolerance lets the system join this wake-up with others.
                    let busy = sessions.contains { $0.status <= .working }
                    try? await Task.sleep(for: .milliseconds(busy ? 300 : 1000), tolerance: .milliseconds(busy ? 60 : 250))
                }
            }
            continuation.onTermination = { _ in polling.cancel() }
        }
    }

    /// One pass over all providers: urgent first, then the most recent change.
    func scan() -> [Session] {
        if processesRead.map({ .now - $0 >= .seconds(2) }) ?? true {
            processes = Processes.relevant(Processes.list())
            processesRead = .now
        }
        let now = Int(Date.now.timeIntervalSince1970 * 1000)
        var sessions: [Session] = []
        for i in adapters.indices { sessions += adapters[i].scan(home: home, now: now, processes: processes) }
        return sessions.sorted { ($0.status, $1.since) < ($1.status, $0.since) }
    }
}
