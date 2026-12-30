param([switch]$NoBrowser, [switch]$TestMode)

# A copy that was marked for removal (Quit with "Also remove the organizer from this PC") never starts again, even when the
# removal could not finish: the remover writes this file first, before it removes anything.
if ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'THIS COPY WAS MARKED FOR REMOVAL.txt') -PathType Leaf)) {
    Write-Host 'This copy of the File Organizer was marked for removal and does not start. Delete this folder. To use the organizer again, download it again.' -ForegroundColor Red
    exit 1
}

# File Organizer: finds duplicates and sorts files into folders (Windows PowerShell 5.1, localhost only)
#
# Dry run first: scanning only reads. Nothing is moved or removed until you confirm on the page.
# A removed item goes to the Recycle Bin; when its Recycle Bin cannot take it, to _to_delete on its own drive (setting
# UseToDeleteFolder), and otherwise it stays where it is. One copy of every duplicate group always stays. The one thing
# deleted for good is the organizer's own folder, after Quit with "Also remove the organizer from this PC".
# Everything is logged to the Reports folder next to this script (log file + decision CSVs).

# The version: on the console, on the page, in the log and in the testing data. A test release changes it here, together
# with the version README.md and CONTRIBUTING.md name at their top (a test checks that the three are the same).
$script:OrganizerVersion = '2.0-beta.19'

