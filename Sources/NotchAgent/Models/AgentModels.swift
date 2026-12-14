import SwiftUI

enum AgentBrand: String, CaseIterable, Codable, Identifiable {
    case claude
    case codex
    case agy
    case workbuddy
    case cursor
    case generic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .agy: return "Antigravity"
        case .workbuddy: return "WorkBuddy"
        case .cursor: return "Cursor"
        case .generic: return "AI Agent"
        }
    }

    var shortTag: String {
        switch self {
        case .claude: return "CLAUDE"
        case .codex: return "CODEX"
        case .agy: return "AGY"
        case .workbuddy: return "BUDDY"
        case .cursor: return "CURSOR"
        case .generic: return "AGENT"
        }
    }

    var compactLabel: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .agy: return "AGY"
        case .workbuddy: return "WorkBuddy"
        case .cursor: return "Cursor"
        case .generic: return "Agent"
        }
    }

    var primaryColor: Color {
        switch self {
        case .claude: return Color(hex: 0xD97757)    // Terracotta Clawd orange
        case .codex: return Color(hex: 0x6482FF)     // Cobalt cloud blue
        case .agy: return Color(hex: 0x3B82F6)       // Antigravity cobalt sky
        case .workbuddy: return Color(hex: 0x00C48C) // Mint emerald cat-bot
        case .cursor: return Color(hex: 0xD4D4D8)    // Matte brushed silver
        case .generic: return Color(hex: 0xA1A1AA)
        }
    }

    var tileBackground: Color {
        switch self {
        case .claude: return Color(hex: 0x241712)
        case .codex: return Color(hex: 0x151929)
        case .agy: return Color(hex: 0x121A28)
        case .workbuddy: return Color(hex: 0x0F221C)
        case .cursor: return Color(hex: 0x1C1C1F)
        case .generic: return Color(hex: 0x1A1A1C)
        }
    }

    var nsColor: NSColor {
        NSColor(primaryColor)
    }
}

enum AgentStatus: String, Codable {
    case running
    case waiting
    case paused
    case completed
    case idle
}

enum WaitingKind: String, Codable, Equatable, Sendable {
    case permission
    case choice
    case generic
}

struct AgentChoiceQuestion: Codable, Equatable, Sendable {
    let title: String
    let options: [String]
}

struct AgentSession: Identifiable, Equatable {
    let id: String
    var brand: AgentBrand
    var project: String
    var step: String
    var progress: Double // 0...100
    var startedAt: Date
    var lastUpdatedAt: Date
    var status: AgentStatus
    var terminalApp: String
    var tty: String?
    var conversationId: String?
    var workingDirectory: String?
    var pid: Int32?
    var source: String // "hook" | "transcript" | "process" | "demo"
    var isUnreadCompleted: Bool = false
    var replySummary: String? = nil
    var filesSummary: String? = nil
    var rawSessionId: String? = nil
    var mediaPaths: [String] = []
    var waitingKind: WaitingKind? = nil
    var choiceQuestion: AgentChoiceQuestion? = nil
    var approvalId: String? = nil
    var permissionDetail: String? = nil

    var hexAccentColor: String {
        switch brand {
        case .claude: return "#D97757"
        case .codex: return "#6482FF"
        case .agy: return "#3B82F6"
        case .workbuddy: return "#00C48C"
        case .cursor: return "#D4D4D8"
        case .generic: return "#A1A1AA"
        }
    }

    var elapsedSeconds: Int {
        max(0, Int(Date().timeIntervalSince(startedAt)))
    }

    var elapsedFormatted: String {
        let total = elapsedSeconds
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%dh%02dm", h, m)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

struct NotchToast: Identifiable, Equatable {
    let id: UUID
    let sessionId: String?
    let brand: AgentBrand
    let kicker: String
    let title: String
    let subtitle: String
    let isAlert: Bool
    let terminalApp: String
    let tty: String?
    let projectName: String?
    let workingDirectory: String?
    let createdAt: Date
    let duration: TimeInterval

    init(
        id: UUID = UUID(),
        sessionId: String? = nil,
        brand: AgentBrand,
        kicker: String,
        title: String,
        subtitle: String,
        isAlert: Bool = false,
        terminalApp: String = "Terminal",
        tty: String? = nil,
        projectName: String? = nil,
        workingDirectory: String? = nil,
        duration: TimeInterval = 4.8
    ) {
        self.id = id
        self.sessionId = sessionId
        self.brand = brand
        self.kicker = kicker
        self.title = title
        self.subtitle = subtitle
        self.isAlert = isAlert
        self.terminalApp = terminalApp
        self.tty = tty
        self.projectName = projectName
        self.workingDirectory = workingDirectory
        self.createdAt = Date()
        self.duration = duration
    }
}

enum IslandPhase: Equatable {
    case sleep
    case idle
    case expanded
    case toast
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
