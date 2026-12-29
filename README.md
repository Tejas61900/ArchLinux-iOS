<div align="center">

# ArchOS-iOS (`ArchLinux-iOS`)

### Pre-Configured, Custom-Riced Arch Linux ARM (`aarch64`) Desktop on iOS — JIT-First & Sideloadable

[![Latest Release](https://img.shields.io/github/v/release/Tejas61900/ArchLinux-iOS?include_prereleases&style=for-the-badge&color=1793D1&logo=archlinux&logoColor=white)](https://github.com/Tejas61900/ArchLinux-iOS/releases)
[![CI Build](https://img.shields.io/github/actions/workflow/status/Tejas61900/ArchLinux-iOS/build-release.yml?style=for-the-badge&label=4-Gate%20CI&logo=githubactions&logoColor=white)](https://github.com/Tejas61900/ArchLinux-iOS/actions)
[![iOS Support](https://img.shields.io/badge/iOS%20%2F%20iPadOS-16.0%E2%80%9326.x-5D60F5?style=for-the-badge&logo=apple&logoColor=white)](#system-requirements--compatibility)
[![Architecture](https://img.shields.io/badge/Arch%20Linux-aarch64-1793D1?style=for-the-badge&logo=linux&logoColor=white)](#ultimate-archglass-desktop-stack)
[![License](https://img.shields.io/badge/License-GPL--2.0--or--later-2ED59E?style=for-the-badge)](LICENSE)

**Zero manual `archinstall`. Zero jailbreak. One sideloadable `.ipa` that boots straight into the custom-riced ArchGlass Linux desktop on your iPhone or iPad.**

[Download Latest Release](https://github.com/Tejas61900/ArchLinux-iOS/releases/latest) · [1-Minute Install Guide](#1-minute-install-guide-sidestore--stikdebug) · [Gestures & Shortcuts](#archglass-gestures--shortcuts) · [20-Agent Team](#permanent-20-agent-engineering-team) · [Changelog](CHANGELOG.md)

</div>

---

## About ArchOS-iOS

**ArchOS-iOS** (`Tejas61900/ArchLinux-iOS`) brings a complete, pre-configured **Arch Linux ARM (`aarch64`)** desktop environment to non-jailbroken iPhone and iPad devices. Instead of forcing you to manually partition disks, install packages, or debug X11 configs on a phone screen, our automated CI pipeline builds both:

1. **`ArchOS-iOS.ipa`** — A lightweight, native **SwiftUI + Metal** iOS host app featuring JIT-first auto-boot (via **StikDebug**), a cinematic animated Arch boot splash, Retina desktop scaling, dual Trackpad / Direct-Touch input, a floating Linux keybar, live thermal/FPS sparkline telemetry, and an automatic SHA-256 verified first-run image downloader.
2. **`ArchOS-ARM64.qcow2.xz`** — A thin-provisioned, pre-riced **Arch Linux ARM** disk image featuring the **ArchGlass** desktop (**XFCE4 + Plank floating dock + Polybar + Rofi Spotlight & Power Menu + Catppuccin Mocha + NetSurf + btop + Neovim + Starship + Fastfetch**), decompressed natively on-device using Apple's `Compression` framework (`COMPRESSION_LZMA`) with zero third-party C decompression dependencies.

---

## Latest Release Downloads

Grab the latest pre-built `.ipa` and verified `.qcow2.xz` assets directly from **[GitHub Releases](https://github.com/Tejas61900/ArchLinux-iOS/releases/latest)**:

| Release Asset | Purpose | Notes |
| :--- | :--- | :--- |
| **`ArchOS-iOS.ipa`** | Unsigned iOS/iPadOS host app | Sideload with SideStore or AltStore |
| **`ArchOS-ARM64.qcow2.xz`** | Pre-riced Arch Linux ARM image | Downloaded automatically by the app on first launch (100% offline afterward) |
| **`manifest.json`** | Release metadata & SHA-256 digests | Auto-fetched via `ArchOSReleaseRepo` injected at CI build time |
| **`SHA256SUMS.txt`** | Cryptographic verification checksums | Verified before boot (fail-closed) |

---

## Key Features (`v0.2.0-alpha` — JIT-First + Ultimate Desktop Vibes)

### iOS Host App (`SwiftUI` + `Metal`)
- **Zero-Friction JIT Auto-Boot:** Detects `CS_DEBUGGED` via `csops` and iOS 26 TXM hardware automatically. Tap **Attach JIT & Auto-Boot** once to launch StikDebug (`stikdebug://enable-jit?...&script-name=universal`)—the moment you return (`scenePhase == .active` or `archos://jit-ready`), ArchGlass boots automatically with zero extra taps.
- **Cinematic Animated Arch Boot Splash:** Vector Arch glyph stroke-draw animation with a cyan/indigo liquid-glass aura and a live toggleable serial console drawer.
- **3-Mode Desktop Scaling:** Switch live between **Native Retina**, **Desktop 1080p**, and **Compact 720p** with instant RFB `SetDesktopSize (251)` RandR resizing over a 60 FPS dirty-rect Metal framebuffer.
- **Dual Input Mode + Floating Keybar:** Toggle between **Trackpad Mode** (precision cursor, 2-finger right-click/scroll, pinch-zoom) and **Direct Touch Mode** (tap Plank icons & Rofi items directly), paired with a sticky-modifier glass keybar (`Esc`, `Super`, `Ctrl`, `Alt`, `Tab`, arrows) and Bluetooth `GCKeyboard`/`GCMouse` passthrough.
- **Jetsam Guardian:** Dynamically reads `os_proc_available_memory()` and `task_vm_info.phys_footprint` to clamp guest RAM and TCG `tb-size` safely—preventing silent iOS Jetsam OOM kills even on SideStore's default ~3.3 GB memory cap.
- **Live Telemetry & Thermal Governor:** Floating glass HUD pill with pulsing mint **JIT Active** indicator, live resolution, `FPS`, 24-sample rolling frame-time sparkline (`ms`), `RAM`, and thermal scaling (`60 → 30 → 15 FPS → auto-pause` on critical thermals + automatic `QMP stop`/`cont` when switching apps).
- **Loopback-Only Port Forwarding Sheet:** Toggle `VNC (5900)`, `Audio (4714)`, `SSH (2222)`, `Dev HTTP (8080)`, or add custom localhost dev ports (`3000`, `5173`, `8888`) with strict `127.0.0.1` and `≥ 1024` enforcement.
- **Native `.xz` Downloader & Sandbox Hygiene:** Resumable background downloads, streaming `CryptoKit` SHA-256 verification, native Apple `COMPRESSION_LZMA` extraction, and `Library/Application Support/VMs` excluded from iCloud Backup (`isExcludedFromBackup = true`).

### Ultimate ArchGlass Desktop Stack
Every package is installed from **100% official Arch Linux ARM (`aarch64`) repositories** (zero AUR build failures):

| Layer | Component | Purpose |
| :--- | :--- | :--- |
| **Window Manager & Session** | `xfwm4` + `xfce4-session` | Ultra-light X11 session tuned for software/VNC frame pacing |
| **Floating Top Bar** | `polybar` | Frosted ArchGlass bar with `ARCH` Rofi launcher, workspaces, window title, CPU, RAM, PipeWire volume, clock, and Power menu |
| **Floating Bottom Dock** | `plank` + `picom` (`xrender`) | Transparent ArchGlass macOS-style dock with hover zoom & 7 pinned launchers |
| **App Launcher & Power Menu** | `rofi` | Centered Spotlight launcher (`Super`) + Lock/Reboot/Shutdown menu |
| **Theme, Icons & Fonts** | Catppuccin Mocha GTK3 + `papirus-icon-theme` + `ttf-jetbrains-mono-nerd` | Pruned Nerd Font weights (232 MiB → ~18 MiB) + build-time `rsvg-convert` 1080p PNG wallpaper via `feh` |
| **Terminal & Shell** | `xfce4-terminal` + `zsh` + `starship` + `fastfetch` | Catppuccin Mocha transparent obsidian terminal with instant sysinfo banner |
| **Pre-Installed Apps** | `netsurf`, `thunar`, `neovim`, `btop` | Lightweight 5 MiB browser, file manager, modal editor, and TUI system monitor |
| **Bridges & Swap** | `tigervnc` (`vncconfig`), `pipewire-pulse` TCP, `rclone` + `fuse3`, `zram-generator` | Bidirectional clipboard, iOS audio stream, pinned **iOS Shared Files** folder, and zstd in-guest RAM compression |

---

## System Requirements & Compatibility

- **Free Storage:** At least **3.0 GB** free before first-run extraction (enforced automatically by `ImageManager`).
- **Sideloading:** Free Apple IDs support **3 active sideloaded apps** (SideStore + StikDebug + ArchOS-iOS = 3/3 slots) with a 7-day refresh cycle.

| Device Tier | Physical RAM | Recommended Guest RAM (`-m`) | TCG `tb-size` | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **iPhone 11 / 12 / 13 / SE 3** | 4 GB | `1024 MB` (max `1280 MB`) | `128 MB` | Best with Compact 720p |
| **iPhone 13 Pro / 14 / 15** | 6 GB | `1536 MB` (`2048 MB` entitled) | `192–256 MB` | Smooth Desktop 1080p under JIT |
| **iPhone 15 Pro / 16 / 16 Pro / iPad** | 8 GB+ | `2048 MB` (`3072 MB` entitled) | `256–384 MB` | Ideal for Native Retina + multitasking |

| iOS / iPadOS Version | Recommended JIT Method | Fallback |
| :--- | :--- | :--- |
| **iOS 16.0–16.7** | Direct SideStore `Enable JIT` | TCI No-JIT |
| **iOS 17.4–18.x** *(excl. 18.4b1)* | **StikDebug** + loopback VPN | TCI No-JIT |
| **iOS 26.x** | **StikDebug** (`script-name=universal` TXM) | Automatic TCI No-JIT |

---

## 1-Minute Install Guide (SideStore + StikDebug)

1. **Download `ArchOS-iOS.ipa`** from the **[Latest Release](https://github.com/Tejas61900/ArchLinux-iOS/releases/latest)**.
2. **Sideload via SideStore:** Open **SideStore** → `My Apps` → `+` → select `ArchOS-iOS.ipa`.
3. **Download the ArchGlass Image:** Open **ArchOS**, tap **Download Latest ArchGlass Image** (one-time Wi-Fi download with automatic SHA-256 verification; runs **100% offline** afterward).
4. **Enable JIT & Boot:**
   - Ensure your SideStore loopback VPN is connected and **StikDebug** has your pairing file.
   - Tap **Attach JIT & Auto-Boot** inside ArchOS → select **ArchOS** in StikDebug → return to ArchOS and watch the **ArchGlass** desktop boot automatically.

---

## ArchGlass Gestures & Shortcuts

| Action | iPhone / iPad Touch | External Keyboard / Mouse |
| :--- | :--- | :--- |
| **Left Click** | Single tap | Left click |
| **Right Click** | Two-finger tap | Right click / `Ctrl`+Click |
| **Scroll** | Two-finger vertical drag | Scroll wheel |
| **Zoom / Pan** | Pinch to zoom | `Cmd` + `+` / `-` |
| **Switch Trackpad / Direct Touch** | Tap mode pill in top HUD | Hardware mouse auto-attaches |
| **Spotlight App Launcher (Rofi)** | Tap **Rofi** pill in HUD or `Super` keybar | `Super` (`Cmd`/`Win`) |
| **Power Menu** | Click `PWR` in top-right Polybar | `PWR` button |
| **Auto-Pause / Resume VM** | Switch apps or return Home (`QMP stop`/`cont`) | App switch |

---

## Architecture & 4-Gate CI/CD Pipeline

```mermaid
flowchart LR
    A["Push / Tag v*"] --> B["Gate 1: Lint & Security Audit"]
    B --> C["Gate 2: Ubuntu ARM64 Rootfs + QEMU TigerVNC/Plank/Polybar Smoke Test"]
    B --> D["Gate 3: macOS-15 XcodeGen + ArchOSReleaseRepo + Unsigned IPA"]
    C --> E["Gate 4: GitHub Release Publisher (.ipa + .qcow2.xz + manifest.json + SHA256SUMS)"]
    D --> E
```

Every push and version tag runs through `.github/workflows/build-release.yml`:
1. **Gate 1 (`lint-and-audit`):** `shellcheck`, `yamllint`, and zero-placeholder / secret hygiene audit.
2. **Gate 2 (`build-image`):** Builds `ArchOS-ARM64.qcow2` via `qemu-user-static`, boots it headless in `qemu-system-aarch64`, asserts **both** a live `RFB 003.*` TigerVNC banner on port `5900` **and** clean `ldd` + startup of `xfwm4`, `polybar`, and `plank`, compresses to `.xz`, enforces `< 2 GiB`, and generates `manifest.json` + `SHA256SUMS.txt`.
3. **Gate 3 (`build-ios`):** Generates `ArchOS.xcodeproj` on `macos-15` via `xcodegen`, injects `GITHUB_REPOSITORY` into `Config/Info.plist` (`ArchOSReleaseRepo`), verifies strict ATS (`NSAllowsArbitraryLoads = false`), and packages `ArchOS-iOS.ipa`.
4. **Gate 4 (`publish-release`):** Merges checksums and publishes all verified assets to GitHub Releases on `v*` tags.

---

## Permanent 20-Agent Engineering Team

Every single version and build of **ArchOS-iOS** is engineered, reviewed, and audited by all 20 specialist agents across 5 parallel squads (see [`docs/20-AGENT-ROSTER.md`](docs/20-AGENT-ROSTER.md)):

| Squad | Focus | Specialist Agents |
| :--- | :--- | :--- |
| **Squad 1** | Core, QEMU & JIT | **1. Aryan** (CEO/Chief Architect) · **2. Kabir** (iOS Systems & Entitlements) · **3. Rohan** (QEMU ARM64 Core) · **4. Vikram** (JIT & StikDebug) |
| **Squad 2** | Memory, Display, Input & UI | **5. Meera** (Jetsam Guardian) · **6. Dev** (Metal RFB Display) · **7. Neha** (Touch & Hardware Input) · **8. Ananya** (ArchGlass SwiftUI Designer) |
| **Squad 3** | Arch Rootfs, Ricing & Bridges | **9. Siddharth** (Arch ARM64 Rootfs) · **10. Kiran** (ArchGlass Ricing Director) · **11. Tara** (Audio & Clipboard) · **12. Arjun** (Storage, Snapshots & Files) |
| **Squad 4** | Network, Downloader, CI & Security | **13. Riya** (SLIRP & Port Forwarding) · **14. Nikhil** (Native `.xz` Downloader) · **15. Pranav** (GitHub Actions CI/CD) · **16. Isha** (Security & Sandbox Auditor) |
| **Squad 5** | Telemetry, QA, Audit & Release Docs | **17. Varun** (Telemetry & Thermal Governor) · **18. Pooja** (Device & Edge-Case QA) · **19. Samir** (Code Audit & CI Gates) · **20. Diya** (Release Manager & Docs) |

---

## Troubleshooting & FAQ

- **Why is my memory cap ~3.3 GB on a 6 GB or 8 GB iPhone?** SideStore 0.7.0 does not enable `com.apple.developer.kernel.increased-memory-limit` on brand-new free App IDs by default. `JetsamGuardian` automatically clamps guest RAM safely so ArchOS never crashes; activating the capability once via AltStore / Xcode Personal Team unlocks the higher RAM tier.
- **Why `.qcow2.xz` instead of `.zst`?** Apple's native iOS `Compression` framework supports `COMPRESSION_LZMA` (`.xz`) out of the box with zero extra C libraries, keeping the IPA small and fast.
- **Can I run completely offline?** Yes! Internet is only needed once to download `ArchOS-ARM64.qcow2.xz` (and whenever you run `pacman` inside Arch).

## Building from Source

```bash
# 1. Generate Xcode project (macOS)
brew install xcodegen
xcodegen generate

# 2. Build Arch Linux ARM image locally (Linux with qemu-user-static)
sudo bash rootfs/build-archos-arm64.sh dist/ArchOS-ARM64.qcow2
```

## License

**ArchOS-iOS** is licensed under the **[GNU General Public License v2.0 or later (GPL-2.0-or-later)](LICENSE)** for full compatibility with `qemu-system-aarch64`.
