# ---------------------------------------------------------------- paths and protection

function Normalize-Path([string]$Path) {
    $fullPath = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.TrimEnd('\', '/').Equals($root.TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)) { return $root }
    return $fullPath.TrimEnd('\', '/')
}

# Both arguments must already be normalized.
function Test-Under([string]$Path, [string]$Root) {
    if ($Path.Equals($Root, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $prefix = if ($Root.EndsWith('\')) { $Root } else { $Root + '\' }
    return $Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

# The removal side: a path with a protected name in any part (the whole list, a folder that only has the name
# "Windows" too) is never removed. Scanning and moving go by Get-ScanSkip instead.
function Test-ProtectedName([string]$Path) {
    foreach ($part in ($Path -split '[\\/]')) { if (Test-ProtectedFolderName $part) { return $true } }
    return $false
}

function Test-ProtectedFolderName([string]$Name) {
    return ($script:ProtectedNameSet.Contains($Name) -or $script:ProtectedNameRegex.IsMatch($Name))
}

# ---- Windows installations, wherever they are (not only on the drive Windows runs from)
$script:RunningWindowsFolder = $null
if ($env:SystemRoot) { try { $script:RunningWindowsFolder = Normalize-Path $env:SystemRoot } catch {} }

# A real Windows folder holds System32 with its config folder or ntoskrnl.exe. A folder that only has the name
# (Unity's Editor\Windows, GameMaker's Configs\Default\windows) is not one. Looked up once per folder per scan.
function Test-RealWindowsFolder([string]$Path) {
    $known = $false
    if ($script:RealWindowsCache.TryGetValue($Path, [ref]$known)) { return $known }
    $real = [bool]($script:RunningWindowsFolder -and $Path.TrimEnd('\').Equals($script:RunningWindowsFolder, [StringComparison]::OrdinalIgnoreCase))
    if (-not $real) {
        try {
            $system32 = [IO.Path]::Combine($Path, 'System32')
            $real = [IO.Directory]::Exists($system32) -and ([IO.Directory]::Exists([IO.Path]::Combine($system32, 'config')) -or [IO.File]::Exists([IO.Path]::Combine($system32, 'ntoskrnl.exe')))
        } catch { $real = $false }
    }
    $script:RealWindowsCache[$Path] = $real
    return $real
}

# A boot or recovery partition (the "System Reserved" drive, the EFI partition or a recovery partition given a letter,
# or a copy of one) holds bootmgr, Boot\BCD, EFI\Microsoft\Boot\BCD, Recovery\WindowsRE\Winre.wim or a $WINRE...
# marker right in it. A folder that only has one of those names is not one. Looked up once per folder per scan. A
# partition of a recovery, EFI or OEM type is one whatever it holds (Get-PartitionTypeKind).
$script:BootSignFiles = @('bootmgr', 'Boot\BCD', 'EFI\Microsoft\Boot\BCD', 'Recovery\WindowsRE\Winre.wim')
function Test-BootRoot([string]$Folder) {
    $known = $false
    if ($script:BootRootCache.TryGetValue($Folder, [ref]$known)) { return $known }
    $boot = $false
    try {
        # A recovery, EFI or OEM partition by its type: the root of its drive, or a folder it is mounted on.
        if (Get-PartitionTypeKind $Folder) { $boot = $true }
        if (-not $boot) { foreach ($sign in $script:BootSignFiles) { if ([IO.File]::Exists([IO.Path]::Combine($Folder, $sign))) { $boot = $true; break } } }
        # The pattern also matches short 8.3 names ("$ WINRE notes.txt" is $WINRE~1.TXT): only the long name counts,
        # as in Test-InstallRootListing. A drive whose root cannot be listed still gets the Recovery check below.
        if (-not $boot) { try { foreach ($marker in [IO.Directory]::EnumerateFiles($Folder, ($script:InstallPrefix + '*'))) { if ([IO.Path]::GetFileName($marker).StartsWith($script:InstallPrefix, [StringComparison]::OrdinalIgnoreCase)) { $boot = $true; break } } } catch {} }
        # Recovery\WindowsRE\Winre.wim of a recovery partition can only be read with admin rights, and the organizer
        # runs without them: at the root of a small drive, a Recovery folder (or its WindowsRE) that cannot be opened
        # counts as that sign. One that can be opened counts only with the file in it; a big drive is a data drive,
        # even when an older Windows on it left its closed Recovery folder behind.
        if (-not $boot -and [IO.Path]::GetPathRoot($Folder).Equals($Folder, [StringComparison]::OrdinalIgnoreCase)) {
            $recovery = [IO.Path]::Combine($Folder, 'Recovery')
            if ([IO.Directory]::Exists($recovery)) {
                $windowsRE = [IO.Path]::Combine($recovery, 'WindowsRE')
                if ((Test-ClosedFolder $recovery) -or ([IO.Directory]::Exists($windowsRE) -and (Test-ClosedFolder $windowsRE))) {
                    $bytes = Get-VolumeBytes $Folder
                    $boot = $bytes -gt 0 -and $bytes -le $script:RecoveryPartitionMaxBytes
                }
            }
        }
    } catch { $boot = $false }
    $script:BootRootCache[$Folder] = $boot
    return $boot
}

# True when a folder that exists cannot be opened (its listing is refused). A function of its own, so that the tests
# can stand in for a folder only an administrator can open.
function Test-ClosedFolder([string]$Path) {
    try { $entries = [IO.Directory]::EnumerateFileSystemEntries($Path).GetEnumerator(); [void]$entries.MoveNext(); return $false }
    catch { return (($_.Exception -is [UnauthorizedAccessException]) -or ($_.Exception.InnerException -is [UnauthorizedAccessException])) }
}

# The size of the drive $Root (a drive root), or -1 when it cannot be read (a network path, a drive that is not ready).
# A function of its own, so that the tests can stand in for a small recovery partition. A recovery partition is small:
# Windows' own about 1 GB, a maker's with its recovery image some 20 GB.
$script:RecoveryPartitionMaxBytes = 32GB
function Get-VolumeBytes([string]$Root) {
    try { return [long](New-Object IO.DriveInfo($Root)).TotalSize } catch { return [long]-1 }
}

# A recovery, EFI or OEM partition is known by its partition type too, whatever it holds and however big it
# is. Windows' storage classes give the type without admin rights but can take seconds, so the types are read in a
# runspace of their own and kept until the drive letters change. While they are not read, or when reading them fails,
# the boot files decide alone: the type only adds, and a read that fails never protects more.
# GPT: recovery, EFI system. MBR: 0x27 (WinRE), 0x12 (OEM), 0xEF (an EFI system partition on an MBR disk).
$script:PartitionGptKinds = @{ 'de94bba4-06d1-4d40-a16a-bfd50179d6ac' = 'recovery'; 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' = 'EFI' }
$script:PartitionMbrKinds = @{ 0x27 = 'recovery'; 0x12 = 'OEM'; 0xEF = 'EFI' }
# How long a request waits for a read that is still running: the folder browser, a check of chosen folders, and the
# start of a scan, a move or a removal. Only one start waits that long per run: after a read too slow for it, none does.
# A read with no answer after GiveUp is given up (its CIM call should stop by itself after 15 seconds).
$script:PartitionTypeWaitMs = @{ Browse = 300; Check = 2000; Job = 20000; GiveUp = 60000 }
# The read. It runs in a runspace of its own and sees nothing of this script (the tests put a stand-in here).
$script:PartitionTypeReader = {
    @(Get-CimInstance -Namespace 'root\Microsoft\Windows\Storage' -ClassName MSFT_Partition -OperationTimeoutSec 15 -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{ Paths = @($_.AccessPaths); GptType = [string]$_.GptType; MbrType = [int]$_.MbrType }
    })
}
# Access path -> kind, from the last read ($null before the first); the drive letters it was read for; the read that
# is running; whether the last read failed; whether a start already waited in vain.
$script:PartitionTypeMap = $null
$script:PartitionTypeLetters = $null
$script:PartitionTypeRead = $null
$script:PartitionTypeFailed = $false
$script:PartitionTypeLongWaitOver = $false
# Reads given up on (no answer after GiveUp): each is stopped, and let go of once it has ended. Disposing one that still
# runs would wait for it, so a later call does it (Clear-StoppedPartitionReads).
$script:PartitionTypeStopped = New-Object 'System.Collections.Generic.List[object]'

# The drive letters there are now; a function of its own, so that the tests can stand in for a change.
function Get-DriveLetterSet { return (@([IO.Directory]::GetLogicalDrives()) -join ',') }

# What a read gives: each access path (E:\, or the folder a partition is mounted on) with the kind of its partition.
function ConvertTo-PartitionTypeMap($Rows) {
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in @($Rows)) {
        if ($null -eq $row) { continue }
        $gpt = ([string]$row.GptType).Trim('{', '}', ' ').ToLowerInvariant()
        $mbr = 0
        [void][int]::TryParse([string]$row.MbrType, [ref]$mbr)
        $kind = if ($gpt -and $script:PartitionGptKinds.ContainsKey($gpt)) { $script:PartitionGptKinds[$gpt] } elseif ($script:PartitionMbrKinds.ContainsKey($mbr)) { $script:PartitionMbrKinds[$mbr] } else { $null }
        if (-not $kind) { continue }
        foreach ($accessPath in @($row.Paths)) {
            # A \\?\Volume{...}\ path names the partition, not a place in the folder tree.
            $text = [string]$accessPath
            if ([string]::IsNullOrWhiteSpace($text) -or $text.StartsWith('\\')) { continue }
            try { $map[(Normalize-Path $text)] = $kind } catch {}
        }
    }
    return , $map
}

# Takes a read that failed: no types are known, so the boot files decide alone, and one line goes to the log.
function Set-PartitionTypesFailed([string]$Problem, [string]$Letters) {
    $script:PartitionTypeMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $script:PartitionTypeLetters = $Letters
    $script:PartitionTypeFailed = $true
    Write-Log "Partition types could not be read ($Problem): boot and recovery partitions are known by their files only."
    Clear-InstallRootCache
}

# Lets go of the reads given up on that have ended since.
function Clear-StoppedPartitionReads {
    for ($i = $script:PartitionTypeStopped.Count - 1; $i -ge 0; $i--) {
        $stopped = $script:PartitionTypeStopped[$i]
        if (-not $stopped.Async.IsCompleted) { continue }
        try { $stopped.Shell.Dispose() } catch {}
        $script:PartitionTypeStopped.RemoveAt($i)
    }
}

# Starts a read when none was made yet or the drive letters changed (and again at the start of a scan, a move or a
# removal after one that failed), waits up to $WaitMs for one that is running, and takes what it gave. A start that
# takes a read made for drive letters that changed since reads again for the ones there are now. Never throws.
function Sync-PartitionTypes([int]$WaitMs = 0) {
    try {
        Clear-StoppedPartitionReads
        $isStart = $WaitMs -ge $script:PartitionTypeWaitMs.Job
        if ($isStart -and $script:PartitionTypeLongWaitOver) { $WaitMs = 0 }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        for ($round = 0; $round -lt 2; $round++) {
            $letters = Get-DriveLetterSet
            if ($null -eq $script:PartitionTypeRead -and ($null -eq $script:PartitionTypeLetters -or $script:PartitionTypeLetters -ne $letters -or ($script:PartitionTypeFailed -and $isStart -and $round -eq 0))) {
                $shell = $null
                try {
                    $shell = [PowerShell]::Create()
                    [void]$shell.AddScript($script:PartitionTypeReader.ToString())
                    $script:PartitionTypeRead = @{ Shell = $shell; Async = $shell.BeginInvoke(); Letters = $letters; Age = [Diagnostics.Stopwatch]::StartNew() }
                } catch {
                    if ($shell) { try { $shell.Dispose() } catch {} }
                    Set-PartitionTypesFailed $_.Exception.Message $letters
                    return
                }
            }
            $read = $script:PartitionTypeRead
            if ($null -eq $read) { return }
            $left = [Math]::Max(0, $WaitMs - [int]$watch.ElapsedMilliseconds)
            $done = $read.Async.IsCompleted
            if (-not $done -and $left -gt 0) { $done = $read.Async.AsyncWaitHandle.WaitOne($left) }
            if (-not $done) {
                if ($read.Age.ElapsedMilliseconds -ge $script:PartitionTypeWaitMs.GiveUp) {
                    # No answer at all: it is stopped and let go of once it has ended, and a start or new drive letters
                    # read again.
                    $script:PartitionTypeRead = $null
                    try { [void]$read.Shell.BeginStop($null, $null) } catch {}
                    [void]$script:PartitionTypeStopped.Add($read)
                    Set-PartitionTypesFailed "no answer within $([int]($script:PartitionTypeWaitMs.GiveUp / 1000)) seconds" $read.Letters
                } elseif ($isStart -and $WaitMs -gt 0) {
                    $script:PartitionTypeLongWaitOver = $true
                    Write-Log "Partition types were not read within $([int]($WaitMs / 1000)) seconds: boot and recovery partitions are known by their files only for now."
                }
                return
            }
            $script:PartitionTypeRead = $null
            $map = $null
            $problem = $null
            try {
                $rows = $read.Shell.EndInvoke($read.Async)
                if ($read.Shell.Streams.Error.Count -and -not @($rows).Count) { $problem = $read.Shell.Streams.Error[0].Exception.Message }
                else { $map = ConvertTo-PartitionTypeMap $rows }
            } catch {
                $problem = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
            } finally { try { $read.Shell.Dispose() } catch {} }
            if ($problem) { Set-PartitionTypesFailed $problem $read.Letters }
            else {
                $script:PartitionTypeFailed = $false
                $script:PartitionTypeMap = $map
                $script:PartitionTypeLetters = $read.Letters
                # What was found out about boot and recovery partitions is looked up again with the new types.
                Clear-InstallRootCache
            }
            # Drive letters that came or went while the read ran: a start reads again for the ones there are now.
            if (-not ($isStart -and $read.Letters -ne $letters)) { return }
        }
    } catch {}
}

# The kind of partition $Folder (normalized) is the root of, by its type: 'recovery', 'EFI', 'OEM' or $null. Only what
# a read gave: it never reads or waits.
function Get-PartitionTypeKind([string]$Folder) {
    $map = $script:PartitionTypeMap
    $kind = $null
    if ($null -ne $map -and $Folder -and $map.TryGetValue($Folder, [ref]$kind)) { return $kind }
    return $null
}

# What a folder is the root of: 'Windows' (a Windows installation: C:\, an older Windows on another drive, the copy of
# a whole PC inside a backup folder), 'Boot' (a boot or recovery partition), or $null. Windows comes first: a C:\ that
# also holds bootmgr is a Windows installation.
function Get-InstallKind([string]$Folder) {
    if (Test-RealWindowsFolder ([IO.Path]::Combine($Folder, 'Windows'))) { return 'Windows' }
    if (Test-BootRoot $Folder) { return 'Boot' }
    return $null
}

# The root of a Windows installation or of a boot or recovery partition: the built-in lists are left out right in
# it, and nothing right in it is moved.
function Test-InstallRoot([string]$Folder) { return [bool](Get-InstallKind $Folder) }

# Each scan, folder browse and check of chosen folders looks again.
function Clear-InstallRootCache { $script:RealWindowsCache.Clear(); $script:BootRootCache.Clear(); $script:BootPartitionCache.Clear(); $script:BootMounts = $null }

# A boot or recovery partition itself, not the copy of one inside a folder (D:\Backup\SysRes, an unpacked installer):
# a boot root that is the root of a drive, or a folder a partition is mounted on (a junction to one counts too).
# Everything on it is searched for duplicates, but nothing is moved or removed: Windows needs it to start or to repair
# itself. Copies keep the rules of a boot root: only their boot files and what is right in them stay.
function Test-BootPartitionRoot([string]$Folder) {
    $known = $false
    if ($script:BootPartitionCache.TryGetValue($Folder, [ref]$known)) { return $known }
    $partition = $false
    if ((Get-InstallKind $Folder) -eq 'Boot') {
        $partition = [IO.Path]::GetPathRoot($Folder).Equals($Folder, [StringComparison]::OrdinalIgnoreCase)
        # A link or a mount point counts; a folder a cloud provider keeps in sync does not.
        if (-not $partition) { $partition = (Get-PathKind $Folder) -eq 'link' }
    }
    $script:BootPartitionCache[$Folder] = $partition
    return $partition
}

# The partition $Folder is on, the folder itself or one above it, or $null. Reads each folder on the way up once. A
# folder that really is on one, reached through a junction or a subst drive (C:\J or X:\ for E:\OEM), counts as on it:
# it is returned itself, so that everything below it is on the partition too.
function Find-BootPartition([string]$Folder) {
    $start = Normalize-Path $Folder
    $current = $start
    while ($current) {
        if (Test-BootPartitionRoot $current) { return $current }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    $id = Get-PhysicalId $start
    if (-not $id -or -not $id.Real) { return $null }
    # Windows gives a whole drive as "X:": its backslash comes back.
    $real = if ($id.Real -match '^[A-Za-z]:$') { $id.Real + '\' } else { $id.Real }
    if ($real.Equals($start, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    $current = $real
    while ($current) {
        if (Test-BootPartitionRoot $current) { return $start }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    return $null
}

# The partition $Path (normalized) is on, or $null; quick enough for every duplicate. A drive is looked up once. A
# mounted one is found above the chosen folders only: the scan never goes through a mount point (or a link), so
# nothing else it reads can be on one.
function Get-BootPartitionOf([string]$Path) {
    $root = [IO.Path]::GetPathRoot($Path)
    if ($root -and (Test-BootPartitionRoot $root)) { return $root }
    if ($null -eq $script:BootMounts) {
        $mounts = New-Object 'System.Collections.Generic.List[string]'
        foreach ($chosen in $script:ScanRoots) {
            $found = $null
            # One that cannot be looked up is kept on the safe side: as if it were on a partition.
            try { $found = Find-BootPartition ([string]$chosen) } catch { $found = [string]$chosen }
            if ($found -and -not $mounts.Contains($found)) { [void]$mounts.Add($found) }
        }
        $script:BootMounts = $mounts
    }
    foreach ($mount in $script:BootMounts) { if (Test-Under $Path $mount) { return $mount } }
    return $null
}

# Is the folder whose entries are $Children the root of a Windows installation or of a boot or recovery partition?
# Only an entry with one of the telling names is looked at more closely, so other folders cost no extra reads.
function Test-InstallRootListing([string]$Folder, $Children) {
    foreach ($child in $Children) {
        $name = $child.Name
        if ($child -is [IO.DirectoryInfo]) {
            # A link or an online-only folder is not looked into; a folder a cloud provider keeps in sync is (the copy of a
            # PC kept in OneDrive). Only the entries with a telling name cost a read.
            if ($name -ne 'Windows' -and $name -ne 'Boot' -and $name -ne 'EFI' -and $name -ne 'Recovery') { continue }
            if (((Get-EntryAttributes $child) -band $script:KindBits) -and (Get-PathKind $child.FullName) -ne 'cloud') { continue }
            if ($name -eq 'Windows') { if (Test-RealWindowsFolder $child.FullName) { return $true } }
            elseif ($name -eq 'Boot' -or $name -eq 'EFI' -or $name -eq 'Recovery') { if (Test-BootRoot $Folder) { return $true } }
        } elseif ($name -eq 'bootmgr' -or $name.StartsWith($script:InstallPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            if (Test-BootRoot $Folder) { return $true }
        }
    }
    return $false
}

# The Windows installation a folder belongs to: the folder itself or the nearest folder above it that is the root
# of one, or $null.
function Get-InstallRootOf([string]$Path) {
    $current = Normalize-Path $Path
    while ($current) {
        if (Test-InstallRoot $current) { return $current }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    return $null
}

# What Get-ScanSkip needs to know about the folder whose entries it judges: is it a drive, and the nearest root of a
# Windows installation or of a boot or recovery partition at or above it (Kind: which of the two).
function New-SkipContext([string]$Folder, [bool]$IsInstallRoot, [string]$InstallRoot) {
    $kind = if ($InstallRoot) { Get-InstallKind $InstallRoot } else { $null }
    return @{ Folder = $Folder; IsDriveRoot = [IO.Path]::GetPathRoot($Folder).Equals($Folder, [StringComparison]::OrdinalIgnoreCase); IsInstallRoot = $IsInstallRoot; InstallRoot = $InstallRoot; Kind = $kind }
}

# The Windows installation whose Users folder $Folder is (J:\Users of J:\, Backup\Old PC\Users of a copied PC), or
# $null. Judged by the folder's own place, not by the nearest root: a boot sign in Users or Users\<name> (a stray
# bootmgr) makes a nearer root, and the profile rules still hold.
function Get-UsersFolderRoot([string]$Folder) {
    $trimmed = $Folder.TrimEnd('\')
    if (-not [IO.Path]::GetFileName($trimmed).Equals('Users', [StringComparison]::OrdinalIgnoreCase)) { return $null }
    $root = [IO.Path]::GetDirectoryName($trimmed)
    if ($root -and (Get-InstallKind $root) -eq 'Windows') { return $root }
    return $null
}
function Get-SkipContext([string]$Folder) {
    $normalized = Normalize-Path $Folder
    $installRoot = Get-InstallRootOf $normalized
    return New-SkipContext $normalized ([bool]($installRoot -and $installRoot.Equals($normalized, [StringComparison]::OrdinalIgnoreCase))) $installRoot
}

# THE one place that decides what a scan leaves out, for scanning, moving, the folder browser, choosing folders to
# scan and the move check before each move: why the entry $Name of $Folder is left out, or $null. Removal is stricter
# still (Test-ProtectedName). Hidden system entries inside a Windows installation are left out by the scan itself.
#   - AppData, System Volume Information, $RECYCLE.BIN, WindowsApps, .Trash-N (and names added in the settings): any depth.
#   - Right in the root of a Windows installation or of a boot or recovery partition: Windows, Program Files,
#     ProgramData, Recovery, Boot, EFI... and pagefile.sys, bootmgr..., and every name that starts with $WINRE.
#   - At the top of every drive: Program Files, Program Files (x86), WpSystem, and SkipAtDriveRoot from the settings.
#   - In a Windows installation: Users\Default, and the registry files right in each Users\<name>.
function Get-ScanSkip([string]$Folder, [string]$Name, [bool]$IsDirectory, $Context) {
    if ($IsDirectory) {
        if ($script:AnyDepthNameSet.Contains($Name) -or $script:ProtectedNameRegex.IsMatch($Name)) { return 'Protected Windows folder' }
        if ($Context.IsInstallRoot -and ($script:InstallFolderSet.Contains($Name) -or $Name.StartsWith($script:InstallPrefix, [StringComparison]::OrdinalIgnoreCase))) { return (Get-InstallPartReason $Context) }
        if ($Context.IsDriveRoot) {
            if ($script:DriveRootProgramSet.Contains($Name)) { return 'Program folder at the top of a drive (not scanned)' }
            if ($script:DriveRootSkipSet.Contains($Name)) { return 'Windows system folder (not scanned)' }
        }
        if ($Context.InstallRoot -and $Name -eq 'Default' -and (Get-UsersFolderRoot $Folder)) { return 'Template of new Windows user profiles (not scanned)' }
        return $null
    }
    if ($Context.IsInstallRoot -and ($script:InstallFileSet.Contains($Name) -or $Name.StartsWith($script:InstallPrefix, [StringComparison]::OrdinalIgnoreCase))) { return (Get-InstallPartReason $Context) }
    if ($Context.InstallRoot -and $script:ProfileHiveRegex.IsMatch($Name) -and (Get-UsersFolderRoot ([IO.Path]::GetDirectoryName($Folder.TrimEnd('\'))))) { return 'Registry file of a Windows user profile (not scanned)' }
    return $null
}
function Get-InstallPartReason($Context) {
    if ($Context.Kind -eq 'Boot') { return 'Part of a boot or recovery partition (not scanned)' }
    return 'Part of the Windows installation (not scanned)'
}

# Get-ScanSkip for a whole path: the reason for the first part of it that a scan leaves out, or $null.
function Get-SystemPathReason([string]$Path, [bool]$IsDirectory) {
    $normalized = Normalize-Path $Path
    $folder = [IO.Path]::GetPathRoot($normalized)
    if ($normalized.Length -le $folder.Length) { return $null }
    $parts = $normalized.Substring($folder.Length).Split('\')
    $installRoot = $null
    for ($i = 0; $i -lt $parts.Length; $i++) {
        $isInstallRoot = Test-InstallRoot $folder
        if ($isInstallRoot) { $installRoot = $folder }
        $reason = Get-ScanSkip $folder $parts[$i] ($IsDirectory -or $i -lt $parts.Length - 1) (New-SkipContext $folder $isInstallRoot $installRoot)
        if ($reason) { return $reason }
        $folder = [IO.Path]::Combine($folder, $parts[$i])
    }
    return $null
}

# A Windows user profile (Users\<name> of any Windows installation): it holds that Windows' registry files, so it
# never moves as a whole. Returns the reason, or $null.
function Get-ProfileFolderReason([string]$Path) {
    $parent = [IO.Path]::GetDirectoryName((Normalize-Path $Path))
    $root = if ($parent) { Get-UsersFolderRoot $parent } else { $null }
    if ($root) { return "A Windows user profile (it holds the registry files of the Windows in $root): never moved as a whole; its items can be sorted one by one" }
    return $null
}

# The size of a folder the scan does not look into (a dot folder, a hidden system folder inside a Windows
# installation), so that the item holding it moves with the size the move check finds (Get-FolderSize).
# Problem names a link inside (the move check refuses one) or a folder that cannot be read.
function Measure-SkippedFolder([string]$Path) {
    if (Test-LeftOutPath $Path) { return [pscustomobject]@{ Bytes = [long]0; Problem = "Its path holds $(Get-LeftOutWhat $Path) (not compared): $Path" } }
    [long]$total = 0
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    try {
        while ($pending.Count -gt 0) {
            $folder = $pending.Pop()
            $children = ([IO.DirectoryInfo]$folder).GetFileSystemInfos()
            $kinds = Get-ListingKinds $folder $children
            foreach ($child in $children) {
                # A folder you excluded from the scan (inside a dot folder, say) is never read: the item that holds it
                # never moves, as when the scan meets one.
                if (($child -is [IO.DirectoryInfo]) -and $script:ScanExcludedSet.Count -and $script:ScanExcludedSet.Contains($child.FullName)) { return [pscustomobject]@{ Bytes = $total; Problem = "Holds $($child.FullName), which you excluded from the scan" } }
                if ($kinds.Count -and $kinds.ContainsKey($child.Name)) { return [pscustomobject]@{ Bytes = $total; Problem = (Get-KindStop $kinds[$child.Name] $child.FullName) } }
                # A name ending in a dot or a space, or one Windows reserves for a device, is never opened
                # (Test-LeftOutName): listed, a folder with one would list the folder or device Windows opens in its place.
                # The move check stops at it too (Get-FolderSize).
                if (Test-LeftOutName $child.Name) { return [pscustomobject]@{ Bytes = $total; Problem = "Holds $(Get-LeftOutWhat $child.Name) (not compared): $($child.FullName)" } }
                if ($child -is [IO.DirectoryInfo]) { $pending.Push($child.FullName) } else { $total += [long]$child.Length }
            }
        }
    } catch { return [pscustomobject]@{ Bytes = $total; Problem = "A subfolder could not be read: $Path" } }
    return [pscustomobject]@{ Bytes = $total; Problem = $null }
}

$script:OrganizerFolder = Normalize-Path $script:AppRoot
$script:OrganizerFiles = New-Object 'System.Collections.Generic.List[string]'
foreach ($organizerFile in @($script:AppScript, (Join-Path $script:AppRoot 'Start File Organizer.bat')) + @($script:PartFiles)) {
    if (-not [string]::IsNullOrWhiteSpace($organizerFile)) { [void]$script:OrganizerFiles.Add((Normalize-Path $organizerFile)) }
}
# Everything the organizer makes stays in its own folder: deleting the folder removes it all. (Organize-Files.ps1
# stops when it is not run from its file, so its folder is always known here.)
$script:ReportFolder = Join-Path $script:AppRoot 'Reports'
$script:HashCachePath = Join-Path $script:AppRoot 'Data\hash-cache.tsv'
foreach ($folder in @($script:ReportFolder, (Split-Path $script:HashCachePath))) {
    if (-not (Test-Path -LiteralPath $folder)) { [void](New-Item -ItemType Directory -Path $folder) }
}
$script:SessionStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:LogPath = Join-Path $script:ReportFolder ("FileOrganizer-$($script:SessionStamp).log")

# A line that says something went wrong (a warning, a stop for a broken file, a failure, something that could not be
# done) makes this run's log worth sending with the testing data (Test-TestingWorth). The lines of the effective
# settings are indented and hold the tester's own words, so they never count. Nor does a count in a step's summary,
# whatever the number ("0 could not be read", "12 could not be read"): in steps 2 and 3 (Scan.ps1) and in the check of
# zipped books (Organize.ps1) each such file has a line of its own as well ("Could not read '<path>'", "Could not hash
# '<path>'"), and that one counts. A zipped book's copy that is only online is counted there without a line: it is left
# unread on purpose.
$script:LogProblem = $false
$script:ProblemLineRegex = New-Object regex '^(?!\s)(?:WARNING\b|STOPPED:|The organizer stopped\b|Interrupted move found\b|.*(?<!\d\s)\b(?:failed|could not|cannot|were not read)\b)', 'IgnoreCase'
function Write-Log([string]$Text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Text
    try { [IO.File]::AppendAllText($script:LogPath, $line + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch {}
    if (-not $script:LogProblem -and $script:ProblemLineRegex.IsMatch($Text)) { $script:LogProblem = $true }
}

function Add-Report([string]$Text) {
    [void]$script:OpLog.Add($Text)
    Write-Host $Text
    Write-Log $Text
}

function Format-Bytes([double]$Bytes) {
    $units = @('B', 'KB', 'MB', 'GB', 'TB'); $i = 0
    while ($Bytes -ge 1024 -and $i -lt $units.Count - 1) { $Bytes /= 1024; $i++ }
    if ($i -eq 0) { return '{0:N0} {1}' -f $Bytes, $units[$i] }
    return '{0:N1} {1}' -f $Bytes, $units[$i]
}

# True for the organizer's own files and for any folder that is or contains the organizer folder.
function Test-OrganizerPath([string]$NormalizedPath) {
    foreach ($file in $script:OrganizerFiles) {
        if ($NormalizedPath.Equals($file, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return [bool]($script:OrganizerFolder -and (Test-Under $script:OrganizerFolder $NormalizedPath))
}

# Folders too broad to protect as a whole: a program started from the Desktop must not block the
# whole Desktop. The program file itself stays protected.
function Get-BroadFolders {
    $list = New-Object 'System.Collections.Generic.List[string]'
    $userFolders = @($HOME, $script:Desktop, (Join-Path $HOME 'Downloads')) + @('MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos' | ForEach-Object { [Environment]::GetFolderPath($_) })
    foreach ($candidate in $userFolders) {
        if (-not [string]::IsNullOrWhiteSpace($candidate)) { try { [void]$list.Add((Normalize-Path $candidate)) } catch {} }
    }
    return ,$list
}

function Add-ProtectedRoot([string]$Path, [System.Collections.Generic.List[string]]$Roots, $Broad) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $candidate = $Path.Trim().Trim('"')
    if (-not [IO.Path]::IsPathRooted($candidate)) { return }
    try {
        $full = Normalize-Path $candidate
        if ($full.Equals((Normalize-Path ([IO.Path]::GetPathRoot($full))), [StringComparison]::OrdinalIgnoreCase)) { return }
        foreach ($broadFolder in $Broad) { if ($full.Equals($broadFolder, [StringComparison]::OrdinalIgnoreCase)) { return } }
        if (-not $Roots.Contains($full)) { [void]$Roots.Add($full) }
    } catch {
        Write-Log "Could not interpret a protected application path '$candidate': $($_.Exception.Message)"
    }
}

# The three values of every application under one Uninstall key, read-only. Every registry key opened here is closed
# right after it is read, also when reading fails: the registry provider (Get-ChildItem, Get-ItemProperty) hands out an
# open key per application and leaves each one open until a garbage collection, about 300 handles per call.
# Returns $null when the Uninstall key does not exist. A key that cannot be read throws, as it always did.
function Read-UninstallEntries([string]$RegistryPath) {
    if ($RegistryPath -notmatch '^Registry::(HKEY_LOCAL_MACHINE|HKEY_CURRENT_USER)\\(.+)$') { throw "Not a registry path: $RegistryPath" }
    $base = if ($matches[1] -eq 'HKEY_LOCAL_MACHINE') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $parent = $base.OpenSubKey($matches[2], $false)
    if ($null -eq $parent) { return $null }
    try {
        $entries = New-Object 'System.Collections.Generic.List[object]'
        foreach ($name in $parent.GetSubKeyNames()) {
            $key = $parent.OpenSubKey($name, $false)
            if ($null -eq $key) { continue }
            try {
                [void]$entries.Add([pscustomobject]@{ InstallLocation = $key.GetValue('InstallLocation'); DisplayIcon = $key.GetValue('DisplayIcon'); UninstallString = $key.GetValue('UninstallString') })
            } finally { $key.Dispose() }
        }
        return ,$entries
    } finally { $parent.Dispose() }
}

# ---------------------------------------------------------------- questions to Windows (S41)
# What the organizer asks Windows' management service (WMI): the running programs, and the drives. WMI can be busy or
# stuck, and the server answers one request at a time, so a question runs in a runspace of its own with a time limit.
# While it waits, the server answers the page's ping and its waiting line, and holds every other request, answered in
# order once the wait has ended (Receive-RequestsWhileWaiting). With no answer within the limit the question is given up:
# it is stopped and let go of once it has ended (as the partition reads are), and the caller is told why, as on any
# failure. For as long as the limit after a give-up, and until the question given up on has ended, a new one fails at
# once: one stuck service holds up one wait, not one per question (a removal asks once per empty folder).
$script:WindowsQueryLimitMs = 120000
$script:WindowsQuerySliceMs = 200
# The question. It runs in a runspace of its own and sees nothing of this script (the tests put a stand-in here). CIM's
# own limit ($Seconds) is 15 seconds past the organizer's, so the organizer's comes first, and CIM's ends a question
# whose stop does not.
$script:WindowsQueryRunner = {
    param([string]$ClassName, [string]$Filter, [int]$Seconds)
    if ($Filter) { @(Get-CimInstance -ClassName $ClassName -Filter $Filter -OperationTimeoutSec $Seconds -ErrorAction Stop) }
    else { @(Get-CimInstance -ClassName $ClassName -OperationTimeoutSec $Seconds -ErrorAction Stop) }
}
# The runspace the questions run in (kept between them, and replaced after one is given up); the last give-up (since
# when, and the limit then, which is also how long no question is asked); the wait going on (what it waits for, and
# since when); the questions given up on.
$script:WindowsQueryRunspace = $null
$script:WindowsQueryGaveUp = $null
$script:WindowsWait = $null
$script:WindowsQueryStopped = New-Object 'System.Collections.Generic.List[object]'

# The page's waiting line while a question waits, or $null.
function Get-WaitingText {
    $wait = $script:WindowsWait
    if ($null -eq $wait) { return $null }
    return "Waiting for Windows to $($wait.Task)... $([int][Math]::Floor($wait.Watch.Elapsed.TotalSeconds)) s"
}

# The limit in words: "2 minutes", "1 minute", "30 seconds".
function Get-WindowsLimitText([int]$LimitMs) {
    $count = if ($LimitMs -ge 60000 -and $LimitMs % 60000 -eq 0) { $LimitMs / 60000; $word = 'minute' } else { [Math]::Ceiling($LimitMs / 1000); $word = 'second' }
    return "$count $word$(if ($count -ne 1) { 's' })"
}

function Get-WindowsStuckText([string]$Task, [int]$LimitMs) {
    return "Windows did not $Task within $(Get-WindowsLimitText $LimitMs): its management service (WMI) is busy or stuck. Nothing was changed; try again later, or restart Windows if it keeps happening."
}

# Why a question is not asked at all, so soon after one was given up on (or while that one still runs).
function Get-WindowsRestText([int]$LimitMs) {
    return "Windows did not answer the organizer's last question within $(Get-WindowsLimitText $LimitMs): its management service (WMI) is busy or stuck, so it is not asked again for now. Nothing was changed; try again in a few minutes, or restart Windows if it keeps happening."
}

# Lets go of the questions given up on that have ended since, with their runspace.
function Clear-StoppedWindowsQueries {
    for ($i = $script:WindowsQueryStopped.Count - 1; $i -ge 0; $i--) {
        $stopped = $script:WindowsQueryStopped[$i]
        if (-not $stopped.Async.IsCompleted) { continue }
        try { $stopped.Shell.Dispose() } catch {}
        try { $stopped.Runspace.Dispose() } catch {}
        $script:WindowsQueryStopped.RemoveAt($i)
    }
}

# Asks Windows for the instances of one CIM class (with a filter, or all), as Get-CimInstance with -ErrorAction Stop
# does: returns them, or throws its error. $Task says what the wait is for, in the page's waiting line and in the error
# after the time limit ("list the running programs").
function Invoke-WindowsQuery([string]$Task, [string]$ClassName, [string]$Filter = '') {
    Clear-StoppedWindowsQueries
    $limitMs = [int]$script:WindowsQueryLimitMs
    $gaveUp = $script:WindowsQueryGaveUp
    if (($gaveUp -and $gaveUp.Watch.ElapsedMilliseconds -lt $gaveUp.LimitMs) -or $script:WindowsQueryStopped.Count) {
        throw (Get-WindowsRestText $(if ($gaveUp) { $gaveUp.LimitMs } else { $limitMs }))
    }
    if ($null -eq $script:WindowsQueryRunspace) {
        $script:WindowsQueryRunspace = [RunspaceFactory]::CreateRunspace()
        $script:WindowsQueryRunspace.Open()
    }
    $shell = [PowerShell]::Create()
    $shell.Runspace = $script:WindowsQueryRunspace
    [void]$shell.AddScript($script:WindowsQueryRunner.ToString()).AddArgument($ClassName).AddArgument($Filter).AddArgument([int][Math]::Max(1, [Math]::Ceiling($limitMs / 1000)) + 15)
    $outer = $script:WindowsWait
    # A connection left with nothing sent after an earlier wait is watched again in this one.
    if ($null -eq $outer) { Resume-WaitConnections }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $async = $shell.BeginInvoke()
        $script:WindowsWait = @{ Task = $Task; Watch = $watch }
        while (-not $async.IsCompleted) {
            if ($watch.ElapsedMilliseconds -ge $limitMs) {
                # Given up: stopped, and let go of once it has ended (disposing one that still runs would wait for it).
                try { [void]$shell.BeginStop($null, $null) } catch {}
                [void]$script:WindowsQueryStopped.Add(@{ Shell = $shell; Async = $async; Runspace = $script:WindowsQueryRunspace })
                $script:WindowsQueryRunspace = $null
                $script:WindowsQueryGaveUp = @{ Watch = [Diagnostics.Stopwatch]::StartNew(); LimitMs = $limitMs }
                $shell = $null
                Write-Log "Windows did not $Task within $(Get-WindowsLimitText $limitMs): the question was given up."
                throw (Get-WindowsStuckText $Task $limitMs)
            }
            [void]$async.AsyncWaitHandle.WaitOne([Math]::Min([int]$script:WindowsQuerySliceMs, [Math]::Max(1, $limitMs - [int]$watch.ElapsedMilliseconds)))
            Receive-RequestsWhileWaiting
        }
        try { $rows = $shell.EndInvoke($async) }
        catch {
            # The question's own error, as the caller would have had it from Get-CimInstance.
            $problem = $_.Exception
            while ($problem -is [Management.Automation.MethodInvocationException] -and $problem.InnerException) { $problem = $problem.InnerException }
            throw $problem
        }
        # Answered: a give-up before it no longer counts. One by one, as Get-CimInstance gives them (callers take them with @()).
        $script:WindowsQueryGaveUp = $null
        return $rows
    } finally {
        $script:WindowsWait = $outer
        if ($shell) { $shell.Dispose() }
        if ($null -eq $outer) { Close-WaitConnections }
    }
}

# Folders and files of running programs and installed applications. Nothing inside them is touched.
function Get-ProtectedRoots {
    $roots = New-Object 'System.Collections.Generic.List[string]'
    $broad = Get-BroadFolders
    try {
        $processes = @(Invoke-WindowsQuery 'list the running programs' 'Win32_Process')
    } catch {
        throw "Cannot inspect running processes safely: $($_.Exception.Message)"
    }
    foreach ($process in $processes) {
        if (-not [string]::IsNullOrWhiteSpace($process.ExecutablePath)) {
            Add-ProtectedRoot ([IO.Path]::GetDirectoryName($process.ExecutablePath)) $roots $broad
            Add-ProtectedRoot $process.ExecutablePath $roots $broad
        }
    }
    $registryPaths = @(
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'Registry::HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($registryPath in $registryPaths) {
        try {
            $apps = Read-UninstallEntries $registryPath
            if ($null -eq $apps) { continue }
            foreach ($app in $apps) {
                Add-ProtectedRoot $app.InstallLocation $roots $broad
                foreach ($valueName in @('DisplayIcon', 'UninstallString')) {
                    $value = [string]$app.$valueName
                    if ([string]::IsNullOrWhiteSpace($value)) { continue }
                    $exe = $null
                    if ($value -match '^\s*"([^"]+\.exe)"') { $exe = $matches[1] }
                    elseif ($value -match '^\s*(.+?\.exe)(?:,\d+)?(?:\s|$)') { $exe = $matches[1].Trim('"') }
                    if ($exe) {
                        Add-ProtectedRoot ([IO.Path]::GetDirectoryName($exe)) $roots $broad
                        Add-ProtectedRoot $exe $roots $broad
                    }
                }
            }
        } catch {
            throw "Cannot inspect installed-application registry data safely at '$registryPath': $($_.Exception.GetBaseException().Message)"
        }
    }
    return ,$roots
}

# Only protected roots inside the scanned folders matter while scanning; a short list keeps it fast.
function Get-LocalRoots($Roots) {
    $local = New-Object 'System.Collections.Generic.List[string]'
    foreach ($root in $Roots) {
        foreach ($scanRoot in $script:ScanRoots) { if (Test-Under $root $scanRoot) { [void]$local.Add($root); break } }
    }
    return ,$local
}

# The protected roots that hold a chosen folder (D:\Apps\Foo is installed or running, D:\Apps\Foo\data is chosen). They are
# kept apart from Get-LocalRoots: the scan skips what is inside a local root, but a chosen folder is still read and
# compared. Nothing in it is moved or removed.
function Get-AncestorRoots($Roots) {
    $above = New-Object 'System.Collections.Generic.List[string]'
    foreach ($root in $Roots) {
        if ([string]::IsNullOrWhiteSpace([string]$root)) { continue }
        foreach ($scanRoot in $script:ScanRoots) {
            if ((Test-Under $scanRoot $root) -and -not ([string]$scanRoot).TrimEnd('\').Equals(([string]$root).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { [void]$above.Add($root); break }
        }
    }
    return ,$above
}

# What removal, moving, locks and groups guard: the protected roots inside the chosen folders and those holding them.
function Get-GuardRoots($Roots) {
    $guard = New-Object 'System.Collections.Generic.List[string]'
    foreach ($root in (Get-LocalRoots $Roots)) { [void]$guard.Add($root) }
    foreach ($root in (Get-AncestorRoots $Roots)) { if (-not $guard.Contains($root)) { [void]$guard.Add($root) } }
    return ,$guard
}

# Worked out again when step 4 begins: a program started or an app installed after the scan began is guarded too.
# When that fails, the log says why and the list made when the scan started stays (a scan does not start without one),
# so nothing is guarded less than then; removing and moving read the list again before they act, and refuse when they
# cannot. A path that cannot be read is logged where it is read (Add-ProtectedRoot). A folder that cannot be added here
# is logged with its full path, and the scan then stops as it always did ("Scan failed"), so it is never left unguarded.
function Update-GuardRoots {
    if (-not $script:Job) { return }
    try { $guard = Get-GuardRoots (Get-ProtectedRoots) }
    catch {
        Write-Log "WARNING: Running programs and installed apps could not be read again when comparing began, so the list from the start of the scan stays in use: $($_.Exception.Message)"
        return
    }
    $script:Job.GuardRoots = $guard
    foreach ($root in $guard) {
        if (-not $root) { continue }
        try { [void]$script:LockRootSet.Add(([string]$root).TrimEnd('\')) }
        catch {
            # The folder in quotes, as in "Could not read '...'": the testing zip then codes it whole, not with the words after it.
            Write-Log "WARNING: A folder of a running program or installed app could not be added to the protected folders, so the scan stops: '$root': $($_.Exception.Message)"
            throw
        }
    }
}

# The protected root that holds a folder (the folder is not the root itself), from the guard list of the scan, or $null.
function Get-GuardHolder([string]$Path) {
    if (-not $script:Job -or -not $script:Job.GuardRoots) { return $null }
    $trimmed = $Path.TrimEnd('\')
    foreach ($root in $script:Job.GuardRoots) {
        if ((Test-Under $trimmed $root) -and -not $trimmed.Equals(([string]$root).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { return $root }
    }
    return $null
}

# The running Windows' Users folder (ProfileList's ProfilesDirectory, or the parent of this profile), '' when it cannot
# be found. Read once. The tests stand in for the registry with $script:UsersFolderReader and for the folder list with
# $script:UserProfileReader (given the Users folder), and clear $script:UsersFolderCache.
$script:UsersFolderReader = $null
$script:UserProfileReader = $null
$script:UsersFolderCache = $null
function Get-UsersFolder {
    if ($null -ne $script:UsersFolderCache) { return $script:UsersFolderCache }
    $found = $null
    try {
        $raw = if ($script:UsersFolderReader) { & $script:UsersFolderReader } else { (Get-ItemProperty -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -Name ProfilesDirectory -ErrorAction Stop).ProfilesDirectory }
        if ($raw) { $found = (Normalize-Path ([Environment]::ExpandEnvironmentVariables([string]$raw))).TrimEnd('\') }
    } catch {}
    if (-not $found -and $env:USERPROFILE) { try { $found = (Normalize-Path (Split-Path -Parent $env:USERPROFILE)).TrimEnd('\') } catch {} }
    $script:UsersFolderCache = [string]$found
    return $script:UsersFolderCache
}

# Every other account's profile in the Users folder (Public and Default too) and its standard user folders are locked
# like the current user's: the folder itself, or a folder that holds one. Only the running Windows' Users folder counts:
# an old copy of one on another drive (J:\Users\<name>) is an ordinary folder. The list is read from the disk at most once
# a minute (a new account shows up then), not for every folder asked about; the tests clear $script:OtherProfileCache.
$script:OtherProfileCache = $null
function Get-OtherProfileFolders([string]$Users) {
    $cache = $script:OtherProfileCache
    if ($cache -and $cache.Users -eq $Users -and ([DateTime]::UtcNow - $cache.At).TotalSeconds -lt 60) { return $cache.List }
    $profiles = if ($script:UserProfileReader) { @(& $script:UserProfileReader $Users) } else { try { @([IO.Directory]::GetDirectories($Users + '\')) } catch { @() } }
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($profile in $profiles) {
        if (-not $profile) { continue }
        $root = ([string]$profile).TrimEnd('\')
        [void]$list.Add($root)
        foreach ($name in 'Desktop', 'Documents', 'Downloads', 'Music', 'Pictures', 'Videos') { [void]$list.Add("$root\$name") }
    }
    $script:OtherProfileCache = @{ Users = $Users; At = [DateTime]::UtcNow; List = $list }
    return $list
}

function Get-OtherProfileReason([string]$Trimmed) {
    $users = Get-UsersFolder
    # A Users folder that is a whole drive is not taken for one: every folder on it would be locked.
    if (-not $users -or $users -match '^[A-Za-z]:$') { return $null }
    # The Users folder itself, or a folder that holds it (a drive).
    if (Test-Under $users $Trimmed) { return $true }
    if (-not (Test-Under $Trimmed $users)) { return $null }
    foreach ($locked in (Get-OtherProfileFolders $users)) {
        if (Test-Under $locked $Trimmed) { return $true }
    }
    return $null
}
# A folder that is one of the Windows user folders (the profile, Desktop, Downloads, Documents, Pictures, Music, Videos) or
# holds one (the Users folder, a drive): never removed as a whole. Read from the folders the scan took, or from Windows when
# no scan has run yet (results saved before a restart).
function Get-UserFolderReason([string]$Path) {
    $trimmed = $Path.TrimEnd('\')
    $folders = @($script:UserFolders | Where-Object { $_ })
    if (-not $folders.Count) { $broad = Get-BroadFolders; $folders = @($broad | Where-Object { $_ }) }
    foreach ($folder in $folders) {
        if ($folder -and (Test-Under ([string]$folder).TrimEnd('\') $trimmed)) { return 'a Windows user folder (or holds one): never removed as a whole' }
    }
    if (Get-OtherProfileReason $trimmed) { return 'a Windows user folder (or holds one): never removed as a whole' }
    return $null
}

# Why an item must not be moved (or, with $ForRemoval, removed), or $null. Moves go by what a scan leaves out
# (Get-ScanSkip); removal is stricter: a protected name anywhere in the path, even on a folder that only has it.
# Nothing on a boot or recovery partition is moved or removed, though the scan reads it (Get-BootPartitionOf). Nor is
# what a cloud provider keeps in sync; the scan reads that too, so it asks without $WithSync.
function Get-ProtectionReason([string]$Path, [bool]$IsDirectory, $Roots, [bool]$ForRemoval = $false, [bool]$WithSync = $true) {
    $normalized = Normalize-Path $Path
    if ($ForRemoval -and (Test-ProtectedName $normalized)) { return 'Protected Windows folder' }
    $system = Get-SystemPathReason $normalized $IsDirectory
    if ($system) { return $system }
    if (Get-BootPartitionOf $normalized) { return $script:BootPartitionReason }
    if ($ForRemoval -and $IsDirectory) { $userFolder = Get-UserFolderReason $normalized; if ($userFolder) { return "Is $userFolder" } }
    if (Test-OrganizerPath $normalized) { return 'Is or contains this organizer' }
    foreach ($root in $Roots) {
        if (Test-Under $normalized $root) { return "Belongs to a running program or installed app ($root)" }
        if ($IsDirectory -and (Test-Under $root $normalized)) { return "Contains a running program or installed app ($root)" }
    }
    # A cloud provider keeps it in sync (OneDrive and the like), or it holds a sync root, or it is online-only: read on the
    # disk now, with every folder above it, so it counts even where the sync roots Windows lists do not say so.
    if (-not $WithSync) { return $null }
    $synced = Get-SyncReason $normalized $IsDirectory $true
    if ($synced) { return $synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1) }
    return $null
}

function Get-ProtectingRoot([string]$Path, $Roots) {
    $normalized = Normalize-Path $Path
    foreach ($root in $Roots) { if (Test-Under $normalized $root) { return $root } }
    return $null
}