# ================================ SETTINGS ================================
$Settings = @{
    # How folders are compared. 'ignore_folder_name' (default): a folder's own name never matters, but the
    # names of the files and subfolders inside it do. 'match_folder_name': the folder's own name must match too.
    FolderNameMode         = 'ignore_folder_name'
    # Also report folders that hold the same files under different names inside them, marked
    # "same content, different inner names". Nothing in such a match is ticked for you.
    MatchRenamedContent    = $true
    # Two folders that share at least this % (by size) of one folder's files, but where neither sits
    # entirely inside the other, are shown as an overlap row, with their duplicate files under it.
    # A folder counts as a duplicate only when 100% of its content is the same as, or inside, the other
    # folder, so an overlapping folder is never removed, whatever this value is. With 100 (the default),
    # partly shared folders are shown as a pair row instead; their duplicate files are listed the same way.
    MostlyDuplicatePercent = 100
    # Drives whose copy is preferred as the one to keep, best first, for example @('F:', 'H:').
    KeepDrivePreference    = @()
    # Folders with these names belong to a project, game or program. They and everything inside them are
    # locked: only the whole project, game or program can be removed.
    ProtectedSegments      = @('node_modules', '.git', '.svn', '.hg', '.vs', '.idea', '.gradle', 'Assets', 'Library', 'ProjectSettings', 'Packages', 'bin', 'obj', 'build', 'builds', 'dist', 'saves', 'SaveGames', '__pycache__', 'venv', '.venv', 'DO_NOT_EDIT', 'src', 'lib', 'include', 'plugins', 'resources', 'res', 'sound', 'sounds', 'maps', 'models', 'materials', 'textures', 'cfg', 'gfx', 'engine')
    # Never removed, nor anything inside them, nor a folder that holds one.
    NeverRemoveNames       = @('dont remove please')
    # Folders with fewer files than this are not compared as folders (their files still are). With 1, two
    # folders that each hold the same single file are one folder row, not a file row.
    MinFolderFiles         = 1
    # Ignored when comparing, so they never stop two folders from matching.
    JunkFiles              = @('Thumbs.db', 'desktop.ini', '.DS_Store', 'ehthumbs.db')
    # Never removed, nor anything inside them, at any depth. They are never scanned or moved at any depth either,
    # except Windows, Program Files and Program Files (x86): those are left out only where they belong to Windows
    # (a Windows folder that holds System32, and Program Files at the top of a drive or next to such a Windows
    # folder), so a folder that only has the name (Unity's Editor\Windows) is scanned and moves with its holder.
    # The patterns also protect numbered Trash directories. AppData holds every program's settings and caches.
    # Windows, Program Files, Program Files (x86), System Volume Information, $RECYCLE.BIN, WindowsApps and
    # AppData are protected even when this list leaves them out.
    ProtectedFolderNames   = @('Windows', 'Program Files', 'Program Files (x86)', 'System Volume Information', '$RECYCLE.BIN', 'WindowsApps', 'AppData', '.Trash-1000')
    ProtectedFolderPatterns = @('^\.Trash-\d+$')
    # Skipped only when they sit directly on a drive (for example D:\Intel). Folders with these names deeper down
    # are scanned normally. On a drive or folder that holds Windows, its own system folders and files (ProgramData,
    # Recovery, pagefile.sys...) are always left out, whatever this list says.
    SkipAtDriveRoot        = @('ProgramData', 'Recovery', 'PerfLogs', 'Boot', 'EFI', 'Config.Msi', 'MSOCache', 'OneDriveTemp', 'Intel', 'AMD', 'NVIDIA', 'inetpub', '$WinREAgent', '$Windows.~BT', '$Windows.~WS', '$SysReset', '$GetCurrent', 'Windows.old', '_to_delete')
    # Bytes read from the start and from the end of a file for the quick partial hash.
    PartialHashBytes       = 65536
    # Folder classification is "sure" when the best score is at least this high and this far ahead.
    ClassifySureScore      = 60
    ClassifySureMargin     = 20
    # A folder with a program in it and at least this size gets extra points as a game.
    LargeGameBytes         = 4GB
    # Free space kept spare on a destination drive; moving pauses when a move would go below it.
    FreeSpaceMarginBytes   = 200MB
    # During a scan, checked files are saved this often, so a crash, restart or power cut loses
    # at most this much work. "Continue unfinished scan" then reuses everything already checked.
    CheckpointMinutes      = 2
    # Where the switch "Prevent sleep" starts for each scan, move or removal: true keeps Windows from going to sleep by
    # itself while one runs (not while it is paused), until the user turns the switch off; false starts it off.
    KeepAwakeWhileScanning = $true
    # How many differing files to list under a folder match (files only in this folder).
    MaxDifferingFilesShown = 300
    # How many files to list that exist only in the other folder of a match.
    MaxOnlyInOtherShown    = 100
    # How many duplicate groups the page and the HTML report show per category, biggest savings first.
    # Big drives can have hundreds of thousands; the CSV next to the report always lists them all.
    MaxGroupsShownPerCategory = 1000
    # When the Recycle Bin cannot take an item (too big, or no Recycle Bin on that drive), move it to
    # <drive>:\_to_delete\<date>\... on the same drive instead of leaving it. $false = leave it alone.
    UseToDeleteFolder      = $true

    # ---- rules for judging duplicates (all regular expressions are case-insensitive)
    # Lists of words are kept per language: "en" English, "ua" Ukrainian, "ru" Russian, and "any" for names
    # that are the same in every language (camera folders, years). Another language is one more key.
    # Whole folder names that say little about what they hold; an optional " (n)" or copy mark counts too.
    GenericNames           = [ordered]@{
        any = @('dcim', 'tmp', '\d{3}(andro|apple|canon|_?pana|msdcf|nikon|olymp)\w*')
        en  = @('new folder', 'untitled', 'downloads?', 'desktop', 'camera( roll)?', 'tocheck', 'to check', 'trash', 'temp', 'old', 'backup', 'misc', 'stuff', 'unsorted', 'phone', 'flash', 'some')
        ua  = @('нова папка', 'без назви', 'завантаження', 'робочий стіл', 'камера', 'перевірити', 'кошик', 'смітник', 'тимчасов[еі]', 'стар[еі]', 'резервна копія', 'бекап', 'різне', 'всяке', 'несортоване', 'невідсортоване', 'телефон', 'флешка', 'відео з фотіка')
        ru  = @('новая папка', 'без названия', 'загрузки', 'рабочий стол', 'камера', 'проверить', 'корзина', 'мусор', 'временн(ое|ые)', 'стар(ое|ые)', 'резервная копия', 'бэкап', 'бекап', 'разное', 'всякое', 'несортированное', 'неотсортированное', 'телефон', 'флешка', 'видео с фотика')
    }
    # Library folders hold other folders: neither descriptive nor a unit.
    LibraryNames           = [ordered]@{
        en = @('pictures', 'my pictures', 'photos?', 'images', 'videos?', 'music', 'documents', 'my documents', 'files', 'media', 'users?', 'public')
        ua = @('фото', 'фотки', 'фотографії', 'зображення', 'відео', 'музика', 'документи', 'мої документи', 'файли', 'медіа')
        ru = @('фото', 'фотки', 'фотографии', 'изображения', 'видео', 'музыка', 'документы', 'мои документы', 'файлы', 'медиа')
    }
    # Chosen folders with these names are containers: catch-all folders whose items are sorted one by one. Any
    # other chosen folder (a backup, a flash-drive copy, an old profile) is a group: one item that moves whole.
    # Whole names, as in GenericNames. Drives, your Windows user folders, library names and folders of games or
    # programs are containers too.
    ContainerNames         = [ordered]@{
        en = @('new folder', 'untitled', 'downloads?', 'desktop', 'unsorted', 'misc', 'stuff', 'temp', 'tmp', 'inbox', 'to ?sort', 'to ?check', 'other', 'various', 'trash')
        ua = @('нова папка', 'без назви', 'завантаження', 'робочий стіл', 'несортоване', 'невідсортоване', 'різне', 'всяке', 'тимчасов[еі]', 'вхідні', 'розібрати', 'перевірити', 'інше', 'кошик', 'смітник')
        ru = @('новая папка', 'без названия', 'загрузки', 'рабочий стол', 'несортированное', 'неотсортированное', 'разное', 'всякое', 'временн(ое|ые)', 'входящие', 'разобрать', 'проверить', 'другое', 'корзина', 'мусор')
    }
    # Words that make a name descriptive (an event or a season). They count inside longer names too, joined
    # by spaces, "_", "-" or digits ("summer_2019", "Літо2019"), but not as part of another word ("Fallout").
    EventWords             = [ordered]@{
        en = @('spring', 'summer', 'autumn', 'fall', 'winter', 'birthday', 'wedding', 'vacation', 'holiday', 'trip', 'travel', 'party', 'christmas', 'new year', 'graduation', 'internship')
        ua = @('весна', 'літо', 'осінь', 'зима', 'день народження', 'весілля', 'відпустка', 'канікули', 'свято', 'поїздка', 'подорож', 'вечірка', 'різдво', 'новий рік', 'випускний', 'практика')
        ru = @('весна', 'лето', 'осень', 'зима', 'день рождения', 'свадьба', 'отпуск', 'каникулы', 'праздник', 'поездка', 'путешествие', 'вечеринка', 'рождество', 'новый год', 'выпускной', 'практика')
    }
    # A year in a name (1950 to 2049, not part of a longer number) makes the name descriptive, as those words do.
    YearPattern            = '(?<!\d)(19[5-9]\d|20[0-4]\d)(?!\d)'
    # Names a camera, a phone or a website made up (IMG_1234, IMG_20190101_123456, IMG-20190101-WA0001,
    # 20161219_182622...).
    MachineNamePattern     = '^(\d{8}_\d{6}|\d{6,}|(img|dsc|dscn|sdc|mvi|vid|video|wp|pxl|screenshot)[_-]?\d{3,}([_-]\d+)*([_-]wa\d+)?)$'
    # Names that mark a copy: "- Copy", "(1)", "Copy of", "PhotosCopy", "- копія", "- копия".
    # "(2019)" is a year, not a copy. The marks of older Windows and macOS ("Copy (2) of X", "Копия X", "X copy 2")
    # are built in ($script:StandingCopyMarks in src\Settings.ps1): this list adds to them and cannot take them away.
    CopyNamePatterns       = [ordered]@{
        any = @('\s?\(\d{1,2}\)$')
        en  = @('\s-\s?copy(\s?\(\d+\))?$', '^copy of\s', '[\s_-]copy$', '\scopy\s?\(\d+\)$', '(?-i:(?<=\p{Ll})Copy\d*)$')
        ua  = @('\s-\s?копія(\s?\(\d+\))?$')
        ru  = @('\s-\s?копия(\s?\(\d+\))?$')
    }
    # Personal papers: shown for review only, never ticked for you.
    PersonalPaperPatterns  = [ordered]@{
        en = @('passport', '\bssn\b', 'social.?security', '\btax(es)?\b', '\bw-?2\b', '\b1040\b', '\b1099\b', '\bi-?(864|130|485|765|131|129|751|94)\b', 'uscis', 'immigra', 'green.?card', '\bvisa\b', 'medical', 'insurance', 'bank.?statement', '\breceipts?\b', 'resume', 'résumé', '\bcv\b', 'fafsa', 'birth.?cert', 'driver.?s?.?licen[cs]e', '\bid.?card\b', 'hpscans?')
        ua = @('паспорт', 'податк', 'медич', 'страхов', 'виписк', 'квитанц', 'резюме', 'свідоцтв', 'посвідч', '\bвіза\b')
        ru = @('паспорт', 'налог', 'медиц', 'страхов', 'выписк', 'квитанц', 'резюме', 'свидетельств', 'удостовер', '\bвиза\b')
    }
    # A folder named like this is one unit (a lab, a version, a project).
    UnitNamePatterns       = [ordered]@{
        any = @('\bv\d+(\.\d+)*\b')
        en  = @('^lab[\s_-]?\d', '\blab\s?\d', '\bversion\b', '\bassignment', '\bhomework', '\bhw\s?\d', '\bproject\b')
        ua  = @('^лаб(а|ораторна)?[\s_-]?\d', '\bлаб(а|ораторна)?\s?\d', '\bверсія\b', '\bзавдання\b', '\bдомашн', '\bпро[єе]кт\b')
        ru  = @('^лаб(а|ораторная)?[\s_-]?\d', '\bлаб(а|ораторная)?\s?\d', '\bверсия\b', '\bзадани[ея]\b', '\bдомашн', '\bпроект\b')
    }
    # A folder holding one of these is a project (one unit).
    ProjectFolderMarkers   = @('.git', '.svn', '.hg', '.vs', '.idea', '.vscode', '.gradle', 'nbproject', 'ProjectSettings')
    ProjectFileMarkers     = @('package.json', 'build.gradle', 'build.gradle.kts', 'settings.gradle', 'gradlew', 'pom.xml', 'CMakeLists.txt', 'Makefile', 'Cargo.toml', 'go.mod', 'setup.py', 'pyproject.toml', 'requirements.txt', 'composer.json', '.project', '.classpath', 'Gemfile', 'project.godot')
    ProjectExtensions      = @('.sln', '.csproj', '.vcxproj', '.vbproj', '.fsproj', '.uproject', '.yyp', '.iml', '.pro')
    # ---- games and programs. Each one is a unit: it is only ever removed or moved whole, the files inside
    # it are never compared with each other (language packs, shared sounds), and whole copies of it still are.
    # A folder holding one of these files is a game (* and ? are wildcards).
    GameFileMarkers        = @('unityplayer.dll', 'gameassembly.dll', 'unitycrashhandler32.exe', 'unitycrashhandler64.exe', 'steam_api.dll', 'steam_api64.dll', 'steam_appid.txt', 'galaxy.dll', 'galaxy64.dll', 'goggame-*.info', 'eossdk-win32-shipping.dll', 'eossdk-win64-shipping.dll', 'uplay_r1_loader.dll', 'uplay_r1_loader64.dll', 'binkw32.dll', 'binkw64.dll', 'bink2w32.dll', 'bink2w64.dll', 'fmod.dll', 'fmodex.dll', 'fmodex64.dll', 'fmod_event.dll', 'physxloader.dll', 'physx3_x86.dll', 'physx3_x64.dll')
    # A folder holding a subfolder with one of these names is a game (launcher and anti-cheat folders).
    GameFolderMarkers      = @('__Installer', '_CommonRedist', 'EasyAntiCheat', 'BattlEye')
    # A folder with a subfolder of one of these names that holds a program (.exe) is the top of a game or
    # program, such as Dragon Age Origins\bin_ship\DAOrigins.exe.
    ProgramBinFolders      = @('bin', 'bin32', 'bin64', 'bin_ship', 'bin_x86', 'bin_x64', 'bin_win32', 'bin_win64', 'binaries', 'x86', 'x64', 'win32', 'win64')
    # Folders where games are installed. Each folder right inside one that holds a program is one game.
    # Folder names, or the end of a path such as "steamapps\common".
    GameLibraryNames       = [ordered]@{
        en = @('Games', 'GOG Games', 'GOG Galaxy\Games', 'Epic Games', 'Origin Games', 'EA Games', 'XboxGames', 'Rockstar Games', 'steamapps\common', 'Ubisoft Game Launcher\games', 'Amazon Games\Library')
        ua = @('Ігри')
        ru = @('Игры')
    }
    # Folders where programs are kept. Each folder right inside one that holds a program is one program.
    AppLibraryNames        = [ordered]@{
        en = @('Programs', 'Apps', 'PortableApps', 'Portable Apps', 'Portable', 'Software', 'Soft', 'Tools', 'Utilities', 'Utils')
        ua = @('Програми', 'Софт', 'Утиліти')
        ru = @('Программы', 'Софт', 'Утилиты')
    }
    # Folders where games keep their saves, settings and add-ins, away from the game's own folder. Each folder
    # right inside one (Documents\BioWare\Dragon Age) is part of that game: nothing in it is compared with the
    # rest of it or removed on its own, and it is never moved away from where the game looks for it. The end
    # of a path; games give these folders the same names in every language.
    GameDataFolders        = [ordered]@{
        any = @('Documents\BioWare', 'Documents\My Games', 'Documents\Electronic Arts', 'Documents\Paradox Interactive', 'Documents\Rockstar Games', 'Saved Games')
    }
}
# ==========================================================================

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- the parts of the organizer
# This file starts the organizer. Its code is in src\*.ps1, read here one after the other at the top level of this
# script, so every function and $script: variable is where it was when the organizer was one file. Three pieces of C#
# are in csharp\*.cs (each is loaded by the part that uses it) and the pages are web\index.html and web\review.html (the
# photo review), read by src\Server.ps1 with the styles and the page code they share (web\common.css, web\common.js) put
# into each.
$script:AppScript = $PSCommandPath
$script:AppRoot = $PSScriptRoot
# Everything the organizer makes goes into its own folder. Run as text (pasted, or a selection run in an editor), it
# has no file and so no folder: it stops here, before anything is read or made.
if ([string]::IsNullOrWhiteSpace($script:AppRoot)) { throw 'The organizer must be started from its folder: double-click "Start File Organizer.bat" there. It does not run as pasted or selected text, because it keeps everything it makes in its own folder.' }
# A PC whose security policy limits PowerShell (Constrained Language mode) cannot run the organizer: its parts use classes
# and compiled C#, which that mode refuses with an error that names neither. Said in words here, before any part is read.
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "File Organizer can't run on this PC: PowerShell is limited here (Constrained Language mode, set by the PC's security policy, such as AppLocker, Device Guard or a work or school policy). Nothing was changed. Ask whoever manages this PC, or use another PC." -ForegroundColor Red
    exit 1
}
$script:SourceParts = @('Settings', 'Protection', 'Storage', 'Scan', 'Duplicates', 'Organize', 'TesterZip', 'Moving', 'Duplicates-Removal', 'Remover', 'Removal', 'Photos', 'Server') | ForEach-Object { Join-Path $script:AppRoot "src\$_.ps1" }
$script:PartFiles = @($script:SourceParts) + @('OrganizerJson', 'OrganizerPhysical', 'OrganizerNameCoder' | ForEach-Object { Join-Path $script:AppRoot "csharp\$_.cs" }) + @('index', 'review' | ForEach-Object { Join-Path $script:AppRoot "web\$_.html" }) + @('common.css', 'common.js' | ForEach-Object { Join-Path $script:AppRoot "web\$_" })
# `exit` inside a part ends only that part, so a part that must stop the organizer sets ExitNow (a settings file that is broken).
$script:ExitNow = 0
foreach ($partFile in $script:PartFiles) {
    if (-not (Test-Path -LiteralPath $partFile -PathType Leaf)) { Write-Host "Organizer file missing: $partFile (keep the whole organizer folder together: Organize-Files.ps1, src, csharp and web)" -ForegroundColor Red; exit 1 }
}
# A path that is run is a pattern to PowerShell: escaped, a folder such as "Organizer [2]" runs its own parts, not
# those of a folder "Organizer 2" next to it (and an unmatched "[" is no error). A backtick is escaped too, which
# WildcardPattern.Escape leaves as it is in Windows PowerShell.
foreach ($sourcePart in $script:SourceParts) { . ($sourcePart -replace '[`\[\]]', '`$0'); if ($script:ExitNow) { exit $script:ExitNow } }


