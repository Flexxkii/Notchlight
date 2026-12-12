# Notchlight usage guide

Notchlight is a small macOS 14+ utility that draws a responsive border around a MacBook notch. It detects every notched display automatically, follows the display’s safe-area geometry, and supports click-through interaction. Click the notch border to open the native menu; hover shows the current Codex usage and exact reset date. Settings are persisted locally.

It uses AppKit’s display safe-area APIs and requires no extra dependency.

The settings window includes five ruler-like ticks at 0%, 25%, 50%, 75%, and 100% of the border path. You can enable them, choose their color, and adjust thickness and length. Advanced controls set the outward offset, top padding, and opacity; notch spacing moves the border and ticks together.

## Launch at login

In **Settings → General**, check **Launch at login** to start Notchlight automatically
when you log in to your Mac. Uncheck it to stop future automatic launches; the app
keeps running until you quit it. This setting applies after signing in, rather than
before login during boot.

The checkbox reflects macOS's login-item status. If macOS needs approval, use
**Open Login Items…** and allow Notchlight in System Settings. Returning to
Notchlight refreshes the checkbox. Opening Settings or resetting appearance does
not enable launch at login.

Use the packaged, signed **Notchlight.app**, preferably in Applications, for this
feature; `swift run` launches a bare executable instead of an app bundle.

## Appearance controls

- **Start / End:** drag the sliders or type percentages from 0 to 100. On the notch, 0% is the top-left corner and 100% is the top-right, following the sides and bottom.
- **Border color:** choose any opaque color with the native macOS color picker. The preview, outline, and glow use the selected color.
- **Codex working color:** blue by default; temporarily replaces the normal border color while Codex is working.
- **Show only while Codex is working:** enable this to hide the border and ruler ticks when idle. **Hide after inactivity** keeps them visible after work stops for 1, 5, 10, 30, or 60 minutes, or hides them immediately. The default timeout is 1 minute. New activity cancels the timeout; the next idle period starts a fresh timeout. The notch menu and hover details stay available while the border is hidden.
- **Line weight, spacing, and soft glow:** adjust the outline’s appearance.
- **Busy glow:** when Codex is working, the notch border and settings preview pulse smoothly every 1.8 seconds. The glow stops when Codex becomes idle or you turn off **Show border**. You can still hover or open the notch menu. Reduce Motion keeps the busy glow static.
- **Hide when swiping:** optional Input Monitoring support hides the border during desktop swipe transitions and restores it after the swipe finishes or is canceled. Permission is requested only when you press the Allow button. This passively observes private gesture fields that may change with macOS updates; if unavailable, the app uses the standard desktop-transition fallback.
- **Desktop transitions:** without swipe monitoring permission, the overlay hides in Mission Control and briefly fades/slides out when macOS reports a Space change, then eases back after the transition settles. Rapid switches postpone its return. Reduce Motion uses a fade without sliding. Public AppKit reports the Space change rather than a trackpad swipe's start or progress, so it cannot guarantee concealment from the first frame of an interactive swipe. The fallback remains available without Input Monitoring permission.

Changes apply immediately and persist across launches. Moving one endpoint past the other moves the other endpoint along with it. Equal percentages hide the line. Reset appearance restores the default red outline; while connected, Codex continues to control its length and glow.

## Requirements

- macOS 14 or later
- Xcode 26 or newer with Swift 6.2 or newer (includes the Icon Composer asset compiler)

## Run from source

```sh
swift run Notchlight
```

Run the test suite with:

```sh
swift test
```

## Build the app bundle

The packaging script builds a release binary, compiles the Ember Notch Icon Composer document at `Resources/Notchlight.icon`, creates `build/Notchlight.app`, and signs the host and widget with the identity in `NOTCHLIGHT_SIGNING_IDENTITY`. It does not install anything into Applications.

To edit the shipping icon, open `Resources/Notchlight.icon` in Icon Composer and rebuild. The build uses Apple's `actool` to generate `Assets.car` and the `.icns` compatibility renditions with a macOS 14 minimum, then merges the compiler's icon metadata into the app's Info.plist. `swift run` launches an executable directly; use the packaged app to see its bundle icon. The script also bundles the license, terms, privacy policy, and third-party notices for offline access.

```sh
./scripts/build-app.sh
```

Pass `--open` only when you want the newly built app launched:

```sh
./scripts/build-app.sh --open
```

The implementation notes reference Apple’s [`NSScreen.auxiliaryTopLeftArea`](https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea) and [`NSScreen.safeAreaInsets`](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets) APIs.

## Codex connection

The **Connect to Codex** switch lets account usage drive the border. Under **Usage display**, choose **Used** (the default) or **Remaining**. Remaining shows 100% minus the reported usage: for example, 41% used becomes 59% remaining. The choice is saved and updates the border length, preview, settings percentage, hover details, and notch menu. Resetting appearance preserves this choice.

Fresh installs start disconnected. Turning the switch on starts the local session activity reader and requests usage through your signed-in Codex CLI. Usage reads require macOS 14.4 or later so macOS can verify the OpenAI-signed executable at launch. Notchlight checks ChatGPT and Codex desktop installations in Applications and the standard standalone CLI locations; shell wrappers and custom PATH entries are unsupported.

