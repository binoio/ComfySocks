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
                               "-sockystick.proxyHost", "example.test", "-sockystick.proxyUsername", "",
                               "-sockystick.proxyPort", "1080", "-sockystick.useAuthentication", "NO",
                               "-sockystick.lanDNSServer", "192.0.2.1", "-sockystick.lanDNSDomains", "example.test"]
        app.launchEnvironment["TEST_SSH_CONFIG"] = "Host homelab office"
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private func capture(_ window: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func selectMode(_ name: String, in window: XCUIElement) {
        let picker = window.popUpButtons["connectionType"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.click()
        app.menuItems[name].firstMatch.click()
    }

    func testConnectionDropdownAndFields() {
        app.activate()
        let window = app.windows.firstMatch
        // macOS can restore a menu-bar-only session with no main window.
        if !window.waitForExistence(timeout: 2) {
            app.typeKey("n", modifierFlags: .command)
            XCTAssertTrue(window.waitForExistence(timeout: 5))
        }
        XCTAssertTrue(window.buttons["showQRCodeButton"].waitForExistence(timeout: 3))
        XCTAssertEqual(window.secureTextFields.count, 1)
        let host = window.textFields["Host"]
        XCTAssertTrue(host.exists)
        let socksFrame = host.frame
        // A fixed-width wrapper used to center the menu inside the input column.
        let picker = window.popUpButtons["connectionType"]
        XCTAssertEqual(picker.frame.maxX, socksFrame.maxX, accuracy: 6)
        capture(window, name: "SOCKS5")

        selectMode("SSH Tunnel", in: window)
        XCTAssertTrue(window.buttons["Copy Public Key"].waitForExistence(timeout: 3))
        XCTAssertFalse(window.buttons["showQRCodeButton"].exists)
        XCTAssertEqual(window.secureTextFields.count, 0)
        XCTAssertEqual(host.frame.width, socksFrame.width, accuracy: 1)
        XCTAssertEqual(host.frame.minX, socksFrame.minX, accuracy: 1)
        capture(window, name: "SSH Tunnel")

        selectMode("SSH Config", in: window)
        let alias = window.comboBoxes["sshConfigAlias"]
        XCTAssertTrue(alias.waitForExistence(timeout: 3))
        XCTAssertFalse(window.buttons["Choose Host"].exists)
        XCTAssertFalse(window.buttons["Copy Public Key"].exists)
        XCTAssertFalse(window.buttons["showQRCodeButton"].exists)
        XCTAssertEqual(window.secureTextFields.count, 0)
        alias.click()
        alias.typeText("custom-host")
        XCTAssertEqual(alias.value as? String, "custom-host")
        alias.typeKey("a", modifierFlags: .command)
        alias.typeKey(.delete, modifierFlags: [])
        alias.buttons.firstMatch.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(alias.value as? String, "homelab")
        XCTAssertEqual(picker.frame.maxX, alias.frame.maxX, accuracy: 6)
        selectMode("SOCKS5", in: window)
        XCTAssertTrue(window.buttons["showQRCodeButton"].waitForExistence(timeout: 3))
        selectMode("SSH Config", in: window)
        XCTAssertTrue(alias.waitForExistence(timeout: 3))
        XCTAssertEqual(alias.value as? String, "homelab")
        capture(window, name: "SSH Config")
    }

    func testNetworkSettings() {
        app.activate()
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.firstMatch
        let general = settings.descendants(matching: .any)["General"].firstMatch
        let network = settings.descendants(matching: .any)["Network"].firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.click()
        // A second connection editor previously appeared below the DNS fields.
        XCTAssertFalse(settings.popUpButtons["connectionType"].exists)
        XCTAssertFalse(settings.textFields["lanDNSServer"].exists)
        let startup = settings.popUpButtons["defaultConnection"]
        XCTAssertEqual(startup.value as? String, "Last used")
        startup.click()
        app.menuItems["SSH Config"].firstMatch.click()
        XCTAssertEqual(startup.value as? String, "SSH Config")
        capture(settings, name: "General")

        XCTAssertTrue(network.waitForExistence(timeout: 3))
        network.click()
        let server = settings.textFields["lanDNSServer"]
        XCTAssertTrue(server.waitForExistence(timeout: 3))
        XCTAssertEqual(server.value as? String, "192.0.2.1")
        XCTAssertEqual(settings.textFields["lanDNSDomains"].value as? String, "example.test")
        XCTAssertFalse(settings.popUpButtons["connectionType"].exists)
        capture(settings, name: "Network")
        general.click()
    }

    func testMenuBarDropdown() {
        let item = app.statusItems.firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        XCTAssertTrue(app.menuItems["Open ComfySocks…"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.menuItems["Target Interface"].firstMatch.exists)
        XCTAssertFalse(app.menuItems["Diagnostic Logs…"].firstMatch.exists)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testStatusBarVisibility() {
        app.activate()
        let window = app.windows.firstMatch
        if !window.waitForExistence(timeout: 2) {
            app.typeKey("n", modifierFlags: .command)
            XCTAssertTrue(window.waitForExistence(timeout: 5))
        }
        let message = window.staticTexts["statusBarMessage"]
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        XCTAssertFalse(window.buttons["Refresh Status"].exists)
        capture(window, name: "Status bar visible")

        let view = app.menuBars.menuBarItems["View"]
        view.click()
        app.menuItems["Hide Status Bar"].firstMatch.click()
        XCTAssertFalse(message.exists)
        XCTAssertTrue(window.popUpButtons["connectionType"].exists)
        capture(window, name: "Status bar hidden")
        view.click()
        app.menuItems["Show Status Bar"].firstMatch.click()
        XCTAssertTrue(message.waitForExistence(timeout: 3))
    }

    func testAppLaunchAndWindowElements() throws {
        app.activate()
        
        let window = app.windows.firstMatch
        let statusItem = app.statusItems.firstMatch

        let foundElement = window.waitForExistence(timeout: 5.0) || statusItem.waitForExistence(timeout: 5.0)
        XCTAssertTrue(foundElement, "ComfySocks main window or status bar item should appear")
    }
}
