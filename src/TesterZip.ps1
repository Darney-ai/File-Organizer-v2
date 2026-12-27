# ---------------------------------------------------------------- testing data: one zip for a tester to send us
# Testers press "Collect testing data" and send us the zip it makes; the organizer itself uploads or sends nothing.
# It works whether or not a scan finished, since a failed or stopped scan is what we most need to see.
# Names stay on the tester's computer: every folder and file name in the zip is replaced by a code (N1, N2...) in
# every file it reaches, the user name by USER and the computer name by COMPUTER. The same name gets the same code
# everywhere, so rows still line up. The key that turns the codes back into names is saved next to the zip, never
# in it, so the tester can look up any code we ask about. Names the organizer's own default lists know (Desktop,
# Games, bin, New folder, IMG_1234...) stay readable: they say nothing about the tester. The copies are made from
# the files' own text (decoded first: HTML entities, JSON escapes), so a name cannot slip through in another form.
# Left out: the hash cache and an unfinished scan's file lists, which list every file found, the tables of saved
# results that were not loaded (their names are not known), and any other file in Data that is not taken on purpose
# (each named in the README, with its names coded); older logs and reports and the saved copies of a scan are only
# counted there. Volume serial numbers get codes too (VOL1...). A JSON file broken by hand is coded line by line,
# with every word outside its strings coded as well.

$script:TestingZip = $null

# Whether the zip would hold more than the settings, facts about this PC and the first lines of this run's log: the page
# shows "Collect testing data" on its first and scanning screens only then (always on the results screen). Looked for
# once, at start (Find-EarlierTestingData): a log of an earlier run, saved results, or a scan's record or saved progress
# in Data. Kept current as it happens: a scan started in this run, results shown, a warning or an error in this run's
# log (Write-Log notes it). No file is read for it after start. Errors of the page itself the page counts on its own.
$script:TestingEarlier = $null
$script:ScanThisRun = $false
function Find-EarlierTestingData {
    $own = [IO.Path]::GetFileName($script:LogPath)
    foreach ($log in @(Get-ChildItem -LiteralPath $script:ReportFolder -Filter 'FileOrganizer-*.log' -File -ErrorAction SilentlyContinue)) {
        if ($log.Name -match '^FileOrganizer-\d{8}-\d{6}\.log$' -and $log.Name -ne $own) { return $true }
    }
    foreach ($path in @((Join-Path $script:ResultsPath 'meta.json'), $script:LastScanPath, $script:ScanStatePath)) {
        if (Test-Path -LiteralPath $path) { return $true }
    }
    return $false
}
function Test-TestingWorth {
    if ($null -eq $script:TestingEarlier) { $script:TestingEarlier = Find-EarlierTestingData }
    return [bool]($script:TestingEarlier -or $script:ScanThisRun -or $script:Scanned -or $script:LogProblem -or (Test-ScanRunning))
}

# The coder is compiled the first time testing data is collected, so starting the organizer takes no longer.
function Initialize-NameCoder {
    if ('OrganizerNameCoder' -as [type]) { return }
    Add-Type -LiteralPath (Join-Path $script:AppRoot 'csharp\OrganizerNameCoder.cs')
}

# The words of the organizer's own default settings file: names of settings, default values and notes.
function Get-DefaultSettingsWords {
    $ordered = [ordered]@{ _about = $script:SettingsAbout }
    foreach ($name in @($script:DefaultSettings.Keys | Sort-Object)) { $ordered[$name] = $script:DefaultSettings[$name] }
    $words = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($word in [OrganizerNameCoder]::JsonStrings((ConvertTo-SettingsJson $ordered))) { [void]$words.Add($word) }
    return , $words
}

# The literal parts of a PowerShell string: what $(...), $name and ${name} in it hold is code, left out (spaces in
# its place), but a string inside that code is text again. Its escapes (`n, `t) are left out too.
function Get-StringTexts($Token) {
    $escapes = if (([string]$Token.Kind) -like '*Expandable') { '`.' } else { '(?!)' }
    if (-not $Token.NestedTokens) { return , ([string]$Token.Text -replace $escapes, ' ') }
    $text = [string]$Token.Text
    $start = $Token.Extent.StartOffset
    $literal = New-Object Text.StringBuilder
    $done = 0
    $inner = foreach ($nested in $Token.NestedTokens) {
        $from = [Math]::Max($done, $nested.Extent.StartOffset - $start)
        if ($from -gt $done) { [void]$literal.Append($text, $done, $from - $done) }
        [void]$literal.Append(' ')
        $done = [Math]::Max($done, [Math]::Min($text.Length, $nested.Extent.EndOffset - $start))
        $nestedKind = [string]$nested.Kind
        if ($nestedKind -eq 'StringLiteral' -or $nestedKind -eq 'StringExpandable' -or $nestedKind -like 'HereString*') { Get-StringTexts $nested }
    }
    if ($done -lt $text.Length) { [void]$literal.Append($text, $done, $text.Length - $done) }
    return @(($literal.ToString()) -replace $escapes, ' ') + @($inner)
}

