# Notchlight privacy policy

Version 1.3 · Effective 12 December 2026
Maintainer: Flexxkii (https://github.com/Flexxkii)
Contact: https://github.com/Flexxkii/notchlight/issues

## Local operation

Notchlight has no maintainer-operated backend, advertising SDK, analytics upload,
or automatic crash-report upload. The app does not send your settings, activity,
or diagnostic logs to Flexxkii. Its optional Codex integration communicates with
your installed Codex CLI; that CLI can contact OpenAI using your existing sign-in.
Local operation therefore does not mean that Codex makes no network requests.
Optional software-update checks also contact GitHub as described below.

## Settings

Appearance, connection preferences, and diagnostic preferences are stored in
macOS UserDefaults on your Mac. The packaged app uses the preferences domain
com.teodor.Notchlight. Settings remain until you change or remove them.

## Optional Codex integration

When you turn on Connect to Codex, Notchlight starts the installed Codex CLI's
local app-server to request account type and usage-window information. Account
responses may pass through process memory; Notchlight does not retain account
identifiers in its diagnostic logs. It does not directly open or store Codex
authentication tokens and does not make model-generation requests.

To discard values after account changes, the host watches authentication-file
metadata (such as replacement and modification times) without reading its token
contents. It also keeps a hash of the account response's email in memory for
comparison across reads. This hash is not saved in the widget or diagnostic logs.

To infer whether Codex is working, Notchlight checks whether the desktop app is
running, reads its local task catalog, and examines local session files under
CODEX_HOME or ~/.codex. Those files can contain conversation content. The reader
examines file data in memory to locate lifecycle events; it retains lifecycle
state and timestamps, not conversation text or task titles. This is read-only
access to the Codex catalog and session files. It may not detect remote-only work.

Usage refreshes about once per minute while working or recovering from an error,
and every five minutes during healthy idle or after two successful reads with
uncertain activity. A limit reset, account change, wake or manual request can
trigger an earlier refresh. Activity follows local file changes,
with a safety check about once per minute and a two-second polling fallback if
file notifications are unavailable. Turning off Connect to Codex or quitting
stops that monitoring.

## Status signals and attention hooks

Optional custom signals store a source name, state, user-supplied status text,
and creation/expiry times in `~/Library/Application Support/Notchlight/Signals/`.
The app watches that private local directory; it does not open a network port.
Any process running as your macOS user can send a signal. Avoid including secrets
in status messages because they can appear beside the notch and in Settings.
Signals expire within 24 hours; expired files are removed on the next signal
write, and dismissal removes the selected file. Quit and delete the Signals
directory to erase all stored signals.

Attention setup writes Notchlight hooks to the selected Codex home's `hooks.json`,
preserving existing entries and retaining a backup before modification. Codex
requires you to review and trust these hooks. Hook inputs may include tool
arguments in memory, but Notchlight decodes only event and correlation fields;
it saves only hashed session/turn identifiers, fixed status text, and timestamps.
It never sends hook inputs elsewhere, reads the referenced transcript, or makes
approval decisions. Turning off the indicator hides its signals; disable or
remove its hooks in Codex to stop the helper being invoked.

## Software updates and power state

Manual update checks and opt-in automatic checks contact GitHub to retrieve a
signed release feed and, when you choose installation, a signed app archive.
GitHub receives normal network request information such as your IP address and
user agent. No settings, account details, conversation content, diagnostic logs,
or custom signal messages are included. Sparkle system-profile reporting is not
enabled. Automatic checks are off by default, and unattended installation is
disabled. Disabling automatic checks stops scheduled update requests; manual
checks remain available.

Battery-aware effects read macOS power-source and Low Power Mode state locally.
These values control rendering and can appear as Boolean diagnostic context;
they are not uploaded and do not change system power settings.

## Desktop widgets

When built with a supported signing identity, the host saves a small, versioned
usage snapshot in its macOS app-group container. It contains allowance percentages,
durations, reset dates, sample times, the selected window, connection state, and
recent activity status. The sandboxed widget reads this local snapshot. It does
not run Codex or access credentials, account identifiers, conversation content,
or session files. WidgetKit controls when the widget refreshes.

The last snapshot remains after quitting so the widget can display explicitly
stale data. Disconnecting replaces it with an empty disconnected state. Account
changes detected while the host is running discard cached usage; startup also
clears the previous snapshot before reading the current account. While the host
is stopped, it cannot detect an account change, and the widget labels expired
values stale. macOS may retain rendered widget timelines until it refreshes them.

To remove the saved snapshot, disconnect in Notchlight and quit. The snapshot
file is `NotchlightWidgets/usage-v1.json` inside the app's group container under
`~/Library/Group Containers/<signing-team>.com.teodor.Notchlight.shared/`.

## Optional Input Monitoring

Hide when swiping can request macOS Input Monitoring permission after you press
Allow. Its passive event tap inspects gesture type, direction classification,
and phase to hide the border during horizontal desktop swipes. It does not
record keystrokes, pointer coordinates, or ordinary mouse events. It does not
access the camera or microphone. Disable the feature in Notchlight or revoke
Input Monitoring in System Settings → Privacy & Security to stop this access.

## Local performance diagnostics

Diagnostics are enabled by default. They sample CPU, memory, I/O, page-ins
and wakeups every two seconds during activity and every ten seconds during
stable idle. You can keep two-second sampling on in Settings.

Each log segment identifies the app version, build and executable UUID. Other
allowlisted metadata includes OS version, processor and memory capacity,
battery power, Low Power Mode, reduced effects, thermal state, timestamps,
process and session identifiers, display and accessibility context, hover
text size and the number of visible signals. Logs can include Codex connection
and activity state, reasons for unavailable activity, file and watch counts,
refresh reasons and timing. Logs exclude signal text. Diagnostics stay local
unless you choose to share them.

Logs exclude conversation text, task titles, authentication tokens, account
identifiers, raw RPC payloads, and absolute paths to Codex session files. They
are stored at ~/Library/Logs/Notchlight/Diagnostics/. While recording is active,
logs rotate with a target retention of at most 24 hours or 50 MiB. Cleanup runs
as part of recording; turning recording off or quitting does not delete old
logs or run a background cleanup service.

Settings → Diagnostics lets you stop recording, reveal logs, or export a ZIP.
An export contains raw measurements, the exporting app’s environment metadata,
and a readable report. It stays where you save it until you delete it. Copies you share or
back up are outside Notchlight's control.

## Deletion and control

Disconnect Codex and disable diagnostics to stop those activities, or quit the
app. To remove diagnostic data, quit and delete the Diagnostics folder above
and any exported ZIPs. To remove saved preferences, quit and run
`defaults delete com.teodor.Notchlight` in Terminal. That resets all Notchlight
preferences, not just privacy choices. Deleting Notchlight does not delete your
Codex account, its sign-in, or its session files.

## Links and voluntarily shared information

Opening the repository or support links uses your browser and GitHub's service.
GitHub's privacy policy applies there. Information you choose to put in issues,
including screenshots and diagnostics, becomes visible to people with access
to that repository. Use the contact link for privacy questions without posting
sensitive information. Notchlight itself has no account database to search or
delete on your behalf.

## Changes

Future versions may update this policy to describe their behavior. The policy
bundled with this version describes this version. Any new data transmission or
permission must be disclosed when introduced; a policy edit alone does not
change what an installed version does.
