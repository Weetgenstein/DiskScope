# DiskScope User Guide

## Scanning

- Click Scan or pick a location in the sidebar. ⌘O chooses a folder, and you can also drop a folder on the window.
- Scanning reads file information only and changes nothing. You can pause, resume or stop it. A first scan shows its progress, then the complete result at once.
- A location is scanned once each time the app is open. Locations that are part of an existing result open directly. ⌘O and dropping a folder always read it again.
- After a scan the disk is not read again by itself. When files change, Disk changed appears at the bottom. Update reads only the changed folders, or everything if there are too many.
- When you open the app again it shows the last result as Cached. The disk is read only after you click Verify and scan.

| State | Meaning |
| --- | --- |
| Cached | The last result, not checked yet |
| Scanning | The disk is being read |
| Verified | Matched the disk when it was scanned. Later changes are pointed out with Disk changed |
| Incomplete | Something could not be read. The reason is shown next to it, such as 980 without permission. Click it for the list. Sizes start with ≥ |
| Permission Denied | macOS did not allow reading the chosen location |

## Permissions

macOS may ask whether DiskScope can read folders such as Documents or Downloads. The choice is yours. After a refusal DiskScope does not keep asking, and other locations still work. To inspect restricted folders, open Full Disk Access settings from the app's Settings, turn it on yourself, then scan again.

## Three views

- **Columns** (⌘1): click a folder to open the next column. Items are sorted by size. Drag a column edge to resize it.
- **Treemap** (⌘2): area shows size. Click to enter a folder, ⌘-click to select only. Zooming is supported.
- **Sunburst** (⌘3): angle shows size. Click the center to go up.

Colors show size: purple for GB, indigo for MB, green for KB, teal for less.

## Three sizes

- **Logical**: the length of the file's content.
- **Allocated**: the space used on disk, and the default sort order. Sparse files such as disk images often use less than their logical size.
- **Reclaimable**: an estimated range. Hard links, APFS clones and snapshots can reduce what is actually freed.

## Analysis

Applications, Large Files, Duplicate Files, Leftovers, Caches, Dependencies and Access issues are in the sidebar. They run only when you start them, and cover the whole scan, not just the folder on screen.

- Applications: click Analyze to see each app's bundle, caches, user data and runtimes, with the evidence for each match.
- Duplicates: identical content is not a reason to delete. Different apps may each need their copy.
- Leftovers: every item lists evidence, confidence and impact. Possible means you need to check it yourself.
- Explain This File (⌘E): purpose, origin and the effect of removal, with facts kept apart from guesses.

AI explanations are off by default and can be turned on in Settings. The full text and the server address are shown for your approval before each request.

## Moving to the Trash

Select items and press ⌘⌫, then review the list and the warnings before confirming. DiskScope uses the system Trash only and cannot delete permanently. Space is normally freed when you empty the Trash. System locations, files in use and files that changed since the scan are refused.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘O / ⌘R | Choose folder / Rescan |
| ⌘F | Search |
| ⌘I | Show or hide the Inspector |
| ⌘⌫ | Move to Trash |
| ⇧⌘. | Show hidden files |
| ⌥⌘C | Copy full path |
| Space | Quick Look |
| ← → ↑ ↓ | Move between levels and files |
| Return | Enter folder or open file |
| Esc | Cancel |
| ⌘[ / ⌘] | Back / Forward |

## Language and units

Switch between English, Simplified Chinese and the system language at the bottom left. Sizes use decimal units like Finder, and can be changed to KiB / MiB.
