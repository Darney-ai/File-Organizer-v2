# ---------------------------------------------------------------- step 4: which copy stays, units and locks

# The rules come from the settings (Organize-Files.settings.json); Update-RuleState builds them.
$script:EmptyFolderPrint = 'EMPTY-FOLDER'

function Test-GenericFolderName([string]$Name) {
    # Years and whole-word events make the name descriptive, even if a generic rule also matches.
    if ($script:YearRegex.IsMatch($Name) -or $script:EventNameRegex.IsMatch($Name)) { return $false }
    # "New folder - Copy", "Нова папка - копія": the copy mark (in any language) says nothing more.
    $plain = $script:CopyNameRegex.Replace($Name.Trim(), '').Trim()
    if (-not $plain) { $plain = $Name.Trim() }
    return $script:GenericNameRegex.IsMatch($plain)
}

# How well one folder or file name describes what it holds: years, seasons and events score up;
# "- Copy", "(1)", New folder, Downloads, Desktop, camera dumps and made-up names score down.
# With -Folder, the name of a folder in a copy's path (Get-PathScore): one that holds a word for an old copy or a backup
# (OldCopyWords: "Saves old", "Backup 2") scores as low as a generic name. The other rules that read a name's score (a
# photo set's name) leave -Folder off, so "Old Town" is still a descriptive name there.
function Get-SegmentScore([string]$Segment, [switch]$Folder) {
    # The two kinds of score are kept apart: a folder's under its name with a '/' before it, which no name can hold.
    $key = if ($Folder) { '/' + $Segment } else { $Segment }
    $score = 0
    if ($script:SegmentScores.TryGetValue($key, [ref]$score)) { return $score }
    $score = 0
    $name = $Segment.Trim()
    if ($script:CopyNameRegex.IsMatch($name)) { $score -= 5; $name = $script:CopyNameRegex.Replace($name, '').Trim() }
    if (Test-GenericFolderName $name) { $score -= 3 }
    elseif ($Folder -and $script:OldCopyWordRegex.IsMatch($name)) { $score -= 3 }
    elseif ($script:LibraryNameRegex.IsMatch($name)) { $score -= 1 }
    elseif ($script:MachineNameRegex.IsMatch($name)) { $score -= 1 }
    elseif ($name -match '\p{L}{3,}') { $score += 1 }
    if ($script:YearRegex.IsMatch($name)) { $score += 2 }
    if ($script:EventNameRegex.IsMatch($name)) { $score += 2 }
    $script:SegmentScores[$key] = $score
    return $score
}

