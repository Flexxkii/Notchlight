# Changelog

## [1.3.4](https://github.com/Flexxkii/Notchlight/releases/tag/v1.3.4) — 2026-12-23

- Keep the working glow steady on battery and resume pulsing on external power.
- Lower the pulse frame rate and pause the animation when the overlay is hidden, the display sleeps, or the session becomes inactive.
- Reduce background work for notch hover detection and Codex activity monitoring.

[Release notes](docs/releases/1.3.4.md)

## [1.3.3](https://github.com/Flexxkii/Notchlight/releases/tag/v1.3.3) — 2026-12-12

- Clarify activity, allowance resets, window selection and attention setup.
- Stop paused pulses and reduce idle diagnostics, catalog queries and refreshes.
- Separate diagnostic outcomes and verify packaged versions and revision.

[Release notes](docs/releases/1.3.3.md)

## [1.3.2](https://github.com/Flexxkii/Notchlight/releases/tag/v1.3.2) — 2026-11-30

- Verify the Codex executable's OpenAI signing identity at launch. The optional usage reader now requires macOS 14.4 or later.
- Start new installations disconnected and explain CLI and local session access beside the Settings switch.
- Create hook backups and replacement files with owner-only permissions before writing configuration data.

[Release notes](docs/releases/1.3.2.md)

## [1.3.1](https://github.com/Flexxkii/Notchlight/releases/tag/v1.3.1) — 2026-11-30

- Preserve folders during signal cleanup and keep newer signals when an older one is dismissed.
- Detect Codex activity promptly during catalog refreshes and skip repeated checks of missing session files.
- Keep complete usage replies when the helper exits and distinguish failure causes in local diagnostics.
- Clarify paused, unavailable, and last-known readings in the preview and its accessibility value.

[Release notes](docs/releases/1.3.1.md)

## [1.3.0](https://github.com/Flexxkii/notchlight/releases/tag/v1.3.0) — 2026-11-07

- Show explicit Codex approval/input requests through optional local hooks.
- Accept expiring local status signals from the bundled command-line helper.
- Check for signed updates, show release notes, install, and relaunch with Sparkle.
- Optionally reduce effects on battery power or in Low Power Mode.

[Release notes](docs/releases/1.3.0.md)

## [1.2.3](https://github.com/Flexxkii/Notchlight/releases/tag/v1.2.3) — 2026-11-06

- Pause usage refreshes during system sleep, preserve the last successful usage,
  and refresh on wake. Cancelled requests cannot overwrite newer results.
- Speed up large activity-log reads by decoding only lifecycle metadata,
  scanning each buffer once, and reusing date formatters within a batch.
- Avoid redundant database retries during missing-WAL gaps when cached sessions
  and native file notifications remain usable. Recovery safeguards remain active.

[Release notes and download details](docs/releases/1.2.3.md)

## [1.2.2](https://github.com/Flexxkii/Notchlight/releases/tag/v1.2.2) — 2026-10-13

- Restored signed app-group sharing for widget updates. Packaged builds now
  reject missing or ad-hoc signing and verify shared-group configuration before
  replacing the existing app, which is preserved in a backup.
- Reduced diagnostics export memory by reading logs incrementally and retaining
  a compact record index. Report text and exported log contents are preserved.
- Removed the explicit Settings and Show Border shortcuts and notch-menu key
  equivalents to prevent conflicts with other apps.

[Release notes and download details](docs/releases/1.2.2.md)

## [1.2.1](https://github.com/Flexxkii/notchlight/releases/tag/v1.2.1) — 2026-10-08

- Reduced repeated display and appearance metadata in diagnostic samples.
  Resource measurements and activity state still record every two seconds;
  full context records on change and is checkpointed every minute.
- Corrected activity diagnostics during temporary missing-WAL gaps: successful
  cached session reads report success, with database availability recorded
  separately. Genuine activity unavailability remains explicit.

[Release notes and download details](docs/releases/1.2.1.md)

## [1.1.1](https://github.com/Flexxkii/notchlight/releases/tag/v1.1.1) — 2026-09-27

### Fixed

- Restored Codex usage refreshes with desktop app versions that package their
  CLI under `Contents/Resources/codex-cli/bin/codex`. Notchlight now finds this
  launcher in both ChatGPT and Codex app bundles, including per-user installs.
- Kept support for the previous bundled executable location, standalone CLI
  installations, and executables on `PATH`.

[Release notes and download details](docs/releases/1.1.1.md)
· [All changes since 1.1.0](https://github.com/Flexxkii/notchlight/compare/v1.1.0...v1.1.1)

## [1.1.0](https://github.com/Flexxkii/notchlight/releases/tag/v1.1.0) — 2026-09-17

Notchlight now fits more naturally into your day, with automatic startup,
a friendlier first launch, and less repeated work behind the scenes.

### Added

- **Launch at login.** Enable it in **Settings → General** to start Notchlight
  when you sign in. The native checkbox reflects macOS's current status and
  offers a shortcut to Login Items when approval is needed.
- **A first-run guide to the notch menu.** New installations show a short
  “Click your notch” hint. It disappears when the menu opens, when dismissed,
  or after 12 seconds. Existing users skip the hint.

### Improved

- **Activity tracking reacts to file changes.** Codex start, completion, and
  interruption events update the border without repeatedly scanning unchanged
  logs every two seconds. A periodic safety check and polling fallback keep
  detection resilient when notifications are unavailable.
- **A lighter animated preview.** Core Animation now drives the Settings
  glow, preserving its appearance while removing per-frame SwiftUI updates.
  Animation pauses when Settings is hidden and respects Reduce Motion.
- **Clearer documentation.** Expanded feature descriptions and instructions
  for launch at login and activity tracking.

### Fixed

- Activity tracking retries automatically when the local Codex task catalog
  is temporarily unavailable, including recovery after its WAL sidecar returns.
- Unchanged activity snapshots no longer trigger unnecessary UI updates.
- File replacement, truncation, dropped notifications, sleep/wake, and Codex
  restarts are covered by the activity observer's reconciliation and recovery.

[Release notes and download details](docs/releases/1.1.0.md)
· [All changes since 1.0.3](https://github.com/Flexxkii/notchlight/compare/v1.0.3...v1.1.0)

## [1.0.3](https://github.com/Flexxkii/notchlight/releases/tag/v1.0.3) — 2026-09-16

- Fixed old Codex logs being rescanned as new data after startup.
- Refreshed file metadata reliably detects appended events and truncation.

[Full release notes](docs/releases/1.0.3.md)

## [1.0.2](https://github.com/Flexxkii/notchlight/releases/tag/v1.0.2) — 2026-09-16

- Added a choice between used and remaining Codex allowance across the border,
  Settings preview, hover details, and notch menu.

[Full release notes](docs/releases/1.0.2.md)

## [1.0.1](https://github.com/Flexxkii/notchlight/releases/tag/v1.0.1) — 2026-09-16

- First public release, with customizable notch borders, Codex usage and
  activity, native Settings, local diagnostics, and bundled legal documents.

[Full release notes](docs/releases/1.0.1.md)
