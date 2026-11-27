import Accelerate
import Foundation

/// Simple radix-2 FFT returning a Hann-windowed power spectrum.
final class PowerFFT {
    let n: Int
    private let cosT: [Float]
    private let sinT: [Float]
    private let rev: [Int]
    private let window: [Float]

    init(n: Int) {
        self.n = n
        var bits = 0
        while (1 << bits) < n { bits += 1 }
        rev = (0..<n).map { i in
            var r = 0, x = i
            for _ in 0..<bits { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
        cosT = (0..<n / 2).map { Float(cos(-2 * Double.pi * Double($0) / Double(n))) }
        sinT = (0..<n / 2).map { Float(sin(-2 * Double.pi * Double($0) / Double(n))) }
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
    }

    /// Power spectrum (n/2+1 bins) of x[offset ..< offset+n], zero padded past the end.
    func power(_ x: [Float], offset: Int) -> [Float] {
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let j = offset + i
            let v: Float = j < x.count ? x[j] : 0
            re[rev[i]] = v * window[i]
        }
        var size = 2
        while size <= n {
            let half = size / 2, step = n / size
            var s = 0
            while s < n {
                for k in 0..<half {
                    let tr = cosT[k * step], ti = sinT[k * step]
                    let a = s + k, b = a + half
                    let xr = re[b] * tr - im[b] * ti
                    let xi = re[b] * ti + im[b] * tr
                    re[b] = re[a] - xr; im[b] = im[a] - xi
                    re[a] += xr; im[a] += xi
                }
                s += size
            }
            size *= 2
        }
        return (0...(n / 2)).map { re[$0] * re[$0] + im[$0] * im[$0] }
    }
}

/// Finds hits in audio and measures them. (Python reference: proto/harvest.py)
public enum Analyzer {
    struct Region { var start: Int; var end: Int; var peakDb: Double }

    /// Scans one file and returns its hits (sourceIndex is set by the caller).
    public static func analyze(url: URL, settings: HarvestSettings, sourceIndex: Int = 0) throws -> SourceAnalysis {
        let (mono, sr) = try AudioIO.readMono(url)
        let regions = findHits(mono, sr: sr, settings: settings)
        let fft = PowerFFT(n: 2048)
        var hits: [Hit] = []
        for r in regions {
            let seg = Array(mono[r.start..<r.end])
            let f = features(seg, sr: sr, fft: fft)
            let g = classify(f)
            let d = descriptor(seg, sr: sr, f: f, fft: fft)
            hits.append(Hit(sourceIndex: sourceIndex, sourceURL: url, start: Int64(r.start), end: Int64(r.end),
                            sampleRate: sr, peakDb: r.peakDb, features: f, group: g, descriptor: d,
                            thumb: outline(seg, points: 48)))
        }
        return SourceAnalysis(url: url, duration: Double(mono.count) / sr, peaks: outline(mono, points: 1600), hits: hits)
    }

    /// Max-abs outline of a signal, normalised to 0...1.
    static func outline(_ x: [Float], points: Int) -> [Float] {
        guard !x.isEmpty else { return [] }
        let n = min(points, x.count)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let a = i * x.count / n, b = max(a + 1, (i + 1) * x.count / n)
            var m: Float = 0
            for j in a..<b { m = max(m, abs(x[j])) }
            out[i] = m
        }
        let top = max(out.max() ?? 1, 1e-6)
        return out.map { $0 / top }
    }

    // MARK: - Finding hits

