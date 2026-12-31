# ---------------------------------------------------------------- the state as the page gets it
# The page asks for the whole state often (GET /api/state, and the replies of /api/update, /api/scan,
# /api/scan-cancel, /api/settings-ack, /api/keep-in-place): on a big scan about 5 MB of JSON, and about a second to
# build. Most of it comes from the results alone and changes only when the results do: the duplicate rows with their
# copies, the empty folders, the games and programs, the skipped items, the names starting with a dot, and the
# duplicates per category. That part is built once per set of results, with its JSON, and kept, like the
# between-games answer (Get-BetweenUnitIds): it belongs to these very arrays, to the results version, to their counts
# and to the limit per category, and anything else is built again. Everything that follows the plan (items and
# their status, the keep-in-place list, destinations, space, roles, moving under way, progress, the report) is built
# for every request. The page gets the same text, byte for byte, as when the whole state was turned into JSON at once.
# Code that changes rows, copies or these lists in place after they are listed must call Update-ResultsVersion
# (a test lists every place that writes them), and every POST route not on the read-only list below calls it first.
# What is kept is read-only by rule: callers of Get-OrganizerState read those objects and never change them.
$script:ResultsFields = @('Duplicates', 'EmptyFolders', 'Units', 'UnitCount', 'DupSummary', 'Skipped', 'DotSummary', 'DotItems')
$script:ResultsPartStore = $null

# The fields of the state that come from the results alone, the duplicates per category (for Categories) and, once
# asked for, their JSON. -Fresh builds them without the stored part (and without the stored between-games answer)
# and keeps nothing.
function Get-ResultsPart([switch]$Fresh) {
    $groups = $script:DupGroups
    $key = '{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}' -f $script:ResultsVersion, $script:ScanId, @($groups).Count, $Settings.MaxGroupsShownPerCategory,
        @($script:EmptyFolders).Count, $script:DotItems.Count, $script:Skipped.Count, @($script:AppUnits).Count, (@($script:Categories) -join '|')
    $store = $script:ResultsPartStore
    # The line under a row and the space counted apart follow the sync roots, which are a new array each time they are read.
    if (-not $Fresh -and $store -and $store.Key -ceq $key -and [object]::ReferenceEquals($store.Groups, $groups) -and [object]::ReferenceEquals($store.SyncRoots, $script:SyncRoots) -and
        [object]::ReferenceEquals($store.EmptyFolders, $script:EmptyFolders) -and [object]::ReferenceEquals($store.DotItems, $script:DotItems) -and
        [object]::ReferenceEquals($store.Skipped, $script:Skipped) -and [object]::ReferenceEquals($store.AppUnits, $script:AppUnits)) { return $store }

    # Rows where every copy is inside a different game, program or project go to a section of their own:
    # nothing in them can be removed, so they are not counted as duplicates or as space to free.
    $betweenIds = Get-BetweenUnitIds -Fresh:$Fresh
    # Extra copies and space to free per category, counted the same way as in the scan report.
    $dupByCategory = Get-DupTotalsByCategory $betweenIds $groups
    [long]$wasted = 0; [long]$syncedBytes = 0; $syncedRows = 0
    foreach ($entry in $dupByCategory.Values) { $wasted += [long]$entry.Bytes; $syncedBytes += [long]$entry.SyncedBytes; $syncedRows += [int]$entry.SyncedRows }
    $shownPerCategory = @{}
    $dupTotals = @{}
    $topCount = 0
    # Rows under a pair or an overlap go to the page together with it.
    $shownParents = New-Object 'System.Collections.Generic.HashSet[string]'
    $picked = New-Object 'System.Collections.Generic.List[object]'
    # Rows between different units (games, programs, projects, photo sets, music albums): the biggest ones, apart from
    # the per-category limit.
    $betweenShown = New-Object 'System.Collections.Generic.HashSet[string]'
    $betweenCount = 0
    foreach ($group in $groups) {
        if ($betweenIds.Contains([string]$group.Id) -or ($group.ParentId -and $betweenIds.Contains([string]$group.ParentId))) {
            if (-not $group.ParentId) {
                $betweenCount++
                if ($betweenShown.Count -lt $Settings.MaxGroupsShownPerCategory) { [void]$betweenShown.Add([string]$group.Id); [void]$picked.Add($group) }
            }
            continue
        }
        if ($group.ParentId) { continue }
        $topCount++
        $dupTotals[[string]$group.Category] = [int]$dupTotals[[string]$group.Category] + 1
        # Groups are sorted biggest saving first; only the first ones per category go to the page.
        if ([int]$shownPerCategory[[string]$group.Category] -ge $Settings.MaxGroupsShownPerCategory) { continue }
        $shownPerCategory[[string]$group.Category] = [int]$shownPerCategory[[string]$group.Category] + 1
        [void]$shownParents.Add($group.Id)
        [void]$picked.Add($group)
    }
    foreach ($group in $groups) { if ($group.ParentId -and ($shownParents.Contains($group.ParentId) -or $betweenShown.Contains($group.ParentId))) { [void]$picked.Add($group) } }
    $duplicates = foreach ($group in $picked) {
        [pscustomobject]@{
            Id = $group.Id; Kind = $group.Kind; Relation = $group.Relation; Category = $group.Category; Size = $group.Size; FileCount = $group.FileCount
            Between = $betweenShown.Contains([string]$group.Id) -or ($group.ParentId -and $betweenShown.Contains([string]$group.ParentId))
            Pct = $group.Pct; PctB = $group.PctB; Full = $group.Full; Tie = [bool]$group.Tie; Note = $group.Note
            KeepReason = $group.KeepReason; Alias = $group.Alias; Badges = @($group.Badges); Freed = [long]$group.Freed; ParentId = [string]$group.ParentId; ChildCount = [int]$group.ChildCount
            NotFullyRead = [int]$group.NotFullyRead
            # Every copy in cloud sync roots: where to delete the extra ones (worked out here, so saved results get it too).
            SyncNote = (Get-SyncedGroupNote $group)
            Differing = @($group.Differing); DifferingCount = $group.DifferingCount; DifferingBytes = $group.DifferingBytes
            OnlyInB = @($group.OnlyInB); OnlyInBCount = $group.OnlyInBCount; OnlyInBBytes = $group.OnlyInBBytes; CountA = $group.CountA; MatchedCountA = $group.MatchedCountA
            # A foreach over @(): the same copies as a pipeline passes (one $null when there are none), only faster.
            Members = @(foreach ($member in @($group.Members)) {
                [pscustomobject]@{
                    Path = $member.Path; Name = $member.Name; Location = $member.Location; Category = $member.Category; Size = $member.Size; FileCount = $member.FileCount; Modified = $member.Modified
                    Delete = $member.Delete; Keep = [bool]$member.Keep; Tie = [bool]$member.Tie; Locked = $member.Locked; LockReason = $member.LockReason; Note = $member.Note; NamesDiffer = [bool]$member.NamesDiffer
                    FolderPct = $member.FolderPct; FolderFiles = $member.FolderFiles; Tier = [string]$member.Tier; Volume = $member.Volume; Role = $member.Role
                    Unit = [string]$member.Unit; UnitPath = [string]$member.UnitPath; KeptIn = [string]$member.KeptIn
                }
            })
        }
    }
    # In the order the page has always had them.
    $fields = [ordered]@{}
    $fields.Duplicates = @($duplicates)
    $fields.EmptyFolders = @($script:EmptyFolders)
    # The games and programs found (biggest first; the page shows at most 2,000).
    $fields.Units = @($script:AppUnits | Select-Object -First 2000)
    $fields.UnitCount = @($script:AppUnits).Count
    $fields.DupSummary = [pscustomobject]@{ Groups = $topCount; WastedBytes = $wasted; Shown = $shownParents.Count; PerCategoryLimit = $Settings.MaxGroupsShownPerCategory; TotalsByCategory = [pscustomobject]$dupTotals; Between = $betweenCount; SyncedRows = $syncedRows; SyncedBytes = $syncedBytes }
    $fields.Skipped = @($script:Skipped.ToArray())
    # Names starting with a dot: folders first; the page shows at most 2,000, the scan report lists more.
    $dotFolders = 0
    foreach ($item in $script:DotItems) { if ($item.IsFolder) { $dotFolders++ } }
    $fields.DotSummary = [pscustomobject]@{ Total = $script:DotItems.Count; Folders = $dotFolders; Files = $script:DotItems.Count - $dotFolders; Shown = [Math]::Min(2000, $script:DotItems.Count) }
    $dotShown = New-Object 'System.Collections.Generic.List[object]'
    foreach ($item in $script:DotItems) { if ($item.IsFolder -and $dotShown.Count -lt 2000) { [void]$dotShown.Add($item) } }
    foreach ($item in $script:DotItems) { if (-not $item.IsFolder -and $dotShown.Count -lt 2000) { [void]$dotShown.Add($item) } }
    $fields.DotItems = @($dotShown.ToArray())
    $part = [pscustomobject]@{
        Key = $key; Groups = $groups; SyncRoots = $script:SyncRoots; EmptyFolders = $script:EmptyFolders; DotItems = $script:DotItems; Skipped = $script:Skipped; AppUnits = $script:AppUnits
        DupTotals = $dupByCategory; Fields = $fields; Json = $null
    }
    if (-not $Fresh) { $script:ResultsPartStore = $part }
    return $part
}

# The state as JSON. The part that comes from the results is turned into JSON once per set of results and put in its
# place between the fields before it and the fields after it, which are turned into JSON for each request: the same
# text, byte for byte, as the whole state turned into JSON at once (each field sits at the same depth). -Fresh builds
# it all again without the stored part.
function Get-StateJson([switch]$Fresh) {
    $part = if ($script:Scanned) { Get-ResultsPart -Fresh:$Fresh } else { $null }
    $state = Get-OrganizerState $part
    if (-not $state.Scanned) { return ConvertTo-JsonResponse $state }
    if ($null -eq $part.Json) { $json = ConvertTo-JsonResponse ([pscustomobject]$part.Fields); $part.Json = $json.Substring(1, $json.Length - 2) }
    $before = [ordered]@{}; $after = [ordered]@{}; $past = $false
    foreach ($property in $state.PSObject.Properties) {
        if ($script:ResultsFields -contains $property.Name) { $past = $true; continue }
        if ($past) { $after[$property.Name] = $property.Value } else { $before[$property.Name] = $property.Value }
    }
    $head = ConvertTo-JsonResponse ([pscustomobject]$before)
    $tail = ConvertTo-JsonResponse ([pscustomobject]$after)
    return $head.Substring(0, $head.Length - 1) + ',' + $part.Json + ',' + $tail.Substring(1)
}

# The reply of every route that answers with the state.
function New-StateResponse { return [pscustomobject]@{ Status = 200; Type = 'application/json; charset=utf-8'; Body = (Get-StateJson) } }

