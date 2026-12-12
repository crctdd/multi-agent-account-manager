import XCTest

final class ThemeTests: XCTestCase {
  @MainActor
  func testThemeMenu() {
    continueAfterFailure = false
    let app = XCUIApplication()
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

  private func capture(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
