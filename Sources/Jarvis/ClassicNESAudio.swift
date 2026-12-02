import AVFoundation
import Foundation

/// Pulls NES audio into the system output. The emulator thread appends frames;
/// the render callback drains them.
final class ClassicNESAudio: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float]
    private var readIndex = 0
    private var writeIndex = 0
    private var stored = 0
    private let capacity: Int
    private var source: AVAudioSourceNode?

    init?(sampleRate: Double) {
        guard sampleRate > 8000, sampleRate < 192_000,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return nil }
        capacity = Int(sampleRate) * 2
        samples = [Float](repeating: 0, count: capacity)
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            self?.render(frameCount: frameCount, list: audioBufferList)
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            return nil
        }
    }

    var bufferedFrames: Int {
        lock.lock()
        defer { lock.unlock() }
        return stored / 2
    }

    func append(samples pointer: UnsafePointer<Int16>, frames: Int) {
        guard frames > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        for index in 0 ..< (frames * 2) {
            if stored == capacity {
                readIndex = (readIndex + 1) % capacity
                stored -= 1
            }
            samples[writeIndex] = Float(pointer[index]) / 32768
            writeIndex = (writeIndex + 1) % capacity
            stored += 1
        }
    }

    func stop() {
        engine.stop()
        source = nil
    }

    private func render(frameCount: AVAudioFrameCount, list: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.count >= 2,
              let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        lock.lock()
        defer { lock.unlock() }
        for index in 0 ..< Int(frameCount) {
            if stored >= 2 {
                left[index] = samples[readIndex]
                right[index] = samples[(readIndex + 1) % capacity]
                readIndex = (readIndex + 2) % capacity
                stored -= 2
            } else {
                left[index] = 0
                right[index] = 0
            }
        }
    }
}
