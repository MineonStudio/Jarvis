import Foundation

struct ClassicNESPresentedFrame: Sendable {
    var pixels: Data
    var width: Int
    var height: Int
    var generation: Int
}

/// Runs one NES game off the main thread and publishes frames, audio, and save RAM.
final class ClassicNESEngine: @unchecked Sendable {
    let game: ClassicNESGame
    private let control = NSLock()
    private var running = false
    private var stopRequested = false
    private var paused = false
    private var keyboard = ClassicNESButtons()
    private var presented: ClassicNESPresentedFrame?
    private var failure: String?
    private var generation = 0
    private var finished = DispatchSemaphore(value: 0)
    private let audioLock = NSLock()
    private var audio: ClassicNESAudio?
    private let targetBufferedFrames = 4096

    init(game: ClassicNESGame) {
        self.game = game
    }

    func start() {
        control.lock()
        if running {
            control.unlock()
            return
        }
        running = true
        stopRequested = false
        control.unlock()
        finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            self.run()
            self.finished.signal()
        }
    }

    func stop() {
        control.lock()
        let wasRunning = running
        stopRequested = true
        control.unlock()
        guard wasRunning else { return }
        finished.wait()
        control.lock()
        running = false
        control.unlock()
        audioLock.lock()
        let output = audio
        audio = nil
        audioLock.unlock()
        output?.stop()
    }

    func setPaused(_ paused: Bool) {
        control.lock()
        self.paused = paused
        control.unlock()
    }

    func setKeyboard(_ buttons: ClassicNESButtons) {
        control.lock()
        keyboard = buttons
        control.unlock()
    }

    func copyFrame() -> ClassicNESPresentedFrame? {
        control.lock()
        defer { control.unlock() }
        return presented
    }

    func failureMessage() -> String? {
        control.lock()
        defer { control.unlock() }
        return failure
    }

    private func run() {
        guard let romURL = ClassicNESLibrary.romURL(for: game) else {
            setFailure("没有找到「\(game.name)」的游戏文件。")
            return
        }
        let saveURL = ClassicNESLibrary.saveURL(for: game)
        let directory = saveURL.deletingLastPathComponent().path
        guard ClassicNESCore.load(path: romURL.path, saveDirectory: directory) == 0 else {
            setFailure("「\(game.name)」暂时打不开。")
            return
        }
        if let data = try? Data(contentsOf: saveURL) {
            _ = ClassicNESCore.restoreSaveRAM(data)
        }
        let rate = ClassicNESCore.sampleRate()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.shouldStop() else { return }
            self.installAudio(sampleRate: rate)
        }
        waitForAudio()
        while !shouldStop() {
            if shouldPause() {
                Thread.sleep(forTimeInterval: 0.02)
                continue
            }
            if audioOutput() == nil || bufferedFrames() >= targetBufferedFrames {
                paceWithoutAudio()
                continue
            }
            stepFrame()
        }
        persistSave(to: saveURL)
        ClassicNESCore.unload()
    }

    private func waitForAudio() {
        let deadline = Date().addingTimeInterval(1)
        while audioOutput() == nil, !shouldStop(), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    private func installAudio(sampleRate: Double) {
        let output = ClassicNESAudio(sampleRate: sampleRate)
        audioLock.lock()
        audio = output
        audioLock.unlock()
    }

    private func audioOutput() -> ClassicNESAudio? {
        audioLock.lock()
        defer { audioLock.unlock() }
        return audio
    }

    private func bufferedFrames() -> Int {
        audioOutput()?.bufferedFrames ?? 0
    }

    private func paceWithoutAudio() {
        guard audioOutput() == nil else {
            Thread.sleep(forTimeInterval: 0.002)
            return
        }
        stepFrame()
        Thread.sleep(forTimeInterval: 1.0 / 60.0)
    }

    private func stepFrame() {
        let players = playerButtons()
        ClassicNESCore.setButtons(players.first, player: 0)
        ClassicNESCore.setButtons(players.second, player: 1)
        ClassicNESCore.runFrame()
        publishFrame()
        appendAudio()
    }

    private func appendAudio() {
        guard let output = audioOutput() else { return }
        ClassicNESCore.withAudio { pointer, frames in
            output.append(samples: pointer, frames: frames)
        }
    }

    private func publishFrame() {
        guard let frame = ClassicNESCore.framebuffer() else { return }
        control.lock()
        generation += 1
        presented = ClassicNESPresentedFrame(
            pixels: frame.pixels, width: frame.width, height: frame.height, generation: generation
        )
        control.unlock()
    }

    private func persistSave(to url: URL) {
        guard let data = ClassicNESCore.saveRAM() else { return }
        JarvisProtectedStorage.prepareDirectory(url.deletingLastPathComponent())
        try? JarvisProtectedStorage.write(data, to: url)
    }

    private func playerButtons() -> (first: ClassicNESButtons, second: ClassicNESButtons) {
        control.lock()
        let keys = keyboard
        control.unlock()
        let pads = ClassicNESGamepad.buttonsByPlayer()
        return (keys.union(pads[0]), pads[1])
    }

    private func shouldStop() -> Bool {
        control.lock()
        defer { control.unlock() }
        return stopRequested
    }

    private func shouldPause() -> Bool {
        control.lock()
        defer { control.unlock() }
        return paused
    }

    private func setFailure(_ message: String) {
        control.lock()
        failure = message
        control.unlock()
    }
}
