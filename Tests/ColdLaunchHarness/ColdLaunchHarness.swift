import AppKit
import NativeFixtureSupport
import NoteHushCore

/// Host-only integration driver. Never linked into the app. It launches only the
/// separately identified UITesting build and owns every fixture it writes.
@main
@MainActor
enum ColdLaunchHarness {
  static func main() async {
    do {
      guard CommandLine.arguments.count == 2 else { throw Failure.arguments }
      try await Scenario(
        applicationURL: URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
      ).run()
      print(
        "Cold launch: isolation, file event, dirty recovery, restart and independent caret/scroll passed"
      )
    } catch {
      let reason = (error as? Failure).map { String(describing: $0) } ?? "fixtureOperationFailed"
      FileHandle.standardError.write(Data("Cold launch failed: \(reason)\n".utf8))
      exit(1)
    }
  }

  fileprivate enum CheckpointStage: String {
    case initialFileEvent
    case dirtyDraftAndFileEvent
    case normalRestart
    case middleViewportRestoration
    case topViewportRestoration
  }

  fileprivate struct CheckpointObservation: CustomStringConvertible {
    let applicationActive: Bool
    let applicationTerminated: Bool
    let recoveryFileExists: Bool
    let snapshotReadable: Bool
    let revision: UInt64?
    let tabCount: Int?
    let selectedTabIndex: Int?
    let predicateMatched: Bool?
    let checkpointDetails: String?

    var description: String {
      "appActive=\(applicationActive), appTerminated=\(applicationTerminated), "
        + "recoveryFileExists=\(recoveryFileExists), snapshotReadable=\(snapshotReadable), "
        + "revision=\(revision.map(String.init) ?? "none"), "
        + "tabCount=\(tabCount.map(String.init) ?? "none"), "
        + "selectedTabIndex=\(selectedTabIndex.map(String.init) ?? "none"), "
        + "predicateMatched=\(predicateMatched.map(String.init) ?? "none"), "
        + "checkpointDetails=\(checkpointDetails ?? "none")"
    }
  }

  fileprivate enum Failure: Error {
    case arguments, wrongBuild, appAlreadyRunning, isolationGuardMissing
    case launchRejected(String)
    case checkpointNotObserved(
      stage: CheckpointStage, observation: CheckpointObservation)
    case quitFailed, stateMismatch, sourceChanged
  }
}

@MainActor
private final class Scenario {
  typealias Failure = ColdLaunchHarness.Failure
  typealias CheckpointStage = ColdLaunchHarness.CheckpointStage
  typealias CheckpointObservation = ColdLaunchHarness.CheckpointObservation
  private let bundleID = "pk.codehub.NoteHush.UITesting"
  private let applicationURL: URL
  private let workspaceID = UUID()
  private let fixture: URL
  private let recovery: URL
  private var application: NSRunningApplication?