# Score of a whole path (the name itself counts double), plus the preferred-drive setting. The names of folders, the
# copy's own name when it is a folder among them, are read as folder names (Get-SegmentScore -Folder); a file's name is not.
function Get-PathScore([string]$Path, [bool]$IsFolder) {
    $parts = $Path.Split('\')
    $score = 0
    for ($i = 1; $i -lt $parts.Length; $i++) {
        $part = $parts[$i]
        if (-not $part) { continue }
        if ($i -eq $parts.Length - 1) {
            if ($IsFolder) { $score += 2 * (Get-SegmentScore $part -Folder) }
            else { $score += 2 * (Get-SegmentScore ([IO.Path]::GetFileNameWithoutExtension($part))) }
        } else { $score += Get-SegmentScore $part -Folder }
    }
    $preferences = @($Settings.KeepDrivePreference)
    if ($preferences.Count) {
        $drive = $parts[0].TrimEnd(':').ToUpperInvariant()
        for ($i = 0; $i -lt $preferences.Count; $i++) {
            if (([string]$preferences[$i]).TrimEnd('\').TrimEnd(':').ToUpperInvariant() -eq $drive) { $score += 2 * ($preferences.Count - $i); break }
        }
    }
    return $score
}

# ---- games, programs, projects and other units
# A unit is only ever suggested for removal (or moved) whole, never something inside it. Copies that all sit
# inside one unit are not compared with each other (the language packs of a game, its shared sounds), while
# whole units still are: two copies of a game are found like any other two folders.

# Folders that come with one game or program (installers of shared parts, tools, add-ons). A folder holding
# several of these is still one game, not a folder of several games. Technical names, the same in every language.
$script:ProgramHelperNames = New-RuleSet @('redist', 'redists', '_commonredist', 'commonredist', 'redistributables', 'directx', 'dxsetup', 'dotnet', 'vcredist', 'vc_redist', 'support', 'installer', 'installers', '__installer', 'prerequisites', 'prereqs', 'physx', 'easyanticheat', 'battleye', 'tools', 'launcher', 'engine', 'crashreporter', 'docs', 'manual', 'extras', 'bonus', 'dlc', 'mods', 'addins', 'addons', 'plugins', 'data', 'utils')

# Music albums (Get-AlbumSign). A cover picture: folder.jpg, cover.jpg, front.jpg and the AlbumArt... pictures Windows
# Media Player writes (hidden ones count too); the Music score of the categories uses it as well (Scan.ps1). Of these,
# cover.jpg and front.jpg are a cover; folder.jpg and AlbumArt... are the Player's, which it leaves in any folder it
# played, so they count only next to songs numbered as an album's are (TrackNumberRegex). A folder of covers or scans,
# and a disc folder (CD 1, CD2, Disc 2, Диск 3, with any separator, or a name that ends in "(CD 1)" or "[Disc 2]"; not
# "Vol. 1": volumes are often albums of their own). Whole names, any case.
$script:AlbumArtRegex = New-Object regex '^(?:folder|cover|front|albumart[^.]*)\.(?:jpe?g|png)$', 'IgnoreCase, CultureInvariant'
$script:AlbumCoverRegex = New-Object regex '^(?:cover|front)\.(?:jpe?g|png)$', 'IgnoreCase, CultureInvariant'
$script:PlayerArtRegex = New-Object regex '^(?:folder|albumart[^.]*)\.(?:jpe?g|png)$', 'IgnoreCase, CultureInvariant'
# A song's name that begins with its track number, as a ripped or bought album's do: "01 Song", "1. Song", "01 - Song",
# "10_Song", "(01) Song", "[01] Song", and with its disc first, "1-01 Song". A year ("2015 - Song") is not one: at most
# three digits. Only the digits 0 to 9: .NET's \d takes other scripts' digits too (fullwidth ０１), which [int] can't read.
$script:TrackNumberRegex = New-Object regex '^[(\[]?(?:(?<disc>[0-9]{1,2})[-.](?=[0-9]{2}(?:[^0-9]|$)))?(?<track>[0-9]{1,3})(?=$|[\s._\-)\]])', 'CultureInvariant'
$script:AlbumArtFolderRegex = New-Object regex '^(?:covers?|scans?|artworks?|art|booklet|буклет|обкладинк[аи]|обложк[аи]|скани|сканы)$', 'IgnoreCase, CultureInvariant'
$script:DiscFolderRegex = New-Object regex '^(?:cd|dis[ck]|диск)[\s._`\-]*\d{1,2}(?!\d)|[(\[](?:cd|dis[ck]|диск)[\s._`\-]*\d{1,2}[)\]]$', 'IgnoreCase, CultureInvariant'
# Next to its music and pictures, an album holds only the small files that come with one: the .cue and .log of a rip,
# notes, playlists, checksums, lyrics, a booklet, a link to the band's site, and what Windows leaves (desktop.ini,
# Thumbs.db). A document, a program or a movie next to the songs means the folder is something else.
$script:AlbumExtraExtensions = New-RuleSet @('.cue', '.log', '.txt', '.nfo', '.m3u', '.m3u8', '.pls', '.wpl', '.sfv', '.md5', '.ffp', '.accurip', '.lrc', '.pdf', '.djvu', '.url', '.ini', '.db')
# How much of a folder's own files is music (music bytes, all bytes), as the last look at the disk found it
# (New-ProbeRecord), for the folders that hold music: for a folder above a chosen folder, which the scan holds no record of.
$script:ProbeMusic = New-Object 'System.Collections.Generic.Dictionary[string,long[]]' ([StringComparer]::OrdinalIgnoreCase)
# The folders of covers or scans that the last look at the disk found holding only what one does (Test-AlbumArtFolder).
$script:ProbeArt = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

function Test-GameFileName([string]$Name) { return ($script:GameFileNames.Contains($Name) -or $script:GameFileWildcard.IsMatch($Name)) }

# Program facts of a folder, worked out bottom-up with the fingerprints: the .exe and .dll files in it and
# below it, and the first sign of a game below it (a file such as steam_api.dll, a folder such as
# EasyAntiCheat, or a Unity "<name>_Data" folder next to a program).
function Update-ProgramFacts($Record) {
    $exe = 0; $dll = 0; $hint = $null
    foreach ($file in $Record.Files) {
        if ($file.Extension -eq '.exe') { $exe++ } elseif ($file.Extension -eq '.dll') { $dll++ }
        if (-not $hint -and (Test-GameFileName $file.Name)) { $hint = $file.Name }
    }
    $ownExe = $exe -gt 0
    foreach ($subPath in $Record.Subdirs) {
        $sub = $script:Dirs[$subPath]
        if (-not $sub) { continue }
        $exe += $sub.Exe; $dll += $sub.Dll
        if (-not $hint) {
            if ($sub.GameHint) { $hint = $sub.GameHint }
            elseif ($script:GameFolderSet.Contains($sub.Name)) { $hint = $sub.Name + ' folder' }
            elseif ($ownExe -and $sub.Name -like '*_Data') { $hint = $sub.Name + ' folder' }
        }
    }
    $Record.Exe = $exe; $Record.Dll = $dll; $Record.GameHint = $hint
}

# The name of the folder of games or programs (Games, steamapps\common, Programs...) that $FolderPath is, or $null.
function Get-LibraryMatch([string]$FolderPath, [string[]]$Tails) {
    if (-not $FolderPath) { return $null }
    $trimmed = $FolderPath.TrimEnd('\')
    foreach ($tail in $Tails) { if ($trimmed.EndsWith($tail, [StringComparison]::OrdinalIgnoreCase)) { return $tail.Substring(1) } }
    return $null
}

# True when a folder above $Path is a folder of games (F:\Games\Old\Some game).
function Test-InGameLibrary([string]$Path) {
    $current = [IO.Path]::GetDirectoryName($Path)
    while ($current) {
        if (Get-LibraryMatch $current $script:GameLibraryTails) { return $true }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    return $false
}

# The name of the folder of games (Games, steamapps\common...) that $Path sits right inside, or $null.
function Get-GamesFolderAbove([string]$Path) {
    $parentPath = [IO.Path]::GetDirectoryName($Path.TrimEnd('\'))
    if (-not $parentPath -or -not $script:GameLibraryLeafSet.Contains([IO.Path]::GetFileName($parentPath))) { return $null }
    return Get-LibraryMatch $parentPath $script:GameLibraryTails
}

# The program in a program folder (bin, bin_ship, Binaries\Win64...) right inside $Record, such as
# "bin_ship\DAOrigins.exe", or $null. A lone program with no .dll beside it does not count.
function Get-BinProgram($Record) {
    foreach ($subPath in $Record.Subdirs) {
        $sub = $script:Dirs[$subPath]
        if (-not $sub -or $sub.Exe -eq 0 -or -not $script:ProgramBinSet.Contains($sub.Name)) { continue }
        if ($sub.Dll -eq 0 -and -not $sub.GameHint) { continue }
        foreach ($file in $sub.Files) { if ($file.Extension -eq '.exe') { return $sub.Name + '\' + $file.Name } }
        foreach ($innerPath in $sub.Subdirs) {
            $inner = $script:Dirs[$innerPath]
            if ($inner) { foreach ($file in $inner.Files) { if ($file.Extension -eq '.exe') { return $sub.Name + '\' + $inner.Name + '\' + $file.Name } } }
        }
    }
    return $null
}

# A folder of several games or programs (Games\Strategy\Game A, Game B...) is not one unit: each of them is.
# A program right inside it makes it one game or program after all.
function Test-ProgramCollection($Record, [bool]$OwnExe) {
    if ($OwnExe) { return $false }
    $programs = 0
    foreach ($subPath in $Record.Subdirs) {
        $sub = $script:Dirs[$subPath]
        if (-not $sub -or $sub.Exe -eq 0 -or $script:ProgramBinSet.Contains($sub.Name) -or $script:ProgramHelperNames.Contains($sub.Name)) { continue }
        $programs++
        if ($programs -ge 2) { return $true }
    }
    return $false
}

# A chosen folder that is a whole drive or one of your Windows user folders is never one unit.
function Test-BroadRoot([string]$Path) {
    $trimmed = $Path.TrimEnd('\')
    if ($trimmed.Length -le 2) { return $true }
    foreach ($folder in @($script:UserFolders)) { if ($folder -and $trimmed.Equals(([string]$folder).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

function Get-UnitWord([string]$Kind) {
    switch ($Kind) { 'Game' { return 'game' } 'App' { return 'program' } 'Project' { return 'project' } 'Photos' { return 'photo set' } 'Album' { return 'music album' } }
    return 'unit'
}

# A file an album may hold next to its music: a picture, or one of the small files that come with an album.
function Test-AlbumExtraFile([string]$Category, [string]$Extension) {
    return ($Category -eq 'Pictures' -or $script:AlbumExtraExtensions.Contains($Extension))
}

# Whether a folder of covers or scans (AlbumArtFolderRegex) holds only what one does, at any depth: pictures and the small
# files of an album, in folders of any name (Scans\Booklet), with no link and no folder the scan does not list. So no
# program, document or video below an album's Scans folder is locked with the album. From the scan's records, else from
# the last look at the disk (ProbeArt, Test-ArtTreeOnDisk).
function Test-AlbumArtFolder([string]$Path) {
    $top = Get-DirRecord $Path
    if (-not $top) { return $script:ProbeArt.Contains($Path) }
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $pending.Push($top)
    while ($pending.Count -gt 0) {
        $record = $pending.Pop()
        if (-not $record -or $record.Unlisted -gt 0 -or $record.Links) { return $false }
        foreach ($file in $record.Files) { if (-not (Test-AlbumExtraFile $file.Category ([string]$file.Extension))) { return $false } }
        foreach ($subPath in $record.Subdirs) { $pending.Push($script:Dirs[$subPath]) }
    }
    return $true
}

# The music bytes and all bytes of a disc folder's own files (two numbers), from the scan's record of it, else from the
# last look at the disk (New-ProbeRecord); $null when neither knows it, or when it holds what a disc of an album does not:
# a file other than music, pictures and the small files of an album (AlbumExtraExtensions), a folder other than one of
# covers or scans that holds only what one does (Test-AlbumArtFolder), or what the scan does not list (Unlisted: a link,
# an online-only or dot folder; Links: a link to a file too).
function Get-MusicShare([string]$Path) {
    $record = $script:Dirs[$Path]
    if (-not $record) { $share = $null; if ($script:ProbeMusic.TryGetValue($Path, [ref]$share)) { return , $share }; return $null }
    if ($record.Unlisted -gt 0 -or $record.Links) { return $null }
    foreach ($subPath in $record.Subdirs) { if (-not ($script:AlbumArtFolderRegex.IsMatch([IO.Path]::GetFileName($subPath)) -and (Test-AlbumArtFolder $subPath))) { return $null } }
    [long]$music = 0; [long]$bytes = 0
    foreach ($file in $record.Files) {
        $bytes += [long]$file.Size
        if ($file.Category -eq 'Music') { $music += [long]$file.Size }
        elseif (-not (Test-AlbumExtraFile $file.Category ([string]$file.Extension))) { return $null }
    }
    return , ([long[]]@($music, $bytes))
}

# Why a folder is one music album, or $null. Its cover, songs and small files (.cue, .log, playlists, scans) belong to it,
# so nothing in it is offered on its own; two copies of a whole album are still compared like any two folders.
# - Music in two or more disc folders right inside it (CD 1, Disc 2...): music is most of each disc folder's own bytes,
#   and of the album's (its own files and its disc folders; its folders of covers or scans left out). A disc folder holds
#   only what the album may hold itself (Get-MusicShare);
# - or music files of its own (at least two, most of its own bytes) with a sign of an album: a cover.jpg or front.jpg
#   (AlbumCoverRegex), a .cue file, a folder of covers or scans, or Windows Media Player's folder.jpg or AlbumArt...
#   (PlayerArtRegex) when most of its songs begin with a track number (TrackNumberRegex) and most of those numbers
#   differ: the Player leaves its pictures in any folder it played, a folder of downloads or a mix too, and an artist's
#   name that begins with a number (50 Cent) is the same on every song.
# Its own files are music, pictures and the small files that come with an album (AlbumExtraExtensions). It holds no other
# folders than its disc folders and folders of covers or scans (which hold only pictures and those small files, at any
# depth: Test-AlbumArtFolder), nor what the scan does not list (a junction, an online-only or dot folder: Unlisted; a
# link to a file: Links), nor a program (an .exe or .dll in it or below: an old game on two CDs with its .wav sounds is a
# game, not an album). So a folder of albums (an artist's, with songs of its own next to them) is not one album, each
# album in it is; nor is a folder that holds a few songs next to documents, or next to photos that weigh more than the
# songs (Windows Media Player leaves a folder.jpg in any folder it played), or old floppies (Disk 1, Disk 2) with a
# .mid among documents: an album would lock them all. The reason names no file of yours: a .cue is often named after
# the album.
function Get-AlbumSign($Record) {
    if ($Record.Exe -gt 0 -or $Record.Dll -gt 0 -or $Record.Unlisted -gt 0 -or $Record.Links) { return $null }
    $music = 0; [long]$musicBytes = 0; [long]$bytes = 0; $cover = $null; $playerArt = $null; $cue = $false; $artFolder = $null
    # Songs whose names begin with a track number, and the numbers (disc and track) among them.
    $numbered = 0; $tracks = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($file in $Record.Files) {
        $size = [long]$file.Size
        $bytes += $size
        $name = [string]$file.Name
        if ($file.Category -eq 'Music') {
            $music++; $musicBytes += $size
            $number = $script:TrackNumberRegex.Match([IO.Path]::GetFileNameWithoutExtension($name))
            if ($number.Success) { $numbered++; [void]$tracks.Add("$([int]('0' + $number.Groups['disc'].Value))-$([int]$number.Groups['track'].Value)") }
            continue
        }
        if (-not (Test-AlbumExtraFile $file.Category ([string]$file.Extension))) { return $null }
        # The first name in order, so that the reason is the same whatever order the files were listed in.
        if ($script:AlbumCoverRegex.IsMatch($name)) { if (-not $cover -or [string]::Compare($name, $cover, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $cover = $name } }
        elseif ($script:PlayerArtRegex.IsMatch($name)) { if (-not $playerArt -or [string]::Compare($name, $playerArt, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $playerArt = $name } }
        elseif ($file.Extension -eq '.cue') { $cue = $true }
    }
    $discs = 0; [long]$discMusic = 0; [long]$discBytes = 0
    foreach ($subPath in $Record.Subdirs) {
        $leaf = [IO.Path]::GetFileName($subPath)
        if ($script:DiscFolderRegex.IsMatch($leaf)) {
            # A disc folder that is not mostly music, or holds what an album does not (a floppy of documents with a .mid on
            # it, a game's CD with its .wav sounds and data files), is another folder: no album.
            $share = Get-MusicShare $subPath
            if (-not $share -or 2 * $share[0] -le $share[1]) { return $null }
            $discs++; $discMusic += $share[0]; $discBytes += $share[1]
        }
        elseif ($script:AlbumArtFolderRegex.IsMatch($leaf)) {
            # Named like a folder of covers, but holding a program, a document or a video: no album.
            if (-not (Test-AlbumArtFolder $subPath)) { return $null }
            if (-not $artFolder) { $artFolder = $leaf }
        }
        else { return $null }
    }
    if ($discs -ge 2) {
        if (2 * ($musicBytes + $discMusic) -gt $bytes + $discBytes) { return "music in $discs disc folders" }
        return $null
    }
    if ($music -lt 2 -or 2 * $musicBytes -le $bytes) { return $null }
    # The same words whatever order the files were listed in: a cover picture first, then the Player's picture next to
    # numbered songs, then a .cue, then a folder.
    if ($cover) { return "has $cover" }
    if ($playerArt -and 2 * $numbered -gt $music -and 2 * $tracks.Count -gt $numbered) { return "has $playerArt" }
    if ($cue) { return 'has a .cue file' }
    if ($artFolder) { return "has a $artFolder folder" }
    return $null
}

# What a folder is when it is one unit, or $null: Kind is 'Game', 'App' (a program), 'Project' (also labs and
# versions), 'Photos' (a photo set) or 'Album' (a music album, Get-AlbumSign); Reason says why. A folder of games or
# programs (Games, steamapps\common, Programs...) is never a unit itself: each game or program in it is. A chosen folder
# (Depth 0) is one only on clear signs: a marker file or folder, a program folder (bin...), a folder of games or
# programs above it, or the signs of a music album. A disc folder (CD 2) of a music album is part of that album, not
# an album of its own, so a lock names the whole album. A folder right inside a folder of games is one game whatever
# its name or what it holds, unless it holds several games or no file at all.
function Get-UnitInfo($Record) {
    $cached = $null
    if ($script:UnitCache.TryGetValue($Record.Path, [ref]$cached)) { return $cached }
    $info = $null
    $name = $Record.Name
    $isRoot = $Record.Depth -eq 0
    # Right inside a folder of games, any name counts, a generic or library one too (Games\Old, Games\Pictures).
    $gamesFolder = if ($name) { Get-GamesFolderAbove $Record.Path } else { $null }
    $skip = (-not $name) -or (-not $gamesFolder -and ((Test-GenericFolderName $name) -or $script:LibraryNameRegex.IsMatch($name))) -or
        [bool](Get-LibraryMatch $Record.Path $script:GameLibraryTails) -or [bool](Get-LibraryMatch $Record.Path $script:AppLibraryTails) -or
        [bool](Get-LibraryMatch $Record.Path $script:GameDataTails) -or ($isRoot -and (Test-BroadRoot $Record.Path))
    if (-not $skip) {
        $kind = $null; $why = $null
        # Right inside a folder of game data (Documents\BioWare\Dragon Age): that game's saves, settings and
        # add-ins, part of the game.
        $dataFolder = Get-LibraryMatch ([IO.Path]::GetDirectoryName($Record.Path)) $script:GameDataTails
        if ($dataFolder) { $kind = 'Game'; $why = "its saves, settings and add-ins in $dataFolder" }
        if (-not $kind -and $name -match '(?i)\.gmx$') { $kind = 'Project'; $why = 'GameMaker project' }
        if (-not $kind -and $Record.Dots) {
            foreach ($dot in $Record.Dots.Split('|')) { if ($script:ProjectDirNames.Contains($dot) -or $script:ProjectFileNames.Contains($dot)) { $kind = 'Project'; $why = "has $dot"; break } }
            if (-not $kind -and @($Record.Dots.Split('|') | Where-Object { $_ -eq '.egstore' }).Count) { $kind = 'App'; $why = 'installed from the Epic store, has .egstore' }
        }
        if (-not $kind) {
            foreach ($sub in $Record.Subdirs) { $leaf = [IO.Path]::GetFileName($sub); if ($script:ProjectDirNames.Contains($leaf)) { $kind = 'Project'; $why = "has $leaf"; break } }
        }
        $ownExe = $false; $ownDll = $false; $media = 0; $total = 0
        if (-not $kind) {
            foreach ($file in $Record.Files) {
                $fileName = $file.Name
                if ($script:ProjectFileNames.Contains($fileName) -or $script:ProjectExtensions.Contains($file.Extension) -or $fileName.EndsWith('.project.gmx', [StringComparison]::OrdinalIgnoreCase)) { $kind = 'Project'; $why = "has $fileName"; break }
                if (Test-GameFileName $fileName) { $kind = 'Game'; $why = "has $fileName"; break }
                if ($file.Extension -eq '.exe') { $ownExe = $true; if ($fileName -like 'unins*.exe') { $kind = 'App'; $why = "installed, has the uninstaller $fileName"; break } }
                elseif ($file.Extension -eq '.dll') { $ownDll = $true }
                if ($file.Category -eq 'Pictures' -or $file.Category -eq 'Movies') { $media++ }
                $total++
            }
        }
        if (-not $kind) {
            foreach ($sub in $Record.Subdirs) {
                $leaf = [IO.Path]::GetFileName($sub)
                if ($script:GameFolderSet.Contains($leaf)) { $kind = 'Game'; $why = "has a $leaf folder"; break }
                if ($ownExe -and $leaf -like '*_Data') { $kind = 'Game'; $why = "has a $leaf folder next to its program"; break }
                if ($ownExe -and $leaf -eq 'Engine') { $kind = 'Game'; $why = 'has an Engine folder next to its program'; break }
            }
        }
        if (-not $kind -and -not $isRoot -and $ownExe -and $ownDll) { $kind = 'App'; $why = 'has .exe and .dll files' }
        if (-not $kind) { $binProgram = Get-BinProgram $Record; if ($binProgram) { $kind = 'App'; $why = "has $binProgram" } }
        if (-not $kind -and $Record.Exe -gt 0) {
            # Right inside a folder of games or programs, with a program in it: one game or program.
            $parentPath = [IO.Path]::GetDirectoryName($Record.Path)
            $library = Get-LibraryMatch $parentPath $script:GameLibraryTails; $libraryKind = 'Game'
            if (-not $library) { $library = Get-LibraryMatch $parentPath $script:AppLibraryTails; $libraryKind = 'App' }
            if ($library -and ($ownExe -or $Record.Dll -gt 0) -and -not (Test-ProgramCollection $Record $ownExe)) { $kind = $libraryKind; $why = "a program inside '$library'" }
        }
        # Right inside a folder of games with nothing above to say what it is (saves, screenshots, a game's archives or
        # mods): kept whole like a game, before the album, name and photo-set rules, so it never goes to Pictures or
        # Music, and sorted to Games for sure (GamesFolder). Not a folder of several games, each of which is one, and not
        # a folder with no file. A chosen folder can be one.
        $sureGames = $null
        if (-not $kind -and $gamesFolder -and $Record.Count -gt 0 -and -not (Test-ProgramCollection $Record $ownExe)) {
            $kind = 'Game'; $why = "a folder right inside '$gamesFolder', kept whole like a game"; $sureGames = $gamesFolder
        }
        # Before the names: an album called "... (Deluxe Version)" or "... Project" is still an album, not a project; and
        # before photo sets: an album with many scans is still an album. A chosen folder can be one.
        if (-not $kind) {
            $album = Get-AlbumSign $Record
            if ($album -and -not (Test-DiscOfAlbum $Record)) { $kind = 'Album'; $why = $album }
        }
        if (-not $kind -and -not $isRoot -and $script:UnitNameRegex.IsMatch($name)) { $kind = 'Project'; $why = "named like a lab, version or project: '$name'" }
        if (-not $kind -and -not $isRoot -and $media -ge 3 -and $media -ge 0.7 * $total -and $Record.Subdirs.Count -le 2 -and (Get-SegmentScore $name) -gt 0) { $kind = 'Photos'; $why = "'$name'" }
        if ($kind) {
            # A program is a game when something marks one: a game file or folder below it, or a folder of games above it.
            if ($kind -eq 'App' -and ($Record.GameHint -or (Test-InGameLibrary $Record.Path))) { $kind = 'Game' }
            $info = [pscustomobject]@{ Kind = $kind; Reason = "$(Get-UnitWord $kind) ($why)"; GamesFolder = $sureGames }
        }
    }
    $script:UnitCache[$Record.Path] = $info
    return $info
}

# True for a disc folder (CD 2) right inside a music album: part of that album. The folder above it from the scan's
# records; for a chosen disc folder, or one looked up on the disk after a restart, from the disk (Get-UnitOfFolder), so
# a lock names the whole album there too.
function Test-DiscOfAlbum($Record) {
    if (-not $script:DiscFolderRegex.IsMatch([string]$Record.Name)) { return $false }
    $parent = Get-ParentRecord $Record
    if ($parent) { $info = Get-UnitInfo $parent }
    else {
        $above = [IO.Path]::GetDirectoryName(([string]$Record.Path).TrimEnd('\'))
        $info = if ($above) { Get-UnitOfFolder $above } else { $null }
    }
    return [bool]($info -and $info.Kind -eq 'Album')
}

# The chosen folders (F:\Games\Dragon Age Origins, when that folder was chosen) as folder records, so that a
# chosen folder can be one game, program or project too. They hold the top-level folders and files.
function New-RootRecords {
    $records = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($top in $script:Tops) {
        $root = [string]$top.Root
        if (-not $root) { continue }
        $record = $null
        if (-not $records.TryGetValue($root, [ref]$record)) {
            $record = [DirRec]::new()
            $record.Path = $root; $record.Name = [IO.Path]::GetFileName($root.TrimEnd('\')); $record.Depth = 0
            $records[$root] = $record
        }
        $record.Size += [long]$top.Size; $record.Count += [int]$top.FileCount
        if ($top.IsDirectory) { [void]$record.Subdirs.Add($top.Path) }
        else { [void]$record.Files.Add([pscustomobject]@{ Name = $top.Name; Extension = [IO.Path]::GetExtension($top.Name).ToLowerInvariant(); Category = (Get-Category $top.Name); Size = [long]$top.Size }) }
    }
    # The folders in it that the scan does not list (a junction, an online-only, dot or protected folder), from the names
    # of its folders on the disk: nothing is opened. One that can't be listed now counts as holding none.
    foreach ($record in $records.Values) {
        $onDisk = $record.Subdirs.Count
        try { $onDisk = [IO.Directory]::GetDirectories($record.Path).Length } catch {}
        $record.Unlisted = [Math]::Max(0, $onDisk - $record.Subdirs.Count)
        # A link in it (to a file too), as the scan notes one in the folders below it (Links): no music album.
        $listing = Read-ProbeFolder $record.Path
        if ($listing -and $listing.Link) { $record.Links = $listing.Link }
        # A folder you excluded right in it (counted above among those the scan does not list).
        foreach ($folder in $script:ScanExcluded) {
            if ([string]::Equals([IO.Path]::GetDirectoryName($folder.TrimEnd('\')), $record.Path.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or [string]::Equals([IO.Path]::GetDirectoryName($folder.TrimEnd('\')), $record.Path, [StringComparison]::OrdinalIgnoreCase)) { $record.Excluded = $folder; break }
        }
    }
    return , $records
}

# The record of a folder: one found in the scan, or a chosen folder itself.
function Get-DirRecord([string]$DirPath) {
    if (-not $DirPath) { return $null }
    $record = $script:Dirs[$DirPath]
    if (-not $record -and $script:RootRecs) { $rootRecord = $null; if ($script:RootRecs.TryGetValue($DirPath, [ref]$rootRecord)) { $record = $rootRecord } }
    return $record
}

# The record of the folder that holds $Record: for a top-level folder, the chosen folder it was found in.
function Get-ParentRecord($Record) {
    if ($Record.Parent) { return $script:Dirs[$Record.Parent] }
    if ($Record.Depth -eq 1 -and $Record.TopId -and $script:RootRecs) {
        $top = $script:TopById[$Record.TopId]
        $rootRecord = $null
        if ($top -and $script:RootRecs.TryGetValue([string]$top.Root, [ref]$rootRecord)) { return $rootRecord }
    }
    return $null
}

# ---- a game, program or project ABOVE a chosen folder
# A chosen folder can sit inside a unit (D:\Games\Foo\Mods, with Foo the game). The scan holds no record of Foo, so
# Foo is looked up on the disk: a folder right inside a folder of games or programs that holds a program, and the
# markers in one level of its own listing (the same marker lists as the scan's). A sign that exists only deeper than
# that is not seen for a folder above a chosen folder; the folders the scan holds keep the full rules.

# A folder read from the disk as the scan would list it, for a folder the scan holds no record of (New-ProbeRecord):
# Files, the files the scan would list (no link, online-only, junk or dot file, nor a hidden system file inside a Windows
# installation: all of C:\); Online, the online-only files, whose names alone count as the signs of a program; Folders,
# the folders it would list; Unlisted, how many it would leave out (a link, an online-only, dot or hidden system folder,
# or one whose name ends in a dot or a space, or one Windows reserves for a device);
# Link, the first link (to a file too: the scan's Links); Dots, the names starting with a dot. $InWindows: whether $Dir is
# inside a Windows installation (Get-InstallRootOf), when known already. Names only, nothing is opened, and an online-only
# folder is not listed (that would fetch its listing from the cloud). $null when it can't be read.
function Read-ProbeFolder([string]$Dir, $InWindows = $null) {
    # A name ending in a dot or a space, or one Windows reserves for a device, is never opened (Test-LeftOutName):
    # listed, it would list the folder or device Windows opens in its place. Such a folder is not read, and such a name
    # in it is left out, as the scan leaves it out.
    if (Test-LeftOutPath $Dir) { return $null }
    # A folder you excluded from the scan, and everything in it (a folder chosen inside it aside), is never read: taken as
    # one that could not be read. So no probe lists it, however deep (the folders of covers of a disc too).
    if (Test-InExcluded $Dir) { return $null }
    try { $entries = ([IO.DirectoryInfo]$Dir).GetFileSystemInfos() } catch { return $null }
    if ($null -eq $InWindows) { $InWindows = [bool](Get-InstallRootOf $Dir) }
    $kinds = Get-ListingKinds $Dir $entries
    $listing = [pscustomobject]@{
        Files = New-Object 'System.Collections.Generic.List[object]'; Online = New-Object 'System.Collections.Generic.List[object]'
        Folders = New-Object 'System.Collections.Generic.List[object]'; Unlisted = 0; Link = $null
        Dots = New-Object 'System.Collections.Generic.List[string]'
    }
    foreach ($entry in $entries) {
        $isFolder = $entry -is [IO.DirectoryInfo]
        $kind = if ($kinds.Count -and $kinds.ContainsKey($entry.Name)) { $kinds[$entry.Name] } else { $null }
        if ($kind -eq 'link') { if (-not $listing.Link) { $listing.Link = $entry.FullName }; if ($isFolder) { $listing.Unlisted++ }; continue }
        if ($kind -eq 'online') { if ($isFolder) { $listing.Unlisted++ } else { [void]$listing.Online.Add($entry) }; continue }
        # The scan counts such a folder among those it does not list (Unlisted), and leaves such a file out.
        if (Test-LeftOutName $entry.Name) { if ($isFolder) { $listing.Unlisted++ }; continue }
        # Inside a Windows installation, hidden system files and folders are Windows' own, and the scan leaves them out:
        # Windows Media Player writes its Folder.jpg and AlbumArtSmall.jpg so.
        if ($InWindows -and ($entry.Attributes -band [IO.FileAttributes]::Hidden) -and ($entry.Attributes -band [IO.FileAttributes]::System)) {
            if ($isFolder) { $listing.Unlisted++ }
            continue
        }
        if ($isFolder) {
            if (Test-DotName $entry.Name) { [void]$listing.Dots.Add($entry.Name); $listing.Unlisted++ } else { [void]$listing.Folders.Add($entry) }
            continue
        }
        # Junk (Thumbs.db, .DS_Store, desktop.ini) is not listed by the scan either.
        if ($script:JunkSet.Contains($entry.Name)) { continue }
        if (Test-DotName $entry.Name) { [void]$listing.Dots.Add($entry.Name); continue }
        [void]$listing.Files.Add($entry)
    }
    return $listing
}

# Test-AlbumArtFolder for a folder read from the disk: it and every folder in it hold only pictures and the small files of
# an album, with nothing the scan would leave out. $Listing is its own listing and $InWindows as for Read-ProbeFolder, when
# known already. A folder with more than 2000 folders in it is no folder of covers.
function Test-ArtTreeOnDisk([string]$Dir, $Listing = $null, $InWindows = $null) {
    if ($null -eq $InWindows) { $InWindows = [bool](Get-InstallRootOf $Dir) }
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Dir)
    $read = 0
    while ($pending.Count -gt 0) {
        $folder = $pending.Pop()
        $here = if ($Listing -and $read -eq 0) { $Listing } else { Read-ProbeFolder $folder $InWindows }
        $read++
        if (-not $here -or $here.Unlisted -gt 0 -or $here.Link -or $read -gt 2000) { return $false }
        foreach ($file in $here.Files) { if (-not (Test-AlbumExtraFile (Get-Category $file.Name) $file.Extension.ToLowerInvariant())) { return $false } }
        foreach ($sub in $here.Folders) { $pending.Push($sub.FullName) }
    }
    return $true
}

# A one-level listing of $Dir as a folder record, as the scan would list it (Read-ProbeFolder): its files and folders, the
# names starting with a dot, the first link, the folders in it that are not listed (Unlisted), and the programs in it and
# one level below (the program inside bin\ counts), with the first sign of a game. How much of each of its folders is
# music, when it holds only what a disc of an album may (Get-MusicShare), is kept in ProbeMusic; which of its folders of
# covers or scans hold only what one does, in ProbeArt. $null when it can't be read.
function New-ProbeRecord([string]$Dir) {
    $inWindows = [bool](Get-InstallRootOf $Dir)
    $listing = Read-ProbeFolder $Dir $inWindows
    if (-not $listing) { return $null }
    $record = [DirRec]::new()
    # Depth 0: the clear signs only, as for a chosen folder; the loose signs (a name like "version", .vscode, an .exe next
    # to a .dll) would turn any folder above a chosen one into a unit.
    $record.Path = $Dir; $record.Name = [IO.Path]::GetFileName($Dir.TrimEnd('\')); $record.Depth = 0
    $exe = 0; $dll = 0; $hint = $null
    # The size from the listing, as for a music album's own bytes (Get-AlbumSign).
    foreach ($entry in $listing.Files) {
        [void]$record.Files.Add([pscustomobject]@{ Name = $entry.Name; Extension = $entry.Extension.ToLowerInvariant(); Category = (Get-Category $entry.Name); Size = [long]$entry.Length })
    }
    # The signs of a program or a game are names: an online-only file counts too.
    foreach ($list in $listing.Files, $listing.Online) {
        foreach ($entry in $list) {
            $extension = $entry.Extension.ToLowerInvariant()
            if ($extension -eq '.exe') { $exe++ } elseif ($extension -eq '.dll') { $dll++ }
            if (-not $hint -and (Test-GameFileName $entry.Name)) { $hint = $entry.Name }
        }
    }
    $ownExe = $exe -gt 0
    $binProgram = $null
    # The files it holds as far as they are listed here, its own and its folders' own: enough to tell a folder with no
    # file at all (Get-UnitInfo).
    $fileCount = $listing.Files.Count + $listing.Online.Count
    foreach ($sub in $listing.Folders) {
        [void]$record.Subdirs.Add($sub.FullName)
        # A folder you excluded from the scan is never read (Read-ProbeFolder): taken as one that could not be read.
        $inner = Read-ProbeFolder $sub.FullName $inWindows
        if ($inner) { $fileCount += $inner.Files.Count + $inner.Online.Count }
        $isDisc = $script:DiscFolderRegex.IsMatch($sub.Name)
        $subExe = 0; $subDll = 0; $subHint = $null; $subExeName = $null; [long]$subMusic = 0; [long]$subBytes = 0
        # What a disc folder of an album may hold, as Get-MusicShare reads it from a scan: music, pictures and the small
        # files of an album, folders of covers or scans that hold only what one does, and nothing the scan leaves out.
        $subOther = (-not $inner) -or $inner.Unlisted -gt 0 -or [bool]$inner.Link
        if ($inner) {
            foreach ($list in $inner.Files, $inner.Online) {
                foreach ($child in $list) {
                    $extension = $child.Extension.ToLowerInvariant()
                    if ($extension -eq '.exe') { $subExe++; if (-not $subExeName) { $subExeName = $child.Name } } elseif ($extension -eq '.dll') { $subDll++ }
                    if (-not $subHint -and (Test-GameFileName $child.Name)) { $subHint = $child.Name }
                }
            }
            foreach ($child in $inner.Files) {
                $subBytes += $child.Length
                $category = Get-Category $child.Name
                if ($category -eq 'Music') { $subMusic += $child.Length }
                elseif (-not (Test-AlbumExtraFile $category $child.Extension.ToLowerInvariant())) { $subOther = $true }
            }
            # Only a disc folder's share is ever read (Get-MusicShare), so only a disc folder's folders of covers are read.
            if (-not $subOther -and $isDisc) {
                foreach ($folder in $inner.Folders) {
                    if (-not ($script:AlbumArtFolderRegex.IsMatch($folder.Name) -and (Test-ArtTreeOnDisk $folder.FullName $null $inWindows))) { $subOther = $true; break }
                }
            }
        }
        # Its disc folders (CD 1, CD 2) are how a music album above a chosen folder is known.
        if ($isDisc -and $subMusic -gt 0 -and -not $subOther) { $script:ProbeMusic[$sub.FullName] = [long[]]@($subMusic, $subBytes) } else { [void]$script:ProbeMusic.Remove($sub.FullName) }
        if ($inner -and $script:AlbumArtFolderRegex.IsMatch($sub.Name) -and (Test-ArtTreeOnDisk $sub.FullName $inner $inWindows)) { [void]$script:ProbeArt.Add($sub.FullName) }
        else { [void]$script:ProbeArt.Remove($sub.FullName) }
        $exe += $subExe; $dll += $subDll
        if (-not $hint) {
            if ($subHint) { $hint = $subHint }
            elseif ($script:GameFolderSet.Contains($sub.Name)) { $hint = $sub.Name + ' folder' }
            elseif ($ownExe -and $sub.Name -like '*_Data') { $hint = $sub.Name + ' folder' }
        }
        if (-not $binProgram -and $subExe -gt 0 -and $script:ProgramBinSet.Contains($sub.Name) -and ($subDll -gt 0 -or $subHint)) { $binProgram = $sub.Name + '\' + $subExeName }
    }
    $record.Exe = $exe; $record.Dll = $dll; $record.GameHint = $hint; $record.Dots = ($listing.Dots -join '|')
    $record.Links = $listing.Link; $record.Unlisted = $listing.Unlisted; $record.Count = $fileCount
    return [pscustomobject]@{ Record = $record; BinProgram = $binProgram }
}

# What one folder above a chosen folder is when it is one unit (Path, Reason, Kind), or $null. Never a drive, one of
# your Windows user folders or a user profile (it holds your .git or .vscode and is no project).
function Get-UnitOfFolder([string]$Dir) {
    $cached = $null
    if ($script:AncestorCache.TryGetValue('=' + $Dir, [ref]$cached)) { return $cached }
    $unit = $null
    $trimmed = $Dir.TrimEnd('\')
    $parent = [IO.Path]::GetDirectoryName($trimmed)
    $skip = (-not $parent) -or (-not [IO.Path]::GetFileName($trimmed)) -or (Test-BroadRoot $trimmed) -or
        ([IO.Path]::GetFileName($parent) -eq 'Users') -or [bool](Get-ProfileFolderReason $trimmed)
    # The folders the scan never takes for a unit (generic and library names, folders of games or programs, game data):
    # skipped before anything is read from the disk.
    # A folder you excluded from the scan, or one inside it, is never read: what it is stays unknown, and a chosen folder
    # inside it stays where it is for that (Get-ChosenFolderRole).
    if (-not $skip -and (Test-InExcluded $trimmed)) { $skip = $true }
    if (-not $skip) {
        $leaf = [IO.Path]::GetFileName($trimmed)
        # Right inside a folder of games any name counts (Get-UnitInfo).
        $skip = (-not (Get-GamesFolderAbove $trimmed) -and ((Test-GenericFolderName $leaf) -or $script:LibraryNameRegex.IsMatch($leaf))) -or
            [bool](Get-LibraryMatch $trimmed $script:GameLibraryTails) -or [bool](Get-LibraryMatch $trimmed $script:AppLibraryTails) -or
            [bool](Get-LibraryMatch $trimmed $script:GameDataTails)
    }
    if (-not $skip) {
        $info = $null; $knownRecord = Get-DirRecord $trimmed
        if ($knownRecord) { $info = Get-UnitInfo $knownRecord }
        else {
            $probe = New-ProbeRecord $trimmed
            if ($probe) {
                $info = Get-UnitInfo $probe.Record
                if (-not $info -and $probe.BinProgram) {
                    $kind = if ($probe.Record.GameHint -or (Test-InGameLibrary $trimmed)) { 'Game' } else { 'App' }
                    $info = [pscustomobject]@{ Kind = $kind; Reason = "$(Get-UnitWord $kind) (has $($probe.BinProgram))" }
                }
            }
        }
        if ($info) { $unit = [pscustomobject]@{ Path = $trimmed; Reason = $info.Reason; Kind = $info.Kind } }
    }
    $script:AncestorCache['=' + $Dir] = $unit
    return $unit
}

# The closest unit above $Path (or $Path itself with -IncludeSelf), or with -Outermost the outermost one, up to the drive.
function Get-AncestorUnit([string]$Path, [bool]$IncludeSelf = $false, [bool]$Outermost = $false) {
    if (-not $Path) { return $null }
    $key = "$([int]$IncludeSelf)$([int]$Outermost)|$Path"
    $cached = $null
    if ($script:AncestorCache.TryGetValue($key, [ref]$cached)) { return $cached }
    $found = $null
    $current = if ($IncludeSelf) { $Path.TrimEnd('\') } else { [IO.Path]::GetDirectoryName($Path.TrimEnd('\')) }
    # A folder of games or programs (steamapps\common) is never a unit and what holds it is no unit for what is in it:
    # the walk stops there.
    if (-not $IncludeSelf -and $current -and ((Get-LibraryMatch $Path.TrimEnd('\') $script:GameLibraryTails) -or (Get-LibraryMatch $Path.TrimEnd('\') $script:AppLibraryTails))) { $current = $null }
    while ($current) {
        $unit = Get-UnitOfFolder $current
        if ($unit) { $found = $unit; if (-not $Outermost) { break } }
        if ((Get-LibraryMatch $current $script:GameLibraryTails) -or (Get-LibraryMatch $current $script:AppLibraryTails)) { break }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    $script:AncestorCache[$key] = $found
    return $found
}

# The closest unit holding $DirPath (or $DirPath itself with -IncludeSelf), the chosen folder included, and above the
# chosen folder the folders the scan holds no record of.
function Get-EnclosingUnit([string]$DirPath, [bool]$IncludeSelf) {
    $record = Get-DirRecord $DirPath
    if (-not $record) { return Get-AncestorUnit $DirPath $IncludeSelf $false }
    if (-not $IncludeSelf) { $top = $record.Path; $record = Get-ParentRecord $record } else { $top = $null }
    while ($record) {
        $info = Get-UnitInfo $record
        if ($info) { return [pscustomobject]@{ Path = $record.Path; Reason = $info.Reason; Kind = $info.Kind } }
        $top = $record.Path
        $record = Get-ParentRecord $record
    }
    return Get-AncestorUnit $top $false $false
}

# The outermost unit holding $DirPath, or $DirPath itself: one game, program or project with all that is in it, a
# unit above the chosen folder included.
function Get-OutermostUnit([string]$DirPath) {
    if (-not $DirPath) { return $null }
    $cached = $null
    if ($script:OuterUnitCache.TryGetValue($DirPath, [ref]$cached)) { return $cached }
    $found = $null
    $record = Get-DirRecord $DirPath
    if ($record) {
        $parent = Get-ParentRecord $record
        if ($parent) { $found = Get-OutermostUnit $parent.Path }
        else { $found = Get-AncestorUnit $record.Path $false $true }
        if (-not $found) { $info = Get-UnitInfo $record; if ($info) { $found = [pscustomobject]@{ Path = $record.Path; Reason = $info.Reason; Kind = $info.Kind } } }
    }
    $script:OuterUnitCache[$DirPath] = $found
    return $found
}

# True when every folder in $DirPaths sits inside one and the same unit (a game, program, project, photo set or music
# album).
function Test-SameUnit([string[]]$DirPaths) {
    $first = $null
    foreach ($dirPath in $DirPaths) {
        $unit = Get-OutermostUnit $dirPath
        if (-not $unit) { return $false }
        if (-not $first) { $first = $unit.Path } elseif (-not $first.Equals($unit.Path, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return [bool]$first
}

# The games and programs found (outermost ones; never what sits inside a project), biggest first. The walk goes only
# into folders with a program somewhere below them; game data and the folders right inside a folder of games are
# looked at on their own. GamesFolder: the folder of games a folder is one game for, sitting right inside it.
function Get-AppUnits {
    $units = New-Object 'System.Collections.Generic.List[object]'
    if (-not $script:RootRecs) { return , $units.ToArray() }
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    foreach ($rootRecord in $script:RootRecs.Values) { $pending.Push($rootRecord) }
    while ($pending.Count -gt 0) {
        $record = $pending.Pop()
        $info = Get-UnitInfo $record
        if ($info) {
            if ($info.Kind -eq 'Game' -or $info.Kind -eq 'App') {
                [void]$units.Add([pscustomobject]@{ Path = $record.Path; Name = $(if ($record.Name) { $record.Name } else { $record.Path }); Kind = $info.Kind; Reason = $info.Reason; Size = [long]$record.Size; Files = [int]$record.Count; GamesFolder = $info.GamesFolder })
            }
            continue
        }
        foreach ($subPath in $record.Subdirs) { $sub = $script:Dirs[$subPath]; if ($sub -and ($sub.Exe -gt 0 -or $sub.Dll -gt 0)) { $pending.Push($sub) } }
    }
    # Game data (Documents\BioWare\Dragon Age...) and a folder right inside a folder of games that holds no program (saves,
    # a game's archives) have none, so the walk above does not reach them.
    $dataLeaves = $script:GameDataLeafSet; $gamesLeaves = $script:GameLibraryLeafSet
    if (($dataLeaves -and $dataLeaves.Count) -or ($gamesLeaves -and $gamesLeaves.Count)) {
        $listed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($unit in $units) { [void]$listed.Add($unit.Path) }
        $candidates = @($script:Dirs.Values) + @($script:RootRecs.Values)
        foreach ($record in $candidates) {
            $parentPath = [IO.Path]::GetDirectoryName($record.Path)
            if (-not $parentPath -or $listed.Contains($record.Path)) { continue }
            $parentLeaf = [IO.Path]::GetFileName($parentPath)
            if (-not ($dataLeaves -and $dataLeaves.Contains($parentLeaf)) -and -not ($gamesLeaves -and $gamesLeaves.Contains($parentLeaf) -and (Get-LibraryMatch $parentPath $script:GameLibraryTails))) { continue }
            $outer = Get-OutermostUnit $record.Path
            if (-not $outer -or -not $outer.Path.Equals($record.Path, [StringComparison]::OrdinalIgnoreCase) -or $outer.Kind -ne 'Game') { continue }
            [void]$listed.Add($record.Path)
            $own = Get-UnitInfo $record
            [void]$units.Add([pscustomobject]@{ Path = $record.Path; Name = $(if ($record.Name) { $record.Name } else { $record.Path }); Kind = 'Game'; Reason = $outer.Reason; Size = [long]$record.Size; Files = [int]$record.Count; GamesFolder = $(if ($own) { $own.GamesFolder } else { $null }) })
        }
    }
    return , @($units.ToArray() | Sort-Object @{ Expression = { $_.Size }; Descending = $true })
}

# True when the folder is, or is inside, a running program or an installed app that the scan knows (LockRootSet).
function Test-InsideLockRoot([string]$Path) {
    if (-not $script:LockRootSet.Count) { return $false }
    $probe = $Path.TrimEnd('\')
    while ($probe) {
        if ($script:LockRootSet.Contains($probe)) { return $true }
        $probe = [IO.Path]::GetDirectoryName($probe)
    }
    return $false
}

# Inside a folder that holds a folder you excluded (a chosen folder aside): what marks a game or program (its .exe and .dll
# files, steam_api.dll...) may be in the part that was not read, so nothing in that folder is removed. The same inside a
# folder you excluded (in a folder chosen inside it): the folders above were not read. $Folder itself, then every folder
# above it; $null when none. Items (Get-LockRule) and empty folders (Get-EmptyFolderBlock, the list of empty folders)
# both go by it.
function Get-ExcludedNearReason([string]$Folder) {
    if (-not $script:ScanExcludedSet.Count -or -not $Folder) { return $null }
    $probe = $Folder.TrimEnd('\')
    while ($probe) {
        if ($script:ExcludedHolders.ContainsKey($probe)) { return "inside $probe, which holds $($script:ExcludedHolders[$probe]), a folder you excluded from the scan: a game or program there may not be recognised, so nothing in it is removed" }
        if ($script:ScanExcludedSet.Contains($probe)) { return "inside $probe, which you excluded from the scan: a game or program there may not be recognised, so nothing in it is removed" }
        $probe = [IO.Path]::GetDirectoryName($probe)
    }
    return $null
}

# Why an item can never be suggested or ticked for removal on its own, or $null: the rule that holds it (Kind) and the
# words for it (Reason). The kinds: 'never-name' (a name never removed), 'protected-name' (a protected Windows name),
# 'boot' (a boot or recovery partition), 'user-folder' (a Windows user folder, or one that holds one), 'program' (in or
# holding a running program or installed app), 'excluded' (the folder that holds a folder you excluded from the scan,
# or anything inside either: Get-ExcludedNearReason), 'unit' (inside a game, program, project, photo set or music
# album: only the whole can go) and 'sync' (in or holding a cloud provider's sync root). A copy on a boot or recovery
# partition stays; its twins elsewhere can go.
function Get-LockRule([string]$Path, [bool]$IsFolder, [bool]$WithSync = $true) {
    $parts = $Path.Split('\')
    $last = if ($IsFolder) { $parts.Length - 1 } else { $parts.Length - 2 }
    for ($i = 1; $i -le $last; $i++) {
        $part = $parts[$i]
        if ($script:NeverRemoveSet.Contains($part)) { return [pscustomobject]@{ Kind = 'never-name'; Reason = $(if ($i -eq $parts.Length - 1) { "named '$part', which is never removed" } else { "inside '$part', which is never removed" }) } }
        # Removal is strict: nothing with a protected name in its path is removed, even where the scan looks in.
        if (Test-ProtectedFolderName $part) { return [pscustomobject]@{ Kind = 'protected-name'; Reason = $(if ($i -eq $parts.Length - 1) { "named '$part', a protected Windows name: never removed" } else { "inside a folder named '$part', a protected Windows name: never removed" }) } }
    }
    if (Get-BootPartitionOf $Path) { return [pscustomobject]@{ Kind = 'boot'; Reason = 'on a boot or recovery partition: never removed' } }
    # A whole Windows user folder (Documents, Desktop, Pictures...), or a folder that holds one, is never offered.
    if ($IsFolder) { $userFolder = Get-UserFolderReason $Path; if ($userFolder) { return [pscustomobject]@{ Kind = 'user-folder'; Reason = $userFolder } } }
    # A running program or an installed app inside the scanned folders (the scan's snapshot): removal refuses it
    # anyway, so it is never offered. The file itself, then every folder above it.
    if ($script:LockRootSet.Count) {
        $probe = $Path.TrimEnd('\')
        while ($probe) {
            if ($script:LockRootSet.Contains($probe)) { return [pscustomobject]@{ Kind = 'program'; Reason = "inside a running program or installed app ($probe): never removed" } }
            $probe = [IO.Path]::GetDirectoryName($probe)
        }
    }
    # A folder that holds a running program or an installed app is refused at removal too: never offered.
    if ($IsFolder -and $script:LockRootSet.Count) {
        $prefix = $Path.TrimEnd('\') + '\'
        foreach ($lockRoot in $script:LockRootSet) { if ($lockRoot.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return [pscustomobject]@{ Kind = 'program'; Reason = "holds a running program or installed app ($lockRoot): never removed" } } }
    }
    # A folder that itself holds one you excluded was not fully compared, and says so in the words every such folder
    # ends with (Get-SubtreeBlock); an item in it is inside it (Get-ExcludedNearReason).
    $ownPath = if ($IsFolder) { $Path.TrimEnd('\') } else { '' }
    if ($ownPath -and $script:ExcludedHolders.ContainsKey($ownPath)) { return [pscustomobject]@{ Kind = 'excluded'; Reason = "holds $($script:ExcludedHolders[$ownPath]), which you excluded from the scan, so this folder was not fully compared" } }
    $excluded = Get-ExcludedNearReason $(if ($IsFolder) { $Path } else { [IO.Path]::GetDirectoryName($Path) })
    if ($excluded) { return [pscustomobject]@{ Kind = 'excluded'; Reason = $excluded } }
    $unit = if ($IsFolder) { Get-EnclosingUnit $Path $false } else { Get-EnclosingUnit ([IO.Path]::GetDirectoryName($Path)) $true }
    if ($unit) { return [pscustomobject]@{ Kind = 'unit'; Reason = "inside the $($unit.Reason) at $($unit.Path): only the whole $(Get-UnitWord $unit.Kind) can be removed" } }
    # In a cloud provider's sync root (OneDrive and the like), or a folder that holds one: compared, never removed. The
    # zip pass ($WithSync off) still looks into a synced zip kept on this PC: reading it downloads nothing.
    if (-not $WithSync) { return $null }
    $synced = Get-SyncReason $Path $IsFolder
    if ($synced) { return [pscustomobject]@{ Kind = 'sync'; Reason = $synced } }
    return $null
}

# The words of Get-LockRule: why an item can never be suggested or ticked for removal on its own, or $null.
function Get-LockReason([string]$Path, [bool]$IsFolder, [bool]$WithSync = $true) {
    $rule = Get-LockRule $Path $IsFolder $WithSync
    if ($rule) { return $rule.Reason }
    return $null
}

# Project, game or program internals (node_modules, .git, Assets, bin, saves...): REVIEW only.
function Get-SegmentReview([string]$Path, [bool]$IsFolder) {
    $parts = $Path.Split('\')
    $last = if ($IsFolder) { $parts.Length - 1 } else { $parts.Length - 2 }
    for ($i = 1; $i -le $last; $i++) {
        if ($script:ProtectedSegmentSet.Contains($parts[$i])) { return "project, game or program internals ('$($parts[$i])'): review by hand, not ticked for you" }
    }
    return $null
}

# Why an item goes to REVIEW only (shown, never ticked for you): internals of a project, game or program,
# or personal papers. $null otherwise.
function Get-ReviewReason([string]$Path, [bool]$IsFolder, $Files) {
    $reason = Get-SegmentReview $Path $IsFolder
    if ($reason) { return $reason }
    return Get-PaperNote $Path $Files
}

# Something below a folder that stops it from being removed as a whole: a folder that is never removed, or what the
# scan did not read (names starting with a dot, links, online-only items, names ending in a dot or a space or reserved
# by Windows for a device, a folder you excluded or chose to scan on its own), so the folder was not fully compared.
# Every such reason ends with the same words, and the inside row such a folder makes claims only what was read
# (HasDots, Invoke-FolderStep).
function Get-SubtreeBlock($DirRecord) {
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $pending.Push($DirRecord)
    while ($pending.Count -gt 0) {
        $record = $pending.Pop()
        if ($record -ne $DirRecord -and $script:NeverRemoveSet.Contains($record.Name)) { return "holds '$($record.Name)' ($($record.Path)), which is never removed" }
        # A folder that only has a protected name (Unity's Editor\Windows) is scanned, but nothing with one is removed.
        if ($record -ne $DirRecord -and (Test-ProtectedFolderName $record.Name)) { return "holds a folder named '$($record.Name)' ($($record.Path)), and nothing in a folder with that name is removed" }
        if ($script:NestedParents.Contains($record.Path)) { return "holds a folder you chose to scan on its own in $($record.Path), so this folder was not fully compared" }
        if ($record.Dots) { return "holds '$($record.Dots.Split('|')[0])' in $($record.Path): names starting with a dot are not scanned, so this folder was not fully compared" }
        if ($record.Links) { return "holds a link or junction ($($record.Links)) that is not followed, so this folder was not fully compared" }
        if ($record.Online) { return "holds an online-only item ($($record.Online)) that is not downloaded, so this folder was not fully compared" }
        if ($record.Trimmed) { return "holds $(Get-LeftOutWhat $record.Trimmed) ($($record.Trimmed)), which is never opened, so this folder was not fully compared" }
        if ($record.Excluded) { return "holds $($record.Excluded), which you excluded from the scan, so this folder was not fully compared" }
        foreach ($sub in $record.Subdirs) { $pending.Push($script:Dirs[$sub]) }
    }
    return $null
}

function Get-PaperNote([string]$Path, $Files) {
    $match = $script:PapersRegex.Match($Path)
    if ($match.Success) { return "personal papers? ('$($match.Value)' in the path): review by hand, not ticked for you" }
    if ($Files) { foreach ($file in $Files) { if ($script:PapersRegex.IsMatch($file.Name)) { return "personal papers inside? ($($file.Name)): review by hand, not ticked for you" } } }
    return $null
}

# True when $Path is (or is inside) a folder in $Set, walking up the scanned folder tree.
function Test-UnderSet([string]$Path, $Set) {
    $current = $Path
    while ($current) {
        if ($Set.Contains($current)) { return $true }
        $record = $script:Dirs[$current]
        if (-not $record) { return $false }
        $current = $record.Parent
    }
    return $false
}

# Every scanned file below a folder. With $Info, also notes a folder below that keeps another match's files.
function Get-SubtreeFiles($DirRecord, $Info) {
    $files = New-Object 'System.Collections.Generic.List[object]'
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $pending.Push($DirRecord)
    while ($pending.Count -gt 0) {
        $record = $pending.Pop()
        if ($Info -and $record -ne $DirRecord -and $record.Mark -eq 2) { $Info.HoldsKeeper = $record.Path }
        $files.AddRange($record.Files)
        foreach ($sub in $record.Subdirs) { $pending.Push($script:Dirs[$sub]) }
    }
    return ,$files
}

# The files below a folder that stay: parts already suggested for removal by another match do not count.
function Get-KeptSubtreeFiles($DirRecord, $Info) {
    $files = New-Object 'System.Collections.Generic.List[object]'
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $pending.Push($DirRecord)
    while ($pending.Count -gt 0) {
        $record = $pending.Pop()
        if ($record.Mark -eq 1) { continue }
        if ($Info -and $record -ne $DirRecord -and $record.Mark -eq 2) { $Info.HoldsKeeper = $record.Path }
        $files.AddRange($record.Files)
        foreach ($sub in $record.Subdirs) { $pending.Push($script:Dirs[$sub]) }
    }
    return ,$files
}

function Get-DominantCategory($Files) {
    $bytes = @{}
    foreach ($file in $Files) { $bytes[$file.Category] = [long]$bytes[$file.Category] + $file.Size }
    $best = 'Other'; [long]$bestBytes = -1
    foreach ($entry in $bytes.GetEnumerator()) { if ($entry.Value -gt $bestBytes) { $best = $entry.Key; $bestBytes = $entry.Value } }
    return $best
}

# The category of a folder in a row: the one with the most bytes, but Music for a music album or a folder inside one
# ($Unit from Get-OutermostUnit), whatever its scans weigh: its covers are never offered as pictures to compare.
function Get-FolderCategory($Unit, $Files) {
    if ($Unit -and $Unit.Kind -eq 'Album') { return 'Music' }
    return (Get-DominantCategory $Files)
}

function New-Snapshot($DirRecord, $Files) {
    $snapshot = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    # "size|modified ticks|SHA-256": the hash is checked again right before anything is removed.
    foreach ($file in $Files) { $snapshot[$file.Path.Substring($DirRecord.Path.Length + 1)] = '{0}|{1}|{2}' -f $file.Size, $file.Ticks, $(if ($file.Size -eq 0) { $script:EmptyHash } else { $file.Hash }) }
    return ,$snapshot
}

# One folder in a duplicate group. With $CheckInside it may be removed, so locks and notes are worked out.
function New-FolderMember($DirRecord, [bool]$WithSnapshot, [bool]$CheckInside) {
    $files = Get-SubtreeFiles $DirRecord
    $modified = ''; [long]$ticks = 0
    try { $time = [IO.Directory]::GetLastWriteTimeUtc($DirRecord.Path); $ticks = $time.Ticks; $modified = Format-FileTime $ticks } catch {}
    $lock = $null; $note = $null; $protected = $false
    if ($CheckInside) {
        $lock = Get-LockReason $DirRecord.Path $true
        if (-not $lock) { $lock = Get-SubtreeBlock $DirRecord }
        $protected = [bool](Get-SegmentReview $DirRecord.Path $true)
        $note = Get-ReviewReason $DirRecord.Path $true $files
    }
    # The game, program or project this folder is (or sits in), for the page's filter and badges.
    $unit = Get-OutermostUnit $DirRecord.Path
    return [pscustomobject]@{
        Unit = $(if ($unit) { $unit.Kind } else { '' }); UnitPath = $(if ($unit) { $unit.Path } else { '' })
        Path = $DirRecord.Path; Name = $DirRecord.Name; Location = [IO.Path]::GetDirectoryName($DirRecord.Path)
        Category = (Get-FolderCategory $unit $files); Size = $DirRecord.Size; FileCount = $DirRecord.Count; Modified = $modified; Ticks = $ticks
        Depth = Get-PathDepth $DirRecord.Path
        Delete = $false; Keep = $false; Tie = $false; Locked = [bool]$lock; LockReason = $lock; Note = $note; Protected = $protected; NamesDiffer = $false; FolderPct = $null
        FolderFiles = $DirRecord.Count; Tier = ''
        Volume = $DirRecord.Volume; Role = 'copy'; Score = (Get-PathScore $DirRecord.Path $true); Fp = $DirRecord.Fp
        # The folder not to move it is in or holds (keeper choice), from the list this scan started with.
        KeptIn = $(if ($script:ScanKeepFolders.Count) { Get-KeptInFolder $DirRecord.Path $true } else { '' })
        # The cloud provider whose sync root it is in or holds, or ''.
        Synced = (Get-SyncProvider $DirRecord.Path $true)
        Snapshot = $(if ($WithSnapshot) { New-Snapshot $DirRecord $files } else { $null })
    }
}

# The category of a row of folders: the first copy's, but Music when a copy is a music album or inside one, whichever copy
# is listed first (a copy with a generic name is no album, and its scans may weigh more than its songs): the covers of
# an album are never offered as pictures to compare.
function Get-RowCategory($Members) {
    if (Test-AlbumRow $Members) { return 'Music' }
    return $Members[0].Category
}

# Whether a copy in a row is a music album or inside one (Get-RowCategory).
function Test-AlbumRow($Members) {
    foreach ($member in $Members) { if ($member.Unit -eq 'Album') { return $true } }
    return $false
}

function New-DupGroup([string]$Kind, [string]$Relation, $Members) {
    return [pscustomobject]@{
        Id = ''; Kind = $Kind; Relation = $Relation; Created = [DateTime]::UtcNow.Ticks; Fingerprint = $null; Hash = $null
        Category = $(if ($Kind -eq 'files') { $Members[0].Category } else { Get-RowCategory $Members })
        Size = [long]0; FileCount = 0; Members = $Members; Pct = 100; PctB = 100; Full = $true
        Differing = @(); DifferingCount = 0; DifferingBytes = [long]0; Matches = $null
        OnlyInB = @(); OnlyInBCount = 0; OnlyInBBytes = [long]0; CountA = 0; MatchedCountA = 0; Tie = $false; Note = $null
        KeepReason = ''; Alias = $null; Badges = @(); Freed = [long]0; Parent = $null; ParentId = ''; ChildCount = 0
        # How many of the row's folders the scan did not read fully (HasDots) where the row's words would claim them
        # whole: the page, Visual compare and the scan report then say "as far as the scan read". Matching and ticking
        # do not look at it.
        NotFullyRead = 0
    }
}

# How far a copy is from the top of its drive: the parts of its path as the scan saw it (a copy on a drive letter made
# with subst counts from that letter, one on \\server\share\ three parts deeper than the same folders at a drive's top).
function Get-PathDepth($Path) {
    return $Path.Split('\').Length
}

# The order of the copies of a row, the copy kept first. The results (Set-GroupKeeper) and the list shown during step 4
# (Get-LiveDuplicates, Duplicates-Removal.ps1) both sort with these keys, highest guard first: $Guard (what keeps a copy
# first whatever its path), then the best-described path (Score), then $Zip when given (a zipped copy of a book over a
# plain one), then the closest to the top of its drive (Depth, Get-PathDepth), then the newest (Ticks), then with
# -ByLength the shortest path, then the path. The rows give Score, Depth, Ticks and Path.
function Get-KeeperSortKeys([scriptblock]$Guard, [scriptblock]$Zip, [switch]$ByLength) {
    $keys = New-Object 'System.Collections.Generic.List[object]'
    [void]$keys.Add(@{ Expression = $Guard; Descending = $true })
    [void]$keys.Add(@{ Expression = { [double]$_.Score }; Descending = $true })
    if ($Zip) { [void]$keys.Add(@{ Expression = $Zip; Descending = $true }) }
    [void]$keys.Add(@{ Expression = { [int]$_.Depth }; Descending = $false })
    [void]$keys.Add(@{ Expression = { [long]$_.Ticks }; Descending = $true })
    if ($ByLength) { [void]$keys.Add(@{ Expression = { $_.Path.Length }; Descending = $false }) }
    [void]$keys.Add(@{ Expression = { $_.Path }; Descending = $false })
    return , $keys.ToArray()
}

# The first folder name in $Path (its own name too, when it is a folder) that scores lower for a word for an old copy or
# a backup in it (OldCopyWords, Get-SegmentScore -Folder), or $null. A name that is generic as a whole ("old") is not one:
# it scored low before such words counted.
function Get-OldCopyFolderName([string]$Path, [bool]$IsFolder) {
    $parts = $Path.Split('\')
    $last = if ($IsFolder) { $parts.Length - 1 } else { $parts.Length - 2 }
    for ($i = 1; $i -le $last; $i++) {
        $name = $parts[$i].Trim()
        if ($script:CopyNameRegex.IsMatch($name)) { $name = $script:CopyNameRegex.Replace($name, '').Trim() }
        if ($name -and $script:OldCopyWordRegex.IsMatch($name) -and -not (Test-GenericFolderName $name)) { return $parts[$i] }
    }
    return $null
}

# Words for why the kept copy was chosen over the next best one. $IsFolder: the copies are folders.
function Get-KeepReason($Keeper, $Next, [bool]$Tie, [bool]$Book = $false, [bool]$IsFolder = $false) {
    if (-not $Next) { return 'the only copy left to keep' }
    $guard = { param($m) if ($m.Locked) { 3 } elseif ($m.KeptIn) { 2 } elseif ($m.Protected) { 1 } else { 0 } }
    $k = & $guard $Keeper; $n = & $guard $Next
    if ($k -gt $n) { return $(if ($k -eq 3) { "cannot be removed anyway: $($Keeper.LockReason)" } elseif ($k -eq 2) { "in a folder you keep in place ($($Keeper.KeptIn)); the other copy is not" } else { 'part of a project, game or program; the other copy is loose' }) }
    if ([double]$Keeper.Score -gt [double]$Next.Score) {
        $reason = "better described by its name or drive (score $($Keeper.Score) against $($Next.Score))"
        # The other copy's path says it is an old copy or a backup, and this one's does not: the words say which name.
        $oldName = Get-OldCopyFolderName ([string]$Next.Path) $IsFolder
        if ($oldName -and -not (Get-OldCopyFolderName ([string]$Keeper.Path) $IsFolder)) { $reason += "; the other copy's path holds '$oldName', a name for an old copy or a backup" }
        return $reason
    }
    # Copies of one book: a zip stays over a plain copy when the copies are otherwise equal.
    if ($Book -and $Keeper.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase) -and -not $Next.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { return 'the zipped copy: the same book, smaller, and the copies are otherwise equal' }
    $prefix = if ($Tie) { 'TIE: names score the same; ' } else { '' }
    # The same order as Set-GroupKeeper: closer to the top first, then newer.
    if ([int]$Keeper.Depth -lt [int]$Next.Depth) { return $prefix + 'closer to the top of its drive' }
    if ([long]$Keeper.Ticks -gt [long]$Next.Ticks) { return $prefix + 'newer copy' }
    return $prefix + 'shorter path'
}

# Picks the copy to keep and which copies to suggest for removal. Order (Get-KeeperSortKeys): a copy that cannot be
# removed anyway (locked) first, then a copy in a folder you keep in place (from the list the scan started with),
# then project, game or program internals (protected), then the best-described path and the preferred drive, then
# a zipped copy of a book, then the shallowest (closest to the top of its drive: the fewest parts in its path as the
# scan saw it), then the newest, then the shorter path.
# The suggestion looks at one row at a time (the group has two copies or more). What keeps a copy at removal is
# Get-KeptCopyPlan (Duplicates-Removal.ps1): the copy that stays is never one ticked or inside a folder taken in the same
# removal, and with no such copy left the row is left alone. When the best two are equally locked, kept and protected
# and score the same, the group is a TIE: either copy is fine. A copy in a folder you keep in place that is not the
# keeper is never ticked for you (tier R, see Complete-Group); nor is a copy next to another copy of the row in the same
# folder under another name (Beside, Get-BesideNames).
function Set-GroupKeeper($Group, [bool]$Suggest) {
    # Copies of one book, zipped or not: after the guards and the path score, a zip is kept over a plain file.
    $isBook = $Group.Relation -eq 'SAME_BOOK'
    $isZip = { param($m) $isBook -and $m.Path.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase) }
    foreach ($member in $Group.Members) { $member.Keep = $false; $member.Tie = $false; $member.Delete = $false }
    $Group.Tie = $false
    $guard = { if ($_.Locked) { 3 } elseif ($_.KeptIn) { 2 } elseif ($_.Protected) { 1 } else { 0 } }
    $ranked = @($Group.Members | Sort-Object (Get-KeeperSortKeys $guard { if (& $isZip $_) { 1 } else { 0 } } -ByLength))
    $keeper = $ranked[0]
    $keeper.Keep = $true
    $same = { param($a, $b) [bool]$a.Locked -eq [bool]$b.Locked -and [bool]$a.KeptIn -eq [bool]$b.KeptIn -and [bool]$a.Protected -eq [bool]$b.Protected -and [double]$a.Score -eq [double]$b.Score -and [bool](& $isZip $a) -eq [bool](& $isZip $b) }
    if ($ranked.Count -ge 2 -and (& $same $ranked[1] $keeper)) {
        $Group.Tie = $true
        foreach ($member in $ranked) { if (& $same $member $keeper) { $member.Tie = $true } }
    }
    $Group.KeepReason = Get-KeepReason $keeper $(if ($ranked.Count -ge 2) { $ranked[1] } else { $null }) $Group.Tie $isBook ($Group.Kind -ne 'files')
    # Copies side by side in one folder under other names, in a row of identical files or folders (not copies of one book:
    # the zip stays over its plain copy, side by side or not). Worked out again on every call, as the copies of a row of
    # folders can change between calls. A member gets the field only when it first needs it, so the data the page
    # reads grows by those copies only.
    $beside = if ($Group.Relation -eq 'IDENTICAL') { Get-BesideNames $ranked ($Group.Kind -ne 'files') } else { $null }
    if ($null -eq $beside) {
        # No copy next to another, as in most rows: only a field an earlier call set is cleared.
        foreach ($member in $ranked) { if ($member.Beside) { $member.Beside = $null } }
    } else {
        for ($i = 0; $i -lt $ranked.Count; $i++) {
            $value = if ($ranked[$i].Keep) { $null } else { $beside[$i] }
            $field = $ranked[$i].PSObject.Properties['Beside']
            if ($field) { $field.Value = $value }
            elseif ($value) { $ranked[$i].PSObject.Properties.Add([Management.Automation.PSNoteProperty]::new('Beside', $value)) }
        }
    }
    # A kept copy in a cloud provider's sync root: the other copies are never ticked for you (Complete-Group says why).
    if ($Suggest -and -not $keeper.Synced) { foreach ($member in $ranked) { if (-not $member.Keep -and -not $member.Locked -and -not $member.Note -and -not $member.KeptIn -and -not $member.Beside) { $member.Delete = $true } } }
    $Group.Members = @($ranked)
}

# Copies side by side: for each of $Copies (objects with Path and Score), the name of another copy in the same folder whose
# path scores the same, or $null; one item per copy, in their order. $null instead of the list when no copy is next to
# another. A program often keeps the same bytes under several names in one folder (save slots, numbered autosaves, files
# it looks for by name), and removing one of them breaks it, so such copies are never ticked for you. A copy whose own
# name is marked as a copy ("- Copy", "(2)", "Copy of") is not one: the mark says which to remove. One pass over the copies
# with a dictionary keyed by folder and score, so a folder with thousands of copies takes no longer per copy than one
# with two; and two copies in two folders, most rows, need no dictionary.
function Get-BesideNames($Copies, [bool]$IsFolder) {
    $list = @($Copies)
    if ($list.Count -lt 2) { return $null }
    if ($list.Count -eq 2) {
        $a = [string]$list[0].Path; $b = [string]$list[1].Path
        $cut = $a.LastIndexOf('\')
        if ($cut -ne $b.LastIndexOf('\') -or [double]$list[0].Score -ne [double]$list[1].Score -or [string]::Compare($a, 0, $b, 0, [Math]::Max(0, $cut), [StringComparison]::OrdinalIgnoreCase) -ne 0) { return $null }
    }
    $names = [object[]]::new($list.Count)
    $found = $false
    $keys = [string[]]::new($list.Count)
    # The first two copies of each folder and score: one of them is "another copy" of any copy with that key.
    $first = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::OrdinalIgnoreCase)
    $second = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $list.Count; $i++) {
        $path = [string]$list[$i].Path
        $cut = $path.LastIndexOf('\')
        $keys[$i] = ([double]$list[$i].Score).ToString([Globalization.CultureInfo]::InvariantCulture) + '|' + $(if ($cut -ge 0) { $path.Substring(0, $cut) } else { '' })
        if (-not $first.ContainsKey($keys[$i])) { $first[$keys[$i]] = $i }
        elseif (-not $second.ContainsKey($keys[$i])) { $second[$keys[$i]] = $i }
    }
    for ($i = 0; $i -lt $list.Count; $i++) {
        if (-not $second.ContainsKey($keys[$i])) { continue }
        $path = [string]$list[$i].Path
        $own = $path.Substring($path.LastIndexOf('\') + 1)
        # The name without its extension, as the score reads a file's name; a folder's whole name has none to lose.
        $plain = if ($IsFolder) { $own } else { [IO.Path]::GetFileNameWithoutExtension($own) }
        if ($script:CopyNameRegex.IsMatch($plain.Trim())) { continue }
        $other = if ($first[$keys[$i]] -eq $i) { $second[$keys[$i]] } else { $first[$keys[$i]] }
        $otherPath = [string]$list[$other].Path
        $names[$i] = $otherPath.Substring($otherPath.LastIndexOf('\') + 1)
        $found = $true
    }
    if (-not $found) { return $null }
    return ,$names
}

# The note on a copy next to another copy of its row in the same folder (Get-BesideNames, Complete-Group).
function Get-BesideNote([string]$Name, [bool]$IsFolder) {
    return "the same $(if ($IsFolder) { 'folder' } else { 'file' }) is in this folder as '$Name' too, and a program may need each by its name: review by hand, not ticked for you"
}

# Marks the folders of a group of matching folders for the steps that follow.
function Update-ClusterMarks($Group) {
    $keeperPrint = $null
    foreach ($member in $Group.Members) { if ($member.Keep) { $keeperPrint = $member.Fp } }
    foreach ($member in $Group.Members) {
        $member.NamesDiffer = [bool]($keeperPrint -and -not $member.Keep -and $member.Fp -ne $keeperPrint)
        $record = $script:Dirs[$member.Path]
        if (-not $record) { continue }
        $record.Mark = if ($member.Keep) { 3 } elseif ($member.Locked) { 0 } else { 1 }
    }
}

# Step 4: folder fingerprints (bottom-up). Fp keeps the names of the files and subfolders inside (never the
# folder's own name); Cp leaves every name out. Empty folders get a constant and are never compared.
function Get-FolderFingerprint($record, $hashCount) {
    Update-ProgramFacts $record
    [long]$size = 0; $count = 0; [long]$shared = 0; $complete = $true
    # Something below was not scanned (a name starting with a dot, a link that is not followed, an online-only item, a
    # name ending in a dot or a space or reserved by Windows for a device, a folder you excluded, a folder you chose to
    # scan on its own: then this one is not empty, even with nothing else in it).
    $hasDots = [bool]$record.Dots -or [bool]$record.Links -or [bool]$record.Online -or [bool]$record.Trimmed -or [bool]$record.Excluded -or $script:NestedParents.Contains([string]$record.Path)
    $named = New-Object 'System.Collections.Generic.List[string]'
    $content = New-Object 'System.Collections.Generic.List[string]'
    foreach ($file in $record.Files) {
        $size += $file.Size; $count++
        $hash = if ($file.Size -eq 0) { $script:EmptyHash } else { $file.Hash }
        if (-not $hash) { $complete = $false; continue }
        if ($file.Size -gt 0 -and $hashCount[$hash] -ge 2) { $shared += $file.Size }
        [void]$named.Add('F|' + $file.Name.ToLowerInvariant() + '|' + $hash)
        [void]$content.Add('F|' + $hash)
    }
    foreach ($subPath in $record.Subdirs) {
        $sub = $script:Dirs[$subPath]
        if ($sub.HasDots) { $hasDots = $true }
        if ($sub.Count -eq 0) { [void]$named.Add('D|' + $sub.Name.ToLowerInvariant() + '|' + $script:EmptyFolderPrint); continue }
        $size += $sub.Size; $count += $sub.Count; $shared += $sub.SharedBytes
        if (-not $sub.Fp -or -not $sub.Cp) { $complete = $false; continue }
        [void]$named.Add('D|' + $sub.Name.ToLowerInvariant() + '|' + $sub.Fp)
        [void]$content.Add('D|' + $sub.Cp)
    }
    $record.Size = $size; $record.Count = $count; $record.SharedBytes = $shared; $record.HasDots = $hasDots
    $record.Fp = $null; $record.Cp = $null
    if ($count -eq 0) { $record.Fp = $script:EmptyFolderPrint; $record.Cp = $script:EmptyFolderPrint; return }
    if ($complete) {
        $named.Sort([StringComparer]::Ordinal)
        $content.Sort([StringComparer]::Ordinal)
        $record.Fp = Get-TextHash ($named -join "`n")
        $record.Cp = Get-TextHash ($content -join "`n")
    }
}

# A folder may be reported as sitting inside another only if it is not already part of a reported match,
# does not keep another match's files, and is not inside a folder that does.
function Test-InnerAllowed($Record, $Fold) {
    if ($Record.Mark -ne 0) { return $false }
    if ((Test-UnderSet $Record.Path $Fold.Covered) -or (Test-UnderSet $Record.Path $Fold.ContainCovered) -or (Test-UnderSet $Record.Path $Fold.MatchedB)) { return $false }
    $parentPath = $Record.Parent
    while ($parentPath) {
        $parent = $script:Dirs[$parentPath]
        if (-not $parent) { break }
        if ($parent.Mark -eq 2) { return $false }
        $parentPath = $parent.Parent
    }
    return $true
}

# Coverage both ways between folder A (all its files) and folder B (the files of B that stay).
function Measure-FolderPair($A, $AFiles, $B) {
    $bInfo = @{ HoldsKeeper = $null }
    $bFiles = Get-KeptSubtreeFiles $B $bInfo
    $aByHash = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    foreach ($file in $AFiles) { if ($file.Size -gt 0 -and $file.Hash -and -not $aByHash.ContainsKey($file.Hash)) { $aByHash[$file.Hash] = $file } }
    $bByHash = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    foreach ($file in $bFiles) { if ($file.Size -gt 0 -and $file.Hash -and -not $bByHash.ContainsKey($file.Hash)) { $bByHash[$file.Hash] = $file } }
    $shownA = [int]$Settings.MaxDifferingFilesShown; $shownB = [int]$Settings.MaxOnlyInOtherShown
    $r = @{
        Differing = New-Object 'System.Collections.Generic.List[object]'; DifferingCount = 0; DifferingBytes = [long]0
        Matches = New-Object 'System.Collections.Generic.List[object]'; CountA = 0; SizeA = [long]0
        OnlyInB = New-Object 'System.Collections.Generic.List[object]'; OnlyInBCount = 0; OnlyInBBytes = [long]0
        BMatches = New-Object 'System.Collections.Generic.List[object]'; CountB = 0; SizeB = [long]0; CoveredB = [long]0
        BHoldsKeeper = $bInfo.HoldsKeeper
    }
    $aCut = $A.Path.Length + 1; $bCut = $B.Path.Length + 1
    foreach ($file in $AFiles) {
        if ($file.Size -le 0) { continue }
        $r.CountA++; $r.SizeA += $file.Size
        $match = $null
        if ($file.Hash) { $match = $bByHash[$file.Hash] }
        if ($match) { [void]$r.Matches.Add([pscustomobject]@{ Path = $match.Path; Size = $match.Size; Ticks = $match.Ticks; Hash = $match.Hash }) }
        else {
            $r.DifferingCount++; $r.DifferingBytes += $file.Size
            if ($r.Differing.Count -lt $shownA) { [void]$r.Differing.Add([pscustomobject]@{ Path = $file.Path.Substring($aCut); Size = $file.Size }) }
        }
    }
    foreach ($file in $bFiles) {
        if ($file.Size -le 0) { continue }
        $r.CountB++; $r.SizeB += $file.Size
        $match = $null
        if ($file.Hash) { $match = $aByHash[$file.Hash] }
        if ($match) { $r.CoveredB += $file.Size; [void]$r.BMatches.Add([pscustomobject]@{ Path = $match.Path; Size = $match.Size; Ticks = $match.Ticks; Hash = $match.Hash }) }
        else {
            $r.OnlyInBCount++; $r.OnlyInBBytes += $file.Size
            if ($r.OnlyInB.Count -lt $shownB) { [void]$r.OnlyInB.Add([pscustomobject]@{ Path = $file.Path.Substring($bCut); Size = $file.Size }) }
        }
    }
    return $r
}

# Where a folder stands for the file groups: 'x' = inside a folder suggested for removal or reported as
# sitting inside another (its files go with it), a folder path = inside a matched folder that stays (its
# files are locked), '' = neither.
function Get-DirState([string]$DirPath, $Fold) {
    $state = $null
    if ($Fold.DirState.TryGetValue($DirPath, [ref]$state)) { return $state }
    $result = ''
    $record = $script:Dirs[$DirPath]
    if ($record) {
        $parentState = if ($record.Parent) { Get-DirState $record.Parent $Fold } else { '' }
        if ($parentState -eq 'x' -or $Fold.FileExclude.Contains($DirPath)) { $result = 'x' }
        elseif ($Fold.FileKeep.Contains($DirPath)) { $result = $DirPath }
        else { $result = $parentState }
    }
    $Fold.DirState[$DirPath] = $result
    return $result
}

# One copy in a group of identical files. FolderPct and FolderFiles describe the folder it sits in
# ("1 of N files in <folder>, folder X% duplicated"). Modified, here and for folders, is "yyyy-MM-dd HH:mm" in the
# Gregorian calendar with a colon, whatever this PC's calendar and time separator: the pages and the CSV show it as it
# is, and the pages sort it as text.
function New-FileMember($File, [string]$Lock) {
    $dirRecord = $script:Dirs[$File.Dir]
    $unit = Get-OutermostUnit $File.Dir
    return [pscustomobject]@{
        Unit = $(if ($unit) { $unit.Kind } else { '' }); UnitPath = $(if ($unit) { $unit.Path } else { '' })
        Path = $File.Path; Name = $File.Name; Location = $File.Dir; Category = $File.Category; Size = $File.Size; FileCount = 1
        Modified = (Format-FileTime $File.Ticks); Ticks = $File.Ticks; Depth = (Get-PathDepth $File.Path)
        Delete = $false; Keep = $false; Tie = $false; Locked = [bool]$Lock; LockReason = $(if ($Lock) { $Lock } else { $null })
        Note = (Get-ReviewReason $File.Path $false $null); Protected = [bool](Get-SegmentReview $File.Path $false); NamesDiffer = $false
        FolderPct = $(if ($dirRecord -and $dirRecord.Size -gt 0) { [int][Math]::Floor(100 * [double]$dirRecord.SharedBytes / [double]$dirRecord.Size) } else { $null })
        FolderFiles = $(if ($dirRecord) { $dirRecord.Count } else { $null }); Tier = ''
        Volume = $(if ($dirRecord) { $dirRecord.Volume } else { Get-VolumeId $File.Path }); Role = 'copy'; Score = (Get-PathScore $File.Path $false); Snapshot = $null; Fp = $null
        KeptIn = $(if ($script:ScanKeepFolders.Count) { Get-KeptInFolder $File.Path $false } else { '' })
        Synced = (Get-SyncProvider $File.Path $false)
    }
}

# The overlap row (if any) whose inner folder holds $DirPath.
function Get-OverlapOwner([string]$DirPath, $Fold) {
    $owner = $null
    if ($Fold.OverlapOwner.TryGetValue($DirPath, [ref]$owner)) { return $owner }
    $owner = $null
    if ($Fold.OverlapByA.ContainsKey($DirPath)) { $owner = $Fold.OverlapByA[$DirPath] }
    else { $record = $script:Dirs[$DirPath]; if ($record -and $record.Parent) { $owner = Get-OverlapOwner $record.Parent $Fold } }
    $Fold.OverlapOwner[$DirPath] = $owner
    return $owner
}

# The scanned files directly in a folder (files directly in a scanned drive or folder have no folder record).
function Get-DirectFiles([string]$DirPath, $Fold) {
    $record = $script:Dirs[$DirPath]
    if ($record) { return ,$record.Files }
    if (-not $Fold.LooseFiles) {
        $Fold.LooseFiles = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($file in $script:Files) {
            if ($script:Dirs.ContainsKey($file.Dir)) { continue }
            $list = $null
            if (-not $Fold.LooseFiles.TryGetValue($file.Dir, [ref]$list)) { $list = New-Object 'System.Collections.Generic.List[object]'; $Fold.LooseFiles[$file.Dir] = $list }
            [void]$list.Add($file)
        }
    }
    $list = $null
    if ($Fold.LooseFiles.TryGetValue($DirPath, [ref]$list)) { return ,$list }
    return ,(New-Object 'System.Collections.Generic.List[object]')
}

# A pair of folders that share duplicate files, measured on the files directly in each folder: coverage
# both ways and the files only in one of them. Folders are never removed from here; the duplicate files
# are listed under the pair. A is the folder more of which is in the other.
function New-PairGroup([string]$DirA, [string]$DirB, $Fold) {
    $measure = {
        param($Files, $OtherFiles)
        $other = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($file in $OtherFiles) { if ($file.Size -gt 0 -and $file.Hash) { [void]$other.Add($file.Hash) } }
        $r = @{ Count = 0; Bytes = [long]0; Matched = 0; MatchedBytes = [long]0; Only = (New-Object 'System.Collections.Generic.List[object]'); OnlyCount = 0; OnlyBytes = [long]0 }
        foreach ($file in $Files) {
            if ($file.Size -le 0) { continue }
            $r.Count++; $r.Bytes += $file.Size
            if ($file.Hash -and $other.Contains($file.Hash)) { $r.Matched++; $r.MatchedBytes += $file.Size }
            else { $r.OnlyCount++; $r.OnlyBytes += $file.Size; if ($r.Only.Count -lt [int]$Settings.MaxDifferingFilesShown) { [void]$r.Only.Add([pscustomobject]@{ Path = $file.Name; Size = $file.Size }) } }
        }
        $r.Pct = if ($r.Bytes -gt 0) { [int][Math]::Floor(100 * [double]$r.MatchedBytes / [double]$r.Bytes) } else { 0 }
        if ($r.OnlyCount -eq 0 -and $r.Count -gt 0) { $r.Pct = 100 } elseif ($r.Pct -ge 100) { $r.Pct = 99 }
        return $r
    }
    $filesA = Get-DirectFiles $DirA $Fold; $filesB = Get-DirectFiles $DirB $Fold
    $a = & $measure $filesA $filesB; $b = & $measure $filesB $filesA
    if ($b.Pct -gt $a.Pct) { $swap = $DirA; $DirA = $DirB; $DirB = $swap; $swap = $a; $a = $b; $b = $swap; $swap = $filesA; $filesA = $filesB; $filesB = $swap }
    # Folders with subfolders match only in part (a full match would be a folder row of its own).
    $recordA = $script:Dirs[$DirA]; $recordB = $script:Dirs[$DirB]
    $flat = $recordA -and $recordB -and $recordA.Subdirs.Count -eq 0 -and $recordB.Subdirs.Count -eq 0
    $relation = if (-not $flat) { 'OVERLAP' } elseif ($a.OnlyCount -eq 0 -and $b.OnlyCount -eq 0) { 'SAME_FILES' } elseif ($a.OnlyCount -eq 0) { 'INSIDE' } else { 'OVERLAP' }
    $folderMember = {
        param([string]$Path, $Files, $Measured, [string]$Role)
        $record = $script:Dirs[$Path]
        $modified = ''; [long]$ticks = 0
        try { $time = [IO.Directory]::GetLastWriteTimeUtc($Path); $ticks = $time.Ticks; $modified = Format-FileTime $ticks } catch {}
        $name = [IO.Path]::GetFileName($Path.TrimEnd('\')); if (-not $name) { $name = $Path }
        $unit = Get-OutermostUnit $Path
        [pscustomobject]@{
            Unit = $(if ($unit) { $unit.Kind } else { '' }); UnitPath = $(if ($unit) { $unit.Path } else { '' })
            Path = $Path; Name = $name; Location = [IO.Path]::GetDirectoryName($Path.TrimEnd('\')); Category = (Get-FolderCategory $unit $Files); Size = $Measured.Bytes; FileCount = $Measured.Count
            Modified = $modified; Ticks = $ticks; Depth = (Get-PathDepth $Path)
            Delete = $false; Keep = $false; Tie = $false; Locked = $true; LockReason = 'shown so you can see where the duplicates are: folders are not removed from here; tick the duplicate files under it'
            Note = $null; Protected = $false; NamesDiffer = $false
            FolderPct = $(if ($record -and $record.Size -gt 0) { [int][Math]::Floor(100 * [double]$record.SharedBytes / [double]$record.Size) } else { $null })
            FolderFiles = $(if ($record) { $record.Count } else { $Measured.Count }); Tier = ''
            Volume = $(if ($record) { $record.Volume } else { Get-VolumeId $Path }); Role = $Role; Score = 0; Snapshot = $null; Fp = $null
            KeptIn = $(if ($script:ScanKeepFolders.Count) { Get-KeptInFolder $Path $true } else { '' })
            Synced = (Get-SyncProvider $Path $true)
        }
    }
    $group = New-DupGroup 'pair' $relation @((& $folderMember $DirA $filesA $a 'pairA'), (& $folderMember $DirB $filesB $b 'pairB'))
    $group.Size = [long]0; $group.Full = $false
    $group.Pct = $a.Pct; $group.PctB = $b.Pct; $group.CountA = $a.Count; $group.MatchedCountA = $a.Matched
    $group.Differing = @($a.Only.ToArray()); $group.DifferingCount = $a.OnlyCount; $group.DifferingBytes = $a.OnlyBytes
    $group.OnlyInB = @($b.Only.ToArray()); $group.OnlyInBCount = $b.OnlyCount; $group.OnlyInBBytes = $b.OnlyBytes
    $group.KeepReason = 'folders stay; the keeper is chosen for each duplicate file under it'
    $group.Note = 'Coverage counts the files directly in each folder.'
    return $group
}

# A folder counts as a duplicate only when 100% of its content is the same as, or inside, the other folder.
# A folder that only partly matches (an overlap) is never removed as a folder: its duplicate files are listed
# under its row, and those can be removed one by one.
$script:OverlapKeepReason = 'only part of this folder is in the other one, so neither folder is removed; its duplicate files are listed under it'
function Get-PartialFolderReason([int]$Missing, [int]$Total) {
    $part = if ($Missing -gt 0 -and $Total -gt 0) { "$Missing of its $Total files are not in the other folder" } else { 'not all of its content is in the other folder' }
    return "not a duplicate folder: $part. A folder counts as a duplicate only when 100% of its content is the same as, or inside, the other folder; tick the duplicate files under this row instead"
}

# Last checks of a group, and what the page shows about it: every copy must be a separate item on disk
# (otherwise ALIAS, blocked), the kept copy must open, and each removable copy gets its tier:
# A = sure, B = a tie (either copy is fine), R = review by hand (never ticked for you).
function Complete-Group($Group) {
    $isFolder = $Group.Kind -ne 'files'
    if ($Group.Kind -ne 'pair') {
        $alias = Get-AliasReason @($Group.Members | ForEach-Object { $_.Path })
        if ($alias) {
            $Group.Alias = $alias
            foreach ($member in $Group.Members) { $member.Delete = $false; if ($member.Role -ne 'container') { $member.Locked = $true; $member.LockReason = $alias } }
        } else {
            $keeper = @($Group.Members | Where-Object { $_.Keep })[0]
            if ($keeper -and -not (Test-Readable $keeper.Path $isFolder)) {
                $Group.Note = 'The copy to keep could not be opened just now, so nothing is suggested.'
                foreach ($member in $Group.Members) { $member.Delete = $false }
            }
        }
        # The kept copy is in a cloud provider's sync root, or holds one: the other copies can be ticked by hand, never for
        # you, and each says why under its name.
        $keeper = @($Group.Members | Where-Object { $_.Keep })[0]
        if ($keeper -and $keeper.Synced -and -not $Group.Alias) {
            $syncNote = Get-SyncedKeeperNote ([string]$keeper.Synced) (-not (Get-SyncRootOf ([string]$keeper.Path)))
            foreach ($member in $Group.Members) {
                if ($member.Keep -or $member.Locked -or $member.Role -in @('container', 'pairA', 'pairB')) { continue }
                $member.Delete = $false
                $member.Note = if ($member.Note) { $member.Note + '; ' + $syncNote } else { $syncNote }
            }
        }
        # A copy next to another copy of the row in the same folder under another name (Set-GroupKeeper did not tick it):
        # it says so under its name, and is reviewed by hand.
        if (-not $Group.Alias) {
            foreach ($member in $Group.Members) {
                if ($member.Keep -or $member.Locked -or -not $member.Beside) { continue }
                $besideNote = Get-BesideNote ([string]$member.Beside) $isFolder
                $member.Note = if ($member.Note) { $member.Note + '; ' + $besideNote } else { $besideNote }
            }
        }
    }
    $review = $Group.Relation -in @('OVERLAP', 'SAME_CONTENT') -or [bool]($Group.Note -and $Group.Kind -ne 'pair')
    $selectable = 0
    foreach ($member in $Group.Members) {
        if ($member.Locked -or $member.Role -in @('container', 'pairA', 'pairB') -or $Group.Alias) { $member.Tier = ''; continue }
        $selectable++
        # A copy in a folder you keep in place is listed and can be ticked by hand, never for you.
        $member.Tier = if ($review -or $member.Note -or $member.KeptIn) { 'R' } elseif ($Group.Tie) { 'B' } else { 'A' }
    }
    $badges = New-Object 'System.Collections.Generic.List[string]'
    [void]$badges.Add($(switch ($Group.Relation) { 'SAME_CONTENT' { 'SAME CONTENT' } 'INSIDE' { 'A INSIDE B' } 'SAME_FILES' { 'SAME FILES' } 'OVERLAP' { 'OVERLAP' } 'SAME_BOOK' { 'SAME BOOK' } default { 'IDENTICAL' } }))
    if ($Group.Relation -eq 'SAME_BOOK') { [void]$badges.Add('ZIPPED') }
    if ($Group.Tie) { [void]$badges.Add('TIE') }
    if ($review -or @($Group.Members | Where-Object { $_.Note }).Count -or ($Group.Kind -ne 'pair' -and $selectable -eq 0)) { [void]$badges.Add('REVIEW') }
    if ($Group.Alias) { [void]$badges.Add('ALIAS') }
    $Group.Badges = @($badges.ToArray())
    [long]$freed = 0
    foreach ($member in $Group.Members) { if ($member.Delete) { $freed += $(if ($Group.Kind -eq 'contained') { [long]$Group.Size - [long]$Group.DifferingBytes } else { [long]$member.Size }) } }
    $Group.Freed = $freed
}

# The files of one group key in step 4: the copies of the same bytes, and the copies of the same book.
function Get-FileGroupSource($Fold, $Job, [string]$Key) {
    $own = $Fold.Index[$Key]
    $extra = if ($Job.ZipIdent) { $Job.ZipIdent[$Key] } else { $null }
    if (-not $extra) { return $own }
    $merged = New-Object 'System.Collections.Generic.List[object]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($list in @($own, $extra)) { foreach ($file in $list) { if ($file -and $seen.Add([string]$file.Path)) { [void]$merged.Add($file) } } }
    return $merged
}

# Step 4, stage 'fingerprint' (Invoke-FolderStep): fingerprints every folder, deepest first.
function Step-FolderFingerprint($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $hashCount = $job.HashCount
    $ignoreCase = [StringComparer]::OrdinalIgnoreCase
    while ($f.I -lt $f.Order.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $record = $f.Order[$f.I]; $f.I++
        if (($f.I % 500) -eq 0) { $job.CurrentPath = $record.Path }
        Get-FolderFingerprint $record $hashCount
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $f.Order.Count) { return }
    # The chosen folders themselves, now that everything below them is counted.
    foreach ($rootRecord in $script:RootRecs.Values) { Update-ProgramFacts $rootRecord }
    # What a lock or a unit answer was worked out while the program facts were still being counted is wrong:
    # start the answers again now that every folder has its facts.
    $script:UnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
    $script:OuterUnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
    $script:AncestorCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)

    # Empty folders: nothing inside at all (not even names starting with a dot). Reported separately,
    # never as duplicates. Only the outermost one of a chain. Not on a boot or recovery partition, where
    # nothing is removed, not inside a game, program, project or other unit, and not inside a folder you excluded or
    # one that holds it, where a game may not be recognised.
    $emptyInUnits = 0; $emptyNearExcluded = 0
    $empty = foreach ($record in $script:Dirs.Values) {
        if ($record.Count -ne 0 -or $record.HasDots) { continue }
        if (Get-BootPartitionOf $record.Path) { continue }
        if ($record.Parent) { $parentRecord = $script:Dirs[$record.Parent]; if ($parentRecord -and $parentRecord.Count -eq 0 -and -not $parentRecord.HasDots) { continue } }
        if ((Get-EnclosingUnit $record.Path $false) -or (Test-InsideLockRoot $record.Path)) { $emptyInUnits++; continue }
        if (Get-ExcludedNearReason $record.Path) { $emptyNearExcluded++; continue }
        [pscustomobject]@{ Path = $record.Path; Name = $record.Name; Location = [IO.Path]::GetDirectoryName($record.Path) }
    }
    $script:EmptyFolders = @($empty | Sort-Object Path)
    if ($emptyInUnits) { Write-Log "Empty folders inside games, programs and other units are not listed: $emptyInUnits." }
    if ($emptyNearExcluded) { Write-Log "Empty folders inside a folder you excluded from the scan, or inside one that holds it, are not listed: $emptyNearExcluded." }

    # Matching folders, whatever their own names or drives: the same files (and, unless renamed content
    # is matched too, the same names inside). Biggest first; with equal sizes the outer folder first.
    $byKey = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    $withName = $Settings.FolderNameMode -eq 'match_folder_name'
    foreach ($record in $script:Dirs.Values) {
        if (-not $record.Cp -or $record.Size -le 0 -or $record.Count -lt $Settings.MinFolderFiles) { continue }
        $key = if ($Settings.MatchRenamedContent) { $record.Cp } else { $record.Fp }
        if ($withName) { $key = $key + '|' + $record.Name.ToLowerInvariant() }
        $list = $byKey[$key]
        if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $byKey[$key] = $list }
        [void]$list.Add($record)
    }
    $f.Clusters = @($byKey.Values | Where-Object { $_.Count -ge 2 } | Sort-Object @{ Expression = { $_[0].Size }; Descending = $true }, @{ Expression = { $_[0].Depth }; Descending = $false })
    # Every folder of those matches, the ones inside them too: what is inside one is never listed on its own in
    # "Duplicates found so far", which opens only after this (Get-LiveGroupList), since the final list compares
    # such folders as whole folders. All of them, not only those the rows will list (Covered): a folder with
    # identical twins can also sit inside a folder matched later (an "inside" row). The final list (FileExclude)
    # can still list a few of their files, next to a copy outside, when no row takes their folder: those wait
    # for the end.
    $f.TwinDirs = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
    foreach ($list in $f.Clusters) { foreach ($record in $list) { [void]$f.TwinDirs.Add($record.Path) } }
    $f.Order = $null
    $f.Stage = 'zips'; $f.I = 0
    $job.FoldStage = 'Looking inside zips'; $job.FoldDone = 0; $job.FoldTotal = 0
}

# Step 4, stage 'zips' (Invoke-FolderStep): looks inside the zips.
function Step-FolderZips($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    if (-not $job.ZipPass) { Start-ZipLookPass }
    if (-not (Invoke-ZipLookStep $Watch $Milliseconds)) { return }
    $job.ZipPass = $null
    $f.Stage = 'clusters'; $f.I = 0
    $job.FoldStage = 'Grouping matching folders'; $job.FoldDone = 0; $job.FoldTotal = $f.Clusters.Count
}

# Step 4, stage 'clusters' (Invoke-FolderStep): groups matching folders.
function Step-FolderClusters($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    while ($f.I -lt $f.Clusters.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $list = $f.Clusters[$f.I]; $f.I++
        # Nothing inside a folder already reported is listed again.
        $members = @($list | Where-Object { $_.Cp -and -not (Test-UnderSet $_.Path $f.Covered) })
        $members = @($members | Where-Object { $candidate = $_; -not @($members | Where-Object { $_ -ne $candidate -and $candidate.Path.StartsWith($_.Path + '\', [StringComparison]::OrdinalIgnoreCase) }).Count })
        if ($members.Count -lt 2) { continue }
        $job.CurrentPath = $members[0].Path
        foreach ($member in $members) { [void]$f.Covered.Add($member.Path) }
        $memberObjects = @($members | ForEach-Object { New-FolderMember $_ $true $true })
        $sameNames = @($members | Where-Object { $_.Fp -ne $members[0].Fp }).Count -eq 0
        $group = New-DupGroup 'folders' $(if ($sameNames) { 'IDENTICAL' } else { 'SAME_CONTENT' }) $memberObjects
        $group.Fingerprint = $members[0].Cp; $group.Size = $members[0].Size; $group.FileCount = $members[0].Count
        $group.NotFullyRead = @($members | Where-Object { $_.HasDots }).Count
        # Same content under different names inside: shown, never ticked for you.
        Set-GroupKeeper $group $sameNames
        Update-ClusterMarks $group
        # When every copy is locked (never removed, or inside a project or other unit) nothing can be done
        # here: it is not listed, but what is inside is still covered by it. Copies that all sit inside
        # one unit (a game's language packs, the covers of a music album's discs) are counted apart. Copies all in cloud sync
        # roots (OneDrive and the like) are listed: the line under the row says where to delete the extra ones.
        if (@($memberObjects | Where-Object { -not $_.Locked }).Count) { [void]$f.Groups.Add($group) }
        elseif (Test-SameUnit @($members | ForEach-Object { $_.Path })) { $f.SameUnit++ }
        elseif (Test-AllInSyncRoots $memberObjects) { [void]$f.Groups.Add($group) }
        else { $f.LockedOnly++ }
        [void]$f.ClusterGroups.Add($group)
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $f.Clusters.Count) { return }
    $f.Clusters = $null
    $f.Stage = 'index'; $f.I = 0
    $job.FoldStage = 'Indexing duplicate files'; $job.FoldDone = 0; $job.FoldTotal = $script:Files.Count
}

# Step 4, stage 'index' (Invoke-FolderStep): indexes the duplicate files.
function Step-FolderIndex($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $hashCount = $job.HashCount
    $threshold = [double]$Settings.MostlyDuplicatePercent / 100
    $files = $script:Files
    while ($f.I -lt $files.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $file = $files[$f.I]; $f.I++
        if ($file.Size -le 0 -or -not $file.Hash -or $hashCount[$file.Hash] -lt 2) { continue }
        $list = $f.Index[$file.Hash]
        if ($null -eq $list) { $list = New-Object 'System.Collections.Generic.List[object]'; $f.Index[$file.Hash] = $list }
        [void]$list.Add($file)
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $files.Count) { return }
    # Folders that sit inside others: most (or all) of a folder's bytes also exist inside one other folder.
    # Biggest first, and with equal sizes the outer folder first, so a parent is reported before what is in it.
    $f.Candidates = @($script:Dirs.Values | Where-Object { $_.Count -ge $Settings.MinFolderFiles -and $_.Size -gt 0 -and $_.SharedBytes -ge ($threshold * $_.Size) } | Sort-Object @{ Expression = { $_.Size }; Descending = $true }, @{ Expression = { $_.Depth }; Descending = $false })
    $f.Stage = 'contained'; $f.I = 0
    $job.FoldStage = 'Looking for folders that sit inside others'; $job.FoldDone = 0; $job.FoldTotal = $f.Candidates.Count
}

# Step 4, stage 'contained' (Invoke-FolderStep): looks for folders that sit inside others.
function Step-FolderContained($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $threshold = [double]$Settings.MostlyDuplicatePercent / 100
    $ignoreCase = [StringComparer]::OrdinalIgnoreCase
    $index = $f.Index
    while ($f.I -lt $f.Candidates.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $inner = $f.Candidates[$f.I]; $f.I++
        if (-not (Test-InnerAllowed $inner $f)) { continue }
        $job.CurrentPath = $inner.Path
        $innerPrefix = $inner.Path + '\'
        $innerInfo = @{ HoldsKeeper = $null }
        $innerFiles = Get-SubtreeFiles $inner $innerInfo
        # Removing it would take away files that another match keeps.
        if ($innerInfo.HoldsKeeper) { continue }
        $overlap = New-Object 'System.Collections.Generic.Dictionary[string,long]' ($ignoreCase)
        $chain = New-Object 'System.Collections.Generic.List[string]'
        foreach ($file in $innerFiles) {
            if ($file.Size -le 0 -or -not $file.Hash) { continue }
            $copies = $index[$file.Hash]
            if ($null -eq $copies) { continue }
            $seen = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            foreach ($copy in $copies) {
                if ($copy.Dir.Equals($inner.Path, [StringComparison]::OrdinalIgnoreCase) -or $copy.Dir.StartsWith($innerPrefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
                # A copy inside a folder that is itself suggested for removal does not count.
                $chain.Clear(); $blocked = $false
                $current = $copy.Dir
                while ($current) {
                    $record = $script:Dirs[$current]
                    if (-not $record) { break }
                    if ($inner.Path.StartsWith($current + '\', [StringComparison]::OrdinalIgnoreCase)) { break }
                    if ($record.Mark -eq 1) { $blocked = $true; break }
                    [void]$chain.Add($current)
                    $current = $record.Parent
                }
                if ($blocked) { continue }
                foreach ($dirPath in $chain) {
                    if ($seen.Add($dirPath)) {
                        $value = 0L
                        [void]$overlap.TryGetValue($dirPath, [ref]$value)
                        $overlap[$dirPath] = $value + $file.Size
                    }
                }
            }
        }
        $best = $null; [double]$bestPct = 0
        # Folders inside the same game, program or project as this one are not compared with it.
        $innerUnit = Get-OutermostUnit $inner.Path
        $sameUnitSkipped = $false
        foreach ($entry in $overlap.GetEnumerator()) {
            $outer = $script:Dirs[$entry.Key]
            # Never compared again: what sits inside a matched folder, and a folder already reported as inside another.
            if ($outer.Parent -and ((Test-UnderSet $outer.Parent $f.Covered) -or (Test-UnderSet $outer.Parent $f.MatchedB))) { continue }
            if (Test-UnderSet $outer.Path $f.ContainCovered) { continue }
            $pct = [Math]::Min([double]1.0, $entry.Value / [double]$inner.Size)
            if ($innerUnit -and (Test-Under $outer.Path $innerUnit.Path)) { if ($pct -ge $threshold) { $sameUnitSkipped = $true }; continue }
            if ($pct -gt $bestPct -or ($pct -eq $bestPct -and $best -and $outer.Size -lt $best.Size)) { $best = $outer; $bestPct = $pct }
        }
        if (-not $best -or $bestPct -lt $threshold) { if ($sameUnitSkipped) { $f.SameUnit++ }; continue }
        # A folder inside a game, program or project that sits inside a loose folder says nothing to do:
        # nothing in a unit is removed on its own, and the loose folder stays. A match between two different
        # units stays listed, in its own section.
        if ((Get-EnclosingUnit $inner.Path $false) -and -not (Get-OutermostUnit $best.Path)) { $f.LockedOnly++; continue }
        $pairKey = @($inner.Path, $best.Path) | Sort-Object
        if (-not $f.ReportedPairs.Add($pairKey -join '|')) { continue }

        $pair = Measure-FolderPair $inner $innerFiles $best
        $fullA = $pair.DifferingCount -eq 0
        $fullB = $pair.OnlyInBCount -eq 0
        $swapped = $false
        if ($fullA) { $relation = if ($fullB) { 'SAME_FILES' } else { 'INSIDE' } }
        elseif ($fullB -and $best.Count -ge $Settings.MinFolderFiles -and -not $pair.BHoldsKeeper -and (Test-InnerAllowed $best $f) -and -not ((Get-EnclosingUnit $best.Path $false) -and -not (Get-OutermostUnit $inner.Path))) {
            # The other folder sits entirely inside this one: report it that way round.
            $relation = 'INSIDE'; $swapped = $true
        } else {
            $pctA = [int][Math]::Floor(100 * ($pair.SizeA - $pair.DifferingBytes) / [Math]::Max([double]1, [double]$pair.SizeA))
            if ($pctA -lt $Settings.MostlyDuplicatePercent) { continue }
            $relation = 'OVERLAP'
        }
        if ($swapped) {
            $A = $best; $B = $inner
            $differing = $pair.OnlyInB; $differingCount = $pair.OnlyInBCount; $differingBytes = $pair.OnlyInBBytes; $matchList = $pair.BMatches
            $onlyOther = $pair.Differing; $onlyOtherCount = $pair.DifferingCount; $onlyOtherBytes = $pair.DifferingBytes
            $countA = $pair.CountB; $matchedA = $pair.BMatches.Count
            $pctA = 100
            $pctB = [int][Math]::Floor(100 * ($pair.SizeA - $pair.DifferingBytes) / [Math]::Max([double]1, [double]$pair.SizeA))
        } else {
            $A = $inner; $B = $best
            $differing = $pair.Differing; $differingCount = $pair.DifferingCount; $differingBytes = $pair.DifferingBytes; $matchList = $pair.Matches
            $onlyOther = $pair.OnlyInB; $onlyOtherCount = $pair.OnlyInBCount; $onlyOtherBytes = $pair.OnlyInBBytes
            $countA = $pair.CountA; $matchedA = $pair.Matches.Count
            $pctA = if ($fullA) { 100 } else { [int][Math]::Floor(100 * ($pair.SizeA - $pair.DifferingBytes) / [Math]::Max([double]1, [double]$pair.SizeA)) }
            $pctB = if ($pair.SizeB -gt 0) { [int][Math]::Floor(100 * $pair.CoveredB / [double]$pair.SizeB) } else { 0 }
        }
        $deletable = $relation -ne 'OVERLAP'
        $innerMember = New-FolderMember $A $true $true
        $innerMember.Role = 'inside'
        # Partly shared: shown, never removable as a folder, whatever MostlyDuplicatePercent says.
        if (-not $deletable -and -not $innerMember.Locked) { $innerMember.Locked = $true; $innerMember.LockReason = Get-PartialFolderReason $differingCount $countA }
        $innerMember.Delete = $deletable -and -not $innerMember.Locked -and -not $innerMember.Note -and -not $innerMember.KeptIn
        $outerMember = New-FolderMember $B $false $false
        $outerMember.Role = 'container'; $outerMember.Keep = $true; $outerMember.Locked = $true
        $outerMember.LockReason = 'keeps the files of the other folder, so it always stays'
        # The folder that stays is in a cloud provider's sync root: the inner one is never ticked for you (Complete-Group).
        if ($outerMember.Synced) { $innerMember.Delete = $false }
        if ($deletable) {
            # Reported: nothing inside either folder is listed or compared again.
            [void]$f.ContainCovered.Add($A.Path)
            [void]$f.MatchedB.Add($B.Path)
            if (-not $innerMember.Locked) {
                $A.Mark = 1
                if ($B.Mark -eq 0 -or $B.Mark -eq 4) { $B.Mark = 2 }
                [void]$f.Outers.Add($B.Path)
            }
        } else {
            # An overlap is shown, never ticked; its duplicate files are listed under it.
            $A.Mark = 4
            [void]$f.Overlaps.Add($A.Path)
        }
        $group = New-DupGroup 'contained' $relation @($innerMember, $outerMember)
        $group.Category = Get-RowCategory @($innerMember, $outerMember); $group.Size = $A.Size; $group.FileCount = $A.Count
        $group.Pct = $pctA; $group.PctB = $pctB; $group.Full = $deletable
        $group.Differing = @($differing | Sort-Object Path); $group.DifferingCount = $differingCount; $group.DifferingBytes = $differingBytes
        $group.Matches = $matchList
        $group.OnlyInB = @($onlyOther | Sort-Object Path); $group.OnlyInBCount = $onlyOtherCount; $group.OnlyInBBytes = $onlyOtherBytes
        $group.CountA = $countA; $group.MatchedCountA = $matchedA
        # A folder the scan did not read fully (HasDots) still makes its row, locked (Get-SubtreeBlock): the words
        # claim only the files the scan read.
        $group.NotFullyRead = if ($relation -eq 'SAME_FILES') { [int][bool]$A.HasDots + [int][bool]$B.HasDots } elseif ($deletable) { [int][bool]$A.HasDots } else { 0 }
        $group.KeepReason = if (-not $deletable) { $script:OverlapKeepReason } elseif ($A.HasDots) { "holds every file of '$($A.Name)' that the scan read" } else { "holds every file of '$($A.Name)'" }
        # The duplicate files of an overlap are listed under it, not as rows of their own.
        if (-not $deletable) { $f.OverlapByA[$A.Path] = $group }
        [void]$f.Groups.Add($group)
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $f.Candidates.Count) { return }
    $f.Candidates = $null
    $f.Stage = 'rollup'; $f.I = 0
    $job.FoldStage = 'Reporting the highest matching folders only'; $job.FoldDone = 0; $job.FoldTotal = $f.ClusterGroups.Count
}

# Step 4, stage 'rollup' (Invoke-FolderStep): reports the highest matching folders only.
function Step-FolderRollup($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $ignoreCase = [StringComparer]::OrdinalIgnoreCase
    # A folder reported as sitting inside another covers everything in it: a matching copy inside it
    # leaves its own group, and a group left with one copy goes away. The keeper is chosen again when
    # the old one left.
    foreach ($group in $f.ClusterGroups) {
        # Also leaves: a copy inside the bigger folder of an "inside" match (never compared again).
        $kept = @($group.Members | Where-Object { -not (Test-UnderSet $_.Path $f.ContainCovered) -and -not (Test-UnderSet ([IO.Path]::GetDirectoryName($_.Path)) $f.MatchedB) })
        if ($kept.Count -eq $group.Members.Count) { continue }
        foreach ($member in $group.Members) { $record = $script:Dirs[$member.Path]; if ($record -and $record.Mark -ne 2) { $record.Mark = 0 } }
        if ($kept.Count -lt 2) { $group.Members = @(); continue }
        # What is left sits all inside one and the same unit (a game's language packs, say): never
        # compared with itself, so the row goes, as in the clusters stage.
        if (-not @($kept | Where-Object { -not $_.Locked }).Count -and (Test-SameUnit @($kept | ForEach-Object { $_.Path }))) {
            $f.SameUnit++
            $group.Members = @(); continue
        }
        $group.Members = $kept
        # A folder the scan did not read fully may be one that left: the row's words count those that stay.
        $group.NotFullyRead = @($kept | Where-Object { $keptRecord = $script:Dirs[[string]$_.Path]; $keptRecord -and $keptRecord.HasDots }).Count
        Set-GroupKeeper $group ($group.Relation -eq 'IDENTICAL')
        Update-ClusterMarks $group
    }
    # A folder inside another that is reported higher up is covered by that row, so its own row goes.
    $remaining = New-Object 'System.Collections.Generic.List[object]'
    foreach ($group in $f.Groups) {
        if (@($group.Members).Count -lt 2) { continue }
        if ($group.Kind -eq 'contained') {
            $innerPath = @($group.Members | Where-Object { $_.Role -eq 'inside' })[0].Path
            $parentPath = [IO.Path]::GetDirectoryName($innerPath)
            if ($parentPath -and ((Test-UnderSet $parentPath $f.ContainCovered) -or (Test-UnderSet $parentPath $f.MatchedB))) { continue }
        }
        [void]$remaining.Add($group)
    }
    # An overlap whose shared part is all in subfolders that are matched on their own (inside or same
    # files, with the same other folder) says nothing more than those rows, so it goes.
    $matchedInner = New-Object 'System.Collections.Generic.List[object]'
    foreach ($group in $remaining) {
        if ($group.Kind -ne 'contained' -or $group.Relation -eq 'OVERLAP') { continue }
        [void]$matchedInner.Add(@{ Inner = @($group.Members | Where-Object { $_.Role -eq 'inside' })[0]; Outer = @($group.Members | Where-Object { $_.Role -eq 'container' })[0] })
    }
    $f.Groups = New-Object 'System.Collections.Generic.List[object]'
    foreach ($group in $remaining) {
        if ($group.Kind -eq 'contained' -and $group.Relation -eq 'OVERLAP' -and $matchedInner.Count) {
            $inner = @($group.Members | Where-Object { $_.Role -eq 'inside' })[0]; $outer = @($group.Members | Where-Object { $_.Role -eq 'container' })[0]
            [double]$explained = 0
            foreach ($pair in $matchedInner) { if ((Test-Under $pair.Inner.Path $inner.Path) -and -not $pair.Inner.Path.Equals($inner.Path, [StringComparison]::OrdinalIgnoreCase) -and (Test-Under $pair.Outer.Path $outer.Path)) { $explained += $pair.Inner.Size } }
            if ($explained -gt 0 -and $explained -ge ([double]$group.Size - [double]$group.DifferingBytes)) { [void]$f.OverlapByA.Remove($inner.Path); continue }
        }
        [void]$f.Groups.Add($group)
    }
    # The files of the other folder that an "inside" match keeps are hidden by design. Any other duplicate
    # file inside such a folder is counted, so the log can say how many are not listed on their own.
    $f.MatchFiles = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
    foreach ($group in $f.Groups) { if ($group.Kind -eq 'contained' -and $group.Relation -ne 'OVERLAP' -and $group.Matches) { foreach ($match in $group.Matches) { [void]$f.MatchFiles.Add($match.Path) } } }
    $f.HiddenInB = 0
    # Files inside a matched folder (every copy of an identical match, both folders of an "inside" match)
    # are never listed or compared on their own: the folder row stands for them.
    $f.FileExclude = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
    $f.FileKeep = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
    foreach ($path in $f.ContainCovered) { [void]$f.FileExclude.Add($path) }
    foreach ($path in $f.MatchedB) { [void]$f.FileExclude.Add($path) }
    foreach ($group in $f.ClusterGroups) { foreach ($member in @($group.Members)) { [void]$f.FileExclude.Add($member.Path) } }
    $f.DirState = New-Object 'System.Collections.Generic.Dictionary[string,string]' ($ignoreCase)
    $f.Keys = New-Object 'System.Collections.Generic.List[string]' (, [string[]]@($f.Index.Keys))
    # Copies of one book, zipped or not, are grouped by the hash of the book.
    if ($job.ZipIdent) { foreach ($identKey in $job.ZipIdent.Keys) { if (-not $f.Index.ContainsKey($identKey)) { $f.Keys.Add($identKey) } } }
    $f.Stage = 'files'; $f.I = 0
    $job.FoldStage = 'Grouping duplicate files'; $job.FoldDone = 0; $job.FoldTotal = $f.Keys.Count
}

# Step 4, stage 'files' (Invoke-FolderStep): groups the duplicate files.
function Step-FolderFiles($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    # Identical files whose folder is not already reported. Each copy shows how much of its folder is duplicated.
    while ($f.I -lt $f.Keys.Count -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $key = $f.Keys[$f.I]; $f.I++
        $picked = New-Object 'System.Collections.Generic.List[object]'
        $states = New-Object 'System.Collections.Generic.List[string]'
        foreach ($file in (Get-FileGroupSource $f $job $key)) {
            # A copy of a book (a zip, or a plain file checked with one) is grouped under the hash of the book only.
            if ($file.Ident -and $file.Ident -ne $key) { continue }
            $state = Get-DirState $file.Dir $f
            if ($state -eq 'x') {
                if ($f.MatchedB.Count -and -not $f.MatchFiles.Contains($file.Path) -and (Test-UnderSet $file.Dir $f.MatchedB) -and -not (Test-UnderSet $file.Dir $f.ContainCovered)) { $f.HiddenInB++ }
                continue
            }
            [void]$picked.Add($file); [void]$states.Add($state)
        }
        if ($picked.Count -lt 2) { continue }
        $members = New-Object 'System.Collections.Generic.List[object]'
        $free = 0
        for ($i = 0; $i -lt $picked.Count; $i++) {
            $file = $picked[$i]
            $lock = if ($states[$i]) { "part of the matched folder $($states[$i]), which stays as a whole" } else { Get-LockReason $file.Path $false }
            if (-not $lock) { $free++ }
            [void]$members.Add((New-FileMember $file $lock))
        }
        # Nothing can be done file by file when every copy belongs to a matched folder or a unit. Copies all in
        # cloud sync roots (OneDrive and the like), none in a matched folder, are listed all the same: the line
        # under the row says where to delete the extra ones.
        # Copies of a photo that all sit in different photo sets are listed all the same, though nothing in
        # them can be removed: in the section of matches between units, and view only in the photo review
        # (never ticked, not counted as space to free).
        $betweenPhotoSets = $false
        if ($free -eq 0) {
            if (Test-SameUnit @($picked | ForEach-Object { $_.Dir })) { $f.SameUnit++; continue }
            $betweenPhotoSets = -not @($states | Where-Object { $_ }).Count -and -not @($members | Where-Object { $_.Unit -ne 'Photos' -or -not (Test-PhotoName ([string]$_.Path)) }).Count
            if (-not $betweenPhotoSets -and (@($states | Where-Object { $_ }).Count -or -not (Test-AllInSyncRoots $members))) { $f.LockedOnly++; continue }
        }
        $zipped = $job.ZipIdent -and $job.ZipIdent.ContainsKey($key) -and @($picked | Where-Object { $_.Ident -eq $key -and $_.Extension -eq '.zip' }).Count -gt 0
        $group = New-DupGroup 'files' $(if ($zipped) { 'SAME_BOOK' } else { 'IDENTICAL' }) $members.ToArray()
        # Such a row is never put under a pair of folders: the pair row would be listed with nothing to remove.
        if ($betweenPhotoSets) { $group | Add-Member -NotePropertyName PhotoSets -NotePropertyValue $true -Force }
        $group.Hash = $key; $group.Size = $members[0].Size; $group.FileCount = 1
        # Copies of one book differ in size (a zip is smaller): the row counts the smallest.
        if ($zipped) { $group.Size = [long](@($members | ForEach-Object { [long]$_.Size } | Measure-Object -Minimum).Minimum) }
        [void]$f.Groups.Add($group)
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $f.Keys.Count) { return }

    # Folder pairs: two copies of a file in two different folders are shown under that pair of folders,
    # with how much of each folder is in the other. Inside an overlap already reported, under that row.
    # Copies in one folder, or in three or more folders, stay a group of their own.
    $newPairs = New-Object 'System.Collections.Generic.List[object]'
    foreach ($group in $f.Groups) {
        if ($group.Kind -ne 'files') { continue }
        # Copies of one book (a zip and a plain file) stay a row of their own: the pair rows compare byte hashes.
        if ($group.Relation -eq 'SAME_BOOK') { continue }
        if ($group.PSObject.Properties['PhotoSets']) { continue }
        $dirs = @($group.Members | ForEach-Object { $_.Location } | Sort-Object -Unique)
        if ($dirs.Count -ne 2) { continue }
        $owner = $null
        foreach ($order in @(@($dirs[0], $dirs[1]), @($dirs[1], $dirs[0]))) {
            $candidate = Get-OverlapOwner $order[0] $f
            if ($candidate) {
                $container = @($candidate.Members | Where-Object { $_.Role -eq 'container' })[0]
                if ($container -and (Test-Under $order[1] $container.Path)) { $owner = $candidate; break }
            }
        }
        if (-not $owner) {
            $pairKey = $dirs[0] + '|' + $dirs[1]
            $owner = $f.Pairs[$pairKey]
            if (-not $owner) { $owner = New-PairGroup $dirs[0] $dirs[1] $f; $f.Pairs[$pairKey] = $owner; [void]$newPairs.Add($owner) }
            $owner.Size += $group.Size
        }
        $group.Parent = $owner
        $owner.ChildCount++
    }
    foreach ($pairGroup in $newPairs) { $f.Groups.Add($pairGroup) }
    $f.LooseFiles = $null
    # Biggest saving first: sort by size times extra copies (Array.Sort is far faster than Sort-Object here).
    $groupArray = $f.Groups.ToArray()
    $sortKeys = New-Object 'double[]' $groupArray.Length
    for ($i = 0; $i -lt $groupArray.Length; $i++) { $sortKeys[$i] = -1.0 * [double]$groupArray[$i].Size * [Math]::Max([double]1, [double]($groupArray[$i].Members.Count - 1)) }
    # Both arguments are cast to [Array]: untyped, PowerShell 5.1 picks the generic overload, which sorts only
    # a converted copy of the items, so the order was never applied. Array.Sort is not stable: groups with the
    # same saving keep the order they were found in (sorted by position inside each run of equal keys).
    $positions = New-Object 'int[]' $groupArray.Length
    for ($i = 0; $i -lt $positions.Length; $i++) { $positions[$i] = $i }
    [Array]::Sort([Array]$sortKeys, [Array]$positions)
    $runStart = 0
    for ($i = 1; $i -le $positions.Length; $i++) {
        if ($i -lt $positions.Length -and $sortKeys[$i] -eq $sortKeys[$runStart]) { continue }
        if ($i - $runStart -gt 1) { [Array]::Sort([Array]$positions, $runStart, $i - $runStart) }
        $runStart = $i
    }
    $inOrder = New-Object 'object[]' $groupArray.Length
    for ($i = 0; $i -lt $positions.Length; $i++) { $inOrder[$i] = $groupArray[$positions[$i]] }
    $f.Ordered = $inOrder
    $f.DirState = $null
    $f.Stage = 'keepers'; $f.I = 0
    $job.FoldStage = 'Suggesting which copy to keep'; $job.FoldDone = 0; $job.FoldTotal = $groupArray.Length
}

# Step 4, stage 'keepers' (Invoke-FolderStep): suggests which copy to keep.
function Step-FolderKeepers($f, $job, [Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    while ($f.I -lt $f.Ordered.Length -and $Watch.ElapsedMilliseconds -lt $Milliseconds) {
        $group = $f.Ordered[$f.I]; $f.I++
        $group.Id = 'g' + $f.I
        if ($job.FoldDone -eq 0 -or ($f.I % 200) -eq 0) { $job.CurrentPath = $group.Members[0].Path }
        if ($group.Kind -eq 'files') { Set-GroupKeeper $group $true; $group.Category = $group.Members[0].Category }
        # Every copy is checked to be a separate item on disk (ALIAS) and the kept copy to be readable.
        Complete-Group $group
    }
    $job.FoldDone = $f.I
    if ($f.I -lt $f.Ordered.Length) { return }
    # Rows inside a pair or an overlap: link them to it, add up what they free, and pick the category
    # with the most bytes. A row whose pair went away stands on its own.
    $present = New-Object 'System.Collections.Generic.HashSet[object]'
    foreach ($group in $f.Ordered) { [void]$present.Add($group) }
    $childBytes = @{}
    foreach ($group in $f.Ordered) {
        if (-not $group.Parent) { continue }
        if (-not $present.Contains($group.Parent)) { $group.Parent = $null; continue }
        $group.ParentId = $group.Parent.Id
        $group.Parent.Freed += $group.Freed
        if (-not $childBytes.ContainsKey($group.Parent.Id)) { $childBytes[$group.Parent.Id] = @{} }
        $childBytes[$group.Parent.Id][$group.Category] = [long]$childBytes[$group.Parent.Id][$group.Category] + $group.Size
    }
    foreach ($group in $f.Ordered) {
        $group.Parent = $null
        # A pair takes the category of most of the files listed under it, but stays Music when a copy is a
        # music album or inside one (Get-RowCategory).
        if ($group.Kind -eq 'pair' -and $childBytes.ContainsKey($group.Id) -and -not (Test-AlbumRow $group.Members)) {
            $group.Category = @($childBytes[$group.Id].GetEnumerator() | Sort-Object Value -Descending)[0].Key
        }
    }
    if ($f.HiddenInB) { Write-Log "$($f.HiddenInB) duplicate files sit inside a folder that holds every file the scan read of another folder (an 'inside' or 'same files' row) and are not compared or listed on their own: nothing inside a matched folder is compared again." }
    if ($f.LockedOnly) { Write-Log "$($f.LockedOnly) duplicate groups were not listed because no copy can be removed on its own: every copy sits inside a matched folder, inside a project, game, program, lab, version, photo set or music album, or is never removed." }
    if ($f.SameUnit) { Write-Log "$($f.SameUnit) matches were not listed because every copy sits inside one and the same game, program, project, photo set or music album (its language packs, shared sounds, the cover of each disc and the like): what is inside one is never compared with itself. Whole games, programs, projects, photo sets and music albums are still compared with each other." }
    $script:DupGroups = $f.Ordered
    $f.Stage = 'done'
}

# Step 4 runs in short time slices like the other steps, so the page keeps updating and Pause works.
# Its state lives in $job.Fold: Stage says which part runs, I is the position in that part's list.
# Order: fingerprints -> groups of matching folders -> folders inside others (coverage both ways) ->
# roll-up (copies inside a folder reported higher up leave their groups) -> file groups -> keepers.
# Each stage is a function of its own (Step-Folder<Stage>): it returns when its time is up, the next call goes on
# from there, and at its end it sets the next stage.
function Invoke-FolderStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
    $job = $script:Job
    $ignoreCase = [StringComparer]::OrdinalIgnoreCase

    if (-not $job.Fold) {
        $byDepth = @{}; $maxDepth = 0
        foreach ($record in $script:Dirs.Values) {
            $record.Mark = 0
            if (-not $byDepth.ContainsKey($record.Depth)) { $byDepth[$record.Depth] = New-Object 'System.Collections.Generic.List[object]' }
            [void]$byDepth[$record.Depth].Add($record)
            if ($record.Depth -gt $maxDepth) { $maxDepth = $record.Depth }
        }
        $order = New-Object 'System.Collections.Generic.List[object]'
        for ($depth = $maxDepth; $depth -ge 1; $depth--) { if ($byDepth.ContainsKey($depth)) { $order.AddRange($byDepth[$depth]) } }
        $script:UnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
        $script:OuterUnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
        $script:AncestorCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
        Update-GuardRoots
        $script:RootRecs = New-RootRecords
        $job.ZipPass = $null; $job.ZipIdent = $null
        $job.Fold = @{
            Stage = 'fingerprint'; I = 0; Order = $order
            Groups = New-Object 'System.Collections.Generic.List[object]'
            Clusters = $null; ClusterGroups = New-Object 'System.Collections.Generic.List[object]'
            # Every folder with an identical twin, known when the folders are fingerprinted (Get-LiveGroupList).
            TwinDirs = $null
            Covered = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            ContainCovered = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            Outers = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            Overlaps = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            # The bigger folder of every "inside" or "same files" match, locked or not: what is in it is never
            # listed or compared again.
            MatchedB = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            OverlapByA = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
            OverlapOwner = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
            Pairs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ($ignoreCase)
            LooseFiles = $null
            ReportedPairs = New-Object 'System.Collections.Generic.HashSet[string]' ($ignoreCase)
            Index = New-Object 'System.Collections.Generic.Dictionary[string,object]'
            Candidates = $null; Keys = $null; Ordered = $null
            FileExclude = $null; FileKeep = $null; DirState = $null; LockedOnly = 0
            # Matches left out because every copy sits inside one game, program, project, photo set or music album.
            SameUnit = 0
        }
        $job.FoldStage = 'Fingerprinting folders'; $job.FoldDone = 0; $job.FoldTotal = $order.Count
        return
    }
    $f = $job.Fold

    switch ($f.Stage) {
        'fingerprint' { Step-FolderFingerprint $f $job $Watch $Milliseconds }

        # What is inside the zips, and which zips hold a book that is also somewhere else.
        'zips' { Step-FolderZips $f $job $Watch $Milliseconds }

        'clusters' { Step-FolderClusters $f $job $Watch $Milliseconds }

        'index' { Step-FolderIndex $f $job $Watch $Milliseconds }

        'contained' { Step-FolderContained $f $job $Watch $Milliseconds }

        'rollup' { Step-FolderRollup $f $job $Watch $Milliseconds }

        'files' { Step-FolderFiles $f $job $Watch $Milliseconds }

        'keepers' { Step-FolderKeepers $f $job $Watch $Milliseconds }
    }
}

