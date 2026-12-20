<div align="center">

<!-- Banner (made with an image generator, transparent PNG): uncomment when docs/media/banner.png exists
<img src="docs/media/banner.png" alt="Anthill Remaster" width="720">
-->
<img src="docs/media/hero_battle_wide.jpg" alt="Anthill Remaster: a wave of beetles attacks the hill, in HD and widescreen" width="880">

# Anthill Remaster

**Ants ain't saints.** The 2011 mobile tower-defence classic, rebuilt in Godot for Windows and Android: HD art, widescreen, real desktop controls.

[![Windows](https://img.shields.io/badge/Windows-x64-0078D6?logo=windows&logoColor=white)](https://github.com/kofdarelli/anthill-remaster/releases/latest)
[![Android](https://img.shields.io/badge/Android-arm64-3DDC84?logo=android&logoColor=white)](https://github.com/kofdarelli/anthill-remaster/releases/latest)
[![Godot](https://img.shields.io/badge/Godot-4.7.2-478CBF?logo=godotengine&logoColor=white)](https://godotengine.org)
[![Levels](https://img.shields.io/badge/levels-35%20checked-brightgreen)](#-how-it-was-checked)
[![Release](https://img.shields.io/badge/release-v1.0-orange)](https://github.com/kofdarelli/anthill-remaster/releases/tag/v1.0)

[**Download**](#-download) &nbsp;·&nbsp; [**Before / after**](#-original--remaster) &nbsp;·&nbsp; [**Controls**](#-pc-controls) &nbsp;·&nbsp; [**How it was checked**](#-how-it-was-checked)

</div>

---

## 🐜 Original | Remaster

The same scene, the same frame: on the left the original's own picture (drawn by the 2011 game's own code, enlarged),
on the right this remaster in HD. Nothing is retouched; the remaster re-draws every frame from the game's rules.

<table>
  <tr>
    <th align="center" width="50%">ORIGINAL (2011)</th>
    <th align="center" width="50%">REMASTER (HD)</th>
  </tr>
  <tr>
    <td><img src="docs/media/menu_original.jpg" alt="Original main menu"></td>
    <td><img src="docs/media/menu_remaster.jpg" alt="Remastered main menu"></td>
  </tr>
  <tr>
    <td align="center"><sub>Main menu</sub></td>
    <td align="center"><sub>Main menu</sub></td>
  </tr>
  <tr>
    <td><img src="docs/media/map_original.jpg" alt="Original level map"></td>
    <td><img src="docs/media/map_remaster.jpg" alt="Remastered level map"></td>
  </tr>
  <tr>
    <td align="center"><sub>Level map</sub></td>
    <td align="center"><sub>Level map</sub></td>
  </tr>
  <tr>
    <td><img src="docs/media/battle_original.jpg" alt="Original battle"></td>
    <td><img src="docs/media/battle_remaster.jpg" alt="Remastered battle"></td>
  </tr>
  <tr>
    <td align="center"><sub>Warmup (first level), wave 2, frame 9573</sub></td>
    <td align="center"><sub>Warmup (first level), wave 2, frame 9573</sub></td>
  </tr>
</table>

---

## ✨ Features

<table>
  <tr>
    <td width="33%" valign="top"><h4>🖼️ HD art</h4>Every picture re-made at higher resolution, same layout and same draw order as the original. F2 switches it on and off.</td>
    <td width="33%" valign="top"><h4>🖥️ Widescreen</h4>16:9, 16:10 and 21:9 windows show more of the field instead of black bars; the HUD sticks to the edges. F3 switches it.</td>
    <td width="33%" valign="top"><h4>⚙️ Desktop settings</h4>Windowed, borderless or exclusive fullscreen, resolution, VSync, frame-rate cap, monitor. All inside the game's own Options menu.</td>
  </tr>
  <tr>
    <td valign="top"><h4>⌨️ Rebindable keys and mouse</h4>Two keys per action, plus any mouse button or wheel direction. Taking a key from another action swaps them.</td>
    <td valign="top"><h4>🔲 Borderless, native resolution</h4>Borderless fills the monitor at its own resolution; no scaled-up picture.</td>
    <td valign="top"><h4>♾️ Infinity mode</h4>Endless waves with miniboss and boss events, with local best scores.</td>
  </tr>
  <tr>
    <td valign="top"><h4>📱 Phone mode</h4>Android build with real two-finger pinch zoom and pan, drawn to fill folded and open foldable screens.</td>
    <td valign="top"><h4>🎯 Faithful rules</h4>The simulation is a port of the original's code, compared to it frame by frame.</td>
    <td valign="top"><h4>🔊 Original sound</h4>The original's 25 cues and music, played the way the original plays them.</td>
  </tr>
</table>

<p align="center">
  <img src="docs/media/title_wide.jpg" width="49%" alt="Title screen in widescreen">
  <img src="docs/media/map_wide.jpg" width="49%" alt="Level map in widescreen">
</p>
<p align="center"><sub>Widescreen at 1920 x 1080: the jungle simply goes on.</sub></p>

---

## 🎮 PC controls

Left click is the finger of the original: draw trails, press buttons. Everything below can be changed in
**Options > Keys**.

<p align="center">
  <img src="docs/media/pc_controls_guide.jpg" width="49%" alt="The in-game controls guide">
  <img src="docs/media/pc_keys.jpg" width="49%" alt="The Keys page, with key and mouse bindings">
</p>

| Action | Keys | Mouse |
|---|---|---|
| Draw a trail | | Left-drag from the hill |
| Move the view | `W` `A` `S` `D` or arrow keys | Right-drag, or `Shift` + wheel for left / right |
| Zoom in / out | `=` or `Num +` / `-` or `Num -` | Wheel up / down |
| Buy or pick an ant | `1` Worker, `2` Soldier, `3` Spitter, `4` Bomber (numpad too) | Click its icon |
| Delete the selected trail | `Del` | Click the X |
| Pause | `P` | Pause button |
| Next, OK | `Enter` or `Space` | Left click |
| Back, cancel, pause | `Esc` or `Backspace` | Right click, side "Back" button |
| Move in menus | arrow keys, `PageUp` / `PageDown` | Mouse, wheel |
| HD art on / off | `F2` | |
| Widescreen on / off | `F3` | |
| Fullscreen on / off | `F11` or `Alt` + `Enter` | |

<p align="center">
  <img src="docs/media/pc_picture.jpg" width="60%" alt="The Picture page: window mode, size, VSync, frame-rate cap, monitor, HD art, widescreen">
</p>
<p align="center"><sub>Options > Picture: window mode, size, VSync, frame-rate cap, monitor, HD art, widescreen.</sub></p>

---

## 📱 On a phone

<p align="center">
  <img src="docs/media/phone_battle.jpg" width="88%" alt="Phone mode on a foldable's folded screen">
</p>
<p align="center"><sub>Phone mode, tried in a window of a foldable's folded-screen shape (about 2.45 : 1). Touch controls only: the PC keys and pages are off.</sub></p>

---

## 📦 Download

Get the latest build from the **[Releases page](https://github.com/kofdarelli/anthill-remaster/releases/latest)**
([v1.0](https://github.com/kofdarelli/anthill-remaster/releases/tag/v1.0)).

| Platform | File | Size |
|---|---|---|
| 🤖 Android (arm64) | [`Anthill.apk`](https://github.com/kofdarelli/anthill-remaster/releases/latest) | about 118 MB |
| 🪟 Windows (x64) | [`Anthill-Windows.zip`](https://github.com/kofdarelli/anthill-remaster/releases/latest) | about 129 MB |

<details>
<summary><b>Install on Android</b></summary>

1. Download `Anthill.apk` on the phone (or copy it there).
2. Open it. If Android asks, allow installs from this source ("Install unknown apps" for your browser or file manager).
3. Tap **Install**, then open **Anthill**.

The app is signed with a debug key, so Play Protect may warn; it is not from the Play Store.
</details>

<details>
<summary><b>Install on Windows</b></summary>

1. Download `Anthill-Windows.zip` and unzip it to any folder.
2. Run `Anthill.exe`. Windows SmartScreen may warn about an unknown publisher: choose **More info > Run anyway**.
3. Progress and settings are kept in your user profile; nothing is sent anywhere.
</details>

---

## ✅ How it was checked

The remaster is not a look-alike; its rules are compared with the original's own code, run on a PC, frame by frame.

| Check | Result |
|---|---|
| Levels run with no input, compared with the original's own code | **All 35 levels match** (1-27, 30-36 and Infinity), 240 s each (level 11's recording is 180 s) |
| First level (Warmup) played with recorded finger touches, including the tutorial | **Identical on all 10,680 frames**: positions, health, random state, food, tutorial steps |
| Widescreen must not change the game | Same level, 4 window shapes (21:9, 16:9, 16:10, 4:3): **0 touches differ**, identical on all frames |
| Drawing | Draw lists compared with the original's: first level **22 of 22** snapshots, boot menus **83 of 84** |
| Sound | The original's sound calls recorded and compared with the port's: **SOUND MATCH** on every run |
| Menus | The boot menus and the Options flow compared (**11 of 11**), and a chain test walks Options, the Keys page, the controls guide and the Reset box; Esc and Backspace go back |
| Bot | A simple bot plays every level to its end with no script errors |

<details>
<summary>What the original is, and how it was rebuilt</summary>

The original is a 2011 mobile game. Its own code was run on a PC as an "oracle" that records what it does, and the
Godot port in `game/` was written system by system until each recording matched. The full method, the findings and
every check are in [`docs/PORT.md`](docs/PORT.md); the plan is in [`docs/PLAN.md`](docs/PLAN.md) and
[`docs/DECISIONS.md`](docs/DECISIONS.md). This repository holds **no original game files**: the game's pictures,
sounds and data are not stored here (see `.gitignore`).
</details>

---

## 🧰 Built with the remaster framework

The tools and playbooks used for this port were extracted into an engine-agnostic framework:
**[kofdarelli/remaster-framework](https://github.com/kofdarelli/remaster-framework)**.

## 🙏 Credits

Original game: **Anthill** by **Image & Form** (2011). Remaster by [kofdarelli](https://github.com/kofdarelli).
