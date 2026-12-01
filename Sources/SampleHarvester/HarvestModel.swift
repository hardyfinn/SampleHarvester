import AppKit
import AVFoundation
import HarvestCore
import SwiftUI
import UniformTypeIdentifiers

/// Lets the background scan know the Stop button was pressed.
final class CancelFlag: @unchecked Sendable {
    var cancelled = false
    /// Set by Clear: the scan's results are thrown away.
    var discard = false
}

/// Everything the window shows, and every action it can take.
final class HarvestModel: ObservableObject {
    // Sources the user dropped or chose (files and folders).
    @Published var sources: [URL] = []
    // One entry per scanned audio file.
    @Published var analyses: [SourceAnalysis] = []
    @Published var hits: [Hit] = []
    @Published var stacks: [HitStack] = []

    @Published var settings = HarvestSettings()
    @Published var tightness: Double = 0.5 { didSet { restack() } }
    @Published var filter: HitGroup? = nil
    @Published var selectedStackID: UUID?
    @Published var selectedHit: Int?
    @Published var timelineFile: Int = 0
    @Published var starred: Set<UUID> = []
    @Published var openStackID: UUID?

    @Published var status = "Drop folders or files on the window, then press Harvest."
    @Published var isBusy = false
    @Published var progress: Double = 0

    private var preferred: Set<UUID> = []
    private var cancelFlag = CancelFlag()
    private var keyMonitor: Any?
    let player = HitPlayer()

    // MARK: Sources

    func addSources(_ urls: [URL]) {
        for u in urls where !sources.contains(u) { sources.append(u) }
    }

    func removeSource(at i: Int) {
        guard sources.indices.contains(i) else { return }
        sources.remove(at: i)
    }

    /// Empties the session: sources, results, stars. Nothing on disk is touched
    /// except the app's own temporary drag files.
    func clearAll() {
        if isBusy { cancelFlag.cancelled = true; cancelFlag.discard = true }
        isBusy = false
        progress = 0
        player.stop()
        player.clearCache()
        sources = []
        analyses = []
        hits = []
        stacks = []
        starred = []
        preferred = []
        selectedHit = nil
        selectedStackID = nil
        openStackID = nil
        timelineFile = 0
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SampleHarvester", isDirectory: true)
        try? FileManager.default.removeItem(at: tmp)
        status = "Cleared. Drop folders or files on the window, then press Harvest."
    }

    /// Removes one scanned file and its hits from the session (the file itself is untouched).
    func removeAnalysis(at i: Int) {
        guard analyses.indices.contains(i), !isBusy else { return }
        let url = analyses[i].url
        analyses.remove(at: i)
        for k in analyses.indices {
            analyses[k].hits = analyses[k].hits.map { var h = $0; h.sourceIndex = k; return h }
        }
        sources.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        hits = analyses.flatMap { $0.hits }
        let ids = Set(hits.map { $0.id })
        starred = starred.intersection(ids)
        preferred = preferred.intersection(ids)
        player.stop()
        selectedHit = nil
        selectedStackID = nil
        openStackID = nil
        if timelineFile >= analyses.count || timelineFile == i {
            timelineFile = analyses.firstIndex(where: { !$0.hits.isEmpty }) ?? 0
        } else if timelineFile > i {
            timelineFile -= 1
        }
        restack()
        status = "Removed \(url.lastPathComponent) · \(hits.count) hits in \(stacks.count) stacks left"
        if let first = visibleStacks.first { select(first, play: false) }
    }

