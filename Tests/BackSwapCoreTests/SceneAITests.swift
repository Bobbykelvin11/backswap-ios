import XCTest
@testable import BackSwapCore

final class SceneAITests: XCTestCase {
    // Real answers captured from the live Spaces on 13 Dec 2026.
    let fluxStream = """
    event: generating
    data: null
    event: complete
    data: [{"path": "/tmp/gradio/7577/image.webp", "url": "https://black-forest-labs-flux-1-schnell.hf.space/gradio_api/file=/tmp/gradio/7577/image.webp", "size": null, "orig_name": "image.webp", "mime_type": null, "is_stream": false, "meta": {"_type": "gradio.FileData"}}, 895023812]
    """
    let zStream = """
    event: heartbeat
    data: null

    event: complete
    data: [{"path": "/tmp/gradio/d2d1/image.png", "url": "https://mrfakename-z-image-turbo.hf.space/gradio_api/file=/tmp/gradio/d2d1/image.png", "size": null, "orig_name": "image.png", "mime_type": null, "is_stream": false, "meta": {"_type": "gradio.FileData"}}, 1314645729]
    """

    func testParseFluxComplete() {
        let (_, outcome) = GradioSSEParser.parse(fluxStream)
        guard case .complete(let data)? = outcome else { return XCTFail("no complete") }
        let f = SceneAPIStyle.outputFile(from: data)
        XCTAssertEqual(f?.url, "https://black-forest-labs-flux-1-schnell.hf.space/gradio_api/file=/tmp/gradio/7577/image.webp")
        XCTAssertEqual(f?.path, "/tmp/gradio/7577/image.webp")
    }

    func testParseZImageComplete() {
        let (events, outcome) = GradioSSEParser.parse(zStream)
        XCTAssertEqual(events.first?.event, "heartbeat")
        guard case .complete(let data)? = outcome else { return XCTFail("no complete") }
        XCTAssertEqual(SceneAPIStyle.outputFile(from: data)?.url, "https://mrfakename-z-image-turbo.hf.space/gradio_api/file=/tmp/gradio/d2d1/image.png")
    }

    func testParseQuotaError() {
        let text = "event: error\ndata: {\"error\": \"You have exceeded your free GPU quota (60s requested vs. 0s left).\", \"title\": \"ZeroGPU quota exceeded\"}"
        let (_, outcome) = GradioSSEParser.parse(text)
        guard case .error(let m)? = outcome else { return XCTFail("no error") }
        XCTAssertTrue(m.contains("exceeded"))
        XCTAssertTrue(SceneProviderChain.isQuotaOrBusy(m))
        XCTAssertFalse(SceneProviderChain.isQuotaOrBusy("Invalid prompt"))
    }

    func testNullErrorGetsFriendlyMessage() {
        let (_, outcome) = GradioSSEParser.parse("event: error\ndata: null")
        guard case .error(let m)? = outcome else { return XCTFail("no error") }
        XCTAssertTrue(m.contains("busy"))
    }

    func testOutputFileVariants() {
        XCTAssertEqual(SceneAPIStyle.outputFile(from: .array([.string("/tmp/a.png")]))?.path, "/tmp/a.png")
        XCTAssertEqual(SceneAPIStyle.outputFile(from: .array([.string("https://x/y.png")]))?.url, "https://x/y.png")
        let gallery = JSONValue.array([.array([.object(["image": .object(["path": .string("/tmp/g.webp")]), "caption": .null])])])
        XCTAssertEqual(SceneAPIStyle.outputFile(from: gallery)?.path, "/tmp/g.webp")
        XCTAssertNil(SceneAPIStyle.outputFile(from: .array([])))
        XCTAssertNil(SceneAPIStyle.outputFile(from: .array([.null])))
        XCTAssertNil(SceneAPIStyle.outputFile(from: .array([.string("")])))
    }

    func testPayloads() {
        let flux = SceneAPIStyle.fluxSchnell.payload(prompt: "beach", width: 576, height: 1024, seed: 7)
        XCTAssertEqual(JSONValue.array(flux).encodedString(), "[\"beach\",7,false,576,1024,4]")
        let z = SceneAPIStyle.zImageTurbo.payload(prompt: "beach", width: 576, height: 1024, seed: 7)
        XCTAssertEqual(JSONValue.array(z).encodedString(), "[\"beach\",1024,576,9,7,false]")
        XCTAssertEqual(SceneAPIStyle.fluxSchnell.function, "infer")
        XCTAssertEqual(SceneAPIStyle.zImageTurbo.function, "generate_image")
    }

