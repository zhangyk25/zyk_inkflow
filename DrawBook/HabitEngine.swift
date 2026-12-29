import Combine
import Foundation
import SwiftUI
import UIKit

// MARK: - Events

/// Every user habit the engine can learn from. Stored as raw strings so new cases
/// stay forward compatible with data already on disk.
enum HabitEventKind: String, Codable {
    case toolSelected
    case colorChanged
    case widthChanged
    case paperChosen
    case importCompleted
    case notebookOpened
    case sessionStarted
    case undoUsed
    case redoUsed
}

struct HabitEvent: Codable, Equatable {
    var kind: String
    var value: String
    var date: Date
}

// MARK: - Profile

/// A decayed statistical picture of how the user writes. Older events matter less
/// (half-life of three weeks), so preferences drift with the user instead of being
/// frozen by early behaviour.
struct HabitProfile: Codable, Equatable {
    var totalEvents = 0
    var toolWeights: [String: Double] = [:]
    var colorWeights: [String: Double] = [:]
    var widthWeights: [String: Double] = [:]
    var paperWeights: [String: Double] = [:]
    var importWeights: [String: Double] = [:]
    var nightWeight = 0.0
    var dayWeight = 0.0
    var lastUpdated = Date()

    // Derived helpers
    var topInkBrush: (brush: String, share: Double, weight: Double)? {
        let inks = toolWeights.filter { Brush(rawValue: $0.key)?.isInk == true }
        let total = inks.values.reduce(0, +)
        guard total > 0, let top = inks.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value / total, total)
    }

    var topPaper: (paper: String, share: Double, weight: Double)? {
        let total = paperWeights.values.reduce(0, +)
        guard total > 0, let top = paperWeights.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value / total, total)
    }

    var topImport: (origin: String, share: Double, weight: Double)? {
        let total = importWeights.values.reduce(0, +)
        guard total > 0, let top = importWeights.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value / total, total)
    }

    var topColor: (hex: String, share: Double, weight: Double)? {
        let total = colorWeights.values.reduce(0, +)
        guard total > 0, let top = colorWeights.max(by: { $0.value < $1.value }) else { return nil }
        return (top.key, top.value / total, total)
    }

    var nightShare: Double {
        let total = nightWeight + dayWeight
        return total > 0 ? nightWeight / total : 0
    }
}

// MARK: - Insights

/// A concrete, explainable suggestion derived from the profile. The user always
/// accepts or dismisses it; nothing changes silently.
struct HabitInsight: Identifiable, Codable, Equatable {
    var id: String
    var kind: String        // defaultPen | defaultPaper | quickImport
    var payload: String
    var title: String
    var detail: String
    var actionTitle: String
    var confidence: Double
    var createdAt = Date()
}

// MARK: - Engine

/// Local-only habit learner. Nothing leaves the device: events live in
/// Application Support/InkFlow/habit-events.json and feed a small on-device model.
@MainActor
final class HabitEngine: ObservableObject {
    static let shared = HabitEngine()

    @Published private(set) var profile = HabitProfile()
    @Published private(set) var insights: [HabitInsight] = []
    @Published private(set) var eventCount = 0
    @Published private(set) var handledInsightIDs: Set<String> = []

    private let defaults: UserDefaults
    private var events: [HabitEvent] = []
    private var flushTask: Task<Void, Never>?
    private var insightTask: Task<Void, Never>?

