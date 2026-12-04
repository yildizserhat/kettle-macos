# Kettle

A small macOS menu bar app that runs tasks at set times of the day and keeps your Mac awake while AI tools work.

The main use: send a short prompt to an AI coding CLI (Claude Code, Codex or Gemini) early in the morning, so your
usage window has already started when you sit down. Kettle can wake the Mac from sleep just before a task, and
it can keep the Mac awake while Claude Code, Codex or Gemini is busy, so long jobs aren't cut off by sleep.

<p align="center"><img src="docs/popover.png" width="360" alt="Kettle's menu bar popover: the next run, Keep awake set to While AI works, the scheduled wake and today's three tasks"></p>

## What it does

- **Tasks.** Each task runs on the days and at the time you choose. A task can:
  - send a prompt to an AI CLI (`claude -p`, `codex exec` or `gemini -p`),
  - run a shell command,
  - open a URL or an app,
  - show a notification.

  Each task's recent runs and their output are shown on its page in Settings → Tasks.
- **Wake Mac** (per task). Wakes the Mac from sleep a couple of minutes before the task runs.
- **Keep awake** (in the menu bar popover). Off, **While AI works** (default) or **Always**. Optionally also
  with the lid closed, while on the power adapter.

The menu bar icon is a kettle. It puffs steam when Kettle starts and keeps steaming while a task runs.

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask yildizserhat/tap/kettle
```

Or by hand:

1. Download `Kettle-<version>.zip` from the [latest release](https://github.com/yildizserhat/kettle-macos/releases/latest).
2. Unzip it and drag **Kettle** to your Applications folder.
3. Open Kettle. There's no Dock icon or window: look for the kettle in the menu bar.

Kettle is signed with a Developer ID and notarized by Apple, so it opens like any other downloaded app. It
needs macOS 14 Sonoma or later on Apple Silicon. For AI tasks, install and log in to the CLI you want to use
(`claude`, `codex` or `gemini`); Kettle finds it in your shell's `PATH` and in the usual install locations.

## Build from source

### Requirements

- macOS 14 Sonoma or later, Apple Silicon.
- Xcode with the Swift 6 toolchain.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.

### Build and run

1. Run `make release`. It builds Kettle and copies it to `/Applications/Kettle.app`. No Apple account is
   needed: without one, the app is signed to run on your Mac only.
2. Open Kettle. There's no Dock icon or window: look for the kettle in the menu bar.

Optional, if you have an Apple Developer team (a free Apple ID works too): create `Config/Local.xcconfig`
(it's git-ignored) with

```
DEVELOPMENT_TEAM = ABCDE12345
CODE_SIGN_IDENTITY = Apple Development
```

and set `BUNDLE_ID_PREFIX` in `Config/App.xcconfig` to a reverse-domain prefix of your own (e.g. `com.yourname`).

| Command | What it does |
|---|---|
| `make gen` | Generates `Kettle.xcodeproj` from `project.yml` (the project file isn't committed). |
| `make build` | Debug build into `build/`. |
| `make run` | Builds, quits a running copy and opens the Debug build. |
| `make test` | Builds and runs the unit tests (Swift Testing). |
| `make release` | Release build; quits a running Kettle and replaces `/Applications/Kettle.app`. |
| `make dist` | Notarized zip for a release in `build/dist/` (needs a paid team with a Developer ID certificate). |
| `make icon` | Re-renders the app icon from `Scripts/make-icon.swift`. |
| `make clean` | Removes `build/` and the generated project. |

Why sign with a team: macOS ties notification permission and launch at login to the app's signature. The
"run locally" signature changes with every build, so after each rebuild macOS asks for notifications again
and launch at login has to be switched on again. With a team signature that doesn't happen.

## Wake Mac

Scheduling a wake (`pmset schedule wake`) needs root. The first time you turn on **Wake Mac** for a task, macOS
shows its admin prompt **once** and Kettle installs `/etc/sudoers.d/kettle-pmset` with exactly this rule:

```
<you> ALL=(root) NOPASSWD: /usr/bin/pmset schedule *, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

The rule is checked with `visudo -c` before it's installed (mode 0440, root:wheel). If you cancel the prompt,
nothing changes and the switch stays off.

After that, Kettle keeps one-off wakes scheduled (`sudo -n pmset schedule wake "<date>" Kettle`) a couple of
minutes before each task with Wake Mac on, up to two days ahead. It updates them when you change a task, pause
Kettle, or the clock or time zone changes. Its wakes are tagged `Kettle`, so other scheduled power events are
never touched. List them with `pmset -g sched`.

**Trade-off:** any process running as your user can add or cancel one-off power events and switch lid-close
sleep off and on without a password. Nothing else is allowed. To revoke it: `sudo rm /etc/sudoers.d/kettle-pmset`.

The Mac has to be **asleep, not shut down**, and Kettle has to be running. It's most reliable when plugged in;
on battery with the lid closed a MacBook may not fully wake.