function Set-OrganizerPlan($Payload) {
    if (-not $script:Scanned) { throw 'Scan your folders first.' }
    if (Test-ApplyRunning) { throw 'Wait until moving or removing has finished.' }
    foreach ($entry in @($Payload.categories)) {
        if ($null -eq $entry) { continue }
        $category = [string]$entry.name
        if ($script:Categories -notcontains $category) { throw "Unknown category: $category" }
        $destination = [string]$entry.destination
        if (-not [string]::IsNullOrWhiteSpace($destination)) { $destination = Resolve-SafeDestination $destination $script:ProtectedRoots }
        $script:CategoryDestinations[$category] = $destination
        $script:CategorySkipped[$category] = [bool]$entry.skip
    }
    $script:ItemCategory = @{}
    foreach ($override in @($Payload.overrides)) {
        if ($null -eq $override) { continue }
        $id = [string]$override.id
        $category = [string]$override.category
        if (-not $script:TopById.ContainsKey($id)) { continue }
        if ($script:Categories -notcontains $category) { throw "Unknown category: $category" }
        $script:ItemCategory[$id] = $category
    }
    $script:ItemSkipped = @{}
    foreach ($id in @($Payload.skips)) { if ($id -and $script:TopById.ContainsKey([string]$id)) { $script:ItemSkipped[[string]$id] = $true } }
    # The chosen folders you switched between "moved as one group" and "sorted item by item" (only when sent).
    if ($Payload -and $Payload.PSObject.Properties['roles']) {
        $overrides = @{}
        foreach ($entry in @($Payload.roles)) {
            if ($null -eq $entry) { continue }
            $role = [string]$entry.role
            if ($role -notin @('group', 'container')) { throw "Unknown role: $role" }
            foreach ($root in $script:RootRoles) {
                if (-not ([string]$root.Path).Equals([string]$entry.path, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not $root.CanSwitch) { throw "This chosen folder cannot be switched: $($root.Path)" }
                if ($role -ne $root.AutoRole) { $overrides[[string]$root.Path] = $role }
            }
        }
        $before = @{}
        foreach ($root in $script:RootRoles) { $before[[string]$root.Path] = Get-RootRole $root }
        $script:RoleOverrides = $overrides
        $switched = @($script:RootRoles | Where-Object { (Get-RootRole $_) -ne $before[[string]$_.Path] })
        foreach ($root in $switched) { Write-Log "Chosen folder switched to $(if ((Get-RootRole $root) -eq 'group') { 'moved as one group' } else { 'sorted item by item' }): $($root.Path)" }
        if ($switched.Count) { Save-RootRoles }
    }
    $script:Finished = $false
    $script:ReviewedSignature = $null
}

function Save-OrganizerReport([string]$Kind) {
    if ($script:OpLog.Count -eq 0) { return $null }
    try {
        $reportPath = Join-Path $script:ReportFolder ('FileOrganizer-{0}-{1}.txt' -f $Kind, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $script:OpLog | Set-Content -LiteralPath $reportPath -Encoding UTF8 -ErrorAction Stop
        $script:LastReportPath = $reportPath
        return $reportPath
    } catch {
        Write-Log "Could not save report: $(Get-ErrorWords $_ -Log)"
        return $null
    }
}

function Save-DecisionsCsv([string]$Kind, $Rows) {
    try {
        $csvPath = Join-Path $script:ReportFolder ('Decisions-{0}-{1}.csv' -f $Kind, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        # Enumerate the rows: in PowerShell 5.1, @() around a generic List makes Export-Csv fail.
        $Rows | ForEach-Object { $_ } | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8
        $script:LastCsvPath = $csvPath
        Write-Log "Decisions written to $csvPath"
        return $csvPath
    } catch {
        Write-Log "Could not write decisions CSV: $(Get-ErrorWords $_ -Log)"
        return $null
    }
}

function Get-ReviewSummary {
    $state = Get-OrganizerState
    if (-not $state.Scanned) { throw 'Scan your folders first.' }
    if ($script:KeepInPlaceError) { throw "$($script:KeepInPlaceError). Nothing is moved until it is fixed." }
    Assert-PhysicalLookup
    if ($state.AskCount -gt 0) { throw "$($state.AskCount) folder(s) still need review. See 'Needs review'." }
    if ($state.MoveCount -eq 0) { throw 'Nothing to move yet. Choose a destination for at least one category.' }
    $script:ReviewedSignature = Get-PlanSignature (Get-Plan)
    $moves = @($state.Items | Where-Object { $_.Status -eq 'move' } | ForEach-Object {
        # Profile folders side by side on a drive: the drive and the folders that move together.
        $from = if ($_.Kind -eq 'profiles') { $_.Path + ' (' + (@($_.MemberNames) -join ', ') + ')' } else { $_.Path }
        [pscustomobject]@{ Name = $_.Name; Category = $_.Category; From = $from; To = $_.Target; Size = $_.Size; IsDirectory = $_.IsDirectory
            OtherDrive = -not (Test-SameVolume $_.Path ([IO.Path]::GetDirectoryName($_.Target))) }
    })
    $otherDrive = @($moves | Where-Object { $_.OtherDrive }).Count
    Write-Log "Dry run reviewed: $($moves.Count) move(s) planned, $otherDrive of them to another drive."
    return [pscustomobject]@{ Moves = $moves; Staying = @($state.Items).Count - $moves.Count; Space = $state.Space; SpaceProblem = $state.SpaceProblem; OtherDrive = $otherDrive }
}

# ---------------------------------------------------------------- moving (step by step, pauses when a drive is full)
# A move on the same volume is a rename (Move-Item). A move to another volume is copied, checked and only then is
# the original removed, in slices between requests (see "moving to another drive" below). You can pause or stop
# moving at any time; a full destination drive pauses it and asks.

function Start-ApplyJob {
    if (-not $script:Scanned -or $script:Finished) { throw 'There is no plan to apply. Scan again first.' }
    if ((Test-ScanRunning) -or (Test-ApplyRunning)) { throw 'Another task is still running.' }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    $entries = Get-Plan
    if ($script:KeepInPlaceError) { throw "$($script:KeepInPlaceError). Nothing is moved until it is fixed." }
    Assert-PhysicalLookup
    if (-not $script:ReviewedSignature -or $script:ReviewedSignature -ne (Get-PlanSignature $entries)) {
        throw 'The plan changed since you reviewed it. Review it again before confirming.'
    }
    # The sync roots are read again; when they cannot be, nothing is moved.
    Update-SyncRoots $true
    $script:ProtectedRoots = Get-ProtectedRoots
    $script:OpLog = New-Object 'System.Collections.Generic.List[string]'
    $csv = New-Object 'System.Collections.Generic.List[object]'
    $reserved = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $moving = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $entries) {
        if ($entry.Status -ne 'move') {
            [void]$csv.Add([pscustomobject]@{ Time = (Get-Date -Format 's'); Decision = 'Stay'; Item = $entry.Top.Path; Category = $entry.Category; Score = $entry.Top.Class.Score; Target = ''; Result = $entry.Reason; Undo = '' })
            continue
        }
        if ($entry.Top.Kind -ne 'profiles') { [void]$moving.Add($entry); continue }
        # Profile folders side by side on a drive move together: a new folder is made for them in the
        # destination, and each of them then moves into it like any other folder.
        try {
            $folder = Get-UniqueDestination $entry.Destination $entry.Top.Name $reserved
            [void][IO.Directory]::CreateDirectory($folder)
            Add-Report "Folder made for the profile folders that move together: $folder"
            foreach ($id in @($entry.Top.Members)) {
                $member = $script:TopById[[string]$id]
                if ($member) { [void]$moving.Add([pscustomobject]@{ Top = $member; Category = $entry.Category; Status = 'move'; Reason = $null; Destination = $folder }) }
            }
        } catch {
            Add-Report "Left alone (the folder for them could not be made: $(Get-ErrorWords $_)): $($entry.Top.Path)"
            [void]$csv.Add([pscustomobject]@{ Time = (Get-Date -Format 's'); Decision = 'Move'; Item = $entry.Top.Path; Category = $entry.Category; Score = $entry.Top.Class.Score; Target = ''; Result = "Left alone: $(Get-ErrorWords $_)"; Undo = '' })
        }
    }
    $script:ApplyJob = @{
        Phase = 'moving'; Entries = $moving.ToArray(); Index = 0
        Reserved = $reserved; Stamp = (Get-Date -Format 'yyyyMMdd-HHmmss'); Copy = $null
        Roots = (Get-GuardRoots $script:ProtectedRoots); Pause = $null; Moved = 0; Copied = 0; LeftAlone = 0; Csv = $csv
    }
    Add-Type -AssemblyName Microsoft.VisualBasic
    Write-Log "Moving confirmed: $($script:ApplyJob.Entries.Count) item(s)."
}

# One row of the moves CSV. Every row has the same columns (Export-Csv takes them from the first row).
function Add-MoveResult($Entry, [string]$Target, [string]$Result, [string]$Undo = '') {
    [void]$script:ApplyJob.Csv.Add([pscustomobject]@{ Time = (Get-Date -Format 's'); Decision = 'Move'; Item = $Entry.Top.Path; Category = $Entry.Category; Score = $Entry.Top.Class.Score; Target = $Target; Result = $Result; Undo = $Undo })
}

# One slice of moving: one item on the same volume, or a piece of a move to another drive (at most $Milliseconds).
function Invoke-ApplyStep([Diagnostics.Stopwatch]$Watch = $null, [int]$Milliseconds = 0) {
    $job = $script:ApplyJob
    if ($job.Phase -ne 'moving') { return $false }
    if (-not $Watch) { $Watch = [Diagnostics.Stopwatch]::StartNew() }
    if ($Milliseconds -le 0) { $Milliseconds = $script:MoveSliceMs }
    if ($job.Copy) { Invoke-ApplyCopyStep $Watch $Milliseconds; return $true }
    if ($job.Index -ge $job.Entries.Count) { Complete-ApplyJob; return $true }
    $entry = $job.Entries[$job.Index]
    $top = $entry.Top
    try {
        # An item Windows would reach under another name, or as a device (Test-LeftOutPath): listed by a scan saved before
        # such names were left out. Nothing is opened.
        if (Test-LeftOutPath $top.Path) { throw "$(Get-LeftOutWhy $top.Path 'a name in its path' 'the move could reach another item'): scan again" }
        if (-not (Test-Path -LiteralPath $top.Path)) { throw 'no longer exists' }
        $reason = Get-ProtectionReason $top.Path $top.IsDirectory $job.Roots
        if ($reason) { throw $reason }
        # The item itself, read now: one that became a link after the scan (or a reparse point whose tag cannot be
        # read) is never followed, copied through or moved.
        if ((Get-PathKind $top.Path) -eq 'link') { throw (Get-KindStop 'link' $top.Path) }
        $destination = Resolve-SafeDestination $entry.Destination $script:ProtectedRoots
        if ($top.IsDirectory -and (Test-Under $destination (Normalize-Path $top.Path))) { throw 'destination is inside this folder' }
        if (-not $top.IsDirectory -and (Test-FileInUse $top.Path)) { throw 'file is in use' }
        if (-not (Test-SameVolume $top.Path $destination)) {
            # Another drive: copied, checked, and only then the original removed, in slices. Its size is checked
            # against the scan while its files are listed, and a full drive pauses it. Not while the record of a move cut
            # off on a drive that is not connected waits for it: this move's record would take its place.
            $blocked = Get-MoveRecordBlock
            if ($blocked) { throw $blocked }
            $target = Get-UniqueDestination $destination $top.Name $job.Reserved
            $job.Copy = New-CopyMove $top.Path $top.IsDirectory $target ([long]$top.MoveSize) $job.Stamp $job.Reserved
            Write-Log "Moving to another drive (copy, check, then the original to the Recycle Bin): $($top.Path) -> $target"
            Invoke-ApplyCopyStep $Watch $Milliseconds
            return $true
        }
        if ($top.IsDirectory) {
            $actualSize = Get-FolderSize $top.Path
            if ($actualSize -ne $top.MoveSize) { throw 'folder changed since the scan' }
        } else {
            $actualSize = (Get-Item -LiteralPath $top.Path).Length
            if ($actualSize -ne $top.MoveSize) { throw 'file changed since the scan' }
        }
        $target = Get-UniqueDestination $destination $top.Name $job.Reserved
        Move-Item -LiteralPath $top.Path -Destination $target -ErrorAction Stop
        # Stop-ApplyJobAtExit reads this line's text ("Moved: <path> -> ") to know a move that ended just before a
        # stop from the console window, before its row. Reworded here, that item would be reported "Not moved", so keep
        # the two in step.
        Add-Report "Moved: $($top.Path) -> $target"
        Add-MoveResult $entry $target 'Moved' "move '$target' back to '$($top.Path)'"
        $job.Moved++
        if ($top.Kind -eq 'group') { Update-MovedScanRoot $top.Path $target }
    } catch {
        Add-Report "Left alone ($(Get-ErrorWords $_)): $($top.Path)"
        Add-MoveResult $entry '' "Left alone: $(Get-ErrorWords $_)"
        $job.LeftAlone++
    }
    $job.Index++
    return $true
}

# A slice of the move to another drive under way, and what the job does once it is over or has to pause.
function Invoke-ApplyCopyStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:ApplyJob
    $c = $job.Copy
    $entry = $job.Entries[$job.Index]
    Invoke-CopyMove $c $Watch $Milliseconds
    if ($c.Wait) {
        $job.Phase = 'paused'; $job.Pause = $c.Wait; $c.Wait = $null
        Write-Log "Paused: drive $($job.Pause.Drive) is too full (needs $(Format-Bytes $job.Pause.Needed) incl. margin, $(Format-Bytes $job.Pause.Free) free) for: $($c.Source)"
        return
    }
    if (-not $c.Outcome) { return }
    Complete-CopyEntry $entry $c
    $job.Copy = $null
    $job.Index++
}

# The report, the CSV row and the counts for a move to another drive that is over.
function Complete-CopyEntry($Entry, $Copy, [string]$Why = '') {
    $job = $script:ApplyJob
    $c = $Copy
    switch ($c.Outcome) {
        'moved' {
            if ($c.Parked) { Add-Report "Moved to another drive (copied and checked; the original was moved to _to_delete on its drive): $($c.Source) -> $($c.Target); the original is now at $($c.Parked)" }
            else { Add-Report "Moved to another drive (copied and checked; the original went to the Recycle Bin): $($c.Source) -> $($c.Target)" }
            Add-MoveResult $Entry $c.Target $(if ($c.Parked) { "Moved: copied and checked, the original moved to $($c.Parked)" } else { 'Moved: copied and checked, the original went to the Recycle Bin' }) $c.Undo
            $job.Moved++
            if ($Entry.Top.Kind -eq 'group') { Update-MovedScanRoot $c.Source $c.Target }
        }
        'copied' {
            Add-Report "Copied to another drive and checked, but the original stays where it was ($($c.Reason)): $($c.Source) -> $($c.Target)"
            Add-MoveResult $Entry $c.Target "Copied and checked; the original stays where it was: $($c.Reason)" "delete the copy '$($c.Target)'; the original was not removed"
            $job.Copied++
        }
        default {
            $reason = if ($Why) { $Why } else { $c.Reason }
            Add-Report "Left alone ($reason): $($c.Source)"
            if ($c.Leftover) { Add-Report $c.Leftover }
            Add-MoveResult $Entry '' "Left alone: $reason$(if ($c.LeftoverShort) { " ($($c.LeftoverShort))" })"
            $job.LeftAlone++
        }
    }
}

# Pause button: the file being copied is closed and starts again when moving resumes; the original is not touched.
function Suspend-ApplyJob {
    $job = $script:ApplyJob
    if (-not $job -or $job.Phase -ne 'moving') { throw 'Moving is not running.' }
    if ($job.Copy) { Close-CopyPart $job.Copy $true }
    $path = if ($job.Index -lt $job.Entries.Count) { $job.Entries[$job.Index].Top.Path } else { '' }
    $job.Phase = 'paused'
    $job.Pause = [pscustomobject]@{ ByUser = $true; Name = $(if ($path) { [IO.Path]::GetFileName($path.TrimEnd('\')) } else { '' }); Path = $path }
    Write-Log "Moving paused by you at: $path"
}

# Stop button, while moving or paused: the item under way and the rest stay where they are.
function Stop-ApplyJob {
    $job = $script:ApplyJob
    if (-not $job -or $job.Phase -notin @('moving', 'paused')) { throw 'Moving is not running.' }
    if ($job.Phase -eq 'moving') { Suspend-ApplyJob }
    Resume-ApplyJob 'stop'
}

function Resume-ApplyJob([string]$Action) {
    $job = $script:ApplyJob
    if (-not $job -or $job.Phase -ne 'paused') { throw 'Moving is not paused.' }
    $entry = if ($job.Index -lt $job.Entries.Count) { $job.Entries[$job.Index] } else { $null }
    $byUser = [bool]($job.Pause -and $job.Pause.ByUser)
    switch ($Action) {
        'retry' {
            # After a pause, the original of a copy already checked is checked again before it is removed.
            if ($job.Copy -and $job.Copy.Stage -in @('place', 'remove')) { $job.Copy.Stage = 'recheck'; $job.Copy.Again = $null }
            Write-Log $(if ($byUser) { 'Moving resumed.' } else { 'Resumed after the drive-full pause.' })
        }
        'skip' {
            if (-not $entry) { break }
            $why = if ($byUser) { 'you skipped it' } else { "you skipped it because drive $($job.Pause.Drive) was too full" }
            if ($job.Copy) {
                Stop-CopyMove $job.Copy $why
                Complete-CopyEntry $entry $job.Copy $why
                $job.Copy = $null
            } else {
                Add-Report "Left alone ($why): $($entry.Top.Path)"
                Add-MoveResult $entry '' $(if ($byUser) { 'Skipped by you' } else { 'Skipped by you: destination drive too full' })
                $job.LeftAlone++
            }
            $job.Index++
        }
        'stop' {
            $why = if ($byUser) { 'you stopped moving' } else { 'you stopped moving when the drive was full' }
            if ($job.Copy -and $entry) {
                Stop-CopyMove $job.Copy $why
                Complete-CopyEntry $entry $job.Copy $why
                $job.Copy = $null
                $job.Index++
            }
            for ($i = $job.Index; $i -lt $job.Entries.Count; $i++) {
                Add-MoveResult $job.Entries[$i] '' "Not moved: $why"
                Add-Report "Not moved (stopped): $($job.Entries[$i].Top.Path)"
            }
            $job.Index = $job.Entries.Count
        }
        default { throw 'Unknown choice.' }
    }
    $job.Pause = $null
    $job.Phase = 'moving'
}

function Complete-ApplyJob {
    $job = $script:ApplyJob
    $job.Phase = 'done'
    $script:Finished = $true
    [void](Save-OrganizerReport 'Moves')
    [void](Save-DecisionsCsv 'Moves' $job.Csv)
    Write-Log "Moving finished: $($job.Moved) moved, $($job.Copied) copied with the original kept, $($job.LeftAlone) left alone."
    # A hand edit of the list of folders not to move made while moving counts from now on.
    Sync-KeepInPlace
}

# The server stops while moving, or while moving is paused (Quit, or the organizer stopping otherwise): nothing more is
# moved, and the report, the decisions CSV and the log say what was done, as after "⏹ Stop moving (rest stays)". What
# has moved stays moved, and the rest stays where it is. A move to another drive under way is not undone here: its files
# are closed (Stop-OrganizerWork), the original is not touched, and Data\moving.json tells the next start what is where.
# So that item is reported as it is: copied and checked with the original still in place (both stay), or left alone,
# with where the part copied so far is.
function Stop-ApplyJobAtExit([string]$Why) {
    $job = $script:ApplyJob
    if (-not $job -or $job.Phase -notin @('moving', 'paused')) { return }
    $stopped = "stopped by $Why"
    $c = $job.Copy
    # Quit comes between slices. A stop from the console window can come in the middle of one, so what the item under
    # way has done is read from what is written down and from the disk, not only from the job: an item already written
    # down is not written again; a move on one drive whose "Moved:" line is written gets its row; a move to another drive
    # that is over is reported as it ended.
    if ($job.Index -lt $job.Entries.Count) {
        $entry = $job.Entries[$job.Index]
        $last = if ($job.Csv.Count) { $job.Csv[$job.Csv.Count - 1] } else { $null }
        $movedLine = "Moved: $($entry.Top.Path) -> "
        $lastLine = if ($script:OpLog.Count) { [string]$script:OpLog[$script:OpLog.Count - 1] } else { '' }
        if ($last -and $last.Decision -eq 'Move' -and $last.Item -eq $entry.Top.Path) { $job.Index++; $c = $null }
        elseif ($c -and $c.Outcome) { Complete-CopyEntry $entry $c; $job.Index++; $c = $null }
        elseif (-not $c -and $lastLine.StartsWith($movedLine, [StringComparison]::Ordinal)) {
            $target = $lastLine.Substring($movedLine.Length)
            Add-MoveResult $entry $target 'Moved' "move '$target' back to '$($entry.Top.Path)'"
            $job.Moved++; $job.Index++
            if ($entry.Top.Kind -eq 'group') { try { Update-MovedScanRoot $entry.Top.Path $target } catch { Write-Log "The list of folders to scan could not follow the folder that moved ($(Get-ErrorWords $_ -Log)): $($entry.Top.Path) -> $target" } }
        }
    }
    # Every item may have ended already (after "Stop moving", say), with only the slice that writes the report to come.
    if ($job.Index -lt $job.Entries.Count) { Write-Log "Moving $($stopped): $($job.Index) of $($job.Entries.Count) done." }
    # The move to another drive under way, as it is now. Its copy has its name once it is placed (also right after the
    # rename, before the job knew it). An original no longer in its place was being removed as the stop came, or was
    # moved or deleted by someone else while moving was paused; either way only the copy is where the job put it.
    if ($c -and $job.Index -lt $job.Entries.Count) {
        $entry = $job.Entries[$job.Index]
        $placed = $c.Placed -or ($c.Stage -eq 'place' -and -not (Test-Path -LiteralPath $c.Temp) -and (Test-ItemId $c.Target ([string]$c.TempId)))
        if ($placed -and -not (Test-Path -LiteralPath $c.Source)) {
            Add-Report "Moved to another drive (copied and checked; the original is no longer where it was: if the organizer was removing it when it stopped, look for it in the Recycle Bin or in _to_delete on its drive): $($c.Source) -> $($c.Target)"
            Add-MoveResult $entry $c.Target 'Moved: copied and checked; the original is no longer where it was (if the organizer was removing it when it stopped, look in the Recycle Bin or in _to_delete)' "move '$($c.Target)' back to '$($c.Source)' (the original may also be in the Recycle Bin or in _to_delete)"
            $job.Moved++
            if ($entry.Top.Kind -eq 'group') { try { Update-MovedScanRoot $c.Source $c.Target } catch { Write-Log "The list of folders to scan could not follow the folder that moved ($(Get-ErrorWords $_ -Log)): $($c.Source) -> $($c.Target)" } }
        } elseif ($placed) {
            Add-Report "Copied to another drive and checked, but the original stays where it was ($stopped): $($c.Source) -> $($c.Target)"
            Add-MoveResult $entry $c.Target "Copied and checked; the original stays where it was: $stopped" "delete the copy '$($c.Target)'; the original was not removed"
            $job.Copied++
        } else {
            $part = if ($c.Made -and (Test-Path -LiteralPath $c.Temp)) { $c.Temp } else { $null }
            Add-Report "Left alone ($stopped while it was being copied to another drive; the original was not touched): $($c.Source)"
            # Deleting what was copied is offered only while the original is where it was (it may have been moved while
            # moving was paused): without it, what was copied may be all that is left.
            if ($part -and (Test-Path -LiteralPath $c.Source)) { Add-Report "What was copied of it so far stays, under a name that starts with a dot; you can delete it: $part" }
            elseif ($part) { Add-Report "What was copied of it so far stays, under a name that starts with a dot. The original is no longer where it was (the organizer did not touch it), so check what was copied before you delete it: $part" }
            Add-MoveResult $entry '' "Left alone: $stopped while it was being copied to another drive$(if ($part) { " (what was copied so far stays in $part)" })"
            $job.LeftAlone++
        }
        $job.Index++
    }
    $job.Copy = $null
    for ($i = $job.Index; $i -lt $job.Entries.Count; $i++) {
        Add-MoveResult $job.Entries[$i] '' "Not moved: $stopped"
        Add-Report "Not moved ($stopped): $($job.Entries[$i].Top.Path)"
    }
    $job.Index = $job.Entries.Count
    $job.Pause = $null
    Complete-ApplyJob
}

# A chosen folder that moved whole (a group) is scanned at its new place from now on: the scan list follows it, in
# the page, in last-scan.json and in the saved results. A chosen folder that only had items moved out of it stays.
function Update-MovedScanRoot([string]$Old, [string]$New) {
    $from = Normalize-Path $Old; $to = Normalize-Path $New
    $changed = $false
    $roots = @(foreach ($root in @($script:ScanRoots)) {
            if (Test-Under $root $from) { $changed = $true; $to + $root.Substring($from.Length) } else { $root }
        })
    if (-not $changed) { return }
    $script:ScanRoots = $roots
    $script:BootMounts = $null
    Save-LastScan $true
    $metaPath = Join-Path $script:ResultsPath 'meta.json'
    try {
        if (Test-Path -LiteralPath $metaPath) {
            # Only the list of chosen folders changes; the rest of the saved results is left byte for byte.
            $text = [IO.File]::ReadAllText($metaPath)
            $found = [regex]::Matches($text, '"ScanRoots":\[(?:"(?:[^"\\]|\\.)*"(?:,"(?:[^"\\]|\\.)*")*)?\]')
            if ($found.Count -ne 1) { throw 'its list of chosen folders was not found' }
            $list = ConvertTo-Json -InputObject @($roots) -Compress
            $text = $text.Substring(0, $found[0].Index) + '"ScanRoots":' + $list + $text.Substring($found[0].Index + $found[0].Length)
            [IO.File]::WriteAllText($metaPath, $text, (New-Object System.Text.UTF8Encoding($false)))
        }
    } catch { Write-Log "The saved results still list the chosen folder at its old place ($(Get-ErrorWords $_ -Log)): $metaPath" }
    Write-Log "The list of folders to scan follows the folder that moved: $from -> $to"
}

# ---------------------------------------------------------------- moving to another drive
# Windows' own move to another drive (Move-Item) copies file by file and deletes each original for good as it goes:
# a failure midway leaves the folder split between the drives, a crash can leave a full-size file that is only
# partly written, and nothing goes to the Recycle Bin. So a move to another volume is done here, in stages:
#   list     every file and folder of the item. Links are refused, and so is what a scan leaves out (Get-ScanSkip),
#            the same way the scan does; the total must still be the size the scan found.
#   space    the destination drive needs the files (in whole clusters) plus FreeSpaceMarginBytes, or moving pauses.
#   copy     each file into a folder next to the target whose name starts with a dot (.organizer-moving-..., never
#            scanned), hashed (SHA-256) while it is read, flushed to the disk, then read back and compared (size
#            and SHA-256), with its times and attributes.
#   recheck  the original listed again: nothing in it may have changed, nor be in use.
#   place    the checked copy gets its target name (a new one if that name was taken meanwhile), which the record
#            names first.
#   remove   only now the original goes to the Recycle Bin (or _to_delete on its own drive). When neither can take
#            it, it stays, and the log says where both are.
# The original is never touched before 'remove'. A copy that fails or is stopped never leaves the only good copy
# deleted: what was copied goes to the Recycle Bin (or _to_delete), or stays and is reported. Data\moving.json
# says what is under way, so that a crash or a closed window is reported at the next start (Read-InterruptedMove).

$script:MoveSliceMs = 150
$script:CopyChunkBytes = 1MB
$script:MoveJournalPath = Join-Path (Split-Path $script:HashCachePath) 'moving.json'
$script:MoveNote = $null
# The ScanId of the results shown when the cut-off move was found: the page leaves out DRY RUN on those results only.
$script:MoveNoteScanId = $null

# True when both paths are on one volume: the same drive letter and the same volume serial. A move there is a
# rename. Two drive letters for one volume (subst) count as two: Move-Item would copy between them too.
function Test-SameVolume([string]$Path, [string]$Folder) {
    if (-not (Get-VolumeRoot $Path).Equals((Get-VolumeRoot $Folder), [StringComparison]::OrdinalIgnoreCase)) { return $false }
    $a = Get-PhysicalId $Path; $b = Get-PhysicalId $Folder
    return [bool]($a -and $b -and $a.Id.Split(':')[0] -eq $b.Id.Split(':')[0])
}

# The cluster size of a drive (what one small file takes at least), 4096 when it cannot be read.
function Get-ClusterBytes([string]$Path) { return [long](Get-VolumeFacts (Get-VolumeRoot $Path) 'ClusterBytes').ClusterBytes }

# Writes one piece of a copy. A function of its own, so that the tests can make a drive look full.
function Write-CopyChunk([IO.Stream]$Stream, [byte[]]$Buffer, [int]$Count) { $Stream.Write($Buffer, 0, $Count) }

# The list of an item's files and folders, to be filled in by Step-CopyListing.
function New-CopyListing([string]$Source, [bool]$IsDirectory) {
    # Not one Windows would reach under another name, or as a device (Test-LeftOutPath): checked first, before anything
    # is read.
    if (Test-LeftOutPath $Source) { throw "$(Get-LeftOutWhy $Source 'a name in its path' 'the move could reach another item'): scan again" }
    # A second guard behind the check before each move: nothing on a boot or recovery partition is copied away.
    if (Get-BootPartitionOf (Normalize-Path $Source)) { throw $script:BootPartitionReason }
    # Nor what a cloud provider keeps in sync, or what is online-only (read on the disk now, with every folder above it).
    $synced = Get-SyncReason $Source $IsDirectory $true
    if ($synced) { throw ($synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1)) }
    # Nor an item that became a link after the scan: it is never followed, as the links in it are not (Step-CopyListing).
    if ((Get-PathKind $Source) -eq 'link') { throw (Get-KindStop 'link' $Source) }
    $listing = @{ Pending = (New-Object 'System.Collections.Generic.Stack[object]'); Dirs = (New-Object 'System.Collections.Generic.List[object]'); Files = (New-Object 'System.Collections.Generic.List[object]'); Bytes = [long]0 }
    if ($IsDirectory) {
        $listing.Pending.Push(@{ Rel = ''; Install = (Get-InstallRootOf $Source); Raw = $false })
    } else {
        $info = New-Object IO.FileInfo($Source)
        if (-not $info.Exists) { throw 'no longer exists' }
        [void]$listing.Files.Add(@{ Rel = ''; Size = [long]$info.Length; Written = $info.LastWriteTimeUtc.Ticks; Created = $info.CreationTimeUtc.Ticks; Attributes = $info.Attributes; Hash = $null })
        $listing.Bytes = [long]$info.Length
    }
    return $listing
}

# One piece of the list ($true when it is complete). As in the scan: links are refused; a folder a scan leaves out
# (Get-ScanSkip) is refused; inside a Windows installation (or a boot or recovery partition), hidden system entries
# are Windows' own and go with it unread by the scan, like dot folders, so what is inside them is not judged.
function Step-CopyListing($Listing, [string]$Source, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    do {
        if ($Listing.Pending.Count -eq 0) { return $true }
        $frame = $Listing.Pending.Pop()
        $folder = if ($frame.Rel) { $Source.TrimEnd('\') + '\' + $frame.Rel } else { $Source }
        $children = ([IO.DirectoryInfo]$folder).GetFileSystemInfos()
        $installRoot = $frame.Install; $context = $script:PlainSkipContext
        if (-not $frame.Raw) {
            $isInstallRoot = Test-InstallRootListing $folder $children
            if ($isInstallRoot) { $installRoot = $folder }
            if ($installRoot) { $context = New-SkipContext $folder $isInstallRoot $installRoot }
        }
        # A link, a synced item or an online-only one stops the move: it would be followed, synced or downloaded.
        $kinds = Get-ListingKinds $folder $children
        foreach ($child in $children) {
            # A folder you excluded from the scan (one that came back after it, say): never read, and the move stops, as
            # the move check on one drive does (Get-FolderSize).
            if (($child -is [IO.DirectoryInfo]) -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($child.FullName)) { throw "Holds $($child.FullName), which you excluded from the scan" }
            if ($kinds.Count -and $kinds.ContainsKey($child.Name)) { throw (Get-KindStop $kinds[$child.Name] $child.FullName) }
            # A name Windows would trim, or one it reserves for a device: copying it could copy another item or the device
            # (Test-LeftOutName), so the move stops. Not "scan again": in a folder the scan does not look into (a dot
            # folder), scanning again changes nothing.
            if (Test-LeftOutName $child.Name) { throw "Holds $(Get-LeftOutWhat $child.Name) ($($child.FullName)), $(if ((Get-LeftOutKind $child.Name) -eq 'device') { "so the organizer can't check it" } else { 'which Windows drops, so a copy could copy another item in its place' })" }
            $rel = if ($frame.Rel) { $frame.Rel + '\' + $child.Name } else { $child.Name }
            if ($child -is [IO.DirectoryInfo]) {
                $raw = $frame.Raw
                if (-not $raw) {
                    if ($installRoot -and ($child.Attributes -band [IO.FileAttributes]::Hidden) -and ($child.Attributes -band [IO.FileAttributes]::System)) { $raw = $true }
                    elseif (Get-ScanSkip $folder $child.Name $true $context) { throw "Contains a protected Windows folder: $($child.FullName)" }
                    elseif (Test-DotName $child.Name) { $raw = $true }
                }
                # A folder's time as the listing of its parent has it can be a moment behind (Windows updates it
                # there later): read from the folder itself.
                $child.Refresh()
                [void]$Listing.Dirs.Add(@{ Rel = $rel; Written = $child.LastWriteTimeUtc.Ticks; Created = $child.CreationTimeUtc.Ticks; Attributes = $child.Attributes })
                $Listing.Pending.Push(@{ Rel = $rel; Install = $installRoot; Raw = $raw })
            } else {
                [void]$Listing.Files.Add(@{ Rel = $rel; Size = [long]$child.Length; Written = $child.LastWriteTimeUtc.Ticks; Created = $child.CreationTimeUtc.Ticks; Attributes = $child.Attributes; Hash = $null })
                $Listing.Bytes += [long]$child.Length
            }
        }
    } while ($Watch.ElapsedMilliseconds -lt $Milliseconds)
    return ($Listing.Pending.Count -eq 0)
}

# A move to another drive: everything it needs to go on in slices. Target is the name reserved for it.
function New-CopyMove([string]$Source, [bool]$IsDirectory, [string]$Target, [long]$Expected, [string]$Stamp, $Reserved = $null) {
    # Not one Windows would reach under another name, or as a device (Test-LeftOutPath): checked first, before its times
    # are read.
    if (Test-LeftOutPath $Source) { throw "$(Get-LeftOutWhy $Source 'a name in its path' 'the move could reach another item'): scan again" }
    $folder = [IO.Path]::GetDirectoryName($Target)
    $temp = Join-Path $folder ('.organizer-moving-{0}-{1}' -f $Stamp, [IO.Path]::GetFileName($Target))
    $index = 1
    while (Test-Path -LiteralPath $temp) { $temp = Join-Path $folder ('.organizer-moving-{0}-{1}-{2}' -f $Stamp, $index, [IO.Path]::GetFileName($Target)); $index++ }
    if ($null -eq $Reserved) { $Reserved = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase) }
    $root = $null
    if ($IsDirectory) { $info = New-Object IO.DirectoryInfo($Source); $root = @{ Rel = ''; Written = $info.LastWriteTimeUtc.Ticks; Created = $info.CreationTimeUtc.Ticks; Attributes = $info.Attributes } }
    return @{
        Source = $Source; IsDirectory = $IsDirectory; Target = $Target; Temp = $temp; Expected = $Expected; Stamp = $Stamp; Reserved = $Reserved
        Started = (Get-Date -Format 's'); Stage = 'list'; List = (New-CopyListing $Source $IsDirectory); Root = $root; Again = $null; AgainIndex = 0
        Index = 0; Part = $null; Current = ''; CopiedBytes = [long]0; CheckedBytes = [long]0; Buffer = $null; Made = $false; DirsMade = $false; Placed = $false; AgainMap = $null
        Wait = $null; Outcome = $null; Reason = $null; Parked = $null; Undo = $null; Leftover = $null; LeftoverShort = $null
        # What the original is on disk when the move starts, before the copy reads any of it (the listing above reads only its first entry): the item that goes to the Recycle Bin at the end must be this one.
        SourceId = (Get-PhysicalId $Source)
    }
}

# One process by its ID, read at once: Name, StartTime (local time, $null when Windows does not say), StartTicks (when it
# started as UTC ticks in text, or 'unreadable': one that runs as administrator or for another account, or has just
# ended), MemoryBytes and PeakMemoryBytes. The process object is let go of right after (Dispose), whatever happens. $null
# when no process has that ID now. ProcessById stands in for Windows in the tests.
$script:ProcessById = $null
function Get-ProcessInfo([int]$Id) {
    try { $process = if ($script:ProcessById) { & $script:ProcessById $Id } else { [Diagnostics.Process]::GetProcessById($Id) } } catch { return $null }
    if (-not $process) { return $null }
    try {
        $start = try { $process.StartTime } catch { $null }
        return [pscustomobject]@{
            Id = $Id
            Name = $(try { [string]$process.ProcessName } catch { $null })
            StartTime = $start
            StartTicks = $(if ($null -ne $start) { [string]$start.ToUniversalTime().Ticks } else { 'unreadable' })
            MemoryBytes = $(try { [long]$process.WorkingSet64 } catch { $null })
            PeakMemoryBytes = $(try { [long]$process.PeakWorkingSet64 } catch { $null })
        }
    } finally { $process.Dispose() }
}

# When a process started, as UTC ticks in text: with its ID, it names the organizer a record of a move belongs to (Windows
# gives an ID to another process later). $null when no process has that ID now; 'unreadable' when one has, but Windows does
# not say when it started (one that runs as administrator or for another account).
function Get-ProcessStartText([int]$Id) {
    $info = Get-ProcessInfo $Id
    if (-not $info) { return $null }
    return $info.StartTicks
}

# Waits up to $Milliseconds for the process with that ID to end, and lets go of it; nothing when there is none.
function Wait-ProcessEnd([int]$Id, [int]$Milliseconds) {
    try { $process = [Diagnostics.Process]::GetProcessById($Id) } catch { return }
    try { [void]$process.WaitForExit($Milliseconds) } catch {} finally { $process.Dispose() }
}

# Writes the record whole: to moving.json.tmp first, onto the disk itself (not only into Windows' cache, so a power cut
# does not empty it either), which then takes the record's place in one rename (csharp\OrganizerPhysical.cs); so a process
# killed meanwhile (a window closed, a logoff or a shutdown during a move) leaves the record as it was, never missing,
# empty or half written. A program that holds the record or a .tmp left before without delete sharing (some backup,
# antivirus or sync tools do) gets a few tries; after them the record is written in place, as before, unless a .tmp that
# holds another record is left, or the record's file has other names (see below: the write then fails). A .tmp left by a
# kill is the organizer's own: a later start takes it in the record's place when it is whole and the record is damaged
# or gone, and removes it otherwise (Read-InterruptedMove). The log says once per run when the
# record was not written with the rename that replaces a record being read (a network or FAT drive, say).
function Write-MoveJournalFile($Record) {
    $temporary = $script:MoveJournalPath + '.tmp'
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json -InputObject $Record -Compress))
    $last = $null
    for ($try = 1; $try -le 5; $try++) {
        if ($try -gt 1) { Start-Sleep -Milliseconds 100 }
        try {
            $way = Write-ReplacingFile $script:MoveJournalPath $temporary $bytes
            if ($way -ne 'posix') { Write-MoveJournalWay 'MoveFileEx' "with a plain rename (MoveFileEx), as this drive does not take the rename that replaces a record being read (Windows error $($way.Substring($way.IndexOf(':') + 1)))" }
            return
        } catch { $last = Get-InnerException $_.Exception }
    }
    # Written in place only while no file at the .tmp name holds another record: a power cut that cuts that write short
    # then leaves the .tmp, whole beside the damaged record, as the newest record there is, which the next start takes in
    # its place (Read-InterruptedMove). The .tmp holds this very record, flushed, when the rename failed. One that a
    # program holds with another record (so it could not be replaced), or that cannot be read to tell, makes this write
    # fail instead; nothing is written in place, and a move stops before it acts. The .tmp itself is never written here.
    # Listed rather than looked up by its name, so that one waiting to be deleted (on FAT, by a holder that lets it be)
    # counts too. A link at that name (never taken in the record's place) and a folder (never a record) do not count.
    $name = [IO.Path]::GetFileName($temporary)
    foreach ($left in @((New-Object IO.DirectoryInfo([IO.Path]::GetDirectoryName($temporary))).GetFiles($name))) {
        if ($left.Name -ne $name -or ($left.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $there = $null
        try { $there = [IO.File]::ReadAllBytes($temporary) } catch {}
        # Byte for byte (Base64 compared with case, as its letters are the bytes).
        if ($null -eq $there -or [Convert]::ToBase64String($there) -cne [Convert]::ToBase64String($bytes)) {
            throw "the record could not take its place after 5 tries ($(Get-ErrorWords $last)), and its temporary file, which a program holds, holds another record or cannot be read, so the record is not written in place either (a start could take that file for the newest record): $temporary"
        }
    }
    # A link at the record's name is removed by that name first: the record is never written through it.
    if ([IO.File]::Exists($script:MoveJournalPath) -and ([IO.File]::GetAttributes($script:MoveJournalPath) -band [IO.FileAttributes]::ReparsePoint)) { [IO.File]::Delete($script:MoveJournalPath) }
    # Nor through another name of the record's file (a hard link): written in place, that file would change under each of
    # its names. One whose names cannot be counted is not written in place either.
    if ([IO.File]::Exists($script:MoveJournalPath)) {
        $names = [OrganizerPhysical]::Links($script:MoveJournalPath)
        if ($names -ne 1) { throw "the record could not take its place after 5 tries ($(Get-ErrorWords $last)), and $(if ($names -gt 1) { "its file has $names names (hard links), so it is not written in place either: that would change the file under each of them" } else { 'how many names its file has could not be read, so it is not written in place either: it could change the file under another name' }): $($script:MoveJournalPath)" }
    }
    # Shared for reading, as File.WriteAllBytes does, so a holder that lets others write does not stop it either.
    Write-FlushedFile $script:MoveJournalPath $bytes ([IO.FileShare]::Read)
    try { [IO.File]::Delete($temporary) } catch {}
    Write-MoveJournalWay 'InPlace' "in place, not whole, as it could not take the record's place after 5 tries ($(Get-ErrorWords $last))"
}
# The write and the rename that replaces the record whole (csharp\OrganizerPhysical.cs): 'posix', or 'movefileex:<Windows
# error>' when the drive did not take that rename and a plain one did the same. A function of its own, so a test can stand
# in for such a drive (a FAT, exFAT or network drive), which a test run does not have at hand.
function Write-ReplacingFile([string]$Path, [string]$Temporary, [byte[]]$Bytes) { return [OrganizerPhysical]::WriteReplacing($Path, $Temporary, $Bytes) }
# The same write, but its rename never replaces a file at the path: it throws when one has that name by then.
function Write-NewFile([string]$Path, [string]$Temporary, [byte[]]$Bytes) { return [OrganizerPhysical]::WriteNew($Path, $Temporary, $Bytes) }
# Each way of writing the record other than the rename that replaces it whole, logged once per run.
$script:MoveJournalWaysLogged = @{}
function Write-MoveJournalWay([string]$Way, [string]$How) {
    if ($script:MoveJournalWaysLogged.ContainsKey($Way)) { return }
    $script:MoveJournalWaysLogged[$Way] = $true
    Write-Log "The record of a move to another drive was written $How. This is logged once per run: $($script:MoveJournalPath)"
}
# Writes a file whole and onto the disk itself, not only into Windows' cache.
function Write-FlushedFile([string]$Path, [byte[]]$Bytes, [IO.FileShare]$Share) {
    $stream = New-Object IO.FileStream($Path, [IO.FileMode]::Create, [IO.FileAccess]::Write, $Share)
    try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
}
# Removes the record, with a few tries, as a program that holds it without delete sharing may let go of it in a moment;
# throws when it is still there after them. A link at its name is removed itself.
function Remove-MoveJournalFile {
    for ($try = 1; [IO.File]::Exists($script:MoveJournalPath); $try++) {
        try { [IO.File]::Delete($script:MoveJournalPath); $script:MoveOwnerSeen = $null; return } catch { if ($try -ge 5) { throw }; Start-Sleep -Milliseconds 100 }
    }
}
# What is under way, in Data\moving.json; $null when nothing is. Pid and ProcessStarted: the organizer it belongs to.
# TempId: the file ID of the checked copy under its dot name, once it is about to get its name ('placing'). The record of
# a move that has ended is removed with tries (Remove-MoveJournalFile): a record left would be read at the next start as
# a move cut off. True when it was written or removed; the log says why not.
function Write-MoveJournal($Copy, [string]$Stage) {
    try {
        if (-not $Copy) {
            Remove-MoveJournalFile
            # A .tmp that a write in place could not remove holds a record of this move: it goes with the record, or a
            # later start would take it in the record's place (Restore-MoveJournalFromTemporary). A link there is left
            # for the start, which removes the link itself.
            $temporary = $script:MoveJournalPath + '.tmp'
            if ([IO.File]::Exists($temporary) -and -not ([IO.File]::GetAttributes($temporary) -band [IO.FileAttributes]::ReparsePoint)) {
                try { [IO.File]::Delete($temporary) } catch { Write-Log "The temporary file of the record of the move that ended could not be removed ($(Get-ErrorWords $_ -Log)), so the next start may report that move as cut off: $temporary" }
            }
            $script:MoveJournalLeft = $null
            return $true
        }
        Write-MoveJournalFile ([pscustomobject]@{ Stage = $Stage; Source = $Copy.Source; Target = $Copy.Target; Temp = $Copy.Temp; TempId = [string]$Copy.TempId; Started = $Copy.Started; Pid = $PID; ProcessStarted = (Get-ProcessStartText $PID) })
        $script:MoveJournalLeft = $null
        return $true
    } catch {
        Write-Log "The record of the move under way could not be $(if ($Copy) { 'written' } else { 'removed' }): $(Get-ErrorWords $_ -Log)"
        # That of a move that ended, left: this organizer's own, which the next move writes over (Test-OtherMoveRecord).
        # Not one that names another organizer: that one wrote its record meanwhile (a known limit), and it holds moves
        # back here as always.
        if (-not $Copy -and [IO.File]::Exists($script:MoveJournalPath)) {
            $text = $null; try { $text = [IO.File]::ReadAllText($script:MoveJournalPath) } catch {}
            $owner = $null; if ($null -ne $text) { try { $owner = [string](ConvertFrom-Json $text).Pid } catch {} }
            if ($null -eq $text -or $owner -eq [string]$PID) { $script:MoveJournalLeft = New-MoveJournalLeft $text }
        }
        return $false
    }
}
# When the organizer stops (Stop-OrganizerWork, before it lets go of the folder's mutex): its own record of a move that is
# left is a move cut off, also when its process lives on (a console the script was run in by hand). Without Pid and
# ProcessStarted, the next start reads it as cut off at once. The record of another organizer is left as it is.
function Set-MoveJournalCutOff {
    if (-not [IO.File]::Exists($script:MoveJournalPath)) { return }
    $record = ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))
    if ([string]$record.Pid -ne [string]$PID) { return }
    $left = [ordered]@{}
    foreach ($property in $record.PSObject.Properties) { if ($property.Name -notin 'Pid', 'ProcessStarted') { $left[$property.Name] = $property.Value } }
    Write-MoveJournalFile ([pscustomobject]$left)
}

# How long a start that holds the folder's mutex gives the process a record of a move names to end (Read-InterruptedMove).
$script:MoveOwnerWaitMs = 10000
# Whether $script:MoveNote is about a move under way in another organizer, not one cut off (the testing data says which).
$script:MoveUnderWay = $false
# The organizers ("process ID|start") whose start this run has read, or found ended: one of them whose start cannot be
# read later has ended, as its ID went to another process (a running process's start does not turn unreadable). That is
# a fact about the process, whatever record names it, at its next stage too (Read-InterruptedMove). Kept for the run: an
# entry for each other organizer seen, a few at most.
$script:MoveOwnersRead = @{}
# What this run judged of the record file in Data whose organizer's start could not be read, for a later read of that
# file (Read-InterruptedMove): @{ Identity ("process ID|start"); Stamp (that very file, Get-MoveJournalStamp, the same
# before and after it was read); Ended, whether that process counted as ended }. Such a process counts as ended at a
# start that holds the folder's mutex, and as running when first read while moving; the file keeps that verdict, with
# or without the mutex. Identity '*' when the record (or only its .tmp, Tmp) could not be read at a start that holds
# the mutex: the first record read of that very file is judged as at that start. Another file, also of the same
# process (its next move's record), is read as first seen. $null for none.
$script:MoveOwnerSeen = $null
# A moving.json.tmp left by an organizer stopped while it wrote the record (Write-MoveJournalFile): the record is as it was
# before, so the .tmp is not read, only removed; once it is a minute old, as another organizer from this folder (one under
# another mutex name) may be writing its own record just now. A younger one stays for a later start; it holds up nothing.
# -AnyAge: once the record beside it has been read (and kept, removed or forgotten), whatever its age: a later start would
# otherwise take a whole one for that move once more (Restore-MoveJournalFromTemporary). It is never another organizer's
# write under way on NTFS, which holds the .tmp without sharing until its rename (WriteReplacing); on other drives that
# organizer finds its .tmp gone before the plain rename and tries again.
function Remove-MoveJournalTemporary([switch]$AnyAge) {
    $temporary = $script:MoveJournalPath + '.tmp'
    # Whether it is there and its date, read together: one gone in between would have the date 1601, which counts as old.
    $info = New-Object IO.FileInfo($temporary)
    # -1 when nothing has that name. A link to a folder is not a file (Exists is false), so its attributes come first.
    try { $attributes = [int]$info.Attributes } catch { return }
    # A link at that name is never the organizer's (it makes the .tmp new, without following links): it is removed by its
    # name, the link itself (RemoveDirectory for a link to a folder, DeleteFile for one to a file), and never opened, so
    # what it points to is not touched.
    if ($attributes -ne -1 -and ($attributes -band [int][IO.FileAttributes]::ReparsePoint)) {
        try {
            if ($attributes -band [int][IO.FileAttributes]::Directory) { [IO.Directory]::Delete($temporary) } else { [IO.File]::Delete($temporary) }
            Write-Log "A link at the name of the record's temporary file was removed (only the link): $temporary"
        } catch { Write-Log "A link at the name of the record's temporary file could not be removed ($(Get-ErrorWords $_ -Log)): $temporary" }
        return
    }
    if (-not $info.Exists) { return }
    if (-not $AnyAge -and ([DateTime]::UtcNow - $info.LastWriteTimeUtc).TotalSeconds -lt 60) { return }
    # Opened to be removed as it closes, so that only a .tmp still there is removed, and said to be (one that a program
    # holds with delete sharing goes when that program lets go of it). Not shared for deleting: another organizer that
    # renames its .tmp into the record just now (MoveFileEx, once its own handle is closed) gets a sharing error and tries
    # again, rather than its record going when this handle closes. The options typed: a string would pick the overload
    # with useAsync instead.
    try { (New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, 1, [IO.FileOptions]::DeleteOnClose)).Dispose() }
    catch {
        $inner = Get-InnerException $_.Exception
        if ($inner -isnot [IO.FileNotFoundException] -and $inner -isnot [IO.DirectoryNotFoundException]) {
            if ($AnyAge) { Write-Log "The temporary file of a record of a move to another drive, left by a write that was cut off, could not be removed ($(Get-ErrorWords $inner -Log)), so a later start may report that move again: $temporary" }
            else { Write-Log "A record of a move left half written could not be removed ($(Get-ErrorWords $inner -Log)): $temporary" }
        }
        return
    }
    if ($AnyAge) { Write-Log "The temporary file of a record of a move to another drive, left by a write that was cut off, was removed, as that move's record has been read: $temporary" }
    else { Write-Log "A record of a move left half written by an organizer that was stopped while it wrote it was removed: $temporary" }
}
# A record whole enough to say what is where: JSON with its stage, the original, where it goes and the copy's dot name,
# as every version of the organizer writes them; $null for anything else.
function ConvertFrom-MoveRecordText([string]$Text) {
    $record = $null
    try { $record = ConvertFrom-Json $Text } catch { return $null }
    if (-not $record -or -not [string]$record.Stage -or -not [string]$record.Source -or -not [string]$record.Target -or -not [string]$record.Temp) { return $null }
    return $record
}
# The record's .tmp when it holds a whole record: @{ Bytes; Record }. $null when there is none, or it is a link (never the
# organizer's), or it is not whole; throws when it is there but cannot be read.
function Get-WholeMoveJournalTemporary {
    $temporary = $script:MoveJournalPath + '.tmp'
    $info = New-Object IO.FileInfo($temporary)
    if (-not $info.Exists -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    $bytes = [IO.File]::ReadAllBytes($temporary)
    $record = ConvertFrom-MoveRecordText ((New-Object Text.UTF8Encoding($false)).GetString($bytes))
    if (-not $record) { return $null }
    return @{ Bytes = $bytes; Record = $record }
}
# At a start with no record: a .tmp that holds a whole record takes the record's place, through a temporary name of its
# own (.mend), as for a damaged record, and the .tmp then goes. The record is the newest there is: the rename that
# replaces the record is not whole on every drive (on FAT, exFAT or a network drive MoveFileEx may remove the old record
# before the .tmp takes its name), and a power cut there, or after a write in place removed a link at the record's name,
# leaves only the .tmp. An organizer whose move is under way may be writing that .tmp just now: its record, taken so,
# names it (Pid), and is left for it as always. A .tmp that is not whole is removed as before (Remove-MoveJournalTemporary).
# One that cannot be read after a few tries, or cannot take the record's place, stays, and the log says why: like a
# record that cannot be read, every move to another drive waits for it (MoveRecordUnread, Get-MoveRecordBlock), as a new
# move's record would be written at its name, and the note says so. True when the record is there now. For
# Read-InterruptedMove: MoveJournalTmpRead says which .tmp was read (its Get-MoveJournalStamp right after the read), and
# MoveJournalRestoredText what was put in the record's place ($null when nothing was, as when another record was written
# there meanwhile).
$script:MoveJournalTmpRead = $null
$script:MoveJournalRestoredText = $null
function Restore-MoveJournalFromTemporary {
    $script:MoveJournalTmpRead = $null; $script:MoveJournalRestoredText = $null
    $temporary = $script:MoveJournalPath + '.tmp'
    $whole = $null; $problem = $null
    # A few tries: another organizer from this folder holds its .tmp without sharing while it writes it, until the rename
    # that makes it the record; that record, once there, is read instead.
    for ($try = 1; ; $try++) {
        try { $whole = Get-WholeMoveJournalTemporary; break }
        catch {
            if ([IO.File]::Exists($script:MoveJournalPath)) { return $true }
            if ($try -ge 5) { $problem = Get-ErrorWords (Get-InnerException $_.Exception); break }
            Start-Sleep -Milliseconds 200
        }
    }
    if ($whole) { $script:MoveJournalTmpRead = Get-MoveJournalStamp $temporary }
    if ($null -ne $problem) {
        $script:MoveRecordUnread = $true; $script:MoveUnderWay = $false; $script:MoveNoteScanId = $script:ScanId
        $script:MoveNote = "The organizer's Data folder holds the temporary file of a record of a move to another drive, with no record beside it, and it could not be read just now (the log says why). It may hold the record of a move that was cut off, so no move to another drive starts until it can be read: a new move's record would be written in its place. Close the program that holds it, or start the organizer again later. The file: $temporary"
        Write-Log "There is no record of a move to another drive, and its temporary file, which may hold one whole, could not be read ($problem), so it stays and moves to another drive wait for it: $temporary"
        return $false
    }
    if (-not $whole) {
        # Gone meanwhile, as that rename made it the record: the record is read.
        if ([IO.File]::Exists($script:MoveJournalPath)) { return $true }
        Remove-MoveJournalTemporary; return $false
    }
    $mend = $script:MoveJournalPath + '.mend'
    # Put at the record's name only while nothing has it: another organizer from this folder may have written its own
    # record meanwhile (on FAT, exFAT or a network drive the plain rename that places it leaves a moment between), and that
    # one is newer. It is read instead, as at any start.
    try { [void](Write-NewFile $script:MoveJournalPath $mend $whole.Bytes) }
    catch {
        try { if ([IO.File]::Exists($mend)) { [IO.File]::Delete($mend) } } catch {}
        if ([IO.File]::Exists($script:MoveJournalPath)) {
            # What the .tmp said stays in the log, in plain words like the other lines of the log: once that record has
            # been read, the .tmp goes (Remove-MoveJournalTemporary -AnyAge).
            $said = $whole.Record
            Write-Log "There was no record of a move to another drive, and its temporary file held one whole, but a record was written meanwhile (another organizer from this folder), so that one is read and the temporary file was not put in its place. The temporary file said: stage $($said.Stage); the original, then where it goes: $($said.Source) | $($said.Target); what was copied: $($said.Temp). The record: $($script:MoveJournalPath)"
            return $true
        }
        $script:MoveRecordUnread = $true; $script:MoveUnderWay = $false; $script:MoveNoteScanId = $script:ScanId
        $script:MoveNote = "A record of a move to another drive that was cut off is in the organizer's Data folder only in its temporary file, and it could not take the record's place just now (the log says why), so no move to another drive starts until it can: a new move's record would be written in its place. Close the program that holds it, or start the organizer again later. The file: $temporary"
        Write-Log "There is no record of a move to another drive, and its temporary file holds one whole, but that could not take the record's place ($(Get-ErrorWords (Get-InnerException $_.Exception) -Log)), so it stays and moves to another drive wait for it: $temporary"
        return $false
    }
    $script:MoveJournalRestoredText = (New-Object Text.UTF8Encoding($false)).GetString($whole.Bytes)
    Write-Log "There was no record of a move to another drive, but its temporary file held one whole, as a write cut off on some drives leaves it, so that took the record's place: $($script:MoveJournalPath)"
    # One that cannot be removed now goes once the record has been read (Remove-MoveJournalTemporary -AnyAge), which logs
    # it if it cannot; one taken for the record of another organizer's move under way is left for that organizer.
    try { [IO.File]::Delete($temporary) } catch {}
    return $true
}
# At start: a move to another drive that a crash or a closed window cut off. The log and the page say what is where.
# - A record that cannot be read (a program holds it), after a few tries, stays: every move to another drive waits for it
#   (MoveRecordUnread, Get-MoveRecordBlock), as its own record would take this one's place unread, and the note says so.
# - A damaged one (not a whole record): when its .tmp holds a whole record, that takes its place, and the record is read
#   as always. A write in place, cut off by a power cut before its flush, leaves just that: such a write happens only
#   while the .tmp is gone or holds the same record (Write-MoveJournalFile), and every other write of the record
#   replaces it whole, so a whole .tmp beside a damaged record is the newest there is. Otherwise it can never say what
#   is where: it is set aside in Data, kept for a look, and the note says where what was copied would be; moves go on.
#   One that can be neither mended nor set aside just now stays, as one unread.
#   No record, but a whole .tmp: that takes the record's place in the same way (Restore-MoveJournalFromTemporary).
# -NoWait: read again while moving (Get-MoveRecordBlock), so the owner of a record is not waited for.
function Read-InterruptedMove([switch]$NoWait) {
    $script:MoveReadAt = [DateTime]::UtcNow
    $script:MoveJournalLeft = $null
    # The .tmp the record was just restored from, as MoveOwnerSeen knows it ($null when it was not). A verdict holds for
    # the very file that was read: the stamp of a record, and of a .tmp put in its place, is taken before and after the
    # read (MoveJournalTmpRead), and none is used when they differ (another organizer wrote it meanwhile).
    $fromTmp = $null
    if (-not [IO.File]::Exists($script:MoveJournalPath)) {
        $wasUnread = $script:MoveRecordUnread
        $script:MoveKeptDrives = $null; $script:MoveRecordUnread = $false
        # The record of the move under way in another organizer is gone: that item's move has ended there (that organizer
        # may go on with others; each holds back while the other's record is there, Get-MoveRecordBlock). Its note goes.
        if ($script:MoveUnderWay) {
            $script:MoveUnderWay = $false; $script:MoveNote = $null; $script:MoveNoteScanId = $null
            Write-Log "The record of the move to another drive under way in another organizer from this folder is no longer in Data: that item's move has ended there, so moves to another drive go on here."
        }
        $tmpPath = $script:MoveJournalPath + '.tmp'
        $tmpStamp = Get-MoveJournalStamp $tmpPath
        if (Restore-MoveJournalFromTemporary) {
            # Checked again once the record is read: it must hold what was put there (MoveJournalRestoredText).
            if ($tmpStamp -and $tmpStamp -eq $script:MoveJournalTmpRead) { $fromTmp = $tmpStamp }
        } else {
            if (-not $script:MoveRecordUnread) { $script:MoveOwnerSeen = $null }
            elseif (-not $NoWait -and $script:InstanceMutex) { $script:MoveOwnerSeen = @{ Identity = '*'; Stamp = $tmpStamp; Tmp = $true; Ended = $true } }
            # A record (or its .tmp) that could not be read before, gone now with nothing left to read: removed outside the
            # organizer, so what it said is not known. Its note, which holds moves back, goes.
            if ($wasUnread -and -not $script:MoveRecordUnread) {
                $script:MoveNote = $null; $script:MoveNoteScanId = $null
                Write-Log "The record of a move to another drive that could not be read before is no longer in Data, nor a temporary file of it: it was moved or removed outside the organizer, so what it said is not known. Moves to another drive go on."
            }
            return
        }
    }
    $text = $null; $problem = $null
    $readFrom = Get-MoveJournalStamp
    for ($try = 1; $null -eq $text -and -not $problem; $try++) {
        try { $text = [IO.File]::ReadAllText($script:MoveJournalPath) }
        catch {
            if (-not [IO.File]::Exists($script:MoveJournalPath)) { $script:MoveKeptDrives = $null; $script:MoveRecordUnread = $false; return }
            if ($try -ge 5) { $problem = (Get-ErrorWords $_) } else { Start-Sleep -Milliseconds 200 }
        }
    }
    # The file just read (or not), before a mend below makes another in its place; $null when it changed meanwhile.
    $fileStamp = Get-MoveJournalStamp
    if ($fileStamp -ne $readFrom) { $fileStamp = $null }
    # Restored from a .tmp just now: only while the record read is the one put in its place (another organizer may have
    # written its own there meanwhile, before or since).
    if ($fromTmp -and $text -cne $script:MoveJournalRestoredText) { $fromTmp = $null }
    # The file the verdict below is kept for: that one, or the mended record that takes its place.
    $keptStamp = $fileStamp
    $record = $null; $damaged = $false
    if (-not $problem) {
        $record = ConvertFrom-MoveRecordText $text
        if (-not $record) {
            $damaged = $true; $whole = $null
            try { $whole = Get-WholeMoveJournalTemporary } catch { $problem = "it is damaged, and its temporary file, which may hold it whole, could not be read: $(Get-ErrorWords $_)" }
            if ($whole) {
                # Written whole as every record is (WriteReplacing), through a temporary name of its own, so the .tmp is
                # not touched: until the rename, a power cut leaves the same two for the next start. The rename replaces
                # whatever has the record's name, a link too, by that name: nothing is written through it.
                $mend = $script:MoveJournalPath + '.mend'
                try {
                    [void](Write-ReplacingFile $script:MoveJournalPath $mend $whole.Bytes)
                    $keptStamp = Get-MoveJournalStamp
                    $record = $whole.Record
                    Write-Log "The record of an interrupted move was damaged ($($text.Length) characters that are not a whole record), and its temporary file held it whole, as a write cut off leaves it, so that took its place: $($script:MoveJournalPath)"
                    # What the record now says, as one left here would be read again (MoveJournalLeft).
                    $text = (New-Object Text.UTF8Encoding($false)).GetString($whole.Bytes)
                } catch {
                    try { if ([IO.File]::Exists($mend)) { [IO.File]::Delete($mend) } } catch {}
                    $problem = "it is damaged, and the whole record in its temporary file could not take its place: $(Get-ErrorWords (Get-InnerException $_.Exception))"
                }
            } elseif (-not $problem) {
                $aside = $script:MoveJournalPath + '.damaged-' + (Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
                try {
                    [IO.File]::Move($script:MoveJournalPath, $aside)
                    $script:MoveKeptDrives = $null; $script:MoveRecordUnread = $false
                    $script:MoveNote = "A record of a move to another drive was found damaged, so what is where cannot be told. It was set aside, kept for a look: $aside. If a move to another drive was cut off, look in the folder it was moving to for an item whose name starts with .organizer-moving-: that is what was copied. Before you delete it, check that its original is still where it was."
                    $script:MoveNoteScanId = $script:ScanId; $script:MoveUnderWay = $false
                    Write-Log "The record of an interrupted move is damaged ($($text.Length) characters that are not a whole record), so it was set aside: $aside"
                    return
                } catch { $problem = "it is damaged, and could not be set aside: $(Get-ErrorWords $_)" }
            }
        }
    }
    if ($problem) {
        $script:MoveKeptDrives = $null; $script:MoveRecordUnread = $true
        if (-not $NoWait -and $script:InstanceMutex -and $fileStamp) { $script:MoveOwnerSeen = @{ Identity = '*'; Stamp = $fileStamp; Ended = $true } }
        $script:MoveNote = if ($damaged) { "A record of a move to another drive that was cut off was found damaged in the organizer's Data folder, and it could not be mended or set aside just now (the log says why), so no move to another drive starts until it can be: its own record would take this one's place. Close the program that holds it, or start the organizer again later. If it stays so, look at it, then move it out of the Data folder. The record: $($script:MoveJournalPath)" }
        else { "A record of a move to another drive that was cut off is in the organizer's Data folder, but it could not be read just now (the log says why), so no move to another drive starts until it can be: its own record would take this one's place. Close the program that holds it, or start the organizer again later. The record: $($script:MoveJournalPath)" }
        $script:MoveNoteScanId = $script:ScanId; $script:MoveUnderWay = $false
        Write-Log "The record of an interrupted move could not be read ($problem), so it stays and moves to another drive wait for it: $($script:MoveJournalPath)"
        return
    }
    $script:MoveKeptDrives = $null; $script:MoveRecordUnread = $false
    try {
        $source = [string]$record.Source; $target = [string]$record.Target; $temp = [string]$record.Temp
        # The second guard behind one organizer per folder (src\Server.ps1): the record of another organizer that still runs
        # (the same process ID, started at the same time) is its move under way, not one cut off. It stays as it is, and the
        # page says so. A record of this process, or one from before records named their organizer, is read as always.
        $owner = 0; [void][int]::TryParse([string]$record.Pid, [ref]$owner)
        # What this run judged before; from now on, only this record counts (set below).
        $seen = $script:MoveOwnerSeen; $script:MoveOwnerSeen = $null
        if ($owner -and $owner -ne $PID -and [string]$record.ProcessStarted) {
            $since = Get-ProcessStartText $owner
            $identity = "$owner|$([string]$record.ProcessStarted)"
            if ($since -ne 'unreadable') { $script:MoveOwnersRead[$identity] = $true }
            # While this organizer holds the folder's mutex, no other organizer of this folder normally runs: one it took over
            # from (one that was stopping) may still be ending, so its process gets a few seconds to end; and a process whose
            # start cannot be read (another account's, or one run as administrator) is taken for one that has ended, at a
            # start. Read again while moving (-NoWait), it counts as running: such a record may have been written since
            # this one started, by an organizer without the mutex (one run as administrator, say), whose move is under way.
            # Not a process whose start this run has read (MoveOwnersRead): its ID has gone to another process, so it has
            # ended, whatever record names it. Nor the very record file this run has judged already (MoveOwnerSeen), such as
            # one kept for a drive since the start: the verdict stays, with or without the mutex.
            if ($script:InstanceMutex -and -not $NoWait -and $since -and $since -ne 'unreadable' -and $since -eq [string]$record.ProcessStarted) {
                Write-Host "The organizer that ran before this one from this folder (process $owner) is still ending, and its record of a move to another drive is here. This start waits for it (up to $([int]($script:MoveOwnerWaitMs / 1000)) seconds)..."
                Wait-ProcessEnd $owner $script:MoveOwnerWaitMs
                $since = Get-ProcessStartText $owner
            }
            $seenStamp = if ($seen -and $seen.Tmp) { $fromTmp } else { $fileStamp }
            $judged = $seen -and $null -ne $seen.Stamp -and $seenStamp -eq $seen.Stamp -and ($seen.Identity -eq $identity -or $seen.Identity -eq '*')
            if ($since -eq 'unreadable') {
                if ($script:MoveOwnersRead.ContainsKey($identity)) { $since = $null }
                elseif ($judged) { if ($seen.Ended) { $since = $null } }
                elseif ($script:InstanceMutex -and -not $NoWait) { $since = $null }
            }
            $script:MoveOwnerSeen = @{ Identity = $identity; Stamp = $keptStamp; Ended = ($null -eq $since) }
            if ($since -and ($since -eq 'unreadable' -or $since -eq [string]$record.ProcessStarted)) {
                $script:MoveNote = "A move to another drive is under way in another window of the organizer from this folder (process $owner), so its record was left as it is. Use that window, or wait until the move has finished. The original, then where it goes: $source | $target"
                $script:MoveNoteScanId = $script:ScanId; $script:MoveUnderWay = $true
                Write-Log "WARNING: A move to another drive is under way in another organizer from this folder (process $owner; the move started $($record.Started)), so its record was left as it is: $($script:MoveJournalPath). The original: $source. Where it goes: $target. What is copied so far: $temp"
                # Its moving.json.tmp too: that organizer may be writing it now.
                return
            }
        }
        # A drive of the move that is not connected now (an external drive, say): what is on it cannot be told, so nothing
        # is called gone or not copied. The record stays for a start with that drive connected, or until "Forget this move"
        # on the page drops it (Clear-KeptMoveRecord); meanwhile no other move to another drive starts, as its record would
        # take this one's place (Get-MoveRecordBlock).
        $missing = Get-MoveDrivesNotConnected $source $target
        if ($missing.Count) {
            $drives = if ($missing.Count -gt 1) { "the drives $($missing -join ' and ') are" } else { "the drive $($missing[0]) is" }
            $script:MoveNote = "A move to another drive was cut off, and $drives not connected now, so what is where cannot be told yet. Connect $(if ($missing.Count -gt 1) { 'them' } else { 'it' }) and start the organizer again: this note then says what is where. The original, then where it goes: $source | $target"
            $script:MoveNoteScanId = $script:ScanId; $script:MoveUnderWay = $false
            $script:MoveKeptDrives = $missing.ToArray()
            $script:MoveKeptWas = "stage $($record.Stage); the original, then where it goes: $source | $target; what was copied: $temp"
            Write-Log "Interrupted move found (started $($record.Started)). $($script:MoveNote) Its record is kept for that start: $($script:MoveJournalPath)"
            Remove-MoveJournalTemporary -AnyAge
            return
        }
        # 'placing': cut off as the checked copy got its name (Step-CopyMove). Read as placed once the item at that name is
        # the copy: it has the file ID the copy had under its dot name (a rename keeps it on NTFS; on FAT or exFAT it may
        # not, and the copy is then not taken for itself). An item another program put at that name is not taken for the
        # copy. Whether the original is still there is looked at each time: one the organizer removed after the copy got
        # its name, while the record could not say 'placed', is no longer there.
        $stage = [string]$record.Stage
        $other = $false
        if ($stage -eq 'placing' -and -not (Test-Path -LiteralPath $temp) -and (Test-Path -LiteralPath $target)) {
            if (Test-ItemId $target ([string]$record.TempId)) { $stage = 'placed' } else { $other = $true }
        }
        $hasSource = Test-Path -LiteralPath $source
        if ($stage -eq 'placed') {
            # Only what is still there is named: an original no longer in its place was being removed as the move was cut
            # off, or was removed and the record could not be (Write-MoveJournal).
            $hasCopy = Test-Path -LiteralPath $target; $hasOriginal = Test-Path -LiteralPath $source
            $script:MoveNote = 'A move to another drive was cut off after its copy was complete and checked. ' + $(
                if ($hasCopy -and $hasOriginal) { "The original was not removed and is still where it was. Check both and remove one yourself. The copy, then the original: $target | $source" }
                elseif ($hasCopy) { "The original is no longer where it was: it may be in the Recycle Bin, or in _to_delete on its drive. The copy: $target" }
                elseif ($hasOriginal) { "The copy is no longer where it was put. The original was not removed and is still where it was: $source" }
                else { "Neither the copy nor the original is where it was any more: the original may be in the Recycle Bin, or in _to_delete on its drive. Where the copy and the original were: $target | $source" })
        } elseif ($stage -eq 'placing') {
            # Deleting the copy is offered only while the original is where it was: without it, the copy is the only one.
            $script:MoveNote = 'A move to another drive was cut off just as its copy, complete and checked, got its name. ' + $(
                if ((Test-Path -LiteralPath $temp) -and $hasSource) { "The original was not touched. The copy is under a name that starts with a dot: rename it yourself, or delete it. The original, then the copy: $source | $temp" }
                elseif (Test-Path -LiteralPath $temp) { "The original is no longer where it was (the organizer did not touch it), so this copy may be the only one: keep it, and give it its name yourself. The copy, then the name to give it: $temp | $target" }
                elseif ($other -and $hasSource) { "The original was not touched. The copy is not where it was put, and what has its name now is not known to be the copy: check it before you remove anything. That name, then the original: $target | $source" }
                elseif ($other) { "The original is no longer where it was: it may be in the Recycle Bin, or in _to_delete on its drive. What has the copy's name now is not known to be the copy (on some drives, FAT or exFAT, the organizer cannot tell it after a rename): check it before you remove anything. That name, then where the original was: $target | $source" }
                elseif ($hasSource) { "The original was not touched. The copy is not where it was put. The original: $source" }
                else { "Neither the copy nor the original is where it was any more: the original may be in the Recycle Bin, or in _to_delete on its drive. Where the copy and the original were: $target | $source" })
        } elseif (Test-Path -LiteralPath $temp) {
            # Deleting what was copied is offered only while the original is where it was.
            $script:MoveNote = if ($hasSource) { "A move to another drive was cut off while copying. The original was not touched. What was copied is in a folder whose name starts with a dot; you can delete it. The original, then what was copied: $source | $temp" }
            else { "A move to another drive was cut off while copying. The original is no longer where it was (the organizer did not touch it). What was copied is under a name that starts with a dot and may not be whole: check it, and keep what you need, before you delete it. Where the original was, then what was copied: $source | $temp" }
        } elseif ($hasSource) {
            $script:MoveNote = "A move to another drive was cut off before anything was copied. The original was not touched: $source"
        } else {
            $script:MoveNote = "A move to another drive was cut off, and nothing it copied is where it would be. The original is no longer where it was (the organizer did not touch it); it was: $source"
        }
        # Read after the saved results (Organize-Files.ps1): the note belongs to them. A new scan has another ScanId.
        $script:MoveNoteScanId = $script:ScanId; $script:MoveUnderWay = $false
        Write-Log "Interrupted move found (started $($record.Started)). $($script:MoveNote)"
        Remove-MoveJournalTemporary -AnyAge
        try { Remove-MoveJournalFile }
        catch {
            Write-Log "The record of an interrupted move was read, but could not be removed ($(Get-ErrorWords $_ -Log)), so the next start reads it again: $($script:MoveJournalPath)"
            # Reported now: a move to another drive in this run writes over it rather than reporting it again.
            $script:MoveJournalLeft = New-MoveJournalLeft $text
        }
    } catch { Write-Log "The record of an interrupted move could not be read ($(Get-ErrorWords $_ -Log)): $($script:MoveJournalPath)" }
}

# Whether the item at a path has the file ID given (Get-PhysicalId); false when either is not known. A file index of
# all zeros (some network drives and NAS servers give every file that one) tells nothing, so it counts as not known.
function Test-ItemId([string]$Path, [string]$Id) {
    if (-not $Id -or $Id -match ':0+$') { return $false }
    $now = Get-PhysicalId $Path
    return [bool]($now -and $now.Id -eq $Id)
}
# The drives (or network shares) of a move's original and target that are not connected now, each once.
function Get-MoveDrivesNotConnected([string]$Source, [string]$Target) {
    $missing = New-Object 'System.Collections.Generic.List[string]'
    foreach ($path in $Source, $Target) { $root = Get-DriveNotConnected $path; if ($root -and -not $missing.Contains($root)) { $missing.Add($root) } }
    return , $missing
}
# The drives that a record kept at this start waits for (Read-InterruptedMove); $null when no record is kept so. And
# what that record said, in plain words, for the log when it is forgotten.
$script:MoveKeptDrives = $null
$script:MoveKeptWas = $null
# Whether a record of a cut-off move is there that could not be read (Read-InterruptedMove), and when it was last tried.
$script:MoveRecordUnread = $false
$script:MoveReadAt = [DateTime]::MinValue
# A record that this organizer has dealt with but could not remove (a program held it): that of its own move that ended
# (Write-MoveJournal), or that of a move cut off which it read and reported (Read-InterruptedMove). @{ Text; Stamp }, the
# record as it was then ($null when it could not be read) and its file's stamp (Get-MoveJournalStamp), or $null for none.
# The next move's record is written over it.
$script:MoveJournalLeft = $null
# The record's file as the folder lists it, read without opening it (so also while a program holds it): when it was made
# and last written, and its length; $null when it is not there. Another record written since is another file, written
# later, so its stamp differs: on NTFS to a ten-millionth of a second (Windows may give a file made again at a name just
# freed the old one's creation time, but not its write time); on FAT, which keeps write times to two seconds, unless it
# was written in the same two seconds with the same length.
function Get-MoveJournalStamp([string]$Path = $script:MoveJournalPath) {
    $info = New-Object IO.FileInfo($Path)
    if (-not $info.Exists) { return $null }
    return "$($info.CreationTimeUtc.Ticks)|$($info.LastWriteTimeUtc.Ticks)|$($info.Length)"
}
function New-MoveJournalLeft([string]$Text) { return @{ Text = $Text; Stamp = (Get-MoveJournalStamp) } }
# Whether Data holds a record of a move that is not this organizer's, nor one it has dealt with (MoveJournalLeft). One
# that cannot be read just now counts as another's, unless it is the very file this organizer left there: the program
# that held it so that it could not be removed may hold it still.
function Test-OtherMoveRecord {
    if (-not [IO.File]::Exists($script:MoveJournalPath)) { return $false }
    $same = $script:MoveJournalLeft -and $null -ne $script:MoveJournalLeft.Stamp -and (Get-MoveJournalStamp) -eq $script:MoveJournalLeft.Stamp
    $text = $null
    try { $text = [IO.File]::ReadAllText($script:MoveJournalPath) } catch { return (-not $same) }
    if ($script:MoveJournalLeft -and $null -ne $script:MoveJournalLeft.Text -and $script:MoveJournalLeft.Text -ceq $text) { return $false }
    $record = $null
    try { $record = ConvertFrom-Json $text } catch { return $true }
    return (-not $record -or [string]$record.Pid -ne [string]$PID)
}
# Why a new move to another drive does not start now, or $null. A record kept for a drive that is not connected, one
# that could not be read (or a .tmp with no record beside it that could not take its place), or that of a move under way
# in another organizer from this folder (MoveUnderWay: its owner still ran when it was read, as when the folder's mutex
# could not be made, or that owner did not end in the seconds it was given) would be written over by the new move's own.
# So would a record that another organizer from this folder wrote since this one last looked (each removes its own once
# an item has moved, and may then start another): it is read now, as below. Once every drive it waits for is connected
# again, or for the others at most every ten seconds, the record is read now as at a start, without waiting for its
# owner (the page then says what is where, and its note stays with the results it came with), and the new move goes on;
# at once when nothing of it is left. Between those reads an item held back adds nothing to the log and takes no time.
# Two organizers that look at the same moment may still both start a move: a known limit (DEVELOPING.md).
function Get-MoveRecordBlock {
    $fresh = -not $script:MoveKeptDrives -and -not $script:MoveRecordUnread -and -not $script:MoveUnderWay
    if ($fresh -and -not (Test-OtherMoveRecord)) { return $null }
    $unread = 'a move to another drive that was cut off is not finished, and its record could not be read just now (the log says why); close the program that holds it, or try again later'
    $underWay = 'a move to another drive is under way in another window of the organizer from this folder, and its record is in Data; wait until it has finished there'
    # A record kept for a drive, gone meanwhile (removed outside the organizer): nothing waits for that drive now. One
    # that could not be read, and that of a move under way, are read as gone (Read-InterruptedMove), so their note goes.
    $gone = -not [IO.File]::Exists($script:MoveJournalPath)
    if ($gone -and -not $script:MoveUnderWay -and -not $script:MoveRecordUnread) { $script:MoveKeptDrives = $null; return $null }
    $left = -not $gone -or [IO.File]::Exists($script:MoveJournalPath + '.tmp')
    $waiting = @($script:MoveKeptDrives | Where-Object { $_ -and -not [IO.Directory]::Exists($_) })
    if (($script:MoveRecordUnread -or $script:MoveUnderWay) -and $left -and ([DateTime]::UtcNow - $script:MoveReadAt).TotalSeconds -lt 10) { if ($script:MoveUnderWay) { return $underWay }; return $unread }
    if ($script:MoveUnderWay -or -not $waiting.Count) {
        # A note made now about a record found only now goes with the results of now (Read-InterruptedMove sets that).
        $scanId = $script:MoveNoteScanId
        Read-InterruptedMove -NoWait
        if ($script:MoveNote -and -not $fresh) { $script:MoveNoteScanId = $scanId }
        if ($script:MoveUnderWay) { return $underWay }
        if ($script:MoveRecordUnread) { return $unread }
        if (-not $script:MoveKeptDrives) { return $null }
        $waiting = @($script:MoveKeptDrives | Where-Object { -not [IO.Directory]::Exists($_) })
        if (-not $waiting.Count) { return $null }
    }
    $many = $waiting.Count -gt 1
    return "a move to another drive that was cut off is not finished, and its record waits until $(if ($many) { "the drives $($waiting -join ' and ') are" } else { "the drive $($waiting[0]) is" }) connected again; connect $(if ($many) { 'them' } else { 'it' }), or use ""Forget this move"" by its note in Review & move"
}
# "Forget this move" on the page, by the note of a move cut off on a drive that is not connected: its record goes, at the
# user's word, and no file is touched on any drive. The log keeps what the record said. A drive connected again since is
# read first (Get-MoveRecordBlock): the record then says what is where ('read'), or, when it cannot be read just now,
# stays and its note says so ('unread'); either way nothing is forgotten, and the page tells which. Only a record whose
# drive is still not connected is forgotten, as the page's question says.
function Clear-KeptMoveRecord {
    if (-not $script:MoveKeptDrives) { throw 'There is no record of a cut-off move waiting for a drive.' }
    # Gone already (removed outside the organizer): nothing to read or forget, and no drive is said to be connected again.
    if (-not [IO.File]::Exists($script:MoveJournalPath)) {
        Write-Log "The record of a move to another drive that was cut off on a drive that is not connected ($($script:MoveKeptDrives -join ', ')) was to be forgotten, as asked on the page, but it was no longer in Data: something else removed it. No file was touched. The record said: $($script:MoveKeptWas)"
        $script:MoveKeptDrives = $null; $script:MoveKeptWas = $null; $script:MoveRecordUnread = $false; $script:MoveNote = $null; $script:MoveNoteScanId = $null
        # A .tmp of it left (by a write cut off) would bring the move back at the next start.
        Remove-MoveJournalTemporary -AnyAge
        return 'gone'
    }
    if (-not (Get-MoveRecordBlock)) { return 'read' }
    if (-not $script:MoveKeptDrives) { return 'unread' }
    # What it said, as the start read it (it is not written again while it waits), in plain words like the other lines of
    # the log, which the testing data codes: also when a program holds it just now so that it cannot be read again.
    try { Remove-MoveJournalFile } catch { throw "The record of the cut-off move could not be removed: $(Get-ErrorWords $_)" }
    Remove-MoveJournalTemporary -AnyAge
    Write-Log "The record of a move to another drive that was cut off on a drive that is not connected ($($script:MoveKeptDrives -join ', ')) was forgotten, as asked on the page. No file was touched. The record said: $($script:MoveKeptWas)"
    $script:MoveKeptDrives = $null; $script:MoveKeptWas = $null; $script:MoveNote = $null; $script:MoveNoteScanId = $null
    return 'forgotten'
}

# The drive (or network share) of a path when it is not there now, such as E:\ of an external drive that was unplugged;
# $null when it is there, or when the path has no drive to tell.
function Get-DriveNotConnected([string]$Path) {
    try { $root = [IO.Path]::GetPathRoot($Path) } catch { return $null }
    if ($root -and -not [IO.Directory]::Exists($root)) { return $root }
    return $null
}

function Get-InnerException($Exception) {
    $inner = $Exception
    while ($inner.InnerException) { $inner = $inner.InnerException }
    return $inner
}
function Test-DiskFull($Exception) { $code = $Exception.HResult -band 0xFFFF; return ($code -eq 0x70 -or $code -eq 0x27) }

# Why a move to another drive failed, in words.
function Get-CopyFailure($Copy, $Exception) {
    $code = $Exception.HResult -band 0xFFFF
    if (($code -eq 0x20 -or $code -eq 0x21) -and $Copy.Current) { return "file is in use: $($Copy.Current)" }
    return (Get-ErrorWords $Exception)
}

# The pause for a full destination drive: what the files still to copy need (in whole clusters, plus the margin)
# and what is free. $null when there is room, unless the drive already said it is full ($Full).
function Get-CopySpacePause($Copy, [bool]$Full) {
    $cluster = Get-ClusterBytes $Copy.Temp
    [long]$needed = [long]$Settings.FreeSpaceMarginBytes
    for ($i = $Copy.Index; $i -lt $Copy.List.Files.Count; $i++) { $needed += [long]([Math]::Ceiling($Copy.List.Files[$i].Size / $cluster)) * $cluster }
    $free = Get-FreeBytes $Copy.Temp
    if (-not $Full -and $needed -le $free) { return $null }
    return [pscustomobject]@{ ByUser = $false; Name = [IO.Path]::GetFileName($Copy.Source.TrimEnd('\')); Path = $Copy.Source; Drive = (Get-VolumeRoot $Copy.Temp); Needed = $needed; Free = $free; Missing = [Math]::Max([long]0, $needed - $free) }
}

# Closes the file being copied; it starts again from its beginning next time. With $Truncate, what was written of
# it is cut off, so a drive that is full gets that room back.
function Close-CopyPart($Copy, [bool]$Truncate) {
    $part = $Copy.Part
    if (-not $part) { return }
    if ($Truncate -and $part.Out) { try { $part.Out.SetLength(0) } catch {} }
    foreach ($item in @($part.In, $part.Out, $part.Sha)) { if ($item) { try { $item.Dispose() } catch {} } }
    $Copy.Part = $null
}

# The original and the copy of a file or folder of the item.
function Get-CopyPaths($Copy, $Entry) {
    if ($Entry.Rel) { return @(($Copy.Source.TrimEnd('\') + '\' + $Entry.Rel), ($Copy.Temp + '\' + $Entry.Rel)) }
    return @($Copy.Source, $Copy.Temp)
}

# Times and attributes (read-only, hidden, system, archive) of the original, on its copy.
function Set-CopyStamp([string]$Path, $Entry, [bool]$IsDirectory) {
    $mask = [IO.FileAttributes]'ReadOnly, Hidden, System, Archive'
    $attributes = [IO.FileAttributes]([int]$Entry.Attributes -band [int]$mask)
    $created = [DateTime]::new([long]$Entry.Created, [DateTimeKind]::Utc); $written = [DateTime]::new([long]$Entry.Written, [DateTimeKind]::Utc)
    if ($IsDirectory) {
        [IO.Directory]::SetCreationTimeUtc($Path, $created); [IO.Directory]::SetLastWriteTimeUtc($Path, $written)
        if ([int]$attributes) { [IO.File]::SetAttributes($Path, $attributes) }
    } else {
        [IO.File]::SetCreationTimeUtc($Path, $created); [IO.File]::SetLastWriteTimeUtc($Path, $written)
        [IO.File]::SetAttributes($Path, $(if ([int]$attributes) { $attributes } else { [IO.FileAttributes]::Normal }))
    }
}

# One piece of copying ($true when every file is copied and checked): one chunk of a file at a time, written and
# hashed, then the whole copy read back and compared.
function Step-CopyFiles($Copy, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $c = $Copy
    # Nothing is copied before the record names the move: a stop meanwhile would leave a copy that no record speaks of.
    # Just before, Data is looked at again, as before the move began: another organizer from this folder may have
    # written its record since (its files were being listed, or the drive was full), and this one would take its place.
    if (-not $c.Made) {
        $blocked = Get-MoveRecordBlock
        if ($blocked) { throw $blocked }
        # From here a stop removes the record: a write that fails may have written part of it in place (Stop-CopyMove).
        $c.RecordTried = $true
        if (-not (Write-MoveJournal $c 'copying')) { throw 'the record of the move could not be written, so nothing was copied' }
        $c.Made = $true
    }
    if ($c.IsDirectory -and -not $c.DirsMade) {
        [void][IO.Directory]::CreateDirectory($c.Temp)
        foreach ($dir in $c.List.Dirs) { [void][IO.Directory]::CreateDirectory($c.Temp + '\' + $dir.Rel) }
        $c.DirsMade = $true
    }
    if ($null -eq $c.Buffer -or $c.Buffer.Length -ne $script:CopyChunkBytes) { $c.Buffer = New-Object byte[] $script:CopyChunkBytes }
    do {
        if ($c.Index -ge $c.List.Files.Count) { return $true }
        $file = $c.List.Files[$c.Index]
        $paths = Get-CopyPaths $c $file
        $from = $paths[0]; $to = $paths[1]
        if (-not $c.Part) {
            $c.Current = $from
            $info = New-Object IO.FileInfo($from)
            if (-not $info.Exists -or $info.Length -ne $file.Size -or $info.LastWriteTimeUtc.Ticks -ne $file.Written) { throw "changed since it was listed: $from" }
            $part = @{ Phase = 'write'; Pos = [long]0; Size = [long]$file.Size; In = $null; Out = $null; Sha = $null }
            $c.Part = $part
            # Made online-only since it was listed: not opened, since that would download it.
            $attributes = Get-PathAttributes $from
            if ($null -ne $attributes -and ($attributes -band $script:OnlineBits)) { throw "online-only now (not stored on this PC), so it is not downloaded to be copied: $from" }
            $part.In = New-Object IO.FileStream($from, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 65536)
            # Unbuffered, and written through to the disk piece by piece: a full drive fails the write itself, with nothing
            # left in a buffer, and the flush at the end of a big file does not hold up the page for seconds.
            $part.Out = New-Object IO.FileStream($to, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1, [IO.FileOptions]::WriteThrough)
            $part.Sha = [Security.Cryptography.SHA256]::Create()
        }
        $part = $c.Part
        $read = $part.In.Read($c.Buffer, 0, $c.Buffer.Length)
        if ($read -gt 0) {
            [void]$part.Sha.TransformBlock($c.Buffer, 0, $read, $null, 0)
            if ($part.Phase -eq 'write') { Write-CopyChunk $part.Out $c.Buffer $read }
            $part.Pos += $read
            continue
        }
        [void]$part.Sha.TransformFinalBlock($c.Buffer, 0, 0)
        $hash = Get-HashText $part.Sha.Hash
        if ($part.Phase -eq 'write') {
            # The whole original is read: its copy goes to the disk, and the original must not have changed meanwhile.
            $part.Out.Flush($true)
            Close-CopyPart $c $false
            $info = New-Object IO.FileInfo($from)
            if ($part.Pos -ne $file.Size -or -not $info.Exists -or $info.Length -ne $file.Size -or $info.LastWriteTimeUtc.Ticks -ne $file.Written) { throw "changed while it was copied: $from" }
            $file.Hash = $hash
            # Then the copy is read back.
            $check = @{ Phase = 'check'; Pos = [long]0; Size = [long]$file.Size; In = $null; Out = $null; Sha = $null }
            $c.Part = $check
            $check.In = New-Object IO.FileStream($to, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 65536)
            $check.Sha = [Security.Cryptography.SHA256]::Create()
            continue
        }
        Close-CopyPart $c $false
        if ($part.Pos -ne $file.Size -or $hash -ne $file.Hash) { throw "the copy does not match the original (size or SHA-256): $from" }
        Set-CopyStamp $to $file $false
        $c.CopiedBytes += $file.Size; $c.CheckedBytes += $file.Size
        $c.Index++
    } while ($Watch.ElapsedMilliseconds -lt $Milliseconds)
    return ($c.Index -ge $c.List.Files.Count -and -not $c.Part)
}

# One piece of checking the original again ($true when done): listed anew, every file must be as it was copied and
# not in use, so that it can go to the Recycle Bin whole.
function Step-CopyRecheck($Copy, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $c = $Copy
    if ($null -eq $c.Again) {
        $c.Again = New-CopyListing $c.Source $c.IsDirectory
        $c.AgainIndex = 0; $c.AgainMap = $null; $c.Current = ''
    }
    if ($null -eq $c.AgainMap) {
        if (-not (Step-CopyListing $c.Again $c.Source $Watch $Milliseconds)) { return $false }
        if ($c.Again.Files.Count -ne $c.List.Files.Count -or $c.Again.Dirs.Count -ne $c.List.Dirs.Count) { throw "changed while it was copied: $($c.Source)" }
        $map = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($file in $c.Again.Files) { $map[[string]$file.Rel] = $file }
        $c.AgainMap = $map
    }
    do {
        if ($c.AgainIndex -ge $c.List.Files.Count) { return $true }
        $file = $c.List.Files[$c.AgainIndex]
        $from = (Get-CopyPaths $c $file)[0]
        $now = $null
        if (-not $c.AgainMap.TryGetValue([string]$file.Rel, [ref]$now) -or $now.Size -ne $file.Size -or $now.Written -ne $file.Written) { throw "changed while it was copied: $from" }
        if (Test-FileInUse $from) { throw "file is in use: $from" }
        $c.AgainIndex++
    } while ($Watch.ElapsedMilliseconds -lt $Milliseconds)
    return ($c.AgainIndex -ge $c.List.Files.Count)
}

# Has Windows write a folder or a file onto the disk itself ([OrganizerPhysical]::Flush): 0, or the Windows error. A
# function of its own, so a test can stand in for a drive that refuses, which a test run does not have at hand.
function Invoke-PhysicalFlush([string]$Path) { return [OrganizerPhysical]::Flush($Path) }
# Whether the log has said in this run that a copy's new name could not be written onto the disk itself.
$script:CopyNameFlushLogged = $false
# The checked copy's new name, written onto the disk itself before the original goes: the rename alone may stay in
# Windows' cache, and a power cut then (the original already in the Recycle Bin) would leave the copy under its dot
# name, or on FAT and exFAT under no name. The folder it is in is flushed: on NTFS that writes out the drive's log, the
# rename with it; on FAT and exFAT the folder's entries. Where the folder is refused (some network drives refuse it), the
# copy itself is flushed. Where that is refused too, the move goes on as before the flush was added, and the log says so
# once per run. Never throws: the copy has its name, and the move is not stopped for this.
function Save-CopyName($Copy) {
    $why = New-Object 'System.Collections.Generic.List[string]'
    foreach ($try in @(@{ Path = [IO.Path]::GetDirectoryName($Copy.Target); What = 'its folder' }, @{ Path = $Copy.Target; What = 'the copy' })) {
        $code = $null
        try { $code = [int](Invoke-PhysicalFlush $try.Path) } catch { $why.Add("$($try.What): $(Get-ErrorWords (Get-InnerException $_.Exception))"); continue }
        if ($code -eq 0) { return }
        $why.Add("$($try.What): Windows error $code, $((Get-ErrorWords (New-Object ComponentModel.Win32Exception($code))).TrimEnd('.'))")
    }
    if ($script:CopyNameFlushLogged) { return }
    $script:CopyNameFlushLogged = $true
    Write-Log "The new name of a copy moved to another drive could not be written onto the disk itself ($($why -join '; ')), so a power cut just after such a move may leave the copy under the name it was copied to; moves go on. This is logged once per run: $($Copy.Target)"
}
# Works on a move to another drive for one slice. Throws when it cannot go on (Invoke-CopyMove handles that).
function Step-CopyMove($Copy, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $c = $Copy
    do {
        if ($c.Outcome -or $c.Wait) { return }
        if ($c.Stage -eq 'list') {
            if (-not (Step-CopyListing $c.List $c.Source $Watch $Milliseconds)) { return }
            if ($c.List.Bytes -ne $c.Expected) { throw $(if ($c.IsDirectory) { 'folder changed since the scan' } else { 'file changed since the scan' }) }
            $c.Stage = 'space'
        } elseif ($c.Stage -eq 'space') {
            $c.Wait = Get-CopySpacePause $c $false
            if ($c.Wait) { return }
            $c.Stage = 'copy'
        } elseif ($c.Stage -eq 'copy') {
            if (-not (Step-CopyFiles $c $Watch $Milliseconds)) { return }
            $c.Stage = 'recheck'; $c.Again = $null
        } elseif ($c.Stage -eq 'recheck') {
            if (-not (Step-CopyRecheck $c $Watch $Milliseconds)) { return }
            $c.Stage = if ($c.Placed) { 'remove' } else { 'place' }
        } elseif ($c.Stage -eq 'place') {
            # Folder times and attributes, deepest first, then the item's own; then the checked copy gets its name
            # (a new one if something with that name turned up meanwhile).
            if ($c.IsDirectory) {
                for ($i = $c.List.Dirs.Count - 1; $i -ge 0; $i--) { Set-CopyStamp ($c.Temp + '\' + $c.List.Dirs[$i].Rel) $c.List.Dirs[$i] $true }
                Set-CopyStamp $c.Temp $c.Root $true
            }
            if (Test-Path -LiteralPath $c.Target) { $c.Target = Get-UniqueDestination ([IO.Path]::GetDirectoryName($c.Target)) ([IO.Path]::GetFileName($c.Source.TrimEnd('\'))) $c.Reserved }
            # The record names that name before the copy gets it, and the copy's file ID, unchanged by the rename: a stop in
            # between finds the copy under one name or the other, and an item another program put at that name meanwhile is
            # not taken for it. A record that cannot say so stops the move here, the original untouched: one that still
            # said 'copying' would have a later start call the original untouched and nothing copied once it had gone.
            $c.TempId = $(if ($id = Get-PhysicalId $c.Temp) { $id.Id })
            if (-not (Write-MoveJournal $c 'placing')) { throw 'the record of the move could not be written, so the checked copy did not get its name' }
            if ($c.IsDirectory) { [IO.Directory]::Move($c.Temp, $c.Target) } else { [IO.File]::Move($c.Temp, $c.Target) }
            $c.Placed = $true
            # A start reads 'placing' as placed once the item with the copy's name has the copy's file ID
            # (Read-InterruptedMove), so 'placed' is written only where the rename changed that ID (FAT, exFAT): on NTFS a
            # record write fewer for each item, with its two flushes.
            if (-not (Test-ItemId $c.Target ([string]$c.TempId))) { [void](Write-MoveJournal $c 'placed') }
            # The new name onto the disk itself, before the original goes.
            Save-CopyName $c
            $c.Stage = 'remove'
        } elseif ($c.Stage -eq 'remove') {
            $c.Current = ''
            $sent = Send-ToBinOrParked $c.Source $c.IsDirectory $c.Expected $c.Stamp $c.SourceId @($c.Target)
            if ($sent.How) {
                $c.Outcome = 'moved'
                if ($sent.How -eq 'parked') { $c.Parked = $sent.Target; $c.Undo = "move '$($c.Target)' back to '$($c.Source)' (the original is also in $($sent.Target))" }
                else { $c.Undo = "move '$($c.Target)' back to '$($c.Source)' (the original is also in the Recycle Bin)" }
            } else {
                $c.Outcome = 'copied'; $c.Reason = "the original could not be removed: $($sent.Reason)"
            }
            [void](Write-MoveJournal $null)
            return
        }
    } while ($Watch.ElapsedMilliseconds -lt $Milliseconds)
}

# One slice of a move to another drive. A full drive pauses it (Copy.Wait); any other failure ends it safely
# (Stop-CopyMove). Copy.Outcome says when it is over: 'moved', 'copied' (the original stays too) or 'failed'.
function Invoke-CopyMove($Copy, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    try { Step-CopyMove $Copy $Watch $Milliseconds }
    catch {
        $inner = Get-InnerException $_.Exception
        if ((Test-DiskFull $inner) -and $Copy.Stage -eq 'copy') {
            Close-CopyPart $Copy $true
            $Copy.Stage = 'space'
            $Copy.Wait = Get-CopySpacePause $Copy $true
        } else {
            Stop-CopyMove $Copy (Get-CopyFailure $Copy $inner)
        }
    }
}

# Ends a move to another drive that cannot or must not go on. The original was not touched unless the copy was
# already in place and checked. What was copied goes to the Recycle Bin (or _to_delete), or stays and is reported.
function Stop-CopyMove($Copy, [string]$Reason) {
    $c = $Copy
    Close-CopyPart $c $false
    $c.Reason = $Reason
    if ($c.Placed) {
        $c.Outcome = 'copied'
    } else {
        $c.Outcome = 'failed'
        # A copy that could not get its name (something else took that name just then): the record, which names that
        # name ('placing'), says 'copying' again before what was copied goes, so that a stop in between does not take
        # what is at that name for the copy. When the record cannot say so, what was copied stays: a record that cannot
        # be written often cannot be removed either, and one left so still names the copy, under its dot name, for the
        # next start.
        $recorded = if ($c.Stage -eq 'place') { Write-MoveJournal $c 'copying' } else { $true }
        if ($c.Made -and -not $recorded -and (Test-Path -LiteralPath $c.Temp)) {
            $c.LeftoverShort = "what was copied stays in $($c.Temp)"; $c.Leftover = "What was copied of it stays, as the record of the move could not be written; delete it yourself: $($c.Temp)"
        } elseif ($c.Made -and (Test-Path -LiteralPath $c.Temp)) {
            try {
                $sent = Send-ToBinOrParked $c.Temp $c.IsDirectory $c.List.Bytes $c.Stamp
                if ($sent.How -eq 'bin') { $c.LeftoverShort = 'what was copied went to the Recycle Bin'; $c.Leftover = "What was copied of it went to the Recycle Bin: $($c.Temp)" }
                elseif ($sent.How) { $c.LeftoverShort = "what was copied was moved to $($sent.Target)"; $c.Leftover = "What was copied of it was moved to _to_delete: $($c.Temp) -> $($sent.Target)" }
                else { $c.LeftoverShort = "what was copied stays in $($c.Temp)"; $c.Leftover = "What was copied of it stays, delete it yourself ($($sent.Reason)): $($c.Temp)" }
            } catch {
                $c.LeftoverShort = "what was copied stays in $($c.Temp)"; $c.Leftover = "What was copied of it stays, delete it yourself ($(Get-ErrorWords $_)): $($c.Temp)"
            }
        }
    }
    # Only a record this move wrote: one there before (while its files were listed, or the drive was full) is another
    # organizer's, whose move is under way. A first write that failed may have left part of its record in place (a write
    # in place cut short), which is no record: that goes too, with any .tmp of that write, and so does one that names this
    # organizer. A whole record of another organizer, written just then, stays, and so does one that cannot be read now:
    # moves wait for it, as for any record that cannot be read. One written between this look and the removal goes with
    # it, a known limit, as a first write that worked would have replaced it too.
    $mine = $c.Made
    if (-not $mine -and $c.RecordTried) {
        $mine = $true
        if ([IO.File]::Exists($script:MoveJournalPath)) {
            $owner = $null
            try {
                $text = [IO.File]::ReadAllText($script:MoveJournalPath)
                $record = $null; try { $record = ConvertFrom-Json $text } catch {}
                $owner = if ($record) { [string]$record.Pid } else { [string]$PID }
            } catch {}
            $mine = $owner -eq [string]$PID
        }
    }
    if ($mine) { [void](Write-MoveJournal $null) }
}

