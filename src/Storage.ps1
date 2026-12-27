# ---------------------------------------------------------------- file helpers

function Get-Category([string]$Name) {
    $extension = [IO.Path]::GetExtension($Name).ToLowerInvariant()
    if ($extension -eq '.zip') { $zipCategory = Get-ZipNameCategory $Name; if ($zipCategory) { return $zipCategory } }
    if ($script:ExtensionCategory.ContainsKey($extension)) { return $script:ExtensionCategory[$extension] }
    return 'Other'
}

# ---------------------------------------------------------------- zipped books (step 22)
# A zipped book is sorted like the book it holds. Rule 1, by name: Name.fb2.zip (a Books or Documents extension
# before .zip) is a book or a document. Rule 2, by a look inside (Get-ZipContentCategory): a loose .zip whose name
# says nothing is opened for its file list only (nothing is unpacked, no name from inside is kept), and it is a book
# when every file in it is a book file, a document when it holds one document. Only these two categories count.
$script:ZipLookMaxBytes = [long]300MB
$script:ZipLookMaxEntries = 50
$script:ZipLookReads = 0
$script:ZipLookJunk = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($zipJunk in @('Thumbs.db', '.DS_Store', 'desktop.ini')) { [void]$script:ZipLookJunk.Add($zipJunk) }

function Get-ZipNameCategory([string]$Name) {
    if (-not $Name.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { return $null }
    $inner = $Name.Substring(0, $Name.Length - 4)
    $dot = $inner.LastIndexOf('.')
    if ($dot -lt 0) { return $null }
    $category = $script:ExtensionCategory[$inner.Substring($dot).ToLowerInvariant()]
    if ($category -eq 'Books' -or $category -eq 'Documents') { return $category }
    return $null
}

$script:ZipInnerMaxBytes = [long]32MB
$script:ZipHashReads = 0

# The real files of an open zip (folders, __MACOSX and the usual junk files left out), or $null when it holds more
# than ZipLookMaxEntries entries.
function Get-ZipRealEntries($Archive) {
    if ($Archive.Entries.Count -gt $script:ZipLookMaxEntries) { return $null }
    $real = New-Object 'System.Collections.Generic.List[object]'
    foreach ($entry in $Archive.Entries) {
        $name = [string]$entry.Name
        if (-not $name) { continue }
        $full = [string]$entry.FullName
        if ($full.StartsWith('__MACOSX/', [StringComparison]::OrdinalIgnoreCase) -or $script:ZipLookJunk.Contains($name)) { continue }
        [void]$real.Add($entry)
    }
    return , $real
}

# Books or Documents for a zip that holds only book files (any number) or one document, else $null: a corrupt,
# encrypted-list, empty or oversized zip, one with more than ZipLookMaxEntries entries, or one with anything else in
# it stays a plain file. Returns Category and Extensions (like '.fb2'), and, when the zip holds exactly one file,
# Single, InnerSize and InnerExt (step 22b: the copy of a book it can be). Never a name from inside the zip.
function Get-ZipContentCategory([string]$Path, [long]$Size) {
    if ($Size -gt $script:ZipLookMaxBytes -or $Size -lt 22) { return $null }
    # A file that is only online (a cloud placeholder) is not opened: that would download it.
    try { if ([int][IO.File]::GetAttributes($Path) -band (0x1000 -bor 0x40000 -bor 0x400000)) { return $null } } catch { return $null }
    $script:ZipLookReads += 1
    $stream = $null; $archive = $null
    try {
        Add-Type -AssemblyName System.IO.Compression
        $stream = Open-ReadStream $Path
        $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Read, $false)
        $real = Get-ZipRealEntries $archive
        if ($null -eq $real -or -not $real.Count) { return $null }
        $categories = New-Object 'System.Collections.Generic.List[string]'
        $extensions = New-Object 'System.Collections.Generic.List[string]'
        foreach ($entry in $real) {
            $name = [string]$entry.Name
            $dot = $name.LastIndexOf('.')
            $extension = if ($dot -ge 0) { $name.Substring($dot).ToLowerInvariant() } else { '' }
            $category = $script:ExtensionCategory[$extension]
            if (-not $category) { $category = 'Other' }
            [void]$categories.Add($category)
            if ($extension -and -not $extensions.Contains($extension)) { [void]$extensions.Add($extension) }
        }
        $result = $null
        if (@($categories | Where-Object { $_ -ne 'Books' }).Count -eq 0) { $result = 'Books' }
        elseif ($categories.Count -eq 1 -and $categories[0] -eq 'Documents') { $result = 'Documents' }
        if (-not $result) { return $null }
        $single = $real.Count -eq 1
        return [pscustomobject]@{
            Category = $result; Extensions = @($extensions)
            Single = $single; InnerSize = $(if ($single) { [long]$real[0].Length } else { [long]0 }); InnerExt = $(if ($single) { [string]$extensions[0] } else { '' })
        }
    } catch { return $null }
    finally {
        if ($archive) { $archive.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

# SHA-256 of the one file a zip holds, read as a stream (nothing is unpacked to disk): the identity of a zipped book
# (step 22b), the same value as the whole-file hash of an unzipped copy. Throws when the zip no longer holds exactly
# one file, or the file is bigger than ZipInnerMaxBytes: the callers leave such a copy alone.
function Get-ZipInnerHash([string]$Path) {
    $script:ZipHashReads += 1
    $stream = $null; $archive = $null; $inner = $null
    try {
        # An online-only file is never fetched just to be read.
        if ([int][IO.File]::GetAttributes($Path) -band (0x1000 -bor 0x40000 -bor 0x400000)) { throw 'the zip is online-only' }
        Add-Type -AssemblyName System.IO.Compression
        $stream = Open-ReadStream $Path
        $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Read, $false)
        $real = Get-ZipRealEntries $archive
        if ($null -eq $real -or $real.Count -ne 1) { throw 'the zip does not hold exactly one file' }
        if ([long]$real[0].Length -gt $script:ZipInnerMaxBytes) { throw 'the file inside the zip is too big to check' }
        $inner = $real[0].Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            $buffer = New-Object byte[] 81920
            [long]$total = 0
            while (($read = $inner.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $total += $read
                if ($total -gt $script:ZipInnerMaxBytes) { throw 'the file inside the zip is too big to check' }
                [void]$sha.TransformBlock($buffer, 0, $read, $null, 0)
            }
            [void]$sha.TransformFinalBlock($buffer, 0, 0)
            return ([BitConverter]::ToString($sha.Hash)).Replace('-', '')
        } finally { $sha.Dispose() }
    } finally {
        if ($inner) { $inner.Dispose() }
        if ($archive) { $archive.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

function Get-TextHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Read-Fully([IO.Stream]$Stream, [byte[]]$Buffer, [int]$Count) {
    $total = 0
    while ($total -lt $Count) {
        $read = $Stream.Read($Buffer, $total, $Count - $total)
        if ($read -le 0) { break }
        $total += $read
    }
    return $total
}

function Open-ReadStream([string]$Path) {
    return New-Object System.IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, 65536)
}

# Hash of the first and last PartialHashBytes of a file (only used for files bigger than twice that).
function Get-PartialHash([string]$Path, [byte[]]$Buffer) {
    $count = [int]$Settings.PartialHashBytes
    $stream = Open-ReadStream $Path
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $read = Read-Fully $stream $Buffer $count
        [void]$sha.TransformBlock($Buffer, 0, $read, $null, 0)
        [void]$stream.Seek(-$count, [IO.SeekOrigin]::End)
        $read = Read-Fully $stream $Buffer $count
        [void]$sha.TransformFinalBlock($Buffer, 0, $read)
        return ([BitConverter]::ToString($sha.Hash)).Replace('-', '')
    } finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-WholeFileHash([string]$Path) {
    $stream = Open-ReadStream $Path
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '') }
    finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-FolderSize([string]$Path) {
    [long]$total = 0
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        foreach ($child in ([IO.DirectoryInfo]$pending.Pop()).GetFileSystemInfos()) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Contains a link or junction: $($child.FullName)" }
            if ($child -is [IO.DirectoryInfo]) { $pending.Push($child.FullName) } else { $total += [long]$child.Length }
        }
    }
    return $total
}

# Every file in a folder (junk ignored) as "relative path" -> "size|modified ticks".
# Names starting with a dot are never scanned: in a folder to be removed they stop the removal; in the
# copy that stays ($IgnoreDotNames) they are left out, as in the scan.
function Get-LiveSnapshot([string]$Path, [bool]$IgnoreDotNames = $false) {
    $snapshot = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        foreach ($child in ([IO.DirectoryInfo]$pending.Pop()).GetFileSystemInfos()) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Contains a link or junction: $($child.FullName)" }
            if (Test-DotName $child.Name) {
                if ($IgnoreDotNames) { continue }
                throw "Holds a name starting with a dot, which is never scanned: $($child.FullName)"
            }
            if ($child -is [IO.DirectoryInfo]) {
                if (Test-ProtectedFolderName $child.Name) { throw "Contains a protected folder: $($child.FullName)" }
                $pending.Push($child.FullName)
            } elseif (-not $script:JunkSet.Contains($child.Name)) {
                $snapshot[$child.FullName.Substring($Path.Length + 1)] = '{0}|{1}' -f $child.Length, $child.LastWriteTimeUtc.Ticks
            }
        }
    }
    return ,$snapshot
}

