//
//  LumistoraUITests.swift
//  LumistoraUITests
//
//  Created by administrator on 25/05/2025.
//

import XCTest

final class LumistoraUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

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
    }

    /// Regression for terminating the process while an AVCapture preview is
    /// active, then opening the app again. The Simulator uses CameraView's mock
    /// preview, while still exercising SwiftUI presentation/restoration and the
    /// app/session lifecycle boundaries involved in the reported crash.
    @MainActor
    func testRelaunchAfterTerminationFromCapture() throws {
        let app = XCUIApplication()
        app.launch()

        let captureButton = app.buttons["Capture"]
        XCTAssertTrue(captureButton.waitForExistence(timeout: 8))
        captureButton.tap()

        XCTAssertTrue(
            app.staticTexts["📸 Camera Preview (Simulator)"].waitForExistence(timeout: 5),
            "Capture preview should be active before termination"
        )

        app.terminate()
        app.launch()

        XCTAssertTrue(
            app.buttons["Capture"].waitForExistence(timeout: 8),
            "The app should relaunch normally after being terminated from Capture"
        )
    }

    @MainActor
    func testStoryLightStorageInfoOpensOnDemand() throws {
        let app = XCUIApplication()
        app.launch()

        let info = app.buttons["Photo storage information"]
        XCTAssertTrue(info.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts["Keeping a Copy of Your Photos"].exists)
        info.tap()
        XCTAssertTrue(app.alerts["Keeping a Copy of Your Photos"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(app.alerts["Keeping a Copy of Your Photos"].exists)
    }

    @MainActor
    func testCaptureSavesIntoExistingStoryLight() throws {
        let app = XCUIApplication()
        app.launch()

        let firstFolder = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Story Light 1")
        ).firstMatch
        XCTAssertTrue(firstFolder.waitForExistence(timeout: 8))
        let countText = firstFolder.label.components(separatedBy: " / 10 images").first ?? ""
        let previousCount = Int(countText.components(separatedBy: ", ").last ?? "") ?? 0

        let capture = app.buttons["Capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 8))
        capture.tap()
        let shutter = app.buttons["Take photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 8))
        shutter.tap()
        let save = app.buttons["Save photo"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        let expected = "\(previousCount + 1) / 10 images"
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", expected)
        ).firstMatch.waitForExistence(timeout: 15))
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
