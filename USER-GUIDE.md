# File Organizer: user guide

This guide goes through the organizer's page screen by screen. For every label, button, filter, badge, column, number and message, it says what it is and what it means. What the organizer does, how it decides and what it promises is in the [README](README.md).

**Contents**

- [Opening the page](#opening-the-page)
- [How to read the page](#how-to-read-the-page)
- [The top bar and the boxes under it](#the-top-bar-and-the-boxes-under-it)
- [The first screen: what to scan](#the-first-screen-what-to-scan)
- [The folder chooser](#the-folder-chooser)
- [While a scan runs](#while-a-scan-runs)
- [Duplicates found so far](#duplicates-found-so-far)
- [The results: the list on the left](#the-results-the-list-on-the-left)
- [Duplicates](#duplicates)
- [Visual compare](#visual-compare)
- [Needs review](#needs-review)
- [A category](#a-category)
- [Not touched](#not-touched)
- [Names starting with a dot](#names-starting-with-a-dot)
- [Review & move](#review--move)
- [Testing data and saved scans](#testing-data-and-saved-scans)
- [Quit, and when the organizer stops](#quit-and-when-the-organizer-stops)
- [The organizer's own messages](#the-organizers-own-messages)
- [The scan report](#the-scan-report)

## Opening the page

**Start File Organizer** opens a terminal window. That window is the organizer: keep it open while you use the page. Its last lines name the version, the page's address (after `Organizer page:`, to open by hand if the browser does not open), the log file and how to stop. Closing it stops the organizer at once, and within about 20 seconds the page says so.

When [Visual compare](#visual-compare) reads a damaged JPEG, Windows' own picture decoder can print a line of its own in that window, such as "Unsupported marker type 0xd9". It is harmless: that photo shows "No preview".

The organizer opens its page in your default browser by itself. The page's address is shown in the terminal window after `Organizer page:`. It has the form `http://127.0.0.1:<port>/<key>/`, with a new key at every start. A request without the key gets "Not found", so an address from an earlier start no longer works: use the one the window shows now. More about how it runs is in the README, under [Where it runs](README.md#where-it-runs).

Started again while it runs, the organizer doesn't start a second time from the same folder, because two would share its data. It opens the page of the one that runs instead, and its new window closes. That is also the way back to a page you closed while files were moving. If the one that runs is still starting, the new window says its page opens by itself, and waits for a key, so the message stays readable if that page never comes up; if it is stopping, the new window waits for it, up to a minute, and then starts (or, if it is still stopping then, says so: start it again in a moment). When the new window can't open that page, it says why and waits for a key.

## How to read the page

- **Sizes** count in units of 1,024: 1 KB is 1,024 bytes, 1 MB is 1,024 KB, and so on, as File Explorer counts them (strictly KiB, MiB, GiB and TiB). Under 100 they show one decimal, such as 3.2 GB; from 100 on, none, such as 125 GB; bytes have none, such as 512 B.
- **Counts** mostly use your browser's number format, such as 1,234 or 1 234; a few, such as the ticked counts, show plain digits.
- **In this guide,** in a quoted text N and M stand for a number, L for a limit, P and Q for a percentage, and X, Y and Z for a size.
- **DRY RUN · nothing changed yet** shows on Duplicates, on the duplicates of each category page and on Visual compare, and on Review & move until a move starts (and not for the results a move was cut off on). It is a reminder that nothing on your disk changes until you confirm it in a Final summary.
- **Notices** appear under the top bar:
  - blue: information; it goes after 7 seconds;
  - amber: a warning; it goes after 7 seconds;
  - red: an error; it stays until the next notice.
  - A notice with a button in it stays until you click it or the next notice comes.
  - "Waiting for Windows to list the running programs... N s" (or "to describe the drives"), amber, while the organizer waits for Windows' management service (WMI), which can be busy; it goes when the answer comes. After 2 minutes the organizer gives up, and what you asked for is refused with "Windows did not list the running programs within 2 minutes: its management service (WMI) is busy or stuck. Nothing was changed; try again later, or restart Windows if it keeps happening." For the next 2 minutes, and for as long as that question still runs, Windows is not asked again: anything that needs its answer is refused at once with "Windows did not answer the organizer's last question within 2 minutes: its management service (WMI) is busy or stuck, so it is not asked again for now. Nothing was changed; try again in a few minutes, or restart Windows if it keeps happening." So a removal of many empty folders waits once, not once per folder.
- **Hover** over a button, a badge, a tier or a column header: many of them say more in a tooltip.
- **A Location opens File Explorer.** Click a row's Location (blue, underlined with dots), or reach it with Tab and press Enter or Space: File Explorer opens in that folder with the file or folder selected, as Windows' "Open file location" does. A click opens it after the time of a double-click (half a second), so selecting the path to copy it, by dragging, with a double or triple click or with Shift, opens nothing. Notices: "Shown in File Explorer: …", or "⚠ Not shown in File Explorer: …" with the reason: it was moved, renamed or removed since the scan; its drive isn't connected; it is a link or junction, or the way to it leads through one; its path is longer than File Explorer can show (259 characters); it is a whole drive (open it from This PC); a scan, move or removal is running; or the results changed since the page was loaded (**Show the list as it is now** reads them again). On Duplicates and the category pages, Needs review, Not touched and Names starting with a dot; not in the list while a scan runs, in Visual compare (it has **📂 Show in folder**) or in the Final summary.
- **Icons:**
  - 🔒 can't be removed or ticked; the reason follows;
  - ⚠ look at this before you go on;
  - ⛔ stopped or refused;
  - 📌 in a folder you keep in place;
  - ☁ in a folder that a cloud service (OneDrive and the like) keeps in sync;
  - 🎮 a game, 🧩 a program;
  - 💽 a whole drive, 📁 a folder, 📄 a file.
- **Long lists come in pages.** Above a table with more than 25 rows (and below it): **‹ Previous**, the page numbers near the one shown, **Next ›**, which rows are shown ("1–50 of 640 rows"), and **Rows per page:** 25, 50, 100 or 200. Filters and sorting apply to the whole list before it is cut into pages, and a change of filter or sort goes back to page 1. Plain lists of paths show 200 at a time.
- **Sorting.** Click a column header with a tooltip "Sort by …" to sort by it, and again to reverse it; ▲ or ▼ shows the order. **Size** and **Modified** start with the biggest and the newest. Without a sort, the duplicates come biggest savings first.
- **▸ and ▾** open and close what is inside a folder, or a list under a row. A folder's contents show its subfolders with their size and file count, then its files; "Loading…" while they come, "Empty folder" when there is nothing; a long folder shows 500 entries and then "▸ show the next N of M more entries". A folder you excluded from the scan shows "excluded from this scan: not listed" and doesn't open.

## The top bar and the boxes under it

- **📂 File Organizer** and its version, such as 2.0-beta.17: the page's title, and the version you run (the console window says it too).
- **Scan finished on** a date **at** a time: when the results shown were made. The browser tab shows the short form, such as "File Organizer · Dec 20, 23:32", so several open pages can be told apart; during a scan, it shows "· scanning…".
- **Prevent sleep**: a switch that keeps Windows from going to sleep by itself while the organizer works. You can still put the PC to sleep from Start.
  - It turns on by itself when a scan, a move or a removal starts, and off when it pauses or ends. With `KeepAwakeWhileScanning` set to false in the settings file, it starts off, and you can turn it on while one runs.
  - It is greyed out while nothing runs, while the work is paused, and when Windows doesn't let the organizer ask for it ("Not available: …" in its tooltip).
  - **keeping the PC awake** shows next to it while it is on.
  - Its tooltip says what it does now, such as "On: the PC stays awake until this scan ends or pauses."
- **New scan** (on the results only): back to the first screen, to choose what to scan next.
- **Quit**: closes the organizer, after a question ([Quit](#quit-and-when-the-organizer-stops)).

Under the top bar, a box can show on every screen:

- **⛔ … The organizer has stopped. Fix the settings file, then start the organizer again (Start File Organizer.bat).** The settings file, `Organize-Files.settings.json`, has a mistake; the text names it. The README explains [the settings file](README.md#the-settings-file).
- **⚠ The settings file has names the organizer does not know.** Each one is listed as "Unknown setting '…' was ignored. Did you mean '…'?". They are ignored, and no scan starts until you press **Acknowledge** or fix the file. After Acknowledge, a short line keeps them in view.
- **⛔ … No scan starts and nothing is moved until the file is fixed.** The list of **Folders not to move** (`Data\keep-in-place.json`), or the exceptions in them (`Data\keep-in-place-except.json`), can't be read. The text says what is wrong (for a JSON mistake, the line and position; otherwise the entry or the unknown name) and where the copy from before its last change is, and ends "…, then reload this page."
- **⚠ Real-path lookup is not available (…): nothing is removed or moved, and links are not recognised.** The part of the organizer that finds where a path really leads (through links, junctions and `subst` drives) didn't load when it started. Restart the organizer; the details are in the log.
- **☁ This organizer's folder is in OneDrive: ….** OneDrive uploads to your account what the organizer keeps in its folder: the hash cache (`Data\hash-cache.tsv`, every scanned file with its hash), the logs, and the testing data with its key. **Quit and remove** isn't offered there. To keep these on your PC only: Quit, move the folder out of OneDrive (for example to `C:\File Organizer`), and start it from there. **Got it** hides the box until the next start, also after a reload of the page.

## The first screen: what to scan

- **Choose folders or drives to scan**, with a line on what a scan does: it reads every subfolder at any depth, and changes nothing.
- **Effective settings** (click to open): every setting the organizer uses now, one per line. A `*` marks one that differs from the built-in default. What each setting does is said next to its default, at the top of `Organize-Files.ps1` ([the settings file](README.md#the-settings-file)).
- **⏯ A scan did not finish** shows when an earlier scan stopped before its end. It says when it started, what it scanned and how many folders were excluded from it, then one of these:
  - "Finding files was finished (N files); continuing goes straight to comparing them, and files already checked are not read again."
  - "N files were found before it stopped (saved …); continuing picks up from there."
  - "Nothing was saved yet, so it starts again from the beginning."
  - "Its progress was saved by an older version of the organizer, so continuing starts again from the beginning (files already checked are not read again)."

  **▶ Continue unfinished scan** continues it, with the same folders excluded.
- **The list of what to scan**: one entry per drive (💽) or folder (📁). **×** takes one out. Before anything is chosen: "Nothing chosen yet. Use “Choose folders or drives…”." An entry with folders excluded inside it says **· N excluded ▾**: a click lists them (🚫), and **×** on one includes it in the scan again. Taking an entry out takes its excluded folders with it, unless a ticked drive or folder above it holds them too (a folder sorted on its own under a ticked Windows drive, say): then they stay excluded, now under that one.
- Lines under the list:
  - **🪟 … holds Windows**: on a drive or folder with Windows, the scan leaves out Windows, Program Files, ProgramData, Recovery, the page file and every AppData, and nothing right in it is moved. A folder in it that you choose as well is sorted as usual.
  - **🔒 … is a boot or recovery partition**: a drive or folder that holds the files that start Windows (Boot, EFI, Recovery, bootmgr and the like) but isn't on a real boot partition, such as a copy of one. Those files are left out, and nothing right in it is moved.
  - **🔒 … is on a boot or recovery partition**: the partition itself, or a folder on it. The boot files are left out, everything else is searched for duplicates, and nothing on that partition is moved or removed.
- **✕ Clear** empties the list. **📁 Choose folders or drives…** opens [the folder chooser](#the-folder-chooser). **Start scan** starts the scan; it is greyed out while the list is empty, while unknown settings wait for **Acknowledge**, or while the Folders not to move list is broken.
- Before a scan of a drive or folder with Windows, or of a boot or recovery partition, the browser asks once, with the same explanation, and "Start the scan?". When folders are excluded, it also says how many: "2 folders are excluded from the scan: not read, so nothing in them is compared, moved or removed."
- **Folders not to move · still searched for duplicates**: your own list of folders and drives whose contents are never moved. Nothing in them, and no item that holds one, moves. Their copies are still found and listed as duplicates. From the next scan on, a copy in one of them is preferred as the one to keep, and is never ticked for you.
  - Each entry has a **×** ("Take out of the list"); with none: "None yet: every folder can be moved."
  - **Exceptions**: in the folder chooser, open a kept folder and untick a folder in it. What is in that folder may be moved again, and its copies are no longer preferred as the one to keep. The entry then says **· N exceptions ▾**: a click lists them (↪), and **×** on one keeps it again. The exceptions are saved in `Data\keep-in-place-except.json`, next to the list, with the list they were made for. An exception counts only while the kept folder it was made in is still the nearest one above it: if that folder leaves the list some other way (an older version of the organizer, or the file edited by hand), the folder that keeps it now keeps all of it, and the log says "Exception not used: …". An older version doesn't read that file, so it keeps the whole folder.
  - **✕ Clear** takes every folder off the list, after a question.
  - **📁 Choose folders not to move…** opens the folder chooser. Any folder or drive can be chosen, the Windows drive too.
  - While a move runs or is paused, the list can't change: "Finish or stop the move to change this list".
  - The same block is at the end of [Review & move](#review--move).

## The folder chooser

The same dialog has three uses, each with its own title and hint:

- **Choose folders or drives to scan**: tick any number of drives and folders, then **OK**. Open a ticked folder and untick a folder in it to exclude it from the scan.
- **Choose folders not to move**: the same, for the list of folders not to move. Untick a folder inside a kept one to let what is in it be moved.
- **Choose where** (a category) **should go**: open the folder you want, then **Choose this folder**.

The first two open on **This PC**, which lists only the drives: open one to see its folders, or tick a whole drive. The third opens at the folder chosen for that category now.

What it shows:

- **Drives** at the top: the drive letter and label, its free space, and "· holds Windows" or "· boot or recovery partition". A drive whose tick box is greyed out ("This cannot be scanned as a whole") can't be scanned whole: open it and choose folders on it. For the folders not to move, every drive can be ticked.
- **⬆ Up** and the path of the folder that is open, or **This PC** for the list of drives. From a drive, **⬆ Up** goes back to the drives.
- **Folders** in the open folder: click a name to open it; tick its box to choose it. "No subfolders here." when there are none; on **This PC**, "Open a drive to see its folders, or tick a whole drive." A red line says what went wrong, such as a folder that can't be read or chosen.
- **The ticks work as a tree.** What is in a ticked drive or folder is ticked with it. Untick a folder inside it, and that folder is **excluded**: the scan doesn't read it (except a check by name for Windows system files, which only protects more), so nothing in it is compared, moved or removed. For the folders not to move it is an exception instead, marked **may be moved**. Tick it again to include it. A folder ticked inside an excluded one is a folder of its own on the list: it is searched for duplicates, but nothing in it is moved or removed, as a game or program in the excluded folder above it can't be recognised. A box with a dash is partly ticked: a folder in it is excluded, or a folder in it is ticked; a click ticks all of it. Hover over a box to see what it means and what a click does, such as "Scanned with D:\. Click to exclude it from the scan."
- **Sort**: under a ticked drive or folder with Windows, or a boot or recovery partition, each folder has a **Sort** box (not for the folders not to move). Ticked, the folder becomes a folder of its own on the list, and what is in it is moved by category. Without it, it is only searched for duplicates, like the rest of that drive, where nothing right in it is moved.
- **Your list (untick a folder above or press × to take it out):** what is ticked now, including what was ticked before the dialog opened, each with **· N excluded ▾** (or **· N exceptions ▾**) as on the first screen. "Nothing ticked: pressing OK leaves the list empty."
- **N selected** (or "Nothing selected"), with " · N excluded" (or " · N exceptions") after it, **✕ Clear selection**, **Tick “name”**, which ticks the open folder, and **OK (N)**, which makes the ticked folders the list. The button names the open folder or drive, such as **Tick “Desktop”**; a name over 24 characters is shortened, with the full path in its tooltip. It is greyed out on **This PC** ("Open a folder first") and when the open folder is included already ("Already included with D:\", or "Already kept with D:\"); on an excluded folder it includes it again. In the destination mode, the button is **Choose this folder** instead, greyed out on **This PC**.
- **The keyboard** starts on the first drive when the dialog opens. After **⬆ Up** it is on the folder you came from, and after a folder opens, on the first folder in it (or on **⬆ Up** when there is none).
- **Close** leaves without changes; so does a click outside the dialog.

## While a scan runs

- **The heading** says what the scan does now: "Loading the files found earlier…", "Looking through folders…", "Quick check of files with the same size…", "Byte-for-byte check of possible duplicates (SHA-256)…", "Comparing folders…". While paused: "⏸ Paused — progress is saved".
- **The steps**: **1 Find files**, **2 Same size → quick check**, **3 Byte-for-byte check (SHA-256)**, **4 Compare folders**. The current one is highlighted and shows its time so far; finished ones get ✓ and the time they took. The tooltip says "Time for this step: …" or "Not started yet". The README explains [the four steps](README.md#a-scan-in-four-steps).
- **The bar** and the percentage next to the heading, with what it counts:
  - when continuing: "N of M saved files loaded";
  - step 2: "N of M same-size files · N from cache" (from cache: files whose hash was known from an earlier scan, so they weren't read again);
  - step 3: "N of M possible duplicates · X of Y" (the bar follows the bytes read);
  - step 4: what it compares now, then "N of M".
  - In step 1 the total isn't known yet, so the bar only moves.
- **"N files in N folders · X"**: what step 1 has found so far, and its size; " · N folders excluded" when folders are excluded from the scan. Under it, the path being read now.
- **The table**:
  - **Files found** and **Size of files**: every file found so far, by its own type (a game's .dll counts as Other).
  - **Duplicate files** and **Size of duplicate files**: the files found to be copies so far, counted one by one in step 3: of three identical files, two count. Folders aren't compared yet, so these numbers are usually bigger than the results', which count rows and extra copies in another way.
  - **Total**: the sum of each column.
- **⏱** the scan's time so far; pauses don't count.
- **Progress saved at** a time **(every few minutes)**; while paused: "Safe to leave or close: “Continue unfinished scan” picks up from here."
- **🗂 Duplicates found so far**: opens the card below. It turns on shortly after step 4 begins; its tooltip says so.
- **⏸ Pause** and **▶ Resume**; **Stop scan** ends the scan: "Scan stopped. Nothing was changed."

## Duplicates found so far

A card that lists the identical files found by step 3, while step 4 still compares folders. It is for reading only: nothing can be removed here. You remove duplicates on [Duplicates](#duplicates), once the scan has finished.

- **Its header**: "N groups · X in extra copies". A group is a set of identical files; the extra copies are all but one of each group. With a category chosen, they count that category.
- **Its text**: the files are identical by SHA-256; folder matches appear only in the final results, so files inside two identical folders are not listed here (they are compared as whole folders, in the final results), and the final results may show some of these files as a folder row instead.
- **Category** · what kind of files: **All categories** or one category.
- **The table**: **Name**, **Location**, **Size**, **Modified**; each group starts with a line "📄 Identical files · N copies · X each · " and its category.
  - "No duplicate files here." when the category has none yet.
  - **(suggested keep)**: the copy the organizer suggests keeping.
  - **📌 in a folder you keep in place**: in one of your folders not to move.
  - 🔒 with a reason: can't be removed. ⚠ with a note: something to look at before you remove it later.
- "Showing N of M, biggest savings first" (or "sorted by …"), and **Show more**, which loads 100 more groups.

## The results: the list on the left

Each entry has a name, a number on the right and a line under it. The entries sit under three headings: **Needs your attention** (Duplicates and Needs review), **Categories** and **Finish**.

- **🗂️ Duplicates**: the number of rows in the duplicates list. Under it: "up to X to free", or "none found".
  - A row is one match: a group of identical files, two matching folders, a folder inside another, or a pair of folders that share files. A pair counts as one row, with the duplicate files listed under it. Rows between different games, programs, projects, photo sets and music albums are not counted; they have [a section of their own](#the-three-sections-under-the-table).
  - **up to X to free** is the space all the extra copies take: every copy but the one that stays, in every row, whether ticked or not. For a folder inside another, only the part also found in the other folder counts. Locked copies count too, so what can really be removed may free less; hence "up to".
  - It counts every row, also the ones the page doesn't list because of the limit per category (see the amber box on [Duplicates](#duplicates)).
- **☁ Not counted above: X in N rows whose copies are all in OneDrive or another synced folder. Delete those extra copies in the provider.** Those rows are listed, but the organizer removes none of their copies, so their space isn't in "to free".
- **❓ Needs review** (only when there are any): the number of items it asks you about, with "folders to review" under it; it counts the groups that move as one too.
- **Categories**: Movies, Music, Pictures, Documents, Books, Games, Applications, Other. The number is how many items it found in that category: the items right inside the folders you chose (a folder counts as one item, judged as a whole), including those that stay or are blocked (they are under Not touched too). The line under it is the first of these that applies:
  - **N extra copies**: the extra copies in that category's rows of the duplicates list (a duplicate folder counts as one copy, however many files it holds); its page lists those rows on top ([A category](#a-category));
  - **stays in place**: you chose to leave this category where it is;
  - **→** a folder: its destination.
- **Finish**:
  - **⏭️ Not touched**: items the organizer leaves alone, "protected or in use".
  - **• Names starting with a dot**: folders and files such as `.git`, "skipped, never compared".
  - **➡️ Review & move**: the number of items that will move with the plan as it is; "ready for review", or "choose destinations first".
- **📄 Scan report**: opens the scan report in a new tab ([The scan report](#the-scan-report)); greyed out until a scan finishes.
- **↻ Rescan**: scans the same folders again.
- **💾 Save scan** and **📂 Open folder**, with a line under them, and **🧪 Collect testing data**: see [Testing data and saved scans](#testing-data-and-saved-scans).

## Duplicates

The heading has the **DRY RUN** badge. Under it:

- **The intro**, in three short paragraphs: each row lists files or folders with the same contents, matched by their contents, never by their names, and when whole folders match only the highest one is listed; one copy in every row always stays (the suggested keeper is marked, the others are the extra copies you can tick), and projects, games, programs, labs, versions, photo sets and music albums are only removed whole; nothing is removed until you press the red button and confirm. The README explains [how the copies match and which one stays](README.md#duplicates-and-how-sure-each-one-is).
- **↔ Removing duplicates and moving are separate jobs: nothing here moves anything.** It goes on with your folders not to move ("Kept in place: …", with "(except …)" after a folder with exceptions, or "No folder is kept in place."), that they are still searched for duplicates, and "This scan was for duplicates only" after a scan for duplicates only, which earlier versions offered.
- **"N folders were excluded from this scan: copies in them are not seen, and nothing in them is touched. See Not touched."** after a scan with excluded folders. **Not touched** opens that list.
- **No duplicates found. 🎉** when there are none.
- **The amber box "Showing the N biggest of M duplicate groups (up to L per category, biggest savings first)…"**: the page lists at most L rows per category (`MaxGroupsShownPerCategory`, 1,000 by default). M is all of them. After you remove some, the next ones show here without a new scan; the CSV next to the scan report lists them all.
- **The same rows on each category's page.** Each category's page lists its own rows on top, with the tools below but without the Category filter ([A category](#a-category)).

### Filters

Each filter has a small heading that says what it does. They work together: a row shows when it passes all of them. All of them but Category and Leave out are shared with the category pages: a filter chosen on one page holds on the others, and so does the column the table is sorted by. "No rows match the filters." when they leave no row.

- **Category** · what kind of files: **All categories**, or one category. A row's category is the row's own; a row under a pair goes with the pair's. This filter is the Duplicates page's own: a category page always shows its own rows.
  - With **🖼️ Pictures** chosen, **🖼 Visual compare** shows next to it ([Visual compare](#visual-compare)). The Pictures page has it too, when Pictures has duplicates.
- **Leave out** · click to hide, again to bring back: one button per category in the list, such as **✕ 🖼️ Pictures**. A click hides that category's rows, and the button shows **↺** with the name struck through; another click brings them back. You can leave out more than one, for example everything but Pictures and Music. Like Category, it is the Duplicates page's own.
  - Unlike the Category filter, Leave out goes by each row's own category, as its **Category** column shows: leaving out Pictures also hides a Pictures row under a pair of folders filed under Other, so no Pictures copy is counted or removed. A pair whose rows are all left out is hidden too.
  - The latest click wins between the two: choosing a category in the Category filter brings it back if it was left out, and leaving out the category chosen there sets the filter back to **All categories**. While one category is chosen, the other buttons keep their state; they count again once you choose **All categories**.
  - A category with no rows left has no button. A new scan brings every category back, as it sets Category back to All categories, and so does reloading the page.
- **Match** · how the copies match: **All relations**, or one of the badges (all of them but ZIPPED). Only the badges that some row has are offered (their meanings are under [The table](#the-table)).
- **Drive** · rows with a copy on it: **All drives**, a drive letter such as **D:**, or **network** for a network path.
  - As its tooltip says, the copy ticked for removal in such a row can be on another drive: choosing **D:** shows the rows with *a* copy on D:, and doesn't mean "remove only from D:". The **Location** column, and the list in the Final summary, show where each ticked copy is.
- **Tier** · how sure the removal is: **All**, **Sure**, **Tie** or **Review**. The text under the filters says what the chosen one means:
  - **All**: "Choose Sure, Tie or Review to see only those rows and what they mean."
  - **Sure** (tier A): an exact duplicate, and the copy to keep is clearly the better one by its name, place or drive. **Tick all** ticks these.
  - **Tie** (tier B): an exact duplicate, but the copies are equally good by name, place and drive, so either one can stay; copies side by side in one folder go to Review instead. **Tick all** ticks all but one copy; check which one you'd rather keep.
  - **Review** (tier R): never ticked for you. Look yourself first: the same files under other names, a copy next to another copy in the same folder under another name (save slots, numbered autosaves, files a program looks for by name), a folder that only partly matches, something inside project, game or program internals (`bin`, `saves`, `src`…), or what looks like personal papers (passport, taxes…). It also covers a copy in a folder you keep in place, and a copy whose kept copy is in OneDrive or another synced folder.
  - A row shows when at least one of its copies has the chosen tier.
  - Under a chosen tier, the text also says what the totals count: **Tick all** ticks only that tier's copies, but the total, the per-tier sums, the CSV and the red button count *every* ticked copy in the rows shown, of any tier, such as a copy you ticked earlier.
- **Games and programs** · rows that have them or not: **All rows**, **🎮 Only rows with a game or program** (at least one copy is a game or program, or inside one), **Only rows without games or programs**.
- **Smallest** and **Largest** · size of a row: a number in each box (such as **1.5** or **1,5**) with its unit, **KB**, **MB** or **GB** (1 MB is 1,024 KB, as every size on the page); an empty box is no limit. A box takes effect when you leave it or press Enter. **✕ Clear** empties both.
  - A row's size is what its tick removes: the file's size (for **SAME BOOK**, the smallest copy's, the zip), or the folder's size in its title (for **A INSIDE B**, the folder inside). Both limits are in the range, and exact bytes are compared: a size shown rounded, such as 2.0 MB, can be just under 2 MB.
  - A pair of folders has no tick of its own: with a size set, it shows only the rows under it that are in the range. Under an overlap too, only the rows in the range show.
  - The line under the filters: "Outside this size: N rows hidden." (the rows the other filters show that the size hides); "⛔ The smallest size is larger than the largest: no row can match."; or, in red with the box marked, "Type a number, such as 1.5 or 1,5: the smallest size is not applied."

### Buttons and totals

The buttons and numbers here cover the ticked copies in **the rows the filters show, on every page**, not only the page shown. Ticks in rows the filters hide are remembered, but are not counted, exported or removed while hidden.

- **Tick all**: ticks the suggested copies in every row the filters show, on every page. With a tier chosen, only the copies of that tier. Copies already ticked stay ticked, also in hidden rows. A locked copy is never ticked, Review copies are never ticked for you, and one copy of every group always stays.
- **Untick all**: unticks every copy in the rows the filters show, on every page. With every filter on All, no size set and no category left out, it unticks everything.
- **N selected · frees X** (or "Nothing selected"):
  - N: the ticked copies in the rows shown, on every page. A copy is one file or one folder.
  - X: what removing them frees: the size of each ticked copy; for a folder inside another, only the part also found in the other folder.
  - Example: **525 selected · frees 3.2 GB** means 525 ticked copies, in all the rows the filters let through, whose removal frees 3.2 GB.
- **⬇ Export selected to CSV**: writes the ticked copies of the rows shown to a CSV in the organizer's Reports folder (nothing is downloaded). The organizer's CSV files use commas: if Excel shows each line in one column (it does when Windows' list separator is a semicolon, as in many regional settings), open the file with **Data → From Text/CSV** instead. The notice gives the file's path and a **📂 Open folder** button. With nothing ticked: "Tick the copies to export first."
- **🗑 Move selected to Recycle Bin…**: opens [the Final summary](#removing-the-final-summary-and-after); nothing is removed before you confirm there. Greyed out while nothing is ticked.
- **Selected per tier: A (sure) X · B (tie) Y · R (review) Z**: the same ticked copies, split by their tier. The three add up to the "frees" number, apart from rounding. R is usually 0 B, since Review copies are ticked only by hand.
- **N more ticked copies are in rows the filters hide. They are not counted and won't be removed while hidden.** It shows when a filter is on and some ticked copies are in rows it hides.
  - **Why there are any:** when the results load, the suggested copies of every row are ticked already (the copies **Tick all** would tick). A filter only hides rows; it doesn't untick them.
  - Example: with the Category filter on Pictures, the suggested copies in every other category are still ticked; those are the ones this line counts. They stay ticked, and the red button doesn't remove them while they are hidden.
  - To remove only what a filter shows, you don't need to do anything. To clear the other ticks, set every filter to All, bring back every category you left out, and press **Untick all**, then filter and tick again.
  - On a category page it reads "N more ticked copies are in other categories or in rows the filters hide. They are not counted and won't be removed from this page."
- **Ticks stay when you change pages. …** (under the page buttons, when the list has pages): the same rule again, and "N ticked, N of them on this page."

Ticks are kept by the organizer, so the Duplicates page and the Visual compare tab show the same ticks, and a reload keeps them. If the organizer refuses a tick (from the other tab, say): "⚠ N ticks could not be kept: at least one copy in every group must stay, and a locked copy is never ticked." If tick changes can't be passed on to the organizer (it refuses them, or can't be reached three times running), they are dropped, with "⚠ N changes of the ticks could not be shared with the photo review (…). The ticks the organizer holds are shown." Both tabs then show the same ticks again; tick again anything you still want changed.

### The table

Columns: **Remove**, **Tier**, **Name**, **Location**, **Category**, **Size**, **Modified**. Each row starts with a title line, then one line per copy.

**Title lines**, by kind of match:

- **📄 Identical files · N copies · X each**: the same file in several places.
- **📁 Identical folders: “A” = “B” · N files · X each**: folders with the same files under the same names.
- **📁 Same content, different inner names: “A” ≈ “B” · … · not ticked for you**: the same files, some under other names.
- **📁 “A” and “B” share N duplicate files · X · the folders differ, so only files are offered**: a pair of folders that only partly match. The duplicate files are listed under it; the folders themselves are never removed from here.
- **📁 “A” overlaps: P% of it is in “B” · … · Q% of the other is in it · never removed automatically**: two folders partly the same.
- **📁 “A” has the same files, arranged differently, as “B”**: the same files in other subfolders.
- **📁 “A” is fully inside “B”**: every file of A is also in B. "· the other has N more files; Q% of it is in this one" says how much of B is in A.
  - **To keep A instead of B:** only the folder inside (A) can be removed here; B always stays. To keep A, move B's extra files into A yourself in File Explorer, into the same subfolders, then scan again. B then holds nothing that A lacks, so the row turns around ("“B” is fully inside “A”") and offers B for removal.
- **, as far as the scan read** after the names (and **is inside** for **is fully inside**): the scan didn't read all of a folder in this row: it holds a name starting with a dot, a link or junction, an online-only item, a name ending in a dot or a space or one Windows reserves for a device, a folder you excluded, or one you chose to scan on its own. The row compares only what was read. That folder is 🔒 ("… so this folder was not fully compared") and stays; the keep reason says "holds every file of '…' that the scan read". Visual compare and the scan report use the same words.
- **· TIE: either copy is fine** at the end: the copies are equally good.

**The line under a title:**

- **Badges** (hover for their meaning):
  - **IDENTICAL**: the same files with the same names;
  - **SAME BOOK**: the same book as a zip and as a plain file (or two zips); the file inside the zip is checked byte for byte before anything is removed; with **ZIPPED**: one copy is a zip that holds only this book, and it is kept when the copies are otherwise equal, because it takes less space;
  - **SAME CONTENT**: the same files, some under other names;
  - **A INSIDE B**: every file of A is also in B;
  - **SAME FILES**: the same files, arranged differently;
  - **OVERLAP**: partly the same; never removed automatically;
  - **TIE**: the copies are equally good; either can stay;
  - **REVIEW**: look at it yourself; nothing here is ticked for you;
  - **ALIAS**: both paths lead to the same place on disk, or one really lies inside the other (a junction, a link, a `subst` drive or a mount point); blocked, and its ⛔ line says which.
- **A in B P% · B in A Q%** (for a folder inside another, an overlap or a pair): how much of each folder is in the other; A and B are named in its tooltip.
- **· frees X**: what removing the suggested copies of this row frees. It doesn't follow your ticks.
- **· keep “name”: reason** (for files, "keep “name” in" its folder): which copy stays and why ([the keep reasons](#keep-reasons)).
- **▸ only in A / only in B** (overlaps and ties): the files that are in one folder and not the other, or "Nothing is only in one of them…". For identical folders the scan didn't read fully: "Nothing the scan read is only in one of them; the folder it didn’t read fully stays (🔒)".
- **Removing the unzipped copy leaves the book only as a zip.**: under a SAME BOOK row with a plain copy.
- **☁** a note when every copy is in OneDrive or another synced folder: the organizer removes none of them; delete the extra copies in the provider, which syncs the deletion to your other devices.

**A copy's line:**

- **Remove**: a tick box; **🔒** when it can't be removed (hover for why); **—** for the bigger folder of a folder inside another, which always stays; **A** or **B** for the two folders of a pair, which are not removed from here.
- **Tier**: **Sure**, **Tie** or **Review** (hover for the tier's meaning), or **—** when the copy can't be removed here.
- **Name**: ▸ to open a folder, the name, then badges:
  - **suggested keeper**: the copy suggested to stay;
  - **KEEP · container**: the bigger folder, which always stays; **the other folder**: the second folder of an overlap;
  - **TIE**: as good as the suggested keeper;
  - **zipped**: a zip that holds this one book;
  - **inner names differ**: the same files as the keeper, some under other names;
  - **🎮 whole game** / **🧩 whole program**: the folder is a whole game or program, compared and removed only whole;
  - **🎮 in game “name”** / **🧩 in program “name”**: inside one; such a copy is never removed on its own. Projects, photo sets and music albums are units too, but get no such badge: their 🔒 reason names them;
  - **📌 in a folder you keep in place**: in one of your folders not to move; kept for that reason, or never ticked for you (tick it by hand to remove it);
  - **1 of N files in “folder”, folder P% duplicated** (for files), or **folder P% duplicated** (on a pair's two folders): how much of the folder also exists elsewhere. A high percentage can mean the whole folder is a copy.
  - Then **🔒** with the reason it is locked, and **⚠** with a note to read before ticking it.
  - **▸ N different files** (on an overlap's first folder, or a pair's A folder): the files only in that folder; **▸ N files only here** (on the other folder): the files only in that one. Neither folder is removed from here.
- **Location**: the folder the copy is in.
- **Category**: the copy's own category.
- **Size**: the copy's size; for a folder, also its number of files.
- **Modified**: when it last changed.

Rows under a pair or an overlap show 20 at first, then "▸ show N more duplicate files under this row".

**When you tick a copy**, a notice may say:

- "⚠ At least one copy in every group must stay. Untick another copy first.": the tick is refused.
- "The same files are in the other copy, but some have different names there. Check the names before removing."
- "⚠ " and the copy's note.

### The three sections under the table

They are closed; click one to open it. None of them counts in "up to … to free".

- **🔗 Matches between different games, programs, projects, photo sets and music albums (N) — every copy sits inside one of them, so nothing here can be removed on its own; listed for checking**: copies inside one and the same unit are never compared; these sit inside different ones, which are only removed whole. With many, only the biggest are listed ("· the N biggest are listed").
- **📭 Empty folders (N) — not duplicates, listed for information**.
- **🎮 Games and programs found (N) — each is compared and removed only as a whole; what is inside one is never compared with itself**: each with 🎮 or 🧩, its path, its size and how it was recognised. A folder right inside a folder of games (`Games`, `steamapps\common`…) that holds a file is listed as one game whatever it holds, such as saves or screenshots: "game (a folder right inside 'Games', kept whole like a game)"; a folder there that holds several games is not, each game in it is. With many, only the biggest are listed ("· the N biggest are listed").

### Removing: the Final summary, and after

**Final summary: move N items to the Recycle Bin?** lists every ticked copy in the rows shown, and says:

- that this frees about X;
- that items go to the Recycle Bin, so you can restore them; with `UseToDeleteFolder` on (the default), an item the Recycle Bin can't take is moved to `_to_delete` on its own drive;
- that each item and the copy that stays are hashed again first, and that anything that changed, is in use, is the same place on disk as its kept copy, or whose kept copy is missing is left alone;
- that a log with how to undo each step and a CSV of every decision are saved in the Reports folder.

Next to a path in the list:

- "(all its files stay in “…”)": a folder fully inside another;
- "(same files, some under other names, stay in the kept copy)";
- "(the book stays only as a zip)";
- "⚠ " and the copy's note.

Also: "N more ticked copies are in rows the filters hide, and are not removed now." (on a category page: "… in other categories or in rows the filters hide, and are not removed now."). **Cancel** leaves everything as it is; **Confirm: move to Recycle Bin** starts. The ticks are read again first: if they changed in Visual compare, a new summary shows instead, with "⚠ The ticks changed in the photo review since the last summary. This is the new list."; if nothing is ticked any more, the notice "The ticks changed in the photo review: nothing is ticked now."

**Removing duplicates…** shows "Done N of M · N files hashed again" and the path in progress, with its own **Prevent sleep** switch.

**Done** says "N moved to the Recycle Bin, N left alone." (with "N moved to _to_delete on their own drive," between them when there were any) with one line per item, where the report and the decisions CSV are, and **⛔ Stopped: …** if removing stopped (for example because the copy that stays changed). An item left alone says why, for example:

- "'…' changed since the scan" (or "folder changed since the scan"): it, or the copy that stays, changed while they were hashed again;
- "the kept copy '…' is missing or changed, so nothing more in this group is removed": the rest of that row stays too;
- "It is not the item that was checked any more (replaced or moved since): …" or "Is a link or junction (not followed): …": something else is at that path now;
- "This session has no desktop, where Windows would delete it for good instead of using the Recycle Bin": the organizer runs without a desktop (from a scheduled task, say), so nothing goes to the Recycle Bin; with `UseToDeleteFolder` on, the item is moved to `_to_delete` instead.

The list is brought up to date when the removal ends, with no new scan: "The list is up to date: what went is no longer in it, and rows this removal changed are locked until the next scan." A row left with one copy goes, and the next biggest rows come in. A row whose folder held something that went, or with a copy that (or whose kept copy) changed since the scan, stays in the list locked, with "Changed by the last removal: scan again to compare this row again": comparing it again takes a scan. The copies the removal tried are unticked, gone or left alone (tick one left alone again to retry it); other ticks stay, also those in rows the filters hid. A top item that went leaves Review & move, and one that held what went shows that much less. A reload or a restart shows the same list. If the list could not be brought up to date: "The list could not be brought up to date (the log says why), so scan again.", and only **Scan again**.

Then:

- **Back to Duplicates** (from a category page: **Back to** that category) shows the list again, with the filters and the page you had.
- **Scan again** scans the same folders again, so the lists match the disk. After a removal from a category page, that page opens again when the scan is done.
- **📭 N folders left empty by this removal**: "Nothing is left in them (apart from junk files such as Thumbs.db). Untick any you want to keep." They are added to **📭 Empty folders** under the list. **Move ticked empty folders to Recycle Bin** shows **Empty folders** with what was done, then **Back to Duplicates** and **Scan again**; Back or Scan again without it keeps them all.

## Visual compare

**🖼 Visual compare** (on the Pictures page, or on Duplicates with the Category filter on Pictures) opens a tab of its own: every copy of each group of identical photos, as pictures. If the browser blocks the tab: "⚠ The browser blocked the new tab. Allow pop-ups for this page, then click Visual compare again."

- **🖼 Visual compare: identical photos**, with **DRY RUN · nothing changed yet** and "Scan of" the date.
- **The intro**: the marks are the Duplicates page's: **KEEP** stays, **REMOVE** is ticked for removal, and 🔒 can't be removed here, with the reason. The ticks here and on the organizer's page are the same ticks. A whole folder of photos that is the same as another, or inside another, is one line, ticked as a whole (a folder group, below). Nothing is removed from this tab: the removal is confirmed on the organizer's page (Duplicates, or the Pictures page).
- **The line at the top**: "N groups of identical photos · N copies", then "· N folder groups of photos" when there are any, "N ticked for removal · frees X" (with "(N folders)" when folders are ticked, or "Nothing ticked for removal"), and "Confirm the removal on the organizer's page." It counts the groups in the size range below it, whatever the Duplicates page's filters show; the Duplicates page removes only the ticked copies of the rows its filters show. "N more ticked copies are in groups outside this size. They stay ticked: what goes is decided on the organizer's page, by its own filters." when some are. A ticked folder counts what the Duplicates page counts for it: its size, or for a folder inside another the size of its files that are in the other one.
- **Size of a group:** **Smallest** and **Largest**, read as on the Duplicates page, with **✕ Clear** and the same line ("Outside this size: N groups hidden."). Each click on **🖼 Visual compare** fills them with the Duplicates page's sizes, and an open tab loads again to take them; changing them here changes only which groups this tab shows. The pages and the large view go by the groups in the range; the photo sets section shows all of its groups. "No group is in this size range. ✕ Clear shows every group again." when none is.
- With more than 25 groups: **Rows per page:** 25 · 50 · 100 · 200, above and below the list (50 at first, kept while the tab is open; the group shown first stays on the page when you change it). With more than one page: **◀ Previous**, "Page N of M · N groups", **Next ▶**. A folder group counts as one group, however many photos it has.
- **A group**: the first copy's name (the copies' names can differ), "N copies · X each", **TIE** when the choice of the copy to keep was a close call, and **☁** with a note when every copy is in a cloud sync root.
- **A copy**:
  - the picture; click it to see it large. The organizer makes the picture itself, with the decoders that are part of Windows (JPEG, PNG, GIF, BMP and TIFF) and no others. Otherwise the tile says **🖼 No preview** with the reason:
    - a HEIC, WebP or RAW photo (`.raw`, `.cr2`, `.nef`, `.arw`, `.dng`): "Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this … photo in the photo app", even when your PC can show it;
    - a file over 512 MB, or a picture over 100 megapixels;
    - "it changed since the scan; scan again to compare it", "it is no longer there", an online-only file (never downloaded), or a link on the way;
  - Only photos are shown (the Pictures types without `.svg` and `.ico`), from rows of identical files and from folder groups.
  - its mark: **KEEP**, **REMOVE** or **🔒 LOCKED**, with the lock reason under it;
  - its name, its date and size, and its folder;
  - **⚠** with a note to read before ticking it;
  - **Remove**: ticks or unticks it; **Keep this one** ticks every other copy of the group and unticks this one;
  - **📂 Show in folder** opens File Explorer with the photo selected; **🖼 Open in photo app** opens it in the app Windows has for that kind of file. Notices: "Shown in File Explorer: …" or "Opened in the photo app: …", or "⚠ Not shown in File Explorer: …" / "⚠ Not opened: …" with the reason.
- **A folder group**: a Duplicates row of folders filed under Pictures (by the bytes it holds): identical folders (**IDENTICAL** or **SAME CONTENT**), or a folder inside another (**A INSIDE B**) or with the same files as another (**SAME FILES**). An overlap is left out: neither of its folders can be removed as a whole, and its shared files have rows of their own. A folder group comes in closed, as one line:
  - **▸ Show the photos**, then what the folders are, the same words as on the Duplicates page ("📁 Identical folders: “A” = “B”", "📁 “A” is fully inside “B”", …), "N photos" (with "(+N other files)" when the folders hold other files too) and the size;
  - each folder of the row on its own line: its mark, its name and path, its number of files and date, the lock reason under a 🔒, and **⚠** with a note;
  - **Remove** on each folder that can go: the same tick as that folder's on the Duplicates page, so both tabs show it. The folder that keeps the files of the other one is 🔒 and has no box. **Keep this one** (identical folders only) ticks every other copy and unticks this one;
  - "“B” has N more files that “A” does not have." when the folder that stays holds more; for **SAME CONTENT**, a ⚠ to check the names first.
  - **▸ Show the photos** opens it (the button then says **▾ Hide the photos**): each photo once, from the folder that stays (the one suggested to keep), 60 at a time, with **Show the next 60** (fewer at the end) and "N of N photos shown". A photo's tile is like a copy's, without a tick box: it names the folder it is in ("📁 In “B”") and has that folder's mark. If you swap which folder stays, the open tiles still show the photos of the folder first suggested, with its new mark. Its pictures load before the ones still waiting on the page.
  - Closing it takes its tiles away, and pictures not loaded yet are not asked for. It stays open, with the photos read so far, when you change pages and come back.
- Other notices: "⚠ At least one copy in every group must stay. Untick another copy first.", "⚠ N ticks could not be kept: …" and "⚠ The tick was not saved: …". Ticking a folder shows the Duplicates page's notices: "The same files are in the other copy, but some have different names there. Check the names before removing." for **SAME CONTENT**, or the folder's ⚠ note.
- **No group of identical photos can be changed here: …** when none can be: no row is a group of photos only, or every one is between photo sets.
- **🔗 Copies in different photo sets (N) — view only: …**: photo sets are only removed whole, so none of these can be ticked, and they aren't counted as space to free. A folder group there has no boxes, and can be opened to see its photos.

**The large view:**

- its mark and name at the top; for a photo of a folder group, the mark of each folder of the group, the folder the photo is in first;
- **⇞ Group** (Page Up), **← Copy** (←), **Copy →** (→), **Group ⇟** (Page Down): the copy or group before or after, among the groups of the page you are on (or of the photo sets section). In a folder group these walk its photos shown; a closed folder group is passed over;
- **100%** shows the photo at its own size (up to 8,192 pixels); **Fit** fits it to the window again;
- **📂 Show in folder**, **🖼 Open in photo app**, **✕ Close** (Esc);
- under it: the full path, then its size in pixels, when it changed on disk, and its size (and "📁 In “B”" for a photo of a folder group);
- "⚠ This file changed since the scan: scan again before removing anything in this group." when the file on disk is no longer the one scanned, or "⚠" with another problem;
- with no preview: "🖼" the reason, and "Show in folder and Open in photo app still work."

**Boxes at the top of the tab:**

- **⏸** a reason, then "The pictures wait until then.": the organizer is busy (a scan, a move or a removal), and the pictures load after it.
- **⟳ The results changed since this page was loaded (a new scan, or copies removed). Reload this page to see them.** with **Reload**.
- **The organizer is closed, so this tab shows nothing more. You can close it.**

While this tab is open, the organizer keeps running, even if you close the main page.

## Needs review

Items the organizer doesn't sort by itself, with "Each folder moves as one unit." Three kinds come here:

- a folder whose best category is unclear: it scores under 60, or leads the next one by less than 20 (`ClassifySureScore` and `ClassifySureMargin`);
- a group: a chosen folder that moves as one, such as a backup, or profile folders side by side at the top of a drive;
- a disk image (`.iso`, `.img`), which can be a program's installer or a game.

The table:

- **Folder**: ▸, the name, its folder, and a note for a group.
- **Size**: the size and number of files.
- **Best guess and reasons**: the guessed category and "score N of 100", "(unclear)" when it isn't sure, and the reasons, such as "pictures files (85% of size)" or "no file type stands out".
- **Your choice**: a button per likely category, with its score ("score 67"; hover for its reasons), and **⏸ Leave it where it is**. Your choice puts the item in that category; it moves when that category has a destination.

"Nothing left to review. ✔" when nothing is left.

## A category

Each category (Movies, Music, Pictures, Documents, Books, Games, Applications, Other) has a page: its duplicates on top, then the items to sort.

- **The line under the heading**: "N items · X · every folder moves as one unit": the items to sort in this category and their total size. Then "N extra copies in this category" when it has duplicates. The count is of the duplicate rows of this kind wherever they sit, also in folders sorted elsewhere as a whole: the rows listed under "Duplicates in (category)".

### Duplicates in (category)

The heading has the **DRY RUN** badge. Under it: "The same rows, ticks, filters and sort as on the Duplicates page, for (category) only. Removing copies here moves nothing; moving is under “Items to sort” below."

- **The tools** are [the Duplicates page's](#duplicates), for this category's rows only: the filters but Category, **Tick all**, **Untick all**, the total, **⬇ Export selected to CSV**, **🗑 Move selected to Recycle Bin…**, the per-tier sums, the pages and the table. They count, export and remove only this category's ticked copies; the ticks in other categories stay as they are. A row under a pair goes with the pair's category, as with the Category filter. **Untick all** with every filter on All unticks this category's rows only.
- **Shared with Duplicates:** the ticks, the filters but Category, and the sort. A filter chosen here holds on Duplicates and on the other category pages too. Each page keeps its own page number.
- **N more ticked copies are in other categories or in rows the filters hide. They are not counted and won't be removed from this page.** The ticked copies this page leaves out; the Final summary says the same.
- **🖼 Visual compare**: on the Pictures page ([Visual compare](#visual-compare)).
- **The amber box "Showing the N biggest of M duplicate groups in (category) (biggest savings first)…"**: the category has more rows than the page lists (see the amber box on [Duplicates](#duplicates)).
- "No duplicates in (category)." when it has none.
- After a removal from here, **Back to** (this category) and **Scan again** open this page again.
- The three sections under the table (matches between different games, empty folders, games and programs found) are on Duplicates only.

### Items to sort

- **Move** (category) **to**: the destination folder, or "No folder chosen — items stay where they are". **📁 Browse…** chooses it, and **Clear** takes it away.
- **Leave this category where it is**: nothing in it moves, whatever its destination.
- **Drive** (letter) **· X free · Y comes from other drives**: the destination drive's free space, and how much of this category would come to it from other drives (a move on the same drive is a rename, which needs no space). "· free space unknown" when it can't be read.
- "In a folder excluded from this scan: the next scan with this list won't see what is moved there." when the destination is in a folder you excluded from the scan. Such a destination is allowed (you may exclude what is already sorted); **Review & move** shows the note by it too.
  - **This drive looks too full: about X short (incl. a safety margin). Moving will pause there and ask you, instead of skipping.** It shows only when this category brings something from another drive, and the shortfall counts every category going to that drive. The margin is 200 MB (`FreeSpaceMarginBytes`).
  - **Free space could not be checked: …**
- **The table**:
  - **Move**: an unticked item never moves; a ticked one moves when the plan allows (**What happens** says). Items start ticked, also those that won't move for another reason. Greyed out for an item that never moves here.
  - **Name**: ▸ for a folder, its name and number of files, and a note for a group.
  - **Location**: the folder it is in.
  - **Size**: its size as it would move.
  - **Detected (score · reasons)**: the category the organizer found, its score, "(unclear)", and the reasons. A folder right inside a folder of games is Games for sure, at 100, whatever its pictures or music weigh: "a game (a folder right inside 'Games', kept whole like a game)".
  - **Category**: change the item's category. The notice "… moved to …" means the item now belongs to that category in the plan; nothing moves yet.
  - **What happens**:
    - **→** a path: where it will go; if that name is taken there, " (1)", " (2)"… is added to it, before the extension;
    - **Already in place**: it is already in the destination;
    - **Choose a destination above**;
    - **⛔** a reason: it never moves, such as "Shortcut: stays where it is", "Empty folder (no files found in it): stays where it is", "Is or contains a destination folder", "Holds …, which you excluded from the scan" or "Inside …, which you excluded from the scan: a game or program there can't be recognised, so it stays where it is";
    - **📌 Stays: you chose not to move it** (in a folder not to move) or, after a scan for duplicates only that an earlier version started, **📌 Stays: this scan was for duplicates only**;
    - **❓ Unclear — choose a category**, with the choice buttons;
    - other reasons as they are, such as "Unticked by you" or "Category '…' stays where it is";
    - for an archive next to a folder of the same name, which goes where that folder goes: "Goes with the folder '…' next to it, once you choose for that folder", "Stays with the folder '…' next to it", or "⛔ Stays with the folder '…' next to it, which is not moved".
- "Nothing in this category." when it is empty. With extra copies counted but no item to move: "No item moves into Pictures. The N extra copies counted above are files of this kind inside folders that are sorted elsewhere as a whole, or not moved; they are listed above, under “Duplicates in Pictures”."

## Not touched

"These items are never moved, for the reason shown: protected Windows folders, running programs, installed apps, files in use, links." The table: **Name**, **Location** (its full path) and **Why**. It holds what the scan left out (protected folders, online-only files, links, the folders you excluded, what couldn't be read) and the items that never move (📌 for your own choice). "Nothing was left out." when it is empty.

Each folder you excluded from the scan is listed with "Excluded from this scan: not read, so nothing in it is compared, moved or removed", or with "Excluded from this scan (not found when the scan started)" when it wasn't there. The item that holds one is never moved. Nothing is removed in a folder that holds one, empty folders included, unless you chose that folder to scan: a game or program there may not be recognised, as its files may sit in the part that wasn't read. A folder you tick inside an excluded one is scanned, but for the same reason nothing in it is moved or removed, and its empty folders are not listed.

A name that ends in a dot or a space (such as `a.jpg.`, often made on a Mac, on Linux or by an archive tool) is left out too: Windows drops that dot or space when a program opens the name, so reading it could reach another item (`a.jpg` for `a.jpg.`). Such a file or folder is never compared, moved or removed, nor anything inside it. The item that holds one is never moved, also when the name sits in a folder whose name starts with a dot, which the scan doesn't look into; a folder that holds one is never removed as a whole nor taken for an empty folder. Its reason starts "Name ends in a dot or a space". The folder chooser and the folder lists leave such names out, and a folder typed with one is refused as a scan folder, a destination or a folder not to move. So is a short name (8.3, such as `HOLIDA~1` for `Holiday Photos.`) that leads to such a folder.

A name Windows reserves for a device is left out the same way: `CON`, `PRN`, `AUX`, `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`, and `COM¹`, `COM²`, `COM³`, `LPT¹`, `LPT²`, `LPT³`, in any case, alone or with an extension (`con.txt`, `nul.tar.gz`, `COM1.jpg`). Such names can come from a Mac, Linux or an archive. Windows and PowerShell can take such a name for the device and not the file, so the organizer can't check it. Its reason starts "Its name is one Windows reserves for a device". `COM0`, `LPT0` and names that only start with one of these (`CON1`, `Console.txt`) are ordinary names.

## Names starting with a dot

Folders and files such as `.git`, `.idea`, `.vscode` or `.gitignore` hold the settings and data of tools and programs. They are never scanned, compared, moved or removed, on any drive; a folder that holds one is never removed as a duplicate, because it wasn't fully compared. The intro gives "N folders, N files".

- "Showing the first N of M (folders first). The scan report lists more." when there are more than the page lists.
- The table: **Name**, **Location**, **Type** (folder or file) and **Size**. A folder has the size the scan measured, up to anything that stopped it (such as a link inside); a folder right in a chosen folder is not measured, so it has no size.
- "None found." when there are none.

## Review & move

The heading has **DRY RUN** until a move starts, and not for the results a move was cut off on. The intro: top-level items move into the folder chosen for their category; every folder moves as one unit; categories without a destination stay where they are; a move to another drive copies and checks every file before the original goes to the Recycle Bin. Then a line like the Duplicates one: "↔ Moving and removing duplicates are separate jobs: nothing here removes a copy." with your folders not to move.

**Before moving:**

- **❓ N folders still need review before moving.** with **Review now** (to Needs review).
- **The table**: **Category** (a link to its page), **Items** (items to sort in it), **Will move** (how many of them move with the plan now), **Destination** ("Stays where it is", "No destination yet: stays where it is", or the folder).
- **A card per destination drive**: **Drive** (letter), "X free · Y incoming", and "· about Z short: moving will pause there" when it looks too full (with the 200 MB margin). Incoming counts only what comes from other drives.
- **Final summary of N moves…**: opens the summary. It is greyed out, with the reason next to it, until every question is answered ("Answer the open questions first.") and at least one item will move. Otherwise it says "Choose a destination for at least one category.", also when categories have destinations but every item in them is unticked or already in place.
- **Chosen folders: moved as one group, or sorted item by item**: one row per folder you chose to scan.
  - A group is a chosen folder whose contents belong together, such as a backup, a copy of a flash drive or an old profile: it moves whole, and you choose where under Needs review. The items of the other chosen folders (drives, your user folders, Downloads, libraries, folders of games) are sorted one by one.
  - **Chosen folder**; **How it moves**: **📦 Moved as one group** or **🗂️ Sorted item by item**, "(your choice)" when you switched it; **Why**: the reason, "Profile folders side by side here move together, after you choose where: …", or "⛔ It stays where it is: …"; **Switch**: **Sort item by item** or **Move as one group**, or "always moves as a whole" / "always stays where it is" / "always sorted item by item" when it can't switch.
  - A chosen folder that is one game, program, project or music album moves as one group with no switch: "one music album (has folder.jpg): it moves only as a whole". So does a chosen folder right inside a folder of games: "one game (a folder right inside 'Games', kept whole like a game): it moves only as a whole". A chosen folder inside one, such as a disc folder (CD 2) of a music album, is a group that stays where it is: "inside the music album (music in 3 disc folders) at …: it stays where it is; it is still searched for duplicates".
- **Folders not to move**: the same block as on [the first screen](#the-first-screen-what-to-scan).
- **⚠** a note, when a move to another drive was cut off (a crash, or the window closed): what is where. The page also shows it once as a notice.
  - When a drive of that move is not connected now (an external drive, say), the note says so, and the organizer keeps the move's record until you connect that drive and start the organizer again. Meanwhile no other move to another drive starts: its row says why.
  - **Forget this move**, by that note, drops the record once you confirm; it touches no file on any drive, and the log keeps what the record said. If the drive was connected again meanwhile, the note says what is where instead (or that the record could not be read just now), and nothing is forgotten.
  - When the record can't be read (another program holds it), the note says so, and no move to another drive starts until it can be read. A damaged record (after a power cut, say), or a missing one, is mended from the whole copy the organizer keeps beside it while it writes, when there is one; while that copy can't be read or put in the record's place, the note says so, and moves to another drive wait for it too. Otherwise a damaged record is set aside in `Data` and kept, and the note says to look in the folder the move went to for an item whose name starts with `.organizer-moving-`: that is what was copied. Check that its original is still where it was before you delete it.

**Final summary: move N items?**

- "Nothing has moved yet. N other items stay where they are. Folders move as one unit. A log and a CSV of every decision are saved in the Reports folder."
- "⚠ A destination drive looks too full. Moving will pause there and ask you, instead of skipping."
- "N items go to another drive: every file is copied and the copy is read back and checked (size and SHA-256) before the original goes to the Recycle Bin. …"
- the list: from → to, the size, and "· another drive".
- **Back** leaves everything as it is; **Confirm: move now** starts.

**While moving:**

- **Moving… N of M** (or **⏸ Moving is paused**), a bar, and the item in progress.
- **N moved · N copied, the original kept · N left alone**: moved; copied to the destination and checked, while the original stays where it was; and not moved.
- **To another drive:** what the move does now, with its own bar (the bytes copied plus the bytes checked):
  - "Listing its files" (· N files so far), "Checking the free space", "Copying, then reading each copy back to check it", "Checking that the original did not change", "Putting the checked copy in place", "Sending the original to the Recycle Bin";
  - "· file N of M · X of Y copied, Z checked".
- **⏹ Stop moving (rest stays)**: stops moving; what has moved stays moved, and the rest stays where it is. **⏸ Pause**.
- When you paused it: "You paused moving. Nothing is half done: …", then **⏹ Stop moving (rest stays)**, **⏭ Skip this item** and **▶ Resume**.
- When a destination drive is too full: "Drive … is too full. “…” needs X (including a safety margin) but only Y is free — Z short. Free up space … and press Retry, or decide what to do with this item." with **⏹ Stop moving (rest stays)**, **⏭ Skip this item** and **↻ Retry**.
- The list of folders not to move can't change until moving ends.

**After moving:** **Moving finished.** (also after **⏹ Stop moving**), where the report, the decisions CSV and the log are, the report's lines, and **↻ Scan again**.

## Testing data and saved scans

On the results, these are at the bottom of the list on the left. On the first screen and during a scan, a bar at the bottom of the page shows **For testers:** with **🧪 Collect testing data**, **📂 Show zip** and **📂 Show copy**, once there is something to send: a log of an earlier run, a scan, a warning or an error (also an error on the page).

- **🧪 Collect testing data** (**🧪 Collecting…** while it works): packs the logs of this and earlier runs, the settings and any scan results into one zip, with folder and file names coded. Its dialog says what goes in and what is hidden, that the key is saved next to the zip and must not be sent, and that a verified copy is saved in your Downloads folder, in **File Organizer testing data**. **Cancel** or **🧪 Collect**.
  - Notices: "🧪 Testing data saved: … Send this zip; keep the key next to it." and "🧪 Verified copy in …", or in red "No copy was made in the Downloads folder: …" with the reason.
  - **📂 Show zip** opens the zip's folder; **📂 Show copy** opens the verified copy's folder.
  - The lines under them give where the zip is and the key's name, and the copy's folder, files and SHA-256.
  - How to send it is in the [testers' guide](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#4-collect-the-testing-data-and-send-it).
- **💾 Save scan** (**💾 Saving…**), greyed out until a scan report exists: copies the scan report, the CSV of every duplicate, the logs, the settings and the saved results into a folder of their own under `Reports\Baselines`, to compare later. Nothing is overwritten. The notice says "💾 Saved N files (X) in …", and the line under it "Saved in …"; before that, the line shows the scan report's path ("Report: …").
- **📂 Open folder**: opens the saved scan's folder, or the Reports folder, in File Explorer.

## Quit, and when the organizer stops

**Quit** asks first. The dialog says what happens to the work under way:

- nothing running: "Close the organizer? Nothing else will be changed.";
- a scan: it stops there; what it checked is saved, and **▶ Continue unfinished scan** goes on next time;
- a move: moving stops; the item under way stays where it was, and so does the rest; what has moved stays moved. If that item was being copied to another drive, its original is not touched, and the next start says where the part copied so far is. The log and the report list what was done;
- a removal: nothing more goes to the Recycle Bin, and the rest stays where it is. The log and the report list what was done.

**Also remove the organizer from this PC** (off): ticked, Quit deletes the organizer's folder permanently, not to the Recycle Bin, so it can't be undone; the amber text under it names the folder.

- Only the organizer's own files go: "These items are not the organizer’s own and stay, so the folder stays too: …" lists anything else in it.
- It can be ticked once a verified copy of the testing data exists, or after you tick **I don’t need the testing data (it is deleted with the organizer)**. Otherwise "Removing the organizer is not offered now: …" with the reason, such as:
  - a scan, a move or a removal runs, or a move to another drive was cut off (on a drive that is not connected now, the reason names it and points to **Forget this move**);
  - the folder is in OneDrive, is a whole drive, is (or holds) a user or Windows folder, has a link on its way, or is a git checkout;
  - a newer testing zip than the copied one is in `Reports\Testing data`.
- The button then reads **Quit and remove**.

**Cancel** leaves it running. If the removal fails at the last check: "The organizer was not removed and is still open: …". After Quit, the page shows "The organizer is closed. You can close this tab." (or "… and is being removed from this PC. …").

**It also stops by itself:**

- 15 seconds after you closed the page, if no request followed (while a Visual compare tab is open, it waits for that tab too). A scan that runs stops then too: its progress is saved, and **Continue unfinished scan** goes on from there;
- after five minutes without any sign of the page; time the PC was asleep doesn't count, and neither does the time a scan runs. A browser tab can sleep or freeze during a long scan, so the scan goes on, and the page has five minutes after the scan ends (or is paused);
- never while it is moving or removing files, or while a move is paused, even when you closed the page. The five minutes count from when that ends.

Then, and after you closed its terminal window, an open page says: "The organizer is no longer running (its window was closed, or it stopped by itself after a while with no sign of this page). You can close this tab. To go on, start it again with Start File Organizer."

## The organizer's own messages

Many texts on the page come from the organizer: why a copy is locked, notes, keep reasons and category reasons. The page shows them in full next to the item. The common ones:

### Lock reasons

A 🔒 copy can't be ticked; it stays where it is. The common kinds of reason:

- "named '…', which is never removed" or "inside '…', which is never removed": a name in `NeverRemoveNames`;
- "… a protected Windows name: never removed": Windows, Program Files, AppData and the like;
- "on a boot or recovery partition: never removed";
- "a Windows user folder (or holds one): never removed as a whole": your profile folder and its Desktop, Documents, Downloads, Music, Pictures and Videos; the same for every other account in this Windows' Users folder (Public and Default too); or a folder that holds one, such as Users itself. A Users folder copied to another drive is an ordinary folder. The files inside can still be removed as duplicates;
- "inside a running program or installed app (…): never removed", or "holds a running program or installed app (…)";
- "inside the … at …: only the whole … can be removed": inside a game, program, project, photo set or music album;
- "inside …, which holds …, a folder you excluded from the scan: a game or program there may not be recognised, so nothing in it is removed" for an item in such a folder (the folder itself says "holds …, which you excluded from the scan, so this folder was not fully compared", below), or "inside …, which you excluded from the scan: …" for a folder you ticked inside an excluded one;
- "in the … sync root '…': never moved or removed, because … would sync the change to the cloud and to your other devices", or "holds the … sync root '…': …" for a folder that holds one. It names OneDrive or another provider, or says "a cloud sync root" and "the cloud provider";
- a folder that wasn't fully compared, so it is never removed as a whole: "holds '…' (…), which is never removed", "holds a folder named '…' (…), and nothing in a folder with that name is removed", "holds a folder you chose to scan on its own in …, so this folder was not fully compared", "holds …, which you excluded from the scan, so this folder was not fully compared", or "holds …, so this folder was not fully compared" (a name starting with a dot, a link or junction, an online-only item, a name ending in a dot or a space, or a name Windows reserves for a device);
- "a name in '…' ends in a dot or a space, which Windows drops, so the scan that found this row could have read another item in its place: the row cannot be trusted, and nothing in it is removed. Scan again", or "a name in '…' is one Windows reserves for a device, so the organizer can't check it: the row cannot be trusted, and nothing in it is removed. Scan again": every copy of a row from results saved before such names were left out, when the row holds one (see the end of this section);
- "ALIAS: '…' and '…' are the same item on disk (…)", or "ALIAS: '…' is really inside '…' (…)": two paths lead to the same place, through a link, a junction or a `subst` drive;
- "not a duplicate folder: N of its M files are not in the other folder. …": a folder only partly inside another; tick the duplicate files under its row instead.
- "Changed by the last removal: scan again to compare this row again": every copy of a row that a removal changed (see [Removing: the Final summary, and after](#removing-the-final-summary-and-after)); a new scan compares it again.

When moving or removing, the organizer checks each item on the disk again. It can then still leave an item alone, with "kept in sync by a cloud provider: …", "online-only (not stored on this PC): never opened, moved or removed, so nothing is downloaded" or "inside '…', which a cloud provider keeps in sync: …". The log and the report say so. Results saved before names ending in a dot or a space and names Windows reserves for a device were left out can still hold one: such a row is locked (every copy 🔒 with the reason above, nothing in it ticked); such an item or empty folder is left alone, and such a photo is not shown or opened. Scan again to get results without them. A scan paused before then starts again from the beginning when you continue it (files already checked are not read again).

### Notes (⚠)

A note marks a copy you can still tick by hand, but that is never ticked for you (tier Review):

- "personal papers? ('…' in the path): review by hand, not ticked for you": a name like passport, taxes or resume in the path; "personal papers inside? (…): review by hand, not ticked for you" when a file in the folder has such a name;
- "project, game or program internals ('…'): review by hand, not ticked for you": `bin`, `saves`, `src`, `node_modules` and the like;
- "the same file is in this folder as '…' too, and a program may need each by its name: review by hand, not ticked for you" ("the same folder …" in a row of folders): another copy of the row is in the same folder under another name, and both paths score the same, as a game's save slots or numbered autosaves, or files a program looks for by name. A copy whose name is marked as a copy (`- Copy`, `(2)`) is ticked as before, and copies of one book (a zip and its plain copy) are not side by side in this sense;
- "the kept copy is in the … sync root, so this copy is not ticked for you: …" (or "the kept copy holds the … sync root, …"): the copy that stays is in OneDrive (or the like), which can make it online-only or delete it from another device.

### Keep reasons

After "· keep": why that copy stays.

- "cannot be removed anyway: …": it is locked;
- "in a folder you keep in place (…); the other copy is not";
- "part of a project, game or program; the other copy is loose";
- "better described by its name or drive (score N against M)": its path scores higher (a year, an event, a descriptive name, a preferred drive); with "; the other copy's path holds '…', a name for an old copy or a backup" when a folder in the other copy's path is named like one (`Saves old`, `old_saves`, `Backup 2`, `Старі сейви`: a word such as old, backup or archive, also inside a longer name, setting `OldCopyWords`) and none in this copy's path is;
- "the zipped copy: the same book, smaller, and the copies are otherwise equal";
- "closer to the top of its drive", "newer copy", "shorter path": the next rules, in that order, when the scores are the same (closer to the top: fewer folders in its path as the scan saw it, so a copy on a drive letter made with subst, or mapped to a network folder, counts from that letter, and a copy on a network share reached as `\\server\share\…` counts three folders deeper than the same folders at the top of a drive);
- "TIE: names score the same; …": a tie, decided by the rule that follows;
- "the only copy left to keep";
- for two folders: "holds every file of '…'" (the bigger folder stays; "holds every file of '…' that the scan read" when the scan didn't read all of the other folder, which is then locked with one of the reasons above), "only part of this folder is in the other one, so neither folder is removed; its duplicate files are listed under it", and "folders stay; the keeper is chosen for each duplicate file under it" (a pair).

### Category reasons

Under **Detected** and **Best guess and reasons**: what the score is made of.

- For a folder, mostly the share of its size by file type, such as "pictures files (85% of size)" or "audio files (60% of size)".
- Signs of a game or program, such as "Steam or GOG files (steam_api, goggame)", "Unity data folder", "Unreal Engine files", "(large) asset archives (P of size)", "game images/ROMs (P)", "has an uninstaller", "installer (setup.exe or .msi)", "mostly exe/dll files (P of files)" or "many exe/dll files (P of files)", "small program files", "very large (X) with a program", "modest size (X)", "holds N game(s) (P of size)" or "holds N program(s) (P of size)".
- "album art" (pictures that go with music).
- For a single file: "file type .…"; for a disk image, such as "disk image (.iso): a program's installer or a game"; for a zip, "zip named like a … (before .zip)" or "zip that holds only book files" / "zip that holds one document".
- "empty folder"; "no file type stands out" and "none of the above" score 0.

## The scan report

**📄 Scan report** opens it in a new tab. It is an HTML file in the Reports folder, with a CSV of every duplicate next to it.

- **The top**: when it was made, what was scanned, how many files and folders, and the time per step (pauses not counted).
- **Summary by category**: **Files found**, **Size of files**, **Items to sort (top level)**, **Size of these items**, **Rows in the duplicates list**, **Extra copies (a folder counts as one)** and **Space to free (up to)**. Its key, under the table, says what each counts. The last three are the page's numbers: the rows add up to the Duplicates count, the extra copies are the Categories list's numbers, and the space adds up to "up to … to free". A ☁ line gives the space in rows whose copies are all in cloud sync roots.
- **Where files were found, by category**: the items Review & move sorts, biggest first, by drive. A chosen folder that moves as one (a game, a program, a project, or a folder of its own) is one row, with how many items it holds, and profile folders side by side on a drive are one row too. **Size** is what the scan read. From 1 MB, a note such as "+ 3.5 MB not scanned (names starting with a dot)" gives what else an item holds: names starting with a dot, Windows' own system files in a copied Windows, files such as Thumbs.db, or other files the scan does not read. A move takes them along, so the page shows the item's size with them.
- **Duplicates by category**: one row per match, with its relation, its coverage both ways, what it frees, which copy stays and why, and its tier (A sure, B a tie, R review by hand). Every copy is also listed in the CSV next to the report.
- **Matches between different games, programs, projects, photo sets and music albums**, **Empty folders** and **Not scanned or skipped**: as on the page. **Names starting with a dot (skipped)**: biggest first, then the folders with no size.
