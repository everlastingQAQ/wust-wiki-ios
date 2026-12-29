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
    private func launch(theme: String = "light", type: String = "standard") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-uiTestTheme", theme, "-uiTestDynamicType", type,
                               "-uiTestFixedDate", "2026-09-07T09:00:00+08:00"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["校园"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func find(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), identifier)
        return element
    }

    @MainActor
    func testOfflinePreview() {
        for (theme, type) in [("dark", "standard"), ("light", "ax3"), ("light", "standard")] {
            let app = launch(theme: theme, type: type)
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
            } else {
                app.tabBars.buttons["校园"].tap()
                _ = find("campus.guides", in: app)
                XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
                capture("campus-\(theme)-standard")
            }
            if theme == "light" && type == "standard" {
                app.tabBars.buttons["设置"].tap()
                let diagnostics = app.buttons["settings.diagnosticsButton"]
                XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
                _ = find("settings.downloads", in: app)
                capture("settings-light-standard")
                if !diagnostics.isHittable { app.swipeUp() }
                diagnostics.tap()
                XCTAssertTrue(app.staticTexts["diagnostics.report"].waitForExistence(timeout: 5))
                capture("diagnostics-light-standard")
                let clear = app.buttons["diagnostics.clear"]
                if !clear.exists || !clear.isHittable { app.swipeUp() }
                clear.tap()
                XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
                app.buttons["diagnostics.done"].tap()
                let version = app.buttons["settings.version"]
                XCTAssertTrue(version.waitForExistence(timeout: 5))
                if !version.isHittable { app.swipeDown() }
                for _ in 0..<5 { version.tap() }
                XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    @MainActor
    func testOfflineSearchOpensEnrollment() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("入学")
        find("campus.result./campus/enrollment", in: app).tap()
        XCTAssertTrue(app.navigationBars["新生入学办理"].waitForExistence(timeout: 5))
        _ = find("guide.offline", in: app)
        capture("guide-light-standard")
    }

    @MainActor
    func testCurriculaDirectory() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        find("campus.curricula", in: app).tap()
        _ = find("curricula.college", in: app)
        _ = find("curriculum.4262169dae945fba", in: app)
        capture("curricula-light-standard")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("功能材料")
        find("curriculum.5a53f1d388ebafa2", in: app).tap()
        XCTAssertTrue(app.staticTexts["暂无附件"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testContestEditions() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        find("campus.contests", in: app).tap()
        let years = app.segmentedControls.firstMatch
        XCTAssertTrue(years.waitForExistence(timeout: 5))
        _ = find("contest.2025-1", in: app)
        capture("contests-2025-light-standard")
        years.buttons["2024"].tap()
        _ = find("contest.2024-1", in: app)
        capture("contests-2024-light-standard")
        years.buttons["2025"].tap()
        _ = find("contest.2025-1", in: app)
    }

    @MainActor
    func testFoodUnavailableOpensOfflineGuide() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        _ = find("campus.guides", in: app)
        let food = app.descendants(matching: .any).matching(identifier: "campus.food").firstMatch
        if !food.exists || !food.isHittable { app.swipeUp() }
        find("campus.food", in: app).tap()
        find("food.offlineGuide", in: app).tap()
        XCTAssertTrue(app.navigationBars["快递与外卖"].waitForExistence(timeout: 5))
    }
}
