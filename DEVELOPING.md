# Developing the File Organizer

What the organizer does, and how testers download, run and test it, is in [README.md](README.md). This page is for working on the code.

## What you need

- **Windows PowerShell 5.1** (the `powershell.exe` that comes with Windows). Not PowerShell 7.
- **Pester 3.4** for the tests.
- **A git that handles SHA-256 repositories.** This repository uses SHA-256 object IDs. Git 2.46 for Windows clones and works with it; older git versions and GitHub Desktop may fail. Testers don't need git: they use **Code → Download ZIP**.

## Files

| File | What it is |
|---|---|
| `Organize-Files.ps1` | The entry point: the default rules, then the loader that reads `src\*.ps1` in order, then the server loop (a small web server on `127.0.0.1`, a random port and a random address key). |
| `src\*.ps1` | The code, in loading order: `Settings` (reading the settings file), `Protection` (paths, protected places, partition types), `Storage` (files, hash cache, saved results, real-path lookup, the category of a zip by its name or by a look at its list of contents, and the SHA-256 of the one file a zip holds, read as a stream: `Get-ZipRealEntries`, `Get-ZipInnerHash`), `Scan` (the four steps), `Duplicates` (step 4 and its stages, with the `zips` stage right after the fingerprint stage; a zip holding one book or document and its unzipped copy make one file group with the relation `SAME_BOOK` and the badge ZIPPED; games and programs, locks), `Organize` (categories, the pass over zips that the `zips` stage runs: it sorts zipped books and documents and gives a zip holding one file the identity of that file, roles of chosen folders, scan report, plan), `TesterZip` (the testing data), `Moving`, `Duplicates-Removal` (removing duplicates, empty folders, the live list; before a copy in a `SAME_BOOK` group is removed, the file inside the zip is hashed again, and the live list waits until the `zips` stage is over) and `Server` (the routes and the page). They are read one after another at the top level of `Organize-Files.ps1` (dot-sourced, with `` ` ``, `[` and `]` in the path escaped), so they share one scope, as if it were one file. |
| `csharp\*.cs` | Three pieces of C# that PowerShell compiles when it needs them (`Add-Type -LiteralPath`): the strict JSON reader, the real-path lookup and the name coder of the testing zip. |
| `web\index.html` | The page the server serves (HTML, CSS and JavaScript in one file). `src\Server.ps1` reads it into the text that is served. |
| `Start File Organizer.bat` | Starts the `Organize-Files.ps1` next to it with `powershell.exe -NoProfile -ExecutionPolicy Bypass`: the path goes in the variable `ORGANIZER_SCRIPT` and runs through `-Command` with `` ` ``, `[` and `]` escaped, so a folder name with `[ ]` works. It passes on the script's exit code and keeps the window open if the script ends with an error. It is plain ASCII with CRLF line ends. |
| `Organize-Files.Tests.ps1` | The tests (one file). |
| `README.md` | The testers' guide. It is the repository's front page, so write it for people who are not programmers. |
| `DEVELOPING.md` | This page. |
| `.gitattributes` | Keeps LF line ends in the organizer's files when git checks them out (the `.bat` is left as it is). |
| `.gitignore` | Keeps run-time data, the settings file and testers' zips out of git. |
| `Organize-Files.settings.json` | Not in the repository. The organizer writes it next to `Organize-Files.ps1` with the built-in defaults when it is missing. It holds the rules (names, patterns, limits), and is read strictly: a mistake stops the organizer with a message. The defaults are in `Organize-Files.ps1`. |
| `Data\`, `Reports\` | Made at run time: saved results and caches; logs, reports, exported lists and testing data. Not tracked by git. |

**The organizer's folder must stay together.** `Organize-Files.ps1` stops with "Organizer file missing" when one of its files in `src`, `csharp` or `web` is not next to it. Testers get the whole repository with **Code → Download ZIP** and start `Start File Organizer.bat`. The tests and these two pages come along in that zip, and the organizer doesn't use them.

## Running it

- Double-click `Start File Organizer.bat`. It works from any folder. Its name has spaces, so a command line needs it in quotes: `"Start File Organizer.bat"` in a command prompt opened in its folder. By hand, from a folder whose path has no `[ ]`, `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Organize-Files.ps1` works too.
- **Folder names with `[ ]`:** Windows PowerShell reads `[` and `]` in a path it runs or loads as a wildcard pattern. A folder "Organizer [2]" would then run the files of a folder "Organizer 2" next to it, and an unmatched `[` would not start at all. So the start file escapes the path, the loader dot-sources each part with `` ` ``, `[` and `]` escaped, and the C# is loaded with `Add-Type -LiteralPath`. Do the same for any new file that is run or loaded by its path.
- `-NoBrowser` starts the server without opening a browser.
- `-TestMode` loads all the functions (every part) without starting the server.

## Tests

- Run `Invoke-Pester .\Organize-Files.Tests.ps1` from this folder, with Pester 3.4.
- The tests copy the whole organizer (the script and `src`, `csharp`, `web`) into a new folder `%TEMP%\organize-files-tests-<time>-<id>`, and reach it through temporary `subst` drives.
  - Several tests move and park files, but only files they create themselves in that folder.
  - The Recycle Bin call is always a stand-in, so the real Recycle Bin is never used.
- While the suite runs, it needs up to 13 free drive letters, from Z down to M.
- The test folder is kept after the run, and each run makes a new one. Delete old ones from `%TEMP%` yourself.
- Run one suite at a time: two runs would compete for the same drive letters.
- A run that was stopped can leave its `subst` drives behind. `subst` lists them, and `subst X: /D` removes one.

## Encodings and line ends

- Every `.ps1` file is UTF-8 with a byte order mark and uses LF line ends.
- The `.cs` files, `web\index.html` and the `.md` files are UTF-8 without a mark, also with LF.
- `Start File Organizer.bat` uses CRLF.
- `.gitattributes` asks git for LF in `*.ps1`, `*.cs`, `*.html`, `*.json` and `*.md`, and leaves `*.bat` as it is.

## Testing data from testers

Testers send a zip made with **🧪 Collect testing data**. Their folder and file names are replaced by codes; the key that turns the codes back stays with the tester.

- Put zips you receive into the folder `Tester zips`, which git ignores.
- Never commit a tester's zip, and never ask for the key.

## Working on it

- **Versions:** this split version is 2.0, and test releases are numbered 2.0-beta.1, 2.0-beta.2 and on. The testers' guide names the current one at its top.
- **Leave nothing outside the organizer's folder.** It writes only into its own folder (`Data`, `Reports` and the settings file): never to the Desktop, AppData or a browser download, and it makes no shortcuts. Deleting the folder must remove everything it made. Keep it that way for anything new it writes.
- **Put it in the log.** Write what the organizer does, and why it stops, to its log file, not only to the console window: testers send the log, not the console. A stop reason goes through `Write-StopReason`.
- **Dates in files are Gregorian.** Write a time that is read back later with `Get-OrganizerStamp`, whatever the PC's calendar, and read it with `ConvertFrom-OrganizerStamp`. On a PC set to the Persian calendar, a date written in the PC's own calendar doesn't read back.
- **Work on a branch and open a pull request.** Don't commit to `main` directly. Testers download `main` (Code → Download ZIP takes the default branch), so whatever is merged into `main` is what they get next.
- **This repository is public.** Don't commit real folder or file names, user names, computer names, drive labels or email addresses. Use made-up names in tests.
- **Commit with your GitHub no-reply email address,** not a private one.
