import Diagnostics
import Foundation
import Darwin

/// Run twice from the same optimized build. Only the detailed preference changes.
/// The interruption trial takes a snapshot of persisted records before cleanup.
@main
struct DiagnosticsIdleHarness {
    static func main() throws {
        let detailed = CommandLine.arguments.contains("--detailed")
        let interruption = CommandLine.arguments.contains("--interruption")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = DiagnosticRecorder(directory: directory)
        recorder.setDetailedRecording(detailed)
        recorder.updateContext([
            "settings_visible": .bool(false), "codex_connected": .bool(true),
            "codex_activity_available": .bool(true), "codex_working": .bool(false),
            "pulse.animationActive": .bool(false), "menu": .string("none"), "hovered": .string("none"),
            "swipe.phase": .string("idle"), "status_signal_count": .int(0), "usage_refreshing": .bool(false)
        ])
        let start = try ProcessResourceSnapshot.read()
        if interruption {
            Thread.sleep(forTimeInterval: 17)
            // A short footprint spike entirely between two idle samples.
            let spike = Data(repeating: 71, count: 16 * 1024 * 1024)
            withExtendedLifetime(spike) { Thread.sleep(forTimeInterval: 4) }
            recorder.record(.operation, fields: ["operation": .string("fixtureMarker")])
            Thread.sleep(forTimeInterval: 5)
        } else {
            Thread.sleep(forTimeInterval: 61)
            recorder.shutdown()
        }
        let end = try ProcessResourceSnapshot.read()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var records = 0, samples = 0, gaps = 0, bytes = 0, peak = 0
        var marker = false
        for file in files where file.pathExtension == "jsonl" {
            let data = try Data(contentsOf: file)
            bytes += data.count
            for line in data.split(separator: 10) {
                let record = try JSONSerialization.jsonObject(with: Data(line)) as! [String: Any]
                let fields = record["fields"] as! [String: Any]
                records += 1
                if fields["operation"] as? String == "fixtureMarker" { marker = true }
                if record["event"] as? String == "resourceSample" {
                    samples += 1
                    if fields["sampleGap"] as? Bool == true { gaps += 1 }
                    peak = max(peak, fields["physicalFootprintBytes"] as? Int ?? 0)
                }
            }
        }
        recorder.shutdown()
        let result: [String: Any] = [
            "detailed": detailed, "interruption": interruption, "bytes": bytes,
            "records": records, "samples": samples, "sampleGaps": gaps, "peakFootprint": peak,
            "markerPersisted": marker, "interruptWakeups": end.interruptWakeups - start.interruptWakeups,
            "cpuMilliseconds": Double(end.userTimeNanoseconds - start.userTimeNanoseconds
                + end.systemTimeNanoseconds - start.systemTimeNanoseconds) / 1e6,
            "diskWrites": end.diskWriteBytes - start.diskWriteBytes
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
    }
}
