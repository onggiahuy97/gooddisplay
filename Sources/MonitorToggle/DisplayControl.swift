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

    /// `kDisplayVendorIDUnknown`. A display we soft-disconnected no longer has
    /// a monitor EDID, so CoreGraphics reports this instead of the real vendor.
    private static let unknownVendorID: UInt32 = 0x756E6B6E // 'unkn'
    /// Model number CoreGraphics uses for a virtual display with no panel.
    private static let virtualModelID: UInt32 = 0x76697274 // 'virt'

    /// Names are cached because a disabled display is no longer backed by an
    /// NSScreen, and we still need something to label its menu item with.
    /// Empty strings are not names: `localizedName` comes back blank for the
    /// virtual stand-in, and a cached "" used to win over every fallback.
    private static var nameCache: [String: String] =
        defaults.dictionary(forKey: nameCacheKey) as? [String: String] ?? [:]

    /// Displays this app switched off, keyed by vendor/model/serial. The record
    /// is only cleared once that display is active again.
    private static var disabled: Set<String> =
        Set(defaults.stringArray(forKey: disabledKey) ?? [])

    private static func key(for id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    /// True once a soft-disconnect has stripped the EDID. Vendor and model
    /// collapse to 'unkn' / 'virt', so the key no longer matches the cache
    /// entry written while the panel was on.
    private static func isUnidentified(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(id) == unknownVendorID
            && CGDisplayModelNumber(id) == virtualModelID
    }

    private static func refreshNameCache() {
        var changed = false
        let blankKeys = nameCache.filter {
            $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.key)
        if !blankKeys.isEmpty {
            blankKeys.forEach { nameCache.removeValue(forKey: $0) }
            changed = true
        }
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber else { continue }
            let trimmed = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let k = key(for: CGDirectDisplayID(number.uint32Value))
            if nameCache[k] != trimmed {
                nameCache[k] = trimmed
                changed = true
            }
        }
        if changed { defaults.set(nameCache, forKey: nameCacheKey) }
    }

    private static func cachedName(_ key: String) -> String? {
        guard let name = nameCache[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    private static func name(for id: CGDirectDisplayID) -> String {
        if let cached = cachedName(key(for: id)) { return cached }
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
        // Do not drop a key just because this callback cannot see the panel.
        // That race is what left the menu showing only Studio Display.
        let activeKeys = Set(result.filter(\.isActive).map { key(for: $0.id) })
        let stillDisabled = disabled.subtracting(activeKeys)

        // A disconnected external leaves CGGetOnlineDisplayList but stays here
        // with its real EDID, so the menu can offer to turn it back on. Skip
        // the closed built-in panel, and the 'unkn'/'virt' stand-in, which
        // are not that monitor.
        for id in allIDs() where !result.contains(where: { $0.id == id }) {
            if CGDisplayIsBuiltin(id) != 0 || isUnidentified(id) { continue }
            result.append(Display(
                id: id,
                name: name(for: id),
                isActive: CGDisplayIsActive(id) != 0
            ))
        }

        // Sometimes the EDID is already gone and the only trace is one virtual
        // stand-in. With one display switched off, that row is the monitor.
        let visibleKeys = Set(result.map { key(for: $0.id) })
        let missing = stillDisabled.subtracting(visibleKeys)
        if missing.count == 1, let missingKey = missing.first {
            let candidates = unidentifiedInactiveIDs(in: result)
            if candidates.count == 1, let id = candidates.first {
                let saved = cachedName(missingKey) ?? name(for: id)
                if let index = result.firstIndex(where: { $0.id == id }) {
                    result[index] = Display(id: id, name: saved, isActive: false)
                } else {
                    result.append(Display(id: id, name: saved, isActive: false))
                }
            }
        }

        if stillDisabled != disabled {
            disabled = stillDisabled
            defaults.set(Array(disabled), forKey: disabledKey)
        }

        return result
    }

    private static func unidentifiedInactiveIDs(in result: [Display]) -> [CGDirectDisplayID] {
        var seen = Set<CGDirectDisplayID>()
        var ids: [CGDirectDisplayID] = []
        for id in result.map(\.id) + allIDs() where seen.insert(id).inserted {
            if isUnidentified(id) && CGDisplayIsActive(id) == 0 {
                ids.append(id)
            }
        }
        return ids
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
