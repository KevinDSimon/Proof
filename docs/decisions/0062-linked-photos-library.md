# 0062. Linked photos from the Photos library

Date: 2026-11-29
Status: Accepted. Extends 0002, 0006, 0049 and 0051.

## Context
Issue #343. Some cameras' apps, such as Leica FOTOS, save to the Photos library on iPhone. Proof reads only folders, and keeps each photo's edit and rating in sidecars beside it (decisions 0002 and 0022). The Photos library is a database reached through PhotoKit. Proof can't put a file beside a photo there.

The workflow to support: on the go, save photos into Photos, then rate and quick-edit some of them in Proof (decision 0051). Back at the Mac, finish them, and move the originals with their edits and ratings to a folder, such as one on an external drive.

Other apps take one of three approaches:
- Import a copy into the app's own library (Lightroom mobile, VSCO, Capture One). Every photo is stored twice until the person deletes one copy, and getting files out means exporting.
- Edit in place and save the edit into Photos as adjustment data (Darkroom, Photomator, RAW Power). Photos shows the edited version everywhere. Every save needs a full-size render, and the edit lives only inside Photos, not in a sidecar that can move with the original.
- Link to photos and keep edits elsewhere, as Lightroom Classic's catalog does.

## Decision
- **Linking.** Add from Photos… opens the system photo picker (`PhotosPicker`), where the person selects one or more photos, and links them. Linking needs access to the Photos library, which the system asks for the first time. With Limited access, the system shows only photos the person allowed Proof to see. A picked photo outside that selection can't be linked, and Proof says so and offers the system's way to allow more photos. Proof never copies them into its own storage, and changes them in Photos only by saving an edited version or deleting them, both described below. Proof shows only linked photos, not the whole library, under a Photos Library item in the sidebar, below All Photos and above the saved folders. Linked photos also appear in All Photos.
- **Where edits and ratings live.** Each linked photo has an ordinary `.proof` edit and `.xmp` ratings sidecar, in a `Photos Library` folder inside Proof's iCloud Drive folder. Sidecars are named by the photo's cloud identifier (`PHCloudIdentifier`), which is the same on every device signed in to the same iCloud Photos library. The files' contents follow `docs/edit-format.md` and decision 0022 unchanged.
- **Which file is the photo.** A Photos photo can hold both a RAW and a JPEG. It is one photo in Proof, not a stack. Proof uses the RAW when there is one and the JPEG or HEIC otherwise. Proof always uses the original, never an edit made in Photos. Editing JPEG and HEIC photos follows #239.
- **Browsing and opening.** Browsing uses thumbnails from Photos and never requests an original. Opening a photo requests its original, downloading it from iCloud if needed, with progress, as decision 0050 does for iCloud Drive. Downloaded originals are kept in Caches with a size limit.
- **Edits show in Photos too.** When the person leaves Edit on a linked photo whose edit changed, Proof saves an edited version into Photos, the way Photos saves edits made by other apps. It is rendered at full size through the export pipeline, the one other place besides export where Proof renders at full size, and carries the recipe as Proof's adjustment data. Photos then shows the edit on every device, and Revert in Photos returns to the original there. The `.proof` sidecar stays the master copy; the version in Photos is a rendered copy, like an export.
  - The system asks the person to confirm each save into Photos. Proof saves all photos changed in one visit to Edit together, so the system asks once.
  - Nothing is saved while a slider is dragged or while Edit stays open.
  - If the photo's current version in Photos was made by another app or in Photos, Proof asks before replacing it.
  - Revert to Original in Proof also reverts the photo in Photos. A photo reverted in Photos keeps its edit in Proof, and Proof saves it into Photos again only after the next change.
- **Ratings and favorites.** Ratings and flags live in the `.xmp` sidecar. Proof doesn't read or write Favorite in Photos.
- **Moving to a folder (Mac).** Photo › Move to Folder… writes each original with its original file name to a folder the person picks, and moves its sidecars beside it, renamed to that file name (decision 0049 names for JPEG and HEIC). A RAW+JPEG photo writes both files, which then form a stack. Proof never overwrites a file; a photo whose name is taken is skipped and listed. Only after a copy is checked does Proof unlink the photo. When the move ends, Proof offers to delete the moved photos from Photos.
- **Removing and deleting.** Remove from Proof… asks with a confirmation dialog: Remove from Proof, which unlinks the photos and moves their sidecars to the Trash, leaving them in Photos, or Delete from Photos, which also deletes them there. Remove from Proof is the default. For Delete from Photos the system asks to confirm too, and the photos go to Recently Deleted in Photos for 30 days. A photo deleted in Photos by other means shows as missing, keeping its sidecars until the person removes it from Proof.
- **Platforms.** Linking, browsing, rating, editing, Remove from Proof and Delete from Photos are on Mac, iPad and iPhone. Move to Folder is on the Mac only.

## Consequences
- Nothing is stored twice, and edits and ratings use the same format as in folders, so a moved photo opens with its edit and rating in Proof and in other apps that read XMP.
- An edited linked photo looks the same in Photos and in Proof. Each save into Photos costs a full-size render and a system confirmation, which is why Proof saves when leaving Edit rather than on every change.
- Removing a photo from Proof leaves its last edited version in Photos, where Revert removes it.
- Moving to a folder copies the original, not Photos' edited version. The edit goes with it in the `.proof` sidecar.
- Proof needs the iCloud Documents capability for its iCloud Drive folder, which changes signing. Without iCloud, linked edits stay on the device that made them.
- An original that is only in iCloud has to download before it can be edited, as with iCloud Drive files.
- Photos Library is a second view that isn't a folder on disk, beside All Photos. It changes nothing in Photos except through Delete from Photos.
- The work is split into #344 (iPad and iPhone), #345 (Mac), #346 (Move to Folder), #347 (removing and deleting) and #349 (saving edits into Photos).
