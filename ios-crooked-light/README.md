# Crooked Light for iPhone

A native port of Android **Crooked Light 0.2.80 build 1016** (branch `gl-looks-prototype`, commit `5b4605b`).
Build 1016 is the reference for every decision; older builds, the AGSL renderer and old mockups are history only.

## On a Mac
1. Install Xcode (15 or newer) and XcodeGen: `brew install xcodegen`.
2. In this folder: `xcodegen generate`, then open `CrookedLight.xcodeproj`.
3. Pick your Apple ID as the Team (Signing & Capabilities), plug in the iPhone, press Run.
   Without a paid developer account the app runs for 7 days before it needs reinstalling.
4. Simulator: no camera there, so the street test picture plays the camera's part.

## What's where
- `CrookedLight/Render/LookShaders.metal`: generated from the 1016 shaders by `tools/gen_shaders.py`
  (never edit by hand; CI fails if it drifts from the Android source).
- `CrookedLight/Model`: Looks, guides and focus rules (Art.kt, GuideShape.kt, Catalog.kt).
- `CrookedLight/UI`: camera screen, Look panel, overlay, viewer, Settings.
- `CrookedLight/Photos`: saving, the app's own photo list, XMP Look/composition metadata.
- `lab/`: the comparison picture and spec used by CI against the real 1016 APK.

## CI
`.github/workflows/ios-crooked-light.yml` builds for iPhone and the Simulator, runs scripted screens, renders
`lab/spec.txt` on iOS and through the 1016 APK on an Android emulator, and publishes the comparison to the
`ios-check` prerelease. Test hooks: `-clShot "look:TILT_SHIFT:0;capture;viewer"` and `-clLab YES`.

Bundle id `com.leisuresuitlissy.crookedlight`. The Android app, its release and its signing are untouched.
