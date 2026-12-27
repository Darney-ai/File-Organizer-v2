# ---------------------------------------------------------------- duplicates removal

function Test-UnderAny([string]$Path, $Folders) {
    foreach ($folder in $Folders) { if (Test-Under $Path $folder) { return $true } }
    return $false
}

# Removal runs step by step between requests, like moving, so the page can show where it is and a big
# folder does not hold up the server. For every item, right before it is touched: the item and the copy
# that stays must be separate items on disk (ALIAS), both are hashed again and compared with the scan, and
# then the item goes to the Recycle Bin, or, when the Recycle Bin cannot take it and UseToDeleteFolder is
# on, is moved to <drive>:\_to_delete\<time>\... on its own drive. The copy that stays is checked again
# after each action. Every action is logged with how to undo it.

function Test-DedupeRunning { return [bool]($script:DedupeJob -and $script:DedupeJob.Phase -eq 'running') }

function Invoke-Dedupe($Payload) {
    if (-not $script:Scanned) { throw 'Scan your folders first.' }
    if ((Test-ScanRunning) -or (Test-ApplyRunning)) { throw 'Wait until the current task has finished.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    $groupById = @{}
    foreach ($group in $script:DupGroups) { $groupById[$group.Id] = $group }
    $work = New-Object 'System.Collections.Generic.List[object]'
    $chosenGroups = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in @($Payload.groups)) {
        if ($null -eq $entry) { continue }
        $group = $groupById[[string]$entry.id]
        if (-not $group) { throw "Unknown duplicate group '$($entry.id)'. Scan again and retry." }
        if ($group.Kind -eq 'pair') { throw 'Folders in a pair row are never removed from there: tick the duplicate files under it.' }
        if ($group.Alias) { throw "$($group.Alias). Nothing in this row can be removed." }
        $paths = @(@($entry.delete) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
        $selected = @($group.Members | Where-Object { $memberPath = $_.Path; @($paths | Where-Object { $_.Equals($memberPath, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 })
        if ($selected.Count -ne $paths.Count) { throw 'A selected item is not part of its duplicate group. Scan again and retry.' }
        # The partly matching folder of an overlap is never removed, even from results saved before this rule.
        if ($group.Kind -eq 'contained' -and ($group.Relation -eq 'OVERLAP' -or -not $group.Full)) {
            $partial = @($selected | Where-Object { $_.Role -eq 'inside' })
            if ($partial.Count) { throw "'$($partial[0].Path)' cannot be removed: $(Get-PartialFolderReason $group.DifferingCount $group.CountA)." }
        }
        $lockedPick = @($selected | Where-Object Locked) | Select-Object -First 1
        if ($lockedPick) { throw "'$($lockedPick.Path)' cannot be removed: $(if ($lockedPick.LockReason) { $lockedPick.LockReason } else { 'it keeps the files of the other folder' })." }
        # Results saved before a lock rule existed carry no lock for it: asked again (step 21).
        foreach ($pick in $selected) {
            $freshLock = Get-LockReason ([string]$pick.Path) ($group.Kind -ne 'files')
            if ($freshLock -and $freshLock -match '^(inside the (game|program|project|photo set|unit) \(|inside a running program|holds a running program)') { throw "'$($pick.Path)' cannot be removed: $freshLock." }
        }
        if ($selected.Count -ge $group.Members.Count) { throw 'Keep at least one copy in every group.' }
        foreach ($member in $selected) { [void]$work.Add([pscustomobject]@{ Group = $group; Member = $member }) }
        [void]$chosenGroups.Add([pscustomobject]@{ Group = $group; Selected = $selected })
    }
    if ($work.Count -eq 0) { throw 'Nothing is selected.' }
    # Items inside another selected folder come last: they go with it, or on their own if it was left alone.
    $folders = @($work | Where-Object { $_.Group.Kind -ne 'files' } | ForEach-Object { $_.Member.Path })
    $inside = { param($p) @($folders | Where-Object { -not $_.Equals($p, [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $p $_) }).Count -gt 0 }
    $ordered = New-Object 'System.Collections.Generic.List[object]'
    foreach ($item in $work) { if (-not (& $inside $item.Member.Path)) { [void]$ordered.Add($item) } }
    foreach ($item in $work) { if (& $inside $item.Member.Path) { [void]$ordered.Add($item) } }
    $work = $ordered

    $script:OpLog = New-Object 'System.Collections.Generic.List[string]'
    Write-Log "Removing duplicates confirmed: $($work.Count) item(s)."
    $script:DedupeJob = @{
        Phase = 'running'; Work = $work; Index = 0; Chosen = $chosenGroups; Item = $null; Kept = @{}
        Results = @{}; Undo = @{}; UndoByPath = @{}; Recycled = 0; Parked = 0; LeftAlone = 0; Hashed = 0; Halted = $null
        Removed = (New-Object 'System.Collections.Generic.List[string]'); Roots = (Get-GuardRoots (Get-ProtectedRoots))
        SelectedPaths = @($work | ForEach-Object { $_.Member.Path })
        SelectedFolders = @($work | Where-Object { $_.Group.Kind -ne 'files' } | ForEach-Object { $_.Member.Path })
        Stamp = (Get-Date -Format 'yyyyMMdd-HHmmss'); Result = $null
    }
    Add-Type -AssemblyName Microsoft.VisualBasic
    return Get-DedupeStatus
}

# The ticked copies as a CSV, saved in Reports only (the page says where; it downloads nothing). Nothing is changed.
function Export-Selection($Payload) {
    $groupById = @{}
    foreach ($group in $script:DupGroups) { $groupById[$group.Id] = $group }
    $rows = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in @($Payload.groups)) {
        if ($null -eq $entry) { continue }
        $group = $groupById[[string]$entry.id]
        if (-not $group) { continue }
        $paths = @(@($entry.delete) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $isPicked = { param($p) @($paths | Where-Object { $_.Equals($p, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 }
        $keep = @($group.Members | Where-Object { $_.Role -eq 'container' }) + @($group.Members | Where-Object { $_.Keep -and -not (& $isPicked $_.Path) }) + @($group.Members | Where-Object { -not (& $isPicked $_.Path) })
        foreach ($member in @($group.Members | Where-Object { & $isPicked $_.Path })) {
            $tier = if ($member.Tier) { $member.Tier } elseif ($member.Note -or $group.Relation -in @('OVERLAP', 'SAME_CONTENT')) { 'R' } elseif ($group.Tie) { 'B' } else { 'A' }
            $notes = @($member.Note, $group.Note, $group.Alias, $(if ($group.Kind -eq 'files' -and $null -ne $member.FolderPct) { "1 of $($member.FolderFiles) files in $($member.Location), folder $($member.FolderPct)% duplicated" }), $(if ($group.KeepReason) { "keep: $($group.KeepReason)" })) | Where-Object { $_ }
            [void]$rows.Add([pscustomobject][ordered]@{
                tier = $tier; relation = $group.Relation; category = $group.Category
                size_bytes = $(if ($group.Kind -eq 'contained') { [long]$group.Size - [long]$group.DifferingBytes } else { [long]$member.Size })
                delete_path = $member.Path; keep_path = $(if ($keep.Count) { $keep[0].Path } else { '' })
                coverage_a_in_b = $group.Pct; coverage_b_in_a = $group.PctB; note = ($notes -join ' | ')
            })
        }
    }
    if (-not $rows.Count) { throw 'Nothing is selected.' }
    $name = 'Selected-Duplicates-{0}.csv' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
    $path = Join-Path $script:ReportFolder $name
    $rows | ForEach-Object { $_ } | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding UTF8
    Write-Log "Selected duplicates exported (nothing changed): $path"
    return [pscustomobject]@{ Path = $path; Name = $name; Count = $rows.Count }
}

function Get-DedupeStatus {
    $job = $script:DedupeJob
    if (-not $job) { return $null }
    $current = if ($job.Index -lt $job.Work.Count) { $job.Work[$job.Index].Member.Path } else { '' }
    return [pscustomobject]@{
        Phase = $job.Phase; Done = $job.Index; Total = $job.Work.Count; Current = $current; Hashed = $job.Hashed
        Recycled = $job.Recycled; Parked = $job.Parked; LeftAlone = $job.LeftAlone; Halted = $job.Halted; Result = $job.Result
    }
}

# Files to hash again: every file of a folder snapshot ("size|ticks|SHA-256"). A file no other file had the
# size of was never hashed (its stamp was checked instead). Results saved before hashes were kept give $null.
function Get-SnapshotTasks([string]$Folder, $Snapshot, [bool]$Kept) {
    $tasks = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $Snapshot.GetEnumerator()) {
        $hash = Get-SnapshotHash $entry.Value
        if ($null -eq $hash) { return $null }
        if ($hash) { [void]$tasks.Add([pscustomobject]@{ Path = $Folder.TrimEnd('\') + '\' + $entry.Key; Hash = $hash; Kept = $Kept }) }
    }
    return ,$tasks
}

# The copy that stays for a group: found and checked by size and time now, with the files to hash again
# before anything in the group goes, and what to check again after each removal.
# A zip in a row of copies of one book (step 22b): checked by the hash of the one file inside it, not of the zip.
function Test-ZippedMember($Group, [string]$Path) {
    return [bool]($Group.Relation -eq 'SAME_BOOK' -and $Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase))
}

function Get-KeptCopyPlan($Group, $SelectedPaths, $SelectedFolders) {
    $isSelected = { param($p) @($SelectedPaths | Where-Object { $_.Equals($p, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 }
    $rescan = 'these results were saved before file hashes were kept for this check: scan again first'
    if ($Group.Kind -eq 'contained') {
        # Every matching file in the container folder must still be there, unchanged, and not removed.
        $container = @($Group.Members | Where-Object { $_.Role -eq 'container' })[0]
        $tasks = New-Object 'System.Collections.Generic.List[object]'
        $checks = New-Object 'System.Collections.Generic.List[object]'
        foreach ($match in $Group.Matches) {
            if ((& $isSelected $match.Path) -or (Test-UnderAny $match.Path $SelectedFolders)) { return @{ Ok = $false; Reason = 'the folder that keeps its files is also being removed' } }
            $file = Get-Item -LiteralPath $match.Path -ErrorAction SilentlyContinue
            if (-not $file -or $file.Length -ne $match.Size -or $file.LastWriteTimeUtc.Ticks -ne $match.Ticks) { return @{ Ok = $false; Reason = "the kept copy '$($match.Path)' is missing or changed" } }
            if (-not $match.Hash) { return @{ Ok = $false; Reason = $rescan } }
            [void]$tasks.Add([pscustomobject]@{ Path = $match.Path; Hash = $match.Hash; Kept = $true })
            [void]$checks.Add([pscustomobject]@{ Path = $match.Path; Size = $match.Size; Ticks = $match.Ticks })
        }
        return @{ Ok = $true; Path = $container.Path; Tasks = $tasks; Checks = $checks; Hashed = $false }
    }
    foreach ($keeper in $Group.Members) {
        if ($keeper.Role -in @('pairA', 'pairB')) { continue }
        if ((& $isSelected $keeper.Path) -or (Test-UnderAny $keeper.Path $SelectedFolders)) { continue }
        try {
            if ($Group.Kind -eq 'folders') {
                if (-not $keeper.Snapshot -or -not (Test-Path -LiteralPath $keeper.Path -PathType Container)) { continue }
                if (-not (Test-SameSnapshot $keeper.Snapshot (Get-LiveSnapshot $keeper.Path $true))) { continue }
                $tasks = Get-SnapshotTasks $keeper.Path $keeper.Snapshot $true
                if ($null -eq $tasks) { return @{ Ok = $false; Reason = $rescan } }
                return @{ Ok = $true; Path = $keeper.Path; Tasks = $tasks; Snapshot = $keeper.Snapshot; Hashed = $false }
            }
            $info = Get-Item -LiteralPath $keeper.Path -ErrorAction SilentlyContinue
            if (-not $info -or $info.PSIsContainer) { continue }
            $tasks = New-Object 'System.Collections.Generic.List[object]'
            [void]$tasks.Add([pscustomobject]@{ Path = $keeper.Path; Hash = $Group.Hash; Kept = $true; Inner = (Test-ZippedMember $Group $keeper.Path) })
            $checks = New-Object 'System.Collections.Generic.List[object]'
            [void]$checks.Add([pscustomobject]@{ Path = $keeper.Path; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks })
            return @{ Ok = $true; Path = $keeper.Path; Tasks = $tasks; Checks = $checks; Hashed = $false }
        } catch {}
    }
    return @{ Ok = $false; Reason = 'the copy you keep is missing, changed, or also being removed' }
}

# After a removal: the copy that stays is still there with the same files (size and time).
function Test-KeptStill($Plan) {
    try {
        if ($Plan.Snapshot) { return (Test-Path -LiteralPath $Plan.Path -PathType Container) -and (Test-SameSnapshot $Plan.Snapshot (Get-LiveSnapshot $Plan.Path $true)) }
        foreach ($check in $Plan.Checks) {
            $file = Get-Item -LiteralPath $check.Path -ErrorAction SilentlyContinue
            if (-not $file -or $file.Length -ne $check.Size -or $file.LastWriteTimeUtc.Ticks -ne $check.Ticks) { return $false }
        }
        return $true
    } catch { return $false }
}

# Where an item goes when the Recycle Bin cannot take it: <drive>:\_to_delete\<time>\<path below the drive>,
# on the same drive, so it is a rename and nothing is copied. $null when that is not possible.
function Get-ToDeletePath([string]$Path, [string]$Stamp) {
    $root = Get-VolumeRoot $Path
    $here = Get-PhysicalId $Path
    $rootId = Get-PhysicalId $root
    if (-not $here -or -not $rootId -or $here.Id.Split(':')[0] -ne $rootId.Id.Split(':')[0]) { return $null }
    $target = Join-Path (Join-Path $root '_to_delete') (Join-Path $Stamp $Path.Substring($root.Length))
    if (Test-Path -LiteralPath $target) { return $null }
    return $target
}

# Removes an item the one way the organizer removes anything: to the Recycle Bin, or, when the Recycle Bin cannot
# take it and UseToDeleteFolder is on, to <drive>:\_to_delete\<time>\... on its own drive. Used by removing
# duplicates and by moving to another drive. Returns How ('bin', 'parked', or $null when neither could take it,
# with the Reason), Target (for 'parked') and Undo. Throws when Windows did not do it (a cancelled dialog).
function Send-ToBinOrParked([string]$Path, [bool]$IsFolder, [long]$Size, [string]$Stamp) {
    $bin = Get-RecycleBinEligibility $Path $Size
    if ($bin.Eligible) {
        if ($IsFolder) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
        } else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
        }
        if (Test-Path -LiteralPath $Path) { throw 'Windows did not move it to the Recycle Bin (cancelled?)' }
        return [pscustomobject]@{ How = 'bin'; Target = $null; Reason = $null; Undo = "restore '$([IO.Path]::GetFileName($Path))' from the Recycle Bin (it goes back to $Path)" }
    }
    if (-not $Settings.UseToDeleteFolder) { return [pscustomobject]@{ How = $null; Target = $null; Reason = "$($bin.Reason), so it could not go to the Recycle Bin"; Undo = $null } }
    $target = Get-ToDeletePath $Path $Stamp
    if (-not $target) { return [pscustomobject]@{ How = $null; Target = $null; Reason = "$($bin.Reason), and it could not be moved to _to_delete on its own drive either"; Undo = $null } }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    if ($IsFolder) { [IO.Directory]::Move($Path, $target) } else { [IO.File]::Move($Path, $target) }
    return [pscustomobject]@{ How = 'parked'; Target = $target; Reason = $bin.Reason; Undo = "move '$target' back to '$Path'" }
}

# One slice of the removal. Returns $true when it did something.
function Invoke-DedupeStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:DedupeJob
    if (-not $job -or $job.Phase -ne 'running') { return $false }
    while ($job.Index -lt $job.Work.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $entry = $job.Work[$job.Index]
        $group = $entry.Group; $member = $entry.Member; $path = $member.Path
        $isFolder = $group.Kind -ne 'files'
        $key = $group.Id + '|' + $path
        try {
            # An item inside a folder this removal already took went with it, also when the removal has stopped since
            # (Quit, or the kept copy changed): the report and the CSV say where it is.
            $parentFolder = if ($job.Item) { $null } else { @($job.SelectedFolders | Where-Object { -not $_.Equals($path, [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $path $_) -and $job.Removed.Contains($_) }) | Select-Object -First 1 }
            if ($parentFolder) {
                $job.Results[$key] = "Removed together with '$parentFolder'"; $job.Undo[$key] = 'comes back with the folder: ' + $job.UndoByPath[$parentFolder]
                Add-Report "Removed together with folder '$parentFolder': $path"
                $job.Index++; continue
            }
            if ($job.Halted) { throw "not removed: $($job.Halted)" }
            if (-not $job.Item) {
                # Checks that need no hashing, then the list of files to hash again.
                if (-not (Test-Path -LiteralPath $path)) { throw 'no longer exists' }
                if (-not $job.Kept.ContainsKey($group.Id)) { $job.Kept[$group.Id] = Get-KeptCopyPlan $group $job.SelectedPaths $job.SelectedFolders }
                $plan = $job.Kept[$group.Id]
                if (-not $plan.Ok) { throw $plan.Reason }
                $alias = Get-AliasReason @($path, $plan.Path)
                if ($alias) { throw $alias }
                $reason = Get-ProtectionReason $path $isFolder $job.Roots $true
                if ($reason) { throw $reason }
                $tasks = New-Object 'System.Collections.Generic.List[object]'
                if ($isFolder) {
                    if (-not $member.Snapshot) { throw 'no list of its files was kept: scan again first' }
                    if (-not (Test-SameSnapshot $member.Snapshot (Get-LiveSnapshot $path))) { throw 'folder changed since the scan' }
                    $own = Get-SnapshotTasks $path $member.Snapshot $false
                    if ($null -eq $own) { throw 'these results were saved before file hashes were kept for this check: scan again first' }
                    $tasks.AddRange($own)
                } else {
                    if (Test-FileInUse $path) { throw 'file is in use' }
                    [void]$tasks.Add([pscustomobject]@{ Path = $path; Hash = $group.Hash; Kept = $false; Inner = (Test-ZippedMember $group $path) })
                }
                # The copy that stays is hashed once per group.
                if (-not $plan.Hashed) { $tasks.AddRange($plan.Tasks) }
                $job.Item = @{ Tasks = $tasks; I = 0 }
            }
            # Hash again, one file at a time.
            $item = $job.Item
            while ($item.I -lt $item.Tasks.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
                $task = $item.Tasks[$item.I]; $item.I++
                $actual = $null
                try { $actual = $(if ($task.Inner) { Get-ZipInnerHash $task.Path } else { Get-WholeFileHash $task.Path }) } catch { throw "could not read '$($task.Path)' to check it again: $($_.Exception.Message)" }
                $job.Hashed++
                if ($actual -ne $task.Hash) { throw $(if ($task.Kept) { "the kept copy '$($task.Path)' changed since the scan" } else { "'$($task.Path)' changed since the scan" }) }
            }
            if ($item.I -lt $item.Tasks.Count) { return $true }
            $plan = $job.Kept[$group.Id]
            $plan.Hashed = $true

            $sent = Send-ToBinOrParked $path $isFolder $member.Size $job.Stamp
            if (-not $sent.How) { throw $sent.Reason }
            $undo = $sent.Undo
            if ($sent.How -eq 'bin') {
                Add-Report "Moved to Recycle Bin: $path  | undo: $undo"
                $job.Results[$key] = 'Moved to Recycle Bin'; $job.Recycled++
            } else {
                Add-Report "Moved to $($sent.Target) ($($sent.Reason)): $path  | undo: $undo"
                $job.Results[$key] = "Moved to $($sent.Target)"; $job.Parked++
            }
            $job.Undo[$key] = $undo; $job.UndoByPath[$path] = $undo
            $job.Removed.Add($path)
            # The copy that stays must still be there, unchanged, after each removal.
            if (-not (Test-KeptStill $plan)) {
                $job.Halted = "the kept copy '$($plan.Path)' could not be found unchanged after removing '$path'; undo: $undo"
                Add-Report "STOPPED: $($job.Halted)"
                Write-Log "Removing duplicates stopped: $($job.Halted)"
            }
        } catch {
            Add-Report "Left alone ($($_.Exception.Message)): $path"
            $job.Results[$key] = "Left alone: $($_.Exception.Message)"
            $job.LeftAlone++
        }
        $job.Item = $null
        $job.Index++
    }
    if ($job.Index -ge $job.Work.Count) { Complete-DedupeJob }
    return $true
}

function Complete-DedupeJob {
    $job = $script:DedupeJob
    $csv = foreach ($chosen in $job.Chosen) {
        $group = $chosen.Group
        foreach ($member in $group.Members) {
            $isSelected = @($chosen.Selected | Where-Object { $_.Path -eq $member.Path }).Count -gt 0
            $key = $group.Id + '|' + $member.Path
            [pscustomobject]@{
                Time = (Get-Date -Format 's'); Group = $group.Id; Kind = $group.Kind; Relation = $group.Relation; Tier = $member.Tier
                Match = $(if ($group.Kind -eq 'contained') { "$($group.Pct)%" } else { 'identical' })
                Decision = $(if ($isSelected) { 'Remove' } else { 'Keep' }); Role = $member.Role; Path = $member.Path; Size = $member.Size
                Result = $(if ($isSelected) { $job.Results[$key] } else { 'Kept' }); Undo = $(if ($isSelected) { $job.Undo[$key] } else { '' })
                KeepReason = $group.KeepReason
            }
        }
    }
    $reportPath = Save-OrganizerReport 'Duplicates'
    $csvPath = Save-DecisionsCsv 'Duplicates' $csv
    Write-Log "Removing duplicates finished: $($job.Recycled) moved to the Recycle Bin, $($job.Parked) moved to _to_delete, $($job.LeftAlone) left alone; $($job.Hashed) files hashed again."
    $emptyAfter = @(Get-FoldersEmptiedBy $job.Removed)
    if ($emptyAfter.Count) { Write-Log "Folders left empty by this removal: $($emptyAfter -join '; ')" }
    $job.Result = [pscustomobject]@{ Recycled = $job.Recycled; Parked = $job.Parked; LeftAlone = $job.LeftAlone; Halted = $job.Halted; Lines = @($script:OpLog.ToArray()); ReportPath = $reportPath; CsvPath = $csvPath; EmptyAfter = $emptyAfter }
    $job.Phase = 'done'
}

# The server stops while removing duplicates (Quit): nothing more is removed. An item goes only after its last check,
# so the one under way stays too. The rest is left alone and written to the report, the decisions CSV and the log, as
# when removing stops by itself (Halted). A removal that had already stopped by itself keeps that reason.
function Stop-DedupeJob([string]$Why) {
    $job = $script:DedupeJob
    if (-not $job -or $job.Phase -ne 'running') { return }
    Write-Log "Removing duplicates stopped by $($Why): $($job.Index) of $($job.Work.Count) done."
    if (-not $job.Halted) {
        $job.Halted = "stopped by $Why"
        Add-Report "STOPPED: $($job.Halted)"
    }
    $job.Item = $null
    [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) ([int]::MaxValue))
}

# ---------------------------------------------------------------- folders left empty after removing duplicates
# After duplicates go to the Recycle Bin, the folders that held them may be empty. We walk up from each
# removed item towards its scan root and offer the outermost folder that has nothing left in it (junk
# files such as Thumbs.db count as nothing). They are only listed; removing them needs its own confirm.

function Test-FolderHasNothing([string]$Path, [int]$Depth = 0) {
    if ($Depth -gt 30) { return $false }
    try { $info = [IO.DirectoryInfo]$Path; if (-not $info.Exists) { return $false }; $entries = $info.GetFileSystemInfos() } catch { return $false }
    foreach ($entry in $entries) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        if ($entry -is [IO.DirectoryInfo]) { if (-not (Test-FolderHasNothing $entry.FullName ($Depth + 1))) { return $false } }
        elseif (-not $script:JunkSet.Contains($entry.Name)) { return $false }
    }
    return $true
}

# A folder we must never offer for removal, even when empty.
function Get-EmptyFolderBlock([string]$Path) {
    $normalized = Normalize-Path $Path
    if ($normalized.Equals([IO.Path]::GetPathRoot($normalized), [StringComparison]::OrdinalIgnoreCase)) { return 'drive root' }
    foreach ($root in $script:ScanRoots) { if ($normalized.Equals((Normalize-Path $root), [StringComparison]::OrdinalIgnoreCase)) { return 'a folder you chose to scan' } }
    if (-not (Test-UnderAny $normalized $script:ScanRoots)) { return 'outside the scanned folders' }
    foreach ($userFolder in $script:UserFolders) { if (Test-Under $userFolder $normalized) { return 'a Windows user folder (or holds one)' } }
    if ($normalized.Equals((Normalize-Path (Split-Path $HOME)), [StringComparison]::OrdinalIgnoreCase)) { return 'the Windows Users folder' }
    # Inside a game, program, project or other unit: only the whole unit is removed (step 21). By the scan's records
    # when it holds them, by the disk when it does not (after a restart).
    $unit = Get-EnclosingUnit $normalized $false
    if ($unit) { return "inside the $($unit.Reason) at $($unit.Path): only the whole $(Get-UnitWord $unit.Kind) can be removed" }
    $reason = Get-ProtectionReason $normalized $true (Get-GuardRoots (Get-ProtectedRoots)) $true
    if ($reason) { return $reason }
    return $null
}

function Get-FoldersEmptiedBy($RemovedPaths) {
    $found = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($removed in $RemovedPaths) {
        $outermost = $null
        $current = [IO.Path]::GetDirectoryName($removed.TrimEnd('\'))
        while ($current -and -not (Get-EmptyFolderBlock $current) -and (Test-FolderHasNothing $current)) {
            $outermost = $current
            $current = [IO.Path]::GetDirectoryName($current)
        }
        if ($outermost) { [void]$found.Add($outermost) }
    }
    # Keep only the outermost when one found folder sits inside another.
    $list = @($found)
    return @($list | Where-Object { $inner = $_; -not @($list | Where-Object { -not $_.Equals($inner, [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $inner $_) }).Count } | Sort-Object)
}

# Windows' own call that sends one item to the Recycle Bin, with no dialog but an error, for the empty folders and
# the live duplicates. The caller checks Get-RecycleBinEligibility first: what the Recycle Bin cannot take, Windows
# deletes for good without a word. Alone in a function so the tests can stand in for it and never fill the real one.
function Move-ToRecycleBin([string]$Path, [bool]$IsFolder) {
    if ($IsFolder) {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
    } else {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
    }
    if (Test-Path -LiteralPath $Path) { throw 'Windows did not move it to the Recycle Bin' }
}

# The junk files in a folder that has nothing else (Test-FolderHasNothing), sorted, with their total size.
function Get-FolderJunk([string]$Path) {
    $files = New-Object 'System.Collections.Generic.List[string]'
    $bytes = [long]0
    $folders = New-Object 'System.Collections.Generic.Stack[string]'
    $folders.Push($Path)
    while ($folders.Count) {
        foreach ($entry in ([IO.DirectoryInfo]$folders.Pop()).GetFileSystemInfos()) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($entry -is [IO.DirectoryInfo]) { $folders.Push($entry.FullName) } else { [void]$files.Add($entry.FullName); $bytes += $entry.Length }
        }
    }
    return [pscustomobject]@{ Files = @($files | Sort-Object); Bytes = $bytes }
}

function Remove-EmptyFolders($Payload) {
    if (Test-ApplyRunning) { throw 'Wait until the current task has finished.' }
    # While step 4 compares folders (step 16), only the folders that removing duplicates left empty in this scan may
    # go, and step 4's lists are brought up to date for each one. Steps 1 to 3 still wait.
    $job = $script:Job
    $duringStep4 = Test-ScanRunning
    if ($duringStep4 -and $job.Phase -ne 'folders') { throw 'Wait until the current task has finished.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    Add-Type -AssemblyName Microsoft.VisualBasic
    $script:OpLog = New-Object 'System.Collections.Generic.List[string]'
    $removed = 0; $leftAlone = 0
    foreach ($path in @(@($Payload.paths) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object -Unique)) {
        try {
            if ($duringStep4 -and -not ($null -ne $job.LiveEmptied -and $job.LiveEmptied.Contains($path))) { throw 'it was not left empty by removing duplicates during this scan' }
            $block = Get-EmptyFolderBlock $path
            if ($block) { throw "it is $block" }
            if (-not (Test-FolderHasNothing $path)) { throw 'it is not empty any more' }
            $junk = Get-FolderJunk $path
            # A folder the Recycle Bin cannot take stays where it is.
            $bin = Get-RecycleBinEligibility $path $junk.Bytes
            if (-not $bin.Eligible) { throw "$($bin.Reason), so it could not go to the Recycle Bin" }
            Move-ToRecycleBin $path $true
            Add-Report "Empty folder moved to Recycle Bin: $path"
            foreach ($file in $junk.Files) { Add-Report "Junk file moved to the Recycle Bin with its folder: $file" }
            $removed++
            if ($duringStep4) {
                # It is in the Recycle Bin now: whatever happens below, it is not reported as left alone.
                try { Update-ScanAfterEmptyFolder $path }
                catch { Add-Report "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it ($($_.Exception.Message)); scan again before you remove more: $path" }
            }
        } catch {
            Add-Report "Empty folder left alone ($($_.Exception.Message)): $path"
            $leftAlone++
        }
    }
    if ($duringStep4) { Write-Log "Empty folders removed during step 4: $removed moved to the Recycle Bin, $leftAlone left alone." }
    else { Write-Log "Empty folders after removal: $removed moved to the Recycle Bin, $leftAlone left alone." }
    return [pscustomobject]@{ Removed = $removed; LeftAlone = $leftAlone; Lines = @($script:OpLog.ToArray()) }
}

# Step 16: an empty folder went to the Recycle Bin while step 4 runs (after its first stage, since duplicates can be
# removed only then). It leaves the subfolders of its parent, and it and what was below it leave the list of empty
# folders (a new array, so the stored part of the page state is built again; the route has called Update-ResultsVersion
# too). Nothing else changes: the files that were in it were removed by Remove-LiveDuplicates, which already cleared
# the fingerprints from there up and put each file in RemovedAt, so a folder group found before them is dropped. The
# folder itself gets no RemovedAt entry: it would also drop the groups of the folders above it that still hold.
function Update-ScanAfterEmptyFolder([string]$Path) {
    $record = $script:Dirs[$Path]
    # A folder right inside a chosen folder has no parent record of its own: its parent is the chosen folder's record,
    # made when step 4 starts (Get-DirRecord finds either).
    $parent = Get-DirRecord $(if ($record -and $record.Parent) { $record.Parent } else { [IO.Path]::GetDirectoryName($Path) })
    if ($parent) {
        for ($i = $parent.Subdirs.Count - 1; $i -ge 0; $i--) { if ($parent.Subdirs[$i].Equals($Path, [StringComparison]::OrdinalIgnoreCase)) { $parent.Subdirs.RemoveAt($i) } }
    }
    $left = @($script:EmptyFolders | Where-Object { -not (Test-Under ([string]$_.Path) $Path) })
    if ($left.Count -ne @($script:EmptyFolders).Count) { $script:EmptyFolders = $left }
}

# ---------------------------------------------------------------- duplicates reviewed while step 4 runs
# After step 3 every duplicate file is known (same SHA-256), so they can be reviewed and removed while
# step 4 still compares folders. Removed files are remembered in $job.Removed and left out of step 4's
# file groups. Folder groups found later are protected by the usual check before each removal.

# True when the duplicates of a running scan can be reviewed: step 4 has begun and its folders have their program facts
# (the fingerprint stage). Before that, what is a game or a program is not worked out, so no lock can be trusted
# (step 21). A job without a Fold entry (the tests build their own) is ready.
function Test-LiveReady($Job) {
    if (-not $Job -or $Job.Phase -ne 'folders') { return $false }
    if (-not $Job.ContainsKey('Fold')) { return $true }
    return [bool]($Job.Fold -and $Job.Fold.Stage -notin @('fingerprint', 'zips'))
}

function Get-LiveGroupList {
    $job = $script:Job
    if (-not $job -or $job.Phase -ne 'folders') { throw 'Duplicates can be reviewed here once step 3 has finished.' }
    if (-not (Test-LiveReady $job)) { throw 'Comparing folders has only just begun: duplicates can be reviewed in a moment.' }
    if (-not $job.LiveGroups) {
        $byHash = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        foreach ($file in $script:Files) {
            if ($file.Size -le 0 -or -not $file.Hash -or $job.HashCount[$file.Hash] -lt 2) { continue }
            $list = $byHash[$file.Hash]
            if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $byHash[$file.Hash] = $list }
            [void]$list.Add($file)
        }
        $groups = New-Object 'object[]' $byHash.Count
        $sortKeys = New-Object 'double[]' $byHash.Count
        $i = 0
        foreach ($entry in $byHash.GetEnumerator()) { $groups[$i] = $entry.Value; $sortKeys[$i] = -1.0 * [double]$entry.Value[0].Size * [double]($entry.Value.Count - 1); $i++ }
        # Typed: with untyped arguments PowerShell 5.1 picks the generic overload, which sorts only the keys.
        [Array]::Sort([Array]$sortKeys, [Array]$groups)
        $job.LiveGroups = $groups
        $job.LiveByHash = $byHash
    }
    # The comma keeps a list of one group a list: without it PowerShell unrolls it into that group's files.
    return ,$job.LiveGroups
}

# Names compare the way File Explorer does ("file2" before "file10").
try {
    Add-Type -Namespace Organizer -Name Natural -MemberDefinition '[System.Runtime.InteropServices.DllImport("shlwapi.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int StrCmpLogicalW(string a, string b);'
    Add-Type -TypeDefinition 'public class OrganizerNaturalComparer : System.Collections.Generic.IComparer<string>, System.Collections.IComparer { public int Compare(string a, string b) { return Organizer.Natural.StrCmpLogicalW(a ?? "", b ?? ""); } public int Compare(object a, object b) { return Compare(a as string, b as string); } }' -ReferencedAssemblies ([Organizer.Natural].Assembly.Location)
    $script:NaturalComparer = New-Object OrganizerNaturalComparer
} catch { $script:NaturalComparer = [StringComparer]::OrdinalIgnoreCase }

# The duplicate groups in the order of one column, kept once worked out.
function Get-LiveOrder([string]$Sort) {
    $job = $script:Job
    $groups = Get-LiveGroupList
    if ($Sort -notin @('name', 'location', 'size', 'modified')) { return ,$groups }
    if (-not $job.LiveSorted) { $job.LiveSorted = @{} }
    if (-not $job.LiveSorted.ContainsKey($Sort)) {
        $sorted = [object[]]$groups.Clone()
        $n = $sorted.Length
        switch ($Sort) {
            'name' { $keys = New-Object 'string[]' $n; for ($i = 0; $i -lt $n; $i++) { $keys[$i] = $sorted[$i][0].Name }; [Array]::Sort([Array]$keys, [Array]$sorted, [Collections.IComparer]$script:NaturalComparer) }
            'location' { $keys = New-Object 'string[]' $n; for ($i = 0; $i -lt $n; $i++) { $keys[$i] = $sorted[$i][0].Dir }; [Array]::Sort([Array]$keys, [Array]$sorted, [Collections.IComparer]$script:NaturalComparer) }
            'size' { $keys = New-Object 'long[]' $n; for ($i = 0; $i -lt $n; $i++) { $keys[$i] = $sorted[$i][0].Size }; [Array]::Sort([Array]$keys, [Array]$sorted) }
            'modified' { $keys = New-Object 'long[]' $n; for ($i = 0; $i -lt $n; $i++) { $keys[$i] = $sorted[$i][0].Ticks }; [Array]::Sort([Array]$keys, [Array]$sorted) }
        }
        $job.LiveSorted[$Sort] = $sorted
    }
    return ,$job.LiveSorted[$Sort]
}

# True when one of $Files can be removed on its own: a group whose every copy is locked (inside a game, a program, a
# folder that is never removed...) is not offered, as in the final results. A lock depends on the folder only, so each
# folder is worked out once (step 21).
function Test-LiveFree($Job, $Files) {
    if ($null -eq $Job.LiveDirLock) { $Job.LiveDirLock = @{} }
    foreach ($file in $Files) {
        $dir = [string]$file.Dir
        if (-not $Job.LiveDirLock.ContainsKey($dir)) { $Job.LiveDirLock[$dir] = [bool](Get-LockReason ([IO.Path]::Combine($dir, '_')) $false) }
        if (-not $Job.LiveDirLock[$dir]) { return $true }
    }
    return $false
}

function Get-LiveDuplicates($Payload) {
    $job = $script:Job
    $groups = Get-LiveOrder ([string]$Payload.sort)
    $descending = [bool]$Payload.desc
    $category = [string]$Payload.category
    $offset = [Math]::Max([int]0, [int]$Payload.offset)
    $limit = [Math]::Min([int]500, [Math]::Max([int]1, [int]$Payload.limit))
    if (-not $category) { $category = 'All' }
    # Totals per category are counted once and kept until something is removed.
    if (-not $job.LiveTotals) {
        $totals = @{ All = @{ Count = 0; Extra = 0.0 } }
        foreach ($list in $groups) {
            $leftCount = 0; $first = $null
            $leftFiles = New-Object 'System.Collections.Generic.List[object]'
            foreach ($file in $list) { if (-not $job.Removed.Contains($file.Path)) { $leftCount++; [void]$leftFiles.Add($file); if (-not $first) { $first = $file } } }
            if ($leftCount -lt 2) { continue }
            if (-not (Test-LiveFree $job $leftFiles)) { continue }
            $extraHere = [double]$first.Size * ($leftCount - 1)
            if (-not $totals.ContainsKey($first.Category)) { $totals[$first.Category] = @{ Count = 0; Extra = 0.0 } }
            $totals[$first.Category].Count++; $totals[$first.Category].Extra += $extraHere
            $totals.All.Count++; $totals.All.Extra += $extraHere
        }
        $job.LiveTotals = $totals
    }
    $sum = $job.LiveTotals[$category]
    $total = if ($sum) { $sum.Count } else { 0 }
    $extra = if ($sum) { $sum.Extra } else { 0.0 }
    $page = New-Object 'System.Collections.Generic.List[object]'
    $position = 0
    for ($n = 0; $n -lt $groups.Length; $n++) {
        $list = if ($descending) { $groups[$groups.Length - 1 - $n] } else { $groups[$n] }
        if ($page.Count -ge $limit) { break }
        $left = New-Object 'System.Collections.Generic.List[object]'
        foreach ($file in $list) { if (-not $job.Removed.Contains($file.Path)) { [void]$left.Add($file) } }
        if ($left.Count -lt 2) { continue }
        if (-not (Test-LiveFree $job $left)) { continue }
        if ($category -ne 'All' -and $left[0].Category -ne $category) { continue }
        $position++
        if ($position -le $offset) { continue }
        # Same order as the final keeper choice: a copy that cannot be removed anyway, then a copy in a folder
        # you keep in place, then the best-described path, then the newest, then the shallowest.
        $rows = foreach ($file in $left) {
            $lock = Get-LockReason $file.Path $false
            $kept = if ($script:ScanKeepFolders.Count) { Get-KeptInFolder $file.Path $false } else { '' }
            [pscustomobject]@{ File = $file; Lock = $lock; KeptIn = [string]$kept; Score = (Get-PathScore $file.Path $false) }
        }
        $scored = @($rows | Sort-Object @{ Expression = { [int][bool]$_.Lock }; Descending = $true }, @{ Expression = { [int][bool]$_.KeptIn }; Descending = $true }, @{ Expression = { [double]$_.Score }; Descending = $true }, @{ Expression = { [long]$_.File.Ticks }; Descending = $true }, @{ Expression = { $_.File.Path.Split('\').Length }; Descending = $false }, @{ Expression = { $_.File.Path }; Descending = $false })
        $groupCategory = $left[0].Category
        $keeperPath = $scored[0].File.Path
        [void]$page.Add([pscustomobject]@{
            Id = $list[0].Hash; Category = $groupCategory; Size = $left[0].Size
            Members = @($scored | ForEach-Object {
                [pscustomobject]@{ Path = $_.File.Path; Name = $_.File.Name; Location = $_.File.Dir; Size = $_.File.Size
                    Modified = ([DateTime]::new($_.File.Ticks, [DateTimeKind]::Utc)).ToLocalTime().ToString('yyyy-MM-dd HH:mm'); Keep = ($_.File.Path -eq $keeperPath)
                    LockReason = $_.Lock; KeptIn = $_.KeptIn; Note = (Get-PaperNote $_.File.Path $null) }
            })
        })
    }
    return [pscustomobject]@{ Total = $total; ExtraBytes = $extra; Offset = $offset; Groups = @($page.ToArray()); RemovedCount = $job.Removed.Count; RemovedBytes = $job.RemovedBytes }
}

function Remove-LiveDuplicates($Payload) {
    $job = $script:Job
    [void](Get-LiveGroupList)
    if (Test-ApplyRunning) { throw 'Wait until moving or removing has finished.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    Add-Type -AssemblyName Microsoft.VisualBasic
    $roots = Get-GuardRoots (Get-ProtectedRoots)
    $script:OpLog = New-Object 'System.Collections.Generic.List[string]'
    $recycled = 0; $leftAlone = 0
    $removedNow = New-Object 'System.Collections.Generic.List[string]'
    # Every group is checked before anything is removed, as when removing duplicates after the scan: a
    # mistake in any group stops them all, and none is half done.
    $work = New-Object 'System.Collections.Generic.List[object]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($entry in @($Payload.groups)) {
        if ($null -eq $entry) { continue }
        $list = $job.LiveByHash[[string]$entry.id]
        if ($null -eq $list) { throw 'A selected group is not known. Reopen the list and try again.' }
        if (-not $seen.Add([string]$entry.id)) { throw 'A group was sent twice. Reopen the list and try again.' }
        $left = @($list | Where-Object { -not $job.Removed.Contains($_.Path) })
        $paths = @(@($entry.delete) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $selected = @($left | Where-Object { $candidate = $_.Path; @($paths | Where-Object { $_.Equals($candidate, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 })
        if ($selected.Count -ne $paths.Count) { throw 'A selected file is not part of its group any more. Reopen the list and try again.' }
        if ($selected.Count -ge $left.Count) { throw 'Keep at least one copy in every group.' }
        foreach ($file in $selected) {
            $lock = Get-LockReason $file.Path $false
            if ($lock) { throw "'$($file.Path)' cannot be removed on its own: $lock." }
        }
        [void]$work.Add([pscustomobject]@{ Left = $left; Selected = $selected })
    }
    foreach ($group in $work) {
        $left = $group.Left; $selected = $group.Selected
        # One copy that stays must still be there and unchanged since the scan: same size and time, and
        # hashed again now.
        $keepers = @($left | Where-Object { $selected -notcontains $_ })
        $keeperOk = $null
        foreach ($keeper in $keepers) {
            $info = Get-Item -LiteralPath $keeper.Path -ErrorAction SilentlyContinue
            if (-not $info -or $info.Length -ne $keeper.Size -or $info.LastWriteTimeUtc.Ticks -ne $keeper.Ticks) { continue }
            try { if ((Get-WholeFileHash $keeper.Path) -eq $keeper.Hash) { $keeperOk = $keeper; break } } catch {}
        }
        # It is checked again (size and time) right before each removal; once it fails, nothing more in this
        # group is removed.
        $kept = if ($keeperOk) { @{ Path = $keeperOk.Path; Checks = @([pscustomobject]@{ Path = $keeperOk.Path; Size = $keeperOk.Size; Ticks = $keeperOk.Ticks }) } }
        $stopped = $null
        foreach ($file in $selected) {
            try {
                if ($stopped) { throw $stopped }
                if (-not $keeperOk) { throw 'the copy that stays is missing or changed' }
                if (-not (Test-Path -LiteralPath $file.Path)) { throw 'no longer exists' }
                $alias = Get-AliasReason @($file.Path, $keeperOk.Path)
                if ($alias) { throw $alias }
                $reason = Get-ProtectionReason $file.Path $false $roots $true
                if ($reason) { throw $reason }
                if (Test-FileInUse $file.Path) { throw 'file is in use' }
                if ((Get-WholeFileHash $file.Path) -ne $file.Hash) { throw 'file changed since the scan' }
                $bin = Get-RecycleBinEligibility $file.Path $file.Size
                if (-not $bin.Eligible) { throw "$($bin.Reason), so it could not go to the Recycle Bin" }
                if (-not (Test-KeptStill $kept)) {
                    $stopped = "the kept copy '$($keeperOk.Path)' is missing or changed, so nothing more in this group is removed"
                    throw $stopped
                }
                Move-ToRecycleBin $file.Path $false
                # It is in the Recycle Bin now: said and counted first, so nothing below can make it look left alone.
                Add-Report "Moved to Recycle Bin: $($file.Path)  | undo: restore '$($file.Name)' from the Recycle Bin (it goes back to $($file.Path))"
                $recycled++
                $removedNow.Add($file.Path)
                try {
                    [void]$job.Removed.Add($file.Path)
                    $job.RemovedAt[$file.Path] = [DateTime]::UtcNow.Ticks
                    $job.RemovedBytes += $file.Size
                    $job.LiveTotals = $null
                    # Step 4 must not treat its folder as it was: take the file out, and clear the folder
                    # fingerprints from here up (a folder not fingerprinted yet is simply worked out again).
                    $dirRecord = $script:Dirs[$file.Dir]
                    if ($dirRecord) { [void]$dirRecord.Files.Remove($file) }
                    while ($dirRecord) { $dirRecord.Fp = $null; $dirRecord.Cp = $null; $dirRecord = if ($dirRecord.Parent) { $script:Dirs[$dirRecord.Parent] } else { $null } }
                    if ($keeperOk -and -not (Test-Path -LiteralPath $keeperOk.Path -PathType Leaf)) { Add-Report "WARNING: the kept copy '$($keeperOk.Path)' is gone after this removal; restore '$($file.Name)' from the Recycle Bin" }
                } catch {
                    Add-Report "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it ($($_.Exception.Message)); scan again before you remove more: $($file.Path)"
                }
            } catch {
                Add-Report "Left alone ($($_.Exception.Message)): $($file.Path)"
                $leftAlone++
            }
        }
    }
    Write-Log "Duplicates removed during step 4: $recycled moved to the Recycle Bin, $leftAlone left alone."
    $emptyAfter = @(Get-FoldersEmptiedBy $removedNow)
    # Only these may go to the Recycle Bin while step 4 runs (Remove-EmptyFolders); each is checked again then.
    if ($null -ne $job.LiveEmptied) { foreach ($folder in $emptyAfter) { [void]$job.LiveEmptied.Add($folder) } }
    return [pscustomobject]@{ Recycled = $recycled; LeftAlone = $leftAlone; Lines = @($script:OpLog.ToArray()); EmptyAfter = $emptyAfter }
}

