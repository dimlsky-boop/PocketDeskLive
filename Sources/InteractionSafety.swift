import Foundation

// Adaptive waits are readiness checks. The bounded poll interval only absorbs
// rendering and transport jitter. It is not a stealth or platform-evasion feature.
@MainActor enum AdaptiveInteractionWait {
    static let minimumPollMS = 70
    static let maximumPollMS = 240

    static func condition(
        timeout: TimeInterval = 8,
        check: @escaping () throws -> Void,
        ready: @escaping () -> Bool,
        onPoll: ((Int) -> Void)? = nil
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var attempt = 0
        while Date() < deadline {
            try Task.checkCancellation()
            try check()
            if ready() { return }
            attempt += 1
            let span = min(maximumPollMS, minimumPollMS + attempt * 18)
            let pause = Int.random(in: minimumPollMS...span)
            onPoll?(pause)
            try await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000)
        }
        throw Issue("设备状态未就绪，已停止并请人工核对。")
    }

    static func value<T>(
        previousSignature: String? = nil,
        timeout: TimeInterval = 8,
        check: @escaping () throws -> Void,
        probe: @escaping () async throws -> T,
        signature: @escaping (T) -> String,
        onPoll: ((Int) -> Void)? = nil
    ) async throws -> T {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: Error?
        var attempt = 0
        while Date() < deadline {
            try Task.checkCancellation()
            try check()
            do {
                let value = try await probe()
                try check()
                if let previousSignature, signature(value) == previousSignature {
                    lastError = Issue("界面仍在切换")
                } else {
                    return value
                }
            } catch {
                if error.localizedDescription.contains("安全提示") || error.localizedDescription.contains("账号保护") {
                    throw error
                }
                lastError = error
            }
            attempt += 1
            let span = min(maximumPollMS, minimumPollMS + attempt * 18)
            let pause = Int.random(in: minimumPollMS...span)
            onPoll?(pause)
            try await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000)
        }
        throw Issue("界面未在规定时间内稳定，已停止并请人工核对。" + (lastError.map { " · \($0.localizedDescription)" } ?? ""))
    }

    static func screen(
        previous: WeScreen? = nil,
        timeout: TimeInterval = 8,
        check: @escaping () throws -> Void,
        probe: @escaping () async throws -> WeScreen,
        onPoll: ((Int) -> Void)? = nil
    ) async throws -> WeScreen {
        try await value(previousSignature: previous?.signature, timeout: timeout, check: check, probe: probe, signature: { $0.signature }, onPoll: onPoll)
    }
}

@MainActor final class InteractionCircuit {
    enum State: String { case armed = "运行中", takeover = "人工接管", tripped = "异常熔断" }
    let name: String
    private(set) var state: State = .armed
    private(set) var faults = 0
    private(set) var reason = ""
    private let threshold: Int

    init(_ name: String, threshold: Int = 2) {
        self.name = name
        self.threshold = max(1, threshold)
    }

    var blocked: Bool { state != .armed }
    var label: String { reason.isEmpty ? state.rawValue : state.rawValue + " · " + reason }

    func reset() {
        state = .armed
        faults = 0
        reason = ""
    }

    func takeover(_ text: String) {
        state = .takeover
        reason = text
    }

    func trip(_ text: String, hard: Bool = false) {
        faults += 1
        reason = text
        if hard || faults >= threshold { state = .tripped }
    }
}
