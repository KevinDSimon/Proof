# Proof

Proof is a RAW photo editor for the Mac. It opens photos where they already are, on your Mac, an external drive or a network drive, and never changes the original files; it deletes one only when you ask it to and confirm. Your edits are saved in a small file next to each photo, so there is no catalog or library to import into or keep in sync.

![Proof editing a photo, with the adjustment panel beside it](docs/images/edit.png)

## Features

![The photo browser with the folder list, thumbnail grid and filter](docs/images/browse.png)

**Browse and organize**

- Folders shown as they are on disk, with an All Photos view across every folder you've added
- On iPad and iPhone, photos added from the Photos library without copying them, to rate and edit in Proof; their edits stay in Proof and sync through iCloud
- A thumbnail grid and a filmstrip while editing
- Star ratings, pick and reject flags, and filters that combine them
- Lightroom's keys for rating and flagging (0–5, P, U, X), on the Mac and on iPad with a keyboard
- Ratings and flags read from and saved to XMP sidecars, so other photo apps see them
- An Info panel with camera details, and a title, caption, keywords, creator, copyright and location
- Folders on external and network drives; renamed photos are found again with their edits
- Deleting photos in folders after a confirmation, together with their edits and ratings, into the Trash where the location has one
- On the Mac, File to Archive: copies photos with their edits into dated folders of an archive on a NAS, drive or iCloud Drive, skipping photos already there, and can move the originals to the Trash once every copy is verified
- On the Mac, a memory card shows in the sidebar while it is plugged in, with how many of its photos are new, and Import copies only those into the archive; the card is never changed

**Edit**

- The camera maker's color profile embedded in DNGs such as the Leica M11's, or Apple's, with the profile in use shown for every photo
- White balance (with an eyedropper), exposure, contrast, highlights, shadows, whites and blacks
- Texture, clarity, dehaze, vibrance and saturation, and an Auto button that sets white balance and tone together
- Tone curve for all channels or red, green and blue separately, with a histogram, and with a film chosen, the film's own response drawn behind it
- Selective color: hue, saturation and brightness for eight color ranges
- Black and white with Green, Yellow-green, Yellow, Orange and Red filters
- Sharpening and noise reduction that look on screen as they will in the export, with zoom to 100% and beyond
- Lens corrections from the camera's profile, manual distortion, chromatic aberration and lens vignetting (Corner Brightness)
- Perspective correction, automatic or guided by lines you draw
- Crop, straighten, rotate and flip
- Spot removal for dust and blemishes, as circles or strokes painted over hairs and scratches, healed or cloned from a source Proof picks and you can move
- Masks: linear and radial gradients, a brush, and the photo's subject, added to or subtracted from each other and limited by a luminance or color range mask, each with its own exposure, tone, presence and color sliders
- Before and after, undo, and a History panel to step back through changes
- Copy and paste settings between photos

**Looks and effects**

