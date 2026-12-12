<div align="center">
  <img src="assets/logo.png" alt="OrbitHUD logo" width="112" height="112" />

  <h1>OrbitHUD</h1>

  <p><strong>Track every AI quota. Switch accounts before you hit zero.</strong></p>

  <p>
    A small always-on-top HUD that shows how much of your AI coding quota is left,<br />
    across 7 tools, before the limit stops you mid-task. Runs locally. No proxy, no telemetry.
  </p>

  <p>
    <a href="../../releases/latest/download/OrbitHUD-macOS.dmg"><img src="https://img.shields.io/badge/Download-macOS-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS" /></a>
    <a href="../../releases/latest/download/OrbitHUD-Windows-Setup.exe"><img src="https://img.shields.io/badge/Download-Windows-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Download for Windows" /></a>
    <a href="../../releases/latest/download/OrbitHUD-Linux-x86_64.AppImage"><img src="https://img.shields.io/badge/Download-Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black" alt="Download for Linux" /></a>
  </p>

  <p>
    <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/mojtaba-afraz/OrbitHUD?style=flat-square&color=38BDF8&label=release" alt="Latest release" /></a>
    <a href="../../releases"><img src="https://img.shields.io/github/downloads/mojtaba-afraz/OrbitHUD/total?style=flat-square&color=3DDB94&label=downloads" alt="Total downloads" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-A78BFA?style=flat-square" alt="MIT license" /></a>
    <a href="https://mojtaba-afraz.github.io/OrbitHUD/"><img src="https://img.shields.io/badge/website-live%20preview-22D3EE?style=flat-square" alt="Website" /></a>
  </p>

  <img src="assets/orbithud-showcase.png" alt="OrbitHUD: the full HUD with pooled accounts and quota bars, and the compact pill" width="100%" />
</div>

---

## Why OrbitHUD

AI coding tools ration usage in windows: a 5-hour limit, a weekly limit, a monthly credit. You usually find out you're out when a request fails halfway through a refactor.

OrbitHUD keeps the numbers in view while you work:

- **See it coming.** Every tool's remaining quota in one place, with reset countdowns and a burn-rate estimate of when you'll run out.
- **Get warned in time.** A native notification when a limit drops below your threshold, and another when it resets.
- **Keep going.** For Google Antigravity, save several accounts and switch to the one with the most quota left in one click, or let OrbitHUD switch automatically.

## Supported tools

All providers except Antigravity are **off by default**. You turn each one on in **Settings → Providers**.

| Tool | How OrbitHUD reads it | Multi-account switching |
| :--- | :--- | :---: |
| **Google Antigravity** | Its local language server on `127.0.0.1`. No network calls, no keys | ✅ |
| **Claude Code** | Your existing Claude Code login (Keychain or `~/.claude`) → Anthropic's usage endpoint | Planned |
| **Codex CLI** | `~/.codex/auth.json` → OpenAI's usage endpoint | Planned |
| **Cursor** | Cursor's local `state.vscdb` login → Cursor's usage endpoint | — |
| **GitHub Copilot** | Your `gh` login (or a saved token) → GitHub's Copilot quota endpoint | — |
| **OpenRouter** | An API key you paste in → OpenRouter's credits endpoint | — |
| **Gemini CLI / API** | `~/.gemini/oauth_creds.json` or an API key → Google's endpoints | — |

OrbitHUD only reuses logins you already have, or a key you paste into Settings. Pasted keys are stored in the macOS Keychain, or in Electron `safeStorage` on Windows and Linux.

## Features

**Quota at a glance**
- 5-hour, weekly and monthly windows for every enabled tool, with reset countdowns.
- A "closest to running out" summary, and a compact 52 px pill for while you code.
- Menu bar / system tray shows one number per provider, for the lowest, 5-hour or weekly window.

