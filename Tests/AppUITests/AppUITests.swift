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
                               "-uiTestFixedDate", "2026-09-07T09:41:00+08:00"]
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
        app.tabBars.buttons["个人"].tap()
        XCTAssertTrue(find("school.status", in: app).label.contains("2026-2027 · 第 1 学期"))
        capture("school-sync-light-standard")
        find("school.settings", in: app).tap()
        _ = find("school.gradeStatus", in: app)
        _ = find("school.term", in: app)
        capture("school-settings-light-standard")
        find("school.settings.done", in: app).tap()
        let logout = find("school.logout", in: app)
        if !logout.isHittable { app.swipeUp() }
        logout.tap()
        let confirm = app.buttons["确认退出并清除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        _ = find("school.login", in: app)
        app.tabBars.buttons["首页"].tap()
        _ = find("today.sync", in: app)
        XCTAssertFalse(app.descendants(matching: .any)["today.highlight"].exists)
        capture("today-unsynced-light-standard")
    }

    /// Signed out, 成绩查询 asks for a login first. Signed in, it opens the synced grades.
    @MainActor
    func testGradeLookupFollowsTheAccount() {
        let guest = launch(seeded: false)
        reveal("home.grades", in: guest).tap()
        _ = find("school.username", in: guest)
        guest.buttons["取消"].tap()
        reveal("home.times", in: guest).tap()
        _ = find("times.section.1", in: guest)
        guest.terminate()

        let member = launch(seeded: false, school: true)
        reveal("home.grades", in: member).tap()
        XCTAssertTrue(member.navigationBars["成绩查询"].waitForExistence(timeout: 5))
        _ = find("school.grade.row", in: member)
    }

    @MainActor
    private func find(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), identifier)
        return element
    }

    /// Lists create rows as they scroll, and a row behind the tab bar cannot be tapped.
    @MainActor
    private func reveal(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        for _ in 0..<6 where !element.waitForExistence(timeout: 1) || !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, identifier)
        return element
    }

    @MainActor
    func testOfflinePreview() {
        for (theme, type) in [("dark", "standard"), ("light", "ax3"), ("light", "standard")] {
            let app = launch(theme: theme, type: type)
            _ = find("today.highlight", in: app)
            XCTAssertEqual(find("today.schedule", in: app).label, "今日课表，第 2 周，打开完整课表")
            XCTAssertTrue(find("today.date", in: app).label.contains("9月7日"))
            capture("today-\(theme)-\(type)")

            app.tabBars.buttons["课表"].tap()
            if type == "ax3" {
                _ = find("schedule.automaticList", in: app)
                _ = find("schedule.lesson.1.1", in: app)
                XCTAssertFalse(app.descendants(matching: .any)["schedule.grid"].exists)
            } else {
                _ = find("schedule.grid", in: app)
                XCTAssertEqual(find("schedule.week", in: app).label, "第 2 周")
            }
            capture("schedule-\(theme)-\(type)")

            app.tabBars.buttons["校园"].tap()
            _ = find("campus.category", in: app)
            let guide = find("guide./campus/accommodation", in: app)
            // Search opens on demand and never takes room on the page.
            _ = find("campus.searchButton", in: app)
            XCTAssertFalse(app.descendants(matching: .any)["campus.search"].exists)
            capture("campus-\(theme)-\(type)")
            if type == "ax3" {
                guide.tap()
                _ = find("guide.offline", in: app)
                capture("guide-light-ax3")
            }
            app.tabBars.buttons["个人"].tap()
            _ = find("school.login", in: app)
            capture("profile-\(theme)-\(type)")
            if theme == "light" && type == "standard" {
                _ = find("settings.downloads", in: app)
                app.tabBars.buttons["首页"].tap()
                reveal("home.gpa", in: app).tap()
                _ = find("gpa.all", in: app)
                _ = find("gpa.latest", in: app)
                capture("gpa-light-standard")
            }
            app.terminate()
        }
    }

    @MainActor
    func testWeekNavigationAndClashingCourses() {
        let app = launch()
        app.tabBars.buttons["课表"].tap()
        find("schedule.tile.5.5.0", in: app).tap()
        let rows = app.descendants(matching: .any).matching(identifier: "slot.course.5")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        for name in ["艺术鉴赏", "工程制图"] {
            XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists, name)
        }
        capture("schedule-conflict-light-standard")
        find("course.close", in: app).tap()

        find("schedule.week", in: app).tap()
        _ = find("schedule.weekStrip", in: app)
        capture("weeks-light-standard")
        find("schedule.week.3", in: app).tap()
        waitForWeek(3, in: app)
        find("schedule.current", in: app).tap()
        waitForWeek(2, in: app)
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["schedule.current"])
        waitForExpectations(timeout: 5)

        // A swipe turns one page. The tab keeps the week last shown, and the card on 首页 returns
        // to the current one.
        find("schedule.grid", in: app).swipeLeft()
        waitForWeek(3, in: app)
        app.tabBars.buttons["首页"].tap()
        app.tabBars.buttons["课表"].tap()
        _ = find("schedule.current", in: app)
        app.tabBars.buttons["首页"].tap()
        find("today.schedule", in: app).tap()
        waitForWeek(2, in: app)
        XCTAssertTrue(app.tabBars.buttons["课表"].isSelected)
    }

    @MainActor
    private func waitForWeek(_ week: Int, in app: XCUIApplication) {
        let title = find("schedule.week", in: app)
        expectation(for: NSPredicate(format: "label == %@", "第 \(week) 周"), evaluatedWith: title)
        waitForExpectations(timeout: 5)
    }

    /// Row 4 of Monday is free in week 2.
    @MainActor
    func testHoldingAnEmptyPlaceStartsACourse() {
        let app = launch()
        app.tabBars.buttons["课表"].tap()
        // The element spans the screen, so the offset includes the page margin.
        find("schedule.grid", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.72)).press(forDuration: 1)
        _ = find("course.name", in: app)
        XCTAssertTrue(app.staticTexts["第 7 节"].exists || app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "第 7 节", "第 7 节")).firstMatch.exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["schedule.grid"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDayCardExpandsAndOpensDetails() {
        let app = launch()
        XCTAssertTrue(find("today.highlight", in: app).label.contains("上课中 · 高等数学"))
        XCTAssertFalse(app.descendants(matching: .any)["today.course.5"].exists)
        find("today.expand", in: app).tap()
        _ = find("today.course.3", in: app)
        _ = find("today.course.5", in: app)
        capture("today-expanded-light-standard")
        find("today.expand", in: app).tap()
        find("today.highlight", in: app).tap()
        _ = find("course.edit", in: app)
        capture("course-light-standard")
        find("course.close", in: app).tap()
    }

    @MainActor
    func testHomeEditorHidesAndRestoresASection() {
        let app = launch()
        find("home.edit", in: app).tap()
        let row = find("home.editor.section.study", in: app)
        capture("home-editor-light-standard")
        // The row is a switch that contains the switch control.
        let control = row.switches.firstMatch
        (control.exists ? control : row).tap()
        find("home.editor.done", in: app).tap()
        _ = find("home.dorm", in: app)
        XCTAssertFalse(app.descendants(matching: .any)["home.gpa"].exists)
        find("home.edit", in: app).tap()
        find("home.editor.reset", in: app).tap()
        find("home.editor.done", in: app).tap()
        _ = find("home.gpa", in: app)
    }

    @MainActor
    func testCampusTopics() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        for (topic, row) in [("campus", "campus.majors"), ("study", "campus.contests"), ("life", "campus.food"),
                             ("coder", "campus.blogs"), ("about", "campus.web./about")] {
            let segment = find("campus.topic.\(topic)", in: app)
            segment.tap()
            _ = find(row, in: app)
            XCTAssertTrue(segment.isSelected, topic)
            XCTAssertGreaterThanOrEqual(find("campus.category", in: app).frame.height, 40)
        }
        XCTAssertFalse(app.descendants(matching: .any)["guide./campus/accommodation"].exists)
        capture("campus-about-light-standard")
    }

    @MainActor
    func testGradesCanBeChosen() {
        let app = launch()
        reveal("home.gpa", in: app).tap()
        let average = find("gpa.latest", in: app)
        XCTAssertTrue(average.label.contains("3.78"))
        // The older attempt of 高等数学 stands right below the latest one.
        app.buttons.matching(identifier: "grade.toggle").element(boundBy: 1).tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "3.43"), evaluatedWith: average)
        waitForExpectations(timeout: 5)
        app.buttons.matching(identifier: "grade.row").firstMatch.tap()
        _ = find("grade.name", in: app)
    }

    @MainActor
    func testUnconfirmedWeekAndCourseEditor() {
        let app = launch(seeded: false)
        _ = find("today.sync", in: app)
        app.tabBars.buttons["课表"].tap()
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
        app.tabBars.buttons["个人"].tap()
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
        reveal("settings.about", in: app).tap()
        let version = app.buttons["settings.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        for _ in 0..<5 { version.tap() }
        XCTAssertTrue(app.staticTexts["diagnostics.empty"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOfflineSearchOpensEnrollment() {
        let app = launch()
        app.tabBars.buttons["校园"].tap()
        find("campus.searchButton", in: app).tap()
        let search = find("campus.search", in: app)
        search.tap()
        search.typeText("入学")
        _ = find("campus.result./campus/enrollment", in: app)
        capture("campus-search-light-standard")
        find("campus.result./campus/enrollment", in: app).tap()
        XCTAssertTrue(app.navigationBars["新生入学办理"].waitForExistence(timeout: 5))
        _ = find("guide.offline", in: app)
        capture("guide-light-standard")
        app.navigationBars.buttons.firstMatch.tap()
        find("campus.searchCancel", in: app).tap()
        _ = find("campus.category", in: app)
    }

    @MainActor
    func testCurriculaDirectory() {
        let app = launch()
        reveal("home.curricula", in: app).tap()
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
        find("campus.topic.study", in: app).tap()
        reveal("campus.contests", in: app).tap()
        let older = app.buttons["2024"]
        XCTAssertTrue(older.waitForExistence(timeout: 5))
        _ = find("contest.2025-1", in: app)
        capture("contests-2025-light-standard")
        older.tap()
        _ = find("contest.2024-1", in: app)
        capture("contests-2024-light-standard")
        app.buttons["2025"].tap()
        _ = find("contest.2025-1", in: app)
    }

    @MainActor
    func testFoodUnavailableOpensOfflineGuide() {
        let app = launch()
        reveal("home.food", in: app).tap()
        find("food.offlineGuide", in: app).tap()
        XCTAssertTrue(app.navigationBars["快递与外卖"].waitForExistence(timeout: 5))
    }
}
