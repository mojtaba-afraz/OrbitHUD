<div align="center">
  <img src="assets/logo.png" alt="OrbitHUD Logo" width="124" height="124" />

  <h1>OrbitHUD</h1>
  <p><strong>Track every AI quota. Switch accounts before you hit zero.</strong></p>
  <p>
    A native <strong>macOS (SwiftUI)</strong> &amp; cross-platform (<strong>Windows / Linux</strong>) <strong>Local AI Quota Manager &amp; Smart Account Switcher</strong> — live usage across <strong>7 AI coding tools</strong>, multi-account pooling, burn-rate analytics, encrypted OS Keychain switching, zero proxy, and zero telemetry.
  </p>

  <p>
    <a href="https://mojtaba-afraz.github.io/OrbitHUD/"><img src="https://img.shields.io/badge/Website-Live%20Preview-3DDB94?style=for-the-badge&logo=googlechrome&logoColor=07090F" alt="Website & Interactive Preview" /></a>
    <a href="../../releases/latest/download/OrbitHUD-macOS.dmg"><img src="https://img.shields.io/badge/macOS-Native%20SwiftUI-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS" /></a>
    <a href="../../releases/latest/download/OrbitHUD-Windows-Setup.exe"><img src="https://img.shields.io/badge/Windows-.exe%20Installer-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Download for Windows" /></a>
    <a href="../../releases/latest/download/OrbitHUD-Linux-x86_64.AppImage"><img src="https://img.shields.io/badge/Linux-AppImage%20%2F%20.deb-FCC624?style=for-the-badge&logo=linux&logoColor=black" alt="Download for Linux" /></a>
  </p>

  <p>
    <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/mojtaba-afraz/OrbitHUD?style=flat-square&color=38BDF8&label=Release" alt="Latest Release" /></a>
    <a href="../../releases"><img src="https://img.shields.io/github/downloads/mojtaba-afraz/OrbitHUD/total?style=flat-square&color=3DDB94&label=Downloads" alt="Total Downloads" /></a>
    <a href="../../releases/latest"><img src="https://img.shields.io/github/downloads/mojtaba-afraz/OrbitHUD/latest/total?style=flat-square&color=22D3EE&label=Latest%20Downloads" alt="Latest Release Downloads" /></a>
    <img src="https://img.shields.io/badge/Providers-7%20AI%20Tools-E8926B?style=flat-square" alt="7 AI Providers" />
    <img src="https://img.shields.io/badge/Multi--Account-Smart%20Switcher-A78BFA?style=flat-square" alt="Multi-Account Switcher" />
    <img src="https://img.shields.io/badge/Proxy-Zero-3DDB94?style=flat-square" alt="Zero Proxy" />
    <img src="https://img.shields.io/badge/Telemetry-Zero-3DDB94?style=flat-square" alt="Zero Telemetry" />
    <img src="https://img.shields.io/badge/License-MIT-38BDF8?style=flat-square" alt="MIT License" />
  </p>
</div>

---

<div align="center">
  <img src="assets/orbithud-showcase.png" alt="OrbitHUD Glassmorphism Bento & Compact Pill Showcase" width="100%" />
  <br />
  <sub><strong>Full Bento Glass View</strong> &amp; <strong>52px Compact Coding Pill</strong> — live quota management, multi-account pooling, and burn-rate analytics across 7 AI coding tools.</sub>
</div>

---

## ⚡ Why OrbitHUD?

Most quota tools are **passive monitors** — they watch you hit `0%` mid-refactor and leave you stuck. **OrbitHUD is an active Local AI Quota Manager & Smart Account Switcher**: it keeps your remaining runway visible across 7 AI tools, pools multi-account capacity into a unified live view, and switches accounts before you lose flow — with **zero proxy** and **zero chat history loss**.

