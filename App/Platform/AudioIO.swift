#if os(iOS)
import Foundation
import AVFoundation

/// Copia as amostras antes de o tap devolver o buffer ao sistema.
/// A conversão serial tem fila limitada, sem escrita em disco.
final class MicConverter: @unchecked Sendable {
    struct Packet: @unchecked Sendable {
        let mono: AVAudioPCMBuffer
        let pcm: Data
        let level: Double
        let instant: Double
    }

    private let monoFormat: AVAudioFormat
    private let pcmFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private let work = DispatchQueue(label: "app.jarvis.mic", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 10)
    private let sink: @MainActor (Packet?) -> Void

    init(hardware: AVAudioFormat, sink: @escaping @MainActor (Packet?) -> Void) throws {
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              hardware.commonFormat == .pcmFormatFloat32, !hardware.isInterleaved,
              let mono = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: 1),
              let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: pcm) else { throw AssistantError.unavailable }
        self.monoFormat = mono
        self.pcmFormat = pcm
        self.converter = converter
        self.sink = sink
    }

    func install(on input: AVAudioInputNode, hardware: AVAudioFormat) {
        let sampleCount = AVAudioFrameCount(max(320, hardware.sampleRate * 0.032))
        input.installTap(onBus: 0, bufferSize: sampleCount, format: hardware) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
    }

    private func receive(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, slots.wait(timeout: .now()) == .success else { return }
        let instant = ProcessInfo.processInfo.systemUptime
        guard let samples = buffer.floatChannelData?[0],
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let copy = mono.floatChannelData?[0] else { slots.signal(); return }
        mono.frameLength = buffer.frameLength
        copy.update(from: samples, count: Int(buffer.frameLength))
        work.async { [weak self] in
            guard let self else { return }
            let packet = self.convert(mono, time: instant)
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.slots.signal() }
                self.sink(packet)
            }
        }
    }

    private func convert(_ input: AVAudioPCMBuffer, time: Double) -> Packet? {
        let count = ceil(Double(input.frameLength) * pcmFormat.sampleRate / monoFormat.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        var produced = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, state in
            if produced {
                state.pointee = .noDataNow
                return nil
            }
            produced = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, failure == nil, let data = output.int16ChannelData?[0] else { return nil }
        let pcm = Data(bytes: data, count: Int(output.frameLength) * 2)
        return Packet(mono: input, pcm: pcm, level: PCMLevel.decibels(pcm), instant: time)
    }
}

@MainActor final class AudioIO {
    private var engine: AVAudioEngine?
    private var output: AVAudioPlayerNode?
    private var converter: MicConverter?
    private var format: AVAudioFormat?
    private var tap = false
    private var startedSession = false
    private var playbackGeneration = UUID()
    private(set) var pendingAudio = 0
    var onDrained: (() -> Void)?

    func start(_ sink: @escaping @MainActor (MicConverter.Packet?) -> Void) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)
        startedSession = true
        let newEngine = AVAudioEngine()
        engine = newEngine
        do {
            let input = newEngine.inputNode
            try input.setVoiceProcessingEnabled(true)
            let hardware = input.outputFormat(forBus: 0)
            let processor = try MicConverter(hardware: hardware, sink: sink)
            guard let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1) else {
                throw AssistantError.unavailable
            }
            let speaker = AVAudioPlayerNode()
            newEngine.attach(speaker)
            newEngine.connect(speaker, to: newEngine.mainMixerNode, format: outputFormat)
            output = speaker
            format = outputFormat
            converter = processor
            processor.install(on: input, hardware: hardware)
            tap = true
            newEngine.prepare()
            try newEngine.start()
        } catch {
            stop()
            throw AssistantError.unavailable
        }
    }

    /// Gemini Live fornece PCM16 mono a 24 kHz. Converte para o formato float do mixer.
    func play(_ pcm: Data) throws {
        guard let output, let format, engine?.isRunning == true, pcm.count % 2 == 0, !pcm.isEmpty,
              pendingAudio < 256, pcm.count <= 2_000_000 else { throw AssistantError.unavailable }
        let frames = AVAudioFrameCount(pcm.count/2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let destination = buffer.floatChannelData?[0] else { throw AssistantError.unavailable }
        buffer.frameLength = frames
        pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Void in
            for i in 0..<Int(frames) {
                let bits = UInt16(bytes[2*i]) | (UInt16(bytes[2*i+1]) << 8)
                destination[i] = Float(Int16(bitPattern: bits)) / 32768.0
            }
        }
        let id = playbackGeneration
        pendingAudio += 1
        output.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, id == self.playbackGeneration else { return }
                self.pendingAudio = max(0, self.pendingAudio - 1)
                if self.pendingAudio == 0 { self.onDrained?() }
            }
        }
        if !output.isPlaying { output.play() }
    }

    func interrupt() {
        playbackGeneration = UUID()
        pendingAudio = 0
        output?.stop()
    }

    func stop() {
        interrupt()
        if tap { engine?.inputNode.removeTap(onBus: 0); tap = false }
        engine?.stop()
        engine?.reset()
        converter = nil
        output = nil
        format = nil
        engine = nil
        if startedSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            startedSession = false
        }
    }
}
#endif
