import XCTest

final class ThemeTests: XCTestCase {
  @MainActor
  func testLegacyConversationNavigation() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PREVIEW_IOS15"] = "1"
    app.launchEnvironment["PREVIEW_PAGE"] = "inbox"
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Cue")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 30), app.debugDescription)
    row.tap()
    let editor = app.textViews.firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 15), app.debugDescription)
    editor.tap()
    editor.typeText("Ensemble 15")
    XCTAssertEqual(editor.value as? String, "Ensemble 15")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(row.waitForExistence(timeout: 15))
    row.tap()
    XCTAssertTrue(editor.waitForExistence(timeout: 15))
    XCTAssertEqual(editor.value as? String, "Ensemble 15")
    app.navigationBars.buttons["更多"].firstMatch.tap()
    let detail = app.descendants(matching: .any)["详情"].firstMatch
    XCTAssertTrue(detail.waitForExistence(timeout: 12), app.debugDescription)
    detail.tap()
    let login = app.descendants(matching: .any)["登录与授权"].firstMatch
    XCTAssertTrue(login.waitForExistence(timeout: 15), app.debugDescription)
    login.tap()
    XCTAssertTrue(app.navigationBars["登录与授权"].waitForExistence(timeout: 15), app.debugDescription)
  }

  @MainActor
  func testThemeMenu() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PREVIEW_IOS15"] = "1"
    app.launchEnvironment["PREVIEW_PAGE"] = "settings"
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    let theme = app.descendants(matching: .any)["settings.theme"].firstMatch
    XCTAssertTrue(theme.waitForExistence(timeout: 12))
    theme.tap()
    let items = app.descendants(matching: .any)
    let iris = items["鸢尾"].firstMatch
    XCTAssertTrue(iris.waitForExistence(timeout: 6), app.debugDescription)
    for color in ["晴空", "薄荷", "蔷薇", "琥珀"] {
      XCTAssertTrue(items[color].firstMatch.exists)
    }
    Thread.sleep(forTimeInterval: 0.5)
    capture("theme-menu")
    iris.tap()
    let changed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", "鸢尾"), object: theme)
    XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    Thread.sleep(forTimeInterval: 0.6)
    capture("settings-iris")
  }

  @MainActor
  func testLocalBackup() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["PREVIEW_IOS15"] = "1"
    app.launchEnvironment["PREVIEW_PAGE"] = "backup"
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    app.launch()
    let save = app.buttons["backup.save"].firstMatch
    let restore = app.buttons["backup.restore"].firstMatch
    let clear = app.buttons["backup.clear"].firstMatch
    XCTAssertTrue(save.waitForExistence(timeout: 30), app.debugDescription)
    if clear.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp() }
    XCTAssertFalse(restore.isEnabled)
    XCTAssertFalse(clear.isEnabled)
    func confirm(_ button: XCUIElement, _ choice: String, _ shot: String? = nil) {
      button.tap()
      let dialog = app.alerts.firstMatch
      XCTAssertTrue(dialog.waitForExistence(timeout: 15), app.debugDescription)
      XCTAssertTrue(dialog.buttons["取消"].exists)
      let action = dialog.buttons[choice].firstMatch
      let ready = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "hittable == YES"), object: action)
      XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
      if let shot { capture(shot) }
      action.tap()
      let dismissed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == NO"), object: dialog)
      XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 15), .completed)
    }
    confirm(save, "取消", "quick-confirm")
    XCTAssertFalse(restore.isEnabled)
    confirm(save, "备份")
    let date = XCTNSPredicateExpectation(
      predicate: NSPredicate(
        format: "value MATCHES %@", "[0-9]{4}-[0-9]{2}-[0-9]{2} / [0-9]{2}:[0-9]{2}"), object: save)
    XCTAssertEqual(XCTWaiter.wait(for: [date], timeout: 15), .completed)
    XCTAssertTrue(restore.isEnabled && clear.isEnabled)
    Thread.sleep(forTimeInterval: 4.2)
    capture("quick-saved")
    confirm(save, "覆盖")
    confirm(restore, "取消", "quick-restore")
    confirm(restore, "恢复")
    confirm(clear, "取消", "quick-clear")
    XCTAssertTrue(restore.isEnabled)
    confirm(clear, "清除")
    let disabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == NO"), object: restore)
    XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 15), .completed)
    XCTAssertFalse(clear.isEnabled)
  }

  private func capture(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
