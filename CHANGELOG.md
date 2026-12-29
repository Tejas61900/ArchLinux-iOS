# Changelog

## [0.2.0-alpha] - 2026-12-29 — "JIT-First + Ultimate Desktop Vibes"
### Added (All 20 Agents Active)
- **Zero-Friction JIT Auto-Boot:** Automatic `CS_DEBUGGED` detection + `archos://jit-ready` URL scheme + auto-boot on return from StikDebug with 120s TTL; `-cpu max,pauth-impdef=on` + `split-wx=on` JIT-first flags.
- **Ultimate ArchGlass Desktop:** Floating **Plank** bottom dock with transparent ArchGlass theme + hover zoom, upgraded **Polybar** with active window title, PipeWire volume control, and **Rofi Power Menu**, pre-styled Catppuccin Mocha **XFCE4 Terminal**, **NetSurf** lightweight browser, **btop**, **Neovim**, build-time `rsvg-convert` PNG wallpaper via `feh`, and pinned **iOS Shared Files** `rclone` launcher.
- **Cinematic iOS Host UI:** Animated vector Arch `BootSplashView` with live toggleable console drawer, 3-mode resolution scaling (`Native Retina` / `Desktop 1080p` / `Compact 720p`), Dual Input Mode (`Trackpad` vs `Direct Touch`), quick `Rofi` Spotlight button on the HUD, and `PortForwardingSheet` (`3000`/`5173`/`8888` presets, strict `127.0.0.1` & `>= 1024`).
- **Auto-Wired Releases & Telemetry:** CI injects `GITHUB_REPOSITORY` into `ArchOSReleaseRepo` (`Info.plist`) with strict ATS HTTPS; `TelemetryMonitor` adds pulsing mint `JIT Active` dot, resolution badge, and 24-sample frame-time sparkline.
- **CI Gate 2 Desktop Verification:** Verifies TigerVNC `RFB 003.*` banner **and** clean `ldd` + startup of `xfwm4`, `polybar`, and `plank` in `dist/boot.log`.

## [0.1.0-alpha] - 2026-12-29
### Added (All 20 Agents Active)
- Initial ArchOS-iOS XcodeGen project, `JITBridge`, `JetsamGuardian`, `RFBClient`, `ImageManager` (native `COMPRESSION_LZMA` `.xz`), `AudioBridge`, `FilesWebDAVBridge`, Arch Linux ARM rootfs builder, and 4-gate GitHub Actions pipeline.
