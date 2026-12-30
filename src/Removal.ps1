# ---------------------------------------------------------------- Quit with "Also remove the organizer from this PC"
# The organizer asks Get-OrganizerRemovalOffer whether its own folder may be removed (the page shows the answer in the
# Quit dialog), and when Quit is pressed with the box ticked, Start-OrganizerRemoval starts the remover (src\Remover.ps1,
# as a script of its own in a new folder under %TEMP%) before the server stops. The remover waits for the organizer
# and the window that ran it to end, checks everything again, and removes the organizer's own items for good (not to the
# Recycle Bin); no question is asked after Quit, and when it succeeds nothing is said.

# The folder that would be removed (a stand-in in tests), and the temp folder the remover is made in.
function Get-RemovalFolder { return $script:AppRoot }
function Get-RemovalTempRoot { return [IO.Path]::GetTempPath().TrimEnd('\') }

# Folders the removal must never take, as this PC says them besides those the remover knows: the Downloads folder and the
# Desktop folders (the known one and OneDrive's).
function Get-RemovalExtraNever {
    $extra = New-Object 'System.Collections.Generic.List[string]'
    try { $downloads = Get-DownloadsFolder; if ($downloads) { [void]$extra.Add($downloads) } } catch {}
    foreach ($desktop in @(Get-DesktopFolders)) { [void]$extra.Add($desktop) }
    return @($extra)
}

# The OneDrive folder that holds the organizer's own folder, or $null: the same folders and the same match as "Quit and
# remove" (Get-RemovalOneDriveRoots, Get-RemovalPlan). The page then warns that OneDrive uploads what the organizer keeps
# there. $Roots: the folders to look in (tests stand in for them).
function Get-AppOneDriveRoot([string]$Folder, [string[]]$Roots) {
    try { $app = [IO.Path]::GetFullPath($Folder).TrimEnd('\') } catch { return $null }
    foreach ($oneDrive in @($Roots | Where-Object { $_ })) {
        try { $root = [IO.Path]::GetFullPath($oneDrive).TrimEnd('\') } catch { continue }
        if ($app.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or $app.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { return $root }
    }
    return $null
}

# Whether the removal is available now, and why not: Available, Reasons (texts), Folder, Unknown (names that would stay),
# NeedsNoData (the one reason a tick of "I don't need the testing data" lifts), Real (the folder's real path).
function Get-OrganizerRemovalOffer([bool]$NoData = $false) {
    $offer = [ordered]@{ Available = $false; Reasons = @(); Folder = $null; Unknown = @(); NeedsNoData = $false; Real = $null }
    $reasons = New-Object 'System.Collections.Generic.List[string]'
    try {
        $folder = Get-RemovalFolder
        $offer.Folder = $folder
        if (Test-ScanRunning) { [void]$reasons.Add('A scan is running; stop it or wait until it has finished.') }
        if (Test-ApplyRunning) { [void]$reasons.Add('Moving or removing duplicates is running; wait until it has finished.') }
        if (Test-DedupeRunning) { [void]$reasons.Add('Removing duplicates is running; wait until it has finished.') }
        # Also a .tmp with no record beside it that could not take the record's place (Restore-MoveJournalFromTemporary):
        # it may be the only record of a move cut off.
        if ([IO.File]::Exists($script:MoveJournalPath) -or ($script:MoveRecordUnread -and [IO.File]::Exists($script:MoveJournalPath + '.tmp'))) {
            # A record kept for a drive that is not connected (Read-InterruptedMove) names that drive, and the way to drop it.
            if ($script:MoveKeptDrives) { [void]$reasons.Add("A move to another drive was cut off on a drive that is not connected now ($($script:MoveKeptDrives -join ', ')), and Data keeps its record until $(if (@($script:MoveKeptDrives).Count -gt 1) { 'those drives are connected again. Connect them' } else { 'that drive is connected again. Connect it' }) and start the organizer again, or use ""Forget this move"" by its note in Review & move.") }
            # The record of a move under way in another window of the organizer from this folder (Read-InterruptedMove).
            elseif ($script:MoveUnderWay) { [void]$reasons.Add('A move to another drive is under way in another window of the organizer from this folder, and Data holds its record. Wait until it has finished there.') }
            # One that could not be read, or a damaged one that could not be set aside, at the last try (Read-InterruptedMove).
            elseif ($script:MoveRecordUnread) { [void]$reasons.Add('Data holds the record of a move to another drive that was cut off (or only a temporary file of it), and it could not be read, mended or set aside just now. Its note in Review & move says why and what to do.') }
            else { [void]$reasons.Add('A move to another drive was cut off and is not finished; Data holds the only record of how to finish it. Finish it first.') }
        }
        $real = $null
        try { $real = Get-CopyRealPath $folder } catch { [void]$reasons.Add($_.Exception.Message) }
        if ($real) {
            $offer.Real = $real
            $plan = Get-RemovalPlan $folder $real (Get-RemovalExtraNever) @(Get-RemovalOneDriveRoots)
            if ($plan.Refusal) { [void]$reasons.Add($plan.Refusal) } else { $offer.Unknown = @($plan.Unknown) }
        }
        if (-not $NoData) {
            $copyProblem = Test-TestingCopy $folder
            if ($copyProblem) { [void]$reasons.Add($copyProblem); $offer.NeedsNoData = $true }
        }
    } catch { [void]$reasons.Add("The removal could not be checked: $($_.Exception.Message)") }
    $offer.Reasons = @($reasons)
    $offer.Available = ($reasons.Count -eq 0)
    return [pscustomobject]$offer
}

# Starts the remover, detached, and logs that before the server stops. $Options (tests): Folder, WaitPids, TempRoot,
# MessageFile, ResultFile, DryRun, Retries, RetryDelayMs, TimeoutSeconds, MutexName. Throws when it cannot start: the caller
# must not quit then. MutexName: the folder's mutex (src\Server.ps1), which the remover holds while it removes the folder.
function Start-OrganizerRemoval([bool]$NoData = $false, [hashtable]$Options = @{}) {
    $folder = if ($Options.Folder) { [string]$Options.Folder } else { Get-RemovalFolder }
    $remover = Join-Path $script:AppRoot 'src\Remover.ps1'
    if (-not [IO.File]::Exists($remover)) { throw "Organizer file missing: $remover" }
    $real = Get-CopyRealPath $folder
    $copy = $null
    if (-not $NoData) {
        $saved = $script:TestingCopy
        $copy = [ordered]@{ Zip = $saved.Zip; Key = $saved.Key; ZipSha256 = $saved.Sha256; KeySha256 = $saved.KeySha256; SourceName = [IO.Path]::GetFileName([string]$saved.Source) }
    }
    # The processes to wait for: this one, and the window that ran it when that is a command prompt (the .bat).
    $waitPids = New-Object 'System.Collections.Generic.List[int]'
    if ($Options.ContainsKey('WaitPids')) { foreach ($waitPid in @($Options.WaitPids)) { [void]$waitPids.Add([int]$waitPid) } }
    else {
        [void]$waitPids.Add($PID)
        try {
            $parentId = [int](Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop).ParentProcessId
            $parent = Get-Process -Id $parentId -ErrorAction SilentlyContinue
            if ($parent -and $parent.ProcessName -eq 'cmd') { [void]$waitPids.Add($parentId) }
        } catch {}
    }
    $tempRoot = if ($Options.TempRoot) { [string]$Options.TempRoot } else { Get-RemovalTempRoot }
    $work = Join-Path $tempRoot ('FileOrganizer-removal-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($work)
    try {
    $plan = [ordered]@{ Folder = $folder; ExpectedReal = $real; Extra = @(Get-RemovalExtraNever); OneDriveRoots = @(Get-RemovalOneDriveRoots); NoData = $NoData; Copy = $copy; WaitPids = @($waitPids)
        MutexName = $(if ($Options.ContainsKey('MutexName')) { [string]$Options.MutexName } else { Get-OrganizerInstanceName $folder })
        TimeoutSeconds = $(if ($Options.TimeoutSeconds) { [int]$Options.TimeoutSeconds } else { 120 }); Retries = $(if ($Options.Retries) { [int]$Options.Retries } else { 10 })
        RetryDelayMs = $(if ($Options.RetryDelayMs) { [int]$Options.RetryDelayMs } else { 1000 }); DryRun = [bool]$Options.DryRun; MessageFile = $Options.MessageFile; ResultFile = $Options.ResultFile
        MessageHoldFile = $Options.MessageHoldFile }
    $utf8 = New-Object Text.UTF8Encoding($true)
    [IO.File]::WriteAllText((Join-Path $work 'plan.json'), (ConvertTo-Json -InputObject ([pscustomobject]$plan) -Depth 5), (New-Object Text.UTF8Encoding($false)))
    $text = [IO.File]::ReadAllText($remover) + "`nInvoke-OrganizerRemoval (Join-Path `$PSScriptRoot 'plan.json')`n"
    [IO.File]::WriteAllText((Join-Path $work 'remove.ps1'), $text, $utf8)
    Write-Log "Removal of the organizer started; it waits for this program to end: $folder"
    # Not started in the organizer's folder (this process's current folder): the remover must not hold what it removes.
    $exe = if ($Options.Executable) { [string]$Options.Executable } else { Join-Path $PSHOME 'powershell.exe' }
    $arguments = if ($Options.Arguments) { [string]$Options.Arguments } else { '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $work 'remove.ps1') + '"' }
    $process = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $tempRoot -WindowStyle Hidden -PassThru
    # It must still be there a moment later, waiting for this program to end; one that ended at once did not start (an
    # execution policy, a virus scanner, a path it cannot read), and the organizer stays open and says so. Not checked
    # when a test names the processes to wait for (then it may be done at once).
    if (-not $Options.ContainsKey('WaitPids')) {
        Start-Sleep -Milliseconds 1500
        if ($process.HasExited) { throw "the remover ended at once (exit code $($process.ExitCode)) instead of waiting for the organizer to close" }
    }
    return [pscustomobject]@{ Folder = $folder; Work = $work; ProcessId = $process.Id }
    } catch {
        # Nothing of a remover that did not start stays in %TEMP%.
        try { [IO.Directory]::Delete($work, $true) } catch {}
        throw
    }
}
