import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

private final class WordTap: UITapGestureRecognizer {
    var begin: ((CGPoint) -> Void)?
    private var began: TimeInterval = 0
    var held = false
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        if let touch = touches.first {
            held = false
            began = touch.timestamp
            begin?(touch.location(in:view))
        }
        super.touchesBegan(touches,with:event)
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {
        if let touch = touches.first, touch.timestamp - began > 0.38 {
            held = true
        }
        super.touchesEnded(touches,with:event)
    }
}

final class ReaderTextView: UITextView {
    private var revision: ReadingIndex?
    private var marks = [SourcePosition: String]()
    private var spoken: TextRange?
    private var active: TextRange?
    private var fontSize: CGFloat = 0
    var choose: ((TextRange?) -> Void)?
    private var moving = false
    private var pressed: TextRange?
    private var baseY: CGFloat?
    private var lastSize: CGSize = .zero
    var anchor = 0
    var seekHistory = false
    var onLayout: ((Bool) -> Void)?
    var hasPages: Bool { contentSize.height > bounds.height + 1 }
    private var limit: CGFloat { max(0,contentSize.height - bounds.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.height > 0, revision != nil, bounds.size != lastSize {
            lastSize = bounds.size
            restore()
            let pages = hasPages
            Task { @MainActor [weak self] in self?.onLayout?(pages) }
        }
    }

    private func restore() {
        guard textStorage.length > 0, anchor >= 0, anchor < textStorage.length else { return }
        layoutManager.ensureLayout(for:textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at:anchor)
        let line = layoutManager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
        let y = line.minY + textContainerInset.top - (seekHistory ? bounds.height * 0.38 : textContainerInset.top)
        setContentOffset(CGPoint(x:0,y:min(limit,max(0,y))),animated:false)
    }

    func settled() -> (offset:Int,end:Bool) {
        let y = max(0,min(limit,contentOffset.y))
        baseY = active == nil ? nil : y
        let p = CGPoint(x:0,y:max(0,y - textContainerInset.top))
        var glyph = layoutManager.glyphIndex(for:p,in:textContainer)
        guard glyph < layoutManager.numberOfGlyphs else { return (anchor,false) }
        var line = NSRange()
        let frame = layoutManager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&line)
        if frame.minY + 0.5 < p.y && NSMaxRange(line) < layoutManager.numberOfGlyphs {
            glyph = NSMaxRange(line)
        } else { glyph = line.location }
        anchor = y < 1 ? 0 : layoutManager.characterIndexForGlyph(at:glyph)
        return (anchor,hasPages && y >= limit - 1)
    }

    func avoid(_ selected:TextRange?, height:CGFloat) {
        guard !seekHistory else { return }
        guard let selected, let box = box(for:selected) else {
            guard let original = baseY else { return }
            baseY = nil
            contentInset.bottom = 0
            setContentOffset(CGPoint(x:0,y:min(original,limit)),animated:false)
            return
        }
        if baseY == nil { baseY = min(limit,max(0,contentOffset.y)) }
        let safe = max(48,bounds.height - height - 16)
        let target = max(0,box.maxY - safe)
        if box.maxY > contentOffset.y + safe || box.minY < contentOffset.y {
            contentInset.bottom = max(0,target-limit)
            setContentOffset(CGPoint(x:0,y:target),animated:false)
        }
    }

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
        let tapper = WordTap(target:self,action:#selector(tap(_:)))
        tapper.begin = { [weak self] point in
            guard let self else { return }
            self.moving = self.moving || self.isDecelerating || self.isDragging
            self.pressed = self.moving ? nil : self.word(at:point)
        }
        addGestureRecognizer(tapper)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches {
            moving = isDragging || isDecelerating

        }
        return super.hitTest(point, with: event)
    }

    @objc private func nextWord() -> Bool { moveWord(forward: true) }
    @objc private func previousWord() -> Bool { moveWord(forward: false) }

    func moveWord(forward: Bool) -> Bool {
        guard let revision, let target = revision.step(from: active, forward: forward),
              let choose, let word = target.slice(in: revision.text) else { return false }
        choose(target)

        if UIAccessibility.isVoiceOverRunning {
            let line = (revision.text as NSString).paragraphRange(for: NSRange(location: target.start, length: 0))
            let column = target.start - line.location + 1
            UIAccessibility.post(notification: .announcement, argument: "\(word)，段内位置 \(column)")
        }
        return true
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        guard (gesture as? WordTap)?.held != true, !moving, !isDragging, !isDecelerating else { return }
        let end = word(at:gesture.location(in:self))
        if LookupGuard.accepts(start:pressed,end:end,moved:moving) { choose?(end) }
        else if pressed == nil && end == nil { choose?(nil) }
    }

    func apply(index: ReadingIndex, saved: [SourcePosition:String], selected: TextRange?, size: CGFloat, speaking: TextRange? = nil) {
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
            let reflow = fontSize != size
            let oldY = contentOffset.y
            attributedText = body
            revision = index
            marks = saved
            fontSize = size
            active = nil
            spoken = nil
            if reflow || !same {
                baseY = nil
                contentInset.bottom = 0
                lastSize = .zero
                setNeedsLayout()
            } else { setContentOffset(CGPoint(x:0,y:oldY),animated:false) }
        }
        if spoken != speaking {
            if let old = spoken {
                textStorage.addAttribute(.foregroundColor,value:UIColor(Theme.ink),range:NSRange(location:old.start,length:old.length))
            }
            spoken = speaking
            if let next = speaking,next.slice(in:index.text) != nil {
                textStorage.addAttribute(.foregroundColor,value:UIColor(Theme.blue),range:NSRange(location:next.start,length:next.length))
            }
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
        guard revision != nil else { return nil }
        let p = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let glyph = layoutManager.glyphIndex(for: p, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1),
                                         in: textContainer).contains(p) else { return nil }
        return revision?.hit(layoutManager.characterIndexForGlyph(at: glyph))
    }
}
