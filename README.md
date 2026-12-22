<p align="center">
  <img src="Docs/DexBar-icon.png" width="112" alt="DexBar app icon">
</p>

<h1 align="center">DexBar</h1>

<p align="center">
  A small, native macOS menu-bar app for the Codex usage limits on your ChatGPT account.
</p>

<p align="center">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/platform-macOS%2014.0%2B-brightgreen">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple_Silicon-M1%2B-black?logo=apple&amp;logoColor=white">
  <img alt="Developer ID notarised" src="https://img.shields.io/badge/Notarised-Developer%20ID-success">
  <a href="https://github.com/vmlrodrigues/DexBar/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/vmlrodrigues/DexBar?label=latest"></a>
</p>

<p align="center">
  <a href="https://github.com/vmlrodrigues/DexBar/releases/latest/download/DexBar.dmg"><img alt="Download DexBar for Mac" src="https://img.shields.io/badge/Download_for_Mac-007AFF?style=for-the-badge&amp;logo=apple&amp;logoColor=white"></a>
</p>

DexBar uses the ChatGPT account already signed in through the Codex CLI. It is built with
SwiftUI and AppKit, contains no web view, and stays out of the Dock. The normal display is
deliberately quiet: weekly usage remains primary, while shorter or model-specific limits
surface only when Codex reports that they matter.

