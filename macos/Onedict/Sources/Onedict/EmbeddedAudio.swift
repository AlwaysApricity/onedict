//
//  EmbeddedAudio.swift
//  Onedict
//
//  One entry point for "turn bytes from an MDD into a playable player".
//  Native formats (mp3/wav/aac/…) go straight to AVAudioPlayer; Ogg/Speex
//  clips are decoded to WAV first, because AVFoundation cannot open them.
//

import AVFoundation

enum EmbeddedAudio {
    /// Returns a ready-to-play player, or nil when the payload is neither a
    /// native format nor a decodable Ogg/Speex stream.
    static func makePlayer(from data: Data) -> AVAudioPlayer? {
        if let player = try? AVAudioPlayer(data: data) {
            return player
        }
        if let wav = SpeexAudio.wavData(fromOggSpeex: data),
           let player = try? AVAudioPlayer(data: wav) {
            return player
        }
        NSLog("[Onedict] unsupported audio resource (%ld bytes)", data.count)
        return nil
    }
}
