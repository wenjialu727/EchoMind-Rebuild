import SwiftUI

struct ListeningButton: View {
    @Environment(StudyData.self) private var data
    var body: some View {
        Button { data.reading = ReaderDestination(material:"A01") } label: {
            HStack {
                Image(systemName:"headphones").font(.title2).foregroundStyle(Theme.blue)
                VStack(alignment:.leading) {
                    Text("听力体验").font(.headline)
                    Text("河边的一天 · 英文原稿").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Theme.blue)
            }.padding(16).background(Theme.surface,in:RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).accessibilityIdentifier("sample.listen")
    }
}

extension ReaderModel {
    func loadSound() {
        guard let book,book.listening else { return }
        do {
            guard book.audioKey == "A01-v1", book.doc.body == ReadingBook.audioSample?.doc.body,
                  let url = Bundle.main.url(forResource:"A01-v1",withExtension:"m4a")
                    ?? Bundle.main.url(forResource:"A01-v1",withExtension:"wav")
            else { throw LocalPlayer.Failure.unavailable }
            try player.open(url)
            duration = player.clock.duration
            seek(min(anchor,duration))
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
                        .frame(width:48,height:48).background(Theme.blue,in:Circle()).foregroundStyle(Theme.onBlue)
                }.accessibilityLabel(model.playing ? "暂停":"播放")
                VStack {
                    Slider(value:Binding(get:{drag ?? Double(model.anchor)},set:{drag = $0}),
                           in:0...Double(model.duration),onEditingChanged:{ editing in
                        if editing { model.stopSound() }
                        else { model.seek(Int(drag ?? Double(model.anchor))); drag = nil }
                    })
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
            }.padding(.horizontal).padding(.vertical,6)
        } else {
            HStack {
                Text("音频暂不可用，仍可阅读和收藏。").font(.subheadline)
                    .accessibilityIdentifier("audio.missing")
                Spacer()
                Button("重试") { model.loadSound() }.frame(minHeight:44)
            }.padding(.horizontal)
        }
    }
}
