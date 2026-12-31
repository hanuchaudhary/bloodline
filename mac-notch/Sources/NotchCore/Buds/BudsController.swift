import Foundation
import os

/// Follows one pair of Nothing or CMF earbuds and carries out the user's commands.
@MainActor public final class BudsController {
    /// `nil` when no such earbuds are paired.
    public var onChange: (BudsState?) -> Void = { _ in }
    /// The earbuds became connected, by any route. Not called for a connection that existed at `start()`.
    public var onConnect: () -> Void = {}

    typealias Schedule = @MainActor (_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> Void

    /// An unanswered question.
    private struct Ask {
        var token: Int
        var resends = 0
        /// Requests on their way, so that only the answer to the last one counts.
        var outstanding = 0
        var isSent = false
    }

    private static let log = Logger(subsystem: "dev.notch.swift", category: "earbuds")
    private static let answerTime = Duration.seconds(2)
    /// About 10 s in all.
    private static let retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(3), .seconds(4)]

    private let device: BudsDevice
    private let schedule: Schedule
    private var state: BudsState? {
        didSet { if state != oldValue { onChange(state) } }
    }
    /// The values as the earbuds last reported them.
    private var confirmed = BudsState(name: "")
    private var hasReported = false

    private var decoder = BudsFrame.Decoder()
    private var operation: UInt8 = 0
    private var asks: [BudsQuery: Ask] = [:]
    private var isOpen = false
    private var hasQueried = false
    private var failures = 0
    /// Changes when the channel or connection does, which makes older timers void.
    private var epoch = 0
    private var token = 0

    public convenience init() {
        self.init(device: BluetoothBuds()) { delay, action in
            Task {
                try? await Task.sleep(for: delay)
                action()
            }
        }
    }

    init(device: BudsDevice, schedule: @escaping Schedule) {
        (self.device, self.schedule) = (device, schedule)
    }

    public func start() {
        device.onEvent = { [weak self] in self?.handle($0) }
        device.start()
    }

    public func send(_ command: BudsCommand) {
        guard let link = state?.link else { return }
        switch command {
        case .connect:
            guard link == .away || link == .failed else { return }
            state?.link = .connecting
            after(.seconds(20)) { $0.connectFailed() }
            device.connect()
        case .disconnect:
            guard link == .connected else { return }
            dropChannel()
            // If the earbuds stay, take the controls up again.
            after(.seconds(8)) { $0.openChannel() }
            device.disconnect()
        default:
            guard isOpen, let write = BudsWrite(command) else { return }
            state?.apply(command)
            transmit(write.command, write.payload)
            ask(write.query, after: .milliseconds(300))
        }
    }

    // MARK: Connection

    private func handle(_ event: BudsEvent) {
        if case .received = event {} else { Self.log.info("\(String(describing: event), privacy: .public)") }
        switch event {
        case .found(let name, let isConnected):
            let isFirst = !hasReported
            hasReported = true
            if isConnected {
                connected(name, isNews: !isFirst)
            } else if state?.name != name || state?.link == .connected {
                away(name)
            }
        case .missing:
            dropChannel()
            state = nil
            if !hasReported { onChange(nil) }
            hasReported = true
        case .connected(let name):
            connected(name, isNews: true)
        case .connectFailed:
            connectFailed()
        case .disconnected:
            if let state { away(state.name) }
        case .channelOpened:
            channelOpened()
        case .channelClosed:
            channelLost()
        case .received(let bytes):
            for frame in decoder.append(bytes) { receive(frame) }
        }
    }

    private func connected(_ name: String, isNews: Bool) {
        guard state?.link != .connected else {
            state?.name = name
            return
        }
        dropChannel()
        failures = 0
        state = BudsState(name: name, link: .connected)
        if isNews { onConnect() }
        openChannel()
    }

    private func away(_ name: String) {
        dropChannel()
        state = BudsState(name: name)
    }

    private func connectFailed() {
        guard state?.link == .connecting else { return }
        epoch += 1
        state?.link = .failed
    }

