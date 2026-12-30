# ---------------------------------------------------------------- the photo review (Visual compare)
# A page of its own (web\review.html), opened in a new tab from Duplicates when the Category filter is Pictures. It
# shows every copy of each group of identical photos as a picture, with the mark the Duplicates page has for it (KEEP,
# remove, or locked and why), and lets the friend look at a photo full size, show it in File Explorer or open it in
# Windows' photo app. It only reads: removing stays on the Duplicates page, with its Final summary.
#
# What the page may ask for:
# - pictures and actions only by number, from a table built here from the results the Duplicates page shows: never by a
#   path the page sends. Each request names the version of that table (Rv), so a tab left open over a new scan or a
#   removal is told to reload instead of being given another photo;
# - only files with a photo extension; never an online-only file (it is not downloaded), never a link, never through a
#   link or junction on the way (OrganizerPhysical.OpenReadExact: the open handle must lead to the path itself);
# - only pictures the organizer makes itself: each photo is read with one of the five decoders that are part of Windows
#   itself (JPEG, PNG, GIF, BMP, TIFF; Windows Imaging Component), chosen by the photo's first bytes, turned the way its
#   EXIF orientation says, made smaller and written as a new JPEG. The file's own bytes are never sent, and other
#   software's decoders are never loaded: HEIC, WebP and RAW photos (decoders from the Store or other makers) get no
#   preview, and Show in folder and Open in photo app still work for them;
# - nothing is written to disk: the small pictures are kept in memory for this run only.
# The ticks are held here too (Get-TicksReply, Set-Ticks), so the Duplicates tab and the review tab show the same ones.
# A whole folder of photos the same as another, or inside another, is one row with one decision: the page shows it as one
# line and, when opened, each photo once, from the folder that stays (Get-PhotoFolderReply).

# Photo extensions: the Pictures category without .svg (a drawing that can hold script) and .ico.
$script:PhotoExtensions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($photoExtension in '.jpg', '.jpeg', '.png', '.gif', '.bmp', '.tif', '.tiff', '.heic', '.webp', '.raw', '.cr2', '.nef', '.arw', '.dng') { [void]$script:PhotoExtensions.Add($photoExtension) }
# Photos listed but never decoded here: their decoders are not part of Windows itself (RAW files are TIFF inside, and
# Windows' TIFF decoder would show only what it makes of them).
$script:NoPreviewExtensions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($photoExtension in '.heic', '.webp', '.raw', '.cr2', '.nef', '.arw', '.dng') { [void]$script:NoPreviewExtensions.Add($photoExtension) }
# Larger files and pictures are not shown in the page (they can still be shown in File Explorer or the photo app).
$script:PhotoMaxBytes = 512MB
$script:PhotoMaxPixels = 100000000
# The long side of each kind of picture, and its JPEG quality.
$script:PhotoSides = @{ thumb = 320; view = 2048; full = 8192 }
$script:PhotoQuality = @{ thumb = 80; view = 88; full = 90 }
# Small pictures kept in memory, the most recently used first (about 18 KB each).
$script:PhotoCacheMax = 500
$script:PhotoCache = New-Object 'System.Collections.Generic.Dictionary[string,object]'
$script:PhotoCacheOrder = New-Object 'System.Collections.Generic.LinkedList[string]'
# Why a small picture could not be made, by the same key (path, size, time, kind), so asking again (the page reads the
# reason after its picture failed) does not read the photo again. Forgotten all at once past 2,000.
$script:PhotoFailed = New-Object 'System.Collections.Generic.Dictionary[string,string]'
# The last refusal logged for a large view of each photo, by its path, so the same refusal is logged once.
$script:PhotoRefusalLogged = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
$script:PhotoTable = $null
$script:PhotoRv = 0
# The photos of a folder row the page gets at a time.
$script:PhotoFolderPage = 60
# Pictures made since memory was last given back (Clear-PhotoWork).
$script:PhotoMadeSinceCleanup = 0
$script:PhotoCodecsError = $null
$script:PhotoCodecsLoaded = $false
# The ticks of the duplicates list (both tabs): the scan they belong to, the ticked keys ("<group id>|<path>") and a
# number that grows with every change, so a tab can ask whether anything changed since it last looked.
$script:Selection = $null
$script:SelectionSeq = 0
# The version of the rows after a removal: it grows each time a removal, or a removal of empty folders, brought the list
# up to date or could not (Invoke-ResultsUpdate), so a tab that did not remove can say its rows are out of date. Both
# pings send it.
$script:RowsSeq = 0
# Review tabs that are open: their id and when each was last heard from (its ping every 10 seconds).
$script:ReviewTabs = New-Object 'System.Collections.Generic.Dictionary[string,datetime]'
# The Duplicates tab sent /close and nothing has come from it since.
$script:MainClosed = $false
# Seams for the tests, $null here: PhotoOpener gets a path and returns an open stream (or throws with the reason);
# ShellRunner gets 'folder' or 'app' and the path, and stands in for File Explorer and the photo app.
$script:PhotoOpener = $null
$script:ShellRunner = $null
# ProcessStarter gets the ProcessStartInfo and returns what stands for the process started (or $null).
$script:ProcessStarter = $null
# AssociationReader gets the extension and $true for the app id (else the command), and stands in for Windows' list of apps.
$script:AssociationReader = $null

function Test-PhotoName([string]$Path) { return $script:PhotoExtensions.Contains([IO.Path]::GetExtension($Path)) }

# Why previews and actions wait now, or $null: they read the photos' drives, which a scan, a move or a removal is using,
# and the list they come from changes when those finish.
function Get-PhotoBusyReason {
    if (Test-ScanRunning) { return 'A scan is running: the photo review waits until it finishes.' }
    # A removal counts as work under way for Test-ApplyRunning too, so it is asked first.
    if (Test-DedupeRunning) { return 'Duplicates are being removed: the photo review waits until that finishes.' }
    if (Test-ApplyRunning) { return 'Files are being moved: the photo review waits until that finishes.' }
    return $null
}

