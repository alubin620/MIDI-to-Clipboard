//
//  Midi2ClipboardTool.swift
//  midi2clipboard-cli
//
//  Self-contained: pasteboard + SMF options + CLI. Do not use main.swift (conflicts with @main).
//

import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

// MARK: - Standard MIDI transforms

enum StandardMidiLeadTrimmerError: LocalizedError {
    case invalidFile
    case corruptTrack

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "Could not read this MIDI file."
        case .corruptTrack: return "A MIDI track could not be parsed."
        }
    }
}

enum StandardMidiLeadTrimmer {

    // MARK: Public transforms

    static func trimmingLeadingSilenceBeforeFirstNote(_ data: Data) throws -> Data {
        let (prefix, tracks) = try loadSMF(data)
        var globalMinNoteTick: UInt32?
        for tr in tracks {
            if let t = earliestNoteOnTick(in: tr), globalMinNoteTick.map({ $0 > t }) ?? true {
                globalMinNoteTick = t
            }
        }
        guard let t0 = globalMinNoteTick, t0 > 0 else { return data }
        var out = prefix
        for tr in tracks {
            let rebuilt = try rebuildTrack(tr, subtract: t0)
            try appendTrackChunk(&out, rebuilt)
        }
        return out
    }

    /// Removes events after the last channel-voice message on any track (trailing empty time).
    static func trimmingTrailingSilence(_ data: Data) throws -> Data {
        let (prefix, tracks) = try loadSMF(data)
        var globalEnd: UInt32 = 0
        var anyVoice = false
        for tr in tracks {
            let events = try parseTrackEvents(tr)
            for ev in events where isChannelVoicePayload(ev.payload) {
                anyVoice = true
                globalEnd = max(globalEnd, ev.abs)
            }
        }
        guard anyVoice else { return data }
        var out = prefix
        for tr in tracks {
            var events = try parseTrackEvents(tr)
            events.removeAll { $0.abs > globalEnd }
            let rebuilt = try encodeTrackEvents(events)
            try appendTrackChunk(&out, rebuilt)
        }
        return out
    }

    /// Drops all Control Change messages (status 0xBn).
    static func strippingControlChanges(_ data: Data) throws -> Data {
        let (prefix, tracks) = try loadSMF(data)
        var out = prefix
        for tr in tracks {
            var events = try parseTrackEvents(tr)
            events.removeAll { isControlChangePayload($0.payload) }
            let rebuilt = try encodeTrackEvents(events)
            try appendTrackChunk(&out, rebuilt)
        }
        return out
    }

    // MARK: SMF load / write

    private static func loadSMF(_ data: Data) throws -> (prefix: Data, tracks: [Data]) {
        guard data.count >= 14,
              String(data: data.prefix(4), encoding: .ascii) == "MThd"
        else { throw StandardMidiLeadTrimmerError.invalidFile }

        let headerLen = readUInt32BE(data, 4)
        guard headerLen == 6, data.count >= 8 + Int(headerLen) else { throw StandardMidiLeadTrimmerError.invalidFile }
        let format = Int(readUInt16BE(data, 8))
        let numTracks = Int(readUInt16BE(data, 10))
        let division = readUInt16BE(data, 12)
        guard division != 0 else { throw StandardMidiLeadTrimmerError.invalidFile }
        guard (format == 0 || format == 1), numTracks >= 1, numTracks < 10_000 else {
            throw StandardMidiLeadTrimmerError.invalidFile
        }

        let prefixLen = 8 + Int(headerLen)
        let prefix = Data(data.prefix(prefixLen))
        var pos = prefixLen
        var tracks: [Data] = []
        tracks.reserveCapacity(numTracks)

        for _ in 0..<numTracks {
            guard pos + 8 <= data.count,
                  String(data: data[pos..<(pos + 4)], encoding: .ascii) == "MTrk"
            else { throw StandardMidiLeadTrimmerError.invalidFile }
            let trackLen = Int(readUInt32BE(data, pos + 4))
            pos += 8
            guard pos + trackLen <= data.count else { throw StandardMidiLeadTrimmerError.invalidFile }
            tracks.append(Data(data[pos..<(pos + trackLen)]))
            pos += trackLen
        }
        guard pos == data.count else { throw StandardMidiLeadTrimmerError.invalidFile }
        return (prefix, tracks)
    }

