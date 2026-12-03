import AppKit
import AVFoundation
import Foundation

/// Plays curated real recorded Foley audio:
/// - Pen strike: macOS InkSoundStroke4.aif (real pen on paper)
/// - Receipt expand/collapse: macOS poof item off dock.aif (soft paper brush)
/// - Drag drop / add / micro-tap: macOS head_gestures_partial_nod.caf (spatial tactile tap)
/// - All done / voice complete: macOS head_gestures_double_nod.caf (double tactile confirmation)
/// - Reminder / cleanup: macOS Bottle.aiff (warm hollow glass knock)
/// - Tear & full receipt print: real thermal receipt recordings bundled in Resources/
@MainActor
final class ThermalSoundEngine {
    static let shared = ThermalSoundEngine()

    private let fullPrintURL: URL?
    private let shortFeedURL: URL?
    private let paperTearURL: URL?
    private let paperTearGrainURL: URL?

    private let inkStrokeURL: URL?
    private let paperSlideURL: URL?
    private let addItemURL: URL?
    private let softTapURL: URL?
    private let allDoneURL: URL?
    private let reminderURL: URL?

    private var activePrintSound: NSSound?
    private var activePlayers: [AVAudioPlayer] = []
    private var tearGrainPlayers: [AVAudioPlayer] = []
    private var nextTearGrainIndex: Int = 0
    private var lastTearGrainTime: TimeInterval = 0

    private init() {
        self.fullPrintURL = Self.locateBundledAudio(named: "printer_print", ext: "m4a")
        self.shortFeedURL = Self.locateBundledAudio(named: "printer_short", ext: "m4a")
        self.paperTearURL = Self.locateBundledAudio(named: "paper_tear", ext: "m4a")
        self.paperTearGrainURL = Self.locateBundledAudio(named: "paper_tear_grain", ext: "m4a")

        let sysBase = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds"
        self.inkStrokeURL = Self.firstExistingURL([
            "\(sysBase)/ink/InkSoundStroke4.aif",
            "\(sysBase)/ink/InkSoundStroke1.aif"
        ])
        self.paperSlideURL = Self.firstExistingURL([
            "\(sysBase)/dock/poof item off dock.aif"
        ])
        self.addItemURL = Self.firstExistingURL([
            "\(sysBase)/system/begin_record.caf",
            "\(sysBase)/system/SentMessage.caf"
        ])
        self.softTapURL = Self.firstExistingURL([
            "\(sysBase)/system/head_gestures_partial_nod.caf",
            "\(sysBase)/system/Media Keys.aif"
        ])
        self.allDoneURL = Self.firstExistingURL([
            "\(sysBase)/system/head_gestures_double_nod.caf",
            "\(sysBase)/system/acknowledgment_sent.caf"
        ])
        self.reminderURL = Self.firstExistingURL([
            "/System/Library/Sounds/Bottle.aiff"
        ])

        if let grainURL = paperTearGrainURL {
            for _ in 0..<4 {
                if let player = try? AVAudioPlayer(contentsOf: grainURL) {
                    player.enableRate = true
                    player.prepareToPlay()
                    tearGrainPlayers.append(player)
                }
            }
        }
    }

    private static func firstExistingURL(_ paths: [String]) -> URL? {
        for path in paths where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private static func locateBundledAudio(named name: String, ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) {
            return url
        }
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/\(name).\(ext)")
        if FileManager.default.fileExists(atPath: cwdURL.path) {
            return cwdURL
        }
        return nil
    }

    /// Plays any .caf / .aif / .aiff / .m4a cleanly via AVAudioPlayer (reliable for all CoreAudio formats).
    private func playAudioFile(_ url: URL?, volume: Float, rate: Float = 1.0, fallbackSystemSound: String? = nil) {
        // Prune finished players so activePlayers never grows unbounded
        activePlayers.removeAll { !$0.isPlaying }

        if let url, let player = try? AVAudioPlayer(contentsOf: url) {
            player.volume = volume
            if abs(rate - 1.0) > 0.01 {
                player.enableRate = true
                player.rate = rate
            }
            player.prepareToPlay()
            player.play()
            activePlayers.append(player)
            return
        }

        if let fallback = fallbackSystemSound,
           let orig = NSSound(named: NSSound.Name(fallback)),
           let copy = orig.copy() as? NSSound {
            copy.volume = volume
            copy.play()
        }
    }

