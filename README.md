# File Organizer

A duplicate finder and file organizer for Windows. It finds duplicate files and folders across the drives and folders you choose, and sorts the items it finds into eight categories: Movies, Music, Pictures, Documents, Books, Games, Applications and Other. It runs on your own PC: a Windows PowerShell 5.1 script starts a small web server on 127.0.0.1, and you use the organizer through a page in your web browser. Nothing is installed.

A scan only reads. Nothing is moved or removed until you confirm it on the page, and what you remove goes to the Recycle Bin.

**Using it:** the **[user guide](USER-GUIDE.md)** goes through the organizer's page screen by screen and says what every button, filter, badge and message means. It comes in the ZIP archive, next to this README.

> **Testing it?** Read the **[testers' guide](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md)**, the **Contributing** tab next to this README on GitHub. It covers downloading and starting the organizer, what to scan, and sending the testing data.

**Current version: 2.0-beta.21,** a test version. [What is new in it](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#8-new-in-this-version).

The organizer runs only on Windows, not on a Mac or Linux.

## Where it runs

- **Windows PowerShell 5.1** (`powershell.exe`), which comes with Windows. Nothing to install, no modules and no administrator rights; you need a web browser.
- **Start File Organizer.bat** starts `Organize-Files.ps1` with `powershell.exe -NoProfile -ExecutionPolicy Bypass`, so the execution policy is bypassed for that one run only. No Windows setting changes.
- **A local web server on 127.0.0.1.** It listens on the loopback address only, on a port Windows picks, and opens no network interface. The page's address is `http://127.0.0.1:<port>/<key>/`, with a new random key at every start; a request without the key gets "Not found". The terminal window shows the address after `Organizer page:`, and the organizer opens it in your default browser.
- **Its folder stays together.** The organizer is `Organize-Files.ps1` plus its parts in `src`, `csharp` and `web`; if one is missing, it stops with "Organizer file missing". Its settings, data and reports go into the same folder ([What it writes](#what-it-writes-and-where)).
- **It stops** when you press **Quit**, when you close the terminal window, 15 seconds after the page was closed if no request followed, or after five minutes without any sign of the page (time the PC was asleep doesn't count). While it is moving or removing files, it doesn't stop by itself. While a scan runs, the five minutes don't count either, because a browser tab can sleep through a long scan; closing the page still stops it, with the scan's progress saved.
- **One at a time per folder.** Started again from the same folder while it runs (also through a link to that folder), it doesn't start a second organizer, which would share its data: it opens the running one's page. Windows lets go of the lock when the organizer ends, so a closed window or a crash leaves nothing behind.

## How it works

### A scan, in four steps

The page shows each step and the time it took.

1. **Find files.** Lists every file and folder in the places you chose. It leaves out the places it protects ([What it promises](#what-it-promises)) and the folders you excluded in the chooser, doesn't follow links or junctions, and doesn't open files kept online only. Names that start with a dot (`.git`, `.vscode`) are not scanned; they are listed on their own.
2. **Same size → quick check.** Only files that share their size with another file go on. Of each, the first and last 64 KB are hashed with SHA-256; a file of up to 128 KB is hashed whole.
3. **Byte-for-byte check (SHA-256).** Files whose size and quick hash both match another file's are read in full. Only an equal SHA-256 makes two files duplicates. The hashes are kept in `Data\hash-cache.tsv` with each file's path, size and time, so a later scan doesn't read a file again when it has its hash already and the file's size and time are unchanged.
4. **Compare folders.** Folders are compared by what they hold: a fingerprint over the names and hashes of their files and subfolders, never the folder's own name (by default; setting `FolderNameMode`). In this step the organizer also looks inside ZIP archives, finds folders that sit inside others, lists only the highest folders that match, groups the remaining duplicate files, and suggests which copy of each to keep.

**Only the bytes count.** Two files are duplicates when their contents are the same byte for byte (for a book in a ZIP archive, the file inside it). Their names, folders and dates play no part in the match, so the same photo under two names in two folders is found. When copies sit inside games, programs, projects, photo sets or music albums, what the list shows is under **Copies inside units** below. Empty files are not listed. The match is exact: a photo that was recompressed or saved again, or whose metadata changed (sent through a messenger app, rotated, its tags edited), has other bytes and is not a duplicate. The organizer doesn't compare how pictures look.

Every step runs in short slices, so the page keeps answering. **⏸ Pause** and **Stop scan** work at any time. Progress is saved every two minutes and when the organizer stops, and **▶ Continue unfinished scan** goes on from there. While step 4 runs, **Duplicates found so far** lists the duplicate files found by then, for reading only: you remove duplicates from the results, once the scan has finished. Files inside two identical folders are not listed there: those folders are compared as whole folders, in the final results. **Prevent sleep** (top right) keeps Windows from going to sleep by itself while a scan, a move or a removal runs.

### Duplicates, and how sure each one is

- **Folders first.** Two folders that hold the same files make one row, and nothing inside them is listed again. Duplicate files are listed where their folders don't match.
- **Copies inside units.** A game, a program, a project, a photo set or a music album is one unit ([Categories and moving](#categories-and-moving)), and nothing inside a unit is removed on its own. An ordinary folder of pictures with a descriptive name, such as `Holiday 2019`, is often a photo set, and a folder of songs with its cover picture is a music album. So:
  - **one copy inside a unit and one outside it:** listed; the copy inside the unit stays, and the other can go;
  - **every copy inside one and the same unit:** never compared with each other, so not listed;
  - **every copy inside a unit, in different units:** nothing can be removed, so most files like that are not listed; the log counts such groups. Some matches between folders inside different units, and photos whose copies all sit in different photo sets, are listed in a section of their own, **🔗 Matches between different games, programs, projects, photo sets and music albums**, for checking only and not counted in the space to free;
  - **whole units that match,** such as two copies of the same photo set or music album: compared like other folders and listed; the whole copy can go.
- **How the copies match,** shown as a badge on each row:
  - `IDENTICAL`: the same files with the same names;
  - `SAME FILES`: the same files, arranged differently;
  - `A INSIDE B`: every file of folder A is also in folder B;
  - `SAME CONTENT`: the same files, some under other names;
  - `OVERLAP`: partly the same; such a folder is never removed;
  - `SAME BOOK` with `ZIPPED`: a ZIP archive that holds just one book or document, and a plain copy of it (or a second such archive). The file inside the archive is read as a stream and compared by its SHA-256; nothing is extracted.
- **Which copy stays,** in this order:
  1. a copy that can't be removed anyway, such as one inside a game, program, project, photo set or music album (the reason is shown);
  2. a copy in one of your **Folders not to move**;
  3. a copy inside the internals of a project, game or program (`bin`, `saves`, `src`…), over a loose copy;
  4. the better-described path: a year, an event or a descriptive name scores over `New folder`, `Downloads`, `(1)` or `- Copy`, and a name marked as a copy (`- Copy`, `Copy of`, `Копия`, `копія`, `copy 2`) scores below the same name without the mark; a folder whose name says it holds an old copy or a backup, also inside a longer name (`Saves old`, `old_saves`, `Backup 2`, `Старі сейви`; whole words only, so not `Golden` or `Holder`; setting `OldCopyWords`), scores as low as `New folder`, so the copy outside it stays; your preferred drives (`KeepDrivePreference`) add to the score;
  5. for a book, the ZIP archive, because it takes less space;
  6. the copy closest to the top of its drive, then the newest one.

  A copy inside a folder that is itself suggested for removal never stays.
- **Tiers.** Every copy that can go gets one:
  - **Sure** (tier A): an exact duplicate, and the copy that stays is clearly the better one. **Tick all** ticks these.
  - **Tie** (tier B): an exact duplicate, but the copies are equally good, so either one can stay; copies side by side in one folder go to Review instead. **Tick all** ticks all but one copy.
  - **Review** (tier R): never ticked for you. The same files under other names, a copy next to another copy in the same folder under another name (save slots, numbered autosaves, files a program looks for by name), a folder that only partly matches, a copy in one of your **Folders not to move**, a copy inside the internals of a project, game or program, what looks like personal papers (passport, taxes…), or a copy whose kept copy is in OneDrive or another synced folder.

  A locked copy has no tier and can't be ticked. When two paths lead to the same item on disk (through a junction, a link, a `subst` drive or a mount point), the row is marked `ALIAS` and blocked.
- **What you see is what you remove.** **Tick all** and **Untick all** act on the rows the filters show, and the total, **Export selected to CSV** and **🗑 Move selected to Recycle Bin…** count only ticked copies in those rows. Next to the Category filter, **Leave out** hides one category or more, such as everything but Pictures and Music.
- **On each category's page too.** Its duplicates are on top, with the same tools, ticks, filters and sort (all but the Category filter and Leave out), and its items to sort under them. A removal there takes only that category's ticked copies; a row under a pair of folders goes with the pair's category.
- The page shows the 1,000 rows with the biggest savings in each category. The CSV next to the scan report lists them all.
- **🖼 Visual compare.** On the **Pictures** page, or on Duplicates with the Category filter on **Pictures**, this button opens the groups of identical photos, and whole folders of photos that are the same as another or inside another, in a new tab, one picture for each copy, marked **KEEP**, **REMOVE** (ticked) or 🔒 with the reason, with its date and folder. Click a picture to see it large or at its own size; **📂 Show in folder** and **🖼 Open in photo app** are on every copy. Ticks there and on the organizer's page are the same ticks, and the removal is still confirmed on the organizer's page. Copies in two different photo sets are shown too, view only. The organizer makes the pictures itself with the decoders that are part of Windows (JPEG, PNG, GIF, BMP and TIFF) and keeps them in memory only; HEIC, WebP and RAW photos, and any photo Windows can't read, show **No preview**, and the two buttons still work. The match is still byte for byte: Visual compare shows what was found, and finds nothing new.

### Categories and moving

- **What is sorted:** the items directly in each folder you chose, each judged as a whole (or the chosen folder itself, when it is a group; see below). A file goes by its type. A folder goes by what fills it: the share of its size by file type, and the signs of a game or a program. A ZIP archive named like a book (`Story.fb2.zip`), or holding only book files, counts as Books.
- **Sorted for you, or asked.** A folder is sorted for you when its best category scores at least 60 and leads the next one by at least 20 (`ClassifySureScore`, `ClassifySureMargin`). Otherwise it goes to **Needs review**, with the best guesses offered. A disk image (`.iso`, `.img`) is always asked.
- **A chosen folder is a container or a group.** A drive, one of your Windows user folders, a library folder (Pictures, Music…), a folder of games or programs, or a catch-all name (Downloads, New folder, Unsorted…) is a container: its items are sorted one by one. Any other chosen folder is a group, such as a backup or the copy of a flash drive: it moves whole, and you are asked where. For most chosen folders, a switch under **Review & move** turns one into the other; a drive and your Windows user folders are always containers.
- **Games, programs, projects, photo sets and music albums are units.** Games and programs are recognised by their files (`steam_api.dll`, a Unity data folder, an uninstaller, an `.exe` with its `.dll` files…); every folder right inside a folder of games (`Games`, `GOG Games`, `steamapps\common`…, `GameLibraryNames`) is one game too, whatever its name or what it holds (saves, screenshots, a game's archives or mods), unless it holds several games or no file at all, and it goes to Games for sure, never to Pictures or Music; projects by theirs (`.git`, `.sln`, `package.json`…) or by a name like a lab or a version; a photo set is a folder with a descriptive name, such as `Holiday 2019`, that holds mostly pictures or videos and at most two subfolders. A music album is a folder of mostly music files with a cover picture (`cover.jpg`, `front.jpg`), a `.cue` file or a folder of covers or scans, or with the pictures Windows Media Player writes (`folder.jpg`, `AlbumArtSmall.jpg`, also hidden ones) when most of its songs begin with a track number (`01 …`, `1-01 …`) and most of those numbers differ, as the Player leaves its pictures in any folder it played; or a folder whose music sits in disc folders (`CD 1`, `Disc 2`, `… (CD 1)`), each of them mostly music, as is the album. Its cover, songs, `.cue`, `.log` and playlists go only with the whole album. Next to its music, an album holds only pictures and the small files that come with one (`.cue`, `.log`, `.txt`, `.nfo`, playlists, a `.pdf` or `.djvu` booklet…), and no other folders than its disc folders and folders of covers or scans, which hold only pictures and those small files; each disc folder holds the same, with folders of covers or scans only. So a folder of albums, such as an artist's, is not one album (each album in it is), and nor is a folder of a few songs next to documents or next to photos that weigh more than the songs, old floppies (`Disk 1`, `Disk 2`) with a `.mid` among documents, a folder with a program in it (an old game on two CDs with its sounds) or one that holds a link or a folder the scan leaves out. A unit moves only whole, nothing inside one is moved or removed on its own, and the files inside one are not compared with each other.
- **Moving.** In **Review & move** you choose a destination folder for each category, check the plan, and confirm. On the same volume a move is a rename. To another drive, the organizer copies each file, reads the copy back and compares its size and SHA-256, checks that the original hasn't changed, gives the copy its name and has Windows write that name onto the disk itself (so a power cut doesn't undo it), and only then sends the original to the Recycle Bin. A destination keeps 200 MB free (`FreeSpaceMarginBytes`); when a move would go below that, moving pauses with **↻ Retry**, **⏭ Skip this item** and **⏹ Stop moving (rest stays)**. **Quit** during a move stops it too: what has moved stays moved, the item under way and the rest stay where they are, and the report of the moves and its decisions CSV say what was done, as after **⏹ Stop moving**.
- **Not moved on their own:** shortcuts and empty folders; inside a folder that moves, they go with it. **Never moved:** your **Folders not to move**, except the folders you unticked inside them, and a folder that holds one; they are still searched for duplicates. Nor is an item that holds a folder you excluded from the scan.

### Removing

- Duplicates are removed only after a list of every item and a confirm: with **🗑 Move selected to Recycle Bin…** on the Duplicates page.
- Right before each item, the organizer checks again: the item and the copy that stays are still there and are separate items on disk; the protection rules still allow it; the item is not a link and not in use; the item is hashed again and must still match the scan, and so is the copy that stays, once per row. If either one changed while they were hashed, the item stays.
- Then the item goes to the Recycle Bin. When the Recycle Bin can't take it (that drive has none, or the item is too big for it), removing moves it to `<drive>:\_to_delete\<time>\…` on the same drive, which is a rename (setting `UseToDeleteFolder`). When that isn't possible either, it stays.
- The copy that stays is checked again after each item, and removing stops if it changed.
- Removals and moves are logged. Removing duplicates, removing empty folders and moving also write a decisions CSV, with how to undo each action. Afterwards the organizer offers the folders the removal left empty, with a confirm of their own; one the Recycle Bin can't take stays.

## What it promises

- **A scan only reads.** Scanning never changes, moves or removes anything. It also reads the file list of ZIP archives, and for an archive that holds just one book or document, it reads that file to compare it with your other copies. Nothing is extracted or changed.
- **A folder you exclude from the scan is not read at all,** so nothing in it is compared, moved or removed. The item that holds it is never moved, and the folder that holds it is never removed as a whole. A folder you tick inside it is scanned, but nothing in that one is moved or removed either: a game or program around it can't be recognised.
- **Online-only files are never opened.** A file or folder that OneDrive (or a similar service) keeps online only is skipped and listed under **Not touched**, so nothing is downloaded. A drive that streams files from the cloud, such as Google Drive for desktop, may download files as they are read.
- **Folders in OneDrive are compared, but nothing in them is moved or removed.** The organizer reads the files there that are stored on your PC and lists their duplicates. Moving or removing one would change it in the cloud and on your other devices too, so it never does, and it moves nothing into such a folder either. The same holds for most other services that keep a folder in sync, such as Dropbox and iCloud Drive.
- **Nothing changes until you confirm.** The page says **DRY RUN · nothing changed yet** until then. Before anything is moved or removed, you see a list of every item and press a confirm button. **Back** or **Cancel** leaves everything as it is.
- **Removed items go to the Recycle Bin,** so you can get them back. If the Recycle Bin can't take an item, it goes into `_to_delete` on the same drive or stays where it is. The one exception is the organizer's own folder, if you choose to remove it when you quit ([What it writes](#what-it-writes-and-where)): it is deleted permanently.
- **One copy of every duplicate always stays.**
- **Windows and system folders are never changed.** The Windows folder, Program Files, AppData and the Recycle Bin's own folders are not even scanned. The boot and recovery partitions are searched for duplicates, but nothing on them is moved or removed. A whole Windows user folder (Documents, Desktop, Pictures and the rest), or a folder that holds one, is never removed as a duplicate. Running programs and installed apps are never moved or removed, nor is anything in them.
- **Games, programs, projects, photo sets and music albums are kept whole.** Nothing inside one is moved or removed on its own.
- **Visual compare only looks.** It never opens a photo that is online-only or reached through a link or junction, never runs a file, and writes no file of its own: the pictures stay in memory, and what you look at full size, show in a folder or open in the photo app goes in the organizer's log.
- **Nothing is sent anywhere.** The page is served on 127.0.0.1 only, so it is reachable only from your PC. Testing data is a ZIP archive you send yourself ([Testing data](#testing-data)).
- **No installation and no administrator rights.** It changes no Windows setting.

## What it writes, and where

Apart from what you confirm it to do with your own files (moves, the Recycle Bin, `_to_delete`), everything the organizer makes stays in its own folder, next to `Organize-Files.ps1`:

- `Organize-Files.settings.json`: its rules ([The settings file](#the-settings-file)), written with the built-in defaults at the first start;
- `Data\`: the hash cache, the results of the last scan, the state of an unfinished scan, your **Folders not to move** and the exceptions in them, and the record of a move to another drive that is under way;
- `Reports\`: the log of each session, the scan report (HTML) with its list of duplicates (CSV), the lists of what was removed, moved or exported, and the testing data. The CSV files use commas: if Excel shows each line in one column (it does when Windows' list separator is a semicolon, as in many regional settings), open the file with **Data → From Text/CSV** instead.

**Keep its folder out of OneDrive.** The hash cache lists every scanned file with its hash, and the logs and the testing data name your files too. In a folder that OneDrive syncs, all of that is uploaded to your account. When the organizer's folder is in OneDrive, the page says so in an amber box at the top until you press **Got it** (it shows again at the next start), and **Quit and remove** isn't offered. To keep these on your PC only: **Quit**, move the folder out of OneDrive (for example to `C:\File Organizer`), and start it from there.

Two things go elsewhere: the verified copy of the testing data, in your Downloads folder under `File Organizer testing data`; and, after **Quit** with **Also remove the organizer from this PC**, the remover's temporary folder `%TEMP%\FileOrganizer-removal-<random>`, which deletes itself. Apart from that temporary folder, nothing goes into AppData, and it makes no shortcuts; only PowerShell and the C# compiler put their own short-lived files in `%TEMP%` while it runs. Deleting the organizer's folder and `File Organizer testing data` removes everything it made, apart from what you moved or removed with it.

**Removing it:** delete its folder, or tick **Also remove the organizer from this PC** in the **Quit** dialog. That deletes the organizer's own files permanently, not to the Recycle Bin, and leaves any file it doesn't know, with the folder. The [testers' guide](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#7-a-new-test-version-and-removing-it) says when it is offered.

## Testing data

**🧪 Collect testing data** packs into one ZIP archive the logs of the ten most recent sessions, the scan reports and lists of duplicates in them, the settings, the saved results and facts about the PC (Windows, PowerShell and .NET versions, language and time zone, processor and memory, the drives involved with their model, bus and media type such as SSD, the browser and window size). Folder and file names become codes such as `N12`; common Windows folder names, names a camera makes up and the organizer's own names stay readable. The Windows user name becomes `USER` and the computer name `COMPUTER`. The key that maps the codes back stays with you, in a file of its own. Nothing is sent by itself. A copy of both files is saved in your Downloads folder and counts only after it was read back and its SHA-256 compared. If a cloud service such as OneDrive keeps your Downloads folder in sync, it uploads that copy, the key with your real names included, to your own account. What is in the archive is in the [testers' guide](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#4-collect-the-testing-data-and-send-it).

## The settings file

`Organize-Files.settings.json` holds the organizer's rules: names, patterns and limits, with the lists of names kept per language (`en`, `ua`, `ru`, and `any` for what is the same in every language). It is read strictly: a stray comma, a wrong type or a value out of range stops the organizer with a message that names the line or the setting, never a silent fall-back to the defaults. It is read again when a scan starts, if it changed. Names that start with `_` are comments. The copy marks of older Windows and macOS ("Копия X", "Copy (2) of X", "X copy 2") are built in: `CopyNamePatterns` can add marks, not take these away. The defaults, with what each setting does, are at the top of `Organize-Files.ps1`; delete the settings file to get them back.

## Versions and download

- **Download:** on GitHub, **Code → Download ZIP** gives `main`, the newest test version. Extract it with **Extract All…** and double-click **Start File Organizer**. Use Download ZIP rather than git or GitHub Desktop: this repository uses SHA-256 object IDs, which older git versions and GitHub Desktop may not handle. The [testers' guide](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#2-download-it-and-start-it) has the details.
- **What Windows may show:** the files come from the internet, so Windows may ask before it runs them. For **"Windows protected your PC"**, press **More info**, then **Run anyway**; for a security warning that "the publisher could not be verified", press **Run**. Never turn off a Windows protection to make it run. The testers' guide has [every case](https://github.com/Darney-ai/File-Organizer-v2/blob/main/CONTRIBUTING.md#what-windows-may-show).
- **On a work or school PC,** Group Policy may set PowerShell's execution policy, and the launcher can't bypass that. If the window says the script "is not digitally signed", delete the extracted folder, tick **Unblock** in the downloaded ZIP's **Properties**, and extract it again: that helps when the policy is RemoteSigned. If it still says so (AllSigned), or says that running scripts is disabled, the organizer can't run on that PC.
- **Extract it outside OneDrive,** for example to `C:\File Organizer`: in a folder that OneDrive syncs, the hash cache, the logs and the testing data are uploaded to your account ([What it writes, and where](#what-it-writes-and-where)).
- **The ZIP archive** holds the organizer, this README and the [user guide](USER-GUIDE.md). The testers' guide, the developers' page and the tests are on GitHub only.
- **Versions:** this is version 2.0, tested in releases 2.0-beta.1, 2.0-beta.2 and on. From 2.0-beta.8 on, each test release has the tag `v2.0-beta.N`.

## For developers

How the code is organised, how to run the tests and how to work on it: [DEVELOPING.md](https://github.com/Darney-ai/File-Organizer-v2/blob/main/DEVELOPING.md).