    // MARK: Channel

    private func openChannel() {
        guard state?.link == .connected, !isOpen else { return }
        after(.seconds(4)) { if !$0.isOpen { $0.channelLost() } }
        device.openChannel()
    }

    private func channelOpened() {
        guard state?.link == .connected, !isOpen else { return }
        epoch += 1
        isOpen = true
        transmit(BudsQuery.deviceInfo)
        after(.seconds(1)) { $0.queryAll() }
        after(.seconds(60)) { $0.failures = 0 }
    }

    private func channelLost() {
        guard state?.link == .connected else { return }
        dropChannel()
        guard failures < Self.retryDelays.count else { return }
        after(Self.retryDelays[failures]) { $0.openChannel() }
        failures += 1
    }

    /// Forgets the channel and every value that came through it.
    private func dropChannel() {
        epoch += 1
        device.closeChannel()
        (isOpen, hasQueried) = (false, false)
        decoder = .init()
        asks = [:]
        confirmed = BudsState(name: "")
        guard var cleared = state else { return }
        for query in BudsQuery.allCases { query.copy(from: confirmed, to: &cleared) }
        state = cleared
    }

    // MARK: Messages

    private func queryAll() {
        guard !hasQueried else { return }
        hasQueried = true
        for query in BudsQuery.allCases where asks[query] == nil { ask(query) }
    }

    private func ask(_ query: BudsQuery, after delay: Duration = .zero) {
        token += 1
        asks[query] = Ask(token: token, outstanding: asks[query]?.outstanding ?? 0)
        guard delay > .zero else { return request(query) }
        after(delay) { [token] in if $0.asks[query]?.token == token { $0.request(query) } }
    }

    private func request(_ query: BudsQuery) {
        guard let token = asks[query]?.token else { return }
        asks[query]?.outstanding += 1
        asks[query]?.isSent = true
        transmit(query.rawValue)
        after(Self.answerTime) { controller in
            guard let ask = controller.asks[query], ask.token == token else { return }
            guard ask.resends < 2 else { return controller.settle(query) }
            controller.asks[query]?.resends += 1
            controller.asks[query]?.outstanding = 0
            controller.request(query)
        }
    }

    private func receive(_ frame: BudsFrame) {
        guard isOpen else { return }
        Self.log.info("answer \(String(frame.command, radix: 16), privacy: .public) error \(frame.isError) \(frame.command == BudsQuery.deviceInfoAnswer ? "" : frame.payload.map { String($0, radix: 16) }.joined(separator: " "), privacy: .public)")
        if frame.command == BudsQuery.deviceInfoAnswer { return queryAll() }
        for query in BudsQuery.allCases {
            if frame.command == query.answer {
                if let ask = asks[query] {
                    asks[query]?.outstanding -= 1
                    guard ask.isSent, ask.outstanding <= 1 else { return }
                }
                if !frame.isError { confirmed.apply(query, frame.payload) }
                settle(query)
            } else if frame.command == query.event, !frame.isError {
                confirmed.apply(query, frame.payload)
                // While a change waits for its answer, an event may still tell of the value before it.
                if asks[query] == nil { settle(query) }
            }
        }
    }

    /// Ends a question and shows what the earbuds last reported.
    private func settle(_ query: BudsQuery) {
        asks[query] = nil
        guard var settled = state else { return }
        query.copy(from: confirmed, to: &settled)
        state = settled
    }

    private func transmit(_ command: UInt16, _ payload: [UInt8] = []) {
        operation = operation >= 250 ? 1 : operation + 1
        device.write(BudsFrame(command: command, operation: operation, payload: payload).encoded)
    }

    /// Runs `action` later, unless the channel or connection has changed by then.
    private func after(_ delay: Duration, _ action: @escaping @MainActor (BudsController) -> Void) {
        schedule(delay) { [weak self, epoch] in
            guard let self, self.epoch == epoch else { return }
            action(self)
        }
    }
}
