# 0095. File to Archive moves originals only after a verified copy

Date: 2026-12-17
Status: Accepted (#585)

## Context
Photos arrive in working folders, such as a camera card or a Downloads folder, and are later kept in an archive: a NAS share, an external drive or iCloud Drive, with year folders and a dated folder per trip or month. Doing that by hand in Finder means making each dated folder, checking which photos are already there, carrying each photo's sidecars and its RAW+JPEG twin along, and deleting the originals only once the copies are safe.

Two rules stand in the way. The project rules say original photos are never written to, and Proof shows folders as they are on disk without organizing the person's files.

## Decision
- **File to Archive is the one place Proof organizes files on disk.** It creates the dated folders the person confirms in its sheet, and only inside the folder they picked as the archive. Everywhere else Proof still shows folders as they are.
- **Moving originals to the Trash after a verified copy is the one exception to "original photos are never written to".** Proof never changes an original's contents. The originals move only when the person chooses Move Originals to Trash, and only for a photo whose every file was copied, read back in full and found identical. A photo with any file that fails stays as it was, with all its files. The Trash, not deletion, keeps a way back.
- **Originals always stay on a removable drive, such as a card, and when Proof can't tell the kind of drive.** The choice isn't offered there. A camera card is formatted in the camera, not emptied file by file.
- **A photo files with its companions as one item**: its `.proof` and `.xmp` sidecars and, for a RAW, the JPEG or HEIC of its name with theirs. Sidecars are copied with `NSFileCoordinator`.
- **Nothing is overwritten.** An identical file already in the folder counts as copied. A different file of the same name leaves the whole photo where it was.
- **"Already archived" is decided across the whole archive** by name, size and capture time, since camera numbering restarts after 9999 and photos move between albums. Names and sizes are listed each time; capture times are read only where name and size match, and kept in Application Support so a later import over the network doesn't read them again.
- **The folder picked is the archive, as it is.** Proof files into whatever folder the person picks and says nothing about its name or contents; the folder rows already show where each photo will go. A folder in the Trash or a NAS recycle bin is refused, since it holds old copies. A folder whose drive isn't connected files nothing.

## Consequences
- Proof can empty a working folder into the archive without leaving duplicates, and the person never has to check by hand which photos were filed.
- The engine is in `ProofKit` (`Archive.swift`), so the iPhone version (#587) and card import (#586) reuse it.
- A film scan carries its scan date, not its capture date, so its suggested folder can be wrong. The person changes it in the sheet.
- Reading every copy back doubles the network traffic of filing to a NAS. That is the cost of knowing the copy is good before an original moves.