function Test-SameSnapshot($Expected, $Actual) {
    if ($Expected.Count -ne $Actual.Count) { return $false }
    foreach ($entry in $Expected.GetEnumerator()) {
        $value = $null
        if (-not $Actual.TryGetValue($entry.Key, [ref]$value) -or $value -ne (Get-SnapshotStamp $entry.Value)) { return $false }
    }
    return $true
}

# "size|ticks" of a snapshot value (which may also carry the SHA-256), and the SHA-256 alone.
function Get-SnapshotStamp([string]$Value) {
    $second = $Value.IndexOf('|', $Value.IndexOf('|') + 1)
    if ($second -gt 0) { return $Value.Substring(0, $second) }
    return $Value
}
function Get-SnapshotHash([string]$Value) {
    $second = $Value.IndexOf('|', $Value.IndexOf('|') + 1)
    if ($second -gt 0) { return $Value.Substring($second + 1) }
    return $null
}

function Test-FileInUse([string]$Path) {
    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $stream.Dispose()
        return $false
    } catch [IO.IOException] {
        return $true
    } catch {
        throw "Cannot safely check whether '$Path' is in use: $($_.Exception.Message)"
    }
}

function Get-VolumeRoot([string]$Path) { return [IO.Path]::GetPathRoot((Normalize-Path $Path)) }

