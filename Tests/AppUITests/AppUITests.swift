import XCTest

final class AppUITests: XCTestCase {
    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testOfflinePreview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for (theme, type) in [("dark", "standard"), ("light", "ax3"), ("light", "standard")] {
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-uiTestTheme", theme, "-uiTestDynamicType", type,
                                   "-uiTestFixedDate", "2026-09-07T09:00:00+08:00"]
            app.launch()
            let elements = app.descendants(matching: .any)
            let week = elements["today.week"]
            XCTAssertTrue(week.waitForExistence(timeout: 10))
            XCTAssertEqual(week.label, "教学周待确认")
            XCTAssertEqual(elements["today.campus"].label, "黄家湖")
            XCTAssertEqual(app.staticTexts["today.disclaimer"].label, "学生维护 · 非学校官方应用")
            capture("today-\(theme)-\(type)")
            if type == "ax3" {
                app.swipeUp()
                XCTAssertTrue(app.staticTexts["today.schedule"].waitForExistence(timeout: 4))
            }
            if theme == "light" && type == "standard" {
                app.tabBars.buttons["设置"].tap()
                let diagnostics = app.buttons["settings.diagnosticsButton"]
                XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts["settings.privacy"].exists)
                capture("settings-light-standard")
                diagnostics.tap()
                XCTAssertTrue(app.staticTexts["diagnostics.report"].waitForExistence(timeout: 5))
                capture("diagnostics-light-standard")
                let clear = app.buttons["diagnostics.clear"]
                if !clear.isHittable { app.swipeUp() }
                clear.tap()
                XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
                app.buttons["diagnostics.done"].tap()
                let version = app.buttons["settings.version"]
                XCTAssertTrue(version.waitForExistence(timeout: 5))
                for _ in 0..<5 { version.tap() }
                XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }
}
