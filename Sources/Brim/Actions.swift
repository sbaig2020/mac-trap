import AppKit

@MainActor
enum ActionRunner {
    static func run(_ action: ActionSpec) {
        switch action.type.lowercased() {
        case "mute":
            SystemKeys.press(.mute)
        case "brightnessoff":
            toggleBrightness()
        case "keyboardbacklightoff":
            toggleKeyboardBacklight()
        case "playpause":
            SystemKeys.press(.play)
        case "app":
            toggleApp(action.value)
        case "url":
            open(action.value, browser: action.browser)
        case "keys":
            guard let name = action.key, let code = KeyMap.code(for: name) else {
                log.error("unknown key in action \(String(describing: action), privacy: .public)")
                return
            }
            SystemKeys.key(code, flags: KeyMap.flags(action.modifiers ?? []))
        case "shortcut":
            runShortcut(action.value)
        default:
            log.error("unknown action type \(action.type, privacy: .public)")
        }
    }

    private static var savedBrightness: Float = 0.5

    /// Dims to zero; run again to restore the previous level.
    /// shortcut: uses private DisplayServices API, falls back to key presses (no restore) if it is missing.
    private static func toggleBrightness() {
        typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (UInt32, Float) -> Int32
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let g = dlsym(h, "DisplayServicesGetBrightness"),
              let s = dlsym(h, "DisplayServicesSetBrightness") else {
            for _ in 0..<20 { SystemKeys.press(.brightnessDown) }
            return
        }
        let get = unsafeBitCast(g, to: Get.self), set = unsafeBitCast(s, to: Set.self)
        let id = CGMainDisplayID()
        var cur: Float = 0
        guard get(id, &cur) == 0 else { return }
        if cur > 0.01 {
            savedBrightness = cur
            _ = set(id, 0)
        } else {
            _ = set(id, savedBrightness)
        }
    }

    private static var savedKeyboard: Float = 0.5
    private static var kbClient: NSObject?

    /// Turns the keyboard backlight off; run again to restore the previous level.
    /// shortcut: private CoreBrightness API, silently does nothing if it is missing; keyboard ID 1 = built-in.
    private static func toggleKeyboardBacklight() {
        if kbClient == nil {
            dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
            kbClient = (NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type)?.init()
        }
        guard let c = kbClient else { return }
        typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
        typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        let gs = NSSelectorFromString("brightnessForKeyboard:")
        let ss = NSSelectorFromString("setBrightness:forKeyboard:")
        guard c.responds(to: gs), c.responds(to: ss) else { return }
        let get = unsafeBitCast(c.method(for: gs), to: Get.self)
        let set = unsafeBitCast(c.method(for: ss), to: Set.self)
        let cur = get(c, gs, 1)
        if cur > 0.001 {
            savedKeyboard = cur
            _ = set(c, ss, 0, 1)
        } else {
            _ = set(c, ss, savedKeyboard, 1)
        }
    }

    /// Opens an app, or hides it if it's already in front.
    private static func toggleApp(_ value: String?) {
        guard let value else { return }
        let appURL: URL? = value.hasPrefix("/") || value.hasPrefix("~")
            ? URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: value)
        guard let appURL else {
            log.error("app not found: \(value, privacy: .public)")
            return
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleURL?.standardizedFileURL == appURL.standardizedFileURL {
            front.hide()
            return
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens a web link, file, folder or app link — optionally in a specific browser.
    private static func open(_ value: String?, browser: String?) {
        guard let value else { return }
        let target: URL?
        if value.hasPrefix("/") || value.hasPrefix("~") {
            target = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
        } else {
            target = URL(string: value)
        }
        guard let target else { return }
        if let browser, let browserURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) {
            NSWorkspace.shared.open([target], withApplicationAt: browserURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(target)
        }
    }

    /// Runs a shortcut from the Shortcuts app in the background.
    private static func runShortcut(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        do { try process.run() } catch { log.error("shortcut failed: \(String(describing: error), privacy: .public)") }
    }
}

@MainActor
enum Haptics {
    static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
