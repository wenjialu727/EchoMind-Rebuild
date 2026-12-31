import UIKit
import AVFoundation

@MainActor
final class LocalPlayer: NSObject, AVAudioPlayerDelegate {
    enum Failure: Error { case unavailable }
    private var audio: AVAudioPlayer?
    private var token: UUID?
    private(set) var clock = PlaybackClock(duration: 0)
    var audible: Bool { audio?.isPlaying == true }

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupt(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(route(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(background(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    // Audio notifications may arrive outside the main actor. Never resume from an event.
    @objc private nonisolated func interrupt(_ note: Notification) {
        if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
            Task { @MainActor [weak self] in self?.pause() }
        }
    }
    @objc private nonisolated func route(_ note: Notification) {
        if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            Task { @MainActor [weak self] in self?.pause() }
        }
    }
    @objc private nonisolated func background(_ note: Notification) {
        Task { @MainActor [weak self] in self?.pause() }
    }

    func open(_ url: URL) throws {
        audio?.stop()
        audio = nil
        token = nil
        clock = PlaybackClock(duration: 0)
        guard url.isFileURL else { throw Failure.unavailable }
        try install(AVAudioPlayer(contentsOf:url))
    }

    func unload() {
        audio?.stop()
        audio = nil
        token = nil
        clock = PlaybackClock(duration:0)
    }

    func open(_ bytes:Data) throws {
        unload()
        try install(AVAudioPlayer(data:bytes))
    }

    private func install(_ next:AVAudioPlayer) throws {
        guard next.duration.isFinite, next.duration > 0, next.duration < Double(Int.max / 1000),
              next.prepareToPlay() else { throw Failure.unavailable }
        next.delegate = self
        audio = next
        clock = PlaybackClock(duration: Int((next.duration * 1000).rounded()))
    }

    func play() throws -> UUID {
        guard let audio, !clock.seeking, clock.duration > 0 else { throw Failure.unavailable }
        if clock.playing, let token { return token }
        let id = clock.play()
        audio.currentTime = Double(clock.position) / 1000
        guard audio.play() else { clock.pause(); throw Failure.unavailable }
        token = id
        return id
    }

    func refresh(_ id: UUID) {
        guard let audio, token == id else { return }
        clock.tick(Int((audio.currentTime * 1000).rounded()), id: id)
    }

    func pause() {
        audio?.pause()
        if let token { refresh(token) }
        token = nil
        clock.pause()
    }

    func beginSeek() { pause(); clock.beginSeek() }
    func finishSeek(_ value: Int) {
        guard let audio, clock.seeking else { return }
        let ms = max(0,min(value,clock.duration))
        audio.currentTime = Double(ms) / 1000
        clock.finishSeek(ms == clock.duration ? ms : Int((audio.currentTime * 1000).rounded()))
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let audio = self.audio, ObjectIdentifier(audio) == identity,
                  !audio.isPlaying, let id = self.token else { return }
            if flag { self.clock.tick(self.clock.duration, id: id) }
            self.clock.pause()
            self.token = nil
        }
    }
}
