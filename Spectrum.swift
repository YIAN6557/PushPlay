// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Accelerate
import Foundation

/// 单声道，只在串行分析队列使用。采样率变化时换一个实例。
final class Spectrum {
    private let rate, dt: Double
    private let hop: Int
    private var samples, bass: [Float]
    private var filled = 0, endSample = 0
    private var filter: vDSP.Biquad<Float>
    private var peak = 0.002, quietTime = 0.0, energy = 0.0
    private var rhythm = Rhythm()

    private let fft: FFTSetup
    private let order: vDSP_Length
    private let window: [Float]
    private let scale: Double
    private var real, imag, power: [Float]
    private struct Bin {
        let band, left: Int
        let fraction: Double
    }
    private let bins: [Bin]

    init(sampleRate: Double, bufferSize: Int = 0) {
        let rate = (8000...768000).contains(sampleRate) ? sampleRate : 48000
        // 大缓冲每次正好算一帧，避免半帧留到下一次回调。
        let hop = max(Int(ceil(rate / 60)), bufferSize <= Int(rate / 30) ? bufferSize : 0)
        self.rate = rate
        self.hop = hop
        dt = Double(hop) / rate
        samples = Array(repeating: 0, count: hop * 2)
        bass = Array(repeating: 0, count: hop)

        // 起音看最新一段的 28–155 Hz，不等频谱窗口填满。
        func section(_ hz: Double, highPass: Bool) -> [Double] {
            let k = tan(.pi * hz / rate), q = sqrt(2.0) * k
            let s = 1 / (1 + q + k * k)
            let b = highPass ? s : k * k * s
            return [b, (highPass ? -2 : 2) * b, b, 2 * (k * k - 1) * s, (1 - q + k * k) * s]
        }
        let coefficients = section(28, highPass: true) + section(155, highPass: false) + section(175, highPass: false)
        filter = vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 3, ofType: Float.self)!

        // Hann 窗重叠一半。补零让低音区相邻的对数柱也能分到频点。
        order = vDSP_Length(ceil(log2(Double(4 * hop))))
        let n = 1 << order
        fft = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2))!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                             count: 2 * hop, isHalfWindow: false)
        scale = 1 / (2 * Double(n) * Double(vDSP.sumOfSquares(window)))
        real = Array(repeating: 0, count: n / 2)
        imag = real
        power = real
        let top = min(16000, rate / 2), step = rate / Double(n)
        bins = (1...min(n / 2 - 1, Int(top / step))).map { i in
            let f = Double(i) * step
            let index = min(23, max(0, 23 * log(f / 40) / log(top / 40)))
            let left = min(22, Int(index))
            return Bin(band: f < 200 ? 0 : f < 2500 ? 1 : 2, left: left, fraction: index - Double(left))
        }
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    // 回传的是在当前缓冲里已读的采样数，缓冲中途换大小也能对准时间戳。
    func push(_ input: UnsafeBufferPointer<Float>, emit: (Pulse, Int) -> Void) {
        var offset = 0
        while offset < input.count {
            let count = min(hop - filled, input.count - offset)
            samples.withUnsafeMutableBufferPointer { buffer in
                let dest = buffer.baseAddress! + hop + filled
                for i in 0..<count {
                    let x = input[offset + i]
                    dest[i] = x.isFinite ? min(4, max(-4, x)) : 0
                }
            }
            filled += count
            offset += count
            if filled == hop {
                endSample += hop
                emit(analyze(), offset)
                samples.withUnsafeMutableBufferPointer { buffer in
                    let p = buffer.baseAddress!
                    p.update(from: p + hop, count: hop)
                }
                filled = 0
            }
        }
    }

    private func transform() {
        // 实数 FFT 的输入按奇偶采样拆开。输出首项含直流和奈奎斯特频点，跳过。
        let length = vDSP_Length(hop)
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var z = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                samples.withUnsafeBufferPointer { data in
                    window.withUnsafeBufferPointer { win in
                        vDSP_vmul(data.baseAddress!, 2, win.baseAddress!, 2, z.realp, 1, length)
                        vDSP_vmul(data.baseAddress! + 1, 2, win.baseAddress! + 1, 2, z.imagp, 1, length)
                    }
                }
                vDSP_vclr(z.realp + hop, 1, vDSP_Length(re.count - hop))
                vDSP_vclr(z.imagp + hop, 1, vDSP_Length(im.count - hop))
                vDSP_fft_zrip(fft, &z, 1, order, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&z, 1, &power, 1, vDSP_Length(re.count))
            }
        }
    }

    private func analyze() -> Pulse {
        let recent = samples[hop...]
        let rms = Double(vDSP.rootMeanSquare(recent))
        filter.apply(input: recent, output: &bass)
        let lowRMS = Double(vDSP.rootMeanSquare(bass))
        // 整段变轻时加快适应，鼓点间的短暂空隙不抬底噪。
        quietTime = rms < peak * 0.055 ? quietTime + dt : 0
        peak = max(0.002, rms, peak * exp(-dt / (quietTime > 0.5 ? 0.32 : 2.5)))
        let audible = rms > 0.00012
        let onset = rhythm.step(time: Double(endSample) / rate, dt: dt, bass: lowRMS,
                                rms: audible ? rms : 0, peak: peak)
        var bars = Array(repeating: 0.0, count: 24)
        var bands = [0.0, 0.0, 0.0]
        var level = 0.0
        if audible {
            transform()
            for (i, bin) in bins.enumerated() {
                let p = Double(power[i + 1]) * scale
                bands[bin.band] += p
                bars[bin.left] += p * (1 - bin.fraction)
                bars[bin.left + 1] += p * bin.fraction
            }
            // 共用慢落的峰值，保留轻声和响歌的幅度差。高频适当提亮。
            let ceiling = min(1, 1 + 0.24 * log10(peak / 0.16))
            func meter(_ amplitude: Double) -> Double {
                ceiling * sqrt(min(1, amplitude / peak))
            }
            level = meter(rms)
            bands[0] = meter(max(onset ? lowRMS : 0, sqrt(bands[0])))
            bands[1] = meter(sqrt(bands[1]) * 1.2)
            bands[2] = meter(sqrt(bands[2]) * 1.8)
            for i in bars.indices { bars[i] = meter(sqrt(bars[i]) * (1.4 + 0.05 * Double(i))) }
        }
        let strength = 0.62 * level + 0.26 * bands[0] + 0.12 * bands[2]
        energy += (strength - energy) * (1 - exp(-dt / (strength > energy ? 0.16 : 0.62)))
        return Pulse(beat: rhythm.beat, bpm: audible ? rhythm.bpm : 0, low: bands[0], mid: bands[1],
                     high: bands[2], level: level, energy: audible ? energy : 0, bars: bars, live: audible)
    }
}

