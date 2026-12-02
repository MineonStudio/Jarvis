import Foundation
import GameController

/// NES buttons in libretro joypad bit order, so the mask can be handed to the core unchanged.
struct ClassicNESButtons: OptionSet, Sendable {
    let rawValue: UInt16

    static let b = ClassicNESButtons(rawValue: 1 << 0)
    static let turboB = ClassicNESButtons(rawValue: 1 << 1)
    static let select = ClassicNESButtons(rawValue: 1 << 2)
    static let start = ClassicNESButtons(rawValue: 1 << 3)
    static let up = ClassicNESButtons(rawValue: 1 << 4)
    static let down = ClassicNESButtons(rawValue: 1 << 5)
    static let left = ClassicNESButtons(rawValue: 1 << 6)
    static let right = ClassicNESButtons(rawValue: 1 << 7)
    static let a = ClassicNESButtons(rawValue: 1 << 8)
    static let turboA = ClassicNESButtons(rawValue: 1 << 9)
}

struct ClassicNESPadSnapshot: Equatable, Sendable {
    var up = false
    var down = false
    var left = false
    var right = false
    var south = false
    var east = false
    var west = false
    var north = false
    var menu = false
    var options = false
    var leftShoulder = false
    var stickX: Float = 0
    var stickY: Float = 0
}

/// One physical controller. `playerSlot` is 0 or 1 when the system already numbered it.
struct ClassicNESControllerState: Equatable, Sendable {
    var playerSlot: Int?
    var pad: ClassicNESPadSnapshot
}

enum ClassicNESKeyboard {
    // macOS virtual key codes. Arrows, WASD, X/K = A, Z/J = B, Return/Space = Start, Shift/Tab = Select.
    private static let upKeys: Set<UInt16> = [126, 13]
    private static let downKeys: Set<UInt16> = [125, 1]
    private static let leftKeys: Set<UInt16> = [123, 0]
    private static let rightKeys: Set<UInt16> = [124, 2]
    private static let aKeys: Set<UInt16> = [7, 40]
    private static let bKeys: Set<UInt16> = [6, 38]
    private static let startKeys: Set<UInt16> = [36, 76, 49]
    private static let selectKeys: Set<UInt16> = [56, 60, 48]

    static func buttons(keys: Set<UInt16>) -> ClassicNESButtons {
        var result = ClassicNESButtons()
        if !keys.isDisjoint(with: Self.upKeys) {
            result.insert(.up)
        }
        if !keys.isDisjoint(with: Self.downKeys) {
            result.insert(.down)
        }
        if !keys.isDisjoint(with: Self.leftKeys) {
            result.insert(.left)
        }
        if !keys.isDisjoint(with: Self.rightKeys) {
            result.insert(.right)
        }
        if !keys.isDisjoint(with: Self.aKeys) {
            result.insert(.a)
        }
        if !keys.isDisjoint(with: Self.bKeys) {
            result.insert(.b)
        }
        if !keys.isDisjoint(with: Self.startKeys) {
            result.insert(.start)
        }
        if !keys.isDisjoint(with: Self.selectKeys) {
            result.insert(.select)
        }
        return result
    }
}

enum ClassicNESGamepad {
    private static let stickDeadzone: Float = 0.5

    static func buttons(pad: ClassicNESPadSnapshot) -> ClassicNESButtons {
        var result = directions(pad)
        result.formUnion(faceButtons(pad))
        return result
    }

    static func buttonsByPlayer() -> [ClassicNESButtons] {
        buttonsByPlayer(controllers: GCController.controllers().compactMap(controllerState))
    }

    /// Fills two NES ports. A numbered controller keeps its port. The rest fill empty ports in order.
    static func buttonsByPlayer(controllers: [ClassicNESControllerState]) -> [ClassicNESButtons] {
        assignedPads(controllers).map { pad in
            guard let pad else { return [] }
            return buttons(pad: pad)
        }
    }

    private static func directions(_ pad: ClassicNESPadSnapshot) -> ClassicNESButtons {
        var result = ClassicNESButtons()
        if pad.up || pad.stickY > stickDeadzone {
            result.insert(.up)
        }
        if pad.down || pad.stickY < -stickDeadzone {
            result.insert(.down)
        }
        if pad.left || pad.stickX < -stickDeadzone {
            result.insert(.left)
        }
        if pad.right || pad.stickX > stickDeadzone {
            result.insert(.right)
        }
        return result
    }

    private static func faceButtons(_ pad: ClassicNESPadSnapshot) -> ClassicNESButtons {
        var result = ClassicNESButtons()
        if pad.south {
            result.insert(.a)
        }
        if pad.east {
            result.insert(.b)
        }
        if pad.north {
            result.insert(.turboA)
        }
        if pad.west {
            result.insert(.turboB)
        }
        if pad.menu {
            result.insert(.start)
        }
        if pad.options || pad.leftShoulder {
            result.insert(.select)
        }
        return result
    }

    private static func assignedPads(_ controllers: [ClassicNESControllerState]) -> [ClassicNESPadSnapshot?] {
        var slots: [ClassicNESPadSnapshot?] = Array(repeating: nil, count: 2)
        var unnumbered: [ClassicNESPadSnapshot] = []
        for controller in controllers {
            guard let slot = controller.playerSlot, slots.indices.contains(slot), slots[slot] == nil else {
                unnumbered.append(controller.pad)
                continue
            }
            slots[slot] = controller.pad
        }
        for pad in unnumbered {
            guard let slot = slots.firstIndex(where: { $0 == nil }) else { break }
            slots[slot] = pad
        }
        return slots
    }

    private static func controllerState(_ controller: GCController) -> ClassicNESControllerState? {
        guard let extended = controller.extendedGamepad else { return nil }
        return ClassicNESControllerState(playerSlot: playerSlot(controller.playerIndex), pad: snapshot(extended))
    }

    private static func playerSlot(_ index: GCControllerPlayerIndex) -> Int? {
        switch index {
        case .index1:
            return 0
        case .index2:
            return 1
        default:
            return nil
        }
    }

    private static func snapshot(_ pad: GCExtendedGamepad) -> ClassicNESPadSnapshot {
        var snapshot = ClassicNESPadSnapshot()
        snapshot.up = pad.dpad.up.isPressed
        snapshot.down = pad.dpad.down.isPressed
        snapshot.left = pad.dpad.left.isPressed
        snapshot.right = pad.dpad.right.isPressed
        snapshot.south = pad.buttonA.isPressed
        snapshot.east = pad.buttonB.isPressed
        snapshot.west = pad.buttonX.isPressed
        snapshot.north = pad.buttonY.isPressed
        snapshot.menu = pad.buttonMenu.isPressed
        snapshot.options = pad.buttonOptions?.isPressed == true
        snapshot.leftShoulder = pad.leftShoulder.isPressed
        snapshot.stickX = pad.leftThumbstick.xAxis.value
        snapshot.stickY = pad.leftThumbstick.yAxis.value
        return snapshot
    }
}
