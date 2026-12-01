import AppKit
import HarvestCore
import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    static let bg = Color(red: 0.114, green: 0.114, blue: 0.129)
    static let panel = Color(red: 0.137, green: 0.137, blue: 0.157)
    static let chip = Color(red: 0.173, green: 0.173, blue: 0.196)
    static let accent = Color(red: 0.941, green: 0.698, blue: 0.290)
    static let dim = Color(red: 0.54, green: 0.54, blue: 0.58)

    static func color(_ g: HitGroup) -> Color {
        switch g {
        case .kick: return Color(red: 0.48, green: 0.23, blue: 0.18)
        case .snare: return Color(red: 0.18, green: 0.35, blue: 0.48)
        case .hat: return Color(red: 0.35, green: 0.42, blue: 0.18)
        case .perc: return Color(red: 0.42, green: 0.18, blue: 0.48)
        case .tonal: return Color(red: 0.18, green: 0.48, blue: 0.42)
        case .vocal: return Color(red: 0.48, green: 0.42, blue: 0.18)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 250)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                WaveTimeline()
                GroupChips()
                PadGrid()
                Footer()
            }
            .padding(14)
        }
        .frame(minWidth: 1000, minHeight: 680)
        .background(Theme.bg)
        .onDrop(of: [.fileURL], isTargeted: nil) { model.handleDrop($0) }
        .onAppear { model.installKeys() }
        .onDisappear { model.windowClosed() }
    }
}

// MARK: - Left side

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1).foregroundColor(Theme.dim)
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionTitle(text: "Sources")
                    Spacer()
                    if !model.sources.isEmpty || !model.analyses.isEmpty {
                        Button { model.clearAll() } label: {
                            Label("Clear all", systemImage: "trash").font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.accent)
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .help("Remove all sources, hits and stars from this session (⇧⌘⌫). Your files are not touched.")
                    }
                }
                Button { model.chooseSources() } label: {
                    VStack(spacing: 2) {
                        Text("Drop folders or files here").font(.system(size: 12))
                        Text("or click to choose…").font(.system(size: 11)).foregroundColor(Theme.dim)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5])).foregroundColor(Theme.dim))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ForEach(Array(model.sources.enumerated()), id: \.offset) { i, url in
                    HStack {
                        Image(systemName: url.hasDirectoryPath ? "folder" : "waveform").foregroundColor(Theme.dim)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { model.removeSource(at: i) } label: { Image(systemName: "xmark").foregroundColor(Theme.dim) }
                            .buttonStyle(.plain)
                    }
                    .font(.system(size: 12))
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.chip))
                }

                if !model.analyses.isEmpty && model.analyses.contains(where: { !$0.hits.isEmpty }) {
                    SectionTitle(text: "Files with hits").padding(.top, 6)
                    ForEach(Array(model.analyses.enumerated()), id: \.offset) { i, a in
                        if !a.hits.isEmpty {
                            Button { model.timelineFile = i } label: {
                                HStack {
                                    Text(a.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("\(a.hits.count)").foregroundColor(Theme.dim)
                                    Button { model.removeAnalysis(at: i) } label: {
                                        Image(systemName: "xmark").foregroundColor(Theme.dim)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove this file's hits from the session")
                                }
                                .font(.system(size: 11))
                                .padding(5)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.chip))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(model.timelineFile == i ? Theme.accent : .clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                SectionTitle(text: "Settings").padding(.top, 8)
                SettingSlider(title: "Longest hit", value: $model.settings.maxLength, range: 0.1...3.0,
                              text: String(format: "%.1f s", model.settings.maxLength))
                SettingSlider(title: "Silence level", value: $model.settings.silenceDb, range: -80 ... -30,
                              text: String(format: "%.0f dB", model.settings.silenceDb))
                SettingSlider(title: "Clean tail", value: $model.settings.tail, range: 0.02...0.5,
                              text: String(format: "%.0f ms", model.settings.tail * 1000))
                SettingSlider(title: "Skip first", value: $model.settings.skipFirst, range: 0...60, step: 1,
                              text: model.settings.skipFirst < 0.5 ? "off" : String(format: "%.0f s", model.settings.skipFirst))
                SettingSlider(title: "Stack similar", value: $model.tightness, range: 0...1,
                              text: model.tightness < 0.34 ? "Loose" : (model.tightness < 0.67 ? "Medium" : "Tight"))

                Button { model.harvestOrStop() } label: {
                    Text(model.isBusy ? "Stop" : "Harvest")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.bg)
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("h", modifiers: .command)
                .padding(.top, 6)

                if model.isBusy { ProgressView(value: model.progress).tint(Theme.accent) }
                Text(model.status).font(.system(size: 11)).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .background(Theme.panel)
    }
}

struct SettingSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.accent)
            }
            if let step {
                Slider(value: $value, in: range, step: step).controlSize(.small).tint(Theme.accent)
            } else {
                Slider(value: $value, in: range).controlSize(.small).tint(Theme.accent)
            }
        }
    }
}

// MARK: - Timeline