    /// Real recorded receipt printer printing + paper tear (~1.30s) for explicit print replay / batch print
    func playFullReceiptPrint(enabled: Bool) {
        guard enabled, let url = fullPrintURL else { return }
        activePrintSound?.stop()
        guard let sound = NSSound(contentsOf: url, byReference: true) else { return }
        sound.volume = 0.65
        activePrintSound = sound
        sound.play()
    }

    /// Soft paper brush when expanding / collapsing / switching receipts (user choice: 纸片轻拂)
    func playPaperSlide(enabled: Bool, isCollapse: Bool = false) {
        guard enabled else { return }
        playAudioFile(
            paperSlideURL ?? shortFeedURL,
            volume: isCollapse ? 0.36 : 0.44,
            rate: isCollapse ? 1.12 : 1.0
        )
    }

    /// Kept for short feed calls (now uses the user's soft spatial tap / paper brush instead of loud motor)
    func playShortLineFeed(enabled: Bool) {
        playPaperSlide(enabled: enabled, isCollapse: false)
    }

    /// Light crisp micro-chime when adding a new todo via Enter (user choice: L5 begin_record.caf)
    func playAddItem(enabled: Bool) {
        guard enabled else { return }
        playAudioFile(addItemURL, volume: 0.62, fallbackSystemSound: "Tink")
    }

    /// Subtle spatial tactile tap for dropping a dragged todo or picking a color (user choice: 苹果空间轻叩)
    func playSoftTap(enabled: Bool) {
        guard enabled else { return }
        playAudioFile(softTapURL, volume: 0.72, fallbackSystemSound: "Pop")
    }

    /// Real-time progressive paper-tearing micro-grain synced to live hand pull across cutter teeth.
    func playTearStep(progress: CGFloat, enabled: Bool) {
        guard enabled, !tearGrainPlayers.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTearGrainTime >= 0.052 else { return }
        lastTearGrainTime = now

        let clamped = max(0.0, min(1.0, progress))
        let player = tearGrainPlayers[nextTearGrainIndex]
        nextTearGrainIndex = (nextTearGrainIndex + 1) % tearGrainPlayers.count

        player.stop()
        player.currentTime = 0
        player.rate = Float(0.90 + clamped * 0.28)
        player.volume = Float(0.38 + clamped * 0.24)
        player.play()
    }

    /// Real recorded crisp thermal-paper final detachment tear (~0.23s)
    func playPaperTear(enabled: Bool) {
        guard enabled else { return }
        if let url = paperTearURL {
            playAudioFile(url, volume: 0.68)
            return
        }
        playPaperSlide(enabled: true, isCollapse: false)
    }

    /// Real recorded pen-on-paper ink stroke when crossing off a task (user choice: 笔划纸面 4)
    func playPenStrike(enabled: Bool) {
        guard enabled else { return }
        playAudioFile(inkStrokeURL, volume: 0.62, fallbackSystemSound: "Tink")
    }

    /// Tactile double-tap confirmation when all today's items are done or voice finishes (user choice: 苹果双轻叩确认)
    func playStampThump(enabled: Bool) {
        guard enabled else { return }
        playAudioFile(allDoneURL, volume: 0.76, fallbackSystemSound: "Glass")
    }

    /// Warm hollow glass bottle knock for due reminders & clearing completed items (user choice: 空心玻璃瓶轻敲)
    func playReminderChime(enabled: Bool, soft: Bool = false) {
        guard enabled else { return }
        playAudioFile(reminderURL, volume: soft ? 0.30 : 0.45, fallbackSystemSound: "Bottle")
    }

    func stopPrintSound() {
        activePrintSound?.stop()
        activePrintSound = nil
    }
}