**Usage window → Automatic** chooses the five-hour window when reported, then the weekly window, then another available limit. Only reported choices are enabled. A 30-day duration does not establish a calendar month. If a saved choice disappears, you can wait for it to return or click **Use Automatic**. Missing limits are shown as unavailable, never as a measured 0% used or 100% remaining.

The app reads usage about once per minute while Codex is working and every five minutes during healthy idle periods. It uses the installed Codex CLI’s [local app-server account API](https://learn.chatgpt.com/docs/app-server). It uses your existing Codex sign-in, makes no model requests, and never reads or stores authentication tokens. If activity remains uncertain, two consecutive healthy usage reads allow the five-minute interval. Confirmed work restores the one-minute schedule. A wake, account change or manual refresh requests a new reading.

All windows come from one reading. The earliest reset or 15 minutes of age makes that reading stale. The app refreshes at the deadline and labels the old percentage as last known until a current reading arrives. An expired reply or failure retries after about a minute. A missing account or sign-out clears the affected data. Quit the app or disconnect to stop its monitoring.

Your color, line weight, and spacing stay adjustable while connected. Disconnecting restores your saved manual start, end, and glow settings.

Activity follows file-change notifications using local Codex task lifecycle metadata (`task_started`, `task_complete`, and `turn_aborted`), with a safety check about once a minute. If file watching is unavailable, checks fall back to every two seconds. Only lifecycle state and timestamps are retained. The app reads the local task catalog without changing it and checks whether the Codex desktop app is running. If SQLite temporarily removes the catalog’s write-ahead log, Notchlight can still follow sessions it already knows from that catalog. With a working file watcher, it picks up the catalog again on a file event or the next safety check. When the cache or watcher is unavailable, catalog retries start after one second and back off to at most 30 seconds. Completed and interrupted tasks stop the glow. A session with recent metadata alone cannot start the glow. A task without a heartbeat for 15 minutes becomes uncertain. Settings explains whether it is waiting for lifecycle details, a task update, a readable file or the local catalog. Confirmed work in another session takes priority. This activity source depends on Codex’s local file format; remote-only work or future format changes may not be detected.

## Performance diagnostics

Diagnostic logging starts automatically and stays local to this Mac. In **Settings → Diagnostics**, you can turn recording off, reveal the logs, or export a ZIP containing the raw measurements, environment metadata, and a readable report. **Export diagnostics…** is also in the notch menu, so you can export without opening the animated settings preview. Exporting does not upload anything.

Logs live in `~/Library/Logs/Notchlight/Diagnostics/`. They rotate at 10 MiB and retain at most 24 hours or 50 MiB. Disabling recording keeps existing logs available for export. Avoid editing the active files; use an exported snapshot for analysis.

During activity, Notchlight samples every two seconds and flushes about every five seconds. After ten seconds of stable idle, the intervals increase to ten and fifteen seconds respectively. State changes resume detailed sampling. Export and normal shutdown flush pending records. A sudden interruption can lose the latest batch, and short peaks may fall between samples. Turn on **Keep detailed samples while idle** for short-lived problems.

Notchlight samples its CPU time, physical memory footprint, resident memory, disk I/O, page-ins, and wakeups. CPU uses the Activity Monitor convention: **100% is one fully occupied core**. Memory and CPU peaks are sampled peaks, so brief spikes between samples may be higher. Sleep, wake, restarts, missing samples, and logging errors are marked explicitly. The recorder batches disk writes and aggregates frequent mouse/render activity instead of logging every callback.

Each measurement is accompanied by automatic context: Codex connection and activity, overlay/pulse visibility, display and Reduce Motion configuration, hover/swipe/menu state, and settings visibility. Activity checks include file/cache counts and bytes read; usage refreshes include RPC timings and helper-process measurements. The short-lived `codex app-server` helper is tracked separately; its final CPU total or memory peak may be incomplete if it exits between observations. Timings and coincident resource changes indicate where to investigate, not proof that one operation caused all CPU work in that interval. GPU utilization and power in watts are not measured.

Each segment carries the producer version, build and executable UUID. The ZIP metadata identifies the exporting app separately. The report distinguishes failures, cancellations, timeouts and unavailable results. It measures recovered activity episodes using monotonic time and separates cached reads during catalog gaps from failed reads.

Only allowlisted performance metadata is saved. Logs exclude conversation text, RPC payloads, authentication tokens, account identifiers, task titles, and absolute paths to Codex session files.

For a useful 5–30 minute test, use the packaged **Release** app and spend a few minutes in each relevant state:

1. Disconnect Codex, close Settings, and leave the overlay idle.
2. Connect Codex and keep it idle long enough to include a five-minute usage refresh.
3. Run a Codex task with the busy glow visible and Settings closed.
4. Open Settings while Codex is working, then minimize or close it.
5. Hover the notch, open its menu, and switch desktops; optionally repeat with swipe monitoring enabled.

No test labels are needed. Export afterward and share the ZIP for investigation. The report groups automatically observed states and flags gaps, partial helper measurements, and mixed-state intervals. For deeper investigation, Instruments can record the matching signposts for activity checks, database work, usage refreshes, and RPC stages.