Version **0.5.1** hides the credit forecast when your included allowance renews and
keeps your balance visible.
[0.5.1 release notes](https://github.com/vmlrodrigues/DexBar/releases/tag/v0.5.1)

<p align="center">
  <a href="Docs/DexBar-current.png"><img src="Docs/DexBar-current.png" width="600" alt="DexBar showing the minimal weekly usage view"></a>
</p>

<p align="center"><sub>The minimal weekly view, using sample data.</sub></p>

> [!NOTE]
> DexBar is an independent, unofficial tool. It is not made or endorsed by OpenAI. It uses
> a local Codex app-server interface that may change or stop working in a future Codex release.

## What it shows

- Weekly usage, percentage used, time remaining, and the exact reset date.
- Active shorter windows, such as a five-hour model limit, only after they have actually
  been used or reached.
- Model-specific long windows once they reach warning territory, without filling the popover
  with inactive or low-usage meters.
- A local weekly projection that carries recent measured pace across allowance rollovers.
  During the new week's first day it is labelled **Based on recent history** and gradually
  switches to that week's observations. With no usable prior history, it waits for 24 hours.
  When enough recent movement exists, DexBar blends the window pace with a recency-weighted trend.
- A compact daily history for the current and recent weekly windows, including honest markers
  when this Mac did not observe enough data to attribute usage to an exact day.
- A deliberately quiet short-window projection after one hour, shown only when it points to
  at least 60% usage by reset.
- The ChatGPT plan and default Codex service mode—Standard, Fast, or Ultra Fast—when the local
  app server reports them.
- Usage-credit status when Codex reports credits, a non-zero balance, or unlimited access.
- Connection, stale-data, missing-CLI, and sign-in states while retaining the last successful
  reading whenever possible.
- The exact application version and build number in the popover footer.

The menu bar normally represents the weekly window. If an active supplementary window becomes
more urgent, DexBar automatically surfaces that window instead. Its text can be configured as
percentage and time, time and percentage, percentage only, or time only.

Codex can report 100% while you still have included usage left. DexBar holds the general
allowance at **99%** until Codex confirms the limit. If you have usage credits, a wallet
or card icon and compact balance then replace the percentage in the menu bar. For example,
`62.1k · 3d 21h` means about 62,100 credits remain and the allowance resets in 3 days
and 21 hours. Hover for the full balance. The percentage returns when the allowance renews.
If both windows report 100% and Codex hasn’t identified which one blocked usage, the
countdown shows the next reset. Each meter stays at 99% until its own limit is confirmed.

## Daily history

Open **History**—or select the weekly meter—to see how much of the current allowance was used
on each local calendar day. With the popover open, press **Right Arrow** to open daily history
and **Left Arrow** to return to the weekly view. Future days remain visible as quiet placeholders,
while boundary times make partial first and last days explicit. Extended windows open with today visible;
small arrows beside the daily strip provide access to earlier and later days. Readings are
stored as absolute UTC timestamps. All daily totals and date labels are calculated in your
Mac’s current time zone and update when it changes, including during travel. Day lengths
follow the local calendar, including daylight-saving transitions. The time-zone label shows
which zone is being used; changing zones does not discard readings or restart tracking.

Use the arrows beside the date range to move between allowance windows. Background refreshes
keep the selected window in place while it remains in the stored history.

Daily totals use these markers:

| Example | Meaning |
| --- | --- |
| `+5%` | Usage measured from a reset or a baseline close to local midnight. |
| `≈5%` | Estimated daily attribution across a longer observation gap. |
| `≥5%` | At least this much usage since the first observation; the day's baseline is incomplete. |
| `—` | No daily total is available, or the day is still in the future. |

<p align="center">
  <a href="Docs/DexBar-history-current.png"><img src="Docs/DexBar-history-current.png" width="600" alt="DexBar daily history showing the current usage week"></a>
</p>

<p align="center"><sub>The current usage week, with its local time zone and future days visible.</sub></p>

If OpenAI starts a new allowance before the advertised reset, DexBar closes the previous window
at the reported boundary when known, or the first observed replacement otherwise, and marks
it as an early reset. The usage response does not say why an individual reset occurred, so
DexBar reports the event without guessing at its cause.

<p align="center">
  <a href="Docs/DexBar-history-reset.png"><img src="Docs/DexBar-history-reset.png" width="600" alt="DexBar daily history identifying an early usage-window reset"></a>
</p>

<p align="center"><sub>A shortened week clearly identified as an early reset.</sub></p>

History is calculated from readings stored on this Mac. Usage from another computer, or gaps
while DexBar is not running, may therefore be marked as estimated, partial, or unavailable.
Completed windows show the last observed percentage rather than claiming a final total that
this Mac may not have seen.

## When another limit matters

An active short window appears beneath the weekly allowance, with its model or bucket name for
context. Inactive short windows remain invisible.

<p align="center">
  <a href="Docs/DexBar-active-window.png"><img src="Docs/DexBar-active-window.png" width="560" alt="A weekly forecast of 74% with a 62–87% range, above an active five-hour window"></a>
</p>

<p align="center"><sub>An active five-hour window, using sample data.</sub></p>

The percentage above the bar is the main estimate of your usage at reset. For estimates up to
100%, a tick marks the value on the bar. The two percentages below show the low and high estimates,
allowing for differences in measured pace and rounding. The shaded band shows the part of the range
within the allowance. A chevron means the range extends past it. Orange means the range reaches
the limit, while red means the entire range is at or above it. Select the info button beside the
projection for an explanation.

Turn off **Show forecast range** in **Settings → Menu Bar** to use the compact meter. The
shading extends from current usage to the main estimate. The forecast shade turns orange
when that estimate reaches 100%, and a chevron marks estimates above 100%.

Weekly forecasts measure elapsed time, including quiet periods. A closely observed overnight
pause before the next allowance starts also counts; unknown gaps are not assumed to be idle.
Prior usage percentages never carry into the new allowance. Forecast-based alerts wait until
the current allowance has a full day of evidence; actual 80% and 95% usage alerts work as usual.

<p align="center">
  <a href="Docs/DexBar-projection-warning.png"><img src="Docs/DexBar-projection-warning.png" width="600" alt="A weekly forecast of 69% with an orange range of 52–110% that extends past the limit"></a>
</p>

<p align="center"><sub>A weekly forecast range crossing the limit, using sample data.</sub></p>

## Usage credits

The popover shows the remaining credit balance to two decimal places. A positive balance
below 0.01 appears as `<0.01`. A separate estimate beneath it shows
how long the balance may last at the recorded spending pace. It starts collecting evidence
when the balance begins falling and shows an estimate after one hour, labelled **Preliminary**
until 24 hours. It updates with each reading, initially using the overall spending pace,
then blending in an hourly-sampled, recency-weighted trend once at least six hours of recent
history are available. It does not convert subscription percentages into credits.

When Codex confirms that included usage is available again, the estimate disappears and
the balance stays visible. The next estimate uses only fresh credit spending history.
An unconfirmed reading between renewal and the next confirmed limit does not start
the clock. If Codex keeps omitting the permission signal, DexBar can still detect
spending from a falling balance.

Top-ups/refunds, account or plan changes, unavailable balances, backward clock adjustments,
and polling gaps over a day restart the estimate. If the service omits account identity,
the balance still displays but forecasting pauses and its history is discarded, preventing
different accounts' balances from being combined. After a full day without spending, it
waits for spending to resume.
Failed refreshes retain a clearly labelled last estimate rather than counting down from stale
data. Balance decreases may include expirations or adjustments: the service does not provide
a spending ledger, so the forecast assumes similar usage and no credit expiry.

## Reset credits

The **Reset credits** row shows how many Codex allowance resets are available, the closest
known expiry, and how much time is left. It appears below **Usage credits** when the spending
balance is visible. Click the row or press **R** in the weekly popover to show the exact times,
including seconds and the local time zone. Use the same control to collapse the list.

<p align="center">
  <a href="Docs/DexBar-reset-credits-expanded.png"><img src="Docs/DexBar-reset-credits-expanded.png" width="600" alt="Reset credits showing the next expiry countdown and a list of three exact expiry times"></a>
</p>

<p align="center"><sub>Expanded reset credits, using sample data.</sub></p>

Enable notifications in **Settings → Alerts** for reminders about 12 hours before expiry.
Quiet hours run from 9 pm to 8 am in your Mac’s local time. A reminder due during quiet
hours moves to 6 pm before that quiet period. Reminders due just before 9 pm can also move
earlier to allow time for the next refresh. If DexBar misses the evening reminder, it can
notify you on the next successful daytime refresh while the credit is available. The alert
includes the expiry time zone. DexBar must be running and have permission to send macOS
notifications.

## Other features

- Adaptive refresh: every minute during recent Codex activity or at 80% usage and above,
  every three minutes after brief inactivity, and every five minutes while idle.
- Immediate refresh when the popover opens and after the Mac wakes.
- Optional notifications at 80%, 95%, and when the weekly projection crosses the limit.
- An optional global shortcut to show or hide the popover from any app.
- Launch at login, manual refresh, clearing projection, credit, and daily history, and a manual update check.
- Daily Sparkle update checks that always ask before installing.

The global shortcut uses Carbon hotkey registration. It receives only the chosen combination,
ships disabled and unbound, and does not require Accessibility permission.

## Privacy

DexBar starts the installed Codex CLI's local app server and asks it for account rate limits
and the effective default service mode. It reuses the existing Codex sign-in but does not read
or copy authentication tokens into its own files or logs. Checking usage does not send a prompt,
consume allowance, or start a usage window.

For projection and daily history, DexBar stores window identifiers, usage percentages,
absolute UTC timestamps, reset dates, window durations and limit confirmations. Projection samples are retained
for eight days in `~/Library/Application Support/DexBar/projection-history.json`; usage readings
are retained for thirteen weeks in `~/Library/Application Support/DexBar/usage-readings.json`
(with one preceding baseline for retained cycles). Local days and coverage markers are derived
for display, rather than saved separately for each time zone.
Weekly forecasting uses only the latest eight days of those UTC readings. An account-and-plan
hash prevents future account or plan changes from borrowing earlier pace, while leaving daily
history intact. Existing unscoped readings are adopted on the first identified refresh.
Forecast account boundaries are also saved in `usage-readings.json.forecast-scope.json`, so an
older DexBar version cannot erase them when saving usage history. Readings added by an older
version after that checkpoint start fresh forecast evidence on the next successful refresh.
DexBar keeps eight days of credit balances and UTC observation times in `credit-history.json`,
along with the current forecast state and a SHA-256 account-and-plan hash. It does not
store the raw account ID. Upgrading from 0.5.0 or earlier keeps those balances and
restarts the estimate once because older versions did not record allowance renewals.
If you reopen 0.5.0 after the upgrade, it cannot save to the newer credit history file.
Credit history is recorded only while the service provides an account identity.
DexBar saves reset credit reminder expiry times and hashed identifiers in local
preferences to avoid repeating an alert after a relaunch.

The former `usage-history.json` is migrated automatically, with an untouched backup in the same
directory. The new filename protects UTC history if an older DexBar is launched accidentally.
Migration recovers observations from the old daily summaries and available projection samples.
Known old daily totals are also retained as separate summary evidence with UTC interval bounds,
so missing raw samples do not erase those totals in their original calendar days. These summaries
are never converted into invented timestamped readings. Migration cannot recover the precise
timing of every past increase, so some older totals may be estimated or incomplete when viewed
in a different time zone. All three histories and automatic
migration backups can be cleared from **Settings → Data & Privacy**. These files contain no
prompts, source code, raw account identifiers, or service-mode history.

DexBar watches filesystem-change notifications beneath `~/.codex/sessions` solely to choose a
fresher polling interval after Codex activity. It does not open or read the session contents.

## Requirements

- macOS 14 or later.
- An Apple-silicon Mac.
- Codex CLI installed and signed in with ChatGPT.

## Install

1. [Download the latest notarised DMG](https://github.com/vmlrodrigues/DexBar/releases/latest/download/DexBar.dmg).
2. Open the disk image and drag DexBar to Applications.
3. Launch DexBar. It will use the ChatGPT account already signed in through the Codex CLI.

DexBar checks for updates once every 24 hours and prompts before installing them. You can check
immediately from **Settings → General → Software updates**. Sparkle verifies downloads with a
DexBar-specific EdDSA signature in addition to Apple's code-signing and notarization checks.

## Build from source

```sh
swift test
./Scripts/build.sh
```

The app bundle is written to `dist/DexBar.app`. A normal invocation creates an ad-hoc-signed
development build: its menu-bar symbol is a hammer, automatic updates and login-item changes
are disabled, and the About pane identifies it as Development. The build script refuses to
replace that exact development bundle while it is running.

The number in parentheses after the version is the build number. DexBar derives it from the Git
commit count. Sparkle uses it to compare updates, and rebuilding the same commit keeps the same
number.

Regenerate every standard and Retina icon representation, plus `Resources/AppIcon.icns`, with:

```sh
swift Scripts/make-icon.swift
```

A release build is deliberately explicit and requires clean, committed source:

```sh
BUILD_CHANNEL=release SIGN=1 ./Scripts/build.sh
```

The release build finds a Developer ID Application identity and applies a hardened-runtime,
timestamped signature. It also embeds the exact Git revision and Git-derived build number;
missing or unknown build-channel metadata always fails closed as development behavior.

## Release process

```sh
BUILD_CHANNEL=release SIGN=1 ./Scripts/build.sh
./Scripts/notarize.sh
./Scripts/release.sh
PUBLISH=1 ./Scripts/release.sh
```

Store validated notarization credentials in the macOS Keychain once:

```sh
xcrun notarytool store-credentials PersonalProjectsNotary --sync
```

The scripts use that Keychain profile by default; set `NOTARY_KEYCHAIN_PROFILE` only when
deliberately using another validated profile. No App Store Connect private key or issuer
metadata is copied into the repository.

The release guard rejects dirty or unpushed source, development-channel builds, source-revision
or build-number mismatches, unsigned artifacts, and unstapled artifacts. It publishes a
versioned DMG, a stable latest-download DMG, and a SHA-256 checksum. The GitHub release is made
available before the signed `appcast.xml` entry is committed and pushed, so Sparkle never sees
an enclosure URL that still returns 404. Publication is resumable and verifies existing remote
assets byte-for-byte before continuing after a partial failure.

## Project layout

- `Sources/DexBarCore` — Codex app-server client, response mapping, formatting, notification
  policy, and projection logic.
- `Sources/DexBar` — AppKit lifecycle and menu-bar plumbing, SwiftUI views, preferences,
  notifications, polling, and Sparkle integration.
- `Tests/DexBarCoreTests` — window visibility, thresholds, build policy, projection, daily-history
  recording and migration, time-zone boundaries, service-mode mapping, client lifecycle,
  notifications, and formatting tests.
- `Scripts` — deterministic icon generation, application assembly, signing, notarization,
  appcast generation, and guarded GitHub publication.
- `Docs` — README screenshots generated by DexBar's headless native renderer, plus the app-icon
  preview.

## Licence

MIT — see [LICENSE](LICENSE). Sparkle's complete licence and bundled third-party notices are
retained in [Resources/ThirdPartyLicenses/Sparkle-LICENSE.txt](Resources/ThirdPartyLicenses/Sparkle-LICENSE.txt)
and included in the application bundle.
