import AppKit

struct DesktopSpace: Identifiable, Equatable {
    let id: String
    let number: Int
    let display: DesktopDisplay
    let slot: Int
    let slotCount: Int

    var title: String {
        "桌面 \(number)"
    }
}

struct DesktopDisplay: Equatable {
    let uuid: String
    let bounds: CGRect
}

enum DesktopSpaceSystem {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private typealias Callback = @convention(c) (UInt32, UnsafeRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private typealias ChangeSubscription = @convention(c) (Int32, Callback, UInt32, UnsafeMutableRawPointer?) -> Int32

    private struct SkyLight: Sendable {
        let connection: Connection
        let read: CopyDisplays
        let subscribe: ChangeSubscription?
        let unsubscribe: ChangeSubscription?

        init?() {
            guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
                  let main = dlsym(library, "SLSMainConnectionID"),
                  let copy = dlsym(library, "SLSCopyManagedDisplaySpaces")
            else { return nil }
            connection = unsafeBitCast(main, to: Connection.self)
            read = unsafeBitCast(copy, to: CopyDisplays.self)
            subscribe = dlsym(library, "SLSRegisterConnectionNotifyProc").map {
                unsafeBitCast($0, to: ChangeSubscription.self)
            }
            unsubscribe = dlsym(library, "SLSRemoveConnectionNotifyProc").map {
                unsafeBitCast($0, to: ChangeSubscription.self)
            }
        }
    }

    private static let system = SkyLight()
    // WindowManager signals transitions in both directions (1508). Older systems
    // can signal entry only (1204). Neither event proves that the space bar is open.
    @MainActor private static var listeners: [UUID: @MainActor () -> Void] = [:]
    @MainActor private static var subscriptions: [UInt32] = []
    private static let transition: Callback = { _, _, _, _, _ in
        DispatchQueue.main.async {
            for notify in listeners.values {
                notify()
            }
        }
    }

    @MainActor
    static func observeMissionControl(_ notify: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)? {
        guard let system, let subscribe = system.subscribe, let unsubscribe = system.unsubscribe else { return nil }
        let connection = system.connection()
        guard connection != 0 else { return nil }
        if listeners.isEmpty {
            subscriptions = [1508, 1204].filter { subscribe(connection, transition, $0, nil) == 0 }
        }
        guard !subscriptions.isEmpty else { return nil }
        let id = UUID()
        listeners[id] = notify
        return {
            guard listeners.removeValue(forKey: id) != nil, listeners.isEmpty else { return }
            for event in subscriptions {
                _ = unsubscribe(connection, transition, event, nil)
            }
            subscriptions.removeAll()
        }
    }

    @MainActor
    static func spaces() -> [DesktopSpace] {
        guard let system, let raw = system.read(system.connection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        let displays = NSScreen.screens.compactMap { screen -> DesktopDisplay? in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            return DesktopDisplay(
                uuid: CFUUIDCreateString(nil, uuid) as String,
                bounds: CGDisplayBounds(id)
            )
        }
        return decode(raw, displays: displays)
    }

    static func decode(_ raw: [[String: Any]], displays: [DesktopDisplay]) -> [DesktopSpace] {
        var result: [DesktopSpace] = []
        var seen = Set<String>()
        for display in displays {
            guard let data = raw.first(where: {
                let id = $0["Display Identifier"] as? String
                return id == display.uuid || (display.bounds.origin == .zero && id == "Main")
            }), let slots = data["Spaces"] as? [[String: Any]] else { continue }

            // Keep the original indices for Mission Control, including fullscreen apps.
            for (index, item) in slots.enumerated() where item["type"] as? Int == 0 {
                guard let uuid = item["uuid"] as? String, seen.insert(uuid).inserted else { return [] }
                result.append(DesktopSpace(
                    id: uuid, number: result.count + 1,
                    display: display, slot: index, slotCount: slots.count
                ))
            }
        }
        return result
    }
}