# The routes only a review tab uses. Its requests never count as a sign that the Duplicates tab is open.
function Test-ReviewRoute([string]$Route) { return $Route -eq '/photos' -or $Route.StartsWith('/photo/') -or $Route.StartsWith('/api/photo') -or $Route.StartsWith('/close-review/') }

# A review tab's ping: it was seen now. Tabs not seen for 300 seconds are forgotten, and at most 50 are kept (the ones
# seen last), so the list never grows with each page load.
function Set-ReviewTabSeen([string]$TabId) {
    $now = Get-Date
    foreach ($old in @($script:ReviewTabs.Keys | Where-Object { ($now - $script:ReviewTabs[$_]).TotalSeconds -ge 300 })) { [void]$script:ReviewTabs.Remove($old) }
    $script:ReviewTabs[$TabId] = $now
    while ($script:ReviewTabs.Count -gt 50) { [void]$script:ReviewTabs.Remove(@($script:ReviewTabs.GetEnumerator() | Sort-Object Value | Select-Object -First 1)[0].Key) }
}
# A review tab heard from within the last five minutes (a tab in the background may ping only once a minute).
function Test-ReviewOpen {
    $now = Get-Date
    foreach ($seen in $script:ReviewTabs.Values) { if (($now - $seen).TotalSeconds -lt 300) { return $true } }
    return $false
}

