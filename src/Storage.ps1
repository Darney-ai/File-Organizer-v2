# ---------------------------------------------------------------- file helpers

function Get-Category([string]$Name) {
    $extension = [IO.Path]::GetExtension($Name).ToLowerInvariant()
    if ($extension -eq '.zip') { $zipCategory = Get-ZipNameCategory $Name; if ($zipCategory) { return $zipCategory } }
    if ($script:ExtensionCategory.ContainsKey($extension)) { return $script:ExtensionCategory[$extension] }
    return 'Other'
}

# ---------------------------------------------------------------- zipped books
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
# Single, InnerSize and InnerExt (the copy of a book it can be). Never a name from inside the zip.
function Get-ZipContentCategory([string]$Path, [long]$Size) {
    if ($Size -gt $script:ZipLookMaxBytes -or $Size -lt 22) { return $null }
    # A file that is only online (a cloud placeholder) is not opened: that would download it.
    try { if ([int][IO.File]::GetAttributes($Path) -band $script:OnlineBits) { return $null } } catch { return $null }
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

# SHA-256 of the one file a zip holds, read as a stream (nothing is unpacked to disk): the identity of a zipped book,
# the same value as the whole-file hash of an unzipped copy. Throws when the zip no longer holds exactly
# one file, or the file is bigger than ZipInnerMaxBytes: the callers leave such a copy alone.
function Get-ZipInnerHash([string]$Path) {
    $script:ZipHashReads += 1
    $stream = $null; $archive = $null; $inner = $null
    try {
        # An online-only file is never fetched just to be read.
        if ([int][IO.File]::GetAttributes($Path) -band $script:OnlineBits) { throw 'the zip is online-only' }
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
            return Get-HashText $sha.Hash
        } finally { $sha.Dispose() }
    } finally {
        if ($inner) { $inner.Dispose() }
        if ($archive) { $archive.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

# A SHA-256 as text, written one way everywhere: 64 hexadecimal digits in capitals, as the scan saves them and copies
# are compared, or with -Lower in small letters (the organizer's instance name, the testing zip's copy check). The
# remover (Remover.ps1) keeps its own copy: it runs alone, when the organizer's other files may be gone.
function Get-HashText([byte[]]$Hash, [switch]$Lower) {
    $text = [BitConverter]::ToString($Hash).Replace('-', '')
    if ($Lower) { return $text.ToLowerInvariant() }
    return $text
}

# The SHA-256 of a text's UTF-8 bytes.
function Get-TextHash([string]$Text, [switch]$Lower) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return Get-HashText ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))) -Lower:$Lower }
    finally { $sha.Dispose() }
}

# The SHA-256 of a stream, read from where it stands to its end. The caller opens it as it must (Open-ReadStream for
# the copies it compares) and closes it.
function Get-StreamHash([IO.Stream]$Stream, [switch]$Lower) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return Get-HashText ($sha.ComputeHash($Stream)) -Lower:$Lower }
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

# The one way a file is opened to be read: steps 2 and 3, the zips, and the check again before a removal. A file that is
# online-only is never opened, as that would download it: its attributes are read right before the open, so a file the
# provider made online-only after step 1 (a kept copy too) is left alone. The caller gets 'online-only' and leaves the
# file unread on purpose.
function Open-ReadStream([string]$Path) {
    $attributes = Get-PathAttributes $Path
    if ($null -ne $attributes -and ($attributes -band $script:OnlineBits)) { throw 'online-only' }
    if ($null -ne $script:OpenedFiles) { [void]$script:OpenedFiles.Add($Path) }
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
        return Get-HashText $sha.Hash
    } finally { $sha.Dispose(); $stream.Dispose() }
}

function Get-WholeFileHash([string]$Path) {
    $stream = Open-ReadStream $Path
    try { return Get-StreamHash $stream }
    finally { $stream.Dispose() }
}

function Get-FolderSize([string]$Path) {
    # A name ending in a dot or a space, or one Windows reserves for a device, in the folder's path or anywhere inside
    # it (in a dot folder too, which the scan does not look into): the move check stops, so the item that holds one is
    # never moved. Listed, such a folder would list the folder or device Windows opens in its place.
    if (Test-LeftOutPath $Path) { throw "Its path holds $(Get-LeftOutWhat $Path) (not compared): $Path" }
    $measured = @{ Bytes = [long]0; Problem = $null }
    Measure-FolderTree $Path $measured
    if ($measured.Problem) { throw $measured.Problem }
    return $measured.Bytes
}

# The walk of the move check (Get-FolderSize) and of the size of a folder the scan does not look into
# (Measure-SkippedFolder), so that both stop at the same entries: the bytes of every file below $Path go to
# $Result.Bytes, and the first entry that stops a move to $Result.Problem. A folder that cannot be listed throws, with
# what was counted before it in $Result.Bytes.
function Measure-FolderTree([string]$Path, $Result) {
    [long]$total = 0
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    try {
        while ($pending.Count -gt 0) {
            $folder = $pending.Pop()
            $children = ([IO.DirectoryInfo]$folder).GetFileSystemInfos()
            $kinds = Get-ListingKinds $folder $children
            foreach ($child in $children) {
                # A folder you excluded from the scan: never read, and the move check stops (results saved before it was
                # known to block the item, too).
                if (($child -is [IO.DirectoryInfo]) -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($child.FullName)) { $Result.Problem = "Holds $($child.FullName), which you excluded from the scan"; return }
                # A link, a synced item or an online-only one: the move check stops (moving would follow, upload or
                # download it).
                if ($kinds.Count -and $kinds.ContainsKey($child.Name)) { $Result.Problem = Get-KindStop $kinds[$child.Name] $child.FullName; return }
                # A name ending in a dot or a space, or one Windows reserves for a device (Test-LeftOutName): never opened.
                if (Test-LeftOutName $child.Name) { $Result.Problem = "Holds $(Get-LeftOutWhat $child.Name) (not compared): $($child.FullName)"; return }
                if ($child -is [IO.DirectoryInfo]) { $pending.Push($child.FullName) } else { $total += [long]$child.Length }
            }
        }
    } finally { $Result.Bytes = $total }
}

