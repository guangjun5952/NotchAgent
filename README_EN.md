<div align="center">

<img src="docs/assets/hero.png" alt="NotchAgent Hero" width="100%" />

<br />
<br />

**A native macOS Dynamic Island for every AI Agent running on your Mac.**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20(Sonoma%20%2F%20Sequoia%20%2F%20Tahoe)-141413?style=flat-square&logo=apple&logoColor=white)](https://github.com/guangjun5952/NotchAgent)
[![SwiftUI Native](https://img.shields.io/badge/Built%20with-Native%20SwiftUI-D97757?style=flat-square&logo=swift&logoColor=white)](https://github.com/guangjun5952/NotchAgent)
[![Multi-Monitor](https://img.shields.io/badge/Display-Notch%20%26%20External%20Sync-6482FF?style=flat-square)](https://github.com/guangjun5952/NotchAgent)
[![License: MIT](https://img.shields.io/badge/License-MIT-00C48C?style=flat-square)](LICENSE)

[简体中文](README.md) · **English** · [Download Prebuilt App](https://github.com/guangjun5952/NotchAgent/releases)

</div>

---

## Why NotchAgent?

When you run **Claude Code**, **OpenAI Codex (Desktop & CLI)**, **Antigravity CLI**, and **WorkBuddy** in parallel across terminals and editors, context-switching just to check *"is it done yet?"* or *"is it stuck waiting for permission?"* breaks flow constantly.

**NotchAgent** is a lightweight, native SwiftUI macOS utility (zero Electron) that fuses directly into your MacBook notch and external monitor menu bars. Glance up once to see living pixel-art status telemetry, hover to inspect tactile 3D agent cards, and get a playful pixel celebration when a task finishes.

---

## Live Interaction Demo

<div align="center">
  <img src="docs/assets/demo.gif" alt="NotchAgent Interactive Demo" width="92%" />
  <br />
  <sub>Flush pixel dot-matrix idle → 160ms hover-intent expand → ±5° 3D cartridge cards → drag-to-paginate → pixel mascot completion toast</sub>
</div>

---

## Design & Features

<div align="center">
  <img src="docs/assets/states-overview.png" alt="NotchAgent Three Core States" width="100%" />
</div>

- **Pixel-Flush Menu Bar Alignment** — Dynamically measures each screen's exact hardware notch (`safeAreaInsets.top`) or external monitor menu bar height. Zero drop shadow bleed in idle mode, authentic Apple concave bezel fillets, click-through outside the notch, and fullscreen video auto-hide.
- **Multi-Monitor Sync, Per-Screen Expand** — Displays simultaneously across your built-in MacBook display and external monitors. Completion alerts appear everywhere; hovering expands only the notch under your pointer.
- **Artistic 8-Bit Pixel Dot-Matrix Idle** — Inspired by Nothing Glyph Matrix and Teenage Engineering: rotating pixel mascots (Claude's Clawd, Codex `>_` cloud, Antigravity levitating `A`, WorkBuddy cat-bot) on the left wing and kinetic color-coded progress columns on the right.
- **Unified Black Frame & Tactile ±5° 3D Cartridges** — Shows only your actually open agents with zero filler slots. Each card features a live micro pixel screen, 16-segment hardware LED bar, restrained `±5°` damped 3D mouse-follow tilt, and subtle `0.38` running chamfer rim light. When > 4 agents are active, pagination dots appear with horizontal mouse-drag swiping.
- **Precision Window & Tab Focusing** — Click any card or completion toast to jump straight to the exact Terminal / iTerm2 tab (matched by TTY), VS Code / Cursor workspace window, or Codex Desktop app.

---

## Supported AI Agents

<div align="center">
  <img src="docs/assets/brands-system.png" alt="NotchAgent Supported AI Brands" width="100%" />
</div>

| Agent | Detection Source | Capabilities |
| --- | --- | --- |
| **Claude Code** | Official Hooks (`~/.claude/settings.json`) + Process scan | Tool steps, permission alerts, completion toasts, exact tab jump |
| **Codex (Desktop & CLI)** | Live `~/.codex/sessions` rollout watcher + Hooks | Live reasoning headlines, tool calls, `task_complete` toasts |
| **Antigravity CLI (`agy`)** | `transcript.jsonl` watcher + kernel FD `PID ↔ conversationId ↔ TTY` binding | Multi-window 1:1 tracking & exact tab/window jump |
| **WorkBuddy** | Active process telemetry + HTTP push | Background task tracking & approval alerts |
| **Custom Scripts / Agents** | Local HTTP `POST http://127.0.0.1:47891/event` | Push live progress, waiting alerts, and completion celebrations |

---

## Quick Start

### Option 1: Download Prebuilt App

Download `NotchAgent.app.zip` from [Releases](https://github.com/guangjun5952/NotchAgent/releases), unzip, move `NotchAgent.app` to `/Applications`, and launch.

### Option 2: Build from Source (macOS 14+, Swift 6)

```bash
git clone https://github.com/guangjun5952/NotchAgent.git
cd NotchAgent

# Builds release binary, installs to /Applications, and safely appends Claude/Codex hooks (with backup)
./Scripts/build-app.sh --install

open /Applications/NotchAgent.app
```

Click the minimal `3×3` pixel icon in the right menu bar to toggle **6-Card Paginated Demo Mode**, test completion animations, toggle sound cues, or configure fullscreen auto-hide.

---

## Local HTTP Push API

NotchAgent listens strictly on loopback (`127.0.0.1:47891`). Any local script or agent can push status updates:

```bash
curl -s -X POST http://127.0.0.1:47891/event \
  -H "Content-Type: application/json" \
  -d '{
    "agent": "claude",
    "event": "completed",
    "project": "video-timeline-cli",
    "step": "Refactored exporter · 4 files updated",
    "terminal": "Cursor"
  }'
```

## Privacy

100% local. Zero telemetry, zero cloud relays. All process inspection, rollout parsing, and hook bridging stay strictly on your Mac.

## License

[MIT License](LICENSE) © 2026 [Guangjun](https://github.com/guangjun5952)