# The files of a folder row of photos, each once, in the folder that stays, as the scan recorded them (the results keep
# both): for identical folders, the snapshot of the one suggested to keep ("size|ticks|SHA-256" by its path inside);
# for a folder inside another, the files matched in the other one (two identical files of the inner folder match one
# file there). Source is that folder; Stamps gives "size|ticks" by full path, and Paths the paths in name order.
# Only what the scan saved is read (the results keep both lists), so saved results give the same photos.
function Get-PhotoFolderFiles($Original) {
    $stamps = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $source = $null
    if ($Original -and $Original.Kind -eq 'folders') {
        $source = @($Original.Members | Where-Object { $_.Keep })[0]
        if (-not $source) { $source = @($Original.Members)[0] }
        if ($source -and $source.Snapshot) {
            $root = ([string]$source.Path).TrimEnd('\')
            foreach ($entry in $source.Snapshot.GetEnumerator()) { $stamps[$root + '\' + $entry.Key] = [string]$entry.Value }
        }
    } elseif ($Original -and $null -ne $Original.Matches) {
        $source = @($Original.Members | Where-Object { $_.Role -eq 'container' })[0]
        # foreach, not @(): Matches is a List[object], and Windows PowerShell 5.1 throws for @() around one.
        foreach ($match in $Original.Matches) { if ($match) { $stamps[[string]$match.Path] = '{0}|{1}' -f $match.Size, $match.Ticks } }
    }
    $paths = New-Object string[] $stamps.Count
    $stamps.Keys.CopyTo($paths, 0)
    # In the name order of the duplicates list: its comparer ($script:NaturalComparer, src\Duplicates-Removal.ps1).
    [Array]::Sort([Array]$paths, [Collections.IComparer]$script:NaturalComparer)
    return [pscustomobject]@{ Source = $(if ($source) { [string]$source.Path } else { '' }); Stamps = $stamps; Paths = $paths }
}

# A folder row the review shows as one line: identical folders, or a folder inside another or with the same files as
# another (never an overlap or a pair: neither of their folders can be removed as a whole), filed under Pictures (the
# Duplicates page's filter that opens the review).
function Test-PhotoFolderRow($Page) {
    if ([string]$Page.Category -ne 'Pictures') { return $false }
    return $Page.Kind -eq 'folders' -or ($Page.Kind -eq 'contained' -and @('INSIDE', 'SAME_FILES') -contains [string]$Page.Relation)
}

# The table of photos the review shows: the groups of identical files the Duplicates page has (Get-ResultsPart), with
# a photo extension on every copy, and the folder rows of photos (Test-PhotoFolderRow). Rows of the main list, and rows
# between different photo sets (view only). Each photo gets a number (Pid): every copy of a group of files, and each
# photo of a folder row once (Folders, by row, for Get-PhotoFolderReply). Built again when the results part is; its
# version (Rv) changes only when its photos do.
function Get-PhotoTable {
    if (-not $script:Scanned) { return $null }
    $part = Get-ResultsPart
    $table = $script:PhotoTable
    if ($table -and [object]::ReferenceEquals($table.Part, $part)) { return $table }
    $originals = @{}
    foreach ($group in @($script:DupGroups)) { if ($group) { $originals[[string]$group.Id] = $group } }
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $groups = New-Object 'System.Collections.Generic.List[object]'
    $folders = @{}
    $signature = New-Object System.Text.StringBuilder
    foreach ($page in @($part.Fields.Duplicates)) {
        if (-not $page) { continue }
        if (Test-PhotoFolderRow $page) {
            if ($page.Between -and @($page.Members | Where-Object { $_.Unit -ne 'Photos' }).Count) { continue }
            $files = Get-PhotoFolderFiles $originals[[string]$page.Id]
            $first = $entries.Count
            $others = 0
            foreach ($path in $files.Paths) {
                if (-not (Test-PhotoName $path)) { $others++; continue }
                $stamp = $files.Stamps[$path].Split('|')
                $entry = [pscustomobject]@{ Pid = $entries.Count; GroupId = [string]$page.Id; Path = $path; Size = [long]$stamp[0]; Ticks = [long]$stamp[1] }
                [void]$entries.Add($entry)
                [void]$signature.Append($entry.GroupId).Append('|').Append($entry.Path).Append('|').Append($entry.Size).Append('|').Append($entry.Ticks).Append("`n")
            }
            if ($entries.Count -eq $first) { continue }
            $folders[[string]$page.Id] = [pscustomobject]@{ First = $first; Count = $entries.Count - $first }
            $original = $originals[[string]$page.Id]
            $out = foreach ($member in @($page.Members)) {
                $own = if ($original) { @($original.Members | Where-Object { [string]$_.Path -ceq [string]$member.Path })[0] } else { $null }
                [void]$signature.Append($page.Id).Append('|F|').Append($member.Path).Append('|').Append([bool]$member.Locked).Append('|').Append([bool]$member.Keep).Append('|').Append([string]$member.LockReason).Append("`n")
                [pscustomobject]@{
                    Path = $member.Path; Name = $member.Name; Location = $member.Location; Size = $member.Size; FileCount = $member.FileCount; Modified = $member.Modified
                    Delete = [bool]$member.Delete; Keep = [bool]$member.Keep; Tie = [bool]$member.Tie; Locked = [bool]$member.Locked; LockReason = $member.LockReason
                    Note = $member.Note; Tier = [string]$member.Tier; Role = $member.Role; Unit = [string]$member.Unit; UnitPath = [string]$member.UnitPath; KeptIn = [string]$member.KeptIn
                    Synced = $(if ($own) { [string]$own.Synced } else { '' })
                }
            }
            # No photo numbers on the line itself: the page asks for them (Get-PhotoFolderReply) only when it is opened.
            [void]$groups.Add([pscustomobject]@{
                    Id = [string]$page.Id; Kind = [string]$page.Kind; Relation = $page.Relation; Category = $page.Category; Size = $page.Size; FileCount = $page.FileCount
                    Tie = [bool]$page.Tie; Between = [bool]$page.Between; ParentId = [string]$page.ParentId; SyncNote = $page.SyncNote; Note = $page.Note; Full = [bool]$page.Full
                    DifferingCount = [int]$page.DifferingCount; DifferingBytes = [long]$page.DifferingBytes; OnlyInBCount = [int]$page.OnlyInBCount
                    PhotoCount = $folders[[string]$page.Id].Count; OtherCount = $others; Source = $files.Source; Members = @($out)
                })
            continue
        }
        if ($page.Kind -ne 'files') { continue }
        $members = @($page.Members)
        if ($members.Count -lt 2 -or @($members | Where-Object { -not (Test-PhotoName ([string]$_.Path)) }).Count) { continue }
        # Between different units: only copies that all sit in photo sets (other units hold game or program pictures).
        if ($page.Between -and @($members | Where-Object { $_.Unit -ne 'Photos' }).Count) { continue }
        $original = $originals[[string]$page.Id]
        $out = foreach ($member in $members) {
            $source = if ($original) { @($original.Members | Where-Object { [string]$_.Path -ceq [string]$member.Path })[0] } else { $null }
            $entry = [pscustomobject]@{ Pid = $entries.Count; GroupId = [string]$page.Id; Path = [string]$member.Path; Size = [long]$member.Size; Ticks = $(if ($source) { [long]$source.Ticks } else { [long]0 }) }
            [void]$entries.Add($entry)
            # What a tile shows that a page cannot know otherwise: a copy locked or kept since is a new version too.
            [void]$signature.Append($entry.GroupId).Append('|').Append($entry.Path).Append('|').Append($entry.Size).Append('|').Append($entry.Ticks).Append('|').Append([bool]$member.Locked).Append('|').Append([bool]$member.Keep).Append('|').Append([string]$member.LockReason).Append("`n")
            [pscustomobject]@{
                Pid = $entry.Pid; Path = $member.Path; Name = $member.Name; Location = $member.Location; Size = $member.Size; Modified = $member.Modified
                Delete = [bool]$member.Delete; Keep = [bool]$member.Keep; Tie = [bool]$member.Tie; Locked = [bool]$member.Locked; LockReason = $member.LockReason
                Note = $member.Note; Tier = [string]$member.Tier; Role = $member.Role; Unit = [string]$member.Unit; UnitPath = [string]$member.UnitPath; KeptIn = [string]$member.KeptIn
                Synced = $(if ($source) { [string]$source.Synced } else { '' })
            }
        }
        # Kind: what the shared Final summary reads (a file, not a folder).
        [void]$groups.Add([pscustomobject]@{
                Id = [string]$page.Id; Kind = 'files'; Relation = $page.Relation; Category = $page.Category; Size = $page.Size; Tie = [bool]$page.Tie; Between = [bool]$page.Between
                ParentId = [string]$page.ParentId; SyncNote = $page.SyncNote; Members = @($out)
            })
    }
    $hash = Get-TextHash $signature.ToString()
    if (-not $table -or $table.Signature -ne $hash) { $script:PhotoRv++ }
    $script:PhotoTable = [pscustomobject]@{ Part = $part; Rv = $script:PhotoRv; Signature = $hash; Entries = $entries; Groups = $groups.ToArray(); Folders = $folders }
    return $script:PhotoTable
}

# GET /api/photo-folder/<rv>/<row>/<from>: the photos of a folder row, $script:PhotoFolderPage at a time from number
# $From in name order, each with its number for the pictures (Get-PhotoReply). Each is a photo of the folder that stays,
# as the scan saw it; More is how many follow. Busy, another version or an unknown row: the same answers as a picture.
function Get-PhotoFolderReply([int]$Rv, [string]$GroupId, [int]$From) {
    $busy = Get-PhotoBusyReason
    if ($busy) { return New-JsonResponse ([pscustomobject]@{ Error = $busy; Busy = $true }) 503 }
    $table = Get-PhotoTable
    if (-not $table -or $Rv -ne $table.Rv) { return New-JsonResponse ([pscustomobject]@{ Error = 'The results changed since this page was loaded: reload it.'; Stale = $true }) 409 }
    $range = $table.Folders[$GroupId]
    if (-not $range -or $From -lt 0 -or $From -ge $range.Count) { return New-JsonResponse ([pscustomobject]@{ Error = 'Not found' }) 404 }
    $last = [Math]::Min($range.Count, $From + $script:PhotoFolderPage)
    $photos = for ($i = $From; $i -lt $last; $i++) {
        $entry = $table.Entries[$range.First + $i]
        [pscustomobject]@{
            Pid = $entry.Pid; Name = [IO.Path]::GetFileName($entry.Path); Path = $entry.Path; Location = [IO.Path]::GetDirectoryName($entry.Path); Size = $entry.Size
            Modified = $(if ($entry.Ticks -gt 0) { Format-FileTime $entry.Ticks } else { '' })
        }
    }
    return New-JsonResponse ([pscustomobject]@{ Rv = $table.Rv; Id = $GroupId; From = $From; Count = $range.Count; More = $range.Count - $last; Photos = @($photos) })
}

# What the review tab loads: the photo groups, the version of the table and why previews wait, if they do. UseToDelete:
# whether an item the Recycle Bin cannot take goes to _to_delete, which its Final summary says.
function Get-PhotosReply {
    $table = Get-PhotoTable
    if (-not $table) { return New-JsonResponse ([pscustomobject]@{ Error = 'There are no results yet: scan first, then open Visual compare from Duplicates.' }) 409 }
    return New-JsonResponse ([pscustomobject]@{ Rv = $table.Rv; ScanId = [string]$script:ScanId; ScanFinished = [string]$script:ScanFinished; Busy = (Get-PhotoBusyReason); UseToDelete = [bool]$Settings.UseToDeleteFolder; Groups = @($table.Groups) })
}

# The copy a request names, or a reply that says why there is none.
function Find-PhotoEntry([int]$Rv, [int]$Number) {
    $busy = Get-PhotoBusyReason
    if ($busy) { return [pscustomobject]@{ Entry = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = $busy; Busy = $true }) 503) } }
    $table = Get-PhotoTable
    if (-not $table -or $Rv -ne $table.Rv) { return [pscustomobject]@{ Entry = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = 'The results changed since this page was loaded: reload it.'; Stale = $true }) 409) } }
    if ($Number -lt 0 -or $Number -ge $table.Entries.Count) { return [pscustomobject]@{ Entry = $null; Reply = (New-JsonResponse ([pscustomobject]@{ Error = 'Not found' }) 404) } }
    return [pscustomobject]@{ Entry = $table.Entries[$Number]; Reply = $null }
}