# ---------------------------------------------------------------- server loop

if ($TestMode) { return }

# The console window: no QuickEdit while the organizer runs, set back when it ends (src\Server.ps1).
$script:ConsoleWas = Set-OrganizerConsole
$script:Listener = $null
$client = $null
# One organizer per folder (src\Server.ps1): a second start from this folder does not run next to the one that runs. A
# copy loaded with -TestMode never takes the folder's mutex. Until the server's own try below takes over, any way out (an
# error, Ctrl+C, exit) lets go of it here: run by hand in a console, the process lives on and would keep it.
$serverRuns = $false
try {
    $script:Instance = Enter-OrganizerInstance (Get-OrganizerInstanceName $script:AppRoot)
    # Held by another: this start opens the page of the one that runs, or says why it does not (src\Server.ps1). Not while
    # the folder is being removed: the remover holds the mutex then.
    if (-not $script:Instance.Runs -and -not (Test-OrganizerRemoved)) {
        $secondStart = Get-SecondStart $script:Instance
        if ($secondStart.Code) { Write-Host $secondStart.Text -ForegroundColor Yellow } else { Write-Host $secondStart.Text }
        if ($secondStart.Url) { Write-Host "Organizer page: $($secondStart.Url)"; if (-not $NoBrowser) { Open-BrowserPage $secondStart.Url } }
        if ($null -ne $secondStart.Code) { exit $secondStart.Code }
    }
    if (Test-OrganizerRemoved) { Write-Host $script:RemovalMarkerText -ForegroundColor Red; exit 1 }
    Publish-OrganizerPage 'starting'
    $serverRuns = $true
} finally {
    if (-not $serverRuns) { Exit-OrganizerInstance; Restore-OrganizerConsole $script:ConsoleWas }
}