private struct Rhythm {
    private var last = 0.0, baseline = 0.0
    private var hits: [Double] = []
    private var period = 0.0, correction = 0.0, lockedAt = 0.0
    private(set) var beat = 0.0
    var bpm: Double { period > 0 ? 60 / period : 0 }

    mutating func step(time: Double, dt: Double, bass: Double, rms: Double, peak: Double) -> Bool {
        if period > 0 {
            let increment = dt / period
            let pull = max(-increment * 0.25, min(increment * 0.25, correction))
            beat += increment + pull
            correction -= pull
            if time - lockedAt > max(1.8, 2.7 * period) {
                hits.removeAll { $0 <= lockedAt }
                period = 0
            }
        }
        // 低音要同时高过最近一帧和一小段时间的底噪，避免持续音连触发。
        let onset = rms > 0 && bass > max(0.00018, rms * 0.2, peak * 0.085) &&
            bass > 1.6 * baseline && bass - last > max(0.25 * last, peak * 0.045) &&
            time - (hits.last ?? -1) > 0.19
        last = bass
        baseline += (bass - baseline) * (1 - exp(-dt / 0.12))
        guard onset else { return false }
        hits.removeAll { time - $0 > 6 }
        hits.append(time)
        guard let estimate = tempo() else { return true }

        // 拍数对应帧末，向前补回滤波和半帧等待；校相时不倒退。
        let delay = 0.011 + (dt - 1 / 60) * 0.5
        if period == 0 {
            beat = ceil(beat) + delay / estimate
            correction = 0
            period = estimate
        } else {
            let near = abs(estimate - period) < 0.05
            let phase = beat - delay / estimate
            // 速度稳定时，反拍也有起音，但不能把整条拍线挪到反拍。
            if near && abs(phase.rounded() - phase) > 0.22 { return true }
            period += (estimate - period) * (near ? 0.35 : 1)
            correction = phase.rounded() - phase
        }
        lockedAt = time
        return true
    }

    // 用多个起音间隔投票。可跳过漏拍或切分音，稀疏的倍速网格降权。
    private func tempo() -> Double? {
        guard hits.count >= 3, let now = hits.last else { return nil }
        let gaps = hits.dropLast().map { now - $0 }
        var best = 0.0, result: Double?
        for gap in gaps {
            for n in 1...Int(ceil(gap * 3.2)) {
                let p = gap / Double(n)
                guard (0.315...1.03).contains(p) else { continue }
                var matches = 0, span = 0.0, score = 0.0
                for d in gaps {
                    let ticks = (d / p).rounded()
                    let error = abs(d - ticks * p) / 0.045
                    if error < 1 {
                        matches += 1
                        span = max(span, ticks)
                        score += (1 - error * error) * (1 - d / 8)
                    }
                }
                let near = abs(period - p) < 0.05
                guard matches >= (period > 0 && !near ? 3 : 2) else { continue }
                score *= sqrt(Double(matches) / span) * (near ? 1.25 : 1)
                if score > best { best = score; result = p }
            }
        }
        return result
    }
}
