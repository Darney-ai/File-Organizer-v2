# ---------------------------------------------------------------- duplicates removal

function Test-UnderAny([string]$Path, $Folders) {
    foreach ($folder in $Folders) { if (Test-Under $Path $folder) { return $true } }
    return $false
}

# Removal runs step by step between requests, like moving, so the page can show where it is and a big
# folder does not hold up the server. For every item, right before it is touched: the item and the copy
# that stays must be separate items on disk (ALIAS), both are hashed again and compared with the scan, and
# then the item goes to the Recycle Bin, or, when the Recycle Bin cannot take it and UseToDeleteFolder is
# on, is moved to <drive>:\_to_delete\<time>\... on its own drive. The item and the copy that stays are checked
# for changes (size and time) right before it goes, and the copy that stays again after each action. Every action is
# logged with how to undo it.

function Test-DedupeRunning { return [bool]($script:DedupeJob -and $script:DedupeJob.Phase -eq 'running') }

# The locks a confirmed removal asks again for each ticked item (Get-LockRule kinds), whatever the results saved: a
# Windows user folder, a running program or installed app, and a part of a game, program, project, photo set or music
# album. A name never removed or protected, a boot partition and a folder you excluded from the scan count as the
# results saved them (a member's Locked); a sync root is read again on its own (Get-SyncReason).
$script:RemovalAskedLocks = @('user-folder', 'program', 'unit')

