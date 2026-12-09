# 0091. Virtual copies in the photo's sidecar

Date: 2026-12-09
Status: Accepted

## Context
#137 adds virtual copies: more than one edit of the same photo, each rated, flagged and exported on its own, as in Lightroom. Lightroom keeps a virtual copy only in its catalog; it writes no second RAW and no second XMP. Proof has no catalog. Every edit lives in the `.proof` sidecar beside the original (decisions 0002 and 0007), which travels with the folder to other devices and is what renaming, moving linked photos (#346), removing them (#347) and iCloud sync already handle.

The issue left open whether copies live as several edits in one sidecar or as a sidecar per copy.

## Decision
- **One sidecar.** A photo's copies are kept in its `.proof` sidecar, in a `copies` list beside the original's edit. Each copy has an `id`, an optional `name`, a `rating`, a `flag` and a `recipe` (see `docs/edit-format.md`). The original file is never written to and is never duplicated.
- **No new format version.** The original's edit stays where it was, at the top level, so a sidecar with copies reads the same in a version of Proof without them. Such a version keeps `copies` as a field it doesn't recognize and never deletes the file for being neutral.
- **Ratings stay in Proof.** A copy's rating and flag are kept with its edit, not in the XMP sidecar, which other apps read and which has room for one rating. The XMP keeps the original's.
- **Saving reads first.** The original and each copy are edited on their own, so a save reads the sidecar on disk, changes only its own part, and writes it back, all in one coordinated write. Two copies saved one after another keep both changes.
- **The file stays while a copy does.** A sidecar whose original edit is neutral, or reverted, stays while it has copies; only the original's part is reset.
- **Identity.** A copy is its photo's reference with the copy's `id` added, so selection, edits, ratings and export treat it as a photo of its own while it renders from the same original.
- **Listing.** Reading a folder reads the `.proof` sidecar of each edited photo to list its copies, as it already reads XMP sidecars for ratings. Photos without a sidecar cost nothing more.
- **Names.** A copy without a `name` is named after its film stock, such as "Kodak Portra 400", or "Copy 2", "Copy 3" by its place without one, so the name follows the edit until it is renamed. Clearing a name brings back the generated one. Exports add the name to the file name.
- **In stacks.** Copies follow their original in its stack (#157), so the filmstrip and the arrow keys move between them. A JPEG or HEIC with copies is a stack of its own.
- **On iPad and iPhone** (#538). The title in Edit opens a menu of the photo's versions, with Create Virtual Copy, Rename Copy… and Delete Copy…. Swiping on the photo moves through a photo's versions as through photos, including copies hidden in a collapsed stack, which opens to show the copy. Make This the Original stays on the Mac.
- **No side-by-side compare.** Moving between versions in the filmstrip is what's needed; compare was dropped from #137.

## Consequences
- Renaming a photo, moving a linked photo to a folder and removing it carry or trash its copies with no new code, since they handle the one file.
- Reading a folder opens every `.proof` sidecar in it, which is slower on a network volume with many edited photos.
- A version of Proof without copies doesn't show them, and its Revert to Original removes them with the original's edit.
- Other apps see only the original, with the original's rating.
- Make This the Original swaps two parts of one file, so it is one write.
