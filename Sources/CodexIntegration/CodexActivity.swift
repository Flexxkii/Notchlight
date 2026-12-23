import Foundation
import SQLite3
import Darwin
import Diagnostics
#if canImport(AppKit)
import AppKit
#endif

public enum ActivityUnavailability: String, Sendable {
    case unresolvedLifecycle, expiredHeartbeat, unreadableFile, catalogUnavailable
}

public struct CodexActivitySnapshot: Sendable, Equatable {
    public let isWorking: Bool
    public let activeTaskCount: Int
    public let isAvailable: Bool
    public let detail: String
    public let sampledAt: Date

    public let unavailability: ActivityUnavailability?

    public init(isWorking: Bool, activeTaskCount: Int, isAvailable: Bool, detail: String, sampledAt: Date,
                unavailability: ActivityUnavailability? = nil) {
        self.isWorking = isWorking
        self.activeTaskCount = activeTaskCount
        self.isAvailable = isAvailable
        self.detail = detail
        self.sampledAt = sampledAt
        self.unavailability = isAvailable ? nil : unavailability
    }
}

/// Reads only local Codex lifecycle metadata. Conversation text is never retained or returned.
public actor CodexActivityReader {
    private let diagnostics: DiagnosticRecorder
    private let desktopLaunchDateProvider: @Sendable () async -> Date?
    nonisolated let codexHome: URL
    private let sessionRoot: URL
    private let eventDates = CodexActivityParser.EventDates()
    private var filesByPath: [String: ActivityFileState] = [:]
    private var rolloutPaths: Set<String> = []
    private var sessionDirectories: Set<String> = []
    private var desktopLaunchDate: Date?
    private var sourceAvailable = false
    private var catalogStamp: CatalogStamp?
    private var catalogAvailable = false
    private var catalogWaitingForWAL = false
    private var catalogWatchPaths: Set<String> = []
    private var unreadablePaths: Set<String> = []
    private var sampledBytesRead = 0
    private var sampledChangedFiles = 0
    private var sampledMetadataChecks = 0
    private var sampledParsedRecords = 0
    private var sampledUnreadableFiles = 0
    private var sampledParseFailures = 0

    private let activeWindow: TimeInterval = 15 * 60
    private let maxTailBytes = 8 * 1024 * 1024
    private let maxCachedFiles = 256

    public init(diagnostics: DiagnosticRecorder = .disabled,
                codexHome: URL? = nil,
                desktopLaunchDateProvider: (@Sendable () async -> Date?)? = nil) {
        self.diagnostics = diagnostics
        self.desktopLaunchDateProvider = desktopLaunchDateProvider ?? {
            #if canImport(AppKit)
            await MainActor.run {
                let bundleIDs = ["com.openai.codex", "com.openai.chatgpt"]
                return NSWorkspace.shared.runningApplications.first { application in
                    guard let bundleID = application.bundleIdentifier else { return false }
                    return bundleIDs.contains(bundleID)
                }?.launchDate
            }
            #else
            return nil
            #endif
        }
        let home = codexHome ?? ProcessInfo.processInfo.environment["CODEX_HOME"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        self.codexHome = home.standardizedFileURL.resolvingSymlinksInPath()
        self.sessionRoot = self.codexHome.appendingPathComponent("sessions", isDirectory: true)
    }

    /// An explicit reconciliation. Continuous consumers should use CodexActivityObservation.
    public func read() async -> CodexActivitySnapshot {
        let launch = await currentDesktopLaunchDate()
        return refresh(paths: nil, refreshCatalog: true, launchDate: launch, reason: "explicit").snapshot
    }

    func currentDesktopLaunchDate() async -> Date? { await desktopLaunchDateProvider() }

    /// Runs entirely on the reader actor; no suspension can interleave cache mutations.
    func refresh(paths: Set<String>?, refreshCatalog: Bool, launchDate: Date?,
                 reason: String, now: Date = Date(), trigger: String = "initial") -> ActivityRefresh {
        // Sleep or stop can cancel a queued request before it reaches this
        // actor. Only count work that actually started as a read.
        guard !Task.isCancelled else { return ActivityRefresh(snapshot: unavailable(at: now)) }
        sampledBytesRead = 0
        sampledChangedFiles = 0
        sampledMetadataChecks = 0
        sampledParsedRecords = 0
        sampledUnreadableFiles = 0
        sampledParseFailures = 0
        let interval = diagnostics.beginInterval(.activityRead)
        var outcome: DiagnosticOutcome = .success
        var unavailability: ActivityUnavailability?
        var added = 0, removed = 0
        var skipped = false
        defer {
            diagnostics.endInterval(interval, outcome: outcome, fields: [
                "reason": .string(reason),
                "activityReason": .string(unavailability?.rawValue ?? "none"),
                "trigger": .string(trigger),
                "catalogSkipped": .bool(skipped),
                "catalogAdded": .int(Int64(added)),
                "catalogRemoved": .int(Int64(removed)),
                "cachedCatalog": .bool(!catalogAvailable && catalogWaitingForWAL && !catalogWatchPaths.isEmpty),
                "rolloutPaths": .int(Int64(rolloutPaths.count)),
                "cachedFiles": .int(Int64(filesByPath.count)),
                "metadataChecks": .int(Int64(sampledMetadataChecks)),
                "changedFiles": .int(Int64(sampledChangedFiles)),
                "bytesRead": .int(Int64(sampledBytesRead)),
                "parsedRecords": .int(Int64(sampledParsedRecords)),
                "unreadableFiles": .int(Int64(sampledUnreadableFiles)),
                "parseFailures": .int(Int64(sampledParseFailures)),
                "databaseAvailable": .bool(catalogAvailable)
            ])
        }
        if Task.isCancelled { outcome = .cancelled; return ActivityRefresh(snapshot: unavailable(at: now)) }
        guard let launchDate else {
            desktopLaunchDate = nil
            clearCatalog()
            sourceAvailable = true
            return ActivityRefresh(snapshot: idle(at: now), watchTargets: .init())
        }
        let restarted = launchDate != desktopLaunchDate
        if restarted {
            desktopLaunchDate = launchDate
            clearCatalog()
        }
        var selected = paths ?? []
        let unknownPath = !selected.isSubset(of: rolloutPaths)
        let needsCatalog = refreshCatalog || restarted
        if needsCatalog {
            let recoveringCatalog = !catalogAvailable
            catalogWaitingForWAL = false
            let discovery = diagnostics.beginInterval(.databaseDiscovery)
            let dbURL = latestStateDatabase()
            diagnostics.endInterval(discovery, outcome: dbURL == nil ? .unavailable : .success)
            // Capture before the query. A concurrent write can therefore only
            // cause an extra query on the next hint, never mask a new change.
            let stamp = dbURL.flatMap(CatalogStamp.init)
            if trigger == "directory", paths?.isEmpty == true, catalogAvailable,
               let stamp, stamp == catalogStamp, unreadablePaths.isEmpty {
                skipped = true
                let result = reclassify(now: now)
                unavailability = result.snapshot.unavailability
                outcome = result.snapshot.isAvailable ? .success : .unavailable
                return result
            }
            if let dbURL, let allowed = queryRolloutPaths(from: dbURL) {
                catalogStamp = stamp
                // Revisit new and previously unreadable entries. Absent files
                // are discovered by session/directory events or the safety scan.
                let newPaths = allowed.subtracting(rolloutPaths)
                added = newPaths.count
                removed = rolloutPaths.count + added - allowed.count
                selected.formUnion(recoveringCatalog ? allowed : newPaths)
                // A catalog write often changes only thread metadata or sort order.
                if added > 0 || removed > 0 {
                    rolloutPaths = allowed
                    sessionDirectories = Set(allowed.map {
                        URL(fileURLWithPath: $0, isDirectory: false).deletingLastPathComponent().path
                    })
                    if removed > 0 {
                        filesByPath = filesByPath.filter { allowed.contains($0.key) }
                        unreadablePaths.formIntersection(allowed)
                    }
                }
                catalogWatchPaths = [dbURL.path, dbURL.path + "-wal"]
                catalogAvailable = true
                selected.formUnion(unreadablePaths)
            } else {
                catalogAvailable = false
                // A writer can briefly remove its WAL during a checkpoint. Keep
                // reading known session files during that gap; restart, schema
                // failures and a missing initial catalog still fail closed.
                guard catalogWaitingForWAL, let dbURL, catalogWatchPaths.contains(dbURL.path) else {
                    clearCatalog()
                    outcome = .unavailable
                    unavailability = .catalogUnavailable
                    sourceAvailable = false
                    let catalogs: Set<String> = dbURL.map { [$0.path, $0.path + "-wal"] } ?? []
                    return ActivityRefresh(snapshot: unavailable(at: now), catalogUnavailable: true,
                        watchTargets: ActivityWatchTargets(catalogs: catalogs))
                }
            }
        }
        if paths == nil || restarted { selected = rolloutPaths }
        for path in selected.intersection(rolloutPaths) {
            unreadablePaths.remove(path)
            if Task.isCancelled { outcome = .cancelled; return ActivityRefresh(snapshot: unavailable(at: now)) }
            sampledMetadataChecks += 1
            var info = stat()
            let status = stat(path, &info)
            let missing = status != 0 && errno == ENOENT
            guard status == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                filesByPath.removeValue(forKey: path)
                // Disappearing files are ordinary during archive/deletion. Other read
                // failures must not leave a cached active task behind.
                if !missing { sampledUnreadableFiles += 1; unreadablePaths.insert(path) }
                continue
            }
            let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
            let metadata = ActivityFileMetadata(path: path, size: Int64(info.st_size), modifiedAt: modified,
                identity: ActivityFileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino)))
            let previous = filesByPath[path]
            if previous?.metadata != metadata { sampledChangedFiles += 1 }
            do {
                let updated = try update(metadata: metadata, previous: previous, sampledAt: now, launchDate: launchDate)
                guard !Task.isCancelled else { outcome = .cancelled; return ActivityRefresh(snapshot: unavailable(at: now)) }
                filesByPath[path] = updated
            } catch {
                filesByPath.removeValue(forKey: path)
                sampledUnreadableFiles += 1
                unreadablePaths.insert(path)
            }
        }
        sourceAvailable = catalogAvailable || catalogWaitingForWAL
        if !sourceAvailable { outcome = .unavailable }
        let result = reclassify(now: now)
        unavailability = result.snapshot.unavailability
        outcome = result.snapshot.isAvailable ? .success : .unavailable
        // Readable and unreadable files are disjoint subsets of the catalog.
        // Share the existing set when there are no missing entries.
        let sessions = filesByPath.count + unreadablePaths.count == rolloutPaths.count
            ? rolloutPaths : Set(filesByPath.keys).union(unreadablePaths)
        return ActivityRefresh(snapshot: result.snapshot, nextExpiry: result.nextExpiry,
            catalogNeeded: unknownPath && !needsCatalog,
            catalogUnavailable: !catalogAvailable,
            usingCachedCatalog: !catalogAvailable && catalogWaitingForWAL,
            watchTargets: ActivityWatchTargets(sessions: sessions,
                sessionDirectories: sessionDirectories, catalogs: catalogWatchPaths))
    }

    private func clearCatalog() {
        catalogStamp = nil
        rolloutPaths.removeAll()
        sessionDirectories.removeAll()
        filesByPath.removeAll()
        unreadablePaths.removeAll()
        catalogWatchPaths.removeAll()
        catalogAvailable = false
        catalogWaitingForWAL = false
    }

    func reclassify(now: Date = Date()) -> ActivityRefresh {
        guard desktopLaunchDate != nil else { return ActivityRefresh(snapshot: idle(at: now)) }
        let states = Array(filesByPath.values)
        var snapshot = CodexActivityClassifier.snapshot(states: states, sampledAt: now, sourceAvailable: sourceAvailable)
        if !unreadablePaths.isEmpty && !snapshot.isWorking { snapshot = unavailable(at: now, reason: .unreadableFile) }
        let deadlines = states.compactMap { state -> Date? in
            if state.modifiedAt > now { return state.modifiedAt }
            switch state.lifecycle {
            case .active:
                guard let latest = [state.lastLifecycleAt, state.lastHeartbeatAt].compactMap({ $0 }).max() else { return nil }
                // Log timestamps can round a fraction of a millisecond ahead of
                // the sample. Revisit that boundary as well as freshness expiry.
                return latest.addingTimeInterval(latest > now ? 0.001 : CodexActivityClassifier.freshness + 0.001)
            case .unknown: return state.modifiedAt.addingTimeInterval(CodexActivityClassifier.freshness + 0.001)
            case .idle: return nil
            }
        }.filter { $0 > now }
        return ActivityRefresh(snapshot: snapshot, nextExpiry: sourceAvailable ? deadlines.min() : nil)
    }

    /// Only a root-directory hint may use this shortcut. Any error except
    /// an absent optional WAL disables it. Nothing here is written to logs.
    private struct CatalogStamp: Equatable {
        private struct Stamp: Equatable {
            let device: dev_t
            let inode: ino_t
            let size: off_t
            let modified, changed: timespec

            init(_ value: stat) {
                device = value.st_dev
                inode = value.st_ino
                size = value.st_size
                modified = value.st_mtimespec
                changed = value.st_ctimespec
            }
            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size &&
                lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec &&
                lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
            }
        }
        let path: String
        private let database: Stamp
        private let wal: Stamp?

        init?(_ url: URL) {
            path = url.path
            var value = stat()
            guard stat(path, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
            database = Stamp(value)
            if stat(path + "-wal", &value) == 0 {
                guard value.st_mode & S_IFMT == S_IFREG else { return nil }
                wal = Stamp(value)
            } else {
                guard errno == ENOENT else { return nil }
                wal = nil
            }
        }
    }

    private func latestStateDatabase() -> URL? {
        let directories = [codexHome, codexHome.appendingPathComponent("sqlite", isDirectory: true)]
        let entries = directories.flatMap { directory -> [URL] in
            // Avoid fetching file attributes for every unrelated entry in CODEX_HOME.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.compactMap { name in
                guard name.hasPrefix("state_"), name.hasSuffix(".sqlite") else { return nil }
                let url = directory.appendingPathComponent(name, isDirectory: false)
                guard (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true else { return nil }
                return url
            }
        }
        let unique = entries
            .reduce(into: [String: URL]()) { $0[$1.standardizedFileURL.path] = $1 }
            .values
        return unique.sorted { lhs, rhs in
            let leftVersion = numericStateVersion(lhs)
            let rightVersion = numericStateVersion(rhs)
            if leftVersion != rightVersion { return leftVersion > rightVersion }
            // Newer installations keep the live catalog directly under CODEX_HOME;
            // prefer it over the legacy sqlite/ copy when versions tie.
            let rootPath = codexHome.appendingPathComponent(lhs.lastPathComponent).standardizedFileURL.path
            return lhs.standardizedFileURL.path == rootPath && rhs.standardizedFileURL.path != rootPath
        }.first
    }

    private func numericStateVersion(_ url: URL) -> Int {
        let stem = url.deletingPathExtension().lastPathComponent
        return Int(stem.dropFirst("state_".count)) ?? -1
    }

    private func queryRolloutPaths(from url: URL) -> Set<String>? {
        catalogWaitingForWAL = false
        let interval = diagnostics.beginInterval(.databaseQuery)
        var succeeded = false
        var fields: [String: DiagnosticValue] = [:]
        defer { diagnostics.endInterval(interval, outcome: succeeded ? .success : .unavailable, fields: fields) }
        // A read-only WAL connection needs its sidecar. Between writer shutdown
        // and recreation it may be absent; avoid repeatedly asking SQLite to
        // open it (and flooding the system log). Never ignore a live WAL using
        // immutable=1, or create/checkpoint Codex's database ourselves.
        if isWaitingForWAL(at: url) {
            catalogWaitingForWAL = true
            fields["errorCategory"] = .string("walUnavailable")
            return nil
        }
        var database: OpaquePointer?
        let openResult = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard openResult == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }

        var columns: Set<String> = []
        var info: OpaquePointer?
        if sqlite3_prepare_v2(database, "PRAGMA table_info(threads)", -1, &info, nil) == SQLITE_OK {
            defer { sqlite3_finalize(info) }
            while true {
                let result = sqlite3_step(info)
                if result == SQLITE_ROW, let name = sqlite3_column_text(info, 1) {
                    columns.insert(String(cString: name))
                } else if result == SQLITE_DONE {
                    break
                } else {
                    return nil
                }
            }
        }
        guard columns.contains("rollout_path"), columns.contains("archived") else { return nil }
        let order = columns.contains("updated_at_ms") ? "updated_at_ms" : (columns.contains("updated_at") ? "updated_at" : "rowid")
        let sql = "SELECT rollout_path FROM threads WHERE archived = 0 AND rollout_path IS NOT NULL ORDER BY \(order) DESC LIMIT \(maxCachedFiles)"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let root = sessionRoot.standardizedFileURL.path
        let prefix = root + "/"
        var result = Set<String>(minimumCapacity: rolloutPaths.count)
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW, let path = sqlite3_column_text(statement, 0) {
                let value = String(cString: path)
                // Previously validated absolute paths already belong to this reader's
                // session root. Recheck relative paths and potential parent traversal.
                if rolloutPaths.contains(value), value.hasPrefix(prefix), !value.contains("/..") {
                    result.insert(value)
                    continue
                }
                let resolved: URL
                if value.hasPrefix("/") {
                    resolved = URL(fileURLWithPath: value, isDirectory: false)
                } else if value == "sessions" || value.hasPrefix("sessions/") {
                    resolved = codexHome.appendingPathComponent(value, isDirectory: false)
                } else {
                    resolved = sessionRoot.appendingPathComponent(value, isDirectory: false)
                }
                let standardized = resolved.standardizedFileURL.path
                if standardized == root || standardized.hasPrefix(prefix) { result.insert(resolved.path) }
            } else if step == SQLITE_DONE {
                break
            } else {
                return nil
            }
        }
        succeeded = true
        return result
    }

    private func isWaitingForWAL(at url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 20), header.count == 20,
              header.prefix(16) == Data("SQLite format 3\0".utf8),
              header[18] == 2 || header[19] == 2 else { return false }
        var info = stat()
        return stat(url.path + "-wal", &info) != 0 && errno == ENOENT
    }

    private func update(metadata: ActivityFileMetadata, previous: ActivityFileState?, sampledAt: Date, launchDate: Date?) throws -> ActivityFileState {
        var state = previous ?? ActivityFileState(metadata: metadata)
        let reset = previous == nil || metadata.identity != previous?.metadata.identity
            || metadata.size < state.offset || metadata.modifiedAt < state.modifiedAt
            || (metadata.size == state.offset && metadata.modifiedAt != state.modifiedAt)
        if reset {
            state = ActivityFileState(metadata: metadata)
            // Skipping an old file also consumes its existing extent. Leaving
            // offset at zero would read that history as growth on the next poll.
            state.offset = metadata.size
            guard metadata.modifiedAt >= sampledAt.addingTimeInterval(-activeWindow) else { return state }
            let data = try readTail(url: URL(fileURLWithPath: metadata.path, isDirectory: false), size: metadata.size, state: &state)
            let result = CodexActivityParser.consume(data: data, state: &state, launchDate: launchDate, dates: eventDates)
            sampledParsedRecords += result.parsedRecords
            sampledParseFailures += result.parseFailures
        } else if metadata.size > state.offset {
            let growth = metadata.size - state.offset
            if growth > Int64(maxTailBytes) {
                // Retain the last known lifecycle when a large non-lifecycle
                // record pushes its start outside the bounded tail. Its original
                // freshness deadline still applies; replacement resets above.
                state.pending.removeAll()
                state.discardingPartialLine = false
                let data = try readTail(url: URL(fileURLWithPath: metadata.path, isDirectory: false), size: metadata.size, state: &state)
                let result = CodexActivityParser.consume(data: data, state: &state, launchDate: launchDate, dates: eventDates)
                sampledParsedRecords += result.parsedRecords
                sampledParseFailures += result.parseFailures
            } else {
                let data = try readRange(url: URL(fileURLWithPath: metadata.path, isDirectory: false), offset: state.offset, length: growth)
                let result = CodexActivityParser.consume(data: data, state: &state, launchDate: launchDate, dates: eventDates)
                sampledParsedRecords += result.parsedRecords
                sampledParseFailures += result.parseFailures
            }
            state.offset = metadata.size
        }
        state.metadata = metadata
        state.modifiedAt = metadata.modifiedAt
        return state
    }

    private func readTail(url: URL, size: Int64, state: inout ActivityFileState) throws -> Data {
        let start = max(Int64(0), size - Int64(maxTailBytes))
        let data = try readRange(url: url, offset: start, length: size - start)
        guard start > 0 else { return data }
        let preceding = try readRange(url: url, offset: start - 1, length: 1)
        guard preceding.first != 10 else { return data }
        // A bounded tail usually starts inside a JSON record. This fragment is
        // not malformed source data and must never be passed to the parser.
        guard let newline = data.firstIndex(of: 10) else {
            state.discardingPartialLine = true
            return Data()
        }
        return Data(data.suffix(from: data.index(after: newline)))
    }

    private func readRange(url: URL, offset: Int64, length: Int64) throws -> Data {
        guard length > 0 else { return Data() }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(max(0, offset)))
        let data = try handle.read(upToCount: Int(min(length, Int64(maxTailBytes)))) ?? Data()
        // Do not commit an offset past bytes actually read if a writer truncated
        // or replaced the file between metadata acquisition and the read.
        guard data.count == Int(min(length, Int64(maxTailBytes))) else { throw CocoaError(.fileReadUnknown) }
        sampledBytesRead += data.count
        return data
    }

    private func unavailable(at date: Date, reason: ActivityUnavailability = .catalogUnavailable) -> CodexActivitySnapshot {
        CodexActivitySnapshot(isWorking: false, activeTaskCount: 0, isAvailable: false,
                              detail: "Codex activity unavailable", sampledAt: date, unavailability: reason)
    }

    private func idle(at date: Date) -> CodexActivitySnapshot {
        CodexActivitySnapshot(isWorking: false, activeTaskCount: 0, isAvailable: true, detail: "Codex idle", sampledAt: date)
    }
}