try {
    # Partition types are read in the background from the start, so the first browse finds them read.
    Sync-PartitionTypes 0
    $script:Token = [Guid]::NewGuid().ToString('N')
    $script:Html = $script:Html.Replace('__SESSION__', $script:Token)
    $script:ReviewHtml = $script:ReviewHtml.Replace('__SESSION__', $script:Token)
    Import-ScanResults
    Read-InterruptedMove
    Sync-KeepInPlace
    # Whether an earlier run left something for "Collect testing data" to send: looked for once, here.
    $script:TestingEarlier = Find-EarlierTestingData
    $script:Listener = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $script:Listener.Start()
    $port = ([Net.IPEndPoint]$script:Listener.LocalEndpoint).Port
    $url = "http://127.0.0.1:$port/$($script:Token)/"
    if ($script:SettingsNote) { Write-Log $script:SettingsNote }
    foreach ($line in $script:SettingsSummary) { Write-Log $line }
    foreach ($note in $script:RetiredNotes) { Write-Log $note }
    Write-SettingsWarning
    Write-PhysicalLookupWarning
    foreach ($unknownSetting in $script:UnknownSettings) {
        Write-Log "WARNING: Unknown setting '$($unknownSetting.Name)' ignored; closest valid key: '$($unknownSetting.Closest)'."
    }
    if ($script:Instance.Error) { Write-Log "WARNING: The organizer could not make sure that it is the only one running from this folder ($($script:Instance.Error)). It runs anyway; do not start it a second time from this folder." }
    elseif ($script:Instance.Abandoned) { Write-Log 'The organizer that ran before from this folder ended without stopping (its window was closed, or it ended on an error).' }
    Write-Log "File Organizer $($script:OrganizerVersion) started (localhost port $port)."
    Publish-OrganizerPage 'running' $url
    # Last on the console, after any warning, so it is what the window shows: the version, the page, the log, how to stop.
    Write-Host ''
    Write-Host "File Organizer $($script:OrganizerVersion) is running on this PC only (listening on 127.0.0.1:$port; no network interface is opened)."
    Write-Host "Organizer page: $url" -ForegroundColor Green
    Write-Host "Log file: $($script:LogPath)"
    Write-Host 'To stop it, click Quit on the page. Keep this window open while the organizer runs.'
    if (-not $NoBrowser) { Open-BrowserPage $url }

    while (-not $script:StopServer) {
        # After every request and every slice of work: Prevent sleep follows the run that is going on (or none).
        Sync-PreventSleep
        # The page closed, or no sign of it for five minutes: the reason goes to the console and the log.
        if (Test-SelfStop) { break }
        if (-not $script:Listener.Pending()) {
            # Background work runs between requests in short slices so the page stays responsive.
            $worked = $false
            if ($script:ApplyJob -and $script:ApplyJob.Phase -eq 'moving') { $worked = Invoke-ApplyStep }
            elseif (Test-DedupeRunning) { $worked = Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 150 }
            elseif (Test-ScanRunning) { $worked = Invoke-ScanSlice 150 }
            if (-not $worked) { Start-Sleep -Milliseconds 60 }
            continue
        }
        $client = $script:Listener.AcceptTcpClient()
        $client.ReceiveTimeout = 5000
        try {
            $request = Read-HttpRequest $client
            if ($null -eq $request) { continue }
            $rawPath = ($request.Target -split '\?', 2)[0]
            $decodedPath = [Uri]::UnescapeDataString($rawPath)
            $prefix = '/' + $script:Token
            if (-not $decodedPath.StartsWith($prefix, [StringComparison]::Ordinal) -or
                ($decodedPath.Length -gt $prefix.Length -and $decodedPath[$prefix.Length] -ne '/')) {
                Write-HttpResponse $request.Stream 404 'application/json; charset=utf-8' '{"error":"Not found"}'
                continue
            }
            $route = $decodedPath.Substring($prefix.Length)
            if ([string]::IsNullOrEmpty($route)) { $route = '/' }
            try {
                $response = Get-ApiResponse $route $request.Method $request.Body
                Write-HttpResponse $request.Stream $response.Status $response.Type $response.Body $response.Policy
            } catch {
                $message = $_.Exception.Message
                Write-Host "Request failed: $message"
                Write-Log "Request $route failed: $message"
                Write-HttpResponse $request.Stream 400 'application/json; charset=utf-8' (ConvertTo-JsonResponse ([pscustomobject]@{ Error = $message; Fatal = [bool]$script:SettingsFatal }))
            }
        } catch {
            Write-Host "Local request error: $($_.Exception.Message)"
            try { Write-HttpResponse $client.GetStream() 400 'application/json; charset=utf-8' '{"error":"Bad request"}' } catch {}
        } finally {
            $client.Close()
            $client = $null
            $script:LastHeartbeat = Get-Date
        }
    }
} catch {
    # An error that ends the server: its text goes to the log too, then on as before (the console shows it, exit code 1).
    Write-StopReason "The organizer stopped after an error: $($_.Exception.Message)" -LogOnly
    throw
} finally {
    # A second start from now on waits for this one to stop (src\Server.ps1).
    Publish-OrganizerPage 'stopping'
    if ($client) { $client.Close() }
    if ($script:Listener) { $script:Listener.Stop(); $script:Listener = $null }
    Stop-OrganizerWork
    Write-Host 'File Organizer server stopped.'
    # From here on, another start from this folder runs (src\Server.ps1).
    Exit-OrganizerInstance
    # Last: the console window as it was before the organizer started.
    Restore-OrganizerConsole $script:ConsoleWas
}
# A settings file that broke while the server ran: exit code 1 keeps the window of "Start File Organizer.bat" open.
if ($script:SettingsFatal) { exit 1 }