- Film stocks simulated by spektrafilm, each printed on the paper its profile was made for: color negatives (Kodak Portra 160, 400 and 800, Ektar 100, Gold 200, Ultramax 400, Fujifilm C200, X-TRA 400 and Pro 400H), cine stocks (Kodak Vision3 50D, 250D and 500T, and CineStill 800T from Negs, adapted from Fotufilm), slide films, scanned with no paper (Fujifilm Velvia 50 and Provia 100F, and Kodak Ektachrome 100 and Kodachrome 64, with Velvia 50 from Negs, adapted from Fotufilm), and black-and-white stocks (Kodak Tri-X 400 and T-MAX 100, Ilford HP5 Plus, Delta 3200 and FP4 Plus, and Fujifilm Acros 100 II from Negs, and Kodak T-MAX 400 and T-MAX P3200 made from Kodak's data sheets, printed on Ilford Multigrade RC Deluxe, with Green, Yellow-green, Yellow, Orange and Red filters on the lens), where exposure changes the look as it does on film, with each stock's own grain and halation, which one Character slider turns down together. Choosing a stock meters the photo first, center-weighted, as Negs does, and sets Exposure so the middle tones reach the film at middle gray; on the Mac and iPad, Auto Exposure can also meter with Matrix, Partial or Highlight-weighted, or with Camera, which matches the brightness of the preview the camera stored in the file. On the Mac and iPad, the inspector has five tabs, Looks, Light, Color, Detail and Effects, under a histogram, and Looks shows the stocks as previews of the photo. On iPhone, Looks, Light, Color and Finish are tabs in a panel below the photo, Crop is in the top bar, and Spot Removal and Masks are under More
- Photos edited with a `.cube` LUT before LUTs were removed (#467) keep it: the Looks tab shows its name and strength, and can remove it
- Vignette, film grain, halation and bloom
- Lens diffusion filters: Glimmerglass, Black Pro-Mist, Pro-Mist and CineBloom, at the grades they are sold in

**Export**

- JPEG, HEIC and TIFF, at full size, a long edge in pixels, a print size, or a 4×6 or 5×7 print
- sRGB, Display P3 or Adobe RGB color
- A border as Lightroom's export makes one: Even, 1:1, 2:3, 3:2, 4:5 or 3:4, with a Thickness from 1 to 25, or separate margins on each side
- Several photos at once in the background, keeping camera details, rating and description
- Saved export destinations for folders you export to often
- On iPad and iPhone, to the share sheet, Files or Photos

## Install

Proof needs a Mac with Apple silicon (M1 or later) running macOS 27 or later.

1. Download the `.dmg` file from the [latest release](https://github.com/KevinDSimon/Proof/releases/latest).
2. Open it and drag Proof to the Applications folder shown beside it.
3. Open Proof from Applications. The first time, macOS asks you to confirm that you want to open an app downloaded from the internet.
4. Choose File › Add Folder… (⌘O) and pick a folder of RAW, JPEG or HEIC photos. JPEG and HEIC photos are edited like RAW photos, without the sharpening, noise reduction and lens profile that need RAW data. Proof sees only the folders you choose, and remembers them the next time it opens.

Proof opens the RAW formats macOS supports, including DNG and the formats of most current cameras.

Your original photos are never changed. Proof removes them only when you confirm Delete Photo… or choose Move in File to Archive. Edits go into a `.proof` file next to each photo, and ratings and flags into an `.xmp` file, which other photo apps can read too. To remove everything Proof added to a folder, delete those files.

To report a problem, [open a bug report](https://github.com/KevinDSimon/Proof/issues/new/choose).

## Build from source

You need a Mac with Apple silicon, macOS 27 and Xcode 27 or later.

1. Clone this repository and open `App/Proof.xcodeproj` in Xcode.
2. Choose the **Proof** scheme and **My Mac** as the destination.
3. Choose Product › Run (⌘R).

The app is signed to run locally, so you don't need an Apple developer account. To build and test the editing engine from the command line:

```bash
swift build
swift test
```

| Path | What it is |
| --- | --- |
| `App/` | The Mac app and the iPad and iPhone app (SwiftUI) |
| `Sources/ProofKit` | The editing engine: edit settings, rendering, sidecars, XMP and LUTs. It builds for macOS and iOS, and the Mac app and the iPad and iPhone app share it. |
| `Sources/ProofUI` | The app model the Mac app shares with the iPad and iPhone app |
| `Tests/ProofKitTests` | Tests for the engine |
| `docs/` | Architecture, the edit file format, releasing, the roadmap and decision records |
| `scripts/release.sh` | Builds a signed, notarized `.dmg` for a release |
| `scripts/testflight.sh` | Builds the iPad and iPhone app and uploads it to App Store Connect for TestFlight |
| `scripts/bake-film-tables.sh` | Rebakes the film stocks' tables from spektrafilm |
| `scripts/film-effects-fixtures.py` | Writes spektrafilm's halation and grain results that the film effects tests compare against |
| `scripts/film-datasheet.py` | Makes a black-and-white film profile from curves digitized from a data sheet (`docs/adding-film-stocks.md`) |

## Contributing

Work is tracked in [GitHub Issues](https://github.com/KevinDSimon/Proof/issues), grouped into milestones. Each change goes through a pull request that closes its issue. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to run the full tests and what a pull request needs.

## Credits

Film modeling powered by [spektrafilm](https://github.com/andreavolpato/spektrafilm). The film tables in `Sources/ProofKit/Films` are derived from [spektrafilm](https://github.com/andreavolpato/spektrafilm) by Andrea Volpato, licensed CC BY-SA 4.0, and converted to Proof's table format by the Proof project (see `docs/decisions/0065-film-stage.md`). Proof's film halation and grain are ported from spektrafilm's methods (`docs/decisions/0066-film-grain-halation.md`). CineStill 800T's tables are baked from the profile in [Negs](https://github.com/noahhaasis/negs) by Noah Haasis, adapted from the [Fotufilm](https://fotufilm.com) film profiles by MUAStudio Inc., licensed CC BY-SA 4.0 (`Sources/ProofKit/Films/FOTUFILM_LICENSE.txt`), and converted for spektrafilm 0.3.4 by the Proof project, as is Fujifilm Velvia 50's. The black-and-white stocks are baked from Negs' profiles with spektrafilm at commit 28bf883: Ilford HP5 Plus, Ilford Delta 3200, Ilford FP4 Plus, Fujifilm Acros 100 II and Kodak T-MAX 100 adapted from Fotufilm, and Kodak Tri-X 400 and the Ilford Multigrade RC Deluxe paper prepared for Negs from Kodak's and Ilford's data sheets, with Kodak T-MAX 400 and T-MAX P3200 prepared by the Proof project from Kodak Alaris's data sheets F-4043 and F-4001 (`scripts/film-sources`), all licensed CC BY-SA 4.0 (`docs/decisions/0070-black-and-white-stocks.md`). Their color filters are Hoya's glass as measured in spektrafilm's color filter library at the same commit (`docs/decisions/0074-black-and-white-color-filters.md`). Auto Exposure's metering patterns (`Sources/ProofKit/ExposureMetering.swift`) are ported from Negs' `crates/spektrafilm-core/src/stages/filming.rs`, and Match Camera Brightness (`Sources/ProofKit/CameraMatch.swift`) from Negs' `docs/exposure-placement.md`, both licensed GPL-3.0 (`docs/decisions/0068-auto-exposure-metering.md`, `docs/decisions/0072-match-camera-brightness.md`).
