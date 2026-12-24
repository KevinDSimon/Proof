# 0097. Delete photos in folders after a confirmation

Date: 2026-12-24
Status: Accepted (#604)

## Context
A rejected photo in a folder had to be deleted in Finder or the Files app, which left its `.proof` and `.xmp` sidecars behind. The project rules let Proof remove an original only in File to Archive, after a verified copy (decision 0095).

Not every location has a Trash. macOS and iOS can be asked for a folder's Trash beforehand. On the Mac a drive that has never had one is reported as having none until its hidden Trash folder is created. The answer isn't certain: a location can say it has a Trash and still fail to move a file to it.

## Decision
- **Deletion the person confirms is a second exception.** Delete Photo… always asks first, and Delete is not the default button. Proof still never changes an original's contents.
- **A photo goes with its sidecars.** The original is removed first; if that fails, its sidecars stay. An `.xmp` another photo in the folder uses stays. A RAW's `IMG.xmp` goes with the RAW even when its JPEG stays, since the JPEG never reads it (decision 0049).
- **A collapsed stack goes whole**, and the confirmation counts its hidden photos. This differs from ratings and flags, which apply to the RAW only. In an open stack only the selected photos go.
- **A JPEG or HEIC the filter hides is a choice** (#607). Flags apply to the RAW only, so with the Rejected filter on, a rejected RAW shows without its JPEG. The confirmation says so and has two buttons, one for the photos in view and one that includes the hidden JPEGs. Deleting a JPEG whose RAW is hidden offers no choice and leaves the RAW.
- **The Trash where there is one.** Otherwise the confirmation says the photos will be deleted permanently. If the system promised a Trash and the move fails for lack of one, Proof deletes nothing and asks again with the permanent wording. It never falls back to permanent deletion on its own.
- **Coordination.** Files are deleted with `NSFileCoordinator`, except a move to the Trash on iPad and iPhone. There the file provider coordinates the move itself, and doing it inside Proof's own coordinated write made each wait for the other forever.
- **No choice for a selection of folder photos and linked photos.** The two have different commands and consequences, so neither is offered.
- **No undo in Proof.** Files in the Trash are put back from Finder or the Files app.
- **In Select on iPad and iPhone nothing is selected afterward**, so a second tap on the trash button can't delete a photo the person didn't choose. Elsewhere the next photo is selected.

## Consequences
- Culling can end in Proof, on every platform, without leaving sidecars behind.
- On the Mac, checking for a Trash can create a drive's empty hidden Trash folder, as Finder does, before the person confirms.
- Culling with the Rejected filter on takes one more decision when photos were shot as RAW and JPEG.
