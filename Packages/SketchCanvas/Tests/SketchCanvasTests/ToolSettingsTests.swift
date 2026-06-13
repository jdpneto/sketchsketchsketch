import XCTest
@testable import SketchCanvas

final class ToolSettingsTests: XCTestCase {
    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testDefaultsMatchPenStyleDefaults() {
        let d = ToolSettings.defaults
        XCTAssertEqual(d.fountain,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.fountain.defaultWidth))
        XCTAssertEqual(d.ballpoint,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.ballpoint.defaultWidth))
        XCTAssertEqual(d.pencil,
                       ToolSettings.PenConfig(color: .black, width: PenStyle.pencil.defaultWidth))
        XCTAssertEqual(d.highlighter,
                       ToolSettings.PenConfig(color: PenStyle.highlighter.defaultColor,
                                              width: PenStyle.highlighter.defaultWidth))
        XCTAssertEqual(d.eraserMode, .stroke)
        XCTAssertEqual(d.eraserWidth, 20)
        XCTAssertEqual(d.selected, .pen(.fountain))
    }

    func testConfigForStyleReadsTheRightField() {
        let d = ToolSettings.defaults
        XCTAssertEqual(d.config(for: .fountain), d.fountain)
        XCTAssertEqual(d.config(for: .ballpoint), d.ballpoint)
        XCTAssertEqual(d.config(for: .pencil), d.pencil)
        XCTAssertEqual(d.config(for: .highlighter), d.highlighter)
    }

    func testSetConfigWritesTheRightField() {
        var s = ToolSettings.defaults
        let custom = ToolSettings.PenConfig(color: RGBAColor(red: 1, green: 0, blue: 0, alpha: 1),
                                            width: 9)
        s.setConfig(custom, for: .ballpoint)
        XCTAssertEqual(s.ballpoint, custom)
        XCTAssertEqual(s.config(for: .ballpoint), custom)
        // Other pens untouched.
        XCTAssertEqual(s.fountain, ToolSettings.defaults.fountain)
    }

    func testCodableRoundTrip() throws {
        var s = ToolSettings.defaults
        s.eraserMode = .pixel
        s.selected = .pen(.highlighter)
        s.setConfig(ToolSettings.PenConfig(color: RGBAColor(red: 0, green: 0, blue: 1, alpha: 1),
                                           width: 5), for: .pencil)
        let decoded = try JSONDecoder().decode(ToolSettings.self,
                                               from: try JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testStoreLoadReturnsDefaultsWhenMissing() {
        let url = tempDir.appendingPathComponent("missing-tools.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(ToolSettingsStore.load(from: url), ToolSettings.defaults)
    }

    func testStoreLoadReturnsDefaultsWhenCorrupt() throws {
        let url = tempDir.appendingPathComponent("corrupt-tools.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(ToolSettingsStore.load(from: url), ToolSettings.defaults)
    }

    func testStoreSaveLoadRoundTrip() throws {
        let url = tempDir.appendingPathComponent("tools.json")
        var s = ToolSettings.defaults
        s.eraserWidth = 33
        s.selected = .eraser
        s.setConfig(ToolSettings.PenConfig(color: RGBAColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1),
                                           width: 7), for: .fountain)
        try ToolSettingsStore.save(s, to: url)
        XCTAssertEqual(ToolSettingsStore.load(from: url), s)
    }

    func testStoreSaveWritesPrettyJSON() throws {
        let url = tempDir.appendingPathComponent("pretty-tools.json")
        try ToolSettingsStore.save(.defaults, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        // Pretty-printed JSON spans multiple lines.
        XCTAssertTrue(text.contains("\n"))
    }
}
