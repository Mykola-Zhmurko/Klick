//
//  GlobalPushToTalkShortcutMonitor.swift
//  cursor-buddy
//
//  Captures push-to-talk keyboard shortcuts while makesomething is running in the
//  background. Uses a listen-only CGEvent tap so modifier-only shortcuts like
//  ctrl + option behave more like a real system-wide voice tool.
//

import AppKit
import Combine
import CoreGraphics
import Foundation

final class GlobalPushToTalkShortcutMonitor: ObservableObject {
    let shortcutTransitionPublisher = PassthroughSubject<BuddyPushToTalkShortcut.ShortcutTransition, Never>()
    let shiftDoubleTapPublisher = PassthroughSubject<CGPoint, Never>()
    let escapeKeyPublisher = PassthroughSubject<Void, Never>()

    @Published private(set) var isActivationShortcutEnabled = true

    private let tapLock = NSLock()
    private var globalEventTap: CFMachPort?
    private var globalEventTapRunLoopSource: CFRunLoopSource?
    private var eventTapThread: Thread?
    private var eventTapRunLoop: CFRunLoop?
    private var tapIsActivationShortcutEnabled = true
    private var globalEventMonitor: Any?
    private var localEventMonitor: Any?
    // Confined to the dedicated event tap thread (or main thread when NSEvent fallback is active).
    private var tapIsShortcutCurrentlyPressed = false
    private var isShiftCurrentlyPressed = false
    private var isShiftTapStandaloneCandidate = false
    private var currentShiftTapPressDate: Date?
    private var lastStandaloneShiftTapDate: Date?
    private var isEscapeCurrentlyPressed = false
    private let maximumShiftDoubleTapInterval: TimeInterval = 0.24
    private let maximumStandaloneShiftTapHoldDuration: TimeInterval = 0.18
    /// Written exclusively on the main thread (mirrored from the tap thread or
    /// updated directly by the AppKit NSEvent monitor fallback).
    /// Published so the overlay can hide immediately on key release without
    /// waiting for the async dictation state pipeline to catch up.
    @Published private(set) var isShortcutCurrentlyPressed = false

    private enum MonitoredEventType {
        case flagsChanged
        case keyDown
        case keyUp

        init?(_ cgEventType: CGEventType) {
            switch cgEventType {
            case .flagsChanged:
                self = .flagsChanged
            case .keyDown:
                self = .keyDown
            case .keyUp:
                self = .keyUp
            default:
                return nil
            }
        }

        init?(_ nsEventType: NSEvent.EventType) {
            switch nsEventType {
            case .flagsChanged:
                self = .flagsChanged
            case .keyDown:
                self = .keyDown
            case .keyUp:
                self = .keyUp
            default:
                return nil
            }
        }
    }

