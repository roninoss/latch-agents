import XCTest
import AppKit
import LocalAuthentication
import LatchCore

/// Every test launches a fresh, separate Latch for Agents build with zero protected apps.
/// The test app uses only its own synthetic data and test credentials.
final class LatchUITests: XCTestCase {
    private var latch: XCUIApplication!
    private var fixture: XCUIApplication!
    private var runID: String!
    private let passcode = "Latch for Agents UI fixture passphrase 837"
    private let fixtureID = "com.ronintechnologies.LatchForAgents.Fixture"
    private var directory: URL { URL(fileURLWithPath: "/tmp/latch-agents-e2e-\(getuid())/\(runID!)") }
    private var socketPath: String { directory.appendingPathComponent("control.sock").path }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool != true else {
            throw LatchError.message("The macOS session is locked. Unlock macOS before running UI tests; no login credentials are automated.")
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.ronintechnologies.LatchForAgents").isEmpty else {
            throw LatchError.message("Use a separate desktop test account with no release instance of Latch for Agents running.")
        }
        runID = UUID().uuidString
        latch = XCUIApplication()
        latch.launchArguments = ["--e2e-run", runID]
        fixture = XCUIApplication(bundleIdentifier: fixtureID)
        fixture.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        latch.launch()
        XCTAssertTrue(latch.secureTextFields["setup-passcode"].waitForExistence(timeout: 10))
        XCTAssertFalse(latch.buttons["lock-everything"].exists)
    }

    override func tearDownWithError() throws {
        fixture?.terminate()
        XCUIApplication(bundleIdentifier: "com.ronintechnologies.LatchForAgents.FixtureTwo").terminate()
        latch?.terminate()
        if runID != nil { try? FileManager.default.removeItem(at: directory) }
    }

    private func eventually(_ message: String, timeout: TimeInterval = 8, _ condition: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, message)
    }
    private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText(text)
    }
    private func completeSetup() throws {
        type(passcode, into: latch.secureTextFields["setup-passcode"])
        type(passcode, into: latch.secureTextFields["setup-confirmation"])
        latch.buttons["setup-submit"].click()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
        // A hard assertion, not a launch argument that could be ignored.
        let initial = try remote(IPCRequest(action: "status"))
        XCTAssertTrue(initial.ok)
        XCTAssertEqual(initial.message, "", "Every scenario must begin with an empty protected app list")
        XCTAssertTrue(latch.staticTexts["Add an app to start protecting it."].exists)
    }
    private func remote(_ request: IPCRequest) throws -> IPCResponse {
        try LocalClient.send(request, socketPath: socketPath)
    }
    private func authenticate(_ value: String? = nil) {
        type(value ?? passcode, into: latch.secureTextFields["auth-passcode"])
        latch.buttons["auth-submit"].click()
    }
    private func reopenLatch() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.ronintechnologies.LatchForAgents.E2E") else {
            XCTFail("Test app is not registered with LaunchServices"); return
        }
        XCTAssertTrue(NSWorkspace.shared.open(url))
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
    }
    private func openSettings() {
        reopenLatch()
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }
    private func addApp(path: String, id: String) {
        latch.buttons["add-app"].click()
        XCTAssertTrue(latch.buttons["OKButton"].waitForExistence(timeout: 5))
        latch.typeKey("g", modifierFlags: [.command, .shift])
        latch.typeText(path)
        latch.typeKey(.return, modifierFlags: [])
        latch.buttons["OKButton"].click()
        let added = latch.staticTexts["protected-app-\(id)"].waitForExistence(timeout: 8)
        XCTAssertTrue(added)
    }
    private var fixtureURL: URL {
        var directory = Bundle(for: Self.self).bundleURL
        for _ in 0..<10 {
            let candidate = directory.appendingPathComponent("LatchFixture.app")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            directory.deleteLastPathComponent()
        }
        fatalError("Cannot find the built fixture application")
    }
    private func addFixture() {
        addApp(path: fixtureURL.path, id: fixtureID)
    }
    private func unlockApp(_ id: String) {
        latch.buttons["toggle-app-\(id)"].click()
        authenticate()
        eventually("Authenticated app should be visible") { self.isVisible(id) }
    }
    private func isVisible(_ id: String) -> Bool {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { row in
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return false }
            return pids.contains(pid) && (row[kCGWindowLayer as String] as? Int) == 0 && (row[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
    }
    private func assertHidden(_ id: String) {
        eventually("Locked app must still be running but have no visible document windows, not merely a locked status flag") {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            return !running.isEmpty && !self.isVisible(id) && running.allSatisfy { $0.isHidden && !$0.isTerminated }
        }
    }
    private func selectTab(_ name: String) {
        let button = latch.radioButtons[name]
        if button.exists { button.click() }
        else { latch.buttons[name].click() }
    }
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<20 {
            let scroll = latch.scrollViews.firstMatch
            let viewport = scroll.frame.insetBy(dx: 0, dy: 2)
            if element.exists && element.isHittable && element.frame.minY >= viewport.minY && element.frame.maxY <= viewport.maxY { return }
            let delta = element.exists && element.frame.minY < viewport.minY ? 80.0 : -80.0
            scroll.scroll(byDeltaX: 0, deltaY: delta)
        }
        XCTFail("The whole control should be reachable inside the scroll viewport")
    }
    private func replace(_ text: String, in field: XCUIElement) {
        reveal(field)
        field.click()
        latch.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }
    private func checkboxIsOn(_ element: XCUIElement) -> Bool {
        let value = element.value
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return string == "1" }
        XCTFail("Unexpected checkbox value: \(String(describing: value))")
        return false
    }
    private func setLockout(guesses: String, seconds: String, increases: Bool = false) {
        selectTab("Security")
        replace(guesses, in: latch.textFields["lockout-guesses"])
        replace(seconds, in: latch.textFields["lockout-seconds"])
        let toggle = latch.checkBoxes["lockout-increases"]
        reveal(toggle)
        if checkboxIsOn(toggle) != increases { toggle.click() }
        let save = latch.buttons["save-lockout-policy"]
        reveal(save)
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(latch.staticTexts["Attempt limits saved"].waitForExistence(timeout: 5))
    }
    private func setTimeout(_ title: String) {
        latch.popUpButtons["inactivity-timeout"].click()
        latch.menuItems[title].click()
    }
    private func setTokenLifetime(_ minutes: String) {
        selectTab("Remote access")
        replace(minutes, in: latch.textFields["token-lifetime-minutes"])
        let save = latch.buttons["save-token-lifetime"]
        reveal(save)
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(latch.staticTexts["Token lifetime saved"].waitForExistence(timeout: 5))
    }
    private func issueToken(expectedLifetime: String = "1 hour") -> String {
        selectTab("Remote access")
        reveal(latch.buttons["create-token"])
        latch.buttons["create-token"].click()
        let confirm = latch.windows.buttons["Create token valid for \(expectedLifetime)"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        let value = latch.staticTexts["issued-token"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        return value.value as? String ?? value.label
    }

    func testFreshSetupHasNoProtectedApps() throws {
        try completeSetup()
    }

    func testSetupRejectsShortAndMismatchedPasscodes() throws {
        type("short", into: latch.secureTextFields["setup-passcode"])
        type("different", into: latch.secureTextFields["setup-confirmation"])
        XCTAssertFalse(latch.buttons["setup-submit"].isEnabled)
        latch.secureTextFields["setup-passcode"].click()
        latch.typeKey("a", modifierFlags: .command)
        latch.typeText(passcode)
        latch.buttons["setup-submit"].click()
        XCTAssertTrue(latch.staticTexts["The passcodes do not match."].waitForExistence(timeout: 3))
        XCTAssertFalse(latch.buttons["add-app"].exists)
        XCTAssertFalse(try remote(IPCRequest(action: "status")).ok)
    }

    /// Primary regression. This uses the real installed Messages app, never a fake bundle ID.
    /// It reads only window visibility and process metadata, not conversation contents.
    func testMessagesCannotBeAccessedAfterClickingLockEverythingWithoutPassword() throws {
        try completeSetup()
        let messages = XCUIApplication(bundleIdentifier: ProtectedApp.messages.id)
        defer {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: ProtectedApp.messages.id) { app.hide() }
        }
        messages.activate()
        latch.activate()
        addApp(path: ProtectedApp.messagesPath, id: ProtectedApp.messages.id)
        unlockApp(ProtectedApp.messages.id)
        openSettings()
        latch.buttons["lock-everything"].click()
        assertHidden(ProtectedApp.messages.id)
        messages.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        XCTAssertEqual(latch.staticTexts["auth-title"].value as? String, "Messages is locked.")
        assertHidden(ProtectedApp.messages.id)
        authenticate("an incorrect fixture passcode")
        XCTAssertTrue(latch.staticTexts["That passcode was not correct."].waitForExistence(timeout: 3))
        assertHidden(ProtectedApp.messages.id)
        authenticate()
        eventually("Messages should become accessible only after correct authentication") { self.isVisible(ProtectedApp.messages.id) }
        _ = try remote(IPCRequest(action: "lock"))
        assertHidden(ProtectedApp.messages.id)
    }

    func testFixtureCannotBeEditedUntilCorrectPassword() throws {
        try completeSetup()
        addFixture()
        fixture.launch()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        assertHidden(fixtureID)
        XCTAssertFalse(fixture.textFields["fixture-editor"].isHittable)
        authenticate()
        let editor = fixture.textFields["fixture-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeText("Only after authentication")
        XCTAssertEqual(fixture.staticTexts["fixture-echo"].value as? String, "Only after authentication")
        openSettings()
        latch.buttons["lock-everything"].click()
        assertHidden(fixtureID)
        XCTAssertFalse(editor.isHittable)
        fixture.activate()
        authenticate()
        eventually("Unlock must preserve the document's unsaved text") {
            self.fixture.staticTexts["fixture-echo"].value as? String == "Only after authentication"
        }
    }

    func testCancelKeepsAppLocked() throws {
        try completeSetup()
        addFixture()
        fixture.launch()
        XCTAssertTrue(latch.buttons["auth-cancel"].waitForExistence(timeout: 8))
        latch.buttons["auth-cancel"].click()
        assertHidden(fixtureID)
        fixture.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        assertHidden(fixtureID)
    }

    func testSettingsCannotBeChangedAfterLockEverything() throws {
        try completeSetup()
        addFixture()
        latch.buttons["lock-everything"].click()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 3))
        XCTAssertFalse(latch.buttons["add-app"].exists)
        XCTAssertFalse(latch.popUpButtons["inactivity-timeout"].exists)
        authenticate("wrong settings password")
        XCTAssertFalse(latch.buttons["add-app"].exists)
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testClosingSettingsRequiresFreshAuthentication() throws {
        try completeSetup()
        latch.windows.firstMatch.buttons[XCUIIdentifierCloseWindow].click()
        reopenLatch()
        XCTAssertFalse(latch.buttons["add-app"].exists)
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testDuplicateAppRejectedAndRemovalRequiresAuthenticatedSettings() throws {
        try completeSetup()
        addFixture()
        addApp(path: fixtureURL.path, id: fixtureID)
        XCTAssertTrue(latch.staticTexts["This app is already protected."].waitForExistence(timeout: 3))
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message.components(separatedBy: "\n").count, 1)
        latch.buttons["remove-app-\(fixtureID)"].click()
        latch.windows.buttons["Remove protection"].firstMatch.click()
        eventually("App should be removed") { !self.latch.staticTexts["protected-app-\(self.fixtureID)"].exists }
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message, "")
        fixture.launch()
        eventually("An explicitly removed app should be usable without a Latch for Agents password") { self.isVisible(self.fixtureID) }
    }

    func testInactivityTimeoutActuallyHidesUnlockedApp() throws {
        try completeSetup()
        addFixture()
        setTimeout("15 seconds")
        unlockApp(fixtureID)
        eventually("The 15 second inactivity timeout must hide the app", timeout: 22) { !self.isVisible(self.fixtureID) }
        XCTAssertTrue(try remote(IPCRequest(action: "status")).message.contains("locked"))
        fixture.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        assertHidden(fixtureID)
    }

    func testFailedAttemptsDisableAuthenticationAndSurviveRestart() throws {
        try completeSetup()
        addFixture()
        latch.buttons["lock-everything"].click()
        for _ in 0..<5 { authenticate("incorrect fixture password") }
        XCTAssertFalse(latch.secureTextFields["auth-passcode"].isEnabled)
        XCTAssertFalse(latch.buttons["auth-submit"].isEnabled)
        let result = try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: passcode))
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.message.contains("Try again in"), "Correct remote passcode must also be blocked by the shared cooldown")
        latch.terminate()
        latch.launch()
        reopenLatch()
        XCTAssertFalse(latch.secureTextFields["auth-passcode"].isEnabled)
        eventually("Cooldown should expire, not permanently disable authentication", timeout: 36) {
            self.latch.secureTextFields["auth-passcode"].isEnabled
        }
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testPasscodeChangeInvalidatesOldPasscode() throws {
        try completeSetup()
        selectTab("Security")
        let replacement = "New UI fixture passphrase 492"
        type(replacement, into: latch.secureTextFields["new-passcode"])
        type(replacement, into: latch.secureTextFields["new-confirmation"])
        latch.buttons["change-passcode"].click()
        authenticate(passcode)
        XCTAssertFalse(latch.buttons["add-app"].exists)
        XCTAssertTrue(latch.staticTexts["That passcode was not correct."].waitForExistence(timeout: 3))
        authenticate(replacement)
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testRemotePasscodeGrantExpiresAndCannotModifySettings() throws {
        try completeSetup()
        addFixture()
        latch.buttons["lock-everything"].click()
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: passcode, seconds: 8)).ok)
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message, "\(fixtureID): unlocked")
        XCTAssertFalse(latch.buttons["add-app"].exists)
        XCTAssertFalse(try remote(IPCRequest(action: "change-settings", passcode: passcode)).ok)
        fixture.launch()
        fixture.activate()
        eventually("Remote grant must permit app access") { self.isVisible(self.fixtureID) }
        eventually("Short remote grant must actually hide the app on expiry", timeout: 12) { !self.isVisible(self.fixtureID) }
        fixture.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        assertHidden(fixtureID)
    }

    func testAgentTokenCannotUnlockSettingsAndRevocationLocksApps() throws {
        try completeSetup()
        addFixture()
        let token = issueToken()
        latch.buttons["lock-everything"].click()
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token, seconds: 60)).ok)
        XCTAssertFalse(latch.buttons["add-app"].exists)
        XCTAssertFalse(try remote(IPCRequest(action: "settings", token: token)).ok)
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: "com.apple.finder", token: token)).ok)
        fixture.launch()
        fixture.activate()
        eventually("A valid scoped token should unlock the app") { self.isVisible(self.fixtureID) }
        openSettings()
        selectTab("Remote access")
        reveal(latch.buttons["Revoke token & lock apps"])
        latch.buttons["Revoke token & lock apps"].click()
        assertHidden(fixtureID)
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token)).ok)
    }

    func testChangingTimeoutRevokesAgentToken() throws {
        try completeSetup()
        addFixture()
        let token = issueToken()
        selectTab("Apps")
        setTimeout("30 seconds")
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token)).ok)
    }

    func testRestartPreservesAppsButNotUnlockGrants() throws {
        try completeSetup()
        addFixture()
        unlockApp(fixtureID)
        latch.terminate()
        latch.launch()
        assertHidden(fixtureID)
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message, "\(fixtureID): locked")
        fixture.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        assertHidden(fixtureID)
    }

    func testRemoteLockAllRevokesAppAndSettingsGrants() throws {
        try completeSetup()
        addFixture()
        unlockApp(fixtureID)
        openSettings()
        XCTAssertTrue(try remote(IPCRequest(action: "lock")).ok)
        assertHidden(fixtureID)
        eventually("Remote lock all must seal settings") { !self.latch.buttons["add-app"].exists }
    }

    func testSettingsIdleExpiryRequiresAuthenticationAgain() throws {
        try completeSetup()
        eventually("Settings must lock after 60 seconds idle", timeout: 68) { self.latch.secureTextFields["auth-passcode"].exists }
        XCTAssertFalse(latch.buttons["add-app"].exists)
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testUnlockAndLockAreScopedToOneApp() throws {
        try completeSetup()
        addFixture()
        let secondID = "com.ronintechnologies.LatchForAgents.FixtureTwo"
        let secondURL = fixtureURL.deletingLastPathComponent().appendingPathComponent("LatchFixtureTwo.app")
        addApp(path: secondURL.path, id: secondID)
        unlockApp(fixtureID)
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message,
                       "\(fixtureID): unlocked\n\(secondID): locked")
        openSettings()
        unlockApp(secondID)
        XCTAssertTrue(try remote(IPCRequest(action: "lock", app: fixtureID)).ok)
        assertHidden(fixtureID)
        XCTAssertTrue(isVisible(secondID), "Locking one app must not lock an independently authorized app")
        openSettings()
        latch.buttons["lock-everything"].click()
        assertHidden(fixtureID)
        assertHidden(secondID)
    }

    func testTokenRotationInvalidatesPreviousToken() throws {
        try completeSetup()
        addFixture()
        let old = issueToken()
        let current = issueToken()
        XCTAssertNotEqual(old, current)
        latch.buttons["lock-everything"].click()
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: old)).ok)
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: current)).ok)
        XCTAssertFalse(latch.buttons["add-app"].exists)
    }

    func testPendingAppPickerCannotMutateLockedSettings() throws {
        try completeSetup()
        latch.buttons["add-app"].click()
        XCTAssertTrue(latch.buttons["OKButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(try remote(IPCRequest(action: "lock")).ok)
        latch.typeKey("g", modifierFlags: [.command, .shift])
        latch.typeText(fixtureURL.path)
        latch.typeKey(.return, modifierFlags: [])
        latch.buttons["OKButton"].click()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 5))
        XCTAssertEqual(try remote(IPCRequest(action: "status")).message, "")
        authenticate()
        XCTAssertTrue(latch.staticTexts["Add an app to start protecting it."].waitForExistence(timeout: 5))
    }

    func testActivityInAnotherAppDoesNotKeepProtectedAppUnlocked() throws {
        try completeSetup()
        addFixture()
        setTimeout("15 seconds")
        unlockApp(fixtureID)
        let other = XCUIApplication(bundleIdentifier: "com.ronintechnologies.LatchForAgents.FixtureTwo")
        other.launch()
        let editor = other.textFields["fixture-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let began = Date()
        while Date().timeIntervalSince(began) < 16 {
            editor.click()
            editor.typeText("Activity elsewhere. ")
            Thread.sleep(forTimeInterval: 1)
        }
        assertHidden(fixtureID)
        XCTAssertTrue(isVisible("com.ronintechnologies.LatchForAgents.FixtureTwo"))
    }

    func testSettingsHardExpiryCannotBeExtendedByTyping() throws {
        try completeSetup()
        selectTab("Security")
        let field = latch.secureTextFields["new-passcode"]
        let began = Date()
        // Genuine UI input prevents the 60 second idle expiry. The 120 second hard expiry still wins.
        while Date().timeIntervalSince(began) < 108 {
            field.click()
            field.typeText("x")
            Thread.sleep(forTimeInterval: 8)
        }
        eventually("Settings must expire after two minutes even with ongoing activity", timeout: 20) {
            self.latch.secureTextFields["auth-passcode"].exists
        }
        XCTAssertFalse(latch.buttons["change-passcode"].exists)
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
    }

    func testCustomAttemptLimitsPauseAuthenticationAndSurviveRestart() throws {
        try completeSetup()
        setLockout(guesses: "2", seconds: "10")
        latch.buttons["lock-everything"].click()
        authenticate("first wrong passcode")
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].isEnabled)
        authenticate("second wrong passcode")
        XCTAssertFalse(latch.secureTextFields["auth-passcode"].isEnabled)
        XCTAssertFalse(latch.buttons["save-lockout-policy"].exists)
        eventually("Authentication should resume after the configured ten second pause", timeout: 14) {
            self.latch.secureTextFields["auth-passcode"].isEnabled
        }
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
        latch.terminate()
        latch.launch()
        openSettings()
        selectTab("Security")
        XCTAssertEqual(latch.textFields["lockout-guesses"].value as? String, "2")
        XCTAssertEqual(latch.textFields["lockout-seconds"].value as? String, "10")
        XCTAssertFalse(checkboxIsOn(latch.checkBoxes["lockout-increases"]))
    }

    func testCustomAppCooldownAlsoBlocksRemoteAuthentication() throws {
        try completeSetup()
        addFixture()
        unlockApp(fixtureID)
        openSettings()
        setLockout(guesses: "1", seconds: "10")
        assertHidden(fixtureID)
        latch.buttons["lock-everything"].click()
        fixture.activate()
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 8))
        authenticate("wrong passcode")
        assertHidden(fixtureID)
        XCTAssertFalse(latch.secureTextFields["auth-passcode"].isEnabled)
        let result = try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: passcode))
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.message.contains("Try again in"))
        XCTAssertFalse(try remote(IPCRequest(action: "update-lockout", passcode: passcode)).ok)
        eventually("Configured pause must eventually expire", timeout: 14) {
            self.latch.secureTextFields["auth-passcode"].isEnabled
        }
        authenticate()
        eventually("Correct passcode should work after the chosen pause") { self.isVisible(self.fixtureID) }
    }

    func testEditingAttemptLimitsCannotClearAnActivePause() throws {
        try completeSetup()
        addFixture()
        let token = issueToken()
        setLockout(guesses: "1", seconds: "60")
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token)).ok)
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: "wrong")).ok)
        // Settings were already authenticated before the remote failure. Changing them must not clear it.
        setLockout(guesses: "20", seconds: "5")
        let response = try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: passcode))
        XCTAssertFalse(response.ok)
        XCTAssertTrue(response.message.contains("Try again in"))
        latch.terminate()
        latch.launch()
        reopenLatch()
        XCTAssertFalse(latch.secureTextFields["auth-passcode"].isEnabled)
    }

    func testAttemptLimitValidationCannotSaveInvalidValues() throws {
        try completeSetup()
        selectTab("Security")
        replace("0", in: latch.textFields["lockout-guesses"])
        reveal(latch.buttons["save-lockout-policy"])
        XCTAssertFalse(latch.buttons["save-lockout-policy"].isEnabled)
        replace("2", in: latch.textFields["lockout-guesses"])
        replace("901", in: latch.textFields["lockout-seconds"])
        reveal(latch.buttons["save-lockout-policy"])
        XCTAssertFalse(latch.buttons["save-lockout-policy"].isEnabled)
        selectTab("Apps")
        selectTab("Security")
        XCTAssertEqual(latch.textFields["lockout-guesses"].value as? String, "5")
        XCTAssertEqual(latch.textFields["lockout-seconds"].value as? String, "30")
    }

    func testTokenLifetimePersistsAndPreservesTwoMinuteAppTimeout() throws {
        try completeSetup()
        addFixture()
        setTimeout("2 minutes")
        let old = issueToken()
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: old, seconds: 60)).ok)
        fixture.launch()
        fixture.activate()
        eventually("Original token should grant access") { self.isVisible(self.fixtureID) }
        openSettings()
        setTokenLifetime("129600")
        assertHidden(fixtureID)
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: old)).ok)
        selectTab("Apps")
        XCTAssertEqual(latch.popUpButtons["inactivity-timeout"].value as? String, "2 minutes")
        latch.terminate()
        latch.launch()
        openSettings()
        XCTAssertEqual(latch.popUpButtons["inactivity-timeout"].value as? String, "2 minutes")
        selectTab("Remote access")
        XCTAssertEqual(latch.textFields["token-lifetime-minutes"].value as? String, "129600")
        let replacement = issueToken(expectedLifetime: "90 days")
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: replacement, seconds: 2)).ok)
        XCTAssertFalse(try remote(IPCRequest(action: "unlock", app: fixtureID, token: old)).ok)
    }

    func testOneMinuteTokenActuallyExpiresAndRestartDoesNotRenewIt() throws {
        try completeSetup()
        addFixture()
        setTokenLifetime("1")
        let token = issueToken(expectedLifetime: "1 minute")
        let issued = Date()
        latch.buttons["lock-everything"].click()
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token, seconds: 1)).ok)
        latch.terminate()
        latch.launch()
        reopenLatch()
        XCTAssertFalse(latch.buttons["save-token-lifetime"].exists)
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, token: token, seconds: 1)).ok)
        // A real minute passes. No clock injection or repeated failed requests that could fake expiry via cooldown.
        Thread.sleep(forTimeInterval: max(0, 61 - Date().timeIntervalSince(issued)))
        let expired = try remote(IPCRequest(action: "unlock", app: fixtureID, token: token))
        XCTAssertFalse(expired.ok)
        XCTAssertFalse(expired.message.contains("Try again in"))
        XCTAssertTrue(try remote(IPCRequest(action: "unlock", app: fixtureID, passcode: passcode, seconds: 1)).ok)
    }

    func testTokenLifetimeValidationAndSettingsAuthentication() throws {
        try completeSetup()
        selectTab("Remote access")
        replace("0", in: latch.textFields["token-lifetime-minutes"])
        XCTAssertFalse(latch.buttons["save-token-lifetime"].isEnabled)
        latch.buttons["token-lifetime-90-days"].click()
        XCTAssertEqual(latch.textFields["token-lifetime-minutes"].value as? String, "129600")
        XCTAssertTrue(latch.buttons["save-token-lifetime"].isEnabled)
        replace("129601", in: latch.textFields["token-lifetime-minutes"])
        XCTAssertFalse(latch.buttons["save-token-lifetime"].isEnabled)
        selectTab("Apps")
        selectTab("Remote access")
        XCTAssertEqual(latch.textFields["token-lifetime-minutes"].value as? String, "60")
        latch.buttons["lock-everything"].click()
        XCTAssertFalse(latch.textFields["token-lifetime-minutes"].exists)
        XCTAssertFalse(try remote(IPCRequest(action: "set-token-lifetime", passcode: passcode, seconds: 60)).ok)
        authenticate()
        XCTAssertTrue(latch.buttons["add-app"].waitForExistence(timeout: 5))
        selectTab("Remote access")
        XCTAssertEqual(latch.textFields["token-lifetime-minutes"].value as? String, "60")
    }

    func testBiometricAvailabilityMatchesHardware() throws {
        try completeSetup()
        latch.buttons["lock-everything"].click()
        let available = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        XCTAssertEqual(latch.buttons["auth-biometric"].exists, available)
        // Real biometric success requires a person's finger. Never fake LAContext success.
    }

    func testOrdinaryQuitRequiresAuthentication() throws {
        try completeSetup()
        latch.buttons["lock-everything"].click()
        latch.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(latch.secureTextFields["auth-passcode"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(latch.state, .notRunning)
        authenticate()
        selectTab("Security")
        reveal(latch.buttons["Quit Latch for Agents…"])
        latch.buttons["Quit Latch for Agents…"].click()
        let confirm = latch.windows.buttons["Quit and stop protection"].firstMatch
        let presented = confirm.waitForExistence(timeout: 5)
        XCTAssertTrue(presented)
        confirm.click()
        eventually("Authenticated Quit should stop the test app") { self.latch.state == .notRunning }
    }
}
