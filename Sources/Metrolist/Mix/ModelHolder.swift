import CoreML
import Foundation

/// Holds a Core ML model while it is being used, and lets it go after a quiet spell. The beat
/// model takes about 1 GB while it runs and the stem model several hundred megabytes, but both
/// are needed only for a few seconds per song. Only one of the app's models is in memory at a
/// time: using one waits for the other to finish and releases it, which keeps the whole app
/// under 1.5 GB.
final class ModelHolder: @unchecked Sendable {
    /// Held while any model runs. Recursive, so that a run of predictions can be kept together.
    private static let turn = NSRecursiveLock()
    nonisolated(unsafe) private static var holders: [ModelHolder] = []

    private let idle: Double
    private let load: () -> MLModel?
    // Guarded by `turn`.
    private var model: MLModel?
    private var lastUse = Date.distantPast
    private var watching = false
    private let lock = NSLock()
    private var failed = false

    /// `idle`: seconds without use after which the model is released.
    init(idle: Double, load: @escaping () -> MLModel?) {
        self.idle = idle
        self.load = load
        Self.turn.withLock { Self.holders.append(self) }
    }

    /// False once loading has failed (it is not tried again). Never waits for a model to run.
    var usable: Bool { lock.withLock { !failed } }

    /// Runs `body` with the model, loading it if it isn't loaded. Nil if it can't be loaded.
    func use<Result>(_ body: (MLModel) -> Result?) -> Result? {
        Self.turn.lock()
        defer { Self.turn.unlock() }
        guard usable else { return nil }
        if model == nil {
            for other in Self.holders where other !== self { other.model = nil }
            model = load()
        }
        guard let model else {
            lock.withLock { failed = true }
            return nil
        }
        defer {
            lastUse = Date()
            if !watching { watch(after: idle) }
        }
        return body(model)
    }

    private func watch(after seconds: Double) {
        watching = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [self] in
            Self.turn.withLock {
                watching = false
                guard model != nil else { return }
                let left = idle - Date().timeIntervalSince(lastUse)
                if left > 0.5 { watch(after: left) } else { model = nil }
            }
        }
    }
}