# Why a photo may not be read or opened now, or $null: a name ending in a dot or a space, or one Windows reserves for a
# device, in its path, not a photo, online-only, a link, or a link or junction on the way.
function Get-PhotoRefusal([string]$Path) {
    # First, before anything is read: results saved before such names were left out can hold one, and reading, opening or
    # showing it could reach the file, folder or device Windows opens in its place.
    if (Test-LeftOutPath $Path) { return "$(Get-LeftOutWhy $Path 'a name in its path' 'another file could be opened in its place'): scan again" }
    if (-not (Test-PhotoName $Path)) { return 'it is not a photo' }
    switch (Get-PathKind $Path) {
        'online' { return 'it is online-only, kept in the cloud and not on this PC, so it is not downloaded' }
        'link' { return 'it is a link or junction, which is never followed' }
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $link = Get-LinkOnTheWay (Get-VolumeRoot $Path) $Path $seen
    if ($link) { return "the way to it leads through a link or junction ($link), which is never followed" }
    if ($script:PhysicalLookupError) { return 'the real-path lookup is not available' }
    return $null
}

# The photo opened for reading (never recalled from the cloud, only when the handle leads to the path itself), or a
# throw with the reason.
function Open-PhotoFile([string]$Path) {
    $refusal = Get-PhotoRefusal $Path
    if ($refusal) { throw $refusal }
    if ($null -ne $script:OpenedFiles) { [void]$script:OpenedFiles.Add($Path) }
    if ($script:PhotoOpener) { return (& $script:PhotoOpener $Path) }
    $why = $null
    $stream = [OrganizerPhysical]::OpenReadExact($Path, [ref]$why)
    if (-not $stream) { throw $why }
    if ($stream.Length -gt $script:PhotoMaxBytes) { $stream.Dispose(); throw "it is larger than $(Format-Bytes $script:PhotoMaxBytes), too large to show here" }
    return $stream
}

function Initialize-PhotoCodecs {
    if ($script:PhotoCodecsLoaded) { return }
    if ($script:PhotoCodecsError) { throw $script:PhotoCodecsError }
    try { Add-Type -AssemblyName PresentationCore, WindowsBase; $script:PhotoCodecsLoaded = $true }
    catch { $script:PhotoCodecsError = "Windows' picture decoders could not be loaded ($($_.Exception.Message))"; throw $script:PhotoCodecsError }
}

# EXIF orientation 1-8 (JPEG and TIFF), 1 when there is none.
function Get-PhotoOrientation($Frame) {
    foreach ($query in '/app1/ifd/{ushort=274}', '/ifd/{ushort=274}') {
        try {
            $metadata = $Frame.Metadata
            if ($metadata) { $value = $metadata.GetQuery($query); if ($null -ne $value) { $orientation = [int]$value; if ($orientation -ge 1 -and $orientation -le 8) { return $orientation } } }
        } catch {}
    }
    return 1
}

# Which of Windows' own five decoders reads the photo in $Stream, by its first bytes ('Jpeg', 'Png', 'Gif', 'Bmp' or
# 'Tiff'), or a throw with the reason. WIC's own choice (BitmapDecoder.Create) is never used: for a kind of picture with
# no decoder of Windows' own, it would load another maker's decoder and run it on the photo before anything could be
# checked. The stream is left at its start.
function Get-PhotoKind([IO.Stream]$Stream, [string]$Extension = '') {
    $never = Get-NoPreviewReason $Extension
    if ($never) { throw $never }
    $head = New-Object byte[] 8
    $read = 0
    while ($read -lt 8) { $count = $Stream.Read($head, $read, 8 - $read); if ($count -le 0) { break }; $read += $count }
    [void]$Stream.Seek(0, [IO.SeekOrigin]::Begin)
    if ($read -ge 3 -and $head[0] -eq 0xFF -and $head[1] -eq 0xD8 -and $head[2] -eq 0xFF) { return 'Jpeg' }
    if ($read -ge 8 -and $head[0] -eq 0x89 -and $head[1] -eq 0x50 -and $head[2] -eq 0x4E -and $head[3] -eq 0x47 -and $head[4] -eq 0x0D -and $head[5] -eq 0x0A -and $head[6] -eq 0x1A -and $head[7] -eq 0x0A) { return 'Png' }
    if ($read -ge 6 -and $head[0] -eq 0x47 -and $head[1] -eq 0x49 -and $head[2] -eq 0x46 -and $head[3] -eq 0x38 -and ($head[4] -eq 0x37 -or $head[4] -eq 0x39) -and $head[5] -eq 0x61) { return 'Gif' }
    if ($read -ge 2 -and $head[0] -eq 0x42 -and $head[1] -eq 0x4D) { return 'Bmp' }
    if ($read -ge 4 -and (($head[0] -eq 0x49 -and $head[1] -eq 0x49 -and $head[2] -eq 0x2A -and $head[3] -eq 0) -or ($head[0] -eq 0x4D -and $head[1] -eq 0x4D -and $head[2] -eq 0 -and $head[3] -eq 0x2A))) { return 'Tiff' }
    throw 'it is not a JPEG, PNG, GIF, BMP or TIFF picture inside, the kinds Visual compare shows'
}

# Why a photo with this extension is never shown here (HEIC, WebP, RAW), or $null.
function Get-NoPreviewReason([string]$Extension) {
    if (-not $Extension -or -not $script:NoPreviewExtensions.Contains($Extension)) { return $null }
    return "Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this $($Extension.TrimStart('.').ToUpperInvariant()) photo in the photo app"
}

# Windows' decoders hold native memory (the decoded pixels, WIC's COM objects) that .NET frees only when it collects
# them; WPF has no Dispose for them. So the organizer gives it back itself: after each large view (up to 8,192 pixels on
# a side), and after every 50 small pictures made, it collects at once and runs the finalizers that release the WIC
# objects. (About 0.1 second each time; the photo's file itself is closed already, as each stream is disposed.)
function Clear-PhotoWork([bool]$Large) {
    $script:PhotoMadeSinceCleanup++
    if (-not $Large -and $script:PhotoMadeSinceCleanup -lt 50) { return }
    $script:PhotoMadeSinceCleanup = 0
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
}

# Windows' own decoder of that kind for the photo in $Stream. JpegBitmapDecoder and the like ask Windows for Microsoft's
# decoder first and refuse a picture of another kind; as the first bytes are one of the five, Microsoft's decoder is the
# one Windows finds. Its maker is checked once more: the reason it is refused, or $null.
function New-PhotoDecoder([IO.Stream]$Stream, [string]$Kind) {
    $options = [Windows.Media.Imaging.BitmapCreateOptions]::DelayCreation -bor [Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile
    return (New-Object "Windows.Media.Imaging.$($Kind)BitmapDecoder" $Stream, $options, ([Windows.Media.Imaging.BitmapCacheOption]::None))
}
function Get-PhotoDecoderRefusal($Decoder) {
    $codec = $Decoder.CodecInfo
    if ($codec -and [string]$codec.Author -in 'Microsoft', 'Microsoft Corporation') { return $null }
    return "only Windows' own picture decoders are used, and Windows gave another one ($(if ($codec) { "$($codec.FriendlyName), by $($codec.Author)" } else { 'unknown' }))"
}

# A new JPEG of the photo in $Stream, its long side at most $Side, turned as its EXIF orientation says. Only Windows' own
# decoders are used (Get-PhotoKind). Returns the bytes and the photo's own pixel size; throws with the reason. A reason of
# the organizer's own (not one of the five kinds, too many pixels) is given as it is; whatever Windows' decoder throws,
# wherever it throws (a broken file may fail only when its pixels are read), is "could not read it".
function ConvertTo-PhotoJpeg([IO.Stream]$Stream, [int]$Side, [int]$Quality, [string]$Extension = '') {
    Initialize-PhotoCodecs
    $kind = Get-PhotoKind $Stream $Extension
    $own = $null
    try {
        $decoder = New-PhotoDecoder $Stream $kind
        $own = Get-PhotoDecoderRefusal $decoder
        if ($own) { throw $own }
        $frame = $decoder.Frames[0]
        $width = $frame.PixelWidth; $height = $frame.PixelHeight
        if ([double]$width * $height -gt $script:PhotoMaxPixels) { $own = "it has $([Math]::Round([double]$width * $height / 1e6, 1)) megapixels, too large to show here"; throw $own }
        $source = $frame
        $scale = [Math]::Min(1.0, $Side / [double][Math]::Max($width, $height))
        if ($scale -lt 1.0) { $source = New-Object Windows.Media.Imaging.TransformedBitmap $source, (New-Object Windows.Media.ScaleTransform $scale, $scale) }
        $orientation = Get-PhotoOrientation $frame
        if ($orientation -ne 1) {
            # 2 mirrored; 3 turned 180°; 4 mirrored and turned 180°; 5 mirrored and turned 270°; 6 turned 90°; 7 mirrored and
            # turned 90°; 8 turned 270° (clockwise, as the photo is to be seen).
            $turn = New-Object Windows.Media.TransformGroup
            if ($orientation -in 2, 4, 5, 7) { $turn.Children.Add((New-Object Windows.Media.ScaleTransform -1, 1)) }
            $angle = switch ($orientation) { 3 { 180 } 4 { 180 } 5 { 270 } 6 { 90 } 7 { 90 } 8 { 270 } default { 0 } }
            if ($angle) { $turn.Children.Add((New-Object Windows.Media.RotateTransform $angle)) }
            $source = New-Object Windows.Media.Imaging.TransformedBitmap $source, $turn
        }
        $rgb = New-Object Windows.Media.Imaging.FormatConvertedBitmap $source, ([Windows.Media.PixelFormats]::Bgr24), $null, 0
        $encoder = New-Object Windows.Media.Imaging.JpegBitmapEncoder
        $encoder.QualityLevel = $Quality
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rgb))
        $output = New-Object IO.MemoryStream
        $encoder.Save($output)
    } catch {
        if ($own) { throw $own }
        throw "Windows could not read it as a picture ($(([string]$_.Exception.Message).Trim().TrimEnd('.')))"
    }
    return [pscustomobject]@{ Bytes = $output.ToArray(); Width = $width; Height = $height; Orientation = $orientation }
}