    private static func appendTrackChunk(_ out: inout Data, _ trackBody: Data) throws {
        out.append(contentsOf: "MTrk".utf8)
        appendUInt32BE(&out, UInt32(trackBody.count))
        out.append(trackBody)
    }

    // MARK: Timed events

    private struct TimedEvent {
        var abs: UInt32
        var ord: Int
        var payload: [UInt8]
    }

    private static func isChannelVoicePayload(_ payload: [UInt8]) -> Bool {
        guard let b = payload.first else { return false }
        return b >= 0x80 && b < 0xF0
    }

    private static func isControlChangePayload(_ payload: [UInt8]) -> Bool {
        guard let b = payload.first else { return false }
        return (b & 0xF0) == 0xB0
    }

    private static func earliestNoteOnTick(in track: Data) -> UInt32? {
        var p = 0
        var absTick: UInt32 = 0
        var running: UInt8 = 0
        var minTick: UInt32?

        while p < track.count {
            guard let d = try? readVLQThrowing(track, &p) else { break }
            absTick &+= d
            guard p < track.count else { break }
            var status = track[p]
            if status < 0x80 {
                guard running >= 0x80 else { return minTick }
                status = running
            } else {
                p += 1
                if status < 0xF0 {
                    running = status
                } else {
                    running = 0
                }
            }

            if status == 0xFF {
                guard p < track.count else { break }
                let metaType = track[p]; p += 1
                guard let len = try? readVLQThrowing(track, &p) else { break }
                guard p + Int(len) <= track.count else { break }
                if metaType == 0x2F { break }
                p += Int(len)
                running = 0
                continue
            }
            if status == 0xF0 || status == 0xF7 {
                guard let len = try? readVLQThrowing(track, &p) else { break }
                guard p + Int(len) <= track.count else { break }
                p += Int(len)
                running = 0
                continue
            }

            let hi = status & 0xF0
            let msgLen: Int
            switch hi {
            case 0x80, 0x90, 0xA0, 0xB0, 0xE0: msgLen = 2
            case 0xC0, 0xD0: msgLen = 1
            default:
                return minTick
            }

            if hi == 0x90, p + msgLen <= track.count {
                let vel = track[p + 1]
                if vel > 0 {
                    let t = minTick.map { Swift.min($0, absTick) } ?? absTick
                    minTick = t
                }
            }
            guard p + msgLen <= track.count else { break }
            p += msgLen
        }
        return minTick
    }