    deinit {
        let (tap, source, runLoop): (CFMachPort?, CFRunLoopSource?, CFRunLoop?) = withTapLock {
            let captured = (globalEventTap, globalEventTapRunLoopSource, eventTapRunLoop)
            globalEventTap = nil
            globalEventTapRunLoopSource = nil
            eventTapRunLoop = nil
            eventTapThread = nil
            return captured
        }

        if let runLoop {
            if let source {
                CFRunLoopRemoveSource(runLoop, source, .commonModes)
            }
            CFRunLoopStop(runLoop)
        }

        if let tap {
            CFMachPortInvalidate(tap)
        }

        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
        }

        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
        }
    }

    private func withTapLock<T>(_ body: () -> T) -> T {
        tapLock.lock()
        defer { tapLock.unlock() }
        return body()
    }

    func start() {
        // If the event tap or NSEvent fallback is already running, don't restart it.
        // Restarting resets isShortcutCurrentlyPressed, which would kill
        // the waveform overlay mid-press when the permission poller calls
        // refreshAllPermissions -> start() every few seconds.
        let hasActiveTap = withTapLock { globalEventTap != nil || eventTapThread != nil }
        guard !hasActiveTap, globalEventMonitor == nil, localEventMonitor == nil else {
            return
        }

        let monitoredEventTypes: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        let eventMask = monitoredEventTypes.reduce(CGEventMask(0)) { currentMask, eventType in
            currentMask | (CGEventMask(1) << eventType.rawValue)
        }

        let eventTapCallback: CGEventTapCallBack = { _, eventType, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }

            let globalPushToTalkShortcutMonitor = Unmanaged<GlobalPushToTalkShortcutMonitor>
                .fromOpaque(userInfo)
                .takeUnretainedValue()

            return globalPushToTalkShortcutMonitor.handleGlobalEventTap(
                eventType: eventType,
                event: event
            )
        }

        guard let globalEventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            installNSEventFallbackMonitors()
            return
        }

        let enabledSnapshot = isActivationShortcutEnabled
        let thread = Thread { [weak self] in
            guard let self else { return }
            self.runEventTapThread(for: globalEventTap)
        }
        thread.name = "com.jkneen.openclicky.event-tap"
        thread.qualityOfService = .userInteractive

        withTapLock {
            self.tapIsActivationShortcutEnabled = enabledSnapshot
            self.globalEventTap = globalEventTap
            self.eventTapThread = thread
        }

        thread.start()
    }

    private func runEventTapThread(for tap: CFMachPort) {
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            withTapLock {
                if self.globalEventTap === tap {
                    self.globalEventTap = nil
                    self.eventTapThread = nil
                }
            }
            CFMachPortInvalidate(tap)
            DispatchQueue.main.async { [weak self] in
                self?.installNSEventFallbackMonitors()
            }
            return
        }

        guard let currentRunLoop = CFRunLoopGetCurrent() else {
            withTapLock {
                if self.globalEventTap === tap {
                    self.globalEventTap = nil
                    self.eventTapThread = nil
                }
            }
            CFMachPortInvalidate(tap)
            return
        }
        let shouldRun: Bool = withTapLock {
            guard self.globalEventTap === tap else { return false }
            self.globalEventTapRunLoopSource = source
            self.eventTapRunLoop = currentRunLoop
            return true
        }

        guard shouldRun else {
            CFMachPortInvalidate(tap)
            return
        }

        resetTapThreadState()
        CFRunLoopAddSource(currentRunLoop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopRun()

        CFRunLoopRemoveSource(currentRunLoop, source, .commonModes)
        withTapLock {
            if self.eventTapRunLoop === currentRunLoop {
                self.eventTapRunLoop = nil
            }
            if self.globalEventTapRunLoopSource === source {
                self.globalEventTapRunLoopSource = nil
            }
            if self.eventTapThread === Thread.current {
                self.eventTapThread = nil
            }
        }
    }

    func stop() {
        let (tap, source, runLoop): (CFMachPort?, CFRunLoopSource?, CFRunLoop?) = withTapLock {
            let captured = (globalEventTap, globalEventTapRunLoopSource, eventTapRunLoop)
            globalEventTap = nil
            globalEventTapRunLoopSource = nil
            eventTapRunLoop = nil
            eventTapThread = nil
            return captured
        }

        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.resetTapThreadState()
            }
            if let source {
                CFRunLoopRemoveSource(runLoop, source, .commonModes)
            }
            if let tap {
                CFMachPortInvalidate(tap)
            }
            CFRunLoopStop(runLoop)
        } else {
            if let tap {
                CFMachPortInvalidate(tap)
            }
            resetTapThreadState()
        }

        if Thread.isMainThread {
            isShortcutCurrentlyPressed = false
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.isShortcutCurrentlyPressed = false
            }
        }

        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }

        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
    }

    private func installNSEventFallbackMonitors() {
        let eventMask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]

        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.handleFallbackEvent(event)
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.handleFallbackEvent(event)
            return event
        }

        if globalEventMonitor != nil || localEventMonitor != nil {
            print("[OpenClicky] Global push-to-talk: using NSEvent monitor fallback")
        } else {
            print("[OpenClicky] Global push-to-talk: failed to install NSEvent monitor fallback")
        }
    }

    func setActivationShortcutEnabled(_ enabled: Bool) {
        guard isActivationShortcutEnabled != enabled else { return }

        isActivationShortcutEnabled = enabled
        let runLoop: CFRunLoop? = withTapLock {
            tapIsActivationShortcutEnabled = enabled
            return eventTapRunLoop
        }

        guard !enabled else { return }

        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                guard let self else { return }
                let wasPressed = self.tapIsShortcutCurrentlyPressed
                self.setShortcutPressedState(false)
                if wasPressed {
                    self.publishShortcutTransition(.released)
                }
            }
            CFRunLoopWakeUp(runLoop)
            isShortcutCurrentlyPressed = false
        } else {
            let wasPressed = tapIsShortcutCurrentlyPressed
            setShortcutPressedState(false)
            if wasPressed {
                publishShortcutTransition(.released)
            }
        }
    }

    private func handleGlobalEventTap(
        eventType: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if eventType == .tapDisabledByTimeout || eventType == .tapDisabledByUserInput {
            let tap: CFMachPort? = withTapLock { globalEventTap }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            let wasShortcutPressed = tapIsShortcutCurrentlyPressed
            resetTapThreadState()
            if wasShortcutPressed {
                publishShortcutTransition(.released)
            }
            print("[OpenClicky] Global push-to-talk: event tap re-enabled after disable")
            return Unmanaged.passUnretained(event)
        }

        guard let monitoredEventType = MonitoredEventType(eventType) else {
            return Unmanaged.passUnretained(event)
        }

        let eventKeyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let shortcutTransition = BuddyPushToTalkShortcut.shortcutTransition(
            for: eventType,
            keyCode: eventKeyCode,
            modifierFlagsRawValue: event.flags.rawValue,
            wasShortcutPreviouslyPressed: tapIsShortcutCurrentlyPressed
        )
        let modifierFlags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            .intersection(.deviceIndependentFlagsMask)

        processMonitoredEvent(
            eventType: monitoredEventType,
            keyCode: eventKeyCode,
            modifierFlags: modifierFlags,
            shortcutTransition: shortcutTransition
        )

        return Unmanaged.passUnretained(event)
    }

    private func handleFallbackEvent(_ event: NSEvent) {
        guard let monitoredEventType = MonitoredEventType(event.type) else { return }

        let shortcutTransition = BuddyPushToTalkShortcut.shortcutTransition(
            for: event,
            wasShortcutPreviouslyPressed: tapIsShortcutCurrentlyPressed
        )

        processMonitoredEvent(
            eventType: monitoredEventType,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags.intersection(.deviceIndependentFlagsMask),
            shortcutTransition: shortcutTransition
        )
    }

    private func processMonitoredEvent(
        eventType: MonitoredEventType,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        shortcutTransition: BuddyPushToTalkShortcut.ShortcutTransition
    ) {
        handleEscapeKeyIfNeeded(eventType: eventType, keyCode: keyCode)

        let shortcutEnabled = withTapLock { tapIsActivationShortcutEnabled }
        guard shortcutEnabled else {
            handleStandaloneShiftTapIfNeeded(eventType: eventType, modifierFlags: modifierFlags)
            return
        }

        switch shortcutTransition {
        case .none:
            handleStandaloneShiftTapIfNeeded(eventType: eventType, modifierFlags: modifierFlags)
        case .pressed:
            setShortcutPressedState(true)
            publishShortcutTransition(.pressed)
        case .released:
            setShortcutPressedState(false)
            publishShortcutTransition(.released)
        }
    }

    private func setShortcutPressedState(_ pressed: Bool) {
        tapIsShortcutCurrentlyPressed = pressed
        if Thread.isMainThread {
            isShortcutCurrentlyPressed = pressed
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.isShortcutCurrentlyPressed = pressed
            }
        }
    }

    private func resetTapThreadState() {
        setShortcutPressedState(false)
        isEscapeCurrentlyPressed = false
        resetStandaloneShiftTapState(clearPreviousTap: true)
    }

    private func handleEscapeKeyIfNeeded(eventType: MonitoredEventType, keyCode: UInt16) {
        let escapeKeyCode: UInt16 = 53
        guard keyCode == escapeKeyCode else { return }

        switch eventType {
        case .keyDown where !isEscapeCurrentlyPressed:
            isEscapeCurrentlyPressed = true
            publishEscapeKeyPress()
        case .keyUp:
            isEscapeCurrentlyPressed = false
        default:
            break
        }
    }

    private func publishShortcutTransition(_ transition: BuddyPushToTalkShortcut.ShortcutTransition) {
        DispatchQueue.main.async { [shortcutTransitionPublisher] in
            shortcutTransitionPublisher.send(transition)
        }
    }

    private func publishShiftDoubleTap(at point: CGPoint) {
        DispatchQueue.main.async { [shiftDoubleTapPublisher] in
            shiftDoubleTapPublisher.send(point)
        }
    }

    private func publishEscapeKeyPress() {
        DispatchQueue.main.async { [escapeKeyPublisher] in
            escapeKeyPublisher.send(())
        }
    }

    private func handleStandaloneShiftTapIfNeeded(
        eventType: MonitoredEventType,
        modifierFlags: NSEvent.ModifierFlags
    ) {
        if eventType == .keyDown && isShiftCurrentlyPressed {
            // Shift was used as a real typing modifier, not as the standalone
            // double-tap shortcut. Without this guard, typing two capital
            // letters or symbols quickly can open the OpenClicky panel.
            resetStandaloneShiftTapState(clearPreviousTap: true)
            return
        }

        guard eventType == .flagsChanged else { return }

        let isShiftDown = modifierFlags.contains(.shift)
        let isShiftOnly = isShiftDown
            && !modifierFlags.contains(.option)
            && !modifierFlags.contains(.control)
            && !modifierFlags.contains(.command)

        if isShiftOnly && !isShiftCurrentlyPressed {
            isShiftCurrentlyPressed = true
            isShiftTapStandaloneCandidate = true
            currentShiftTapPressDate = Date()
            return
        }

        if isShiftCurrentlyPressed && !isShiftDown {
            defer {
                isShiftCurrentlyPressed = false
                isShiftTapStandaloneCandidate = false
                currentShiftTapPressDate = nil
            }

            guard isShiftTapStandaloneCandidate else { return }

            let now = Date()
            guard let currentShiftTapPressDate,
                  now.timeIntervalSince(currentShiftTapPressDate) <= maximumStandaloneShiftTapHoldDuration
            else {
                lastStandaloneShiftTapDate = nil
                return
            }

            if let lastStandaloneShiftTapDate,
               now.timeIntervalSince(lastStandaloneShiftTapDate) <= maximumShiftDoubleTapInterval {
                self.lastStandaloneShiftTapDate = nil
                publishShiftDoubleTap(at: NSEvent.mouseLocation)
            } else {
                lastStandaloneShiftTapDate = now
            }
            return
        }

        if isShiftCurrentlyPressed && !isShiftOnly {
            resetStandaloneShiftTapState(clearPreviousTap: true)
        }

        isShiftCurrentlyPressed = isShiftDown
    }

    private func resetStandaloneShiftTapState(clearPreviousTap: Bool) {
        isShiftCurrentlyPressed = false
        isShiftTapStandaloneCandidate = false
        currentShiftTapPressDate = nil
        if clearPreviousTap {
            lastStandaloneShiftTapDate = nil
        }
    }
}