struct ActivityRefresh: Sendable {
    let snapshot: CodexActivitySnapshot
    var nextExpiry: Date? = nil
    var catalogNeeded = false
    var catalogUnavailable = false
    var usingCachedCatalog = false
    var watchTargets: ActivityWatchTargets? = nil
}

struct ActivityFileIdentity: Sendable, Equatable {
    let device: Int64
    let inode: UInt64
}

struct ActivityFileMetadata: Sendable, Equatable {
    let path: String
    let size: Int64
    let modifiedAt: Date
    var identity: ActivityFileIdentity? = nil
}

enum ActivityLifecycle: Sendable, Equatable { case unknown, active, idle }

struct ActivityFileState: Sendable, Equatable {
    var metadata: ActivityFileMetadata
    var offset: Int64 = 0
    var pending = Data()
    var discardingPartialLine = false
    var lifecycle: ActivityLifecycle = .unknown
    var modifiedAt: Date
    var lastLifecycleAt: Date?
    var lastHeartbeatAt: Date?

    init(metadata: ActivityFileMetadata) {
        self.metadata = metadata
        self.modifiedAt = metadata.modifiedAt
    }
}

enum CodexActivityParser {
    struct ParseResult { let parsedRecords: Int; let parseFailures: Int }

    static func consume(data: Data, state: inout ActivityFileState, launchDate: Date?,
                        dates: EventDates = EventDates()) -> ParseResult {
        var parsedRecords = 0
        var parseFailures = 0
        var incoming = data
        if state.discardingPartialLine {
            guard let newline = incoming.firstIndex(of: 10) else {
                return ParseResult(parsedRecords: 0, parseFailures: 0)
            }
            incoming = Data(incoming.suffix(from: incoming.index(after: newline)))
            state.discardingPartialLine = false
        }
        state.pending.append(incoming)
        // Keep the buffer intact while scanning. Removing its prefix per record
        // can repeatedly copy the remaining megabytes when Data shares storage.
        var cursor = state.pending.startIndex
        let decoder = JSONDecoder()
        while let newline = state.pending[cursor...].firstIndex(of: 10) {
            if Task.isCancelled { break }
            let line = state.pending[cursor..<newline]
            cursor = state.pending.index(after: newline)
            guard let record = try? decoder.decode(ActivityRecord.self, from: Data(line)) else {
                parseFailures += 1
                continue
            }
            parsedRecords += 1
            guard record.type == "event_msg" else { continue }
            guard let timestamp = record.timestamp, let eventDate = dates.parse(timestamp) else {
                parseFailures += 1
                continue
            }
            if let launchDate, eventDate < launchDate { continue }
            guard let type = record.payload?.type else {
                parseFailures += 1
                continue
            }
            switch type {
            case "task_started":
                state.lifecycle = .active
                state.lastLifecycleAt = eventDate
                state.lastHeartbeatAt = nil
            case "task_complete", "turn_aborted":
                state.lifecycle = .idle
                state.lastLifecycleAt = eventDate
                state.lastHeartbeatAt = nil
            case "token_count", "item_completed":
                if state.lifecycle == .active { state.lastHeartbeatAt = eventDate }
            default:
                break
            }
        }
        state.pending.removeSubrange(..<cursor)
        if state.pending.count > 64 * 1024 {
            state.pending.removeAll(keepingCapacity: false)
            state.discardingPartialLine = true
        }
        return ParseResult(parsedRecords: parsedRecords, parseFailures: parseFailures)
    }