| Capability | What You Get |
| :--- | :--- |
| **🔀 Multi-Account Pool & Smart/Auto-Switch** | View **both** your **All Accounts** pooled capacity (`5h` & `Weekly` averages + usable/cooldown/re-login counts) **and** individual per-account cards side-by-side in the Usage tab. Switch with **1 click** or enable **Suggest / Auto-Switch** failover via encrypted OS Keychain / `safeStorage` *(available for Google Antigravity today; Claude Code & Codex CLI multi-account support on the roadmap)*. |
| **🧩 7-Provider Ecosystem (Opt-In)** | Connects locally to **Google Antigravity** (`127.0.0.1`) out of the box, plus opt-in **Claude Code**, **Codex CLI**, **Cursor**, **GitHub Copilot**, **OpenRouter**, and **Gemini CLI / API** with scrollable filter tabs and instant logout / account-switch detection. |
| **📊 Burn Rate, Runway & 7-Day Token Analytics** | Expandable glassmorphic analytics drawer tracking live `%/hr` burn velocity, estimated **time-to-depletion** before window reset, 7-day token activity chart, and top models breakdown. |
| **🍎 True Native macOS App + Win/Linux Parity** | Built in **Swift & SwiftUI** on macOS with real `NSVisualEffectView` behind-window blur (tiny RAM/CPU footprint), paired with full-parity **Windows & Linux** Electron builds. |
| **🎨 Adaptive Glassmorphic Themes** | Switch between **Obsidian**, **Frost** (light glass), **Midnight**, or **Auto (System)** Light/Dark adaptation across both native macOS and Windows/Linux. |
| **⌨️ Global Hotkeys & Configurable Primary Metric** | Permission-free global shortcuts (`⌥⇧O` / `Alt+Shift+O` to toggle HUD visibility, `⌥⇧P` / `Alt+Shift+P` for Bento ↔ Compact Pill), configurable refresh interval (`15s`–`5m`), and Menu Bar/Tray **Auto Lowest** or **Pinned Model** metric. |
| **🔔 Smart Quota Alerts & Reset Notifications** | Opt-in native OS notifications (`UNUserNotificationCenter` / Electron `Notification`) when any visible bucket drops below your threshold (`20%`, `15%`, `10%`, `5%`) **and** when your 5h/weekly window resets back to `100%` — with per-cycle anti-spam deduplication. |
| **🔄 SHA256-Verified Auto-Updater** | Automatic GitHub Releases update detection, live download progress banner, fail-closed **SHA256 verification** against `SHA256SUMS.txt`, and one-click relaunch on **macOS, Windows, and Linux**. |
| **🪟 3 Display Modes + 52px Coding Pill** | Switch between **Floating HUD** (always-on-top across spaces), **Desktop Widget** (pinned to wallpaper with position lock), and **Menu Bar / System Tray** — or collapse into a 52px Compact Pill while coding. |

---

## 📥 Quick Install

### Package Managers *(Recommended)*

**🍎 macOS (Homebrew Cask):**
```bash
brew tap mojtaba-afraz/tap
brew install --cask --no-quarantine orbithud
```

**🪟 Windows (WinGet):**
```powershell
winget install MojtabaAfraz.OrbitHUD
```

**🐧 Arch Linux (AUR):**
```bash
yay -S orbithud-bin
```

### Direct Downloads

| Platform | Installer | Notes |
| :--- | :--- | :--- |
| **🍎 macOS** *(Apple Silicon & Intel)* | [**`OrbitHUD-macOS.dmg`**](../../releases/latest/download/OrbitHUD-macOS.dmg) · [**`OrbitHUD-macOS.zip`**](../../releases/latest/download/OrbitHUD-macOS.zip) | Native Universal SwiftUI app (`macOS 13+`) |
| **🪟 Windows** *(10 / 11 x64)* | [**`OrbitHUD-Windows-Setup.exe`**](../../releases/latest/download/OrbitHUD-Windows-Setup.exe) · [**`Portable.exe`**](../../releases/latest/download/OrbitHUD-Windows-Portable.exe) | System Tray + Floating/Desktop HUD |
| **🐧 Linux** *(Ubuntu / Debian / Arch / Fedora)* | [**`OrbitHUD-Linux-x86_64.AppImage`**](../../releases/latest/download/OrbitHUD-Linux-x86_64.AppImage) · [**`OrbitHUD-Linux-amd64.deb`**](../../releases/latest/download/OrbitHUD-Linux-amd64.deb) | Standalone AppImage or `.deb` package |

<details>
<summary><strong>⚡ One-Command Terminal Installers &amp; macOS First-Launch Gatekeeper Note</strong></summary>

<br />

**macOS & Linux:**
```bash
curl -fsSL https://raw.githubusercontent.com/mojtaba-afraz/OrbitHUD/main/scripts/install.sh | bash
```

