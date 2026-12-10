import Foundation

/// What a corner click does. Kept flat so config.json stays easy to hand-edit.
///
///   { "type": "mute" }
///   { "type": "playPause" }
///   { "type": "app",      "value": "com.apple.Notes" }          // bundle id or /Applications/X.app — click again to hide
///   { "type": "url",      "value": "https://github.com", "browser": "com.google.Chrome" }
///   { "type": "keys",     "key": "5", "modifiers": ["cmd", "shift"] }
///   { "type": "shortcut", "value": "Focus On" }                  // name in the Shortcuts app
struct ActionSpec: Codable, Equatable {
    var type: String
    var value: String?
    var key: String?
    var modifiers: [String]?
    var browser: String?
}

/// Click count ("1"..."4") → action, per top corner. An empty map leaves that corner a normal trackpad area.
struct CornerMap: Codable {
    var topLeft: [String: ActionSpec] = ["1": ActionSpec(type: "mute")]
    /// Empty by default: the bottom corners then stay part of the scrub strip.
    var bottomLeft: [String: ActionSpec] = [:]
    var bottomRight: [String: ActionSpec] = [:]
    var topRight: [String: ActionSpec] = [
        "1": ActionSpec(type: "keys", key: "5", modifiers: ["cmd", "shift"]),  // screenshot toolbar
        "2": ActionSpec(type: "keys", key: "up", modifiers: ["ctrl"]),         // Mission Control
    ]
}

struct BrimConfig: Codable {
    var enabled: Bool = true
    /// Width of the left/right strips, as a fraction of trackpad width.
    var edgeWidth: Double = 0.10
    /// Height of the bottom (timeline) strip, as a fraction of trackpad height.
    var bottomHeight: Double = 0.12
    /// Size of each top corner square.
    var cornerSize: Double = 0.15
    /// Seconds to wait for a second corner click before firing the single-click action.
    var clickWindow: Double = 0.22
    /// Finger travel (fraction of trackpad height) per volume/brightness step.
    var stepDistance: Double = 0.045
    /// Finger travel (fraction of trackpad width) per scrub step (one arrow key).
    var scrubStepDistance: Double = 0.035
    /// Only used for the on-screen label; most players seek 5s per arrow key.
    var scrubSecondsPerStep: Double = 5
    /// Put volume on the left and brightness on the right.
    var swapSides: Bool = false
    var haptics: Bool = true
    var corners: CornerMap = CornerMap()

    mutating func clamp() {
        edgeWidth = min(max(edgeWidth, 0.04), 0.3)
        bottomHeight = min(max(bottomHeight, 0.04), 0.3)
        cornerSize = min(max(cornerSize, 0.05), 0.4)
        clickWindow = min(max(clickWindow, 0.12), 0.5)
        stepDistance = min(max(stepDistance, 0.01), 0.3)
        scrubStepDistance = min(max(scrubStepDistance, 0.01), 0.3)
    }
}

// Missing keys fall back to defaults, so old or partial config files keep working.
extension BrimConfig {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        edgeWidth = try c.decodeIfPresent(Double.self, forKey: .edgeWidth) ?? edgeWidth
        bottomHeight = try c.decodeIfPresent(Double.self, forKey: .bottomHeight) ?? bottomHeight
        cornerSize = try c.decodeIfPresent(Double.self, forKey: .cornerSize) ?? cornerSize
        clickWindow = try c.decodeIfPresent(Double.self, forKey: .clickWindow) ?? clickWindow
        stepDistance = try c.decodeIfPresent(Double.self, forKey: .stepDistance) ?? stepDistance
        scrubStepDistance = try c.decodeIfPresent(Double.self, forKey: .scrubStepDistance) ?? scrubStepDistance
        scrubSecondsPerStep = try c.decodeIfPresent(Double.self, forKey: .scrubSecondsPerStep) ?? scrubSecondsPerStep
        swapSides = try c.decodeIfPresent(Bool.self, forKey: .swapSides) ?? swapSides
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? haptics
        corners = try c.decodeIfPresent(CornerMap.self, forKey: .corners) ?? corners
        clamp()
    }
}

extension CornerMap {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        topLeft = try c.decodeIfPresent([String: ActionSpec].self, forKey: .topLeft) ?? [:]
        topRight = try c.decodeIfPresent([String: ActionSpec].self, forKey: .topRight) ?? [:]
        bottomLeft = try c.decodeIfPresent([String: ActionSpec].self, forKey: .bottomLeft) ?? [:]
        bottomRight = try c.decodeIfPresent([String: ActionSpec].self, forKey: .bottomRight) ?? [:]
    }
}

enum ConfigStore {
    static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Brim", isDirectory: true).appendingPathComponent("config.json")
    }

    /// Loads config.json, writing the defaults on first run. Returns an error message if the file is invalid.
    static func load() -> (BrimConfig, String?) {
        if !FileManager.default.fileExists(atPath: url.path) {
            let defaults = BrimConfig()
            save(defaults)
            return (defaults, nil)
        }
        do {
            let data = try Data(contentsOf: url)
            return (try JSONDecoder().decode(BrimConfig.self, from: data), nil)
        } catch {
            return (BrimConfig(), "\(url.path)\n\n\(error)")
        }
    }

    static func save(_ config: BrimConfig) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: url, options: .atomic)
        } catch {
            log.error("could not save config: \(String(describing: error), privacy: .public)")
        }
    }
}
