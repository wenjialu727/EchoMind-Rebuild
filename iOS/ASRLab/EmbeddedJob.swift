import Foundation

/// A single detached task owns the context. Cancellation only sets a C atomic flag.
final class EmbeddedJob: @unchecked Sendable {
    private let handle: OpaquePointer
    init?() {
        guard let ptr = EMCreate() else { return nil }
        handle = ptr
    }
    deinit { EMRelease(handle) }
    func cancel() { EMAbort(handle) }

    func decode(model:URL, file:URL, duration:Int) -> VoiceTimeline? {
        let count = EMRun(handle,model.path,file.path)
        guard (1...256).contains(count) else { return nil }
        var rows:[VoiceLine] = []
        for index in 0..<count {
            guard let utf8 = EMText(handle,index),let text = String(validatingCString:utf8) else { return nil }
            rows.append(VoiceLine(text,Int(EMStart(handle,index)),Int(EMEnd(handle,index))))
        }
        return try? ASRSegmentCheck.plan(rows,duration:duration)
    }
}
