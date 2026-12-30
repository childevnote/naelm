//
//  NaelmUITests.swift
//  NaelmUITests
//
//  Created by 김동진 on 4/3/26.
//

import XCTest

final class NaelmUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation
    }

    @MainActor
    func testSignInShowsFriendlyErrorForRealFailureInjection() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-force-signout", "-ui-test-signin-error-generic"]
        app.launch()

        let friendlyError = app.staticTexts["로그인 중 문제가 발생했어요. 잠시 후 다시 시도해주세요."]
        XCTAssertTrue(friendlyError.waitForExistence(timeout: 8), "Expected friendly sign-in error message to appear")
        saveScreenshot("ui_signin_error", app: app)
    }

    @MainActor
    func testSignInSuppressesErrorForCanceledInjection() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-test-force-signout", "-ui-test-signin-error-canceled"]
        app.launch()

        let guestButton = app.buttons["게스트로 시작"]
        XCTAssertTrue(guestButton.waitForExistence(timeout: 8), "Sign in screen should appear")
        let friendlyError = app.staticTexts["로그인 중 문제가 발생했어요. 잠시 후 다시 시도해주세요."]
        XCTAssertFalse(friendlyError.exists, "Canceled sign-in must not display error text")
    }

    @MainActor
    func testFullAppFlowAndVisualAudit() throws {
        runWalkthrough(prefix: "light", extraArgs: ["-ui-test-force-signout"])
    }

    @MainActor
    func testDarkModeVisualAudit() throws {
        runWalkthrough(prefix: "dark", extraArgs: ["-ui-test-force-signout", "-ui-test-dark-mode"])
    }

    @MainActor
    private func runWalkthrough(prefix: String, extraArgs: [String]) {
        let app = XCUIApplication()
        app.launchArguments = extraArgs
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        addUIInterruptionMonitor(withDescription: "Notification Alert") { alert in
            let allow = alert.buttons["허용"]
            if allow.exists {
                allow.tap()
                return true
            }
            let dontAllow = alert.buttons["허용 안 함"]
            if dontAllow.exists {
                dontAllow.tap()
                return true
            }
            return false
        }
        app.launch()

        // 1) 로그인 화면 (알림 팝업 미노출 확인)
        let guestButton = app.buttons["게스트로 시작"]
        XCTAssertTrue(guestButton.waitForExistence(timeout: 10))
        saveScreenshot("\(prefix)_01_signin", app: app)

        // 2) 게스트 시작 → 이름 없이 시작
        guestButton.tap()
        let skipName = app.buttons["이름 없이 시작"]
        if skipName.waitForExistence(timeout: 5) {
            saveScreenshot("\(prefix)_02_guest_name_sheet", app: app)
            skipName.tap()
        }

        // 3) 온보딩 (목표 점수 → 배치고사 안내 → 건너뛰기 → 닉네임 → 웰컴)
        let targetNext = app.buttons["다음"]
        if targetNext.waitForExistence(timeout: 8) {
            saveScreenshot("\(prefix)_03_onboarding_target", app: app)
            let score800 = app.buttons["800점 이상"]
            if score800.exists { score800.tap() }
            targetNext.tap()
        }

        let skipTest = app.buttons["건너뛰기"]
        if skipTest.waitForExistence(timeout: 5) {
            skipTest.tap()
        }

        let nicknameField = app.textFields["2~10자 한글/영문/숫자"]
        if nicknameField.waitForExistence(timeout: 5) {
            nicknameField.tap()
            nicknameField.typeText("테스트유저")
            let doneBtn = app.buttons["완료"]
            XCTAssertTrue(doneBtn.waitForExistence(timeout: 3))
            doneBtn.tap()
        }

        for page in 0..<5 {
            if app.buttons["시작하기"].waitForExistence(timeout: 2) {
                app.buttons["시작하기"].tap()
                break
            } else if app.buttons["다음"].exists {
                if page == 0 { saveScreenshot("\(prefix)_04_onboarding_welcome", app: app) }
                app.buttons["다음"].tap()
            }
        }

        // 4) 홈 대시보드 (알림 권한 팝업이 뜬 경우 허용 처리)
        let homeNav = app.navigationBars["학습 홈"]
        XCTAssertTrue(homeNav.waitForExistence(timeout: 8), "Expected Dashboard screen")
        let allowBtn = springboard.alerts.buttons["허용"]
        if allowBtn.waitForExistence(timeout: 2) {
            allowBtn.tap()
        }
        sleep(1)
        saveScreenshot("\(prefix)_05_dashboard", app: app)

        // 5) 단어 학습 화면 진입 → 앞/뒷면 플립 → 북마크 → 알고있어요 → 나가기
        let vocabRow = app.buttons["dashboard_vocab_button"]
        XCTAssertTrue(vocabRow.waitForExistence(timeout: 5), "Expected vocab button")
        vocabRow.tap()
        let vocabStart = app.alerts.buttons["시작!"]
        XCTAssertTrue(vocabStart.waitForExistence(timeout: 4))
        vocabStart.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["알고있어요"].waitForExistence(timeout: 5), "Expected vocab card screen")
        saveScreenshot("\(prefix)_06_vocab_front", app: app)

        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
        center.tap()
        sleep(1)
        saveScreenshot("\(prefix)_07_vocab_back", app: app)

        let bmBtn = app.buttons["저장하기"]
        if bmBtn.exists { bmBtn.tap() }
        sleep(1)
        let knewBtn = app.buttons["알고있어요"]
        if knewBtn.exists { knewBtn.tap() }
        sleep(1)
        let leaveVocab = app.buttons["나가기"]
        if leaveVocab.waitForExistence(timeout: 3) {
            leaveVocab.tap()
            let confirmLeave = app.alerts.buttons["나가기"]
            if confirmLeave.waitForExistence(timeout: 3) { confirmLeave.tap() }
        }

        // 6) 문법 퀴즈 화면 진입 → 문제 → 모르겠어요 → 해설 시트 → 나가기
        let grammarRow = app.buttons["dashboard_grammar_button"]
        XCTAssertTrue(grammarRow.waitForExistence(timeout: 5), "Expected grammar button")
        grammarRow.tap()
        let grammarStart = app.alerts.buttons["시작!"]
        XCTAssertTrue(grammarStart.waitForExistence(timeout: 4))
        grammarStart.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["모르겠어요."].waitForExistence(timeout: 5), "Expected grammar quiz screen")
        saveScreenshot("\(prefix)_08_grammar_question", app: app)

        app.buttons["모르겠어요."].tap()
        sleep(1)
        let leaveGrammar = app.buttons["나가기"]
        if leaveGrammar.waitForExistence(timeout: 3) {
            leaveGrammar.tap()
            let confirmLeave = app.alerts.buttons["나가기"]
            if confirmLeave.waitForExistence(timeout: 3) { confirmLeave.tap() }
        }

        // 7) 순위 / 저장 / 마이 / 설정
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons["순위"].tap()
        sleep(2)
        saveScreenshot("\(prefix)_09_ranking", app: app)

        tabBar.buttons["저장"].tap()
        sleep(1)
        saveScreenshot("\(prefix)_10_bookmarks", app: app)

        tabBar.buttons["마이"].tap()
        sleep(1)
        saveScreenshot("\(prefix)_11_mypage", app: app)

        tabBar.buttons["홈"].tap()
        sleep(1)
        let settingsBtn = app.navigationBars["학습 홈"].buttons.element(boundBy: 1)
        if settingsBtn.exists {
            settingsBtn.tap()
            sleep(1)
            saveScreenshot("\(prefix)_12_settings", app: app)
        }
    }

    private func saveScreenshot(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