    /// Sounds that rise out of silence and fall back into it within the length limit.
    static func findHits(_ mono: [Float], sr: Double, settings p: HarvestSettings) -> [Region] {
        let hop = 256
        let n = mono.count / hop
        guard n > 4 else { return [] }
        var sq = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var s: Double = 0
            for j in (i * hop)..<((i + 1) * hop) { let v = Double(mono[j]); s += v * v }
            sq[i] = s
        }
        // Loudness over a 4-hop (about 23 ms) window centred on each hop.
        var loud = [Bool](repeating: false, count: n)
        for i in 0..<n {
            var s: Double = 0
            for k in (i - 2)...(i + 1) where k >= 0 && k < n { s += sq[k] }
            let db = 10 * log10(s / Double(4 * hop) + 1e-12)
            loud[i] = db > p.silenceDb
        }
        // Runs of loud hops.
        var runs: [(Int, Int)] = []
        var i = 0
        while i < n {
            if loud[i] {
                var j = i
                while j < n && loud[j] { j += 1 }
                runs.append((i, j)); i = j
            } else { i += 1 }
        }
        // Gaps shorter than the clean tail belong to the same sound.
        let tailF = Int(ceil(p.tail * sr / Double(hop)))
        var merged: [(Int, Int)] = []
        for r in runs {
            if let last = merged.last, r.0 - last.1 < tailF { merged[merged.count - 1].1 = r.1 } else { merged.append(r) }
        }
        let thr = Float(pow(10, p.silenceDb / 20))
        let skip = Int(p.skipFirst * sr)
        var out: [Region] = []
        for (k, m) in merged.enumerated() {
            let (a, b) = m
            let gapAfter = (k + 1 < merged.count ? merged[k + 1].0 : n + tailF) - b
            let gapBefore = a - (k > 0 ? merged[k - 1].1 : -999)
            if gapAfter < tailF { continue }
            if Double(gapBefore * hop) < p.minPreGap * sr { continue }
            let s0 = max(0, (a - 2) * hop)
            let s1 = min(mono.count, b * hop)
            guard s1 > s0 else { continue }
            var first = -1, last = -1
            for j in s0..<s1 where abs(mono[j]) > thr {
                if first < 0 { first = j }
                last = j
            }
            if first < 0 { continue }
            let start = max(0, first - Int(0.002 * sr))
            let end = min(mono.count, last + Int(0.010 * sr))
            if start < skip { continue }
            let len = Double(end - start) / sr
            if len < p.minLength || len > p.maxLength { continue }
            var pk: Float = 0
            for j in start..<end { pk = max(pk, abs(mono[j])) }
            let pkDb = 20 * log10(Double(pk) + 1e-12)
            if pkDb < p.silenceDb + p.peakAbove { continue }
            out.append(Region(start: start, end: end, peakDb: pkDb))
        }
        return out
    }

    // MARK: - Measuring

    /// STFT power frames over x (zero padded to at least one frame).
    static func stft(_ x: [Float], fft: PowerFFT, hop: Int = 512) -> [[Float]] {
        let N = fft.n
        let count = max(x.count, N)
        let nf = 1 + (count - N) / hop
        return (0..<nf).map { fft.power(x, offset: $0 * hop) }
    }

    static func features(_ x: [Float], sr: Double, fft: PowerFFT) -> Features {
        var f = Features()
        f.duration = Double(x.count) / sr
        let N = fft.n
        let frames = stft(Array(x.prefix(Int(sr * 1.5))), fft: fft)
        let bins = N / 2 + 1
        let fq = (0..<bins).map { Double($0) * sr / Double(N) }
        var tot = 0.0, cenSum = 0.0, flatSum = 0.0, low = 0.0, high = 0.0, mid = 0.0
        for P in frames {
            var e = 1e-12, c = 0.0, logSum = 0.0, linSum = 0.0, nb = 0
            for k in 0..<bins {
                let v = Double(P[k])
                e += v; c += v * fq[k]
                if fq[k] < 150 { low += v }
                if fq[k] > 5000 { high += v }
                if fq[k] > 300 && fq[k] < 3000 { mid += v }
                if fq[k] > 100 && fq[k] < 16000 {
                    let b = v + 1e-12
                    logSum += log(b); linSum += b; nb += 1
                }
            }
            tot += e
            cenSum += c
            if nb > 0 {
                let flat = exp(logSum / Double(nb)) / (linSum / Double(nb))
                flatSum += flat * e
            }
        }
        f.centroid = cenSum / tot
        f.flatness = flatSum / tot
        f.low = low / tot
        f.high = high / tot
        f.mid = mid / tot

        // Envelope in 5 ms steps.
        let env = envelopeDb(x, sr: sr)
        if !env.isEmpty {
            let pk = env.indices.max(by: { env[$0] < env[$1] }) ?? 0
            f.attack = Double(pk) * 0.005
            var j = pk
            while j < env.count && env[j] >= env[pk] - 20 { j += 1 }
            f.decay = Double(j - pk) * 0.005
        }

        // Pitch with YIN.
        let (harm, pitch, pv) = yin(x, sr: sr)
        f.harmonicity = harm; f.pitch = pitch; f.pitchVariation = pv
        return f
    }

    /// RMS envelope in dB, 5 ms per step.
    static func envelopeDb(_ x: [Float], sr: Double) -> [Double] {
        let hop = max(1, Int(sr * 0.005))
        let m = x.count / hop
        guard m > 0 else { return [] }
        return (0..<m).map { i in
            var s = 0.0
            for j in (i * hop)..<((i + 1) * hop) { let v = Double(x[j]); s += v * v }
            return 20 * log10(sqrt(s / Double(hop)) + 1e-9)
        }
    }

    /// YIN pitch tracking. Returns (harmonicity 0...1, median pitch Hz, pitch spread in semitones).
    static func yin(_ x: [Float], sr: Double) -> (Double, Double, Double) {
        let W = 1024, H = 1024
        let lo = Int(sr / 1000), hi = W
        var aps: [Double] = [], ps: [Double] = [], ws: [Double] = []
        var d = [Float](repeating: 0, count: hi)
        var cm = [Double](repeating: 1, count: hi)
        var i = 0
        x.withUnsafeBufferPointer { xp in
            guard let base = xp.baseAddress else { return }
            while i + 2 * W <= x.count {
                let fr = base + i
                var en: Float = 0
                vDSP_dotpr(fr, 1, fr, 1, &en, vDSP_Length(W))
                i += H
                if en < 1e-6 { continue }
                for tau in 1..<hi {
                    var r: Float = 0
                    vDSP_distancesq(fr, 1, fr + tau, 1, &r, vDSP_Length(W))
                    d[tau] = r
                }
                var c = 0.0
                cm[0] = 1
                for t in 1..<hi {
                    c += Double(d[t])
                    cm[t] = Double(d[t]) * Double(t) / (c + 1e-12)
                }
                var tau = -1
                var t = lo
                while t < hi - 1 {
                    if cm[t] < 0.15 {
                        while t + 1 < hi && cm[t + 1] < cm[t] { t += 1 }
                        tau = t
                        break
                    }
                    t += 1
                }
                if tau < 0 {
                    tau = lo
                    for t2 in lo..<hi where cm[t2] < cm[tau] { tau = t2 }
                }
                aps.append(cm[tau]); ps.append(sr / Double(tau)); ws.append(Double(en))
            }
        }
        guard !aps.isEmpty else { return (0, 0, 0) }
        let wsum = ws.reduce(0, +)
        var apw = 0.0
        for k in aps.indices { apw += aps[k] * ws[k] }
        let harm = 1 - min(1, max(0, apw / wsum))
        let voiced = aps.indices.filter { aps[$0] < 0.2 }.map { log2(ps[$0]) }
        guard !voiced.isEmpty else { return (harm, 0, 0) }
        let sorted = voiced.sorted()
        let med = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let mean = voiced.reduce(0, +) / Double(voiced.count)
        let sd = sqrt(voiced.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(voiced.count))
        return (harm, pow(2, med), sd * 12)
    }

    // MARK: - Sorting

    /// Rough rules, tested on 909 hits and synthesised plucks, bells and voices.
    public static func classify(_ f: Features) -> HitGroup {
        if f.high > 0.45 || f.centroid > 6000 { return .hat }
        if f.low > 0.5 && f.centroid < 160 && f.pitch < 75 { return .kick }
        if f.flatness > 0.04 && f.centroid > 450 { return .snare }
        if f.harmonicity < 0.5 && f.centroid > 800 && f.centroid < 6000 { return .snare }
        if f.harmonicity > 0.8 && f.duration > 0.25 && f.pitchVariation > 0.1 && f.pitchVariation < 2.0
            && f.pitch > 80 && f.pitch < 1000 && f.mid > 0.6 && f.flatness > 8e-6 { return .vocal }
        if f.harmonicity > 0.8 && f.flatness < 0.01 && f.decay >= 0.1 { return .tonal }
        return .perc
    }

    // MARK: - Fingerprint for stacking

    static func descriptor(_ x: [Float], sr: Double, f: Features, fft: PowerFFT) -> [Double] {
        let N = fft.n
        let frames = stft(Array(x.prefix(Int(sr * 0.25))), fft: fft)
        let bins = N / 2 + 1
        var spec = [Double](repeating: 0, count: bins)
        for P in frames { for k in 0..<bins { spec[k] += Double(P[k]) } }
        var bands = [Double](repeating: 1e-12, count: 16)
        for b in 0..<16 {
            let e0 = 40 * pow(16000.0 / 40.0, Double(b) / 16), e1 = 40 * pow(16000.0 / 40.0, Double(b + 1) / 16)
            for k in 0..<bins {
                let fr = Double(k) * sr / Double(N)
                if fr >= e0 && fr < e1 { bands[b] += spec[k] }
            }
        }
        let bdb = bands.map { 10 * log10($0) }
        let top = bdb.max() ?? 0
        var d = bdb.map { max(-60, min(0, $0 - top)) / 60 }

        let env = envelopeDb(x, sr: sr)
        if env.isEmpty {
            d += [Double](repeating: -1, count: 8)
        } else {
            let pk = env.indices.max(by: { env[$0] < env[$1] }) ?? 0
            for ms in [0, 10, 25, 50, 100, 200, 400, 800] {
                let j = pk + ms / 5
                let v = j < env.count ? env[j] - env[pk] : -60
                d.append(max(-60, v) / 60)
            }
        }
        d.append(log2(max(f.duration, 0.01)) * 0.3)
        d.append(f.harmonicity > 0.8 && f.pitch > 0 ? log2(f.pitch / 100) * 2 : 0)
        return d
    }
}

