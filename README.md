# File Organizer: test version

The File Organizer finds duplicate files and folders on a Windows PC and sorts what it finds into categories (Movies, Music, Pictures, Documents, Books, Games, Applications, Other). It runs locally on your PC, with its interface as a page in your web browser.

The organizer runs only on Windows, not on a Mac or Linux.

You got this link from a friend who is building it. Thank you for testing it. No programming, installation or setting changes are needed.

**This is test version 2.0-beta.7.** What is new in it is [at the end of this page](#9-new-in-this-version).

**The short version**

1. Download it: **Code** → **Download ZIP** on this page (not GitHub Desktop, not git).
2. Extract it: right-click the ZIP archive → **Extract All…** → **Extract**.
3. Start it: double-click **Start File Organizer** in the extracted folder.
4. Choose the drives or folders you'd like to scan (**📁 Choose folders or drives…**), then press **Start scan**. Pick places where copies pile up, such as Downloads: a small folder may find no duplicates. [Section 4](#4-test-it) suggests a few.
5. Press **🧪 Collect testing data** (it appears once there is something to send, such as that scan), then send the ZIP archive it creates to the friend who sent you this link, privately (in a message or an email). Keep the key file; never send it. A verified copy of both is also saved in your Downloads folder, in **File Organizer testing data**.

For the test, scanning is enough. You don't need to move or remove anything.

---

## 1. What it promises

- **A scan only reads.** Scanning never changes, moves or removes anything. It also reads the file list of ZIP archives, and for an archive that holds just one book or document, it reads that file to compare it with your other copies. Nothing is extracted or changed.
- **Online-only files are never opened.** A file or folder that OneDrive (or a similar service) keeps online only is skipped and listed under **Not touched**, so nothing is downloaded. A drive that streams files from the cloud, such as Google Drive for desktop, may download files as they are read: leave such a drive out of the test.
- **Folders in OneDrive are compared, but nothing in them is moved or removed.** The organizer reads the files there that are stored on your PC and lists their duplicates. Moving or removing one would change it in the cloud and on your other devices too, so it never does, and it moves nothing into such a folder either. The same holds for most other services that keep a folder in sync, such as Dropbox and iCloud Drive.
- **Nothing changes until you confirm.** The page says **DRY RUN · nothing changed yet** until then. Before anything is moved or removed, you see a list of every item and press a confirm button. **Back** or **Cancel** leaves everything as it is.
- **Removed items go to the Recycle Bin,** so you can get them back. If the Recycle Bin can't take an item (for example, it is too big), the item goes into a folder named `_to_delete` on the same drive. If that isn't possible either, the item stays where it is. The one exception is the organizer's own folder, if you choose to remove it when you quit ([section 8](#8-a-new-test-version-and-removing-it)): it is deleted permanently.
- **One copy of every duplicate always stays.**
- **Windows and system folders are never touched.** This covers the Windows folder, Program Files, AppData, the Recycle Bin's own folders, and the boot and recovery partitions. It also covers running programs and installed apps.
- **Games, programs and projects are kept whole.** Nothing inside one is moved or removed on its own.
- **Nothing is sent anywhere.** The page is served on 127.0.0.1 only, so it is reachable only from your PC. You send the testing data yourself. A copy of it is saved in your Downloads folder; if a cloud service keeps that folder in sync, it uploads the copy to your own account ([section 5](#5-collect-the-testing-data-and-send-it)).
- **No installation and no administrator rights.** It changes no Windows setting.

## 2. What you need

- A Windows PC, preferably your own. A work or school PC managed by an IT department may block it.
- A web browser.
- Nothing to install: it runs on Windows PowerShell 5.1, which comes with Windows.

## 3. Download it and start it

1. Open [github.com/Darney-ai/File-Organizer-v2](https://github.com/Darney-ai/File-Organizer-v2). Press the green **Code** button, then **Download ZIP**. If the browser warns about the download, choose **Keep**.
   - **Use Download ZIP only.** Cloning (with git or GitHub Desktop) may not work with this repository.
2. Right-click `File-Organizer-v2-main.zip` (usually in Downloads), choose **Extract All…**, and press **Extract**.
   - **Don't run it from inside the ZIP archive.** Windows would extract only that one file, and the organizer needs all of them.
3. Open the extracted folder `File-Organizer-v2-main` (usually also the folder of the same name inside it) until you see **Start File Organizer** (type: Windows Batch File).
4. Double-click **Start File Organizer** (not `Organize-Files.ps1`, which opens in a text editor instead of running).
5. A terminal window opens and shows the organizer's output. **Keep it open while you test.**
6. The organizer's page opens in your browser. If it doesn't, copy the address after `Organizer page:` from the terminal window into your browser.

**Keep the extracted folder intact:** don't move single files out of it. It holds only the organizer and this guide.

### What Windows may show

The files come from the internet, so Windows may ask before it runs them. What you see depends on your Windows version and settings:

- **"Windows protected your PC"** (Microsoft Defender SmartScreen): press **More info**, then **Run anyway**.
- **"Open File - Security Warning"** with "The publisher could not be verified": press **Run**.
- **Windows blocks it with no option to run it.** Delete the extracted folder. In the downloaded ZIP archive's **Properties**, tick **Unblock** and press **OK**. Then extract it again with **Extract All…** and start it from the new folder. If it is still blocked, tell your friend.
- **Windows asks again at every start.** In the **Properties** of **Start File Organizer**, tick **Unblock** and press **OK**. This changes only that file.
- **Never turn off a Windows protection to make it run.**
- **You don't need to change the PowerShell execution policy.** Start File Organizer bypasses it for this one run only; nothing changes permanently.

## 4. Test it

1. On the first screen, press **📁 Choose folders or drives…**, tick the drives or folders you'd like to scan, and press **OK**. You can tick several: they are scanned together and compared with each other.
   - **Choose places where copies pile up.** Duplicates show up only where there are copies, so a small folder may find none.
   - **Your Desktop or Documents may be in OneDrive.** On Windows 11 this is common: their path then contains "OneDrive". The organizer compares the files there and lists the duplicates, but never moves or removes anything in OneDrive ([section 1](#1-what-it-promises)).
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
   - **Categories**: what was found, sorted into Movies, Music, Pictures and so on. Zipped books count as Books.
   - **Not touched**: what the organizer leaves alone, and why.

   You don't need to move or remove anything. Every move or remove button shows a list and a confirm button first; **Back** or **Cancel** there leaves everything as it is.

## 5. Collect the testing data and send it

You can do this at any time once there is something to send: during a scan, after one, or after something went wrong. A run where something went wrong is the most useful one to send. Collecting once after several scans is enough: the archive holds the report and the list of duplicates of every scan in your recent sessions.

1. Press **🧪 Collect testing data**. On the first screen and during a scan, it is in the bar at the bottom of the page, next to "For testers:". That bar appears once there is something to send: from your first scan on, also after a restart, but not on a very first start before any scan. On the results screen, the button is always in the list on the left. The line under the button says what it packs.
2. A dialog explains what is packed, and that a verified copy of the archive and the key is also saved in your Downloads folder. Press **🧪 Collect**.
3. Press **📂 Show copy**. File Explorer opens the folder `File Organizer testing data` in your Downloads folder, with two new files:
   - `Testing-data-<date>-<time>.zip`: **send this file** to the friend who sent you this link, privately (in a message or an email). Never put it in a public place, such as a public chat or a comment on this page.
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
  - the saved results of the last scan, and the folders chosen for it;
  - the saved state of an unfinished scan;
  - your **Folders not to move** list;
  - the lists of what was removed, moved or exported in the sessions whose logs it holds, and the record of a move to another drive that is under way or was cut off;
  - its settings;
  - facts about your computer: the Windows, PowerShell and .NET versions, language and time zone, processor and memory, the drives involved (type, size and free space), and your browser and window size.
- **Hidden:**
  - every folder and file name is replaced by a code such as `N12`, and the same name always gets the same code. This holds everywhere in the archive, including the organizer's own messages and its older logs;
  - your Windows user name becomes `USER`, and your computer name becomes `COMPUTER`;
  - drive labels and drive serial numbers are hidden too.
- **Still readable:** common Windows folder names (Desktop, Downloads, Program Files…), names a camera or phone makes up (such as IMG_1234), sizes, dates, counts and the organizer's own messages. A short name of yours can also be seen where it sits inside one of the organizer's own words, such as "Ann" inside "Scanned".
- **Left out:** the hash cache, the list of every file the organizer has read; and a scan report made by an older test version, because not every name in it can be coded (its list of duplicates is included).
- **Check it yourself:** you can open the archive before you send it. The `README.txt` inside lists every file and what it holds.

</details>

## 6. Stop it

- Press **Quit** at the top right of the page, then **Quit** in the dialog. The page says "The organizer is closed. You can close this tab.", and the terminal window closes.
- The Quit dialog also has a box, off by default: **Also remove the organizer from this PC** ([section 8](#8-a-new-test-version-and-removing-it)). Leave it off while you are still testing.
- If you close the terminal window instead, the organizer stops at once. Within about 20 seconds the page says "The organizer is no longer running".
- Closing the browser tab also works. The organizer stops by itself about 15 seconds later, or after 5 minutes if the browser closed without telling it.
- While it is moving or removing files, it doesn't stop by itself. It waits until that is finished, or until you press **Quit**.
- If you close it during a scan, the scan's progress is saved. Next time, press **▶ Continue unfinished scan**.

## 7. If something goes wrong

- **The page doesn't open.** Copy the address after `Organizer page:` from the terminal window into your browser.
- **The page says the organizer is closed or no longer running, or it stops answering.** The organizer has stopped. Start it again with **Start File Organizer**, and use the page it opens. Each start gets a new address, so an old tab doesn't work.
- **Microsoft Defender or another antivirus blocks or removes Start File Organizer.** Don't turn the protection off. Tell the friend who sent you this link.
- **The terminal window shows "Organizer file missing" in red.** Some files were not extracted. Extract the ZIP archive again with **Extract All…**, and start it from the extracted folder.
- **The terminal window shows "Organize-Files did not start: the organizer's own folder … cannot be written to" in red.** The organizer keeps its settings, logs and results in its own folder, so it needs a folder it can write to; one in Program Files, for example, is not. Extract the ZIP archive again to a folder you can write to, such as Downloads, and start it from there.
- **The page says "No copy was made in the Downloads folder".** The reason follows in the same line. The archive and the key in the organizer's folder are complete: press **📂 Show zip** and send that archive, and mention the reason when you send it.
- **The terminal window shows "This copy of the File Organizer was marked for removal and does not start." in red.** This is what is left of a copy you removed with **Quit** (section 8). Delete the folder. To use the organizer again, download it again.
- **A warning says "Real-path lookup is not available".** While this warning shows, the organizer moves and removes nothing. Scanning and collecting the testing data still work. Restart it once. If the warning stays, collect the testing data and send it to your friend.
- **A red ⛔ error about the settings file, or a note that results were "saved by an older version".** Neither should happen in a new folder. For the settings: close the terminal window, delete the file `Organize-Files.settings.json` from the organizer's folder, and start the organizer again; it writes a fresh settings file. For older results: choose your folder and scan again.

## 8. A new test version, and removing it

- **When there is a new test version,** first collect and send the testing data from the old one. Then download the new version and extract it to a new folder, as in section 3.
- **To remove the organizer,** press **Quit**, tick **Also remove the organizer from this PC**, and press **Quit and remove**. There is nothing to uninstall.
  - This deletes the organizer's folder permanently, not to the Recycle Bin, so it can't be undone. An outer folder of the same name goes too, if nothing else is in it (Extract All makes one). The ZIP archive you downloaded (`File-Organizer-v2-main.zip`, usually in your Downloads folder) is not touched: delete it yourself.
  - The box can be ticked once a verified copy of your testing data is in your Downloads folder (section 5), or after you tick **I don't need the testing data**. It is not offered while a scan, a move or a removal is running, or when a move to another drive was cut off; the dialog says why.
  - It is not offered when the organizer's folder is in OneDrive: delete that folder by hand.
  - Only the organizer's own files go: the files that came in the ZIP archive, its settings, and the files it wrote in `Data` and `Reports`. Anything else in its folder stays, and so does the folder; the dialog lists those items before you quit.
  - The removal starts once the organizer has closed. If another program has one of its files open (an open File Explorer window, a backup program or a virus scanner), a message box names what is left: close that program and delete the folder yourself.
- **Or remove it by hand:** press **Quit**, then delete its folder and the ZIP archive you downloaded.
- **The copy of the testing data stays** in your Downloads folder, in `File Organizer testing data`. Delete it yourself once your friend has looked at your results. If no copy was made, copy the archive and the key out of the organizer's folder `Reports\Testing data` before you remove the organizer.
- **Deleting the folder and `File Organizer testing data` removes everything the organizer made.** Windows itself keeps small traces of any program that ran: your browser's history of the page's address and of the download, PowerShell's own log and start-up cache, and Windows' own record of programs that ran. None of them holds the names of your files.
- **If you moved or removed anything,** those items are in the Windows Recycle Bin. A folder named `_to_delete` may also be on a drive. Delete these yourself when you no longer need them.

## 9. New in this version

**2.0-beta.7:**

- **The testing data holds every scan.** The archive now has the report and the list of duplicates of every scan in your recent sessions, not only the last one, so collecting once after several scans is enough.
- **A copy of the testing data in Downloads.** A verified copy of the archive and its key is saved in your Downloads folder, in `File Organizer testing data`, so it stays when the organizer's folder is deleted.
- **Quit can remove the organizer.** Tick **Also remove the organizer from this PC** in the Quit dialog ([section 8](#8-a-new-test-version-and-removing-it)).
- **Folders in OneDrive are compared.** The files that OneDrive (or another service that keeps a folder in sync) stores on your PC are now read, compared and listed as duplicates. Nothing in such a folder is moved or removed, and files kept online only are still skipped, so nothing is downloaded ([section 1](#1-what-it-promises)).

---

For developers: how the code is organised, how to run the tests, and how to work on it are in [DEVELOPING.md](https://github.com/Darney-ai/File-Organizer-v2/blob/main/DEVELOPING.md). That page and the tests are on GitHub only, not in the ZIP archive.
