//
//  UITests.swift
//  UITests
//
//  Created by Magesh K on 21/02/25.
//  Copyright © 2025 SideStore. All rights reserved.
//

import XCTest
import Foundation

final class UITests: XCTestCase {
    
    // Handle to the homescreen UI
    private static let springboard_app = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private static let spotlight_app = XCUIApplication(bundleIdentifier: "com.apple.Spotlight")
    
    private static let searchBar = spotlight_app.textFields["SpotlightSearchField"]

    private static let APP_NAME = "NVD Sideload"
    
    func printAllMethods(of className: String) {
        guard let cls: AnyClass = objc_getClass(className) as? AnyClass else {
            print("Class \(className) not found")
            return
        }

        var methodCount: UInt32 = 0
        if let methodList = class_copyMethodList(cls, &methodCount) {
            for i in 0..<Int(methodCount) {
                let method = methodList[i]
                let sel = method_getName(method)
                print(String(describing: sel))
            }
            free(methodList)
        }
    }
    
    override func setUpWithError() throws {
        // ensure the swizzle only happens once
        if !Self.mockIdlingPrivateApiToNoOp {
            let original = class_getInstanceMethod(
                objc_getClass("XCUIApplicationProcess") as? AnyClass,
                // this is the new method signature obtained via reflection
                Selector(("waitForQuiescenceIncludingAnimationsIdle:isPreEvent:"))
            )
            let replaced = class_getInstanceMethod(type(of: self), #selector(Self.replace))
            if let original, let replaced{
                method_exchangeImplementations(original, replaced)
            }
            Self.mockIdlingPrivateApiToNoOp = true
        }
        
        /* UNCOMMENT below to enable the printing of private members of XCUIApplicationProcess */
//        printAllMethods(of: "XCUIApplicationProcess")
    
        // Put setup code here. This method is called before the invocation of each test method in the class.
//        Self.dismissSpotlight()
//        Self.deleteMyApp()
        Self.deleteMyApp2()

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false
        
        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }
    
    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
        super.tearDown()
    }
   
    
//    @MainActor   // Xcode 16.2 bug: UITest Record Button Disabled with @MainActor, see: https://stackoverflow.com/a/79445950/11971304
    



    
//    @MainActor
//    func testLaunchPerformance() throws {
//        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
//            // This measures how long it takes to launch your application.
//            measure(metrics: [XCTApplicationLaunchMetric()]) {
//                XCUIApplication().launch()
//            }
//        }
//    }
}

// Helpers
private extension UITests {
    
    class func dismissSpotlight(){
        // ignore spotlight if it was shown
        if searchBar.exists {
            let clearButton = searchBar.buttons["Clear text"]
            if clearButton.exists{
                clearButton.tap()
            }
        }
        springboard_app.tap()
    }
    
    class func deleteMyApp() {
        XCUIApplication().terminate()
        dismissSpringboardAlerts()
        
//        XCUIDevice.shared.press(.home)
        springboard_app.swipeDown()
        
        let searchBar = Self.searchBar
        _ = searchBar.exists || searchBar.waitForExistence(timeout: 5)
        searchBar.typeText(APP_NAME)

        // Rest of the deletion flow...
        let appIcon = spotlight_app.icons[APP_NAME]
        // if it exists keep going immediately else wait for upto 5 sec with polling every 1 sec for existence
        if appIcon.exists || appIcon.waitForExistence(timeout: 5) {
            appIcon.press(forDuration: 1)
            
            let deleteAppButton = spotlight_app.buttons["Delete App"]
            _ = deleteAppButton.exists || deleteAppButton.waitForExistence(timeout: 5)
            deleteAppButton.tap()
            
            let confirmDeleteButton = springboard_app.alerts["Delete “\(APP_NAME)”?"]
            _ = confirmDeleteButton.exists || confirmDeleteButton.waitForExistence(timeout: 5)
            confirmDeleteButton.scrollViews.otherElements.buttons["Delete"].tap()
        }
        
        let clearButton = searchBar.buttons["Clear text"]
        _ = clearButton.exists || clearButton.waitForExistence(timeout: 5)
        clearButton.tap()
        
        springboard_app.tap()
    }
    
    @objc func replace() {
        return
    }
    
    static var mockIdlingPrivateApiToNoOp = false

    
    class func deleteMyApp2() {
        XCUIApplication().terminate()
        dismissSpringboardAlerts()
        
        // Rest of the deletion flow...
        let appIcon = springboard_app.icons[APP_NAME]
        // if it exists keep going immediately else wait for upto 5 sec with polling every 1 sec for existence
        if appIcon.exists || appIcon.waitForExistence(timeout: 5) {
            appIcon.press(forDuration: 1)
            
            do {
                let button = springboard_app.buttons["Remove App"]
                _ = button.exists || button.waitForExistence(timeout: 5)
                button.tap()
                _ = springboard_app.waitForExistence(timeout: 0.5)
            }
            do {
                let button = springboard_app.buttons["Delete App"]
                _ = button.waitForExistence(timeout: 0.5)
                button.tap()
                _ = springboard_app.waitForExistence(timeout: 0.5)
            }
            do {
                let button = springboard_app.buttons["Delete"]
                _ = button.waitForExistence(timeout: 0.5)
                button.tap()
                _ = springboard_app.waitForExistence(timeout: 0.5)
            }

//            // Press home once to make the icons stop wiggling
//            XCUIDevice.shared.press(.home)
        }
    }
    
    
    
    class func dismissSpringboardAlerts() {
        for alert in springboard_app.alerts.allElementsBoundByIndex {
            if alert.exists {
                // If there's a "Cancel" button, tap it; otherwise, tap the first button.
                if alert.buttons["Cancel"].exists {
                    alert.buttons["Cancel"].tap()
                } else if let firstButton = alert.buttons.allElementsBoundByIndex.first {
                    firstButton.tap()
                }
            }
        }
    }
}


struct SeededGenerator: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        // A basic LCG (not cryptographically secure, but fine for testing)
        seed = 6364136223846793005 &* seed &+ 1
        return seed
    }
}


// Test guts (definition)
private extension UITests {
    
    
    
    

    

    
    
}





extension String {
    var trimmedIndentation: String {
        let lines = self.split(separator: "\n", omittingEmptySubsequences: false)
        let minIndent = lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } // Ignore empty lines
            .map { $0.prefix { $0.isWhitespace }.count }
            .min() ?? 0
        
        return lines.map { line in
            String(line.dropFirst(minIndent))
        }.joined(separator: "\n")
    }
}
