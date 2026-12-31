# ---------------------------------------------------------------- removing the organizer's own folder
# These functions use nothing of the organizer's state, so the same text runs in two places: in the organizer (to say
# whether its folder may be removed: Get-RemovalPlan) and, as a script of its own in a new folder under %TEMP%, after the
# organizer has quit (Invoke-OrganizerRemoval). The script is this file plus one line that calls it, so the file holds
# plain ASCII only.
# What it removes: the organizer's own items in the folder (its program files, its settings, Data, Reports). What it
# never removes: a name it does not know (the folder then stays, with those names in it), anything behind a link,
# junction or mount point (any of them in the organizer's own folders or at the top refuses the whole removal and is never followed; a folder the organizer does not know is not looked into and stays), a drive root,
# the Desktop, Documents, Downloads, Pictures, Music, Videos, the profile and its parent, Windows, Program Files, ProgramData, AppData, a
# folder with a .git folder in it. The delete is permanent (not the Recycle Bin): the one exception, for the
# organizer's own folder only.

$script:RemovalMarkerName = 'THIS COPY WAS MARKED FOR REMOVAL.txt'
$script:RemovalNoteName = 'FILE ORGANIZER REMOVAL NOTE.txt'
$script:RemovalMarkerText = 'This copy of the File Organizer was marked for removal and does not start. Delete this folder. To use the organizer again, download it again.'
# The names the organizer's own folder holds at the top, and its program files by exact name (RemovalCodeFiles). Data and
# Reports are its run-time folders: only the names it writes there (RemovalRunFiles, RemovalRunDirs) are its own.
$script:RemovalTopFiles = @('Organize-Files.ps1', 'Organize-Files.settings.json', 'Start File Organizer.bat', 'README.md', 'USER-GUIDE.md', 'DEVELOPING.md', 'Organize-Files.Tests.ps1', '.gitattributes', '.gitignore', $script:RemovalMarkerName, $script:RemovalNoteName)
$script:RemovalCodeFolders = @('csharp', 'src', 'web')
$script:RemovalRunFolders = @('Data', 'Reports')
# The program files, by exact name (the list of the loader in Organize-Files.ps1: PartFiles; a test compares the two). A
# file of a friend's in src, csharp or web, whatever its kind, is not one of them and stays.
$script:RemovalCodeFiles = @('src\Settings.ps1', 'src\Protection.ps1', 'src\Storage.ps1', 'src\Scan.ps1', 'src\Duplicates.ps1', 'src\Organize.ps1', 'src\TesterZip.ps1', 'src\Moving.ps1',
    'src\Duplicates-Removal.ps1', 'src\Remover.ps1', 'src\Removal.ps1', 'src\Photos.ps1', 'src\Server.ps1', 'csharp\OrganizerJson.cs', 'csharp\OrganizerPhysical.cs', 'csharp\OrganizerNameCoder.cs',
    'web\index.html', 'web\review.html', 'web\common.css', 'web\common.js')
# The names the organizer writes in Data and Reports, as paths relative to its folder (a person's own file there, such as
# notes.txt or budget.json, is not one of them and stays). From the code that writes them: the hash cache, the last scan,
# the list of folders not to move (and its exceptions), the record of a move to another drive (with its temporary files, and one set aside as
# damaged), the saved results and the scan state (folders,
# with the tables and JSON inside), the logs, the reports and lists of a scan, of removing and of moving, the testing data
# (with the half-written files of its zip), and the saved copies of a scan (Baselines).
$script:RemovalRunFiles = @(
    '^Data\\hash-cache\.tsv(\.tmp)?$', '^Data\\last-scan\.json(\.tmp)?$', '^Data\\keep-in-place(-except)?\.json(\.bak|\.tmp)?$', '^Data\\moving\.json(\.tmp|\.mend|\.damaged-\d{8}-\d{6})?$',
    '^Reports\\FileOrganizer-\d{8}-\d{6}\.log$', '^Reports\\FileOrganizer-[A-Za-z]+-\d{8}-\d{6}\.txt$', '^Reports\\Decisions-[A-Za-z]+-\d{8}-\d{6}\.csv$',
    '^Reports\\Selected-Duplicates-\d{8}-\d{6}\.csv$', '^Reports\\Scan-Report-\d{8}-\d{4}(-duplicates\.csv|\.html)$',
    '^Reports\\Testing data\\Testing-data-\d{8}-\d{6}(-\d+)?(\.zip| - KEY, keep it, do not send\.txt|\.[0-9a-f]{8}\.partial(\.key)?)$')
