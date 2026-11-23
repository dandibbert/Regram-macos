# Enhanced Media Player / 增强视频播放器

This feature preserves Telegram / Regram's native streaming, caching, HLS (`HLSVideoNativeContentView`), chunked (`ChunkedNativeMediaPlayer`), and local (`NativeMediaPlayer`) playback backends. It upgrades the player's input routing, seeking pipeline, controls, and window presentation layer without replacing the decoding backend.

## Usage

Player settings are accessible from:
- Main Settings sidebar: **播放器 / Playback**
- Reza Pro → Media → **增强播放器设置 / Enhanced Player Settings**
- Video player options/speed menu → **播放器设置 / Playback settings** (or `⌘,` inside the player)

### Default Shortcuts

| Default Key | Action |
| --- | --- |
| `Space` | Play / Pause |
| `←` / `→` | Seek backward / forward (default ±5 s) |
| `⌘←` / `⌘→` | Fine seek (default ±1 s) |
| `⇧←` / `⇧→` | Large seek (default ±30 s) |
| `↑` / `↓` | Volume ±5% |
| `M` | Mute / Restore previous volume |
| `[` / `]` | Speed ±0.1× |
| `\` | Reset speed to 1× |
| Hold `Tab` | Temporary 2× speed; release restores previous rate |
| `F` | Toggle fullscreen |
| `D` | Detach standalone window / Return to gallery |
| `P` | Toggle mini Picture-in-Picture / Detached window |
| `T` | Toggle always-on-top pin |
| `⌥←` / `⌥→` | Previous / Next media (in gallery) |
| `⌘,` | Open playback settings |
| `Esc` | Exit fullscreen → return to gallery → close gallery |

All 22 actions support rebinding (including Hyper key combinations), clearing (`Delete`), conflict detection, and restoring defaults.

### External Controls Bar (Detached Player)

In the standalone detached player window:
- Dragging the controls bar past the window edge detaches it into a floating external bar outside the video window (following the player window, remembering its relative offset, and docking back inside when dragged over the video window or entering fullscreen).
- You can also switch between docked and floating controls from the player's options/right-click menu, or configure default external controls and always-visible behavior in **Windows & PiP** settings.
- Controls automatically hide after the configured idle delay or when the pointer leaves the player and controls bar, while staying visible while hovering the controls bar or scrubbing/opening menus.

## Architecture in Regram-macos

- `packages/EnhancedMediaPlayer`: Standalone Swift package with zero Telegram dependencies (`PlayerPreferences`, `PlayerSettingsStore`, `PlayerSeekPipeline`, `PlayerInputController`, `PlayerHUD`, `PlayerTextEditing`) and full unit + AppKit tests (`swift test --package-path packages/EnhancedMediaPlayer`).
- `packages/GalleryUI`:
  - `PlayerSettingsController.swift`: Native settings pages (Controls, Windows & PiP, Keyboard Shortcuts), number editor, and shortcut recorder modal.
  - `SVideoController.swift` & `SVideoView.swift`: `PlayerCommandTarget` integration, immediate metadata controls, serialized seek pipeline, HUD, speed/action menus, and synchronous live-resize layout while preserving Regram's `MediaPlaybackControlCenter`, frame stepping (`,` / `.`), and ad-blocking logic.
  - `PIPVideoWindow.swift`: `FloatingVideoSession` + `EnhancedMiniPanel` managing gallery ↔ detached ↔ mini transitions over a single `SVideoController` session, with aspect-ratio-preserving window frame restoration, always-on-top, all-Spaces, corner snapping, quarter-turn rotation, and account-scoped cleanup.
  - `MGalleryVideoItem.swift`, `GalleryViewer.swift`, `GalleryPageController.swift`: Instant video gallery presentation, focus preservation, initial presentation mode, and clean lifecycle deactivation.
- `packages/SettingsUI` & `packages/RegramUI` & `Telegram-Mac/packages-integration/hooks/`: Decoupled hook wiring (`SettingsNavigationHooks.makePlayerSettingsController` and `RegramUIHooks.makePlayerSettingsController`) with no cross-screen package imports.