  init(applicationURL: URL) throws {
    self.applicationURL = applicationURL.standardizedFileURL
    guard let bundle = Bundle(url: self.applicationURL),
      bundle.bundleIdentifier == bundleID,
      bundle.object(forInfoDictionaryKey: "NoteHushRequiresTestWorkspace") as? String == "YES"
    else { throw Failure.wrongBuild }
    guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
      throw Failure.appAlreadyRunning
    }
    fixture = FileManager.default.temporaryDirectory.appending(
      path: "NoteHushColdLaunch-\(workspaceID)")
    recovery = FileManager.default.homeDirectoryForCurrentUser.appending(
      path:
        "Library/Containers/\(bundleID)/Data/Library/Application Support/NoteHush/UITests/\(workspaceID)"
    )
  }

  func run() async throws {
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    do {
      try await rejectUnisolatedLaunch(nil)
      try await rejectUnisolatedLaunch("invalid-fixture")
      let source = fixture.appending(path: "finder.txt")
      let bytes = Data("Finder cold launch\r\nاردو e\u{301} 👩🏽‍💻".utf8)
      try bytes.write(to: source)
      try await launch(file: source)
      let opened = try await checkpoint(stage: .initialFileEvent) { snapshot in
        snapshot.tabs.count == 2 && snapshot.tabs.last?.file?.bookmark != nil
          && snapshot.tabs.last?.text.utf8.elementsEqual(bytes) == true
      }
      guard opened.selectedTabID == opened.tabs[1].id else { throw Failure.stateMismatch }
      try await quit()
      try requireSource(source, bytes)

      // Seed only our UUID fixture after the app has actually terminated.
      // Changing the external file proves cold recovery does not reread over a draft.
      let store = RecoveryStore(directory: recovery)
      guard var pending = try await store.load().snapshot else { throw Failure.stateMismatch }
      pending.revision += 1
      pending.tabs[0].text = "untitled draft 📝"
      pending.tabs[1].text = "dirty e\u{301} 👩🏽‍💻\r\nاردو"
      pending.tabs[1].selection = TextSelection(location: 2, length: 3)
      pending.selectedTabID = pending.tabs[0].id
      pending.closedTabs = [
        ClosedTabSnapshot(tab: TabSnapshot(text: "closed draft"), originalIndex: 1)
      ]
      var preferences = EditorPreferences()
      preferences.fontSize = 18
      preferences.appearance = .dark
      pending.preferences = preferences
      try await store.commit(pending)
      let external = Data("external change must survive Quit".utf8)
      try external.write(to: source)
      var expected = pending
      // Selecting the named tab proves the cold file event actually ran after
      // restoration, rather than merely observing the startup checkpoint.
      expected.selectedTabID = pending.tabs[1].id
      try await launch(file: source)
      _ = try await checkpoint(stage: .dirtyDraftAndFileEvent) { Self.matches($0, expected) }
      try await quit()
      try requireSource(source, external)
      guard let beforeRestart = try await store.load().snapshot else { throw Failure.stateMismatch }
      try await launch(file: nil)
      _ = try await checkpoint(stage: .normalRestart) { Self.matches($0, beforeRestart) }
      try await quit()
      let final = try await store.load()
      guard let snapshot = final.snapshot, Self.matches(snapshot, expected) else {
        throw Failure.stateMismatch
      }
      try requireSource(source, external)
      try await verifyIndependentScroll(store)
      try requireSource(source, external)
      try cleanup()
    } catch {
      // Failure cleanup targets only the process this driver created. A forced
      // teardown never counts as successful Quit and never hides a failing test.
      if let application, !application.isTerminated {
        application.forceTerminate()
        try? await waitUntil { application.isTerminated }
      }
      if application?.isTerminated != false,
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
      {
        try? cleanup()
      }
      throw error
    }
  }

  private func verifyIndependentScroll(_ store: RecoveryStore) async throws {
    let header = "tab-0000000000\r\n"
    let line = "خط e\u{301} 📝.\r\n"
    let text = header + String(repeating: line, count: 256 * 1024 / 16 - 1)
    guard text.utf8.count == 256 * 1024 else { throw Failure.stateMismatch }
    for middleViewport in [true, false] {
      guard var expected = try await store.load().snapshot, !expected.tabs.isEmpty else {
        throw Failure.stateMismatch
      }
      let anchor = middleViewport ? header.utf16.count + 8000 * line.utf16.count : 0
      let offset = middleViewport ? 3.0 : -16.0
      let caret = middleViewport ? 0 : text.utf16.count - 2
      let visibleLine = middleViewport ? 8001 : 0
      guard Self.fixtureLineNumber(in: text, at: anchor) == visibleLine else {
        throw Failure.stateMismatch
      }
      expected.revision += 1
      expected.tabs[0].text = text
      expected.tabs[0].selection = TextSelection(location: caret)
      expected.tabs[0].scroll = TextScrollPosition(anchor: anchor, offset: offset)
      expected.selectedTabID = expected.tabs[0].id
      try await store.commit(expected)
      // The harness has already durably seeded this exact state. A no-op restore
      // should preserve it without forcing an identical recovery revision.
      // Each case starts from an explicit saved viewport, then checks another
      // restart from the app's own checkpoint. The selection lies offscreen.
      for _ in 0..<2 {
        try await launch(file: nil)
        try await waitUntil { self.application?.isActive == true }
        let stage: CheckpointStage
        if middleViewport {
          stage = .middleViewportRestoration
        } else {
          stage = .topViewportRestoration
        }
        _ = try await checkpoint(stage: stage) {
          Self.matches($0, expected, requiresRevisionAdvance: false)
            && Self.matchesScroll($0, caret: caret, visibleLine: visibleLine, offset: offset)
        } failureDetails: { snapshot in
          Self.checkpointDetails(
            snapshot, expected: expected, caret: caret, visibleLine: visibleLine, offset: offset)
        }
        try await quit()
        guard let saved = try await store.load().snapshot,
          Self.matches(saved, expected, requiresRevisionAdvance: false),
          Self.matchesScroll(saved, caret: caret, visibleLine: visibleLine, offset: offset)
        else { throw Failure.stateMismatch }
        expected = saved
      }
    }
  }

  private static func matchesScroll(
    _ snapshot: WorkspaceSnapshot, caret: Int, visibleLine: Int, offset: Double
  ) -> Bool {
    guard let tab = snapshot.tabs.first, let scroll = tab.scroll else { return false }
    // A mixed-direction line's leftmost glyph need not be its first character.
    // Compare the visible logical line and offset, not one arbitrary glyph index.
    return tab.selection == TextSelection(location: caret)
      && fixtureLineNumber(in: tab.text, at: scroll.anchor) == visibleLine
      && abs(scroll.offset - offset) <= 1
  }

  private static func fixtureLineNumber(in text: String, at utf16Offset: Int) -> Int {
    guard (0...text.utf16.count).contains(utf16Offset) else { return -1 }
    // These fixtures contain CRLF. Count LF code units because Swift treats
    // a CRLF pair as one Character, which does not equal Character("\n").
    return text.utf16.prefix(utf16Offset).filter { $0 == 0x0A }.count
  }

  private func rejectUnisolatedLaunch(_ value: String?) async throws {
    let child = Process()
    child.executableURL = applicationURL.appending(path: "Contents/MacOS/NoteHush")
    var environment = ProcessInfo.processInfo.environment
    environment["NOTEHUSH_TEST_WORKSPACE"] = value
    child.environment = environment
    child.standardOutput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try child.run()
    do {
      try await waitUntil { !child.isRunning }
    } catch {
      if child.isRunning { kill(child.processIdentifier, SIGKILL) }
      throw Failure.isolationGuardMissing
    }
    guard child.terminationReason == .exit, child.terminationStatus == EX_CONFIG else {
      throw Failure.isolationGuardMissing
    }
  }

  private func launch(file: URL?) async throws {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
      throw Failure.appAlreadyRunning
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.allowsRunningApplicationSubstitution = false
    configuration.environment = ["NOTEHUSH_TEST_WORKSPACE": workspaceID.uuidString]
    let launched: NSRunningApplication
    do {
      if let file {
        launched = try await NSWorkspace.shared.open(
          [file], withApplicationAt: applicationURL, configuration: configuration)
      } else {
        launched = try await NSWorkspace.shared.openApplication(
          at: applicationURL, configuration: configuration)
      }
    } catch let error as NSError {
      throw Failure.launchRejected("openRequest=\(error.domain):\(error.code)")
    }
    guard launched.bundleIdentifier == bundleID,
      launched.bundleURL?.standardizedFileURL == applicationURL
    else { throw Failure.wrongBuild }
    // Only an identified fixture process is eligible for failure cleanup.
    application = launched
  }

  private func checkpoint(
    stage: CheckpointStage, matches: (WorkspaceSnapshot) -> Bool,
    failureDetails: ((WorkspaceSnapshot) -> String)? = nil
  ) async throws -> WorkspaceSnapshot {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(10))
    var lastObservation = CheckpointObservation(
      applicationActive: application?.isActive ?? false,
      applicationTerminated: application?.isTerminated ?? true,
      recoveryFileExists: false,
      snapshotReadable: false,
      revision: nil,
      tabCount: nil,
      selectedTabIndex: nil,
      predicateMatched: nil,
      checkpointDetails: nil)
    var lastSnapshot: WorkspaceSnapshot?
    while clock.now < deadline {
      guard application?.isTerminated == false else {
        throw Failure.launchRejected("applicationTerminated\(applicationFailureDiagnostics())")
      }
      // Do not create storage for a failed environment handoff; wait for the app.
      let recoveryURL = recovery.appending(path: "session.json")
      let fileExists = FileManager.default.fileExists(atPath: recoveryURL.path)
      let appActive = application?.isActive ?? false
      if fileExists {
        // Read the atomically replaced primary without taking the writer's lock;
        // test observation must not cause a production busy error.
        if let snapshot = try CheckpointReader.read(recoveryURL) {
          lastSnapshot = snapshot
          let selectedTabIndex = snapshot.tabs.firstIndex {
            $0.id == snapshot.selectedTabID
          }
          let predicateMatched = matches(snapshot)
          lastObservation = CheckpointObservation(
            applicationActive: appActive,
            applicationTerminated: false,
            recoveryFileExists: true,
            snapshotReadable: true,
            revision: snapshot.revision,
            tabCount: snapshot.tabs.count,
            selectedTabIndex: selectedTabIndex,
            predicateMatched: predicateMatched,
            checkpointDetails: nil)
          if predicateMatched { return snapshot }
        } else {
          lastObservation = CheckpointObservation(
            applicationActive: appActive,
            applicationTerminated: false,
            recoveryFileExists: true,
            snapshotReadable: false,
            revision: nil,
            tabCount: nil,
            selectedTabIndex: nil,
            predicateMatched: nil,
            checkpointDetails: nil)
        }
      } else {
        lastObservation = CheckpointObservation(
          applicationActive: appActive,
          applicationTerminated: false,
          recoveryFileExists: false,
          snapshotReadable: false,
          revision: nil,
          tabCount: nil,
          selectedTabIndex: nil,
          predicateMatched: nil,
          checkpointDetails: nil)
      }
      try await clock.sleep(until: clock.now.advanced(by: .milliseconds(20)))
    }
    if let lastSnapshot, let failureDetails {
      lastObservation = CheckpointObservation(
        applicationActive: lastObservation.applicationActive,
        applicationTerminated: lastObservation.applicationTerminated,
        recoveryFileExists: lastObservation.recoveryFileExists,
        snapshotReadable: lastObservation.snapshotReadable,
        revision: lastObservation.revision,
        tabCount: lastObservation.tabCount,
        selectedTabIndex: lastObservation.selectedTabIndex,
        predicateMatched: lastObservation.predicateMatched,
        checkpointDetails: failureDetails(lastSnapshot))
    }
    throw Failure.checkpointNotObserved(stage: stage, observation: lastObservation)
  }

  private func applicationFailureDiagnostics() -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    process.arguments = [
      "show", "--last", "2m", "--style", "compact", "--predicate",
      "process == \"NoteHush\" AND (messageType == error OR messageType == fault)",
    ]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      let messages = String(decoding: data, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !messages.isEmpty else { return "(no application error logs)" }
      return "(application error logs: \(messages.suffix(4_000)))"
    } catch {
      return "(error log collection failed: \(error.localizedDescription))"
    }
  }

  private static func checkpointDetails(
    _ actual: WorkspaceSnapshot, expected: WorkspaceSnapshot, caret: Int, visibleLine: Int,
    offset: Double
  ) -> String {
    let tabIDsMatch = actual.tabs.map(\.id) == expected.tabs.map(\.id)
    let tabContentsMatch =
      actual.tabs.count == expected.tabs.count
      && zip(actual.tabs, expected.tabs).allSatisfy {
        $0.text.utf8.elementsEqual($1.text.utf8)
      }
    let firstTab = actual.tabs.first
    let actualScroll = firstTab?.scroll
    let anchorLine =
      if let firstTab, let actualScroll {
        String(fixtureLineNumber(in: firstTab.text, at: actualScroll.anchor))
      } else {
        "none"
      }
    let actualOffset = actualScroll.map { String(format: "%.3f", $0.offset) } ?? "none"
    let firstTabSelectionMatches = firstTab?.selection == TextSelection(location: caret)
    let anchorLineMatches =
      firstTab.flatMap { tab in
        actualScroll.map { fixtureLineNumber(in: tab.text, at: $0.anchor) == visibleLine }
      } ?? false
    let offsetMatches = actualScroll.map { abs($0.offset - offset) <= 1 } ?? false

    return "revisionAdvanced=\(actual.revision > expected.revision), "
      + "tabOrderMatches=\(tabIDsMatch), tabContentsMatch=\(tabContentsMatch), "
      + "selectedTabMatches=\(actual.selectedTabID == expected.selectedTabID), "
      + "firstSelectionMatches=\(firstTabSelectionMatches), "
      + "lastSelectionMatches=\(actual.tabs.last?.selection == expected.tabs.last?.selection), "
      + "lastFileBindingMatches=\(actual.tabs.last?.file == expected.tabs.last?.file), "
      + "closedTabsMatch=\(actual.closedTabs == expected.closedTabs), "
      + "preferencesMatch=\(actual.preferences == expected.preferences), "
      + "scrollAnchorLine=\(anchorLine), expectedScrollLine=\(visibleLine), "
      + "scrollAnchorMatches=\(anchorLineMatches), scrollOffset=\(actualOffset), "
      + "expectedScrollOffset=\(String(format: "%.3f", offset)), scrollOffsetMatches=\(offsetMatches)"
  }

  private func quit() async throws {
    guard let application, application.terminate() else { throw Failure.quitFailed }
    do { try await waitUntil { application.isTerminated } } catch { throw Failure.quitFailed }
  }

  private func waitUntil(_ predicate: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(10))
    while !predicate() {
      guard clock.now < deadline else { throw Failure.quitFailed }
      try await clock.sleep(until: clock.now.advanced(by: .milliseconds(20)))
    }
  }

  private static func matches(
    _ actual: WorkspaceSnapshot, _ expected: WorkspaceSnapshot,
    requiresRevisionAdvance: Bool = true
  ) -> Bool {
    let revisionMatches =
      requiresRevisionAdvance
      ? actual.revision > expected.revision
      : actual.revision >= expected.revision
    return revisionMatches
      && actual.tabs.map(\.id) == expected.tabs.map(\.id)
      && zip(actual.tabs, expected.tabs).allSatisfy { $0.text.utf8.elementsEqual($1.text.utf8) }
      && actual.selectedTabID == expected.selectedTabID
      && actual.tabs.last?.selection == expected.tabs.last?.selection
      && actual.tabs.last?.file == expected.tabs.last?.file
      && actual.closedTabs == expected.closedTabs && actual.preferences == expected.preferences
  }

  private func requireSource(_ source: URL, _ expected: Data) throws {
    guard try Data(contentsOf: source) == expected else { throw Failure.sourceChanged }
  }

  private func cleanup() throws {
    // Both paths were constructed here from a fresh UUID; no arbitrary-path cleanup.
    for url in [recovery, fixture] where FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }
}