    func chooseSources() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK { addSources(panel.urls) }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var any = false
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            any = true
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { [weak self] in self?.addSources([url]) }
            }
        }
        return any
    }

    // MARK: Harvesting

    func harvestOrStop() {
        if isBusy { cancelFlag.cancelled = true; return }
        let files = AudioIO.collectFiles(sources)
        guard !files.isEmpty else {
            status = "No audio files found. Drop WAV, AIFF, MP3, M4A or FLAC files or folders first."
            return
        }
        let s = settings
        let flag = CancelFlag()
        cancelFlag = flag
        isBusy = true
        progress = 0
        player.clearCache()
        Task.detached(priority: .userInitiated) { [weak self] in
            var results: [SourceAnalysis] = []
            var failed = 0
            for (i, f) in files.enumerated() {
                if flag.cancelled { break }
                await MainActor.run {
                    self?.status = "Scanning \(i + 1) of \(files.count): \(f.lastPathComponent)"
                    self?.progress = Double(i) / Double(files.count)
                }
                do {
                    var a = try Analyzer.analyze(url: f, settings: s, sourceIndex: results.count)
                    a.hits = a.hits.map { var h = $0; h.sourceIndex = results.count; return h }
                    results.append(a)
                } catch {
                    failed += 1
                }
            }
            let stopped = flag.cancelled
            await MainActor.run {
                guard let self, !flag.discard else { return }
                self.finish(results, scanned: files.count, failed: failed, stopped: stopped)
            }
        }
    }

    private func finish(_ results: [SourceAnalysis], scanned: Int, failed: Int, stopped: Bool) {
        analyses = results
        hits = results.flatMap { $0.hits }
        starred = []
        preferred = []
        selectedHit = nil
        selectedStackID = nil
        timelineFile = results.firstIndex(where: { !$0.hits.isEmpty }) ?? 0
        restack()
        isBusy = false
        progress = 1
        var msg = stopped ? "Stopped. " : ""
        msg += "Scanned \(results.count) file\(results.count == 1 ? "" : "s") · found \(hits.count) hits in \(stacks.count) stacks"
        if failed > 0 { msg += " · \(failed) file\(failed == 1 ? "" : "s") could not be read" }
        if hits.isEmpty { msg += ". Nothing ends in silence: try a higher silence level or a shorter clean tail." }
        status = msg
        if let first = visibleStacks.first { select(first, play: false) }
    }

    func restack() {
        stacks = Stacker.stack(hits, tightness: tightness, preferred: preferred)
        if let id = selectedStackID, !stacks.contains(where: { $0.id == id }) {
            // The selected hit may now live inside another stack.
            if let h = selectedHit, let s = stacks.first(where: { $0.members.contains(h) }) {
                selectedStackID = s.id
            } else {
                selectedStackID = nil
            }
        }
    }

    // MARK: Browsing

    var visibleStacks: [HitStack] {
        guard let f = filter else { return stacks }
        return stacks.filter { $0.group == f }
    }

    func count(_ g: HitGroup?) -> Int {
        guard let g else { return hits.count }
        return hits.filter { $0.group == g }.count
    }

    var selectedStack: HitStack? { stacks.first { $0.id == selectedStackID } }

    func select(_ s: HitStack, play: Bool) {
        guard hits.indices.contains(s.lead) else { return }
        selectedStackID = s.id
        selectedHit = s.lead
        timelineFile = hits[s.lead].sourceIndex
        if play { player.play(hits[s.lead]) }
    }

    func playHit(_ i: Int) {
        guard hits.indices.contains(i) else { return }
        selectedHit = i
        if let s = stacks.first(where: { $0.members.contains(i) }) { selectedStackID = s.id }
        timelineFile = hits[i].sourceIndex
        player.play(hits[i])
    }

    func playSelected() {
        if let h = selectedHit, hits.indices.contains(h) { player.play(hits[h]) } else if let s = visibleStacks.first { select(s, play: true) }
    }

    func step(_ delta: Int) {
        let list = visibleStacks
        guard !list.isEmpty else { return }
        let cur = list.firstIndex { $0.id == selectedStackID } ?? (delta > 0 ? -1 : list.count)
        let next = min(max(cur + delta, 0), list.count - 1)
        select(list[next], play: true)
    }

    func toggleStar(_ i: Int? = nil) {
        guard let i = i ?? selectedHit, hits.indices.contains(i) else { return }
        let id = hits[i].id
        if starred.contains(id) { starred.remove(id) } else { starred.insert(id) }
    }

    func isStarred(_ i: Int) -> Bool { hits.indices.contains(i) && starred.contains(hits[i].id) }

    /// Makes a hit the one shown on its pad.
    func makeBest(_ i: Int) {
        guard hits.indices.contains(i) else { return }
        if let s = stacks.first(where: { $0.members.contains(i) }) {
            for m in s.members { preferred.remove(hits[m].id) }
        }
        preferred.insert(hits[i].id)
        selectedHit = i
        restack()
        if let s = stacks.first(where: { $0.members.contains(i) }) { selectedStackID = s.id; openStackID = nil }
    }

    /// Re-files a whole stack into another group.
    func move(_ s: HitStack, to g: HitGroup) {
        for m in s.members where hits.indices.contains(m) { hits[m].group = g }
        restack()
        if let ns = stacks.first(where: { $0.members.contains(s.lead) }) { selectedStackID = ns.id }
    }

    // MARK: Keyboard

    /// Window closing: stop any scan (its results are dropped), stop sound, stop listening for keys.
    func windowClosed() {
        cancelFlag.cancelled = true
        cancelFlag.discard = true
        player.stop()
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.modifierFlags.contains(.command) { return e }
            switch e.keyCode {
            case 49: self.playSelected(); return nil                 // space
            case 124, 125: self.step(1); return nil                  // right, down
            case 123, 126: self.step(-1); return nil                 // left, up
            case 36: if let s = self.selectedStack, s.members.count > 1 { self.openStackID = s.id }; return nil  // return
            default: break
            }
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "s": self.toggleStar(); return nil
            case "n": self.step(1); return nil
            case "p": self.step(-1); return nil
            case "0": self.filter = nil; return nil
            case let c? where Int(c).map({ (1...6).contains($0) }) == true:
                self.filter = HitGroup.allCases[Int(c)! - 1]
                if let f = self.visibleStacks.first { self.select(f, play: false) }
                return nil
            default: return e
            }
        }
    }

    // MARK: Files out

    func sourceName(_ h: Hit) -> String { AudioIO.safeName(h.sourceURL.deletingPathExtension().lastPathComponent) }

    /// e.g. "kick 03 Jam 2026-11-20.wav", or "kick 03-2 ..." for other takes in the stack.
    func fileName(for i: Int) -> String {
        let h = hits[i]
        guard let s = stacks.first(where: { $0.members.contains(i) }) else {
            return "\(h.group.fileWord) \(sourceName(h)).wav"
        }
        let rank = s.members.firstIndex(of: i) ?? 0
        let num = String(format: "%02d", s.number) + (rank > 0 ? "-\(rank + 1)" : "")
        return "\(h.group.fileWord) \(num) \(sourceName(h)).wav"
    }

    /// Writes a hit to a temporary file so it can be dragged into Ableton or Finder.
    func dragProvider(_ i: Int) -> NSItemProvider {
        guard hits.indices.contains(i) else { return NSItemProvider() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SampleHarvester", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(for: i))
        do {
            let h = hits[i]
            let buf = try AudioIO.readSegment(h.sourceURL, start: h.start, end: h.end)
            try AudioIO.writeWav(buf, to: url)
        } catch {
            return NSItemProvider()
        }
        return NSItemProvider(object: url as NSURL)
    }

    func export(onlyStarred: Bool) {
        var items: [Int] = []
        for s in stacks {
            let valid = s.members.filter { hits.indices.contains($0) }
            if onlyStarred { items += valid.filter { starred.contains(hits[$0].id) } } else if let first = valid.first { items.append(first) }
        }
        guard !items.isEmpty else {
            status = onlyStarred ? "Nothing starred yet. Press S on a pad to star it." : "Nothing to export yet."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder. Hits go into Kick, Snare-Clap, Hat-Metal, Perc, Tonal and Vocal folders inside it."
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        var written = 0, failed = 0
        for i in items {
            let h = hits[i]
            let folder = dir.appendingPathComponent(h.group.folderName, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let buf = try AudioIO.readSegment(h.sourceURL, start: h.start, end: h.end)
                try AudioIO.writeWav(buf, to: folder.appendingPathComponent(fileName(for: i)))
                written += 1
            } catch {
                failed += 1
            }
        }
        status = "Exported \(written) file\(written == 1 ? "" : "s") to \(dir.lastPathComponent)" + (failed > 0 ? " · \(failed) failed" : "")
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }
}

/// Plays hits through the Mac's output.
final class HitPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var cache: [UUID: AVAudioPCMBuffer] = [:]

    init() { engine.attach(node) }

    func clearCache() { cache = [:] }

    func stop() { node.stop() }

    func play(_ h: Hit) {
        let buf: AVAudioPCMBuffer
        if let b = cache[h.id] { buf = b } else {
            guard let b = try? AudioIO.readSegment(h.sourceURL, start: h.start, end: h.end) else { return }
            cache[h.id] = b
            buf = b
        }
        if format == nil || format! != buf.format {
            engine.stop()
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: buf.format)
            format = buf.format
        }
        if !engine.isRunning { try? engine.start() }
        node.stop()
        node.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        node.play()
    }
}
