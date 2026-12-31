import SwiftUI

/// Review and source previews never change a material's progress.
@MainActor @Observable
private final class VoicePreview {
    static let shared = VoicePreview()
    private let player = LocalPlayer()
    private(set) var active:UUID?
    private var work:Task<Void,Never>?

    func stop(_ owner:UUID) {
        guard active == owner else { return }
        active = nil
        work?.cancel()
        work = nil
        player.unload()
    }

    func play(_ source:WordOrigin,owner:UUID,failed:@escaping @MainActor ()->Void) {
        if let previous = active { stop(previous) }
        active = owner
        work = Task {
            defer { stop(owner) }
            do {
                let clip = try await StudyDatabase.shared.access { try $0.voiceReplay(source) }
                guard !Task.isCancelled,active == owner else { return }
                try player.open(clip.media)
                guard clip.line.end <= player.clock.duration else { throw VoiceError.invalid }
                player.beginSeek()
                player.finishSeek(clip.line.start)
                let id = try player.play()
                while player.clock.playing {
                    try await Task.sleep(for:.milliseconds(12))
                    guard active == owner else { return }
                    player.refresh(id)
                    if player.clock.position >= clip.line.end { return }
                }
            } catch {
                if !Task.isCancelled { failed() }
            }
        }
    }
}

struct VoiceReplay:View {
    let source:WordOrigin
    @State private var owner = UUID()
    @State private var available = false
    @State private var failed = false
    @Environment(\.scenePhase) private var phase

    var body:some View {
        Group {
            if source.source_kind == "listening",let id = source.live_id {
                if available {
                    let preview = VoicePreview.shared
                    let playing = preview.active == owner
                    Button {
                        failed = false
                        if playing { preview.stop(owner) }
                        else { preview.play(source,owner:owner) { failed = true } }
                    } label: {
                        Label(playing ? "停止回听":failed ? "无法播放，重试":"回听原声",
                              systemImage:playing ? "stop.circle.fill":"waveform.circle")
                            .frame(minHeight:44)
                    }.buttonStyle(.borderless).accessibilityIdentifier("voice.replay")
                } else {
                    Color.clear.frame(height:0).task(id:source.id) {
                        let version = source.version_no
                        available = (try? await StudyDatabase.shared.access { try $0.hasVoice(id,version:version) }) == true
                    }
                }
            }
        }
        .onDisappear { VoicePreview.shared.stop(owner) }
        .onChange(of:phase) { _,next in if next != .active { VoicePreview.shared.stop(owner) } }
        .onChange(of:source.id) { _,_ in
            VoicePreview.shared.stop(owner)
            available = false
            failed = false
        }
    }
}