function Invoke-Dedupe($Payload) {
    if (-not $script:Scanned) { throw 'Scan your folders first.' }
    if ((Test-ScanRunning) -or (Test-ApplyRunning)) { throw 'Wait until the current task has finished.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    # The sync roots are read again; when they cannot be, nothing is removed.
    Update-SyncRoots $true
    $groupById = @{}
    foreach ($group in $script:DupGroups) { $groupById[$group.Id] = $group }
    $work = New-Object 'System.Collections.Generic.List[object]'
    $chosenGroups = New-Object 'System.Collections.Generic.List[object]'
    $trimmedRows = @{}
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
        # A row found through a name Windows would trim, or one it reserves for a device (results saved before such names
        # were left out): nothing of it is read now, as Get-SyncReason would read the item or device Windows opens in its
        # place. The removal leaves it alone and says why (Invoke-DedupeStep).
        $trimmedRows[$group.Id] = [string](Get-TrimmedGroupReason $group)
        # Results saved before a lock rule existed carry no lock for it: asked again (RemovalAskedLocks).
        foreach ($pick in $selected) {
            if ($trimmedRows[$group.Id]) { break }
            $freshLock = Get-LockRule ([string]$pick.Path) ($group.Kind -ne 'files')
            if ($freshLock -and $script:RemovalAskedLocks -contains $freshLock.Kind) { throw "'$($pick.Path)' cannot be removed: $($freshLock.Reason)." }
            # Whatever the results say (results saved before carry no such lock): an item a cloud provider keeps in sync,
            # or one that is online-only now, is never removed. Read on the disk now, with every folder above it.
            $synced = Get-SyncReason ([string]$pick.Path) ($group.Kind -ne 'files') $true
            if ($synced) { throw "'$($pick.Path)' cannot be removed: $synced." }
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
        Phase = 'running'; Work = $work; Index = 0; Chosen = $chosenGroups; Item = $null; Kept = @{}; Trimmed = $trimmedRows
        Results = @{}; Undo = @{}; UndoByPath = @{}; Recycled = 0; Parked = 0; LeftAlone = 0; Hashed = 0; Halted = $null
        Removed = (New-Object 'System.Collections.Generic.List[string]'); Roots = (Get-GuardRoots (Get-ProtectedRoots))
        # The rows found changed while removing, marked when the list is brought up to date (Update-ResultsAfterRemoval).
        Changed = (New-Object 'System.Collections.Generic.HashSet[string]')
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
# A zip in a row of copies of one book: checked by the hash of the one file inside it, not of the zip.
function Test-ZippedMember($Group, [string]$Path) {
    return [bool]($Group.Relation -eq 'SAME_BOOK' -and $Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase))
}

# The copy that stays became a link (or a reparse point whose tag cannot be read) after the scan, or a folder in it on
# the way to one of its files did: it is never read through, as it may lead to a copy about to be removed, and nothing
# in its row goes.
function Get-KeptLinkReason([string]$Path, [string]$Kept = '', [string]$Rest = 'so nothing in this row is removed') {
    $what = if ($Kept -and -not $Path.Equals($Kept, [StringComparison]::OrdinalIgnoreCase)) { "'$Path', in the copy you keep ('$Kept')," } else { "the copy you keep, '$Path'," }
    return "$what is a link or junction now (not followed), $Rest"
}

# The first link from $Path up to $Top, both included, or $null. $Seen holds what was read already and found plain, so
# the folders that many files share are read once.
function Get-LinkOnTheWay([string]$Top, [string]$Path, $Seen) {
    $current = $Path
    while ($current -and (Test-Under $current $Top) -and $Seen.Add($current)) {
        if ((Get-PathKind $current) -eq 'link') { return $current }
        $cut = $current.LastIndexOf('\')
        if ($cut -lt 0) { break }
        $parent = $current.Substring(0, $cut)
        if ($parent.EndsWith(':')) { $parent += '\' }
        if ($parent -eq $current) { break }
        $current = $parent
    }
    return $null
}

# The first link in the copy that stays, read now, or $null: the copy itself, and for a folder found inside another
# every folder on the way to each of its matching files. (A kept folder's own files: Get-LiveSnapshot.)
function Get-KeptLink($Plan) {
    if ($Plan.Snapshot) { if ((Get-PathKind $Plan.Path) -eq 'link') { return $Plan.Path }; return $null }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($check in $Plan.Checks) { $link = Get-LinkOnTheWay $Plan.Path $check.Path $seen; if ($link) { return $link } }
    return $null
}

function Get-KeptCopyPlan($Group, $SelectedPaths, $SelectedFolders) {
    $isSelected = { param($p) @($SelectedPaths | Where-Object { $_.Equals($p, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 }
    $rescan = 'these results were saved before file hashes were kept for this check: scan again first'
    if ($Group.Kind -eq 'contained') {
        # Every matching file in the container folder must still be there, unchanged, and not removed.
        $container = @($Group.Members | Where-Object { $_.Role -eq 'container' })[0]
        $tasks = New-Object 'System.Collections.Generic.List[object]'
        $checks = New-Object 'System.Collections.Generic.List[object]'
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($match in $Group.Matches) {
            if ((& $isSelected $match.Path) -or (Test-UnderAny $match.Path $SelectedFolders)) { return @{ Ok = $false; Reason = 'the folder that keeps its files is also being removed' } }
            # Read through no link: not the file, nor a folder on the way to it (one may lead into the folder removed).
            $link = Get-LinkOnTheWay $container.Path $match.Path $seen
            if ($link) { return @{ Ok = $false; Reason = (Get-KeptLinkReason $link $container.Path) } }
            $file = Get-Item -LiteralPath $match.Path -ErrorAction SilentlyContinue
            if (-not $file -or $file.Length -ne $match.Size -or $file.LastWriteTimeUtc.Ticks -ne $match.Ticks) { return @{ Ok = $false; Reason = "the kept copy '$($match.Path)' is missing or changed" } }
            if (-not $match.Hash) { return @{ Ok = $false; Reason = $rescan } }
            [void]$tasks.Add([pscustomobject]@{ Path = $match.Path; Hash = $match.Hash; Kept = $true })
            [void]$checks.Add([pscustomobject]@{ Path = $match.Path; Size = $match.Size; Ticks = $match.Ticks })
        }
        # No matching file listed (results saved without the list, or with an empty one): nothing could be checked in
        # the folder that keeps its files, so the folder inside it is not removed.
        if ($checks.Count -eq 0) { return @{ Ok = $false; Reason = 'no list of its files in the folder that keeps them was kept: scan again first' } }
        return @{ Ok = $true; Path = $container.Path; Tasks = $tasks; Checks = $checks; Hashed = $false }
    }
    foreach ($keeper in $Group.Members) {
        if ($keeper.Role -in @('pairA', 'pairB')) { continue }
        if ((& $isSelected $keeper.Path) -or (Test-UnderAny $keeper.Path $SelectedFolders)) { continue }
        # Its own kind first, read now: a link leaves the whole group alone.
        if ((Get-PathKind $keeper.Path) -eq 'link') { return @{ Ok = $false; Reason = (Get-KeptLinkReason $keeper.Path) } }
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

# Every path a row holds, as the scan listed it: its members, the files of a folder member (its snapshot) and the
# matching files of a container folder.
function Get-RowPaths($Group) {
    $paths = New-Object 'System.Collections.Generic.List[string]'
    foreach ($member in $Group.Members) {
        [void]$paths.Add([string]$member.Path)
        if ($member.Snapshot) { foreach ($key in $member.Snapshot.Keys) { [void]$paths.Add(([string]$member.Path).TrimEnd('\') + '\' + $key) } }
    }
    foreach ($match in $Group.Matches) { if ($match) { [void]$paths.Add([string]$match.Path) } }
    return ,$paths.ToArray()
}

# A row with a name Windows would trim, or one it reserves for a device, in it (Test-LeftOutPath) was found by a scan that
# could have read that name through another item or a device Windows opened in its place: results saved before such
# names were left out. The row cannot be trusted, so nothing in it goes. The reason for the first such path, or $null.
# (Named for the first kind.) The quick look (LeftOutHint) first, at all the paths of the row joined one to a line:
# loading saved results checks every row, and most hold no such name.
function Get-TrimmedRowReason($Paths) {
    if (-not $Paths) { return $null }
    $all = [string[]]$Paths
    if (-not $script:LeftOutHint.IsMatch([string]::Join("`n", $all))) { return $null }
    foreach ($candidate in $all) {
        if ($script:LeftOutHint.IsMatch($candidate) -and (Test-LeftOutPath $candidate)) { return "$(Get-LeftOutWhy $candidate "a name in '$candidate'" 'the scan that found this row could have read another item in its place'): the row cannot be trusted, and nothing in it is removed. Scan again" }
    }
    return $null
}

# The same for a row (Get-RowPaths), with the quick look at the row as it is kept, before the list of its paths is built
# (that costs a call for each file): its members, the names in each folder member's snapshot (joined, by .NET) and its
# matching files. Loading saved results and removing what is ticked check every row; most hold no such name.
function Get-TrimmedGroupReason($Group) {
    $look = $false
    foreach ($member in $Group.Members) {
        if ($script:LeftOutHint.IsMatch([string]$member.Path)) { $look = $true; break }
        if ($member.Snapshot -and $member.Snapshot.Count) {
            $keys = New-Object string[] $member.Snapshot.Count
            $member.Snapshot.Keys.CopyTo($keys, 0)
            if ($script:LeftOutHint.IsMatch([string]::Join("`n", $keys))) { $look = $true; break }
        }
    }
    # @(): one match, or none with a path (a saved line changed by hand), still gives a list to join.
    if (-not $look -and $Group.Matches) { $look = $script:LeftOutHint.IsMatch([string]::Join("`n", [string[]]@($Group.Matches.Path))) }
    if (-not $look) { return $null }
    return Get-TrimmedRowReason (Get-RowPaths $Group)
}

# "size|ticks" of a file as it is on the disk now, or '' when it is gone.
function Get-FileStamp([string]$Path) {
    $info = New-Object IO.FileInfo($Path)
    if (-not $info.Exists) { return '' }
    return '{0}|{1}' -f $info.Length, $info.LastWriteTimeUtc.Ticks
}

# Before and after a removal: the copy that stays is still there with the same files (size and time), and is no link now.
function Test-KeptStill($Plan) {
    try {
        if (Get-KeptLink $Plan) { return $false }
        if ($Plan.Snapshot) { return (Test-Path -LiteralPath $Plan.Path -PathType Container) -and (Test-SameSnapshot $Plan.Snapshot (Get-LiveSnapshot $Plan.Path $true)) }
        # A plan with nothing to check proves nothing: it is never taken as the copy still there.
        if ($null -eq $Plan.Checks -or $Plan.Checks.Count -eq 0) { return $false }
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

# The last look at an item right before it goes to the Recycle Bin or _to_delete, read on the disk now (nothing is taken
# from the scan or from an earlier check): it is still a plain file or folder (not a link, a junction, a synced or an
# online-only item); it is still the item that was checked, when the caller kept its identity from then
# (Get-PhysicalId: volume and file ID, which a replaced file or a swapped folder above it does not keep); and it is not
# the same item on disk as a copy that stays (Get-AliasReason, as when the removal was checked). Throws with the reason.
# An identity that could not be read when kept is not compared (Get-PhysicalId answers for no path then, and the Recycle
# Bin check refuses every item), and Get-AliasReason, as before, passes a path whose identity it cannot read.
function Assert-ItemUnchanged([string]$Path, $ExpectedId, [string[]]$KeptPaths = @()) {
    $kind = Get-PathKind $Path
    if ($kind -eq 'link') { throw "Is a link or junction (not followed): $Path" }
    if ($kind) { throw "Is not a plain file or folder any more ($kind): $Path" }
    if ($ExpectedId) {
        $now = Get-PhysicalId $Path
        if (-not $now) { throw "where it really is on disk could not be found again: $Path" }
        if ($now.Id -ne $ExpectedId.Id) { throw "It is not the item that was checked any more (replaced or moved since): $Path" }
    }
    if ($KeptPaths.Count) {
        $alias = Get-AliasReason (@($Path) + $KeptPaths)
        if ($alias) { throw $alias }
    }
}

# Removes an item the one way the organizer removes anything: to the Recycle Bin, or, when the Recycle Bin cannot
# take it and UseToDeleteFolder is on, to <drive>:\_to_delete\<time>\... on its own drive. Used by removing
# duplicates and by moving to another drive. Returns How ('bin', 'parked', or $null when neither could take it,
# with the Reason), Target (for 'parked') and Undo. Throws when Windows did not do it (a cancelled dialog).
# Throws, too, for an item a cloud provider keeps in sync, a folder that holds a sync root and an online-only item,
# read on the disk now with every folder above it. Every caller checks that before; this is the last check, here
# where items are removed, so that no caller can send one past it.
function Send-ToBinOrParked([string]$Path, [bool]$IsFolder, [long]$Size, [string]$Stamp, $ExpectedId = $null, [string[]]$KeptPaths = @()) {
    $synced = Get-SyncReason $Path $IsFolder $true
    if ($synced) { throw ($synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1)) }
    $bin = Get-RecycleBinEligibility $Path $Size
    # Right before the item goes (to the Recycle Bin or to _to_delete), after the reads above.
    Assert-ItemUnchanged $Path $ExpectedId $KeptPaths
    if ($bin.Eligible) {
        if (-not (Test-BinSessionInteractive)) { throw $script:BinNotInteractiveReason }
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

# A file bigger than RecheckSliceBytes is hashed again in pieces of RecheckChunkBytes, a slice at a time, so that a very
# big one does not hold up the page.
$script:RecheckSliceBytes = 16MB
$script:RecheckChunkBytes = 1MB

# Closes the file being hashed again, if there is one.
function Close-RecheckPart($Item) {
    if (-not $Item -or -not $Item.Part) { return }
    foreach ($open in @($Item.Part.Stream, $Item.Part.Sha)) { if ($open) { try { $open.Dispose() } catch {} } }
    $Item.Part = $null
}

# Hashes a file again for one slice: its SHA-256 when it is read to its end, $null when there is more to read (what is
# open is kept in $Item.Part). Whatever goes wrong, the file is closed.
function Step-RecheckHash($Item, [string]$Path, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    if (-not $Item.Part) {
        $info = New-Object IO.FileInfo($Path)
        if (-not $info.Exists -or $info.Length -le $script:RecheckSliceBytes) { return (Get-WholeFileHash $Path) }
        $Item.Part = @{ Stream = (Open-ReadStream $Path); Sha = [Security.Cryptography.SHA256]::Create(); Buffer = (New-Object byte[] $script:RecheckChunkBytes) }
    }
    $part = $Item.Part
    $hash = $null
    try {
        do {
            $read = $part.Stream.Read($part.Buffer, 0, $part.Buffer.Length)
            if ($read -gt 0) { [void]$part.Sha.TransformBlock($part.Buffer, 0, $read, $null, 0); continue }
            [void]$part.Sha.TransformFinalBlock($part.Buffer, 0, 0)
            $hash = Get-HashText $part.Sha.Hash
        } while (-not $hash -and $Watch.ElapsedMilliseconds -lt $Milliseconds)
    } catch { Close-RecheckPart $Item; throw }
    if ($hash) { Close-RecheckPart $Item }
    return $hash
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
        $sending = $false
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
                # A row found through a name Windows would trim, or one it reserves for a device (in results saved before such
                # names were left out): every path of the row is looked at, the copies that stay and the files inside folders too, before anything is
                # opened. Once per row, for all its items.
                if ($null -eq $job.Trimmed) { $job.Trimmed = @{} }
                if (-not $job.Trimmed.ContainsKey($group.Id)) { $job.Trimmed[$group.Id] = [string](Get-TrimmedGroupReason $group) }
                $trimmedRow = $job.Trimmed[$group.Id]
                if ($trimmedRow) { throw $trimmedRow }
                # Checks that need no hashing, then the list of files to hash again.
                if (-not (Test-Path -LiteralPath $path)) { throw 'no longer exists' }
                if (-not $job.Kept.ContainsKey($group.Id)) { $job.Kept[$group.Id] = Get-KeptCopyPlan $group $job.SelectedPaths $job.SelectedFolders }
                $plan = $job.Kept[$group.Id]
                if (-not $plan.Ok) { throw $plan.Reason }
                $alias = Get-AliasReason @($path, $plan.Path)
                if ($alias) { throw $alias }
                $reason = Get-ProtectionReason $path $isFolder $job.Roots $true
                if ($reason) { throw $reason }
                # A link, or a reparse point whose tag cannot be read, is never removed: the scan read a plain file or
                # folder there (a folder's own list of files says the same, below).
                if ((Get-PathKind $path) -eq 'link') { throw "Is a link or junction (not followed): $path" }
                # What it is on disk now, before anything is listed or hashed: the item that goes at the end must be this one.
                $itemId = Get-PhysicalId $path
                $tasks = New-Object 'System.Collections.Generic.List[object]'
                $fileStamp = $null
                if ($isFolder) {
                    if (-not $member.Snapshot) { throw 'no list of its files was kept: scan again first' }
                    if (-not (Test-SameSnapshot $member.Snapshot (Get-LiveSnapshot $path))) { throw 'folder changed since the scan' }
                    $own = Get-SnapshotTasks $path $member.Snapshot $false
                    if ($null -eq $own) { throw 'these results were saved before file hashes were kept for this check: scan again first' }
                    $tasks.AddRange($own)
                } else {
                    if (Test-FileInUse $path) { throw 'file is in use' }
                    # Its size and time before it is hashed, compared again right before it goes.
                    $fileStamp = Get-FileStamp $path
                    [void]$tasks.Add([pscustomobject]@{ Path = $path; Hash = $group.Hash; Kept = $false; Inner = (Test-ZippedMember $group $path) })
                }
                # The copy that stays is hashed once per group.
                if (-not $plan.Hashed) { $tasks.AddRange($plan.Tasks) }
                $job.Item = @{ Tasks = $tasks; I = 0; Id = $itemId; FileStamp = $fileStamp; Part = $null }
            }
            # Hash again, one file at a time (a big one over several slices).
            $item = $job.Item
            while ($item.I -lt $item.Tasks.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
                $task = $item.Tasks[$item.I]
                $actual = $null
                try { $actual = $(if ($task.Inner) { Get-ZipInnerHash $task.Path } else { Step-RecheckHash $item $task.Path $Watch $Milliseconds }) }
                catch {
                    # Made online-only since the scan (a kept copy in a sync root): not downloaded to be checked, so nothing goes.
                    # The raw message on purpose: those two are the organizer's own words for this case (Get-ErrorWords is for people).
                    if (@('online-only', 'the zip is online-only') -ccontains [string]$_.Exception.Message) { throw "'$($task.Path)' is online-only now (not stored on this PC), so it is not downloaded to be checked again" }
                    throw "could not read '$($task.Path)' to check it again: $(Get-ErrorWords $_)"
                }
                # A big file not read to its end yet: on with it in the next slice.
                if ($item.Part) { return $true }
                $item.I++; $job.Hashed++
                if ($actual -ne $task.Hash) { throw $(if ($task.Kept) { "the kept copy '$($task.Path)' changed since the scan" } else { "'$($task.Path)' changed since the scan" }) }
            }
            if ($item.I -lt $item.Tasks.Count) { return $true }
            $plan = $job.Kept[$group.Id]
            $plan.Hashed = $true

            # Read again right before it goes: an item a cloud provider began to keep in sync during the check stays.
            $synced = Get-SyncReason $path $isFolder $true
            if ($synced) { throw ($synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1)) }
            # The copy that stays, read again right before (its plan is made once per row): one that became a link is
            # never relied on, and nothing more in its row goes.
            $link = Get-KeptLink $plan
            if ($link) { $job.Kept[$group.Id] = @{ Ok = $false; Reason = (Get-KeptLinkReason $link $plan.Path) }; throw $job.Kept[$group.Id].Reason }
            # Hashing can take minutes: the item (a file added to a folder, say) and the copy that stays must still be as
            # they were checked. When the copy that stays is not, nothing more in its row goes. Send-ToBinOrParked then
            # looks at the item once more, as the last check.
            if ($isFolder) { if (-not (Test-SameSnapshot $member.Snapshot (Get-LiveSnapshot $path))) { throw 'folder changed since the scan' } }
            elseif ((Get-FileStamp $path) -ne $item.FileStamp) { throw "'$path' changed since the scan" }
            if (-not (Test-KeptStill $plan)) {
                $job.Kept[$group.Id] = @{ Ok = $false; Reason = "the kept copy '$($plan.Path)' is missing or changed, so nothing more in this group is removed" }
                throw $job.Kept[$group.Id].Reason
            }
            $sending = $true
            $sent = Send-ToBinOrParked $path $isFolder $member.Size $job.Stamp $item.Id @($plan.Path)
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
                if ($null -ne $job.Changed) { [void]$job.Changed.Add($group.Id) }
                Add-Report "STOPPED: $($job.Halted)"
                Write-Log "Removing duplicates stopped: $($job.Halted)"
            }
        } catch {
            Add-Report "Left alone ($(Get-ErrorWords $_)): $path"
            $job.Results[$key] = "Left alone: $(Get-ErrorWords $_)"
            $job.LeftAlone++
            # It, or the copy kept, changed since the scan, or a folder is still there after Windows was asked to take it
            # (perhaps in part): its row is marked when the list is brought up to date (Update-ResultsAfterRemoval).
            # The raw message on purpose: Test-ChangedReason looks for the organizer's own words, which plain words would not keep.
            if ($null -ne $job.Changed -and ((Test-ChangedReason $_.Exception.Message) -or ($sending -and $isFolder -and (Test-Path -LiteralPath $path)))) { [void]$job.Changed.Add($group.Id) }
        }
        Close-RecheckPart $job.Item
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
    # The list brought up to date: what went (removed, or no longer there when its turn came), every copy tried, and
    # the rows found changed. An item in two rows is one item.
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $gone = foreach ($entry in $job.Work) {
        $path = [string]$entry.Member.Path
        if (-not ($job.Removed.Contains($path) -or [string]$job.Results[$entry.Group.Id + '|' + $path] -ceq 'Left alone: no longer exists') -or -not $seen.Add($path)) { continue }
        $isFolder = $entry.Group.Kind -ne 'files'
        [pscustomobject]@{ Path = $path; IsFolder = $isFolder; Size = [long]$entry.Member.Size; FileCount = $(if ($isFolder) { [int]$entry.Member.FileCount } else { 1 }) }
    }
    $tried = @(foreach ($entry in $job.Work) { $entry.Group.Id + '|' + $entry.Member.Path })
    $updated = Invoke-ResultsUpdate @($gone) $tried @($(if ($null -ne $job.Changed) { $job.Changed })) $emptyAfter
    $job.Result = [pscustomobject]@{ Recycled = $job.Recycled; Parked = $job.Parked; LeftAlone = $job.LeftAlone; Halted = $job.Halted; Lines = @($script:OpLog.ToArray()); ReportPath = $reportPath; CsvPath = $csvPath; EmptyAfter = $emptyAfter; Updated = $updated }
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
    Close-RecheckPart $job.Item
    $job.Item = $null
    [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) ([int]::MaxValue))
}

# ---------------------------------------------------------------- folders left empty after removing duplicates
# After duplicates go to the Recycle Bin, the folders that held them may be empty. We walk up from each
# removed item towards its scan root and offer the outermost folder that has nothing left in it (junk
# files such as Thumbs.db count as nothing). They are only listed; removing them needs its own confirm.

function Test-FolderHasNothing([string]$Path, [int]$Depth = 0) {
    if ($Depth -gt 30) { return $false }
    # The folder itself first (the folders in it are read by their entries below): an online-only one is not listed, as
    # listing it would ask the provider for it, and it is not empty. A link in it makes it not empty; the folder itself
    # is read through here, and Move-ToRecycleBin refuses it at the call when it is a link.
    if ($Depth -eq 0 -and (Get-PathKind $Path) -eq 'online') { return $false }
    # A folder you excluded from the scan is never read, nor anything in it: it is not empty, and nor is one that holds it.
    if ($Depth -eq 0 -and (Test-InExcluded $Path)) { return $false }
    try { $info = [IO.DirectoryInfo]$Path; if (-not $info.Exists) { return $false }; $entries = $info.GetFileSystemInfos() } catch { return $false }
    foreach ($entry in $entries) {
        # A name Windows would trim, or one it reserves for a device (Test-LeftOutName), is never opened: read by its name,
        # "sub." would be "sub", and "CON" the console. The folder is not empty.
        if (Test-LeftOutName $entry.Name) { return $false }
        # A link, a synced item or an online-only one: the folder is not empty.
        if ((Get-EntryAttributes $entry) -band $script:KindBits) { return $false }
        if ($entry -is [IO.DirectoryInfo] -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($entry.FullName)) { return $false }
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
    # Inside a game, program, project or other unit: only the whole unit is removed. By the scan's records
    # when it holds them, by the disk when it does not (after a restart).
    $unit = Get-EnclosingUnit $normalized $false
    if ($unit) { return "inside the $($unit.Reason) at $($unit.Path): only the whole $(Get-UnitWord $unit.Kind) can be removed" }
    # Inside a folder you excluded from the scan, or one that holds it: a game there may not be recognised.
    $excluded = Get-ExcludedNearReason $normalized
    if ($excluded) { return $excluded }
    # A folder you excluded anywhere below it: removed, it would take what was never read along.
    foreach ($excludedFolder in $script:ScanExcluded) {
        if ((Test-Under $excludedFolder $normalized) -and -not $excludedFolder.TrimEnd('\').Equals($normalized.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { return "a folder that holds $excludedFolder, which you excluded from the scan" }
    }
    # A cloud provider keeps it in sync, or it is online-only: read on the disk now (Get-ProtectionReason asks too).
    $synced = Get-SyncReason $normalized $true $true
    if ($synced) { return $(if ($synced.StartsWith('holds ')) { 'a folder that ' + $synced } else { $synced }) }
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

# Windows' own call that sends one item to the Recycle Bin, with no dialog but an error, for the empty folders. The
# caller checks Get-RecycleBinEligibility first: what the Recycle Bin cannot take, Windows deletes for good without a
# word. Alone in a function so the tests can stand in for it and never fill the real one.
# It refuses, as Send-ToBinOrParked does, an item a cloud provider keeps in sync, a folder that holds a sync root and an
# online-only item: the last check, whichever caller sends one (each caller checks before).
function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) {
    $synced = Get-SyncReason $Path $IsFolder $true
    if ($synced) { throw ($synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1)) }
    Assert-ItemUnchanged $Path $ExpectedId $KeptPaths
    if (-not (Test-BinSessionInteractive)) { throw $script:BinNotInteractiveReason }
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
            if ((Get-EntryAttributes $entry) -band $script:KindBits) { continue }
            if ($entry -is [IO.DirectoryInfo]) { $folders.Push($entry.FullName) } else { [void]$files.Add($entry.FullName); $bytes += $entry.Length }
        }
    }
    return [pscustomobject]@{ Files = @($files | Sort-Object); Bytes = $bytes }
}

function Remove-EmptyFolders($Payload) {
    # The folders come from the results of a finished scan: not while a scan runs, or while something is moved or removed.
    if ((Test-ApplyRunning) -or (Test-ScanRunning)) { throw 'Wait until the current task has finished.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    Update-SyncRoots $true
    Add-Type -AssemblyName Microsoft.VisualBasic
    $script:OpLog = New-Object 'System.Collections.Generic.List[string]'
    $removed = 0; $leftAlone = 0
    # The decisions CSV, as removing duplicates and moving write one: each folder, what was done and why, and how to undo it.
    $csv = New-Object 'System.Collections.Generic.List[object]'
    $went = New-Object 'System.Collections.Generic.List[object]'
    foreach ($path in @(@($Payload.paths) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object -Unique)) {
        $row = [pscustomobject]@{ Time = (Get-Date -Format 's'); Decision = 'Remove'; Path = $path; Result = $null; JunkFiles = ''; Undo = '' }
        [void]$csv.Add($row)
        try {
            # A folder Windows would reach under another name, or as a device (Test-LeftOutPath): listed by a scan saved
            # before such names were left out. Nothing is opened.
            if (Test-LeftOutPath $path) { throw "$(Get-LeftOutWhy $path 'a name in its path' 'another folder could go in its place'): scan again" }
            $block = Get-EmptyFolderBlock $path
            if ($block) { throw "it is $block" }
            $folderId = Get-PhysicalId $path
            if (-not (Test-FolderHasNothing $path)) { throw 'it is not empty any more' }
            $junk = Get-FolderJunk $path
            # A folder the Recycle Bin cannot take stays where it is.
            $bin = Get-RecycleBinEligibility $path $junk.Bytes
            if (-not $bin.Eligible) { throw "$($bin.Reason), so it could not go to the Recycle Bin" }
            Move-ToRecycleBin $path $true $folderId
            Add-Report "Empty folder moved to Recycle Bin: $path"
            foreach ($file in $junk.Files) { Add-Report "Junk file moved to the Recycle Bin with its folder: $file" }
            $row.Result = 'Moved to Recycle Bin'; $row.JunkFiles = (@($junk.Files) -join '; ')
            $row.Undo = "restore '$([IO.Path]::GetFileName($path))' from the Recycle Bin (it goes back to $path)"
            $removed++
            [void]$went.Add([pscustomobject]@{ Path = $path; IsFolder = $true; Size = $junk.Bytes; FileCount = $junk.Files.Count })
        } catch {
            Add-Report "Empty folder left alone ($(Get-ErrorWords $_)): $path"
            $row.Result = "Left alone: $(Get-ErrorWords $_)"
            $leftAlone++
        }
    }
    $csvPath = if ($csv.Count) { Save-DecisionsCsv 'EmptyFolders' $csv } else { $null }
    Write-Log "Empty folders after removal: $removed moved to the Recycle Bin, $leftAlone left alone."
    # The list brought up to date: the folders that went leave the list of empty folders, and a row with a folder that
    # held one is marked (Update-ResultsAfterRemoval).
    $updated = Invoke-ResultsUpdate $went.ToArray()
    return [pscustomobject]@{ Removed = $removed; LeftAlone = $leftAlone; Lines = @($script:OpLog.ToArray()); CsvPath = $csvPath; Updated = $updated }
}

# ---------------------------------------------------------------- the list after a removal
# When a removal ends (Complete-DedupeJob), and when the empty folders it left are removed (Remove-EmptyFolders), the
# results are brought up to date and saved, with no scan, so "Back to Duplicates" shows the list as it is now. Nothing
# is hashed or compared again here: that is a scan. What changes:
# - The copies at or inside what went leave their rows (Select-PresentCopies, as when saved results are loaded): a row
#   left with fewer than two copies goes, and the next biggest rows come on the page in their place.
# - A row whose comparison may no longer hold is marked, not compared again: every copy is locked with
#   $script:ChangedRowReason, none is ticked, and its space is not counted as space to free (Get-DupTotalsByCategory).
#   That is a row with a folder that held something that went; a row the removal found changed ($Changed: an item, or
#   the copy kept, changed since the scan, or a folder is still there after Windows was asked to take it, perhaps in
#   part); and a row with a copy at a path that went where something is again. The marks are saved with the copies
#   (Locked, LockReason), so a reload or a restart shows them. A copy left alone for another reason (in use,
#   online-only, protected) changes nothing in its row.
# - The ticks of the copies the removal tried ($Tried, the keys "row id|path": gone or left alone, and the Done box
#   says why, to tick again) and of the marked rows are taken off. A row new on the page comes with its suggested
#   ticks, as after a scan. A row whose every copy is ticked now (the copy that stayed went through another row while
#   the filters hid this one) gets back the copy it suggests keeping. Other ticks stay.
# - Top items that went leave the plan, and one that held what went is that much smaller (by the sizes the scan
#   found). An item's category stays as scanned.
# - The folders left empty ($Empty) join the list of empty folders, and those that went leave it.
# The scan stays the same one (ScanId), so the page keeps its filters and its page, and an open Visual compare tab sees
# new results (Rv) and says to reload. $Gone: what went, each with Path, IsFolder, Size and FileCount.
# A removal that can leave a folder in part (a Recycle Bin call that stops halfway) puts its row in $Changed, as
# Invoke-DedupeStep does for a folder still there after Windows was asked to take it.
$script:ChangedRowReason = 'Changed by the last removal: scan again to compare this row again'

# The folders above a path, nearest first, each without a closing backslash ('D:' for the root of a drive).
function Get-PathsAbove([string]$Path) {
    $current = $Path.TrimEnd('\')
    while (($cut = $current.LastIndexOf('\')) -gt 0) { $current = $current.Substring(0, $cut); $current }
}

# True when $Path, or a folder above it, is in $Set (paths without a closing backslash).
function Test-AtOrInside([string]$Path, $Set) {
    if ($Set.Contains($Path.TrimEnd('\'))) { return $true }
    foreach ($above in (Get-PathsAbove $Path)) { if ($Set.Contains($above)) { return $true } }
    return $false
}

# A reason an item was left alone that says it, or the copy kept, is not as the scan found it. Not that of a removal
# that had stopped ("not removed: ..."): those items were not tried.
function Test-ChangedReason([string]$Why) {
    if ($Why.StartsWith('not removed: ')) { return $false }
    return $Why -match 'changed since the scan|is missing or changed|missing, changed, or also being removed|not the item that was checked any more|is a link or junction now|^Is a link or junction \(not followed\)'
}

function Update-ResultsAfterRemoval($Gone, $Tried = @(), $Changed = @(), $Empty = @()) {
    $ignoreCase = [StringComparer]::OrdinalIgnoreCase
    $goneSet = New-Object 'System.Collections.Generic.HashSet[string]' $ignoreCase
    $holders = New-Object 'System.Collections.Generic.HashSet[string]' $ignoreCase
    foreach ($item in @($Gone)) {
        if (-not $item -or -not $item.Path) { continue }
        [void]$goneSet.Add(([string]$item.Path).TrimEnd('\'))
        foreach ($above in (Get-PathsAbove ([string]$item.Path))) { [void]$holders.Add($above) }
    }
    # The ticks as they are now, and the copies the page lists now: a copy listed only after this is new on the page.
    $selection = if ($script:Selection -and $script:Selection.ScanId -ceq [string]$script:ScanId) { $script:Selection } else { $null }
    $listed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    if ($selection) { foreach ($key in (Get-TickIndex).Copies.Keys) { [void]$listed.Add($key) } }

    # The copies that went, and the rows to mark.
    $goneKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $touched = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $marked = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($id in @($Changed)) { if ($id) { [void]$marked.Add([string]$id) } }
    $rowCount = @($script:DupGroups).Count
    # Every copy of every row is looked at, so inline and quick: a copy whose first folder on its drive ("D:\Books") is
    # not that of anything that went is neither inside it nor above it.
    $firstFolder = { param([string]$P) if ($P.Length -gt 3 -and $P[1] -eq ':' -and $P[2] -eq '\') { $cut = $P.IndexOf('\', 3); if ($cut -lt 0) { $P } else { $P.Substring(0, $cut) } } else { '' } }
    $firsts = New-Object 'System.Collections.Generic.HashSet[string]' $ignoreCase
    $anyPlace = $false
    foreach ($path in $goneSet) { $first = & $firstFolder $path; if ($first) { [void]$firsts.Add($first) } else { $anyPlace = $true } }
    if ($goneSet.Count) {
        foreach ($group in @($script:DupGroups)) {
            $isFolder = $group.Kind -ne 'files'
            foreach ($member in $group.Members) {
                $path = ([string]$member.Path).TrimEnd('\')
                if (-not $anyPlace -and $path.Length -gt 3 -and $path[1] -eq ':' -and $path[2] -eq '\') {
                    $cut = $path.IndexOf('\', 3)
                    if (-not $firsts.Contains($(if ($cut -lt 0) { $path } else { $path.Substring(0, $cut) }))) { continue }
                }
                $inside = $goneSet.Contains($path); $above = $path
                while (-not $inside -and ($cut = $above.LastIndexOf('\')) -gt 0) { $above = $above.Substring(0, $cut); $inside = $goneSet.Contains($above) }
                $path = [string]$member.Path
                if ($inside) {
                    # Something is at that path again (put back since): the row is not as compared, so it is marked.
                    $there = -not (Test-LeftOutPath $path) -and $(if ($isFolder) { [IO.Directory]::Exists($path) } else { [IO.File]::Exists($path) })
                    if ($there) { [void]$marked.Add([string]$group.Id) }
                    else { [void]$goneKeys.Add([string]$group.Id + '|' + $path); [void]$touched.Add([string]$group.Id) }
                } elseif ($isFolder -and $group.Kind -ne 'pair' -and $holders.Contains($path.TrimEnd('\'))) {
                    # A folder that held something that went. A pair is not compared as a whole: its file rows are.
                    [void]$marked.Add([string]$group.Id)
                }
            }
        }
    }
    $rows = (Select-PresentCopies @($script:DupGroups) $goneKeys $touched).Groups
    $markedRows = 0
    foreach ($group in $rows) {
        if (-not $marked.Contains([string]$group.Id)) { continue }
        $markedRows++
        foreach ($member in $group.Members) { $member.Locked = $true; $member.Delete = $false; $member.LockReason = $script:ChangedRowReason }
    }
    $script:DupGroups = $rows

    # Top items: those that went leave the plan; one that held what went is that much smaller.
    $topsGone = 0
    # ToArray: @() around a generic list fails in Windows PowerShell 5.1.
    foreach ($top in $script:Tops.ToArray()) {
        if (-not (Test-AtOrInside ([string]$top.Path) $goneSet)) { continue }
        [void]$script:Tops.Remove($top); [void]$script:TopById.Remove([string]$top.Id); $topsGone++
    }
    foreach ($group in $script:GroupTops.ToArray()) {
        if (Test-AtOrInside ([string]$group.Path) $goneSet) { [void]$script:GroupTops.Remove($group); [void]$script:TopById.Remove([string]$group.Id); continue }
        $group.Members = [string[]]@(@($group.Members) | Where-Object { $script:TopById.ContainsKey([string]$_) })
    }
    foreach ($root in $script:RootRoles) {
        if ($root.GroupId -and -not $script:TopById.ContainsKey([string]$root.GroupId)) { $root.GroupId = $null }
        if ($root.SetId -and -not $script:TopById.ContainsKey([string]$root.SetId)) { $root.SetId = $null }
    }
    $byPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' $ignoreCase
    foreach ($top in @($script:Tops.ToArray()) + @($script:GroupTops.ToArray())) {
        if (-not $top) { continue }
        $key = ([string]$top.Path).TrimEnd('\')
        if (-not $byPath.ContainsKey($key)) { $byPath[$key] = New-Object 'System.Collections.Generic.List[object]' }
        [void]$byPath[$key].Add($top)
    }
    foreach ($item in @($Gone)) {
        if (-not $item -or -not $item.Path) { continue }
        foreach ($above in (Get-PathsAbove ([string]$item.Path))) {
            if (-not $byPath.ContainsKey($above)) { continue }
            foreach ($top in $byPath[$above]) {
                $top.Size = [Math]::Max([long]0, [long]$top.Size - [long]$item.Size)
                $top.MoveSize = [Math]::Max([long]0, [long]$top.MoveSize - [long]$item.Size)
                $top.FileCount = [Math]::Max(0, [int]$top.FileCount - [int]$item.FileCount)
            }
        }
    }
    # Games and programs that went; the empty folders.
    if ($goneSet.Count) { $script:AppUnits = @(@($script:AppUnits) | Where-Object { $_ -and -not (Test-AtOrInside ([string]$_.Path) $goneSet) }) }
    $paths = New-Object 'System.Collections.Generic.HashSet[string]' $ignoreCase
    $folders = New-Object 'System.Collections.Generic.List[object]'
    foreach ($folder in @($script:EmptyFolders)) { if ($folder -and -not (Test-AtOrInside ([string]$folder.Path) $goneSet) -and $paths.Add(([string]$folder.Path).TrimEnd('\'))) { [void]$folders.Add($folder) } }
    foreach ($path in @($Empty)) {
        if (-not $path -or -not $paths.Add(([string]$path).TrimEnd('\'))) { continue }
        [void]$folders.Add([pscustomobject]@{ Path = [string]$path; Name = [IO.Path]::GetFileName(([string]$path).TrimEnd('\')); Location = [IO.Path]::GetDirectoryName(([string]$path).TrimEnd('\')) })
    }
    # Only the outermost of a chain, as the scan lists them.
    $script:EmptyFolders = @($folders | Where-Object { $folder = $_; -not @(Get-PathsAbove ([string]$folder.Path) | Where-Object { $paths.Contains($_) }).Count } | Sort-Object Path)
    Update-ResultsVersion

    # The ticks: the copies tried and those of the marked rows go, a row new on the page comes with its suggested ticks,
    # and every row keeps a copy.
    if ($selection) {
        $set = $selection.Set
        foreach ($key in @($Tried)) { [void]$set.Remove([string]$key) }
        foreach ($key in $goneKeys) { [void]$set.Remove($key) }
        $copies = (Get-TickIndex).Copies
        foreach ($copy in $copies.GetEnumerator()) {
            $member = $copy.Value.Member
            if ($member.Locked) { [void]$set.Remove($copy.Key) }
            elseif (-not $listed.Contains($copy.Key) -and $member.Delete) { [void]$set.Add($copy.Key) }
        }
        $checked = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        foreach ($copy in $copies.Values) {
            $page = $copy.Group
            if ($page.Kind -eq 'contained' -or -not $checked.Add([string]$page.Id)) { continue }
            $staying = @($page.Members | Where-Object { $_.Locked -or -not $set.Contains([string]$page.Id + '|' + [string]$_.Path) })
            if ($staying.Count) { continue }
            $keeper = @(@($page.Members | Where-Object { $_.Keep }) + @($page.Members))[0]
            [void]$set.Remove([string]$page.Id + '|' + [string]$keeper.Path)
        }
        $script:SelectionSeq++
    }
    Write-Log ("The list was brought up to date after the removal, with no scan: {0} copies left it, {1} rows went, {2} rows are marked as changed until the next scan, {3} top-level items went." -f $goneKeys.Count, ($rowCount - @($rows).Count), $markedRows, $topsGone)
    Save-ScanResults
}

# Update-ResultsAfterRemoval for a caller that must finish whatever happens: $true when the list is up to date. When it
# is not, the log says why, and the page offers only a new scan.
function Invoke-ResultsUpdate($Gone, $Tried = @(), $Changed = @(), $Empty = @()) {
    if (-not $script:Scanned) { return $false }
    if (-not (@($Gone).Count + @($Tried).Count + @($Changed).Count + @($Empty).Count)) { return $true }
    try { Update-ResultsAfterRemoval $Gone $Tried $Changed $Empty; return $true }
    catch {
        Write-Log "The list could not be brought up to date after the removal, so scan again: $(Get-ErrorWords $_ -Log)"
        Update-ResultsVersion
        return $false
    }
    # Either way the rows changed, or may have: a tab that did not remove sees it in its ping (RowsSeq).
    finally { $script:RowsSeq++ }
}

# ---------------------------------------------------------------- duplicates found so far, while step 4 runs
# After step 3 every duplicate file is known (same SHA-256), so they can be looked at while step 4 still compares
# folders. The list is for reading only: nothing is removed from it. Duplicates are removed from the results, once the
# scan has finished and its folders are compared too.

# True when the duplicates of a running scan can be reviewed: step 4 has begun and its folders have their program facts
# (the fingerprint stage). Before that, what is a game or a program is not worked out, so no lock can be trusted.
# A job without a Fold entry (the tests build their own) is ready.
function Test-LiveReady($Job) {
    if (-not $Job -or $Job.Phase -ne 'folders') { return $false }
    if (-not $Job.ContainsKey('Fold')) { return $true }
    return [bool]($Job.Fold -and $Job.Fold.Stage -notin @('fingerprint', 'zips'))
}

function Get-LiveGroupList {
    $job = $script:Job
    # A click that reaches the organizer just after a short scan has finished: the page shows the results at its next look.
    if ($job -and $job.Phase -eq 'done') { throw 'The scan has finished: its duplicates are in the results.' }
    # The same words as the button's tooltip on the page.
    if (-not $job -or $job.Phase -ne 'folders') { throw 'Duplicates can be reviewed here shortly after step 4 (Compare folders) begins.' }
    if (-not (Test-LiveReady $job)) { throw 'Comparing folders has only just begun: duplicates can be reviewed in a moment.' }
    if (-not $job.LiveGroups) {
        # A file inside a folder that has an identical twin is not listed: the final list compares such folders as whole
        # folders and lists nothing inside them on its own. Its other copies are listed only when two are left outside
        # such folders. Step 4 knows these folders before this list opens (Test-LiveReady, TwinDirs); a job without them
        # (the tests build their own) leaves nothing out.
        $twins = if ($job.Fold) { $job.Fold.TwinDirs } else { $null }
        $inTwin = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)
        $leftOut = 0
        $byHash = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        foreach ($file in $script:Files) {
            if ($file.Size -le 0 -or -not $file.Hash -or $job.HashCount[$file.Hash] -lt 2) { continue }
            if ($twins -and $twins.Count) {
                $dir = [string]$file.Dir
                $twin = $false
                if (-not $inTwin.TryGetValue($dir, [ref]$twin)) { $twin = Test-UnderSet $dir $twins; $inTwin[$dir] = $twin }
                if ($twin) { $leftOut++; continue }
            }
            $list = $byHash[$file.Hash]
            if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $byHash[$file.Hash] = $list }
            [void]$list.Add($file)
        }
        if ($leftOut) {
            $hashes = New-Object 'string[]' $byHash.Count
            $byHash.Keys.CopyTo($hashes, 0)
            foreach ($hash in $hashes) { if ($byHash[$hash].Count -lt 2) { [void]$byHash.Remove($hash) } }
        }
        $groups = New-Object 'object[]' $byHash.Count
        $sortKeys = New-Object 'double[]' $byHash.Count
        $i = 0
        foreach ($entry in $byHash.GetEnumerator()) { $groups[$i] = $entry.Value; $sortKeys[$i] = -1.0 * [double]$entry.Value[0].Size * [double]($entry.Value.Count - 1); $i++ }
        # Typed: with untyped arguments PowerShell 5.1 picks the generic overload, which sorts only the keys.
        [Array]::Sort([Array]$sortKeys, [Array]$groups)
        $job.LiveGroups = $groups
    }
    # The comma keeps a list of one group a list: without it PowerShell unrolls it into that group's files.
    return ,$job.LiveGroups
}

# Names compare the way File Explorer does ("file2" before "file10"): Windows' StrCmpLogicalW, declared inside the
# comparer itself. (Declared in a type of its own, it was never found: that type's assembly is made in memory, so its
# Location is '' and the Add-Type that referenced it failed with "String cannot have zero length"; names then sorted
# "file10" before "file2".) If it still fails, names sort letter by letter, and the reason is kept here.
$script:NaturalComparerError = $null
try {
    Add-Type -TypeDefinition 'public class OrganizerNaturalComparer : System.Collections.Generic.IComparer<string>, System.Collections.IComparer { [System.Runtime.InteropServices.DllImport("shlwapi.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] static extern int StrCmpLogicalW(string a, string b); public int Compare(string a, string b) { return StrCmpLogicalW(a ?? "", b ?? ""); } public int Compare(object a, object b) { return Compare(a as string, b as string); } }'
    $script:NaturalComparer = New-Object OrganizerNaturalComparer
} catch { $script:NaturalComparer = [StringComparer]::OrdinalIgnoreCase; $script:NaturalComparerError = (Get-ErrorWords $_) }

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
# folder that is never removed...) is not listed, as in the final results. A lock depends on the folder only, so each
# folder is worked out once.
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
    # Totals per category are counted once and kept.
    if (-not $job.LiveTotals) {
        $totals = @{ All = @{ Count = 0; Extra = 0.0 } }
        foreach ($list in $groups) {
            if ($list.Count -lt 2 -or -not (Test-LiveFree $job $list)) { continue }
            $first = $list[0]
            $extraHere = [double]$first.Size * ($list.Count - 1)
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
        if ($list.Count -lt 2 -or -not (Test-LiveFree $job $list)) { continue }
        if ($category -ne 'All' -and $list[0].Category -ne $category) { continue }
        $position++
        if ($position -le $offset) { continue }
        # The keys of the results' keeper choice (Get-KeeperSortKeys), with a guard of this list's own: a copy that cannot
        # be removed anyway, then a copy in a folder you keep in place, each counted on its own (of two copies that cannot
        # be removed, the one in a kept folder first). Unlike the results (Set-GroupKeeper), this list does not rank
        # project, game or program internals, a zipped book or the shorter path, so the two can name different keepers.
        $rows = foreach ($file in $list) {
            $lock = Get-LockReason $file.Path $false
            $kept = if ($script:ScanKeepFolders.Count) { Get-KeptInFolder $file.Path $false } else { '' }
            [pscustomobject]@{ File = $file; Lock = $lock; KeptIn = [string]$kept; Score = (Get-PathScore $file.Path $false); Depth = (Get-PathDepth $file.Path); Ticks = $file.Ticks; Path = $file.Path }
        }
        $scored = @($rows | Sort-Object (Get-KeeperSortKeys { 2 * [int][bool]$_.Lock + [int][bool]$_.KeptIn }))
        $groupCategory = $list[0].Category
        $keeperPath = $scored[0].File.Path
        # The kept copy is in a cloud provider's sync root: the note on the other copies says why the results never tick
        # them for you.
        $keeperSynced = Get-SyncProvider $keeperPath $false
        $syncNote = if ($keeperSynced) { Get-SyncedKeeperNote $keeperSynced } else { $null }
        # A copy next to another copy in the same folder under another name: the results never tick it for you either.
        $beside = Get-BesideNames $scored $false
        [void]$page.Add([pscustomobject]@{
            Id = $list[0].Hash; Category = $groupCategory; Size = $list[0].Size
            Members = @(for ($i = 0; $i -lt $scored.Count; $i++) {
                $row = $scored[$i]
                $note = Get-PaperNote $row.File.Path $null
                if ($syncNote -and $row.File.Path -ne $keeperPath -and -not $row.Lock) { $note = if ($note) { $note + '; ' + $syncNote } else { $syncNote } }
                if ($null -ne $beside -and $beside[$i] -and $row.File.Path -ne $keeperPath -and -not $row.Lock) {
                    $besideNote = Get-BesideNote ([string]$beside[$i]) $false
                    $note = if ($note) { $note + '; ' + $besideNote } else { $besideNote }
                }
                [pscustomobject]@{ Path = $row.File.Path; Name = $row.File.Name; Location = $row.File.Dir; Size = $row.File.Size
                    Modified = (Format-FileTime $row.File.Ticks); Keep = ($row.File.Path -eq $keeperPath)
                    LockReason = $row.Lock; KeptIn = $row.KeptIn; Note = $note }
            })
        })
    }
    return [pscustomobject]@{ Total = $total; ExtraBytes = $extra; Offset = $offset; Groups = @($page.ToArray()) }
}
