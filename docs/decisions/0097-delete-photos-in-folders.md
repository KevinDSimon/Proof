# 0097. Delete photos in folders after a confirmation

Date: 2026-12-24
Status: Accepted (#604)

## Context
A rejected photo in a folder had to be deleted in Finder or the Files app, which left its `.proof` and `.xmp` sidecars behind. The project rules let Proof remove an original only in File to Archive, after a verified copy (decision 0095).

Not every location has a Trash. macOS and iOS can be asked for a folder's Trash beforehand. On the Mac a drive that has never had one is reported as having none until its hidden Trash folder is created. In the iPhone simulator, On My iPhone reports a Trash, but a move to it made outside an app failed as if the file were missing, so the answer isn't certain.

## Decision
- **Deletion the person confirms is a second exception.** Delete Photo… always asks first, and Delete is not the default button. Proof still never changes an original's contents.
- **A photo goes with its sidecars.** The original is removed first; if that fails, its sidecars stay. An `.xmp` another photo in the folder uses stays. A RAW's `IMG.xmp` goes with the RAW even when its JPEG stays, since the JPEG never reads it (decision 0049).
- **A collapsed stack goes whole**, and the confirmation counts its hidden photos. This differs from ratings and flags, which apply to the RAW only. In an open stack only the selected photos go. A photo hidden by the filter isn't in the stack and stays.
- **The Trash where there is one.** Otherwise the confirmation says the photos will be deleted permanently. If the system promised a Trash and the move fails for lack of one, Proof deletes nothing and asks again with the permanent wording. It never falls back to permanent deletion on its own.
- **No choice for a selection of folder photos and linked photos.** The two have different commands and consequences, so neither is offered.
- **No undo in Proof.** Files in the Trash are put back from Finder or the Files app.
- **In Select on iPad and iPhone nothing is selected afterward**, so a second tap on the trash button can't delete a photo the person didn't choose. Elsewhere the next photo is selected.

## Consequences
- Culling can end in Proof, on every platform, without leaving sidecars behind.
- Checking for a Trash can create a drive's empty hidden Trash folder, as Finder does, before the person confirms.
- With the Rejected filter on, a rejected RAW is deleted without its JPEG, which is hidden by the filter because flags apply to the RAW only.
