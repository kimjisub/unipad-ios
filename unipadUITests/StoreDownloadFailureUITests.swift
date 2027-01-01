import XCTest

/// A store pack whose file is gone from the server must say so: the row keeps reading "Failed"
/// after the download stops, and the pack can still be downloaded again. Runs on the offline store
/// fixture, where "Missing Fixture" answers 404.
final class StoreDownloadFailureUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
    }

    @MainActor
    func testFailedDownloadStaysMarkedFailed() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments()
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "home never appeared")

        let list = UITestSupport.openStore(in: app, testCase: self)
        let row = UITestSupport.storeRows(in: list).containing(NSPredicate(format: "label == %@", "Missing Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the missing-file fixture is not in the store")
        row.tap()

        let download = app.buttons["Download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 5), "selecting the pack did not offer a download")
        let place = download.frame
        download.tap()
        UITestSupport.dismissSystemAlerts()

        let failed = row.staticTexts["Failed"]
        let shown = failed.waitForExistence(timeout: 15)
        UITestSupport.attachScreenshot(shown ? "store-download-failed" : "store-download-failure-not-shown", to: self)
        XCTAssertTrue(shown, "the row never said the download failed")

        // Nothing else happens until the user acts, so the mark must still be there a while later.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: failed)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 3), .timedOut, "the failure mark disappeared on its own")
        let retry = app.buttons["store.pack.download"]
        XCTAssertTrue(retry.isHittable && retry.isEnabled, "the pack can no longer be downloaded again")
        XCTAssertEqual(retry.label, "Try again")
        XCTAssertEqual(retry.frame, place, "the button moved when the download failed")
        XCTAssertEqual(UITestSupport.storeTab(in: app).value as? String ?? "", "",
                       "a failure seen in the store marked the store tab")
    }

    /// A download that fails while another tab is shown marks the store tab until it is opened.
    @MainActor
    func testFailureOnAnotherTabMarksTheStoreTab() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        // The 404 arrives 3 s late, after the test has left the store.
        app.launchArguments = UITestSupport.isolatedLibraryLaunchArguments() + ["-UniPadReleaseLateFailure", "YES"]
        app.launch()
        UITestSupport.dismissSystemAlerts()
        XCTAssertTrue(app.buttons["gearshape"].waitForExistence(timeout: 30), "home never appeared")

        let list = UITestSupport.openStore(in: app, testCase: self)
        let row = UITestSupport.storeRows(in: list).containing(NSPredicate(format: "label == %@", "Missing Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the missing-file fixture is not in the store")
        row.tap()
        let download = app.buttons["Download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 5), "selecting the pack did not offer a download")
        download.tap()
        UITestSupport.showLibrary(in: app)
        UITestSupport.dismissSystemAlerts()

        let store = UITestSupport.storeTab(in: app)
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Failed"), object: store)
        let shown = XCTWaiter().wait(for: [marked], timeout: 15) == .completed
        UITestSupport.attachScreenshot(shown ? "store-tab-failure-mark" : "store-tab-no-failure-mark", to: self)
        XCTAssertTrue(shown, "the store tab does not say a download failed: \(store.value as? String ?? "")")

        store.tap()
        XCTAssertTrue(row.staticTexts["Failed"].waitForExistence(timeout: 5), "the store does not show the failed pack")
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", ""), object: store)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 5), .completed, "opening the store did not clear the mark")
    }
}