# The texts of the page's script: what is quoted in it, without its comments and without what ${...} holds in a
# template. A run of code taken as a text (a quote in a regular expression would put the quotes out of step) is
# left out by its code signs, and a word on its own is a class, a tag or a key ('chip', 'tr', 'muted'), not a text.
# Nor is a class list ({ class: 'muted small' }, el.className = ...) or 'use strict', though they hold a space.
function Get-ScriptTexts([string]$Script) {
    $Script = [regex]::Replace($Script, '(?:(?<=[{,]\s*)class|\.className)\s*[:=]\s*(?:''[^''\\\r\n]*''|"[^"\\\r\n]*"|[^,;{}()\r\n''"])*', {
        param($match) [regex]::Replace($match.Value, '''[^''\\\r\n]*''|"[^"\\\r\n]*"', "''") })
    $pieces = '//[^\n]*|/\*[\s\S]*?\*/|"(?:[^"\\\r\n]|\\.)*"|''(?:[^''\\\r\n]|\\.)*''|`(?:[^`\\]|\\[\s\S])*`|[^"''`/]+|/'
    foreach ($piece in [regex]::Matches($Script, $pieces)) {
        $text = $piece.Value
        $first = $text[0]
        if ($first -ne '"' -and $first -ne "'" -and $first -ne '`') { continue }
        if ($text -match '^([''"])use strict\1$') { continue }
        if ($first -eq '`') { $text = [regex]::Replace($text, '\$\{(?:[^{}]|\{[^{}]*\})*\}', ' ') }
        if ($text -match '=>|\w\(|\)\s*[{;]|\s\+\s|[=!]==|&&|\|\|') { continue }
        if ($text.Substring(1, $text.Length - 2).Trim() -notmatch '\s') { continue }
        Get-ProseText $text
    }
}

# What of a text the organizer shows: of HTML only the text and its title, alt, placeholder, aria-label and value
# (no tags, styles, scripts, class names or entities), nothing of a word with code signs and no space around it
# ("child-member", "List[string]", "\d{3}(canon|nikon)": a class, a type name or a pattern; a label such as
# "LOCKED:" or "(paused)" stays, a pattern "photos?" or a call "run();" does not), nothing of a regular expression
# ("^copy of\s", "\d\d", "\bssn"; a path such as "Reports\Baselines" in a text stays, " \Data" reads as "\D"),
# nothing of a registry key ("HKLM:\SOFTWARE\..."), of an HTTP header or a content type ("text/html; charset=utf-8")
# and nothing of a style ("flex-basis:100%;margin:4px 0 0").
function Get-ProseText([string]$Text) {
    $Text = [regex]::Replace($Text, '&#?\w+;', ' ')
    if ($Text -match '</?[A-Za-z][^<>]*>') {
        $Text = [regex]::Replace($Text, '(?is)<script\b[^>]*>.*?</script>|<style\b[^>]*>.*?</style>|<!--.*?-->', ' ')
        $values = foreach ($match in [regex]::Matches($Text, '(?i)\s(?:title|alt|placeholder|aria-label|value)\s*=\s*(?:"([^"]*)"|''([^'']*)'')')) {
            if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
        }
        $Text = [regex]::Replace($Text, '</?[A-Za-z][^<>]*>', ' ') + ' ' + ($values -join ' ')
    }
    $core = $Text.Trim().Trim([char[]]"'`"``").Trim()
    $word = ($core -replace '^\((\w+)\)$', '$1').TrimEnd([char[]]':,.!')
    if ($word -notmatch '\s' -and $word -match '[\\()\[\]{}|^$*+?=;:#/<>]|\w[.\-]\w') { return }
    if ($core -cmatch '\\[sdwbSDWB](?:[+*?{)\]|\\]|$)|(?:^|[\s(|^])\\[sdwbSDWB]|\(\?[:=!<imnsx-]|\[\^|^\^|\bHK(?:LM|CU|CR|U|CC):\\') { return }
    if ($core -cmatch '\bHTTP/\d|^(?:application|text|image|audio|video|font|multipart)/[\w.+-]+(?:;\s*[\w-]+=[\w.-]+)*$') { return }
    if ($core -cmatch '^[a-z-]+:[^\s;:][^;]*(?:;\s*[a-z-]+:[^\s;:][^;]*)*;?$') { return }
    return $Text
}

# The text the organizer writes: its strings, and in the page it holds (a here-string) only the quoted texts of its
# script and the text of its HTML (see Get-ProseText). Never its comments (names given as examples) or its code
# (variables, Math.Max, what $(...) in a string holds, the page's script and styles, class and type names).
# Worked out once for each version of the file (about a second).
$script:OrganizerWordsCache = @{}
function Get-OrganizerWordsText([string]$Path) {
    $cacheKey = $Path + '|' + [IO.File]::GetLastWriteTimeUtc($Path).Ticks
    if ($script:OrganizerWordsCache.ContainsKey($cacheKey)) { return $script:OrganizerWordsCache[$cacheKey] }
    $tokens = $null; $errors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $parts = foreach ($token in @($tokens)) {
        $kind = [string]$token.Kind
        $string = $kind -eq 'StringLiteral' -or $kind -eq 'StringExpandable'
        if (-not $string -and $kind -notlike 'HereString*') { continue }
        # C# (Add-Type, in a here-string or a one-line string) is left out whole: its texts never reach a file, and its
        # character literals ('"') would pair quotes across its code.
        if ($token.Text -match '(?m)^\s*using System|DllImport\(|\bpublic\s+(?:static\s+|sealed\s+)*(?:class|struct|extern)\s') { continue }
        if ($string) { foreach ($part in (Get-StringTexts $token)) { Get-ProseText $part }; continue }
        $text = (Get-StringTexts $token) -join "`n"
        if ($text -notmatch '(?i)<!DOCTYPE html|<html') { Get-ScriptTexts $text; continue }
        foreach ($block in [regex]::Matches($text, '(?is)<script\b[^>]*>(.*?)</script>')) { Get-ScriptTexts $block.Groups[1].Value }
        Get-ProseText ([regex]::Replace($text, '(?is)<script\b[^>]*>.*?</script>', ' '))
    }
    $script:OrganizerWordsCache[$cacheKey] = $parts -join "`n"
    return $script:OrganizerWordsCache[$cacheKey]
}

# The organizer is in several files (step 19): the words of its own text come from every part that holds texts: the
# script parts and the page. The C# is left out, as it always was.
function Get-OrganizerAllWordsText([string]$Path) {
    $texts = New-Object 'System.Collections.Generic.List[string]'
    [void]$texts.Add((Get-OrganizerWordsText $Path))
    foreach ($part in @($script:SourceParts)) { if ($part -and (Test-Path -LiteralPath $part -PathType Leaf)) { [void]$texts.Add((Get-OrganizerWordsText $part)) } }
    $page = if ($script:AppRoot) { Join-Path $script:AppRoot 'web\index.html' } else { $null }
    if ($page -and (Test-Path -LiteralPath $page -PathType Leaf)) { [void]$texts.Add((Get-OrganizerPageWordsText $page)) }
    return $texts -join "`n"
}

# The words of the page file: its text, and the quoted texts of its script (as for the page in the old single file).
function Get-OrganizerPageWordsText([string]$Path) {
    $cacheKey = $Path + '|' + [IO.File]::GetLastWriteTimeUtc($Path).Ticks
    if ($script:OrganizerWordsCache.ContainsKey($cacheKey)) { return $script:OrganizerWordsCache[$cacheKey] }
    $text = [IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false)))
    $parts = foreach ($block in [regex]::Matches($text, '(?is)<script\b[^>]*>(.*?)</script>')) { Get-ScriptTexts $block.Groups[1].Value }
    $parts = @($parts) + @(Get-ProseText ([regex]::Replace($text, '(?is)<script\b[^>]*>.*?</script>', ' ')))
    $script:OrganizerWordsCache[$cacheKey] = $parts -join "`n"
    return $script:OrganizerWordsCache[$cacheKey]
}

# One fingerprint for all the parts (the entry script alone says little): the hash of their hashes, in loading order.
function Get-OrganizerPartsHash {
    $hashes = foreach ($part in @($script:PartFiles)) { if ($part -and (Test-Path -LiteralPath $part -PathType Leaf)) { (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash } }
    if (-not $hashes) { return $null }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($hashes -join '|')))) -replace '-', '') } finally { $sha.Dispose() }
}

function New-NameCoder {
    Initialize-NameCoder
    $coder = New-Object OrganizerNameCoder
    $defaults = $script:DefaultSettings
    # Readable: names from the organizer's default lists (words a tester adds to the settings are hidden instead).
    foreach ($listName in @('ProtectedSegments', 'ProtectedFolderNames', 'SkipAtDriveRoot', 'JunkFiles', 'NeverRemoveNames', 'ProjectFolderMarkers', 'ProjectFileMarkers', 'GameFolderMarkers', 'ProgramBinFolders')) {
        foreach ($item in (Get-LanguageItems $defaults[$listName])) { $coder.AddReadable($item) }
    }
    # A pattern reads a name as the organizer's own only where the pattern's own part is the whole name: what its free
    # part stands for (the \w* after a camera folder's "100APPLE", the * of "goggame-*.info") may be anything, so the
    # coder's copies of these patterns leave it out, and "100APPLE_Olena" or "goggame-Olena.info" is coded like any name.
    $fixedPart = { param([string[]]$Items) [string[]]@($Items | ForEach-Object { $_ -replace '(?<!\\)(?:\\w|\.)[*+]\??', '' }) }
    foreach ($marker in (Get-LanguageItems $defaults.GameFileMarkers)) {
        if ($marker -match '[*?]') { $coder.AddReadablePattern((New-RuleRegex @([regex]::Escape($marker).Replace('\*', '').Replace('\?', '.')) '^' '$')) }
        else { $coder.AddReadable($marker) }
    }
    foreach ($listName in @('GameLibraryNames', 'AppLibraryNames', 'GameDataFolders')) {
        foreach ($tail in (Get-LanguageItems $defaults[$listName])) { foreach ($part in $tail.Split('\')) { $coder.AddReadable($part) } }
    }
    $coder.AddReadablePattern((& $script:RuleRegexBuilders.GenericNames (& $fixedPart (Get-LanguageItems $defaults.GenericNames))))
    $coder.AddReadablePattern((& $script:RuleRegexBuilders.LibraryNames (& $fixedPart (Get-LanguageItems $defaults.LibraryNames))))
    # Names a camera or a phone made up (IMG_1234, 20190615_142233); a bare long number is not one: it may be a phone number.
    $coder.AddReadablePattern((New-Object regex ('(?i)(?=.*\p{L})' + $defaults.MachineNamePattern)))
    $coder.AddReadablePattern([regex]'^\d{8}_\d{6}$')
    $coder.SetCopyMark((& $script:RuleRegexBuilders.CopyNamePatterns $defaults.CopyNamePatterns))
    foreach ($name in $script:Categories) { $coder.AddReadable($name) }
    # Windows' own folders and drive names; the organizer's own folders, files and the words it writes in its tables.
    foreach ($name in @('Users', 'Public', 'Default', 'Default User', 'All Users', 'AppData', 'Local', 'LocalLow', 'Roaming', 'Temp', 'Desktop', 'Documents',
            'Downloads', 'Pictures', 'Music', 'Videos', 'Favorites', 'Links', 'Contacts', 'Searches', 'Saved Games', '3D Objects', 'OneDrive', 'ProgramData',
            'Program Files', 'Program Files (x86)', 'Windows', 'System32', 'SysWOW64', 'Microsoft', 'Start Menu', 'Startup', 'Recent', 'Local Disk',
            'New Volume', 'System Reserved', 'Recovery',
            'Reports', 'Data', 'results', 'scan-state', 'scan-state.tmp', 'Baselines', 'Testing data', 'FileOrganizer', 'FileOrganizer Reports', 'Organizer',
            'Organize-Files.ps1', 'Organize-Files.settings.json', 'Organize-Files.Tests.ps1', 'Start File Organizer.bat', 'Run-File-Organizer.bat', 'hash-cache.tsv', 'last-scan.json',
            'README.txt', 'run-info.json',
            'All', 'App', 'Game', 'ask', 'blocked', 'contained', 'container', 'copy', 'done', 'enumerate', 'failed', 'files', 'folders', 'hash',
            'identical', 'inside', 'keep', 'move', 'moving', 'nodest', 'overlap', 'pair', 'pairA', 'pairB', 'partial', 'paused', 'restore', 'review',
            'running', 'same_content', 'same_files', 'alias', 'skip', 'sorted', 'tie', 'True', 'False')) { $coder.AddReadable($name) }
    $coder.AddReadablePattern([regex]'(?i)^(FileOrganizer(-(Duplicates|Moves))?-\d{8}-\d{6}\.(log|txt)|Scan-Report-\d{8}-\d{4}(-duplicates)?\.(html|csv)|Scan-\d{8}-\d{4}(-\d+)?|Decisions-(Duplicates|Moves)-\d{8}-\d{6}\.csv|Selected-Duplicates-\d{8}-\d{6}\.csv|Testing-data-\d{8}-\d{6}(-\d+)?(\.zip| - KEY, keep it, do not send\.txt)|\d{8}-\d{4,6}|(files|dirs|dots|groups|members|snapshots|matches|differing|onlyinother)\.tsv|(meta|summary|roles|moving)\.json|keep-in-place\.json(\.bak|\.tmp)?|hash-cache\.tsv\.tmp|results(\.tmp)?|scan-state(\.tmp)?|Profile folders from [A-Za-z])$')
    # Settings the organizer no longer uses: their names stay readable in its notes about them.
    foreach ($name in @($script:RetiredSettings.Keys)) { $coder.AddReadable([string]$name) }
    # A file keeps its extension (N12.jpg) when it is one of these; any other ending is hidden with the name.
    $common = @('.dll', '.sys', '.dat', '.bin', '.tmp', '.bak', '.log', '.ini', '.cfg', '.conf', '.json', '.xml', '.yml', '.yaml', '.tsv', '.html', '.htm',
        '.css', '.js', '.py', '.cs', '.java', '.c', '.cpp', '.h', '.zip', '.rar', '.7z', '.gz', '.tar', '.cab', '.lnk', '.url', '.db', '.sqlite', '.info',
        '.sav', '.fsb', '.bik', '.bnk', '.wem', '.pdb', '.manifest', '.config', '.dmp', '.reg', '.vbs', '.psm1', '.psd1', '.apk', '.jar', '.class', '.otf',
        '.ttf', '.woff', '.m3u', '.cue', '.srt', '.sub', '.nfo', '.torrent', '.eml', '.msg', '.ics', '.vcf', '.xps', '.psd', '.ai', '.eps', '.blend',
        '.fbx', '.obj', '.stl', '.mdf', '.ldf', '.vhd', '.vhdx', '.img', '.dmg')
    foreach ($extension in @($script:CategoryExtensions.Values | ForEach-Object { $_ }) + @($script:AssetExtensions) + @(Get-LanguageItems $defaults.ProjectExtensions) + $common) {
        $coder.AddExtension([string]$extension)
    }
    # The organizer's own text with a backslash (default regular expressions, "steamapps\common") stays as it is, and
    # its default words stay readable in the list of effective settings of any log; other words there are coded.
    $defaultWords = Get-DefaultSettingsWords
    foreach ($word in $defaultWords) { $coder.AddProtected($word); $coder.AddDefaultWord($word) }
    # Each setting's own defaults: a default word of one setting typed into another ("Summer" in NeverRemoveNames) is
    # the tester's own there.
    foreach ($name in @($defaults.Keys)) {
        $coder.AddSettingDefault([string]$name, $null)
        foreach ($item in (Get-LanguageItems $defaults[$name])) { $coder.AddSettingDefault([string]$name, [string]$item) }
        if ($defaults[$name] -is [Collections.IDictionary]) { foreach ($language in $defaults[$name].Keys) { $coder.AddSettingDefault([string]$name, [string]$language) } }
    }
    # The Windows profile folders the organizer groups (Desktop, Documents...): readable wherever they are listed.
    foreach ($name in $script:ProfileFolderNames) { $coder.AddReadable([string]$name) }
    # Language and region names (en-US, uk-UA): what Windows and the browser report, and the folders programs keep
    # their translations in ("en-us"). They say nothing about the tester, in any case.
    foreach ($culture in [Globalization.CultureInfo]::GetCultures([Globalization.CultureTypes]::AllCultures)) { if ($culture.Name.Contains('-')) { $coder.AddReadable($culture.Name) } }
    # The organizer's own words, from its script: one spelled its way is not a known name spelled otherwise.
    $ownScript = if ($script:OrganizerFiles.Count -and (Test-Path -LiteralPath $script:OrganizerFiles[0] -PathType Leaf)) { $script:OrganizerFiles[0] } else { $script:AppScript }
    if ($ownScript -and (Test-Path -LiteralPath $ownScript -PathType Leaf)) { $coder.AddOwnWords((Get-OrganizerAllWordsText $ownScript)) }
    # The names of the organizer's own files (step 19) are as readable as Organize-Files.ps1 is: each whole file name
    # (Scan.ps1, index.html) and each file's place in the organizer's folder (src\Scan.ps1) where it stands whole (see
    # AddOwnPlace). Not the bare words (Scan, Settings, web): a tester's own folder with one of those names is hidden
    # like any other.
    foreach ($partFile in @($script:PartFiles)) {
        $leaf = [IO.Path]::GetFileName($partFile)
        $coder.AddReadable($leaf)
        $place = (Split-Path -Leaf (Split-Path -Parent $partFile)) + '\' + $leaf
        $coder.AddOwnPlace($place)
        $coder.AddOwnPlace($place.Replace('\', '/'))
    }
    # Names of settings and of languages ("en", "ua"...) are the organizer's own words too.
    foreach ($key in @($defaults.Keys) + @('_about')) {
        $coder.AddReadable([string]$key)
        if ($defaults[$key] -is [Collections.IDictionary]) { foreach ($language in $defaults[$key].Keys) { $coder.AddReadable([string]$language) } }
    }
    # Who the tester is: hidden wherever it turns up, in any case.
    foreach ($userName in @($env:USERNAME, [Environment]::UserName, $(if ($env:USERPROFILE) { Split-Path -Leaf $env:USERPROFILE }))) {
        if ($userName) { [void]$coder.AddForced([string]$userName, 'USER') }
    }
    if ($env:COMPUTERNAME) { [void]$coder.AddForced($env:COMPUTERNAME, 'COMPUTER') }
    foreach ($domain in @($env:USERDOMAIN, $env:USERDNSDOMAIN)) {
        if ($domain -and $domain -ne $env:COMPUTERNAME -and $domain -ne 'WORKGROUP') { [void]$coder.AddForced($domain, 'DOMAIN') }
    }
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        try { if ($drive.DriveType -ne 'Network' -and $drive.IsReady -and $drive.VolumeLabel -and -not $coder.IsPlainReadable($drive.VolumeLabel)) { [void]$coder.AddForced($drive.VolumeLabel, $null) } } catch {}
    }
    # Volume serial numbers (the Volume column, "F: 1A2B3C4D"): each gets a code, VOL1, VOL2... The drives here now, the
    # ones this session looked up, and the ones of the results in memory; the tables in the zip add any other they hold.
    try { foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -OperationTimeoutSec 15 -ErrorAction Stop)) { if ($disk.VolumeSerialNumber) { [void]$coder.AddSerial([string]$disk.VolumeSerialNumber) } } } catch {}
    $volumes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($id in @($script:VolumeIds.Values)) { if ($id) { [void]$volumes.Add([string]$id) } }
    if ($null -ne $script:DupGroups) { foreach ($group in $script:DupGroups) { foreach ($member in $group.Members) { if ($member.Volume) { [void]$volumes.Add([string]$member.Volume) } } } }
    foreach ($volume in $volumes) { if ($volume -match '^\S+\s([0-9A-Fa-f]{8})$') { [void]$coder.AddSerial($Matches[1]) } }
    # The tester's own words in the settings file (names never to remove, their own patterns, notes): hidden too, also
    # a word that only a pattern reads as generic ("100APPLE_Olena").
    if (Test-Path -LiteralPath $script:SettingsPath -PathType Leaf) {
        $settingsText = [OrganizerNameCoder]::ReadText($script:SettingsPath)
        foreach ($word in [OrganizerNameCoder]::JsonStrings($settingsText)) {
            if (-not $defaultWords.Contains($word) -and $word -notmatch '^[A-Za-z]:?\\?$' -and -not $coder.IsPlainReadable($word)) { [void]$coder.AddForced($word, $null) }
        }
        # Setting by setting too, where the file reads: a default word of another setting ("Summer" in NeverRemoveNames)
        # is the tester's own there. Read as the organizer reads it (notes "_note" and "_Note" side by side, a setting's
        # name in any case), else as plain JSON.
        $parsed = try { [OrganizerJson]::Parse($settingsText) } catch { try { $settingsText | ConvertFrom-Json -ErrorAction Stop } catch { $null } }
        $settingValues = @()
        if ($parsed -is [Collections.IDictionary]) { $settingValues = @($parsed.Keys | ForEach-Object { , @([string]$_, $parsed[$_]) }) }
        elseif ($parsed -is [Management.Automation.PSCustomObject]) { $settingValues = @($parsed.PSObject.Properties | ForEach-Object { , @($_.Name, $_.Value) }) }
        foreach ($setting in $settingValues) {
            foreach ($word in [OrganizerNameCoder]::JsonStrings((ConvertTo-Json -InputObject $setting[1] -Depth 8 -Compress))) {
                if ($word -notmatch '^[A-Za-z]:?\\?$' -and -not $coder.IsSettingDefault($setting[0], $word) -and -not $coder.IsPlainReadable($word)) { [void]$coder.AddForced($word, $null) }
            }
        }
    }
    # The list of folders not to move, its copy from before the last change and a write that did not finish (step 11):
    # their paths are learned, and every other word in them that is not the organizer's (a note, a name it does not
    # know) is hidden. A broken file is read for its strings all the same. The organizer's own note in it ("…with each \
    # written \\") stays as it is: its backslashes are not paths.
    $coder.AddProtected($script:KeepInPlaceAbout)
    # As it stands in a file that is not valid JSON, where each line is coded as it is written: escaped.
    $coder.AddProtected($script:KeepInPlaceAbout.Replace('\', '\\').Replace('"', '\"'))
    foreach ($keepFile in @($script:KeepInPlacePath, ($script:KeepInPlacePath + '.bak'), ($script:KeepInPlacePath + '.tmp'))) {
        if (-not (Test-Path -LiteralPath $keepFile -PathType Leaf)) { continue }
        try {
            foreach ($word in [OrganizerNameCoder]::JsonStrings([OrganizerNameCoder]::ReadText($keepFile))) {
                if ($word -eq $script:KeepInPlaceAbout -or $word -match '^[A-Za-z]:?$' -or $coder.IsPlainReadable($word)) { continue }
                if ($word -match '^([A-Za-z]:\\|\\\\)') { $coder.LearnPath($word); continue }
                [void]$coder.AddForced($word, $null)
            }
        } catch {}
    }
    return $coder
}

# Names the organizer holds in memory: learned first, so a name is known wherever it turns up in the files.
function Add-KnownNames($Coder) {
    foreach ($path in @($script:ScanRoots) + @($script:OrganizerFiles) + @($script:ReportFolder, $script:LogPath, $script:SettingsPath, $script:ResultsPath,
            $script:HashCachePath, $script:ScanReportPath, $script:SavedScanPath, $script:AppScript, $env:USERPROFILE, $env:TEMP, $script:KeepInPlacePath,
            $script:MoveJournalPath, $script:LastScanPath, $script:ScanStatePath)) {
        if ($path) { $Coder.LearnPath([string]$path) }
    }
    # The folders not to move (now and when the scan started), the Windows installations met, the chosen folders' roles and
    # group items (step 8), and a move under way (step 9): its items, and the original, the copy and the folder it copies into.
    foreach ($list in @($script:KeepInPlace, $script:ScanKeepFolders, $script:InstallRoots, $script:RoleOverrides.Keys)) {
        if ($null -eq $list) { continue }
        foreach ($path in $list) { if ($path) { $Coder.LearnPath([string]$path) } }
    }
    foreach ($list in @($script:RootRoles, $script:GroupTops)) {
        if ($null -eq $list) { continue }
        foreach ($item in $list) { if ($item -and $item.Path) { $Coder.LearnPath([string]$item.Path) } }
    }
    if ($script:ApplyJob) {
        foreach ($entry in @($script:ApplyJob.Entries)) { if ($entry -and $entry.Top) { $Coder.LearnPath([string]$entry.Top.Path); $Coder.LearnPath([string]$entry.Destination) } }
        $copy = $script:ApplyJob.Copy
        if ($copy) { foreach ($path in @($copy.Source, $copy.Target, $copy.Temp, $copy.Parked)) { if ($path) { $Coder.LearnPath([string]$path) } } }
    }
    # Plain foreach: Windows PowerShell 5.1 fails with "Argument types do not match" on @() of a List taken out of an array.
    foreach ($list in @($script:Tops, $script:AppUnits, $script:DotItems, $script:Skipped, $script:EmptyFolders)) {
        if ($null -eq $list) { continue }
        foreach ($item in $list) { if ($item -and $item.PSObject.Properties['Path']) { $Coder.LearnPath([string]$item.Path) } }
    }
    # Names below a duplicate folder, written without the folder: its file list, the files that differ, those only in the other one.
    if ($null -ne $script:DupGroups) {
        foreach ($group in $script:DupGroups) {
            foreach ($member in $group.Members) { if ($member.Snapshot) { foreach ($key in $member.Snapshot.Keys) { $Coder.LearnPath([string]$key) } } }
            foreach ($list in @($group.Differing, $group.OnlyInB, $group.Matches)) {
                if ($null -eq $list) { continue }
                foreach ($item in $list) { if ($item -and $item.Path) { $Coder.LearnPath([string]$item.Path) } }
            }
        }
    }
    $unfinished = Get-UnfinishedScan
    if ($unfinished) { foreach ($root in @($unfinished.Roots)) { $Coder.LearnPath([string]$root) } }
}

# The model of a disk as its maker names it. A virtual or Storage Spaces disk has only the name it was given, which
# may be the tester's own text: it is shown as "virtual disk". A disk with no model gives its own name, marked
# ModelIsName so the zip gives it a code (the mark is not kept in the zip).
function Get-DiskModel($Disk) {
    if (-not $Disk) { return [ordered]@{ Model = $null } }
    $bus = [int]$Disk.BusType
    if ($bus -eq 16) { return [ordered]@{ Model = 'Storage Spaces disk' } }
    if ($bus -eq 14 -or $bus -eq 15) { return [ordered]@{ Model = 'virtual disk' } }
    $model = if ($Disk.PSObject.Properties['Model']) { ([string]$Disk.Model).Trim() } else { '' }
    if ($model) { return [ordered]@{ Model = $model } }
    $name = if ($Disk.PSObject.Properties['FriendlyName']) { ([string]$Disk.FriendlyName).Trim() } else { '' }
    if ($name) { return [ordered]@{ Model = $name; ModelIsName = $true } }
    return [ordered]@{ Model = $null }
}

# Hides the drives' own names in what the zip says about them: each gets its code, which it keeps in any case
# elsewhere, and its mark is taken off. Not forced: a plain name ("Disk") would hide the organizer's own word too.
function Hide-DriveNames($Coder, $Drives) {
    foreach ($drive in @($Drives)) {
        if (-not $drive -or -not $drive.PSObject.Properties['ModelIsName']) { continue }
        if ($drive.ModelIsName -and $drive.Model) { $drive.Model = $Coder.CodeName([string]$drive.Model) }
        $drive.PSObject.Properties.Remove('ModelIsName')
    }
}

# Bus and media type of each drive letter, read in one pass (the Storage cmdlets take seconds for each drive).
function Get-DriveHardware {
    $result = @{}
    try {
        $namespace = 'root\Microsoft\Windows\Storage'
        $disks = @{}; $media = @{}
        foreach ($disk in @(Get-CimInstance -Namespace $namespace -ClassName MSFT_Disk -OperationTimeoutSec 15 -ErrorAction Stop)) { $disks[[string]$disk.Number] = $disk }
        foreach ($physical in @(Get-CimInstance -Namespace $namespace -ClassName MSFT_PhysicalDisk -OperationTimeoutSec 15 -ErrorAction Stop)) { $media[[string]$physical.DeviceId] = $physical }
        $busNames = @{ 1 = 'SCSI'; 3 = 'ATA'; 7 = 'USB'; 8 = 'RAID'; 9 = 'iSCSI'; 10 = 'SAS'; 11 = 'SATA'; 12 = 'SD card'; 13 = 'MMC'; 14 = 'virtual'; 15 = 'virtual (file)'; 16 = 'Storage Spaces'; 17 = 'NVMe' }
        $mediaNames = @{ 3 = 'HDD'; 4 = 'SSD'; 5 = 'SCM' }
        foreach ($partition in @(Get-CimInstance -Namespace $namespace -ClassName MSFT_Partition -OperationTimeoutSec 15 -ErrorAction Stop)) {
            $letter = [int][char]$partition.DriveLetter
            if (-not $letter) { continue }
            $disk = $disks[[string]$partition.DiskNumber]; $physical = $media[[string]$partition.DiskNumber]
            $result[[string][char]$letter] = [ordered]@{
                Bus = if ($disk -and $busNames.ContainsKey([int]$disk.BusType)) { $busNames[[int]$disk.BusType] } elseif ($disk) { "bus type $($disk.BusType)" } else { $null }
                Media = if ($physical -and $mediaNames.ContainsKey([int]$physical.MediaType)) { $mediaNames[[int]$physical.MediaType] } else { $null }
            }
            foreach ($pair in (Get-DiskModel $disk).GetEnumerator()) { $result[[string][char]$letter][$pair.Key] = $pair.Value }
        }
    } catch { $result['?'] = $_.Exception.Message }
    return $result
}

# Each drive scanned and the organizer's own drive: type, file system, size and free space (no labels: a label is a name).
function Get-TestingDrives([string[]]$Roots) {
    $hardware = Get-DriveHardware
    $scanned = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($root in @($Roots)) { if ($root) { try { [void]$scanned.Add([IO.Path]::GetPathRoot([string]$root)) } catch {} } }
    $own = try { [IO.Path]::GetPathRoot($script:ReportFolder) } catch { $null }
    $drives = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in @($scanned) + @($own)) {
        if (-not $root -or @($drives | Where-Object { $_.Drive -eq $root }).Count) { continue }
        $entry = [ordered]@{ Drive = $root; Scanned = $scanned.Contains($root); HoldsOrganizer = [string]::Equals($root, $own, [StringComparison]::OrdinalIgnoreCase) }
        try {
            $info = New-Object IO.DriveInfo($root)
            $entry.Type = [string]$info.DriveType
            if ($info.IsReady) { $entry.Format = $info.DriveFormat; $entry.SizeBytes = $info.TotalSize; $entry.FreeBytes = $info.AvailableFreeSpace } else { $entry.Ready = $false }
        } catch { $entry.Type = if ($root.StartsWith('\\')) { 'network share' } else { 'unknown' }; $entry.Error = $_.Exception.Message }
        $letter = if ($root -match '^[A-Za-z]:') { $root.Substring(0, 1) } else { $null }
        if ($letter -and $hardware.ContainsKey($letter)) { foreach ($key in $hardware[$letter].Keys) { $entry[$key] = $hardware[$letter][$key] } }
        elseif ($letter) { $entry.Hardware = 'no disk partition (a subst, network or virtual drive)' }
        [void]$drives.Add([pscustomobject]$entry)
    }
    return , $drives.ToArray()
}

function Get-TestingEnvironment {
    $os = $null; $computer = $null; $current = $null; $release = $null
    try { $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 15 -ErrorAction Stop } catch {}
    try { $computer = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 15 -ErrorAction Stop } catch {}
    try { $current = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop } catch {}
    try { $release = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop).Release } catch {}
    $framework = try { [Runtime.InteropServices.RuntimeInformation]::FrameworkDescription } catch { $null }
    $consoleCodePage = try { [Console]::OutputEncoding.CodePage } catch { $null }
    $admin = try { (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { $null }
    $process = Get-Process -Id $PID
    return [ordered]@{
        Windows = [ordered]@{
            Name = if ($os) { [string]$os.Caption } else { [Environment]::OSVersion.VersionString }
            Version = if ($current -and $current.DisplayVersion) { [string]$current.DisplayVersion } elseif ($current) { [string]$current.ReleaseId } else { $null }
            Build = if ($current) { '{0}.{1}' -f $current.CurrentBuild, $current.UBR } else { [Environment]::OSVersion.Version.ToString() }
            Edition = if ($current) { [string]$current.EditionID } else { $null }
            Architecture = if ($os) { [string]$os.OSArchitecture } else { $null }
            Process64Bit = [Environment]::Is64BitProcess
        }
        PowerShell = [ordered]@{ Version = $PSVersionTable.PSVersion.ToString(); Edition = [string]$PSVersionTable.PSEdition; Host = $Host.Name }
        DotNet = [ordered]@{ Framework = $framework; Release = $release; Clr = [Environment]::Version.ToString() }
        Language = [ordered]@{ UI = (Get-UICulture).Name; Culture = (Get-Culture).Name; AnsiCodePage = [Text.Encoding]::Default.CodePage; ConsoleCodePage = $consoleCodePage; TimeZone = [TimeZoneInfo]::Local.Id }
        Computer = [ordered]@{
            Processors = [Environment]::ProcessorCount
            MemoryBytes = if ($computer) { [long]$computer.TotalPhysicalMemory } else { $null }
            FreeMemoryBytes = if ($os) { [long]$os.FreePhysicalMemory * 1024 } else { $null }
            Administrator = $admin
        }
        OrganizerProcess = [ordered]@{ MemoryBytes = $process.WorkingSet64; PeakMemoryBytes = $process.PeakWorkingSet64; RunningSince = $process.StartTime.ToString('yyyy-MM-dd HH:mm:ss') }
    }
}

function Get-OrganizerVersion {
    $path = if ($script:OrganizerFiles.Count) { $script:OrganizerFiles[0] } else { $script:AppScript }
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return [ordered]@{ Script = 'not found' } }
    $item = Get-Item -LiteralPath $path
    # Last changed: the newest of all its files (since step 19 the entry script alone says little), and which one.
    $newest = @(@($item) + @($script:PartFiles | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | ForEach-Object { Get-Item -LiteralPath $_ }) | Sort-Object LastWriteTimeUtc -Descending)[0]
    $newestName = if ($newest.FullName -eq $item.FullName) { $item.Name } else { (Split-Path -Leaf $newest.DirectoryName) + '\' + $newest.Name }
    return [ordered]@{ Script = $item.Name; Changed = $newest.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'); ChangedFile = $newestName; Bytes = $item.Length; Sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash; PartsSha256 = (Get-OrganizerPartsHash) }
}

# Seconds spent in each step of the last scan: from the scan in memory, else the scan report, else the saved state of
# an unfinished scan. A scan stopped after step 1 has its times only in the log.
function Get-TestingStepTimes {
    $format = { param($Seconds, $Total, [string]$Source) [pscustomobject]@{ Source = $Source; Seconds = $Seconds; TotalSeconds = $Total; Text = (Format-StepTimes $Seconds $Total) } }
    if ($script:Job) { return & $format (Get-StepSeconds) ([int](Get-ScanElapsed)) 'the scan in this session (pauses not counted)' }
    if ($script:ScanReportPath -and (Test-Path -LiteralPath $script:ScanReportPath)) {
        $match = [regex]::Match([OrganizerNameCoder]::ReadText($script:ScanReportPath), 'Time per step \(pauses not counted\): (.*?)</p>')
        if ($match.Success) { return [pscustomobject]@{ Source = 'the scan report'; Text = [Net.WebUtility]::HtmlDecode(($match.Groups[1].Value -replace '<[^>]+>', '')) } }
    }
    $metaPath = Join-Path $script:ScanStatePath 'meta.json'
    if (Test-Path -LiteralPath $metaPath) {
        try {
            $meta = ConvertFrom-Json ([OrganizerNameCoder]::ReadText($metaPath))
            $order = @('enumerate', 'partial', 'hash', 'folders')
            $seconds = [ordered]@{}
            for ($i = 0; $i -lt $order.Count; $i++) {
                $start = $meta.StepStart.($order[$i]); if ($null -eq $start) { continue }
                $end = [double]$meta.Elapsed
                for ($j = $i + 1; $j -lt $order.Count; $j++) { if ($null -ne $meta.StepStart.($order[$j])) { $end = [double]$meta.StepStart.($order[$j]); break } }
                $seconds[$order[$i]] = [int][Math]::Max(0, $end - [double]$start)
            }
            return & $format ([pscustomobject]$seconds) ([int]$meta.Elapsed) 'the saved state of the unfinished scan'
        } catch {}
    }
    return [pscustomobject]@{ Source = $null; Text = 'not known (no scan in this session, no scan report and no saved state; see the logs)' }
}

function Get-TestingScanStatus {
    $job = $script:Job
    if (Test-ScanRunning) {
        $step = @{ restore = 1; enumerate = 1; partial = 2; hash = 3; folders = 4 }[[string]$job.Phase]
        return "running, in step $step of 4$(if ($job.Paused) { ' (paused)' })"
    }
    if ($job -and $job.Phase -eq 'failed') { return "failed: $($job.Error)" }
    if ($script:Scanned) { return "finished $($script:ScanFinished)" }
    $unfinished = Get-UnfinishedScan
    if ($unfinished) { return "did not finish (started $($unfinished.Started); $($unfinished.SavedFiles) files found before it stopped)" }
    return 'no scan yet'
}

# What the page tells about the browser; only these fields, kept short.
function Get-BrowserFacts($Browser) {
    $facts = [ordered]@{}
    if (-not $Browser) { return $facts }
    foreach ($key in @('UserAgent', 'Language', 'Languages', 'Window', 'Screen', 'PixelRatio', 'TimeZone')) {
        $value = $Browser.$key
        if ($null -ne $value -and "$value" -ne '') { $text = [string]$value; $facts[$key] = if ($text.Length -gt 400) { $text.Substring(0, 400) } else { $text } }
    }
    $errors = @(@($Browser.PageErrors) | Where-Object { $_ } | Select-Object -First 50 | ForEach-Object { $text = [string]$_; if ($text.Length -gt 400) { $text.Substring(0, 400) } else { $text } })
    if ($errors.Count) { $facts['PageErrors'] = $errors }
    return $facts
}

# Packs the testing data into Reports\Testing data\Testing-data-<time>.zip, with every name coded, and saves the key
# next to it. Never overwrites: a zip or key already there gets "-2" and so on.
function New-TestingDataZip($Browser, [datetime]$Now = (Get-Date)) {
    Add-Type -AssemblyName System.IO.Compression
    # The list of folders not to move as the file has it now (a broken file shows as its error).
    Sync-KeepInPlace
    $coder = New-NameCoder
    $folder = Join-Path $script:ReportFolder 'Testing data'
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { [void](New-Item -ItemType Directory -Path $folder) }
    $name = 'Testing-data-' + $Now.ToString('yyyyMMdd-HHmmss')
    $keySuffix = ' - KEY, keep it, do not send.txt'
    $target = Join-Path $folder "$name.zip"; $keyPath = Join-Path $folder "$name$keySuffix"
    for ($copyNumber = 2; (Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $keyPath); $copyNumber++) {
        $target = Join-Path $folder "$name-$copyNumber.zip"; $keyPath = Join-Path $folder "$name-$copyNumber$keySuffix"
    }

    # What goes in: path, name in the zip, kind of text, what it is.
    $sources = New-Object 'System.Collections.Generic.List[object]'
    $add = {
        param([string]$Path, [string]$Entry, [string]$Kind, [string]$Note)
        if ($Path -and [IO.File]::Exists($Path) -and -not @($sources | Where-Object { $_.Entry -eq $Entry }).Count) { [void]$sources.Add([pscustomobject]@{ Path = $Path; Entry = $Entry; Kind = $Kind; Note = $Note }) }
    }
    $kindOf = { param([string]$Path) switch -regex ($Path) { '\.(tsv|csv)$' { 'table' } '\.json$' { 'json' } '\.html?$' { 'html' } default { 'text' } } }
    if ($script:ScanReportPath) {
        & $add $script:ScanReportPath ('reports/' + [IO.Path]::GetFileName($script:ScanReportPath)) 'html' 'the scan report (open it in a browser)'
        $csvPath = $script:ScanReportPath -replace '\.html$', '-duplicates.csv'
        & $add $csvPath ('reports/' + [IO.Path]::GetFileName($csvPath)) 'table' 'every duplicate copy, one line each'
    }
    $sessionLogs = @(Get-ChildItem -LiteralPath $script:ReportFolder -Filter 'FileOrganizer-*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^FileOrganizer-\d{8}-\d{6}\.log$' } | Sort-Object Name -Descending | Select-Object -First 10)
    $scanLog = try { Find-ScanLog } catch { $null }
    foreach ($log in @($script:LogPath, $scanLog) + @($sessionLogs | ForEach-Object { $_.FullName })) {
        if ($log) { & $add $log ('logs/' + [IO.Path]::GetFileName($log)) 'text' 'the log of one session of the organizer' }
    }
    # What was removed, moved or exported in those sessions.
    $since = $Now.AddDays(-1)
    foreach ($log in $sources) {
        if ($log.Entry -match '^logs/FileOrganizer-(\d{8}-\d{6})\.log$') {
            # A log named in another calendar (fa-IR writes its own year, month and day) may hold a day no Gregorian
            # date has: the log still goes in, it only does not say how far back what was done is taken.
            $started = [datetime]::MinValue
            if ([datetime]::TryParseExact($Matches[1], 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$started) -and $started -lt $since) { $since = $started }
        }
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $script:ReportFolder -File -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -match '^(Decisions-\w+-\d{8}-\d{6}\.csv|Selected-Duplicates-\d{8}-\d{6}\.csv|FileOrganizer-[A-Za-z]+-\d{8}-\d{6}\.txt)$' -and $_.LastWriteTime -ge $since } | Sort-Object Name)) {
        & $add $file.FullName ('reports/' + $file.Name) (& $kindOf $file.FullName) 'what was removed, moved or exported, with the undo path of each action'
    }
    & $add $script:SettingsPath ('settings/' + [IO.Path]::GetFileName($script:SettingsPath)) 'json' 'the settings file (your own words in it are coded too)'
    & $add $script:LastScanPath 'data/last-scan.json' 'json' 'the folders chosen for the last scan, and whether it finished'
    foreach ($stateFile in @('meta.json', 'summary.json')) {
        & $add (Join-Path $script:ScanStatePath $stateFile) "data/scan-state/$stateFile" 'json' 'the saved state of an unfinished scan'
    }
    # The saved results: the organizer's own files only, and only when they were loaded, so every name in them is
    # known. Results left unloaded (saved by an older version, or broken) give only meta.json and roles.json, which are
    # read whole; their tables are named under NOT INCLUDED.
    if (Test-Path -LiteralPath $script:ResultsPath -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $script:ResultsPath -File | Sort-Object Name)) {
            $own = $file.Name -match '^((groups|members|matches|differing|snapshots|onlyinother|dots)\.tsv|(meta|roles)\.json)$'
            if ($own -and ($script:Scanned -or $file.Name -match '\.json$')) {
                & $add $file.FullName ('data/results/' + $file.Name) (& $kindOf $file.FullName) 'the saved results the page shows'
            }
        }
    }
    # The folders not to move (step 11), and the record of a move to another drive under way or cut off (step 9).
    & $add $script:KeepInPlacePath 'data/keep-in-place.json' 'json' 'the folders not to move'
    & $add ($script:KeepInPlacePath + '.bak') 'data/keep-in-place.json.bak' 'json' 'the folders not to move, before the list last changed'
    & $add ($script:KeepInPlacePath + '.tmp') 'data/keep-in-place.json.tmp' 'json' 'a change of that list whose saving did not finish'
    & $add $script:MoveJournalPath 'data/moving.json' 'json' 'a move to another drive under way (or cut off by a crash)'
    $leftOut = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $script:HashCachePath -PathType Leaf) {
        [void]$leftOut.Add("Data\hash-cache.tsv ($(Format-Bytes (Get-Item -LiteralPath $script:HashCachePath).Length)): every file the organizer has read, with its hash. It names every file on the drives scanned.")
    }
    $stateLists = @(foreach ($list in @('files.tsv', 'dirs.tsv', 'dots.tsv')) { $path = Join-Path $script:ScanStatePath $list; if (Test-Path -LiteralPath $path) { Get-Item -LiteralPath $path } })
    if ($stateLists.Count) { [void]$leftOut.Add("Data\scan-state\ $(($stateLists | ForEach-Object { $_.Name }) -join ', ') ($(Format-Bytes (($stateLists | Measure-Object Length -Sum).Sum))): every file and folder an unfinished scan has found.") }
    # Everything else in the Data folder: what a write cut off left behind (the hash cache, step 1 progress or results
    # being written), and any file this version does not know. Named here, with its names coded, never taken.
    $dataFolder = Split-Path $script:HashCachePath
    if (Test-Path -LiteralPath $dataFolder -PathType Container) {
        $taken = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($source in $sources) { [void]$taken.Add([IO.Path]::GetFullPath($source.Path)) }
        $named = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        [void]$named.Add([IO.Path]::GetFullPath($script:HashCachePath))
        foreach ($item in $stateLists) { [void]$named.Add($item.FullName) }
        foreach ($file in @(Get-ChildItem -LiteralPath $dataFolder -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            if ($taken.Contains($file.FullName) -or $named.Contains($file.FullName)) { continue }
            $relative = $file.FullName.Substring($dataFolder.TrimEnd('\').Length + 1)
            $why = switch -regex ($relative) {
                '^hash-cache\.tsv\.tmp$' { 'the hash cache, left while it was being written' }
                '^scan-state(\.tmp)?\\' { 'progress of an unfinished scan, left while it was being written' }
                '^results\.tmp\\' { 'results left while they were being written' }
                '^results\\(groups|members|matches|differing|snapshots|onlyinother|dots)\.tsv$' { "saved results that were not loaded$(if ($script:ResultsNote) { ' (saved by an older version)' }), so the names in them are not known" }
                default { 'a file this version of the organizer does not know' }
            }
            $codedPath = (@($relative.Split('\') | ForEach-Object { $coder.CodeName($_) }) -join '\')
            [void]$leftOut.Add("Data\$codedPath ($(Format-Bytes $file.Length)): $why; it may name files, so it is not taken.")
        }
    }
    # The Reports folder: only the latest logs, the last scan report and the lists since the earliest of those logs
    # go in. Older ones, the copies of a scan (Baselines) and anything else there are only counted.
    $takenReports = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($source in $sources) { [void]$takenReports.Add([IO.Path]::GetFullPath($source.Path)) }
    $otherReports = @(Get-ChildItem -LiteralPath $script:ReportFolder -File -ErrorAction SilentlyContinue | Where-Object { -not $takenReports.Contains($_.FullName) })
    if ($otherReports.Count) { [void]$leftOut.Add("Reports\ $($otherReports.Count) older logs, scan reports, lists and other files ($(Format-Bytes (($otherReports | Measure-Object Length -Sum).Sum))): they name files; ask for one by its date if it is needed.") }
    $baselines = Join-Path $script:ReportFolder 'Baselines'
    if (Test-Path -LiteralPath $baselines -PathType Container) {
        $copies = @(Get-ChildItem -LiteralPath $baselines -Directory -ErrorAction SilentlyContinue)
        $copyBytes = (@(Get-ChildItem -LiteralPath $baselines -Recurse -File -Force -ErrorAction SilentlyContinue) | Measure-Object Length -Sum).Sum
        [void]$leftOut.Add("Reports\Baselines\ $($copies.Count) saved copies of a scan ($(Format-Bytes ([long]$copyBytes))): their results and reports name files.")
    }

    # Learn every name first (tables and JSON give whole paths), then write the coded copies.
    Add-KnownNames $coder
    # The logs' lines about the settings first: what they show of the tester's own (also what was taken out of the
    # settings since) is hidden in every file.
    foreach ($source in @($sources | Where-Object { $_.Kind -eq 'text' })) { try { $coder.LearnLog($source.Path) } catch {} }
    foreach ($source in @($sources | Sort-Object { @{ table = 0; json = 1; html = 2; text = 3 }[$_.Kind] })) { try { $coder.LearnFile($source.Path, $source.Kind) } catch {} }
    $roots = @($script:ScanRoots)
    if (-not $roots.Count) { $unfinished = Get-UnfinishedScan; if ($unfinished) { $roots = @($unfinished.Roots) } }
    $steps = Get-TestingStepTimes
    $info = [ordered]@{
        Collected = $Now.ToString('yyyy-MM-dd HH:mm:ss')
        Organizer = Get-OrganizerVersion
        Scan = [ordered]@{ Status = Get-TestingScanStatus; Finished = $script:ScanFinished; FoldersChosen = @($roots); StepTimes = $steps; Progress = Get-ScanProgress; Unfinished = Get-UnfinishedScan; Summary = $(if ($script:Scanned) { (Get-OrganizerState).DupSummary } else { $null }) }
        Settings = [ordered]@{ Origin = $script:SettingsOrigin; Note = $script:SettingsNote; UnknownNames = @($script:UnknownSettings | ForEach-Object { $_.Name }); Acknowledged = [bool]$script:SettingsAcknowledged }
        # What the page shows besides the results: why saved results were not loaded, a move to another drive that was
        # cut off, the folders not to move (or why their file could not be read), a scan for duplicates only, and moving
        # or removing under way or done, and the Prevent sleep switch.
        State = [ordered]@{
            ResultsNote = $script:ResultsNote; MoveNote = $script:MoveNote
            KeepInPlace = @($script:KeepInPlace); KeepInPlaceError = $script:KeepInPlaceError; DuplicatesOnly = [bool]$script:ScanDuplicatesOnly
            Moving = Get-ApplyStatus; Removing = Get-DedupeStatus; PreventSleep = Get-PreventSleepState; PhysicalLookupError = $script:PhysicalLookupError
        }
        System = Get-TestingEnvironment
        Drives = Get-TestingDrives $roots
        Browser = Get-BrowserFacts $Browser
    }
    Hide-DriveNames $coder $info.Drives
    $infoJson = $coder.CodeJson((ConvertTo-Json -InputObject $info -Depth 8), $true)

    $partial = Join-Path $folder ("$name." + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.partial')
    $listed = New-Object 'System.Collections.Generic.List[string]'
    $failed = New-Object 'System.Collections.Generic.List[string]'
    $utf8 = New-Object System.Text.UTF8Encoding($true)
    try {
        $stream = New-Object IO.FileStream($partial, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $zip = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($source in $sources) {
                try {
                    $entry = $zip.CreateEntry($source.Entry, [IO.Compression.CompressionLevel]::Optimal)
                    try { $entry.LastWriteTime = [DateTimeOffset][IO.File]::GetLastWriteTime($source.Path) } catch {}
                    $output = $entry.Open()
                    try { $coder.CodeFile($source.Path, $source.Kind, $output) } finally { $output.Dispose() }
                    [void]$listed.Add(('  {0,-52} {1}' -f $source.Entry, $source.Note))
                } catch { [void]$failed.Add("  $($source.Entry): $($coder.Code($_.Exception.Message))") }
            }
            $writeEntry = {
                param([string]$Entry, [string]$Text, $Encoding)
                $output = $zip.CreateEntry($Entry, [IO.Compression.CompressionLevel]::Optimal).Open()
                $writer = New-Object IO.StreamWriter($output, $Encoding)
                try { $writer.Write($Text) } finally { $writer.Dispose() }
            }
            & $writeEntry 'run-info.json' $infoJson (New-Object System.Text.UTF8Encoding($false))
            $system = $info.System
            $browserText = if ($info.Browser.UserAgent) { $coder.Code($info.Browser.UserAgent) + $(if ($info.Browser.Window) { ", window $($info.Browser.Window)" }) } else { 'not told by the page' }
            $driveLines = @(foreach ($drive in $info.Drives) {
                    $parts = @($drive.Type, $drive.Format, $drive.Bus, $drive.Media, $drive.Hardware) | Where-Object { $_ }
                    $size = if ($drive.SizeBytes) { ", $(Format-Bytes $drive.SizeBytes), $(Format-Bytes $drive.FreeBytes) free" } else { '' }
                    "  $($coder.Code([string]$drive.Drive))  $($parts -join ', ')$size$(if ($drive.HoldsOrganizer) { ' (holds the organizer)' })"
                })
            $lines = @(
                'Testing data from the Local File Organizer'
                '=========================================='
                "Collected $($Now.ToString('yyyy-MM-dd HH:mm:ss')). Send this zip to us as it is."
                ''
                'WHAT IS HIDDEN'
                '  Every name of your folders and files is replaced by a code such as N12, in every file here: the logs, the'
                '  scan report, the lists of duplicates, the saved results and the settings. The same name always gets the same'
                '  code, and a file keeps its extension (N12.jpg). Your user name is replaced by USER, the name of your computer'
                '  by COMPUTER, the serial numbers of your drives by VOL1, VOL2...; drive labels and the words you added to the'
                '  settings or to the list of folders not to move get codes too, each one whole and in every name that holds it,'
                '  also where older logs show them and for words you have taken out of the settings since. A name that runs'
                '  into one of your words with no break ("Olena2024") gets a code of its own; a word of yours that is part of'
                '  one of the organizer''s own words ("Ann" in "Scanned") stays as it is there.'
                '  Names from the organizer''s own lists stay readable, because they say nothing about you: Windows folders'
                '  (Users, Desktop, Program Files...), generic names (New folder, Downloads, Backup...), library and game folders'
                '  (Pictures, Games, steamapps...), program folders (bin...) and names a camera makes up (IMG_1234, 100APPLE;'
                '  a longer name such as 100APPLE_Olena is coded).'
                '  Drive letters, sizes, dates, counts and the organizer''s own messages stay as they are, except where a message'
                '  runs into one of your names with no break between them: that stretch is coded together with the name.'
                ''
                '  The key that turns the codes back into names is NOT in this zip. It stays on your computer, next to the zip:'
                "    $([IO.Path]::GetFileName($keyPath))"
                '  Keep it and do not send it. When we go through the results together, you can tell us what a code stands for.'
                ''
                'NOT INCLUDED'
            ) + $(if ($leftOut.Count) { @($leftOut | ForEach-Object { "  $_" }) } else { @('  (nothing else)') }) + @(
                ''
                'THIS RUN'
                "  Organizer: $($coder.Code([string]$info.Organizer.Script)), last changed $($info.Organizer.Changed) ($($coder.Code([string]$info.Organizer.ChangedFile))), SHA-256 $($info.Organizer.Sha256), all parts SHA-256 $($info.Organizer.PartsSha256)"
                "  Windows: $($system.Windows.Name) $($system.Windows.Version), build $($system.Windows.Build), $($system.Windows.Architecture)"
                "  PowerShell $($system.PowerShell.Version) ($($system.PowerShell.Edition)); $($system.DotNet.Framework) (release $($system.DotNet.Release)), CLR $($system.DotNet.Clr)"
                "  Language: Windows display $($system.Language.UI), formats $($system.Language.Culture), code pages $($system.Language.AnsiCodePage) / console $($system.Language.ConsoleCodePage), time zone $($system.Language.TimeZone)"
                "  Computer: $($system.Computer.Processors) processors, $(Format-Bytes $system.Computer.MemoryBytes) memory ($(Format-Bytes $system.Computer.FreeMemoryBytes) free); the organizer uses $(Format-Bytes $system.OrganizerProcess.MemoryBytes) (peak $(Format-Bytes $system.OrganizerProcess.PeakMemoryBytes)); administrator: $($system.Computer.Administrator)"
                "  Browser: $browserText"
                "  Scan: $($coder.Code($info.Scan.Status))$(if ($script:ScanDuplicatesOnly) { ' (for duplicates only)' })"
                "  Folders not to move: $(@($script:KeepInPlace).Count)$(if ($script:KeepInPlaceError) { "; the list file could not be read: $($coder.Code($script:KeepInPlaceError))" })"
            ) + $(if ($script:ResultsNote) { @("  Saved results: $($coder.Code($script:ResultsNote))") } else { @() }) + $(if ($script:MoveNote) { @("  Move cut off: $($coder.Code($script:MoveNote))") } else { @() }) + $(if ($script:PhysicalLookupError) { @("  Real-path lookup is not available: $($coder.Code($script:PhysicalLookupError))") } else { @() }) + @(
                "  Folders chosen ($($roots.Count)):"
            ) + @($roots | ForEach-Object { "    $($coder.Code([string]$_))" }) + @(
                "  Time per step: $($steps.Text)$(if ($steps.Source) { " (from $($steps.Source))" })"
                '  Drives:'
            ) + $driveLines + @(
                '  More in run-info.json.'
                ''
                'FILES HERE'
                ('  {0,-52} {1}' -f 'README.txt', 'this file')
                ('  {0,-52} {1}' -f 'run-info.json', 'the facts above, and the page''s errors if there were any')
            ) + @($listed) + $(if ($failed.Count) { @('', 'COULD NOT BE READ') + @($failed) } else { @() })
            & $writeEntry 'README.txt' (($lines -join "`r`n") + "`r`n") $utf8
        } finally { $zip.Dispose(); $stream.Dispose() }

        # The key: written last, when every code is known. Only ever next to the zip, never in it.
        $keyLines = @(
            "KEY for $([IO.Path]::GetFileName($target)). KEEP THIS FILE. DO NOT SEND IT."
            ''
            'The zip next to this file has codes in place of the names of your folders and files (N1, N2...), your user name'
            '(USER), your computer name (COMPUTER) and the serial numbers of your drives (VOL1, VOL2...). This file turns the'
            'codes back into names and numbers, so you can tell us what a code'
            'stands for when we go through the results together. Code and name are separated by a tab.'
            ''
        )
        $keyPartial = $partial + '.key'
        [IO.File]::WriteAllText($keyPartial, (($keyLines -join "`r`n") + "`r`n" + $coder.KeyText()), $utf8)
        [IO.File]::Move($partial, $target)
        [IO.File]::Move($keyPartial, $keyPath)
    } catch {
        foreach ($leftover in @($partial, ($partial + '.key'))) { if (Test-Path -LiteralPath $leftover) { Remove-Item -LiteralPath $leftover -Force -ErrorAction SilentlyContinue } }
        throw "Could not collect the testing data: $($_.Exception.Message)"
    }
    $bytes = (Get-Item -LiteralPath $target).Length
    $script:TestingZip = [pscustomobject]@{ Path = $target; Folder = $folder; KeyPath = $keyPath; Bytes = $bytes; Files = $sources.Count + 2 - $failed.Count; Codes = $coder.CodeCount }
    # Each path at the end of its line, so a later zip codes the names in it and nothing more.
    Write-Log "Testing data collected ($(Format-Bytes $bytes), $($script:TestingZip.Files) files, $($coder.CodeCount) names coded): $target"
    Write-Log "Its key, kept out of the zip: $keyPath"
    return $script:TestingZip
}

function Get-ApplyStatus {
    $job = $script:ApplyJob
    if (-not $job) { return $null }
    $current = if ($job.Index -lt $job.Entries.Count) { $job.Entries[$job.Index].Top.Path } else { '' }
    # A move to another drive under way: its stage, its files, and the bytes copied and read back so far.
    $copy = $null
    if ($job.Copy) {
        $c = $job.Copy; $part = $c.Part
        [long]$copied = $c.CopiedBytes; [long]$checked = $c.CheckedBytes
        if ($part) { if ($part.Phase -eq 'write') { $copied += $part.Pos } else { $copied += $part.Size; $checked += $part.Pos } }
        $copy = [pscustomobject]@{ Stage = $c.Stage; Files = $c.List.Files.Count; FileIndex = $c.Index; Bytes = $c.List.Bytes; Copied = $copied; Checked = $checked; Path = $c.Current }
    }
    return [pscustomobject]@{
        Phase = $job.Phase; Done = $job.Index; Total = $job.Entries.Count; Current = $current
        Moved = $job.Moved; Copied = $job.Copied; LeftAlone = $job.LeftAlone; Pause = $job.Pause; Copy = $copy
        ReportPath = $script:LastReportPath; CsvPath = $script:LastCsvPath
    }
}

# The whole state, as the page and the organizer's own summaries (Get-ReviewSummary, Save-ScanCopy, the testing zip)
# read it. The fields from the results alone are the stored ones (Get-ResultsPart), or those of $ResultsPart.
function Get-OrganizerState($ResultsPart = $null) {
    Sync-KeepInPlace
    $result = [ordered]@{
        ScanId = $script:ScanId; Scanned = [bool]$script:Scanned; Finished = [bool]$script:Finished; ScanFinished = $script:ScanFinished
        ScanRoots = @($script:ScanRoots); Desktop = $script:Desktop; ResultsNote = $script:ResultsNote; MoveNote = $script:MoveNote
        Progress = Get-ScanProgress; Apply = Get-ApplyStatus; PreventSleep = Get-PreventSleepState
        Report = @($script:OpLog.ToArray()); ReportPath = $script:LastReportPath; CsvPath = $script:LastCsvPath; LogPath = $script:LogPath; ScanReportPath = $script:ScanReportPath
        SavedScanPath = $script:SavedScanPath; ReportFolder = $script:ReportFolder
        Unfinished = Get-UnfinishedScan
        TestingZip = $script:TestingZip; TestingWorth = Test-TestingWorth
        SettingsNote = $script:SettingsNote; SettingsSummary = @($script:SettingsSummary.ToArray())
        SettingsWarning = @($script:UnknownSettings); SettingsAcknowledged = [bool]$script:SettingsAcknowledged
        Settings = [pscustomobject]@{ FolderNameMode = $Settings.FolderNameMode; MatchRenamedContent = $Settings.MatchRenamedContent; MostlyDuplicatePercent = $Settings.MostlyDuplicatePercent; UseToDeleteFolder = [bool]$Settings.UseToDeleteFolder }
        # Step 11: the folders not to move, why the list file could not be read (then no scan or move starts), and
        # whether the results shown come from a scan for duplicates only.
        KeepInPlace = @($script:KeepInPlace); KeepInPlaceError = $script:KeepInPlaceError; KeepInPlacePath = $script:KeepInPlacePath
        DuplicatesOnly = [bool]$script:ScanDuplicatesOnly
        # Step 17: why the real-path lookup is missing (then nothing is removed or moved), or $null.
        PhysicalLookupError = $script:PhysicalLookupError
    }
    if (-not $script:Scanned) { return [pscustomobject]$result }

    $entries = Get-Plan
    $reserved = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $items = New-Object 'System.Collections.Generic.List[object]'
    $categoryStats = @{}
    foreach ($category in $script:Categories) { $categoryStats[$category] = @{ ItemCount = 0; TotalSize = [long]0; MoveCount = 0; Required = [long]0 } }
    $driveRequired = @{}
    $moveCount = 0; $askCount = 0
    foreach ($entry in $entries) {
        $top = $entry.Top
        $target = $null
        $categoryStat = $categoryStats[$entry.Category]
        $categoryStat.ItemCount += 1
        $categoryStat.TotalSize += $top.MoveSize
        if ($entry.Status -eq 'ask') { $askCount++ }
        if ($entry.Status -eq 'move') {
            $target = Get-UniqueDestination $entry.Destination $top.Name $reserved
            $moveCount++
            $categoryStat.MoveCount += 1
            $drive = Get-VolumeRoot $entry.Destination
            if (-not (Get-VolumeRoot $top.Path).Equals($drive, [StringComparison]::OrdinalIgnoreCase)) {
                $categoryStat.Required += $top.MoveSize
                $driveRequired[$drive] = [long]$driveRequired[$drive] + $top.MoveSize
            }
        }
        [void]$items.Add([pscustomobject]@{
            Id = $top.Id; Name = $top.Name; Path = $top.Path; Location = $(if ($top.Kind -eq 'profiles') { $top.Path } else { [IO.Path]::GetDirectoryName($top.Path) })
            IsDirectory = $top.IsDirectory; Size = $top.MoveSize; FileCount = $top.FileCount; Modified = $top.Modified
            Category = $entry.Category; AutoCategory = $top.Class.Category; Overridden = $script:ItemCategory.ContainsKey($top.Id)
            Score = $top.Class.Score; Sure = $top.Class.Sure; Reasons = @($top.Class.Reasons); Choices = @($top.Class.Choices)
            UserSkipped = [bool]$script:ItemSkipped[$top.Id]; Status = $entry.Status; Reason = $entry.Reason; Target = $target
            Kind = [string]$top.Kind; GroupNote = (Get-GroupNote $top)
            MemberNames = $(if ($top.Kind -eq 'profiles') { @(foreach ($id in @($top.Members)) { $member = $script:TopById[[string]$id]; if ($member) { $member.Name } }) } else { $null })
        })
    }

    # The chosen folders: how each one moves, why, and whether its role can be switched.
    $itemsByRoot = @{}
    foreach ($top in $script:Tops) { $itemsByRoot[[string]$top.Root] = [int]$itemsByRoot[[string]$top.Root] + 1 }
    $roots = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in $script:RootRoles) {
        $role = Get-RootRole $root
        $group = if ($root.GroupId) { $script:TopById[[string]$root.GroupId] } else { $null }
        $set = if ($root.SetId) { $script:TopById[[string]$root.SetId] } else { $null }
        [void]$roots.Add([pscustomobject]@{
            Path = $root.Path; Role = $role; AutoRole = $root.AutoRole; Overridden = ($role -ne $root.AutoRole); Reason = $root.Reason
            CanSwitch = [bool]$root.CanSwitch; Fixed = $(if ($root.CanSwitch) { $null } elseif ($role -eq 'group') { 'always moves as a whole' } else { 'always sorted item by item' })
            Items = [int]$itemsByRoot[[string]$root.Path]; GroupBlocked = $(if ($group) { $group.UnsafeReason } else { $null })
            ProfileSet = $(if ($set) { @(foreach ($id in @($set.Members)) { $member = $script:TopById[[string]$id]; if ($member) { $member.Name } }) } else { $null })
        })
    }

    $space = New-Object 'System.Collections.Generic.List[object]'
    $driveInfo = @{}
    foreach ($category in $script:Categories) {
        $destination = [string]$script:CategoryDestinations[$category]
        if (-not $destination) { continue }
        $drive = Get-VolumeRoot $destination
        if ($driveInfo.ContainsKey($drive)) { continue }
        $info = [pscustomobject]@{ Drive = $drive; Free = $null; Required = [long]$driveRequired[$drive]; Missing = [long]0; Error = $null }
        try {
            $info.Free = Get-FreeBytes $drive
            $needed = $info.Required + $(if ($info.Required -gt 0) { [long]$Settings.FreeSpaceMarginBytes } else { 0 })
            if ($needed -gt $info.Free) { $info.Missing = $needed - $info.Free }
        } catch { $info.Error = $_.Exception.Message }
        $driveInfo[$drive] = $info
        [void]$space.Add($info)
    }

    # The part that comes from the results alone (duplicates, empty folders, games and programs, skipped items, names
    # starting with a dot, and the duplicates per category), built once per set of results (step 12).
    if ($null -eq $ResultsPart) { $ResultsPart = Get-ResultsPart }
    $dupByCategory = $ResultsPart.DupTotals
    $categories = foreach ($category in $script:Categories) {
        $destination = [string]$script:CategoryDestinations[$category]
        $drive = if ($destination) { Get-VolumeRoot $destination } else { $null }
        $info = if ($drive) { $driveInfo[$drive] } else { $null }
        $stat = $categoryStats[$category]
        [pscustomobject]@{
            Name = $category; Destination = $destination; DestinationDrive = $drive; Skipped = [bool]$script:CategorySkipped[$category]
            ItemCount = $stat.ItemCount; TotalSize = $stat.TotalSize; MoveCount = $stat.MoveCount; Required = $stat.Required
            DupCount = [int]$dupByCategory[$category].Copies
            Free = if ($info) { $info.Free } else { $null }
            Missing = if ($info -and $stat.Required -gt 0) { $info.Missing } else { [long]0 }
            Error = if ($info) { $info.Error } else { $null }
        }
    }

    $spaceProblem = @($space | Where-Object { $_.Missing -gt 0 -or $_.Error }).Count -gt 0

    $result.Items = @($items.ToArray())
    $result.Roots = $roots.ToArray()
    $result.Categories = @($categories)
    foreach ($name in $script:ResultsFields) { $result[$name] = $ResultsPart.Fields[$name] }
    $result.Space = @($space.ToArray())
    $result.MoveCount = $moveCount
    $result.AskCount = $askCount
    $result.SpaceProblem = $spaceProblem
    $result.CanConfirm = [bool]($moveCount -gt 0 -and $askCount -eq 0 -and -not $script:Finished -and -not (Test-ApplyRunning))
    return [pscustomobject]$result
}

