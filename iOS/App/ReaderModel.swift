import SwiftUI

@MainActor
@Observable
final class ReaderModel {
    var book: ReadingBook?
    var index: ReadingIndex?
    var current: TextRange?
    var context: ReadingContext?
    var entries: [DictionaryEntry] = []
    var selected: DictionaryEntry?
    var expanded = false
    var personal = false
    var draft = ""
    var composing = false
    var checking = false
    var unavailable = false
    var saving = false
    var askingDiscard = false
    var askingSeparate = false
    var askingFinish = false
    var problem: String?
    var saved: SavedWord?
    var detail: String?
    var long = false
    var percent = 0
    var atEnd = false
    var canUndo = false
    var anchor = 0
    private var operation = UUID().uuidString
    private var query = UUID()
    @ObservationIgnored private var deferred: (() -> Void)?
    @ObservationIgnored private var progress: Task<Void,Never>?
    private let db = StudyDatabase.shared
    private var data: StudyData?

    func open(_ id:String?, data:StudyData) async {
        self.data = data
        guard book == nil else { return }
        problem = nil
        do {
            let value = try await db.access { try $0.openBook(id) }
            book = value
            anchor = value.anchor
            index = ReadingIndex(text:value.doc.body,material:value.doc.id,version:value.doc.version)
            percent = ReadingMeter.percent(value.doc.body,anchor:value.anchor) ?? 0
            if !value.preview { await data.refresh() }
        } catch { problem = "无法打开正文，请返回后重试。" }
    }

    func moved(_ offset:Int, end:Bool) {
        guard let book, let count = ReadingMeter.percent(book.doc.body,anchor:offset) else { return }
        anchor = offset
        percent = end ? 100 : count
        atEnd = end
        if book.state == "active" && !saving { record() }
    }

    func record() {
        guard progress == nil, let book, book.state == "active", anchor != book.anchor else { return }
        progress = Task {
            defer { progress = nil }
            while let base = self.book, base.state == "active", base.anchor != anchor {
                let offset = anchor
                do {
                    self.book = try await db.access { try $0.checkpoint(base,anchor:offset) }
                } catch {
                    problem = "位置未保存，上次记录仍保留。"
                    return
                }
            }
            await data?.refresh()
        }
    }

    func complete() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            await progress?.value
            guard let base = book else { return }
            do {
                var value = base
                if base.state == "active" && base.anchor != anchor {
                    let target = anchor
                    value = try await db.access { try $0.checkpoint(base,anchor:target) }
                    book = value
                }
                let frozen = value
                book = try await db.access { try $0.completion(frozen,done:frozen.state != "done") }
                canUndo = book?.state == "done"
                problem = nil
                await data?.refresh()
            } catch { problem = "状态未更新，请重新打开材料核对。" }
        }
    }

    func protect(_ action: @escaping () -> Void) {
        guard !saving else { return }
        if personal && (LookupGuard.protect(draft) || composing) {
            deferred = action
            askingDiscard = true
        } else { action() }
    }

    func decision(discard:Bool) {
        let action = deferred
        deferred = nil
        if discard { action?() }
    }

    func pick(_ word:TextRange?) {
        guard current != word else { return }
        protect { [weak self] in self?.switchTo(word) }
    }

    func switchTo(_ word:TextRange?) {
        query = UUID()
        operation = UUID().uuidString
        current = word
        context = word.flatMap { index?.context($0) }
        personal = false
        draft = ""
        composing = false
        expanded = false
        selected = nil
        entries = []
        checking = false
        unavailable = false
        saved = nil
        problem = nil
        if word != nil { lookup() }
    }

    func lookup() {
        guard let index, let current, let surface = current.slice(in:index.text) else { return }
        let request = UUID()
        query = request
        checking = true
        unavailable = false
        Task {
            do {
                let result = try await DictionaryService.shared.lookup(surface)
                guard query == request else { return }
                entries = result
            } catch {
                guard query == request else { return }
                unavailable = true
            }
            checking = false
        }
    }

    var choice: WordChoice? {
        if personal {
            guard !composing,let value = LookupGuard.meaning(draft) else { return nil }
            return .personal(value)
        }
        return selected.map { .lex($0) }
    }

    func confirm(separate:Bool = false) {
        guard !saving,let current,let choice,context != nil else { return }
        saving = true
        let op = operation
        Task {
            defer { saving = false }
            await progress?.value
            guard let base = book else { return }
            do {
                let value = try await db.access {
                    try $0.collect(base,word:current,choice:choice,op:op,separate:separate)
                }
                book = value.book
                if base.preview {
                    let doc = value.book.doc
                    index = ReadingIndex(text:doc.body,material:doc.id,version:doc.version)
                }
                switchTo(nil)
                saved = value
                await data?.refresh()
            } catch LearningFailure.otherSense {
                askingSeparate = true
            } catch {
                problem = "收藏未确认。已保留选择，请重试。"
            }
        }
    }
}
