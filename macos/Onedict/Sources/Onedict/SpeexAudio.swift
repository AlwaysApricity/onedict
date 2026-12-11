//
//  SpeexAudio.swift
//  Onedict
//
//  Ogg/Speex (`.spx`) decoding for MDD pronunciation.
//
//  AVFoundation has no Ogg/Speex decoder on macOS: `AVAudioPlayer(data:)` fails
//  with kAudioFileUnsupportedDataFormatError for those files, which is why
//  dictionaries such as Collins COBUILD (all 66k clips are `.spx`) used to play
//  silently. This file turns such a clip into a small in-memory WAV so the
//  existing AVAudioPlayer path can play it unchanged.
//
//  The actual codec is the vendored libogg + libspeex in ../CSpeex (BSD).
//

import CSpeex
import Foundation

enum SpeexAudio {
    /// Pronunciation clips are a few KB; anything larger is not something we
    /// want to decode on the UI thread.
    private static let maxInputBytes = 8 * 1024 * 1024
    /// Safety valve so a corrupt header can't make us buffer forever.
    private static let maxSeconds: Double = 120

    /// Cheap sniff so non-Speex resources don't pay for a decode attempt.
    static func looksLikeOggSpeex(_ data: Data) -> Bool {
        guard data.count > 80, data.prefix(4).elementsEqual("OggS".utf8) else { return false }
        return data.prefix(256).range(of: Data("Speex   ".utf8)) != nil
    }

    /// Decode an Ogg-encapsulated Speex bitstream into 16-bit PCM WAV data.
    /// Returns nil when the payload is not a decodable Speex stream.
    static func wavData(fromOggSpeex data: Data) -> Data? {
        guard looksLikeOggSpeex(data), data.count <= maxInputBytes else { return nil }

        var sync = ogg_sync_state()
        var stream = ogg_stream_state()
        var bits = SpeexBits()
        var streamReady = false
        var decoder: UnsafeMutableRawPointer?
        var stereo: UnsafeMutablePointer<SpeexStereoState>?
        var samples: UnsafeMutablePointer<Int16>?
        var pcm = Data()

        ogg_sync_init(&sync)
        speex_bits_init(&bits)
        defer {
            if let samples { samples.deallocate() }
            if let decoder { od_speex_decoder_free(decoder) }
            if let stereo { stereo.deallocate() }
            if streamReady { ogg_stream_clear(&stream) }
            speex_bits_destroy(&bits)
            ogg_sync_clear(&sync)
        }

        var headerParsed = false
        var frameSize: Int32 = 0
        var channels: Int32 = 1
        var sampleRate: Int32 = 16000
        var framesPerPacket: Int32 = 1
        var extraHeaders: Int32 = 0
        var lookaheadRemaining = 0
        var pcmLimit = Int.max

        var fed = 0
        let chunkSize = 4096

        decodeLoop: while true {
            // Drain every complete page libogg can give us right now.
            while true {
                var page = ogg_page()
                let pageResult = ogg_sync_pageout(&sync, &page)
                if pageResult == 0 { break }          // need more input
                if pageResult < 0 { continue }        // skipped garbage, keep going

                if !streamReady {
                    _ = ogg_stream_init(&stream, ogg_page_serialno(&page))
                    streamReady = true
                }
                _ = ogg_stream_pagein(&stream, &page)

                while true {
                    var packet = ogg_packet()
                    let packetResult = ogg_stream_packetout(&stream, &packet)
                    if packetResult == 0 { break }
                    if packetResult < 0 { continue }   // hole in the stream
                    guard let bytes = packet.packet else { continue }

                    if !headerParsed {
                        guard let header = speex_packet_to_header(bytes, Int32(packet.bytes)) else {
                            return nil
                        }
                        defer { free(header) }

                        guard header.pointee.mode >= 0, header.pointee.mode <= 2 else {
                            return nil
                        }
                        channels = header.pointee.nb_channels > 1 ? 2 : 1
                        sampleRate = header.pointee.rate > 0 ? header.pointee.rate : 16000
                        framesPerPacket = header.pointee.frames_per_packet > 0
                            ? header.pointee.frames_per_packet : 1
                        extraHeaders = max(0, header.pointee.extra_headers)

                        var samplesPerFrame: Int32 = 0
                        guard let newDecoder = od_speex_decoder_new(
                            header.pointee.mode, 1, &samplesPerFrame
                        ) else { return nil }
                        decoder = newDecoder
                        frameSize = samplesPerFrame

                        if channels == 2 {
                            let state = UnsafeMutablePointer<SpeexStereoState>.allocate(capacity: 1)
                            var initial = SpeexStereoState()
                            initial.balance = 1
                            initial.e_ratio = 0.5
                            initial.smooth_left = 1
                            initial.smooth_right = 1
                            state.initialize(to: initial)
                            stereo = state
                            _ = od_speex_decoder_enable_stereo(newDecoder, state)
                        }

                        let lookahead = Int(od_speex_decoder_lookahead(newDecoder)) * Int(channels)
                        lookaheadRemaining = max(0, lookahead)

                        let capacity = Int(frameSize) * Int(channels)
                        guard capacity > 0 else { return nil }
                        let buffer = UnsafeMutablePointer<Int16>.allocate(capacity: capacity)
                        buffer.initialize(repeating: 0, count: capacity)
                        samples = buffer

                        pcmLimit = Int(Double(sampleRate) * maxSeconds) * Int(channels) * 2
                        headerParsed = true
                        continue
                    }

                    if extraHeaders > 0 {
                        extraHeaders -= 1
                        continue
                    }

                    guard let activeDecoder = decoder, let out = samples else { return nil }

                    speex_bits_read_from(&bits, bytes, Int32(packet.bytes))
                    for _ in 0..<Int(framesPerPacket) {
                        let result = od_speex_decode_frame(activeDecoder, &bits, out)
                        if result != 0 { break }       // -1 end / -2 corrupt
                        if channels == 2, let stereo {
                            speex_decode_stereo_int(out, frameSize, stereo)
                        }

                        var sampleCount = Int(frameSize) * Int(channels)
                        var start = 0
                        if lookaheadRemaining > 0 {
                            let drop = min(lookaheadRemaining, sampleCount)
                            lookaheadRemaining -= drop
                            start = drop
                            sampleCount -= drop
                        }
                        guard sampleCount > 0 else { continue }
                        pcm.append(Data(bytes: UnsafeRawPointer(out.advanced(by: start)),
                                        count: sampleCount * MemoryLayout<Int16>.size))
                        if pcm.count >= pcmLimit { break decodeLoop }
                    }
                }
            }

            if fed >= data.count { break }
            let size = min(chunkSize, data.count - fed)
            guard let buffer = ogg_sync_buffer(&sync, size) else { break }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                memcpy(buffer, base.advanced(by: fed), size)
            }
            _ = ogg_sync_wrote(&sync, size)
            fed += size
        }

