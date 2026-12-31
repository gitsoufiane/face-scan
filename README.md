<div align="center">

<img src="assets/icon.png" alt="Face Scan icon" width="128" height="128" />

# Face Scan

**Private, on-device 3D TrueDepth face scanning, millimeter measurements, glasses & hair previews, and evidence-based care guidance for iPhone.**

[![iOS 18+](https://img.shields.io/badge/iOS-18%2B-0f172a?style=flat-square&logo=apple)](project.yml)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20SwiftPM-f05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-10b981?style=flat-square)](Package.swift)
[![Tests](https://img.shields.io/badge/tests-141%20passing-3b82f6?style=flat-square)](Tests/FaceCoreTests)
[![On-Device](https://img.shields.io/badge/privacy-100%25%20on--device-06b6d4?style=flat-square)](#privacy)

<br />

<img src="assets/hero.jpg" alt="Face Scan 3D TrueDepth mesh visual" width="840" />

</div>

---

Face Scan turns your iPhone's TrueDepth camera into a millimeter-scale 3D face and head scanner. Everything runs locally on your device — no accounts, no cloud uploads, and zero third-party packages.

## Features

- **3D TrueDepth Reconstruction** — Fuses depth frames into a clean 3D face and head mesh with live coverage guidance, lens-distortion correction, and multi-angle texture projection.
- **Bank Card Scale Check** — Calibrates and verifies your iPhone's depth camera accuracy against an ISO/IEC 7810 ID-1 bank card (85.60 × 53.98 mm).
- **Measurements, Fixed vs. Changeable & Clinical References** — Reports millimeter widths, angles, side-to-side balance, and 95% repeatability margins. Tags each measurement as **Fixed structure** vs. **Changeable** soft tissue, includes orthodontic soft-tissue reference averages (Legan & Burstone, Ricketts E-line) clearly marked as reference averages rather than beauty goals, and tracks real multi-week changes while filtering out single-scan noise.
- **Health & Care Score (0–100, 100% Improvable)** — Tracks controllable daily care habits (SPF 30+, colorful produce for carotenoid skin glow, barrier care, sleep/salt, gentle hair care) plus scan accuracy (bank-card check, 3-scan average, consistent light) — zero points from genetics or bone structure.
- **Standardized Lighting Check** — Evaluates live room brightness and color temperature against your previous scan during capture, and checks lighting + time-of-day consistency when comparing before/after skin photos.
- **3D Glasses & VR Fit** — Measures temple width, nose bridge, ear depth, recommended frame width, and an eye-center spacing estimate (clearly marked as an estimate, not an optician's clinical PD), with interactive 3D frame try-on.
- **3D Hair & Beard Preview** — Estimates top hair thickness and lets you preview haircut lengths, clipper guards, and beard styles directly on your 3D head.
- **Evidence-Based Personal Plan** — Practical Skin, Face, Hair, and Skip guidance citing clinical trials and dermatology sources (AAD, NHS, Cleveland Clinic, PubMed). Separates proven science from barber style tips, filters out unproven trends (mewing, jaw-chewing gum, face yoga, harsh skin bleach), and blocks slimming advice for underweight or underage profiles.
- **Private On-Device AI & AI Brief Export** — Uses Apple's on-device `FoundationModels` (iOS 26+) to summarize your plan and answer questions privately on your iPhone, plus 1-tap **Copy AI Brief** and **JSON + Markdown** export (measurements and caveats only — no photos or personal identifiers) for Claude, ChatGPT, or Gemini.

## Architecture

```mermaid
flowchart LR
    TD["TrueDepth Camera\nARKit Depth + Photos"] --> FC["FaceCore (SwiftPM)\nFusionVolume · Reconstructor · Measurements"]
    FC --> R["Report & Tracking\nMargins · Balance · FaceBase Norms"]
    FC --> T["3D Previews\nGlassesFit · HairStudio · SkinMaps"]
    FC --> P["Evidence Plan & Brief\nFacePlan · AIBrief · CoachPrompt"]
    P --> AI["Apple Intelligence (iOS 26+)\nOn-Device FoundationModels"]
    P --> EX["Portable Export\nMarkdown · JSON · PDF · CSV"]
```

## Requirements

- **iPhone** with a Face ID TrueDepth front camera running **iOS 18 or later**
- **iOS 26+** on an Apple Intelligence-capable iPhone for on-device AI summaries and Q&A *(Copy AI Brief & JSON/Markdown export work on any iOS 18+ iPhone)*
- **Mac** with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) to build from source

## Build & Run

1. Install XcodeGen (if not already installed) and generate the Xcode project:

   ```bash
   brew install xcodegen
   xcodegen generate
   ```

2. Open `FaceScan.xcodeproj` in Xcode (or edit `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml` to match your Apple Developer team), select your iPhone, and press **Run**.

   To try the UI on the iOS Simulator without a TrueDepth camera, add `-demo` to the scheme's launch arguments to load synthetic demo scans.

## Testing

The entire geometry, measurement, calibration, hair, glasses, plan, health score, lighting, and AI prompt engine lives in the pure-Swift `FaceCore` package and runs directly on macOS:

```bash
swift test
```

For release-mode verification of all 141 tests across 16 suites:

```bash
swift test -c release
```

## Project Layout

```text
face-scan/
├── App/                  # SwiftUI views, ARKit capture, SceneKit 3D previews, OnDeviceCoach
├── Sources/FaceCore/     # Pure-Swift 3D reconstruction, measurements, glasses/hair, FacePlan, AIBrief
├── Tests/FaceCoreTests/  # 141 Swift Testing unit tests across 16 suites
├── assets/               # README icon and hero visual
├── Package.swift         # FaceCore SwiftPM manifest (zero external dependencies)
└── project.yml           # XcodeGen specification for FaceScan.app
```

## Privacy

- All depth fusion, measurements, skin maps, and on-device AI queries run **100% locally on your iPhone**.
- Zero analytics, zero crash-reporting SDKs, zero network calls, and zero third-party dependencies.
- Exported AI briefs (`Markdown` / `JSON`) contain only numeric measurements, margins, and caveats — never photos or personal identifiers.
- Open **About you → Data & storage** at any time to clean temporary cache/exports, delete all scans, or completely reset the app and erase all local data.

## Disclaimer

Face Scan provides general measurement, styling, and educational information, not medical, dental, dermatological, or optical advice. Eye-center spacing is an estimate from eye openings; always see an optician for prescription glasses, and consult a doctor or dermatologist for pain, sudden swelling, or changing skin spots.
