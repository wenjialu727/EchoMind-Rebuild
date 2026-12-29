import SwiftUI
import PhotosUI
import UIKit

@MainActor
@Observable
final class PhotoEditor {
    private struct Candidate {
        let id: String
        let data: Data
        let upright: UIImage
    }
    private var original: Candidate?
    private var candidate: Candidate?
    private var savedRegion = PhotoRegion()
    private var token: PhotoScanToken?
    private let scanner = PrintedScanner()
    @ObservationIgnored private var work: Task<Void,Never>?

    var region = PhotoRegion()
    var problem: String?
    var proposed: String?
    var comparing = false
    var picking = false
    var selection: PhotosPickerItem?
    private(set) var thumbnail: UIImage?
    var scanning: Bool { token != nil }
    var upright: UIImage? { candidate?.upright }
    var changedImage: Bool { candidate?.id != original?.id || region != savedRegion }

    func restore(_ source:SavedPhoto,asset:String?) throws {
        guard let asset else { throw ImportFailure.invalid }
        let image = UIImage(cgImage:try SavedPhoto.preview(source.data))
        let small = try Self.display(source)
        thumbnail = small
        original = Candidate(id:asset,data:source.data,upright:image)
        savedRegion = source.region
        begin()
    }

    static func display(_ source:SavedPhoto) throws -> UIImage {
        let orientations: [UIImage.Orientation] = [.up,.right,.down,.left]
        guard orientations.indices.contains(source.region.turns) else { throw ScanFailure.image }
        return UIImage(cgImage:try SavedPhoto.preview(source.data,region:source.region),scale:1,
                       orientation:orientations[source.region.turns])
    }

    func begin() {
        cancel()
        candidate = original
        region = savedRegion
        problem = nil
    }

    func cancel() {
        token = nil
        work?.cancel()
        work = nil
        proposed = nil
    }

    func choose(_ item:PhotosPickerItem,flow:TextFlow) {
        guard !flow.busy, flow.screen == .adjusting else { return }
        cancel()
        problem = nil
        flow.busy = true
        selection = nil
        Task {
            defer { flow.busy = false }
            do {
                guard let data = try await item.loadTransferable(type:Data.self) else { throw ScanFailure.image }
                try await receive(data,flow:flow)
            } catch StoreLayout.Failure.capacity {
                problem = "存储空间不足，请释放空间后重新选图。旧稿未更改。"
            } catch {
                problem = "无法载入或保存这张图片。请检查存储空间，或选择已下载到本机的图片。"
            }
        }
    }

    /// PhotosPicker only supplies bytes. Initial import and replacement both validate the actual image.
    func receive(_ data:Data,flow:TextFlow) async throws {
        guard flow.photo === self, flow.screen == .adjusting else { throw ImportFailure.stale }
        cancel()
        let upright = UIImage(cgImage:try SavedPhoto.preview(data))
        if flow.draft.revision == 0 {
            let first = flow.draft
            let draft = try await flow.database.access {
                try $0.bindPhoto(first,data:data,region:PhotoRegion(),body:"")
            }
            flow.draft = draft
            try restore(SavedPhoto(data:data,region:PhotoRegion()),asset:draft.asset_id)
        } else {
            candidate = Candidate(id:UUID().uuidString,data:data,upright:upright)
            region = PhotoRegion()
        }
    }

    @discardableResult
    func scan(flow:TextFlow) -> Task<Void,Never>? {
        guard let candidate, flow.photo === self, flow.screen == .adjusting,
              !flow.busy, !scanning else { return nil }
        cancel()
        problem = nil
        let source = SavedPhoto(data:candidate.data,region:region)
        let request = PhotoScanToken(draft:flow.draft.id,revision:flow.draft.revision,asset:candidate.id,region:region)
        token = request
        work = Task {
            let result: Result<String,Error>
            do {
                let text = try await scanner.read(source.data,crop:source.region.crop,turns:source.region.turns)
                result = .success(text)
            } catch { result = .failure(error) }
            guard !Task.isCancelled, flow.screen == .adjusting, flow.photo === self,
                  let current = self.candidate,
                  request.matches(token,draft:flow.draft.id,revision:flow.draft.revision,
                                  asset:current.id,region:region) else { return }
            token = nil
            switch result {
            case .success(let text):
                if flow.draft.body.isEmpty && current.id == original?.id { await apply(text,flow:flow) }
                else { proposed = text }
            case .failure(ScanFailure.empty):
                problem = "未识别到文字，请调整范围，或改用手填。"
            case .failure(ScanFailure.noEnglish):
                problem = "未检测到英文字母，可重新取区或手动填写。"
            case .failure:
                problem = "英文识别失败。可调整选区后重试，或手动填写。"
            }
        }
        return work
    }

    func save(_ text:String,flow:TextFlow) {
        Task { await apply(text,flow:flow) }
    }

    func apply(_ text:String,flow:TextFlow) async {
        guard let candidate, flow.photo === self, flow.screen == .adjusting, !flow.busy, !scanning else { return }
        let base = flow.draft
        let source = SavedPhoto(data:candidate.data,region:region)
        let replace = changedImage
        flow.busy = true
        problem = nil
        defer { flow.busy = false }
        do {
            let value = try await flow.database.access { store in
                if replace { return try store.bindPhoto(base,data:source.data,region:source.region,body:text) }
                return try store.persist(base,title:base.title,body:text)
            }
            flow.edit(value)
            try restore(source,asset:value.asset_id)
        } catch {
            proposed = text
            problem = "未能保存校对草稿。请检查存储后重试，上一份草稿仍保留。"
        }
    }
}