function Get-CachedPhoto([string]$Key) {
    $item = $null
    if (-not $script:PhotoCache.TryGetValue($Key, [ref]$item)) { return $null }
    $script:PhotoCacheOrder.Remove($item.Node); $script:PhotoCacheOrder.AddFirst($item.Node)
    # The comma keeps the bytes one array (PowerShell would hand them on one by one).
    return , $item.Bytes
}
function Add-CachedPhoto([string]$Key, [byte[]]$Bytes) {
    if ($script:PhotoCache.ContainsKey($Key)) { return }
    $node = $script:PhotoCacheOrder.AddFirst($Key)
    $script:PhotoCache[$Key] = [pscustomobject]@{ Node = $node; Bytes = $Bytes }
    while ($script:PhotoCache.Count -gt $script:PhotoCacheMax) { $last = $script:PhotoCacheOrder.Last; $script:PhotoCacheOrder.RemoveLast(); [void]$script:PhotoCache.Remove($last.Value) }
}

# GET /photo/<rv>/<pid>/thumb|view|full: a picture made by the organizer, or a JSON reply that says why there is none.
# The large ones (view, full) are logged, as the friend looked at that photo; a refusal once for the same photo and
# reason (the page asks again for the reason, and a file that failed is not read again), until it is shown. A small
# picture is not made of a file changed since the scan: the tile would show the new photo under the scan's mark. The
# large view still shows it, and its info line says it changed.
function Get-PhotoReply([int]$Rv, [int]$Number, [string]$Kind) {
    $found = Find-PhotoEntry $Rv $Number
    if ($found.Reply) { return $found.Reply }
    $entry = $found.Entry
    $path = $entry.Path
    $large = $Kind -ne 'thumb'
    try {
        $refusal = Get-PhotoRefusal $path
        if ($refusal) { throw $refusal }
        $info = New-Object IO.FileInfo $path
        if (-not $info.Exists) { throw 'it is no longer there' }
        $never = Get-NoPreviewReason ([IO.Path]::GetExtension($path))
        if ($never) { throw $never }
        if (-not $large -and ($info.Length -ne $entry.Size -or ($entry.Ticks -and $info.LastWriteTimeUtc.Ticks -ne $entry.Ticks))) { throw 'it changed since the scan; scan again to compare it' }
        $key = '{0}|{1}|{2}|{3}' -f $path, $info.Length, $info.LastWriteTimeUtc.Ticks, $Kind
        $bytes = $null
        $failed = $null
        if ($script:PhotoFailed.TryGetValue($key, [ref]$failed)) { throw $failed }
        if (-not $large) { $bytes = Get-CachedPhoto $key }
        if (-not $bytes) {
            try {
                $stream = Open-PhotoFile $path
                try { $picture = ConvertTo-PhotoJpeg $stream $script:PhotoSides[$Kind] $script:PhotoQuality[$Kind] ([IO.Path]::GetExtension($path)) } finally { $stream.Dispose(); Clear-PhotoWork $large }
            } catch {
                if ($script:PhotoFailed.Count -ge 2000) { $script:PhotoFailed.Clear() }
                $script:PhotoFailed[$key] = [string]$_.Exception.Message
                throw
            }
            $bytes = $picture.Bytes
            if (-not $large) { Add-CachedPhoto $key $bytes }
        }
        if ($large) { [void]$script:PhotoRefusalLogged.Remove($path); Write-Log "Photo review: shown full size: $path" }
        return [pscustomobject]@{ Status = 200; Type = 'image/jpeg'; Body = [byte[]]$bytes; Policy = "default-src 'none'; sandbox" }
    } catch {
        $why = [string]$_.Exception.Message
        $logged = $null
        if ($large -and -not ($script:PhotoRefusalLogged.TryGetValue($path, [ref]$logged) -and $logged -ceq $why)) {
            if ($script:PhotoRefusalLogged.Count -ge 2000) { $script:PhotoRefusalLogged.Clear() }
            $script:PhotoRefusalLogged[$path] = $why
            Write-Log "Photo review: not shown ($why): $path"
        }
        return New-JsonResponse ([pscustomobject]@{ Error = "No preview: $why." }) 422
    }
}