    private static func parseTrackEvents(_ track: Data) throws -> [TimedEvent] {
        var p = 0
        var absTick: UInt32 = 0
        var running: UInt8 = 0
        var events: [TimedEvent] = []
        var order = 0

        while p < track.count {
            let d = try readVLQThrowing(track, &p)
            absTick &+= d
            guard p < track.count else { throw StandardMidiLeadTrimmerError.corruptTrack }

            var status = track[p]
            if status < 0x80 {
                guard running >= 0x80 else { throw StandardMidiLeadTrimmerError.corruptTrack }
                status = running
            } else {
                p += 1
                if status < 0xF0 {
                    running = status
                } else {
                    running = 0
                }
            }

            if status == 0xFF {
                guard p < track.count else { throw StandardMidiLeadTrimmerError.corruptTrack }
                let metaType = track[p]; p += 1
                let len = try readVLQThrowing(track, &p)
                let lenInt = Int(len)
                guard lenInt <= track.count - p else { throw StandardMidiLeadTrimmerError.corruptTrack }
                let end = p + lenInt
                if metaType == 0x2F {
                    p = end
                    break
                }
                var payload: [UInt8] = [0xFF, metaType]
                payload.append(contentsOf: encodeVLQ(UInt32(len)))
                payload.append(contentsOf: track[p..<end])
                p = end
                running = 0
                events.append(TimedEvent(abs: absTick, ord: order, payload: payload))
                order += 1
                continue
            }

            if status == 0xF0 || status == 0xF7 {
                guard p < track.count else { throw StandardMidiLeadTrimmerError.corruptTrack }
                let len = try readVLQThrowing(track, &p)
                let lenInt = Int(len)
                guard lenInt <= track.count - p else { throw StandardMidiLeadTrimmerError.corruptTrack }
                let end = p + lenInt
                var payload: [UInt8] = [status]
                payload.append(contentsOf: encodeVLQ(UInt32(len)))
                payload.append(contentsOf: track[p..<end])
                p = end
                running = 0
                events.append(TimedEvent(abs: absTick, ord: order, payload: payload))
                order += 1
                continue
            }

            let hi = status & 0xF0
            let msgLen: Int
            switch hi {
            case 0x80, 0x90, 0xA0, 0xB0, 0xE0: msgLen = 2
            case 0xC0, 0xD0: msgLen = 1
            default: throw StandardMidiLeadTrimmerError.corruptTrack
            }

            guard p + msgLen <= track.count else { throw StandardMidiLeadTrimmerError.corruptTrack }
            var payload: [UInt8] = [status]
            for i in 0..<msgLen {
                payload.append(track[p + i])
            }
            p += msgLen
            events.append(TimedEvent(abs: absTick, ord: order, payload: payload))
            order += 1
        }
        return events
    }

    private static func encodeTrackEvents(_ events: [TimedEvent]) throws -> Data {
        var sorted = events
        sorted.sort { a, b in
            if a.abs != b.abs { return a.abs < b.abs }
            return a.ord < b.ord
        }
        var out = Data()
        var prevAbs: UInt32 = 0
        for ev in sorted {
            guard ev.abs >= prevAbs else { throw StandardMidiLeadTrimmerError.corruptTrack }
            let delta = ev.abs - prevAbs
            out.append(contentsOf: encodeVLQ(delta))
            out.append(contentsOf: ev.payload)
            prevAbs = ev.abs
        }
        out.append(contentsOf: encodeVLQ(0))
        out.append(contentsOf: [0xFF, 0x2F, 0x00])
        return out
    }

    private static func rebuildTrack(_ track: Data, subtract t0: UInt32) throws -> Data {
        var events = try parseTrackEvents(track)
        for i in events.indices {
            if events[i].abs >= t0 {
                events[i].abs -= t0
            } else {
                events[i].abs = 0
            }
        }
        return try encodeTrackEvents(events)
    }

    private static func readUInt16BE(_ data: Data, _ offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private static func appendUInt32BE(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8((v >> 24) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8(v & 0xFF))
    }

    private static func readVLQThrowing(_ data: Data, _ pos: inout Int) throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<5 {
            guard pos >= 0, pos < data.count else { throw StandardMidiLeadTrimmerError.corruptTrack }
            let b = data[pos]
            pos += 1
            value = (value << 7) | UInt32(b & 0x7F)
            if b & 0x80 == 0 { return value }
        }
        throw StandardMidiLeadTrimmerError.corruptTrack
    }

    private static func encodeVLQ(_ value: UInt32) -> [UInt8] {
        if value == 0 { return [0] }
        var v = value
        var groups: [UInt8] = []
        repeat {
            groups.append(UInt8(v & 0x7F))
            v >>= 7
        } while v != 0
        var out: [UInt8] = []
        for i in stride(from: groups.count - 1, through: 0, by: -1) {
            let more = i != 0 ? 0x80 : 0
            out.append(groups[i] | UInt8(more))
        }
        return out
    }
}

// MARK: - Pasteboard

enum MidiClipboardError: LocalizedError {
    case notStandardMidiFile
    case readFailed(Error)

    var errorDescription: String? {
        switch self {
        case .notStandardMidiFile:
            return "Not a Standard MIDI File (expected MThd header)."
        case .readFailed(let err):
            return err.localizedDescription
        }
    }
}

