import AVFoundation
import Foundation

/// Reading and writing audio files (WAV, AIFF, MP3, M4A, FLAC, CAF).
public enum AudioIO {
    public static let extensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "flac", "caf", "mp4"]

    /// Expands folders (including subfolders) into a sorted list of audio files.
    public static func collectFiles(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let f as URL in en where extensions.contains(f.pathExtension.lowercased()) {
                        if seen.insert(f.standardizedFileURL.path).inserted { out.append(f) }
                    }
                }
            } else if extensions.contains(u.pathExtension.lowercased()) {
                if seen.insert(u.standardizedFileURL.path).inserted { out.append(u) }
            }
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Reads a whole file, mixed down to mono.
    public static func readMono(_ url: URL) throws -> (mono: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let fmt = file.processingFormat
        let channels = Int(fmt.channelCount)
        var mono = [Float]()
        mono.reserveCapacity(Int(max(0, file.length)))
        let chunk: AVAudioFrameCount = 1 << 18
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { throw HarvestError.buffer }
        while file.framePosition < file.length {
            do { try file.read(into: buf, frameCount: chunk) } catch { break }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let data = buf.floatChannelData else { break }
            if channels == 1 {
                mono.append(contentsOf: UnsafeBufferPointer(start: data[0], count: n))
            } else {
                let g = 1 / Float(channels)
                for i in 0..<n {
                    var s: Float = 0
                    for c in 0..<channels { s += data[c][i] }
                    mono.append(s * g)
                }
            }
        }
        return (mono, fmt.sampleRate)
    }

    /// Reads one hit (all channels) with short fades so it never clicks.
    public static func readSegment(_ url: URL, start: Int64, end: Int64,
                                   fadeIn: Double = 0.001, fadeOut: Double = 0.008) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        let n = AVAudioFrameCount(max(1, end - start))
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else { throw HarvestError.buffer }
        file.framePosition = max(0, start)
        try file.read(into: buf, frameCount: n)
        applyFades(buf, fadeIn: fadeIn, fadeOut: fadeOut)
        return buf
    }

    static func applyFades(_ buf: AVAudioPCMBuffer, fadeIn: Double, fadeOut: Double) {
        guard let data = buf.floatChannelData else { return }
        let n = Int(buf.frameLength)
        let sr = buf.format.sampleRate
        let fi = min(n / 2, Int(sr * fadeIn))
        let fo = min(n / 2, Int(sr * fadeOut))
        for c in 0..<Int(buf.format.channelCount) {
            let p = data[c]
            if fi > 0 { for i in 0..<fi { p[i] *= Float(i) / Float(fi) } }
            if fo > 0 { for i in 0..<fo { p[n - 1 - i] *= Float(i) / Float(fo) } }
        }
    }

    /// Writes a 24-bit WAV file.
    public static func writeWav(_ buf: AVAudioPCMBuffer, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: buf.format.sampleRate,
            AVNumberOfChannelsKey: buf.format.channelCount,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try? FileManager.default.removeItem(at: url)
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try f.write(from: buf)
    }

    /// Turns any text into something safe for a file name.
    public static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        return s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
    }
}
