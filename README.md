# Notchlight

**Your AI usage in a blink.**

Notchlight is a native macOS utility that turns your MacBook's notch into a
customizable status light. See your Codex usage at a glance, follow its activity,
or simply give your notch a border in a color you like.

[Download the latest release](https://github.com/Flexxkii/notchlight/releases/latest)
· [Features](#features)
· [Usage guide](docs/usage.md)
· [Changelog](CHANGELOG.md)
· [License](LICENSE)
· [Privacy](PRIVACY.md)

![Notchlight settings and live border preview](docs/images/notchlight-settings-dark.png)

## Features

### Codex usage and activity

- **Usage border:** the line around your notch shows your Codex allowance as
  **Used** or **Remaining**. The same choice applies to the preview, Settings,
  hover details, and notch menu.
- **Usage windows:** choose **5-hour**, **Weekly**, or **Automatic**, which
  prefers the five-hour window, then weekly, then another available limit.
  Monthly requires a reported calendar month. Use **Automatic** to switch
  away from a saved window that is no longer available.
- **Automatic and manual refresh:** usage refreshes about once per minute while
  working and every five minutes during healthy idle. A reset triggers a fresh
  read. Previous values are marked as last known until a current reading arrives.
  You can also refresh from Settings.
- **Activity indicator:** local Codex activity switches the border to your
  working color. The glow stays steady on battery and pulses when plugged in.
  Reduce Motion keeps it steady on either power source. The glow stops when
  work ends.
- **Show only while working:** optionally hide the border and ruler ticks
  after Codex becomes idle. Choose immediately or a delay of 1, 5, 10, 30, or
  60 minutes. New activity brings them back.
- **Optional connection:** use your installed Codex CLI and existing sign-in.
  Disconnecting restores your saved manual border range and glow settings.

### Notch interactions

- **Attention indicator:** optional Codex hooks show an amber border for explicit
  approval or input requests. Setup preserves existing hooks and requires a
  one-time trust review in Codex. No inactivity-based guessing.
- **Custom local signals:** scripts can show working, success, failure, or
  attention states using the bundled `notchlight` command. Sources expire
  independently and can be dismissed from Settings or the notch menu.
  See the [signal guide](docs/status-signals.md).

- **Hover details:** the notch expands horizontally to show the selected usage
  percentage and reset date/time. Adjust the hover text size in Settings.
- **Native context menu:** left-click or right-click the notch to connect or
  disconnect Codex, show or hide the border, open Settings, export diagnostics,
  or quit. Hover details and the menu remain available when the border is hidden.
- **First-run hint:** new users see an animated arrow and “Click your notch”
  callout. It disappears when the menu opens, when dismissed, or after 12 seconds.
  Completion is remembered across launches; existing installations skip it.
- **Keyboard shortcuts:** Settings and Show Border have no assigned shortcuts,
  and the notch menu has no shortcut keys. Use the menu to access these actions.
  Standard macOS window, text-editing, and app Quit commands remain available
  while Notchlight is active.

### Appearance and preview

- **Manual line range:** without Codex connected, set the start and end from
  0–100%. The path runs from the top-left corner, around the notch, to the
  top-right corner.
- **Border styling:** choose a custom color or a red, orange, green, blue,
  purple, or white preset. Adjust line weight, notch spacing, and manual soft
  glow, with a separate color for Codex activity.
- **Ruler ticks:** show markers at 0%, 25%, 50%, 75%, and 100%. Customize their
  color, thickness, length, outward offset, top padding, and opacity.
- **Live preview:** see appearance changes immediately in the Settings notch
  preview and on your display. Preferences are saved locally across launches.
- **Reset controls:** restore all appearance defaults or reset only the ruler
  ticks. Appearance reset preserves your Codex connection and usage-display choice.

### macOS integration

- **Battery-aware effects:** optionally use a static border without glow or
  animated notch transitions on battery or in Low Power Mode. Saved appearance
  returns on external power when Low Power Mode is off.
- **In-app updates:** check for releases, read release notes, and install with
  relaunch. Sparkle verifies signed feeds and archives before extraction;
  automatic checks are opt-in. See [software updates](docs/software-updates.md).

- **Launch at login:** start Notchlight automatically when you sign in to your
  Mac. Enable it in **Settings → General**; the checkbox follows macOS's
  login-item status and guides you to System Settings if approval is needed.
- **Automatic notch detection:** follow the physical notch geometry on each
  compatible display and update when the display configuration changes.
- **Desktop transitions:** the overlay follows Spaces and full-screen apps.
  Optional **Hide when swiping** conceals it during desktop swipes and restores
  it afterward; standard desktop-transition handling remains available without
  Input Monitoring permission.
- **Background operation:** close Settings and keep the notch overlay running.
  The overlay does not take keyboard focus, and clicks outside its interaction
  region pass through to other apps.
- **Native Settings and accessibility:** resizable, scrollable Settings follow
  light or dark appearance, with labeled controls and Reduce Motion support.
  The first-run hint also adapts to Reduce Transparency and increased contrast.

### Diagnostics and offline information

- **Local performance diagnostics:** enable or disable recording, reveal the
  log folder, or export a ZIP with a readable report and measurements such as
  CPU, memory, disk I/O, wakeups, and app activity. For brief spikes, turn on
  **Keep detailed samples while idle**. Exporting does not upload anything.
- **Offline legal documents:** read the license, terms of use, privacy policy,
  and third-party notices from **Settings → License & terms** or the
  **About Notchlight & Legal…** application-menu item.

The app is independent of Apple and OpenAI. Codex is optional: manual border
controls work without a Codex account. The Codex integration uses your installed
CLI and existing sign-in; it does not include a subscription or extra usage.

## Download and install

If you have Notchlight 1.3.0 or later, choose **Check for Updates…** in the notch menu. For a fresh install or an earlier version, follow the steps below.

1. Open the [latest release](https://github.com/Flexxkii/Notchlight/releases/latest).
2. Download `Notchlight-1.3.3-macOS-arm64.zip`, then unzip it.
3. Move `Notchlight.app` to Applications and open it.
4. Adjust the border, or enable **Connect to Codex** if Codex is installed and
   signed in on your Mac.

**Current release:** the downloadable build is for **Apple Silicon** and is
**Apple Development signed, not Developer ID signed or notarized**. macOS may block the
first launch. If you trust the download, try opening it, then use **System
Settings → Privacy & Security → Open Anyway**, following
[Apple's instructions](https://support.apple.com/en-us/102445). Managed Macs
may not permit an override. You do not need to disable Gatekeeper globally.

To verify the download, place the ZIP, `appcast.xml`, and `SHA256SUMS.txt` in the
same folder, then run `shasum -a 256 -c SHA256SUMS.txt`.

The repository and its releases are public.

## Requirements and compatibility

| | Requirement |
| --- | --- |
| Operating system | macOS 14 or later |
| Visible notch border | A supported notched MacBook display |
| Published 1.3.3 build | Apple Silicon (`arm64`) |
| Optional Codex usage reader | macOS 14.4 or later, an OpenAI-signed Codex CLI, and a compatible sign-in |
| Building from source | Full Xcode 26+ with Swift 6.2+ and Icon Composer asset compilation |

The minimum deployment target is macOS 14. The release was built and checked
on macOS 27.2.1 with Xcode 27.2. The automated checks also passed on
macOS 26.7.3 with Xcode 26.6. Runtime behavior on macOS 14 remains unverified.
Intel builds are not included or tested.

Account usage refreshes about once per minute while working or recovering from
an error. Healthy idle and two successful readings during uncertain activity
allow a five-minute interval. Refreshes pause during
system sleep, preserve the last successful usage, and resume on wake.
Local activity follows file changes, with a safety check about once per minute
and a two-second polling
fallback if file watching is unavailable. Missing usage is shown as unavailable, not 0%.
Local Codex formats can change, and remote-only activity may not be detected.
Use Codex itself as the authority for billing, limits, and task completion.

**Hide when swiping** is optional and requests Input Monitoring only after you
press Allow. It observes undocumented gesture fields, so an OS update may affect
it. The public desktop-transition fallback works without that permission. The
current app is distributed directly and has not been approved for the Mac App
Store; a store edition would require further compatibility work.

## Build from source

Clone the repository and select your full Xcode installation. For a private
repository, your GitHub account must have access.

```sh
git clone https://github.com/Flexxkii/notchlight.git
cd notchlight
swift test
export NOTCHLIGHT_SIGNING_IDENTITY="Your Apple Development or Developer ID identity"
./scripts/build-app.sh
```

The app is written in Swift 6 using SwiftUI and AppKit. Sparkle is pinned as the
software-update dependency. The script builds the app and signal command, compiles
the Icon Composer asset, bundles the legal documents, verifies them, and signs
the result locally. It creates `build/Notchlight.app`; it does not install it.

```sh
# Build and launch the packaged app:
./scripts/build-app.sh --open

# Run directly while developing (the packaged app has the correct app icon):
swift run Notchlight

# Rebuild and produce the ZIP and SHA-256 file in dist/:
./scripts/package-release.sh
```

Builds target the build machine's architecture. Packaged builds require
`NOTCHLIGHT_SIGNING_IDENTITY`, using an identity listed by
`security find-identity -v -p codesigning`. The host and extension are signed with
Hardened Runtime and a timestamp. The packaging check validates their signatures,
signing team, shared app group, extension sandbox, and matching versions before
replacing the existing bundle. The prior app is preserved under `build/previous-app.*`.
Without a signing identity, use `swift run Notchlight` for development.
Signing alone does not notarize the app; notarization and stapling are separate steps.

Pull requests run the Swift tests, packaging contracts and legal document
comparison without signing. The [release procedure](docs/software-updates.md)
records the packaged executable UUID, versions and source revision.

The editable shipping icon is `Resources/Notchlight.icon`. Open it in Icon
Composer, make your changes, and rebuild. Root legal documents are canonical;
run `./scripts/sync-legal.sh` after editing them to refresh the SwiftPM copies.

## Desktop widgets

Version 1.2.0 includes native small and medium WidgetKit widgets. Both show
**Remaining**, independently of the app's Used/Remaining preference. The medium
widget centers one ring when the account has only one allowance. See
[widget implementation and validation](docs/widgets.md) for data semantics,
freshness, installation checks, and current limitations.

Live shared data requires a team-backed Apple signing identity for both the host
and extension:

```sh
NOTCHLIGHT_SIGNING_IDENTITY="Your Apple Development or Developer ID identity" ./scripts/build-app.sh
```

The script derives the app group from the identity's actual team and signs the
embedded sandboxed extension before the host. Missing or ad-hoc signing is rejected
before touching the existing app because it cannot authorize widget shared-container
access. No signing certificate, team ID, credentials, or profile is committed.
Launching the packaged app once is required before its widgets can appear in
the macOS gallery. Open **Edit Widgets**, search for **Notchlight Usage**, and
choose a small or medium widget. The download includes the signed host and extension.

## Screenshots

| Attention and power controls, dark | Attention and power controls, light |
| --- | --- |
| ![Attention and power controls](docs/images/notchlight-status-signals-dark.png) | ![Attention and power controls in light appearance](docs/images/notchlight-status-signals-light.png) |

These feature images render the real SwiftUI controls with an isolated sample
approval request and simulated battery state; they contain no account data.

The settings screenshots use the real app views with sample usage data in an
isolated fixture. They show the in-window notch preview, not a photographed
physical camera notch. Your appearance and values will follow your settings.
The legal screenshot is captured from the packaged release app. All three
screenshots were captured on macOS 27.

| Light appearance | License, terms, and privacy |
| --- | --- |
| ![Notchlight in light appearance](docs/images/notchlight-settings-light.png) | ![Notchlight legal documents](docs/images/notchlight-legal.png) |

## Privacy and diagnostics

Settings and performance logs stay on your Mac. There is no maintainer-operated
backend or automatic analytics upload. Codex's CLI may contact OpenAI using your
existing account. The optional activity reader examines local Codex session
files to extract lifecycle metadata; it does not retain conversation text.

Diagnostics are enabled by default and can be disabled in Settings. They rotate
while recording with a target retention of 24 hours or 50 MiB. Exporting saves a
ZIP you choose and does not upload it. See the full [privacy policy](PRIVACY.md)
for access, retention, deletion, and permission details, and the
[usage guide](docs/usage.md) for diagnostic workflows.

## License and contributions

Notchlight is offered under your choice of two **unmodified standard licenses**:

| License | Permitted purposes |
| --- | --- |
| [PolyForm Noncommercial 1.0.0](LICENSES/PolyForm-Noncommercial-1.0.0.txt) | Use, modification, and sharing for the license's permitted noncommercial purposes. |
| [PolyForm Internal Use 1.0.0](LICENSES/PolyForm-Internal-Use-1.0.0.txt) | Use and modification for your or your company's internal business operations; no distribution rights. |

This means you can use Notchlight personally for a permitted noncommercial
purpose or internally at work. Noncommercial forks and sharing are permitted
under the Noncommercial alternative. Neither alternative grants a general right
to sell copies or paid forks. Distributing something free of charge does not
necessarily make its purpose noncommercial.

These are alternative licenses: choose the one that covers your intended use.
The [full license texts and project notice](LICENSE) control over this summary.
Notchlight is **source-available**, not OSI-approved open source. Third-party
material retains its independent permissions in [third-party notices](THIRD_PARTY_NOTICES.md).

Also read the [terms of use](TERMS.md), [privacy policy](PRIVACY.md), and
[contribution terms](CONTRIBUTING.md). Contributors retain copyright and offer
accepted contributions under both licenses so recipients have the same choice.
Future terms do not retroactively revoke permissions already granted.

The app includes all four legal documents offline under **Settings → License &
terms**, with an additional **About Notchlight & Legal…** application-menu item.

## Support

Report bugs or ask licensing questions through
[GitHub Issues](https://github.com/Flexxkii/notchlight/issues). Include your macOS
version, app version, and steps to reproduce. Review diagnostics before sharing
and never upload authentication files or conversation content.

Created by [Flexxkii](https://github.com/Flexxkii).
