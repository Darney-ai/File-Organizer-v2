# Testing the File Organizer

This guide is for friends who test the File Organizer: how to download and start it, what to scan, and how to send the testing data. What the organizer is, how it works and what it promises is in the [README](README.md).

You got this link from a friend who is building it. Thank you for testing it. No programming, installation or setting changes are needed.

**This is test version 2.0-beta.22.** What is new in it is [at the end of this page](#8-new-in-this-version).

**The short version**

1. Download it: **Code** → **Download ZIP** on the [repository's page](https://github.com/Darney-ai/File-Organizer-v2) (not GitHub Desktop, not git).
2. Extract it: right-click the ZIP archive → **Extract All…** → **Extract**.
3. Start it: double-click **Start File Organizer** in the extracted folder.
4. Choose the drives or folders you'd like to scan (**📁 Choose folders or drives…**), then press **Start scan**. Pick places where copies pile up, such as Downloads: a small folder may find no duplicates. [Section 3](#3-test-it) suggests a few.
5. Press **🧪 Collect testing data** (it appears once there is something to send, such as that scan), then send the ZIP archive it creates to the friend who sent you this link, privately (in a message or an email). Keep the key file; never send it. A verified copy of both is also saved in your Downloads folder, in **File Organizer testing data**.

For the test, scanning is enough. You don't need to move or remove anything.

---

## 1. Before you start

- **What the organizer promises** is in the README, under [What it promises](README.md#what-it-promises). In short: a scan only reads, nothing changes until you confirm, and what you remove goes to the Recycle Bin.
- **A Windows PC, preferably your own.** A work or school PC managed by an IT department may block it. The organizer runs only on Windows, not on a Mac or Linux.
- **A web browser.**
- **Nothing to install:** it runs on Windows PowerShell 5.1, which comes with Windows.
- **Leave a drive that streams files from the cloud out of the test,** such as Google Drive for desktop: it may download files as they are read. Files that OneDrive keeps online only are never opened.

## 2. Download it and start it

1. Open [github.com/Darney-ai/File-Organizer-v2](https://github.com/Darney-ai/File-Organizer-v2). Press the green **Code** button, then **Download ZIP**. If the browser warns about the download, choose **Keep**.
   - **Use Download ZIP only.** Cloning (with git or GitHub Desktop) may not work with this repository.
2. Right-click `File-Organizer-v2-main.zip` (usually in Downloads), choose **Extract All…**, and press **Extract**.
   - **Don't run it from inside the ZIP archive.** Windows would extract only that one file, and the organizer needs all of them.
3. Open the extracted folder `File-Organizer-v2-main` (usually also the folder of the same name inside it) until you see **Start File Organizer** (type: Windows Batch File).
4. Double-click **Start File Organizer** (not `Organize-Files.ps1`, which opens in a text editor instead of running).
5. A terminal window opens and shows the organizer's output; its last lines name the version and the page's address. **Keep it open while you test.**
6. The organizer's page opens in your browser. If it doesn't, copy the address after `Organizer page:` from the terminal window into your browser.

**Keep the extracted folder intact:** don't move single files out of it. When extracted, it holds only the organizer, its README and the user guide (this testers' guide is on GitHub only); as it runs, the organizer adds its settings file and the folders `Data` and `Reports`.

### What Windows may show

The files come from the internet, so Windows may ask before it runs them. What you see depends on your Windows version and settings:

- **"Windows protected your PC"** (Microsoft Defender SmartScreen): press **More info**, then **Run anyway**.
- **"Open File - Security Warning"** with "The publisher could not be verified": press **Run**.
- **Windows blocks it with no option to run it.** Delete the extracted folder. In the downloaded ZIP archive's **Properties**, tick **Unblock** and press **OK**. Then extract it again with **Extract All…** and start it from the new folder. If it is still blocked, tell your friend.
- **Windows asks again at every start.** In the **Properties** of **Start File Organizer**, tick **Unblock** and press **OK**. This changes only that file.
- **Never turn off a Windows protection to make it run.**
- **You don't need to change the PowerShell execution policy.** Start File Organizer bypasses it for this one run only; nothing changes permanently. A work or school PC can be the exception: when Group Policy sets the policy, the launcher can't bypass it. If the window says the script "is not digitally signed", delete the extracted folder, tick **Unblock** in the downloaded ZIP's **Properties**, and extract it again: that helps when the policy is RemoteSigned. If it still says so (AllSigned), or says that running scripts is disabled, the organizer can't run on that PC.

## 3. Test it

1. On the first screen, press **📁 Choose folders or drives…**, tick the drives or folders you'd like to scan, and press **OK**. You can tick several: they are scanned together and compared with each other.
   - **Choose places where copies pile up.** Duplicates show up only where there are copies, so a small folder may find none.
   - **Your Desktop or Documents may be in OneDrive.** On Windows 11 this is common: their path then contains "OneDrive". The organizer compares the files there and lists the duplicates, but never moves or removes anything in OneDrive ([What it promises](README.md#what-it-promises)).
   - **Each of these tests something different.** Try one or more, one scan at a time:
     - your **Downloads** folder, or a folder of photos;
     - your **Desktop** and **Documents**, also when they are in OneDrive;
     - a whole **second drive or external drive** (not a drive that streams files from the cloud, such as Google Drive);
     - an **old backup together with the folder it came from** (tick both);
     - a folder with **zipped books**, such as `Story.fb2.zip`, or a ZIP archive with only book files in it;
     - the whole **Windows drive** (usually C:). Windows, Program Files, AppData and the other system folders are left out by themselves, and a line under the list says so.
   - **A scan only reads,** so a bigger choice changes nothing on your disk; it only takes longer. A whole drive can take a long time: you can pause or stop it at any time (step 2).
2. Press **Start scan**. The page shows the scan's four steps and the time each one took. **⏸ Pause** and **Stop scan** work at any time; stopping changes nothing on disk. While the scan runs, **Prevent sleep** (top right) keeps the PC from going to sleep when idle. It turns off when the scan ends, or when you turn it off.
3. When the scan finishes, look through the results:
   - **Duplicates**: groups of identical files (confirmed by SHA-256), with one copy suggested to keep. A ZIP archive that holds just one book you also have unzipped shows in that book's group, marked **ZIPPED**. As with other duplicates, the copy in the better place is suggested to keep; when both are equally good, the archive is kept, because it takes less space.
     - A group whose copies are all in OneDrive (or another synced folder) is listed with a line under it that says where to delete the extra copies. Its space is shown apart, under the total, and not counted in "up to … to free".
     - Choose **Pictures** in the Category filter and press **🖼 Visual compare**: a new tab shows every copy of each group of identical photos as a picture, with KEEP, REMOVE or 🔒 on it. Click a picture to see it large; try **📂 Show in folder** and **🖼 Open in photo app**. Ticking there ticks the same copy on the Duplicates page. A folder of photos that is the same as another, or inside another, is one line there: press **▸ Show the photos** to see them. Tell us if a picture is shown turned the wrong way, or as **No preview** for a JPEG, PNG, GIF, BMP or TIFF photo that Windows' Photos app shows (HEIC, WebP and RAW photos always show No preview for now).
   - **Categories**: what was found, sorted into Movies, Music, Pictures and so on. Zipped books count as Books.
   - **Not touched**: what the organizer leaves alone, and why.

   You don't need to move or remove anything. Every move or remove button shows a list and a confirm button first; **Back** or **Cancel** there leaves everything as it is.

## 4. Collect the testing data and send it

You can do this at any time once there is something to send: during a scan, after one, or after something went wrong. A run where something went wrong is the most useful one to send. Collecting once after several scans is enough: the archive holds the report and the list of duplicates of every scan in your recent sessions.

1. Press **🧪 Collect testing data**. On the first screen and during a scan, it is in the bar at the bottom of the page, next to "For testers:". That bar appears once there is something to send: from your first scan on, also after a restart, but not on a very first start before any scan. On the results screen, the button is always in the list on the left. The line under the button says what it packs.
2. A dialog explains what is packed, and that a verified copy of the archive and the key is also saved in your Downloads folder. Press **🧪 Collect**.
3. Press **📂 Show copy**. File Explorer opens the folder `File Organizer testing data` in your Downloads folder, with two new files:
   - `Testing-data-<date>-<time>.zip`: **send this file** to the friend who sent you this link, privately (in a message or an email). Never put it in a public place, such as a public chat or a comment on GitHub.
   - `Testing-data-<date>-<time> - KEY, keep it, do not send.txt`: **keep this file and never send it.** It maps the codes in the archive back to your real names. Keep it until your friend has looked at your results: they may ask what a code such as `N12` stands for, and you decide what to tell them.

   The originals are in the organizer's own folder, under `Reports\Testing data`: **📂 Show zip** opens them. The copy counts only after the organizer has read it back and compared its SHA-256 with the original's. If the page says that no copy was made in the Downloads folder, send the archive that **📂 Show zip** opens.

**If a cloud service such as OneDrive or Dropbox keeps your Downloads folder in sync,** it uploads the copy, the key with your real names included, to your own account there.

The page tells you when your Downloads folder is inside OneDrive; for another service, it says nothing.

When you send the archive, a few words help:

- what you scanned, for example "Downloads and an external drive, about 40,000 files";
- anything confusing: a button, a word or a screen you didn't understand;
- anything that looks wrong: a wrong category, or a copy suggested for removal that you would keep;
- how long it took, and anything that felt slow;
- any red message or anything that stopped, and what you pressed just before, and anything that made you worry about your files.

**Screenshots show your real folder and file names.** Only the archive hides them. If you send a screenshot, blur those names first, or describe the problem in words instead.

<details>
<summary>What is in the archive, and what is hidden</summary>

- **In the archive:**
  - the logs of the organizer's ten most recent sessions, and the report and the list of duplicates of every scan in them;
  - the saved results of the last scan, and the folders chosen and excluded for it;
  - the saved state of an unfinished scan;
  - your **Folders not to move** list, with its exceptions;
  - the lists of what was removed, moved or exported in the sessions whose logs it holds, and the record of a move to another drive that is under way or was cut off;
  - its settings;
  - facts about your computer: the Windows, PowerShell and .NET versions, language and time zone, processor and memory, the drives involved (type, model, bus, media type such as SSD, size and free space), and your browser and window size.
- **Hidden:**
  - every folder and file name is replaced by a code such as `N12`, and the same name always gets the same code. This holds everywhere in the archive, including the organizer's own messages and its older logs;
  - your Windows user name becomes `USER`, and your computer name becomes `COMPUTER`;
  - drive labels and drive serial numbers are hidden too.
- **Still readable:** common Windows folder names (Desktop, Downloads, Program Files…), names a camera or phone makes up (such as IMG_1234), sizes, dates, counts and the organizer's own messages. A short name of yours can also be seen where it sits inside one of the organizer's own words, such as "Ann" inside "Scanned".
- **Left out:** the hash cache, the list of every file the organizer has read; and a scan report made by an older test version, because not every name in it can be coded (its list of duplicates is included).
- **Check it yourself:** you can open the archive before you send it. The `README.txt` inside lists every file and what it holds.

</details>

## 5. Stop it

- Press **Quit** at the top right of the page, then **Quit** in the dialog. The page says "The organizer is closed. You can close this tab.", and the terminal window closes.
- The Quit dialog also has a box, off by default: **Also remove the organizer from this PC** ([section 7](#7-a-new-test-version-and-removing-it)). Leave it off while you are still testing.
- If you close the terminal window instead, the organizer stops at once. Within about 20 seconds the page says "The organizer is no longer running".
- Closing the browser tab also works. The organizer stops by itself about 15 seconds later, or after 5 minutes if the browser closed without telling it (counted from the end of a scan, a move or a removal that was running).
- While it is moving or removing files, it doesn't stop by itself. It waits until that is finished, or until you press **Quit**.
- If you close it during a scan, the scan's progress is saved. Next time, press **▶ Continue unfinished scan**.

## 6. If something goes wrong

- **The page doesn't open.** Copy the address after `Organizer page:` from the terminal window into your browser.
- **The page says the organizer is closed or no longer running, or it stops answering.** The organizer has stopped. Start it again with **Start File Organizer**, and use the page it opens. Each start gets a new address, so an old tab doesn't work.
- **Microsoft Defender or another antivirus blocks or removes Start File Organizer.** Don't turn the protection off. Tell the friend who sent you this link.
- **The window says "Organize-Files.ps1 is not next to this file".** You started it from inside the ZIP archive, without extracting it. Close the window, extract the ZIP with **Extract All…**, and start it from the extracted folder.
- **The terminal window shows "Organizer file missing" in red.** Some files were not extracted. Extract the ZIP archive again with **Extract All…**, and start it from the extracted folder.
- **The terminal window shows "File Organizer did not start: the organizer's own folder … cannot be written to" in red.** The organizer keeps its settings, logs and results in its own folder, so it needs a folder it can write to; one in Program Files, for example, is not. Extract the ZIP archive again to a folder you can write to, such as Downloads, and start it from there.
- **The page says "No copy was made in the Downloads folder".** The reason follows in the same line. The archive and the key in the organizer's folder are complete: press **📂 Show zip** and send that archive, and mention the reason when you send it.
- **The terminal window shows "This copy of the File Organizer was marked for removal and does not start." in red.** This is what is left of a copy you removed with **Quit** (section 7). Delete the folder. To use the organizer again, download it again.
- **A warning says "Real-path lookup is not available".** While this warning shows, the organizer moves and removes nothing. Scanning and collecting the testing data still work. Restart it once. If the warning stays, collect the testing data and send it to your friend.
- **A red ⛔ error about the settings file, or a note that results were "saved by an older version".** Neither should happen in a new folder. For the settings: close the terminal window, delete the file `Organize-Files.settings.json` from the organizer's folder, and start the organizer again; it writes a fresh settings file. For older results: choose your folder and scan again.

## 7. A new test version, and removing it

- **When there is a new test version,** first collect and send the testing data from the old one. Then download the new version and extract it to a new folder, as in section 2.
- **To remove the organizer,** press **Quit**, tick **Also remove the organizer from this PC**, and press **Quit and remove**. There is nothing to uninstall.
  - This deletes the organizer's folder permanently, not to the Recycle Bin, so it can't be undone. An outer folder of the same name goes too, if nothing else is in it (Extract All makes one). The ZIP archive you downloaded (`File-Organizer-v2-main.zip`, usually in your Downloads folder) is not touched: delete it yourself.
  - The box can be ticked once a verified copy of your testing data is in your Downloads folder (section 4), or after you tick **I don't need the testing data (it is deleted with the organizer)**. It is not offered while a scan, a move or a removal is running, or when a move to another drive was cut off; the dialog says why.
  - It is not offered when the organizer's folder is in OneDrive: delete that folder by hand.
  - Only the organizer's own files go: the files that came in the ZIP archive, its settings, and the files it wrote in `Data` and `Reports`. Anything else in its folder stays, and so does the folder; the dialog lists those items before you quit.
  - The removal starts once the organizer has closed. If another program has one of its files open (an open File Explorer window, a backup program, a virus scanner, or a Command Prompt or PowerShell window whose current folder is in the organizer's folder), a message box names what is left: close that program and delete the folder yourself.
- **Or remove it by hand:** press **Quit**, then delete its folder and the ZIP archive you downloaded.
- **The copy of the testing data stays** in your Downloads folder, in `File Organizer testing data`. Delete it yourself once your friend has looked at your results. If no copy was made, copy the archive and the key out of the organizer's folder `Reports\Testing data` before you remove the organizer.
- **Deleting the folder and `File Organizer testing data` removes everything the organizer made.** Windows itself keeps small traces of any program that ran: your browser's history of the page's address and of the download, PowerShell's own log and start-up cache, and Windows' own record of programs that ran. None of them holds the names of your files.
- **If you moved or removed anything,** those items are in the Windows Recycle Bin. A folder named `_to_delete` may also be on a drive. Delete these yourself when you no longer need them.

## 8. New in this version

**2.0-beta.22:**

- **Save slots and files a program needs by name are no longer ticked.** When the same file is in one folder twice under two names, such as save slots, numbered autosaves or files a program looks for by name, neither copy is ticked for you any more. The copy goes to **Review** (tier R) instead of **Tie** or **Sure**, with the note "the same file is in this folder as 'slot1.sav' too, and a program may need each by its name: review by hand, not ticked for you". Two identical folders side by side in one folder are treated the same way. A copy whose name is marked as a copy, such as `- Copy` or `(2)`, is compared as before. **Tick all** and the red button leave such a copy alone, so they free no space there. To free it, tick the copy you don't need yourself on **Duplicates** (pictures also in **🖼 Visual compare**, where **Keep this one** ticks the other copies).
- **Folders in a folder of games stay whole.** Every folder right inside a folder of games (`Games`, `GOG Games`, `steamapps\common` and the others in the setting `GameLibraryNames`) is now one game, whatever its name or what it holds: saves, screenshots, a game's archives or mods. Its files are no longer compared one by one or sorted to Pictures or Music. It goes to Games for sure, at 100, and when one of its files has a copy elsewhere, that copy is the one ticked. A folder that holds several games, or no file at all, is not one. Chosen to scan on its own, it moves only as a whole. If you keep other things in a folder named `Games` (or `Ігри`, `Игры`), such as photos or papers, take that name out of the setting `GameLibraryNames` in `Organize-Files.settings.json`; otherwise each folder right inside it is kept whole like a game.
- **A copy in an "old" or "backup" folder loses.** A folder whose name says it holds an old copy or a backup, also inside a longer name (`Saves old`, `old_saves`, `Backup 2`, `Старі сейви`), now scores as low as `New folder`. The copy outside it stays, even when the one inside is newer or closer to the top of its drive. Only whole words count, so `Golden` and `Holder` don't; the words are in English, Ukrainian and Russian (setting `OldCopyWords`). Only folder names count, not a file's own name. The keep reason names the folder: "the other copy's path holds 'Backup 2', a name for an old copy or a backup". A place name or a title with such a word counts too, such as `Old Town 2015` or `Family archive`: a copy there loses to one in an otherwise equal place, so it is the one offered for removal. The other copy always stays, so the file itself is kept.
- **Read errors in plain words.** When a file or folder can't be read, moved or removed, the log, the reports, the CSV files and the page now say why in their own words. The words are chosen by Windows' error code, so they read the same on a PC in any language, for example:
  - "in use by another program, which does not let others open it (sharing violation)"
  - "not found: moved, renamed or deleted in the meantime"
  - "access denied by Windows: this account may not open it, it is read-only, or another program holds it"
  - "blocked as a threat by Windows Security or another antivirus", with where to look

  The log adds Windows' own message after the words ("System message: …"), and an error with no known code keeps Windows' message. Each entry in the log and the reports now stays on one line, also when Windows' message holds a line break.
- **The scan report's sizes add up.** An item's **Size** in the scan report is now what the scan read, so a drive's items add up to its **Size of files**. What else an item holds shows as a note from 1 MB, such as "+ 3.5 MB not scanned (names starting with a dot)": names starting with a dot, Windows' own system files in a copied Windows, files such as Thumbs.db, or other files the scan doesn't read. A move takes them along, so **Review & move** still shows an item's size with them. Each drive's line adds "+ … not scanned" too.
  - **Names starting with a dot** lists the biggest first. A folder there has the size the scan measured; a folder right in a folder you chose to scan isn't measured, so it has no size.
  - Results and unfinished scans of earlier versions load, and their notes call everything the scan didn't read "other files the scan does not read". 2.0-beta.21 loads results and continues unfinished scans saved by this version.
- **The scan report lists what Review & move sorts.** **Where files were found** and the summary's **Items to sort** now count the items **Review & move** sorts, in the categories it gives them. A chosen folder that moves as one (a game, a program, a project, or a folder of its own) is one row with how many items it holds, such as "one game, moved as a whole: 5 items in it", instead of its parts one by one. Profile folders side by side on a drive are one row too. A new summary column, **Size of these items**, gives what the scan read in each category's items, so a game's size shows in the Games row.
- **Step times add up.** The steps' times and the total are whole seconds, rounded down, so no step shows more time than the whole scan. The report's header gives the scan time to the second ("scan time 00:04:29"). The log's "Scan finished in …" counts the whole scan, also one resumed with **Continue unfinished scan**.
- **Keeping the folder inside.** In a row "“A” is fully inside “B”", only A can be removed. The user guide now says how to keep A instead: move B's extra files into A in File Explorer, into the same subfolders, and scan again. The row then turns around and offers B for removal.

**2.0-beta.21:**

- **Folders can be left out of a scan.** In the folder chooser, open a ticked drive or folder and untick a folder in it: it is excluded from the scan. The scan doesn't read it at all, so nothing in it is compared, moved or removed, however big it is. Tick it again to include it.
  - The chooser works as a tree: what is in a ticked folder is ticked with it, a box with a dash is partly ticked, and hovering over a box says what a click does. A folder ticked inside an excluded one is scanned as a folder of its own, but nothing in it is moved or removed: a game or program in the excluded folder above it can't be recognised.
  - Under a ticked Windows drive, a **Sort** box on each folder sorts what is in it by category; the rest of that drive is only searched for duplicates, as before.
  - The list of what to scan shows **· N excluded ▾** on such an entry, and so do the chooser's list, the progress line, the question before a scan of Windows, **Continue unfinished scan** and the Duplicates page. **Not touched** lists each excluded folder.
  - The item that holds an excluded folder never moves, the folder that holds one is never removed as a whole, and nothing in it is removed, empty folders included, unless you chose it to scan: a game's files may sit in the part that wasn't read.
  - A category's destination may be in a folder you excluded. A note under its chooser and in **Review & move** then says that the next scan with the same list won't see what is moved there.
  - Results and unfinished scans of earlier versions load with nothing excluded. An earlier version doesn't know the list: its **Scan again** of results made by this one, and its **Continue unfinished scan** of a scan this one started, read the excluded folders too.
- **A folder the scan didn't read fully is never called whole.** A folder that holds something the scan doesn't read (a folder you excluded, a name starting with a dot, a link, an online-only item, a name Windows would change) still makes its Duplicates row with the folder that holds every file it read, locked as before, now in true words: **“A” is inside “B”, as far as the scan read** instead of **fully inside**, **Identical folders, as far as the scan read**, the keep reason **holds every file of '…' that the scan read**, and **… so this folder was not fully compared** on its 🔒. Visual compare and the scan report say the same. What is matched and ticked doesn't change.
- **Exceptions in your folders not to move.** Open a kept folder in the chooser and untick a folder in it: what is in that folder may be moved again (marked **may be moved**). The exceptions are saved in `Data\keep-in-place-except.json`, next to the list, with the list they were made for: an exception counts only while the kept folder it was made in is still the nearest one above it. An earlier version doesn't read that file, so it keeps the whole folder.
- **The chooser opens on the drives.** Choosing folders to scan or not to move opens on **This PC**, with the drives only. It no longer opens on the Desktop, which looked chosen while nothing was. **⬆ Up** from a drive goes back to the drives. The button names the open folder, such as **Tick “Desktop”**, and is greyed out when that folder is included already.
- **Each category page shows its own duplicates.** On top of a category page (Movies, say) come that category's duplicates, with the Duplicates page's tools: most of its filters, **Tick all**, **Untick all**, the totals, **Export** and the red button. The items to sort follow below. A category page counts, exports and removes only the copies of its own category.
- **A size filter.** On **Duplicates** and the category pages, **Smallest** and **Largest** show only the rows between two sizes, in KB, MB or GB (a dot or a comma both work in the number). A row's size is what its tick frees. It holds on the category pages too, and **Tick all**, the totals, the CSV and the removal follow it: ticks in hidden rows stay, but aren't counted or removed. **🖼 Visual compare** opens with the same range.
- **Leave out categories.** Next to the Category filter on **Duplicates**, a **Leave out** button for each category hides its rows, and another click brings them back. Several can be left out at once, such as everything but Pictures and Music. Each row goes by its own category, also under a pair of folders filed under another one. A new scan or a reload brings every category back.
- **After a removal, back to the list.** The box at the end of a removal, and of removing empty folders, now offers **Back to Duplicates** (or to the category page the removal came from) besides **Scan again**. The list is brought up to date with no new scan: what went is no longer in it, a row left with one copy goes, and a folder row the removal changed is locked until the next scan ("Changed by the last removal: scan again to compare this row again"). A reload or a restart shows the same list.
- **Which copy stays when all else is equal.** When nothing else decides and the copies' paths score the same, the copy closer to the top of its drive now stays; the newer copy decides only at the same depth. The keep reason says "closer to the top of its drive". A copy on a network share (`\\server\share\…`) counts three folders deeper than the same folders at the top of a drive.
- **Visual compare removes the ticked copies it shows.** Its red button opens the same Final summary as on **Duplicates**, for exactly the ticked copies of the groups shown, and nothing goes until you confirm there. Ticks in groups the tab doesn't show stay ticked and aren't removed; the summary says how many. After a removal there, the **Duplicates** tab says its list is out of date, and **Show the list as it is now** brings it up to date.
- **A Location opens File Explorer.** Click a row's Location on **Duplicates**, a category page, **Needs review**, **Not touched** or **Names starting with a dot**, or reach it with Tab and press Enter: File Explorer opens in that folder with the file or folder selected, as Windows' "Open file location" does. The path can still be selected and copied: a click opens it only after the time of a double-click, and not when you have selected text in it. When it can't be shown, the notice says why, such as: it was moved or removed since the scan, its drive isn't connected, it is a link or junction or lies behind one, or its path is too long for File Explorer.
- **Dialogs keep the keyboard.** A dialog takes the focus when it opens, **Tab** stays inside it, and the focus goes back to what opened it when it closes. **Escape** now does what the dialog's **Cancel**, **Back** or **Close** does; a box without one (the progress, **Done**) stays open.
- **No silent wait for Windows.** When Windows is slow to list the running programs or describe the drives, the page now says so, such as "Waiting for Windows to list the running programs... 12 s", and the organizer gives up after 2 minutes with a message, where it used to wait in silence.
- **Clearer words in five places.** The **Quit** dialog says what the testing data is and why removing the organizer waits for it. A category page with extra copies but nothing to move says so and shows where they are. **Needs review** says what the score is and when a folder's category is unclear: its best score is under 60, or less than 20 points ahead of the next (the numbers come from the settings). The introduction on **Duplicates** comes in three short paragraphs, and the help on tiers speaks of copies.
- **Visual compare answers as the Duplicates page does.** A request that fails shows the organizer's own words instead of "Request failed (404).", a broken settings file shows the same stop box, and when the organizer no longer answers, the tab says how to go on. The stray text "null" no longer shows in Visual compare or in the removal's progress box.

**2.0-beta.20:**

- **Ready for a friend's first start.** This version is about the first minutes with the organizer on someone else's PC.
  - **One name and a version you can see.** The page, its tab, the console window, the log and the testing data all say "File Organizer", and the page shows the version next to the name. A start that fails says "File Organizer did not start".
  - **A PC that can't run it says why.** On a PC whose security policy limits PowerShell (Constrained Language mode, set by AppLocker, Device Guard or a work or school policy), the window now says so in words, says that nothing was changed and what to do, and stays open. A helper the organizer builds that the PC blocks is named in words too, instead of a raw error.
  - **Started from inside the ZIP,** `Start File Organizer.bat` now says "Extract the whole ZIP first (right-click it, Extract All...), then start Start File Organizer in the extracted folder." and waits for a key.
  - **README and this guide** say what Windows may show at the first start, what to do on a work or school PC whose policy is set for it (Unblock the ZIP helps under RemoteSigned; under AllSigned, or with scripts turned off, the organizer can't run there), and to extract the ZIP outside OneDrive.
- **The console window.** It lists only the settings that differ from the built-in ones, or says "Settings: the built-in defaults." (every setting is still in the log). Its last lines are the version, "Organizer page:" with the page's address, the log file and how to stop. If the browser doesn't open, it says so with the address to open by hand, and the organizer keeps running. A click in the window no longer pauses the organizer: QuickEdit is off while it runs and on again when it ends.
- **A scan is not stopped while the page is out of sight.** Five minutes without a sign of the page (a browser tab asleep in the background, say) no longer stop the organizer while a scan runs, as they already didn't while it moves or removes; they count from when that work ends or is paused. Closing the page still stops a running scan 15 seconds later, with its progress saved, and **Continue unfinished scan** goes on from there; moving and removing are never stopped by it.
- **A warning when the organizer's own folder is in OneDrive.** An amber box at the top says that OneDrive uploads to your account what the organizer keeps there (the list of every scanned file with its hash, the logs, the testing data with its key), that "Quit and remove" isn't offered there, and how to move the folder out. **Got it** hides it until the next start, also after a reload. The organizer remembers that only while it runs, and the browser stores nothing.
- **Removing empty folders writes a decisions CSV,** `Decisions-EmptyFolders-(time).csv` in `Reports`, as removing duplicates does: each folder, what was done or why it was left alone, and how to undo it. The result on the page names it.
- **Clearer hints on the Duplicates page.** With a tier chosen (A, B or R), the hint says that "Tick all" ticks only that tier's copies, while the totals, the CSV and the red button count every ticked copy in the rows shown. Review names its two other cases: a copy in a folder you keep in place, and a copy whose kept copy is in OneDrive or another synced folder. The Drive filter's tooltip says that the copy ticked for removal in such a row can be on another drive.
- **"Needs your choice" is now "Needs review",** with "folders to review" under it in the list on the left, and "N folders still need review before moving." with **Review now** before a move.
- **No "Only look for duplicates" box.** A scan always looks for both what to move and the duplicates, and nothing is moved until you confirm it. Results and unfinished scans for duplicates only from an earlier version are still read as such.
- **Quit and remove:** its last message comes up over other windows, after the cleanup has started. It says "1 item" or "N items", and names a Command Prompt or PowerShell window whose current folder is in the organizer's folder as one thing that can keep an item there.
- **Smaller things:** the browser no longer asks the organizer for an icon; the CSV files use commas, and README and the user guide say how to open them in Excel set to a semicolon (**Data → From Text/CSV**).

**2.0-beta.19:**

- **A name Windows reserves for a device is never opened, moved or removed.** `CON`, `PRN`, `AUX`, `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`, and `COM¹`, `COM²`, `COM³`, `LPT¹`, `LPT²`, `LPT³`, in any case, alone or with an extension (`con.txt`, `nul.tar.gz`, `COM1.jpg`), are names Windows keeps for devices. Such names can come from a Mac, from Linux or from an archive tool. Windows and PowerShell can take such a name for the device and not the file, so a file named so could seem missing, be read as something it isn't, or stop a move half way. Now such a file or folder is left out of the scan with everything inside it, as a name that ends in a dot or a space is since 2.0-beta.15, and is never compared, moved or removed. **⏭️ Not touched** lists it with a reason that starts "Its name is one Windows reserves for a device".
  - The item that holds one is never moved, and a folder that holds one is never removed as a whole nor listed as an empty folder.
  - The folder chooser and the folder lists leave such names out. A folder typed with one is refused as a folder to scan, a destination or a folder not to move, and so is a short name (such as `AUX~1.FOL`) that leads to such a folder.
  - `COM0`, `LPT0` and names that only start with one of these (`CON1`, `Console.txt`) are ordinary names.
- **Scans and results from an earlier version:** a scan paused in an earlier version starts again from the beginning when you continue it; files already checked are not read again. Results saved by an earlier version can still hold such a name. A row of duplicates that holds one is then locked: every copy shows 🔒 with the reason, and nothing in it is ticked or removed; such an item is not moved, such an empty folder is not removed, and such a photo is not shown. Scan again to get results without them.

**2.0-beta.18:**

- **Music albums are units, like games, programs, projects and photo sets.** The same cover in the disc folders of one album (`folder.jpg` in `CD 1`, `CD 2` and `CD 3`, say) was listed as duplicates, with two copies ticked for removal, which would have broken those discs' album art. Now a folder of songs with its cover (`cover.jpg`, `front.jpg`), a `.cue` file or a folder of covers or scans is one music album, and so is a folder whose music sits in disc folders (`CD 1`, `Disc 2`). Nothing inside an album is compared with the rest of it, or moved or removed on its own: its cover, songs, `.cue`, `.log` and playlists go only with the whole album. Two whole copies of an album are still one row, and the whole copy can go; a loose copy of a song or a cover elsewhere is still listed, and that copy can go.
  - The pictures Windows Media Player writes (`folder.jpg`, `AlbumArtSmall.jpg`) make an album only when most of the folder's songs begin with a track number (`01 …`, `1-01 …`): the Player leaves them in any folder it played, a mix or a folder of downloads too.
  - An album holds only music, pictures and an album's small files (`.cue`, `.log`, `.txt`, `.nfo`, playlists, a `.pdf` or `.djvu` booklet), and no folders but its disc folders and folders of covers or scans. So an artist's folder of albums is not one album (each album in it is), and nor is a few songs next to documents or next to photos that weigh more, old floppies (`Disk 1`, `Disk 2`) with a `.mid` among documents, an old game on two CDs with its sounds, or a folder with a link or a folder the scan leaves out.
  - A row of folders with a music album in it is filed under Music, so an album whose scans weigh more than its songs no longer shows in Visual compare.
  - A chosen folder that is one album moves as one group, and a chosen disc folder (`CD 2`) stays where it is, as part of its album. After a restart the album is found again from the disk. A cover or song inside an album ticked in results saved by 2.0-beta.17 is refused when you remove it; scan again to see the albums.

**2.0-beta.17:**

- **One organizer per folder.** Started again from the same folder while it ran (a second double-click on `Start File Organizer.bat`, say), the organizer ran a second time beside the first, and the two shared the saved results, the settings and the record of a move to another drive. Now a second start opens the page of the one that runs, and its new window closes. That is also the way back to the page if you closed it while files were moving. A start through a link to the folder counts as the same folder.
  - If the one that runs is still starting, the new window says its page opens by itself. If it is stopping, the new window waits for it, up to a minute, and then starts. When the new window can't open that page (the one that runs was started as administrator, say), it says why and waits for a key.
  - A closed window or a crash leaves nothing behind: Windows lets go of the lock when the organizer ends.
  - **Quit and remove** removes nothing if the organizer was started again from that folder in the meantime.
- **A cut-off move with a drive that is not connected.** When a crash or a closed window cuts off a move to another drive, a note at the end of **Review & move** says what is where. If the drive the move came from or went to was not connected at the next start (an external drive, say), the note said the original was no longer where it was and might be in the Recycle Bin, and the organizer dropped the move's record, while the original was still whole on that drive. Now the note says the drive is not connected, and the organizer keeps the record until you connect that drive and start it again. Meanwhile no other move to another drive starts, and its row says why. **Forget this move**, by the note, drops the record once you confirm. It touches no file on any drive, and the log keeps what the record said.
- **The record of a move to another drive survives a power cut.** The organizer writes it whole, next to the old one first and then in its place. A damaged or missing record is mended from that whole copy when there is one. Otherwise a damaged record is set aside in `Data` and kept, and the note says to look in the folder the move went to for an item whose name starts with `.organizer-moving-`: that is what was copied. Check that its original is still where it was before you delete it. The testing data takes such a record too, coded like the rest.
- **A moved file keeps its name after a power cut.** On a move to another drive, the organizer now has Windows write the copy's name onto the disk before it sends the original to the Recycle Bin. Before, a power cut just then could leave the copy under its temporary name, or, on a FAT or exFAT drive (as many USB sticks are), under no name at all, while the original was already in the Recycle Bin.

**2.0-beta.16:**

- **Duplicates found so far is for reading only.** While step 4 compared folders, copies could be ticked in **Duplicates found so far** and moved to the Recycle Bin from there. A copy removed there from one of two identical folders broke their match: the final results then never showed those two folders as one, so neither could go whole. Now that list only shows what was found, with no tick boxes and no button to remove. Remove duplicates on **Duplicates** once the scan has finished.
- **Files inside two identical folders are left out of that list.** The final results show two identical folders as one row and list nothing inside them on its own, but **Duplicates found so far** still listed their files one by one. Now it leaves them out. Copies of those files elsewhere are still listed when there are at least two of them.
- Prevent sleep now comes before New scan in the header.

**2.0-beta.15:**

- **A name that ends in a dot or a space is never opened, moved or removed.** Windows drops a dot or a space at the end of a name when a program opens it, so "photo.jpg." opens "photo.jpg", and the folder "Trip." opens "Trip". Such names can come from a Mac, from Linux or from an archive tool. Before, the organizer read such a file or folder through the other one: two different photos could look identical, and removing or moving one could reach the other one instead, perhaps the only copy of its photo. Now such a file or folder is left out of the scan with everything inside it, and is never compared, moved or removed. **⏭️ Not touched** lists it with a reason that starts "Name ends in a dot or a space".
  - The item that holds one is never moved, and a folder that holds one is never removed as a whole nor listed as an empty folder.
  - The folder chooser and the folder lists leave such names out. A folder typed with one is refused as a folder to scan, a destination or a folder not to move, and so is a short name (such as HOLIDA~1) that leads to such a folder.
- **Scans and results from an earlier version:** a scan paused in an earlier version starts again from the beginning when you continue it; files already checked are not read again. Results saved by an earlier version can still hold such a name. A row of duplicates that holds one is then locked: every copy shows 🔒 with the reason, nothing in it is ticked or removed, and its space is not counted as space to free; such an item is not moved, such an empty folder is not removed, and such a photo is not shown. Scan again to get results without them.

**2.0-beta.14:**

- **Names with numbers sort as in File Explorer.** In **Duplicates found so far**, a click on **Name** or **Location** put "IMG_10" before "IMG_2" and "Trip 10" before "Trip 9". Now the numbers in names count as numbers: IMG_2 comes before IMG_10, as in File Explorer. The photos of a folder group in Visual compare (**▸ Show the photos**) come in the same order.
- **The last dates in one form.** A few dates were still written in the PC's own calendar and time form: "Organizer script: last changed" in a saved copy of a scan, and in the testing data the time it was collected, when the organizer started and when its files last changed, and when the copy in your Downloads folder was saved. A PC set to the Thai calendar wrote 2569 as the year, and a Finnish one 14.05 for 14:05. Now they are written like 2026-12-29 14:05, as the page, the CSV and the scan report are since 2.0-beta.11.
- **A folder inside another is never removed unchecked.** Before an **A INSIDE B** or **SAME FILES** folder goes, the organizer checks the files the scan matched in the folder that stays. If saved results ever hold no list of those files (results saved by an older version, say), there was nothing to check, and the folder could go anyway. Now it stays, and the list after the removal says "no list of its files in the folder that keeps them was kept: scan again first".

**2.0-beta.13:**

- **The plain name is kept over a copy named the old way.** When a folder held "Копия DSC00332.JPG" and "DSC00332.JPG", the same photo, the organizer kept the "Копия" one and ticked the plain one. The copy names of older Windows and of macOS weren't known as copies: "Копия X", "Копия (2) X", "Копія X", "Copy (2) of X", "X copy 2" and "X копия 2". Now they are, like "X - Copy" and "Copy of X" before, so in one folder the file without the mark stays and the one with it is ticked. A copy whose name says more still stays: "Копия Свадьба 2019.jpg" is kept over "IMG_1234.jpg". These marks are built in: a settings file can add copy marks (`CopyNamePatterns`) but not take these away, and a settings file written by an earlier version gets them too. In the testing data, a copy of a camera's name ("Копия IMG_1234") stays readable, and a copy of a private name ("Копия скан паспорта") is coded.

**2.0-beta.12:**

- **Whole folders of photos in Visual compare.** Visual compare used to show only groups of identical photo files. A folder of photos the scan found the same as another folder, or inside another, was missing there, though such a row often frees the most space in **Pictures**. Now each such row of the Duplicates page is one line in Visual compare, a folder group: identical folders (**IDENTICAL** or **SAME CONTENT**), or a folder inside another (**A INSIDE B**) or with the same files as another (**SAME FILES**). An **OVERLAP** row, two folders partly the same, is not shown: neither folder can be removed whole, and the photos they share have rows of their own.
  - The line says what the folders are, in the Duplicates page's words ("📁 Identical folders: “A” = “B”", "📁 “A” is fully inside “B”"), how many photos they hold and their size. Each folder follows on its own line, with its mark, its path, its number of files and its date.
  - **Remove** on a folder is the same tick as that folder's on the Duplicates page, so both tabs show it. Identical folders also have **Keep this one**. The folder that keeps the files of the other one is 🔒 and has no box.
  - **▸ Show the photos** opens the group: each photo once, from the folder that stays, 60 at a time, with **Show the next 60** and "60 of 70 photos shown". A photo there has no tick box, because the folder goes whole or not at all. The large view walks the photos shown.
  - The line at the top adds "N folder groups of photos", and a ticked folder counts what the Duplicates page counts for it.
  - In **🔗 Copies in different photo sets**, folder groups are view only too, and can be opened to see their photos.
- **Rows per page in Visual compare.** It used to show 30 groups a page. Now, with more than 25 groups, **Rows per page:** 25 · 50 · 100 · 200 is above and below the list, as on the Duplicates page: 50 at first, kept while the tab is open. When you change it, the group shown first stays on the page. A folder group counts as one group, however many photos it has.

**2.0-beta.11:**

- **A folder inside another is checked again after a restart.** An **A INSIDE B** or **SAME FILES** row on **Duplicates** removes folder A and keeps B. Before A goes to the Recycle Bin, the organizer checks that B still holds A's files, unchanged. Since 2.0-beta.1, results read again after a restart skipped that check: the saved list of those files was never read back, so A could be removed even if its copies in B had changed or gone since the scan. Now the list is read back and checked as right after a scan. If a copy in B is missing or changed, A is left alone, and the list after the removal says "the kept copy '…' is missing or changed". Results saved by an older version, before these files' hashes were kept, say "scan again first" for such a folder.
- **Dates and times look the same on every PC.** The organizer now writes them like 2026-12-28 22:18: the Gregorian calendar with a colon, whatever calendar and time format Windows uses. That covers the **Modified** column on **Duplicates** and in **Duplicates found so far**, the CSV of the duplicates, the scan report's times, **Progress saved at** (the time alone) and the saved time of an unfinished scan. Before, a PC set to the Thai or Persian calendar showed 2569 or 1405 as the year, and a Finnish one showed 14.05 for 14:05. Log lines and the times in the names of logs and reports keep the PC's own form. Results saved by an earlier version keep their dates until the next scan.
- **Clearer hints on the page:**
  - The **🗂 Duplicates found so far** button's tooltip says "Available shortly after step 4 (Compare folders) begins". It used to name step 3.
  - On **Review & move**, the **DRY RUN · nothing changed yet** badge goes away once a move starts; before, it stayed while files were moving. It is also left out for the results a move to another drive was cut off on, and comes back after a new scan.
  - The list on the left has a **Needs your attention** heading over **Duplicates** and **Needs your choice**, above **Categories** and **Finish**.
  - Clicking **Duplicates found so far** just as a short scan finishes says "The scan has finished: its duplicates are in the results." Before, it said to wait until step 3 had finished.
- **No registry keys left open.** To protect the folders of installed apps, the organizer reads the list of installed apps from the registry (the list Programs and Features shows) at every scan, every check of the folders you choose and every removal. Each read used to leave about 300 registry keys open until .NET's garbage collection freed them, so the organizer's handle count climbed over several scans. Now each key is closed right after it is read. An app uninstalled while the list is being read is skipped instead of stopping the scan.

**2.0-beta.10:**

- **Visual compare shows the pictures again.** In 2.0-beta.9 every picture stayed an empty grey box. Now they load, also on the next page and in **🔗 Copies in different photo sets**.

**2.0-beta.9:**

- **🖼 Visual compare for photos.** With the Category filter on Pictures, the Duplicates page has a button that shows the identical photos as pictures in a new tab: which copy stays and which go. It only shows and opens; the removal is still confirmed on the Duplicates page ([section 3](#3-test-it)). A tick changed in one tab shows in the other.
- **Photos that sit only in different photo sets are listed now.** Their rows are in **🔗 Matches between different games, programs, projects and photo sets**: view only, never ticked, and not counted as space to free, because a photo set is only removed whole. Visual compare shows them in a section of their own, **🔗 Copies in different photo sets**. Before, such photos were not listed at all.
- **Safer removal to the Recycle Bin:**
  - A whole Windows user folder is never removed as a duplicate: your profile folder and its Desktop, Documents, Downloads, Music, Pictures and Videos, the same folders of the other accounts of this Windows (Public and Default too), and a folder that holds one. The files inside can still be removed as duplicates.
  - Right before an item goes, the organizer checks again that neither the item nor the copy that stays changed while they were hashed again, and that the item is still the one it checked, not another file, a link or a junction put in its place. If not, the item stays, and the list at the end says why.
  - Nothing goes to the Recycle Bin when the organizer runs without a desktop (from a scheduled task, say), because Windows would then delete it for good. Such an item goes to `_to_delete` on its own drive instead, or stays.
  - A file over 16 MB is hashed again a piece at a time, so the page keeps answering while a very big file is checked.
- **Quit during a move writes the report.** The report of the moves and its decisions CSV say what was done, as after **⏹ Stop moving**: what has moved stays moved, and the item under way and the rest stay where they are.
- **No stop by itself just because the PC slept.** Before, a PC woken after more than five minutes asleep could find the organizer stopping at once. Now the five minutes without a sign of the page start again when it wakes, also while a Visual compare tab is open.
- **A user guide in the download.** [USER-GUIDE.md](USER-GUIDE.md), next to the README in the extracted folder, goes through the organizer's page screen by screen: what every button, filter, badge and message means.
- **The README and this guide are two pages now.** The README says what the organizer is, how it works and what it promises; this testers' guide is the **Contributing** tab next to it.

---

For developers: how the code is organised, how to run the tests, and how to work on it are in [DEVELOPING.md](DEVELOPING.md).