    func testURLs() {
        let p = SceneCatalog.fluxSchnell
        XCTAssertEqual(p.callURL, "https://black-forest-labs-flux-1-schnell.hf.space/gradio_api/call/infer")
        XCTAssertEqual(p.streamURL(eventID: "abc"), "https://black-forest-labs-flux-1-schnell.hf.space/gradio_api/call/infer/abc")
        XCTAssertEqual(p.fileURL(path: "/tmp/x.webp"), "https://black-forest-labs-flux-1-schnell.hf.space/gradio_api/file=/tmp/x.webp")
        XCTAssertEqual(p.fileURL(path: "https://cdn/x"), "https://cdn/x")
    }

    func testDetectStyle() {
        XCTAssertEqual(SceneAPIStyle.detect(endpoints: ["/infer"]), .fluxSchnell)
        XCTAssertEqual(SceneAPIStyle.detect(endpoints: ["/toggle_seed", "/generate_image", "/generate_image_1"]), .zImageTurbo)
        XCTAssertNil(SceneAPIStyle.detect(endpoints: ["/predict"]))
    }

    func testNormalizeSpaceURL() {
        XCTAssertEqual(SceneCatalog.normalizeSpaceURL("https://huggingface.co/spaces/black-forest-labs/FLUX.1-schnell"), "https://black-forest-labs-flux-1-schnell.hf.space")
        XCTAssertEqual(SceneCatalog.normalizeSpaceURL("evalstate/flux1_schnell"), "https://evalstate-flux1-schnell.hf.space")
        XCTAssertEqual(SceneCatalog.normalizeSpaceURL("https://me-myspace.hf.space/?x=1"), "https://me-myspace.hf.space")
        XCTAssertNil(SceneCatalog.normalizeSpaceURL("  "))
        XCTAssertNil(SceneCatalog.normalizeSpaceURL("hello world"))
    }

    func testFallbackOrder() {
        let b = SceneCatalog.builtIns
        XCTAssertEqual(SceneProviderChain.order(builtIns: b, custom: nil, cooldownUntil: [:], now: 0).map(\.id),
                       ["black-forest-labs/FLUX.1-schnell", "mrfakename/Z-Image-Turbo", "evalstate/flux1_schnell"])
        let custom = SceneProvider(id: "custom:x", name: "Mine", baseURL: "https://x.hf.space", style: .fluxSchnell, builtIn: false)
        XCTAssertEqual(SceneProviderChain.order(builtIns: b, custom: custom, cooldownUntil: [:], now: 0).map(\.id),
                       ["black-forest-labs/FLUX.1-schnell", "mrfakename/Z-Image-Turbo", "custom:x", "evalstate/flux1_schnell"])
        // FLUX is resting after a quota answer: it goes last; the two resting ones are soonest-free first.
        let cool = ["black-forest-labs/FLUX.1-schnell": 500.0, "mrfakename/Z-Image-Turbo": 300.0]
        XCTAssertEqual(SceneProviderChain.order(builtIns: b, custom: nil, cooldownUntil: cool, now: 100).map(\.id),
                       ["evalstate/flux1_schnell", "mrfakename/Z-Image-Turbo", "black-forest-labs/FLUX.1-schnell"])
        // Cooldown over: back to normal order.
        XCTAssertEqual(SceneProviderChain.order(builtIns: b, custom: nil, cooldownUntil: cool, now: 600).first?.id, "black-forest-labs/FLUX.1-schnell")
    }

    func testRequestSize() {
        let v = SceneCatalog.requestSize(aspectWidth: 1080, aspectHeight: 1920)
        XCTAssertEqual(v.height, 1024); XCTAssertEqual(v.width, 576)
        let l = SceneCatalog.requestSize(aspectWidth: 1920, aspectHeight: 1080)
        XCTAssertEqual(l.width, 1024); XCTAssertEqual(l.height, 576)
        let sq = SceneCatalog.requestSize(aspectWidth: 1, aspectHeight: 1)
        XCTAssertEqual(sq.width, 1024); XCTAssertEqual(sq.height, 1024)
        let odd = SceneCatalog.requestSize(aspectWidth: 1, aspectHeight: 10)
        XCTAssertEqual(odd.width % 16, 0); XCTAssertGreaterThanOrEqual(odd.width, 256)
    }

    func testEnrichedPrompt() {
        XCTAssertTrue(SceneCatalog.enrichedPrompt("  beach ").hasPrefix("beach, "))
        XCTAssertTrue(SceneCatalog.enrichedPrompt("").contains("studio"))
        XCTAssertTrue(SceneCatalog.enrichedPrompt("x").contains("no people"))
        XCTAssertFalse(SceneCatalog.suggestions.isEmpty)
    }
}