    /// Decode only lifecycle metadata, without materializing message text, tool
    /// output, or nested content. JSONDecoder still validates each complete line.
    private struct ActivityRecord: Decodable {
        let type: String?
        let timestamp: String?
        let payload: Payload?

        enum CodingKeys: String, CodingKey { case type, timestamp, payload }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            type = try? values.decode(String.self, forKey: .type)
            if type == "event_msg" {
                timestamp = try? values.decode(String.self, forKey: .timestamp)
                payload = try? values.decode(Payload.self, forKey: .payload)
            } else {
                timestamp = nil
                payload = nil
            }
        }

        struct Payload: Decodable {
            let type: String?
        }
    }

    /// Each reader actor reuses its own formatters across file notifications.
    final class EventDates {
        private lazy var fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private lazy var wholeSeconds = ISO8601DateFormatter()

        func parse(_ value: String) -> Date? {
            fractional.date(from: value) ?? wholeSeconds.date(from: value)
        }
    }
}

enum CodexActivityClassifier {
    static let freshness: TimeInterval = 15 * 60

    static func snapshot(states: [ActivityFileState], sampledAt: Date, sourceAvailable: Bool) -> CodexActivitySnapshot {
        guard sourceAvailable else {
            return CodexActivitySnapshot(isWorking: false, activeTaskCount: 0, isAvailable: false,
                                         detail: "Codex activity unavailable", sampledAt: sampledAt, unavailability: .catalogUnavailable)
        }
        var active = 0
        var uncertain: ActivityUnavailability?
        for state in states {
            let age = sampledAt.timeIntervalSince(state.modifiedAt)
            guard age >= 0 else { continue }
            switch state.lifecycle {
            case .active:
                guard let latestEvent = [state.lastLifecycleAt, state.lastHeartbeatAt].compactMap({ $0 }).max() else {
                    uncertain = uncertain ?? .unresolvedLifecycle
                    continue
                }
                let eventAge = sampledAt.timeIntervalSince(latestEvent)
                if eventAge >= 0, eventAge <= freshness { active += 1 }
                else if eventAge > freshness { uncertain = .expiredHeartbeat }
                else { uncertain = uncertain ?? .unresolvedLifecycle }
            case .unknown:
                if age <= freshness { uncertain = uncertain ?? .unresolvedLifecycle }
            case .idle:
                break
            }
        }
        if let uncertain, active == 0 {
            return CodexActivitySnapshot(isWorking: false, activeTaskCount: 0, isAvailable: false,
                                         detail: "Codex activity unavailable", sampledAt: sampledAt, unavailability: uncertain)
        }
        if active > 0 {
            let noun = active == 1 ? "task" : "tasks"
            return CodexActivitySnapshot(isWorking: true, activeTaskCount: active, isAvailable: true, detail: "Codex active (\(active) \(noun))", sampledAt: sampledAt)
        }
        return CodexActivitySnapshot(isWorking: false, activeTaskCount: 0, isAvailable: true, detail: "Codex idle", sampledAt: sampledAt)
    }
}