# GET /api/photo-info/<rv>/<pid>: what the large view shows under the photo, read now: its size and time now, whether
# they differ from the scan's, its pixel size, and why it cannot be shown or opened, if so.
function Get-PhotoInfo([int]$Rv, [int]$Number) {
    $found = Find-PhotoEntry $Rv $Number
    if ($found.Reply) { return $found.Reply }
    $entry = $found.Entry
    $answer = [ordered]@{ Path = $entry.Path; Size = $null; Modified = $null; Changed = $false; Width = $null; Height = $null; Problem = $null }
    try {
        $refusal = Get-PhotoRefusal $entry.Path
        if ($refusal) { throw $refusal }
        $info = New-Object IO.FileInfo $entry.Path
        if (-not $info.Exists) { throw 'it is no longer there' }
        $answer.Size = $info.Length
        $answer.Modified = Format-FileTime $info.LastWriteTimeUtc.Ticks
        $answer.Changed = $info.Length -ne $entry.Size -or ($entry.Ticks -and $info.LastWriteTimeUtc.Ticks -ne $entry.Ticks)
        # Its pixel size, from the header only (as the photo is seen: turned photos swap the two), by the same decoders.
        try {
            $stream = Open-PhotoFile $entry.Path
            try {
                Initialize-PhotoCodecs
                $decoder = New-PhotoDecoder $stream (Get-PhotoKind $stream ([IO.Path]::GetExtension($entry.Path)))
                if (-not (Get-PhotoDecoderRefusal $decoder)) {
                    $frame = $decoder.Frames[0]
                    $turned = (Get-PhotoOrientation $frame) -ge 5
                    $answer.Width = $(if ($turned) { $frame.PixelHeight } else { $frame.PixelWidth })
                    $answer.Height = $(if ($turned) { $frame.PixelWidth } else { $frame.PixelHeight })
                }
            } finally { $stream.Dispose(); Clear-PhotoWork $false }
        } catch {}
    } catch { $answer.Problem = [string]$_.Exception.Message }
    return New-JsonResponse ([pscustomobject]$answer)
}

