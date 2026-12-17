# Alpine

A small native macOS menu bar app that shows your **Claude usage limits** at a glance (the 5-hour session and the weekly limits) and **keeps your Mac awake while Claude Code is working**.

- **Accurate numbers.** Alpine reads the same usage data as Claude Code's `/usage`: session %, weekly %, per-model weekly limits and exact reset times. They're not estimates.
- **Pace aware.** A marker shows how far through the 5-hour window you are, and Alpine tells you if you're on track to hit the limit before it resets.
- **Smart keep-awake.** Alpine stops idle sleep only while Claude Code (or a build tool you choose) is working. It lets go after an idle grace period, at a battery floor, or after a maximum hold time. The display can still sleep.
- **Light.** Written in Swift and AppKit, with a SwiftUI popover that's built only while it's open. There are no web views, helpers or dependencies. It uses about 15 MB of memory and close to 0% CPU when idle.
- **Quiet alerts.** Native notifications at the thresholds you pick, for pace warnings, a fresh session, the weekly reset, or when keep-awake lets go.

## Install

1. Download `Alpine-x.y.z.dmg` from [Releases](https://github.com/hxous11/alpine/releases) and drag **Alpine** into **Applications**.
2. Alpine isn't notarized, so macOS blocks it the first time. Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway** next to the message about Alpine.
   Or run this in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Alpine.app
   ```
3. Allow notifications when asked (optional).

**Requirements:** macOS 14 Sonoma or later (Apple silicon or Intel), and [Claude Code](https://docs.anthropic.com/en/docs/claude-code) signed in with your Claude account (`claude` → `/login`).

## Using it

- **Click** the menu bar item to open the popover. **Right-click** it for Refresh, Settings and Quit. **⌥⌘A** toggles the popover from anywhere.
- **Settings** has these tabs: General (launch at login, refresh rate, idle pause), Display (five menu bar styles: Bars, Ring, Text, Peak, Both; countdown; thresholds; appearance; accent), Alerts, Keep Awake, and Account.

| Menu bar colour | Meaning |
|---|---|
| Accent (blue) | Under 75% of the session |
| Orange | 75% or more |
| Red | 90% or more. When you hit the limit, the item shows the time it comes back |
| Small orange dot | Alpine is keeping your Mac awake |
| Grey `–` | Offline or not signed in. The popover still shows the last known values |

## How it works

- **Usage:** every 30 s, 1 min or 5 min (your choice), Alpine asks Anthropic's usage endpoint for your current limits. It uses the OAuth login Claude Code keeps in your macOS Keychain (`Claude Code-credentials`). It reads the login through `/usr/bin/security`, so there's no Keychain prompt each launch. Alpine never stores, refreshes or changes that login. Refreshes pause while your Mac is idle and resume when you're back.
- **Keep awake:** Alpine checks running processes every 15 s and watches `~/.claude/projects` with FSEvents (no polling) to see when a Claude Code session is actually writing. While that's true, it holds a `PreventUserIdleSystemSleep` power assertion. You can check this with `pmset -g assertions`. Closing the lid still sleeps the Mac.
- **Privacy:** nothing leaves your Mac except the usage request to Anthropic. There's no analytics or telemetry.

### Known limitations

- The usage endpoint is the one Claude Code uses, and it isn't a documented public API. Anthropic may change it.
- Claude Code refreshes its own login when you use it. If you haven't opened Claude Code for a while and the login has expired, Alpine asks you to open Claude Code once.
- The 7-day history is built from what Alpine sees while it's running, so it fills in over your first week.

## Build from source

```bash
git clone https://github.com/hxous11/alpine.git && cd alpine
scripts/build.sh 0.1.0        # → dist/Alpine.app and dist/Alpine-0.1.0.dmg (universal, ad-hoc signed)
```

For quick checks during development:

```bash
swift build && .build/debug/Alpine --selftest          # fetch once, print parsed limits (never the token)
.build/debug/Alpine --snapshot /tmp/alpine-shots       # render popover + settings to PNGs (debug builds only)
```

## License

Apache 2.0. See [LICENSE](LICENSE).
