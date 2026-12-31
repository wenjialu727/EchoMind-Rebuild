import XCTest

final class VoiceEntryTests:XCTestCase {
    @MainActor
    func testVoiceEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-EchoUITestStableFrames"]
        app.launch()
        func capture(_ name:String) {
            let image = XCTAttachment(screenshot:app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        let audio = app.buttons["today.voice"]
        XCTAssertTrue(audio.waitForExistence(timeout:25))
        if !audio.isHittable { app.swipeUp() }
        XCTAssertTrue(audio.wait(for:\.isHittable,toEqual:true,timeout:10))
        capture("voice-home")
        audio.tap()
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout:12))
        XCTAssertTrue(app.buttons["voice.file"].exists)
        capture("voice-entry")
        app.navigationBars["新建听力"].buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(audio.wait(for:\.isHittable,toEqual:true,timeout:10))
    }
}
