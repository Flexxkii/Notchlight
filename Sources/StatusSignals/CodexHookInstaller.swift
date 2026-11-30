import Foundation
import Darwin

public enum CodexHookInstaller {
    public static let marker = "Notchlight attention indicator"

    /// Merge only our entries. A dated backup is retained before every change.
    public static func install(executable: URL, codexHome: URL) throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: codexHome, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let directory = open(codexHome.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0,
              try !hasUnsafeDirectoryACL(directory) else { throw CocoaError(.fileWriteNoPermission) }
        guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw CocoaError(.fileLocking) }
        let destination = codexHome.appendingPathComponent("hooks.json")
        var root: [String: Any] = [:]
        let previous = try readConfiguration(in: directory)
        if let previous {
            guard let decoded = try JSONSerialization.jsonObject(with: previous) as? [String: Any] else {
                throw SignalError.invalidHook
            }
            root = decoded
        }
        if let value = root["hooks"], !(value is [String: Any]) { throw SignalError.invalidHook }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let command = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "' codex-hook"
        for event in ["PermissionRequest", "PreToolUse", "PreModelRequest", "Stop", "Interrupt", "SessionEnd", "UserPromptSubmit"] {
            if let value = hooks[event], !(value is [[String: Any]]) { throw SignalError.invalidHook }
            var entries = hooks[event] as? [[String: Any]] ?? []
            // Remove only an entry we own in its entirety, never another hook
            // that happens to share a matcher or command prefix.
            entries.removeAll { entry in
                guard let handlers = entry["hooks"] as? [[String: Any]], handlers.count == 1 else { return false }
                return handlers.first?["statusMessage"] as? String == marker
            }
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command,
                                                                  "timeout": 3, "statusMessage": marker]]]
            if event == "PreToolUse" { entry["matcher"] = "^(request_user_input|functions\\.request_user_input)$" }
            entries.append(entry)
            hooks[event] = entries
        }
        root["hooks"] = hooks
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        if data == previous { return destination }
        if let previous {
            try write(previous, to: "hooks.notchlight-backup-\(UUID().uuidString).json", in: directory)
        }
        let temporary = ".hooks-\(UUID().uuidString).tmp"
        try write(data, to: temporary, in: directory)
        defer { unlinkat(directory, temporary, 0) }
        // Refuse if someone edited the source while the candidate was prepared.
        guard try readConfiguration(in: directory) == previous else { throw CocoaError(.fileWriteFileExists) }
        let flags = previous == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(directory, temporary, directory, "hooks.json", flags) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return destination
    }

    private static func readConfiguration(in directory: Int32) throws -> Data? {
        let fd = openat(directory, "hooks.json", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        let limit = 1_048_576
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_size <= limit else { throw CocoaError(.fileReadNoPermission) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == info.st_size else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    private static func write(_ data: Data, to name: String, in directory: Int32) throws {
        let handle = try createPrivateFile(name, in: directory)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
            unlinkat(directory, name, 0)
            throw error
        }
    }

    static func createPrivateFile(_ name: String, in directory: Int32) throws -> FileHandle {
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    // Mode 0600 cannot override an inherited allow ACL. Directory-only read
    // access is safe, provided it cannot change entries or the directory ACL.
    private static func hasUnsafeDirectoryACL(_ directory: Int32) throws -> Bool {
        guard let acl = acl_get_fd_np(directory, ACL_TYPE_EXTENDED) else {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        var index = ACL_FIRST_ENTRY
        while acl_get_entry(acl, Int32(index.rawValue), &entry) == 0 {
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(entry, &tag) == 0 else { throw CocoaError(.fileReadNoPermission) }
            index = ACL_NEXT_ENTRY
            guard tag == ACL_EXTENDED_ALLOW, let entry else { continue }
            var flags: acl_flagset_t?
            var permissions: acl_permset_t?
            guard acl_get_flagset_np(UnsafeMutableRawPointer(entry), &flags) == 0,
                  acl_get_permset(entry, &permissions) == 0 else { throw CocoaError(.fileReadNoPermission) }
            if acl_get_flag_np(flags, ACL_ENTRY_FILE_INHERIT) != 0 { return true }
            let writes = [ACL_ADD_FILE, ACL_ADD_SUBDIRECTORY, ACL_DELETE_CHILD, ACL_WRITE_SECURITY,
                          ACL_CHANGE_OWNER, ACL_WRITE_ATTRIBUTES, ACL_WRITE_EXTATTRIBUTES]
            if writes.contains(where: { acl_get_perm_np(permissions, $0) != 0 }) { return true }
        }
        return false
    }
}