## Keep awake

**While AI works** checks running processes (`ps`) every 10 seconds. It counts Claude Code (in a terminal or
inside the Claude desktop app), Codex and Gemini as working while the process, or a command it runs through a
shell, used at least 1 % CPU since the last check. Long-lived helpers such as MCP and language servers don't
count. Kettle stays awake for 10 minutes after the last activity.

Only idle sleep is blocked (a power assertion, visible in `pmset -g assertions`); the display still turns off.

**Even with the lid closed** (off by default) uses the same admin rule as Wake Mac. While Kettle is keeping the
Mac awake *and* it's on the power adapter, Kettle runs `pmset -a disablesleep 1`, so closing the lid doesn't
sleep the Mac. It switches back (`disablesleep 0`) as soon as it stops keeping awake, the adapter is unplugged
or Kettle quits, and on the next launch after a crash. Check with `pmset -g | grep SleepDisabled`. Don't put a
MacBook in a bag while this is on.

## How scheduling behaves

- Times are wall-clock times in the current time zone, recomputed after sleep, clock changes and time zone
  changes.
- **Tasks only run while Kettle is running.** There's no background daemon.
- **Missed runs:** a run that was due while the Mac slept still starts if Kettle notices within the grace
  window (default 10 minutes); later than that it's recorded as "Skipped (missed)". Nothing is backfilled for
  time when Kettle wasn't running.
- **No double runs:** each scheduled slot runs at most once, even across restarts. "Run now" doesn't use up
  the day's scheduled run.
- **Retries:** scheduled runs retry on failure (default 2 retries, 30 s apart); "Run now" tries once.
- **Staying awake for a task:** while a task runs, and after a wake until the task that caused it has run,
  Kettle holds a "prevent idle sleep" assertion so the Mac doesn't fall back asleep first.
- **Network:** tasks with "Requires network" (the default for AI prompts) wait up to 60 s for a connection,
  otherwise they're recorded as "Skipped (no network)".
- **Daylight saving time:** a time skipped in spring (e.g. 02:30) runs once at the first valid moment after
  the gap; a time that occurs twice in autumn runs once, at the first occurrence.
- **New tasks start switched off**, so a half-configured task never fires.

## Where things are stored

Everything lives in `~/Library/Application Support/Kettle/`:

| File | Contents |
|---|---|
| `tasks.json` | Your tasks. Written atomically. |
| `history.jsonl` | Run history, one JSON object per line. Kept for 30 days or 1000 runs by default. |
| `settings.json` | App settings. |
| `slots.json` | Which scheduled slots already ran, so a slot never runs twice. |

Settings → General → Advanced has "Open data folder", the CLI path override, the grace window, the wake lead
time and the captured shell environment.

## Logs

Kettle logs through the unified logging system, with the bundle id as subsystem:

```sh
log stream --level debug --predicate 'subsystem == "com.serhat.kettle"'
```

(Use your own bundle id if you changed `BUNDLE_ID_PREFIX`.)

## Uninstall

1. In Settings → General, turn **Launch at login** off, then quit Kettle (menu bar popover → Quit).
2. Remove the wake rule: `sudo rm /etc/sudoers.d/kettle-pmset`. Wakes already scheduled expire within two days;
   cancel one sooner with `sudo pmset schedule cancel wake "MM/dd/yy HH:mm:ss" Kettle`.
3. Delete Kettle from Applications (or `brew uninstall --cask kettle`).
4. Delete the data folder: `rm -rf ~/Library/Application\ Support/Kettle`.

## Why not the App Store

App Store apps must run in the App Sandbox, which would block what Kettle is for: running CLIs from your
`PATH` and your login shell, scheduling wakes with admin rights, and reading other processes to tell when an AI
tool is working. Kettle runs without the sandbox but with the Hardened Runtime.

## Notes for developers

- The app's name lives in one place: `APP_NAME` in `Config/App.xcconfig`. The product name, bundle id,
  project/scheme name, data folder and log subsystem all follow from it; the Swift module is always `AppCore`.
- `LSUIElement = YES`: no Dock icon and no window at launch. The UI is a `MenuBarExtra` popover plus a Settings
  window hosted in an AppKit `NSWindow` (SwiftUI's `Settings` scene is unreliable in menu bar apps on macOS 14).
- GUI apps don't inherit your shell's `PATH`, so Kettle captures it once at launch with `/bin/zsh -ilc env` and
  uses it for AI and shell tasks.
- Processes are always started with an argument array, never by building a shell string from user input.
- The UI is always dark ("sleepy night" theme); all colors live in `Sources/UI/Theme/Theme.swift`.
- Kettle was called Warmup before. On first launch it moves `~/Library/Application Support/Warmup` over, takes
  over wakes tagged `Warmup`, and replaces `/etc/sudoers.d/warmup-pmset` the next time it installs its rule.

## License

[MIT](LICENSE) © 2026 Serhat Yildiz
