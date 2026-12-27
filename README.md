# File Organizer: test version

The File Organizer finds duplicate files and folders on a Windows PC and sorts what it finds into categories (Movies, Music, Pictures, Documents, Books, Games, Applications, Other). It runs on your own computer and shows its page in your browser.

The organizer runs only on Windows, not on a Mac or Linux.

You got this link from a friend who is building it. Thank you for testing it. You don't need to be a programmer, and you don't need to change anything on your computer.

**This is test version 2.0-beta.6.** What is new in it is [at the end of this page](#9-new-in-this-version).

**The short version**

1. Download it: **Code** → **Download ZIP** on this page (not GitHub Desktop, not git).
2. Unpack it: right-click the zip → **Extract All…** → **Extract**.
3. Start it: double-click **Start File Organizer** in the unpacked folder.
4. Choose the drives or folders you'd like to scan (**📁 Choose folders or drives…**), then press **Start scan**. Pick places where copies pile up, such as Downloads: a small folder may find no duplicates. [Section 4](#4-test-it) suggests a few.
5. Press **🧪 Collect testing data** (it appears once there is something to send, such as that scan), then send the zip it makes to the friend who sent you this link, privately (in a message or an email). Keep the key file; never send it.

For the test, scanning is enough. You don't need to move or remove anything.

---

## 1. What it promises

- **A scan only reads.** Scanning never changes, moves or removes anything. It also opens zip files to see what is inside, and for a zip that holds just one book or document, it reads that file to compare it with your other copies. Nothing is unpacked or changed.
- **Files kept only online.** A file that OneDrive (or a similar service) keeps only online is skipped, so it is not downloaded. A drive that streams files from the internet, such as Google Drive for desktop, may download files as they are read: leave such a drive out of the test.
- **Folders in OneDrive are not scanned yet.** This version skips every file in OneDrive, also the ones kept on your PC. If OneDrive backs up your Desktop, Documents or Pictures, those folders are in OneDrive too (their path has "OneDrive" in it): choose other folders for now.
- **Nothing changes until you confirm.** The page says **DRY RUN · nothing changed yet** until then. Before anything is moved or removed, you see a list of every item and press a confirm button. **Back** or **Cancel** leaves everything as it is.
- **Removed items go to the Recycle Bin,** so you can get them back. If the Recycle Bin can't take an item (for example, it is too big), the item goes into a folder named `_to_delete` on the same drive. If that isn't possible either, the item stays where it is.
- **One copy of every duplicate always stays.**
- **Windows and system folders are never touched.** This covers the Windows folder, Program Files, AppData, the Recycle Bin's own folders, and the boot and recovery partitions. It also covers running programs and installed apps.
- **Games, programs and projects are kept whole.** Nothing inside one is moved or removed on its own.
- **Nothing is sent anywhere.** The page works only on your own computer. You send the testing data yourself.
- **No installation and no administrator rights.** It changes no Windows setting.

## 2. What you need

- A Windows PC, best your own home PC. A work or school PC run by an IT department may not let it run.
- A web browser.
- Nothing to install. It uses the Windows PowerShell that comes with Windows.

## 3. Download it and start it

1. Open [github.com/Darney-ai/File-Organizer-v2](https://github.com/Darney-ai/File-Organizer-v2). Press the green **Code** button, then **Download ZIP**. If your browser asks whether to keep the file, choose **Keep**.
   - **Use Download ZIP only.** The other choices in that menu (GitHub Desktop, or cloning with git) may not work with this repository.
2. Open your **Downloads** folder. Right-click `File-Organizer-v2-main.zip`, choose **Extract All…**, and press **Extract**.
   - **Unpack it into Downloads or Documents,** not into Program Files or another system folder. The organizer keeps its settings, logs and notes in its own folder, so it needs to write there.
   - **Don't start it from inside the zip.** Windows would take out only one file, and the organizer needs all of them.
3. Open the new folder `File-Organizer-v2-main`. Inside it there is usually another folder with the same name; open that one too. Keep going until you see **Start File Organizer** (its type is "Windows Batch File").
4. Double-click **Start File Organizer**. (Not `Organize-Files.ps1`: that one opens as text instead of starting.)
5. A terminal window opens: a plain window with lines of text. You don't need to read it. **Keep this window open while you test.**
6. Your browser opens the organizer's page. If it doesn't, find the line that starts with `Organizer page:` in the terminal window, and copy the address on that line into your browser.

**Keep everything in the unpacked folder together.** Don't move single files out of it. The other files you see there are for developers; leave them where they are.

### What Windows may show

The files come from the internet, so Windows may ask before it runs them. What you see depends on your Windows version and its settings:

- **"Windows protected your PC"**: press **More info**, then **Run anyway**.
- **"Open File - Security Warning"** with "The publisher could not be verified": press **Run**.
- **Windows blocks it and offers no way to run it.** Close the message and delete the unpacked folder. Then right-click the downloaded zip, choose **Properties**, tick **Unblock** at the bottom, and press **OK**. Unpack it again with **Extract All…** and start it from the new folder. If it is still blocked, tell your friend.
- **Windows asks again at every start.** Right-click **Start File Organizer**, choose **Properties**, tick **Unblock** at the bottom, and press **OK**. This changes only that file.
- **Never turn off a Windows protection to make it run.**
- **You don't need to change any PowerShell setting.** Start File Organizer gives PowerShell permission for this one run only. Nothing on your computer changes permanently.

## 4. Test it

1. On the first screen, press **📁 Choose folders or drives…**. Click through the folders and tick the drives or folders you'd like to scan. You can tick several: they are searched together and compared with each other. Then press **OK**.
   - **Choose places where copies pile up.** Duplicates show up only where there are copies, so a small folder may find none. Folders in OneDrive are not scanned yet ([section 1](#1-what-it-promises)).
   - **Each of these tests something different.** Try one or more, one scan at a time:
     - your **Downloads** folder, or a folder of photos outside OneDrive;
     - a whole **second drive or external drive** (not a drive that streams files from the internet, such as Google Drive);
     - an **old backup together with the folder it came from** (tick both);
     - a folder with **zipped books**, such as `Story.fb2.zip`, or a zip with only book files in it;
     - the whole **Windows drive** (usually C:). Windows, Program Files, AppData and the other system folders are left out by themselves, and a line under the list says so.
   - **A scan only reads,** so a bigger choice changes nothing on your disk; it only takes longer. A whole drive can take a long time: you can pause or stop it at any time (step 2).
   - **Collect the testing data after each scan** (section 5): the zip holds the results of the last scan only.
2. Press **Start scan**. The page shows four steps, with the time each one took. You can press **⏸ Pause** or **Stop scan** at any time. Stopping changes nothing on your disk. While the scan runs, **Prevent sleep** at the top right keeps your PC from going to sleep by itself. It turns off when the scan ends, and you can turn it off yourself.
3. When the scan is finished, click around the results:
   - **Duplicates**: groups of identical files, with one copy suggested to keep. A zip that holds just one book you also have unzipped shows with that copy, marked **ZIPPED**. As with other duplicates, the copy in the better place is suggested to keep; when both are equally good, the zip is kept, because it takes less space.
   - **Categories**: what was found, sorted into Movies, Music, Pictures and so on. Zipped books count as Books.
   - **Not touched**: what the organizer leaves alone, and why.

   You don't need to press any move or remove button. If you press one by mistake, you will see a list and a confirm button first. Press **Back** or **Cancel** there.

## 5. Collect the testing data and send it

You can do this at any time once there is something to send: during a scan, after one, or after something went wrong. A run where something went wrong is the most useful one to send.

1. Press **🧪 Collect testing data**. On the first screen and while scanning, it is in the bar at the bottom of the page, next to "For testers:". That bar is there only once there is something to send: from your first scan on, and at every later start. On a very first start, before any scan, it is not there yet. On the results screen, the button is always in the list on the left. One line under the button says what it packs.
2. A window explains what is packed. Press **🧪 Collect**.
3. Press **📂 Show zip**. A folder opens with two new files:
   - `Testing-data-<date>-<time>.zip`: **send this file** to the friend who sent you this link, privately (in a message or an email). Never put it in a public place, such as a public chat or a comment on this page.
   - `Testing-data-<date>-<time> - KEY, keep it, do not send.txt`: **keep this file and never send it.** It turns the codes in the zip back into your real names. Keep it until your friend has looked at your results: they may ask what a code such as `N12` stands for, and you decide what to tell them.

When you send the zip, a few words help:

- what you scanned, for example "Downloads and an external drive, about 40,000 files";
- anything confusing: a button, a word or a screen you didn't understand;
- anything that looks wrong: a wrong category, or a copy suggested for removal that you would keep;
- how long it took, and anything that felt slow;
- any red message or anything that stopped, and what you pressed just before, and anything that made you worry about your files.

**Screenshots show your real folder and file names.** Only the zip hides them. If you send a screenshot, blur those names first, or describe the problem in words instead.

<details>
<summary>What is in the zip, and what is hidden</summary>

- **In the zip:**
  - the organizer's logs and its report of your scan;
  - its settings;
  - facts about your computer: the Windows, PowerShell and .NET versions, language and time zone, processor and memory, the drives involved (type, size and free space), and your browser and window size.
- **Hidden:**
  - every folder and file name is replaced by a code such as `N12`, and the same name always gets the same code. This holds everywhere in the zip, also inside the organizer's own messages and its older logs;
  - your Windows user name becomes `USER`, and your computer name becomes `COMPUTER`;
  - drive labels and drive serial numbers are hidden too.
- **Still readable:** common Windows folder names (Desktop, Downloads, Program Files…), names a camera or phone makes up (such as IMG_1234), sizes, dates, counts and the organizer's own messages. A short name of yours can also be seen where it sits inside one of the organizer's own words, such as "Ann" inside "Scanned".
- **Left out:** the list of every file the organizer has read.
- **Check it yourself:** you can open the zip before you send it. The `README.txt` inside lists every file and what it holds.

</details>

## 6. Stop it

- Press **Quit** at the top right of the page, and confirm. The page says "The organizer is closed. You can close this tab.", and the terminal window closes.
- If you close the terminal window instead, the organizer stops at once. Within about 20 seconds the page says "The organizer is no longer running".
- Closing the browser tab also works. The organizer stops by itself about 15 seconds later, or after 5 minutes if the browser closed without telling it.
- While it is moving or removing files, it doesn't stop by itself. It waits until that is finished, or until you press **Quit**.
- If you close it during a scan, the scan's progress is saved. Next time, press **▶ Continue unfinished scan**.

## 7. If something goes wrong

- **The page doesn't open.** Copy the address after `Organizer page:` from the terminal window into your browser.
- **The page says the organizer is closed or no longer running, or it stops answering.** The organizer has stopped. Start it again with **Start File Organizer**, and use the page it opens. Each start gets a new address, so an old tab doesn't work.
- **Windows Defender or another antivirus blocks or removes Start File Organizer.** Don't turn the protection off. Tell the friend who sent you this link.
- **The terminal window shows "Organizer file missing" in red.** Some files were not unpacked. Unpack the zip again with **Extract All…**, and start it from the unpacked folder.
- **A warning says "Real-path lookup is not available".** While this warning shows, the organizer moves and removes nothing. Scanning and collecting the testing data still work. Restart it once. If the warning stays, collect the testing data and send it to your friend.
- **A red box about the settings, or a note that results were "saved by an older version".** Neither should happen in a new folder. For the settings: close the terminal window, delete the file `Organize-Files.settings.json` from the organizer's folder, and start the organizer again; it writes a fresh settings file. For older results: choose your folder and scan again.

## 8. A new test version, and removing it

- **When there is a new test version,** first collect and send the testing data from the old one. Then download the new version and unpack it into a new folder, as in section 3.
- **To remove the organizer,** press **Quit**, then delete its folder and the zip you downloaded (`File-Organizer-v2-main.zip`, usually in your Downloads folder). There is nothing to uninstall. If you still need the testing data zip or the key, first copy them out of the folder `Reports\Testing data`.
- **Deleting the folder removes everything the organizer made.** Windows itself keeps small traces of any program that ran: your browser's history of the page's address and of the download, PowerShell's own log and start-up cache, and Windows' own record of programs that ran. None of them holds the names of your files.
- **If you moved or removed anything,** those items are in the Windows Recycle Bin. A folder named `_to_delete` may also be on a drive. Delete these yourself when you no longer need them.

## 9. New in this version

**2.0-beta.6:**

- When a scan can't read a file or a folder, the log now has a line for each one that says which and why. The log goes into the testing data, so the friend who sent you this link can see what was skipped and why.
- This guide now says at the top that the organizer runs only on Windows.

---

For developers: how the code is organised, how to run the tests, and how to work on it are in [DEVELOPING.md](DEVELOPING.md).