# Folders: the mode says what is inside. data: only tables, JSON and their .tmp; run: names from the lists; any: all (the
# saved copy of a scan holds copies of the organizer's own files).
$script:RemovalRunDirs = @(
    @{ Pattern = '^Data\\(results|scan-state)(\.tmp)?$'; Mode = 'data' }, @{ Pattern = '^Reports\\Testing data$'; Mode = 'run' },
    @{ Pattern = '^Reports\\Baselines$'; Mode = 'run' }, @{ Pattern = '^Reports\\Baselines\\Scan-\d{8}-\d{4}(-\d+)?$'; Mode = 'any' })
$script:RemovalDataExtensions = @('.tsv', '.json', '.tmp')

function Test-RemovalInside([string]$Path, [string]$Folder) {
    $a = $Path.TrimEnd('\'); $b = $Folder.TrimEnd('\')
    return ($a.Equals($b, [StringComparison]::OrdinalIgnoreCase) -or $a.StartsWith($b + '\', [StringComparison]::OrdinalIgnoreCase))
}

# Folders that are never removed, and folders nothing inside is removed from, as this PC names them (plus $Extra).
function Get-RemovalNeverFolders([string[]]$Extra = @()) {
    $never = New-Object 'System.Collections.Generic.List[string]'
    foreach ($special in 'Desktop', 'DesktopDirectory', 'MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos', 'UserProfile', 'ProgramFiles', 'ProgramFilesX86', 'Windows', 'System', 'CommonApplicationData', 'LocalApplicationData', 'ApplicationData') {
        try { $path = [Environment]::GetFolderPath($special) } catch { $path = $null }
        if ($path) { [void]$never.Add($path.TrimEnd('\')) }
    }
    foreach ($path in @($env:USERPROFILE, $env:SystemRoot, $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) + @($Extra)) { if ($path) { [void]$never.Add($path.TrimEnd('\')) } }
    # AppData itself (the folder that holds Local and Roaming).
    try { $local = [Environment]::GetFolderPath('LocalApplicationData'); if ($local) { $appData = [IO.Path]::GetDirectoryName($local.TrimEnd('\')); if ($appData) { [void]$never.Add($appData.TrimEnd('\')) } } } catch {}
    # The default Downloads folder by name too, in case Windows does not say where it is.
    foreach ($userHome in @($env:USERPROFILE, [Environment]::GetFolderPath('UserProfile'))) { if ($userHome) { [void]$never.Add((Join-Path $userHome 'Downloads').TrimEnd('\')) } }
    $userProfile = $env:USERPROFILE
    if ($userProfile) { $parent = [IO.Path]::GetDirectoryName($userProfile.TrimEnd('\')); if ($parent) { [void]$never.Add($parent.TrimEnd('\')) } }
    return @($never | Select-Object -Unique)
}
function Get-RemovalNoInside {
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($special in 'Windows', 'ProgramFiles', 'ProgramFilesX86', 'CommonApplicationData') { try { $path = [Environment]::GetFolderPath($special) } catch { $path = $null }; if ($path) { [void]$list.Add($path.TrimEnd('\')) } }
    if ($env:SystemRoot) { [void]$list.Add($env:SystemRoot.TrimEnd('\')) }
    return @($list | Select-Object -Unique)
}

# Why a link is refused. A file that OneDrive (or another sync program) keeps online carries the same attribute as a
# link, so it is named as such: the removal is refused, as for a link, but the sentence says what to do.
function Get-RemovalLinkText([string]$Rel, [IO.FileAttributes]$Attributes) {
    $cloud = [int]$Attributes -band (0x40000 -bor 0x400000 -bor 0x1000)
    if ($cloud) { return "'$Rel' carries a mark that sync programs such as OneDrive use for files kept online, and it is treated as a link, so nothing is removed from this folder. Move the organizer out of the synced folder, or delete it by hand." }
    return "'$Rel' is a link, junction or mount point; nothing is removed through one."
}

# What would be removed from $Folder: an object with Refusal (why nothing may be removed, or $null), Files and Dirs (full
# paths of the organizer's own items), Unknown (names, relative to the folder, that are not its own and stay) and Folder
# (the full path). Nothing is changed. Order of the checks: the names that must never go first, so a folder such as the
# Desktop is never even looked into.
# The folders OneDrive keeps on this PC (the account folders Windows names). The organizer does not remove a folder in
# them (decided for now: nothing that OneDrive keeps is moved or removed): every item OneDrive keeps is a link to Windows.
$script:RemovalOneDriveText = 'This folder is in OneDrive. The organizer does not remove folders that OneDrive keeps; delete it by hand.'
function Get-RemovalOneDriveRoots {
    $roots = New-Object 'System.Collections.Generic.List[string]'
    foreach ($path in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) { if ($path -and $path.Trim()) { [void]$roots.Add($path.Trim().TrimEnd('\')) } }
    return @($roots)
}

function Get-RemovalPlan([string]$Folder, [string]$ExpectedReal = '', [string[]]$Extra = @(), [string[]]$OneDriveRoots = $null) {
    $plan = [pscustomobject]@{ Refusal = $null; Folder = $null; Files = (New-Object 'System.Collections.Generic.List[string]'); Dirs = (New-Object 'System.Collections.Generic.List[string]'); Unknown = (New-Object 'System.Collections.Generic.List[string]') }
    try {
        $full = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
        $plan.Folder = $full
        if ($ExpectedReal -and -not $full.Equals($ExpectedReal.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { $plan.Refusal = "The folder is not where it was when the removal was checked ($full, was $ExpectedReal)."; return $plan }
        if ([IO.Path]::GetPathRoot($full).TrimEnd('\').Equals($full, [StringComparison]::OrdinalIgnoreCase)) { $plan.Refusal = "$full is a whole drive."; return $plan }
        if ($null -eq $OneDriveRoots) { $OneDriveRoots = @(Get-RemovalOneDriveRoots) }
        foreach ($oneDrive in @($OneDriveRoots | Where-Object { $_ })) {
            $root = [IO.Path]::GetFullPath($oneDrive).TrimEnd('\')
            if ($full.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { $plan.Refusal = $script:RemovalOneDriveText; return $plan }
        }
        foreach ($never in @(Get-RemovalNeverFolders $Extra)) {
            if ($full.Equals($never, [StringComparison]::OrdinalIgnoreCase)) { $plan.Refusal = "$full is a folder of the user or of Windows (Desktop, Documents, Downloads, Pictures, Music, Videos, the profile, AppData, ProgramData, Windows, Program Files), not the organizer's own."; return $plan }
            if ($never.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase)) { $plan.Refusal = "$full holds $never, so it is not the organizer's own folder."; return $plan }
        }
        foreach ($noInside in @(Get-RemovalNoInside)) { if (Test-RemovalInside $full $noInside) { $plan.Refusal = "$full is inside $noInside."; return $plan } }
        if (-not [IO.Directory]::Exists($full)) { $plan.Refusal = "$full is not there."; return $plan }
        for ($up = $full; $up; $up = [IO.Path]::GetDirectoryName($up)) {
            if ($up.Length -le 3) { break }
            if (([IO.File]::GetAttributes($up) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $plan.Refusal = "$up is a link to another place, so where the folder really is cannot be told."; return $plan }
        }
        if ([IO.Directory]::Exists("$full\.git") -or [IO.File]::Exists("$full\.git")) { $plan.Refusal = 'This folder is a git checkout (a developer copy), not a downloaded organizer.'; return $plan }
        if (-not [IO.File]::Exists("$full\Organize-Files.ps1") -or -not [IO.File]::Exists("$full\src\Remover.ps1")) { $plan.Refusal = "$full does not hold Organize-Files.ps1 and src\Remover.ps1, so it is not taken for the organizer's folder."; return $plan }

        $topFiles = @($script:RemovalTopFiles | ForEach-Object { $_.ToLowerInvariant() })
        $codeFolders = @($script:RemovalCodeFolders | ForEach-Object { $_.ToLowerInvariant() })
        $runFolders = @($script:RemovalRunFolders | ForEach-Object { $_.ToLowerInvariant() })
        # Each item: path, relative name, how it is judged: top (the folder's own level), code, run.
        $stack = New-Object 'System.Collections.Generic.Stack[object]'
        $stack.Push(@($full, '', 'top'))
        while ($stack.Count) {
            $item = $stack.Pop(); $path = [string]$item[0]; $relative = [string]$item[1]; $mode = [string]$item[2]
            $directory = New-Object IO.DirectoryInfo($path)
            foreach ($entry in @($directory.EnumerateFileSystemInfos())) {
                $name = $entry.Name; $rel = if ($relative) { "$relative\$name" } else { $name }
                if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $plan.Refusal = Get-RemovalLinkText $rel $entry.Attributes; return $plan }
                $isDir = ($entry.Attributes -band [IO.FileAttributes]::Directory) -ne 0
                $lower = $name.ToLowerInvariant()
                if ($mode -eq 'top') {
                    if ($isDir) {
                        if ($codeFolders -contains $lower) { [void]$plan.Dirs.Add($entry.FullName); $stack.Push(@($entry.FullName, $rel, 'code')) }
                        elseif ($runFolders -contains $lower) { [void]$plan.Dirs.Add($entry.FullName); $stack.Push(@($entry.FullName, $rel, 'run')) }
                        else { [void]$plan.Unknown.Add($rel) }
                    } else {
                        if ($topFiles -contains $lower -or $lower -like 'organize-files.settings.json*.bak') { [void]$plan.Files.Add($entry.FullName) } else { [void]$plan.Unknown.Add($rel) }
                    }
                } elseif ($mode -eq 'code') {
                    if (-not $isDir -and (@($script:RemovalCodeFiles | Where-Object { $_.Equals($rel, [StringComparison]::OrdinalIgnoreCase) }).Count)) { [void]$plan.Files.Add($entry.FullName) } else { [void]$plan.Unknown.Add($rel) }
                } elseif ($mode -eq 'any') {
                    if ($isDir) { [void]$plan.Dirs.Add($entry.FullName); $stack.Push(@($entry.FullName, $rel, 'any')) } else { [void]$plan.Files.Add($entry.FullName) }
                } elseif ($mode -eq 'data') {
                    if (-not $isDir -and ($script:RemovalDataExtensions -contains $entry.Extension.ToLowerInvariant())) { [void]$plan.Files.Add($entry.FullName) } else { [void]$plan.Unknown.Add($rel) }
                } else {
                    # run: only the names the organizer writes (RemovalRunFiles, RemovalRunDirs).
                    if ($isDir) {
                        $dirRule = @($script:RemovalRunDirs | Where-Object { $rel -match $_.Pattern } | Select-Object -First 1)
                        if ($dirRule.Count) { [void]$plan.Dirs.Add($entry.FullName); $stack.Push(@($entry.FullName, $rel, [string]$dirRule[0].Mode)) } else { [void]$plan.Unknown.Add($rel) }
                    } else {
                        $own = $false
                        foreach ($pattern in $script:RemovalRunFiles) { if ($rel -match $pattern) { $own = $true; break } }
                        if ($own) { [void]$plan.Files.Add($entry.FullName) } else { [void]$plan.Unknown.Add($rel) }
                    }
                }
            }
        }
    } catch {
        # The raw message on purpose: this file also runs on its own (remove.ps1), where Get-ErrorWords does not exist.
        $plan.Refusal = "The folder could not be looked through: $($_.Exception.Message)"
    }
    return $plan
}

function Get-RemovalFileHash([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLowerInvariant() } finally { $stream.Dispose(); $sha.Dispose() }
}
# The key a testing zip's name sorts by: its time, then its number (a name taken gets -2, -3...).
function Get-RemovalZipOrder([string]$Name) {
    $match = [regex]::Match($Name, '^Testing-data-(\d{8}-\d{6})(?:-(\d+))?\.zip$')
    if (-not $match.Success) { return $null }
    $number = if ($match.Groups[2].Success) { [int]$match.Groups[2].Value } else { 1 }
    return ('{0}-{1:D6}' -f $match.Groups[1].Value, $number)
}
# $null when the copy of the testing data is good to rely on (or the friend does not need it), else why not: both files
# are there with the SHA-256 they were saved with, no zip in Reports\Testing data is newer than the one copied, and
# the copy is not inside the folder that is removed. $Copy has Zip, Key, ZipSha256, KeySha256, SourceName.
function Test-RemovalCopy($Copy, [bool]$NoData, [string]$Folder) {
    if ($NoData) { return $null }
    if (-not $Copy) { return 'No verified copy of the testing data was saved.' }
    foreach ($pair in @(@($Copy.Zip, $Copy.ZipSha256), @($Copy.Key, $Copy.KeySha256))) {
        if (-not $pair[0] -or -not [IO.File]::Exists([string]$pair[0])) { return "The copy of the testing data is no longer there: $($pair[0])" }
        if (Test-RemovalInside ([string]$pair[0]) $Folder) { return "The copy of the testing data is inside the folder to be removed: $($pair[0])" }
        try { if ((Get-RemovalFileHash ([string]$pair[0])) -ne $pair[1]) { return "The copy of the testing data has changed since it was saved: $($pair[0])" } } catch { return "The copy of the testing data cannot be read: $($pair[0])" }
    }
    $own = Get-RemovalZipOrder ([string]$Copy.SourceName)
    $zips = Join-Path $Folder 'Reports\Testing data'
    if ($own -and [IO.Directory]::Exists($zips)) {
        foreach ($zip in @([IO.Directory]::GetFiles($zips, '*.zip'))) {
            $order = Get-RemovalZipOrder ([IO.Path]::GetFileName($zip))
            if ($order -and [string]::CompareOrdinal($order, $own) -gt 0) { return "A newer testing zip than the copied one is in Reports\Testing data: $([IO.Path]::GetFileName($zip))" }
        }
    }
    return $null
}

function Get-RemovalStubText {
    return "Write-Host '$($script:RemovalMarkerText)' -ForegroundColor Red`r`nexit 1`r`n"
}

# Deletes one file or empty folder, trying again while another program has it open. $true when it is gone.
function Remove-RemovalItem([string]$Path, [bool]$IsFolder, [int]$Retries, [int]$DelayMs, [string]$Stop = '') {
    for ($try = 1; $try -le $Retries; $try++) {
        try {
            if ($IsFolder) { if (-not [IO.Directory]::Exists($Path)) { return $true } } else { if (-not [IO.File]::Exists($Path)) { return $true } }
            # Right before the delete: nothing that is a link, or sits in a link, is deleted.
            if (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
            # Every folder above it up to the organizer's folder ($Stop), or just the one above when no folder is given.
            $parent = [IO.Path]::GetDirectoryName($Path)
            while ($parent) {
                if (([IO.File]::GetAttributes($parent) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
                if (-not $Stop -or $parent.TrimEnd('\').Length -le $Stop.TrimEnd('\').Length) { break }
                $parent = [IO.Path]::GetDirectoryName($parent)
            }
            if ($IsFolder) { [IO.Directory]::Delete($Path) } else { [IO.File]::SetAttributes($Path, [IO.FileAttributes]::Normal); [IO.File]::Delete($Path) }
            return $true
        } catch { if ($try -lt $Retries) { Start-Sleep -Milliseconds $DelayMs } }
    }
    return $false
}

# The command that removes the remover's own temp folder once the remover has ended, for cmd.exe /c. ping waits about
# 2 seconds first, so that this script has ended and lets go of the folder. ping goes by its full path: by name, cmd would
# look in its current folder first (%TEMP%, where anything named ping.bat could be), unless the PC sets
# NoDefaultCurrentDirectoryInExePath. The outer pair of quotes is needed: cmd /c takes away the first and the last quote
# of a line that starts with one, and the two inner pairs stay.
function Get-SelfRemoveCommand([string]$Folder) {
    $ping = Join-Path ([Environment]::GetFolderPath('System')) 'PING.EXE'
    return '/c ""' + $ping + '" -n 3 127.0.0.1 >nul & rd /s /q "' + $Folder + '""'
}

# The message at the end, after the remover's own temp folder has started to go: a message box over every other window,
# which the PC may leave unanswered without anything being left behind. Tests: the text goes to MessageFile instead, and
# MessageHoldFile stands in for a box nobody answers (the remover waits until that file is there, at most 60 seconds).
function Show-RemovalMessage($Plan, [string]$Text) {
    if (-not $Text) { return }
    if ($Plan.MessageFile) {
        [IO.File]::WriteAllText([string]$Plan.MessageFile, $Text, (New-Object Text.UTF8Encoding($false)))
        if ($Plan.MessageHoldFile) { for ($wait = 0; $wait -lt 300 -and -not [IO.File]::Exists([string]$Plan.MessageHoldFile); $wait++) { Start-Sleep -Milliseconds 200 } }
        return
    }
    $owner = $null
    try {
        Add-Type -AssemblyName System.Windows.Forms
        # An owner form that is never shown: a box it owns comes up over every other window.
        $owner = New-Object Windows.Forms.Form
        $owner.TopMost = $true
        [void][Windows.Forms.MessageBox]::Show($owner, $Text, 'File Organizer', [Windows.Forms.MessageBoxButtons]::OK, [Windows.Forms.MessageBoxIcon]::Information)
    } catch {} finally { if ($owner) { $owner.Dispose() } }
}

# The script's whole job, run after the organizer has quit. $PlanPath is the JSON the organizer wrote next to it:
# Folder, ExpectedReal, Extra, NoData, Copy, WaitPids, MutexName, TimeoutSeconds, Retries, RetryDelayMs, DryRun, MessageFile
# and ResultFile (tests: where the message and the result go instead of a message box and nothing), MessageHoldFile (tests).
function Invoke-OrganizerRemoval([string]$PlanPath) {
    $plan = [pscustomobject]@{}
    # The folder's mutex while the remover holds it (one organizer per folder, src\Server.ps1). It is let go when the work
    # ends, before a message box waits for OK: a start from the folder meanwhile then runs, or finds the folder marked.
    $hold = @{ Mutex = $null; Owned = $false }
    $letGo = { if ($hold.Mutex) { if ($hold.Owned) { try { $hold.Mutex.ReleaseMutex() } catch {} }; $hold.Mutex.Dispose(); $hold.Mutex = $null } }
    $scriptFolder = $PSScriptRoot
    $retries = 10; $delay = 1000; $timeout = 120
    $result = [ordered]@{ Outcome = $null; Text = $null; Kept = @(); Left = @() }
    # The message is shown at the very end (Show-RemovalMessage), after the temp folder has started to go.
    $message = @{ Text = $null }
    $finish = {
        param([string]$Outcome, [string]$Text, [bool]$Show)
        $result.Outcome = $Outcome; $result.Text = $Text
        if ($plan.ResultFile) { [IO.File]::WriteAllText([string]$plan.ResultFile, (ConvertTo-Json -InputObject ([pscustomobject]$result) -Compress), (New-Object Text.UTF8Encoding($false))) }
        & $letGo
        if ($Show -and $Text) { $message.Text = $Text }
    }
    try {
        # A plan that cannot be read is a failure like any other: the message box says so, and the temp folder goes.
        $plan = [IO.File]::ReadAllText($PlanPath) | ConvertFrom-Json
        if ($plan.Retries) { $retries = [int]$plan.Retries }
        if ($plan.RetryDelayMs) { $delay = [int]$plan.RetryDelayMs }
        if ($plan.TimeoutSeconds) { $timeout = [int]$plan.TimeoutSeconds }
        # Wait for the organizer and the window that ran it: Windows may not remove a folder that is a process's current folder.
        $deadline = (Get-Date).AddSeconds($timeout)
        foreach ($waitPid in @($plan.WaitPids)) {
            if (-not $waitPid) { continue }
            $process = Get-Process -Id ([int]$waitPid) -ErrorAction SilentlyContinue
            if ($process) {
                $left = [int][Math]::Max(1, ($deadline - (Get-Date)).TotalMilliseconds)
                if (-not $process.WaitForExit($left)) { & $finish 'still-running' "The organizer was not removed: a program that was running it (process $waitPid, such as the Command Prompt window it was started from) did not end within $timeout seconds. Nothing was changed. Close it, then delete the folder $($plan.Folder) yourself if you want it gone." $true; return }
            }
        }
        # One organizer per folder (src\Server.ps1): from here until its work ends ($finish), the remover holds the folder's
        # mutex, so the organizer does not start in the folder while it is removed. When another holds it, the organizer was
        # started again from this folder after it quit: nothing is removed.
        if ($plan.MutexName) {
            try {
                $created = $false
                $hold.Mutex = New-Object System.Threading.Mutex($false, [string]$plan.MutexName, [ref]$created)
                try { $hold.Owned = $hold.Mutex.WaitOne(0) }
                catch {
                    $inner = $_.Exception; while ($inner.InnerException) { $inner = $inner.InnerException }
                    if ($inner -is [System.Threading.AbandonedMutexException]) { $hold.Owned = $true } else { throw }
                }
            } catch {
                $inner = $_.Exception; while ($inner.InnerException) { $inner = $inner.InnerException }
                # The raw message on purpose: this file also runs on its own (remove.ps1), where Get-ErrorWords does not exist.
                & $finish 'refused' "The organizer was not removed: whether it was started again from this folder could not be checked ($($inner.Message)). Nothing was changed." $true; return
            }
            if (-not $hold.Owned) { & $finish 'refused' 'The organizer was not removed: it was started again from this folder. Nothing was changed.' $true; return }
        }
        $extra = @($plan.Extra | Where-Object { $_ })
        $found = Get-RemovalPlan ([string]$plan.Folder) ([string]$plan.ExpectedReal) $extra $(if ($null -ne $plan.OneDriveRoots) { @($plan.OneDriveRoots) } else { $null })
        if ($found.Refusal) { & $finish 'refused' "The organizer was not removed: $($found.Refusal) Nothing was changed." $true; return }
        if ([IO.File]::Exists((Join-Path $found.Folder 'Data\moving.json'))) { & $finish 'refused' 'The organizer was not removed: a move to another drive was cut off and is not finished; Data\moving.json holds the only record of how to finish it. Nothing was changed.' $true; return }
        $copy = $null
        if ($plan.Copy) { $copy = [pscustomobject]@{ Zip = [string]$plan.Copy.Zip; Key = [string]$plan.Copy.Key; ZipSha256 = [string]$plan.Copy.ZipSha256; KeySha256 = [string]$plan.Copy.KeySha256; SourceName = [string]$plan.Copy.SourceName } }
        $copyProblem = Test-RemovalCopy $copy ([bool]$plan.NoData) $found.Folder
        if ($copyProblem) { & $finish 'refused' "The organizer was not removed: $copyProblem Nothing was changed." $true; return }
        if ($plan.DryRun) { $result.Kept = @($found.Unknown); & $finish 'dry-run' "Would remove $($found.Files.Count) files and $($found.Dirs.Count) folders; $($found.Unknown.Count) names kept." $false; return }

        # First the marker, so that whatever is left cannot start. A folder that cannot be marked is not touched.
        $folder = $found.Folder
        $markerPath = Join-Path $folder $script:RemovalMarkerName
        try { [IO.File]::WriteAllText($markerPath, $script:RemovalMarkerText + "`r`n", (New-Object Text.UTF8Encoding($false))) }
        catch {
            # The raw message on purpose: this file also runs on its own (remove.ps1), where Get-ErrorWords does not exist.
            & $finish 'refused' "The organizer was not removed: the folder could not be marked ($($_.Exception.Message)). Nothing was changed." $true; return
        }

        $notRemoved = New-Object 'System.Collections.Generic.List[string]'
        foreach ($file in @($found.Files)) {
            if ($file.Equals($markerPath, [StringComparison]::OrdinalIgnoreCase) -or $file.EndsWith('\' + $script:RemovalNoteName, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if (-not (Remove-RemovalItem $file $false $retries $delay $found.Folder)) { [void]$notRemoved.Add($file) }
        }
        $unknown = @($found.Unknown)
        foreach ($dir in @($found.Dirs | Sort-Object { $_.Length } -Descending)) {
            # A folder that holds a name that is not the organizer's own stays, and is not a failure.
            $holdsKept = $false
            foreach ($name in $unknown) { if ((Join-Path $found.Folder $name).StartsWith($dir + '\', [StringComparison]::OrdinalIgnoreCase)) { $holdsKept = $true; break } }
            if ($holdsKept) { continue }
            if (-not (Remove-RemovalItem $dir $true $retries $delay $found.Folder)) { [void]$notRemoved.Add($dir) }
        }
        if (-not $notRemoved.Count -and -not $unknown.Count) {
            [void](Remove-RemovalItem $markerPath $false $retries $delay $found.Folder)
            $gone = Remove-RemovalItem $folder $true $retries $delay $found.Folder
            if ($gone) {
                # The folder it was extracted into, when that is empty and has the same name.
                $outer = [IO.Path]::GetDirectoryName($folder)
                if ($outer -and $outer.Length -gt 3 -and [IO.Path]::GetFileName($outer).Equals([IO.Path]::GetFileName($folder), [StringComparison]::OrdinalIgnoreCase) -and [IO.Directory]::Exists($outer) -and
                    (([IO.File]::GetAttributes($outer) -band [IO.FileAttributes]::ReparsePoint) -eq 0) -and -not @([IO.Directory]::EnumerateFileSystemEntries($outer)).Count) {
                    $isNever = $false
                    foreach ($never in @(Get-RemovalNeverFolders $extra)) { if ($outer.TrimEnd('\').Equals($never, [StringComparison]::OrdinalIgnoreCase)) { $isNever = $true } }
                    if (-not $isNever) { [void](Remove-RemovalItem $outer $true $retries $delay $found.Folder) }
                }
                & $finish 'removed' 'The organizer was removed.' $false
            } else { [void]$notRemoved.Add($folder) }
        }
        if ($notRemoved.Count -or $unknown.Count) {
            $lines = New-Object 'System.Collections.Generic.List[string]'
            if ($notRemoved.Count) {
                $what = if ($notRemoved.Count -eq 1) { '1 item could not be, because another program has it open' } else { "$($notRemoved.Count) items could not be, because another program has them open" }
                [void]$lines.Add("Most of the organizer was removed. $what (an open File Explorer window, a backup or a virus scanner often does, and so does a Command Prompt or PowerShell window whose current folder is in the organizer's folder):")
                foreach ($path in @($notRemoved | Select-Object -First 20)) { [void]$lines.Add("  $path") }
                if ($notRemoved.Count -gt 20) { [void]$lines.Add("  ... and $($notRemoved.Count - 20) more") }
                [void]$lines.Add("Close that program and delete the folder by hand: $folder")
                [void]$lines.Add('What is left of this copy of the organizer will not start.')
                # A program file that is still there is made to say so, in case the marker is deleted.
                $entry = Join-Path $folder 'Organize-Files.ps1'
                if ([IO.File]::Exists($entry)) { try { [IO.File]::WriteAllText($entry, (Get-RemovalStubText), (New-Object Text.UTF8Encoding($false))) } catch {} }
            } else {
                [void](Remove-RemovalItem $markerPath $false $retries $delay $found.Folder)
                [void]$lines.Add("The organizer was removed, except for these items that are not its own:")
            }
            if ($unknown.Count) {
                if ($notRemoved.Count) { [void]$lines.Add('These items are not the organizer''s own and were left alone:') }
                foreach ($name in @($unknown | Select-Object -First 20)) { [void]$lines.Add("  $name") }
                if ($unknown.Count -gt 20) { [void]$lines.Add("  ... and $($unknown.Count - 20) more") }
                [void]$lines.Add("The folder $folder is still here because of them. Move them away and delete the folder, or leave them.")
            }
            $text = $lines -join "`r`n"
            $result.Kept = @($unknown); $result.Left = @($notRemoved)
            try { [IO.File]::WriteAllText((Join-Path $folder $script:RemovalNoteName), $text + "`r`n", (New-Object Text.UTF8Encoding($false))) } catch {}
            & $finish $(if ($notRemoved.Count) { 'partly-removed' } else { 'kept-unknown' }) $text $true
        }
    } catch {
        # The raw message on purpose: this file also runs on its own (remove.ps1), where Get-ErrorWords does not exist.
        & $finish 'failed' "The organizer could not be removed: $($_.Exception.Message)" $true
    } finally {
        & $letGo
        # Nothing of the remover stays: this script and its folder go, from a command that outlives it. It starts before the
        # message box, so a box left unanswered leaves nothing behind (the remover's current folder is %TEMP%, not its own).
        if ($scriptFolder -and [IO.Path]::GetFileName($scriptFolder).StartsWith('FileOrganizer-removal-') -and [IO.Directory]::Exists($scriptFolder)) {
            try { Start-Process -FilePath ([Environment]::GetEnvironmentVariable('ComSpec')) -ArgumentList (Get-SelfRemoveCommand $scriptFolder) -WorkingDirectory ([IO.Path]::GetDirectoryName($scriptFolder)) -WindowStyle Hidden } catch {}
        }
        Show-RemovalMessage $plan $message.Text
    }
}
