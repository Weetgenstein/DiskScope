# DiskScope Tutorial

From installation to a safe cleanup, step by step. For details about each feature, see the [User Guide](UserGuide.md).

All pictures show sample files.

## 1. Install

1. Download the disk image from the [Releases](https://github.com/Weetgenstein/DiskScope/releases/latest) page. You need macOS 14 or later and Apple silicon.
2. Open the disk image and drag DiskScope to Applications.
3. Open DiskScope. The app is not notarized by Apple, so macOS blocks it the first time.
4. Make sure the disk image came from the page above. Then open System Settings → Privacy & Security and click Open Anyway near the bottom.

## 2. Run your first scan

![Start screen](images/en/start.png)

1. To try it out, click Home. To see the whole disk, click Scan next to Macintosh HD.
2. macOS may ask whether DiskScope can read folders such as Documents or Downloads. The choice is yours. If you refuse, the other locations are still scanned.
3. Wait for the scan to finish. The bottom left then shows Verified. Only the progress is shown during the scan, and the complete result appears at the end.

A location is scanned once each time DiskScope is open. After scanning Macintosh HD, locations such as Downloads open directly.

Scanning only reads file information. It does not change or delete files.

If it shows Incomplete, some locations could not be read, and the reason is shown next to it. A ≥ before a size means the real size may be larger.

## 3. Find what takes up space

![Columns view](images/en/columns.png)

Folders are sorted from largest to smallest. Start with the first row and keep opening the largest folder until you reach the files that take up the space.

To see everything at a glance, switch to another view:

| View | Shortcut | Good for |
| --- | --- | --- |
| Columns | ⌘1 | Going through folders level by level |
| Treemap | ⌘2 | Spotting the largest items. A larger area means more space |
| Sunburst | ⌘3 | Comparing folders at each level |

To see the total for each app, choose Applications under Analysis in the sidebar, then click Analyze.

![Treemap](images/en/treemap.png)

## 4. Decide whether it can go

Select an item and press ⌘E to see its explanation.

![Explanation](images/en/explain.png)

Look at these three lines first:

- **Can be regenerated**: if it says "Usually", the app normally creates the item again.
- **Effect of removal**: what happens after you remove it.
- **Suggestion**: DiskScope's assessment, for your reference.

Under Evidence, a question mark means an inference and a check mark means a verified fact. **If you don't know what a file is for, don't remove it.**

## 5. Where to start

Work in this order. The first ones are the easiest to judge. All of them are under Analysis in the sidebar.

1. **Large Files**: look for videos, installers and archives you no longer need.
2. **Duplicate Files**: click Analyze. Remove a copy only after checking that both files are your own. Keep copies labeled with an app's name, because the app may need them.
3. **Caches**: quit the app first, then clean up its cache. The app may be slower the next time you open it, or may download data again.
4. **Leftovers**: click Analyze. These are only possible leftovers. Read the evidence, then make sure the app really is uninstalled.

![Duplicate files](images/en/duplicates.png)

## 6. Move items to the Trash

![Review window](images/en/trash.png)

1. Select the items and press ⌘⌫.
2. Review the list. If there are orange warnings, read each one.
3. Click Move to Trash.
4. Use your Mac normally for a few days. If everything works, empty the Trash in Finder.

Until you empty the Trash, the files are still there and you can get them back. The space is usually not freed until then either. DiskScope cannot delete files permanently.

## Common questions

**Why did emptying the Trash free so little space?**
The files may still have hard links, clones or system snapshots. The space is freed only when those are gone too. That is why DiskScope shows Reclaimable as a range.

**It shows "Disk changed" at the bottom.**
Files changed after the scan. DiskScope does not scan again by itself. Click Update next to it for the current state.

**It says "Refresh it first".**
Files changed after the analysis. Click Refresh above the list and select the items again.

**It says "Quit it first".**
The item belongs to a running app. Quit the app and try again.

**It says "Protected system or application location".**
Removing this could affect your system, so DiskScope will not move it.

**It shows "Permission Denied", but I want to see that folder.**
Click "Full Disk Access settings…", turn on access yourself, then scan again.

**It shows "Cached" when I open the app.**
This is the result of your last scan. Click "Verify and scan" for the current state.

**Does it upload information about my files?**
It does not go online by default. AI explanations are off by default. If you turn them on, you see the full content before each request and decide whether to send it.