struct WaveTimeline: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        let a = model.analyses.indices.contains(model.timelineFile) ? model.analyses[model.timelineFile] : nil
        VStack(alignment: .leading, spacing: 6) {
            Text(header(a)).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.dim).lineLimit(1)
            GeometryReader { geo in
                Canvas { ctx, size in
                    guard let a, a.duration > 0 else { return }
                    var wave = Path()
                    let n = a.peaks.count
                    for (i, p) in a.peaks.enumerated() {
                        let x = size.width * CGFloat(i) / CGFloat(max(n - 1, 1))
                        let h = max(0.5, CGFloat(p) * size.height * 0.47)
                        wave.move(to: CGPoint(x: x, y: size.height / 2 - h))
                        wave.addLine(to: CGPoint(x: x, y: size.height / 2 + h))
                    }
                    ctx.stroke(wave, with: .color(Color.gray.opacity(0.7)), lineWidth: 1)
                    for (idx, h) in model.hits.enumerated() where h.sourceIndex == model.timelineFile {
                        let x0 = size.width * CGFloat(h.startSeconds / a.duration)
                        let w = max(3, size.width * CGFloat(h.duration / a.duration))
                        let rect = CGRect(x: x0, y: 0, width: w, height: size.height)
                        let c = Theme.color(h.group)
                        ctx.fill(Path(rect), with: .color(c.opacity(0.45)))
                        ctx.fill(Path(CGRect(x: x0, y: 0, width: 2, height: size.height)), with: .color(c))
                        if idx == model.selectedHit {
                            ctx.stroke(Path(rect), with: .color(Theme.accent), lineWidth: 2)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { loc in
                    tap(at: loc.x, width: geo.size.width, analysis: a)
                }
            }
            .frame(height: 110)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.panel))
    }

    func header(_ a: SourceAnalysis?) -> String {
        guard let a else { return "Waveform appears here after Harvest. Click a coloured marker to hear that hit." }
        let mins = Int(a.duration) / 60, secs = Int(a.duration) % 60
        return "\(a.url.lastPathComponent) · \(mins):" + String(format: "%02d", secs) + " · \(a.hits.count) hits · click a marker to hear it"
    }

    func tap(at x: CGFloat, width: CGFloat, analysis a: SourceAnalysis?) {
        guard let a, a.duration > 0, width > 0 else { return }
        let t = Double(x / width) * a.duration
        let slop = Double(4 / width) * a.duration
        var best: Int?
        var bestD = Double.infinity
        for (i, h) in model.hits.enumerated() where h.sourceIndex == model.timelineFile {
            let d: Double
            if t >= h.startSeconds - slop && t <= h.startSeconds + h.duration + slop { d = 0 } else {
                d = min(abs(t - h.startSeconds), abs(t - h.startSeconds - h.duration))
            }
            if d < bestD { bestD = d; best = i }
        }
        if let best, bestD < Double(12 / width) * a.duration { model.playHit(best) }
    }
}

// MARK: - Group filter

struct GroupChips: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        HStack(spacing: 6) {
            chip(nil, "All", key: "0")
            ForEach(Array(HitGroup.allCases.enumerated()), id: \.offset) { i, g in chip(g, g.title, key: "\(i + 1)") }
            Spacer()
        }
    }

    func chip(_ g: HitGroup?, _ title: String, key: String) -> some View {
        let on = model.filter == g
        return Button {
            model.filter = g
            if let f = model.visibleStacks.first { model.select(f, play: false) }
        } label: {
            HStack(spacing: 4) {
                if let g { Circle().fill(Theme.color(g)).frame(width: 8, height: 8) }
                Text("\(title) \(model.count(g))").font(.system(size: 12, weight: on ? .bold : .regular))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundColor(on ? Theme.bg : .primary)
            .background(Capsule().fill(on ? Theme.accent : Theme.chip))
        }
        .buttonStyle(.plain)
        .help("Key \(key)")
    }
}

// MARK: - Pads

struct ThumbShape: Shape {
    let values: [Float]
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = values.count
        guard n > 1 else { return p }
        for (i, v) in values.enumerated() {
            let x = r.minX + r.width * CGFloat(i) / CGFloat(n - 1)
            let h = max(0.5, CGFloat(v) * r.height / 2)
            p.move(to: CGPoint(x: x, y: r.midY - h))
            p.addLine(to: CGPoint(x: x, y: r.midY + h))
        }
        return p
    }
}

struct PadGrid: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.stacks.isEmpty {
                    Text(model.isBusy ? "Listening…" : "Pads appear here. Each pad is the best hit from a set of near-identical ones.")
                        .foregroundColor(Theme.dim).frame(maxWidth: .infinity).padding(.top, 60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(model.visibleStacks) { s in
                        PadView(stack: s).id(s.id)
                    }
                }
                .padding(3)
            }
            .onReceive(model.$selectedStackID) { id in
                // Scroll on the next run-loop turn, once the grid has caught up with the new pads.
                guard let id else { return }
                DispatchQueue.main.async {
                    guard model.stacks.contains(where: { $0.id == id }) else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
    }
}

