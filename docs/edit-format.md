# Edit file format

Proof saves each photo's edit as JSON in a sidecar next to the original, named after the full original file name plus `.proof`:

```
L1000957.DNG
L1000957.DNG.proof
IMG_0001.JPG
IMG_0001.JPG.proof
```

A JPEG or HEIC photo's sidecar has the same format and process version as a RAW photo's, and a RAW and the JPEG of the same name each have their own. The decoder can't sharpen, reduce noise or apply a lens profile or camera profile to a JPEG or HEIC, so those fields have no effect on one, though they are kept if a sidecar has them, for example after Paste Settings from a RAW photo.

The sidecar travels with the photo when the folder is copied or synced, so a NAS folder carries its edits to every device. When the file is created, deleted, relinked after a rename and reloaded is set out in decision 0007 (`docs/decisions/0007-edit-sidecar-lifecycle.md`).

### Linked photos

A photo linked from the Photos library (decision 0062) has no folder of its own, so its sidecars are kept in a `Photos Library` folder in the `Documents` folder of Proof's iCloud container, `iCloud.com.kevinsimon.proof`, which syncs it to every device signed in to the same iCloud account. Without iCloud, the folder is `Proof/Photos Library` in Application Support, and the edits stay on that device. The folder isn't shown in the Files app.

The sidecars are named as though a photo called `<key>.<ext>` were in that folder. `<key>` is the first 32 hexadecimal digits of the SHA-256 digest of the photo's `PHCloudIdentifier` string (its `archivalStringValue`, the same text the older `stringValue` gave, so sidecars saved before macOS 27 and iOS 27 keep their names), which is the same on every device with that iCloud Photos library; the identifier itself holds characters such as `/` and differs only in case from others, so it can't be a file name. `<ext>` is the lowercased extension of the original Proof uses: the RAW of a RAW+JPEG photo, otherwise its JPEG or HEIC. For a RAW and a HEIC:

```
3f2a9c0d1e4b5a6978e0d1c2b3a49586.dng.proof
3f2a9c0d1e4b5a6978e0d1c2b3a49586.xmp
8b7e6d5c4a3f2e1d0c9b8a7f6e5d4c3b.heic.proof
8b7e6d5c4a3f2e1d0c9b8a7f6e5d4c3b.heic.xmp
```

The files' contents are the same as for a photo in a folder.

Beside them, each linked photo has a link record, `<key>.link`, so every device signed in to the same iCloud account lists the photo, even one without an edit or rating yet. It is JSON with the photo's cloud identifier, its original's file name, and when it was taken, if known:

```json
{
  "cloudIdentifier" : "A1B2C3D4-…:001:AbCd/Ef+g",
  "creationDate" : "2026-11-20T09:41:00Z",
  "originalName" : "L1000725.DNG"
}
```

The identifier the photo has in Photos on one device differs on each, so it isn't kept. A device finds the photo in its own library by the cloud identifier; one it can't find shows as missing. Photos linked before link records were kept get one the next time Proof lists them.

