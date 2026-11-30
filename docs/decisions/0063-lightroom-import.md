# 0063. Importing Lightroom edits from XMP

Date: 2026-11-30
Status: Accepted. Extends 0002 and 0022.

## Context
Issue #174. A person moving from Lightroom Classic has edits in their folders that Proof ignores. Lightroom writes its develop settings into XMP as `crs:` (Camera Raw settings) tags: in an `.xmp` sidecar beside a RAW file, and inside JPEG, TIFF and DNG files. It writes them only when Catalog Settings › Metadata › "Automatically write changes into XMP" is on, or after Metadata › Save Metadata to File. Collections, virtual copies, snapshots and history stay in the catalog.

Lightroom Classic 15 also writes an `.acr` file beside the photo for heavy edits: masks and AI settings such as Denoise and Distraction Removal. The `.xmp` keeps the other settings.

Proof's Basic, Color, Curve and Crop controls follow Lightroom's names and scales, so most values can copy across as they are. Proof renders with `CIRAWFilter` and Lightroom with Adobe's engine and camera profiles, so the same values give a close starting point, not the same pixels. The base profile is the largest difference.

## Decision
- **Command.** Photo › Import Lightroom Edits acts on the selected photos in Browse and on the photo in Edit. It is also in the right-click menu on the Mac and the touch-and-hold menu on iPad and iPhone, which act on every selected photo in Select mode.
- **Where settings are read.** From the photo's `.xmp` sidecar when it has develop settings, otherwise from the XMP inside the photo. Both are read with `NSFileCoordinator`. The XMP and the original are never written to. The `.acr` file isn't read; when there is one, the summary says some settings couldn't be imported.
- **What counts as Lightroom edits.** XMP with `crs:HasSettings="True"` or a `crs:Exposure2012` value. A camera can write `crs:` tags of its own, such as the Leica M11's default noise reduction, which aren't edits. Edits from process version 2010 or earlier (`crs:ProcessVersion` below 6.7) are skipped, since their sliders work differently. A JPEG or TIFF whose `crs:RawFileName` names another file is a Lightroom export with the edits already applied, and is skipped.
- **Result.** Each photo gets an ordinary edit at the current `processVersion`, starting from the edit it opens with (decision 0035), as one undo step named Import Lightroom Edits. The edit format doesn't change.
- **Replacing.** When some of the photos have a Proof edit, Proof asks once for the whole selection: Replace Edits, or Import Only Unedited Photos when some have none.
- **Summary.** An alert says how many photos were imported and how many were skipped, and why. When no edits are found, it explains how Lightroom saves them to files. One photo imported with every setting needs no alert, since the photo shows the result.

### Mapping

| Lightroom (`crs:`) | Proof |
| --- | --- |
| `Exposure2012`, `Contrast2012`, `Highlights2012`, `Shadows2012`, `Whites2012`, `Blacks2012`, `Texture`, `Clarity2012`, `Dehaze`, `Vibrance`, `Saturation` | The Basic sliders of the same names, same scales. Values beyond Proof's ranges are clamped. |
| `WhiteBalance`, `Temperature`, `Tint` | RAW files only. As Shot keeps the camera's white balance. Auto and Custom keep Lightroom's Kelvin and tint. Daylight, Cloudy, Shade, Tungsten, Fluorescent and Flash keep Lightroom's values under Proof's preset of the same name. |
| `HueAdjustment*`, `SaturationAdjustment*`, `LuminanceAdjustment*` | Selective Color hue, saturation and brightness for the same eight ranges, Red to Magenta. |
| `ConvertToGrayscale`, `GrayMixerRed`, `GrayMixerGreen`, `GrayMixerBlue` | Black & White and its red, green and blue mix. |
| `ToneCurvePV2012` and its `Red`, `Green` and `Blue` | Curve points, from 0–255 to 0–1, at most 16 per channel. Levels are reset. |
| `HasCrop`, `CropTop`, `CropLeft`, `CropBottom`, `CropRight`, `CropAngle` | The crop rectangle and straighten. The edges are fractions of the photo as stored, before its EXIF orientation turns it, as in a DNG `DefaultUserCrop`. A quarter turn made in Lightroom (`tiff:Orientation` in the XMP) becomes Proof's rotation. `HasCrop="False"` removes the crop the photo opens with. |

### Left out
These have no Proof equivalent. When one is set, the summary says some settings couldn't be imported:
- Masks and local adjustments, spot removal and red eye, and anything in an `.acr` file.
- Color Grading and Split Toning.
- The parametric tone curve (`ParametricShadows` and the others).
- Camera profiles other than Adobe Standard and Adobe Color, and creative profiles (`crs:Look`).
- Lens profiles, Upright and AI Denoise.
- A JPEG's white balance, which Lightroom stores as relative values (`IncrementalTemperature`, `IncrementalTint`) and Proof in Kelvin.
- Black & White's orange, yellow, aqua, purple and magenta mix.

Detail, Lens, Transform, Vignette and Grain also count as left out until they are mapped (#373).

## Consequences
- A person's Lightroom work in their folders becomes a starting point in Proof without Lightroom or its catalog.
- The look won't match Lightroom's exactly, most of all in color, because the base profile differs.
- Lightroom presets use the same `crs:` tags, so preset import (#139) can reuse the mapping.
- Proof doesn't write `crs:` tags back. Lightroom overwrites the XMP when it saves metadata, and written `crs:` tags could replace a person's Lightroom edits.
- The crop edges' orientation and the straighten angle's direction follow Adobe's DNG conventions. They haven't yet been checked against a file saved by Lightroom (#373).