/// Looks the stack up again by id, so a pad never draws hits that have just
/// been replaced (by a new Harvest, Clear or removing a file).
struct PadView: View {
    let stack: HitStack
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        if let s = model.stacks.first(where: { $0.id == stack.id }),
           !s.members.isEmpty, s.members.allSatisfy({ model.hits.indices.contains($0) }) {
            PadContent(stack: s)
        } else {
            Color.clear.frame(height: 100)
        }
    }
}

struct PadContent: View {
    let stack: HitStack
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        // SwiftUI can redraw this pad with an old stack while the hit list is being
        // replaced (end of Harvest, Clear), so check before reading the hit.
        if model.hits.indices.contains(stack.lead) {
            pad(model.hits[stack.lead])
        } else {
            Color.clear.frame(height: 100)
        }
    }

    @ViewBuilder
    func pad(_ lead: Hit) -> some View {
        let selected = model.selectedStackID == stack.id
        let showPopover = Binding<Bool>(
            get: { model.openStackID == stack.id },
            set: { model.openStackID = $0 ? stack.id : nil })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(stack.title).font(.system(size: 13, weight: .bold))
                Spacer()
                Button { model.toggleStar(stack.lead) } label: {
                    Image(systemName: model.isStarred(stack.lead) ? "star.fill" : "star")
                        .foregroundColor(model.isStarred(stack.lead) ? Theme.accent : .white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }
            ThumbShape(values: lead.thumb).stroke(Color.white, lineWidth: 1).frame(height: 34)
            HStack {
                if stack.members.count > 1 {
                    Button { model.openStackID = stack.id } label: {
                        Text("+\(stack.members.count - 1) similar").underline()
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("single")
                }
                Spacer()
                Text(String(format: "%.0f ms", lead.duration * 1000))
            }
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.75))
        }
        .padding(8)
        .frame(height: 100)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.color(stack.group)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.accent : .clear, lineWidth: 3))
        .contentShape(Rectangle())
        .onTapGesture { model.select(stack, play: true) }
        .onDrag { model.dragProvider(stack.lead) }
        .contextMenu {
            Button("Play") { model.select(stack, play: true) }
            Button(model.isStarred(stack.lead) ? "Unstar" : "Star") { model.toggleStar(stack.lead) }
            if stack.members.count > 1 { Button("Show similar hits") { model.openStackID = stack.id } }
            Menu("Move to group") {
                ForEach(HitGroup.allCases) { g in Button(g.title) { model.move(stack, to: g) } }
            }
        }
        .popover(isPresented: showPopover, arrowEdge: .bottom) { StackPopover(stack: stack).environmentObject(model) }
    }
}

struct StackPopover: View {
    let stack: HitStack
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        if let s = model.stacks.first(where: { $0.id == stack.id }),
           !s.members.isEmpty, s.members.allSatisfy({ model.hits.indices.contains($0) }) {
            StackPopoverContent(stack: s)
        } else {
            Text("This stack has changed.").padding(12)
        }
    }
}

struct StackPopoverContent: View {
    let stack: HitStack
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(stack.title): \(stack.members.count) near-identical hits").font(.headline)
            Text("Click to hear. The first one is shown on the pad; “Use this” swaps it.")
                .font(.system(size: 11)).foregroundColor(Theme.dim)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(stack.members.enumerated()), id: \.offset) { rank, i in
                        if model.hits.indices.contains(i) {
                        let h = model.hits[i]
                        HStack(spacing: 8) {
                            Button { model.toggleStar(i) } label: {
                                Image(systemName: model.isStarred(i) ? "star.fill" : "star")
                                    .foregroundColor(model.isStarred(i) ? Theme.accent : Theme.dim)
                            }
                            .buttonStyle(.plain)
                            ThumbShape(values: h.thumb).stroke(Theme.accent, lineWidth: 1).frame(width: 120, height: 24)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(rank == 0 ? "Best" : "Take \(rank + 1)").font(.system(size: 12, weight: .semibold))
                                Text("\(h.sourceURL.lastPathComponent) @ " + String(format: "%.1f s", h.startSeconds))
                                    .font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1)
                            }
                            Spacer()
                            if rank > 0 { Button("Use this") { model.makeBest(i) }.controlSize(.small) }
                        }
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.selectedHit == i ? Theme.chip : Color.clear))
                        .contentShape(Rectangle())
                        .onTapGesture { model.playHit(i) }
                        .onDrag { model.dragProvider(i) }
                        }
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(12)
        .frame(width: 420)
    }
}

// MARK: - Footer

struct Footer: View {
    @EnvironmentObject var model: HarvestModel

    var body: some View {
        HStack {
            Text("Space play · ←/→ or N/P previous/next · S star · Return open stack · 0–6 groups · drag a pad into Ableton")
                .font(.system(size: 11)).foregroundColor(Theme.dim).lineLimit(1)
            Spacer()
            Button("Export ★ starred (\(model.starred.count))") { model.export(onlyStarred: true) }
                .disabled(model.starred.isEmpty)
            Button("Export best of each (\(model.stacks.count))") { model.export(onlyStarred: false) }
                .disabled(model.stacks.isEmpty)
        }
    }
}
