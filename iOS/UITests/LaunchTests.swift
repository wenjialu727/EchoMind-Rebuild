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
        XCTAssertTrue(app.staticTexts["River bank"].firstMatch.waitForExistence(timeout: 15))
        capture("09-imported")
    }
}