# The app Windows has for a kind of file: its command ($AppId false) or the id of a Store app ($AppId true), or $null.
function Get-PhotoAssociation([string]$Extension, [bool]$AppId) {
    if ($script:AssociationReader) { return (& $script:AssociationReader $Extension $AppId) }
    return [OrganizerPhysical]::Association($Extension, $AppId)
}

# File Explorer's argument to open the folder with the photo selected.
function Get-ExplorerSelectArgument([string]$Path) { return '/select,"' + $Path + '"' }

# What Windows is asked to start: File Explorer with the photo selected, or the photo itself with the "open" verb (the
# app set for it runs; not Start-Process -FilePath, which reads [ ] as a pattern). Both through ShellExecute, which
# hands the new process none of the organizer's handles (such as its server's socket).
function Get-PhotoStartInfo([string]$How, [string]$Path) {
    if ($How -eq 'folder') {
        $start = New-Object Diagnostics.ProcessStartInfo (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'), (Get-ExplorerSelectArgument $Path)
    } else {
        $start = New-Object Diagnostics.ProcessStartInfo $Path
        $start.Verb = 'open'
    }
    $start.UseShellExecute = $true
    return $start
}

# Starts it and lets go of the process object at once: the organizer does not wait for File Explorer or the app, and
# keeps no handle to them. (Windows may hand the photo to an app already running and give no process back.)
function Start-PhotoProcess([Diagnostics.ProcessStartInfo]$StartInfo) {
    $process = $null
    if ($script:ProcessStarter) { $process = & $script:ProcessStarter $StartInfo } else { $process = [Diagnostics.Process]::Start($StartInfo) }
    if ($process) { $process.Dispose() }
}

# POST /api/photo-open { rv, pid, how: 'folder' | 'app' }: File Explorer with the photo selected, or the app Windows has
# for its kind of file. Windows runs that app with the photo; the photo itself is never run (it has a photo extension,
# which is not one of the kinds Windows runs, and the app set for it must not be the file itself). Logged, refused or not.
# The whole reply: 503 while files are scanned, moved or removed, 409 for a tab older than the results, else 200 with
# { ok } or { Error }.
function Invoke-PhotoOpen($Payload) {
    $how = [string]$Payload.how
    if ($how -notin 'folder', 'app') { return (New-JsonResponse ([pscustomobject]@{ Error = 'Unknown action.' })) }
    $done = if ($how -eq 'folder') { 'shown in File Explorer' } else { 'opened in the photo app' }
    $found = Find-PhotoEntry ([int]$Payload.rv) ([int]$Payload.pid)
    if ($found.Reply) {
        $why = [string](ConvertFrom-Json $found.Reply.Body).Error
        Write-Log "Photo review: not $done ($($why.TrimEnd('.'))): photo $([int]$Payload.pid) of an older or busy page"
        return $found.Reply
    }
    $path = $found.Entry.Path
    $held = $null
    try {
        $refusal = Get-PhotoRefusal $path
        if ($refusal) { throw $refusal }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'it is no longer there' }
        $extension = [IO.Path]::GetExtension($path)
        if ($how -eq 'app') {
            # Kinds of file Windows runs as programs are never opened this way, whatever their name.
            $runnable = @(([string]$env:PATHEXT).Split(';') | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() })
            if ($runnable -contains $extension.ToLowerInvariant()) { throw "$extension files are programs on this PC (PATHEXT)" }
            # The "open" command (the verb used below): %1, %0 and %L all stand for the file itself.
            $command = Get-PhotoAssociation $extension $false
            if ($command -and $command.TrimStart() -match '^"?%[01lL]"?(\s|$)') { throw "the app set for $extension files is the file itself" }
            if (-not $command -and -not (Get-PhotoAssociation $extension $true)) { throw "Windows has no app set for $extension files" }
        }
        # Opened with the exact open (the path must lead to this file itself, and nothing is downloaded), and held open,
        # without letting it be renamed or deleted, until Windows has been asked: the file, or a folder on the way, cannot
        # be swapped for a link in that time. (The app reads the photo after that, by its path.)
        if (-not $script:PhotoOpener) {
            $why = $null
            $held = [OrganizerPhysical]::OpenReadExact($path, $true, [ref]$why)
            if (-not $held) { throw $why }
        }
        if ($script:ShellRunner) { & $script:ShellRunner $how $path }
        else { Start-PhotoProcess (Get-PhotoStartInfo $how $path) }
        Write-Log "Photo review: $done`: $path"
        return (New-JsonResponse ([pscustomobject]@{ ok = $true }))
    } catch {
        $why = [string]$_.Exception.Message
        Write-Log "Photo review: not $done ($why): $path"
        return (New-JsonResponse ([pscustomobject]@{ Error = "Not $(if ($how -eq 'folder') { 'shown in File Explorer' } else { 'opened' }): $why." }))
    } finally {
        if ($held) { $held.Dispose() }
    }
}

