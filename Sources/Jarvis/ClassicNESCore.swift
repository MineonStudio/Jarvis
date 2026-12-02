import Foundation
import JarvisNESHost

enum ClassicNESCore {
    static func load(path: String, saveDirectory: String) -> Int32 {
        path.withCString { pathPointer in
            saveDirectory.withCString { directory in
                jarvis_nes_load(pathPointer, directory)
            }
        }
    }

    static func unload() {
        jarvis_nes_unload()
    }

    static func setButtons(_ buttons: ClassicNESButtons, player: UInt32 = 0) {
        jarvis_nes_set_player_buttons(player, buttons.rawValue)
    }

    static func runFrame() {
        jarvis_nes_run_frame()
    }

    static func sampleRate() -> Double {
        jarvis_nes_sample_rate()
    }

    static func framebuffer() -> (pixels: Data, width: Int, height: Int)? {
        var width: Int32 = 0
        var height: Int32 = 0
        guard let pointer = jarvis_nes_framebuffer(&width, &height), width > 0, height > 0 else { return nil }
        let count = Int(width) * Int(height) * 4
        return (Data(bytes: UnsafeRawPointer(pointer), count: count), Int(width), Int(height))
    }

    static func withAudio(_ body: (UnsafePointer<Int16>, Int) -> Void) {
        var frames: Int32 = 0
        guard let pointer = jarvis_nes_audio(&frames), frames > 0 else { return }
        body(pointer, Int(frames))
    }

    static func saveRAM() -> Data? {
        var size = 0
        guard let pointer = jarvis_nes_save_ram(&size), size > 0 else { return nil }
        return Data(bytes: pointer, count: size)
    }

    static func restoreSaveRAM(_ data: Data) -> Bool {
        var size = 0
        guard let pointer = jarvis_nes_save_ram(&size), size == data.count, size > 0 else { return false }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            pointer.update(from: base.assumingMemoryBound(to: UInt8.self), count: size)
        }
        return true
    }
}
