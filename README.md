<div align="center">

<img src="docs/assets/hero.png" alt="NotchAgent Hero" width="100%" />

<br />
<br />

**把你同时运行的所有 AI Agent，安静地装进 Mac 菜单栏刘海。**

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20(Sonoma%20%2F%20Sequoia%20%2F%20Tahoe)-141413?style=flat-square&logo=apple&logoColor=white)](https://github.com/guangjun5952/NotchAgent)
[![SwiftUI Native](https://img.shields.io/badge/Built%20with-Native%20SwiftUI-D97757?style=flat-square&logo=swift&logoColor=white)](https://github.com/guangjun5952/NotchAgent)
[![Multi-Monitor](https://img.shields.io/badge/Display-Notch%20%26%20External%20Sync-6482FF?style=flat-square)](https://github.com/guangjun5952/NotchAgent)
[![License: MIT](https://img.shields.io/badge/License-MIT-00C48C?style=flat-square)](LICENSE)

**简体中文** · [English](README_EN.md) · [下载预编译 App](https://github.com/guangjun5952/NotchAgent/releases)

</div>

---

## 为什么做 NotchAgent？

写代码、剪视频、跑自动化的时候，手里经常同时开着三四个 AI：终端里跑着 **Claude Code**，桌面端挂着 **Codex**，另一边还有两个 **Antigravity CLI** 和 **WorkBuddy** 在后台干活。

每隔几分钟就得切一遍窗口检查「跑完了没有」「是不是卡在权限确认了」，注意力全被打碎。

**NotchAgent** 是一个用原生 SwiftUI 写的轻量 macOS 刘海灵动岛工具（零 Electron、低内存占用），只专注做好一件事：**让你余光扫一眼屏幕顶部，就知道每个 AI 的实时状态，干完活再安静地把你叫回去。**

---

## 交互演示

<div align="center">
  <img src="docs/assets/demo.gif" alt="NotchAgent Interactive Demo" width="92%" />
  <br />
  <sub>静默点阵轮播 → 悬停 160ms 弹性展开 → 框内 ±5° 三维跟随卡片 → 鼠标拖拽翻页 → 像素小人完工弹窗</sub>
</div>

---

## 核心设计

<div align="center">
  <img src="docs/assets/states-overview.png" alt="NotchAgent Three Core States" width="100%" />
</div>

- **与菜单栏严丝合缝对齐** — 自动读取每块显示器的真实菜单栏/刘海高度（MacBook 内置刘海屏自动贴合 `safeAreaInsets.top`，外接 4K/5K 显示器自动贴合实际菜单栏高度），静默态零底部阴影、左右带苹果原生的内凹圆角，绝不越界。
- **全显示器同步，分屏独立展开** — 外接多块显示器时，所有屏幕同步显示静默点阵与完工提醒；鼠标滑到哪块屏的刘海，就只在那块屏展开详情卡片。
- **02 Nothing 风格艺术像素点阵** — 静默态左翼轮播当前活跃 AI 的 8-bit 像素精灵与 3×5 像素百分比，右翼是按各自品牌色跳动的垂直点阵柱。
- **一体纯黑框 × ±5° 3D 像素卡匣** — 悬停 `160ms` 防误触后展开；打开几个 AI 就显示几张真实卡片，不硬塞占位卡。每张卡带实时像素小屏、16 格分段 LED 进度条、克制的 `±5°` 阻尼三维倾斜与 `0.38` 极淡倒角运行流光；超过 4 个 AI 时底部自动出现小圆点，支持**鼠标左右拖拽翻页**。
- **像素小人完工提醒 + 精准跳回对应窗口** — 任务完工或等待授权时，在刘海内弹出对应 AI 的像素小人庆祝动画与轻提示音。点击卡片或「查看 ↗」可按 **精确 TTY / 工作区目录** 切回真正完工的 Terminal / iTerm2 标签页、VS Code / Cursor 窗口或 Codex 桌面端。
- **离开工位也能随时盯盘：iPhone 灵动岛实时同步 (PushWard)** — 支持在 iPhone 顶部灵动岛收起态切换「项目简称优先（如 `兰溪+1 | 2▶1✓`）」或「AI 矩阵分布（如 `C1X1 | 2▶1✓`）」两种高密度排法，长按展开 4 槽位实时队列，同步更新桌面小组件，并用 10 分钟绿灯保活窗规避 iOS 频繁重建限流。
- **飞书卡片 2.0 双向遥控（无需公网服务器）** — 按 Claude（陶土橙）/ Codex（深钴蓝）/ Antigravity（天青蓝）/ WorkBuddy（薄荷翡）分色推送，内置 SwiftUI 原生渲染的 12 帧动态像素卡匣 GIF，自动附带产出图片拼图与 `h264_videotoolbox` 硬件转码的可直播 MP4 视频。
- **中途阶段汇报不打扰、不误报完成** — 自动识别 Codex `phase: commentary` / `[STATUS]` 中途汇报并过滤内部子代理/guardian 线程，默认仅在最终完成或需要选择/审批时推送飞书结果卡片（如需中途进展卡可在菜单栏手动开启）。
- **远程选择题 + 电脑权限一键审批 + 左滑续跑** — 当 Agent 中途停下来让你做方案选择（Codex `request_user_input_async` / Antigravity `ask_question` / Claude `AskUserQuestion`）或请求电脑命令执行权限（`PermissionRequest` 同步长轮询钩子）时，飞书直接弹出交互选项与允许/拒绝审批卡；点按钮或左滑回复数字 / `允许` / `拒绝` / 新指令，立即回传本机并唤醒原会话继续执行。

---

## 原生支持的 AI 与品牌视觉

<div align="center">
  <img src="docs/assets/brands-system.png" alt="NotchAgent Supported AI Brands" width="100%" />
</div>

| AI 工具 | 接入方式 | 实时状态与完工检测 | 精准跳转支持 |
| --- | --- | --- | --- |
| **Claude Code** | 官方 Hooks (`~/.claude/settings.json`) + 进程兜底 | 工具调用、授权等待、任务完工 | Terminal / iTerm2 精确 Tab、Cursor / VS Code 工作区 |
| **Codex（桌面端 & CLI）** | 直读 `~/.codex/sessions` 实时流 + Hooks | 思考摘要、工具调用、`task_complete` 完工弹窗 | 一键切回 Codex 桌面端 / 终端 |
| **Antigravity CLI (`agy`)** | 监听 `transcript.jsonl` + 内核句柄 1:1 绑定 PID/TTY | 多窗口独立进度与完工提醒 | 按精确 TTY / 工作区切回对应窗口 |
| **WorkBuddy** | 活跃进程监测 + HTTP 推送 | 后台任务进度与授权提示 | 一键切回 WorkBuddy 窗口 |
| **任意自定义脚本 / Agent** | 本地 HTTP `POST 127.0.0.1:47891/event` | 自定义进度、步骤与完工弹窗 | 指定 `terminal` 名称即可跳转 |

---

## 快速安装

### 方式一：直接下载（推荐）

前往 [Releases 页面](https://github.com/guangjun5952/NotchAgent/releases) 下载最新 `NotchAgent.app.zip`，解压后拖入 `/Applications` 双击运行。

> 首次运行如果提示「未验证开发者」，右键 `NotchAgent.app` → 点击「打开」即可；如需挂载 Claude Code / Codex CLI Hooks，可运行仓库里的 `Scripts/install-hooks.py`。

### 方式二：从源码一键编译并自动配置 Hooks

需要 macOS 14+ 与 Xcode Command Line Tools（Swift 6）：

```bash
git clone https://github.com/guangjun5952/NotchAgent.git
cd NotchAgent

# 一键编译 Release、安装到 /Applications，并自动安全追加 Claude / Codex Hooks（会保留原有配置并先备份）
./Scripts/build-app.sh --install

# 启动 NotchAgent
open /Applications/NotchAgent.app
```

> **提示**：右上角菜单栏会出现一个极简的 `3×3` 像素小图标，可以在里面切换「**6 卡翻页演示模式**」、手动测试各种完成弹窗动画、开关提示音与全屏看视频自动隐藏。

---

## 本地推送 API（接上你自己的任何脚本）

NotchAgent 启动后仅在本机回环地址监听 `http://127.0.0.1:47891`（数据不出本机）。任何 Python / Shell 脚本或自制 Agent，一行 `curl` 就能把进度或完工动画推上刘海：

```bash
# 推送运行中进度
curl -s -X POST http://127.0.0.1:47891/event \
  -H "Content-Type: application/json" \
  -d '{
    "agent": "claude",
    "event": "progress",
    "session_id": "my-build-job",
    "project": "video-render",
    "step": "正在导出第 14/18 段素材...",
    "progress": 78,
    "terminal": "Cursor"
  }'

# 推送完工庆祝动画
curl -s -X POST http://127.0.0.1:47891/event \
  -H "Content-Type: application/json" \
  -d '{
    "agent": "claude",
    "event": "completed",
    "session_id": "my-build-job",
    "project": "video-render",
    "step": "全部 18 段素材渲染完毕",
    "terminal": "Cursor"
  }'
```

支持字段：`agent` (`claude` / `codex` / `agy` / `workbuddy` / `cursor` / `generic`)、`event` (`SessionStart` / `PreToolUse` / `PostToolUse` / `progress` / `waiting` / `completed` / `SessionEnd`)、`project`、`step`、`progress` (`0-100`)、`terminal`。

---

## 工程结构

```text
NotchAgent/
├── Package.swift
├── Scripts/
│   ├── build-app.sh              # Release 编译、打包 .app 与签名
│   ├── notch-agent-hook.sh       # Claude Code / Codex CLI 轻量 Hook 转发器
│   └── install-hooks.py          # 安全写入 Hooks（自动备份、保留已有第三方 Hook）
└── Sources/NotchAgent/
    ├── main.swift                # 应用入口与右上角像素菜单栏控制器
    ├── Models/
    │   └── AgentModels.swift     # 品牌配色、会话与通知模型
    ├── Monitors/
    │   ├── AgentMonitorStore.swift    # 多源融合状态机、远程审批协调与 160ms 防误触交互
    │   ├── LocalEventServer.swift     # NWListener 本地 HTTP 服务 (47891) + /approval/wait 同步审批
    │   ├── CodexSessionWatcher.swift  # Codex 桌面端 & CLI 实时流监听（区分 commentary/final/选择框）
    │   ├── AgyTranscriptWatcher.swift # Antigravity CLI 实时监听（含 ask_question 选择题识别）
    │   ├── ProcessScanner.swift       # 进程扫描 + 内核句柄 1:1 绑定 PID/TTY/CWD
    │   ├── PushWardSyncService.swift  # iPhone 灵动岛 + 桌面小组件实时同步与防限流保活
    │   ├── FeishuCardService.swift    # 飞书 Card 2.0 多主题、阶段进展、选择/审批卡与图片视频回传
    │   └── FeishuReplyBridge.swift    # 零公网服务器 WebSocket 长连接双向回复与远程权限放行
    ├── Window/
    │   ├── NotchPanel.swift           # 多屏 NSPanel 动态对齐、点击穿透与全屏隐藏
    │   └── TerminalFocus.swift        # 按 TTY / 工作区精准切回终端与 IDE 窗口
    └── Views/
        ├── BrandVisuals.swift         # 矢量 Brand Logo + 8-bit 像素精灵点阵库
        ├── PixelMatrixCanvas.swift    # 02 Nothing 轮播点阵 + 像素庆祝屏
        ├── CartridgeCard3D.swift      # ±5° 阻尼三维悬浮卡匣 + 0.38 运行微光
        ├── FeishuCartridgeRenderer.swift # SwiftUI ImageRenderer 2x 动态像素卡匣 GIF 渲染器
        └── NotchIslandView.swift      # 一体纯黑刘海形变与多页拖拽翻页
```

---

## 隐私说明

- **100% 本地运行**：所有进程扫描、日志读取与 Hook 转发均在本机完成，零遥测、零云端上传。
- **最小权限原则**：仅在点击卡片精准切换 Terminal / iTerm2 标签页或 VS Code / Cursor 窗口时，由 macOS 按需请求一次自动化授权。

## License

[MIT License](LICENSE) © 2026 [Guangjun](https://github.com/guangjun5952)