# ---------------------------------------------------------------- the ticks of the duplicates list, for both tabs
# Every copy of the rows the Duplicates page has, by its key: its row and whether it is locked. Per results part.
function Get-TickIndex {
    $part = Get-ResultsPart
    if ($script:TickIndex -and [object]::ReferenceEquals($script:TickIndex.Part, $part)) { return $script:TickIndex }
    $copies = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($page in @($part.Fields.Duplicates)) {
        if (-not $page) { continue }
        foreach ($member in @($page.Members)) { if ($member) { $copies[[string]$page.Id + '|' + [string]$member.Path] = [pscustomobject]@{ Group = $page; Member = $member } } }
    }
    $script:TickIndex = [pscustomobject]@{ Part = $part; Copies = $copies }
    return $script:TickIndex
}
$script:TickIndex = $null

# The ticks of the current scan. A new scan starts again from the copies suggested for removal, as the page always has.
function Get-Selection {
    $scanId = [string]$script:ScanId
    if ($script:Selection -and $script:Selection.ScanId -ceq $scanId) { return $script:Selection }
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    if ($script:Scanned) { foreach ($copy in (Get-TickIndex).Copies.GetEnumerator()) { if ($copy.Value.Member.Delete -and -not $copy.Value.Member.Locked) { [void]$set.Add($copy.Key) } } }
    $script:SelectionSeq++
    $script:Selection = [pscustomobject]@{ ScanId = $scanId; Set = $set }
    return $script:Selection
}

# The ticked keys of copies that are still listed (a removed one drops out), or only "nothing changed" when the tab
# already has this version ($Since).
function Get-TicksReply([int]$Since = -1) {
    # No results, or a scan under way (its results are not there yet): no ticks, and none built from half a list for the
    # new scan. A tab takes ticks only for the results it shows, so it keeps its own meanwhile.
    if (-not $script:Scanned -or (Test-ScanRunning)) { return [pscustomobject]@{ Seq = $script:SelectionSeq; ScanId = ''; Keys = @() } }
    $selection = Get-Selection
    if ($Since -eq $script:SelectionSeq) { return [pscustomobject]@{ Seq = $script:SelectionSeq; ScanId = $selection.ScanId; Same = $true } }
    $copies = (Get-TickIndex).Copies
    $keys = @(foreach ($key in $selection.Set) { if ($copies.ContainsKey($key)) { $key } })
    return [pscustomobject]@{ Seq = $script:SelectionSeq; ScanId = $selection.ScanId; Keys = $keys }
}

# POST /api/ticks (the Duplicates tab) and /api/photo-ticks (the review tab): { scanId, changes: [{ key, on }] }, in
# order. A copy that is locked or not listed is never ticked, and a tick that would leave no copy of a row is refused,
# as on the page. Answers with all the ticks; Refused lists the changes that were not made.
function Set-Ticks($Payload) {
    if (-not $script:Scanned) { return [pscustomobject]@{ Error = 'There are no results.' } }
    if (Test-ScanRunning) { return [pscustomobject]@{ Error = 'A scan is running: ticks wait until it finishes.' } }
    $selection = Get-Selection
    if ([string]$Payload.scanId -cne $selection.ScanId) { $reply = Get-TicksReply; $reply | Add-Member -NotePropertyName Error -NotePropertyValue 'These ticks are for other results: reload the page.'; return $reply }
    $copies = (Get-TickIndex).Copies
    $refused = New-Object 'System.Collections.Generic.List[string]'
    $changed = $false
    foreach ($change in @($Payload.changes)) {
        if (-not $change) { continue }
        $key = [string]$change.key
        $copy = $null
        if (-not $copies.TryGetValue($key, [ref]$copy) -or $copy.Member.Locked) { [void]$refused.Add($key); continue }
        if ([bool]$change.on) {
            if ($selection.Set.Contains($key)) { continue }
            # At least one copy of every row stays: a locked one, or one not ticked (a folder inside another may go).
            if ($copy.Group.Kind -ne 'contained') {
                $staying = @($copy.Group.Members | Where-Object { $_.Locked -or ([string]$_.Path -cne [string]$copy.Member.Path -and -not $selection.Set.Contains([string]$copy.Group.Id + '|' + [string]$_.Path)) })
                if (-not $staying.Count) { [void]$refused.Add($key); continue }
            }
            [void]$selection.Set.Add($key); $changed = $true
        } elseif ($selection.Set.Remove($key)) { $changed = $true }
    }
    if ($changed) { $script:SelectionSeq++ }
    $reply = Get-TicksReply
    $reply | Add-Member -NotePropertyName Refused -NotePropertyValue @($refused.ToArray())
    return $reply
}
