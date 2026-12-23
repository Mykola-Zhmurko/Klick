//
//  TTSVoiceSampleStore.swift
//  cursor-buddy
//
//  One saved WAV sample per (model, voice).
//  The settings window plays that file instead of loading the model and
//  synthesising the sentence again on every test — a cold model load takes
//  a minute, playing the saved file takes none.
//

import Foundation

nonisolated struct TTSVoiceSample: Sendable {
    let fileURL: URL
    let data: Data
    let recordedAt: Date
    let seconds: Double
}

nonisolated enum TTSVoiceSampleStore {
    /// Fixed sentence: every sample is comparable and is synthesised only once.
    static let sentence = "Hallo! So klinge ich. Ich spreche deine Antworten und deine Diktate."

    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches", isDirectory: true)
        return base
            .appendingPathComponent("OpenClicky", isDirectory: true)
            .appendingPathComponent("VoiceSamples", isDirectory: true)
    }

    static func fileURL(modelID: String, voice: String?) -> URL {
        directoryURL.appendingPathComponent("\(fileName(modelID: modelID, voice: voice)).wav", isDirectory: false)
    }

    /// Model id and voice in one readable file name, reduced to safe characters.
    static func fileName(modelID: String, voice: String?) -> String {
        let trimmedVoice = (voice ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmedVoice.isEmpty ? modelID : "\(modelID)__\(trimmedVoice)"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safe = raw.unicodeScalars
            .map { allowed.contains($0) ? String($0) : "-" }
            .joined()
        // Keep well below the 255-byte name limit even for long model ids.
        return String(safe.suffix(150))
    }

    static func load(modelID: String, voice: String?) -> TTSVoiceSample? {
        let url = fileURL(modelID: modelID, voice: voice)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let recordedAt = (attributes?[.modificationDate] as? Date) ?? Date.distantPast
        return TTSVoiceSample(
            fileURL: url,
            data: data,
            recordedAt: recordedAt,
            seconds: wavDurationSeconds(data)
        )
    }

    @discardableResult
    static func save(_ data: Data, modelID: String, voice: String?) -> URL? {
        guard !data.isEmpty else { return nil }
        let url = fileURL(modelID: modelID, voice: voice)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            print("[OpenClicky][Voice] saving the voice sample failed: \(error.localizedDescription)")
            return nil
        }
    }

    static func remove(modelID: String, voice: String?) {
        try? FileManager.default.removeItem(at: fileURL(modelID: modelID, voice: voice))
    }

    /// Length read from the WAV header, so no audio engine is needed for a label.
    static func wavDurationSeconds(_ data: Data) -> Double {
        let bytes = [UInt8](data)
        guard bytes.count >= 44,
              String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE" else {
            return 0
        }
        func uint32(at offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }
        // Walk the chunk list instead of assuming a 44-byte header.
        var offset = 12
        var byteRate: UInt32 = 0
        var dataBytes: UInt32 = 0
        while offset + 8 <= bytes.count {
            let chunkID = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let chunkSize = uint32(at: offset + 4)
            let body = offset + 8
            if chunkID == "fmt ", body + 12 <= bytes.count {
                byteRate = uint32(at: body + 8)
            } else if chunkID == "data" {
                dataBytes = min(chunkSize, UInt32(max(0, bytes.count - body)))
                break
            }
            offset = body + Int(chunkSize) + Int(chunkSize % 2)
        }
        guard byteRate > 0, dataBytes > 0 else { return 0 }
        return Double(dataBytes) / Double(byteRate)
    }
}
