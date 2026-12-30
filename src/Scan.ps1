# ---------------------------------------------------------------- scanning (runs in time slices)

function Test-ScanRunning { return [bool]($script:Job -and $script:Job.Phase -in @('restore', 'enumerate', 'partial', 'hash', 'folders')) }
# Moving, or removing duplicates: either one keeps other tasks (and the idle shutdown) waiting.
function Test-ApplyRunning { return [bool](($script:ApplyJob -and $script:ApplyJob.Phase -in @('moving', 'paused')) -or ($script:DedupeJob -and $script:DedupeJob.Phase -eq 'running')) }

function Start-ScanJob([string[]]$Paths, [bool]$Resume = $false, [string[]]$Excluded = @()) {
    if (Test-ScanRunning) { throw 'A scan is already running.' }
    if (Test-ApplyRunning) { throw 'Wait until moving or removing has finished.' }
    Sync-SettingsFile
    # A broken list of folders not to move is never taken for an empty one (step 11).
    Sync-KeepInPlace
    if ($script:KeepInPlaceError) { throw "$($script:KeepInPlaceError). No scan starts until it is fixed." }
    $protected = Get-ProtectedRoots
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
    Clear-InstallRootCache
    $roots = New-Object 'System.Collections.Generic.List[string]'
    # One folder typed twice in different case (D:\Games, d:\games) is scanned once, as first given.
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($rawPath in @($Paths)) {
        if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }
        try { $resolved = Resolve-SafeScanRoot $rawPath $protected }
        catch { throw "Invalid scan folder '$rawPath': $($_.Exception.Message)" }
        if ($seen.Add($resolved)) { [void]$roots.Add($resolved) }
    }
    if ($roots.Count -eq 0) { throw 'Choose at least one folder or drive to scan.' }
    # The folders you excluded from the scan. A continued scan keeps the list it started with (saved on the server),
    # whatever the page sends: the folders still to look through were found with it.
    if ($Resume) { $savedExcluded = Read-LastScanExcluded; if ($null -ne $savedExcluded) { $Excluded = @($savedExcluded) } }
    $excludedList = Resolve-ScanExcluded $Excluded $roots.ToArray()
    # A folder inside another chosen folder is already covered by it, except inside a chosen Windows installation
    # (C:\ as a whole): nothing right in one is moved, so a folder chosen inside it (Desktop, Downloads) stays a
    # chosen folder of its own and is sorted as before. The walk of the installation skips it (read once). And except
    # when a folder you excluded lies between them (D:\ chosen, D:\Games excluded, D:\Games\Saves chosen): the outer
    # walk never reaches it, so it is a chosen folder of its own.
    $finalRoots = @($roots | Where-Object { $candidate = $_; -not @($roots | Where-Object { $_ -ne $candidate -and (Test-Under $candidate $_) -and -not (Test-InstallRoot $_) -and -not (Test-ExcludedBetween $candidate $_ $excludedList) }).Count })
    $script:NestedRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $script:NestedParents = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in $finalRoots) {
        if (@($finalRoots | Where-Object { $_ -ne $candidate -and (Test-Under $candidate $_) }).Count) {
            [void]$script:NestedRoots.Add($candidate)
            [void]$script:NestedParents.Add([IO.Path]::GetDirectoryName($candidate.TrimEnd('\')))
        }
    }
    $script:ResultsNote = $null
    # Step 11: the folders not to move as this scan starts (its keeper choice uses them), and whether nothing from
    # this scan is moved at all. Both are saved with its results; a changed list counts from the next scan. A new
    # scan is never for duplicates only: only earlier versions offered that ("Only look for duplicates in this scan"),
    # and one of their scans stays one when it is continued (Start-ScanStateRestore) or its results are read back.
    $script:ScanKeepFolders = @($script:KeepInPlace)
    $script:ScanKeepExcept = @($script:KeepExcept)
    $script:ScanDuplicatesOnly = $false

    $script:ScanId++
    $script:Scanned = $false
    $script:ScanFinished = $null
    $script:SavedScanPath = $null
    $script:Finished = $false
    $script:ApplyJob = $null
    Remove-ScanResults
    $script:ReviewedSignature = $null
    $script:ScanRoots = @($finalRoots)
    Set-ScanExcluded $excludedList
    $script:BootMounts = $null
    $script:ProtectedRoots = $protected
    $script:Files = New-Object 'System.Collections.Generic.List[object]'
    $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:Tops = New-Object 'System.Collections.Generic.List[object]'
    $script:TopById = @{}
    $script:DupGroups = @()
    # The stored parts of the old results (the between-games answer, the page state part with its JSON) go at once.
    $script:BetweenStore = $null
    $script:ResultsPartStore = $null
    $script:EmptyFolders = @()
    $script:Skipped = New-Object 'System.Collections.Generic.List[object]'
    $script:DotItems = New-Object 'System.Collections.Generic.List[object]'
    # Synced items this scan finds by their cloud tags outside the sync roots Windows lists (Add-ScanSyncRoot).
    $script:ScanSyncRoots = New-Object 'System.Collections.Generic.List[object]'
    $script:InstallRoots = New-Object 'System.Collections.Generic.List[string]'
    $script:UnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:OuterUnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:AncestorCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    # Running programs and installed apps inside the scanned folders: nothing in them is ever removed (Get-LockReason).
    $script:LockRootSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($lockRoot in (Get-GuardRoots $protected)) { if ($lockRoot) { [void]$script:LockRootSet.Add(([string]$lockRoot).TrimEnd('\')) } }
    $script:RootRecs = $null
    $script:AppUnits = @()
    $script:ItemCategory = @{}
    $script:ItemSkipped = @{}
    $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'
    $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'
    $script:RoleOverrides = @{}
    $script:RecycleBinCache = @{}
    $script:RecycleVolumes = $null
    $script:HashCache = Read-HashCache
    foreach ($category in $script:Categories) {
        if (-not $script:CategoryDestinations.ContainsKey($category)) { $script:CategoryDestinations[$category] = '' }
        $script:CategorySkipped[$category] = $false
    }
    $catFiles = @{}; $catDups = @{}; $catBytes = @{}; $catDupBytes = @{}
    foreach ($category in $script:Categories) { $catFiles[$category] = 0; $catDups[$category] = 0; $catBytes[$category] = [long]0; $catDupBytes[$category] = [long]0 }
    $script:Job = @{
        Phase = 'enumerate'; Error = $null
        Roots = @($finalRoots); RootIndex = 0
        LocalRoots = (Get-LocalRoots $protected)
        GuardRoots = (Get-GuardRoots $protected)
        Stack = New-Object 'System.Collections.Generic.Stack[object]'
        SizeMap = New-Object 'System.Collections.Generic.Dictionary[long,object]'
        HashCount = New-Object 'System.Collections.Generic.Dictionary[string,int]'
        PartialQueue = $null; PartialIndex = 0
        HashQueue = $null; HashIndex = 0; Current = $null
        Buffer = New-Object byte[] (1MB)
        FilesFound = 0; DirsScanned = 0; BytesFound = [long]0
        HashTotal = [long]0; HashDone = [long]0; HashFailed = 0; CacheHits = 0; UnreadableFolders = 0
        # Online-only files and folders left out (never opened, so nothing is downloaded).
        OnlineOnly = 0; OnlineFolders = 0
        # For the log line at the end of steps 2 and 3: files read from disk, bytes read, files that could not be
        # read, and (step 3) files whose full hash was already in the hash cache.
        PartialRead = 0; PartialBytes = [long]0; PartialFailed = 0
        FullRead = 0; FullBytes = [long]0; FullFailed = 0; FullKnown = 0
        CatFiles = $catFiles; CatDups = $catDups; CatBytes = $catBytes; CatDupBytes = $catDupBytes
        CurrentPath = ''; FoldersAnnounced = $false; NextTop = 0
        Paused = $false; SavedAt = $null; LastCheckpoint = Get-Date
        ElapsedOffset = 0.0; Reader = $null; RestoreTotal = [long]0; RestoreComplete = $false; StepOneSaved = $false
        StepStart = @{ enumerate = 0.0 }
        ZipPass = $null; ZipIdent = $null; Fold = $null; FoldStage = ''; FoldDone = 0; FoldTotal = 0
        LiveGroups = $null; LiveTotals = $null; LiveSorted = $null
        Watch = [Diagnostics.Stopwatch]::StartNew()
    }
    $script:ScanReportPath = $null
    $script:UserFolders = Get-BroadFolders
    $script:ScanStarted = Get-OrganizerStamp
    $restored = $false
    if ($Resume) {
        try { $restored = Start-ScanStateRestore }
        catch { Write-Log "Saved step 1 progress could not be loaded, so step 1 starts again: $($_.Exception.Message)" }
        if (-not $restored) {
            # Start clean if nothing (or only part) was loaded.
            if ($script:Job.Reader) { $script:Job.Reader.Dispose(); $script:Job.Reader = $null }
            $script:Files.Clear(); $script:Dirs.Clear(); $script:Tops.Clear(); $script:TopById = @{}; $script:Skipped.Clear(); $script:DotItems.Clear()
            $script:Job.Stack.Clear(); $script:Job.RootIndex = 0; $script:Job.NextTop = 0; $script:Job.DirsScanned = 0; $script:Job.ElapsedOffset = 0.0
            $script:Job.OnlineOnly = 0; $script:Job.OnlineFolders = 0; $script:ScanSyncRoots.Clear()
            $script:Job.Phase = 'enumerate'
            # Started again: the folders not to move as they are now, and a scan like any new one, never for duplicates
            # only (the saved progress may have set that before it failed).
            $script:ScanKeepFolders = @($script:KeepInPlace)
            $script:ScanKeepExcept = @($script:KeepExcept)
            $script:ScanDuplicatesOnly = $false
        }
    } else {
        Remove-ScanState
    }
    # Each folder you excluded is listed under "Not touched" once (a continued scan has them from its saved list),
    # also one that is not there now: the list keeps it, and it is excluded again should it come back.
    if (-not $restored) {
        foreach ($folder in $script:ScanExcluded) { Add-SkippedEntry ([IO.Path]::GetFileName($folder)) $folder $(if ([IO.Directory]::Exists($folder)) { $script:ExcludedReason } else { $script:ExcludedGoneReason }) }
    }
    Save-LastScan $false
    $script:ScanThisRun = $true
    Write-Log "Scan started: $($finalRoots -join '; ') (FolderNameMode=$($Settings.FolderNameMode), MatchRenamedContent=$($Settings.MatchRenamedContent), MostlyDuplicatePercent=$($Settings.MostlyDuplicatePercent), $($script:HashCache.Count) hashes in the cache)"
    if ($script:ScanExcluded.Count) { Write-Log "Excluded from this scan: $(@($script:ScanExcluded | ForEach-Object { '"' + $_ + '"' + $(if (-not [IO.Directory]::Exists($_)) { ' (not found)' }) }) -join ', ')" }
    Write-Log "Folders not to move for this scan's keeper choice: $(Format-KeepList $script:ScanKeepFolders $script:ScanKeepExcept)$(if ($script:ScanDuplicatesOnly) { '. This scan is for duplicates only: nothing from it is moved.' })"
    # The sync roots for this scan: those Windows lists, and those a continued scan had found by their cloud tags.
    Update-SyncRoots $false
}

function Stop-ScanJob {
    if ($script:Job -and $script:Job.Current) { Close-HashStream }
    if ($script:Job -and $script:Job.Phase -eq 'enumerate') { Save-ScanState $false }
    if ($script:Job -and $script:Job.Reader) { $script:Job.Reader.Dispose(); $script:Job.Reader = $null }
    if (Test-ScanRunning) { Save-HashCache }
    # One line with the time of each step so far (pauses not counted), the folders chosen at its end.
    if ($script:Job) {
        $times = try { Format-StepTimes (Get-StepSeconds) (Get-ScanElapsed) } catch { 'not known' }
        Write-Log "Scan stopped by the user; checked files are saved for next time. Time per step so far (pauses not counted): $times. Folders chosen: $(@($script:Job.Roots) -join '; ')"
    }
    $script:Job = $null
    $script:Scanned = $false
}

# Pause: finishes nothing half-way. A file being hashed is put back in the queue and
# everything checked so far is saved, so closing the window or a restart loses nothing.
function Set-ScanPaused([bool]$Paused) {
    if (-not (Test-ScanRunning)) { throw 'No scan is running.' }
    $job = $script:Job
    if ($Paused -eq $job.Paused) { return }
    if ($Paused) {
        if ($job.Current) {
            $job.HashDone -= $job.Current.Read
            $job.HashIndex -= 1
            Close-HashStream
        }
        $job.Paused = $true
        $job.Watch.Stop()
        if ($job.Phase -eq 'enumerate') { Save-ScanState $false }
        Save-HashCache
        Write-Log "Scan paused at $($job.CurrentPath); progress saved."
    } else {
        $job.Paused = $false
        $job.Watch.Start()
        Write-Log 'Scan resumed.'
    }
}

function Close-HashStream {
    $current = $script:Job.Current
    if ($current) {
        try { $current.Stream.Dispose() } catch {}
        try { $current.Sha.Dispose() } catch {}
        $script:Job.Current = $null
    }
}

function Add-SkippedEntry([string]$Name, [string]$Path, [string]$Reason) {
    [void]$script:Skipped.Add([pscustomobject]@{ Name = $Name; Path = $Path; Reason = $Reason })
}

# ---------------------------------------------------------------- folders you excluded from the scan
# In the chooser, a folder inside a ticked folder or drive can be unticked: it is excluded from the scan. It is never
# listed, opened or measured, so nothing in it is compared, moved or removed. The folder that holds it was not fully
# compared (DirRec.Excluded), the item that holds it is never moved, and nothing in the folder that holds it is removed
# (Get-LockReason: what marks a game or program may be in the part that was not read), unless that is a chosen folder.
# A folder chosen inside an excluded one is scanned, but the folders above it in the excluded one are never read, so a
# game or program there can't be recognised: it is searched for duplicates, and nothing in it is moved or removed.
# Exclusions go by path: one that is not there is kept on the list, and is excluded again should it come back.
$script:ExcludedReason = 'Excluded from this scan: not read, so nothing in it is compared, moved or removed'
$script:ExcludedGoneReason = 'Excluded from this scan (not found when the scan started)'
# Why a chosen folder inside a folder you excluded, and what is in it, stays where it is.
function Get-ExcludedAboveReason([string]$Folder) { return "Inside $Folder, which you excluded from the scan: a game or program there can't be recognised, so it stays where it is" }

# The deepest folder of $Folders at or above $Path (both normalized), or $null.
function Get-DeepestOver([string]$Path, $Folders) {
    $best = $null
    foreach ($folder in @($Folders)) {
        if (-not $folder -or -not (Test-Under $Path ([string]$folder))) { continue }
        if (-not $best -or ([string]$folder).TrimEnd('\').Length -gt $best.TrimEnd('\').Length) { $best = [string]$folder }
    }
    return $best
}

# The folders you excluded, as the scan uses them. Each is checked like a chosen folder's path: never a name ending in a
# dot or a space, nor one Windows reserves for a device (Windows could open another folder in its place), never a file.
# One equal to a chosen folder, or inside none, is dropped with a log line (the page never sends one); so is one inside
# another excluded folder with no chosen folder between them (it is covered). One that is not there is kept.
function Resolve-ScanExcluded($Excluded, [string[]]$Roots) {
    $kept = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in @($Excluded)) {
        $text = [string]$raw
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        if (Test-LeftOutPath $text) { throw "Excluded folder '$text': $(Get-LeftOutWhy $text 'a name in its path' 'another folder could be excluded in its place')." }
        try { $path = Normalize-Path $text } catch { throw "Excluded folder '$text' is not a valid path." }
        if (Test-LeftOutPath $path) { throw "Excluded folder '$text' leads to '$path': $(Get-LeftOutWhy $path 'a name in it' 'another folder could be excluded in its place')." }
        if ([IO.File]::Exists($path)) { throw "Excluded folder '$text' is a file, not a folder." }
        if (@($Roots | Where-Object { $path.Equals($_, [StringComparison]::OrdinalIgnoreCase) }).Count) { Write-Log "Excluded folder dropped: it is a folder you chose to scan: $path"; continue }
        if (-not @($Roots | Where-Object { Test-Under $path $_ }).Count) { Write-Log "Excluded folder dropped: it is not inside a folder you chose to scan: $path"; continue }
        if ($seen.Add($path)) { [void]$kept.Add($path) }
    }
    $final = New-Object 'System.Collections.Generic.List[string]'
    foreach ($folder in $kept) {
        $cover = $null
        foreach ($other in $kept) {
            if ($other.Equals($folder, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Under $folder $other)) { continue }
            # A folder chosen inside the outer one, with this one inside it, makes this one an exclusion of its own.
            if (-not (Test-ExcludedBetween $folder $other $Roots)) { $cover = $other; break }
        }
        if ($cover) { Write-Log "Excluded folder dropped: it is inside $cover, which is excluded too: $folder"; continue }
        [void]$final.Add($folder)
    }
    return , $final.ToArray()
}

# True when one of $Folders lies between $Inner and $Outer: inside $Outer (not $Outer itself), with $Inner inside it.
function Test-ExcludedBetween([string]$Inner, [string]$Outer, $Folders) {
    foreach ($folder in @($Folders)) {
        if (-not $folder -or $folder.Equals($Outer, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if ((Test-Under $Inner $folder) -and (Test-Under $folder $Outer)) { return $true }
    }
    return $false
}

# The excluded folders of the scan behind the results (a new scan, a continued one, results read back): the list, the set
# the walk checks, and the folders that hold one, inside a chosen folder (never a chosen folder itself). $script:ScanRoots
# must be set first.
function Set-ScanExcluded($Excluded) {
    $script:ScanExcluded = @(@($Excluded) | Where-Object { $_ } | ForEach-Object { [string]$_ })
    $script:ScanExcludedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $script:ExcludedHolders = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($folder in $script:ScanExcluded) {
        [void]$script:ScanExcludedSet.Add($folder)
        $holder = [IO.Path]::GetDirectoryName($folder.TrimEnd('\'))
        if (-not $holder -or $script:ExcludedHolders.ContainsKey($holder)) { continue }
        if (@($script:ScanRoots | Where-Object { $holder.Equals(([string]$_).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or $holder.Equals([string]$_, [StringComparison]::OrdinalIgnoreCase) }).Count) { continue }
        $script:ExcludedHolders[$holder] = $folder
    }
}

# A top-level item that holds a folder you excluded is never moved, whether the folder was there when the scan started
# or not (exclusions go by path): one that comes back would go along unread. The walk blocks the item when it meets the
# folder; this covers the folders it never met. Run when step 1 ends (Start-PartialPhase), on a new or a continued scan.
function Set-ExcludedTopBlocks {
    if (-not $script:ScanExcluded.Count) { return }
    foreach ($top in $script:Tops) {
        if ($top.UnsafeReason -or -not $top.IsDirectory) { continue }
        foreach ($folder in $script:ScanExcluded) {
            if (-not $folder.TrimEnd('\').Equals(([string]$top.Path).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $folder $top.Path)) {
                $top.UnsafeReason = "Holds $folder, which you excluded from the scan"
                break
            }
        }
    }
}

# True when $Path lies in a folder you excluded and no chosen folder inside that one holds it: the scan did not read it.
function Test-InExcluded([string]$Path) {
    if (-not $script:ScanExcluded.Count) { return $false }
    $excluded = Get-DeepestOver $Path $script:ScanExcluded
    if (-not $excluded) { return $false }
    $root = Get-DeepestOver $Path $script:ScanRoots
    return -not ($root -and $root.TrimEnd('\').Length -gt $excluded.TrimEnd('\').Length)
}

# Online-only items (OneDrive's Files On-Demand and the like) are never opened, so nothing is downloaded: they are left
# out of the comparison and listed under "Not touched", a folder of them once, the online-only files of a folder in one
# entry. A file made online-only between step 1 and its read gets an entry of its own.
$script:OnlineFolderReason = 'Online-only folder (not stored on this PC): not opened, so nothing in it is downloaded or compared'
$script:OnlineFileReason = 'Online-only now (not stored on this PC): not downloaded, so not compared'
function Get-OnlineFilesReason([int]$Count) {
    $what = if ($Count -eq 1) { '1 online-only file' } else { "$Count online-only files" }
    return "Holds $what (not stored on this PC): not downloaded, so not compared"
}

# Names Windows would trim: it drops a trailing dot or space from a name it opens, so "a.jpg." opens "a.jpg" and
# "Dot.\b.jpg" opens "Dot\b.jpg", another item or none. Such a file or folder is never opened: not compared, moved or
# removed, nor anything inside it, and the item that holds one is never moved (a copy would copy through the names).
# "." and ".." are a folder itself and the one above, not names.
$script:TrimmedNameReason = "Name ends in a dot or a space, which Windows drops: opening it could reach another item (such as 'a.jpg' for 'a.jpg.'), so it is not compared, moved or removed"
# The last character itself (EndsWith with a string compares by culture, and would take "a." with an invisible soft
# hyphen after the dot for one); "." and ".." compared ordinally too.
function Test-TrimmedName([string]$Name) {
    if ($Name.Length -eq 0 -or $Name.Equals('.') -or $Name.Equals('..')) { return $false }
    $last = $Name[$Name.Length - 1]
    return ($last -eq [char]'.' -or $last -eq [char]' ')
}
# Every path Test-TrimmedPath finds has a dot or a space before a separator or at its end, and so at the end of a line
# when paths are joined one to a line (Multiline): a quick look before the full check, which costs a call for each name.
# The same, with names Windows reserves for a device too: LeftOutHint.
$script:TrimmedHint = New-Object regex '[. ](?:[\\/]|$)', ([Text.RegularExpressions.RegexOptions]'Compiled, Multiline')
# The same for each name in a path (as typed, or as a scan saved it); a drive, a share and \\?\ have no such names.
function Test-TrimmedPath([string]$Path) {
    if (-not $script:TrimmedHint.IsMatch($Path)) { return $false }
    foreach ($name in $Path.Split([char[]]@('\', '/'))) { if (Test-TrimmedName $name) { return $true } }
    return $false
}
# Names Windows reserves for a device: CON, PRN, AUX, NUL, COM1 to COM9, LPT1 to LPT9 and COM¹ COM² COM³ LPT¹ LPT² LPT³, in
# any case, alone or before a dot ("con.txt", "nul.tar.gz"), with spaces before that dot or not ("COM1 .jpg"). Windows 10
# opens the device for such a name wherever it stands in a path, Windows 11 still does for NUL, and PowerShell's own file
# commands (Test-Path, Get-Item, Move-Item) take every one for a device, on any Windows: such a file seems missing, and a
# move to such a name is refused. So such a file or folder is left out as a name Windows would trim is: never opened, not
# compared, moved or removed, nor anything inside it, and the item that holds one is never moved. COM0, LPT0, CONIN$ and
# CONOUT$ are not among them: in a full path, Windows and PowerShell open them as any other name.
$script:DeviceNameReason = "Its name is one Windows reserves for a device, so the organizer can't check it: it is not compared, moved or removed"
$script:DeviceNamePattern = New-Object regex '^(?:CON|PRN|AUX|NUL|COM[1-9\u00B2\u00B3\u00B9]|LPT[1-9\u00B2\u00B3\u00B9]) *(?:\..*)?\z', ([Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant, Singleline')
function Test-DeviceName([string]$Name) {
    return $script:DeviceNamePattern.IsMatch($Name)
}

# A name the organizer leaves out: one Windows would trim, or one it reserves for a device. Which of the two it is
# ('trimmed' first: "CON." is both), the first such name in a path, and the words for it in a reason.
function Test-LeftOutName([string]$Name) {
    return ((Test-TrimmedName $Name) -or (Test-DeviceName $Name))
}
function Get-LeftOutKind([string]$Name) {
    if (Test-TrimmedName $Name) { return 'trimmed' }
    if (Test-DeviceName $Name) { return 'device' }
    return $null
}
# Every path with such a name has a dot or a space before a separator or at its end, or a name that starts as one
# Windows reserves for a device (Test-DeviceName) followed by a space, a dot, a separator or its end; with paths joined
# one to a line (Multiline), at the start or the end of a line. A quick look before the full check, which costs a call
# for each name: most paths have no such name, and loading saved results looks at each copy of each row, and a row can
# hold hundreds of paths in thousands of rows (Get-TrimmedGroupReason, Get-TrimmedRowReason).
$script:LeftOutHint = New-Object regex '[. ](?:[\\/]|$)|(?:^|[\\/])(?:CON|PRN|AUX|NUL|COM[1-9\u00B2\u00B3\u00B9]|LPT[1-9\u00B2\u00B3\u00B9])(?:[ .\\/]|$)', ([Text.RegularExpressions.RegexOptions]'Compiled, IgnoreCase, CultureInvariant, Multiline')
function Get-LeftOutPathKind([string]$Path) {
    if (-not $script:LeftOutHint.IsMatch($Path)) { return $null }
    foreach ($name in $Path.Split([char[]]@('\', '/'))) { $kind = Get-LeftOutKind $name; if ($kind) { return $kind } }
    return $null
}
function Test-LeftOutPath([string]$Path) {
    return [bool](Get-LeftOutPathKind $Path)
}
# The reason a file or folder is left out with (Add-SkippedEntry), by the first such name in its name or path.
function Get-LeftOutReason([string]$Path) {
    if ((Get-LeftOutPathKind $Path) -eq 'device') { return $script:DeviceNameReason }
    return $script:TrimmedNameReason
}
# What a path holds, by its first such name: "a name ending in a dot or a space" or "a name Windows reserves for a device".
function Get-LeftOutWhat([string]$Path) {
    if ((Get-LeftOutPathKind $Path) -eq 'device') { return 'a name Windows reserves for a device' }
    return 'a name ending in a dot or a space'
}
# Why such a path is refused, by its first such name: "$Subject ends in a dot or a space, which Windows drops, so
# $Trimmed" (what could happen through the name Windows opens instead), or "$Subject is one Windows reserves for a
# device, so the organizer can't check it".
function Get-LeftOutWhy([string]$Path, [string]$Subject, [string]$Trimmed) {
    if ((Get-LeftOutPathKind $Path) -eq 'device') { return "$Subject is one Windows reserves for a device, so the organizer can't check it" }
    return "$Subject ends in a dot or a space, which Windows drops, so $Trimmed"
}
# The path as far as the first such name in it: 'Z\In\Gone.' for 'Z\In\Gone.\b.jpg', 'Z\In\AUX' for 'Z\In\AUX\b.jpg',
# the path itself for 'X\a.jpg.'; $null when it holds none.
function Get-LeftOutPart([string]$Path) {
    if (-not $script:LeftOutHint.IsMatch($Path)) { return $null }
    $start = 0
    while ($start -le $Path.Length) {
        $end = $Path.IndexOfAny([char[]]@('\', '/'), $start)
        if ($end -lt 0) { $end = $Path.Length }
        if (Test-LeftOutName $Path.Substring($start, $end - $start)) { return $Path.Substring(0, $end) }
        $start = $end + 1
    }
    return $null
}
# Lists such a name under "Not touched", with the reason for its kind: the file or folder of that name
# (Get-LeftOutPart), not what is inside it, and once a scan, though saved progress can lead to it more than once (a file
# line, a folder still to look through, a listing). Returns the path listed.
function Add-LeftOutEntry([string]$Path) {
    $part = Get-LeftOutPart $Path
    if (-not $part) { $part = $Path }
    $job = $script:Job
    if ($job) {
        if ($null -eq $job.LeftOutNamed) {
            $job.LeftOutNamed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($entry in $script:Skipped) {
                $reason = [string]$entry.Reason
                if ($reason -ceq $script:TrimmedNameReason -or $reason -ceq $script:DeviceNameReason) { [void]$job.LeftOutNamed.Add([string]$entry.Path) }
            }
        }
        if (-not $job.LeftOutNamed.Add($part)) { return $part }
    }
    # Its name cut from the text (GetFileName refuses a name with a character such as '|', which Linux can write).
    Add-SkippedEntry $part.Substring($part.LastIndexOfAny([char[]]@('\', '/')) + 1) $part (Get-LeftOutReason $part)
    return $part
}

function New-TopStats {
    return @{
        CategoryBytes = @{}; AssetBytes = [long]0; ExeDllCount = 0; ExeDllBytes = [long]0; HasExe = $false
        Installer = $false; Uninstaller = $false; SteamGog = $false; Unity = $false; Unreal = $false
        DataDir = $false; EngineDir = $false; AssetsExt = $false; AlbumArt = $false
    }
}

function Add-TopLevelEntries([string]$Root) {
    $job = $script:Job
    # A chosen folder made online-only since it was chosen (or since step 1 was saved): not listed, so nothing is downloaded.
    if ((Get-PathKind $Root) -eq 'online') {
        $job.OnlineFolders += 1
        Add-SkippedEntry ([IO.Path]::GetFileName($Root.TrimEnd('\'))) $Root $script:OnlineFolderReason
        return
    }
    try { $entries = ([IO.DirectoryInfo]$Root).GetFileSystemInfos() }
    catch { throw "Cannot list '$Root': $($_.Exception.Message)" }
    $rootLength = $Root.TrimEnd('\').Length
    $isDriveRoot = $Root.Equals([IO.Path]::GetPathRoot($Root), [StringComparison]::OrdinalIgnoreCase)
    # Where this chosen folder sits: a drive, the root of a Windows installation (or of a boot or recovery
    # partition), a folder inside one.
    $context = Get-SkipContext $Root
    if ($context.IsInstallRoot -and -not $script:InstallRoots.Contains($Root)) { [void]$script:InstallRoots.Add($Root) }
    # Right in a Windows installation (C:\ chosen as a whole) or a boot or recovery partition: everything is searched
    # for duplicates, nothing is moved. A folder on it is sorted when it is chosen itself; not on a boot or recovery
    # partition itself (E:\, E:\OEM...), where nothing moves at all.
    $onPartition = [bool](Get-BootPartitionOf $Root)
    $stay = if ($onPartition) { $script:BootPartitionReason }
        elseif (-not $context.IsInstallRoot) { $null }
        elseif ($context.Kind -eq 'Boot') { 'Right in a boot or recovery partition: searched for duplicates, never moved (choose the folder itself to sort it)' }
        else { 'Right in a Windows installation: searched for duplicates, never moved (choose the folder itself to sort it)' }
    # Links are not followed; online-only items are not opened; synced items are read and compared, and one that no known
    # sync root holds becomes one (Add-ScanSyncRoot), so it is never moved or removed.
    $kinds = Get-ListingKinds $Root $entries
    $rootSynced = [bool](Get-SyncRootOf $Root)
    $onlineHere = 0
    foreach ($entry in $entries) {
        $path = $entry.FullName
        $isDirectory = $entry -is [IO.DirectoryInfo]
        $kind = if ($kinds.Count) { $kinds[$entry.Name] } else { $null }
        # A folder you excluded is no item of this scan: never listed, opened or measured ("Not touched" lists it).
        if ($isDirectory -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($path)) { continue }
        if ($kind -eq 'link') { Add-SkippedEntry $entry.Name $path 'Link or junction (not followed)'; continue }
        if (($entry.Attributes -band [IO.FileAttributes]::Hidden) -and ($entry.Attributes -band [IO.FileAttributes]::System)) { continue }
        # A name Windows would trim, or one it reserves for a device, is never opened: it is not an item of this scan
        # (Test-LeftOutName).
        if (Test-LeftOutName $entry.Name) { [void](Add-LeftOutEntry $path); continue }
        if ($kind -eq 'online') {
            if ($isDirectory) { $job.OnlineFolders += 1; Add-SkippedEntry $entry.Name $path $script:OnlineFolderReason }
            else { $job.OnlineOnly += 1; $onlineHere++ }
            continue
        }
        if ($kind -eq 'cloud' -and -not $rootSynced) { Add-ScanSyncRoot $path }
        $skip = Get-ScanSkip $Root $entry.Name $isDirectory $context
        if ($skip) {
            # AppData, System Volume Information and the like are left out silently, as before; what belongs to
            # Windows is listed under "Not touched".
            if ($skip -ne 'Protected Windows folder') { Add-SkippedEntry $entry.Name $path $skip }
            continue
        }
        # A folder chosen on its own inside this one is scanned as a chosen folder of its own.
        if ($isDirectory -and $script:NestedRoots.Contains($path)) { continue }
        if (Test-DotName $entry.Name) { Add-DotItem $entry $null; continue }
        if (-not $isDirectory -and $script:JunkSet.Contains($entry.Name)) { continue }
        $normalized = Normalize-Path $path
        if (-not $isDirectory -and (Test-OrganizerPath $normalized)) { continue }

        # What a cloud provider keeps in sync is read and compared: Update-TopUnits says why it is never moved.
        $blocked = Get-ProtectionReason $path $isDirectory $job.LocalRoots $false $false
        # On a partition it is still read and compared, so it can be the copy that stays: the reason comes with $stay.
        if ($onPartition -and $blocked -eq $script:BootPartitionReason) { $blocked = $null }
        # C:\Users, your user folder, Desktop, Documents and the like are searched for duplicates,
        # but never moved: Windows and your programs expect them where they are.
        if (-not $blocked -and $isDirectory) {
            if ($Root.Equals((Normalize-Path (Split-Path $HOME)), [StringComparison]::OrdinalIgnoreCase) -or ($isDriveRoot -and $entry.Name -eq 'Users')) { $blocked = 'Windows user folders: searched for duplicates, never moved' }
            elseif ($Root.Equals((Normalize-Path $HOME), [StringComparison]::OrdinalIgnoreCase) -and $entry.Name.StartsWith('.')) { $blocked = 'Program settings folder in your user folder: never moved' }
            else { foreach ($userFolder in $script:UserFolders) { if (Test-Under $userFolder $normalized) { $blocked = 'Windows user folder (or holds one): searched for duplicates, never moved'; break } } }
            # The profile folders of any Windows installation hold its registry files: never moved as a whole.
            if (-not $blocked -and $context.InstallRoot) { $blocked = Get-ProfileFolderReason $path }
        }
        if (-not $isDirectory) {
            if ($blocked) { Add-SkippedEntry $entry.Name $path $blocked; continue }
            try { if (Test-FileInUse $path) { Add-SkippedEntry $entry.Name $path 'File is in use'; continue } }
            catch { Add-SkippedEntry $entry.Name $path $_.Exception.Message; continue }
        }
        if (-not $blocked) { $blocked = $stay }
        $job.NextTop += 1
        $top = [pscustomobject]@{
            Id = 't' + $job.NextTop; Path = $path; Name = $entry.Name; IsDirectory = $isDirectory
            Size = [long]0; MoveSize = [long]0; FileCount = 0; Root = $Root; RootLength = $rootLength
            UnsafeReason = $blocked; Stats = (New-TopStats); Class = $null
            Modified = $entry.LastWriteTime.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        }
        [void]$script:Tops.Add($top)
        $script:TopById[$top.Id] = $top
        if ($isDirectory) {
            $record = [DirRec]::new()
            $record.Path = $path; $record.Name = $entry.Name; $record.Parent = $null; $record.Depth = 1; $record.TopId = $top.Id
            $record.Volume = Get-VolumeId $path
            $script:Dirs[$path] = $record
            $job.Stack.Push(@{ Path = $path; Top = $top; Dir = $record; Install = $context.InstallRoot })
        } else {
            Add-ScannedFile $entry $top $null $rootLength
        }
    }
    if ($onlineHere) { Add-SkippedEntry $(if ([IO.Path]::GetFileName($Root.TrimEnd('\'))) { [IO.Path]::GetFileName($Root.TrimEnd('\')) } else { $Root }) $Root (Get-OnlineFilesReason $onlineHere) }
}

function Add-ScannedFile([IO.FileInfo]$Info, $Top, $DirRecord, [int]$RootLength) {
    $job = $script:Job
    $name = $Info.Name
    $size = [long]$Info.Length
    $Top.MoveSize += $size
    if ($script:JunkSet.Contains($name)) { return }
    $extension = $Info.Extension.ToLowerInvariant()
    $category = $script:ExtensionCategory[$extension]
    if ($extension -eq '.zip') { $zipCategory = Get-ZipNameCategory $name; if ($zipCategory) { $category = $zipCategory } }
    if (-not $category) { $category = 'Other' }
    $file = [FileRec]::new()
    $file.Path = $Info.FullName; $file.Name = $name; $file.Dir = $Info.DirectoryName; $file.Size = $size
    $file.Ticks = $Info.LastWriteTimeUtc.Ticks; $file.Extension = $extension; $file.Category = $category; $file.RootLength = $RootLength
    [void]$script:Files.Add($file)
    if ($DirRecord) { [void]$DirRecord.Files.Add($file) }
    $job.FilesFound += 1
    $job.BytesFound += $size
    $job.CatFiles[$category] += 1
    $job.CatBytes[$category] += $size
    if ($size -gt 0) {
        $list = $job.SizeMap[$size]
        if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $job.SizeMap[$size] = $list }
        [void]$list.Add($file)
    }

    # Facts used to classify the top-level item this file belongs to.
    $Top.Size += $size
    $Top.FileCount += 1
    $stats = $Top.Stats
    $stats.CategoryBytes[$category] = [long]$stats.CategoryBytes[$category] + $size
    if ($script:AssetExtensions.Contains($extension)) { $stats.AssetBytes += $size }
    if ($extension -eq '.assets') { $stats.AssetsExt = $true }
    if ($extension -eq '.exe' -or $extension -eq '.dll') { $stats.ExeDllCount += 1; $stats.ExeDllBytes += $size }
    if ($extension -eq '.exe') { $stats.HasExe = $true }
    $lower = $name.ToLowerInvariant()
    if ($extension -eq '.msi' -or $lower -eq 'setup.exe' -or $lower -eq 'install.exe' -or $lower -eq 'installer.exe') { $stats.Installer = $true }
    if ($lower -like 'unins*.exe') { $stats.Uninstaller = $true }
    if ($lower -eq 'steam_api.dll' -or $lower -eq 'steam_api64.dll' -or $lower -eq 'steam_appid.txt' -or $lower -eq 'galaxy.dll' -or $lower -eq 'galaxy64.dll' -or $lower -like 'goggame-*') { $stats.SteamGog = $true }
    if ($lower -eq 'unityplayer.dll' -or $lower -eq 'globalgamemanagers' -or $lower -eq 'gameassembly.dll') { $stats.Unity = $true }
    if ($extension -eq '.uasset' -or $extension -eq '.uexp' -or $extension -eq '.ucas' -or $extension -eq '.utoc') { $stats.Unreal = $true }
    if ($script:AlbumArtRegex.IsMatch($name)) { $stats.AlbumArt = $true }
}

function Invoke-EnumerateStep {
    $job = $script:Job
    if ($job.Stack.Count -eq 0) {
        if ($job.RootIndex -ge $job.Roots.Count) { Start-PartialPhase; return }
        $root = $job.Roots[$job.RootIndex]
        $job.RootIndex += 1
        $job.CurrentPath = $root
        Add-TopLevelEntries $root
        return
    }
    $frame = $job.Stack.Pop()
    $top = $frame.Top
    $job.CurrentPath = $frame.Path
    # A folder with a name ending in a dot or a space, or one Windows reserves for a device (Test-LeftOutPath), waiting to
    # be looked through. Step 1 never saves one (such a name found in a listing is left out below), and progress saved
    # before such names were left out, or that holds one, is not continued (Test-SavedFormat, Start-ScanStateRestore):
    # checked all the same. Checked first, before anything of the folder is read (Get-PathKind would read the attributes
    # of the folder or device Windows opens in its place), and never opened. Its record stays, empty and marked, so the
    # folder that holds it is never removed as a whole nor taken for empty.
    if (Test-LeftOutPath $frame.Path) {
        $what = if ($frame.Path.Equals($top.Path, [StringComparison]::OrdinalIgnoreCase)) { 'Its path holds' } else { 'Holds' }
        if (-not $top.UnsafeReason) { $top.UnsafeReason = "$what $(Get-LeftOutWhat $frame.Path) (not compared): $($frame.Path)" }
        if (-not $frame.Dir.Trimmed) { $frame.Dir.Trimmed = $frame.Path }
        [void](Add-LeftOutEntry $frame.Path)
        return
    }
    # Made online-only since it was found (a provider freed up space, or step 1 goes on in a later session): not listed, so
    # nothing in it is downloaded. It holds what was not compared, as an online-only folder found in a listing does.
    if ((Get-PathKind $frame.Path) -eq 'online') {
        if (-not $top.UnsafeReason) { $top.UnsafeReason = Get-KindStop 'online' $frame.Path }
        if (-not $frame.Dir.Online) { $frame.Dir.Online = $frame.Path }
        $job.OnlineFolders += 1
        Add-SkippedEntry ([IO.Path]::GetFileName($frame.Path)) $frame.Path $script:OnlineFolderReason
        # Nothing in it is listed: no folder of covers or disc of a music album (Test-AlbumArtFolder, Get-MusicShare).
        $frame.Dir.Unlisted = 1
        return
    }
    try { $children = ([IO.DirectoryInfo]$frame.Path).GetFileSystemInfos() }
    catch {
        if (-not $top.UnsafeReason) { $top.UnsafeReason = "A subfolder could not be read: $($frame.Path)" }
        $job.UnreadableFolders += 1
        Add-SkippedEntry ([IO.Path]::GetFileName($frame.Path)) $frame.Path "Folder could not be read, so it was not compared: $($_.Exception.Message)"
        # A line of its own, like steps 2 and 3 write for a file; the path in quotes, so the testing zip codes it whole.
        Write-Log "Could not read the folder '$($frame.Path)': $($_.Exception.Message)"
        # Nothing in it is listed: no folder of covers or disc of a music album (Test-AlbumArtFolder, Get-MusicShare).
        $frame.Dir.Unlisted = 1
        return
    }
    $job.DirsScanned += 1
    # Is this folder the root of a Windows installation (the copy of a whole PC inside a backup) or of a boot or
    # recovery partition (a copy of one)? Then its own system folders and files are left out, as on C:\.
    $isInstallRoot = Test-InstallRootListing $frame.Path $children
    $installRoot = if ($isInstallRoot) { $frame.Path } else { $frame.Install }
    if ($isInstallRoot -and -not $script:InstallRoots.Contains($frame.Path)) { [void]$script:InstallRoots.Add($frame.Path) }
    $context = if ($installRoot) { New-SkipContext $frame.Path $isInstallRoot $installRoot } else { $script:PlainSkipContext }
    $kinds = Get-ListingKinds $frame.Path $children
    $frameSynced = $null
    $onlineHere = 0; $foldersHere = 0
    foreach ($child in $children) {
        if ($child -is [IO.DirectoryInfo]) { $foldersHere++ }
        # A folder you excluded: never listed, opened or measured. This folder was not fully compared, so it is never
        # removed as a duplicate nor taken for empty, and the item that holds it is never moved.
        if (($child -is [IO.DirectoryInfo]) -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($child.FullName)) {
            if (-not $frame.Dir.Excluded) { $frame.Dir.Excluded = $child.FullName }
            if (-not $top.UnsafeReason) { $top.UnsafeReason = "Holds $($child.FullName), which you excluded from the scan" }
            continue
        }
        $kind = if ($kinds.Count) { $kinds[$child.Name] } else { $null }
        if ($kind -eq 'link') {
            if (-not $top.UnsafeReason) { $top.UnsafeReason = "Contains a link or junction: $($child.FullName)" }
            # Not followed: what is behind it was never compared, so this folder is never removed as a duplicate.
            if (-not $frame.Dir.Links) { $frame.Dir.Links = $child.FullName }
            continue
        }
        if ($kind -eq 'online') {
            # Never opened, so never downloaded: not compared, so this folder is never removed as a duplicate, and the item
            # that holds it is never moved. An online-only folder is not listed either.
            if (-not $top.UnsafeReason) { $top.UnsafeReason = Get-KindStop 'online' $child.FullName }
            if (-not $frame.Dir.Online) { $frame.Dir.Online = $child.FullName }
            if ($child -is [IO.DirectoryInfo]) { $job.OnlineFolders += 1; Add-SkippedEntry $child.Name $child.FullName $script:OnlineFolderReason }
            else { $job.OnlineOnly += 1; $onlineHere++ }
            continue
        }
        if (Test-LeftOutName $child.Name) {
            # Never opened (Test-LeftOutName), nor anything inside it: not compared, so this folder is never removed as a
            # duplicate, and the item that holds it is never moved.
            if (-not $top.UnsafeReason) { $top.UnsafeReason = "Holds $(Get-LeftOutWhat $child.Name) (not compared): $($child.FullName)" }
            if (-not $frame.Dir.Trimmed) { $frame.Dir.Trimmed = $child.FullName }
            [void](Add-LeftOutEntry $child.FullName)
            continue
        }
        if ($kind -eq 'cloud') {
            # Read and compared like any other item. One that no known sync root holds becomes one.
            if ($null -eq $frameSynced) { $frameSynced = [bool](Get-SyncRootOf $frame.Path) }
            if (-not $frameSynced) { Add-ScanSyncRoot $child.FullName }
        }
        $isDirectory = $child -is [IO.DirectoryInfo]
        # Inside a Windows installation, hidden system files and folders are Windows' own: not scanned. Their size
        # counts, so the item that holds them moves with the size the move check finds.
        if ($installRoot -and ($child.Attributes -band [IO.FileAttributes]::Hidden) -and ($child.Attributes -band [IO.FileAttributes]::System)) {
            if ($isDirectory) {
                $measured = Measure-SkippedFolder $child.FullName
                $top.MoveSize += $measured.Bytes
                if ($measured.Problem -and -not $top.UnsafeReason) { $top.UnsafeReason = $measured.Problem }
            } else { $top.MoveSize += [long]$child.Length }
            continue
        }
        if ($isDirectory) {
            # What a scan leaves out (Get-ScanSkip) is not looked into, and the item that holds it is never moved.
            # A folder that only has a protected name (Unity's Editor\Windows) is scanned like any other.
            if (Get-ScanSkip $frame.Path $child.Name $true $context) {
                if (-not $top.UnsafeReason) { $top.UnsafeReason = "Contains a protected Windows folder: $($child.FullName)" }
                continue
            }
            if ($script:OrganizerFolder -and $child.FullName.Equals($script:OrganizerFolder, [StringComparison]::OrdinalIgnoreCase)) { continue }
            # A folder chosen on its own inside a chosen Windows installation is scanned as a chosen folder of its own.
            if ($script:NestedRoots.Contains($child.FullName)) { continue }
            if (Test-DotName $child.Name) {
                # Not looked into. A folder that holds one is never removed as a duplicate (it was not fully
                # compared), and on the Windows drive the item that holds one is never moved either. Its size counts
                # (step 10): the move check compares the whole folder's size, dot folders included.
                Add-DotItem $child $frame.Dir
                $measured = Measure-SkippedFolder $child.FullName
                $top.MoveSize += $measured.Bytes
                if ($measured.Problem -and -not $top.UnsafeReason) { $top.UnsafeReason = $measured.Problem }
                if ((Test-SystemDotFolder $child.FullName $child.Name) -and -not $top.UnsafeReason) { $top.UnsafeReason = "Holds a dot folder that was not scanned: $($child.FullName)" }
                continue
            }
            $insideProtected = $false
            foreach ($root in $job.LocalRoots) { if (Test-Under $child.FullName $root) { $insideProtected = $true; break } }
            if ($insideProtected) { continue }
            if ($child.Name -like '*_Data') { $top.Stats.DataDir = $true }
            if ($child.Name -eq 'Engine') { $top.Stats.EngineDir = $true }
            $record = [DirRec]::new()
            $record.Path = $child.FullName; $record.Name = $child.Name; $record.Parent = $frame.Dir.Path
            $record.Depth = $frame.Dir.Depth + 1; $record.TopId = $top.Id; $record.Volume = $frame.Dir.Volume
            $script:Dirs[$child.FullName] = $record
            [void]$frame.Dir.Subdirs.Add($child.FullName)
            $job.Stack.Push(@{ Path = $child.FullName; Top = $top; Dir = $record; Install = $installRoot })
        } elseif ($installRoot -and (Get-ScanSkip $frame.Path $child.Name $false $context)) {
            # A registry file of a user profile, or a system file of a copied Windows: not scanned, its size counts.
            $top.MoveSize += [long]$child.Length
        } elseif (Test-DotName $child.Name) {
            $top.MoveSize += [long]$child.Length
            Add-DotItem $child $frame.Dir
        } else {
            Add-ScannedFile $child $top $frame.Dir $top.RootLength
        }
    }
    if ($onlineHere) { Add-SkippedEntry $frame.Dir.Name $frame.Path (Get-OnlineFilesReason $onlineHere) }
    # Every folder found here that was not listed above, whatever left it out (a link, an online-only or dot folder...).
    $frame.Dir.Unlisted = $foldersHere - $frame.Dir.Subdirs.Count
}

function Register-FileHash($File) {
    $job = $script:Job
    $count = 0
    [void]$job.HashCount.TryGetValue($File.Hash, [ref]$count)
    $job.HashCount[$File.Hash] = $count + 1
    # Duplicate files counted one by one as step 3 finds them, by each file's own type: the scan progress card
    # shows these while a scan runs. The duplicates list and the scan report count rows (Get-DupTotalsByCategory).
    if ($count -ge 1) { $job.CatDups[$File.Category] += 1; $job.CatDupBytes[$File.Category] += $File.Size }
}

# Steps 2 and 3 read their files in path order: drive by drive, folder by folder. Several drive letters can
# share one hard disk, and a mixed order makes it seek back and forth between them. No position in these
# lists is saved: a continued scan builds them again, and what was read before comes from the hash cache.
function Get-SortedByPath($Files) {
    [object[]]$items = $Files.ToArray()
    $keys = New-Object 'string[]' $items.Length
    for ($i = 0; $i -lt $items.Length; $i++) { $keys[$i] = $items[$i].Path }
    # Every argument typed, so this is Sort(Array, Array, IComparer), which moves $items along with $keys.
    # Untyped, PowerShell sorts a converted copy of $items and the list keeps its old order.
    [Array]::Sort([Array]$keys, [Array]$items, [Collections.IComparer][StringComparer]::OrdinalIgnoreCase)
    $sorted = New-Object 'System.Collections.Generic.List[object]' ($items.Length)
    $sorted.AddRange($items)
    return ,$sorted
}

# Step 2: a quick hash of the start and end of every file that shares its size with another file.
function Start-PartialPhase {
    $job = $script:Job
    Set-ExcludedTopBlocks
    $queue = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $job.SizeMap.GetEnumerator()) {
        if ($entry.Value.Count -ge 2) { foreach ($file in $entry.Value) { [void]$queue.Add($file) } }
    }
    $job.PartialQueue = Get-SortedByPath $queue
    $job.PartialIndex = 0
    $job.Phase = 'partial'
    $job.StepStart['partial'] = Get-ScanElapsed
    # Keep the finished file list, so a restart during steps 2-3 does not repeat step 1.
    if (-not $job.StepOneSaved) { Save-ScanState $true; $job.StepOneSaved = $true }
    Write-Log "Found $($job.FilesFound) files in $($job.DirsScanned) folders; $($queue.Count) share a size with another file."
}

function Invoke-PartialStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:Job
    $small = 2 * [long]$Settings.PartialHashBytes
    while ($Watch.ElapsedMilliseconds -lt $Milliseconds) {
        if ($job.PartialIndex -ge $job.PartialQueue.Count) {
            Write-Log ('Step 2, quick check, done in {0:N1} s: {1:N0} files share a size with another file; {2:N0} known from the hash cache, {3:N0} read ({4}), {5:N0} could not be read.' -f ((Get-ScanElapsed) - $job.StepStart['partial']), $job.PartialQueue.Count, $job.CacheHits, $job.PartialRead, (Format-Bytes $job.PartialBytes), $job.PartialFailed)
            Start-FullPhase
            return
        }
        $file = $job.PartialQueue[$job.PartialIndex]
        $job.PartialIndex += 1
        $job.CurrentPath = $file.Path
        $cached = $script:HashCache[$file.Path]
        if ($cached -and $cached[1] -eq [string]$file.Size -and $cached[2] -eq [string]$file.Ticks -and $cached[3]) {
            $file.Partial = $cached[3]
            if ($cached[4]) { $file.Hash = $cached[4]; Register-FileHash $file }
            $job.CacheHits += 1
            continue
        }
        try {
            if ($file.Size -le $small) {
                $file.Hash = Get-WholeFileHash $file.Path
                $file.Partial = $file.Hash
                Register-FileHash $file
            } else {
                $file.Partial = Get-PartialHash $file.Path $job.Buffer
            }
            Set-CacheEntry $file
            $job.PartialRead += 1
            $job.PartialBytes += [Math]::Min($file.Size, $small)
        } catch {
            # Made online-only since step 1: left unread on purpose (nothing is downloaded), so no "Could not read" line.
            if ([string]$_.Exception.Message -ceq 'online-only') { $job.OnlineOnly += 1; Add-SkippedEntry $file.Name $file.Path $script:OnlineFileReason; continue }
            $job.HashFailed += 1
            $job.PartialFailed += 1
            Write-Log "Could not read '$($file.Path)': $($_.Exception.Message)"
            Add-SkippedEntry $file.Name $file.Path "File could not be read, so it was not compared: $($_.Exception.Message)"
        }
    }
}

# Step 3, the byte-for-byte check: a full SHA-256 only for files whose size and partial hash both match
# another file. Files of the same size whose first and last bytes match can still differ in the middle.
function Start-FullPhase {
    $job = $script:Job
    $small = 2 * [long]$Settings.PartialHashBytes
    $groups = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    foreach ($file in $job.PartialQueue) {
        if (-not $file.Partial) { continue }
        $key = '{0}|{1}' -f $file.Size, $file.Partial
        $list = $groups[$key]
        if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $groups[$key] = $list }
        [void]$list.Add($file)
    }
    $queue = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $groups.GetEnumerator()) {
        if ($entry.Value.Count -lt 2) { continue }
        foreach ($file in $entry.Value) {
            # Files up to $small were read whole in step 2; a bigger one with a hash has it from the hash cache.
            if ($file.Hash) { if ($file.Size -gt $small) { $job.FullKnown += 1 } }
            else { [void]$queue.Add($file); $job.HashTotal += $file.Size }
        }
    }
    $job.HashQueue = Get-SortedByPath $queue
    $job.HashIndex = 0
    $job.Phase = 'hash'
    $job.StepStart['hash'] = Get-ScanElapsed
}

function Invoke-HashStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:Job
    while ($Watch.ElapsedMilliseconds -lt $Milliseconds) {
        if (-not $job.Current) {
            if ($job.HashIndex -ge $job.HashQueue.Count) {
                Write-Log ('Step 3, byte-for-byte check (SHA-256), done in {0:N1} s: {1:N0} possible duplicates read in full ({2}), {3:N0} could not be read; {4:N0} more were already known from the hash cache.' -f ((Get-ScanElapsed) - $job.StepStart['hash']), $job.FullRead, (Format-Bytes $job.FullBytes), $job.FullFailed, $job.FullKnown)
                Save-HashCache -Final
                $job.Phase = 'folders'
                $job.StepStart['folders'] = Get-ScanElapsed
                return
            }
            $file = $job.HashQueue[$job.HashIndex]
            $job.HashIndex += 1
            $job.CurrentPath = $file.Path
            try {
                $job.Current = @{ File = $file; Stream = (Open-ReadStream $file.Path); Sha = [Security.Cryptography.SHA256]::Create(); Read = [long]0 }
            } catch {
                $job.HashDone += $file.Size
                if ([string]$_.Exception.Message -ceq 'online-only') { $job.OnlineOnly += 1; Add-SkippedEntry $file.Name $file.Path $script:OnlineFileReason; continue }
                $job.HashFailed += 1
                $job.FullFailed += 1
                Write-Log "Could not read '$($file.Path)': $($_.Exception.Message)"
                Add-SkippedEntry $file.Name $file.Path "File could not be read, so it was not compared: $($_.Exception.Message)"
                continue
            }
        }
        $current = $job.Current
        try {
            $read = $current.Stream.Read($job.Buffer, 0, $job.Buffer.Length)
            if ($read -gt 0) {
                [void]$current.Sha.TransformBlock($job.Buffer, 0, $read, $null, 0)
                $current.Read += $read
                $job.HashDone += $read
            } else {
                [void]$current.Sha.TransformFinalBlock($job.Buffer, 0, 0)
                $current.File.Hash = ([BitConverter]::ToString($current.Sha.Hash)).Replace('-', '')
                $job.FullRead += 1
                $job.FullBytes += $current.Read
                Close-HashStream
                Register-FileHash $current.File
                Set-CacheEntry $current.File
            }
        } catch {
            $job.HashFailed += 1
            $job.FullFailed += 1
            $job.HashDone += [Math]::Max([long]0, $current.File.Size - $current.Read)
            Write-Log "Could not hash '$($current.File.Path)': $($_.Exception.Message)"
            Add-SkippedEntry $current.File.Name $current.File.Path "File could not be read, so it was not compared: $($_.Exception.Message)"
            Close-HashStream
        }
    }
}

