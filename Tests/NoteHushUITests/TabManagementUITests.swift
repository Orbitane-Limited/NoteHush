import XCTest

@MainActor
final class TabManagementUITests: XCTestCase {
  private var app: XCUIApplication!
  private var editor: XCUIElement { app.textViews["note-editor"].firstMatch }
  private var tabs: XCUIElementQuery {
    app.radioButtons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab-"))
  }

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 60
    app = XCUIApplication()
    app.launchEnvironment["NOTEHUSH_TEST_WORKSPACE"] = UUID().uuidString
  }

  override func tearDown() async throws { app.terminate() }

  private func launch() throws {
    app.launch()
    guard editor.waitForExistence(timeout: 10) else { throw Failure.missingEditor }
  }

  private func quit() throws {
    app.typeKey("q", modifierFlags: .command)
    guard app.wait(for: .notRunning, timeout: 10) else { throw Failure.didNotQuit }
  }

  func testPointerAndKeyboardReorderKeepSelectionAndRestoreOrder() throws {
    try launch()
    editor.typeText("First")
    let first = tabs.element(boundBy: 0).identifier
    app.typeKey("n", modifierFlags: .command)
    editor.typeText("Second")
    let second = tabs.element(boundBy: 1).identifier
    app.typeKey("n", modifierFlags: .command)
    editor.typeText("Third")
    let third = tabs.element(boundBy: 2).identifier
    let source = tabs.element(boundBy: 0).coordinate(
      withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let target = tabs.element(boundBy: 2).coordinate(
      withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
    source.press(forDuration: 0.2, thenDragTo: target)
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), [second, third, first])
    XCTAssertEqual(editor.value as? String, "Third")
    app.typeKey("[", modifierFlags: [.command, .control, .shift])
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), [third, second, first])
    XCTAssertEqual(editor.value as? String, "Third")
    try quit()
    try launch()
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), [third, second, first])
    XCTAssertEqual(editor.value as? String, "Third")
    let preview = XCTAttachment(screenshot: app.windows["NoteHush"].screenshot())
    preview.name = "Reordered tabs and close controls"
    preview.lifetime = .keepAlways
    add(preview)
  }

  func testCloseLastTabReopenAfterRestartAndClearHistory() throws {
    try launch()
    editor.typeText("Keep this closed draft")
    let original = tabs.element(boundBy: 0).identifier
    app.typeKey("a", modifierFlags: .command)
    app.typeKey("w", modifierFlags: .command)
    XCTAssertEqual(app.state, .runningForeground)
    XCTAssertEqual(tabs.count, 1)
    XCTAssertEqual(editor.value as? String, "")
    try quit()
    try launch()
    app.typeKey("t", modifierFlags: [.command, .shift])
    XCTAssertEqual(tabs.count, 2)
    XCTAssertEqual(tabs.element(boundBy: 0).identifier, original)
    XCTAssertEqual(editor.value as? String, "Keep this closed draft")
    editor.typeText("Restored selection")
    XCTAssertEqual(editor.value as? String, "Restored selection")
    let id = String(original.dropFirst(4))
    app.buttons["close-tab-\(id)"].click()
    XCTAssertEqual(tabs.count, 1)
    app.menuBars.menuBarItems["File"].click()
    app.menuItems["Clear Recently Closed Tabs"].click()
    try quit()
    try launch()
    app.menuBars.menuBarItems["File"].click()
    XCTAssertFalse(app.menuItems["Reopen Closed Tab"].isEnabled)
    XCTAssertFalse(app.menuItems["Clear Recently Closed Tabs"].isEnabled)
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertEqual(tabs.count, 1)
    XCTAssertEqual(editor.value as? String, "")
  }

  func testOverflowMenuAndKeyboardNavigationRevealHiddenTabs() throws {
    try launch()
    editor.typeText("First overflow draft")
    let first = tabs.element(boundBy: 0).identifier
    for _ in 1...6 { app.typeKey("n", modifierFlags: .command) }
    editor.typeText("Last overflow draft")
    let last = tabs.element(boundBy: 6).identifier
    XCTAssertFalse(app.radioButtons[first].isHittable)
    app.typeKey("t", modifierFlags: [.command, .shift, .option])
    app.menuItems["1. Untitled •"].click()
    XCTAssertEqual(editor.value as? String, "First overflow draft")
    XCTAssertTrue(app.radioButtons[first].isHittable)
    app.typeKey(.tab, modifierFlags: [.control, .shift])
    XCTAssertEqual(editor.value as? String, "Last overflow draft")
    XCTAssertTrue(app.radioButtons[last].isHittable)
    app.buttons["all-tabs"].click()
    XCTAssertTrue(app.menuItems["7. Untitled 7 •"].exists)
    app.typeKey(.escape, modifierFlags: [])
  }

  func testHorizontalAndVerticalLayoutsKeepTabsAndPersistChoice() throws {
    try launch()
    editor.typeText("First draft")
    app.typeKey("n", modifierFlags: .command)
    editor.typeText("Second draft")
    app.typeKey("n", modifierFlags: .command)
    editor.typeText("Selected draft")
    let originalOrder = tabs.allElementsBoundByIndex.map(\.identifier)

    chooseTabLayout("Vertical Sidebar")
    let verticalRail = app.descendants(matching: .any)["vertical-tabs-container"]
    print(
      "Vertical rail after selection: frame=\(verticalRail.frame), "
        + "hittable=\(verticalRail.isHittable)")
    XCTAssertTrue(verticalRail.exists)
    XCTAssertTrue(verticalRail.isHittable)
    XCTAssertLessThan(
      tabs.element(boundBy: 0).frame.minY, verticalRail.frame.minY + 120,
      "Vertical tabs should start below the rail header, not at the bottom of the window.")
    app.typeKey("n", modifierFlags: .command)
    editor.typeText("Vertical draft")
    let verticalDraft = tabs.element(boundBy: 3).identifier
    let initialVerticalFrames = tabs.allElementsBoundByIndex.enumerated()
      .map { "\($0.offset):\($0.element.frame)" }
      .joined(separator: ";")
    print("Vertical tab frames before drag: \(initialVerticalFrames)")
    let verticalScreenshot = XCTAttachment(screenshot: app.windows["NoteHush"].screenshot())
    verticalScreenshot.name = "Vertical tabs before drag"
    verticalScreenshot.lifetime = .keepAlways
    add(verticalScreenshot)
    XCTAssertTrue(tabs.element(boundBy: 0).isHittable)
    XCTAssertTrue(tabs.element(boundBy: 3).isHittable)
    let newTabCloseButton = app.buttons[
      "close-tab-\(String(verticalDraft.dropFirst("tab-".count)))"]
    let tabManagementEnabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "isEnabled == true"), object: newTabCloseButton)
    XCTAssertEqual(XCTWaiter.wait(for: [tabManagementEnabled], timeout: 5), .completed)
    let verticalSource = tabs.element(boundBy: 3).coordinate(
      withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let verticalTarget = tabs.element(boundBy: 0).coordinate(
      withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    verticalSource.press(forDuration: 0.2, thenDragTo: verticalTarget)
    XCTAssertEqual(
      tabs.allElementsBoundByIndex.map(\.identifier),
      [verticalDraft, originalOrder[0], originalOrder[1], originalOrder[2]])
    app.typeKey("]", modifierFlags: [.command, .control, .shift])
    let expectedOrder = [originalOrder[0], verticalDraft, originalOrder[1], originalOrder[2]]
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), expectedOrder)
    app.buttons["close-tab-\(String(originalOrder[0].dropFirst(4)))"].click()
    app.menuBars.menuBarItems["File"].click()
    app.menuItems["Reopen Closed Tab"].click()
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), expectedOrder)
    app.radioButtons[originalOrder[2]].click()
    XCTAssertEqual(editor.value as? String, "Selected draft")
    assertVerticalTabFrames()

    try quit()
    try launch()
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), expectedOrder)
    XCTAssertEqual(editor.value as? String, "Selected draft")
    assertVerticalTabFrames()

    chooseTabLayout("Horizontal Tabs")
    XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.identifier), expectedOrder)
    XCTAssertEqual(editor.value as? String, "Selected draft")
    assertHorizontalTabFrames()
  }

  func testEmptyDraftShowsQuickStartAndHidesAfterTyping() throws {
    try launch()
    let welcome = app.descendants(matching: .any)["editor-welcome"]
    XCTAssertTrue(welcome.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["welcome-open"].exists)
    XCTAssertTrue(app.staticTexts["welcome-reopen"].exists)
    XCTAssertTrue(app.staticTexts["welcome-paste"].exists)
    editor.typeText("First note")
    XCTAssertFalse(welcome.exists)
    XCTAssertEqual(editor.value as? String, "First note")
  }

  private func chooseTabLayout(_ choice: String) {
    app.menuBars.menuBarItems["View"].click()
    let item = app.menuItems[choice]
    XCTAssertTrue(item.isEnabled)
    item.click()
  }

  private func assertVerticalTabFrames(file: StaticString = #filePath, line: UInt = #line) {
    let frames = tabs.allElementsBoundByIndex.map(\.frame)
    XCTAssertGreaterThanOrEqual(frames.count, 3, file: file, line: line)
    for index in 1..<frames.count {
      XCTAssertEqual(frames[index].minX, frames[0].minX, accuracy: 8, file: file, line: line)
      XCTAssertGreaterThan(frames[index].midY, frames[index - 1].midY, file: file, line: line)
    }
  }

  private func assertHorizontalTabFrames(file: StaticString = #filePath, line: UInt = #line) {
    let frames = tabs.allElementsBoundByIndex.map(\.frame)
    XCTAssertGreaterThanOrEqual(frames.count, 3, file: file, line: line)
    for index in 1..<frames.count {
      XCTAssertEqual(frames[index].minY, frames[0].minY, accuracy: 8, file: file, line: line)
      XCTAssertGreaterThan(frames[index].midX, frames[index - 1].midX, file: file, line: line)
    }
  }

  private enum Failure: Error { case missingEditor, didNotQuit }
}
