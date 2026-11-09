import AppKit
import CoreGraphics

/// Private CoreGraphics SPI. This is the same mechanism BetterDisplay's per-display
/// toggle uses: it soft-disconnects the display from the window server, so macOS
/// stops driving it and the panel drops to standby on its own.
@_silgen_name("CGSConfigureDisplayEnabled")
private func CGSConfigureDisplayEnabled(
    _ config: CGDisplayConfigRef,
    _ display: CGDirectDisplayID,
    _ enabled: Bool
) -> CGError

/// A disabled display drops out of CGGetOnlineDisplayList entirely, but stays in
/// this one — it is the only way to find a display again in order to switch it on.
@_silgen_name("CGSGetDisplayList")
private func CGSGetDisplayList(
    _ maxCount: UInt32,
    _ displays: UnsafeMutablePointer<CGDirectDisplayID>?,
    _ outCount: UnsafeMutablePointer<UInt32>
) -> CGError

struct Display {
    let id: CGDirectDisplayID
    let name: String
    let isActive: Bool
}

enum DisplayControl {
    private static let defaults = UserDefaults.standard
    private static let nameCacheKey = "DisplayNameCache"
    private static let disabledKey = "DisabledDisplays"

    /// Names are cached because a disabled display is no longer backed by an
    /// NSScreen, and we still need something to label its menu item with.
    private static var nameCache: [String: String] =
        defaults.dictionary(forKey: nameCacheKey) as? [String: String] ?? [:]

    /// Displays this app switched off. CGSGetDisplayList also reports phantom
    /// displays that are inactive but not physically there, and the two are
    /// indistinguishable by flags, so we only ever offer back the ones we took away.
    private static var disabled: Set<String> =
        Set(defaults.stringArray(forKey: disabledKey) ?? [])

    private static func key(for id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    private static func refreshNameCache() {
        var changed = false
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber else { continue }
            let k = key(for: CGDirectDisplayID(number.uint32Value))
            if nameCache[k] != screen.localizedName {
                nameCache[k] = screen.localizedName
                changed = true
            }
        }
        if changed { defaults.set(nameCache, forKey: nameCacheKey) }
    }

    private static func name(for id: CGDirectDisplayID) -> String {
        if let cached = nameCache[key(for: id)] { return cached }
        if CGDisplayIsBuiltin(id) != 0 { return "Built-in Display" }
        return String(format: "Display %u", id)
    }

    private static func onlineIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func allIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGSGetDisplayList(64, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func displays() -> [Display] {
        refreshNameCache()

        var result = onlineIDs().map {
            Display(id: $0, name: name(for: $0), isActive: CGDisplayIsActive($0) != 0)
        }

        // A display that came back on its own (replugged, say) is no longer ours to restore.
        let onlineKeys = Set(result.filter(\.isActive).map { key(for: $0.id) })
        var stillDisabled: Set<String> = []

        for id in allIDs() where !result.contains(where: { $0.id == id }) {
            let k = key(for: id)
            guard disabled.contains(k), !onlineKeys.contains(k) else { continue }
            stillDisabled.insert(k)
            result.append(Display(id: id, name: name(for: id), isActive: false))
        }

        // Anything we no longer see at all has been unplugged; stop tracking it.
        if stillDisabled != disabled {
            disabled = stillDisabled
            defaults.set(Array(disabled), forKey: disabledKey)
        }

        return result
    }

    /// Switch every display we turned off back on, so quitting can never leave
    /// the user with a dark screen and no way to reach this menu.
    static func restoreAll() {
        for display in displays() where !display.isActive {
            _ = setEnabled(true, for: display.id)
        }
    }

    /// Returns nil on success, or a human-readable reason on failure.
    static func setEnabled(_ enabled: Bool, for id: CGDirectDisplayID) -> String? {
        let k = key(for: id)

        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else {
            return "Could not begin display configuration (error \(begin.rawValue))."
        }

        let set = CGSConfigureDisplayEnabled(config, id, enabled)
        guard set == .success else {
            CGCancelDisplayConfiguration(config)
            return "Display does not support being toggled (error \(set.rawValue))."
        }

        // .forSession, not .permanently: if this app dies while a display is off,
        // logging out is enough to get the display back.
        let complete = CGCompleteDisplayConfiguration(config, .forSession)
        guard complete == .success else {
            return "macOS rejected the change (error \(complete.rawValue)). "
                 + "This happens while the screen is locked or asleep."
        }

        if enabled { disabled.remove(k) } else { disabled.insert(k) }
        defaults.set(Array(disabled), forKey: disabledKey)
        return nil
    }
}
