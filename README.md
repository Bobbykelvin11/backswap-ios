# BackSwap

Free iPhone app (iOS 16+) that changes the background of a video. No account, no paywall, no watermark.

- **Import:** two big tiles — **Pick from Gallery** (PHPicker, iCloud videos download on pick) and **Pick from Files**.
- **Person cutout on-device:** Apple Vision `VNGeneratePersonSegmentationRequest` on every frame (`.balanced` for the live preview, `.accurate` for export, with a "fast export" option), edge refine curve + feather slider, motion-adaptive temporal smoothing between frames (anti-flicker), mask scaled to full frame.
- **Backgrounds:** Blur (strength), solid colour or gradient, built-in presets drawn in code (work offline), photo from Gallery, video from Gallery (looped from a chosen start point), and **AI Scene** from a text prompt through free Hugging Face Gradio Spaces (FLUX.1 schnell → Z-Image Turbo → your own Space → FLUX.1 schnell backup; optional free HF token in the Keychain; clear error + Retry when the free quota is used).
- **Edit:** drag/pinch the person (or sliders), background dim/brightness, gentle colour match of the person to the scene, output Original / 9:16 Fill / 9:16 Fit.
- **Export:** AVAssetReader → Vision + Core Image → AVAssetWriter, frame by frame inside autoreleasepools (long videos are fine), original frame timing and audio (AAC), HEVC or H.264 high bitrate, progress + cancel, saved to a **BackSwap** album in Photos + share sheet + Save to Files.

Works best with a clear person in frame; objects that aren't people are not cut out.

Pure-Swift logic lives in `Shared/Core` (SwiftPM target `BackSwapCore`) with unit tests: `swift test`.
The app is generated with XcodeGen (`project.yml`) and built unsigned by GitHub Actions (`.github/workflows/build-ipa.yml`).
