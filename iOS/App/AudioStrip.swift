import SwiftUI
import AVFoundation
import CryptoKit

/// An optional bundled pair. Old copies keep their own immutable text and never inherit different audio.
struct ListeningManifest: Decodable, Sendable {
    let title, transcript, sha256, textSHA256:String

    var key:String { "A01-v1-" + sha256 + "-" + textSHA256 }

    static func digest(_ data:Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }

    static func verified(_ json:Data,media:Data) -> Self? {
        guard !media.isEmpty, let entry = try? JSONDecoder().decode(Self.self,from:json),
              !entry.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              TextInput(title:entry.title,body:entry.transcript).issue == nil,
              TextInput.lines(entry.transcript).utf8.elementsEqual(entry.transcript.utf8),
              digest(media) == entry.sha256, digest(Data(entry.transcript.utf8)) == entry.textSHA256 else { return nil }
        return entry
    }

    func matches(key:String?,body:String) -> Bool {
        self.key == key && transcript.utf8.elementsEqual(body.utf8)
    }
}

enum ListeningResource {
    static func resolve(_ key:String?, _ files:[URL]) -> URL? {
        guard key == "A01-v1", files.count == 1, let url = files.first,
              url.isFileURL, url.deletingPathExtension().lastPathComponent == key,
              ["m4a","wav"].contains(url.pathExtension) else { return nil }
        return url
    }
    private static let files = ["m4a","wav"].compactMap {
        Bundle.main.url(forResource:"A01-v1", withExtension:$0)
    }
    private static let manifest:ListeningManifest? = {
        guard let source = resolve("A01-v1",files),
              let sidecar = Bundle.main.url(forResource:"A01-v1",withExtension:"json"),
              let json = try? Data(contentsOf:sidecar), let data = try? Data(contentsOf:source) else { return nil }
        return ListeningManifest.verified(json,media:data)
    }()
    static let url = resolve("A01-v1",manifest == nil ? [] : files)
    static let durationMS: Int? = {
        guard let url, let audio = try? AVAudioPlayer(contentsOf:url),
              audio.duration.isFinite, audio.duration >= 0.001, audio.duration < Double(Int.max / 1000)
        else { return nil }
        return Int((audio.duration*1000).rounded())
    }()
    static var active:ListeningManifest? { durationMS == nil ? nil : manifest }
    static var available: Bool { active != nil }
    static var title:String { active?.title ?? "河边的一天" }
    static var sampleKey:String { active?.key ?? "A01" }
}

struct ListeningButton: View {
    @Environment(StudyData.self) private var data
    var body: some View {
        Button { data.reading = ReaderDestination(material:"A01") } label: {
            HStack {
                Image(systemName:"headphones").font(.title2).foregroundStyle(Theme.listening)
                VStack(alignment:.leading) {
                    Text("听力体验").font(.headline)
                    Text(ListeningResource.available ? ListeningResource.title + " · 带原文" : "仅原稿 · 可查词收藏").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Theme.blue)
            }.padding(16).background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).accessibilityIdentifier("sample.listen")
    }
}

extension ReaderModel {
    func loadSound() async {
        guard let book,book.listening,!loadingSound else { return }
        loadingSound = true
        defer { loadingSound = false }
        do {
            if book.audioKey?.hasPrefix("voice:") == true {
                let id = book.doc.id, version = book.doc.version
                let asset = try await StudyDatabase.shared.access { try $0.voice(id,version:version) }
                guard !Task.isCancelled, asset.timeline.body.utf8.elementsEqual(book.doc.body.utf8)
                else { throw VoiceError.invalid }
                try player.open(asset.media)
                guard player.clock.duration == asset.timeline.duration else { throw VoiceError.invalid }
                timeline = asset.timeline
            } else {
                guard ListeningResource.active?.matches(key:book.audioKey,body:book.doc.body) == true,
                      let url = ListeningResource.url
                else { throw LocalPlayer.Failure.unavailable }
                try player.open(url)
            }
            duration = player.clock.duration
            guard anchor <= duration else { throw LocalPlayer.Failure.unavailable }
            seek(anchor)
        } catch { duration = 0 }
    }

    func toggleSound() {
        if playing { stopSound(); return }
        do {
            let id = try player.play()
            playing = true
            soundTick?.cancel()
            soundTick = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(200))
                    guard !Task.isCancelled,let self else { return }
                    player.refresh(id)
                    anchor = player.clock.position
                    guard player.clock.playing else { stopSound(); return }
                    if abs(anchor - (book?.anchor ?? 0)) >= 3000 { record() }
                }
            }
        } catch { stopSound(); duration = 0 }
    }

    func stopSound() {
        guard book?.listening == true, duration > 0 else { return }
        soundTick?.cancel()
        player.pause()
        playing = false
        anchor = player.clock.position
        atEnd = anchor == duration
        record()
    }

    func seek(_ value:Int) {
        guard duration > 0 else { return }
        soundTick?.cancel()
        playing = false
        player.beginSeek()
        player.finishSeek(value)
        anchor = player.clock.position
        atEnd = anchor == duration
        record()
    }
}

struct AudioStrip: View {
    let model: ReaderModel
    @State private var drag: Double?
    private func time(_ ms:Int) -> String { String(format:"%d:%02d",ms/60000,(ms/1000)%60) }
    var body: some View {
        if model.duration > 0 {
            HStack {
                Button { model.toggleSound() } label: {
                    Image(systemName:model.playing ? "pause.fill":"play.fill")
                        .frame(width:54,height:54).background(Theme.blue,in:Circle()).foregroundStyle(Theme.onBlue)
                }.accessibilityIdentifier("audio.toggle").accessibilityLabel(model.playing ? "暂停":"播放")
                VStack {
                    Slider(value:Binding(get:{drag ?? Double(model.anchor)},set:{drag = $0}),
                           in:0...Double(model.duration),onEditingChanged:{ editing in
                        if editing { model.stopSound() }
                        else { model.seek(Int(drag ?? Double(model.anchor))); drag = nil }
                    })
                    .accessibilityIdentifier("audio.position")
                    .accessibilityLabel("播放位置")
                    .accessibilityValue(time(model.anchor))
                    .accessibilityAdjustableAction { direction in
                        model.seek(model.anchor + (direction == .increment ? 5000 : -5000))
                    }
                    HStack {
                        Text(time(Int(drag ?? Double(model.anchor))))
                        Spacer()
                        Text(time(model.duration))
                    }.font(.caption.monospacedDigit())
                }
            }.padding(.horizontal,14).padding(.vertical,10)
                .background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:20)).padding(.horizontal,16)
        } else {
            HStack {
                Image(systemName:"headphones").foregroundStyle(Theme.listening).accessibilityHidden(true)
                Text("音频暂不可用，仍可阅读和收藏。").font(.subheadline)
                    .accessibilityIdentifier("audio.missing")
                Spacer()
                Button("重试") { Task { await model.loadSound() } }.disabled(model.loadingSound).frame(minHeight:44)
            }.padding(.horizontal,14).padding(.vertical,4)
                .background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,16)
        }
    }
}
