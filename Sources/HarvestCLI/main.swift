// Test runner used by the automatic build.
// Usage: HarvestCLI <audio file> [truth.json] [minimum correct] [export folder]
import AVFoundation
import Foundation
import HarvestCore

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("usage: HarvestCLI <audio> [truth.json] [minCorrect] [exportDir]")
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
let settings = HarvestSettings()
let t0 = Date()
let analysis = try Analyzer.analyze(url: url, settings: settings)
print("Scanned \(url.lastPathComponent) " + String(format: "(%.1f s) in %.2f s", analysis.duration, Date().timeIntervalSince(t0)))

struct Truth: Decodable { let label: String; let start: Double; let len: Double }
var truth: [Truth] = []
if args.count >= 3, let data = try? Data(contentsOf: URL(fileURLWithPath: args[2])) {
    truth = (try? JSONDecoder().decode([Truth].self, from: data)) ?? []
}

var correct = 0
for h in analysis.hits {
    let match = truth.first { abs($0.start - h.startSeconds) < 0.03 }
    let label = match?.label ?? "??"
    if label == h.group.rawValue { correct += 1 }
    let f = h.features
    let pad = { (s: String) in s.padding(toLength: 6, withPad: " ", startingAt: 0) }
    print(String(format: "%7.2f %5.2fs ", h.startSeconds, h.duration) + pad(label) + " -> " + pad(h.group.rawValue) +
          String(format: " cen=%.0f flat=%.4f low=%.3f high=%.3f harm=%.2f pitch=%.0f pv=%.2f",
                 f.centroid, f.flatness, f.low, f.high, f.harmonicity, f.pitch, f.pitchVariation))
}
let stacks = Stacker.stack(analysis.hits, tightness: 0.5)
print("\(analysis.hits.count) hits, \(stacks.count) stacks, \(correct) of \(truth.count) sorted as expected")
for g in HitGroup.allCases {
    let s = stacks.filter { $0.group == g }
    print("  \(g.title): \(s.count) stacks, sizes \(s.map { $0.members.count })")
}

// Skip-first check: nothing may start before 10 s.
var skipSettings = settings
skipSettings.skipFirst = 10
let skipped = try Analyzer.analyze(url: url, settings: skipSettings)
let early = skipped.hits.filter { $0.startSeconds < 10 }.count
print("Skip first 10 s: \(skipped.hits.count) hits, \(early) before 10 s")

// Export check: write the best of each stack and read it back.
if args.count >= 5 {
    let dir = URL(fileURLWithPath: args[4])
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for s in stacks {
        let h = analysis.hits[s.lead]
        let buf = try AudioIO.readSegment(h.sourceURL, start: h.start, end: h.end)
        let name = "\(s.group.fileWord) \(String(format: "%02d", s.number)) \(url.deletingPathExtension().lastPathComponent).wav"
        let out = dir.appendingPathComponent(s.group.folderName).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AudioIO.writeWav(buf, to: out)
        let back = try AVAudioFile(forReading: out)
        if back.length != Int64(buf.frameLength) {
            print("Export length mismatch for \(name)")
            exit(1)
        }
    }
    print("Exported \(stacks.count) files to \(dir.path)")
}

if args.count >= 4, let minCorrect = Int(args[3]) {
    if correct < minCorrect || early > 0 {
        print("FAIL: expected at least \(minCorrect) correct and no hits before 10 s")
        exit(1)
    }
    print("PASS")
}
