# 0084. Sidecars for ratings set in the camera

Date: 2026-12-05
Status: Accepted

## Context
A Leica M11 writes stars set in the camera into the XMP inside the DNG. Proof reads that XMP for photos without a sidecar and shows the rating (decision 0005), but until #485 it wrote a sidecar only when the rating or flag was changed in Proof (decision 0022). Apps that read only the sidecar didn't see the camera's rating, and neither did Proof on iPad and iPhone for photos in iCloud it hadn't downloaded, so the rating had to be set again in Proof. The photos live in iCloud Drive and are open on more than one device, and a card import can add hundreds at once.

## Decision
- When Proof reads the embedded XMP of a photo without a sidecar and finds stars, a flag, a rejection or a label, it creates the sidecar decision 0022 would, `IMG.xmp` for a RAW, holding them and the embedded description.
- It only creates. If a sidecar exists when the write runs, from Proof, another app or another device, it is left as it is, so a rating changed after the import is never written over by the camera's.
- A sidecar in iCloud that isn't on the device yet, which iOS lists as `.IMG.xmp.icloud`, counts as existing. Creating a second file there would conflict with the one another device wrote, which may hold a newer rating.
- A photo with nothing set gets no sidecar. The M11 writes `xmp:Rating` 0 into every DNG.
- Only where Proof can already write. Browsing a folder never asks for write access.
- Not for photos linked from the Photos library, whose sidecar folder may not be known yet when they are listed.
- The writes queue behind rating changes, one at a time, so a large import reaches iCloud a file at a time and a rating set while they run lands after them.
- A failed write isn't reported, since the person didn't ask for it; the rating still shows from inside the photo.

## Consequences
- Browsing a folder of rated photos adds a sidecar beside each one, which other apps then read in place of the embedded XMP. The sidecar holds the same rating, flag, label and description, so they see the same values.
- A rating changed later in the camera, or written into the DNG by Lightroom, is hidden by the sidecar, as it already was once a rating was set in Proof.
- Photos in iCloud that aren't on the device aren't read until opened (decision 0005), so on iPad and iPhone they get a sidecar only once read, usually from the Mac first.