**Windows (PowerShell):**
```powershell
irm https://raw.githubusercontent.com/mojtaba-afraz/OrbitHUD/main/scripts/install.ps1 | iex
```

> **macOS First Launch ("Apple could not verify OrbitHUD.app"):** OrbitHUD is open-source and ad-hoc signed without a paid Apple Developer ID certificate. If Gatekeeper blocks first launch, install via Homebrew `--no-quarantine` or the terminal installer above, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/OrbitHUD.app
> ```

</details>

---

## 🔒 Privacy & Security First

OrbitHUD is engineered for developers who care deeply about what touches their credentials:

| Area | Behavior |
| :--- | :--- |
| **Google Antigravity (Default)** | 100% local loopback (`127.0.0.1`) to your running Antigravity Language Server. Zero external API calls, zero API keys. |
| **Multi-Account Vault (Opt-In)** | Disabled until you opt in. Stores backup sessions encrypted in **macOS Keychain** / **Electron `safeStorage`**. Uses **zero traffic proxy**, **zero DOM injection**, and preserves all workspaces and chat history. |
| **Opt-In Providers (Claude Code, Codex, Cursor, Copilot, OpenRouter, Gemini)** | All disabled by default. When enabled in **Settings → Providers**, reads local CLI credentials (`macOS Keychain` / `~/.claude` / `~/.codex` / `~/.config/gh` / Cursor `state.vscdb` / `~/.gemini/oauth_creds.json`) or optional user-saved keys stored in macOS Keychain / Electron `safeStorage`, strictly querying official provider endpoints. |
| **Auto-Updates** | Queries GitHub Releases (`api.github.com`) and **enforces fail-closed SHA256 verification** against `SHA256SUMS.txt` before installing — any mismatch aborts and deletes the download. |
| **Telemetry & Tracking** | **Zero.** No analytics SDKs, no crash reporters, no third-party servers. |

---

## 🗺 Roadmap & Contributing

OrbitHUD is actively developed in the open — see what's shipped and what's next in [**ROADMAP.md**](ROADMAP.md):

- ✅ **`v1.3.0` Shipped:** Native macOS Auto-Updater ([#1](../../issues/1)), Refresh Interval UI ([#2](../../issues/2)), Configurable Menu Bar/Tray Primary Model ([#3](../../issues/3)), Smart Quota & Reset Alerts ([#4](../../issues/4)), Global Hotkeys ([#5](../../issues/5)), Release Download Analytics ([#11](../../issues/11))
- ✅ **`v1.4.0` Shipped:** Burn Rate, Time-to-Depletion & 7-Day Token Analytics Drawer ([#6](../../issues/6)), Opt-in Cursor / GitHub Copilot / OpenRouter / Gemini Providers ([#7](../../issues/7)), Glassmorphic Themes & Auto Light/Dark Adaptation ([#8](../../issues/8))
- ✅ **`v1.5.0` Shipped:** Encrypted Multi-Account Vault, Aggregate Pool + Per-Account Usage Cards, and 1-Click / Auto-Switch Failover for Antigravity *(next: Claude Code & Codex CLI multi-account support)*
- ⬜ **Next up (`v2.0.0`):** Native macOS WidgetKit Extension ([#9](../../issues/9)), Windows & Linux ARM64 Release Builds ([#10](../../issues/10))

Want to contribute? Browse [`good first issue`](../../labels/good%20first%20issue) or [`help wanted`](../../labels/help%20wanted) and open a Pull Request!

<details>
<summary><strong>🛠 For Developers: Building from Source &amp; Running Tests</strong></summary>

<br />

```bash
# Run native Swift unit tests
swift test

# Build Universal macOS .app bundle (.dmg / .zip via package_macos_release.sh)
./scripts/build_app.sh

# Run cross-platform unit tests & build Windows/Linux packages
cd cross-platform
npm install
npm test
npm run dist:win
npm run dist:linux
```

All release installers and `SHA256SUMS.txt` are automatically built and published by [`.github/workflows/release.yml`](.github/workflows/release.yml) on every `v*.*.*` tag push.

</details>

---

<div align="center">
  <p>Released under the <a href="LICENSE">MIT License</a> · Built for developers who live in their IDE.</p>
</div>
