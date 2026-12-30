import XCTest
import UIKit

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
        for (key,title,file) in [("advice.settings","AI 与隐私","40-byok"),("settings.device","本机数据说明","27-device"),("settings.about","关于与许可","28-licenses")] {
            let link = app.descendants(matching:.any).matching(identifier:key).firstMatch
            XCTAssertTrue(link.waitForExistence(timeout:12))
            link.tap()
            let nav = app.navigationBars[title]
            XCTAssertTrue(nav.waitForExistence(timeout:12))
            if file == "40-byok" {
                XCTAssertTrue(app.secureTextFields["advice.key"].waitForExistence(timeout:12))
                XCTAssertTrue(app.buttons["advice.test"].exists)
                XCTAssertFalse(app.buttons["重新读取"].exists)
                XCTAssertFalse(app.buttons["advice.clear"].exists)
            }
            capture(file)
            nav.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout:12))
        }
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
        XCTAssertTrue(app.staticTexts["audio.missing"].waitForExistence(timeout:8) || app.buttons["audio.toggle"].exists)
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

    // Separate empty store, actual controls and real bundled dictionary, no preseeded scores.
    @MainActor
    func testD114LearningJourney() throws {
        try journey(live:false)
    }

    @MainActor
    func testDeepSeekLive() throws {
        try journey(live:true)
    }

    @MainActor
    private func journey(live:Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-EchoUITestStableFrames",live ? "-EchoDeepSeekLive":"-EchoCourseFlow"]
        app.launch()
        let bar = app.tabBars.firstMatch
        func capture(_ name:String) {
            let shot = XCTAttachment(screenshot:app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func press(_ id:String) {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout:20),id)
            XCTAssertTrue(control.wait(for:\.isEnabled,toEqual:true,timeout:15),id)
            control.tap()
        }
        func tab(_ title:String) {
            let button = bar.buttons[title]
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:20))
            button.tap()
        }
        press("sample.read")
        let text = app.textViews["reader.text"]
        XCTAssertTrue(text.waitForExistence(timeout:20))
        for (key,options,file) in [("bank%1:17:01::",String.CompareOptions(), "19-shore"),
                                    ("bank%1:14:00::",String.CompareOptions.backwards, "20-money")] {
            tapBank(text, options)
            press("lookup.advice")
            let send = app.buttons["advice.send"]
            if file == "19-shore" {
                XCTAssertTrue(send.wait(for:\.isHittable,toEqual:true,timeout:25))
                XCTAssertTrue(send.label.contains("同意"))
                if live {
                    XCTAssertTrue(app.staticTexts["advice.live"].waitForExistence(timeout:12))
                    capture("41-liveconsent")
                } else { capture("32-consent") }
                press("继续本地选择")
                XCTAssertTrue(send.wait(for:\.exists,toEqual:false,timeout:15))
                press("lookup.advice")
                XCTAssertTrue(send.wait(for:\.isHittable,toEqual:true,timeout:25))
                XCTAssertTrue(send.label.contains("同意"))
                send.tap()
            } else {
                XCTAssertFalse(send.exists)
            }
            let result = app.staticTexts["advice.recommend"]
            XCTAssertTrue(result.waitForExistence(timeout:live ? 50:25))
            if live {
                XCTAssertTrue(result.label.contains(file == "19-shore" ? "建议第 1 项":"建议第 2 项"))
                capture(file == "19-shore" ? "42-liveshore":"43-livemoney")
            } else {
                XCTAssertTrue(result.label.contains(file == "19-shore" ? "of the river":"to deposit cash"))
            }
            XCTAssertFalse(app.buttons["lookup.confirm"].isEnabled)
            capture(file == "19-shore" ? "33-shoreai":"35-moneyai")
            if file == "19-shore" {
                press("sense.bank%1:14:00::")
                XCTAssertTrue(result.wait(for:\.exists,toEqual:false,timeout:15))
                XCTAssertTrue(app.buttons["lookup.confirm"].isEnabled)
                capture("34-manual")
            }
            press("sense."+key)
            XCTAssertTrue(app.buttons["lookup.confirm"].wait(for:\.isEnabled,toEqual:true,timeout:12))
            capture(file)
            press("lookup.confirm")
            XCTAssertTrue(app.buttons["lookup.detail"].waitForExistence(timeout:15))
        }
        press("sample.close")
        tab("生词")
        XCTAssertTrue(app.buttons["word.open"].firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(app.buttons.matching(identifier:"word.open").count,2)
        capture(live ? "44-livecards":"21-senses")
        tab("复习")
        func waitForFeedback() {
            let next = app.buttons["review.next"].firstMatch
            XCTAssertTrue(next.wait(for:\.isHittable,toEqual:true,timeout:40))
            XCTAssertTrue(next.wait(for:\.isEnabled,toEqual:true,timeout:20))
        }
        func choose(_ id:String) {
            let option = app.buttons[id].firstMatch
            XCTAssertTrue(option.wait(for:\.isHittable,toEqual:true,timeout:30))
            XCTAssertTrue(option.wait(for:\.isEnabled,toEqual:true,timeout:20))
            option.tap()
            XCTAssertTrue(option.wait(for:\.isSelected,toEqual:true,timeout:30))
        }
        press("review.start")
        choose("review.option.1")
        capture("22-choice")
        press("review.submit")
        waitForFeedback()
        let retry = app.buttons["review.retry"].firstMatch
        if !retry.waitForExistence(timeout:8) { app.swipeUp() }
        XCTAssertTrue(retry.waitForExistence(timeout:25))
        capture("23-wrong")
        press("review.retry")
        choose("review.option.0")
        press("review.submit")
        waitForFeedback()
        XCTAssertTrue(app.staticTexts["review.corrected"].waitForExistence(timeout:15))
        capture("24-correction")
        press("review.next")
        choose("review.option.1")
        press("review.submit")
        waitForFeedback()
        press("review.next")
        let score = app.staticTexts["review.score"]
        XCTAssertTrue(score.waitForExistence(timeout:15))
        XCTAssertEqual(score.label,"1 / 2")
        capture("25-dual")
        app.terminate()
        app.launch()
        tab("复习")
        press("review.results")
        XCTAssertTrue(score.waitForExistence(timeout:15))
        XCTAssertEqual(score.label,"1 / 2")
        press("review.original")
        XCTAssertTrue(text.waitForExistence(timeout:15))
        capture("26-return")
        app.terminate()
        app.launch()
        func privacy() {
            press("settings.open")
            let link = app.descendants(matching:.any).matching(identifier:"advice.settings").firstMatch
            XCTAssertTrue(link.waitForExistence(timeout:20))
            link.tap()
        }
        privacy()
        press("advice.revoke")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:15))
        capture("36-revoke")
        let confirm = app.alerts.firstMatch.buttons.matching(identifier:"advice.confirmRevoke").firstMatch
        XCTAssertTrue(confirm.wait(for:\.isHittable,toEqual:true,timeout:15))
        confirm.tap()
        let revoked = app.staticTexts["advice.revoked"]
        XCTAssertTrue(revoked.waitForExistence(timeout:20))
        app.terminate()
        app.launch()
        privacy()
        XCTAssertTrue(revoked.waitForExistence(timeout:20))
        XCTAssertFalse(app.buttons["advice.revoke"].exists)
        capture("37-revoked")
        if live {
            press("advice.clear")
            let clear = app.alerts.firstMatch.buttons.matching(identifier:"advice.confirmClear").firstMatch
            XCTAssertTrue(clear.wait(for:\.isHittable,toEqual:true,timeout:15))
            clear.tap()
            XCTAssertTrue(app.staticTexts["advice.cleared"].waitForExistence(timeout:15))
            XCTAssertFalse(app.buttons["advice.clear"].exists)
            capture("45-liveclear")
        }
        app.terminate()
        app.launch()
        tab("生词")
        XCTAssertTrue(app.buttons["word.open"].firstMatch.waitForExistence(timeout:20))
        XCTAssertEqual(app.buttons.matching(identifier:"word.open").count,2)
    }

    @MainActor
    private func tapBank(_ text:XCUIElement,_ options:String.CompareOptions) {
        // Compute the two tap points with the same font and line wrapping as the visible reader.
        let article = "We sat on the bank of the river.\n\nLater, I went to the bank to deposit cash." as NSString
        let layout = NSLayoutManager()
        let column = NSTextContainer(size:CGSize(width:text.frame.width-40,height:.greatestFiniteMagnitude))
        column.lineFragmentPadding = 0
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 7
        let font = UIFont.systemFont(ofSize:22)
        let face = UIFont(descriptor:font.fontDescriptor.withDesign(.serif) ?? font.fontDescriptor,size:22)
        let storage = NSTextStorage(string:article as String,attributes:[.font:face,.paragraphStyle:style])
        storage.addLayoutManager(layout)
        layout.addTextContainer(column)
        layout.ensureLayout(for:column)
        let range = article.range(of:"bank",options:options)
        let glyphs = layout.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
        let box = layout.boundingRect(forGlyphRange:glyphs,in:column)
        text.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:20+box.midX,dy:20+box.midY)).tap()
    }

    @MainActor
    func testAdviceFailure() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-EchoUITestStableFrames","-EchoAIError"]
        app.launch()
        func press(_ name:String) {
            let b = app.buttons[name].firstMatch
            XCTAssertTrue(b.wait(for:\.isHittable,toEqual:true,timeout:25),name)
            b.tap()
        }
        func capture(_ name:String) {
            let shot = XCTAttachment(screenshot:app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        press("sample.read")
        let text = app.textViews["reader.text"]
        XCTAssertTrue(text.waitForExistence(timeout:20))
        tapBank(text,[])
        press("lookup.advice")
        press("advice.send")
        let note = app.staticTexts["advice.failure"]
        XCTAssertTrue(note.waitForExistence(timeout:25))
        XCTAssertTrue(note.label.contains("访问受限"))
        XCTAssertFalse(app.buttons["lookup.confirm"].isEnabled)
        capture("38-failure")
        press("sense.bank%1:17:01::")
        XCTAssertTrue(note.wait(for:\.exists,toEqual:false,timeout:15))
        press("lookup.confirm")
        XCTAssertTrue(app.buttons["lookup.detail"].waitForExistence(timeout:25))
        capture("39-recovery")
    }

    @MainActor
    func testSystemPhotoImport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-EchoUITestStableFrames","-EchoPhotoTest"]
        app.launch()
        func press(_ key:String) {
            let item = app.buttons[key].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:20),key)
            XCTAssertTrue(item.wait(for:\.isEnabled,toEqual:true,timeout:12),key)
            item.tap()
        }
        func keep(_ shot:XCUIScreenshot,_ name:String) {
            let a = XCTAttachment(screenshot:shot)
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        press("today.image")
        let screen = XCUIScreen.main
        // A cold PhotosUI service took >35s on the Intel simulator. The first
        // screenshot can predate the picker even when the call returns later.
        let end = Date().addingTimeInterval(150)
        var selected = false
        var samples = 0
        while Date() < end || samples < 3 {
            samples += 1
            let shot = screen.screenshot()
            if let image = shot.image.cgImage, let point = Self.fixtureCenter(image) {
                keep(shot,"29-system")
                app.coordinate(withNormalizedOffset:point).tap()
                selected = true
                break
            }
            RunLoop.current.run(until:Date().addingTimeInterval(0.45))
        }
        XCTAssertTrue(selected,"Missing synthetic album image. Seed a disposable simulator using Tools/ios.sh.")
        XCTAssertTrue(app.buttons["photo.read"].waitForExistence(timeout:60))
        press("photo.read")
        let body = app.textViews["import.body"]
        XCTAssertTrue(body.waitForExistence(timeout:75))
        let line = "We sat on the bank."
        XCTAssertEqual((body.value as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),line)
        keep(app.screenshot(),"30-calibration")
        press("import.study")
        let reader = app.textViews["reader.text"]
        XCTAssertTrue(reader.waitForExistence(timeout:20))
        app.terminate()
        app.launch()
        let material = app.buttons["reading.open"].firstMatch
        XCTAssertTrue(material.waitForExistence(timeout:20))
        XCTAssertEqual(material.label,line)
        material.tap()
        XCTAssertTrue(reader.waitForExistence(timeout:20))
        keep(app.screenshot(),"31-reopened")
    }

    private static func fixtureCenter(_ image:CGImage) -> CGVector? {
        let w = 180, h = w * image.height / image.width
        guard h > w, let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        func marker(_ x:Int,_ y:Int) -> Bool {
            let i = (y*w+x)*4
            return pixels[i] > 175 && pixels[i+1] < 95 && pixels[i+2] > 175
        }
        for y in 0..<(h-18) {
            var x = 0
            while x < w {
                if !marker(x,y) { x += 1; continue }
                let left = x
                while x < w && marker(x,y) { x += 1 }
                let span = x-left, mid = left+span/2, bottom = y+span*3/4
                if span >= 20 && bottom < h && marker(mid,bottom) && !marker(mid,y+span/2) {
                    return CGVector(dx:CGFloat(mid)/CGFloat(w),dy:CGFloat(y+span/2)/CGFloat(h))
                }
            }
        }
        return nil
    }
}
