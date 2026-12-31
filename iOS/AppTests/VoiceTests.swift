import XCTest
import AVFoundation
import GRDB
@testable import EchoMind

final class VoiceTests: XCTestCase {
    func testUpgradePreviouslyInstalledDatabase() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".sqlite")
        defer { try? FileManager.default.removeItem(at:file) }
        do {
            let queue = try DatabaseQueue(path:file.path)
            let original = try XCTUnwrap(Bundle.main.url(forResource:"001_initial",withExtension:"sql"))
            let sql = try String(contentsOf:original,encoding:.utf8)
            var migrator = DatabaseMigrator()
            migrator.registerMigration("001_initial") { db in try db.execute(sql:sql) }
            try migrator.migrate(queue)
            try queue.write { db in
                try db.execute(sql:"""
                    INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at)
                    VALUES ('first','reading','text','Old',1,'new',1,1);
                    INSERT INTO material_version VALUES ('first',1,'Old text.','x',1);
                    """)
            }
            try queue.close()
        }
        let upgraded = try UserStore(file:file)
        XCTAssertEqual(try upgraded.openBook("first").doc.body,"Old text.")
        XCTAssertFalse(try upgraded.hasVoice("first",version:1))
    }

    func testAudioCardPlaybackAndDeletion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = try UserStore.installed(in:dir)
        let wav = dir.appendingPathComponent("test.wav")
        do {
            let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:16000,channels:1))
            let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:48000))
            samples.frameLength = 48000
            samples.floatChannelData?[0].initialize(repeating:0,count:48000)
            let file = try AVAudioFile(forWriting:wav,settings:fmt.settings)
            try file.write(from:samples)
        }
        let audio = try Data(contentsOf:wav)
        let lines = [VoiceLine("A river bank.",0,1100),VoiceLine("A bank.",1500,3000)]
        let plan = try VoiceTimeline(lines,duration:3000)
        let id = UUID().uuidString
        try store.saveVoice(id:id,title:"Bank",recorded:true,media:audio,timeline:plan)
        try store.saveVoice(id:id,title:"Bank",recorded:true,media:audio,timeline:plan)
        XCTAssertThrowsError(try store.saveVoice(id:UUID().uuidString,title:"Copy",recorded:false,media:audio,timeline:plan))
        let book = try store.openBook(id)
        XCTAssertTrue(book.listening)
        XCTAssertEqual(try store.voice(id,version:1).timeline.body,book.doc.body)
        let saved = try store.collect(book,word:TextRange(start:17,length:4),choice:.personal("银行"),op:"voice1")
        let origin = try XCTUnwrap(store.card(saved.cardID).sources.first)
        XCTAssertEqual(try store.voiceReplay(origin).line.start,1500)
        XCTAssertEqual(try store.reloadBook(id).anchor,0)
        try store.eraseMaterial(store.inspectMaterial(id),op:"voice2")
        XCTAssertThrowsError(try store.voiceReplay(origin))
        let detached = try XCTUnwrap(store.card(saved.cardID).sources.first)
        XCTAssertNil(detached.live_id)
        XCTAssertEqual(detached.sentence,origin.sentence)
    }
}