# Drive letter plus volume serial number (for example "F: 1A2B3C4D"), looked up once per drive.
$script:VolumeIds = @{}
function Get-VolumeId([string]$Path) {
    $root = [IO.Path]::GetPathRoot($Path)
    if (-not $root) { return '' }
    $id = $script:VolumeIds[$root]
    if ($null -eq $id) {
        $id = $root.TrimEnd('\')
        try {
            $disk = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $root.TrimEnd('\')) -ErrorAction Stop
            if ($disk -and $disk.VolumeSerialNumber) { $id = $id + ' ' + $disk.VolumeSerialNumber }
        } catch {}
        $script:VolumeIds[$root] = $id
    }
    return $id
}

# Where a path really is on disk: volume serial + file ID, and the real path with every junction, link,
# subst drive and mount point resolved. Two paths with the same ID are one and the same item.
# Why it could not be loaded is kept for the start-up warning (Test-PhysicalLookup).
$script:PhysicalLoadError = $null
try {
    Add-Type -LiteralPath (Join-Path $script:AppRoot 'csharp\OrganizerPhysical.cs')
} catch { $script:PhysicalLoadError = $_.Exception.Message }

function Get-PhysicalId([string]$Path) {
    # Step 17b: while the lookup is marked missing (Test-PhysicalLookup), it answers for no path, also when the type loaded
    # but could not look up the Windows folder: nothing is removed, parked in _to_delete or moved, and links are not
    # recognised, as the start-up warning says.
    if ($script:PhysicalLookupError) { return $null }
    $raw = $null
    try { $raw = [OrganizerPhysical]::Identify($Path) } catch { return $null }
    if (-not $raw) { return $null }
    $bar = $raw.IndexOf('|')
    return [pscustomobject]@{ Id = $raw.Substring(0, $bar); Real = $raw.Substring($bar + 1).TrimEnd('\') }
}

# Step 17: checked once when the organizer starts, with one real lookup of the Windows folder, because a type of that
# name can be there and still not work. Without the lookup nothing can be removed (where an item really is cannot be
# found), moves are refused (Assert-PhysicalLookup) and links are not recognised. $null when it works. Of a message from
# the C# compiler only its first line is kept (the file, the line and the error); the lines after it are the code.
function Test-PhysicalLookup {
    $script:PhysicalLookupError = $null
    if (Get-PhysicalId $env:SystemRoot) { return }
    $first = if ($script:PhysicalLoadError) { @($script:PhysicalLoadError -split '\r?\n' | Where-Object { $_.Trim() })[0] } else { $null }
    $script:PhysicalLookupError = if ($first) { ($first -replace '\s+', ' ').Trim() } else { "the Windows folder $($env:SystemRoot) could not be looked up" }
}
Test-PhysicalLookup

# The start-up warning when the lookup is missing: in the log, on the console, and on the page (PhysicalLookupError).
function Write-PhysicalLookupWarning {
    if (-not $script:PhysicalLookupError) { return }
    $text = "WARNING: Real-path lookup is not available ($($script:PhysicalLookupError)): nothing is removed or moved, and links are not recognised."
    Write-Log $text
    $bar = '!' * 100
    Write-Host ''
    Write-Host $bar -ForegroundColor Yellow
    Write-Host "!!  $text" -ForegroundColor Yellow
    Write-Host $bar -ForegroundColor Yellow
    Write-Host ''
}

# Moves are refused while the lookup is missing: a move on one drive would be taken for one to another drive, copied,
# and its original could not be removed.
function Assert-PhysicalLookup {
    if ($script:PhysicalLookupError) { throw "Real-path lookup is not available ($($script:PhysicalLookupError)), so nothing is moved. Restart the organizer; if this message stays, see the log file." }
}

# ALIAS: two paths that are the same item on disk (reached through a junction, a link, a subst drive or a
# mount point), or one that sits inside the other once links are resolved. Removing one would remove the
# other, so such a row is blocked. $null when every path is a separate item.
function Get-AliasReason([string[]]$Paths) {
    $ids = New-Object 'System.Collections.Generic.List[object]'
    foreach ($path in $Paths) { $id = Get-PhysicalId $path; if ($id) { [void]$ids.Add([pscustomobject]@{ Path = $path; Id = $id.Id; Real = $id.Real }) } }
    for ($i = 0; $i -lt $ids.Count; $i++) {
        for ($j = $i + 1; $j -lt $ids.Count; $j++) {
            $a = $ids[$i]; $b = $ids[$j]
            if ($a.Id -eq $b.Id) { return "ALIAS: '$($a.Path)' and '$($b.Path)' are the same item on disk ($($a.Real))" }
            if ($a.Real -and $b.Real) {
                if ($a.Real.StartsWith($b.Real + '\', [StringComparison]::OrdinalIgnoreCase)) { return "ALIAS: '$($a.Path)' is really inside '$($b.Path)' ($($a.Real))" }
                if ($b.Real.StartsWith($a.Real + '\', [StringComparison]::OrdinalIgnoreCase)) { return "ALIAS: '$($b.Path)' is really inside '$($a.Path)' ($($b.Real))" }
            }
        }
    }
    return $null
}

# True when the item can be opened for reading right now (a folder: listed; a file: opened).
function Test-Readable([string]$Path, [bool]$IsFolder) {
    try {
        if ($IsFolder) { $enumerator = [IO.Directory]::EnumerateFileSystemEntries($Path).GetEnumerator(); [void]$enumerator.MoveNext(); return $true }
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $stream.Dispose()
        return $true
    } catch { return $false }
}

function Get-FreeBytes([string]$Path) {
    $root = Get-VolumeRoot $Path
    try { return [long](New-Object System.IO.DriveInfo($root)).AvailableFreeSpace }
    catch { throw "Cannot determine free space for '$root': $($_.Exception.Message)" }
}

# Only fixed drives with an enabled Recycle Bin that is big enough qualify; anything else is left
# alone, because Windows would otherwise delete it permanently. The Recycle Bin must take the item on the drive
# of the path as given (where Windows' call goes) and on the drive where the item really is, through a junction,
# a link or a mount point (Get-PhysicalId). For a path with no link in it both are the same, and this is the
# plain check of that drive. When where it really is cannot be found, nothing goes.
function Get-RecycleBinEligibility([string]$Path, [long]$Size) {
    $here = Get-DriveBinEligibility $Path $Size
    if (-not $here.Eligible) { return $here }
    $id = Get-PhysicalId $Path
    if (-not $id -or -not $id.Real) { return [pscustomobject]@{ Eligible = $false; Reason = $(if ($script:PhysicalLookupError) { 'Real-path lookup is not available' } else { 'Where it really is on disk could not be found' }) } }
    # Windows gives the real path in full already; a whole drive comes as "X:" and gets its backslash back.
    $real = if ($id.Real -match '^[A-Za-z]:$') { $id.Real + '\' } else { $id.Real }
    if ($real.Equals((Normalize-Path $Path), [StringComparison]::OrdinalIgnoreCase)) { return $here }
    $there = Get-DriveBinEligibility $real $Size
    if (-not $there.Eligible) { return [pscustomobject]@{ Eligible = $false; Reason = "It is really at $real, through a link: $($there.Reason)" } }
    return $there
}

# The check for one drive: the drive (or mounted volume) the path is on, as written.
function Get-DriveBinEligibility([string]$Path, [long]$Size) {
    $volumeInfo = [pscustomobject]@{ Eligible = $false; Limit = $null; Reason = 'Recycle Bin capacity could not be determined' }
    try {
        $drive = New-Object System.IO.DriveInfo((Get-VolumeRoot $Path))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { return [pscustomobject]@{ Eligible = $false; Reason = 'Drive is not a fixed drive' } }
        if ($null -eq $script:RecycleVolumes) { $script:RecycleVolumes = @(Get-CimInstance -ClassName Win32_Volume -ErrorAction Stop) }
        $normalized = Normalize-Path $Path
        $volume = @($script:RecycleVolumes | Where-Object { $_.Name -and $_.Name -notlike '\\?\*' -and (Test-Under $normalized (Normalize-Path ([string]$_.Name))) } |
            Sort-Object { ([string]$_.Name).Length } -Descending | Select-Object -First 1)
        if ($volume.Count -eq 0 -or [int]$volume[0].DriveType -ne 3) { return [pscustomobject]@{ Eligible = $false; Reason = 'Drive is not a fixed drive' } }
        $volume = $volume[0]
        $cacheKey = [string]$volume.DeviceID
        if ($script:RecycleBinCache.ContainsKey($cacheKey)) {
            $volumeInfo = $script:RecycleBinCache[$cacheKey]
        } elseif ($volume.DeviceID -match '\{[0-9A-Fa-f-]{36}\}') {
            $settingsPath = "Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$($matches[0])"
            if (Test-Path -LiteralPath $settingsPath) {
                $binSettings = Get-ItemProperty -LiteralPath $settingsPath -ErrorAction Stop
                if ($null -ne $binSettings.NukeOnDelete -and [int]$binSettings.NukeOnDelete -eq 1) {
                    $volumeInfo = [pscustomobject]@{ Eligible = $false; Limit = $null; Reason = 'Recycle Bin is turned off for this drive' }
                } elseif ($null -ne $binSettings.MaxCapacity -and [long]$binSettings.MaxCapacity -gt 0) {
                    $volumeInfo = [pscustomobject]@{ Eligible = $true; Limit = ([long]$binSettings.MaxCapacity * 1MB); Reason = $null }
                }
            }
            $script:RecycleBinCache[$cacheKey] = $volumeInfo
        }
    } catch {
        return [pscustomobject]@{ Eligible = $false; Reason = 'Recycle Bin capacity could not be determined' }
    }
    if (-not $volumeInfo.Eligible) { return [pscustomobject]@{ Eligible = $false; Reason = $volumeInfo.Reason } }
    if ($Size -ge [long]$volumeInfo.Limit) { return [pscustomobject]@{ Eligible = $false; Reason = 'Item is larger than the Recycle Bin can hold' } }
    return [pscustomobject]@{ Eligible = $true; Reason = $null }
}

function Get-UniqueDestination([string]$Folder, [string]$Name, [System.Collections.Generic.HashSet[string]]$Reserved) {
    $target = Join-Path $Folder $Name
    $base = [IO.Path]::GetFileNameWithoutExtension($Name)
    $extension = [IO.Path]::GetExtension($Name)
    $index = 1
    while ((Test-Path -LiteralPath $target) -or $Reserved.Contains($target)) {
        $target = Join-Path $Folder ('{0} ({1}){2}' -f $base, $index, $extension)
        $index++
    }
    [void]$Reserved.Add($target)
    return $target
}

function Resolve-ExistingFolder([string]$Path, [string]$What) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw "$What is required." }
    try {
        $resolved = (Resolve-Path -LiteralPath $Path.Trim().Trim('"') -ErrorAction Stop).ProviderPath
        if (-not (Test-Path -LiteralPath $resolved -PathType Container)) { throw 'Not a folder.' }
        return (Normalize-Path $resolved)
    } catch {
        throw "$What does not exist or cannot be opened: $Path"
    }
}

function Resolve-SafeDestination([string]$Path, $Roots) {
    $resolved = Resolve-ExistingFolder $Path 'Destination folder'
    # Not by drive letter: the root of any Windows installation (C:\, an older Windows on another drive, a copied PC)
    # or boot or recovery partition.
    $kind = Get-InstallKind $resolved
    if ($kind -eq 'Boot') { throw "The root of a boot or recovery partition cannot be used as a destination: $resolved" }
    if ($kind) { throw "The root of a Windows installation cannot be used as a destination: $resolved" }
    if (Test-ProtectedName $resolved) { throw 'Protected Windows folders cannot be used.' }
    $system = Get-SystemPathReason $resolved $true
    if ($system) { throw "This folder cannot be used as a destination. $system" }
    # A boot or recovery partition is small, and Windows updates fail when it fills up: no folder in it takes sorted
    # files (in a Windows installation, only its root is refused).
    $above = [IO.Path]::GetDirectoryName($resolved)
    while ($above) {
        if ((Get-InstallKind $above) -eq 'Boot') { throw "A folder in a boot or recovery partition cannot be used as a destination: $resolved" }
        $above = [IO.Path]::GetDirectoryName($above)
    }
    # One that is on a partition through a junction or a subst drive (X:\Sorted, where X: is E:\OEM) is refused too.
    if (Find-BootPartition $resolved) { throw "A folder in a boot or recovery partition cannot be used as a destination: $resolved" }
    if ((Test-OrganizerPath $resolved) -or ($script:OrganizerFolder -and (Test-Under $resolved $script:OrganizerFolder))) {
        throw 'The organizer folder cannot be used as a destination.'
    }
    $root = Get-ProtectingRoot $resolved $Roots
    if ($root) { throw "Destination is inside a running program or installed app folder ($root)." }
    return $resolved
}

function Resolve-SafeScanRoot([string]$Path, $Roots) {
    $resolved = Resolve-ExistingFolder $Path 'Scan folder'
    # Any drive can be chosen, the Windows drive too; what belongs to Windows is left out by the scan itself.
    $system = Get-SystemPathReason $resolved $true
    if ($system) { throw "This folder is never scanned. $system" }
    $root = Get-ProtectingRoot $resolved $Roots
    if ($root) { throw "Scan folder is inside protected path '$root'." }
    return $resolved
}

function Get-BrowseState([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = $script:Desktop }
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Browse
    Clear-InstallRootCache
    $current = Resolve-ExistingFolder $Path 'Folder'
    if (Get-SystemPathReason $current $true) { throw 'Protected Windows folders cannot be browsed.' }
    $folders = New-Object 'System.Collections.Generic.List[object]'
    $listingError = $null
    $context = Get-SkipContext $current
    try {
        foreach ($entry in ([IO.DirectoryInfo]$current).GetDirectories()) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if (($entry.Attributes -band [IO.FileAttributes]::System) -and ($entry.Attributes -band [IO.FileAttributes]::Hidden)) { continue }
            # What a scan leaves out is not offered (the same rule as the scan, Get-ScanSkip).
            if (Get-ScanSkip $current $entry.Name $true $context) { continue }
            [void]$folders.Add([pscustomobject]@{ Name = $entry.Name; Path = $entry.FullName })
        }
    } catch {
        $listingError = $_.Exception.Message
    }
    # Every ready drive can be chosen. HoldsWindows, BootFiles (a boot or recovery partition): the page notes what a
    # scan of it leaves out.
    $drives = New-Object 'System.Collections.Generic.List[object]'
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $drive.IsReady) { continue }
            $kind = Get-InstallKind $drive.Name
            [void]$drives.Add([pscustomobject]@{ Root = $drive.Name; Label = $drive.VolumeLabel; Free = [long]$drive.AvailableFreeSpace; CanScan = $true; HoldsWindows = ($kind -eq 'Windows'); BootFiles = ($kind -eq 'Boot') })
        } catch {}
    }
    $parent = [IO.Directory]::GetParent($current)
    return [pscustomobject]@{
        CurrentPath  = $current
        Parent       = if ($parent) { Normalize-Path $parent.FullName } else { $null }
        CanChoose    = $true
        Folders      = @($folders.ToArray() | Sort-Object Name)
        Drives       = @($drives.ToArray())
        ListingError = $listingError
    }
}

# One folder level for the expandable tree in the page. Only folders inside the scanned folders.
function Get-FolderListing([string]$Path) {
    $folder = Resolve-ExistingFolder $Path 'Folder'
    $inside = $false
    foreach ($scanRoot in $script:ScanRoots) { if (Test-Under $folder $scanRoot) { $inside = $true; break } }
    if (-not $inside) { throw 'Only folders inside the scanned folders can be opened here.' }
    if (Get-SystemPathReason $folder $true) { throw 'Protected Windows folders cannot be opened.' }
    $dirs = New-Object 'System.Collections.Generic.List[object]'
    $files = New-Object 'System.Collections.Generic.List[object]'
    # Every entry is listed (no limit); the page shows them 500 at a time.
    foreach ($child in ([IO.DirectoryInfo]$folder).EnumerateFileSystemInfos()) {
        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($child -is [IO.DirectoryInfo]) {
            $dirRecord = $script:Dirs[$child.FullName]
            [void]$dirs.Add([pscustomobject]@{
                Name = $child.Name; Path = $child.FullName
                Size = if ($dirRecord) { [long]$dirRecord.Size } else { $null }
                Count = if ($dirRecord) { [int]$dirRecord.Count } else { $null }
            })
        } else {
            [void]$files.Add([pscustomobject]@{ Name = $child.Name; Path = $child.FullName; Size = [long]$child.Length; Category = Get-Category $child.Name })
        }
    }
    return [pscustomobject]@{ Path = $folder; Dirs = @($dirs.ToArray() | Sort-Object Name); Files = @($files.ToArray() | Sort-Object Name); Truncated = $false }
}

# ---------------------------------------------------------------- hash cache

function Read-HashCache {
    $cache = New-Object 'System.Collections.Generic.Dictionary[string,string[]]' ([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $script:HashCachePath) {
        try {
            foreach ($line in [IO.File]::ReadLines($script:HashCachePath)) {
                $parts = $line.Split("`t")
                if ($parts.Count -ge 5) { $cache[$parts[0]] = $parts }
            }
        } catch { Write-Log "Hash cache could not be read, starting fresh: $($_.Exception.Message)" }
    }
    return ,$cache
}

# Records a file's hashes in the in-memory cache as soon as they are known.
function Set-CacheEntry($File) {
    $script:HashCache[$File.Path] = [string[]]@($File.Path, [string]$File.Size, [string]$File.Ticks, [string]$File.Partial, [string]$File.Hash)
}

# Checkpoint (default): writes everything known so far, so an interrupted scan can continue.
# -Final: also drops entries for files inside the scanned folders that no longer exist.
function Save-HashCache([switch]$Final) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    if ($Final) {
        $prefixes = @($script:ScanRoots | ForEach-Object { if ($_.EndsWith('\')) { $_ } else { $_ + '\' } })
        foreach ($entry in $script:HashCache.GetEnumerator()) {
            $inside = $false
            foreach ($prefix in $prefixes) { if ($entry.Key.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { $inside = $true; break } }
            if (-not $inside) { [void]$lines.Add(($entry.Value -join "`t")) }
        }
        foreach ($file in $script:Files) {
            if ($file.Partial) { [void]$lines.Add((@($file.Path, $file.Size, $file.Ticks, $file.Partial, $file.Hash) -join "`t")) }
        }
    } else {
        foreach ($entry in $script:HashCache.Values) { [void]$lines.Add(($entry -join "`t")) }
    }
    # Write to a temporary file first, so a crash during the write never damages the saved cache.
    $temporary = $script:HashCachePath + '.tmp'
    try {
        [IO.File]::WriteAllLines($temporary, $lines, (New-Object System.Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $script:HashCachePath) { [IO.File]::Replace($temporary, $script:HashCachePath, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $script:HashCachePath) }
        if ($script:Job) { $script:Job.SavedAt = Get-Date; $script:Job.LastCheckpoint = Get-Date }
    } catch { Write-Log "Hash cache could not be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------- unfinished scans and sleep

$script:LastScanPath = Join-Path (Split-Path $script:HashCachePath) 'last-scan.json'

function Save-LastScan([bool]$Completed) {
    try {
        $record = [pscustomobject]@{ Roots = @($script:ScanRoots); Started = $script:ScanStarted; Completed = $Completed }
        [IO.File]::WriteAllText($script:LastScanPath, (ConvertTo-Json -InputObject $record -Compress), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Log "Could not record the scan state: $($_.Exception.Message)" }
}

# The last scan, if it did not finish (stopped, paused when closed, crash, restart).
function Get-UnfinishedScan {
    if ((Test-ScanRunning) -or $script:Scanned -or -not (Test-Path -LiteralPath $script:LastScanPath)) { return $null }
    try {
        $record = ConvertFrom-Json ([IO.File]::ReadAllText($script:LastScanPath))
        if ($record.Completed) { return $null }
        $summaryPath = Join-Path $script:ScanStatePath 'summary.json'
        $summary = if (Test-Path -LiteralPath $summaryPath) { ConvertFrom-Json ([IO.File]::ReadAllText($summaryPath)) } else { $null }
        # Progress saved by an older version is not continued (Start-ScanStateRestore): the page says so instead of
        # the count (which the testing zip still reports as it was saved).
        $older = [bool]($summary -and -not (Test-SavedFormat $summary))
        return [pscustomobject]@{
            Roots = @($record.Roots); Started = $record.Started; OlderVersion = $older
            SavedFiles = if ($summary) { [long]$summary.FilesFound } else { 0 }
            StepOneDone = [bool]($summary -and $summary.Complete)
            SavedAt = if ($summary) { $summary.SavedAt } else { $null }
        }
    } catch { return $null }
}

# ---------------------------------------------------------------- saved progress of step 1 (finding files)
# Step 1 can take a long time on big drives, so the list of files and folders found so far, plus the
# folders still to look through, is saved on Pause, Stop, server close, every few minutes, and when
# step 1 ends. "Continue unfinished scan" loads it and goes on from there instead of starting over.

$script:ScanStatePath = Join-Path (Split-Path $script:HashCachePath) 'scan-state'

function Remove-ScanState {
    foreach ($folder in @($script:ScanStatePath, ($script:ScanStatePath + '.tmp'))) {
        if (Test-Path -LiteralPath $folder) {
            try { Remove-Item -LiteralPath $folder -Recurse -Force } catch { Write-Log "Could not remove saved scan progress: $($_.Exception.Message)" }
        }
    }
}

function Get-ScanElapsed { return [double]$script:Job.ElapsedOffset + $script:Job.Watch.Elapsed.TotalSeconds }

# Seconds spent in each step so far (pauses not counted); a step that has not started is left out.
function Get-StepSeconds {
    $order = @('enumerate', 'partial', 'hash', 'folders', 'done')
    $now = Get-ScanElapsed
    $result = [ordered]@{}
    for ($i = 0; $i -lt 4; $i++) {
        $name = $order[$i]
        if (-not $script:Job.StepStart.ContainsKey($name)) { continue }
        $end = $now
        for ($j = $i + 1; $j -lt $order.Count; $j++) { if ($script:Job.StepStart.ContainsKey($order[$j])) { $end = $script:Job.StepStart[$order[$j]]; break } }
        $result[$name] = [int][Math]::Max([double]0, [double]($end - $script:Job.StepStart[$name]))
    }
    return [pscustomobject]$result
}

# The time of each step that has started, and the total: "1 Find files 00:00:42 · ... · total 00:01:47".
$script:StepLabels = [ordered]@{ enumerate = '1 Find files'; partial = '2 Same size → quick check'; hash = '3 Byte-for-byte check (SHA-256)'; folders = '4 Compare folders' }
function Format-StepTimes($Seconds, [double]$Total) {
    $parts = foreach ($step in $script:StepLabels.Keys) { if ($null -ne $Seconds.$step) { "$($script:StepLabels[$step]) $(Format-Hms $Seconds.$step)" } }
    return (@($parts) + @("total $(Format-Hms $Total)")) -join ' · '
}

function Save-ScanState([bool]$Complete) {
    $job = $script:Job
    if (-not $job) { return }
    $temporary = $script:ScanStatePath + '.tmp'
    $encoding = New-Object System.Text.UTF8Encoding($false)
    try {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $temporary)
        $writer = New-Object System.IO.StreamWriter((Join-Path $temporary 'files.tsv'), $false, $encoding)
        try {
            foreach ($file in $script:Files) { $writer.WriteLine($file.Path + "`t" + $file.Size + "`t" + $file.Ticks + "`t" + $file.Category + "`t" + $file.Dir + "`t" + $file.RootLength) }
        } finally { $writer.Dispose() }
        $writer = New-Object System.IO.StreamWriter((Join-Path $temporary 'dirs.tsv'), $false, $encoding)
        try {
            foreach ($record in $script:Dirs.Values) { $writer.WriteLine($record.Path + "`t" + $record.Parent + "`t" + $record.Name + "`t" + $record.Depth + "`t" + $record.TopId + "`t" + $record.Dots + "`t" + $record.Links) }
        } finally { $writer.Dispose() }
        Save-DotItems (Join-Path $temporary 'dots.tsv')
        $tops = foreach ($top in $script:Tops) {
            [pscustomobject]@{
                Id = $top.Id; Path = $top.Path; Name = $top.Name; IsDirectory = $top.IsDirectory; Size = $top.Size; MoveSize = $top.MoveSize
                FileCount = $top.FileCount; Root = $top.Root; RootLength = $top.RootLength; UnsafeReason = $top.UnsafeReason; Modified = $top.Modified; Stats = $top.Stats
            }
        }
        # Version 2: sizes and protection worked out by step 10 and step 13 (state saved before is not continued).
        $meta = [pscustomobject]@{
            Version = $script:SavedFormatVersion; Roots = @($job.Roots); Complete = $Complete; Started = $script:ScanStarted; StepStart = $job.StepStart
            InstallRoots = @($script:InstallRoots.ToArray())
            DuplicatesOnly = [bool]$script:ScanDuplicatesOnly; KeepInPlace = @($script:ScanKeepFolders)
            RootIndex = $job.RootIndex; NextTop = $job.NextTop; DirsScanned = $job.DirsScanned; FilesFound = $job.FilesFound; Elapsed = [int](Get-ScanElapsed)
            Stack = @($job.Stack | ForEach-Object { [pscustomobject]@{ Path = $_.Path; TopId = $_.Top.Id } })
            Tops = @($tops); Skipped = @($script:Skipped.ToArray())
        }
        [IO.File]::WriteAllText((Join-Path $temporary 'meta.json'), (ConvertTo-Json -InputObject $meta -Depth 6 -Compress), $encoding)
        $summary = [pscustomobject]@{ Version = $script:SavedFormatVersion; FilesFound = $job.FilesFound; Complete = $Complete; SavedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
        [IO.File]::WriteAllText((Join-Path $temporary 'summary.json'), (ConvertTo-Json -InputObject $summary -Compress), $encoding)
        if (Test-Path -LiteralPath $script:ScanStatePath) { Remove-Item -LiteralPath $script:ScanStatePath -Recurse -Force }
        Rename-Item -LiteralPath $temporary -NewName (Split-Path $script:ScanStatePath -Leaf)
        $job.SavedAt = Get-Date
        $job.LastCheckpoint = Get-Date
        Write-Log "Step 1 progress saved: $($job.FilesFound) files, $($job.Stack.Count) folders still to look through$(if ($Complete) { ' (step 1 finished)' })."
    } catch { Write-Log "Step 1 progress could not be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------- finished results kept on disk
# The results of the last finished scan are saved in Data\results and loaded when the server starts,
# so a restart does not mean scanning again. Bulk data is tab-separated (paths cannot hold tabs);
# only the small top-level list is JSON. On load, copies that no longer exist are left out.

$script:ResultsPath = Join-Path (Split-Path $script:HashCachePath) 'results'
# The version written into saved results and saved step 1 progress. Anything saved with a lower one (or none) is not
# loaded: its sizes and protection were worked out by older rules, so a new scan is needed.
$script:SavedFormatVersion = 2
function Test-SavedFormat($Meta) {
    return [bool]($Meta -and $Meta.PSObject.Properties['Version'] -and [int]$Meta.Version -ge $script:SavedFormatVersion)
}

function Save-DotItems([string]$Path) {
    $writer = New-Object System.IO.StreamWriter($Path, $false, (New-Object System.Text.UTF8Encoding($false)))
    try { foreach ($item in $script:DotItems) { $writer.WriteLine($item.Path + "`t" + [int][bool]$item.IsFolder + "`t" + $item.Size) } } finally { $writer.Dispose() }
}

function Read-DotItems([string]$Path) {
    $script:DotItems = New-Object 'System.Collections.Generic.List[object]'
    if (-not (Test-Path -LiteralPath $Path)) { return }
    foreach ($line in [IO.File]::ReadLines($Path)) {
        $p = $line.Split("`t")
        [void]$script:DotItems.Add([pscustomobject]@{
            Name = [IO.Path]::GetFileName($p[0]); Path = $p[0]; Location = [IO.Path]::GetDirectoryName($p[0]); IsFolder = $p[1] -eq '1'
            Size = $(if ($p.Length -gt 2 -and $p[2] -ne '') { [long]$p[2] } else { $null })
        })
    }
}

function Join-Tsv([object[]]$Values) {
    $parts = New-Object 'string[]' $Values.Length
    for ($i = 0; $i -lt $Values.Length; $i++) { $parts[$i] = ([string]$Values[$i]).Replace("`t", ' ').Replace("`r", ' ').Replace("`n", ' ') }
    return [string]::Join("`t", $parts)
}

function Remove-ScanResults {
    foreach ($folder in @($script:ResultsPath, ($script:ResultsPath + '.tmp'))) {
        if (Test-Path -LiteralPath $folder) { try { Remove-Item -LiteralPath $folder -Recurse -Force } catch { Write-Log "Could not remove saved results: $($_.Exception.Message)" } }
    }
}

function Save-ScanResults {
    $temporary = $script:ResultsPath + '.tmp'
    $encoding = New-Object System.Text.UTF8Encoding($false)
    try {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $temporary)
        $writers = @{}
        foreach ($name in 'groups', 'members', 'matches', 'differing', 'snapshots', 'onlyinother') { $writers[$name] = New-Object System.IO.StreamWriter((Join-Path $temporary "$name.tsv"), $false, $encoding) }
        try {
            foreach ($group in $script:DupGroups) {
                $writers.groups.WriteLine((Join-Tsv @($group.Id, $group.Kind, $group.Category, $group.Size, $group.FileCount, $group.Pct, [int][bool]$group.Full, $group.DifferingCount, $group.DifferingBytes, $group.Hash, $group.Fingerprint,
                    $group.Relation, $group.PctB, $group.OnlyInBCount, $group.OnlyInBBytes, $group.CountA, $group.MatchedCountA, [int][bool]$group.Tie, $group.Note,
                    $group.ParentId, $group.KeepReason, (@($group.Badges) -join ','), $group.Alias, $group.Freed, $group.ChildCount)))
                foreach ($member in $group.Members) {
                    $writers.members.WriteLine((Join-Tsv @($group.Id, $member.Path, $member.Name, $member.Location, $member.Category, $member.Size, $member.FileCount, $member.Modified, [int][bool]$member.Delete, [int][bool]$member.Locked, $member.Role, $member.Score, $member.Ticks,
                        $member.LockReason, [int][bool]$member.Keep, [int][bool]$member.Tie, $member.Note, [int][bool]$member.NamesDiffer, $member.FolderPct, $member.Volume,
                        $member.Tier, $member.FolderFiles, [int][bool]$member.Protected, $member.Unit, $member.UnitPath, $member.KeptIn)))
                    if ($member.Snapshot) { foreach ($entry in $member.Snapshot.GetEnumerator()) { $writers.snapshots.WriteLine($group.Id + "`t" + $member.Path + "`t" + $entry.Key + "`t" + $entry.Value) } }
                }
                if ($group.Matches) { foreach ($match in $group.Matches) { $writers.matches.WriteLine($group.Id + "`t" + $match.Path + "`t" + $match.Size + "`t" + $match.Ticks + "`t" + $match.Hash) } }
                foreach ($item in @($group.Differing)) { if ($item) { $writers.differing.WriteLine($group.Id + "`t" + $item.Path + "`t" + $item.Size) } }
                foreach ($item in @($group.OnlyInB)) { if ($item) { $writers.onlyinother.WriteLine($group.Id + "`t" + $item.Path + "`t" + $item.Size) } }
            }
        } finally { foreach ($writer in $writers.Values) { $writer.Dispose() } }
        Save-DotItems (Join-Path $temporary 'dots.tsv')
        $tops = foreach ($top in $script:Tops) {
            [pscustomobject]@{
                Id = $top.Id; Path = $top.Path; Name = $top.Name; IsDirectory = $top.IsDirectory; Size = $top.Size; MoveSize = $top.MoveSize
                FileCount = $top.FileCount; Root = $top.Root; RootLength = $top.RootLength; UnsafeReason = $top.UnsafeReason; Modified = $top.Modified; Class = $top.Class
            }
        }
        # Step 8: the role of each chosen folder and the group items (results saved before have neither).
        $groups = New-Object 'System.Collections.Generic.List[object]'
        foreach ($group in $script:GroupTops) {
            [void]$groups.Add([pscustomobject]@{
                Id = $group.Id; Kind = $group.Kind; Path = $group.Path; Name = $group.Name; IsDirectory = $true; Size = $group.Size; MoveSize = $group.MoveSize
                FileCount = $group.FileCount; Root = $group.Root; RootLength = $group.RootLength; UnsafeReason = $group.UnsafeReason; Modified = $group.Modified; Class = $group.Class
                Members = @($group.Members)
            })
        }
        # Version 2 (steps 10 and 13): MoveSize counts dot folders, and what belongs to Windows is left out wherever it is.
        # InstallRoots: the Windows installations this scan met.
        $meta = [pscustomobject]@{
            Version = $script:SavedFormatVersion; Saved = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Finished = $script:ScanFinished; ScanRoots = @($script:ScanRoots); ScanStarted = $script:ScanStarted; ScanReportPath = $script:ScanReportPath
            InstallRoots = @($script:InstallRoots.ToArray())
            Tops = @($tops); EmptyFolders = @($script:EmptyFolders); Skipped = @($script:Skipped.ToArray()); Units = @($script:AppUnits)
            Groups = $groups.ToArray(); Roots = $script:RootRoles.ToArray()
            # Step 11: the folders not to move when the scan started (its keeper choice used them), and a scan for duplicates only.
            KeepInPlace = @($script:ScanKeepFolders); DuplicatesOnly = [bool]$script:ScanDuplicatesOnly
        }
        [IO.File]::WriteAllText((Join-Path $temporary 'meta.json'), (ConvertTo-Json -InputObject $meta -Depth 8 -Compress), $encoding)
        if (Test-Path -LiteralPath $script:ResultsPath) { Remove-Item -LiteralPath $script:ResultsPath -Recurse -Force }
        Rename-Item -LiteralPath $temporary -NewName (Split-Path $script:ResultsPath -Leaf)
        Write-Log "Results saved, so a restart shows them again: $($script:DupGroups.Count) duplicate groups, $($script:Tops.Count) top-level items."
    } catch { Write-Log "Results could not be saved: $($_.Exception.Message)" }
}

function Import-ScanResults {
    $metaPath = Join-Path $script:ResultsPath 'meta.json'
    if (-not (Test-Path -LiteralPath $metaPath)) { return }
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $meta = ConvertFrom-Json ([IO.File]::ReadAllText($metaPath))
        # Results saved by an older version: their sizes and protection follow older rules. Never loaded silently:
        # the log and the page say why, and the files are left as they are.
        if (-not (Test-SavedFormat $meta)) {
            $version = if ($meta -and $meta.PSObject.Properties['Version']) { [string]$meta.Version } else { 'none' }
            $script:ResultsNote = "The saved results were saved by an older version of the organizer, so they are not shown; scan again."
            Write-Log "$($script:ResultsNote) (saved results version $version, this organizer needs $($script:SavedFormatVersion)): $($script:ResultsPath)"
            return
        }
        $script:ResultsNote = $null
        $read = { param($name) $file = Join-Path $script:ResultsPath "$name.tsv"; if (Test-Path -LiteralPath $file) { [IO.File]::ReadLines($file) } else { @() } }
        $groupById = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        $order = New-Object 'System.Collections.Generic.List[object]'
        foreach ($line in (& $read 'groups')) {
            $p = $line.Split("`t")
            # Results saved before folder relations existed have 11 columns; the rest get their old meaning.
            $newer = $p.Length -ge 19
            $relation = if ($newer -and $p[11]) { $p[11] } elseif ($p[1] -eq 'contained') { $(if ([bool][int]$p[6]) { 'INSIDE' } else { 'OVERLAP' }) } else { 'IDENTICAL' }
            $group = [pscustomobject]@{
                Id = $p[0]; Kind = $p[1]; Relation = $relation; Created = 0; Fingerprint = $(if ($p[10]) { $p[10] } else { $null }); Hash = $(if ($p[9]) { $p[9] } else { $null })
                Category = $p[2]; Size = [long]$p[3]; FileCount = [int]$p[4]; Members = (New-Object 'System.Collections.Generic.List[object]'); Pct = [int]$p[5]; Full = [bool][int]$p[6]
                Differing = (New-Object 'System.Collections.Generic.List[object]'); DifferingCount = [int]$p[7]; DifferingBytes = [long]$p[8]
                Matches = $(if ($p[1] -eq 'contained') { New-Object 'System.Collections.Generic.List[object]' } else { $null })
                PctB = $(if ($newer) { [int]$p[12] } else { 0 }); OnlyInB = (New-Object 'System.Collections.Generic.List[object]')
                OnlyInBCount = $(if ($newer) { [int]$p[13] } else { 0 }); OnlyInBBytes = $(if ($newer) { [long]$p[14] } else { [long]0 })
                CountA = $(if ($newer) { [int]$p[15] } else { 0 }); MatchedCountA = $(if ($newer) { [int]$p[16] } else { 0 })
                Tie = $newer -and $p[17] -eq '1'; Note = $(if ($newer -and $p[18]) { $p[18] } else { $null })
                # Columns added with folder rows (results saved before have none of them).
                ParentId = $(if ($p.Length -ge 25) { $p[19] } else { '' }); Parent = $null
                KeepReason = $(if ($p.Length -ge 25 -and $p[20]) { $p[20] } else { $null })
                Badges = $(if ($p.Length -ge 25 -and $p[21]) { $p[21].Split(',') } else { @() })
                Alias = $(if ($p.Length -ge 25 -and $p[22]) { $p[22] } else { $null })
                Freed = $(if ($p.Length -ge 25 -and $p[23]) { [long]$p[23] } else { [long]0 })
                ChildCount = $(if ($p.Length -ge 25 -and $p[24]) { [int]$p[24] } else { 0 })
            }
            $groupById[$group.Id] = $group
            [void]$order.Add($group)
        }
        $memberByKey = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($line in (& $read 'members')) {
            $p = $line.Split("`t")
            $group = $groupById[$p[0]]; if (-not $group) { continue }
            $newer = $p.Length -ge 20
            $member = [pscustomobject]@{
                Path = $p[1]; Name = $p[2]; Location = $p[3]; Category = $p[4]; Size = [long]$p[5]; FileCount = [int]$p[6]; Modified = $p[7]
                Delete = [bool][int]$p[8]; Locked = [bool][int]$p[9]; Role = $p[10]; Score = $p[11]; Snapshot = $null; Ticks = $(if ($p[12]) { [long]$p[12] } else { $null })
                LockReason = $(if ($newer -and $p[13]) { $p[13] } elseif ([bool][int]$p[9] -and $p[10] -eq 'container') { 'keeps the files of the other folder, so it always stays' } else { $null })
                Keep = $(if ($newer) { $p[14] -eq '1' } else { $p[10] -eq 'container' -or ($p[10] -eq 'copy' -and -not [bool][int]$p[8]) })
                Tie = $newer -and $p[15] -eq '1'; Note = $(if ($newer -and $p[16]) { $p[16] } else { $null }); NamesDiffer = $newer -and $p[17] -eq '1'
                FolderPct = $(if ($newer -and $p[18] -ne '') { [int]$p[18] } else { $null }); Volume = $(if ($newer) { $p[19] } else { '' })
                Tier = $(if ($p.Length -ge 23) { $p[20] } else { '' }); FolderFiles = $(if ($p.Length -ge 23 -and $p[21] -ne '') { [int]$p[21] } else { $null })
                Protected = $p.Length -ge 23 -and $p[22] -eq '1'
                # The game, program or project it is or sits in (results saved before have none).
                Unit = $(if ($p.Length -ge 25) { $p[23] } else { '' }); UnitPath = $(if ($p.Length -ge 25) { $p[24] } else { '' })
                # The folder not to move it is in (step 11; results saved before have none).
                KeptIn = $(if ($p.Length -ge 26) { $p[25] } else { '' })
            }
            [void]$group.Members.Add($member)
            $memberByKey[$p[0] + '|' + $p[1]] = $member
        }
        foreach ($line in (& $read 'snapshots')) {
            $p = $line.Split("`t")
            $member = $memberByKey[$p[0] + '|' + $p[1]]; if (-not $member) { continue }
            if (-not $member.Snapshot) { $member.Snapshot = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase) }
            $member.Snapshot[$p[2]] = $p[3]
        }
        foreach ($line in (& $read 'matches')) {
            $p = $line.Split("`t")
            # Hashes were saved with matches only from folder rows on; without one the removal asks for a new scan.
            $group = $groupById[$p[0]]; if ($group -and $group.Matches) { [void]$group.Matches.Add([pscustomobject]@{ Path = $p[1]; Size = [long]$p[2]; Ticks = [long]$p[3]; Hash = $(if ($p.Length -ge 5 -and $p[4]) { $p[4] } else { $null }) }) }
        }
        foreach ($line in (& $read 'differing')) {
            $p = $line.Split("`t")
            $group = $groupById[$p[0]]; if ($group) { [void]$group.Differing.Add([pscustomobject]@{ Path = $p[1]; Size = [long]$p[2] }) }
        }
        foreach ($line in (& $read 'onlyinother')) {
            $p = $line.Split("`t")
            $group = $groupById[$p[0]]; if ($group) { [void]$group.OnlyInB.Add([pscustomobject]@{ Path = $p[1]; Size = [long]$p[2] }) }
        }
        Read-DotItems (Join-Path $script:ResultsPath 'dots.tsv')
        # Results saved before the 100% rule let the partly matching folder of an overlap be ticked by hand.
        foreach ($group in $order) {
            if ($group.Kind -ne 'contained' -or ($group.Relation -ne 'OVERLAP' -and $group.Full)) { continue }
            foreach ($member in $group.Members) {
                if ($member.Role -ne 'inside') { continue }
                $member.Delete = $false; $member.Tier = ''
                if (-not $member.Locked) { $member.Locked = $true; $member.LockReason = Get-PartialFolderReason $group.DifferingCount $group.CountA }
            }
            if (-not $group.KeepReason -or $group.KeepReason -eq 'nothing is removed automatically in an overlap') { $group.KeepReason = $script:OverlapKeepReason }
        }

        # Leave out copies removed or moved since the results were saved.
        $kept = New-Object 'System.Collections.Generic.List[object]'
        $gone = 0
        foreach ($group in $order) {
            $isFolder = $group.Kind -ne 'files'
            $present = @($group.Members | Where-Object { if ($isFolder) { [IO.Directory]::Exists($_.Path) } else { [IO.File]::Exists($_.Path) } })
            $gone += $group.Members.Count - $present.Count
            if ($present.Count -lt 2) { continue }
            if (Test-InOneUnit $present) { continue }
            if ($group.Kind -notin @('contained', 'pair') -and -not @($present | Where-Object { $_.Keep }).Count) {
                # The suggested keeper is gone: keep the first copy that was not suggested for removal.
                $next = @($present | Where-Object { -not $_.Delete }) + @($present)
                $next[0].Keep = $true; $next[0].Delete = $false
            }
            $group.Members = $present
            # Plain arrays: @() around a generic list fails in Windows PowerShell 5.1.
            $group.Differing = $group.Differing.ToArray()
            $group.OnlyInB = $group.OnlyInB.ToArray()
            [void]$kept.Add($group)
        }
        # A row whose folder row went away stands on its own; a folder pair with no file rows left goes away.
        $keptIds = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($group in $kept) { [void]$keptIds.Add($group.Id) }
        $children = @{}
        foreach ($group in $kept) {
            if ($group.ParentId -and -not $keptIds.Contains($group.ParentId)) { $group.ParentId = '' }
            if ($group.ParentId) { $children[$group.ParentId] = [int]$children[$group.ParentId] + 1 }
        }
        $kept = @($kept | Where-Object { $_.Kind -ne 'pair' -or [int]$children[$_.Id] -gt 0 })
        foreach ($group in $kept) { if ($group.Kind -eq 'pair' -or $group.ChildCount) { $group.ChildCount = [int]$children[$group.Id] } }
        $script:DupGroups = @($kept)

        $script:Tops = New-Object 'System.Collections.Generic.List[object]'
        $script:TopById = @{}
        foreach ($saved in @($meta.Tops)) {
            if (-not (Test-Path -LiteralPath ([string]$saved.Path))) { continue }
            $class = $saved.Class
            if ($class) { $class.Reasons = @($class.Reasons); $class.Choices = @($class.Choices) }
            $top = [pscustomobject]@{
                Id = [string]$saved.Id; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = [bool]$saved.IsDirectory
                Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
                RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = (New-TopStats); Class = $class; Modified = [string]$saved.Modified
            }
            [void]$script:Tops.Add($top)
            $script:TopById[$top.Id] = $top
        }
        $script:EmptyFolders = @(@($meta.EmptyFolders) | Where-Object { $_ -and [IO.Directory]::Exists([string]$_.Path) })
        $script:Skipped = New-Object 'System.Collections.Generic.List[object]'
        foreach ($item in @($meta.Skipped)) { if ($item) { [void]$script:Skipped.Add($item) } }
        # The games and programs found (results saved before have none).
        $script:AppUnits = if ($meta.PSObject.Properties['Units']) { @(@($meta.Units) | Where-Object { $_ -and [IO.Directory]::Exists([string]$_.Path) }) } else { @() }
        $script:InstallRoots = New-Object 'System.Collections.Generic.List[string]'
        foreach ($installRoot in @($meta.InstallRoots)) { if ($installRoot) { [void]$script:InstallRoots.Add([string]$installRoot) } }
        $script:ScanRoots = @($meta.ScanRoots | ForEach-Object { [string]$_ })
        $script:BootMounts = $null
        $script:ScanStarted = [string]$meta.ScanStarted
        # Results saved before the finish time was kept: they were saved right after the scan finished.
        $script:ScanFinished = if ($meta.PSObject.Properties['Finished'] -and $meta.Finished) { [string]$meta.Finished } else { [string]$meta.Saved }
        $script:ScanReportPath = if ($meta.ScanReportPath -and (Test-Path -LiteralPath ([string]$meta.ScanReportPath))) { [string]$meta.ScanReportPath } else { $null }
        # Step 11: the folders not to move when that scan started, and whether it was for duplicates only (results
        # saved before have neither).
        $script:ScanKeepFolders = @(if ($meta.PSObject.Properties['KeepInPlace']) { @($meta.KeepInPlace) | Where-Object { $_ } | ForEach-Object { [string]$_ } })
        $script:ScanDuplicatesOnly = [bool]($meta.PSObject.Properties['DuplicatesOnly'] -and $meta.DuplicatesOnly)
        # Step 8: the group items and the role of each chosen folder (results saved before have neither, so
        # every chosen folder is sorted item by item, as it was), then the roles you switched.
        $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'
        $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'
        if ($meta.PSObject.Properties['Groups']) {
            foreach ($saved in @($meta.Groups)) {
                if (-not $saved -or -not [IO.Directory]::Exists([string]$saved.Path)) { continue }
                $class = $saved.Class
                if ($class) { $class.Reasons = @($class.Reasons); $class.Choices = @($class.Choices) }
                $members = @(@($saved.Members) | ForEach-Object { [string]$_ } | Where-Object { $script:TopById.ContainsKey($_) })
                $group = [pscustomobject]@{
                    Id = [string]$saved.Id; Kind = [string]$saved.Kind; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = $true
                    Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
                    RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = (New-TopStats); Class = $class; Modified = [string]$saved.Modified
                    Members = [string[]]$members
                }
                [void]$script:GroupTops.Add($group)
                $script:TopById[$group.Id] = $group
            }
        }
        if ($meta.PSObject.Properties['Roots']) {
            foreach ($saved in @($meta.Roots)) {
                if (-not $saved) { continue }
                [void]$script:RootRoles.Add([pscustomobject]@{
                    Path = [string]$saved.Path; AutoRole = [string]$saved.AutoRole; Reason = [string]$saved.Reason; CanSwitch = [bool]$saved.CanSwitch
                    GroupId = $(if ($saved.GroupId -and $script:TopById.ContainsKey([string]$saved.GroupId)) { [string]$saved.GroupId } else { $null })
                    SetId = $(if ($saved.SetId -and $script:TopById.ContainsKey([string]$saved.SetId)) { [string]$saved.SetId } else { $null })
                })
            }
        }
        Read-RootRoles
        $script:ProtectedRoots = Get-ProtectedRoots
        foreach ($lockRoot in (Get-GuardRoots $script:ProtectedRoots)) { if ($lockRoot) { [void]$script:LockRootSet.Add(([string]$lockRoot).TrimEnd('\')) } }
        $script:UserFolders = Get-BroadFolders
        foreach ($category in $script:Categories) {
            if (-not $script:CategoryDestinations.ContainsKey($category)) { $script:CategoryDestinations[$category] = '' }
            $script:CategorySkipped[$category] = $false
        }
        $script:ScanId++
        $script:Scanned = $true
        Write-Log "Loaded the results saved $($meta.Saved): $($script:DupGroups.Count) duplicate groups, $($script:Tops.Count) top-level items; $gone copies no longer exist and were left out ($([int]$watch.Elapsed.TotalSeconds) s)."
    } catch {
        Write-Log "Saved results could not be loaded, so scan again: $($_.Exception.Message)"
        $script:DupGroups = @(); $script:Tops = New-Object 'System.Collections.Generic.List[object]'; $script:TopById = @{}; $script:EmptyFolders = @()
        $script:Skipped = New-Object 'System.Collections.Generic.List[object]'; $script:Scanned = $false
        $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'; $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'; $script:RoleOverrides = @{}
        $script:ScanKeepFolders = @(); $script:ScanDuplicatesOnly = $false
    }
}

# Loads the saved list of folders and top-level items, then opens the file list, which is read in
# time slices (phase 'restore') so the page stays responsive. Returns $false if there is nothing
# saved for these exact folders.
function Start-ScanStateRestore {
    $job = $script:Job
    $metaPath = Join-Path $script:ScanStatePath 'meta.json'
    if (-not (Test-Path -LiteralPath $metaPath)) { return $false }
    $meta = ConvertFrom-Json ([IO.File]::ReadAllText($metaPath))
    # Step 1 progress saved by an older version carries sizes and protection worked out by older rules: start again.
    if (-not (Test-SavedFormat $meta)) {
        Write-Log "Saved step 1 progress was saved by an older version of the organizer, so step 1 starts again: $($script:ScanStatePath)"
        return $false
    }
    $savedRoots = (@($meta.Roots) | Sort-Object) -join '|'
    $currentRoots = (@($job.Roots) | Sort-Object) -join '|'
    if (-not $savedRoots.Equals($currentRoots, [StringComparison]::OrdinalIgnoreCase)) { return $false }

    foreach ($saved in @($meta.Tops)) {
        $stats = New-TopStats
        foreach ($property in $saved.Stats.PSObject.Properties) {
            if ($property.Name -eq 'CategoryBytes') {
                foreach ($categoryEntry in $property.Value.PSObject.Properties) { $stats.CategoryBytes[$categoryEntry.Name] = [long]$categoryEntry.Value }
            } else { $stats[$property.Name] = $property.Value }
        }
        $top = [pscustomobject]@{
            Id = [string]$saved.Id; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = [bool]$saved.IsDirectory
            Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
            RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = $stats; Class = $null; Modified = [string]$saved.Modified
        }
        [void]$script:Tops.Add($top)
        $script:TopById[$top.Id] = $top
    }
    foreach ($line in [IO.File]::ReadLines((Join-Path $script:ScanStatePath 'dirs.tsv'))) {
        $parts = $line.Split("`t")
        $record = [DirRec]::new()
        $record.Path = $parts[0]; $record.Parent = if ($parts[1]) { $parts[1] } else { $null }
        $record.Name = $parts[2]; $record.Depth = [int]$parts[3]; $record.TopId = $parts[4]
        if ($parts.Length -gt 5 -and $parts[5]) { $record.Dots = $parts[5] }
        if ($parts.Length -gt 6 -and $parts[6]) { $record.Links = $parts[6] }
        $record.Volume = Get-VolumeId $record.Path
        $script:Dirs[$record.Path] = $record
    }
    Read-DotItems (Join-Path $script:ScanStatePath 'dots.tsv')
    foreach ($record in $script:Dirs.Values) {
        if ($record.Parent) { $parentRecord = $script:Dirs[$record.Parent]; if ($parentRecord) { [void]$parentRecord.Subdirs.Add($record.Path) } }
    }
    $frames = @($meta.Stack)
    for ($i = $frames.Count - 1; $i -ge 0; $i--) {
        $frameTop = $script:TopById[[string]$frames[$i].TopId]
        $frameDir = $script:Dirs[[string]$frames[$i].Path]
        if ($frameTop -and $frameDir) {
            $framePath = [string]$frames[$i].Path
            $job.Stack.Push(@{ Path = $framePath; Top = $frameTop; Dir = $frameDir; Install = (Get-InstallRootOf ([IO.Path]::GetDirectoryName($framePath))) })
        }
    }
    foreach ($installRoot in @($meta.InstallRoots)) { if ($installRoot -and -not $script:InstallRoots.Contains([string]$installRoot)) { [void]$script:InstallRoots.Add([string]$installRoot) } }
    foreach ($skippedItem in @($meta.Skipped)) { Add-SkippedEntry $skippedItem.Name $skippedItem.Path $skippedItem.Reason }
    $job.RootIndex = [int]$meta.RootIndex
    $job.NextTop = [int]$meta.NextTop
    $job.DirsScanned = [int]$meta.DirsScanned
    $job.ElapsedOffset = [double]$meta.Elapsed
    if ($meta.StepStart) { foreach ($stepEntry in $meta.StepStart.PSObject.Properties) { $job.StepStart[$stepEntry.Name] = [double]$stepEntry.Value } }
    $job.RestoreTotal = [long]$meta.FilesFound
    $job.RestoreComplete = [bool]$meta.Complete
    if ($meta.Started) { $script:ScanStarted = [string]$meta.Started }
    # A scan for duplicates only stays one when it is continued (step 11).
    if ($meta.PSObject.Properties['DuplicatesOnly'] -and [bool]$meta.DuplicatesOnly) { $script:ScanDuplicatesOnly = $true }
    # And keeps the folders not to move it started with, for its keeper choice.
    if ($meta.PSObject.Properties['KeepInPlace']) { $script:ScanKeepFolders = @(@($meta.KeepInPlace) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    $job.Reader = New-Object System.IO.StreamReader((Join-Path $script:ScanStatePath 'files.tsv'), [Text.Encoding]::UTF8)
    $job.Phase = 'restore'
    return $true
}

function Invoke-RestoreStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:Job
    while ($Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $line = $job.Reader.ReadLine()
        if ($null -eq $line) {
            $job.Reader.Dispose()
            $job.Reader = $null
            Write-Log "Continued scan: loaded $($job.FilesFound) files found earlier$(if ($job.RestoreComplete) { '; step 1 was already finished' } else { "; $($job.Stack.Count) folders still to look through" })."
            if ($job.RestoreComplete) { $job.StepOneSaved = $true; Start-PartialPhase } else { $job.Phase = 'enumerate' }
            return
        }
        $parts = $line.Split("`t")
        $file = [FileRec]::new()
        $file.Path = $parts[0]; $file.Size = [long]$parts[1]; $file.Ticks = [long]$parts[2]; $file.Category = $parts[3]
        $file.Dir = $parts[4]; $file.RootLength = [int]$parts[5]
        $file.Name = [IO.Path]::GetFileName($file.Path)
        $file.Extension = [IO.Path]::GetExtension($file.Path).ToLowerInvariant()
        [void]$script:Files.Add($file)
        $record = $script:Dirs[$file.Dir]
        if ($record) { [void]$record.Files.Add($file) }
        $job.FilesFound += 1
        $job.BytesFound += $file.Size
        $job.CatFiles[$file.Category] += 1
        $job.CatBytes[$file.Category] += $file.Size
        if ($file.Size -gt 0) {
            $list = $job.SizeMap[$file.Size]
            if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $job.SizeMap[$file.Size] = $list }
            [void]$list.Add($file)
        }
    }
    $job.CurrentPath = 'Loading the files found earlier…'
}

$script:PowerReady = $false
try {
    Add-Type -Namespace Organizer -Name Power -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
    $script:PowerReady = $true
} catch {}

# ES_CONTINUOUS | ES_SYSTEM_REQUIRED keeps the PC awake (the screen may still turn off); ES_CONTINUOUS alone clears it.
# It holds for the thread that asked (the server's one thread) and ends with the process, so a closed console window
# lets the PC sleep again too. Windows' call goes through ExecutionStateCall, which the tests stand in for.
$script:ExecutionStateCall = { param([uint32]$Flags) [void][Organizer.Power]::SetThreadExecutionState($Flags) }
function Set-KeepAwake([bool]$On) {
    if (-not $script:PowerReady) { return }
    $flags = if ($On) { [uint32]2147483649 } else { [uint32]2147483648 }
    try { & $script:ExecutionStateCall $flags } catch {}
}

# "Prevent sleep", the switch in the top bar: the PC is kept awake only while a scan, a move or a removal runs. Each
# run starts with the switch as KeepAwakeWhileScanning says (on by default), and the user may turn it off or on while
# the run goes on. A pause turns it off; Continue (or Retry after "drive too full") gives it back the position it had
# before the pause. When the run ends, stops or fails, it goes back to off. Nothing is kept between runs or starts, and
# a scan continued at the next start is a new run. The server loop calls Sync-PreventSleep between requests and slices
# of work, so every way a run can start, pause or end is seen there.
$script:PreventSleep = @{ Run = $null; On = $false; Resume = $false; Running = $false; Active = $false; Work = ''; Paused = $false }
function Sync-PreventSleep {
    $ps = $script:PreventSleep
    $run = $null; $work = ''; $running = $false
    if (Test-ScanRunning) { $run = $script:Job; $work = 'scan'; $running = -not $script:Job.Paused }
    elseif ($script:ApplyJob -and $script:ApplyJob.Phase -in @('moving', 'paused')) { $run = $script:ApplyJob; $work = 'move'; $running = $script:ApplyJob.Phase -eq 'moving' }
    elseif (Test-DedupeRunning) { $run = $script:DedupeJob; $work = 'removal'; $running = $true }
    if (-not [object]::ReferenceEquals($run, $ps.Run)) {
        $ps.Run = $run
        $ps.Resume = [bool]($run -and $Settings.KeepAwakeWhileScanning)
        $ps.On = [bool]($ps.Resume -and $running)
    } elseif ($running -ne $ps.Running) {
        if ($running) { $ps.On = $ps.Resume } else { $ps.Resume = $ps.On; $ps.On = $false }
    }
    $ps.Running = $running; $ps.Work = $work; $ps.Paused = [bool]($run -and -not $running)
    $want = [bool]($ps.On -and $running -and $script:PowerReady)
    if ($want -ne $ps.Active) { Set-KeepAwake $want; $ps.Active = $want }
}

# The switch, as /api/state, the status the page polls and run-info.json show it. OnContinue: what Continue gives back.
function Get-PreventSleepState {
    Sync-PreventSleep
    $ps = $script:PreventSleep
    return [pscustomobject]@{ On = [bool]$ps.On; Active = [bool]$ps.Active; Work = $ps.Work; Paused = [bool]$ps.Paused; OnContinue = [bool]($ps.Paused -and $ps.Resume)
        Auto = [bool]$Settings.KeepAwakeWhileScanning; Available = [bool]$script:PowerReady }
}

# The user's click: only while a scan, a move or a removal runs (not while it is paused); turning it off lets go at once.
function Set-PreventSleep([bool]$On) {
    Sync-PreventSleep
    $ps = $script:PreventSleep
    if (-not $script:PowerReady) { throw 'Windows did not let the organizer keep the PC awake on this computer.' }
    if (-not $ps.Running) { throw $(if ($ps.Paused) { "The $($ps.Work) is paused, so the PC may sleep. Continue it first." } else { 'Prevent sleep works while a scan, a move or a removal runs.' }) }
    if ($On -ne $ps.On) {
        $ps.On = $On
        Write-Log $(if ($On) { "Prevent sleep turned on by you: the PC stays awake while this $($ps.Work) runs." } else { "Prevent sleep turned off by you: the PC may go to sleep by itself during this $($ps.Work)." })
    }
    return Get-PreventSleepState
}

# When the server stops: the PC may sleep again (and would anyway once the process has ended).
function Stop-PreventSleep {
    $ps = $script:PreventSleep
    $ps.On = $false; $ps.Resume = $false; $ps.Active = $false
    Set-KeepAwake $false
}

# A removal from "Duplicates found so far" runs inside one request, so the server loop never sees it as a run. While the
# scan runs, the scan's switch covers it. While the scan is paused, the removal is the work that runs: the PC is kept
# awake for that request as the switch would be if the scan ran (so not when the user turned it off in this scan).
function Invoke-KeepingAwake([scriptblock]$Work) {
    Sync-PreventSleep
    $ps = $script:PreventSleep
    $hold = [bool]($ps.Paused -and $ps.Resume -and -not $ps.Active -and $script:PowerReady)
    if ($hold) { Set-KeepAwake $true }
    try { return (& $Work) } finally { if ($hold) { Set-KeepAwake $false } }
}

