import Foundation

/// What a pack's preview plays: the start of its autoplay, counted from the first press that has a
/// sound. Values only, so it is built off the main actor and checked without an audio device.
nonisolated struct PackPreviewPlan {
    static let lengthMs: Int64 = 30_000

    struct Pad: Hashable {
        let chain: Int
        let x: Int
        let y: Int
    }

    enum Action {
        /// A press. It replaces what the same pad of the same chain is still playing.
        case start(Pad, Sound)
        /// A release. It ends the endless sounds of this pad on every chain, as play does.
        case release(x: Int, y: Int)
    }

    struct Event {
        let ms: Int64
        let action: Action
    }

    /// In time order. The first is a press at 0.
    let events: [Event]

    /// Nil for a pack whose autoplay makes no sound.
    init?(autoPlay: AutoPlay?, lengthMs: Int64 = lengthMs, sound: (Pad, Int) -> Sound?) {
        guard let autoPlay else { return nil }
        var events: [Event] = []
        var time: Int64 = 0
        var start: Int64?
        scan: for element in autoPlay.elements {
            if let start, time - start >= lengthMs { break }
            switch element {
            case .delay(let delay):
                let (sum, overflow) = time.addingReportingOverflow(Int64(max(delay, 0)))
                if overflow { break scan }
                time = sum
            case .on(let x, let y, let chain, let num):
                let pad = Pad(chain: chain, x: x, y: y)
                guard let sound = sound(pad, num) else { continue }
                let origin = start ?? time
                start = origin
                events.append(Event(ms: time - origin, action: .start(pad, sound)))
            case .off(let x, let y, _):
                guard let start else { continue }
                events.append(Event(ms: time - start, action: .release(x: x, y: y)))
            case .chain:
                // Each press carries its own chain.
                continue
            }
        }
        guard !events.isEmpty else { return nil }
        self.events = events
    }

    /// The sounds pressed in `range`, each file once, in the order they are first needed.
    func files(in range: Range<Int64>) -> [URL] {
        var seen = Set<URL>()
        var files: [URL] = []
        for event in events where range.contains(event.ms) {
            if case .start(_, let sound) = event.action, seen.insert(sound.file).inserted {
                files.append(sound.file)
            }
        }
        return files
    }
}

extension PackPreviewPlan {
    /// Reads the tables of a pack whose detail has been read.
    nonisolated init?(pack: UniPack) {
        self.init(autoPlay: pack.autoPlayTable) { pad, num in
            pack.soundGet(c: pad.chain, x: pad.x, y: pad.y, num: num)
        }
    }
}
