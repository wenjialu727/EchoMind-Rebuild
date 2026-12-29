import SwiftUI
import UIKit

@MainActor
@Observable
final class TextFlow {
    enum Screen { case checking, resume, adjusting, editing, duplicates, preview, reading }
    var photo = PhotoEditor()
    private var wantsImage = false
    var presented = false
    var menu = false
    var screen = Screen.checking
    var title = ""
    var body = ""
    var draft = TextDraft()
    var document: TextDocument?
    var notice: TextDocument?
    var matches: [TextDocument] = []
    var problem: String?
    var status = "尚未输入"
    var busy = false
    var composing = false
    var selection: NSRange?
    var study = false
    var words = 0
    @ObservationIgnored weak var editor: UITextView?
    @ObservationIgnored private var pending: Task<Void,Never>?
    @ObservationIgnored private var write: Task<Bool,Never>?
    let database:StudyDatabase

    init(database:StudyDatabase = .shared) { self.database = database }

    var input: TextInput { TextInput(title:title,body:body) }

    func start() { open(image:false) }
    func startImage() { open(image:true) }

    private func open(image:Bool) {
        guard !presented else { return }
        pending?.cancel()
        wantsImage = image
        photo.cancel()
        photo = PhotoEditor()
        problem = nil
        notice = nil
        document = nil
        matches = []
        presented = true
        load()
    }

    func load() {
        guard !busy else { return }
        busy = true
        screen = .checking
        problem = nil
        Task {
            defer { busy = false }
            do {
                if let saved = try await database.access({ try $0.fetchDraft() }) {
                    draft = saved
                    screen = .resume
                } else { begin() }
            } catch { problem = "草稿读取失败，请重试。不会覆盖已有内容。" }
        }
    }

    private func begin() {
        edit(TextDraft())
        if wantsImage { screen = .adjusting }
    }

    func resume() {
        guard !busy else { return }
        let saved = draft
        edit(saved)
        if saved.kind == "image" {
            busy = true
            Task {
                defer { busy = false }
                do {
                    let source = try await database.access { try $0.draftPhoto(saved) }
                    try photo.restore(source,asset:saved.asset_id)
                    if saved.body.isEmpty { screen = .adjusting }
                } catch {
                    problem = "原图不可用，已保留校对文字。可复制正文，或重新选择图片。"
                }
            }
        }
    }

    func adjustPhoto() {
        guard !busy, !composing else { return }
        busy = true
        pending?.cancel()
        Task {
            defer { busy = false }
            guard await flush() else { return }
            photo.begin()
            screen = .adjusting
        }
    }

    func edit(_ value: TextDraft) {
        draft = value
        title = value.title
        body = value.body
        selection = nil
        composing = false
        status = value.revision > 0 ? "草稿已保存" : "尚未输入"
        words = input.words
        problem = nil
        screen = .editing
    }

    func change() {
        guard screen == .editing, !busy else { return }
        pending?.cancel()
        problem = nil
        status = draft.revision > 0 && draft.kind == "text" && title.isEmpty && body.isEmpty ? "清空标题和正文会删除文本草稿" : "尚未保存"
        pending = Task {
            try? await Task.sleep(for:.milliseconds(360))
            guard !Task.isCancelled, !busy, !composing else { return }
            _ = await flush()
        }
    }

    // Allow typing while a write is in flight. Later writers wait for its returned revision.
    func flush() async -> Bool {
        while let prior = write { _ = await prior.value }
        guard screen == .editing, !composing else { return false }
        let t = title, b = TextInput.lines(body), base = draft
        words = TextInput(title:t,body:b).words
        if base.title.utf8.elementsEqual(t.utf8), base.body.utf8.elementsEqual(b.utf8) {
            status = base.revision == 0 ? "尚未输入" : "草稿已保存"
            return true
        }
        status = "正在保存草稿…"
        let operation = Task { @MainActor in
            defer { self.write = nil }
            do {
                if base.kind == "text" && t.isEmpty && b.isEmpty {
                    if base.revision > 0 { try await database.access { try $0.discard(base) } }
                    draft = TextDraft()
                } else {
                    draft = try await database.access { try $0.persist(base,title:t,body:b) }
                }
                if title.utf8.elementsEqual(t.utf8), TextInput.lines(body).utf8.elementsEqual(b.utf8) {
                    status = draft.revision == 0 ? "已清空文本草稿" : "草稿已保存"
                    problem = nil
                }
                return true
            } catch {
                status = "草稿尚未保存"
                problem = t.isEmpty && b.isEmpty && base.revision > 0 && base.kind == "text" ?
                    "清空失败，之前的草稿仍保留。请检查存储后重试。" : "无法保存草稿。请检查存储并重试，当前输入仍保留。"
                return false
            }
        }
        write = operation
        return await operation.value
    }

    func background() {
        guard presented, screen == .editing, !busy, !composing else { return }
        pending?.cancel()
        Task { _ = await flush() }
    }

    func exit(discard: Bool, restart: Bool = false, data: StudyData) {
        guard !busy, !composing else { return }
        busy = true
        pending?.cancel()
        Task {
            defer { busy = false }
            while let prior = write { _ = await prior.value }
            if discard {
                do {
                    let base = draft
                    if base.revision > 0 { try await database.access { try $0.discard(base) } }
                } catch { problem = "草稿未删除，请重试。"; return }
            } else if !(await flush()) { return }
            await data.refresh()
            photo.cancel()
            photo = PhotoEditor()
            if restart { begin() } else { presented = false }
        }
    }

    func submit(study: Bool, confirming: Bool = false, data: StudyData) {
        guard !busy, !composing, input.issue == nil else { return }
        busy = true
        pending?.cancel()
        self.study = study
        problem = nil
        Task {
            defer { busy = false }
            if !confirming { guard await flush() else { return } }
            let base = draft
            let frozen = confirming ? matches : nil
            do {
                let result = try await database.access { try $0.submit(base,study:study,confirmed:frozen) }
                switch result {
                case .duplicates(let values):
                    matches = values
                    if values.isEmpty {
                        screen = .editing
                        problem = "匹配材料已变化，请重新保存。"
                    } else { screen = .duplicates }
                case .saved(let value):
                    matches = []
                    photo = PhotoEditor()
                    data.libraryRoute.showImported(kind:"reading")
                    await data.refresh()
                    if study { document = value; screen = .reading }
                    else { notice = value; presented = false }
                }
            } catch {
                problem = "未能确认入库结果，请重试。已提交的材料不会重复创建。"
            }
        }
    }

    func previewMatch() {
        guard !busy, let expected = matches.first else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await database.access { try $0.document(expected.id) }
                guard value == expected else { throw ImportFailure.stale }
                document = value
                screen = .preview
            } catch {
                problem = "无法核对已有材料，请返回编辑后重新检查。"
            }
        }
    }

    func show(_ item: TextDocument) {
        document = item
        notice = nil
        screen = .reading
        presented = true
    }

    func paste() {
        guard let editor, !composing, !busy else { return }
        guard let raw = UIPasteboard.general.string,
              TextInput.inserting(raw,in:body,at:selection) != nil else {
            problem = "未能读取文字，请长按正文选择粘贴，或手动输入。"
            return
        }
        let range = selection ?? NSRange(location:body.utf16.count,length:0)
        editor.becomeFirstResponder()
        editor.selectedRange = range
        editor.insertText(TextInput.lines(raw))
    }
}
