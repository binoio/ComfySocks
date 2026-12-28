//
//  ComfySocksUITests.swift
//  ComfySocksUITests
//

import XCTest

final class ComfySocksUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Never prompt for real proxy credentials or change system proxies on launch/quit.
        app.launchArguments = ["-isolatedUITest", "-sockystick.hideDockIcon", "NO",
                               "-sockystick.proxyHost", "example.test", "-sockystick.proxyUsername", ""]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testSSHModeHidesPasswordAndQR() {
        app.activate()
        let window = app.windows.firstMatch
        // macOS can restore a menu-bar-only session with no main window.
        if !window.waitForExistence(timeout: 2) {
            app.typeKey("n", modifierFlags: .command)
            XCTAssertTrue(window.waitForExistence(timeout: 5))
        }
        let ssh = window.descendants(matching: .any)["SSH Tunnel"].firstMatch
        XCTAssertTrue(ssh.waitForExistence(timeout: 5))
        ssh.click()
        XCTAssertTrue(window.buttons["Copy Public Key"].waitForExistence(timeout: 3))
        XCTAssertFalse(window.buttons["showQRCodeButton"].exists)
        XCTAssertEqual(window.secureTextFields.count, 0)

        window.descendants(matching: .any)["SSH Config"].firstMatch.click()
        let alias = window.textFields["sshConfigAlias"]
        XCTAssertTrue(alias.waitForExistence(timeout: 3))
        alias.click()
        alias.typeText("homelab")
        XCTAssertEqual(alias.value as? String, "homelab")
        XCTAssertFalse(window.buttons["Copy Public Key"].exists)
        XCTAssertFalse(window.buttons["showQRCodeButton"].exists)
        XCTAssertEqual(window.secureTextFields.count, 0)
        let image = window.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAppLaunchAndWindowElements() throws {
        app.activate()
        
        let window = app.windows.firstMatch
        let statusItem = app.statusItems.firstMatch

        let foundElement = window.waitForExistence(timeout: 5.0) || statusItem.waitForExistence(timeout: 5.0)
        XCTAssertTrue(foundElement, "ComfySocks main window or status bar item should appear")
    }
}