    private static let eventsFileName = "habit-events.json"
    private static let handledKey = "inkflow.handledInsights"
    private static let enabledKey = "inkflow.habitEnabled"
    private static let maxEvents = 20_000
    private static let halfLifeDays = 21.0

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
        rebuildProfile()
        buildInsights()
    }

    // MARK: Settings

    /// Master switch shown in the habit panel. Turning it off stops collection and clears suggestions.
    var isAdaptiveEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Self.enabledKey)
            objectWillChange.send()
            if newValue { buildInsights() } else { insights = [] }
        }
    }

    // MARK: Recording

    func record(_ kind: HabitEventKind, value: String = "") {
        record(HabitEvent(kind: kind.rawValue, value: value, date: Date()))
    }

    func record(_ event: HabitEvent) {
        // With learning switched off nothing is collected at all.
        guard isAdaptiveEnabled else { return }
        // Dragging a colour or width slider fires many events a second; keeping at
        // most one per 1.5 s is plenty for statistics. Tool switches are never dropped.
        let throttled = event.kind == HabitEventKind.colorChanged.rawValue
            || event.kind == HabitEventKind.widthChanged.rawValue
        if throttled, let last = events.last, last.kind == event.kind,
           event.date.timeIntervalSince(last.date) < 1.5 {
            return
        }
        events.append(event)
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
        eventCount = events.count
        decayProfileIfNeeded(now: event.date)
        applyToProfile(event, weight: 1)
        scheduleFlush()
        scheduleInsightRefresh()
    }

    // MARK: Profile building

    private func rebuildProfile() {
        var fresh = HabitProfile()
        fresh.lastUpdated = Date()
        let now = Date()
        for event in events {
            let weight = Self.decayWeight(for: event.date, now: now)
            // Temporarily reuse the incremental updater on a copy.
            Self.apply(event, weight: weight, to: &fresh)
        }
        fresh.totalEvents = events.count
        profile = fresh
    }

    private func decayProfileIfNeeded(now: Date) {
        let days = now.timeIntervalSince(profile.lastUpdated) / 86_400
        guard days > 0.05 else { return }
        let factor = exp(-days / Self.halfLifeDays)
        profile.toolWeights = profile.toolWeights.mapValues { $0 * factor }
        profile.colorWeights = profile.colorWeights.mapValues { $0 * factor }
        profile.widthWeights = profile.widthWeights.mapValues { $0 * factor }
        profile.paperWeights = profile.paperWeights.mapValues { $0 * factor }
        profile.importWeights = profile.importWeights.mapValues { $0 * factor }
        profile.nightWeight *= factor
        profile.dayWeight *= factor
        profile.lastUpdated = now
    }

    private func applyToProfile(_ event: HabitEvent, weight: Double) {
        Self.apply(event, weight: weight, to: &profile)
        profile.totalEvents = events.count
    }

    private static func apply(_ event: HabitEvent, weight: Double, to profile: inout HabitProfile) {
        switch event.kind {
        case HabitEventKind.toolSelected.rawValue:
            profile.toolWeights[event.value, default: 0] += weight
        case HabitEventKind.colorChanged.rawValue:
            profile.colorWeights[event.value, default: 0] += weight
        case HabitEventKind.widthChanged.rawValue:
            profile.widthWeights[event.value, default: 0] += weight
        case HabitEventKind.paperChosen.rawValue:
            profile.paperWeights[event.value, default: 0] += weight
        case HabitEventKind.importCompleted.rawValue:
            profile.importWeights[event.value, default: 0] += weight
        default:
            break
        }
        // Local hour when the event happened: used for the evening-usage summary.
        let hour = Calendar.current.component(.hour, from: event.date)
        if hour >= 22 || hour < 6 { profile.nightWeight += weight } else { profile.dayWeight += weight }
    }

    private static func decayWeight(for date: Date, now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(date) / 86_400)
        return exp(-days / halfLifeDays)
    }

    // MARK: Insights

    private func scheduleInsightRefresh() {
        guard insightTask == nil else { return }
        insightTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.buildInsights()
            self.insightTask = nil
        }
    }

    private func buildInsights() {
        guard isAdaptiveEnabled else { insights = []; return }
        var fresh: [HabitInsight] = []

        // 1. Default pen.
        if let top = profile.topInkBrush, top.share >= 0.5,
           let brush = Brush(rawValue: top.brush), brush.isInk {
            let confidence = top.share * min(1, top.weight / 12)
            let current = ToolPreferences.currentSettings().pen
            if confidence >= 0.35, current != brush, !isHandled("defaultPen", top.brush) {
                let percent = Int((top.share * 100).rounded())
                fresh.append(HabitInsight(
                    id: "defaultPen:\(top.brush)",
                    kind: "defaultPen",
                    payload: top.brush,
                    title: "把「\(brush.chineseTitle)」设为默认笔？",
                    detail: "最近约 \(percent)% 的选笔都是它。设为默认后，打开任何笔记本都会先选中这支笔。",
                    actionTitle: "设为默认笔",
                    confidence: confidence
                ))
            }
        }

        // 2. Default paper for new notebooks.
        if let top = profile.topPaper, top.share >= 0.5,
           let paper = PaperStyle(rawValue: top.paper) {
            let confidence = top.share * min(1, top.weight / 6)
            let current = UserDefaults.standard.string(forKey: "inkflow.defaultPaper")
            if confidence >= 0.4, current != top.paper, !isHandled("defaultPaper", top.paper) {
                let percent = Int((top.share * 100).rounded())
                fresh.append(HabitInsight(
                    id: "defaultPaper:\(top.paper)",
                    kind: "defaultPaper",
                    payload: top.paper,
                    title: "新建笔记本默认用「\(paper.chineseTitle)」？",
                    detail: "最近约 \(percent)% 的新建页面都选了这种纸张，之后新建会直接带上它，仍可随时改。",
                    actionTitle: "设为默认纸张",
                    confidence: confidence
                ))
            }
        }

        // 3. Quick import route.
        if let top = profile.topImport, top.share >= 0.6,
           let origin = ImportOrigin(rawValue: top.origin) {
            let confidence = top.share * min(1, top.weight / 3)
            let current = UserDefaults.standard.string(forKey: "inkflow.quickImportOrigin")
            if confidence >= 0.45, current != top.origin, !isHandled("quickImport", top.origin) {
                fresh.append(HabitInsight(
                    id: "quickImport:\(top.origin)",
                    kind: "quickImport",
                    payload: top.origin,
                    title: "导入按钮默认走「\(origin.title)」？",
                    detail: "你最近多数文件是这样进来的。设为主入口后，一键就能进入这条路径。",
                    actionTitle: "设为默认入口",
                    confidence: confidence
                ))
            }
        }

        insights = fresh
    }

    private func isHandled(_ kind: String, _ payload: String) -> Bool {
        handledInsightIDs.contains("\(kind):\(payload)")
    }

    // MARK: Applying

    /// Performs the change described by an insight, then hides the suggestion for good.
    func apply(_ insight: HabitInsight) {
        switch insight.kind {
        case "defaultPen":
            if let brush = Brush(rawValue: insight.payload), brush.isInk {
                var settings = ToolPreferences.currentSettings()
                settings.use(brush)
                ToolPreferences.save(settings)
                NotificationCenter.default.post(name: .inkflowToolSettingsChanged, object: nil)
            }
        case "defaultPaper":
            if PaperStyle(rawValue: insight.payload) != nil {
                defaults.set(insight.payload, forKey: "inkflow.defaultPaper")
            }
        case "quickImport":
            if ImportOrigin(rawValue: insight.payload) != nil {
                defaults.set(insight.payload, forKey: "inkflow.quickImportOrigin")
            }
        default:
            break
        }
        markHandled(insight)
    }

    func dismiss(_ insight: HabitInsight) {
        markHandled(insight)
    }

    private func markHandled(_ insight: HabitInsight) {
        handledInsightIDs.insert(insight.id)
        defaults.set(Array(handledInsightIDs), forKey: Self.handledKey)
        insights.removeAll { $0.id == insight.id }
    }

    // MARK: Persistence

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("InkFlow", isDirectory: true)
            .appendingPathComponent(Self.eventsFileName)
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            self.flush()
            self.flushTask = nil
        }
    }

    private func flush() {
        do {
            let folder = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(events)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Habit learning is best effort; a failed write must never disturb writing.
        }
    }

    private func load() {
        if let raw = defaults.stringArray(forKey: Self.handledKey) {
            handledInsightIDs = Set(raw)
        }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HabitEvent].self, from: data) else {
            eventCount = 0
            return
        }
        events = decoded
        eventCount = events.count
    }

    // MARK: Maintenance

    /// Removes every stored event and suggestion. Exposed from the habit panel.
    func resetLearning() {
        events.removeAll()
        eventCount = 0
        profile = HabitProfile()
        insights = []
        handledInsightIDs = []
        defaults.removeObject(forKey: Self.handledKey)
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Flush pending writes, e.g. when the scene moves to the background.
    func flushPending() { flush() }
}

// MARK: - Friendly names

extension Brush {
    var chineseTitle: String {
        switch self {
        case .pen: return "圆珠笔"
        case .monoline: return "等线笔"
        case .marker: return "荧光笔"
        case .fountainPen: return "钢笔"
        case .reed: return "芦苇笔"
        case .pencil: return "铅笔"
        case .watercolor: return "水彩笔"
        case .crayon: return "蜡笔"
        case .eraser: return "橡皮"
        case .lasso: return "套索"
        case .laser: return "激光笔"
        }
    }
}

extension PaperStyle {
    var chineseTitle: String {
        switch self {
        case .blank: return "空白"
        case .ruled: return "横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        }
    }
}

extension Notification.Name {
    static let inkflowToolSettingsChanged = Notification.Name("inkflow.toolSettingsChanged")
}
