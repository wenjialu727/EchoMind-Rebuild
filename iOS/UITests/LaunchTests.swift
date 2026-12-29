import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testFourTabsAndReturn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-EchoUITestStableFrames"]
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 12))
        XCTAssertEqual(bar.buttons.count, 4)

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        XCTAssertTrue(bar.buttons["今天"].isSelected)
        XCTAssertTrue(app.staticTexts["继续学习"].exists)
        let study = app.buttons["today.library"]
        XCTAssertTrue(study.waitForExistence(timeout: 20))
        XCTAssertGreaterThanOrEqual(study.frame.height, 44)
        XCTAssertGreaterThanOrEqual(study.frame.width, app.frame.width * 0.60)
        capture("01-today")
        app.buttons["settings.open"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        capture("02-settings")
        app.buttons["settings.close"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        for (title, file) in [("材料","03-library"), ("生词","04-words"), ("复习","05-review")] {
            let tab = bar.buttons[title]
            XCTAssertTrue(tab.wait(for: \.isHittable, toEqual: true, timeout: 10))
            tab.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
            XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 10))
            capture(file)
        }
        bar.buttons["今天"].tap()
        app.buttons["sample.read"].tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 5))
        capture("06-reading")
        app.buttons["sample.close"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.buttons["今天"].isSelected)

        let listen = app.buttons["sample.listen"]
        XCTAssertTrue(listen.waitForExistence(timeout:12))
        listen.tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts["audio.missing"].waitForExistence(timeout:8) || app.buttons["播放"].exists)
        capture("13-listening")
        app.buttons["reading.close"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout:12))
        let start = app.buttons["today.import"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let body = app.textViews["import.body"]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        body.tap()
        body.typeText("River bank")
        let save = app.buttons["import.study"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        capture("08-text")
        save.tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 20))
        app.buttons["import.close"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertTrue(bar.buttons["今天"].isSelected)
        let imported = app.buttons["reading.open"].firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 15))
        XCTAssertEqual(imported.label,"River bank")
        capture("09-imported")

        imported.tap()
        let text = app.textViews["reader.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 15))
        text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 100,dy: 33)).tap()
        let shore = app.buttons["sense.bank%1:17:01::"]
        XCTAssertTrue(shore.waitForExistence(timeout: 20))
        let advice = app.buttons["lookup.advice"]
        XCTAssertTrue(advice.wait(for:\.isHittable,toEqual:true,timeout:10))
        advice.tap()
        XCTAssertTrue(app.navigationBars["AI 辨义预览"].waitForExistence(timeout:10))
        capture("17-advice")
        app.buttons["继续本地选择"].tap()
        XCTAssertTrue(shore.wait(for:\.isHittable,toEqual:true,timeout:12))
        shore.tap()
        capture("10-lookup")
        app.buttons["lookup.confirm"].tap()
        XCTAssertTrue(app.buttons["lookup.detail"].waitForExistence(timeout: 15))
        app.buttons["reading.close"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 12))
        bar.buttons["生词"].tap()
        let card = app.buttons["word.open"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        let original = app.buttons["word.original"].firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 15))
        capture("11-card")
        original.tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 15))
        capture("12-origin")
        app.terminate()
        app.launch()
        XCTAssertTrue(bar.waitForExistence(timeout:20))
        bar.buttons["复习"].tap()
        func press(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:15),id)
            button.tap()
        }
        press("review.start")
        XCTAssertTrue(app.buttons["review.reveal"].waitForExistence(timeout:15))
        capture("14-prompt")
        press("review.reveal")
        XCTAssertTrue(app.buttons["review.known"].waitForExistence(timeout:12))
        app.terminate()
        app.launch()
        XCTAssertTrue(bar.waitForExistence(timeout:20))
        bar.buttons["复习"].tap()
        press("review.start")
        press("review.known")
        XCTAssertTrue(app.buttons["review.next"].waitForExistence(timeout:15))
        capture("15-feedback")
        press("review.next")
        XCTAssertTrue(app.staticTexts["review.score"].waitForExistence(timeout:15))
        capture("16-results")
    }
}
