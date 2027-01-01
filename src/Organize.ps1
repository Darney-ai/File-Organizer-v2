# ---------------------------------------------------------------- classification

function Get-Classification($Top) {
    if (-not $Top.IsDirectory) {
        $extension = [IO.Path]::GetExtension($Top.Name).ToLowerInvariant()
        # A disk image is a program's installer as often as a game (an Office .iso, a game's .iso): you choose,
        # with Applications as the best guess and Games offered.
        if ($extension -eq '.iso' -or $extension -eq '.img') {
            return [pscustomobject]@{ Category = 'Applications'; Score = 50; Sure = $false; Reasons = @("disk image ($extension): a program's installer or a game"); Choices = @(
                [pscustomobject]@{ Name = 'Applications'; Score = 50; Reasons = @("disk image ($extension), most often a program's installer") }
                [pscustomobject]@{ Name = 'Games'; Score = 40; Reasons = @("disk image ($extension) of a game") }
                [pscustomobject]@{ Name = 'Other'; Score = 0; Reasons = @('none of the above') }) }
        }
        $category = Get-Category $Top.Name
        $reason = "file type $extension"
        if ($extension -eq '.zip') {
            if ($category -ne 'Other') { $reason = "zip named like a $($category.ToLowerInvariant().TrimEnd('s')) (before .zip)" }
            # Rule 2 of zipped books (a look inside, Storage.ps1) was done for every plain-named zip before this (Invoke-ZipLookPass).
            elseif ($script:ZipLooked.ContainsKey([string]$Top.Path)) {
                $look = $script:ZipLooked[[string]$Top.Path]
                $category = $look.Category
                $reason = "zip that holds $(if ($category -eq 'Books') { 'only book files' } else { 'one document' }) ($(@($look.Extensions) -join ' '))"
            }
        }
        return [pscustomobject]@{ Category = $category; Score = 100; Sure = $true; Reasons = @($reason); Choices = @() }
    }
    $stats = $Top.Stats
    if ($Top.FileCount -eq 0) {
        return [pscustomobject]@{ Category = 'Other'; Score = 100; Sure = $true; Reasons = @('empty folder'); Choices = @() }
    }
    $size = [Math]::Max([double]1, [double]$Top.Size)
    $share = @{}
    foreach ($category in $script:Categories) { $share[$category] = [long]$stats.CategoryBytes[$category] / $size }
    $scores = [ordered]@{}
    $reasons = @{}
    foreach ($category in $script:Categories) { $scores[$category] = 0; $reasons[$category] = New-Object 'System.Collections.Generic.List[string]' }

    # A game or program found in step 4: the item itself, or what most of it holds.
    $units = if ($script:TopUnits) { $script:TopUnits[$Top.Id] } else { $null }
    # A folder right inside a folder of games that nothing else names (saves, screenshots, a game's archives) goes with
    # the games for sure, whatever its pictures or music weigh.
    if ($units -and $units.Self -eq 'Game' -and $units.SelfGames) {
        return [pscustomobject]@{ Category = 'Games'; Score = 100; Sure = $true; Reasons = @("a $($units.SelfReason)"); Choices = @() }
    }
    if ($units) {
        if ($units.Self -eq 'Game') { $scores.Games += 60; $reasons.Games.Add("a $($units.SelfReason)") }
        elseif ($units.Self -eq 'App') { $scores.Applications += 60; $reasons.Applications.Add("a $($units.SelfReason)") }
        else {
            $gameShare = $units.Game / $size; $appShare = $units.App / $size
            if ($gameShare -ge 0.5) { $scores.Games += [int](70 * [Math]::Min(1, $gameShare)); $reasons.Games.Add(('holds {0} game(s) ({1:P0} of size)' -f $units.GameCount, [Math]::Min(1, $gameShare))) }
            if ($appShare -ge 0.5) { $scores.Applications += [int](70 * [Math]::Min(1, $appShare)); $reasons.Applications.Add(('holds {0} program(s) ({1:P0} of size)' -f $units.AppCount, [Math]::Min(1, $appShare))) }
        }
    }

    # Game
    if ($stats.SteamGog) { $scores.Games += 40; $reasons.Games.Add('Steam or GOG files (steam_api, goggame)') }
    if ($stats.Unity -or ($stats.DataDir -and $stats.AssetsExt)) { $scores.Games += 40; $reasons.Games.Add('Unity data folder') }
    if ($stats.Unreal -or ($stats.EngineDir -and $stats.AssetBytes -gt 0)) { $scores.Games += 40; $reasons.Games.Add('Unreal Engine files') }
    $assetShare = $stats.AssetBytes / $size
    if ($assetShare -ge 0.3) { $scores.Games += 30; $reasons.Games.Add(('large asset archives ({0:P0} of size)' -f $assetShare)) }
    elseif ($assetShare -ge 0.1) { $scores.Games += 15; $reasons.Games.Add(('asset archives ({0:P0} of size)' -f $assetShare)) }
    if ($stats.Uninstaller) { $scores.Games += 10; $reasons.Games.Add('has an uninstaller') }
    if ($Top.Size -ge $Settings.LargeGameBytes -and $stats.HasExe) { $scores.Games += 15; $reasons.Games.Add("very large ($(Format-Bytes $Top.Size)) with a program") }
    if ($share.Games -ge 0.5) { $scores.Games += [int](60 * $share.Games); $reasons.Games.Add(('game images/ROMs ({0:P0})' -f $share.Games)) }

    # Application or tools
    $exeShare = if ($assetShare -lt 0.1) { $stats.ExeDllCount / [double]$Top.FileCount } else { 0 }
    if ($exeShare -ge 0.3) { $scores.Applications += 40; $reasons.Applications.Add(('mostly exe/dll files ({0:P0} of files)' -f $exeShare)) }
    elseif ($exeShare -ge 0.1) { $scores.Applications += 20; $reasons.Applications.Add(('many exe/dll files ({0:P0} of files)' -f $exeShare)) }
    if ($stats.Installer) { $scores.Applications += 30; $reasons.Applications.Add('installer (setup.exe or .msi)') }
    if ($stats.ExeDllCount -gt 0 -and ($stats.ExeDllBytes / $stats.ExeDllCount) -lt 20MB) { $scores.Applications += 10; $reasons.Applications.Add('small program files') }
    if ($stats.HasExe -and $Top.Size -lt 2GB) { $scores.Applications += 10; $reasons.Applications.Add("modest size ($(Format-Bytes $Top.Size))") }

    # Music, Movies, Pictures, Books, Documents: by the dominant file types
    if ($share.Music -gt 0) { $scores.Music += [int](80 * $share.Music); $reasons.Music.Add(('audio files ({0:P0} of size)' -f $share.Music)) }
    if ($stats.AlbumArt -and $share.Music -ge 0.3) { $scores.Music += 20; $reasons.Music.Add('album art') }
    foreach ($category in @('Movies', 'Pictures', 'Books', 'Documents')) {
        if ($share[$category] -gt 0) { $scores[$category] += [int](100 * $share[$category]); $reasons[$category].Add(('{0} files ({1:P0} of size)' -f $category.ToLowerInvariant(), $share[$category])) }
    }

    $ranked = @($script:Categories | Where-Object { $_ -ne 'Other' } | ForEach-Object {
        [pscustomobject]@{ Name = $_; Score = [Math]::Min(100, [int]$scores[$_]); Reasons = @($reasons[$_]) }
    } | Sort-Object Score -Descending)
    $first = $ranked[0]; $second = $ranked[1]
    $sure = $first.Score -ge $Settings.ClassifySureScore -and ($first.Score - $second.Score) -ge $Settings.ClassifySureMargin
    $choices = @($ranked | Where-Object { $_.Score -gt 0 } | Select-Object -First 3)
    $choices += [pscustomobject]@{ Name = 'Other'; Score = 0; Reasons = @('none of the above') }
    if ($first.Score -eq 0) {
        return [pscustomobject]@{ Category = 'Other'; Score = 0; Sure = $false; Reasons = @('no file type stands out'); Choices = $choices }
    }
    return [pscustomobject]@{ Category = $first.Name; Score = $first.Score; Sure = $sure; Reasons = $first.Reasons; Choices = $choices }
}

# Why an item of a chosen folder that is one game, program or project is not moved by itself.
function Get-UnitPartReason($Info, [string]$RootPath) {
    return "Part of the $($Info.Reason) at $($RootPath): only the whole $(Get-UnitWord $Info.Kind) can be moved"
}