        guard headerParsed, !pcm.isEmpty else { return nil }
        return wavContainer(pcm: pcm, sampleRate: Int(sampleRate), channels: Int(channels))
    }

    // MARK: - WAV packaging

    /// Wrap little-endian 16-bit PCM in a minimal RIFF/WAVE container.
    /// AVAudioPlayer happily plays a WAV it never has to touch the disk for.
    private static func wavContainer(pcm: Data, sampleRate: Int, channels: Int) -> Data {
        let channels = max(1, channels)
        let sampleRate = max(8000, sampleRate)
        let blockAlign = channels * 2
        let byteRate = sampleRate * blockAlign

        var bytes: [UInt8] = []
        bytes.reserveCapacity(44 + pcm.count)

        func le32(_ value: UInt32) {
            bytes.append(UInt8(value & 0xff))
            bytes.append(UInt8((value >> 8) & 0xff))
            bytes.append(UInt8((value >> 16) & 0xff))
            bytes.append(UInt8((value >> 24) & 0xff))
        }
        func le16(_ value: UInt16) {
            bytes.append(UInt8(value & 0xff))
            bytes.append(UInt8((value >> 8) & 0xff))
        }

        bytes.append(contentsOf: Array("RIFF".utf8))
        le32(UInt32(36 + pcm.count))
        bytes.append(contentsOf: Array("WAVE".utf8))
        bytes.append(contentsOf: Array("fmt ".utf8))
        le32(16)                                  // PCM header size
        le16(1)                                   // format: PCM
        le16(UInt16(channels))
        le32(UInt32(sampleRate))
        le32(UInt32(byteRate))
        le16(UInt16(blockAlign))
        le16(16)                                  // bits per sample
        bytes.append(contentsOf: Array("data".utf8))
        le32(UInt32(pcm.count))

        var wav = Data(bytes)
        wav.append(pcm)
        return wav
    }
}
