import Foundation
import Testing
@testable import Diagnostics

@Suite("Diagnostics")
struct DiagnosticRecorderTests {
    final class Box: @unchecked Sendable {
        var tick: UInt64 = 1
        var wall = Date(timeIntervalSince1970: 100)
        var mono: UInt64 = 1_000_000_000
    }

    @Test("resource snapshot can be read")
    func resourceSnapshot() throws {
        let snapshot = try ProcessResourceSnapshot.read()
        #expect(snapshot.processStartNanoseconds > 0)
        #expect(snapshot.userTimeNanoseconds + snapshot.systemTimeNanoseconds >= 0)
    }

    @Test("recorder writes JSONL and preserves context across disable")
    func writesAndPreservesContext() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            box.tick += 1
            return ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                            systemTimeNanoseconds: 0, physicalFootprintBytes: 10,
                                            residentBytes: 20, diskReadBytes: 3, diskWriteBytes: 4,
                                            pageins: 5, packageIdleWakeups: 6, interruptWakeups: 7)
        }, wallClock: { box.wall }, monotonicClock: { box.tick * 1_000_000_000 })
        recorder.updateContext(["codex_working": .bool(true)])
        recorder.setEnabled(false)
        recorder.setEnabled(true)
        recorder.record(.failure, fields: ["errorCategory": .string("test")])
        recorder.flush()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let logs = files.filter { $0.pathExtension == "jsonl" }
        let contents = try logs.map { try String(contentsOf: $0) }.joined(separator: "\n")
        #expect(contents.contains("codex_working"))
        #expect(contents.contains("sessionStart"))
        #expect(contents.contains("\"event\":\"failure\""))
        recorder.shutdown()
    }

    @Test("export contains metadata and report")
    func exportArchive() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: directory); try? FileManager.default.removeItem(at: archive) }
        let recorder = DiagnosticRecorder(directory: directory)
        // Simulate a retained segment from a previous producer, after the
        // session-start file has already been removed.
        let retained = directory.appendingPathComponent("session-old-00002.jsonl")
        let identity = UUID().uuidString
        let previous: [String: Any] = ["sessionUUID": "old", "sequence": 210, "event": "context",
            "fields": ["version": "1.0", "build": "3", "executableUUID": identity]]
        try JSONSerialization.data(withJSONObject: previous).write(to: retained)
        recorder.record(.context, fields: ["active_task_count": .int(1)])
        try recorder.export(to: archive)
        #expect(FileManager.default.fileExists(atPath: archive.path))
        #expect((try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.intValue ?? 0 > 0)
        let extraction = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-extracted-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: extraction) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, extraction.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let listing = Process()
        let listingOutput = Pipe()
        listing.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listing.arguments = ["-Z", "-1", archive.path]
        listing.standardOutput = listingOutput
        try listing.run()
        let entries = String(decoding: listingOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        listing.waitUntilExit()
        #expect(listing.terminationStatus == 0)
        #expect(!entries.contains("/._"))
        #expect(!entries.contains("__MACOSX"))
        let extractedFiles = (FileManager.default.enumerator(at: extraction, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }) ?? []
        let meta = try #require(extractedFiles.first { $0.lastPathComponent == "metadata.json" })
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: meta)) as? [String: Any])
        let exporter = try #require(json["exporter"] as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 2)
        let current = try #require(exporter["executableUUID"] as? String)
        #expect(current.count == 32)
        #expect(current != identity.replacingOccurrences(of: "-", with: "").lowercased())
        let report = try #require(extractedFiles.first { $0.lastPathComponent == "report.md" })
        let text = try String(contentsOf: report, encoding: .utf8)
        #expect(text.contains("1.0 (build 3), executable " + identity))
        #expect(text.lowercased().replacingOccurrences(of: "-", with: "").contains("executable " + current))
        let logs = try extractedFiles.filter { $0.pathExtension == "jsonl" }.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(logs.contains { $0.contains("active_task_count") })
        recorder.shutdown()
    }

    @Test("sampling failures are recorded and reflected in status")
    func samplerFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            throw NSError(domain: "test", code: 1)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 })
        recorder.sampleNowForTesting()
        recorder.flush()
        #expect(recorder.status.errorCategory == "samplingFailed")
        let log = try #require(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "jsonl" }))
        #expect(try String(contentsOf: log).contains("samplingFailed"))
        recorder.shutdown()
    }

    @Test("CPU percentage uses elapsed wall time with one core at 100 percent")
    func cpuArithmetic() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 10,
                                    residentBytes: 20, diskReadBytes: 3, diskWriteBytes: 4,
                                    pageins: 5, packageIdleWakeups: 6, interruptWakeups: 7)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        box.tick = 2_000_000_001
        box.mono = 3_000_000_000
        box.wall = Date(timeIntervalSince1970: 102)
        recorder.sampleNowForTesting()
        recorder.flush()
        let records = try records(in: directory)
        let sample = try #require(records.first { ($0["event"] as? String) == "resourceSample" && (($0["fields"] as? [String: Any])?["cpuPercent"] as? NSNumber) != nil })
        let fields = try #require(sample["fields"] as? [String: Any])
        #expect((fields["cpuPercent"] as? NSNumber)?.doubleValue == 100)
        #expect((fields["elapsedNanoseconds"] as? NSNumber)?.int64Value == 2_000_000_000)
        #expect((fields["cpuDeltaNanoseconds"] as? NSNumber)?.int64Value == 2_000_000_000)
        recorder.shutdown()
    }

    @Test("context updates are diffed and privacy filtering removes paths and payload-like values")
    func contextDiffAndPrivacy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: 1,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 1,
                                    residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 })
        recorder.updateContext(["codex_working": .bool(true), "path": .string("/private/secret"), "message": .string("payload")])
        recorder.updateContext(["codex_working": .bool(true)])
        recorder.flush()
        let records = try records(in: directory)
        let contexts = records.filter { ($0["event"] as? String) == DiagnosticEventName.context.rawValue }
        #expect(contexts.count == 1)
        let serialized = try String(contentsOf: logURL(in: directory))
        #expect(!serialized.contains("/private/secret"))
        #expect(!serialized.contains("payload"))
        recorder.shutdown()
    }

    @Test("pending diagnostics stay within configured memory budget while writer is blocked")
    func boundedPendingBuffer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var config = DiagnosticConfiguration()
        config.maximumPendingBytes = 2_048
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: 1,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 1,
                                    residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 }, configuration: config)
        let gate = DispatchSemaphore(value: 0)
        recorder.blockWriterForTesting { _ = gate.wait(timeout: .distantFuture) }
        let text = String(repeating: "x", count: 220)
        for _ in 0..<50 { recorder.record(.failure, fields: ["category": .string(text)]) }
        #expect(recorder.pendingByteCountForTesting <= config.maximumPendingBytes)
        gate.signal()
        recorder.flush()
        let output = try String(contentsOf: logURL(in: directory))
        #expect(output.contains("eventsDropped"))
        #expect(output.contains("droppedCount"))
        recorder.shutdown()
    }

    @Test("coalesces a burst of baseline resets into one marker")
    func coalescedBaselineResets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: 1, systemTimeNanoseconds: 0,
                                    physicalFootprintBytes: 1, residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 })
        let gate = DispatchSemaphore(value: 0)
        recorder.blockWriterForTesting { _ = gate.wait(timeout: .distantFuture) }
        for _ in 0..<1_000 { recorder.resetBaseline(reason: "burst") }
        gate.signal()
        recorder.flush()
        let contents = try String(contentsOf: logURL(in: directory))
        #expect(contents.components(separatedBy: "baselineReset").count - 1 == 1)
        recorder.shutdown()
    }

    @Test("counter rollback resets baseline without emitting invalid deltas, then recovers")
    func counterRollbackRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: box.tick,
                                    residentBytes: box.tick, diskReadBytes: box.tick, diskWriteBytes: box.tick,
                                    pageins: box.tick, packageIdleWakeups: box.tick, interruptWakeups: box.tick)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        box.tick = 0; box.mono += 1_000_000_000; box.wall = box.wall.addingTimeInterval(1)
        recorder.sampleNowForTesting()
        recorder.flush()
        box.tick = 5; box.mono += 1_000_000_000; box.wall = box.wall.addingTimeInterval(1)
        recorder.sampleNowForTesting()
        recorder.flush()
        let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .map { try String(contentsOf: $0) }
            .joined(separator: "\n")
        #expect(contents.contains("counterDiscontinuity"))
        #expect(contents.contains("cpuDeltaNanoseconds"))
        recorder.shutdown()
    }

    @Test("retains valid raw metrics after sampling failure recovery")
    func samplingFailureRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            if box.tick == 1 { throw NSError(domain: "test", code: 1) }
            return ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                            systemTimeNanoseconds: 0, physicalFootprintBytes: 2, residentBytes: 2,
                                            diskReadBytes: 1, diskWriteBytes: 1, pageins: 1, packageIdleWakeups: 1,
                                            interruptWakeups: 1)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        box.tick = 2; box.mono += 1_000_000_000
        recorder.sampleNowForTesting()
        recorder.flush()
        let fields = try records(in: directory).compactMap { $0["fields"] as? [String: Any] }
        #expect(fields.contains { ($0["sampleAvailable"] as? NSNumber)?.boolValue == false })
        #expect(fields.contains { ($0["physicalFootprintBytes"] as? NSNumber)?.int64Value == 2 })
        recorder.shutdown()
    }

    @Test("age retention removes old session logs but leaves unrelated files")
    func ageRetention() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = directory.appendingPathComponent("session-old.jsonl")
        try "old\n".write(to: old, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: old.path)
        let unrelated = directory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        var config = DiagnosticConfiguration(); config.maximumAge = 1
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: 1, systemTimeNanoseconds: 0,
                                    physicalFootprintBytes: 1, residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 }, configuration: config)
        recorder.flush()
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        recorder.shutdown()
    }

    @Test("small configured files rotate and retention remains bounded")
    func rotationAndRetention() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var config = DiagnosticConfiguration()
        config.maximumPendingBytes = 64 * 1_024
        // A self-contained resource sample with producer identity must fit.
        config.maximumFileBytes = 1_024
        config.maximumTotalBytes = 4_096
        config.rotationAge = 3_600
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: 1,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 1,
                                    residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { Date(timeIntervalSince1970: 100) }, monotonicClock: { 1_000_000_000 }, configuration: config)
        for _ in 0..<50 { recorder.record(.failure, fields: ["category": .string(String(repeating: "r", count: 100))]) }
        recorder.flush()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]).filter { $0.pathExtension == "jsonl" }
        #expect(files.count > 1)
        let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        #expect(recorder.isEnabled)
        #expect(total <= config.maximumTotalBytes)
        #expect(!files.contains { $0.lastPathComponent.hasSuffix("-00000.jsonl") })
        let report = try DiagnosticReport.render(logURLs: files)
        #expect(report.contains("Recorded by Notchlight"))
        for file in files {
            let data = try Data(contentsOf: file)
            #expect(data.count <= config.maximumFileBytes)
            let first = try #require(data.split(separator: 10).first)
            let event = try #require(JSONSerialization.jsonObject(with: Data(first)) as? [String: Any])
            let fields = try #require(event["fields"] as? [String: Any])
            #expect(fields["version"] != nil && fields["build"] != nil && fields["executableUUID"] != nil)
        }
        recorder.shutdown()
    }

    @Test("baseline reset keeps raw counters and emits a discontinuity marker")
    func baselineReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            box.tick += 1
            return ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                            systemTimeNanoseconds: 0, physicalFootprintBytes: 10,
                                            residentBytes: 20, diskReadBytes: 3, diskWriteBytes: 4,
                                            pageins: 5, packageIdleWakeups: 6, interruptWakeups: 7)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        recorder.sampleNowForTesting()
        box.tick += 10; box.mono += 2_000_000_000; box.wall = box.wall.addingTimeInterval(2)
        recorder.sampleNowForTesting()
        recorder.resetBaseline(reason: "test sleep/wake")
        recorder.flush()
        let log = try #require(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "jsonl" }))
        let contents = try String(contentsOf: log)
        #expect(contents.contains("cpuDeltaNanoseconds"))
        #expect(contents.contains("baselineReset"))
        recorder.shutdown()
    }

    @Test("environment UUID is a bounded hexadecimal Mach-O identity")
    func environmentIdentity() {
        guard case .string(let value) = DiagnosticEnvironment.fields()["executableUUID"] else {
            Issue.record("executableUUID was not emitted")
            return
        }
        if value != "unavailable" {
            #expect(value.count == 32)
            #expect(value.allSatisfy { "0123456789abcdef".contains($0) })
        }
    }

    @Test("a context revision change marks the following sample as mixed state")
    func mixedContextSample() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 1,
                                    residentBytes: 1, diskReadBytes: 0, diskWriteBytes: 0,
                                    pageins: 0, packageIdleWakeups: 0, interruptWakeups: 0)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        recorder.updateContext(["codex_working": .bool(true)])
        box.tick += 2_000_000_000; box.mono += 2_000_000_000; box.wall = box.wall.addingTimeInterval(2)
        recorder.sampleNowForTesting()
        recorder.flush()
        let samples = try records(in: directory).filter { ($0["event"] as? String) == DiagnosticEventName.resourceSample.rawValue }
        let fields = try #require(samples.last?["fields"] as? [String: Any])
        #expect((fields["mixedState"] as? NSNumber)?.boolValue == true)
        recorder.shutdown()
    }

    @Test("compact samples preserve state and metrics while checkpointing full context")
    func compactSamplesAndCheckpoints() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let box = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: {
            ProcessResourceSnapshot(processStartNanoseconds: 1, userTimeNanoseconds: box.tick,
                                    systemTimeNanoseconds: 0, physicalFootprintBytes: 10,
                                    residentBytes: 20, diskReadBytes: 3, diskWriteBytes: 4,
                                    pageins: 5, packageIdleWakeups: 6, interruptWakeups: 7)
        }, wallClock: { box.wall }, monotonicClock: { box.mono })
        defer { recorder.shutdown() }
        recorder.updateContext([
            "codex_working": .bool(true), "settings_visible": .bool(false),
            "settings_occluded": .bool(true), "active_task_count": .int(1),
            "display.0.width": .int(1512), "line_width_points": .double(3)
        ])
        for _ in 0..<31 {
            box.tick += 20_000_000; box.mono += 2_000_000_000
            box.wall = box.wall.addingTimeInterval(2)
            recorder.sampleNowForTesting()
        }
        recorder.flush()
        let recorded = try records(in: directory)
        let samples = recorded.filter { $0["event"] as? String == "resourceSample" }
        let fields = try #require(samples.last?["fields"] as? [String: Any])
        #expect(fields["codex_working"] as? Bool == true)
        #expect(fields["settings_visible"] as? Bool == false)
        #expect(fields["settings_occluded"] as? Bool == true)
        #expect(fields["active_task_count"] as? Int == 1)
        #expect(fields["cpuDeltaNanoseconds"] as? Int == 20_000_000)
        #expect(fields["elapsedNanoseconds"] as? Int == 2_000_000_000)
        #expect(fields["cpuPercent"] as? Double == 1)
        #expect(fields["physicalFootprintBytes"] as? Int == 10)
        #expect(fields["display.0.width"] == nil)
        #expect(fields["line_width_points"] == nil)
        let contexts = recorded.filter { $0["event"] as? String == "context" }
        // One delta immediately, then one full checkpoint at 60 seconds.
        #expect(contexts.count == 2)
        let checkpoint = try #require(contexts.last?["fields"] as? [String: Any])
        #expect(checkpoint["display.0.width"] as? Int == 1512)
        #expect(checkpoint["line_width_points"] as? Double == 3)
        #expect(checkpoint["codex_working"] as? Bool == true)
        // Retained samples still attribute CPU correctly after earlier context
        // events have been pruned, and the next checkpoint restores settings.
        let retained = directory.appendingPathComponent("retained.jsonl")
        let data = try samples.suffix(2).map { try JSONSerialization.data(withJSONObject: $0) + Data([10]) }
            .reduce(into: Data()) { $0.append($1) }
        try data.write(to: retained)
        let report = try DiagnosticReport.render(logURLs: [retained])
        #expect(report.contains("Weighted average app CPU: 1.00%"))
        #expect(report.contains("codex_working=true"))
    }

    @Test("idle cadence preserves attribution, privacy and the detailed override")
    func adaptiveSampling() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = Box()
        let recorder = DiagnosticRecorder(testDirectory: directory, sampler: { try ProcessResourceSnapshot.read() },
            wallClock: { clock.wall }, monotonicClock: { clock.mono })
        defer { recorder.shutdown() }
        func advance(_ seconds: UInt64) {
            clock.mono += seconds * 1_000_000_000
            clock.wall.addTimeInterval(TimeInterval(seconds))
        }
        recorder.updateContext([
            "settings_visible": .bool(false), "codex_connected": .bool(true),
            "codex_activity_available": .bool(true), "menu": .string("none"), "hovered": .string("none"),
            "swipe.phase": .string("idle"), "status_signal_count": .int(0), "power_on_battery": .bool(true),
            "power_low_power_mode": .bool(false), "effects_reduced": .bool(true), "hover_text_size_points": .double(13)
        ])
        recorder.record(.operation, fields: ["signal": .string("PRIVATE"), "power_on_battery": .string("PRIVATE"),
            "account": .string("PRIVATE"), "trigger": .string("PRIVATE"), "activityReason": .string("PRIVATE"),
            "status_signal_count": .string("PRIVATE"), "reason": .string("/Users/PRIVATE")])
        for _ in 0..<7 { advance(2); recorder.sampleNowForTesting() }
        #expect(recorder.isSamplingIdle)
        advance(10)
        recorder.sampleNowForTesting()
        advance(8)
        recorder.updateContext(["codex_working": .bool(true)])
        recorder.flush()
        #expect(!recorder.isSamplingIdle)
        let events = try records(in: directory)
        let samples = events.filter { $0["event"] as? String == "resourceSample" }.compactMap { $0["fields"] as? [String: Any] }
        #expect(samples.last?["mixedState"] as? Bool == true)
        #expect(samples.last?["idleSampling"] as? Bool == true)
        #expect(!samples.contains { $0["sampleGap"] as? Bool == true })
        #expect(samples.last?["power_on_battery"] as? Bool == true)
        #expect(samples.last?["lowPower"] != nil)
        let context = try #require(events.first { $0["event"] as? String == "context" }?["fields"] as? [String: Any])
        #expect(context["power_low_power_mode"] as? Bool == false)
        #expect(context["effects_reduced"] as? Bool == true)
        #expect(context["hover_text_size_points"] as? Double == 13)
        #expect(!String(describing: events).contains("PRIVATE"))
        recorder.updateContext(["codex_working": .bool(false)])
        for _ in 0..<7 { advance(2); recorder.sampleNowForTesting() }
        #expect(recorder.isSamplingIdle)
        advance(1)
        recorder.setDetailedRecording(true)
        recorder.flush()
        for _ in 0..<8 { advance(2); recorder.sampleNowForTesting() }
        #expect(!recorder.isSamplingIdle)
    }

    private func logURL(in directory: URL) throws -> URL {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "jsonl" }).unwrap(or: CocoaError(.fileNoSuchFile))
    }

    private func records(in directory: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: try logURL(in: directory))
        return try data.split(separator: 10).compactMap { try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }
}

private extension Optional {
    func unwrap(or error: Error) throws -> Wrapped {
        guard let value = self else { throw error }
        return value
    }
}
