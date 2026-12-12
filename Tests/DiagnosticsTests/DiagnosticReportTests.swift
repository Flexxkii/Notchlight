import Foundation
import Testing
@testable import Diagnostics

@Suite("Diagnostic report")
struct DiagnosticReportTests {
    @Test("sorts sessions independently and reports weighted resources")
    func sessionsAndWeightedResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("session-b.jsonl")
        let second = root.appendingPathComponent("session-a.jsonl")
        try write(lines: [
            line(session: "B", sequence: 2, mono: 2_000, event: "resourceSample", fields: ["cpuDeltaNanoseconds": 200, "elapsedNanoseconds": 1_000, "physicalFootprintBytes": 200, "diskReadDeltaBytes": 10, "packageIdleWakeupDelta": 5, "sampleGap": false]),
            line(session: "B", sequence: 1, mono: 1_000, event: "resourceSample", fields: ["physicalFootprintBytes": 100]),
            line(session: "B", sequence: 3, mono: 3_000, event: "context", fields: ["codex_connected": true, "codex_working": true, "settings_visible": false, "preview_pulse_active": false, "visible": true, "reduceMotion": false]),
            line(session: "B", sequence: 4, mono: 4_000, event: "resourceSample", fields: ["cpuDeltaNanoseconds": 100, "elapsedNanoseconds": 1_000, "mixedState": true, "codex_connected": false, "codex_working": false, "visible": false]),
            line(session: "B", sequence: 5, mono: 5_000, event: "helperSample", fields: ["launchID": "helper-1", "userTimeNanoseconds": 100_000_000, "systemTimeNanoseconds": 50_000_000]),
            line(session: "B", sequence: 6, mono: 6_000, event: "helperSample", fields: ["launchID": "helper-1", "userTimeNanoseconds": 200_000_000, "systemTimeNanoseconds": 100_000_000, "partial": true])
        ], to: first)
        try write(lines: [
            line(session: "A", sequence: 1, mono: 10, event: "lifecycle", fields: ["phase": "sessionStart"])
        ], to: second)

        let report = try DiagnosticReport.render(logURLs: [first, second])
        #expect(report.contains("Sessions: 2"))
        #expect(report.contains("Weighted average app CPU: 15.00%"))
        #expect(report.contains("Sample gaps: 0"))
        #expect(report.contains("Disk read delta: 10 bytes"))
        #expect(report.contains("observed CPU time 300 ms"))
        #expect(report.contains("Mixed samples excluded from state rows: 1"))
        #expect(report.contains("Multiple recorder sessions"))
    }

    @Test("a malformed multibyte image ID does not hide a later valid producer")
    func malformedImageID() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // Full-width hex characters can occupy 32 bytes but fewer than 32 characters.
        let malformed = String(repeating: "Ａ", count: 10) + "ab"
        let uuid = UUID().uuidString
        let lines = [malformed, uuid].enumerated().map { index, image in
            line(session: "A", sequence: index + 1, mono: index, event: "context",
                 fields: ["version": "1.3.3", "build": "15", "executableUUID": image])
        }
        try write(lines: lines, to: file)
        let text = try DiagnosticReport.render(logURLs: [file])
        #expect(text.contains("1.3.3 (build 15), executable " + uuid))
        #expect(!text.contains(malformed))
    }

    @Test("marks truncated and invalid lines and incomplete operations")
    func malformedAndIncompleteData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("session-c.jsonl")
        let valid = line(session: "C", sequence: 1, mono: 1, event: "operation", fields: ["operation": "render", "phase": "begin", "intervalID": 7])
        let gap = line(session: "C", sequence: 4, mono: 4, event: "resourceSample", fields: ["sampleGap": true, "sampleAvailable": false, "errorCategory": "samplingFailed"])
        try (valid + gap + "{\"sessionUUID\":\"C\",\"sequence\":2").write(to: file, atomically: true, encoding: .utf8)

        let report = try DiagnosticReport.render(logURLs: [file])
        #expect(report.contains("Corrupt last lines: 1"))
        #expect(report.contains("Incomplete intervals: 1"))
        #expect(report.contains("Sample gaps: 1"))
        #expect(report.contains("unavailable samples 1"))
        #expect(report.contains("No complete operation intervals"))
    }

    @Test("outcomes, cache recoveries and elapsed episodes are independent")
    func outcomesAndEpisodes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var events: [String] = []
        func add(_ event: String, _ fields: [String: Any]) {
            events.append(line(session: "A", sequence: events.count + 1, mono: events.count * 1_000_000_000,
                               event: event, fields: fields))
        }
        add("context", ["codex_connected": true, "codex_activity_available": false, "codex_activity_sampled": false])
        add("context", ["codex_activity_sampled": true])
        add("context", ["codex_activity_available": false])
        add("context", ["codex_activity_available": true])
        add("context", ["system_sleeping": true])
        add("resourceSample", ["baseline": "clockDiscontinuity"])
        add("lifecycle", ["phase": "baselineReset"])
        add("context", ["system_sleeping": false, "codex_activity_available": false])
        for outcome in ["success", "failed", "unavailable", "timedOut", "cancelled"] {
            add("operation", ["phase": "begin", "operation": "activityRead"])
            if outcome == "success" {
                add("operation", ["phase": "begin", "operation": "databaseQuery"])
                add("operation", ["phase": "end", "operation": "databaseQuery", "errorCategory": "walUnavailable",
                                  "outcome": "unavailable"])
            }
            add("operation", ["phase": "end", "operation": "activityRead", "outcome": outcome,
                              "cachedCatalog": true, "trigger": "session"])
        }
        add("operation", ["phase": "begin", "operation": "databaseQuery"])
        add("operation", ["phase": "end", "operation": "databaseQuery", "outcome": "success"])
        add("operation", ["operation": "widgetReload", "reason": "renewal"])
        try write(lines: events, to: file)
        let text = try DiagnosticReport.render(logURLs: [file])
        #expect(text.contains("5 calls, 1 success, 1 failed, 1 unavailable, 1 timed out, 1 cancelled"))
        #expect(text.contains("episodes recovered 1, 2.000 s total, 2.000 s longest, incomplete 1"))
        #expect(text.contains("baseline resets 1"))
        #expect(text.contains("Clock discontinuities 1, including 1 during sleep"))
        #expect(text.contains("Missing WAL queries 1, successful reads using cache 1, catalog gaps recovered 1"))
        #expect(text.contains("widgetReload · renewal 1"))
        #expect(text.contains("Activity trigger · session 5"))
    }

    private func line(session: String, sequence: Int, mono: Int, event: String, fields: [String: Any]) -> String {
        let object: [String: Any] = ["sessionUUID": session, "sequence": sequence, "wallTime": "2026-01-01T00:00:00Z", "monotonicNanoseconds": mono, "event": event, "fields": fields]
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func write(lines: [String], to url: URL) throws {
        try lines.joined().write(to: url, atomically: true, encoding: .utf8)
    }
}