**Burn rate & analytics**
- Live `%/hr` burn rate and estimated time to depletion before the window resets.
- 7-day token chart and top models (from Antigravity's local transcripts).

**Alerts**
- Low-quota notification at 20, 15, 10 or 5 % remaining, and a reset notification when a window refills.
- One alert per cycle: no repeated alerts for the same window.

**Multi-account (Antigravity)**
- Save several accounts and see them side by side, plus their pooled 5-hour and weekly capacity.
- One-click switch, a suggestion when your active account runs low, or automatic switching at 5, 10 or 15 %.
- Sessions are kept encrypted in the OS keychain. Your chats and workspaces stay as they are.

**Fits your desktop**
- Floating HUD (on top across Spaces), desktop widget pinned to the wallpaper, or menu bar / tray only.
- Drag to reorder providers and quota rows. Hide what you don't need.
- Obsidian, Frost and Midnight themes, or follow the system light/dark setting.
- Global shortcuts with no extra permissions: `⌥⇧O` / `Alt+Shift+O` shows or hides the HUD, `⌥⇧P` / `Alt+Shift+P` toggles the compact pill.
- Refresh every 15 s, 30 s, 1 min, 2 min or 5 min.

**Native and light**
- macOS: Swift & SwiftUI with real behind-window blur. Windows & Linux: an Electron app with the same features.
- Polling slows down on its own when a tool isn't running, and never blocks the UI.
- Built-in updater: checks GitHub Releases and verifies every download against `SHA256SUMS.txt` before installing.

## Install

### Download

| Platform | Download | Requirements |
| :--- | :--- | :--- |
| **macOS** | [**OrbitHUD-macOS.dmg**](../../releases/latest/download/OrbitHUD-macOS.dmg) · [.zip](../../releases/latest/download/OrbitHUD-macOS.zip) | macOS 13 or later, Apple Silicon or Intel (Universal) |
| **Windows** | [**OrbitHUD-Windows-Setup.exe**](../../releases/latest/download/OrbitHUD-Windows-Setup.exe) | Windows 10 / 11, x64 |
| **Linux** | [**AppImage**](../../releases/latest/download/OrbitHUD-Linux-x86_64.AppImage) · [.deb](../../releases/latest/download/OrbitHUD-Linux-amd64.deb) | x86_64 (Ubuntu, Debian, Fedora, Arch, …) |

### One-line install

**macOS & Linux**
```bash
curl -fsSL https://raw.githubusercontent.com/mojtaba-afraz/OrbitHUD/main/scripts/install.sh | bash
```

**Windows (PowerShell)**
```powershell
irm https://raw.githubusercontent.com/mojtaba-afraz/OrbitHUD/main/scripts/install.ps1 | iex
```

### Package managers: coming soon

> [!NOTE]
> **Homebrew, WinGet and AUR packages are not published yet.** `brew install`, `winget install` and `yay -S` won't find OrbitHUD for now. Use the downloads or the one-line installer above. This section will be updated when the packages go live.

### First launch on macOS

OrbitHUD is open source and ad-hoc signed (no paid Apple Developer ID yet). If macOS says *"Apple could not verify OrbitHUD.app"*, open **System Settings → Privacy & Security → Open Anyway**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/OrbitHUD.app
```

The one-line installer does this for you.

## Getting started

1. **Open OrbitHUD.** If Antigravity is running, its quota shows up right away.
2. **Turn on your other tools** in **Settings → Providers**. Most need nothing else, because OrbitHUD reuses the login those tools already have.
3. **Pick how it lives on screen** (floating, desktop widget or menu bar), and set an alert threshold in **Settings → Alerts & Shortcuts**.

## Privacy & security

| | |
| :--- | :--- |
| **No telemetry** | No analytics, no crash reporting, no third-party servers. |
| **No proxy** | OrbitHUD never sits between you and your AI tool. It only reads quota. |
| **Local by default** | Antigravity is read over `127.0.0.1` only. Every other provider is off until you enable it, and then only that provider's official endpoint is called. |
| **Credentials** | Existing logins are read in place and never copied elsewhere. Pasted keys and saved account sessions are stored encrypted (macOS Keychain / Electron `safeStorage`). |
| **Updates** | Downloaded only from this repo's GitHub Releases. A download whose SHA256 doesn't match `SHA256SUMS.txt` is deleted and never installed. |

## Roadmap

- Multi-account switching and pooling for **Claude Code** and **Codex CLI**
- **Homebrew, WinGet and AUR** packages
- A native macOS **WidgetKit** widget
- **ARM64** builds for Windows and Linux

See [ROADMAP.md](ROADMAP.md) for the full plan and [Releases](../../releases) for what's changed.

## Contributing

Issues and pull requests are welcome. [`good first issue`](../../labels/good%20first%20issue) is a good place to start. Three ground rules:

- **Privacy first:** new providers must be opt-in and off by default.
- **Parity:** keep macOS (`Sources/`) and Windows/Linux (`cross-platform/`) behaving the same.
- **Tests:** add them in `Tests/AntigravityUsageCoreTests/` and/or `cross-platform/tests/`.

<details>
<summary><strong>Build from source</strong></summary>
<br />

```bash
# macOS app (Swift)
swift test                      # unit tests
./scripts/build_app.sh          # Universal .app bundle

# Windows / Linux app (Electron)
cd cross-platform
npm install
npm test
npm run dist:win                # or: npm run dist:linux
```

Every `v*.*.*` tag builds all installers and `SHA256SUMS.txt` through [`.github/workflows/release.yml`](.github/workflows/release.yml).

</details>

---

<div align="center">
  <sub>MIT License · Built for developers who'd rather not find out at 0 %.</sub>
</div>
