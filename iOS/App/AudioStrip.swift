import SwiftUI
import AVFoundation

enum ListeningResource {
    static func resolve(_ key:String?, _ files:[URL]) -> URL? {
        guard key == "A01-v1", files.count == 1, let url = files.first,
              url.isFileURL, url.deletingPathExtension().lastPathComponent == key,
              ["m4a","wav"].contains(url.pathExtension) else { return nil }
        return url
    }
    static let url = resolve("A01-v1", ["m4a","wav"].compactMap {
        Bundle.main.url(forResource:"A01-v1", withExtension:$0)
    })
    static let durationMS: Int? = {
        guard let url, let audio = try? AVAudioPlayer(contentsOf:url),
              audio.duration.isFinite, audio.duration >= 0.001, audio.duration < Double(Int.max / 1000)
        else { return nil }
        return Int((audio.duration*1000).rounded())
    }()
    static var available: Bool { durationMS != nil }
}

struct ListeningButton: View {
    @Environment(StudyData.self) private var data
    var body: some View {
        Button { data.reading = ReaderDestination(material:"A01") } label: {
            HStack {
                Image(systemName:"headphones").font(.title2).foregroundStyle(Theme.listening)
                VStack(alignment:.leading) {
                    Text("听力体验").font(.headline)
                    Text(ListeningResource.available ? "河边的一天 · 带原文" : "仅原稿 · 可查词收藏").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Theme.blue)
            }.padding(16).background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).accessibilityIdentifier("sample.listen")
    }
}

extension ReaderModel {
    func loadSound() {
        guard let book,book.listening else { return }
        do {
            guard book.audioKey == "A01-v1", book.doc.body == ReadingBook.audioSample?.doc.body,
                  let url = ListeningResource.url
            else { throw LocalPlayer.Failure.unavailable }
            try player.open(url)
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
                Button("重试") { model.loadSound() }.frame(minHeight:44)
            }.padding(.horizontal,14).padding(.vertical,4)
                .background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,16)
        }
    }
}