When a photo is removed from Proof (#347), its record stays, with `"removed" : true` added, and its `.proof` and `.xmp` sidecars are moved to the Trash. Another device that lists the record removes the photo too, rather than writing its record again. Linking the photo again, or Undo, writes the record without the field. A record without `removed` is a linked photo, as in every record written before removing existed.

When a photo is moved to a folder on the Mac (#346), its sidecars are copied beside its original there and renamed for it, as for any photo in a folder: `<key>.dng.proof` becomes `L1000725.DNG.proof`, and the newest `.xmp` becomes `L1000725.xmp` for a RAW or `IMG_0042.HEIC.xmp` for a JPEG or HEIC (decision 0049). Their contents don't change. The photo is then removed from Proof as above, so its record is marked removed and the sidecars in the iCloud folder go to the Trash.

## Example

```json
{
  "formatVersion": 3,
  "processVersion": 13,
  "profile": "embedded",
  "film": { "stock": "kodak_portra_400", "version": "0.3.4", "grain": 100, "halation": 80, "softness": 100 },
  "basic": {
    "whiteBalance": "custom", "temperature": 4800, "tint": 12, "exposure": 0.3, "metering": null,
    "contrast": 10, "texture": 20, "clarity": 15, "dehaze": 10, "highlights": -40, "shadows": 25,
    "whites": 0, "blacks": -5, "vibrance": 15, "saturation": 0
  },
  "selectiveColor": {
    "red": { "hue": 0, "saturation": 0, "brightness": 0 },
    "orange": { "hue": -10, "saturation": 15, "brightness": 10 },
    "yellow": { "hue": 0, "saturation": 0, "brightness": 0 },
    "green": { "hue": 20, "saturation": -40, "brightness": -15 },
    "aqua": { "hue": 0, "saturation": 0, "brightness": 0 },
    "blue": { "hue": 0, "saturation": 0, "brightness": 0 },
    "purple": { "hue": 0, "saturation": 0, "brightness": 0 },
    "magenta": { "hue": 0, "saturation": 0, "brightness": 0 }
  },
  "blackAndWhite": { "isOn": false, "red": 0, "green": 0, "blue": 0 },
  "curve": {
    "rgb": [[0, 0], [1, 1]], "red": [[0, 0], [1, 1]], "green": [[0, 0], [1, 1]], "blue": [[0, 0], [1, 1]],
    "levels": { "rgb": [0, 0.5, 1], "red": [0, 0.5, 1], "green": [0, 0.5, 1], "blue": [0, 0.5, 1] }
  },
  "detail": { "sharpening": 70, "noiseReduction": null, "noiseReductionDetail": null, "colorNoiseReduction": 40 },
  "look": { "lut": "Portra.cube", "character": 0.7 },
  "vignette": { "amount": -30, "midpoint": 50, "roundness": 0, "feather": 50 },
  "grain": { "amount": 25, "size": 25, "roughness": 50 },
  "halation": { "amount": 40, "size": 50 },
  "diffusion": { "filter": "black_pro_mist", "character": 0.25 },
  "bloom": { "amount": 0, "size": 50 },
  "lens": {
    "profile": null, "chromaticAberration": { "red": 1.00012, "blue": 0.99994 },
    "distortion": 6, "vignetting": { "amount": 35, "midpoint": 50 }
  },
  "transform": {
    "vertical": -22, "horizontal": 0, "rotate": -0.8, "aspect": 6, "scale": 100, "xOffset": 0, "yOffset": 0,
    "constrainCrop": true, "upright": "guided", "guides": [[0.21, 0.12, 0.18, 0.9], [0.78, 0.1, 0.82, 0.88]]
  },
  "crop": {
    "x": 0.08, "y": 0.1, "width": 0.8, "height": 0.75, "angle": -2.5,
    "rotation": 90, "flipHorizontal": false, "flipVertical": false, "aspect": [4, 5]
  },
  "spots": [
    { "mode": "heal", "x": 0.48, "y": 0.4, "sourceX": 0.524, "sourceY": 0.428, "radius": 0.006, "feather": 50, "opacity": 100 }
  ],
  "layers": [],
  "switchedOff": ["curve"],
  "original": { "size": 61203456, "captureTime": "2025:06:01 14:03:22.417", "uniqueID": "0aff3c2e91d04b7a8e6f1c0d2b3a4e5f" }
}
```

## Fields

| Field | Meaning |
| --- | --- |
| `formatVersion` | Version of this JSON layout. Bumped when fields are renamed or restructured; older files are migrated on read. |
| `processVersion` | Version of the render pipeline the edit was made with. A newer Proof renders an old edit with the pipeline it was made with, so saved edits never change appearance. Version 2 added `profile`; version 3 added `film`; version 4 added the film's own `grain` and `halation`; version 5 gives each stock its own grain; version 6 blurs that grain by each color channel's own amount; version 7 decodes a photo with a film without the decoder's own tone curve; version 8 sharpens with Proof's own unsharp mask after the film in place of the decoder's (decision 0075). Version 9 heals each spot to a thin band beyond its edge rather than to everything around it (decision 0085); an edit at 8 with no spots moves to 9 when its first spot is added. Choosing or pasting a film on a photo without one brings its edit to the current version, so the film gets the current decode and sharpening; without a film, versions before 8 render alike, and 8's sharpening matches the decoder's at 100%. Version 10 reduces noise with Proof's own filter (decision 0087). Version 11, with a film, applies Highlights, Shadows and Dehaze to the light before the film rather than to the print, with Highlights 1.75 times as strong there; without a film it renders as 10 (decision 0092). Version 12, with a film, applies each layer's `exposure`, `temperature` and `tint` to the light before the film as well, and its luminance and color ranges measure that light; the rest of each layer still changes the print. Without a film it renders as 11 (decision 0093). Version 13, with a film, forms 30% of the emulsion scatter at each `softness` that 12 formed (#576). Without a film it renders as 12. |
| `profile` | The color profile the photo is decoded with: `embedded`, the profile the camera maker wrote into a DNG, or `apple`, Core Image's own profile for the camera. It applies only to a photo that offers both, such as a Leica M11 DNG (see `docs/decisions/0044-camera-profile.md`); a photo with one profile, such as an iPhone ProRAW or a Sony ARW, uses that one whatever this says. New edits write `embedded`. Edits saved at process version 1 have none and read as `apple`, which is how they rendered. |
| `film` | The film the film stage simulates: `stock`, its spektrafilm name (`kodak_portra_160`, `kodak_portra_400`, `kodak_portra_800`, `kodak_ektar_100`, `kodak_gold_200`, `kodak_ultramax_400`, `fujifilm_c200`, `fujifilm_xtra_400`, `fujifilm_pro_400h`, `kodak_vision3_50d`, `kodak_vision3_250d`, `kodak_vision3_500t`, `cinestill_800t`, `kodak_trix400_d76_8min`, `ilford_hp5_plus`, `ilford_delta_3200`, `fujifilm_acros_100_ii`, `ilford_fp4_plus`, `kodak_tmax_100`, `kodak_tmax_400`, `kodak_tmax_p3200`, `fujifilm_velvia_50`, `fujifilm_provia_100f`, `kodak_ektachrome_100` or `kodak_kodachrome_64`), and `version`, the spektrafilm version its table was baked with, such as `0.3.4`, with a revision after a hyphen for a stock baked again at the same version, such as `0.3.4-2`. The black-and-white stocks are baked with spektrafilm commit `28bf883`, which is their `version`, since spektrafilm 0.3.4 can't simulate black-and-white film (decision 0070). Each stock prints on the paper its profile names: Kodak Portra Endura for the Kodak still stocks and CineStill 800T, Fujifilm Crystal Archive Type II for the Fujifilm color stocks, Kodak 2383 for Vision3 and Ilford Multigrade RC Deluxe grade 2 for the black-and-white stocks; the slide films have no paper, since the film itself is scanned. `fujifilm_xtra_400` at `0.3.4` printed on Kodak Portra Endura; at `0.3.4-2`, which new choices take, it prints on Crystal Archive. `null` for no film. A newer spektrafilm can shift a stock's colors, so an edit renders with the version it saved, whose table stays in Proof; choosing a film takes the newest version. It applies after exposure, white balance, halation and bloom and before tone (see `docs/decisions/0065-film-stage.md`). A stock or version this Proof has no table for is kept in the file and renders as no film. `grain` and `halation`, 0 to 200, are how much of the stock's own grain and halation the film forms, in percent; values outside render as the nearer end. `softness`, 0 to 100, is how much of the light scattered inside the emulsion the film forms, in percent: the softness of fine detail across the whole frame, apart from the halo (#564). A new film choice sets 100. From process version 13, 100 forms 30% of the scatter it formed at 12, which left a new choice far softer than the stock's own sharpness (#576); a film saved at 12 or earlier renders the whole scatter at 100, as it did, and keeps its process version. Missing in films saved before it, whose scatter follows `halation` up to 100, as it did when halation included it; they render as they did and keep their process version. Choosing another stock for such a film sets `softness` to that value. While a film has them it replaces the top-level `grain` and `halation`, which are kept but don't render. In files at process version 4 or later a missing amount means 100. Films saved at version 3 have neither, render with the top-level `grain` and `halation` as they did, and are saved without them. `character`, 0 to 100, is how much of those the film forms, in percent: the film renders `grain` × `character` ÷ 100 and `halation` × `character` ÷ 100, each held to 0 to 200, and `softness` × `character` ÷ 100, held to 0 to 100, and its color and tone don't change with it. Values outside render as the nearer end. Missing means 100, as in films saved before it, which render as they did and keep their process version; Proof leaves it out when it is reset (#488). From version 5 the grain is the stock's own, sized from its RMS granularity; films saved at version 4 keep the grain every stock shared (decision 0066). From version 6 each color channel's grain is blurred by its own amount; films saved at version 5 keep one blur for all three. `filter` is a color filter on the lens for a black-and-white stock, by spektrafilm's key for Hoya's glass: `hoya_x1` (Green), `hoya_x0` (Yellow-green), `hoya_y2` (Yellow), `hoya_ya3` (Orange) or `hoya_r1` (Red). It changes how the film sees each color, and the exposure opens up by the filter factor so grays print as without it. Missing for none, as in films saved before filters, which render as they did and keep their process version. A filter this Proof has no table for, such as an unknown key or one on a color stock, is kept in the file and renders as no filter (decision 0074). `colorStock` is the color, cine or slide stock that Black & White switched from, by the same names as `stock`, so Color returns to it; missing for none, as in films saved before it, and then Color removes the film. It never renders (decision 0079). `scanned` is `true` for a negative scanned rather than printed on its paper: Proof's own inversion takes the paper's place for tone, so shadows hold more, whites reach full white and contrast is left to the tone sliders, while the color stays the stock's (decision 0094). A new choice sets it where Proof has the stock's scan table, which every color, cine and black-and-white stock has, and leaves it out otherwise, as for a slide film, which has no paper to replace. Missing means printed, as in films saved before it, which render as they did and keep their process version. A scanned film whose stock Proof has no scan table for prints. |
| `basic` | Basic panel values. White balance is described below. Exposure is in stops (−5 to +5). `metering` is how Auto exposure set it, `centerWeighted`, `matrix`, `partial`, `highlight` or `camera` (Match Camera Brightness, decision 0072), and `null` while Auto is off (decision 0068). Like `whiteBalance`, it labels the value; only `exposure` renders. Files saved before it have none, which reads as off, and so does a pattern this version doesn't know. The rest run from −100 to +100. Highlights and shadows brighten (positive) or darken (negative) the bright and dark areas of the photo; values outside −100 to +100 render as the nearest end. Contrast steepens (positive) or flattens (negative) the tones around middle gray; whites and blacks raise or lower the tones toward white and toward black, with black and white themselves left in place. These three are clamped the same way. Texture and clarity raise (positive) or lower (negative) local contrast: texture in fine detail a few pixels across, clarity over larger areas, mostly in the midtones. Both are measured against a share of the photo's size, so they look the same at any render size, and are clamped the same way. Files saved before they existed read both as 0. Dehaze removes (positive) or adds (negative) haze, measured against the photo's own haziest area; it is clamped the same way, and files saved before it existed read it as 0. Vibrance raises (positive) or lowers (negative) the strength of muted colors more than vivid ones and leaves grays alone; saturation changes all colors alike, and −100 makes the photo black and white. Both are clamped the same way. |
| `selectiveColor` | Hue, saturation and brightness for each of eight color ranges, described below. |
| `blackAndWhite` | The Basic card's Treatment and the black-and-white mix, described below. |
| `curve` | Control points per channel (`rgb`, `red`, `green`, `blue`), each `[input, output]` from 0 to 1 in sRGB-encoded values, sorted by input, at most 16 per channel. The RGB curve applies after Contrast, Whites and Blacks, then each color channel's curve. The curve passes through every point with monotone cubic interpolation and is flat beyond the first and last points. Values outside 0 to 1 are clamped, and a point at the same input as an earlier one is ignored. `levels` holds each channel's black, midtone and white handles as `[black, midtone, white]`, described below. |
| `detail` | Sharpening and noise reduction, described below. |
| `look` | The LUT's path in the LUT library and its strength from 0 to 1. The path is relative to the library, with folders separated by `/`, as in `Portra/400.cube`; a LUT outside any folder is its file name alone, as edits saved before folders have it. A path with an empty, hidden or `..` part is skipped. Strength outside 0 to 1 renders as the nearer end. A LUT that can't be found is skipped. `null` for none. |
| `vignette` | Darkened or lightened edges, centered on the cropped frame, described below. |
| `grain` | Film grain on the cropped frame, described below. Doesn't render while `film` forms its own. |
| `halation` | A red glow around bright lights, described below. Doesn't render while `film` forms its own. |
| `diffusion` | A diffusion filter on the lens, described below. `null` for none. |
| `bloom` | A glow around highlights in every color, described below. Doesn't render while `diffusion` has a filter. |
| `lens` | Lens corrections, described below. |
| `transform` | Perspective correction, described below. |
| `crop` | Turn, flips, straighten and crop rectangle, described below. `null` for none. |
| `spots` | Spots covered with Spot Removal, such as sensor dust, applied in order, described below. Empty for none. |
| `layers` | Masks with their own adjustments, applied in order, described below. Empty for none. |
| `switchedOff` | The inspector cards whose switch is off, in the inspector's order: `film`, `whiteBalance`, `basic`, `selectiveColor`, `curve`, `detail`, `lens`, `transform`, `effects`, `look`. Their values are kept but don't render, as if they were at their defaults; `lens` off renders without the lens profile, even where the decoder applies it by default. A value Proof doesn't recognize is skipped. Empty for none; files saved before switches were saved have none and render every card (decision 0046). The Mac's cards and the iPhone's sheets have no switches, so a change to a group in this list removes it (decision 0090). |
| `original` | The photo the sidecar was first written for, described below. It identifies the photo, not the edit, and doesn't change how it renders. |
| `copies` | The photo's virtual copies, each a second edit of the same original, described below. Missing or empty for none. |

Missing fields take their default (no adjustment). `film`, `diffusion`, `look` and `crop` are written as `null` when there is none. Proof writes the file with its keys sorted and indented.

## Levels

Each channel's handles apply before its points, as a levels adjustment followed by a curve.

| Value | Meaning |
| --- | --- |
| `black` | From 0 to 1. Tones at or below it become black. Default 0. |
| `midtone` | Where middle gray lands, as a fraction of the way from `black` to `white`, from 0.05 to 0.95. Below 0.5 brightens the middle tones, above 0.5 darkens them. Default 0.5. |
| `white` | From 0 to 1. Tones at or above it become white. Default 1. |

Between `black` and `white` the tone is stretched to 0…1 and raised to the power that maps `midtone` to 0.5. `white` is kept at least 0.02 above `black`. A missing channel, or a missing `levels`, means the defaults; files saved before levels existed read that way.

## Selective color

Changes the colors of one hue range at a time, after vibrance and saturation and before the look. Proof writes all eight ranges, keyed `red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple` and `magenta`, centered at 0°, 30°, 60°, 120°, 180°, 225°, 270° and 315° around the HSV hue circle of the color encoded with a 2.2 gamma. A color between two centers takes part of each range's values, eased from one to the other, and the effect fades out toward gray. A missing `selectiveColor`, as in files saved before it existed, a missing range, or a missing value inside one means 0. A key Proof doesn't recognize is ignored. See decision 0026.

| Field | Meaning |
| --- | --- |
| `hue` | −100 to +100, default 0. Turns the range's colors toward the previous range (negative) or the next (positive) around the circle; ±100 reaches that range's center. |
| `saturation` | −100 to +100, default 0. Scales the range's saturation by 1 + value ÷ 100, so −100 leaves its colors gray and +100 doubles it, up to full. |
| `brightness` | −100 to +100, default 0. Scales the range's colors in linear light by up to 1.5 stops. Lightening eases the brightest channel toward white so colors don't clip, and keeps their hue. |

Values outside −100 to +100 render as the nearer end.

## Black and white

Turns the photo gray after selective color and before the look, so vibrance, saturation and selective color still set how light each color turns out. Each pixel's red, green and blue become the same weighted blend of the three, in linear light. A missing `blackAndWhite`, as in files saved before it existed, or a missing value inside it, means off or 0, so those edits stay in color. See decision 0027.

| Field | Meaning |
| --- | --- |
| `isOn` | `true` for the Black & White treatment, `false` for Color. Default `false`. The mix is kept while it is `false` and doesn't render. |
| `red`, `green`, `blue` | −100 to +100, default 0. The weights start from Rec. 709 luminance (0.2126, 0.7152, 0.0722). Each value ÷ 100 is added to its channel's weight, and the sum of the three values ÷ 100 is then subtracted from the weights in proportion to luminance, so they still add up to 1 and a gray pixel keeps its value. Red +100 alone makes the gray the red channel. A weight can be negative; a result below black renders as black. With all three at 0 the gray is the photo's luminance. |

Values outside −100 to +100 render as the nearer end.

The filter swatches aren't saved: choosing Green, Yellow-green, Yellow, Orange or Red sets `red`, `green` and `blue` to (−30, 30, −20), (−10, 15, −15), (15, 0, −15), (45, 0, −15) or (80, −20, −30), None to 0, and a mix that matches one shows as that filter (decision 0079).

## Detail

Each value runs from 0 to 100, and `null` keeps the camera's default, which `CIRAWFilter` chooses for each photo from its camera and ISO. Values outside 0 to 100 render as the nearer end. A missing `detail`, as in files saved before it existed, means all four are `null`, so those edits render as they always did. See decision 0016.

| Field | Meaning |
| --- | --- |
| `sharpening` | Edge sharpening, 0 to 100. From process version 8 it is the amount of Proof's own unsharp mask, in units of 50: without a film one unit is 1 and `null` is the camera's default `sharpnessAmount`, so 50 for a default of 1; with a film one unit is 0.7, Negs' scanner setting, and `null` is 50. Its radius is sized on the photo, so it shows the same at every render size (decision 0075). Before version 8 it is `CIRAWFilter.sharpnessAmount` from 0 to 2 (value ÷ 50), and `null` the camera's default; Apple's decoder applies it only when the photo is decoded above half size. |
| `noiseReduction` | Luminance noise reduction, 0 to 100. From process version 10 it is Proof's own, sized on the photo so it shows the same at every render size, and works at every ISO (see `docs/decisions/0087-own-noise-reduction.md`). Before, it is `luminanceNoiseReductionAmount` from 0 to 1 (value ÷ 100), whose effect grows with the photo's ISO. |
| `noiseReductionDetail` | How much fine detail luminance noise reduction keeps, 0 to 100; before process version 10, `detailAmount` from 0 to 1. |
| `colorNoiseReduction` | Color noise reduction, 0 to 100. From process version 10 it is Proof's own; before, `colorNoiseReductionAmount` from 0 to 1. |

## Vignette

A creative vignette. It applies after the crop, so it centers on the cropped and straightened frame. Values outside their ranges render as the nearer end. With `amount` at 0 nothing changes, whatever the other three hold. A missing `vignette`, as in files saved before it existed, means no vignette; a missing field inside it takes the default below. See decision 0021.

| Field | Meaning |
| --- | --- |
| `amount` | −100 to +100, default 0. Negative darkens the edges like exposure, by up to 3 stops at −100. Positive lightens them by up to 3 stops, easing each channel toward white so highlights don't clip. |
| `midpoint` | 0 to 100, default 50. Where the effect is half, from close to the center (0) to near the corners (100). |
| `roundness` | −100 to +100, default 0. 0 is an oval matching the frame, +100 a circle of the same area, −100 a rounded rectangle following the frame's corners. |
| `feather` | 0 to 100, default 50. How gradually the effect fades in; 0 is a hard edge. |

## Grain

Film grain, added after the vignette on the cropped frame and sized relative to it, so the same values give the same grain at any resolution. Values outside their ranges render as the nearer end. With `amount` at 0 nothing changes, whatever the other two hold. A missing `grain`, as in files saved before it existed, means no grain; a missing field inside it takes the default below. See decision 0028.

| Field | Meaning |
| --- | --- |
| `amount` | 0 to 100, default 0. How strong the grain is. It is strongest in the low midtones and weakest in the highlights. |
| `size` | 0 to 100, default 25. How large each grain is: from about 1/7500 of the frame's long edge at 0 to 1/1000 at 100. |
| `roughness` | 0 to 100, default 50. How much of a second, finer grain is mixed in. |

## Halation and bloom

Light from the photo's highlights spread over the area around them, added in linear light right after perspective, before the tone stage, on the whole photo before the crop. Both fields have the same layout. Values outside their ranges render as the nearer end. With `amount` at 0 nothing changes, whatever `size` holds. A missing `halation` or `bloom`, as in files saved before they existed, means none; a missing field inside one takes the default below. See decision 0028.

| Field | Meaning |
| --- | --- |
| `amount` | 0 to 100, default 0. How much light spreads. Halation adds it mostly to red, with a little to green and none to blue; bloom adds it in the light's own color and also blends in a little of the whole photo, blurred, which lowers contrast. |
| `size` | 0 to 100, default 50. How far the light spreads, as a share of the photo's long edge: halation from 0.4% to 4%, bloom from 1% to 10% (the blur's standard deviation). |

## Diffusion filter

A diffusion filter on the lens, ported from spektrafilm's model as Negs has it: it deflects a share of the light into a glow around highlights, which also lifts the shadows and lowers contrast, and keeps the light's total. It applies in linear light right after spot removal, before halation, bloom and the film, on the whole photo before the crop, sized on a 35 mm frame against the photo's long edge. While it has a filter, `bloom` is kept but doesn't render. A missing `diffusion`, as in files saved before it existed, means none, so those edits render as they did and keep their process version. See decision 0073.

| Field | Meaning |
|---|---|
| `filter` | The family, by spektrafilm's name: `glimmerglass`, `black_pro_mist`, `pro_mist` or `cinebloom`, from the tightest glow to the widest. A family this Proof doesn't know is kept in the file and renders as no filter. |
| `character` | The filter's grade, as sold: 0.125 for 1/8, then 0.25, 0.5, 1 and 2. Proof offers those five; a value between them renders between them, interpolated in stops. Values outside 0 to 2 render as the nearer end, at 0 nothing changes, and below 0.125 the filter deflects as much light as at 0.125. Missing reads as 0.5. |

## Lens corrections

Corrections for the lens, applied as the photo is decoded, before every other adjustment: first the profile, then chromatic aberration, then lens vignetting, then distortion. Show Original keeps them, as it keeps the crop. A missing `lens`, as in files saved before it existed, means every field is `null`, and so does a missing field, so those edits render as they always did.

| Field | Meaning |
| --- | --- |
| `profile` | `true` applies the file's distortion and vignetting correction, `false` leaves the lens uncorrected, and `null` keeps the decoder's default for the photo, which Proof writes whenever the choice matches that default. Ignored for files with no correction, such as Leica M DNGs, which render the same either way. |
| `chromaticAberration` | Remove Chromatic Aberration: `red` and `blue` are the scales, about the center of the uncropped photo, at which those channels are read to line up with green. 1 leaves a channel in place; values outside 0.99 to 1.01 render as the nearer end. Proof measures them when the switch is turned on and doesn't measure again on read (decision 0023). `null` while it is off. |
| `distortion` | -100 to 100. Positive values straighten lines that bow outward (barrel distortion), negative values lines that bow inward (pincushion). The photo is scaled so it fills the frame, with no empty edges. Values outside the range render as the nearer end. `null` at 0 (decision 0024). |
| `vignetting` | Lens vignetting, Corner Brightness in the interface, about the center of the uncropped photo. `amount`, -100 to 100, brightens (positive) or darkens (negative) the corners, by up to 2 stops; `midpoint`, 0 to 100, default 50, keeps the correction closer to the corners as it rises. `null` at the defaults (decision 0024). |

## Transform

Perspective correction, applied right after the lens corrections to the whole photo as the camera oriented it, before the crop's turns (decision 0025). Show Original keeps it, as it keeps the crop. A missing `transform`, as in files saved before it existed, means no correction, and so does a missing field.

| Field | Meaning |
| --- | --- |
| `vertical` | -100 to 100, default 0. Tilts the photo top to bottom, by up to 45°; negative values widen the top, which straightens a building that leans back. |
| `horizontal` | -100 to 100, default 0. Tilts the photo side to side, by up to 45°; negative values widen the left side. |
| `rotate` | -10 to 10 degrees clockwise, default 0. |
| `aspect` | -100 to 100, default 0. Stretches the photo across (positive) or upward (negative), up to a factor of √2. |
| `scale` | 50 to 150 percent about the center, default 100. |
| `xOffset`, `yOffset` | -100 to 100, default 0. Move the photo right and up, by up to a quarter of its width or height. |
| `constrainCrop` | `true` (the default) enlarges the corrected photo so it fills the frame. `false` leaves the parts it no longer covers clear. |
| `upright` | The Upright mode that last set the sliders: `auto`, `level`, `vertical`, `full` or `guided`, or `null`. It only marks the button; the sliders hold the correction. |
| `guides` | Guided's lines, each `[x1, y1, x2, y2]` from 0 to 1 on the uncorrected photo as the camera oriented it, from the top left. At most four. Empty for none. |

Values outside their ranges render as the nearer end.

## White balance

| Field | Meaning |
| --- | --- |
| `whiteBalance` | The white balance menu's choice: `asShot`, `auto`, `daylight`, `cloudy`, `shade`, `tungsten`, `fluorescent`, `flash` or `custom`. It labels the values; only `temperature` and `tint` change the render. A choice this version doesn't know reads as `custom`. |
| `temperature` | The color temperature of the light in Kelvin, 2000 to 50000. `null` keeps the camera's. |
| `tint` | From −150 (green) to +150 (magenta). `null` keeps the camera's. |

As Shot is `whiteBalance: "asShot"` with `temperature` and `tint` both `null`, and is written that way so a save replaces earlier values. A preset writes its Kelvin with a tint of 0: Daylight 5500, Cloudy 6500, Shade 7500, Tungsten 2850, Fluorescent 3800, Flash 5500. Auto writes the temperature and tint Proof estimated from the photo (see `docs/decisions/0018-auto-adjust.md`) and sets `auto`; the estimate is not repeated when the file is read, so the photo renders the same if a later version estimates differently. Versions before Auto read `auto` as `custom` with the same values. Moving either slider sets `custom`. The values are absolute, the same in every version, so a preset's Kelvin can change later without changing saved edits.

## Crop

| Field | Meaning |
| --- | --- |
| `rotation` | Quarter turns clockwise: 0, 90, 180 or 270. Applied first, to the photo as the camera oriented it. |
| `flipHorizontal`, `flipVertical` | Mirror the turned photo left to right and top to bottom. Applied after the turn. Proof writes both flips together as a half turn instead. |
| `x`, `y`, `width`, `height` | The crop rectangle, from 0 to 1 of the turned and flipped photo's width and height, measured from its top left. |
| `angle` | Straighten in degrees, from −45 to 45. Positive turns the photo clockwise around the rectangle's center, under the rectangle; the result is the rectangle, upright. |
| `aspect` | The locked ratio as `[width, height]`, such as `[4, 5]`, or `null` for freeform. It only says which shape the crop tool keeps; the rectangle alone sets the render. |

Missing crop fields take their default: the whole photo, no straighten, no turn or flips, freeform. The rectangle is expected to lie within the photo once straightened; Proof keeps it there. A crop that changes nothing is written as `null`.

A RAW photo without a sidecar opens with the crop and perspective correction its camera saved in the file, if any (a JPEG or HEIC has them applied already, so they aren't read from it): the DNG `DefaultUserCrop` as `crop`, and Leica's perspective control as `transform` (decision 0035). They are ordinary values once saved. Because of this, a sidecar is written when the edit differs from those settings, even if every value in it is neutral, so a photo whose camera crop was removed keeps showing the whole frame.

## Spots

Each spot is a circle, or a painted stroke, filled from an area of the same shape elsewhere in the photo, its source. Positions are from 0 to 1 of the photo's width and height, measured from its top left, on the whole photo after lens corrections and perspective and before the crop, so a spot stays on what it covers when the crop, turn or flips change. Spots apply in order after perspective and before halation and bloom, each to the result of the ones before it. See decisions 0039 and 0047.

| Field | Meaning |
| --- | --- |
| `mode` | `heal` takes the source's texture and matches it to the color and brightness around the spot, from process version 9 in a thin band just beyond its edge; `clone` copies the source as it is. A mode Proof doesn't recognize reads as `heal`. |
| `x`, `y` | The circle's center, or a stroke's first point. |
| `sourceX`, `sourceY` | The source's center, or where a stroke's first point lands when the stroke is moved onto its source. |
| `radius` | The circle's radius, or how far a stroke covers on each side of its path, as a fraction of the photo's long edge, from 0.001 to 0.1. Default 0.006. |
| `feather` | 0 to 100, default 50. How far in from the edge the fill fades into the photo, as a percentage of the radius. 0 is a hard edge. |
| `opacity` | 0 to 100, default 100. How much of the fill covers the spot. |
| `points` | A stroke's path, as x and y pairs in a flat list: `[x1, y1, x2, y2, …]`, smoothed when the stroke was painted (decision 0085). Absent for a circle. Fewer than two points read as a circle at `x`, `y`. |

`radius`, `feather` and `opacity` outside their ranges render as the nearer end; missing ones take their defaults. A spot whose source lies partly off the photo repeats the photo's edge pixels there. Files saved before spots existed have no `spots` and read as none; spots saved before strokes have no `points` and read as circles.

## Layers

Each layer is one or more masks and the adjustments it applies where they cover the photo. Layers apply in order after the global tone and before color, each to the result of the one before it. Mask positions are from 0 to 1 of the photo's width and height, measured from its top left, on the whole photo after spot removal and before the crop, as spots' are. See decisions 0040 and 0064.

| Field | Meaning |
| --- | --- |
| `name` | Shown in the Masks tool. |
| `isEnabled` | `false` hides the layer's adjustments. Default `true`. |
| `mask` | Where the layer applies, described below: its first mask. |
| `addedMasks` | The layer's other masks, in order, each combined with the masks before it by its `operation`. Empty, the default, for a layer of one mask. Proof versions before combined masks read only `mask`. |
| `adjustments` | `temperature`, `tint`, `exposure`, `contrast`, `highlights`, `shadows`, `whites`, `blacks`, `texture`, `clarity`, `dehaze` and `saturation`. Exposure is in stops from −4 to +4; the rest run from −100 to +100. All default to 0. They act like the Basic sliders of the same names on the photo as the global sliders have left it. With a film, from process version 12, `exposure`, `temperature` and `tint` act on the light before the film, as the global ones do, and the rest on the print (decision 0093). Temperature warms (positive) or cools, and tint turns toward magenta (positive) or green, without changing a gray's brightness. Values outside the ranges render as the nearer end. |

A mask has a `type`, `isInverted` (default `false`, which applies the layer where the mask doesn't when `true`), `isEnabled` (default `true`; `false` leaves the mask out of its layer, and a layer whose masks before its range mask are all left out covers nothing), `operation` and an object named after its type with its shape. `operation` is how a mask in `addedMasks` combines with the masks before it: `add` (the default) covers what either covers, `subtract` takes it away from them, and `intersect` keeps only what both cover. Weights combine as `a + b − ab`, `a(1 − b)` and `ab`, after each mask is inverted on its own. The first mask's `operation` has no effect; an `operation` Proof doesn't recognize reads as `add`. Proof writes a layer's range mask, from the Range Mask card, as one `luminance` or `color` mask set to `intersect`, after its other masks, and adds new masks before it. A `color` mask set to `intersect` with no samples limits nothing.

| Type | Fields |
| --- | --- |
| `linear` | `startX`, `startY`, `endX`, `endY`. Full effect on the start's side of the line through the start, fading to none at the line through the end; both lines are square to the line from start to end. The points may lie off the photo. |
| `radial` | `centerX`, `centerY`; `radiusX` and `radiusY`, half the ellipse's width and height before it is turned, as fractions of the photo's long edge, from 0.005 to 2; `angle`, in degrees clockwise; `feather`, 0 to 100, default 50, how far in from the edge the effect fades, as a percentage of the radius. Full effect inside. |
| `brush` | `strokes`, each with `points` (x and y pairs in one flat list), `radius` (a fraction of the long edge, 0.001 to 0.25, default 0.03), `feather` (0 to 100, default 50), `flow` (0 to 100, default 100: how much the stroke adds) and `erases` (default `false`: takes away from the mask instead). Strokes apply in order. |
| `luminance` | `lower` and `upper`, 0 to 100, defaults 0 and 100: the lightness the mask covers, from black to white, in Oklab; `smoothness`, 0 to 100, default 50, how far past them it fades, from a hard edge to a quarter of the way from black to white. Measured on the photo as the layers start: after the global tone, before any layer; with a film, from process version 12, on the light before the film. Lightness above white counts as white. A `lower` above `upper` reads as the two swapped. |
| `color` | `samples`, up to 5 colors picked from the photo, each `red`, `green` and `blue` in linear sRGB (which may reach past 0 and 1) and `x` and `y`, where it was picked; `refine`, 0 to 100, default 50, how far from the picked colors the mask reaches. Measured as `luminance` is. A pixel's distance from a sample is taken in Oklab with lightness counted at a third; the mask covers up to 0.03 × 10^(refine/100) away, fading over the outer 60%. Samples past the fifth are ignored. No samples covers nothing. |
| `subject` | `png`: a grayscale PNG of the whole photo, base64-encoded, white where Vision found the subject when the mask was made, at most 1536 pixels on its long edge. It is kept so the edit renders the same when Vision changes. |

A layer without a `mask` covers nothing. A `type` Proof doesn't recognize covers nothing and is saved back as it was, with its object.

## Original

Proof stores a fingerprint of the original when it first writes the sidecar, so the sidecar can follow the photo when it is renamed in the same folder (decision 0007). None of its values change with a rename.

| Value | Meaning |
| --- | --- |
| `size` | The original's size in bytes. |
| `captureTime` | EXIF `DateTimeOriginal` as the camera wrote it, followed by a period and `SubsecTimeOriginal` when the file has it. Kept as text, without a time zone. `null` when the file has none. |
| `uniqueID` | DNG `RawDataUniqueID` in lowercase hexadecimal, or EXIF `ImageUniqueID` as written when there is no raw data ID. `null` when the file has neither. |

When Proof reads a folder it can write to and finds a sidecar with no photo of the same name, it renames the sidecar to the one photo without a sidecar whose fingerprint matches all three values. With no match, or more than one, the sidecar is left alone. The fingerprint is never updated after it is written. Sidecars written before Proof stored it have no `original`; they are read the same and get one the next time they are saved, from the photo as it is then.

## Virtual copies

A virtual copy is another edit of the same photo, made with Create Virtual Copy (#137, decision 0091). The original file isn't copied: the copies are kept in the photo's sidecar, in `copies`, in the order they were made, beside the original's own edit at the top level.

```json
"copies": [
  {
    "id": "5F3A9C2E",
    "name": null,
    "rating": 3,
    "flag": "flagged",
    "recipe": { "formatVersion": 3, "processVersion": 10, "film": { "stock": "ilford_hp5_plus", "version": "28bf883" }, "basic": { "exposure": 0.5 } }
  }
]
```

| Value | Meaning |
| --- | --- |
| `id` | Tells the copy apart from the photo's other copies. It never changes, and isn't shown. |
| `name` | The name it was given with Rename Copy, or `null` to name it after its film's stock, such as "Ilford HP5 Plus", or, without a film, "Copy 2" for the first copy, "Copy 3" for the second, and so on. Exports add the name to the file name. |
| `rating` | Stars from 0 to 5, as the original's are in its XMP sidecar. Missing reads as 0. |
| `flag` | `unflagged`, `flagged` or `rejected`. Missing, or a value Proof doesn't recognize, reads as `unflagged`. |
| `recipe` | The copy's edit, with the same fields and defaults as the original's at the top level. It renders by its own `processVersion`. Missing fields take their default, as at the top level. |

A copy's rating and flag aren't written to the XMP sidecar, which other apps read and which holds the original's. A sidecar with copies stays when the original's edit is neutral or reverted; only the top level is reset. A copy whose `id` is missing or repeats an earlier one's is skipped.

Versions of Proof without virtual copies read the original's edit as before and keep `copies` as a field they don't recognize (below).

## Earlier formats

Process version 1 had no `profile` and always decoded with Core Image's default decoder, Apple's profile for cameras it knows. A process version 1 file is read with `profile` set to `apple` and keeps `processVersion` 1, so it renders as it did; it is saved with `"profile": "apple"`.

Process version 2 had no `film`. A process version 2 file is read with no film and keeps `processVersion` 2, so it renders as it did.

A `film` without `character`, as in every file saved before it, reads as Character 100 and renders its `grain` and `halation` as they are, so it renders as it did at any process version. It is saved without `character` until Character is changed.

Process version 4 gave every film stock the same grain, spektrafilm 0.3.4's. A process version 4 file keeps `processVersion` 4 and renders that grain, so it looks as it did.

Process version 5 blurred a film's grain by one amount for all three color channels, their mean. A process version 5 file keeps `processVersion` 5 and renders that blur, so it looks as it did.

Process version 6 decoded a photo with a film with Core Image's tone curve, its boost, shadow bias and local tone map, before the film. A process version 6 file with a film keeps `processVersion` 6 and that decode, so it looks as it did; choosing another stock keeps it too. Choosing a film for a photo without one moves the edit to the current version.

Process version 7 sharpened with `CIRAWFilter`, by `sharpening` ÷ 50 as `sharpnessAmount`. A process version 7 file keeps `processVersion` 7 and the decoder's sharpening, with or without a film, so it looks as it did. Choosing a film for a photo without one moves the edit to the current version.

Process version 9 reduced noise with `CIRAWFilter`. A process version 9 file or older keeps its `processVersion` and the decoder's noise reduction, so it looks as it did.

Process version 10 applied Highlights, Shadows and Dehaze after the film. A process version 10 file or older with a film keeps its `processVersion` and that order, so it looks as it did; choosing another stock keeps it too. Choosing a film for a photo without one moves the edit to the current version.

Process version 12 formed the stock's whole emulsion scatter at `softness` 100. A process version 12 file or older with a film keeps its `processVersion` and that scatter, so it looks as it did; choosing another stock keeps it too. Choosing a film for a photo without one moves the edit to the current version, where `softness` 100 forms 30% of it.

A `film` without `scanned`, as in every file saved before it, prints on its stock's paper and renders as it did at any process version. Choosing a stock or pasting a film doesn't change a saved film; only a new choice scans.

Proof once printed the partly covered pixels at the edge of a scaled-down photo with a film too bright. The fix (#517) applies to every process version, without a new one: it changes only that error, in the outermost pixels.

Films saved before color filters have no `filter`. They are read with none, keep their process version and render as they did; they are saved without one.

Films saved before Black & White could switch stocks have no `colorStock`. They are read with none and render as they did; they are saved without one.

Format 2 had `crop` with the rectangle and `angle` but no turn, flips or ratio. No version of Proof wrote or rendered one, so a format 2 crop is read with its rectangle and angle as they are, no turn or flips and a freeform ratio, and saved as format 3.


Format 1 stored `temperature` and `tint` as −100 to +100 offsets. No version of Proof rendered them, so a format 1 file is read with both `null`, keeping the camera's white balance, and saved as format 2.

## Fields Proof doesn't recognize

A sidecar written by a newer Proof may have fields this version doesn't know, at the top level or inside an object such as `basic` or a layer. Proof keeps them: when it saves, it writes the fields it knows over the JSON it read, so the rest stay as they were. Fields inside `layers` are kept when the number of layers is unchanged. A sidecar with unrecognized fields is never deleted for being neutral (decision 0007).
