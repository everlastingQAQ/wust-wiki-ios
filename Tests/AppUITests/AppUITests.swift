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
    private func launch(theme: String = "light", type: String = "standard", seeded: Bool = true,
                        school: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-uiTestTheme", theme, "-uiTestDynamicType", type,
                               "-uiTestFixedDate", "2026-09-07T09:00:00+08:00"]
        if seeded { app.launchArguments += ["-uiTestSeedSampleSchedule", "-uiTestSeedSampleGrades"] }
        if school { app.launchArguments.append("-uiTestSeedSchoolSync") }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["校园"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    func testOfflineSchoolSyncPreviewAndLogout() {
        let app = launch(seeded: false, school: true)
        _ = find("today.highlight", in: app)
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(find("school.status", in: app).label.contains("2026-2027-1"))
        _ = find("school.gradeStatus", in: app)
        _ = find("school.term", in: app)
        capture("school-sync-light-standard")
        let logout = find("school.logout", in: app)
        if !logout.isHittable { app.swipeUp() }
        logout.tap()
        let confirm = app.buttons["确认退出并清除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        _ = find("school.login", in: app)
        app.tabBars.buttons["今日"].tap()
        _ = find("schedule.empty.add", in: app)
        XCTAssertFalse(app.descendants(matching: .any)["today.highlight"].exists)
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
            _ = find("today.highlight", in: app)
            XCTAssertEqual(find("today.week", in: app).label, "第 2 教学周")
            XCTAssertEqual(find("today.campus", in: app).label, "黄家湖")
            capture("today-\(theme)-\(type)")

            app.tabBars.buttons["课表"].tap()
            if type == "ax3" {
                _ = find("schedule.automaticList", in: app)
                _ = find("schedule.lesson.1.1", in: app)
                XCTAssertFalse(app.descendants(matching: .any)["schedule.grid"].exists)
            } else {
                _ = find("schedule.grid", in: app)
                _ = find("schedule.week", in: app)
                capture("schedule-\(theme)-standard")
                app.tabBars.buttons["校园"].tap()
                _ = find("campus.guides", in: app)
                XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
                capture("campus-\(theme)-standard")
            }
            if theme == "light" && type == "standard" {
                app.tabBars.buttons["我的"].tap()
                let gpa = find("profile.gpa", in: app)
                _ = find("settings.downloads", in: app)
                capture("profile-light-standard")
                gpa.tap()
                _ = find("gpa.all", in: app)
                _ = find("gpa.latest", in: app)
                capture("gpa-light-standard")
            }
            app.terminate()
        }
    }

    @MainActor
    func testUnconfirmedWeekAndCourseEditor() {
        let app = launch(seeded: false)
        XCTAssertEqual(find("today.week", in: app).label, "教学周待确认")
        find("schedule.confirmWeek", in: app).tap()
        _ = find("term.override", in: app)
        app.buttons["取消"].tap()
        find("schedule.empty.add", in: app).tap()
        _ = find("course.name", in: app)
        XCTAssertFalse(find("course.save", in: app).isEnabled)
    }

    @MainActor
    func testDiagnosticsAndVersionShortcut() {
        let app = launch()
        app.tabBars.buttons["我的"].tap()
        let diagnostics = app.buttons["settings.diagnosticsButton"]
        if !diagnostics.exists || !diagnostics.isHittable { app.swipeUp() }
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
        diagnostics.tap()
        XCTAssertTrue(app.staticTexts["diagnostics.report"].waitForExistence(timeout: 5))
        capture("diagnostics-light-standard")
        let clear = app.buttons["diagnostics.clear"]
        if !clear.exists || !clear.isHittable { app.swipeUp() }
        clear.tap()
        XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
        app.buttons["diagnostics.done"].tap()
        let version = app.buttons["settings.version"]
        if !version.exists || !version.isHittable { app.swipeDown() }
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        for _ in 0..<5 { version.tap() }
        XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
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
