import AppKit
import CoreAudio
import CoreGraphics
import CollectorCore
import IOKit.pwr_mgt
import os

/// Активное приложение. Читается на главном потоке, наружу уходит только простое значение.
struct FrontApp: Equatable, Sendable {
    var pid: pid_t
    var bundleID: String
    var name: String

    @MainActor
    static func current() -> FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let name = app.localizedName ?? ""
        let bundleID = app.bundleIdentifier ?? "unknown:\(name)"
        return FrontApp(pid: app.processIdentifier, bundleID: bundleID, name: name)
    }
}

/// Секунды без физического ввода. `hidSystemState` не считает события, которые шлют программы,
/// поэтому агент, двигающий мышь, не делает тебя `active`.
enum IdleProbe {
    static func seconds() -> Double {
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    }
}

/// Видео: приложение просит систему не гасить экран. Zen держит `NoDisplaySleepAssertion`, пока играет видео.
/// Считаются только приложения: `caffeinate`, демоны и прочие консольные процессы не в счёт.
enum MediaProbe {
    private static let displayAssertionTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    /// Приложения, которые держат экран включённым без видео.
    private static let ignoredBundleIDs: Set<String> = ["com.if.Amphetamine", "com.lightheadsw.caffeine"]

    static func isPlaying() -> Bool {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess, let unmanaged else { return false }
        let byProcess = unmanaged.takeRetainedValue() as NSDictionary
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for (key, value) in byProcess {
            guard let pid = (key as? NSNumber)?.int32Value, pid != ownPID,
                  let assertions = value as? [NSDictionary] else { continue }
            let holdsDisplay = assertions.contains { assertion in
                guard let type = assertion["AssertType"] as? String else { return false }
                return displayAssertionTypes.contains(type)
            }
            guard holdsDisplay, let app = NSRunningApplication(processIdentifier: pid) else { continue }
            if !ignoredBundleIDs.contains(app.bundleIdentifier ?? "") {
                return true
            }
        }
        return false
    }
}

/// Микрофон: устройство ввода по умолчанию сейчас кем-то используется.
enum MicProbe {
    static func inUse() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }

        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }
}

/// Экран недоступен: заблокирован, погашен, другой пользователь или заставка.
enum SessionProbe {
    private static let log = Logger(subsystem: "app.timetracker.mac", category: "session")

    static func screenUnavailable(front: FrontApp?) -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let reason = ScreenAvailability.unavailableReason(
            frontBundleID: front?.bundleID,
            sessionLocked: session?["CGSSessionScreenIsLocked"] as? Bool ?? false,
            onConsole: session?["kCGSSessionOnConsoleKey"] as? Bool,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0
        )
        if let reason { log.notice("unavailable: \(reason.rawValue, privacy: .public)") }
        return reason != nil
    }
}

/// Смещение пояса в секундах. Системный пояс сбрасывается каждый раз: после перелёта
/// процесс иначе продолжит считать по старому поясу.
enum TimeZoneProbe {
    static func utcOffset(at date: Date) -> Int64 {
        NSTimeZone.resetSystemTimeZone()
        return Int64(TimeZone.current.secondsFromGMT(for: date))
    }
}