# Games and programs for sorting top-level items into categories: the games and programs each one is or holds,
# and a chosen folder that is one game or program as a whole (its parts are never moved one by one).
function Update-TopUnits {
    $script:TopUnits = @{}
    # Get-AppUnits hands back one array; @() around it would wrap it in another.
    $script:AppUnits = Get-AppUnits
    if ($script:RootRecs) {
        foreach ($rootRecord in $script:RootRecs.Values) {
            # A chosen folder that is one game, program or project: every item in it is a part of it.
            $info = Get-UnitInfo $rootRecord
            if (-not $info) { continue }
            Write-Log "The chosen folder $($rootRecord.Path) is one $($info.Reason): its parts are not compared with each other or moved one by one."
            foreach ($top in $script:Tops) {
                if (-not ([string]$top.Root).Equals($rootRecord.Path, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not $top.UnsafeReason) { $top.UnsafeReason = Get-UnitPartReason $info $rootRecord.Path }
            }
        }
        # A chosen folder inside a game, program or project (D:\Games\Foo\Mods): still searched for duplicates, but
        # nothing in it is moved or removed.
        foreach ($rootRecord in $script:RootRecs.Values) {
            $above = Get-AncestorUnit $rootRecord.Path $false $false
            if (-not $above) { continue }
            Write-Log "The chosen folder $($rootRecord.Path) is inside the $($above.Reason) at $($above.Path): it is searched for duplicates, but nothing in it is moved or removed."
            foreach ($top in $script:Tops) {
                if (-not ([string]$top.Root).Equals($rootRecord.Path, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not $top.UnsafeReason) { $top.UnsafeReason = Get-UnitPartReason $above $above.Path }
            }
        }
        # A chosen folder inside a running program or an installed app (D:\Apps\Foo\data, Foo installed): the same.
        $guardRoots = if ($script:Job -and $script:Job.GuardRoots) { @($script:Job.GuardRoots) } else { @() }
        foreach ($rootRecord in $script:RootRecs.Values) {
            $holder = $null
            foreach ($guardRoot in $guardRoots) { if ((Test-Under $rootRecord.Path $guardRoot) -and -not $rootRecord.Path.TrimEnd('\').Equals(([string]$guardRoot).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { $holder = $guardRoot; break } }
            if (-not $holder) { continue }
            Write-Log "The chosen folder $($rootRecord.Path) is inside a running program or installed app ($holder): it is searched for duplicates, but nothing in it is moved or removed."
            foreach ($top in $script:Tops) {
                if (-not ([string]$top.Root).Equals($rootRecord.Path, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not $top.UnsafeReason) { $top.UnsafeReason = "Belongs to a running program or installed app ($holder)" }
            }
        }
        # A chosen folder inside a folder you excluded (D:\Games excluded, D:\Games\Foo\Saves chosen): the folders above it
        # there were never read, so a game or program among them can't be recognised. The same rule as above.
        foreach ($rootRecord in $script:RootRecs.Values) {
            $excluded = Get-DeepestOver ([IO.Path]::GetDirectoryName($rootRecord.Path.TrimEnd('\'))) $script:ScanExcluded
            if (-not $excluded) { continue }
            Write-Log "The chosen folder $($rootRecord.Path) is inside $excluded, which you excluded from the scan: it is searched for duplicates, but nothing in it is moved or removed."
            foreach ($top in $script:Tops) {
                if (-not ([string]$top.Root).Equals($rootRecord.Path, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not $top.UnsafeReason) { $top.UnsafeReason = Get-ExcludedAboveReason $excluded }
            }
        }
    }
    # Game data (Documents\BioWare and the games' folders in it) stays where its games look for it.
    if ($script:GameDataTails -and $script:GameDataTails.Count) {
        foreach ($top in $script:Tops) {
            if ($top.UnsafeReason) { continue }
            $dataFolder = Get-LibraryMatch $top.Path $script:GameDataTails
            if (-not $dataFolder) { $dataFolder = Get-LibraryMatch ([IO.Path]::GetDirectoryName($top.Path)) $script:GameDataTails }
            if ($dataFolder) { $top.UnsafeReason = "Game data in $($dataFolder): saves, settings and add-ins that games look for in this place, so it stays where it is" }
        }
    }
    # In a cloud provider's sync root, or holding one (OneDrive and the like): compared, never moved, whatever else is
    # true of it, so the review gives this reason first. Moving it checks again on the disk (Get-ProtectionReason).
    foreach ($top in $script:Tops) {
        $synced = Get-SyncReason ([string]$top.Path) ([bool]$top.IsDirectory)
        if ($synced) { $top.UnsafeReason = $synced.Substring(0, 1).ToUpperInvariant() + $synced.Substring(1) }
    }
    foreach ($unit in $script:AppUnits) {
        $record = $script:Dirs[$unit.Path]
        if (-not $record) { continue }
        $entry = $script:TopUnits[$record.TopId]
        if (-not $entry) { $entry = @{ Self = $null; SelfReason = $null; SelfGames = $null; Game = [long]0; App = [long]0; GameCount = 0; AppCount = 0 }; $script:TopUnits[$record.TopId] = $entry }
        if ($record.Depth -eq 1) { $entry.Self = $unit.Kind; $entry.SelfReason = $unit.Reason; $entry.SelfGames = $unit.GamesFolder }
        $entry[$unit.Kind] += [long]$unit.Size
        $entry[$unit.Kind + 'Count'] += 1
    }
    $games = @($script:AppUnits | Where-Object { $_.Kind -eq 'Game' }).Count
    if ($script:AppUnits.Count) { Write-Log "Found $games games and $($script:AppUnits.Count - $games) programs. Each is compared and moved only as a whole; what is inside one is never compared with itself." }
}

# ---- a chosen folder is a container or a group
# A container has its items sorted one by one: a drive, one of your Windows user folders or a folder that holds
# one, a library folder (Pictures, Music...), a folder of games or programs, or a catch-all name (ContainerNames:
# Downloads, New folder, Unsorted...). Any other chosen folder is a group: what is in it already belongs together
# (a backup, a flash-drive copy, an old profile), so it is one item that moves whole, and you are always asked
# where. A chosen folder that is one game, program or project is a group too. A switch on the page turns a group
# into a container and back. Profile folders side by side on a drive (3 or more of Desktop, Documents,
# Downloads...) are one group as well, asked the same way; they move together into one new folder.
$script:ProfileFolderNames = New-RuleSet @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Music', 'Videos', 'Favorites', 'Contacts', 'Links', 'Searches', 'Saved Games', '3D Objects')
# An archive goes with the folder of the same name next to it (Lab5.zip with Lab5).
$script:ArchiveExtensions = New-RuleSet @('.zip', '.7z', '.rar', '.tar', '.gz', '.tgz', '.bz2', '.xz')
# Shortcuts point at a place; moving them sorts nothing, so they stay.
$script:ShortcutExtensions = New-RuleSet @('.lnk', '.url')

# A catch-all name from ContainerNames; copy marks in any language (" - Copy", " - копія") are taken off first.
function Test-ContainerName([string]$Name) {
    $plain = $script:CopyNameRegex.Replace($Name.Trim(), '').Trim()
    if (-not $plain) { $plain = $Name.Trim() }
    return $script:ContainerNameRegex.IsMatch($plain)
}

# The role a chosen folder gets by itself: Role ('container' or 'group'), Reason (for the page), Short (for the log,
# without names), CanSwitch, and Unit (the game, program or project it is, if it is one).
function Get-ChosenFolderRole([string]$Path) {
    $trimmed = $Path.TrimEnd('\')
    $name = [IO.Path]::GetFileName($trimmed)
    $role = { param($Role, $Reason, $Short, $CanSwitch, $Unit, $Above, $Holder, $Excluded) [pscustomobject]@{ Role = $Role; Reason = $Reason; Short = $Short; CanSwitch = [bool]$CanSwitch; Unit = $Unit; Above = $Above; Holder = $Holder; Excluded = $Excluded } }
    if ($trimmed.Length -le 2) { return & $role 'container' 'a whole drive: its items are sorted one by one' 'a whole drive' $false $null }
    foreach ($folder in @($script:UserFolders)) {
        if (-not $folder) { continue }
        $userFolder = ([string]$folder).TrimEnd('\')
        if ($trimmed.Equals($userFolder, [StringComparison]::OrdinalIgnoreCase)) { return & $role 'container' 'one of your Windows user folders: it stays, its items are sorted one by one' 'a Windows user folder' $false $null }
        if (Test-Under $userFolder $trimmed) { return & $role 'container' 'holds your Windows user folders: it stays, its items are sorted one by one' 'holds Windows user folders' $false $null }
    }
    $record = $null
    if ($script:RootRecs) { [void]$script:RootRecs.TryGetValue($Path, [ref]$record) }
    $unit = if ($record) { Get-UnitInfo $record } else { $null }
    # Inside a game, program or project: a blocked group with no switch; it is still searched for duplicates.
    # Also a unit of its own (a project inside a game): it does not move out of the game.
    $above = Get-AncestorUnit $trimmed $false $false
    if ($unit -and $above) { return & $role 'group' "inside the $($above.Reason) at $($above.Path): it stays where it is; it is still searched for duplicates" "inside a $(Get-UnitWord $above.Kind)" $false $unit $above }
    # Inside a running program or an installed app: the same, a blocked group with no switch.
    $holder = Get-GuardHolder $trimmed
    if ($holder) { return & $role 'group' "inside a running program or installed app ($holder): it stays where it is; it is still searched for duplicates" 'inside a running program or installed app' $false $unit $null $holder }
    # Inside a folder you excluded from the scan: the folders above it there were never read, so a game or program
    # among them can't be recognised. The same, a blocked group with no switch.
    $excludedAbove = Get-DeepestOver ([IO.Path]::GetDirectoryName($trimmed)) $script:ScanExcluded
    if ($excludedAbove) { return & $role 'group' "inside $excludedAbove, which you excluded from the scan: it stays where it is, as a game or program there can't be recognised; it is still searched for duplicates" 'inside a folder you excluded' $false $unit $null $null $excludedAbove }
    if ($unit) { return & $role 'group' "one $($unit.Reason): it moves only as a whole" "one $(Get-UnitWord $unit.Kind)" $false $unit }
    if ($above) { return & $role 'group' "inside the $($above.Reason) at $($above.Path): it stays where it is; it is still searched for duplicates" "inside a $(Get-UnitWord $above.Kind)" $false $null $above }
    if ($script:LibraryNameRegex.IsMatch($name)) { return & $role 'container' 'a library folder (Pictures, Music, Documents...): its items are sorted one by one' 'a library folder' $true $null }
    if (Get-LibraryMatch $trimmed $script:GameLibraryTails) { return & $role 'container' 'a folder of games: each game is sorted on its own' 'a folder of games' $true $null }
    if (Get-LibraryMatch $trimmed $script:AppLibraryTails) { return & $role 'container' 'a folder of programs: each program is sorted on its own' 'a folder of programs' $true $null }
    if (Test-ContainerName $name) { return & $role 'container' 'a catch-all name (Downloads, New folder, Unsorted..., see ContainerNames): its items are sorted one by one' 'a catch-all name' $true $null }
    return & $role 'group' 'a folder of its own: what is in it already belongs together, so it moves as one' 'a folder of its own' $true $null
}

# One item made of several top-level items: a chosen folder that moves whole (Kind 'group', Path the folder), or
# profile folders side by side on a drive (Kind 'profiles', Path the drive). Its file-type facts are those of its
# items together, so it gets a best guess like any folder. It is blocked when one of its items is (for a chosen
# folder that is one game, program or project, not for being a part of it).
function New-GroupTop([string]$Id, [string]$Kind, [string]$Path, [string]$Name, $Members, $Unit) {
    $stats = New-TopStats
    $units = @{ Self = $null; SelfReason = $null; SelfGames = $null; Game = [long]0; App = [long]0; GameCount = 0; AppCount = 0 }
    if ($Unit) { $units.Self = $Unit.Kind; $units.SelfReason = $Unit.Reason; $units.SelfGames = $Unit.GamesFolder }
    $partReason = if ($Unit) { Get-UnitPartReason $Unit $Path } else { $null }
    [long]$size = 0; [long]$moveSize = 0; $fileCount = 0; $blocked = $null; $modified = ''
    $unscanned = New-UnscannedParts
    $ids = New-Object 'System.Collections.Generic.List[string]'
    foreach ($member in @($Members)) {
        [void]$ids.Add([string]$member.Id)
        $size += [long]$member.Size; $moveSize += [long]$member.MoveSize; $fileCount += [int]$member.FileCount
        # $part, not $kind: names ignore case, and $Kind is this function's parameter.
        if ($member.Unscanned) { foreach ($part in @($unscanned.Keys)) { $unscanned[$part] += [long]$member.Unscanned[$part] } }
        if ([string]::CompareOrdinal([string]$member.Modified, $modified) -gt 0) { $modified = [string]$member.Modified }
        if (-not $blocked -and $member.UnsafeReason -and $member.UnsafeReason -ne $partReason) { $blocked = "Holds an item that is never moved, $($member.Name): $($member.UnsafeReason)" }
        $memberStats = $member.Stats
        if ($memberStats) {
            foreach ($category in @($memberStats.CategoryBytes.Keys)) { $stats.CategoryBytes[$category] = [long]$stats.CategoryBytes[$category] + [long]$memberStats.CategoryBytes[$category] }
            $stats.AssetBytes += [long]$memberStats.AssetBytes; $stats.ExeDllCount += [int]$memberStats.ExeDllCount; $stats.ExeDllBytes += [long]$memberStats.ExeDllBytes
            foreach ($flag in 'HasExe', 'Installer', 'Uninstaller', 'SteamGog', 'Unity', 'Unreal', 'DataDir', 'EngineDir', 'AssetsExt', 'AlbumArt') { if ($memberStats[$flag]) { $stats[$flag] = $true } }
        }
        $memberUnits = if ($script:TopUnits) { $script:TopUnits[[string]$member.Id] } else { $null }
        if ($memberUnits) { foreach ($key in 'Game', 'App', 'GameCount', 'AppCount') { $units[$key] += $memberUnits[$key] } }
    }
    $group = [pscustomobject]@{
        Id = $Id; Kind = $Kind; Path = $Path; Name = $Name; IsDirectory = $true; Size = $size; MoveSize = $moveSize; FileCount = $fileCount
        Root = $Path; RootLength = $Path.TrimEnd('\').Length; UnsafeReason = $blocked; Stats = $stats; Class = $null; Modified = $modified; Members = $ids.ToArray()
        # Its items' parts. A chosen folder measured whole (Set-RootRoles) can hold more: the scan report names the rest.
        Unscanned = $unscanned
    }
    if (-not $script:TopUnits) { $script:TopUnits = @{} }
    $script:TopUnits[$Id] = $units
    $group.Class = Get-Classification $group
    return $group
}

# Why a chosen folder cannot move as one group, from the folder itself and what sits right in it but was left out
# of the scan (a link, a protected folder, a file in use...), or $null.
function Get-GroupFolderBlock([string]$Path, $LocalRoots) {
    $reason = Get-ProtectionReason $Path $true $LocalRoots
    if ($reason) { return $reason }
    # A folder you excluded anywhere in it: moved whole, it would take what was never read along.
    foreach ($folder in $script:ScanExcluded) {
        if (-not $folder.Equals($Path, [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $folder $Path)) { return "Holds $folder, which you excluded from the scan" }
    }
    # An online-only folder is never listed below: listing it would ask the provider for it. (Get-ProtectionReason
    # says so first; this holds even without it.)
    if ((Get-PathKind $Path) -eq 'online') { return "Online-only (not stored on this PC), so it is not opened: $Path" }
    # A user profile of any Windows installation (J:\Users\<name>) holds its registry files: never moved whole.
    $reason = Get-ProfileFolderReason $Path
    if ($reason) { return $reason }
    $folder = $Path.TrimEnd('\')
    foreach ($skipped in $script:Skipped) {
        $parent = [IO.Path]::GetDirectoryName([string]$skipped.Path)
        if ($parent -and $parent.Equals($folder, [StringComparison]::OrdinalIgnoreCase)) { return "Holds an item that was left out of the scan, $($skipped.Name): $($skipped.Reason)" }
    }
    # The same rule as the scan at the top of a chosen folder (Add-TopLevelEntries): what it leaves out of the scan
    # blocks the group, what it scans does not.
    $context = Get-SkipContext $Path
    try {
        $entries = ([IO.DirectoryInfo]$Path).GetFileSystemInfos()
        $kinds = Get-ListingKinds $Path $entries
        foreach ($entry in $entries) {
            if ($kinds.Count -and $kinds.ContainsKey($entry.Name)) { return (Get-KindStop $kinds[$entry.Name] $entry.FullName) }
            if ($entry -isnot [IO.DirectoryInfo]) { continue }
            if (Get-ScanSkip $context.Folder $entry.Name $true $context) { return "Contains a protected Windows folder: $($entry.FullName)" }
            if (Test-SystemDotFolder $entry.FullName $entry.Name) { return "Holds a dot folder that was not scanned: $($entry.FullName)" }
        }
    } catch { return "Could not be read: $(Get-ErrorWords $_)" }
    return $null
}

# Works out the role of every chosen folder when a scan finishes, and makes the group items: one for every chosen
# folder that could move whole (so the switch needs no new scan), and one for profile folders side by side on a
# drive. The roles you switch start again from these with every new scan.
function Set-RootRoles {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'
    $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'
    $script:RoleOverrides = @{}
    $localRoots = if ($script:Job -and $script:Job.GuardRoots) { $script:Job.GuardRoots } elseif ($script:Job -and $script:Job.LocalRoots) { $script:Job.LocalRoots } else { @() }
    $byRoot = @{}
    foreach ($top in $script:Tops) {
        $key = [string]$top.Root
        if (-not $byRoot.ContainsKey($key)) { $byRoot[$key] = New-Object 'System.Collections.Generic.List[object]' }
        [void]$byRoot[$key].Add($top)
    }
    $index = 0; $groups = 0; $sets = 0
    foreach ($rootPath in @($script:ScanRoots)) {
        $children = if ($byRoot.ContainsKey($rootPath)) { $byRoot[$rootPath].ToArray() } else { @() }
        $role = Get-ChosenFolderRole $rootPath
        $info = [pscustomobject]@{ Path = $rootPath; AutoRole = $role.Role; Reason = $role.Reason; CanSwitch = $role.CanSwitch; GroupId = $null; SetId = $null }
        if ($rootPath.TrimEnd('\').Length -le 2) {
            $members = @($children | Where-Object { $_.IsDirectory -and $script:ProfileFolderNames.Contains([string]$_.Name) })
            if ($members.Count -ge 3) {
                $index++
                $set = New-GroupTop ('g' + $index) 'profiles' $rootPath ('Profile folders from ' + $rootPath.Substring(0, 1).ToUpperInvariant()) $members $null
                [void]$script:GroupTops.Add($set); $script:TopById[$set.Id] = $set; $info.SetId = $set.Id; $sets++
                Write-Log ("Profile folders side by side on a drive ({0}) are one group: they move together, after you choose where. {1}" -f (@($members | ForEach-Object { $_.Name }) -join ', '), $rootPath)
            }
        } elseif ($role.CanSwitch -or $role.Unit -or $role.Above -or $role.Holder -or $role.Excluded) {
            $index++
            $group = New-GroupTop ('g' + $index) 'group' $rootPath ([IO.Path]::GetFileName($rootPath.TrimEnd('\'))) $children $role.Unit
            # Inside a game, program or project: it stays where it is, whatever else is true of it.
            if ($role.Above) { $group.UnsafeReason = Get-UnitPartReason $role.Above $role.Above.Path }
            if ($role.Holder) { $group.UnsafeReason = "Belongs to a running program or installed app ($($role.Holder))" }
            if ($role.Excluded) { $group.UnsafeReason = Get-ExcludedAboveReason $role.Excluded }
            # On a boot or recovery partition it stays as a whole too, for the same reason as its items.
            if (-not $role.Above -and -not $role.Holder -and -not $role.Excluded -and (Get-BootPartitionOf $rootPath)) { $group.UnsafeReason = $script:BootPartitionReason }
            if (-not $group.UnsafeReason) { $group.UnsafeReason = Get-GroupFolderBlock $rootPath $localRoots }
            if (-not $group.UnsafeReason) {
                # It moves whole, so the size checked just before moving is all of it, what the scan skips included.
                try { $group.MoveSize = Get-FolderSize $rootPath } catch { $group.UnsafeReason = (Get-ErrorWords $_) }
            }
            [void]$script:GroupTops.Add($group); $script:TopById[$group.Id] = $group; $info.GroupId = $group.Id
        }
        if ($role.Role -eq 'group') { $groups++ }
        [void]$script:RootRoles.Add($info)
        Write-Log "Chosen folder $(if ($role.Above -or $role.Holder -or $role.Excluded) { 'kept in place as one group' } elseif ($role.Role -eq 'group') { 'moved as one group' } else { 'sorted item by item' }) ($($role.Short)): $rootPath"
    }
    Write-Log ('Chosen folders: {0} moved as one group, {1} sorted item by item, {2} set(s) of profile folders side by side on a drive; worked out in {3:N1} s.' -f $groups, ($script:RootRoles.Count - $groups), $sets, $watch.Elapsed.TotalSeconds)
}

# The role a chosen folder has now: yours if you switched it, else its own.
function Get-RootRole($Root) {
    if ($Root.CanSwitch -and $script:RoleOverrides.ContainsKey([string]$Root.Path)) { return [string]$script:RoleOverrides[[string]$Root.Path] }
    return [string]$Root.AutoRole
}

# The items the plan is made of: the groups in use (a chosen folder whose role is 'group', profile folders side by
# side on a drive), and every other top-level item that is not inside one of them.
function Get-PlanTops {
    $inside = New-Object 'System.Collections.Generic.HashSet[string]'
    $parts = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in $script:RootRoles) {
        foreach ($id in @($root.GroupId, $root.SetId)) {
            if (-not $id) { continue }
            $group = $script:TopById[[string]$id]
            if (-not $group) { continue }
            if ($group.Kind -eq 'group' -and (Get-RootRole $root) -ne 'group') { continue }
            [void]$parts.Add($group)
            foreach ($memberId in @($group.Members)) { [void]$inside.Add([string]$memberId) }
        }
    }
    foreach ($top in $script:Tops) { if (-not $inside.Contains([string]$top.Id)) { [void]$parts.Add($top) } }
    return , $parts
}

# For an archive (.zip, .7z, .rar...): its name without the extension (also without ".tar" of "x.tar.gz"), or $null.
function Get-ArchiveBase([string]$Name) {
    $extension = [IO.Path]::GetExtension($Name)
    if (-not $extension -or -not $script:ArchiveExtensions.Contains($extension)) { return $null }
    $base = [IO.Path]::GetFileNameWithoutExtension($Name)
    if ($base.EndsWith('.tar', [StringComparison]::OrdinalIgnoreCase)) { $base = $base.Substring(0, $base.Length - 4) }
    if ($base) { return $base }
    return $null
}

# What the page says about a group item, or $null for any other item.
function Get-GroupNote($Top) {
    if ($Top.Kind -eq 'group') {
        $why = $null
        foreach ($root in $script:RootRoles) { if ($root.GroupId -eq $Top.Id) { $why = $root.Reason } }
        return "One group: the $(@($Top.Members).Count) item(s) in this chosen folder move together, as this folder$(if ($why) { " ($why)" })"
    }
    if ($Top.Kind -eq 'profiles') {
        $names = @(foreach ($id in @($Top.Members)) { $member = $script:TopById[[string]$id]; if ($member) { $member.Name } })
        return "Profile folders side by side on $($Top.Path) ($($names -join ', ')): they move together into one new folder, '$($Top.Name)'"
    }
    return $null
}

# The roles you switched, kept next to the saved results so a restart keeps them.
function Save-RootRoles([string]$Folder = $script:ResultsPath) {
    try {
        if (-not (Test-Path -LiteralPath $Folder)) { return }
        $roles = @(foreach ($entry in $script:RoleOverrides.GetEnumerator()) { [pscustomobject]@{ Path = [string]$entry.Key; Role = [string]$entry.Value } })
        [IO.File]::WriteAllText((Join-Path $Folder 'roles.json'), (ConvertTo-Json -InputObject ([pscustomobject]@{ Roles = $roles }) -Depth 4 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Log "The roles of the chosen folders could not be saved: $(Get-ErrorWords $_ -Log)" }
}

function Read-RootRoles {
    $script:RoleOverrides = @{}
    $path = Join-Path $script:ResultsPath 'roles.json'
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $saved = ConvertFrom-Json ([IO.File]::ReadAllText($path))
        foreach ($entry in @($saved.Roles)) {
            if (-not $entry -or [string]$entry.Role -notin @('group', 'container')) { continue }
            foreach ($root in $script:RootRoles) {
                if ($root.CanSwitch -and ([string]$root.Path).Equals([string]$entry.Path, [StringComparison]::OrdinalIgnoreCase) -and [string]$entry.Role -ne $root.AutoRole) { $script:RoleOverrides[[string]$root.Path] = [string]$entry.Role }
            }
        }
    } catch { Write-Log "The roles of the chosen folders could not be read, so each has its own again: $(Get-ErrorWords $_ -Log)" }
}

# Rule 2 of zipped books (a look inside), and the copies of one book, for every zip the scan found (in any folder, however
# deep). It is a stage of step 4, right after the folders are fingerprinted (what is a game, program or project is
# known then) and before any group is made, so categories and groups are right from the start.
# 1. Looking: a .zip is looked into (Get-ZipContentCategory), unless it lies in a game, program, project, running or
#    installed app, or a folder that is never removed or protected (Get-LockReason): nothing in those is opened. A
#    plain-named zip that holds only books or one document counts in that category like the file it holds: in the file,
#    the totals of the top-level item it lies in and the scan's totals. A zip that holds exactly one book or document
#    is kept in memory (type and size of the file inside, never its name) as a possible copy of a book.
# 2. Sets: the zips of one inner size and type, and the plain files of that size and type (not in a locked folder).
#    A set of two or more can hold copies of one book.
# 3. Hashing: the file inside a zip is read as a stream and hashed (SHA-256); a plain file keeps its own hash, or is
#    hashed whole if step 3 never did. A zip and a plain file (or two zips) with the same hash hold the same book: they
#    get the same Ident, and the file groups of step 4 make one row of them (Relation SAME_BOOK).
# Every zip the scan saw is counted in one log line. The work runs in the scan's own slices, so the page keeps answering.
$script:ZipLooked = @{}
function Start-ZipLookPass {
    $job = $script:Job
    # What is a game, program or project must be known before any zip is judged.
    Update-TopUnits
    $script:ZipLooked = @{}
    $zips = New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in $script:Files) { if ($file.Extension -eq '.zip') { [void]$zips.Add($file) } }
    # A pass that starts again (a continued scan) forgets what an earlier pass found.
    foreach ($file in $script:Files) { $file.Ident = $null }
    $job.ZipIdent = $null
    $job.ZipPass = @{
        Phase = 'look'; Zips = $zips; Index = 0; Opened = 0; Elapsed = [Diagnostics.Stopwatch]::StartNew()
        ByName = @{ Books = 0; Documents = 0 }; ByLook = @{ Books = 0; Documents = 0 }
        LockedDirs = (New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase))
        TopByPath = $null
        Singles = (New-Object 'System.Collections.Generic.List[object]')
        Sets = $null; Work = $null; WorkIndex = 0; HashFailed = 0; Identity = @{}
    }
    $job.FoldStage = 'looking inside zips'; $job.FoldDone = 0; $job.FoldTotal = $zips.Count
}

function Test-ZipPassLocked($Pass, [string]$Dir, [string]$Path) {
    $locked = $false
    if (-not $Pass.LockedDirs.TryGetValue($Dir, [ref]$locked)) {
        # Nothing inside a game, a program or a project is opened: its internals (node_modules, .git, Assets...) too.
        # A zip a cloud provider keeps in sync and on this PC is looked into: it is read, never moved or removed.
        $locked = [bool](Get-LockReason $Path $false $false) -or [bool](Get-SegmentReview $Path $false)
        $Pass.LockedDirs[$Dir] = $locked
    }
    return $locked
}

# Works for up to $Milliseconds; returns $true when the whole pass is done.
function Invoke-ZipLookStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:Job
    $pass = $job.ZipPass
    if ($pass.Phase -eq 'look') {
        while ($pass.Index -lt $pass.Zips.Count) {
            if ($Watch.ElapsedMilliseconds -ge $Milliseconds) { $job.FoldDone = $pass.Index; return $false }
            $file = $pass.Zips[$pass.Index]
            $pass.Index += 1
            $category = [string]$file.Category
            $named = $category -eq 'Books' -or $category -eq 'Documents'
            if ($named) { $pass.ByName[$category] = [int]$pass.ByName[$category] + 1 }
            elseif ($category -ne 'Other') { continue }
            if (Test-ZipPassLocked $pass ([string]$file.Dir) ([string]$file.Path)) { continue }
            $pass.Opened += 1
            $job.CurrentPath = [string]$file.Path
            $look = Get-ZipContentCategory ([string]$file.Path) ([long]$file.Size)
            if (-not $look) { continue }
            if (-not $named) {
                $newCategory = [string]$look.Category
                $pass.ByLook[$newCategory] = [int]$pass.ByLook[$newCategory] + 1
                $script:ZipLooked[[string]$file.Path] = $look
                $file.Category = $newCategory
                $job.CatFiles['Other'] -= 1; $job.CatFiles[$newCategory] += 1
                $job.CatBytes['Other'] -= $file.Size; $job.CatBytes[$newCategory] += $file.Size
                # The top-level item it lies in: the first folder (or the file itself) below its chosen folder.
                if (-not $pass.TopByPath) {
                    $pass.TopByPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                    foreach ($top in $script:Tops) { $pass.TopByPath[[string]$top.Path] = $top }
                }
                $rootPart = ([string]$file.Path).Substring(0, [int]$file.RootLength)
                $rest = ([string]$file.Path).Substring([int]$file.RootLength).TrimStart('\')
                $top = $null
                if ($pass.TopByPath.TryGetValue($rootPart + '\' + $rest.Split('\')[0], [ref]$top) -and $top) {
                    $stats = $top.Stats
                    $stats.CategoryBytes['Other'] = [long]$stats.CategoryBytes['Other'] - $file.Size
                    $stats.CategoryBytes[$newCategory] = [long]$stats.CategoryBytes[$newCategory] + $file.Size
                }
            }
            if ($look.Single -and [long]$look.InnerSize -gt 0 -and [long]$look.InnerSize -le $script:ZipInnerMaxBytes) {
                [void]$pass.Singles.Add(@{ File = $file; Size = [long]$look.InnerSize; Ext = [string]$look.InnerExt })
            }
        }
        # The sets: zips of one inner size and type, with the plain files of that size and type.
        $sets = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        foreach ($single in $pass.Singles) {
            $key = '{0}|{1}' -f $single.Size, $single.Ext
            $set = $sets[$key]
            if ($null -eq $set) { $set = @{ Size = $single.Size; Ext = $single.Ext; Zips = (New-Object 'System.Collections.Generic.List[object]'); Plains = (New-Object 'System.Collections.Generic.List[object]') }; $sets[$key] = $set }
            [void]$set.Zips.Add($single.File)
        }
        $work = New-Object 'System.Collections.Generic.List[object]'
        $kept = New-Object 'System.Collections.Generic.List[object]'
        foreach ($set in $sets.Values) {
            $sameSize = $job.SizeMap[[long]$set.Size]
            if ($sameSize) {
                foreach ($candidate in $sameSize) {
                    if ($candidate.Extension -ne $set.Ext) { continue }
                    if (Test-ZipPassLocked $pass ([string]$candidate.Dir) ([string]$candidate.Path)) { continue }
                    [void]$set.Plains.Add($candidate)
                }
            }
            if ($set.Zips.Count + $set.Plains.Count -lt 2) { continue }
            [void]$kept.Add($set)
            foreach ($zip in $set.Zips) { [void]$work.Add(@{ File = $zip; Zip = $true }) }
            foreach ($plain in $set.Plains) { if (-not $plain.Hash) { [void]$work.Add(@{ File = $plain; Zip = $false }) } }
        }
        $pass.Sets = $kept; $pass.Work = $work; $pass.WorkIndex = 0; $pass.Phase = 'hash'
        $job.FoldStage = 'checking zipped books'; $job.FoldDone = 0; $job.FoldTotal = $work.Count
    }
    if ($pass.Phase -eq 'hash') {
        while ($pass.WorkIndex -lt $pass.Work.Count) {
            if ($Watch.ElapsedMilliseconds -ge $Milliseconds) { $job.FoldDone = $pass.WorkIndex; return $false }
            $item = $pass.Work[$pass.WorkIndex]
            $pass.WorkIndex += 1
            $file = $item.File
            $job.CurrentPath = [string]$file.Path
            try {
                if (-not $item.Zip -and [int][IO.File]::GetAttributes([string]$file.Path) -band $script:OnlineBits) { throw 'online-only' }
                $pass.Identity[[string]$file.Path] = $(if ($item.Zip) { Get-ZipInnerHash ([string]$file.Path) } else { Get-WholeFileHash ([string]$file.Path) })
            } catch {
                $pass.HashFailed += 1
                # Each file that could not be read has a line of its own, as in steps 2 and 3, the path in quotes so
                # that the testing zip codes it whole. A file that is only online is left unread on purpose: counted,
                # with no line, as the scan writes none for what it leaves alone (step 1's links and placeholders).
                # The raw message on purpose in the test: those two are the organizer's own words for this case.
                if (@('online-only', 'the zip is online-only') -cnotcontains [string]$_.Exception.Message) { Write-Log "Could not read '$($file.Path)': $(Get-ErrorWords $_ -Log)" }
            }
        }
        # Copies of one book: the same hash, at least one of them a zip (plain copies are step 3's own), and not only
        # byte-identical zips (they are an ordinary group already).
        $ident = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        $books = 0; $zippedCopies = 0; $plainCopies = 0
        foreach ($set in $pass.Sets) {
            $byId = New-Object 'System.Collections.Generic.Dictionary[string,object]'
            foreach ($zip in $set.Zips) {
                $id = $pass.Identity[[string]$zip.Path]
                if (-not $id) { continue }
                if (-not $byId.ContainsKey($id)) { $byId[$id] = New-Object 'System.Collections.Generic.List[object]' }
                [void]$byId[$id].Add($zip)
            }
            foreach ($plain in $set.Plains) {
                $id = if ($plain.Hash) { [string]$plain.Hash } else { $pass.Identity[[string]$plain.Path] }
                if (-not $id -or -not $byId.ContainsKey($id)) { continue }
                [void]$byId[$id].Add($plain)
            }
            foreach ($entry in $byId.GetEnumerator()) {
                $members = $entry.Value
                if ($members.Count -lt 2) { continue }
                $zipMembers = @($members | Where-Object { $_.Extension -eq '.zip' })
                if (@($zipMembers | Where-Object { -not $_.Hash -or $_.Hash -ne $zipMembers[0].Hash }).Count -eq 0 -and $zipMembers.Count -eq $members.Count) { continue }
                foreach ($member in $members) { $member.Ident = $entry.Key }
                $ident[$entry.Key] = $members
                $books++; $zippedCopies += $zipMembers.Count; $plainCopies += ($members.Count - $zipMembers.Count)
            }
        }
        $job.ZipIdent = $ident
        $byName = $pass.ByName; $byLook = $pass.ByLook
        Write-Log ('Zips recognised by name: {0}, by look inside: {1} (Books {2}, Documents {3}). Looked inside {4:N0} zips in {5:N1} s.' -f ([int]$byName.Books + [int]$byName.Documents), ([int]$byLook.Books + [int]$byLook.Documents), ([int]$byName.Books + [int]$byLook.Books), ([int]$byName.Documents + [int]$byLook.Documents), $pass.Opened, $pass.Elapsed.Elapsed.TotalSeconds)
        Write-Log ('Zipped books found as copies of one book: {0} ({1} zipped copies, {2} plain copies); {3:N0} files read to check them, {4:N0} could not be read.' -f $books, $zippedCopies, $plainCopies, $pass.Work.Count, $pass.HashFailed)
        $job.FoldDone = $pass.Work.Count
        $job.CurrentPath = ''
        return $true
    }
    return $true
}

function Complete-Scan {
    # Update-TopUnits and the look into zips were done by the zip stage of step 4 (Start-ZipLookPass).
    foreach ($top in $script:Tops) { $top.Class = Get-Classification $top }
    Set-RootRoles
    $job = $script:Job
    $job.SizeMap = $null
    $job.PartialQueue = $null
    $job.HashQueue = $null
    $job.Watch.Stop()
    $job.StepStart['done'] = Get-ScanElapsed
    $job.Phase = 'done'
    $job.CurrentPath = ''
    $script:Scanned = $true
    $script:ScanFinished = Get-OrganizerStamp
    Save-LastScan $true
    Remove-ScanState
    $kindCounts = @{}
    foreach ($group in $script:DupGroups) { $label = "$($group.Kind) $($group.Relation)".ToLowerInvariant(); $kindCounts[$label] = [int]$kindCounts[$label] + 1 }
    $byKind = $kindCounts.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Value) $($_.Key)" }
    Write-Log ("Scan finished in {0:N0} s: {1} files, {2} cache hits, {3} files and {4} folders unreadable, {5} names starting with a dot skipped, {10} names ending in a dot or a space left out (never opened), {11} names Windows reserves for a device left out (never opened), {8} online-only files and {9} online-only folders left out (not downloaded); duplicate groups: {6}; empty folders: {7}." -f (Get-WholeSeconds (Get-ScanElapsed)), $job.FilesFound, $job.CacheHits, $job.HashFailed, $job.UnreadableFolders, $script:DotItems.Count, ($(if ($byKind) { $byKind -join ', ' } else { 'none' })), $script:EmptyFolders.Count, [int]$job.OnlineOnly, [int]$job.OnlineFolders, @($script:Skipped | Where-Object { $_.Reason -eq $script:TrimmedNameReason }).Count, @($script:Skipped | Where-Object { $_.Reason -eq $script:DeviceNameReason }).Count)
    try {
        $script:ScanReportPath = Save-ScanReport
        Write-Log "Scan report saved: $($script:ScanReportPath)"
    } catch {
        $script:ScanReportPath = $null
        Write-Log "Scan report could not be saved: $(Get-ErrorWords $_ -Log)"
    }
    Save-ScanResults
}

# ---------------------------------------------------------------- scan report (written automatically when a scan finishes)

function Get-HtmlText([string]$Text) { return [Net.WebUtility]::HtmlEncode($Text) }
function Format-Count($Value) { return '{0:N0}' -f [double]$Value }
function Format-Hms([double]$Seconds) { $s = Get-WholeSeconds $Seconds; return '{0:00}:{1:00}:{2:00}' -f [Math]::Floor($s / 3600), ([Math]::Floor($s / 60) % 60), ($s % 60) }
function Write-CsvRow([IO.StreamWriter]$Writer, [object[]]$Values) {
    $parts = New-Object 'string[]' $Values.Length
    for ($i = 0; $i -lt $Values.Length; $i++) { $parts[$i] = '"' + ([string]$Values[$i]).Replace('"', '""') + '"' }
    $Writer.WriteLine([string]::Join(',', $parts))
}

function Get-ExtraBytes($Group) {
    # A pair or an overlap is counted through the duplicate files listed under it.
    if ($Group.Kind -eq 'pair' -or $Group.Relation -eq 'OVERLAP') { return [double]0 }
    if ($Group.Kind -eq 'contained') { return [double]$Group.Size - [double]$Group.DifferingBytes }
    return [double]$Group.Size * ($Group.Members.Count - 1)
}

# The copies in a row beyond the one that stays: a duplicate folder counts as one copy, however many files it
# holds. A pair or an overlap is counted through the duplicate files listed under it, as its bytes are.
function Get-ExtraCopies($Group) {
    if ($Group.Kind -eq 'pair' -or $Group.Relation -eq 'OVERLAP') { return 0 }
    return [Math]::Max(0, $Group.Members.Count - 1)
}

# Duplicates per category, counted one way for the page and the scan report: the rows of the main duplicates
# list, the extra copies in them and the space those take. A row under a pair or an overlap counts with that
# row's category, where the list, its category filter, the report and its CSV show it. Rows between different
# units (games, programs, projects, photo sets, music albums; $BetweenIds: ids of top-level rows) are left out with
# the rows under them, so
# the bytes add up to the page's "up to ... to free" (DupSummary.WastedBytes). A row whose copies are all in cloud
# sync roots (Test-SyncedRow) counts as a row with its copies, but the organizer removes none of them: its space is
# counted apart (SyncedBytes), and the page and the report show it under the total. SyncedRows counts the rows of the
# list as Rows does: a pair or an overlap once, through the rows under it.
function Get-DupTotalsByCategory($BetweenIds, $Groups = $script:DupGroups) {
    $totals = @{}
    foreach ($category in $script:Categories) { $totals[$category] = @{ Rows = 0; Copies = 0; Bytes = [double]0; SyncedRows = 0; SyncedBytes = [double]0 } }
    $categoryOf = @{}
    foreach ($group in $Groups) { if (-not $group.ParentId) { $categoryOf[[string]$group.Id] = [string]$group.Category } }
    # Asked of a row only when its first copy starts with a sync root's path (a string compare here): the full check of
    # every row of a big scan took seconds.
    $rootPaths = @(foreach ($root in $script:SyncRoots) { [string]$root.Path })
    $syncedTops = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($group in $Groups) {
        $topId = if ($group.ParentId) { [string]$group.ParentId } else { [string]$group.Id }
        if ($BetweenIds.Contains($topId)) { continue }
        $category = if ($group.ParentId -and $categoryOf.ContainsKey($topId)) { $categoryOf[$topId] } else { [string]$group.Category }
        $entry = $totals[$category]; if ($null -eq $entry) { $entry = $totals['Other'] }
        if (-not $group.ParentId) { $entry.Rows++ }
        $entry.Copies += Get-ExtraCopies $group
        # A row of saved results found through a name ending in a dot or a space, or one Windows reserves for a device
        # (Import-ScanResults), counts as a row with its copies, but nothing in it is removed: its space is counted neither
        # as space to free nor as synced. So does a row the last removal changed (Update-ResultsAfterRemoval): every copy
        # carries its reason, so the first one tells.
        if ($group.Trimmed) { continue }
        $firstCopy = $null
        foreach ($member in $group.Members) { $firstCopy = $member; break }
        if ($firstCopy -and [string]$firstCopy.LockReason -ceq $script:ChangedRowReason) { continue }
        $synced = $false
        if ($rootPaths.Count) {
            $first = [string]$firstCopy.Path
            foreach ($rootPath in $rootPaths) { if ($first.StartsWith($rootPath, [StringComparison]::OrdinalIgnoreCase)) { $synced = Test-SyncedRow $group; break } }
        }
        if ($synced) { if ($syncedTops.Add($topId)) { $entry.SyncedRows++ }; $entry.SyncedBytes += Get-ExtraBytes $group }
        else { $entry.Bytes += Get-ExtraBytes $group }
    }
    return $totals
}

# A row where every copy sits inside a game, program, project, photo set or music album (copies inside one and the same
# are never listed), so nothing in it can be removed on its own. Such rows are listed in a section of their
# own, for checking, and are not counted as space to free.
function Test-BetweenUnits($Group) {
    if (@($Group.Members).Count -lt 2) { return $false }
    $units = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($member in $Group.Members) {
        if (-not $member.UnitPath -or [string]::Equals([string]$member.UnitPath, [string]$member.Path, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if (-not $member.Locked -and $member.Role -notin @('container', 'pairA', 'pairB')) { return $false }
        [void]$units.Add([string]$member.UnitPath)
    }
    # At least two different ones: copies all inside one and the same are never listed at all.
    return $units.Count -ge 2
}

# Every copy sits inside one and the same unit (a game, program, project, photo set or music album) and none can be
# removed: such a row is
# never listed. Used for results saved before step 4 checked this again after copies left a row.
function Test-InOneUnit($Members) {
    $first = $null
    foreach ($member in $Members) {
        if ($member.Delete -or -not $member.Locked -or -not $member.UnitPath -or [string]::Equals([string]$member.UnitPath, [string]$member.Path, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        if ($null -eq $first) { $first = [string]$member.UnitPath }
        elseif (-not [string]::Equals($first, [string]$member.UnitPath, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return $null -ne $first
}

# Ids of the top-level rows that go to that section. A row under a pair or an overlap goes with it; if one
# of those rows has a copy that can be removed, the pair or overlap stays in the main list.
# Worked out once per set of results and stored: checking every row took about half a second on a big scan,
# on every page request. Results are only ever replaced whole: a scan starting, step 4 finishing and loading
# saved results each put a new array in $script:DupGroups. So the stored answer belongs to that one array (and
# to the results version), and any other array is worked out again. Code that changes rows or copies in place
# after they are listed must call Update-ResultsVersion; a test lists every place that writes what the check
# reads. -Fresh works it out without the stored answer. The caller always gets a set of its own to change.
$script:ResultsVersion = 0
$script:BetweenStore = $null
function Update-ResultsVersion { $script:ResultsVersion++ }
function Get-BetweenUnitIds([switch]$Fresh) {
    $groups = $script:DupGroups
    $store = $script:BetweenStore
    if (-not $Fresh -and $store -and [object]::ReferenceEquals($store.Groups, $groups) -and $store.Version -eq $script:ResultsVersion -and $store.Count -eq $groups.Count) {
        return , [System.Collections.Generic.HashSet[string]]::new([string[]]$store.Ids)
    }
    $ids = New-Object 'System.Collections.Generic.HashSet[string]'
    $mixed = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($group in $groups) {
        $between = Test-BetweenUnits $group
        if ($group.ParentId) { if (-not $between) { [void]$mixed.Add([string]$group.ParentId) } }
        elseif ($between) { [void]$ids.Add([string]$group.Id) }
    }
    foreach ($id in $mixed) { [void]$ids.Remove($id) }
    if (-not $Fresh) { $script:BetweenStore = @{ Groups = $groups; Version = $script:ResultsVersion; Count = $groups.Count; Ids = [string[]]@($ids) } }
    return , $ids
}

# What an item holds that the scan did not read, as its note in the scan report: "+ 3.5 MB not scanned (names starting
# with a dot)". The amount is all a move takes beyond the size the scan read (MoveSize - Size); none under 1 MB, as
# nearly every picture folder holds a Thumbs.db or desktop.ini of a few KB. Named biggest first: each kind of at least
# 1 MB, and the biggest one always. What the kinds the scan counted (TopRec.Unscanned) do not cover is "other": for a
# chosen folder that moves as one, what sits right in it outside its items (Set-RootRoles measures it whole); for an
# item saved by an earlier version, which did not count the kinds, all of it.
$script:UnscannedKindWords = [ordered]@{
    Dot = 'names starting with a dot'
    Windows = "Windows' own system files"
    Junk = 'files such as Thumbs.db and desktop.ini (JunkFiles)'
    Other = 'other files the scan does not read'
}
function Get-UnscannedBytes($Top) { return [Math]::Max([long]0, [long]$Top.MoveSize - [long]$Top.Size) }
function Get-UnscannedNote($Top) {
    [long]$gap = Get-UnscannedBytes $Top
    if ($gap -lt 1MB) { return '' }
    $bytes = @{}; [long]$known = 0
    foreach ($kind in 'Dot', 'Windows', 'Junk') { $bytes[$kind] = $(if ($Top.Unscanned) { [long]$Top.Unscanned[$kind] } else { [long]0 }); $known += $bytes[$kind] }
    $bytes.Other = [Math]::Max([long]0, $gap - $known)
    # Biggest first; of the same size, in the order above.
    $kinds = @(@($script:UnscannedKindWords.Keys) | Where-Object { $bytes[$_] -gt 0 } | Sort-Object @{ Expression = { $bytes[$_] }; Descending = $true }, @{ Expression = { @($script:UnscannedKindWords.Keys).IndexOf($_) } })
    $named = @(for ($i = 0; $i -lt $kinds.Count; $i++) { if ($i -eq 0 -or $bytes[$kinds[$i]] -ge 1MB) { $script:UnscannedKindWords[$kinds[$i]] } })
    return "+ $(Format-Bytes $gap) not scanned ($($named -join '; '))"
}

# The note of a row of the scan report for a chosen folder that moves as one (a group item, Get-PlanTops): what it is
# and how many items it holds; for one that stays, why first. The kind of a game, program, project... is the unit's own
# (TopUnits Self), whatever unit it is.
function Get-GroupRowNote($Group) {
    $count = @($Group.Members).Count
    $items = "$(Format-Count $count) $(if ($count -eq 1) { 'item' } else { 'items' }) in it"
    if ($Group.UnsafeReason) { return "$($Group.UnsafeReason) · $items" }
    if ($Group.Kind -eq 'profiles') {
        $names = @(foreach ($id in @($Group.Members)) { $member = $script:TopById[[string]$id]; if ($member) { [string]$member.Name } })
        return "profile folders side by side on the drive, moved together: $($names -join ', ')"
    }
    $units = if ($script:TopUnits) { $script:TopUnits[[string]$Group.Id] } else { $null }
    if ($units -and $units.Self) { return "one $(Get-UnitWord ([string]$units.Self)), moved as a whole: $items" }
    return "chosen folder, moved as a whole: $items"
}

# Writes Reports\Scan-Report-<date>.html (summary, where files are, every duplicate group, empty and
# skipped folders) and a CSV of every duplicate copy. Read-only: it only describes the scan.
function Save-ScanReport {
    $job = $script:Job
    $stamp = Get-Date -Format 'yyyyMMdd-HHmm'
    # One reading of the clock for the header, the steps and the total, so they all say the same whole seconds.
    $elapsed = Get-ScanElapsed
    $sb = New-Object Text.StringBuilder
    $null = $sb.Append('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="organizer-report-format" content="2"><title>Scan report</title><style>body{font:14px/1.45 "Segoe UI",Arial,sans-serif;color:#18222d;background:#eef2f5;margin:0;padding:24px}main{max-width:1200px;margin:0 auto;background:#fff;border:1px solid #dfe5eb;border-radius:10px;padding:24px}h1{margin:0 0 4px;font-size:22px}h2{font-size:18px;margin:28px 0 8px;border-bottom:2px solid #dfe5eb;padding-bottom:4px}.muted{color:#5d6b79}table{border-collapse:collapse;width:100%;margin:8px 0}th,td{text-align:left;padding:5px 8px;border-bottom:1px solid #dfe5eb;vertical-align:top}th{background:#f5f7f9;font-size:12.5px;color:#5d6b79}.num{text-align:right;white-space:nowrap}tfoot td{font-weight:700;border-top:2px solid #b8c4cf}.path{font:12.5px Consolas,monospace;overflow-wrap:anywhere}.hot{color:#b42318;font-weight:700}details{border:1px solid #dfe5eb;border-radius:8px;padding:6px 12px;margin:8px 0}summary{cursor:pointer;font-weight:600}.group{margin:6px 0 10px;padding:6px 10px;background:#f5f7f9;border-radius:6px}.group b{font-size:12.5px}.keep{color:#1b7a45;font-size:11.5px;font-weight:700}.lock{color:#b54708;font-size:11.5px;font-weight:600}.badge{display:inline-block;font-size:11px;font-weight:700;border-radius:99px;padding:0 7px;background:#e7f0fb;color:#1662b8}.group.child{margin:6px 0 6px 24px;background:#fff;border:1px dashed #dfe5eb}</style></head><body><main>')
    $null = $sb.Append("<h1>Scan report</h1><p class='muted'>Created $(Get-OrganizerStamp) &middot; Scanned: $(Get-HtmlText ($script:ScanRoots -join ', ')) &middot; $(Format-Count $job.FilesFound) files in $(Format-Count $job.DirsScanned) folders &middot; $(Format-Bytes $job.BytesFound) &middot; scan time $(Format-Hms $elapsed) &middot; $(Format-Count $job.CacheHits) files reused from earlier checks &middot; $(Format-Count $job.HashFailed) files and $(Format-Count $job.UnreadableFolders) folders unreadable &middot; $(Format-Count $script:DotItems.Count) names starting with a dot skipped</p>")

    # The folders you excluded, right after the folders scanned.
    if ($script:ScanExcluded.Count) { $null = $sb.Append("<p class='muted'>Excluded from this scan ($(Format-Count $script:ScanExcluded.Count)): not read, so nothing in them is compared, moved or removed: $(Get-HtmlText ($script:ScanExcluded -join ', '))</p>") }
    $stepSeconds = Get-StepSeconds $elapsed
    $stepLabels = [ordered]@{ enumerate = '1 Find files'; partial = '2 Same size &rarr; quick check'; hash = '3 Byte-for-byte check (SHA-256)'; folders = '4 Compare folders' }
    $stepParts = foreach ($stepName in $stepLabels.Keys) { if ($null -ne $stepSeconds.$stepName) { "$($stepLabels[$stepName]) <b>$(Format-Hms $stepSeconds.$stepName)</b>" } }
    $null = $sb.Append("<p class='muted'>Time per step (pauses not counted): $($stepParts -join ' &middot; ') &middot; total <b>$(Format-Hms $elapsed)</b></p>")

    # Rows where every copy is inside a different game, program or project: listed in their own section.
    $betweenIds = Get-BetweenUnitIds

    # The items Review & move sorts, each in the category the page gives it (Get-Plan): a chosen folder that moves as one
    # is one item (Get-PlanTops), and an archive next to a folder of the same name counts with that folder. The roles of
    # the chosen folders are the scan's own (Set-RootRoles): the report is written once, when the scan finishes.
    $planEntries = Get-Plan
    $planByCategory = @{}
    foreach ($category in $script:Categories) { $planByCategory[$category] = New-Object 'System.Collections.Generic.List[object]' }
    foreach ($entry in $planEntries) { if ($planByCategory.ContainsKey([string]$entry.Category)) { [void]$planByCategory[[string]$entry.Category].Add($entry.Top) } }

    # Summary by category: what was found, then the duplicates, counted the way the page counts them.
    $dupByCategory = Get-DupTotalsByCategory $betweenIds
    $null = $sb.Append('<h2>Summary by category</h2><table><thead><tr><th>Category</th><th class="num">Files found</th><th class="num">Size of files</th><th class="num">Items to sort (top level)</th><th class="num">Size of these items</th><th class="num">Rows in the duplicates list</th><th class="num">Extra copies (a folder counts as one)</th><th class="num">Space to free (up to)</th></tr></thead><tbody>')
    $totals = @{ Files = 0.0; Bytes = 0.0; Items = 0.0; ItemBytes = 0.0; Rows = 0.0; Copies = 0.0; Free = 0.0 }
    foreach ($category in $script:Categories) {
        $itemCount = $planByCategory[$category].Count
        [long]$itemBytes = 0
        foreach ($top in $planByCategory[$category]) { $itemBytes += [long]$top.Size }
        $dups = $dupByCategory[$category]
        $totals.Files += $job.CatFiles[$category]; $totals.Bytes += $job.CatBytes[$category]; $totals.Items += $itemCount; $totals.ItemBytes += $itemBytes
        $totals.Rows += $dups.Rows; $totals.Copies += $dups.Copies; $totals.Free += $dups.Bytes
        $null = $sb.Append("<tr><td>$category</td><td class='num'>$(Format-Count $job.CatFiles[$category])</td><td class='num'>$(Format-Bytes $job.CatBytes[$category])</td><td class='num'>$(Format-Count $itemCount)</td><td class='num'>$(Format-Bytes $itemBytes)</td><td class='num'>$(Format-Count $dups.Rows)</td><td class='num$(if ($dups.Copies) { ' hot' })'>$(Format-Count $dups.Copies)</td><td class='num$(if ($dups.Bytes) { ' hot' })'>$(Format-Bytes $dups.Bytes)</td></tr>")
    }
    $null = $sb.Append("</tbody><tfoot><tr><td>Total</td><td class='num'>$(Format-Count $totals.Files)</td><td class='num'>$(Format-Bytes $totals.Bytes)</td><td class='num'>$(Format-Count $totals.Items)</td><td class='num'>$(Format-Bytes $totals.ItemBytes)</td><td class='num'>$(Format-Count $totals.Rows)</td><td class='num'>$(Format-Count $totals.Copies)</td><td class='num'>$(Format-Bytes $totals.Free)</td></tr></tfoot></table>")
    # Rows whose copies are all in cloud sync roots: their space is not in the total above; it is shown here.
    $synced = @{ Rows = 0; Bytes = [double]0 }
    foreach ($entry in $dupByCategory.Values) { $synced.Rows += $entry.SyncedRows; $synced.Bytes += $entry.SyncedBytes }
    if ($synced.Rows) {
        $null = $sb.Append("<p class='muted'>&#9729; Not in the space to free: $(Format-Bytes $synced.Bytes) in $(Format-Count $synced.Rows) $(if ($synced.Rows -eq 1) { 'row' } else { 'rows' }) whose copies are all in cloud sync roots (OneDrive and the like). The organizer removes none of those copies: delete the extra ones in the provider, which syncs the deletion to your other devices.</p>")
    }
    $null = $sb.Append('<ul class="muted" style="margin:4px 0;padding-left:20px">' +
        '<li><b>Files found</b>, <b>Size of files</b>: every file in the scanned folders, counted one by one by its own type, so a game&rsquo;s .dll and .pak files count as Other.</li>' +
        '<li><b>Items to sort (top level)</b>: the items right inside the scanned folders, each judged as a whole: a game folder is one Games item, and so is a chosen folder that moves as one (a game, a program, a project, or a folder of its own). These are the items Review &amp; move sorts.</li>' +
        '<li><b>Size of these items</b>: what the scan read in those items, all their files together, so a game&rsquo;s size shows in the Games row.</li>' +
        '<li><b>Rows in the duplicates list</b>: the rows of the main duplicates list, on the page and below. Duplicate files listed under a pair of folders count with that pair. Matches between different games, programs, projects, photo sets and music albums are not counted; they have a section of their own.</li>' +
        '<li><b>Extra copies</b>: the copies beyond the one that stays, in those rows. A duplicate folder counts as one copy, however many files it holds; a pair of folders that only partly match counts through the duplicate files listed under it. The Categories list on the page shows the same number.</li>' +
        '<li><b>Space to free (up to)</b>: the space those extra copies take; for a folder inside another, only the part also found elsewhere. The total is the page&rsquo;s &ldquo;up to &hellip; to free&rdquo;. Locked copies are counted too, so removing what can be removed may free less. Rows whose copies are all in cloud sync roots are not: their space is shown under this table.</li>' +
        '<li>While a scan runs, the progress card on the page counts duplicate files one by one, before folders are compared, so its numbers are bigger.</li></ul>')

    # Where each category was found
    $null = $sb.Append('<h2>Where files were found, by category</h2><p class="muted">Top-level items of the scanned folders, biggest first: the items Review &amp; move sorts. A folder counts as one unit, and so does a chosen folder that moves as one. Size is what the scan read. A note gives what else an item holds that the scan did not read; a move takes that along.</p>')
    foreach ($category in $script:Categories) {
        $inCategory = @($planByCategory[$category] | Sort-Object Size -Descending)
        if (-not $inCategory.Count) { continue }
        $byDrive = $inCategory | Group-Object { [IO.Path]::GetPathRoot($_.Path) } | ForEach-Object {
            [long]$read = 0; [long]$notRead = 0
            foreach ($top in $_.Group) { $read += [long]$top.Size; $notRead += Get-UnscannedBytes $top }
            '{0} {1} items ({2}{3})' -f $_.Name, (Format-Count $_.Count), (Format-Bytes $read), $(if ($notRead -ge 1MB) { "; + $(Format-Bytes $notRead) not scanned" })
        }
        $null = $sb.Append("<details><summary>$category &mdash; $(Format-Count $inCategory.Count) items &middot; $(@($byDrive | ForEach-Object { Get-HtmlText $_ }) -join ' &middot; ')</summary><table><thead><tr><th>Name</th><th>Location</th><th class='num'>Files</th><th class='num'>Size</th><th>Note</th></tr></thead><tbody>")
        foreach ($top in $inCategory) {
            $note = if ($top.Kind) { Get-GroupRowNote $top } elseif ($top.UnsafeReason) { $top.UnsafeReason } elseif (-not $top.Class.Sure) { "unclear type (score $($top.Class.Score))" } else { '' }
            # What it holds that the scan did not read comes first.
            $note = @((Get-UnscannedNote $top), $note | Where-Object { $_ }) -join ' · '
            # The full path in the title of the name: the testing data learns the name from it (a name here stands without its folder).
            $null = $sb.Append("<tr><td title='$(Get-HtmlText $top.Path)'>$(if ($top.IsDirectory) { '&#128193; ' })$(Get-HtmlText $top.Name)</td><td class='path'>$(Get-HtmlText $(if ($top.Kind -eq 'profiles') { $top.Path } else { [IO.Path]::GetDirectoryName($top.Path) }))</td><td class='num'>$(Format-Count $top.FileCount)</td><td class='num'>$(Format-Bytes $top.Size)</td><td class='muted'>$(Get-HtmlText $note)</td></tr>")
        }
        $null = $sb.Append('</tbody></table></details>')
    }

    # Duplicates by category, biggest saving first
    $null = $sb.Append('<h2>Duplicates by category</h2><p class="muted">One row per match, at the highest folder that matches: identical folders, and folders inside others, are listed as folders, and nothing inside them is listed again. Duplicate files of two folders that only partly match are listed under that pair of folders. Each row shows its relation, coverage both ways, what it frees and which copy stays and why; tiers: A sure, B a tie, R review by hand. Every copy is also listed in the CSV next to this report.</p>')
    # One pass into categories (rows under a pair or an overlap go with it); groups are already sorted biggest saving first.
    $byCategory = @{}
    $childrenOf = @{}
    $betweenGroups = New-Object 'System.Collections.Generic.List[object]'
    foreach ($category in $script:Categories) { $byCategory[$category] = New-Object 'System.Collections.Generic.List[object]' }
    foreach ($group in $script:DupGroups) {
        if ($group.ParentId) {
            if (-not $childrenOf.ContainsKey($group.ParentId)) { $childrenOf[$group.ParentId] = New-Object 'System.Collections.Generic.List[object]' }
            [void]$childrenOf[$group.ParentId].Add($group); continue
        }
        if ($betweenIds.Contains([string]$group.Id)) { [void]$betweenGroups.Add($group); continue }
        $bucket = $byCategory[[string]$group.Category]; if ($null -eq $bucket) { $bucket = $byCategory['Other'] }; [void]$bucket.Add($group)
    }
    $csvPath = Join-Path $script:ReportFolder "Scan-Report-$stamp-duplicates.csv"
    $csv = New-Object System.IO.StreamWriter($csvPath, $false, (New-Object System.Text.UTF8Encoding($true)))
    $csv.WriteLine('"Category","Group","Kind","Match","Copies","Size","Files","SuggestedKeep","Path","Modified","Relation","Role","CoverageThisInOther","CoverageOtherInThis","Tie","SuggestedRemove","LockedBecause","Note","FolderDuplicatePct","Volume","Tier","Badges","Parent","KeepReason","Freed"')
    $writeMember = {
        param($Group, $Member, [string]$Category)
        $keeper = if ($Group.Kind -eq 'contained') { $Member.Role -eq 'container' } else { [bool]$Member.Keep }
        $match = if ($Group.Kind -in @('contained', 'pair')) { "$($Group.Pct)%" } else { 'identical' }
        $coverThis = ''; $coverOther = ''
        if ($Group.Kind -in @('contained', 'pair')) {
            if ($Member.Role -in @('container', 'pairB')) { $coverThis = "$($Group.PctB)%"; $coverOther = "$($Group.Pct)%" } else { $coverThis = "$($Group.Pct)%"; $coverOther = "$($Group.PctB)%" }
        }
        Write-CsvRow $csv @($Category, $Group.Id, $Group.Kind, $match, $Group.Members.Count, $Member.Size, $Member.FileCount, $keeper, $Member.Path, $Member.Modified,
            $Group.Relation, $Member.Role, $coverThis, $coverOther, [bool]$Member.Tie, [bool]$Member.Delete, $Member.LockReason, $Member.Note, $Member.FolderPct, $Member.Volume,
            $Member.Tier, (@($Group.Badges) -join ' '), $Group.ParentId, $Group.KeepReason, $Group.Freed)
    }
    $writeGroup = {
        param($Group, [string]$Category, [bool]$InHtml, [bool]$Child)
        if (-not $InHtml) { foreach ($member in $Group.Members) { & $writeMember $Group $member $Category }; return }
        # A folder the scan did not read fully is never claimed whole (the page's words, NotFullyRead).
        $far = if ($Group.NotFullyRead) { ', as far as the scan read' } else { '' }
        $title = switch ($Group.Kind) {
            'folders' {
                if ($Group.Relation -eq 'SAME_CONTENT') { "Same content, different inner names$far &middot; $(Format-Count $Group.FileCount) files &middot; $(Format-Bytes $Group.Size) each &middot; $($Group.Members.Count) copies &middot; not ticked for you" }
                else { "Identical folders$far &middot; $(Format-Count $Group.FileCount) files &middot; $(Format-Bytes $Group.Size) each &middot; $($Group.Members.Count) copies" }
            }
            'contained' {
                switch ($Group.Relation) {
                    'SAME_FILES' { "Same files, arranged differently$far &middot; $(Format-Count $Group.FileCount) files &middot; $(Format-Bytes $Group.Size)" }
                    'OVERLAP' { "Overlap: $($Group.Pct)% of this folder is in the other, $($Group.PctB)% of the other is in this one &middot; never removed automatically &middot; $(Format-Count $Group.DifferingCount) files ($(Format-Bytes $Group.DifferingBytes)) exist only here" }
                    default { "$(if ($Group.NotFullyRead) { "Folder inside another, as far as the scan read (100% of the $(Format-Count $Group.CountA) files it read)" } else { "Folder fully inside another (100% of its $(Format-Count $Group.CountA) files)" }) &middot; the other holds $(Format-Count $Group.OnlyInBCount) more files; $($Group.PctB)% of it is in this one &middot; $(Format-Bytes $Group.Size)" }
                }
            }
            'pair' { "Two folders share $(Format-Count $Group.ChildCount) duplicate $(if ($Group.ChildCount -eq 1) { 'file' } else { 'files' }) ($(Format-Bytes $Group.Size)): A in B $($Group.Pct)%, B in A $($Group.PctB)% (files directly in each) &middot; the folders differ, so only the files are offered" }
            default { "Identical files &middot; $(Format-Bytes $Group.Size) each &middot; $($Group.Members.Count) copies" }
        }
        if ($Group.Tie) { $title += ' &middot; TIE: either copy is fine' }
        $badges = (@($Group.Badges) | ForEach-Object { "<span class=badge>$(Get-HtmlText $_)</span>" }) -join ' '
        $extra = @()
        if ($Group.Freed) { $extra += "frees $(Format-Bytes $Group.Freed)" }
        if ($Group.KeepReason) { $extra += "keep: $(Get-HtmlText $Group.KeepReason)" }
        if ($Group.Alias) { $extra += "<span class=hot>$(Get-HtmlText $Group.Alias)</span>" }
        $syncNote = Get-SyncedGroupNote $Group
        if ($syncNote) { $extra += Get-HtmlText $syncNote }
        $null = $sb.Append("<div class='group$(if ($Child) { ' child' })'>$badges <b>$title</b>$(if ($extra.Count) { "<div class=muted>$($extra -join ' &middot; ')</div>" })")
        foreach ($member in $Group.Members) {
            $keeper = if ($Group.Kind -eq 'contained') { $member.Role -eq 'container' } else { [bool]$member.Keep }
            $tag = if ($member.Role -eq 'pairA') { ' <span class=muted>A</span>' } elseif ($member.Role -eq 'pairB') { ' <span class=muted>B</span>' } elseif ($keeper) { $(if ($Group.Kind -eq 'contained') { ' <span class=keep>CONTAINER (keeps the files)</span>' } else { ' <span class=keep>SUGGESTED KEEP</span>' }) } else { '' }
            if ($member.LockReason -and $member.Role -notin @('container', 'pairA', 'pairB')) { $tag += " <span class=lock>LOCKED: $(Get-HtmlText $member.LockReason)</span>" }
            if ($member.Tier -and -not $member.Locked) { $tag += " <span class=muted>tier $($member.Tier)</span>" }
            if ($member.Note) { $tag += " <span class=lock>$(Get-HtmlText $member.Note)</span>" }
            if ($member.KeptIn) { $tag += " <span class=muted>in a folder you keep in place ($(Get-HtmlText $member.KeptIn))</span>" }
            if ($null -ne $member.FolderPct -and $Group.Kind -eq 'files') { $tag += " <span class=muted>(1 of $(Format-Count $member.FolderFiles) files in its folder, folder $($member.FolderPct)% duplicated)</span>" }
            $null = $sb.Append("<div class='path'>$(Get-HtmlText $member.Path)$tag</div>")
            & $writeMember $Group $member $Category
        }
    }
    # A row with the rows under it (the first 50 of those in the HTML, all of them in the CSV).
    $writeTree = {
        param($Group, [string]$Category, [bool]$InHtml)
        & $writeGroup $Group $Category $InHtml $false
        if ($childrenOf.ContainsKey($Group.Id)) {
            $childShown = 0
            foreach ($child in $childrenOf[$Group.Id]) {
                $childInHtml = $InHtml -and $childShown -lt 50
                $childShown++
                & $writeGroup $child $Category $childInHtml $true
                if ($childInHtml) { $null = $sb.Append('</div>') }
            }
            if ($InHtml -and $childShown -gt 50) { $null = $sb.Append("<div class=muted>&hellip;and $(Format-Count ($childShown - 50)) more duplicate files under this row, all in the CSV</div>") }
        }
        if ($InHtml) { $null = $sb.Append('</div>') }
    }
    $limit = [int]$Settings.MaxGroupsShownPerCategory
    try {
    foreach ($category in $script:Categories) {
        $groups = $byCategory[$category]
        if (-not $groups.Count) { continue }
        # The same space to free as in the summary above: the rows here and the rows under them.
        [double]$extraTotal = $dupByCategory[$category].Bytes
        # The rows here whose copies are all in cloud sync roots: their space apart, as in the summary.
        $syncedHere = if ($dupByCategory[$category].SyncedRows) { " &middot; $(Format-Bytes $dupByCategory[$category].SyncedBytes) more in rows whose copies are all in cloud sync roots" } else { '' }
        $note = if ($groups.Count -gt $limit) { " &middot; the $(Format-Count $limit) biggest are listed here, all of them in the CSV" } else { '' }
        $null = $sb.Append("<details><summary>$category &mdash; $(Format-Count $groups.Count) $(if ($groups.Count -eq 1) { 'row' } else { 'rows' }) &middot; $(Format-Bytes $extraTotal) in extra copies$syncedHere$note</summary>")
        $shown = 0
        foreach ($group in $groups) {
            & $writeTree $group $category ($shown -lt $limit)
            $shown++
        }
        $null = $sb.Append('</details>')
    }
    # Matches between different games, programs, projects, photo sets and music albums: nothing in them can be removed on its own.
    if ($betweenGroups.Count) {
        $note = if ($betweenGroups.Count -gt $limit) { " &middot; the $(Format-Count $limit) biggest are listed here, all of them in the CSV" } else { '' }
        $null = $sb.Append("<h2>Matches between different games, programs, projects, photo sets and music albums</h2><p class='muted'>Every copy in these rows sits inside a game, program, project, photo set or music album, and those are only ever removed as a whole, so nothing here can be removed on its own. What is inside one and the same game is never compared; these are matches between different ones, listed for checking. They are not counted as space to free.</p>")
        $null = $sb.Append("<details><summary>$(Format-Count $betweenGroups.Count) $(if ($betweenGroups.Count -eq 1) { 'row' } else { 'rows' })$note</summary>")
        $shown = 0
        foreach ($group in $betweenGroups) {
            $category = if ($byCategory.ContainsKey([string]$group.Category)) { [string]$group.Category } else { 'Other' }
            & $writeTree $group $category ($shown -lt $limit)
            $shown++
        }
        $null = $sb.Append('</details>')
    }
    } finally { $csv.Dispose() }
    if (-not $script:DupGroups.Count) { Remove-Item -LiteralPath $csvPath -ErrorAction SilentlyContinue }
    if ($script:EmptyFolders.Count) {
        $null = $sb.Append("<h2>Empty folders</h2><details><summary>$(Format-Count $script:EmptyFolders.Count) empty folders (not duplicates)</summary>")
        foreach ($folder in $script:EmptyFolders) { $null = $sb.Append("<div class='path'>$(Get-HtmlText $folder.Path)</div>") }
        $null = $sb.Append('</details>')
    }
    if ($script:Skipped.Count) {
        $null = $sb.Append("<h2>Not scanned or skipped</h2><details><summary>$(Format-Count $script:Skipped.Count) items</summary><table><thead><tr><th>Path</th><th>Why</th></tr></thead><tbody>")
        foreach ($skippedItem in $script:Skipped) { $null = $sb.Append("<tr><td class='path'>$(Get-HtmlText $skippedItem.Path)</td><td>$(Get-HtmlText $skippedItem.Reason)</td></tr>") }
        $null = $sb.Append('</tbody></table></details>')
    }
    if ($script:DotItems.Count) {
        $dotFolders = @($script:DotItems | Where-Object IsFolder).Count
        $null = $sb.Append("<h2>Names starting with a dot (skipped)</h2><p class='muted'>Folders and files such as .git, .idea or .gitignore hold tool and program data. They are never scanned, compared, moved or removed, and a folder that holds one is never removed as a duplicate. Biggest first. A folder right in a chosen folder is not measured, so it has no size here.</p><details><summary>$(Format-Count $dotFolders) folders, $(Format-Count ($script:DotItems.Count - $dotFolders)) files</summary><table><thead><tr><th>Path</th><th>Type</th><th class='num'>Size</th></tr></thead><tbody>")
        $listed = 0
        # Biggest first; then those with no size (a folder right in a chosen folder), folders first, by path.
        foreach ($item in @($script:DotItems | Sort-Object @{ Expression = { $null -eq $_.Size } }, @{ Expression = { [long]$_.Size }; Descending = $true }, @{ Expression = { -not $_.IsFolder } }, Path)) {
            if ($listed -ge 20000) { $null = $sb.Append("<tr><td colspan='3' class='muted'>&hellip;and $(Format-Count ($script:DotItems.Count - $listed)) more</td></tr>"); break }
            $null = $sb.Append("<tr><td class='path'>$(Get-HtmlText $item.Path)</td><td>$(if ($item.IsFolder) { 'folder' } else { 'file' })</td><td class='num'>$(if ($null -ne $item.Size) { Format-Bytes $item.Size })</td></tr>")
            $listed++
        }
        $null = $sb.Append('</tbody></table></details>')
    }
    $null = $sb.Append('</main></body></html>')

    $htmlPath = Join-Path $script:ReportFolder "Scan-Report-$stamp.html"
    [IO.File]::WriteAllText($htmlPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    return $htmlPath
}

# Runs scan work for up to $Milliseconds; called by the server loop when no request is waiting.
function Invoke-ScanSlice([int]$Milliseconds) {
    if (-not (Test-ScanRunning) -or $script:Job.Paused) { return $false }
    $job = $script:Job
    if ($job.Phase -in @('enumerate', 'partial', 'hash') -and ((Get-Date) - $job.LastCheckpoint).TotalMinutes -ge $Settings.CheckpointMinutes) {
        if ($job.Phase -eq 'enumerate') { Save-ScanState $false } else { Save-HashCache }
        return $true
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        while ($watch.ElapsedMilliseconds -lt $Milliseconds -and (Test-ScanRunning)) {
            switch ($job.Phase) {
                'restore' { Invoke-RestoreStep $watch $Milliseconds }
                'enumerate' { Invoke-EnumerateStep }
                'partial' { Invoke-PartialStep $watch $Milliseconds }
                'hash' { Invoke-HashStep $watch $Milliseconds }
                'folders' {
                    Invoke-FolderStep $watch $Milliseconds
                    if ($job.Fold -and $job.Fold.Stage -eq 'done') { $job.Fold = $null; Complete-Scan }
                }
            }
        }
    } catch {
        $job.Error = (Get-ErrorWords $_)
        $failedWhy = Get-ErrorWords $_ -Log
        $job.Phase = 'failed'
        Close-HashStream
        Save-HashCache
        Write-Log "Scan failed: $failedWhy"
    }
    return $true
}

function Get-ScanProgress {
    $job = $script:Job
    if (-not $job) { return $null }
    $categories = foreach ($category in $script:Categories) {
        [pscustomobject]@{ Name = $category; Files = [int]$job.CatFiles[$category]; Dups = [int]$job.CatDups[$category]; Bytes = [long]$job.CatBytes[$category]; DupBytes = [long]$job.CatDupBytes[$category] }
    }
    # One reading of the clock for the total and the running step, so the step never shows more than the total.
    $elapsed = Get-ScanElapsed
    return [pscustomobject]@{
        Phase = $job.Phase; Error = $job.Error
        FilesFound = $job.FilesFound; DirsScanned = $job.DirsScanned; BytesFound = $job.BytesFound
        PartialDone = $job.PartialIndex; PartialTotal = if ($job.PartialQueue) { $job.PartialQueue.Count } else { 0 }
        HashDone = $job.HashDone; HashTotal = $job.HashTotal
        HashFilesDone = $job.HashIndex; HashFilesTotal = if ($job.HashQueue) { $job.HashQueue.Count } else { 0 }
        CacheHits = $job.CacheHits
        UnreadableFiles = $job.HashFailed; UnreadableFolders = [int]$job.UnreadableFolders; DotNames = $script:DotItems.Count
        Paused = [bool]$job.Paused
        SavedAt = if ($job.SavedAt) { $job.SavedAt.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture) } else { $null }
        Elapsed = Get-WholeSeconds $elapsed
        RestoreTotal = $job.RestoreTotal
        FoldStage = $job.FoldStage; FoldDone = $job.FoldDone; FoldTotal = $job.FoldTotal
        LiveReady = [bool](Test-LiveReady $job)
        StepSeconds = Get-StepSeconds $elapsed
        CurrentPath = $job.CurrentPath
        Categories = @($categories)
    }
}

# ---------------------------------------------------------------- folders not to move
# Removing duplicates and moving are separate jobs. The folders on this list stay where they are: nothing in them, and
# no item that holds one, is moved (status 'stay', see Get-StayReason), while they are still scanned and their copies
# are still listed as duplicates. A copy in one of them is preferred as the copy to keep, from the next scan on: the
# list a scan started with is saved with its results (KeepInPlace in meta.json), and only that one is used for the keeper.
# The list lives in Data\keep-in-place.json, never in the settings file. It is read strictly (OrganizerJson): a broken
# file is never taken for an empty list. It is shown in red on the page with its line and position, and no scan, review
# or move starts until it is fixed. Every write keeps the file before it as keep-in-place.json.bak, and is written to
# keep-in-place.json.tmp first, which then takes the file's place.
$script:KeepInPlacePath = Join-Path (Split-Path $script:HashCachePath) 'keep-in-place.json'
$script:KeepInPlace = @()
$script:KeepInPlaceError = $null
$script:KeepInPlaceStamp = $null
# The list when the scan behind the results shown started (the keeper choice used it), and whether that scan was for
# duplicates only (nothing from it is moved). Both are saved with the results.
$script:ScanKeepFolders = @()
$script:ScanDuplicatesOnly = $false
$script:KeepInPlaceAbout = 'Folders not to move. Organize-Files.ps1 never moves them, anything in them, or anything that holds one; they are still searched for duplicates. Exceptions inside them are in keep-in-place-except.json. Change the list on the page ("Folders not to move"). Full paths, with each \ written \\.'
# Exceptions: folders inside a folder not to move whose contents may be moved after all ("D:\Photos\To sort" in
# "D:\Photos"), and whose copies are not preferred as the copy to keep. They live in a second file, Data\keep-in-place-
# except.json, read and written as strictly as the list: an older organizer does not read it, so it keeps the whole
# folder (more stays put; nothing moves that should not). The deepest listed folder at or above a path decides: a
# folder not to move keeps it, an exception lets it go, and a folder chosen again inside an exception is kept.
# The file also holds the list as it was when the exceptions were saved ("Within"): the list can change without them
# (an older organizer, a hand edit, a page from before the exceptions), and an exception counts only in the folder it
# was made in (Select-KeepExceptKept).
$script:KeepExceptPath = Join-Path (Split-Path $script:HashCachePath) 'keep-in-place-except.json'
$script:KeepExcept = @()
# The exceptions when the scan behind the results shown started (its keeper choice used them); saved with the results.
$script:ScanKeepExcept = @()
$script:KeepExceptAbout = 'Exceptions to the folders not to move (keep-in-place-except.json): what is in these folders may be moved, though they are inside a folder not to move. Change them on the page ("Folders not to move": untick a folder inside a ticked one). Full paths, with each \ written \\. "Within" is the list of folders not to move when they were saved: an exception counts only while the folder of that list it was made in is still the nearest folder of the list above it.'

# Reads the list file strictly: Folders (full paths, as Normalize-Path gives them) and Error (with the line and the
# position for a JSON mistake). A missing file is an empty list.
function Read-KeepInPlaceFile([string]$Path) { return (Read-KeepListFile $Path 'Folders' "The list of folders not to move ($Path)" 'D:\\Photos' 'kept') }
# The exceptions file, read the same strict way: its list is "Except".
# With it, the list it was saved for ("Within"; $null when the file has none, as one written by hand may not).
function Read-KeepExceptFile([string]$Path) { return (Read-KeepListFile $Path 'Except' "The exceptions to the folders not to move ($Path)" 'D:\\Photos\\To sort' 'moved' 'Within') }
# ListName: the name of the list; Example: a path as written in the file; Effect: what could happen to another folder put in
# the place of one whose name Windows drops ('kept' or 'moved'); ExtraName: a second list the file may hold (Within).
function Read-KeepListFile([string]$Path, [string]$ListName, [string]$Lead, [string]$Example, [string]$Effect, [string]$ExtraName) {
    $result = [pscustomobject]@{ Folders = @(); Within = $null; Error = $null; ReadFailed = $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $result }
    try { $text = [IO.File]::ReadAllText($Path) }
    catch {
        $problem = $_.Exception.GetBaseException()
        # In use by another program for a moment (an editor saving it, say), or not readable at all.
        $result.Error = if ($problem -is [IO.IOException]) { "$lead is in use; try again ($(Get-ErrorWords $problem))" } else { "$lead could not be read: $(Get-ErrorWords $problem)" }
        $result.ReadFailed = $true
        return $result
    }
    try { $parsed = [OrganizerJson]::Parse($text) }
    catch {
        $problem = $_.Exception.GetBaseException()
        $result.Error = if ($problem -is [OrganizerJsonException]) { "$lead is not valid JSON at line $($problem.Line), position $($problem.Column): $($problem.Message)" } else { "$lead is not valid JSON: $($problem.Message)" }
        return $result
    }
    if ($parsed -isnot [Collections.Specialized.OrderedDictionary]) { $result.Error = "$lead must hold one { } such as { `"$ListName`": [`"$Example`"] }"; return $result }
    $known = if ($ExtraName) { "`"$ListName`" and `"$ExtraName`"" } else { "`"$ListName`"" }
    foreach ($key in @($parsed.Keys)) {
        $name = [string]$key
        if ($name.StartsWith('_') -or $name -eq $ListName -or ($ExtraName -and $name -eq $ExtraName)) { continue }
        $result.Error = "$lead has a name the organizer does not know: '$name' (only $known and notes starting with _)"
        return $result
    }
    if (-not $parsed.Contains($ListName)) { $result.Error = "$lead has no `"$ListName`" list"; return $result }
    $read = Read-KeepListItems $parsed[$ListName] $ListName $Lead $Example $Effect
    if ($read.Error) { $result.Error = $read.Error; return $result }
    $result.Folders = $read.Folders
    if ($ExtraName -and $parsed.Contains($ExtraName)) {
        $extra = Read-KeepListItems $parsed[$ExtraName] $ExtraName $Lead 'D:\\Photos' $Effect
        if ($extra.Error) { $result.Error = $extra.Error; return $result }
        $result.Within = $extra.Folders
    }
    return $result
}

# The items of one list of a keep file, checked one by one: Folders (normalized, each once) or Error.
function Read-KeepListItems($Items, [string]$ListName, [string]$Lead, [string]$Example, [string]$Effect) {
    $result = [pscustomobject]@{ Folders = @(); Error = $null }
    if ($Items -isnot [object[]]) { $result.Error = "$Lead`: `"$ListName`" must be a list in [ ], such as [`"$Example`"]"; return $result }
    $folders = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $Items.Length; $i++) {
        $item = $Items[$i]
        if ($item -isnot [string] -or $item -notmatch '^[A-Za-z]:\\') { $result.Error = "$lead`: item $($i + 1) of `"$ListName`" must be a full path in double quotes, such as `"$Example`"$(if ($ListName -eq 'Folders') { ' or "C:\\"' })"; return $result }
        # Read as written: normalized, a name ending in a dot or a space would lose it, and another folder be kept (or, for
        # an exception, moved) in its place; a name Windows reserves for a device would lead to the device.
        if (Test-LeftOutPath $item) { $result.Error = "$lead`: item $($i + 1) of `"$ListName`" has $(if ((Get-LeftOutPathKind $item) -eq 'device') { "a name Windows reserves for a device, so the organizer can't check it" } else { "a name ending in a dot or a space, which Windows drops, so another folder could be $Effect in its place" }): $item"; return $result }
        try { $normalized = Normalize-Path $item } catch { $result.Error = "$lead`: item $($i + 1) of `"$ListName`" is not a valid path: $item"; return $result }
        # And as it resolves: a short name (such as HOLIDA~1 for "Holiday Photos.", or AUX~1.FOL for "aux.folder") comes
        # back with the dot, or with the name of a device.
        if (Test-LeftOutPath $normalized) { $result.Error = "$lead`: item $($i + 1) of `"$ListName`" leads to '$normalized', where $(if ((Get-LeftOutPathKind $normalized) -eq 'device') { "a name is one Windows reserves for a device, so the organizer can't check it" } else { "a name ends in a dot or a space, which Windows drops, so another folder could be $Effect in its place" }): $item"; return $result }
        if ($seen.Add($normalized)) { [void]$folders.Add($normalized) }
    }
    $result.Folders = $folders.ToArray()
    return $result
}

# Reads the file again when it changed (a hand edit too), with the exceptions file: a change to either reads both. A
# broken file (either) leaves the list in use as it was and sets
# KeepInPlaceError, which stops scans, reviews and moves until it is fixed. A file that could not be read at all (in
# use by another program for a moment, say) is tried again at the next call; a file read but wrong waits for a change.
# While moving (running or paused), the list in use is the one the move was confirmed with: a change to the file is
# read once the move has ended (Complete-ApplyJob), with one line in the log, and a broken file is shown only then.
function Sync-KeepInPlace {
    $stamp = Get-KeepStamp
    if ($stamp -eq $script:KeepInPlaceStamp) { return }
    if (Test-MoveUnderWay) { $script:KeepInPlaceChangedWhileMoving = $true; return }
    $afterMove = [bool]$script:KeepInPlaceChangedWhileMoving
    $script:KeepInPlaceChangedWhileMoving = $false
    $read = Read-KeepInPlaceFile $script:KeepInPlacePath
    $except = Read-KeepExceptFile $script:KeepExceptPath
    if (-not $read.ReadFailed -and -not $except.ReadFailed) { $script:KeepInPlaceStamp = $stamp }
    $problem = if ($read.Error) { $read.Error } else { $except.Error }
    if ($problem) {
        if ($problem -ne $script:KeepInPlaceError) {
            Write-Host $problem -ForegroundColor Red
            Write-Log "STOPPED: $problem. No scan or move starts until it is fixed; the list in use is not changed.$(if ($afterMove) { ' (The file was changed while moving and is read now that moving has ended.)' })"
        }
        $script:KeepInPlaceError = $problem
        return
    }
    $script:KeepInPlaceError = $null
    $script:KeepInPlace = @($read.Folders)
    $script:KeepExcept = Select-KeepExceptKept $except.Folders $except.Within $script:KeepInPlace
    Write-Log "Folders not to move$(if ($afterMove) { ' (the file was changed while moving; used from now on)' }): $(Format-KeepList $script:KeepInPlace $script:KeepExcept)"
}

# Both files at once: a change to either one reads both again.
function Get-KeepStamp { return (Get-SettingsStamp $script:KeepInPlacePath) + ' / ' + (Get-SettingsStamp $script:KeepExceptPath) }

# Moving has been confirmed and is not over (running or paused): the list of folders not to move cannot change.
function Test-MoveUnderWay { return [bool]($script:ApplyJob -and $script:ApplyJob.Phase -in @('moving', 'paused')) }
$script:KeepInPlaceChangedWhileMoving = $false
$script:KeepInPlaceMovingText = 'Finish or stop the move to change this list'

# A list of folders for the log, each in double quotes ("D:\Photos", "E:\"), or 'none'. With exceptions, each folder
# is followed by those it is the nearest listed folder above: "D:\Photos" (except "D:\Photos\To sort"). An exception
# under no folder of the list (a hand edit) does nothing, and is named at the end.
function Format-KeepList($Folders, $Except) {
    $list = @($Folders | Where-Object { $_ })
    $exceptions = @($Except | Where-Object { $_ })
    $quote = { param($Paths) (@($Paths) | ForEach-Object { '"' + $_ + '"' }) -join ', ' }
    $text = if ($list.Count) {
        (@($list | ForEach-Object {
            $folder = $_
            $mine = @($exceptions | Where-Object { (Get-DeepestAbove $_ $list) -eq $folder })
            '"' + $folder + '"' + $(if ($mine.Count) { ' (except ' + (& $quote $mine) + ')' })
        })) -join ', '
    } else { 'none' }
    $loose = @($exceptions | Where-Object { -not (Get-DeepestAbove $_ $list) })
    return $text + $(if ($loose.Count) { "; exceptions under no folder of the list (they do nothing): $(& $quote $loose)" })
}

# The deepest folder of a list strictly above a path (not the path itself), or $null.
function Get-DeepestAbove([string]$Path, $Folders) {
    return (Get-DeepestOver $Path @(@($Folders) | Where-Object { $_ -and -not ([string]$_).Equals($Path, [StringComparison]::OrdinalIgnoreCase) }))
}

# Writes one list file: the file before it is kept as .bak, the new one goes to .tmp first and is read back (strictly)
# before it takes the file's place. Returns what was read back.
function Write-KeepListFile([string]$Path, [string]$ListName, [string]$About, [string[]]$Folders, [string[]]$Within) {
    $temporary = $Path + '.tmp'
    $content = [ordered]@{ _about = $About; $ListName = [object[]]@($Folders) }
    # The exceptions with the list they are saved for (Select-KeepExceptKept).
    if ($ListName -eq 'Except') { $content['Within'] = [object[]]@(@($Within) | Where-Object { $_ }) }
    $text = ConvertTo-SettingsJson $content
    $folder = Split-Path $Path
    if (-not (Test-Path -LiteralPath $folder)) { [void](New-Item -ItemType Directory -Path $folder) }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { Copy-Item -LiteralPath $Path -Destination ($Path + '.bak') -Force }
    [IO.File]::WriteAllText($temporary, $text, (New-Object System.Text.UTF8Encoding($false)))
    if ($ListName -eq 'Folders') {
        $check = Read-KeepInPlaceFile $temporary
        if ($check.Error) { throw "The list of folders not to move was not saved: $($check.Error)" }
    } else {
        $check = Read-KeepExceptFile $temporary
        if ($check.Error) { throw "The exceptions to the folders not to move were not saved: $($check.Error)" }
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) } else { [IO.File]::Move($temporary, $Path) }
    return $check
}

# Writes the list, then the exceptions ($null: they are not changed) with the list they are saved for. The exceptions
# file is written only once it has something in it, or is there already: an organizer whose list never had an exception
# keeps one file. Should the second write fail, the exceptions file still names the list it was saved for, so an
# exception whose folder left the list is not used (Select-KeepExceptKept).
function Save-KeepInPlace([string[]]$Folders, $Except) {
    $script:KeepInPlace = @((Write-KeepListFile $script:KeepInPlacePath 'Folders' $script:KeepInPlaceAbout $Folders).Folders)
    if ($null -ne $Except -and (@($Except).Count -or (Test-Path -LiteralPath $script:KeepExceptPath -PathType Leaf))) {
        $script:KeepExcept = @((Write-KeepListFile $script:KeepExceptPath 'Except' $script:KeepExceptAbout @($Except) $script:KeepInPlace).Folders)
    }
    $script:KeepInPlaceError = $null
    $script:KeepInPlaceStamp = Get-KeepStamp
}

# Two lists of folders are the same, folder by folder and in order (case aside).
function Test-SameKeepList($Loaded, $Now) {
    $loadedList = @($Loaded); $nowList = @($Now)
    if ($loadedList.Count -ne $nowList.Count) { return $false }
    for ($i = 0; $i -lt $nowList.Count; $i++) { if (-not (($loadedList[$i] -is [string]) -and [string]::Equals($loadedList[$i], $nowList[$i], [StringComparison]::OrdinalIgnoreCase))) { return $false } }
    return $true
}

# POST /api/keep-in-place: the whole list as the page has it ("folders"), and the list the page loaded ("base"); with
# the exceptions in them ("except") and the exceptions the page loaded ("baseExcept"). When a "base" is not what the
# files hold now (another tab or a hand edit changed them), nothing is written: the page would otherwise put back what
# was changed. A folder already on the list stays as it is (it may be gone by now); a new one must exist (any folder or
# drive, the Windows drive too). A page that sends no exceptions (one from before them) leaves them as they are, but an
# exception whose nearest folder of the list changes is dropped (Select-KeepExceptKept): it would otherwise pass to the
# folder above and let what is in it move. The new page takes the exceptions of a folder off with the folder. Those
# under no folder of the list are dropped either way (Resolve-KeepExcept). The plan follows at once; the keeper choice of the
# duplicates follows at the next scan, so no row of the results changes here. The route answers with the state.
function Set-KeepInPlace($Payload) {
    if (-not $Payload -or -not $Payload.PSObject.Properties['folders'] -or $null -eq $Payload.folders) { throw 'The list of folders not to move was not sent ("folders").' }
    if (-not $Payload.PSObject.Properties['base'] -or $null -eq $Payload.base) { throw 'The list this page loaded was not sent ("base"). Reload the page.' }
    if ($Payload.base -isnot [Array]) { throw 'The list this page loaded must be sent as a list ("base": [ ]). Reload the page.' }
    $sentExcept = [bool]($Payload.PSObject.Properties['except'] -and $null -ne $Payload.except)
    if ($sentExcept -and (-not $Payload.PSObject.Properties['baseExcept'] -or $Payload.baseExcept -isnot [Array])) { throw 'The exceptions this page loaded must be sent as a list ("baseExcept": [ ]). Reload the page.' }
    # The list is the one the move was confirmed with until moving has ended.
    if (Test-MoveUnderWay) { throw $script:KeepInPlaceMovingText }
    Sync-KeepInPlace
    if ($script:KeepInPlaceError) { throw "$($script:KeepInPlaceError). Fix the file by hand (or take it away) first: the organizer does not write over it." }
    if (-not (Test-SameKeepList $Payload.base $script:KeepInPlace) -or ($sentExcept -and -not (Test-SameKeepList $Payload.baseExcept $script:KeepExcept))) { throw 'The list changed since this page loaded. Reload the page.' }
    $current = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($folder in $script:KeepInPlace) { [void]$current.Add($folder) }
    $folders = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in @($Payload.folders)) {
        $text = [string]$raw
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        $path = if ($current.Contains($text)) { $text } else { Resolve-ExistingFolder $text 'Folder not to move' }
        if ($seen.Add($path)) { [void]$folders.Add($path) }
    }
    $exceptions = Resolve-KeepExcept $(if ($sentExcept) { @($Payload.except) } else { Select-KeepExceptKept $script:KeepExcept $script:KeepInPlace $folders.ToArray() }) $folders.ToArray()
    $added = @($folders | Where-Object { -not $current.Contains($_) })
    $removed = @($script:KeepInPlace | Where-Object { -not $seen.Contains($_) })
    $oldExcept = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($exception in @($script:KeepExcept)) { [void]$oldExcept.Add($exception) }
    $newExcept = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($exception in $exceptions) { [void]$newExcept.Add($exception) }
    $exceptAdded = @($exceptions | Where-Object { -not $oldExcept.Contains($_) })
    $exceptRemoved = @($script:KeepExcept | Where-Object { -not $newExcept.Contains($_) })
    Save-KeepInPlace $folders.ToArray() $exceptions
    Write-Log "Folders not to move changed$(if ($added.Count) { "; added: $(Format-KeepList $added)" })$(if ($removed.Count) { "; taken out: $(Format-KeepList $removed)" })$(if ($exceptAdded.Count) { "; exceptions added: $(Format-KeepList $exceptAdded)" })$(if ($exceptRemoved.Count) { "; exceptions taken out: $(Format-KeepList $exceptRemoved)" }). Now: $(Format-KeepList $folders $exceptions)"
}

# The exceptions as the page sent them, checked: each a full path, without a name Windows drops or reserves for a
# device, as the list's folders are; it need not exist. One already in the file stays as written. One that does
# nothing is dropped, with a line in the log: a folder of the list itself, one under no folder of the list, and one
# inside another exception with no folder of the list between them (let go with that one already).
function Resolve-KeepExcept($Except, [string[]]$Folders) {
    $known = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in @($script:KeepExcept)) { [void]$known.Add($path) }
    $checked = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in @($Except)) {
        $text = [string]$raw
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        $path = $text
        if (-not $known.Contains($text)) {
            if ($text -notmatch '^[A-Za-z]:\\') { throw "An exception to the folders not to move must be a full path: $text" }
            if (Test-LeftOutPath $text) { throw "An exception to the folders not to move has a name ending in a dot or a space, or one Windows reserves for a device, so it is not used: $text" }
            try { $path = Normalize-Path $text } catch { throw "An exception to the folders not to move is not a valid path: $text" }
            if (Test-LeftOutPath $path) { throw "An exception to the folders not to move leads to '$path', where a name ends in a dot or a space or is one Windows reserves for a device, so it is not used: $text" }
        }
        if ($seen.Add($path)) { [void]$checked.Add($path) }
    }
    $final = New-Object 'System.Collections.Generic.List[string]'
    foreach ($path in $checked) {
        if (@($Folders | Where-Object { $_ -and $_.Equals($path, [StringComparison]::OrdinalIgnoreCase) }).Count) { Write-Log "Exception dropped: it is a folder not to move itself: $path"; continue }
        $owner = Get-DeepestAbove $path $Folders
        if (-not $owner) { Write-Log "Exception dropped: it is not inside a folder not to move: $path"; continue }
        $over = Get-DeepestAbove $path $checked
        if ($over -and $over.TrimEnd('\').Length -gt $owner.TrimEnd('\').Length) { Write-Log "Exception dropped: it is inside $over, which is an exception too: $path"; continue }
        [void]$final.Add($path)
    }
    return , $final.ToArray()
}

# The exceptions that still count under the list $Folders: each one only while the nearest folder of the list above it
# is the one it was made in, its nearest folder in $Within (the list the exceptions were saved for). The list can change
# without them: an older organizer or a hand edit writes only keep-in-place.json, a page from before the exceptions
# sends none, a write of the exceptions file can fail. An exception made in a folder taken off the list would then pass
# to a folder above, and let what is in it move. One whose folder changed is left out (what is in it is kept, the safe
# side), with a line in the log. Without Within (a file written by hand), the exceptions are taken as they are.
function Select-KeepExceptKept($Except, $Within, [string[]]$Folders) {
    $kept = New-Object 'System.Collections.Generic.List[string]'
    foreach ($exception in @($Except)) {
        if (-not $exception) { continue }
        if ($null -eq $Within) { [void]$kept.Add($exception); continue }
        $then = Get-DeepestAbove $exception $Within
        $now = Get-DeepestAbove $exception $Folders
        if ($then -and $now -and $then.Equals($now, [StringComparison]::OrdinalIgnoreCase)) { [void]$kept.Add($exception); continue }
        Write-Log "Exception not used: it was made in $(if ($then) { $then } else { 'no folder of the list' }), and the nearest folder not to move above it is now $(if ($now) { $now } else { 'none' }): $exception"
    }
    return , $kept.ToArray()
}

# Whether a path inside a folder of the list is kept by it: no exception lies between them (one at or above the path,
# and below the folder). Without exceptions every folder of the list keeps what is inside it, as before. So the deepest
# listed folder at or above a path decides, and a folder chosen again inside an exception keeps what is in it.
function Test-KeptBy([string]$Path, [string]$Folder, $Except) {
    foreach ($exception in $Except) {
        if ($exception -and (Test-Under $Path $exception) -and (Test-Under $exception $Folder) -and -not $exception.Equals($Folder, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return $true
}

# Why an item of the plan stays because of the list, or $null: it is a listed folder, sits inside one (and not inside
# an exception in it), or holds one. An item equal to an exception, or inside one, may be moved, unless it holds a
# listed folder. Profile folders side by side on a drive (Path = the drive) are judged by their own folders, never by
# the drive.
function Get-KeepInPlaceReason($Top) {
    if (-not $script:KeepInPlace.Count) { return $null }
    $held = if ($Top.Kind -eq 'profiles') { @(foreach ($id in @($Top.Members)) { $member = $script:TopById[[string]$id]; if ($member) { [string]$member.Path } }) } else { @([string]$Top.Path) }
    # Profile folders side by side: one of them on the list is held by the set, not the set itself.
    $isSet = $Top.Kind -eq 'profiles'
    foreach ($folder in $script:KeepInPlace) {
        foreach ($path in $held) { if ($path -and (Test-Under $path $folder) -and -not ($isSet -and $path.Equals($folder, [StringComparison]::OrdinalIgnoreCase)) -and (Test-KeptBy $path $folder $script:KeepExcept)) { return "You chose not to move $folder" } }
    }
    if ($Top.IsDirectory) {
        foreach ($folder in $script:KeepInPlace) {
            foreach ($path in $held) { if ($path -and (Test-Under $folder $path)) { return "Holds $folder, which you chose not to move" } }
        }
    }
    return $null
}

# For the keeper choice (step 4): the listed folder a copy is in (or, for a folder, holds), from the list and the
# exceptions the scan started with, or ''. A copy inside an exception is in none. Callers ask only when that list is
# not empty.
function Get-KeptInFolder([string]$Path, [bool]$IsFolder) {
    foreach ($folder in $script:ScanKeepFolders) { if ((Test-Under $Path $folder) -and (Test-KeptBy $Path $folder $script:ScanKeepExcept)) { return [string]$folder } }
    if ($IsFolder) { foreach ($folder in $script:ScanKeepFolders) { if (Test-Under $folder $Path) { return [string]$folder } } }
    return ''
}

# ---------------------------------------------------------------- organize plan

function Get-TopCategory($Top) {
    if ($script:ItemCategory.ContainsKey($Top.Id)) { return $script:ItemCategory[$Top.Id] }
    return $Top.Class.Category
}

# Items that are never moved, whatever their category: Status 'stay' when you chose so (a folder not to move, a scan
# for duplicates only, offered by earlier versions) or 'blocked' (shortcuts and empty folders), with the
# Reason; or $null. Every rule of this kind sits here, and Get-Plan asks in one place. Inside a group they move (or
# stay) with it.
function Get-StayReason($Top) {
    if ($script:ScanDuplicatesOnly) { return [pscustomobject]@{ Status = 'stay'; Reason = 'This scan was for duplicates only' } }
    $kept = Get-KeepInPlaceReason $Top
    if ($kept) { return [pscustomobject]@{ Status = 'stay'; Reason = $kept } }
    if ($Top.IsDirectory) {
        # A group is one item made of others: it is never called empty for its file count.
        if (-not $Top.Kind -and [int]$Top.FileCount -eq 0) { return [pscustomobject]@{ Status = 'blocked'; Reason = 'Empty folder (no files found in it): stays where it is' } }
    } elseif ($script:ShortcutExtensions.Contains([IO.Path]::GetExtension([string]$Top.Name))) { return [pscustomobject]@{ Status = 'blocked'; Reason = 'Shortcut: stays where it is' } }
    return $null
}

function Get-Plan {
    Sync-KeepInPlace
    $destinations = @($script:Categories | ForEach-Object { [string]$script:CategoryDestinations[$_] } | Where-Object { $_ })
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $parts = Get-PlanTops
    # Folders by chosen folder and name, for an archive that goes with the folder of the same name next to it.
    $folderByName = @{}
    foreach ($top in $parts) { if ($top.IsDirectory -and -not $top.Kind) { $folderByName[[string]$top.Root + '|' + $top.Name] = $top } }
    $followers = New-Object 'System.Collections.Generic.List[object]'
    $entryById = @{}
    foreach ($top in $parts) {
        if (-not $top.IsDirectory -and -not $script:ItemCategory.ContainsKey($top.Id)) {
            $base = Get-ArchiveBase $top.Name
            $folder = if ($base) { $folderByName[[string]$top.Root + '|' + $base] } else { $null }
            if ($folder) { [void]$followers.Add([pscustomobject]@{ Top = $top; Folder = $folder }); continue }
        }
        $category = Get-TopCategory $top
        $destination = [string]$script:CategoryDestinations[$category]
        $status = 'move'; $reason = $null
        # Profile folders side by side on a drive hold what their own folders hold, not the whole drive.
        $held = if ($top.Kind -eq 'profiles') { @(foreach ($id in @($top.Members)) { $member = $script:TopById[[string]$id]; if ($member) { $member.Path } }) } else { @($top.Path) }
        $holdsDestination = @($destinations | Where-Object { $destinationPath = $_; @($held | Where-Object { Test-Under $destinationPath $_ }).Count }).Count -gt 0
        $stayReason = Get-StayReason $top
        # Protection reasons first (a protected item, one that could not be read whole, a link): they show as they are.
        # Then your choice: a folder not to move (or what is in it, or holds it) and a scan for duplicates only stay,
        # whatever else is true of them; a C:\ on the list keeps everything on it, the folders chosen on it too. Then
        # shortcuts and empty folders, then a folder that is or holds a destination.
        if ($top.UnsafeReason) { $status = 'blocked'; $reason = $top.UnsafeReason }
        elseif ($stayReason -and $stayReason.Status -eq 'stay') { $status = 'stay'; $reason = $stayReason.Reason }
        elseif ($stayReason) { $status = 'blocked'; $reason = $stayReason.Reason }
        elseif ($holdsDestination) { $status = 'blocked'; $reason = 'Is or contains a destination folder' }
        elseif ($script:ItemSkipped[$top.Id]) { $status = 'skip'; $reason = 'Unticked by you' }
        # A group is always asked: it moves as one, so where it goes is your choice.
        elseif ($top.Kind -and -not $script:ItemCategory.ContainsKey($top.Id)) { $status = 'ask'; $reason = 'A group that moves as one: please choose where' }
        elseif (-not $top.Class.Sure -and -not $script:ItemCategory.ContainsKey($top.Id)) { $status = 'ask'; $reason = 'Unclear what this folder is: please choose' }
        elseif ($script:CategorySkipped[$category]) { $status = 'skip'; $reason = "Category '$category' stays where it is" }
        elseif (-not $destination) { $status = 'nodest'; $reason = "No destination chosen for $category" }
        elseif ($top.Kind -ne 'profiles' -and [IO.Path]::GetDirectoryName($top.Path).Equals($destination, [StringComparison]::OrdinalIgnoreCase)) { $status = 'sorted'; $reason = 'Already in its destination' }
        $entry = [pscustomobject]@{ Top = $top; Category = $category; Status = $status; Reason = $reason; Destination = $destination }
        [void]$entries.Add($entry)
        $entryById[[string]$top.Id] = $entry
    }
    # An archive next to a folder of the same name goes where that folder goes, and stays when it stays.
    foreach ($follower in $followers) {
        $top = $follower.Top; $folder = $follower.Folder
        $folderEntry = $entryById[[string]$folder.Id]
        $category = $folderEntry.Category; $destination = $folderEntry.Destination
        $status = $folderEntry.Status; $reason = "Goes with the folder '$($folder.Name)' next to it"
        $ownStay = Get-StayReason $top
        if ($top.UnsafeReason) { $status = 'blocked'; $reason = $top.UnsafeReason }
        elseif ($ownStay -and $ownStay.Status -eq 'stay') { $status = 'stay'; $reason = $ownStay.Reason }
        # Next to a folder that stays because you chose so, it stays too, ticked or not, like the folder.
        elseif ($status -eq 'stay') { $reason = "Stays with the folder '$($folder.Name)' next to it" }
        elseif ($script:ItemSkipped[$top.Id]) { $status = 'skip'; $reason = 'Unticked by you' }
        elseif ($status -eq 'ask') { $status = 'follow'; $reason = "Goes with the folder '$($folder.Name)' next to it, once you choose for that folder" }
        elseif ($status -eq 'blocked') { $reason = "Stays with the folder '$($folder.Name)' next to it, which is not moved" }
        elseif ($status -eq 'skip') { $reason = "Stays with the folder '$($folder.Name)' next to it" }
        elseif ($status -eq 'nodest') { $reason = $folderEntry.Reason }
        [void]$entries.Add([pscustomobject]@{ Top = $top; Category = $category; Status = $status; Reason = $reason; Destination = $destination })
    }
    return ,$entries
}

function Get-PlanSignature($Entries) {
    $lines = foreach ($entry in $Entries) { '{0}|{1}|{2}' -f $entry.Status, $entry.Top.Path, $entry.Destination }
    return Get-TextHash (($lines | Sort-Object) -join "`n")
}

# ---------------------------------------------------------------- saved copies of a scan, for comparing later
# Not every browser can save a page (the one inside an editor cannot), so the page asks the organizer to do it:
# the scan report, the CSV of every duplicate, the logs, the settings and the saved results go into a folder of
# their own under Reports\Baselines. Nothing is ever overwritten: a second copy of a scan gets "-2" and so on.

# When a scan finished and when its results were saved are kept as text, "yyyy-MM-dd HH:mm", in the Gregorian calendar
# whatever this PC's calendar is (the page shows them with English month names). Versions before 2.0-beta.4 wrote this
# PC's own calendar, so results saved on a PC set to another one (fa-IR writes its own year, month and day) may hold a
# day no Gregorian date has: such a text is read both ways and the time nearer to now is taken; $null when neither reads.
# When a scan started is written the same way (up to 2.0-beta.10 in this PC's own form), and so are the times only shown:
# the scan report's "Created", a saved copy's "this copy saved", and when an unfinished scan's progress was saved (the
# page's "Progress saved at" has the hour and minute alone, with ":"). None of them is ever read back.
function Get-OrganizerStamp { return (Get-Date).ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) }
# When a file or a folder last changed, as the page, the reports and the saved results show it: from its time in UTC
# ticks, in this PC's local time, in the same form as Get-OrganizerStamp.
function Format-FileTime([long]$Ticks) {
    return ([DateTime]::new($Ticks, [DateTimeKind]::Utc)).ToLocalTime().ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
}
function ConvertFrom-OrganizerStamp([string]$Text) {
    $best = $null
    $now = Get-Date
    foreach ($culture in @([Globalization.CultureInfo]::InvariantCulture, [Globalization.CultureInfo]::CurrentCulture)) {
        $time = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($Text, 'yyyy-MM-dd HH:mm', $culture, [Globalization.DateTimeStyles]::None, [ref]$time)) { continue }
        if ($null -eq $best -or [Math]::Abs(($time - $now).TotalDays) -lt [Math]::Abs(($best - $now).TotalDays)) { $best = $time }
    }
    return $best
}

# The log of the session that ran the scan: the log with the line "Scan finished in" written in the minute the
# scan finished (or the next one, if the clock turned between the two). Log lines are written in this PC's calendar.
function Find-ScanLog {
    if (-not $script:ScanFinished) { return $null }
    $finished = ConvertFrom-OrganizerStamp $script:ScanFinished
    if ($null -eq $finished) { return $null }
    $pattern = '^(' + [regex]::Escape($finished.ToString('yyyy-MM-dd HH:mm')) + '|' + [regex]::Escape($finished.AddMinutes(1).ToString('yyyy-MM-dd HH:mm')) + '):\d\d  Scan finished in '
    $logs = @(Get-ChildItem -LiteralPath $script:ReportFolder -Filter 'FileOrganizer-*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $finished } | Sort-Object Name -Descending)
    foreach ($log in $logs) { if (Select-String -LiteralPath $log.FullName -Pattern $pattern -Quiet) { return $log.FullName } }
    return $null
}

function Save-ScanCopy {
    if (Test-ScanRunning) { throw 'A scan is running. Save a copy once it has finished.' }
    if (-not $script:Scanned -or -not $script:ScanReportPath -or -not (Test-Path -LiteralPath $script:ScanReportPath)) { throw 'No scan report yet. It is created when a scan finishes.' }
    $state = Get-OrganizerState
    $finished = ConvertFrom-OrganizerStamp $script:ScanFinished
    if ($null -eq $finished) { $finished = Get-Date }
    $parent = Join-Path $script:ReportFolder 'Baselines'
    $name = 'Scan-' + $finished.ToString('yyyyMMdd-HHmm', [Globalization.CultureInfo]::InvariantCulture)
    $target = Join-Path $parent $name
    for ($copyNumber = 2; Test-Path -LiteralPath $target; $copyNumber++) { $target = Join-Path $parent "$name-$copyNumber" }
    [void](New-Item -ItemType Directory -Path $target -Force)
    $listed = New-Object 'System.Collections.Generic.List[string]'
    $copyFile = {
        param([string]$Source, [string]$Note)
        if ($Source -and (Test-Path -LiteralPath $Source -PathType Leaf)) {
            Copy-Item -LiteralPath $Source -Destination $target
            $listed.Add(('  {0,-46} {1}' -f [IO.Path]::GetFileName($Source), $Note))
        }
    }
    & $copyFile $script:ScanReportPath 'the scan report'
    & $copyFile ($script:ScanReportPath -replace '\.html$', '-duplicates.csv') 'every duplicate copy, one line each'
    $scanLog = Find-ScanLog
    & $copyFile $scanLog 'the log of the session that ran the scan'
    if ($script:LogPath -ne $scanLog) { & $copyFile $script:LogPath 'the log of the session that saved this copy (settings in effect, what was done since)' }
    & $copyFile $script:SettingsPath 'the settings file when this copy was saved'
    & $copyFile $script:LastScanPath 'the folders chosen'
    & $copyFile $script:KeepInPlacePath 'the folders not to move when this copy was saved'
    & $copyFile $script:KeepExceptPath 'the exceptions to the folders not to move when this copy was saved'
    if (Test-Path -LiteralPath $script:ResultsPath -PathType Container) {
        Copy-Item -LiteralPath $script:ResultsPath -Destination (Join-Path $target 'results') -Recurse
        $listed.Add(('  {0,-46} {1}' -f 'results\', 'the saved results the page loads'))
    }
    $summary = $state.DupSummary
    $units = @($script:AppUnits)
    $lines = @(
        'Saved scan, for later testing and comparing'
        '============================================'
        "Scan finished: $($script:ScanFinished); this copy saved $(Get-OrganizerStamp)"
        $(if ($script:OrganizerFiles.Count -and (Test-Path -LiteralPath $script:OrganizerFiles[0])) { "Organizer script: last changed $(Format-FileTime ((Get-Item -LiteralPath $script:OrganizerFiles[0]).LastWriteTimeUtc.Ticks))" })
        ''
        "Folders scanned ($(@($script:ScanRoots).Count)):"
    ) + @($script:ScanRoots | ForEach-Object { "  $_" }) + @(
        $(if ($script:ScanExcluded.Count) { "Folders excluded ($($script:ScanExcluded.Count)):" })
    ) + @($script:ScanExcluded | ForEach-Object { "  $_" }) + @(
        ''
        'On the page when this copy was saved:'
        "  main list: $(Format-Count $summary.Groups) rows, up to $(Format-Bytes $summary.WastedBytes) to free"
        "  matches between different games, programs, projects, photo sets and music albums: $(Format-Count $summary.Between) rows"
        $(if ($summary.SyncedRows) { "  rows whose copies are all in cloud sync roots: $(Format-Count $summary.SyncedRows), with $(Format-Bytes $summary.SyncedBytes) not counted as space to free" })
        "  games and programs found: $(Format-Count $units.Count) ($(Format-Count @($units | Where-Object { $_.Kind -eq 'Game' }).Count) games, $(Format-Count @($units | Where-Object { $_.Kind -ne 'Game' }).Count) others)"
        "  copies removed since the scan are no longer in results\ (the report and the CSV still list them)"
        ''
        'Files here:'
    ) + @($listed) + @(
        ''
        "To look at these results on the page again: quit the organizer, copy results\ over $($script:ResultsPath)"
        '(after saving the folder that is there now), and start it.'
    )
    [IO.File]::WriteAllLines((Join-Path $target 'README.txt'), [string[]]$lines, (New-Object System.Text.UTF8Encoding($true)))
    $saved = @(Get-ChildItem -LiteralPath $target -Recurse -File)
    $script:SavedScanPath = $target
    Write-Log "Scan copy saved for comparing: $target ($($saved.Count) files)."
    return [pscustomobject]@{ Path = $target; Files = $saved.Count; Bytes = [long](($saved | Measure-Object Length -Sum).Sum) }
}

# ---------------------------------------------------------------- File Explorer and apps
# What the page asks Windows to show or open, in one place: the Reports folder (Open-ReportFolder), a photo in File
# Explorer or in its app (Invoke-PhotoOpen) and a row's Location (Invoke-LocationOpen). $How: 'folder' (File Explorer
# in the folder the item is in, with the item selected), 'browse' (File Explorer in that folder) or 'app' (the item with
# the "open" verb: the app set for it runs). The tests stand in for Windows with $script:ShellRunner ($How and the
# path) or with $script:ProcessStarter (what would be started), both set in src\Photos.ps1.

# File Explorer's argument to open the folder an item is in, with the item selected.
function Get-ExplorerSelectArgument([string]$Path) { return '/select,"' + $Path + '"' }

# What Windows is asked to start, through ShellExecute, which hands the new process none of the organizer's handles
# (such as its server's socket). Not Start-Process -FilePath, which reads [ ] as a pattern.
function Get-ShellStartInfo([string]$How, [string]$Path) {
    $explorer = Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    if ($How -eq 'folder') { $start = New-Object Diagnostics.ProcessStartInfo $explorer, (Get-ExplorerSelectArgument $Path) }
    elseif ($How -eq 'browse') { $start = New-Object Diagnostics.ProcessStartInfo $explorer, ('"' + $Path + '"') }
    else {
        $start = New-Object Diagnostics.ProcessStartInfo $Path
        $start.Verb = 'open'
    }
    $start.UseShellExecute = $true
    return $start
}

# Starts it and lets go of the process object at once: the organizer does not wait for File Explorer or the app, and
# keeps no handle to them. (Windows may hand the item to a window or an app already running and give no process back.)
function Start-ShellProcess([Diagnostics.ProcessStartInfo]$StartInfo) {
    $process = $null
    if ($script:ProcessStarter) { $process = & $script:ProcessStarter $StartInfo } else { $process = [Diagnostics.Process]::Start($StartInfo) }
    if ($process) { $process.Dispose() }
}

# Asks Windows to show or open it ($How as above), or the tests' stand-in.
function Invoke-ShellStart([string]$How, [string]$Path) {
    if ($script:ShellRunner) { & $script:ShellRunner $How $Path }
    else { Start-ShellProcess (Get-ShellStartInfo $How $Path) }
}

# ---------------------------------------------------------------- a row's Location in File Explorer
# POST /api/open-location { scan, rv, kind, id, n }: File Explorer opens the folder a row's file or folder is in, with
# it selected, as Windows' "Open file location" does. The page names the row, never a path: kind 'copy' (a copy of a
# Duplicates row: the row's Id and the copy's place in it), 'item' (an item, by its Id), 'skipped' and 'dot' (the
# place in the list of what is not touched, and in the names starting with a dot), with the scan and the results
# version the page shows (ResultsVersion in the state), and a check of the row's path (Get-LocationCheck). The path
# comes from the organizer's own results. As the photo review's 'folder' action, it only shows: nothing is read,
# downloaded, moved or changed. Logged, shown or not.
# The whole reply: 503 while files are scanned, moved or removed (an item held open could stop a move's rename), 409
# for a page older than the results whose row is not the one it shows, 404 for a row there is not, else 200 with
# { ok, Name } or { Error }.
# File Explorer selects an item only by a path of at most MAX_PATH (260 with its closing null) characters.
$script:ExplorerMaxPath = 259

# Why a Location waits now, or $null.
function Get-LocationBusyReason {
    switch (Get-RunningWork) {
        'scan' { return 'A scan is running: File Explorer can show it when the scan finishes.' }
        'removal' { return 'Duplicates are being removed: File Explorer can show it when that finishes.' }
        'move' { return 'Files are being moved: File Explorer can show it when that finishes.' }
    }
    return $null
}

# A short check of a row's path: FNV-1a over its UTF-16 code units, in hex, the same as the page's rowCheck. With it a
# page whose results version is older is still shown the row it names when that row's path is the one it shows: some
# requests raise the version without changing a row (Prevent sleep, on either page). It is never read as a path.
function Get-LocationCheck([string]$Text) {
    [long]$hash = 2166136261
    foreach ($char in $Text.ToCharArray()) { $hash = (($hash -bxor [long][int]$char) * 16777619L) -band 4294967295L }
    return $hash.ToString('x')
}

# The path of the row a request names, or a reply that says why there is none.
function Find-LocationPath($Payload) {
    $busy = Get-LocationBusyReason
    if ($busy) { return @{ Path = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = $busy; Busy = $true }) 503) } }
    $stale = @{ Path = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = 'The results changed since this page was loaded: reload it.'; Stale = $true }) 409) }
    if (-not $script:Scanned -or [string]$Payload.scan -cne [string]$script:ScanId) { return $stale }
    $current = [string]$Payload.rv -ceq [string]$script:ResultsVersion
    $n = -1
    if (-not [int]::TryParse([string]$Payload.n, [ref]$n)) { $n = -1 }
    $path = $null
    switch -CaseSensitive ([string]$Payload.kind) {
        'copy' {
            $row = $null
            foreach ($page in @((Get-ResultsPart).Fields.Duplicates)) { if ($page -and [string]$page.Id -ceq [string]$Payload.id) { $row = $page; break } }
            $members = if ($row) { @($row.Members) } else { @() }
            if ($n -ge 0 -and $n -lt $members.Count) { $path = [string]$members[$n].Path }
        }
        'item' { $top = if ($Payload.id) { $script:TopById[[string]$Payload.id] } else { $null }; if ($top) { $path = [string]$top.Path } }
        'skipped' { $list = @((Get-ResultsPart).Fields.Skipped); if ($n -ge 0 -and $n -lt $list.Count) { $path = [string]$list[$n].Path } }
        'dot' { $list = @((Get-ResultsPart).Fields.DotItems); if ($n -ge 0 -and $n -lt $list.Count) { $path = [string]$list[$n].Path } }
    }
    # An older page: only the row it shows, by the check of its path; anything else is for it to reload.
    if (-not $current -and (-not $path -or [string]$Payload.check -cne (Get-LocationCheck $path))) { return $stale }
    if (-not $path) { return @{ Path = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = 'Not found' }) 404) } }
    return @{ Path = $path; Reply = $null }
}

# Why a Location may not be shown now, or $null: a name Windows would change in its path, a path longer than File
# Explorer can select, a drive that is not connected, a whole drive or network share (File Explorer selects an item in
# a folder), a link or junction (the item, or one on the way to it), an item that is no longer there, or no real-path
# lookup. File Explorer is asked only when there is none, so it never falls
# back to another folder (such as Documents) for an item it cannot find. Online-only items are shown: nothing of them is
# read or downloaded.
function Get-LocationRefusal([string]$Path) {
    # First, before anything is read: File Explorer could show the file or folder Windows opens in its place.
    if (Test-LeftOutPath $Path) { return "$(Get-LeftOutWhy $Path 'a name in its path' 'File Explorer could show another file or folder in its place')" }
    if ($Path.Length -gt $script:ExplorerMaxPath) { return "its path is $($Path.Length) characters, longer than File Explorer can show ($($script:ExplorerMaxPath))" }
    $root = Get-VolumeRoot $Path
    if (-not $root -or -not [IO.Directory]::Exists($root)) { return "its drive ($(([string]$root).TrimEnd('\'))) is not connected" }
    if (-not [IO.Path]::GetDirectoryName($Path.TrimEnd('\'))) { return "it is a whole drive ($Path), which File Explorer cannot select in a folder: open it from This PC" }
    if ((Get-PathKind $Path) -eq 'link') { return 'it is a link or junction, which is never followed' }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $link = Get-LinkOnTheWay $root $Path $seen
    if ($link) { return "the way to it leads through a link or junction ($link), which is never followed" }
    if (-not [IO.File]::Exists($Path) -and -not [IO.Directory]::Exists($Path)) { return 'it is no longer there: it was moved, renamed or removed since the scan' }
    if ($script:PhysicalLookupError) { return 'the real-path lookup is not available' }
    return $null
}

function Invoke-LocationOpen($Payload) {
    $found = Find-LocationPath $Payload
    if ($found.Reply) {
        $why = [string](ConvertFrom-Json $found.Reply.Body).Error
        $what = if ($found.Reply.Status -eq 404) { 'a row the results do not hold' } else { 'a row of an older or busy page' }
        Write-Log "Location: not shown in File Explorer ($($why.TrimEnd('.'))): $what"
        return $found.Reply
    }
    $path = $found.Path
    $name = [IO.Path]::GetFileName($path.TrimEnd('\'))
    if (-not $name) { $name = $path }
    $held = $null
    try {
        $refusal = Get-LocationRefusal $path
        if ($refusal) { throw $refusal }
        # The folder File Explorer opens is held open, without letting it be renamed
        # or deleted, until Windows has been asked, and only when the handle leads to that folder itself: neither it nor a
        # folder on the way can be swapped for a link in that time. The item is only selected in it: it is not opened, so
        # one in use or online-only is shown all the same, and a link put in its place would be selected, never followed.
        $folder = [IO.Path]::GetDirectoryName($path.TrimEnd('\'))
        $why = $null
        $held = [OrganizerPhysical]::HoldExact($folder, [ref]$why)
        if (-not $held) { throw $why }
        Invoke-ShellStart 'folder' $path
        Write-Log "Location: shown in File Explorer: $path"
        return (New-JsonResponse ([pscustomobject]@{ ok = $true; Name = $name }))
    } catch {
        $why = (Get-ErrorWords $_)
        Write-Log "Location: not shown in File Explorer ($why): $path"
        return (New-JsonResponse ([pscustomobject]@{ Error = "Not shown in File Explorer: $why." }))
    } finally {
        if ($held) { $held.Dispose() }
    }
}

# Opens a folder in File Explorer: only the Reports folder or a folder inside it, and the one folder the verified copy
# of the testing data was saved in.
function Open-ReportFolder([string]$Path) {
    $root = [IO.Path]::GetFullPath($script:ReportFolder).TrimEnd('\')
    $folder = if ([string]::IsNullOrWhiteSpace($Path)) { $root } else { [IO.Path]::GetFullPath($Path).TrimEnd('\') }
    $copyFolder = if ($script:TestingCopy -and $script:TestingCopy.Verified -and $script:TestingCopy.Folder) { [IO.Path]::GetFullPath([string]$script:TestingCopy.Folder).TrimEnd('\') } else { $null }
    if (-not ([string]::Equals($folder, $root, [StringComparison]::OrdinalIgnoreCase) -or $folder.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -or ($copyFolder -and [string]::Equals($folder, $copyFolder, [StringComparison]::OrdinalIgnoreCase)))) {
        throw "Only the Reports folder ($root), the folders inside it and the folder of the copy of the testing data can be opened from the page."
    }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "The folder is no longer there: $folder" }
    Invoke-ShellStart 'browse' $folder
    return [pscustomobject]@{ ok = $true; Path = $folder }
}

