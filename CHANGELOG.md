<!-- SPDX-License-Identifier: Apache-2.0 -->
# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). The project follows
[Semantic Versioning](https://semver.org/); the API is not stable before 1.0, and breaking changes are listed here.

## [0.1.3] - 2026-12-04

### Added

- Opt-in `LargeFaceTileSkip(minScore:minFaceArea:)` (`minFaceArea` default 0.30) in
  `FaceMaskerConfiguration(largeFaceTileSkip:)`, `nil` (off) by default; it weakens protection. When the whole-photo
  pass finds a face with a score of at least `minScore` whose box covers at least `minFaceArea` of the image, the tile
  passes are skipped, so smaller faces that only the tile passes would find (for example people in the background)
  stay unmasked. `minScore` must be at least the profile's `scoreThreshold` (`invalidConfiguration(parameter:
  "minScore")` when the masker is created). Every result reports a skip: `tilePassesSkipped` on `Detection`,
  `MaskResult` and `FileResult`, and the warning `TILES_SKIPPED_LARGE_FACE`. Show it to the user. With the option off,
  the results are the same as in 0.1.2.
- Optional score thresholds by face size: `DetectorProfile(..., sizeRules: [ScoreSizeRule])` (default `[]`), up to
  4 `ScoreSizeRule(maxFaceSide:scoreThreshold:)`, lets boxes up to a given size (the shorter box side in model-input
  pixels of the detector pass) use a lower threshold than `scoreThreshold`; rules never raise a threshold. Without
  rules the results are exactly those of 0.1.2. A profile with rules masks every pixel the same profile without rules
  masks, and lowering the lowest threshold never removes or shrinks a mask; changing a higher threshold while a rule
  keeps a lower one can move masks (see the score-threshold guide of the faceblur repository). Invalid rules throw
  `invalidConfiguration(parameter: "sizeRules")`. Needs the `FaceBlurCore` framework of the same version.
- Rounded corners for `.rectangle` masks: `MaskingConfiguration(..., cornerRadius:)`, 0 to 1 of the mask's shorter
  half-side, default 0 (square corners). FaceBlur reduces the radius of a mask where needed so that the corner never
  cuts into the detected face box; the mask never covers less than an `.ellipse` with the same expansion.
  `Mask.cornerRadius` holds the radius in pixels, and `Mask.exact(..., cornerRadius:)` takes one as given. Ignored for
  `.ellipse`; with 0 every mask is the same as before.

### Changed

- `Detection.toMaskPlan(masking:)` now applies the profile minimum too: the expansion per axis is the larger of the
  masking passed and `DetectorProfile` `minMaskExpandX`/`minMaskExpandY`, as for every other mask of a detected face.
  Before, the masking was used as passed, so a masking below the profile minimum now gets the larger mask of that
  minimum.
- Masks can be made smaller than the default 1.6 × 1.8. `MaskingConfiguration` `expandX`/`expandY` and `DetectorProfile`
  `minMaskExpandX`/`minMaskExpandY` accept 1.2 to 3.0 for both shapes; the defaults are unchanged, and detected faces
  still get the larger of the profile minimum and the masking value, so a smaller mask needs both lowered. Below the
  default a mask can leave forehead, chin, ears or hair visible. At 1.2 × 1.2 an `.ellipse` leaves the corners of the
  detected face box uncovered; a `.rectangle` covers the whole box. Lower the expansion only after checking your photos
  with faceblur-eval. Every configuration that was valid before gives the same masks as before, except the previous item.

## [0.1.2] - 2026-11-24

Patch release; the public API is unchanged. It has the same version number as the Maven artifact
`io.github.shishark:faceblur`.

### Changed

- Masking is faster; the output is unchanged.
- Two detection passes run at once on two runtime sessions (2 threads per session by default); the results are the
  same. The run time limit covers both passes, and a failure in either one fails the call with the existing errors.
- Masks are composited smallest first (stable for masks of equal size), so the bigger mask is on top where masks
  overlap.

## [0.1.1] - 2026-11-23

Bug-fix release; the public API is unchanged. It has the same version number as the Maven artifact
`io.github.shishark:faceblur`.

### Fixed

- A model run that never returns, or a model that never finishes loading, no longer blocks a masking call or the
  creation of a `FaceMasker`, also on iOS, where a run cannot be stopped. A call still waiting at its time limit throws
  `modelOutputInvalid(findings: ["RUN_TIMEOUT"])` (creating a masker: `modelRejected(findings: ["TIMEOUT"])`) with
  nothing written, and the next call opens a new runtime session first. Such runs are bounded for the whole process:
  once the bound is reached, every `FaceMasker` in the process fails at once with the same errors until one of them
  returns.

### Changed

- SwiftUI demo accessibility pass: the photo stays on screen while masks are edited, moves and resizes are announced and the screen reader focus follows the change, buttons stack at the largest text sizes, no duplicate status text, clearer headings and button names.

### Documentation

- New "Known issue" section in the README on failing fresh Swift Package Manager resolution.
- New "Known issue" section in the README with the cause of the App Store validation messages ITMS-90360 / ITMS-90530 for `onnxruntime.framework` and a build-phase workaround.

## [0.1.0] - 2026-11-12

First release. It has the same version number as the Maven artifact `io.github.shishark:faceblur`, whose library is
packaged here as the `FaceBlurCore` framework.

### Added

- The Swift package `FaceBlur` for iOS 18 and newer (Swift 6.2): a hand-written Swift facade over the library with
  `async` methods and Swift errors, and no Kotlin type in its public API.
- `FaceMasker` (an actor): `detect`, `maskInPlace`, `applyMasks` and `checkProfile` for a `CGContext` or a locked
  `CVPixelBuffer`; `mask(_:orientation:)` for a `CGImage` (masks a copy and returns an upright image);
  `FaceMasker.encodeJPEG` (pixels only, no metadata); and file mode with `detectFile(at:)` and `maskFile(at:to:)`, which
  write a new JPEG without the source's metadata (unless an allow-list is given with `MetadataPolicy.keepAllowlist`) and
  replace the destination in one step. Calls run on a private serial queue of each masker, never on the main thread,
  and are cancelled with Swift task cancellation. `PlanMasker` is for apps that bring their own detector.
- `DetectorModel` and `DetectorProfile`: the app supplies the model (`ModelSource.data` or `.file`), describes it
  (`DetectionFormat.yuNetLayout` or `.genericDetections`), and gives the expected SHA-256; a model with another hash is
  refused with `FaceMaskError.modelIntegrity` before it is parsed. FaceBlur ships no model.
- Masks are opaque. `MaskingConfiguration` (style, shape, expansion, feather) can only make masks larger than the
  defaults: a face's mask is 1.6 times the width and 1.8 times the height of its box by default, and these defaults are
  also the smallest values allowed (`expandX`/`expandY` and `DetectorProfile.minMaskExpandX`/`minMaskExpandY` accept
  1.6 / 1.8 to 3.0; smaller values throw `FaceMaskError.invalidConfiguration(parameter:)`).
- `FaceMaskError`, the one error type, with one case per error of the library; messages never contain paths, file
  names, pixel data or coordinates.
- ONNX Runtime 1.20.0 (Microsoft's Swift package, pinned exactly) with the model session created from verified bytes in
  memory; no model file is written. The product `FaceBlurOrtShim` is for Kotlin Multiplatform apps that register the
  runtime bridge themselves.
- A privacy manifest (`PrivacyInfo.xcprivacy`) in the package: no tracking, no collected data.
- `Examples/SwiftUIDemo`, a SwiftUI app that shows the order of the calls: choose and confirm a model, pick a photo,
  detect, edit the masks with buttons, mask and save a JPEG. It declares no network permission.

### Known issues

- Known issue (iOS): FaceBlur runs with ONNX Runtime 1.20.0 on iOS, an older runtime that lacks some later memory-safety fixes. FaceBlur requires the SHA-256 of your model and refuses models that reference external data before the runtime reads the file, but it cannot make a malicious model safe: load only models you trust, ship them inside your app and hard-code their hash.
