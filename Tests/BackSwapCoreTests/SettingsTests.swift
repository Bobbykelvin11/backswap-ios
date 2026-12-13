import XCTest
@testable import BackSwapCore

final class SettingsTests: XCTestCase {
    func testRoundTrip() {
        let mem = MemoryStore()
        let store = SettingsStore(store: mem)
        XCTAssertEqual(store.load(), EditSettings())
        var s = EditSettings()
        s.background = .preset; s.presetID = "neon"; s.feather = 0.8; s.smoothing = 0.2; s.framing = .verticalFit
        s.codec = .h264; s.colorMatch = true; s.backgroundDim = 0.3; s.useGradient = true
        s.color = RGBColor(hex: "#FF0000")!
        store.save(s)
        XCTAssertEqual(store.load(), s)
        store.reset()
        XCTAssertEqual(store.load(), EditSettings())
    }

    func testFileBackgroundsAreNotRestored() {
        let store = SettingsStore(store: MemoryStore())
        var s = EditSettings()
        s.background = .video; s.backgroundVideoTrimStart = 4; s.subjectScale = 1.4; s.subjectOffsetX = 0.2
        store.save(s)
        let l = store.load()
        XCTAssertEqual(l.background, .blur)
        XCTAssertEqual(l.backgroundVideoTrimStart, 0)
        XCTAssertEqual(l.subjectScale, 1)
        XCTAssertEqual(l.subjectOffsetX, 0)
    }

    func testOldOrBrokenDataLoadsDefaults() throws {
        let mem = MemoryStore()
        mem.set(Data("not json".utf8), forKey: SettingsStore.key)
        XCTAssertEqual(SettingsStore(store: mem).load(), EditSettings())
        // Partial data from an older version + an unknown enum value + out-of-range numbers.
        mem.set(Data("{\"feather\": 0.9, \"framing\": \"square\", \"backgroundDim\": 5, \"presetID\": \"gone\"}".utf8), forKey: SettingsStore.key)
        let l = SettingsStore(store: mem).load()
        XCTAssertEqual(l.feather, 0.9)
        XCTAssertEqual(l.framing, .original)
        XCTAssertEqual(l.backgroundDim, 0.8)
        XCTAssertEqual(l.presetID, "studio")
        XCTAssertEqual(l.codec, .hevc)
    }

    func testClamp() {
        var s = EditSettings()
        s.subjectScale = .nan; s.subjectOffsetY = 9; s.blurStrength = -1; s.backgroundBrightness = 2
        s.clamp()
        XCTAssertEqual(s.subjectScale, 1); XCTAssertEqual(s.subjectOffsetY, 0.6); XCTAssertEqual(s.blurStrength, 0); XCTAssertEqual(s.backgroundBrightness, 0.5)
        s.subjectScale = 1.5; s.subjectOffsetX = 0.3
        s.resetSubject()
        XCTAssertEqual(s.subjectScale, 1); XCTAssertEqual(s.subjectOffsetX, 0)
    }

    func testHexColor() {
        XCTAssertEqual(RGBColor(hex: "#ff8000")?.hex, "#FF8000")
        XCTAssertEqual(RGBColor(hex: "fff")?.hex, "#FFFFFF")
        XCTAssertNil(RGBColor(hex: "#12345"))
        XCTAssertNil(RGBColor(hex: "zzzzzz"))
        XCTAssertEqual(RGBColor(r: 2, g: -1, b: 0.5).hex, "#FF0080")
        XCTAssertEqual(RGBColor(hex: "#FFFFFF")!.luminance, 1, accuracy: 1e-9)
    }

    func testPresets() {
        XCTAssertGreaterThanOrEqual(BackgroundPreset.all.count, 6)
        XCTAssertEqual(Set(BackgroundPreset.all.map(\.id)).count, BackgroundPreset.all.count, "unique ids")
        for p in BackgroundPreset.all { XCTAssertEqual(p.colors.count, 2) }
        XCTAssertEqual(BackgroundPreset.find("neon").name, "Neon Night")
        XCTAssertEqual(BackgroundPreset.find("nope").id, "studio")
        XCTAssertEqual(BackgroundKind.allCases.count, 6)
        XCTAssertEqual(OutputFraming.allCases.map(\.title), ["Original", "9:16 Fill", "9:16 Fit"])
    }
}
