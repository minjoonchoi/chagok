import XCTest

@MainActor final class ChagokUITests: XCTestCase {
    private func launch(_ options: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-testStore", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"] + options
        app.launch()
        return app
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    func testFriendSelectionPersists() {
        let app = launch(["-fixtures"])
        let picker = app.buttons["friendPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 6))
        let original = picker.value as? String
        let friends = ["토끼":"Rabbit","강아지":"Dog","고양이":"Cat","개미":"Ant"]
        defer {
            if let original, let key=friends[original], picker.isHittable {
                picker.tap()
                app.buttons["friend-"+key].tap()
            }
        }
        for (title,key) in friends {
            picker.tap()
            let item = app.buttons["friend-"+key]
            XCTAssertTrue(item.waitForExistence(timeout:4))
            item.tap()
            XCTAssertTrue(item.waitForNonExistence(timeout:4))
            XCTAssertEqual(picker.value as? String,title)
        }
        let last = picker.value as? String
        app.terminate()
        app.launch()
        XCTAssertTrue(picker.waitForExistence(timeout:6))
        XCTAssertEqual(picker.value as? String,last)
    }
    func testOneLineNeedsSave() {
        let app = launch()
        XCTAssertTrue(app.buttons["add"].waitForExistence(timeout: 6))
        app.buttons["add"].tap()
        let disclosure = app.buttons["한 줄로 입력"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        disclosure.tap()
        let sentence = app.textFields["sentence"]
        sentence.tap()
        sentence.typeText("어제 점심 김밥 5천 원 현금")
        app.buttons["fillEntry"].tap()
        let amount = app.textFields["won"]
        let filled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS '5,000'"), object: amount)
        wait(for: [filled], timeout: 5)
        XCTAssertTrue(app.buttons["save"].isEnabled)
        capture("28-sentence-preview")
        app.buttons["save"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 4))
    }

    func testCommandPreviewAndUndo() {
        let app=launch(["-fixtures"])
        XCTAssertTrue(app.buttons["add"].waitForExistence(timeout:6))
        app.swipeDown()
        let search=app.searchFields.firstMatch
        search.tap()
        search.typeText("봄식당 합계에서 빼줘")
        app.buttons["interpretSearch"].tap()
        let apply=app.buttons["applyEdit"]
        XCTAssertTrue(apply.waitForExistence(timeout:5))
        XCTAssertEqual(apply.label,"1건 변경하기")
        capture("30-change-preview")
        apply.tap()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout:5))
        app.buttons["실행 취소"].tap()
    }

    func testSingleBundleConfirmation() {
        let app=launch(["-fixtures","-bundle"])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout:6))
        app.buttons["reviewLink"].tap()
        let button=app.buttons["confirmBundle"]
        XCTAssertTrue(button.waitForExistence(timeout:6))
        if !button.isHittable {app.swipeUp()}
        capture("31-bundle")
        button.tap()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout:4))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(button.waitForExistence(timeout:5))
    }
    func testWeekendFilter() {
        let app = launch(["-fixtures"])
        XCTAssertTrue(app.segmentedControls["historyLayout"].waitForExistence(timeout: 6))
        app.swipeDown()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("지난달 주말에 2만 원 넘게 쓴 외식")
        app.buttons["interpretSearch"].tap()
        let conditions = app.staticTexts["activeConditions"].firstMatch
        XCTAssertTrue(conditions.waitForExistence(timeout: 4))
        XCTAssertTrue(conditions.label.contains("주말") && conditions.label.contains("20,001원"))
        capture("29-weekend-filter")
        app.buttons["조건 지우기"].tap()
        XCTAssertFalse(conditions.exists)
    }

    func testCashAndFirstLaunch() {
        let app = launch()
        XCTAssertTrue(app.buttons["직접 기록하기"].waitForExistence(timeout: 8))
        capture("01-empty")
        app.buttons["add"].tap()
        let field = app.textFields["won"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { field.tap() }
        field.typeText("5000")
        XCTAssertTrue(app.buttons["save"].isEnabled)
        capture("02-keypad")
        app.buttons["save"].tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS '5,000원'")).firstMatch.waitForExistence(
                timeout: 5))
        XCTAssertFalse(app.textFields["won"].exists)
        capture("03-saved")
    }
    func testCalendarSelectionAndMonthNavigation() {
        let app = launch(["-fixtures"])
        let layout = app.segmentedControls["historyLayout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 6))
        layout.buttons["달력"].tap()
        XCTAssertTrue(app.buttons["calendarDay-1"].waitForExistence(timeout: 4))
        app.buttons["이전 달"].tap()
        let sixteenth = app.buttons["calendarDay-16"]
        // In the previous month the first demo expense is at 00:00 on the 16th.
        let amount = NSPredicate(format: "label CONTAINS '13,800원'")
        wait(for: [XCTNSPredicateExpectation(predicate: amount, object: sixteenth)], timeout: 5)
        XCTAssertTrue(sixteenth.isSelected)
        let fifteenth = app.buttons["calendarDay-15"]
        fifteenth.tap()
        XCTAssertTrue(fifteenth.isSelected)
        capture("22-calendar")
        app.buttons["calendarDay-1"].tap()
        XCTAssertTrue(app.staticTexts["이날은 기록한 거래가 없어요."].waitForExistence(timeout: 5))
        for _ in 0..<3 where !layout.isHittable { app.swipeDown() }
        layout.buttons["목록"].tap()
        XCTAssertFalse(app.buttons["calendarDay-1"].exists)
        layout.buttons["달력"].tap()
        XCTAssertTrue(app.buttons["calendarDay-1"].isSelected)
        app.buttons["다음 달"].tap()
        XCTAssertTrue(app.buttons["calendarDay-1"].waitForExistence(timeout: 4))
    }

    func testReview() {
        let app = launch(["-fixtures"])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout: 6))
        capture("04-history")
        app.buttons["reviewLink"].tap()
        XCTAssertTrue(app.buttons["swipeExclude"].waitForExistence(timeout: 5))
        capture("05-duplicate")
        let card = app.descendants(matching: .any)["proposalCard"]
        card.swipeLeft()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout: 4))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(app.buttons["swipeExclude"].waitForExistence(timeout: 4))
    }
    func testInternalTransfer() {
        let app = launch(["-fixtures", "-transferPair"])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout: 6))
        app.buttons["reviewLink"].tap()
        XCTAssertTrue(app.staticTexts["내 계좌 간 이체인가요?"].waitForExistence(timeout: 5))
        capture("15-transfer")
        app.buttons["내 계좌 이체"].tap()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout: 5))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(app.staticTexts["내 계좌 간 이체인가요?"].waitForExistence(timeout: 5))
        app.buttons["toggleReviewMode"].tap()
        app.buttons["다른 거래"].tap()
        XCTAssertTrue(app.staticTexts["어떤 입금인가요?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["어떤 송금인가요?"].exists)
    }
    func testThemeAndCompactHistory() {
        let app = launch(["-fixtures"])
        let total = app.staticTexts["total"]
        let review = app.buttons["reviewLink"]
        XCTAssertTrue(review.waitForExistence(timeout: 7))
        XCTAssertTrue(review.isHittable)
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS '지출' AND label CONTAINS '원'"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 4))
        XCTAssertTrue(rows.element(boundBy: 1).isHittable)
        let sum = total.exists ? total.label : ""
        app.buttons["설정"].tap()
        app.descendants(matching: .any)["themePicker"].tap()
        for id in ["lilac", "mint", "peach"] {
            let option = app.buttons["theme-" + id]
            XCTAssertTrue(option.waitForExistence(timeout: 4))
            option.tap()
            XCTAssertTrue(option.isSelected)
            capture("16-theme-" + id)
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        if !sum.isEmpty { XCTAssertEqual(total.label, sum) }
    }
    func testCompareNoticeBeforeAndDuringEdit() {
        let app = launch(["-fixtures", "-proposals"])
        let review = app.buttons["reviewLink"]
        XCTAssertTrue(review.waitForExistence(timeout: 6))
        review.tap()
        let preview = app.descendants(matching: .any)["noticePreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(preview.label.contains("승인") || preview.label.contains("결제"))
        capture("26-notice-compare")
        let edit = app.buttons["editProposal"]
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(app.navigationBars["제안 수정"].waitForExistence(timeout: 5))
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        capture("27-notice-edit")
        app.buttons["적용"].tap()
        XCTAssertTrue(app.buttons["swipeConfirm"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["남은 제안 2건"].exists)
    }

    func testProposalReviewAndUndo() {
        let app = launch(["-fixtures", "-proposals"])
        let review = app.buttons["reviewLink"]
        XCTAssertTrue(review.waitForExistence(timeout: 6))
        review.tap()
        XCTAssertTrue(app.buttons["toggleReviewMode"].waitForExistence(timeout: 4))
        app.buttons["toggleReviewMode"].tap()
        let done = app.buttons["confirmProposals"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.label.contains("2건"))
        app.buttons["editProposal"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["save"].label, "적용")
        app.buttons["save"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 4))
        capture("17-proposal")
        done.tap()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout: 4))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 4))
    }
    func testRecurringChoiceStaysInDraft() {
        let app = launch(["-fixtures", "-recurring"])
        let link = app.buttons["reviewLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        link.tap()
        let choice = app.buttons["recurringChoice"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        capture("24-recurring-draft")
        choice.tap()
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
        wait(for: [picked], timeout: 5)
        XCTAssertTrue(app.staticTexts["남은 제안 1건"].exists)
        app.buttons["toggleReviewMode"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertTrue(choice.isSelected)
    }

    func testRecurringHistoryAndUndo() {
        let app = launch(["-fixtures", "-recurring"])
        let link = app.buttons["recurringReview"]
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        link.tap()
        let accept = app.buttons["acceptRecurring"]
        XCTAssertTrue(accept.waitForExistence(timeout: 5))
        XCTAssertTrue(accept.label.contains("2건"))
        capture("25-recurring-history")
        accept.tap()
        let undo = app.buttons["실행 취소"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(accept.exists)
        undo.tap()
        XCTAssertTrue(accept.waitForExistence(timeout: 5))
        app.buttons["declineRecurring"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["recurringDone"].waitForExistence(timeout: 5))
    }

    func testPresetChangesDraftWithoutEditor() {
        let app = launch(["-fixtures", "-proposals"])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout: 6))
        app.buttons["reviewLink"].tap()
        for kind in ["지출", "수입", "이체", "정산", "환불"] {
            let preset = app.buttons["preset-" + kind]
            XCTAssertTrue(preset.waitForExistence(timeout: 5))
            XCTAssertTrue(preset.isHittable)
        }
        XCTAssertTrue(app.buttons["preset-지출"].isSelected)
        app.buttons["preset-수입"].tap()
        let undo = app.buttons["실행 취소"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["preset-수입"].isSelected)
        XCTAssertFalse(app.textFields["won"].exists)
        XCTAssertTrue(app.staticTexts["남은 제안 2건"].exists)
        capture("21-kind-preset")
        undo.tap()
        let selected = NSPredicate(format: "selected == true")
        let restored = XCTNSPredicateExpectation(predicate: selected, object: app.buttons["preset-지출"])
        wait(for: [restored], timeout: 5)
        app.buttons["preset-정산"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        app.buttons["swipeConfirm"].tap()
        XCTAssertTrue(app.staticTexts["남은 제안 1건"].waitForExistence(timeout: 5))
    }

    func testSwipeRightAndUndo() {
        let app = launch(["-fixtures", "-proposals"])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout: 6))
        app.buttons["reviewLink"].tap()
        let card = app.descendants(matching: .any)["proposalCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        capture("20-swipe")
        card.swipeRight()
        XCTAssertTrue(app.staticTexts["남은 제안 1건"].waitForExistence(timeout: 5))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(app.staticTexts["남은 제안 2건"].waitForExistence(timeout: 5))
        app.buttons["나중에"].tap()
        app.buttons["swipeConfirm"].tap()
        XCTAssertTrue(app.buttons["다시 확인하기"].waitForExistence(timeout: 5))
    }
    func testPulseAndQuiz() {
        let app = launch(["-fixtures"])
        app.tabBars.buttons["분석"].tap()
        let pulse = app.descendants(matching: .any)["pulseDetails"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 5))
        pulse.tap()
        capture("18-pulse")
        pulse.tap()
        let answer = app.buttons["guess-식비"]
        for _ in 0..<4 where !answer.isHittable { app.swipeUp() }
        XCTAssertTrue(answer.isHittable)
        answer.tap()
        XCTAssertTrue(app.staticTexts["정답이에요!"].waitForExistence(timeout: 4))
        capture("19-quiz")
    }
    func testFood() {
        let app = launch(["-fixtures"])
        app.tabBars.buttons["분석"].tap()
        let link = app.buttons["category-식비"]
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        capture("06-analysis")
        link.tap()
        XCTAssertTrue(app.navigationBars["식비"].waitForExistence(timeout: 5))
        capture("07-food")
    }
    func testLocalAndAccessibility() {
        let app = launch([
            "-fixtures", "-AppleInterfaceStyle", "Dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        XCTAssertTrue(app.buttons["reviewLink"].waitForExistence(timeout: 7))
        capture("08-dark-accessibility")
        app.swipeUp()
        capture("09-accessibility-transactions")
        app.terminate()
        let normal = launch(["-fixtures"])
        XCTAssertTrue(normal.buttons["reviewLink"].waitForExistence(timeout: 7))
        capture("10-local")
    }
    func testSharedShortcutGuidance() {
        let app = launch(["-mockShortcutLaunch", "-haru.setup.source", "금융 앱 여러 개", "-haru.setup.attempts", ""])
        let entry = app.descendants(matching: .any)["setupEntry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let create = app.buttons["manualSetup"]
        for _ in 0..<3 where !create.isHittable { app.swipeUp() }
        create.tap()
        let status = app.descendants(matching: .any)["setupStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("첫 알림"))
        XCTAssertTrue(app.buttons["addFinanceApp"].exists)
    }
    func testGuidedSetupAndResume() {
        let app = launch([
            "-mockShortcutLaunch", "-haru.setup.source", "토스", "-haru.setup.manual", "NO",
            "-haru.setup.attempts", "",
        ])
        let guide = app.descendants(matching: .any)["setupEntry"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        guide.tap()
        let start = app.buttons["copySetup"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        capture("11-setup")
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["setupStatus"].waitForExistence(timeout: 5))
        capture("12-setup-waiting")
        app.buttons["연결 방법 다시 선택"].tap()
        XCTAssertTrue(app.buttons["manualSetup"].waitForExistence(timeout: 5))
        capture("13-manual")
        let mapping = app.descendants(matching: .any)["shortcutMapping"].firstMatch
        for _ in 0..<3 where !mapping.isHittable { app.swipeUp() }
        mapping.tap()
        XCTAssertTrue(app.staticTexts["알림 → 제목"].waitForExistence(timeout: 5)
            || app.staticTexts.containing(NSPredicate(format: "label CONTAINS '알림 → 제목'")).count > 0)
    }
    func testShortcutActivityAndCaptureRecovery() {
        let app = launch(["-fixtures", "-proposals", "-haru.setup.source", "거래 문자"])
        app.buttons["설정"].tap()
        app.descendants(matching: .any)["알림으로 거래 제안 받기"].firstMatch.tap()
        let stats = app.descendants(matching: .any)["shortcutDayStats"].firstMatch
        for _ in 0..<3 where !stats.isHittable { app.swipeUp() }
        XCTAssertTrue(stats.label.contains("제안 1건 저장"))
        stats.tap()
        capture("23-shortcut-activity")
        let recover = app.descendants(matching: .any)["recoverByCapture"].firstMatch
        for _ in 0..<3 where !recover.isHittable { app.swipeUp() }
        recover.tap()
        XCTAssertTrue(app.descendants(matching: .any)["choosePhotos"].waitForExistence(timeout: 6))
    }
    func testCaptureReviewAndCommit() {
        let app = launch(["-demoCapture"])
        let start = app.descendants(matching: .any)["captureImport"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        start.tap()
        XCTAssertTrue(app.buttons["toggleReviewMode"].waitForExistence(timeout: 6))
        app.buttons["toggleReviewMode"].tap()
        let save = app.buttons["confirmProposals"]
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        XCTAssertTrue(save.label.contains("1건"))
        capture("14-capture")
        save.tap()
        XCTAssertTrue(app.buttons["실행 취소"].waitForExistence(timeout: 5))
        app.buttons["실행 취소"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.label.contains("1건"))
    }
}