# Every file in a folder (junk ignored) as "relative path" -> "size|modified ticks".
# Names starting with a dot, ending in a dot or a space, or reserved by Windows for a device, are never scanned: in a
# folder to be removed they stop the removal; in the copy that stays ($IgnoreDotNames) they are left out, as in the scan.
# A link stops both. A synced item or an online-only one stops a folder to be removed; in the copy that stays (which may
# be in a sync root), a synced item is read as the scan read it and an online-only one is left out, as the scan left it out:
# a kept file made online-only since the scan then makes the snapshot differ, and nothing is removed.
# The folder itself is read first: one made online-only since the scan is not listed (listing it would ask the provider
# for it), a link is not followed, and a synced folder is never one to be removed. Either way nothing is removed.
function Get-LiveSnapshot([string]$Path, [bool]$IgnoreDotNames = $false) {
    $own = Get-PathKind $Path
    if ($own -eq 'online') { throw "Online-only now (not stored on this PC), so it is not opened: $Path" }
    if ($own -eq 'link') { throw "Is a link or junction (not followed): $Path" }
    if ($own -eq 'cloud' -and -not $IgnoreDotNames) { throw "Kept in sync by a cloud provider: $Path" }
    $snapshot = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        $folder = $pending.Pop()
        $children = ([IO.DirectoryInfo]$folder).GetFileSystemInfos()
        $kinds = Get-ListingKinds $folder $children
        foreach ($child in $children) {
            if ($kinds.Count -and $kinds.ContainsKey($child.Name)) {
                $kind = $kinds[$child.Name]
                if (-not $IgnoreDotNames -or $kind -eq 'link') { throw (Get-KindStop $kind $child.FullName) }
                if ($kind -eq 'online') { continue }
            }
            if (Test-DotName $child.Name) {
                if ($IgnoreDotNames) { continue }
                throw "Holds a name starting with a dot, which is never scanned: $($child.FullName)"
            }
            # A name Windows would trim, or one it reserves for a device (Test-LeftOutName), is never opened, and the scan
            # left it out too.
            if (Test-LeftOutName $child.Name) {
                if ($IgnoreDotNames) { continue }
                throw "Holds $(Get-LeftOutWhat $child.Name) ($($child.FullName)), which is never opened: scan again"
            }
            # A folder you excluded from the scan is never read: left out of the copy that stays, as the scan left it out. A
            # folder to be removed never holds one (Get-SubtreeBlock); should it, nothing is removed.
            if (($child -is [IO.DirectoryInfo]) -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($child.FullName)) {
                if ($IgnoreDotNames) { continue }
                throw "Holds $($child.FullName), which you excluded from the scan, so it is not read"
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
    # An online-only file is not opened, not even to see whether it is in use.
    $attributes = Get-PathAttributes $Path
    if ($null -ne $attributes -and ($attributes -band $script:OnlineBits)) { throw "'$Path' is online-only (not stored on this PC), so it is not opened" }
    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $stream.Dispose()
        return $false
    } catch [IO.IOException] {
        return $true
    } catch {
        throw "Cannot safely check whether '$Path' is in use: $(Get-ErrorWords $_)"
    }
}

function Get-VolumeRoot([string]$Path) { return [IO.Path]::GetPathRoot((Normalize-Path $Path)) }

# What Windows says about one drive, asked once per drive and kept until the next scan starts, each fact the first time
# it is needed ($Need): Id, the drive letter plus the volume serial number ("F: 1A2B3C4D"; the letter alone when Windows does
# not say), and ClusterBytes, what one small file takes at least (4096 when it cannot be read). Keyed by the root as
# given. The list of every volume (Get-VolumeList) is the other thing asked of Windows about drives; Clear-VolumeFacts
# lets it go at each scan start.
$script:VolumeFacts = @{}
function Get-VolumeFacts([string]$Root, [string]$Need) {
    $facts = $script:VolumeFacts[$Root]
    if ($null -eq $facts) { $facts = [pscustomobject]@{ Root = $Root; Id = $null; ClusterBytes = $null }; $script:VolumeFacts[$Root] = $facts }
    $letter = $Root.TrimEnd('\')
    if ($Need -eq 'Id' -and $null -eq $facts.Id) {
        $id = $letter
        try {
            $disk = @(Invoke-WindowsQuery 'describe the drives' 'Win32_LogicalDisk' ("DeviceID='{0}'" -f $letter)) | Select-Object -First 1
            if ($disk -and $disk.VolumeSerialNumber) { $id = $id + ' ' + $disk.VolumeSerialNumber }
        } catch {}
        $facts.Id = $id
    }
    if ($Need -eq 'ClusterBytes' -and $null -eq $facts.ClusterBytes) {
        [long]$size = 4096
        try {
            $volume = @(Invoke-WindowsQuery 'describe the drives' 'Win32_Volume' ("DriveLetter='{0}'" -f $letter))
            if ($volume.Count -and [long]$volume[0].BlockSize -gt 0) { $size = [long]$volume[0].BlockSize }
        } catch {}
        $facts.ClusterBytes = $size
    }
    return $facts
}

# The serials known so far, for the testing data's coder ("F: 1A2B3C4D").
function Get-KnownVolumeIds { return @($script:VolumeFacts.Values | Where-Object { $_.Id } | ForEach-Object { [string]$_.Id }) }

# Every volume Windows lists (Win32_Volume: Name, DriveType, DeviceID), asked once and again after Clear-VolumeFacts.
# A failure is not kept: it throws, and the next call asks again.
function Get-VolumeList {
    if ($null -eq $script:RecycleVolumes) { $script:RecycleVolumes = @(Invoke-WindowsQuery 'describe the drives' 'Win32_Volume') }
    return $script:RecycleVolumes
}

# At each scan start: the volume list and each drive's facts are asked again (drives come and go between scans, and a USB
# stick back under the same letter may be another one).
function Clear-VolumeFacts { $script:RecycleVolumes = $null; $script:VolumeFacts = @{} }

# Drive letter plus volume serial number (for example "F: 1A2B3C4D"), looked up once per drive.
function Get-VolumeId([string]$Path) {
    $root = [IO.Path]::GetPathRoot($Path)
    if (-not $root) { return '' }
    return (Get-VolumeFacts $root 'Id').Id
}

# Where a path really is on disk: volume serial + file ID, and the real path with every junction, link,
# subst drive and mount point resolved. Two paths with the same ID are one and the same item.
# Why it could not be loaded is kept for the start-up warning (Test-PhysicalLookup). The raw message on purpose: the
# compiler's own lines, which Test-PhysicalLookup and Get-CodeBlockedText read themselves.
$script:PhysicalLoadError = $null
try {
    Add-Type -LiteralPath (Join-Path $script:AppRoot 'csharp\OrganizerPhysical.cs')
} catch { $script:PhysicalLoadError = $_.Exception.Message }

function Get-PhysicalId([string]$Path) {
    # While the lookup is marked missing (Test-PhysicalLookup), it answers for no path, also when the type loaded
    # but could not look up the Windows folder: nothing is removed, parked in _to_delete or moved, and links are not
    # recognised, as the start-up warning says.
    if ($script:PhysicalLookupError) { return $null }
    $raw = $null
    try { $raw = [OrganizerPhysical]::Identify($Path) } catch { return $null }
    if (-not $raw) { return $null }
    $bar = $raw.IndexOf('|')
    return [pscustomobject]@{ Id = $raw.Substring(0, $bar); Real = $raw.Substring($bar + 1).TrimEnd('\') }
}

# Checked once when the organizer starts, with one real lookup of the Windows folder, because a type of that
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
# When its C# could not be built, a second line says what may have blocked it.
function Write-PhysicalLookupWarning {
    if (-not $script:PhysicalLookupError) { return }
    $text = "WARNING: Real-path lookup is not available ($($script:PhysicalLookupError)): nothing is removed or moved, and links are not recognised."
    $cause = if ($script:PhysicalLoadError) { 'Windows did not let File Organizer build this helper code (csharp\OrganizerPhysical.cs). Smart App Control, an antivirus or a policy of this PC may block it.' }
    Write-Log $text
    if ($cause) { Write-Log $cause }
    $bar = '!' * 100
    Write-Host ''
    Write-Host $bar -ForegroundColor Yellow
    Write-Host "!!  $text" -ForegroundColor Yellow
    if ($cause) { Write-Host "!!  $cause" -ForegroundColor Yellow }
    Write-Host $bar -ForegroundColor Yellow
    Write-Host ''
}

# Moves are refused while the lookup is missing: a move on one drive would be taken for one to another drive, copied,
# and its original could not be removed.
function Assert-PhysicalLookup {
    if ($script:PhysicalLookupError) { throw "Real-path lookup is not available ($($script:PhysicalLookupError)), so nothing is moved. Restart the organizer; if this message stays, see the log file." }
}

# ---------------------------------------------------------------- cloud files (OneDrive and other sync providers)
# OneDrive, Dropbox, iCloud Drive, Box, Nextcloud and the other providers of the Windows Cloud Files API keep a folder,
# their sync root, in sync with the cloud. Every item in one carries a cloud reparse tag. The organizer reads and compares
# the files kept on this PC, never moves or removes a synced item (the provider would sync that to the cloud and to the
# user's other devices), and never opens an online-only file (Files On-Demand): opening it downloads it.
# An online-only item has one of these attributes: FILE_ATTRIBUTE_OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS.
$script:OnlineBits = 0x1000 -bor 0x40000 -bor 0x400000
# The attributes that make an item more than a plain file or folder: the online bits and FILE_ATTRIBUTE_REPARSE_POINT.
$script:KindBits = $script:OnlineBits -bor 0x400
# IO_REPARSE_TAG_CLOUD and its 15 numbered variants (0x9000101A ... 0x9000F01A): tag -band 0xFFFF0FFF = 0x9000001A. From
# strings: as plain literals these are negative Int32 numbers in PowerShell, and the mask would not compare.
$script:CloudTagMask = [uint32]'0xFFFF0FFF'
$script:CloudTag = [uint32]'0x9000001A'
# A tag that could not be read: such an item counts as a link, as every reparse point did before.
$script:NoTag = [uint32]'0xFFFFFFFF'
# Seams for the tests, $null here: AttributeReader gets (path, attributes as read) and returns the attributes to use;
# ReparseTagReader gets a folder and returns its name -> tag map; SingleTagReader gets a path and returns its tag.
$script:AttributeReader = $null
$script:ReparseTagReader = $null
$script:SingleTagReader = $null
# The tests list here the files Open-ReadStream opens, to show that an online-only one never is; $null otherwise.
$script:OpenedFiles = $null

# What an item is: 'online' (online-only: never opened, so never downloaded), 'cloud' (in a sync root and kept on this PC:
# read and compared, never moved or removed), 'link' (a junction, symbolic link, mount point or any other reparse point,
# or one whose tag could not be read: never followed, as before) or '' (a plain file or folder).
function Get-ItemKind([int]$Attributes, [uint32]$Tag) {
    if ($Attributes -band $script:OnlineBits) { return 'online' }
    if (-not ($Attributes -band 0x400)) { return '' }
    if (($Tag -band $script:CloudTagMask) -eq $script:CloudTag) { return 'cloud' }
    return 'link'
}

# The attributes of a listing entry, through the test seam.
function Get-EntryAttributes($Entry) {
    $attributes = [int]$Entry.Attributes
    if ($script:AttributeReader) { $attributes = [int](& $script:AttributeReader ([string]$Entry.FullName) $attributes) }
    return $attributes
}

# The attributes of a path, read now (no file is opened for this), or $null when they cannot be read.
function Get-PathAttributes([string]$Path) {
    try { $attributes = [int][IO.File]::GetAttributes($Path) } catch { return $null }
    if ($script:AttributeReader) { $attributes = [int](& $script:AttributeReader $Path $attributes) }
    return $attributes
}

# The reparse tags of a folder's entries (OrganizerPhysical.ReparseTags), or $null. Without the real-path lookup there are
# none, so every reparse point stays a link, as the start-up warning says.
function Get-ReparseTags([string]$Folder) {
    if ($script:ReparseTagReader) { $tags = & $script:ReparseTagReader $Folder }
    elseif ($script:PhysicalLookupError) { return $null }
    else { $tags = $null; try { $tags = [OrganizerPhysical]::ReparseTags($Folder) } catch {} }
    if ($null -eq $tags) { return $null }
    return ,$tags
}

function Get-ReparseTag([string]$Path) {
    if ($script:SingleTagReader) { return [uint32](& $script:SingleTagReader $Path) }
    if ($script:PhysicalLookupError) { return $script:NoTag }
    try { return [uint32][OrganizerPhysical]::ReparseTag($Path) } catch { return $script:NoTag }
}

# The kind of every entry of one listing that is not a plain file or folder, by name; the tags are read once, and only
# when an entry has a reparse point. A name that is not in it is a plain entry.
function Get-ListingKinds([string]$Folder, $Children) {
    $kinds = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $tags = $null; $tagsRead = $false
    foreach ($child in $Children) {
        $attributes = Get-EntryAttributes $child
        if (-not ($attributes -band $script:KindBits)) { continue }
        $tag = $script:NoTag
        if (-not ($attributes -band $script:OnlineBits)) {
            if (-not $tagsRead) { $tags = Get-ReparseTags $Folder; $tagsRead = $true }
            $found = [uint32]0
            if ($null -ne $tags -and $tags.TryGetValue([string]$child.Name, [ref]$found)) { $tag = $found }
        }
        $kinds[[string]$child.Name] = Get-ItemKind $attributes $tag
    }
    return ,$kinds
}

# The kind of one path, read now: for the checks right before something is moved or removed.
function Get-PathKind([string]$Path) {
    $attributes = Get-PathAttributes $Path
    if ($null -eq $attributes) { return '' }
    $tag = [uint32]0
    if (($attributes -band 0x400) -and -not ($attributes -band $script:OnlineBits)) { $tag = Get-ReparseTag $Path }
    return Get-ItemKind $attributes $tag
}

# Why a move, a size check or a folder about to be removed stops at an entry that is not a plain file or folder.
function Get-KindStop([string]$Kind, [string]$Path) {
    switch ($Kind) {
        'online' { return "Holds an online-only item (not stored on this PC, so not downloaded): $Path" }
        'cloud' { return "Holds an item a cloud provider keeps in sync: $Path" }
    }
    return "Contains a link or junction: $Path"
}

# The sync roots: every folder registered with Windows as a cloud provider's sync root (SyncRootManager, each user's
# root) and the OneDrive folders the environment names, as Path and Provider. The provider is the registry key's name up to
# its first '!' (OneDrive, Dropbox, iCloudDrive...). The rest of that name holds the user's SID and account ID: it is never
# kept, logged or saved, and neither is the SID that names each root. Throws when the registry cannot be read.
$script:SyncRoots = @()
$script:ScanSyncRoots = New-Object 'System.Collections.Generic.List[object]'
$script:SyncAncestorCache = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
# The tests stand in for the registry here: a script block that returns what Read-SyncRootKeys returns.
$script:SyncRootRegistry = $null

# Every sync root key of SyncRootManager: its name (Key) and the paths of its UserSyncRoots (Paths). Read only here, and
# never kept: Read-SyncRoots keeps the provider's name and the paths.
function Read-SyncRootKeys {
    $keys = New-Object 'System.Collections.Generic.List[object]'
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    try {
        $manager = $machine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager')
        if (-not $manager) { return @() }
        try {
            foreach ($keyName in $manager.GetSubKeyNames()) {
                $userRoots = $manager.OpenSubKey($keyName + '\UserSyncRoots')
                if (-not $userRoots) { continue }
                try { [void]$keys.Add([pscustomobject]@{ Key = $keyName; Paths = @($userRoots.GetValueNames() | ForEach-Object { [string]$userRoots.GetValue($_) }) }) }
                finally { $userRoots.Dispose() }
            }
        } finally { $manager.Dispose() }
    } finally { $machine.Dispose() }
    return @($keys.ToArray())
}

# The provider's name from a key's name, up to its first '!' (OneDrive, Dropbox, iCloudDrive...), or '' when that part does
# not look like one (it is never the SID or the account ID, which come after it).
function Get-SyncProviderName([string]$KeyName) {
    $prefix = $KeyName.Split('!')[0]
    if ($prefix -cmatch '^[A-Za-z][A-Za-z0-9 ._-]{0,39}$' -and $prefix -notmatch '^S-1-') { return $prefix }
    return ''
}

function Read-SyncRoots {
    $found = New-Object 'System.Collections.Generic.List[object]'
    $keys = if ($script:SyncRootRegistry) { @(& $script:SyncRootRegistry) } else { @(Read-SyncRootKeys) }
    foreach ($key in $keys) {
        $provider = Get-SyncProviderName ([string]$key.Key)
        foreach ($path in @($key.Paths)) { if ($path) { [void]$found.Add([pscustomobject]@{ Path = [string]$path; Provider = $provider }) } }
    }
    foreach ($name in 'OneDrive', 'OneDriveConsumer', 'OneDriveCommercial') {
        $path = [Environment]::GetEnvironmentVariable($name)
        if ($path) { [void]$found.Add([pscustomobject]@{ Path = $path; Provider = 'OneDrive' }) }
    }
    return @($found.ToArray())
}

# Reads the sync roots again, with those this scan found by their cloud tags (Add-ScanSyncRoot). When a scan starts
# ($Strict off), a registry that cannot be read leaves a WARNING and the cloud tags still lock what is synced; before
# anything is moved or removed ($Strict on), it refuses. Only the type of the error is said: its text could hold the key.
function Update-SyncRoots([bool]$Strict, [string]$When = 'when the scan started') {
    $read = @()
    try { $read = @(Read-SyncRoots) }
    catch {
        $what = "The cloud sync folders registered with Windows (OneDrive and other providers) could not be read ($($_.Exception.GetType().Name))"
        if ($Strict) {
            Write-Log "WARNING: $what, so nothing is moved or removed."
            throw "$what, so nothing is moved or removed. Try again; if this message stays, see the log file."
        }
        Write-Log "WARNING: $what $When. Synced items are still recognised by their cloud tags."
    }
    $roots = New-Object 'System.Collections.Generic.List[object]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($root in @($read) + @($script:ScanSyncRoots.ToArray())) {
        if (-not $root -or [string]::IsNullOrWhiteSpace([string]$root.Path)) { continue }
        try { $path = Normalize-Path ([string]$root.Path) } catch { continue }
        if ($seen.Add($path)) { [void]$roots.Add([pscustomobject]@{ Path = $path; Provider = [string]$root.Provider }) }
    }
    $script:SyncRoots = @($roots.ToArray())
    $script:SyncAncestorCache.Clear()
}

# Sync roots as saved with step 1's progress and with the results: the path and the provider's name, nothing else.
# $Roots is walked with foreach, never wrapped in @(): PowerShell 5.1 fails on @() of a List[object] ("Argument types do not match").
function Get-SavedSyncRoots($Roots) {
    $saved = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in $Roots) { if ($root -and $root.Path) { [void]$saved.Add([pscustomobject]@{ Path = [string]$root.Path; Provider = [string]$root.Provider }) } }
    return @($saved.ToArray())
}

function Restore-SyncRoots($Saved) {
    foreach ($root in $Saved) {
        if (-not $root -or -not $root.Path) { continue }
        [void]$script:ScanSyncRoots.Add([pscustomobject]@{ Path = [string]$root.Path; Provider = [string]$root.Provider })
    }
}

# A folder or file the scan found with a cloud tag that no known sync root holds: it is locked as one.
function Add-ScanSyncRoot([string]$Path) {
    if (Get-SyncRootOf $Path) { return }
    $root = [pscustomobject]@{ Path = $Path; Provider = '' }
    [void]$script:ScanSyncRoots.Add($root)
    $script:SyncRoots = @($script:SyncRoots) + @($root)
    Write-Log "Found an item a cloud provider keeps in sync outside the sync folders Windows lists: '$Path'. It is compared, never moved or removed."
}

# The sync root that holds $Path (normalized), or $null.
function Get-SyncRootOf([string]$Path) {
    foreach ($root in $script:SyncRoots) { if (Test-Under $Path $root.Path) { return $root } }
    return $null
}

function Format-SyncReason($Root, [string]$Relation) {
    $provider = [string]$Root.Provider
    $place = if ($provider) { "the $provider sync root" } else { 'a cloud sync root' }
    $who = if ($provider) { $provider } else { 'the cloud provider' }
    return "$Relation $place '$($Root.Path)': never moved or removed, because $who would sync the change to the cloud and to your other devices"
}

# Why an item must never be moved or removed because a cloud provider keeps it in sync, or $null: it is in a sync root,
# or (a folder) holds one. With $Fresh, read again on the disk too: the item, then every folder above it (a folder once
# per refresh of the roots), so a synced or online-only item counts even where no sync root is known.
function Get-SyncReason([string]$Path, [bool]$IsDirectory, [bool]$Fresh = $false) {
    $normalized = Normalize-Path $Path
    $root = Get-SyncRootOf $normalized
    if ($root) { return Format-SyncReason $root 'in' }
    if ($IsDirectory) { foreach ($root in $script:SyncRoots) { if (Test-Under $root.Path $normalized) { return Format-SyncReason $root 'holds' } } }
    if (-not $Fresh) { return $null }
    $kind = Get-PathKind $normalized
    if ($kind -eq 'online') { return 'online-only (not stored on this PC): never opened, moved or removed, so nothing is downloaded' }
    if ($kind -eq 'cloud') { return 'kept in sync by a cloud provider: never moved or removed, because the provider would sync the change to the cloud and to your other devices' }
    $current = [IO.Path]::GetDirectoryName($normalized)
    while ($current) {
        $above = $null
        if (-not $script:SyncAncestorCache.TryGetValue($current, [ref]$above)) { $above = Get-PathKind $current; $script:SyncAncestorCache[$current] = $above }
        if ($above -eq 'cloud' -or $above -eq 'online') { return "inside '$current', which a cloud provider keeps in sync: never moved or removed, because the provider would sync the change to the cloud and to your other devices" }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    return $null
}

# Under a copy whose kept copy is in a sync root, or is a folder that holds one: why it is not ticked for you.
function Get-SyncedKeeperNote([string]$Provider, [bool]$Holds = $false) {
    $known = $Provider -and $Provider -ne 'a cloud provider'
    $place = if ($known) { "the $Provider sync root" } else { 'a cloud sync root' }
    $who = if ($known) { $Provider } else { 'the cloud provider' }
    if ($Holds) { return "the kept copy holds $place, so this copy is not ticked for you: $who can make what is in it online-only on this PC, and deleting it on another device deletes it here too. Tick it by hand to remove this copy" }
    return "the kept copy is in $place, so this copy is not ticked for you: $who can make the kept copy online-only on this PC, and deleting it on another device deletes it here too. Tick it by hand to remove this copy"
}

# Every copy of a row is in a cloud provider's sync root (OneDrive and the like), and there are two or more: the row is
# listed though none can be removed here. Walked with foreach, never @(): $Members can be a List[object].
function Test-AllInSyncRoots($Members) {
    $count = 0
    foreach ($member in $Members) { if (-not (Get-SyncRootOf ([string]$member.Path))) { return $false }; $count++ }
    return $count -ge 2
}

# A row whose copies are all in cloud sync roots: listed, with a line under it (Get-SyncedGroupNote), and its space
# counted apart from the space to free (Get-DupTotalsByCategory), as the organizer removes none of its copies. Not a pair
# row or an overlap (folders that only share some files): they stand for the rows under them, which count on their own.
# Not a row whose copies are one item on disk (ALIAS), which says that instead.
function Test-SyncedRow($Group) {
    if (-not @($script:SyncRoots).Count -or $Group.Kind -eq 'pair' -or $Group.Relation -eq 'OVERLAP' -or $Group.Alias) { return $false }
    # Most rows have no copy in a sync root: a string compare of the first copy first, as the full check of every row of
    # a big scan took seconds. Walked with foreach, never @(): the copies can be a List[object].
    $first = ''
    foreach ($member in $Group.Members) { $first = [string]$member.Path; break }
    foreach ($root in $script:SyncRoots) { if ($first.StartsWith([string]$root.Path, [StringComparison]::OrdinalIgnoreCase)) { return (Test-AllInSyncRoots $Group.Members) } }
    return $false
}

# The line under such a row: the organizer removes none of its copies, so it says where the extra copies are deleted.
# '' for any other row.
function Get-SyncedGroupNote($Group) {
    if (-not (Test-SyncedRow $Group)) { return '' }
    $names = New-Object 'System.Collections.Generic.List[string]'
    $roots = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $unknown = $false
    foreach ($member in $Group.Members) {
        $root = Get-SyncRootOf ([string]$member.Path)
        [void]$roots.Add([string]$root.Path)
        if (-not $root.Provider) { $unknown = $true } elseif (-not $names.Contains([string]$root.Provider)) { [void]$names.Add([string]$root.Provider) }
    }
    if ($names.Count -eq 1 -and -not $unknown) {
        $provider = $names[0]
        $place = if ($roots.Count -eq 1) { "the $provider sync root" } else { "$provider sync roots" }
        return "Every copy is in $place, so the organizer removes none of them: delete the extra copies in $provider itself, and $provider syncs the deletion to your other devices."
    }
    $which = if ($names.Count) { ' (' + ((@($names.ToArray()) | Sort-Object) -join ', ') + ')' } else { '' }
    return "Every copy is in a cloud sync root$which, so the organizer removes none of them: delete each extra copy in the provider that keeps it in sync, and the provider syncs the deletion to your other devices."
}

# The provider of the sync root an item is in or holds, or '': whether the copies of a group are synced.
function Get-SyncProvider([string]$Path, [bool]$IsDirectory) {
    $root = Get-SyncRootOf $Path
    if (-not $root -and $IsDirectory) { foreach ($candidate in $script:SyncRoots) { if (Test-Under $candidate.Path $Path) { $root = $candidate; break } } }
    if (-not $root) { return '' }
    if ($root.Provider) { return [string]$root.Provider }
    return 'a cloud provider'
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
        # An online-only kept copy is not opened (that would download it): it does not count as readable.
        $attributes = Get-PathAttributes $Path
        if ($null -ne $attributes -and ($attributes -band $script:OnlineBits)) { return $false }
        if ($IsFolder) { $enumerator = [IO.Directory]::EnumerateFileSystemEntries($Path).GetEnumerator(); [void]$enumerator.MoveNext(); return $true }
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $stream.Dispose()
        return $true
    } catch { return $false }
}

function Get-FreeBytes([string]$Path) {
    $root = Get-VolumeRoot $Path
    try { return [long](New-Object System.IO.DriveInfo($root)).AvailableFreeSpace }
    catch { throw "Cannot determine free space for '$root': $(Get-ErrorWords $_)" }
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

# Windows' Recycle Bin call (the VisualBasic one) does not use the Recycle Bin when the process is not interactive (no
# desktop: a service or a scheduled task): it deletes for good. So nothing is sent to the Recycle Bin then. The tests stand
# in for the answer with a script block here.
$script:InteractiveReader = $null
function Test-BinSessionInteractive {
    try { return [bool]$(if ($script:InteractiveReader) { & $script:InteractiveReader } else { [Environment]::UserInteractive }) } catch { return $false }
}
$script:BinNotInteractiveReason = 'This session has no desktop, where Windows would delete it for good instead of using the Recycle Bin'

# The check for one drive: the drive (or mounted volume) the path is on, as written.
function Get-DriveBinEligibility([string]$Path, [long]$Size) {
    if (-not (Test-BinSessionInteractive)) { return [pscustomobject]@{ Eligible = $false; Reason = $script:BinNotInteractiveReason } }
    $volumeInfo = [pscustomobject]@{ Eligible = $false; Limit = $null; Reason = 'Recycle Bin capacity could not be determined' }
    try {
        $drive = New-Object System.IO.DriveInfo((Get-VolumeRoot $Path))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { return [pscustomobject]@{ Eligible = $false; Reason = 'Drive is not a fixed drive' } }
        $volumes = Get-VolumeList
        $normalized = Normalize-Path $Path
        $volume = @($volumes | Where-Object { $_.Name -and $_.Name -notlike '\\?\*' -and (Test-Under $normalized (Normalize-Path ([string]$_.Name))) } |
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
    # On the text as given, for every folder chosen, typed or browsed to (a scan folder, a destination, a folder not to
    # move, the folder lists): resolved, a name ending in a dot or a space could lose it, and lead to another folder; a
    # name Windows reserves for a device leads to the device, and PowerShell finds no folder there.
    if (Test-LeftOutPath $Path.Trim().Trim('"')) { throw "$($What): $(Get-LeftOutWhy $Path.Trim().Trim('"') "a name in '$Path'" 'another folder could be opened in its place')." }
    try {
        $resolved = (Resolve-Path -LiteralPath $Path.Trim().Trim('"') -ErrorAction Stop).ProviderPath
        if (-not (Test-Path -LiteralPath $resolved -PathType Container)) { throw 'Not a folder.' }
        $normalized = Normalize-Path $resolved
    } catch {
        throw "$What does not exist or cannot be opened: $Path"
    }
    # And on the folder it leads to: a short name (such as HOLIDA~1 for "Holiday Photos.", or AUX~1.FOL for "aux.folder")
    # passes the check above, and resolved, it comes back with the dot, which Windows then drops, or with the name of a
    # device.
    if (Test-LeftOutPath $normalized) { throw "$($What): $(Get-LeftOutWhy $normalized "a name in '$normalized' (typed as '$Path')" 'another folder could be opened in its place')." }
    return $normalized
}

function Resolve-SafeDestination([string]$Path, $Roots) {
    # On the text as given: resolved, a name ending in a dot or a space could lose it, and lead to another folder; a name
    # Windows reserves for a device leads to the device.
    if ($Path -and (Test-LeftOutPath $Path.Trim().Trim('"'))) { throw "$(Get-LeftOutWhy $Path.Trim().Trim('"') "A name in '$Path'" 'files could go to another folder'): it cannot be used as a destination." }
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
    # Files moved into a sync root would be uploaded to the cloud and synced to your other devices.
    if (Get-SyncReason $resolved $false $true) {
        $syncRoot = Get-SyncRootOf $resolved
        $who = if ($syncRoot -and $syncRoot.Provider) { [string]$syncRoot.Provider } else { 'a cloud provider' }
        throw "A folder that $who keeps in sync cannot be used as a destination (the files moved into it would be uploaded to the cloud and synced to your other devices): $resolved"
    }
    return $resolved
}

function Resolve-SafeScanRoot([string]$Path, $Roots) {
    # On the text as given: resolved, a name ending in a dot or a space could lose it, and lead to another folder; a name
    # Windows reserves for a device leads to the device.
    if ($Path -and (Test-LeftOutPath $Path.Trim().Trim('"'))) { throw "$(Get-LeftOutWhy $Path.Trim().Trim('"') "A name in '$Path'" 'another folder could be scanned in its place')." }
    $resolved = Resolve-ExistingFolder $Path 'Scan folder'
    # Any drive can be chosen, the Windows drive too; what belongs to Windows is left out by the scan itself.
    $system = Get-SystemPathReason $resolved $true
    if ($system) { throw "This folder is never scanned. $system" }
    $root = Get-ProtectingRoot $resolved $Roots
    if ($root) { throw "Scan folder is inside protected path '$root'." }
    return $resolved
}

# $View 'drives': the drives only, as the chooser opens ("This PC"): no folder is open and none is read, the Desktop
# neither; nothing can be chosen there. Otherwise the folder $Path (empty: the Desktop) with its folders.
function Get-BrowseState([string]$Path, [string]$View) {
    Sync-PartitionTypes $script:PartitionTypeWaitMs.Browse
    Clear-InstallRootCache
    if ($View -eq 'drives') {
        return [pscustomobject]@{ CurrentPath = ''; Parent = $null; CanChoose = $false; InstallRoot = $false; AtDrives = $true; Folders = @(); Drives = @(Get-BrowseDrives); ListingError = $null }
    }
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = $script:Desktop }
    $current = Resolve-ExistingFolder $Path 'Folder'
    if (Get-SystemPathReason $current $true) { throw 'Protected Windows folders cannot be browsed.' }
    $folders = New-Object 'System.Collections.Generic.List[object]'
    $listingError = $null
    # An online-only folder (a typed path, or a Desktop the provider made online-only) is not listed, nor looked into
    # for a Windows installation: that would ask the provider to download it. The drives are still offered.
    $online = (Get-PathKind $current) -eq 'online'
    $context = if ($online) { $null } else { Get-SkipContext $current }
    try {
        if ($online) { throw 'This folder is online-only (not stored on this PC), so it is not opened: opening it would download it.' }
        $entries = ([IO.DirectoryInfo]$current).GetDirectories()
        # A folder a cloud provider keeps in sync can be chosen (its files on this PC are compared); a link or an
        # online-only folder is not offered.
        $kinds = Get-ListingKinds $current $entries
        foreach ($entry in $entries) {
            if ($kinds.Count -and $kinds.ContainsKey($entry.Name) -and $kinds[$entry.Name] -ne 'cloud') { continue }
            # A name ending in a dot or a space, or one Windows reserves for a device, is left out, as the scan leaves it
            # out: opened, it could reach another folder or the device.
            if (Test-LeftOutName $entry.Name) { continue }
            if (($entry.Attributes -band [IO.FileAttributes]::System) -and ($entry.Attributes -band [IO.FileAttributes]::Hidden)) { continue }
            # What a scan leaves out is not offered (the same rule as the scan, Get-ScanSkip).
            if (Get-ScanSkip $current $entry.Name $true $context) { continue }
            [void]$folders.Add([pscustomobject]@{ Name = $entry.Name; Path = $entry.FullName })
        }
    } catch {
        $listingError = (Get-ErrorWords $_)
    }
    $parent = [IO.Directory]::GetParent($current)
    return [pscustomobject]@{
        CurrentPath  = $current
        Parent       = if ($parent) { Normalize-Path $parent.FullName } else { $null }
        CanChoose    = $true
        # The open folder is the root of an installation (the chooser's "Sort" box under it), as the drive is.
        InstallRoot  = [bool]($context -and $context.IsInstallRoot)
        AtDrives     = $false
        Folders      = @($folders.ToArray() | Sort-Object Name)
        Drives       = @(Get-BrowseDrives)
        ListingError = $listingError
    }
}

# Every ready drive can be chosen. HoldsWindows, BootFiles (a boot or recovery partition): the page notes what a scan of
# it leaves out.
function Get-BrowseDrives {
    $drives = New-Object 'System.Collections.Generic.List[object]'
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $drive.IsReady) { continue }
            $kind = Get-InstallKind $drive.Name
            [void]$drives.Add([pscustomobject]@{ Root = $drive.Name; Label = $drive.VolumeLabel; Free = [long]$drive.AvailableFreeSpace; CanScan = $true; HoldsWindows = ($kind -eq 'Windows'); BootFiles = ($kind -eq 'Boot') })
        } catch {}
    }
    return $drives.ToArray()
}

# One folder level for the expandable tree in the page. Only folders inside the scanned folders.
function Get-FolderListing([string]$Path) {
    $folder = Resolve-ExistingFolder $Path 'Folder'
    $inside = $false
    foreach ($scanRoot in $script:ScanRoots) { if (Test-Under $folder $scanRoot) { $inside = $true; break } }
    if (-not $inside) { throw 'Only folders inside the scanned folders can be opened here.' }
    if (Get-SystemPathReason $folder $true) { throw 'Protected Windows folders cannot be opened.' }
    if ((Get-PathKind $folder) -eq 'online') { throw 'Online-only folders (not stored on this PC) cannot be opened here: opening one would download it.' }
    # A folder you excluded from the scan is never read, here either.
    if (Test-InExcluded $folder) { throw 'Excluded from this scan: not listed.' }
    $dirs = New-Object 'System.Collections.Generic.List[object]'
    $files = New-Object 'System.Collections.Generic.List[object]'
    # Every entry is listed (no limit); the page shows them 500 at a time. Synced items are listed; a link, an
    # online-only item, or a name ending in a dot or a space or one Windows reserves for a device, is not, as the scan
    # leaves them out.
    $children = ([IO.DirectoryInfo]$folder).GetFileSystemInfos()
    $kinds = Get-ListingKinds $folder $children
    foreach ($child in $children) {
        if ($kinds.Count -and $kinds.ContainsKey($child.Name) -and $kinds[$child.Name] -ne 'cloud') { continue }
        if (Test-LeftOutName $child.Name) { continue }
        if ($child -is [IO.DirectoryInfo]) {
            $dirRecord = $script:Dirs[$child.FullName]
            [void]$dirs.Add([pscustomobject]@{
                Name = $child.Name; Path = $child.FullName
                Size = if ($dirRecord) { [long]$dirRecord.Size } else { $null }
                Count = if ($dirRecord) { [int]$dirRecord.Count } else { $null }
                Excluded = [bool](Test-InExcluded $child.FullName)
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
        } catch { Write-Log "Hash cache could not be read, starting fresh: $(Get-ErrorWords $_ -Log)" }
    }
    return ,$cache
}

# Records a file's hashes in the in-memory cache as soon as they are known.
function Set-CacheEntry($File) {
    $script:HashCache[$File.Path] = [string[]]@($File.Path, [string]$File.Size, [string]$File.Ticks, [string]$File.Partial, [string]$File.Hash)
}

# Checkpoint (default): writes everything known so far, so an interrupted scan can continue.
# -Final: also drops entries for files inside the scanned folders that no longer exist. A file in a folder you excluded
# was not seen, but it is still there: its entry stays, so including that folder again later reads nothing again.
function Save-HashCache([switch]$Final) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    if ($Final) {
        $prefixes = @($script:ScanRoots | ForEach-Object { if ($_.EndsWith('\')) { $_ } else { $_ + '\' } })
        foreach ($entry in $script:HashCache.GetEnumerator()) {
            $inside = $false
            foreach ($prefix in $prefixes) { if ($entry.Key.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { $inside = $true; break } }
            if ($inside -and (Test-InExcluded $entry.Key)) { $inside = $false }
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
    } catch { Write-Log "Hash cache could not be saved: $(Get-ErrorWords $_ -Log)" }
}

# ---------------------------------------------------------------- unfinished scans and sleep

$script:LastScanPath = Join-Path (Split-Path $script:HashCachePath) 'last-scan.json'

function Save-LastScan([bool]$Completed) {
    try {
        $record = [pscustomobject]@{ Roots = @($script:ScanRoots); Excluded = @($script:ScanExcluded); Started = $script:ScanStarted; Completed = $Completed }
        [IO.File]::WriteAllText($script:LastScanPath, (ConvertTo-Json -InputObject $record -Compress), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Log "Could not record the scan state: $(Get-ErrorWords $_ -Log)" }
}

# The folders the last scan excluded, as last-scan.json holds them ("Continue unfinished scan" keeps them); none when it
# was saved by a version without them; $null when there is no such file or it can't be read.
function Read-LastScanExcluded {
    if (-not (Test-Path -LiteralPath $script:LastScanPath)) { return $null }
    try { $record = ConvertFrom-Json ([IO.File]::ReadAllText($script:LastScanPath)) } catch { return $null }
    if (-not $record -or -not $record.PSObject.Properties['Excluded']) { return , @() }
    return , @(@($record.Excluded) | Where-Object { $_ } | ForEach-Object { [string]$_ })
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
        $older = [bool]($summary -and -not (Test-SavedFormat $summary $script:ProgressFormatVersion))
        return [pscustomobject]@{
            Roots = @($record.Roots); Started = $record.Started; OlderVersion = $older
            Excluded = @(if ($record.PSObject.Properties['Excluded']) { @($record.Excluded) | Where-Object { $_ } | ForEach-Object { [string]$_ } })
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
            try { Remove-Item -LiteralPath $folder -Recurse -Force } catch { Write-Log "Could not remove saved scan progress: $(Get-ErrorWords $_ -Log)" }
        }
    }
}

function Get-ScanElapsed { return [double]$script:Job.ElapsedOffset + $script:Job.Watch.Elapsed.TotalSeconds }

# Whole seconds, rounded down, as Format-Hms shows them: the steps and the total are all rounded the same way, so no
# step shows more time than the whole scan, and the steps never add up to more than the total.
function Get-WholeSeconds([double]$Seconds) { return [long][Math]::Floor([Math]::Max([double]0, $Seconds)) }

# Seconds spent in each step so far (pauses not counted), in whole seconds; a step that has not started is left out.
# $Now is the scan's time to count the running step up to: give the one a total shown with the steps is read from, so
# both come from one reading of the clock.
function Get-StepSeconds($Now = $null) {
    $order = @('enumerate', 'partial', 'hash', 'folders', 'done')
    $now = if ($null -ne $Now) { [double]$Now } else { Get-ScanElapsed }
    $result = [ordered]@{}
    for ($i = 0; $i -lt 4; $i++) {
        $name = $order[$i]
        if (-not $script:Job.StepStart.ContainsKey($name)) { continue }
        $end = $now
        for ($j = $i + 1; $j -lt $order.Count; $j++) { if ($script:Job.StepStart.ContainsKey($order[$j])) { $end = $script:Job.StepStart[$order[$j]]; break } }
        $result[$name] = Get-WholeSeconds ([double]$end - [double]$script:Job.StepStart[$name])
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
            foreach ($record in $script:Dirs.Values) { $writer.WriteLine($record.Path + "`t" + $record.Parent + "`t" + $record.Name + "`t" + $record.Depth + "`t" + $record.TopId + "`t" + $record.Dots + "`t" + $record.Links + "`t" + $record.Online + "`t" + $record.Trimmed + "`t" + $record.Unlisted + "`t" + $record.Excluded) }
        } finally { $writer.Dispose() }
        Save-DotItems (Join-Path $temporary 'dots.tsv')
        $tops = foreach ($top in $script:Tops) {
            [pscustomobject]@{
                Id = $top.Id; Path = $top.Path; Name = $top.Name; IsDirectory = $top.IsDirectory; Size = $top.Size; MoveSize = $top.MoveSize
                FileCount = $top.FileCount; Root = $top.Root; RootLength = $top.RootLength; UnsafeReason = $top.UnsafeReason; Modified = $top.Modified; Stats = $top.Stats; Unscanned = $top.Unscanned
            }
        }
        # Version 4 (Test-SavedFormat): names Windows reserves for a device left out too; 3: names ending in a dot or a
        # space left out; 2: dot folders counted in a folder's size, and what belongs to Windows left out wherever it is. Progress saved with a lower version
        # is not continued.
        $meta = [pscustomobject]@{
            Version = $script:ProgressFormatVersion; Roots = @($job.Roots); Complete = $Complete; Started = $script:ScanStarted; StepStart = $job.StepStart
            InstallRoots = @($script:InstallRoots.ToArray())
            DuplicatesOnly = [bool]$script:ScanDuplicatesOnly; KeepInPlace = @($script:ScanKeepFolders); KeepExcept = @($script:ScanKeepExcept); Excluded = @($script:ScanExcluded)
            RootIndex = $job.RootIndex; NextTop = $job.NextTop; DirsScanned = $job.DirsScanned; FilesFound = $job.FilesFound; Elapsed = [double](Get-ScanElapsed)
            Stack = @($job.Stack | ForEach-Object { [pscustomobject]@{ Path = $_.Path; TopId = $_.Top.Id } })
            Tops = @($tops); Skipped = @($script:Skipped.ToArray())
            # Synced items found by their cloud tags outside the sync roots Windows lists, and the online-only files and folders left out.
            SyncRoots = @(Get-SavedSyncRoots $script:ScanSyncRoots.ToArray()); OnlineOnly = [int]$job.OnlineOnly; OnlineFolders = [int]$job.OnlineFolders
        }
        [IO.File]::WriteAllText((Join-Path $temporary 'meta.json'), (ConvertTo-Json -InputObject $meta -Depth 6 -Compress), $encoding)
        $summary = [pscustomobject]@{ Version = $script:ProgressFormatVersion; FilesFound = $job.FilesFound; Complete = $Complete; SavedAt = (Get-OrganizerStamp) }
        [IO.File]::WriteAllText((Join-Path $temporary 'summary.json'), (ConvertTo-Json -InputObject $summary -Compress), $encoding)
        if (Test-Path -LiteralPath $script:ScanStatePath) { Remove-Item -LiteralPath $script:ScanStatePath -Recurse -Force }
        Rename-Item -LiteralPath $temporary -NewName (Split-Path $script:ScanStatePath -Leaf)
        $job.SavedAt = Get-Date
        $job.LastCheckpoint = Get-Date
        Write-Log "Step 1 progress saved: $($job.FilesFound) files, $($job.Stack.Count) folders still to look through$(if ($Complete) { ' (step 1 finished)' })."
    } catch { Write-Log "Step 1 progress could not be saved: $(Get-ErrorWords $_ -Log)" }
}

# ---------------------------------------------------------------- finished results kept on disk
# The results of the last finished scan are saved in Data\results and loaded when the server starts,
# so a restart does not mean scanning again. Bulk data is tab-separated (paths cannot hold tabs);
# only the small top-level list is JSON. On load, copies that no longer exist are left out.

$script:ResultsPath = Join-Path (Split-Path $script:HashCachePath) 'results'
# The version written into saved results. Results saved with a lower one (or none) are not loaded: their sizes and
# protection were worked out by older rules, so a new scan is needed.
$script:SavedFormatVersion = 2
# Saved step 1 progress has a version of its own: 3 since names ending in a dot or a space are left out, 4 since names
# Windows reserves for a device are too. Progress saved before holds such names, which steps 2 to 4 would read through
# the items or devices Windows opens in their place, so it is not continued: step 1 starts again, and files already read
# come from the hash cache. Finished results keep version 2: what they hold is checked again before anything in them is
# moved, removed or opened.
$script:ProgressFormatVersion = 4
function Test-SavedFormat($Meta, [int]$Needed = $script:SavedFormatVersion) {
    return [bool]($Meta -and $Meta.PSObject.Properties['Version'] -and [int]$Meta.Version -ge $Needed)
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

# What a saved item holds that the scan did not read, by kind (TopRec.Unscanned). Saved by an earlier version, which did
# not count the kinds: none, so the scan report names all of it "other files the scan does not read" (Get-UnscannedNote).
function ConvertFrom-SavedUnscanned($Saved) {
    $parts = New-UnscannedParts
    if ($null -ne $Saved) { foreach ($kind in @($parts.Keys)) { $value = $Saved.$kind; if ($null -ne $value) { $parts[$kind] = [long]$value } } }
    return $parts
}

function Join-Tsv([object[]]$Values) {
    $parts = New-Object 'string[]' $Values.Length
    for ($i = 0; $i -lt $Values.Length; $i++) { $parts[$i] = ([string]$Values[$i]).Replace("`t", ' ').Replace("`r", ' ').Replace("`n", ' ') }
    return [string]::Join("`t", $parts)
}

function Remove-ScanResults {
    foreach ($folder in @($script:ResultsPath, ($script:ResultsPath + '.tmp'))) {
        if (Test-Path -LiteralPath $folder) { try { Remove-Item -LiteralPath $folder -Recurse -Force } catch { Write-Log "Could not remove saved results: $(Get-ErrorWords $_ -Log)" } }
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
                    $group.ParentId, $group.KeepReason, (@($group.Badges) -join ','), $group.Alias, $group.Freed, $group.ChildCount, [int]$group.NotFullyRead)))
                foreach ($member in $group.Members) {
                    $writers.members.WriteLine((Join-Tsv @($group.Id, $member.Path, $member.Name, $member.Location, $member.Category, $member.Size, $member.FileCount, $member.Modified, [int][bool]$member.Delete, [int][bool]$member.Locked, $member.Role, $member.Score, $member.Ticks,
                        $member.LockReason, [int][bool]$member.Keep, [int][bool]$member.Tie, $member.Note, [int][bool]$member.NamesDiffer, $member.FolderPct, $member.Volume,
                        $member.Tier, $member.FolderFiles, [int][bool]$member.Protected, $member.Unit, $member.UnitPath, $member.KeptIn, $member.Synced)))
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
                FileCount = $top.FileCount; Root = $top.Root; RootLength = $top.RootLength; UnsafeReason = $top.UnsafeReason; Modified = $top.Modified; Class = $top.Class; Unscanned = $top.Unscanned
            }
        }
        # The role of each chosen folder and the group items (results saved before have neither).
        $groups = New-Object 'System.Collections.Generic.List[object]'
        foreach ($group in $script:GroupTops) {
            [void]$groups.Add([pscustomobject]@{
                Id = $group.Id; Kind = $group.Kind; Path = $group.Path; Name = $group.Name; IsDirectory = $true; Size = $group.Size; MoveSize = $group.MoveSize
                FileCount = $group.FileCount; Root = $group.Root; RootLength = $group.RootLength; UnsafeReason = $group.UnsafeReason; Modified = $group.Modified; Class = $group.Class; Unscanned = $group.Unscanned
                Members = @($group.Members)
            })
        }
        # Version 2: MoveSize counts dot folders, and what belongs to Windows is left out wherever it is.
        # InstallRoots: the Windows installations this scan met.
        $meta = [pscustomobject]@{
            Version = $script:SavedFormatVersion; Saved = (Get-OrganizerStamp); Finished = $script:ScanFinished; ScanRoots = @($script:ScanRoots); ScanStarted = $script:ScanStarted; ScanReportPath = $script:ScanReportPath
            InstallRoots = @($script:InstallRoots.ToArray())
            Tops = @($tops); EmptyFolders = @($script:EmptyFolders); Skipped = @($script:Skipped.ToArray()); Units = @($script:AppUnits)
            Groups = $groups.ToArray(); Roots = $script:RootRoles.ToArray()
            # The folders not to move when the scan started (its keeper choice used them), and a scan for duplicates
            # only (offered by earlier versions).
            KeepInPlace = @($script:ScanKeepFolders); KeepExcept = @($script:ScanKeepExcept); DuplicatesOnly = [bool]$script:ScanDuplicatesOnly
            # The folders you excluded from this scan ("Scan again" excludes them again; results saved before have none).
            ScanExcluded = @($script:ScanExcluded)
            # The sync roots this scan used: their paths and providers only (never the registry key, the SID or the account ID).
            SyncRoots = @(Get-SavedSyncRoots $script:SyncRoots)
        }
        [IO.File]::WriteAllText((Join-Path $temporary 'meta.json'), (ConvertTo-Json -InputObject $meta -Depth 8 -Compress), $encoding)
        if (Test-Path -LiteralPath $script:ResultsPath) { Remove-Item -LiteralPath $script:ResultsPath -Recurse -Force }
        Rename-Item -LiteralPath $temporary -NewName (Split-Path $script:ResultsPath -Leaf)
        Write-Log "Results saved, so a restart shows them again: $($script:DupGroups.Count) duplicate groups, $($script:Tops.Count) top-level items."
    } catch { Write-Log "Results could not be saved: $(Get-ErrorWords $_ -Log)" }
}

# The copies of the rows that are no longer there leave them, when saved results are loaded (Import-ScanResults: every
# row, each copy read on the disk) and after a removal (Update-ResultsAfterRemoval: $GoneKeys, the keys "row id|path" of
# the copies that went, and $Only, the ids of the rows they were in; the other rows stay as they are). A row left with
# fewer than two copies goes, and so does one whose copies are all inside one game (Test-InOneUnit). When the suggested
# keeper went, the first copy not suggested for removal is kept. A row whose folder row went stands on its own, and a
# folder pair with no file rows left goes. Returns the rows kept (a new array) and how many copies left.
# On the disk, a name ending in a dot or a space, or one Windows reserves for a device (results saved before such names
# were left out), is not looked up: Windows would answer for the item or device it opens in its place. It is kept as
# saved, and the checks before removing, moving or opening anything leave it alone.
function Select-PresentCopies($Groups, $GoneKeys = $null, $Only = $null) {
    $kept = New-Object 'System.Collections.Generic.List[object]'
    $gone = 0
    foreach ($group in $Groups) {
        if ($null -ne $Only -and -not $Only.Contains([string]$group.Id)) { [void]$kept.Add($group); continue }
        $isFolder = $group.Kind -ne 'files'
        $present = if ($null -ne $GoneKeys) { $prefix = [string]$group.Id + '|'; @($group.Members | Where-Object { -not $GoneKeys.Contains($prefix + [string]$_.Path) }) }
            else { @($group.Members | Where-Object { (Test-LeftOutPath $_.Path) -or $(if ($isFolder) { [IO.Directory]::Exists($_.Path) } else { [IO.File]::Exists($_.Path) }) }) }
        $gone += $group.Members.Count - $present.Count
        if ($present.Count -lt 2) { continue }
        if (Test-InOneUnit $present) { continue }
        if ($group.Kind -notin @('contained', 'pair') -and -not @($present | Where-Object { $_.Keep }).Count) {
            # The suggested keeper is gone: keep the first copy that was not suggested for removal.
            $next = @($present | Where-Object { -not $_.Delete }) + @($present)
            $next[0].Keep = $true; $next[0].Delete = $false
        }
        $group.Members = $present
        # A row found through a name Windows would trim, or one it reserves for a device: every copy is locked with the
        # reason and none is ticked, and its space is not counted as space to free (Get-DupTotalsByCategory), so the
        # page, the totals and the removal agree.
        $trimmedRow = Get-TrimmedGroupReason $group
        if ($trimmedRow) {
            foreach ($member in $present) { $member.Locked = $true; $member.Delete = $false; $member.LockReason = $trimmedRow }
            $group | Add-Member -NotePropertyName Trimmed -NotePropertyValue $trimmedRow -Force
        }
        # Plain arrays: @() around a generic list fails in Windows PowerShell 5.1. Loaded rows have lists here; rows kept
        # from a scan or brought up to date before have arrays already.
        if ($group.Differing -is [System.Collections.Generic.List[object]]) { $group.Differing = $group.Differing.ToArray() }
        if ($group.OnlyInB -is [System.Collections.Generic.List[object]]) { $group.OnlyInB = $group.OnlyInB.ToArray() }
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
    $rows = @($kept | Where-Object { $_.Kind -ne 'pair' -or [int]$children[$_.Id] -gt 0 })
    foreach ($group in $rows) { if ($group.Kind -eq 'pair' -or $group.ChildCount) { $group.ChildCount = [int]$children[$group.Id] } }
    return [pscustomobject]@{ Groups = $rows; Gone = $gone }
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
                # Added with "as far as the scan read" (results saved before have none: their rows keep the words they had).
                NotFullyRead = $(if ($p.Length -ge 26 -and $p[25]) { [int]$p[25] } else { 0 })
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
                # The folder not to move it is in (results saved before have none).
                KeptIn = $(if ($p.Length -ge 26) { $p[25] } else { '' })
                # The cloud provider whose sync root it is in or holds (results saved before have none).
                Synced = $(if ($p.Length -ge 27) { $p[26] } else { '' })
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
            # $null -ne, not the list itself: an empty list counts as false, and no match would ever be read back.
            $group = $groupById[$p[0]]; if ($group -and $null -ne $group.Matches) { [void]$group.Matches.Add([pscustomobject]@{ Path = $p[1]; Size = [long]$p[2]; Ticks = [long]$p[3]; Hash = $(if ($p.Length -ge 5 -and $p[4]) { $p[4] } else { $null }) }) }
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

        # Leave out copies removed or moved since the results were saved, read on the disk (Select-PresentCopies).
        $present = Select-PresentCopies $order
        $gone = $present.Gone
        $script:DupGroups = $present.Groups

        # Each collection that saved results hold is set from them here, not with Reset-ScanCollections: the others
        # (the file list, the folders and the caches) are already empty when results are loaded, as the organizer
        # starts, and a failed load (below) empties only what it may have begun to fill, as it always has.
        $script:Tops = New-Object 'System.Collections.Generic.List[object]'
        $script:TopById = @{}
        foreach ($saved in @($meta.Tops)) {
            if (-not (Test-LeftOutPath ([string]$saved.Path)) -and -not (Test-Path -LiteralPath ([string]$saved.Path))) { continue }
            $class = $saved.Class
            if ($class) { $class.Reasons = @($class.Reasons); $class.Choices = @($class.Choices) }
            $top = [TopRec]@{
                Id = [string]$saved.Id; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = [bool]$saved.IsDirectory
                Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
                RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = (New-TopStats); Class = $class; Modified = [string]$saved.Modified; Unscanned = (ConvertFrom-SavedUnscanned $saved.Unscanned)
            }
            # Its own path holds such a name: blocked, so it is never moved nor a name looked up for it at the destination.
            if (Test-LeftOutPath $top.Path) { $top.UnsafeReason = "Its path holds $(Get-LeftOutWhat $top.Path) (not compared): $($top.Path)" }
            [void]$script:Tops.Add($top)
            $script:TopById[$top.Id] = $top
        }
        $script:EmptyFolders = @(@($meta.EmptyFolders) | Where-Object { $_ -and ((Test-LeftOutPath ([string]$_.Path)) -or [IO.Directory]::Exists([string]$_.Path)) })
        $script:Skipped = New-Object 'System.Collections.Generic.List[object]'
        foreach ($item in @($meta.Skipped)) { if ($item) { [void]$script:Skipped.Add($item) } }
        # The games and programs found (results saved before have none).
        $script:AppUnits = if ($meta.PSObject.Properties['Units']) { @(@($meta.Units) | Where-Object { $_ -and ((Test-LeftOutPath ([string]$_.Path)) -or [IO.Directory]::Exists([string]$_.Path)) }) } else { @() }
        $script:InstallRoots = New-Object 'System.Collections.Generic.List[string]'
        foreach ($installRoot in @($meta.InstallRoots)) { if ($installRoot) { [void]$script:InstallRoots.Add([string]$installRoot) } }
        $script:ScanRoots = @($meta.ScanRoots | ForEach-Object { [string]$_ })
        Set-ScanExcluded @(if ($meta.PSObject.Properties['ScanExcluded']) { @($meta.ScanExcluded) | Where-Object { $_ } | ForEach-Object { [string]$_ } })
        $script:BootMounts = $null
        $script:ScanStarted = [string]$meta.ScanStarted
        # Results saved before the finish time was kept: they were saved right after the scan finished.
        $script:ScanFinished = if ($meta.PSObject.Properties['Finished'] -and $meta.Finished) { [string]$meta.Finished } else { [string]$meta.Saved }
        $script:ScanReportPath = if ($meta.ScanReportPath -and (Test-Path -LiteralPath ([string]$meta.ScanReportPath))) { [string]$meta.ScanReportPath } else { $null }
        # The folders not to move when that scan started, and whether it was for duplicates only (offered by
        # earlier versions; results saved before have neither).
        $script:ScanKeepFolders = @(if ($meta.PSObject.Properties['KeepInPlace']) { @($meta.KeepInPlace) | Where-Object { $_ } | ForEach-Object { [string]$_ } })
        # The exceptions; results saved before them had none.
        $script:ScanKeepExcept = @(if ($meta.PSObject.Properties['KeepExcept']) { @($meta.KeepExcept) | Where-Object { $_ } | ForEach-Object { [string]$_ } })
        $script:ScanDuplicatesOnly = [bool]($meta.PSObject.Properties['DuplicatesOnly'] -and $meta.DuplicatesOnly)
        # The group items and the role of each chosen folder (results saved before have neither, so
        # every chosen folder is sorted item by item, as it was), then the roles you switched.
        $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'
        $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'
        if ($meta.PSObject.Properties['Groups']) {
            foreach ($saved in @($meta.Groups)) {
                if (-not $saved -or (-not (Test-LeftOutPath ([string]$saved.Path)) -and -not [IO.Directory]::Exists([string]$saved.Path))) { continue }
                $class = $saved.Class
                if ($class) { $class.Reasons = @($class.Reasons); $class.Choices = @($class.Choices) }
                $members = @(@($saved.Members) | ForEach-Object { [string]$_ } | Where-Object { $script:TopById.ContainsKey($_) })
                $group = [pscustomobject]@{
                    Id = [string]$saved.Id; Kind = [string]$saved.Kind; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = $true
                    Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
                    RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = (New-TopStats); Class = $class; Modified = [string]$saved.Modified; Unscanned = (ConvertFrom-SavedUnscanned $saved.Unscanned)
                    Members = [string[]]$members
                }
                if (Test-LeftOutPath $group.Path) { $group.UnsafeReason = "Its path holds $(Get-LeftOutWhat $group.Path) (not compared): $($group.Path)" }
                [void]$script:GroupTops.Add($group)
                $script:TopById[$group.Id] = $group
            }
            # One that holds an item blocked above for such a name is blocked too, as New-GroupTop blocks a group item that
            # holds an item never moved (results saved before such names were left out did not).
            foreach ($group in $script:GroupTops) {
                if ($group.UnsafeReason) { continue }
                foreach ($memberId in @($group.Members)) {
                    $member = $script:TopById[[string]$memberId]
                    if ($member -and (Test-LeftOutPath ([string]$member.Path))) { $group.UnsafeReason = "Holds an item that is never moved, $($member.Name): $($member.UnsafeReason)"; break }
                }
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
        # The sync roots that scan used, with those Windows lists now (results saved before have none: the checks before
        # moving and removing read them again anyway).
        $script:ScanSyncRoots = New-Object 'System.Collections.Generic.List[object]'
        if ($meta.PSObject.Properties['SyncRoots']) { Restore-SyncRoots $meta.SyncRoots }
        Update-SyncRoots $false 'when the saved results were loaded'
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
        Write-Log "Saved results could not be loaded, so scan again: $(Get-ErrorWords $_ -Log)"
        $script:DupGroups = @(); $script:Tops = New-Object 'System.Collections.Generic.List[object]'; $script:TopById = @{}; $script:EmptyFolders = @()
        $script:Skipped = New-Object 'System.Collections.Generic.List[object]'; $script:Scanned = $false
        $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'; $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'; $script:RoleOverrides = @{}
        $script:ScanKeepFolders = @(); $script:ScanKeepExcept = @(); $script:ScanDuplicatesOnly = $false
        Set-ScanExcluded @()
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
    # Step 1 progress saved by an older version holds what older rules found (sizes, protection, names ending in a dot or
    # a space, names Windows reserves for a device): start again.
    if (-not (Test-SavedFormat $meta $script:ProgressFormatVersion)) {
        Write-Log "Saved step 1 progress was saved by an older version of the organizer, so step 1 starts again (files already read are not read again): $($script:ScanStatePath)"
        return $false
    }
    $savedRoots = (@($meta.Roots) | Sort-Object) -join '|'
    $currentRoots = (@($job.Roots) | Sort-Object) -join '|'
    if (-not $savedRoots.Equals($currentRoots, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    # The folders still to look through were found with the excluded folders it was saved with (none when saved by a
    # version without them): with another list, step 1 starts again.
    $savedExcluded = (@(if ($meta.PSObject.Properties['Excluded']) { @($meta.Excluded) | Where-Object { $_ } | ForEach-Object { [string]$_ } }) | Sort-Object) -join '|'
    $currentExcluded = (@($script:ScanExcluded) | Sort-Object) -join '|'
    if (-not $savedExcluded.Equals($currentExcluded, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Log "Saved step 1 progress was made with other excluded folders, so step 1 starts again (files already read are not read again): $($script:ScanStatePath)"
        return $false
    }
    # A name ending in a dot or a space, or one Windows reserves for a device, in an item, a folder or a folder still to
    # look through: step 1 never saves one, so the save was changed by hand, or made before such names were left out.
    # Step 1 starts again (what was loaded is cleared: Start-ScanJob). A file is checked as it is read back
    # (Invoke-RestoreStep).
    $trimmedSave = { param([string]$Found) Write-Log "Saved step 1 progress holds $(Get-LeftOutWhat $Found) ($Found), so step 1 starts again (files already read are not read again): $($script:ScanStatePath)" }
    foreach ($saved in @($meta.Tops)) { if (Test-LeftOutPath ([string]$saved.Path)) { & $trimmedSave ([string]$saved.Path); return $false } }
    foreach ($frame in @($meta.Stack)) { if (Test-LeftOutPath ([string]$frame.Path)) { & $trimmedSave ([string]$frame.Path); return $false } }

    foreach ($saved in @($meta.Tops)) {
        $stats = New-TopStats
        foreach ($property in $saved.Stats.PSObject.Properties) {
            if ($property.Name -eq 'CategoryBytes') {
                foreach ($categoryEntry in $property.Value.PSObject.Properties) { $stats.CategoryBytes[$categoryEntry.Name] = [long]$categoryEntry.Value }
            } else { $stats[$property.Name] = $property.Value }
        }
        $top = [TopRec]@{
            Id = [string]$saved.Id; Path = [string]$saved.Path; Name = [string]$saved.Name; IsDirectory = [bool]$saved.IsDirectory
            Size = [long]$saved.Size; MoveSize = [long]$saved.MoveSize; FileCount = [int]$saved.FileCount; Root = [string]$saved.Root
            RootLength = [int]$saved.RootLength; UnsafeReason = $saved.UnsafeReason; Stats = $stats; Class = $null; Modified = [string]$saved.Modified; Unscanned = (ConvertFrom-SavedUnscanned $saved.Unscanned)
        }
        [void]$script:Tops.Add($top)
        $script:TopById[$top.Id] = $top
    }
    # Read to the end even then: returning inside this loop would leave the file open, and a new step 1 clears the folder.
    $trimmedDir = $null
    foreach ($line in [IO.File]::ReadLines((Join-Path $script:ScanStatePath 'dirs.tsv'))) {
        if ($trimmedDir) { continue }
        $parts = $line.Split("`t")
        if (Test-LeftOutPath $parts[0]) { $trimmedDir = $parts[0]; continue }
        $record = [DirRec]::new()
        $record.Path = $parts[0]; $record.Parent = if ($parts[1]) { $parts[1] } else { $null }
        $record.Name = $parts[2]; $record.Depth = [int]$parts[3]; $record.TopId = $parts[4]
        if ($parts.Length -gt 5 -and $parts[5]) { $record.Dots = $parts[5] }
        if ($parts.Length -gt 6 -and $parts[6]) { $record.Links = $parts[6] }
        if ($parts.Length -gt 7 -and $parts[7]) { $record.Online = $parts[7] }
        if ($parts.Length -gt 8 -and $parts[8]) { $record.Trimmed = $parts[8] }
        # Saved by an older version, with no count of unlisted folders: none. 2.0-beta.15 to 17 saved nine fields, the
        # ninth the name ending in a dot or a space; the count is the tenth.
        if ($parts.Length -gt 9 -and $parts[9]) { $record.Unlisted = [int]$parts[9] }
        # A folder you excluded, found right in it (the eleventh field; none when saved by a version without it).
        if ($parts.Length -gt 10 -and $parts[10]) { $record.Excluded = $parts[10] }
        $record.Volume = Get-VolumeId $record.Path
        $script:Dirs[$record.Path] = $record
    }
    if ($trimmedDir) { & $trimmedSave $trimmedDir; return $false }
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
            # A folder with a name ending in a dot or a space, or one Windows reserves for a device, in its path (a save
            # changed by hand) is not looked into for a Windows installation either: Invoke-EnumerateStep leaves it out unread.
            $install = if (Test-LeftOutPath $framePath) { $null } else { Get-InstallRootOf ([IO.Path]::GetDirectoryName($framePath)) }
            $job.Stack.Push(@{ Path = $framePath; Top = $frameTop; Dir = $frameDir; Install = $install })
        }
    }
    foreach ($installRoot in @($meta.InstallRoots)) { if ($installRoot -and -not $script:InstallRoots.Contains([string]$installRoot)) { [void]$script:InstallRoots.Add([string]$installRoot) } }
    foreach ($skippedItem in @($meta.Skipped)) { Add-SkippedEntry $skippedItem.Name $skippedItem.Path $skippedItem.Reason }
    if ($meta.PSObject.Properties['SyncRoots']) { Restore-SyncRoots $meta.SyncRoots }
    if ($meta.PSObject.Properties['OnlineOnly']) { $job.OnlineOnly = [int]$meta.OnlineOnly }
    if ($meta.PSObject.Properties['OnlineFolders']) { $job.OnlineFolders = [int]$meta.OnlineFolders }
    $job.RootIndex = [int]$meta.RootIndex
    $job.NextTop = [int]$meta.NextTop
    $job.DirsScanned = [int]$meta.DirsScanned
    $job.ElapsedOffset = [double]$meta.Elapsed
    if ($meta.StepStart) { foreach ($stepEntry in $meta.StepStart.PSObject.Properties) { $job.StepStart[$stepEntry.Name] = [double]$stepEntry.Value } }
    $job.RestoreTotal = [long]$meta.FilesFound
    $job.RestoreComplete = [bool]$meta.Complete
    if ($meta.Started) { $script:ScanStarted = [string]$meta.Started }
    # A scan for duplicates only (offered by earlier versions) stays one when it is continued.
    if ($meta.PSObject.Properties['DuplicatesOnly'] -and [bool]$meta.DuplicatesOnly) { $script:ScanDuplicatesOnly = $true }
    # And keeps the folders not to move it started with, for its keeper choice, with their exceptions (progress saved
    # before them had none).
    if ($meta.PSObject.Properties['KeepInPlace']) { $script:ScanKeepFolders = @(@($meta.KeepInPlace) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    if ($meta.PSObject.Properties['KeepInPlace']) { $script:ScanKeepExcept = @(if ($meta.PSObject.Properties['KeepExcept']) { @($meta.KeepExcept) | Where-Object { $_ } | ForEach-Object { [string]$_ } }) }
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
        # A file whose path holds a name ending in a dot or a space, or one Windows reserves for a device (a save changed by
        # hand, or made before such names were left out): left out as the scan leaves it out, never hashed, its folder and
        # item marked. "Not touched" names the first such name in the path, once (a folder of them, not each file in it:
        # Add-LeftOutEntry). A quick look at the text first, the full check only then.
        $path = $parts[0]
        if ($script:LeftOutHint.IsMatch($path) -and (Test-LeftOutPath $path)) {
            [void](Add-LeftOutEntry $path)
            # Its folder, or the nearest one above it that was listed (a line changed by hand may name one that was not).
            $holderPath = $parts[4]; $holderDir = $null
            while ($holderPath -and -not ($holderDir = $script:Dirs[$holderPath])) { $holderPath = [IO.Path]::GetDirectoryName($holderPath) }
            if ($holderDir) {
                if (-not $holderDir.Trimmed) { $holderDir.Trimmed = $path }
                $holder = $script:TopById[[string]$holderDir.TopId]
                if ($holder -and -not $holder.UnsafeReason) { $holder.UnsafeReason = "Holds $(Get-LeftOutWhat $path) (not compared): $path" }
            }
            continue
        }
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
    switch (Get-RunningWork) {
        'scan' { $run = $script:Job; $work = 'scan'; $running = -not $script:Job.Paused }
        'move' { $run = $script:ApplyJob; $work = 'move'; $running = $script:ApplyJob.Phase -eq 'moving' }
        'removal' { $run = $script:DedupeJob; $work = 'removal'; $running = $true }
    }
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

