import Foundation

enum RPCProtocolFailure: String, Error {
    case outputClosed = "protocol_output_closed"
    case invalidOutput = "protocol_invalid_output"
    case serverError = "protocol_server_error"
    case invalidResult = "protocol_invalid_result"
}

final class CodexRPCLineCollector: @unchecked Sendable {
    private let output: Pipe
    private let error: Pipe
    private let lock = NSLock()
    private let changed = DispatchSemaphore(value: 0)
    private var buffer = Data()
    private var responses: [[String: Any]] = []
    private var counter = 0
    private var failure: RPCProtocolFailure?
    private var receivedByteCount = 0

    init(output: Pipe, error: Pipe) { self.output = output; self.error = error }

    func start() {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                self?.finishOutput()
                return
            }
            self?.append(data)
        }
        error.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        error.fileHandleForReading.readabilityHandler = nil
    }

    func nextID() -> Int { lock.withLock { counter += 1; return counter } }

    var receivedBytes: Int { lock.withLock { receivedByteCount } }

    func take(id: Int) throws -> [String: Any]? {
        try lock.withLock {
            if failure == .invalidOutput { throw RPCProtocolFailure.invalidOutput }
            if let index = responses.firstIndex(where: { ($0["id"] as? Int) == id }) {
                return responses.remove(at: index)
            }
            // A short-lived helper can send its final reply and close the pipe
            // before the reader wakes up. Drain the reply before reporting EOF.
            if let failure { throw failure }
            return nil
        }
    }

    func waitForChange(until deadline: DispatchTime) {
        _ = changed.wait(timeout: deadline)
    }

    private func finishOutput() {
        lock.withLock {
            guard failure == nil else { return }
            failure = .outputClosed
            changed.signal()
        }
    }

    private func append(_ data: Data) {
        lock.withLock {
            receivedByteCount += data.count
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: newline)
                buffer.removeSubrange(...newline)
                guard line.count <= 1_048_576,
                      let object = try? JSONSerialization.jsonObject(with: Data(line)),
                      let dictionary = object as? [String: Any] else {
                    failure = .invalidOutput
                    continue
                }
                guard responses.count < 64 else { failure = .invalidOutput; continue }
                if dictionary["id"] != nil { responses.append(dictionary) }
            }
            if buffer.count > 1_048_576 { failure = .invalidOutput; buffer.removeAll(keepingCapacity: false) }
            if failure != nil || !responses.isEmpty { changed.signal() }
        }
    }
}
