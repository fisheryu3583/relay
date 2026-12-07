import XCTest

final class M1SubscriptionUITests: XCTestCase {
    private let subscriptionURL = "http://192.168.124.60:18081/clash"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSubscriptionImportSelectAndConnect() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "System permission") { alert in
            for label in ["允许", "Allow", "好", "OK"] {
                if alert.buttons[label].exists {
                    alert.buttons[label].tap()
                    return true
                }
            }
            return false
        }
        app.launch()

        let install = element(app, "M1InstallExtension")
        if install.waitForExistence(timeout: 5) {
            install.tap()
            sleep(2)
        }

        let addButton = element(app, "M1AddProfile")
        XCTAssertTrue(addButton.waitForExistence(timeout: 40), "Profile add button missing")
        addButton.tap()

        let entry = element(app, "M1SubscriptionEntry")
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "Subscription entry missing")
        entry.tap()
        let entryShot = XCTAttachment(screenshot: app.screenshot())
        entryShot.name = "M1-subscription-entry"
        entryShot.lifetime = .keepAlways
        add(entryShot)

        let name = app.textFields["M1SubscriptionName"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 15), "Subscription name field missing")
        name.tap()
        name.typeText("M1 Local")

        let url = app.textFields["M1SubscriptionURL"].firstMatch
        XCTAssertTrue(url.waitForExistence(timeout: 10), "Subscription URL field missing")
        url.tap()
        url.typeText(subscriptionURL)
        app.swipeUp()
        let formShot = XCTAttachment(screenshot: app.screenshot())
        formShot.name = "M1-subscription-form"
        formShot.lifetime = .keepAlways
        add(formShot)

        let create = app.buttons["M1SubscriptionCreate"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "Create button missing")
        create.tap()

        let nodeList = element(app, "M1NodeListButton")
        XCTAssertTrue(nodeList.waitForExistence(timeout: 60), "Node list button missing after import")
        nodeList.tap()

        let node = element(app, "M1Node-M1-Local-SS")
        XCTAssertTrue(node.waitForExistence(timeout: 30), "Node M1-Local-SS missing")
        node.tap()

        let testAll = element(app, "M1TestAllNodes")
        if testAll.waitForExistence(timeout: 5) {
            testAll.tap()
            sleep(4)
        }

        let refresh = element(app, "M1RefreshSubscription")
        if refresh.waitForExistence(timeout: 5) {
            refresh.tap()
            sleep(5)
        }

        let nodesShot = XCTAttachment(screenshot: app.screenshot())
        nodesShot.name = "M1-node-list"
        nodesShot.lifetime = .keepAlways
        add(nodesShot)

        app.terminate()
        app.launch()

        let start = element(app, "M1StartButton")
        XCTAssertTrue(start.waitForExistence(timeout: 40), "Start button missing")
        start.tap()

        let status = element(app, "M1ConnectionStatus")
        XCTAssertTrue(status.waitForExistence(timeout: 60), "Connection status missing")
        let predicate = NSPredicate(format: "label CONTAINS %@", "已启动")
        expectation(for: predicate, evaluatedWith: status)
        waitForExpectations(timeout: 90)

        sleep(5)
        let connectedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        connectedShot.name = "M1-connected"
        connectedShot.lifetime = .keepAlways
        add(connectedShot)
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
