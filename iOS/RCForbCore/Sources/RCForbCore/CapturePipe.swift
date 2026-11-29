#if os(iOS)
import Foundation
import AVFoundation

/// The audio tap copies bounded PCM and hands it to the main queue.
/// No network or encoder work occurs on the realtime thread.
final class CapturePipe {
    private let lock = NSLock()
    private var inFlight = false
    private var stopped = false
    func stop() { lock.lock(); stopped = true; lock.unlock() }
    func offer(_ buffer: AVAudioPCMBuffer, rate: Double, deliver: @escaping ([Float], Double, Double) -> Void) {
        lock.lock()
        guard !stopped, !inFlight else { lock.unlock(); return }
        inFlight = true
        lock.unlock()
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0, buffer.frameLength <= 8192 else {
            lock.lock(); inFlight = false; lock.unlock(); return
        }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        let captured = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock(); let valid = !self.stopped; self.inFlight = false; self.lock.unlock()
            if valid { deliver(samples, rate, captured) }
        }
    }
}
#endif