enum MidiClipboard {
    static func copyStandardMidiFile(
        at url: URL,
        trimLeadingSilence: Bool,
        trimTrailingSilence: Bool,
        stripControlChanges: Bool
    ) throws {
        var data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MidiClipboardError.readFailed(error)
        }
        guard data.count >= 4 else { throw MidiClipboardError.notStandardMidiFile }
        let header = String(data: data.prefix(4), encoding: .ascii)
        guard header == "MThd" else { throw MidiClipboardError.notStandardMidiFile }

        if trimLeadingSilence {
            data = try StandardMidiLeadTrimmer.trimmingLeadingSilenceBeforeFirstNote(data)
        }
        if trimTrailingSilence {
            data = try StandardMidiLeadTrimmer.trimmingTrailingSilence(data)
        }
        if stripControlChanges {
            data = try StandardMidiLeadTrimmer.strippingControlChanges(data)
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        let midiType = NSPasteboard.PasteboardType(UTType.midi.identifier)
        pb.setData(data, forType: midiType)
    }
}

// MARK: - CLI

@main
enum MIDI2ClipboardCLI {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args.isEmpty || args == ["--help"] || args == ["-h"] {
                printUsage()
                exit(args.isEmpty ? 1 : 0)
            }
            var opt = try parseArguments(args)
            let expanded = (opt.path as NSString).expandingTildeInPath
            guard FileManager.default.isReadableFile(atPath: expanded) else {
                throw NSError(
                    domain: "midi2clipboard-cli", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "File not found or not readable: \(opt.path)"]
                )
            }
            let url = URL(fileURLWithPath: expanded, isDirectory: false)
            try MidiClipboard.copyStandardMidiFile(
                at: url,
                trimLeadingSilence: opt.trimLeading,
                trimTrailingSilence: opt.trimTrailing,
                stripControlChanges: opt.stripCC
            )
            print("Copied to clipboard: \(url.lastPathComponent)")
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func printUsage() {
        print(
            """
            Usage: midi2clipboard-cli [options] <path-to.mid>

            Options:
              --trim, -t              Trim leading silence before first note (default: on)
              --no-trim               Turn off leading trim
              --trim-end, -e          Trim trailing silence after last channel message (default: on)
              --no-trim-end           Leave trailing timeline as in file
              --strip-cc              Remove all Control Change (0xBn) messages
              --no-strip-cc           Keep CC messages (default)
              --help, -h              Show this message

            Examples:
              midi2clipboard-cli ~/Music/Export.mid
              midi2clipboard-cli --no-trim --no-trim-end ~/Music/Export.mid
              midi2clipboard-cli --strip-cc "/path/with spaces/file.mid"
            """
        )
    }

    private struct CLIOptions {
        var trimLeading = true
        var trimTrailing = true
        var stripCC = false
        var path: String = ""
    }

    private static func parseArguments(_ args: [String]) throws -> CLIOptions {
        var opt = CLIOptions()
        var paths: [String] = []
        var i = 0
        while i < args.count {
            let a = args[i]
            switch a {
            case "--help", "-h":
                printUsage()
                exit(0)
            case "--trim", "-t":
                opt.trimLeading = true
            case "--no-trim":
                opt.trimLeading = false
            case "--trim-end", "-e":
                opt.trimTrailing = true
            case "--no-trim-end":
                opt.trimTrailing = false
            case "--strip-cc":
                opt.stripCC = true
            case "--no-strip-cc":
                opt.stripCC = false
            default:
                if a.hasPrefix("-") {
                    throw NSError(
                        domain: "midi2clipboard-cli", code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Unknown option: \(a) (try --help)"]
                    )
                }
                paths.append(a)
            }
            i += 1
        }
        guard paths.count == 1 else {
            throw NSError(
                domain: "midi2clipboard-cli", code: 4,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        paths.isEmpty
                        ? "Missing MIDI file path. (try midi2clipboard-cli --help)"
                        : "Expected exactly one MIDI file path, got \(paths.count)."
                ]
            )
        }
        opt.path = paths[0]
        return opt
    }
}
