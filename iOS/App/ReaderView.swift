import SwiftUI
import UIKit

final class ReaderTextView: UITextView {
    private var revision: ReadingIndex?
    private var marks = [SourcePosition: String]()
    private var active: TextRange?
    private var fontSize: CGFloat = 0
    var choose: ((TextRange?) -> Void)?
    private var moving = false

    init(readerFrame: CGRect = .zero) {
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: readerFrame.width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: readerFrame, textContainer: container)
        textContainerInset = UIEdgeInsets(top: 20, left: 20, bottom: 24, right: 20)
        container.lineFragmentPadding = 0
        backgroundColor = .clear
        isEditable = false
        isSelectable = false
        accessibilityIdentifier = "reader.text"
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "下一个词并查词", target: self, selector: #selector(nextWord)),
            UIAccessibilityCustomAction(name: "上一个词并查词", target: self, selector: #selector(previousWord))
        ]
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches { moving = isDragging || isDecelerating }
        return super.hitTest(point, with: event)
    }

    @objc private func nextWord() -> Bool { moveWord(forward: true) }
    @objc private func previousWord() -> Bool { moveWord(forward: false) }

    func moveWord(forward: Bool) -> Bool {
        guard let revision, let target = revision.step(from: active, forward: forward),
              let choose, let word = target.slice(in: revision.text) else { return false }
        choose(target)
        scrollRangeToVisible(NSRange(location: target.start, length: target.length))
        if UIAccessibility.isVoiceOverRunning {
            let line = (revision.text as NSString).paragraphRange(for: NSRange(location: target.start, length: 0))
            let column = target.start - line.location + 1
            UIAccessibility.post(notification: .announcement, argument: "\(word)，段内位置 \(column)")
        }
        return true
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        guard !moving, !isDragging, !isDecelerating else { return }
        choose?(word(at: gesture.location(in: self)))
    }

    func apply(index: ReadingIndex, saved: [SourcePosition:String], selected: TextRange?, size: CGFloat) {
        let same = revision?.version == index.version && revision?.material == index.material
        if !same || fontSize != size || marks != saved {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 7
            let font = UIFont.systemFont(ofSize: size)
            let serif = font.fontDescriptor.withDesign(.serif) ?? font.fontDescriptor
            let body = NSMutableAttributedString(string: index.text, attributes: [
                .font: UIFont(descriptor: serif, size: size),
                .paragraphStyle: paragraph, .foregroundColor: UIColor(Theme.ink)])
            for mark in index.highlights(saved) {
                body.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue,
                                    .underlineColor: UIColor(Theme.blue)],
                                   range: NSRange(location: mark.start, length: mark.length))
            }
            attributedText = body
            revision = index
            marks = saved
            fontSize = size
            active = nil
        }
        guard active != selected else { return }
        if let old = active {
            textStorage.removeAttribute(.backgroundColor, range: NSRange(location: old.start, length: old.length))
        }
        active = nil
        if let word = selected, index.hit(word.start) == word {
            textStorage.addAttribute(.backgroundColor, value: UIColor(Theme.highlight),
                                     range: NSRange(location: word.start, length: word.length))
            active = word
        }
    }

    func box(for range: TextRange) -> CGRect? {
        guard revision?.hit(range.start) == range else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: range.start, length: range.length),
                                              actualCharacterRange: nil)
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            .offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
    }

    func word(at point: CGPoint) -> TextRange? {
        let p = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let glyph = layoutManager.glyphIndex(for: p, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1),
                                         in: textContainer).contains(p) else { return nil }
        return revision?.hit(layoutManager.characterIndexForGlyph(at: glyph))
    }
}

private struct ReaderSurface: UIViewRepresentable {
    let index: ReadingIndex
    @Binding var selection: TextRange?
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 20

    func makeUIView(context: Context) -> ReaderTextView { ReaderTextView() }
    func updateUIView(_ view: ReaderTextView, context: Context) {
        view.choose = { selection = $0 }
        view.apply(index: index, saved: [:], selected: selection, size: size)
    }
}

struct InteractiveReader: View {
    private let index: ReadingIndex
    @State private var selected: TextRange?
    @State private var entries = [DictionaryEntry]()
    @State private var status = "正在查词…"

    init(text: String, material: String = "D114", version: Int = 1) {
        index = ReadingIndex(text: text, material: material, version: version)
    }

    var body: some View {
        ReaderSurface(index: index, selection: Binding(get: { selected }, set: { next in
            guard next != selected else { return }
            entries = []
            status = "正在查词…"
            selected = next
        }))
        .safeAreaInset(edge: .bottom) {
            if let selected, let word = selected.slice(in: index.text) {
                VStack(alignment: .leading) {
                    HStack {
                        Text(word).font(.headline)
                        Spacer()
                        Button("收起") { self.selected = nil }.frame(minHeight: 44)
                    }
                    if entries.isEmpty {
                        Text(status).foregroundStyle(Theme.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(entries) { entry in
                                    Text("\(entry.lemma) · \(entry.pos)  \(entry.meaning)")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.frame(maxHeight: 160)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 12).background(Theme.surface)
                .task(id: selected) {
                    do {
                        let result = try await DictionaryService.shared.lookup(word)
                        guard !Task.isCancelled, self.selected == selected else { return }
                        entries = result
                        status = "离线词典未收录"
                    } catch {
                        guard !Task.isCancelled, self.selected == selected else { return }
                        status = "离线词典暂不可用"
                    }
                }
            }
        }
    }
}