/// Groups near-identical hits so only the best one of each set is shown.
public enum Stacker {
    /// How good a take is: louder is better, clipped is worse.
    public static func quality(_ h: Hit) -> Double {
        var q = min(h.peakDb, -1.0)
        if h.peakDb > -0.1 { q -= 6 }
        return q
    }

    /// tightness 0 = loose (big stacks), 1 = tight (only very close matches stack).
    /// `preferred` hits always lead their stack.
    public static func stack(_ hits: [Hit], tightness: Double, preferred: Set<UUID> = []) -> [HitStack] {
        let thr = 0.04 + 0.16 * (1 - tightness)
        let order = hits.indices.sorted { a, b in
            let qa = quality(hits[a]) + (preferred.contains(hits[a].id) ? 1000 : 0)
            let qb = quality(hits[b]) + (preferred.contains(hits[b].id) ? 1000 : 0)
            return qa > qb
        }
        var stacks: [HitStack] = []
        for i in order {
            let h = hits[i]
            var best = -1
            var bestD = Double.infinity
            for (si, s) in stacks.enumerated() where s.group == h.group {
                let dist = distance(hits[s.lead].descriptor, h.descriptor)
                if dist < thr && dist < bestD { best = si; bestD = dist }
            }
            if best >= 0 { stacks[best].members.append(i) } else {
                stacks.append(HitStack(leadID: h.id, group: h.group, number: 0, members: [i]))
            }
        }
        // Number pads within each group in the order they occur.
        stacks.sort { a, b in
            let ha = hits[a.lead], hb = hits[b.lead]
            return ha.sourceIndex != hb.sourceIndex ? ha.sourceIndex < hb.sourceIndex : ha.start < hb.start
        }
        var counters: [HitGroup: Int] = [:]
        for k in stacks.indices {
            let n = (counters[stacks[k].group] ?? 0) + 1
            counters[stacks[k].group] = n
            stacks[k].number = n
        }
        return stacks
    }

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        let n = min(a.count, b.count)
        guard n > 0 else { return .infinity }
        var s = 0.0
        for i in 0..<n { let d = a[i] - b[i]; s += d * d }
        return sqrt(s / Double(n))
    }
}
