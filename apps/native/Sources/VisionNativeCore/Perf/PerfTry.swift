import Foundation

/// TEMPORARY, never merged: parts switched off by the measuring job, to tell what each costs.
public enum PerfTry: String, CaseIterable, Sendable {
    case oldStack, fullRows, noDrop, noEntrance, plainMoney

    private static let active = Set(
        (UserDefaults.standard.string(forKey: "VisionPerfTry") ?? "").split(separator: ",").map(String.init))

    public var isOn: Bool { Self.active.contains(rawValue) }
}
