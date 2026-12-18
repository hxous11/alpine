# Alpine

A small native macOS menu bar app that shows your **Claude usage limits** at a glance (the 5-hour session and the weekly limits) and **keeps your Mac awake while Claude Code is working**.

- **Accurate numbers.** Alpine reads the same usage data as Claude Code's `/usage`: session %, weekly %, per-model weekly limits and exact reset times. They're not estimates.
- **Pace aware.** A marker shows how far through the 5-hour window you are, and Alpine tells you if you're on track to hit the limit before it resets.
- **Smart keep-awake.** Alpine stops idle sleep only while Claude Code (or a build tool you choose) is working. It lets go after an idle grace period, at a battery floor, or after a maximum hold time. The display can still sleep.
- **Light.** Written in Swift and AppKit, with a SwiftUI popover that's built only while it's open. There are no web views, helpers or dependencies. It uses about 15 MB of memory and close to 0% CPU when idle.
- **Live from Claude Code.** One line in your Claude Code status line script hands Alpine your usage every time Claude Code updates. While Claude Code is open, Alpine makes no requests to Anthropic, so it can't be rate limited.
- **RESYNC.** One button re-reads your Claude Code login and fetches fresh numbers. Use it after signing in again, switching accounts or a network hiccup.
- **Automatic updates.** Alpine checks GitHub releases once a day (or when you click **Check Now**), then downloads, installs and relaunches itself.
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

- **Click** the menu bar item to open the popover. **Right-click** it for Refresh, Resync, Check for Updates, Settings and Quit. **⌥⌘A** toggles the popover from anywhere.
- **Settings** has these tabs: General (launch at login, refresh rate, idle pause), Display (five menu bar styles: Bars, Ring, Text, Peak, Both; countdown; thresholds; appearance; accent), Alerts, Keep Awake, and Account.

| Menu bar colour | Meaning |
|---|---|
| Accent (blue) | Under 75% of the session |
| Orange | 75% or more |
| Red | 90% or more. When you hit the limit, the item shows the time it comes back |
| Small orange dot | Alpine is keeping your Mac awake |
| Grey `–` | Offline or not signed in. The popover still shows the last known values |

## How it works

- **Usage:** Alpine asks Anthropic's usage endpoint for your current limits. It uses the OAuth login Claude Code keeps in your macOS Keychain (`Claude Code-credentials`). It reads the login through `/usr/bin/security`, so there's no Keychain prompt each launch. Alpine never stores, refreshes or changes that login. Anthropic limits how often this data can be read, so Alpine asks sparingly. **Smart** (the default) checks every 5 min while Claude Code is in use and every 20 min otherwise. You can also choose 5 or 15 min. Opening the popover only checks if the numbers are more than 3 min old. Checks pause while your Mac is idle. If Anthropic asks Alpine to wait, Alpine stays quiet: it keeps the last numbers with their age, waits 5 min (then 10, 20… up to 1 h) and remembers the wait across restarts. A window whose reset time has passed shows 0% until new numbers arrive.
- **Claude Code bridge:** Claude Code sends live `rate_limits` (5-hour and weekly) to its status line command. In **Settings › Account › Live numbers from Claude Code**, click **Set Up**. Alpine adds this one line right after `input=$(cat)` in the script named in `~/.claude/settings.json`:
  ```bash
  { d="$HOME/Library/Application Support/Alpine"; mkdir -p "$d" && printf '%s' "$input" > "$d/statusline.json.tmp" && mv -f "$d/statusline.json.tmp" "$d/statusline.json"; } 2>/dev/null & # alpine-bridge
  ```
  It runs in the background and never changes what your status line shows. **Remove** takes it out again. If your script reads its input differently, add the line yourself after it, using whatever variable holds the JSON. While the bridge is live, Alpine only asks Anthropic every 15 min, for per-model limits and usage from other apps.
- **RESYNC** drops the cached login, clears any error, reads the login from the Keychain again, fetches fresh usage (unless Anthropic has asked Alpine to wait) and re-checks keep-awake.
- **Updates:** Alpine asks `api.github.com/repos/hxous11/alpine/releases/latest`. If the release is newer, it downloads the `.dmg`, checks that the app inside has Alpine's bundle ID and a valid signature, swaps `/Applications/Alpine.app` once Alpine quits, and relaunches. You can turn automatic checks off in **Settings › Account**.
- **Keep awake:** Alpine checks running processes every 15 s and watches `~/.claude/projects` with FSEvents (no polling) to see when a Claude Code session is actually writing. While that's true, it holds a `PreventUserIdleSystemSleep` power assertion. You can check this with `pmset -g assertions`. Closing the lid still sleeps the Mac.
- **Privacy:** nothing leaves your Mac except the usage request to Anthropic. There's no analytics or telemetry.

### Known limitations

- The usage endpoint is the one Claude Code uses, and it isn't a documented public API. Anthropic may change it.
- Claude Code refreshes its own login when you use it. If you haven't opened Claude Code for a while and the login has expired, Alpine asks you to open Claude Code once.
- Automatic updates use GitHub's public API, so they only work while this repository is **public**. If it's private, **Check Now** says so and you update by downloading the DMG by hand.
- The 7-day history is built from what Alpine sees while it's running, so it fills in over your first week.

## Build from source

```bash
git clone https://github.com/hxous11/alpine.git && cd alpine
scripts/build.sh 0.1.2        # → dist/Alpine.app and dist/Alpine-0.1.2.dmg (universal, ad-hoc signed, styled installer window)
```

For quick checks during development:

```bash
swift build && .build/debug/Alpine --selftest          # fetch once, print parsed limits (never the token)
.build/debug/Alpine --snapshot /tmp/alpine-shots       # render popover + settings to PNGs (debug builds only)
.build/debug/Alpine --test-install path/to/Alpine.dmg  # run the real update-install path against a local DMG (debug only)
```

## License

Apache 2.0. See [LICENSE](LICENSE).
