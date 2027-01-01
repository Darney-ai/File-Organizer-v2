# ---------------------------------------------------------------- errors and lines in plain words
# In the first part read, so that every part can use them, the reading of the settings file at start too.

# A text as one line of the log or of a report: each line break in it (CR, LF, or the Unicode ones: next line, line
# and paragraph separator), with the spaces around it, becomes one space. Windows' messages often end with a line
# break, which split a log line in two. Breaks and spaces at the very start go, so the line still starts with its first
# word (Write-Log's problem check reads the start); a line with no break, indented on purpose, stays as it is.
$script:LineBreakChars = [char[]]@([char]13, [char]10, [char]0x85, [char]0x2028, [char]0x2029)
function ConvertTo-OneLine([string]$Text) {
    if ($Text.IndexOfAny($script:LineBreakChars) -lt 0) { return $Text }
    $Text = [regex]::Replace($Text, '^\s*[\r\n\u0085\u2028\u2029]\s*', '')
    return [regex]::Replace($Text, '\s*[\r\n\u0085\u2028\u2029]+\s*', ' ').TrimEnd()
}

# The cause of an error in plain words, for the log, the reports and the page. A known cause is told by Windows' error
# code, never by the message, which is in Windows' own language. PowerShell's wrapper around the error of a .NET call
# ('Exception calling ".ctor" with "5" argument(s): "..."') is taken off first. Any other error gives its message as
# it is: the organizer's own texts (thrown as words) pass through unchanged. With -Log, the message Windows gave
# follows the words, last on the line, for whoever reads the log. One line, except an own text of several lines (a
# broken settings file's list of problems, which the page shows line by line).
$script:ErrorWords = @{
    225 = 'blocked as a threat by Windows Security or another antivirus; it may be in quarantine now: see Windows Security > Virus & threat protection > Protection history'
    226 = 'removed as a threat by Windows Security or another antivirus: see Windows Security > Virus & threat protection > Protection history'
    32 = 'in use by another program, which does not let others open it (sharing violation)'
    33 = 'part of it is locked by another program (lock violation)'
    5 = 'access denied by Windows: this account may not open it, it is read-only, or another program holds it'
    2 = 'not found: moved, renamed or deleted in the meantime'
    3 = 'not found: moved, renamed or deleted in the meantime'
    15 = 'the drive is not ready or not connected'
    21 = 'the drive is not ready or not connected'
    1006 = 'the drive is not ready or not connected'
    1167 = 'the drive is not ready or not connected'
    23 = 'a read error on the disk (data or device error); the file or the disk may be damaged'
    483 = 'a read error on the disk (data or device error); the file or the disk may be damaged'
    1117 = 'a read error on the disk (data or device error); the file or the disk may be damaged'
    1392 = 'a read error on the disk (data or device error); the file or the disk may be damaged'
    53 = 'the network location could not be reached'
    55 = 'the network location could not be reached'
    59 = 'the network location could not be reached'
    64 = 'the network location could not be reached'
    67 = 'the network location could not be reached'
    1231 = 'the network location could not be reached'
    121 = 'the drive or network location did not answer in time'
    206 = 'the path is too long for Windows to open'
    39 = 'not enough free space on the drive'
    112 = 'not enough free space on the drive'
}
$script:CloudErrorWords = 'its cloud provider (OneDrive or the like) could not supply it'

# The error under PowerShell's wrappers: the one a .NET call, a property or a script block invoked as .NET threw.
function Get-InnermostError($Problem) {
    $exception = if ($Problem -is [Management.Automation.ErrorRecord]) { $Problem.Exception } else { $Problem }
    # A command's error stopped by -ErrorAction Stop may come as a stop that holds the error record, with no inner error.
    if ($exception -is [Management.Automation.ActionPreferenceStopException] -and -not $exception.InnerException -and $exception.ErrorRecord -and
        -not [object]::ReferenceEquals($exception.ErrorRecord.Exception, $exception)) { $exception = $exception.ErrorRecord.Exception }
    while ($exception -is [Exception] -and $exception.InnerException -and ($exception -is [Management.Automation.ExtendedTypeSystemException] -or
            $exception -is [Reflection.TargetInvocationException] -or $exception -is [Management.Automation.ActionPreferenceStopException] -or
            $exception -is [Management.Automation.CmdletInvocationException] -or $exception -is [AggregateException])) { $exception = $exception.InnerException }
    return $exception
}

# Windows' error code of an error, or $null: only a Win32 error (a Win32 exception's own code, or an HResult of the
# Win32 facility, 0x8007xxxx), so that a code of .NET, COM or a picture decoder is never read as one. An error of the
# local web server is never one either: a browser tab that closed is not a network that could not be reached.
function Get-ErrorCode($Exception) {
    if ($Exception -isnot [Exception] -or $Exception -is [Net.HttpListenerException]) { return $null }
    if ($Exception -is [ComponentModel.Win32Exception]) { return [int]$Exception.NativeErrorCode }
    if ($Exception -is [Management.Automation.DriveNotFoundException]) { return 15 }
    $hresult = [int]$Exception.HResult
    if (($hresult -band 0xFFFF0000) -eq 0x80070000) { return ($hresult -band 0xFFFF) }
    return $null
}

function Get-ErrorWords($Problem, [switch]$Log) {
    $exception = Get-InnermostError $Problem
    $message = if ($exception -is [Exception]) { [string]$exception.Message } else { [string]$exception }
    # Words thrown by the organizer itself stay as they are; any other message becomes one line.
    if ($exception -isnot [Exception] -or $exception.GetType() -eq [Management.Automation.RuntimeException]) { return $message.Trim() }
    $message = ConvertTo-OneLine $message.Trim()
    $code = Get-ErrorCode $exception
    $words = if ($null -eq $code) { $null } elseif ($script:ErrorWords.ContainsKey($code)) { $script:ErrorWords[$code] } elseif ($code -ge 362 -and $code -le 404) { $script:CloudErrorWords } else { $null }
    if (-not $words) { return $message }
    if ($Log -and $message) { return "$words. System message: $message" }
    return $words
}

# ---------------------------------------------------------------- reading the settings file
# Organize-Files.settings.json is read strictly. Anything that is not plain JSON (a stray comma, a comment,
# single quotes, a name without quotes, the same name twice), a value of the wrong type or out of range, and
# a regular expression that does not compile stop the organizer, with the line and position or with the
# setting's name and the reason. It never falls back to the defaults on its own. An unknown name is a loud
# warning that has to be acknowledged on the page before a scan starts. Names starting with _ are comments.

function Get-SettingsEditDistance([string]$Left, [string]$Right) {
    $previous = New-Object 'int[]' ($Right.Length + 1)
    for ($j = 0; $j -le $Right.Length; $j++) { $previous[$j] = $j }
    for ($i = 1; $i -le $Left.Length; $i++) {
        $current = New-Object 'int[]' ($Right.Length + 1)
        $current[0] = $i
        for ($j = 1; $j -le $Right.Length; $j++) {
            $cost = if ([char]::ToUpperInvariant($Left[$i - 1]) -eq [char]::ToUpperInvariant($Right[$j - 1])) { 0 } else { 1 }
            $current[$j] = [Math]::Min([Math]::Min($current[$j - 1] + 1, $previous[$j] + 1), $previous[$j - 1] + $cost)
        }
        $previous = $current
    }
    return $previous[$Right.Length]
}

function Get-ClosestSettingName([string]$Name, [string[]]$ValidNames) {
    $best = $null; $bestDistance = [int]::MaxValue
    foreach ($candidate in $ValidNames) {
        $distance = Get-SettingsEditDistance $Name $candidate
        if ($distance -lt $bestDistance) { $best = $candidate; $bestDistance = $distance }
    }
    return $best
}

# Why a piece of C# (csharp\<Name>.cs) could not be built, in words: Smart App Control, an antivirus or a policy of the
# PC can block the C# compiler or the code it makes. Of the compiler's message only its first line is kept (the file,
# the line and the error); the lines after it are the code.
function Get-CodeBlockedText([string]$Name, [string]$Message) {
    $first = @($Message -split '\r?\n' | Where-Object { $_.Trim() })[0]
    return "Windows did not let File Organizer build its helper code $Name.cs ($(([string]$first -replace '\s+', ' ').Trim())). Smart App Control, an antivirus or a policy of this PC may block it."
}

# A strict JSON reader. Windows PowerShell's own reader lets a stray comma before '}', single quotes, names
# without quotes and a repeated name through, and often cannot say where a mistake is. Without it the organizer
# cannot read its settings, so it stops here, with the cause and what to do.
if (-not ('OrganizerJson' -as [type])) {
    # -LiteralPath: with -Path, [ ] in the organizer's folder name are a pattern ("Organizer [2]" would load the C#
    # of a folder "Organizer 2" next to it).
    try { Add-Type -LiteralPath (Join-Path $script:AppRoot 'csharp\OrganizerJson.cs') }
    catch {
        # The raw message on purpose: Get-CodeBlockedText reads the compiler's own words to tell what blocked the build.
        Write-Host ("File Organizer can't start: " + (Get-CodeBlockedText 'OrganizerJson' $_.Exception.Message) + ' Nothing was changed. If your antivirus says it blocked something, allow File Organizer there and start it again; otherwise use another PC.') -ForegroundColor Red
        $script:ExitNow = 1
        return
    }
}

# What a setting may hold, besides the type of its default (list of texts, true/false, text, whole number).
$script:SettingRanges = @{
    MostlyDuplicatePercent    = @{ Min = 1; Max = 100; Unit = 'percent' }
    ClassifySureScore         = @{ Min = 1; Max = 100 }
    ClassifySureMargin        = @{ Min = 0; Max = 100 }
    PartialHashBytes          = @{ Min = 1; Max = [int]::MaxValue; Unit = 'bytes' }
    LargeGameBytes            = @{ Min = 1; Max = [long]::MaxValue; Unit = 'bytes' }
    FreeSpaceMarginBytes      = @{ Min = 1; Max = [long]::MaxValue; Unit = 'bytes' }
    CheckpointMinutes         = @{ Min = 1; Max = 1440; Unit = 'minutes' }
    MinFolderFiles            = @{ Min = 1; Max = [int]::MaxValue; Unit = 'files' }
    MaxDifferingFilesShown    = @{ Min = 1; Max = [int]::MaxValue }
    MaxOnlyInOtherShown       = @{ Min = 1; Max = [int]::MaxValue }
    MaxGroupsShownPerCategory = @{ Min = 1; Max = [int]::MaxValue }
}
$script:SettingChoices = @{ FolderNameMode = @('ignore_folder_name', 'match_folder_name') }
$script:SettingItemFormats = @{
    KeepDrivePreference = @{ Pattern = '^[A-Za-z]:?\\?$'; Hint = 'a drive such as "F:"' }
    ProjectExtensions   = @{ Pattern = '^\.[^\s\\/]+$'; Hint = 'a file extension starting with a dot, such as ".sln"' }
    GameFileMarkers     = @{ Pattern = '^[^\\/:"<>|]+$'; Hint = 'a file name without \ (* and ? are wildcards)' }
    GameFolderMarkers   = @{ Pattern = '^[^\\/:*?"<>|]+$'; Hint = 'a folder name without \' }
    ProgramBinFolders   = @{ Pattern = '^[^\\/:*?"<>|]+$'; Hint = 'a folder name without \' }
    GameLibraryNames    = @{ Pattern = '^[^\\/:*?"<>|]+(\\[^\\/:*?"<>|]+)*$'; Hint = 'a folder name such as "Games", or names joined by one \ (written \\ in the file) such as "steamapps\\common"' }
    AppLibraryNames     = @{ Pattern = '^[^\\/:*?"<>|]+(\\[^\\/:*?"<>|]+)*$'; Hint = 'a folder name such as "Programs", or names joined by one \ (written \\ in the file)' }
    GameDataFolders     = @{ Pattern = '^[^\\/:*?"<>|]+(\\[^\\/:*?"<>|]+)*$'; Hint = 'the end of a path, names joined by one \ (written \\ in the file), such as "Documents\\BioWare"' }
}

# Every item of a list kept per language ({ "en": [...], "ua": [...], "ru": [...] }), or of a plain list.
function Get-LanguageItems($Value) {
    $items = New-Object 'System.Collections.Generic.List[string]'
    $lists = if ($Value -is [Collections.IDictionary]) { @($Value.Values) } else { @(, $Value) }
    foreach ($list in $lists) { foreach ($item in @($list)) { if ($item) { [void]$items.Add([string]$item) } } }
    return , $items.ToArray()
}

# A copy of a setting's value that shares no list with the original.
function Copy-SettingValue($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $copy = [ordered]@{}
        foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-SettingValue $Value[$key] }
        return $copy
    }
    if ($Value -is [array]) { return , ([object[]]$Value.Clone()) }
    return $Value
}

# A setting's value the way it reads in the file, without JSON escapes (a regex shows as \d, not \\d).
# With -Sorted, the languages of a list per language come in a fixed order (to compare two values).
function Format-SettingValue($Value, [switch]$Sorted) {
    if ($Value -is [Collections.IDictionary]) {
        $keys = @($Value.Keys | ForEach-Object { [string]$_ })
        if ($Sorted) { $keys = @($keys | Sort-Object) }
        return '{ ' + ((@($keys | ForEach-Object { $_ + ': ' + (Format-SettingValue $Value[$_]) })) -join '; ') + ' }'
    }
    if ($Value -is [array]) { return '[' + ((@($Value) | ForEach-Object { '"' + [string]$_ + '"' }) -join ', ') + ']' }
    if ($Value -is [bool]) { return $(if ($Value) { 'true' } else { 'false' }) }
    if ($Value -is [string]) { return '"' + $Value + '"' }
    return [string]$Value
}

function New-RuleRegex([string[]]$Parts, [string]$Prefix, [string]$Suffix) {
    $alternatives = @($Parts | Where-Object { $_ })
    if (-not $alternatives.Count) { return New-Object regex('(?!)') }
    return New-Object regex('(?i)' + $Prefix + '(?:' + ($alternatives -join '|') + ')' + $Suffix)
}
function New-RuleSet([string[]]$Names) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @($Names)) { if ($name) { [void]$set.Add($name) } }
    return ,$set
}
# ---- copy marks (built in: the settings file can add marks in CopyNamePatterns, never take these away)
# The names older Windows and macOS give a copy, in English, Ukrainian and Russian: older Windows puts the mark first
# ("Copy of X", "Copy (2) of X", "Копия X", "Копия (2) X", "Копія X"), macOS puts it last without a dash ("X copy",
# "X copy 2", "X копия 2"). Settings files written before these were known hold only some of them ("Copy of X",
# "X copy") besides the newer Windows marks (" - Copy (2)"), so these are always used: a file with one of these names
# scores as a copy, and the same file under its plain name is the one kept. A copy's number has at most 3 digits, so
# "Photos copy 2019" keeps its year and "Downloads copy 0501234567" is no copy of "Downloads".
$script:StandingCopyMarks = @(
    '^copy(\s\(\d{1,3}\))?\sof\s', '[\s_-]copy(\s\d{1,3})?$',
    '^копія(\s\(\d{1,3}\))?\s', '\sкопія(\s\d{1,3})?$',
    '^копия(\s\(\d{1,3}\))?\s', '\sкопия(\s\d{1,3})?$'
)
# How each rule becomes the regular expression in use. The settings check builds the very same expressions,
# so a pattern that does not compile is named before anything runs.
$script:RuleRegexBuilders = [ordered]@{
    # Whole folder names that say little about what they hold, with an optional " (n)" (copy marks such as
    # " - Copy" or " - копія" are taken off first, see Test-GenericFolderName).
    GenericNames            = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '\A' '(?:\s+\(\d+\))?\z' }
    LibraryNames            = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '^' '$' }
    # Whole names of catch-all chosen folders, as GenericNames (see Test-ContainerName).
    ContainerNames          = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '\A' '(?:\s+\(\d+\))?\z' }
    # A whole word: no letter right before or after it, so "summer_2019" and "Літо2019" count, "Fallout" does not.
    EventWords              = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '(?<!\p{L})' '(?!\p{L})' }
    # A whole word too, as EventWords: "Saves old" and "old_saves" count, "Golden" and "Holder" do not.
    OldCopyWords            = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '(?<!\p{L})' '(?!\p{L})' }
    YearPattern             = { param($Value) New-Object regex($Value) }
    MachineNamePattern      = { param($Value) New-Object regex('(?i)' + $Value) }
    # The marks of the settings file and the built-in ones above, which the file cannot take away. Also the copy mark of
    # the testing zip's names (New-NameCoder), so both read a name the same way. [string[]], not @(): the items come as
    # one list, which @() would hold as a single item, and PowerShell would join its patterns with spaces into one.
    # Each mark in a group of its own: an option a pattern of the file sets, such as (?-i), then holds only inside it
    # and cannot turn the built-in marks off.
    CopyNamePatterns        = { param($Value) New-RuleRegex ([string[]](Get-LanguageItems $Value) + $script:StandingCopyMarks | ForEach-Object { "(?:$_)" }) '' '' }
    PersonalPaperPatterns   = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '' '' }
    UnitNamePatterns        = { param($Value) New-RuleRegex (Get-LanguageItems $Value) '' '' }
    ProtectedFolderPatterns = { param($Value) New-RuleRegex $Value '' '' }
}

# Checks one value from the file against the type of its default and the limits above. Returns the value
# to use (whole numbers as Int32 when they fit, as before), or throws the reason.
function ConvertTo-SettingValue([string]$Name, $Value, $Default) {
    if ($Default -is [Collections.IDictionary]) {
        # A list per language: { "en": [...], "ua": [...], "ru": [...] }; "any" holds what every language shares.
        if ($Value -isnot [Collections.IDictionary]) { throw 'must be lists per language in { }, such as { "en": ["..."], "ua": ["..."], "ru": ["..."] }' }
        $languages = [ordered]@{}
        foreach ($key in @($Value.Keys)) {
            $language = [string]$key
            if ($language.StartsWith('_')) { continue }
            if ($language -cnotmatch '^(any|[a-z]{2,3})$') { throw "language '$language' must be a short language code in small letters, such as ""en"", ""ua"" or ""ru"" (or ""any"" for names that are the same in every language)" }
            try { $languages[$language] = ConvertTo-SettingValue $Name $Value[$key] @() }
            catch { throw "language '$language': $(Get-ErrorWords $_)" }
        }
        return $languages
    }
    if ($Default -is [array]) {
        if ($Value -isnot [array]) { throw 'must be a list in [ ], even for one item' }
        $items = @($Value)
        $format = $script:SettingItemFormats[$Name]
        for ($k = 0; $k -lt $items.Count; $k++) {
            if ($items[$k] -isnot [string] -or [string]::IsNullOrWhiteSpace($items[$k])) { throw "item $($k + 1) must be non-empty text in double quotes" }
            if ($format -and $items[$k] -notmatch $format.Pattern) { throw "item $($k + 1) ('$($items[$k])') must be $($format.Hint)" }
        }
        return ,([object[]]$items)
    }
    if ($Default -is [bool]) {
        if ($Value -isnot [bool]) { throw 'must be true or false, without quotes' }
        return $Value
    }
    if ($Default -is [string]) {
        if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value)) { throw 'must be non-empty text in double quotes' }
        $choices = $script:SettingChoices[$Name]
        if ($choices -and $choices -notcontains $Value) { throw "must be one of: $($choices -join ', ')" }
        return $Value
    }
    if ($Value -is [double]) { throw "must be a whole number, not $Value" }
    if ($Value -isnot [long] -and $Value -isnot [int]) { throw 'must be a number, without quotes' }
    $number = [long]$Value
    $range = $script:SettingRanges[$Name]
    if ($range -and ($number -lt [long]$range.Min -or $number -gt [long]$range.Max)) {
        $limits = if ([long]$range.Max -eq [long]::MaxValue) { "at least $($range.Min)" } else { "from $($range.Min) to $($range.Max)" }
        throw "must be $limits$(if ($range.Unit) { " ($($range.Unit))" }), not $number"
    }
    if ($number -ge [int]::MinValue -and $number -le [int]::MaxValue) { return [int]$number }
    return $number
}

function Get-SettingsStamp([string]$Path) {
    try { $info = Get-Item -LiteralPath $Path -ErrorAction Stop; return '{0}|{1}' -f $info.Length, $info.LastWriteTimeUtc.Ticks } catch { return 'missing' }
}

$script:SettingsAbout = 'Rules of Organize-Files.ps1. Lists of names and regular expressions (case-insensitive). Word lists are kept per language: "en" English, "ua" Ukrainian, "ru" Russian, "any" the same in every language; add a language as one more key. Delete a line to get its default back.'

# Settings as JSON that reads well: one setting per line, short lists on one line, long ones wrapped, and only
# what JSON requires escaped (a regex \d is written \\d; < and > stay as they are).
function ConvertTo-SettingsJson($Ordered) {
    $text = {
        param($s)
        $escaped = ([string]$s).Replace('\', '\\').Replace('"', '\"')
        $escaped = [regex]::Replace($escaped, '[\x00-\x1f]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
        '"' + $escaped + '"'
    }
    $value = {
        param($v, [string]$indent)
        if ($v -is [Collections.IDictionary]) {
            $lines = @(@($v.Keys) | ForEach-Object { $indent + '    ' + (& $text $_) + ': ' + (& $value $v[$_] ($indent + '    ')) })
            return "{`n" + ($lines -join ",`n") + "`n$indent}"
        }
        if ($v -is [array]) {
            $items = @(@($v) | ForEach-Object { & $text $_ })
            $one = '[' + ($items -join ', ') + ']'
            if ($one.Length + $indent.Length -le 110) { return $one }
            $rows = New-Object 'System.Collections.Generic.List[string]'; $row = ''
            foreach ($item in $items) {
                if ($row -and ($row.Length + $item.Length + 2) -gt 100) { [void]$rows.Add($row); $row = '' }
                $row = if ($row) { $row + ', ' + $item } else { $item }
            }
            if ($row) { [void]$rows.Add($row) }
            return "[`n" + ((@($rows.ToArray()) | ForEach-Object { $indent + '    ' + $_ }) -join ",`n") + "`n$indent]"
        }
        if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
        if ($v -is [string]) { return & $text $v }
        return [string]$v
    }
    return (& $value $Ordered '') + "`n"
}

function Write-DefaultSettingsFile([string]$Path) {
    $ordered = [ordered]@{ _about = $script:SettingsAbout }
    foreach ($name in @($script:DefaultSettings.Keys | Sort-Object)) { $ordered[$name] = $script:DefaultSettings[$name] }
    [IO.File]::WriteAllText($Path, (ConvertTo-SettingsJson $ordered), (New-Object System.Text.UTF8Encoding($true)))
}

# Reads and checks the settings file without changing the settings in use. Returns the values to use
# (defaults where the file has none), the unknown names with the closest real one, and every problem found.
function Read-OrganizerSettings([string]$Path) {
    $result = [pscustomobject]@{ Values = @{}; Unknown = @(); Retired = @(); Errors = (New-Object 'System.Collections.Generic.List[string]'); Origin = 'settings file'; Wrote = $false; Stamp = 'missing' }
    foreach ($name in $script:DefaultSettings.Keys) { $result.Values[$name] = $script:DefaultSettings[$name] }
    if (-not (Test-Path -LiteralPath $Path)) {
        try { Write-DefaultSettingsFile $Path; $result.Wrote = $true; $result.Origin = 'built-in defaults' }
        catch { [void]$result.Errors.Add("the settings file could not be written: $(Get-ErrorWords $_)"); return $result }
    }
    $result.Stamp = Get-SettingsStamp $Path
    try { $text = [IO.File]::ReadAllText($Path) }
    catch { [void]$result.Errors.Add("the settings file could not be read: $(Get-ErrorWords $_)"); return $result }
    try { $parsed = [OrganizerJson]::Parse($text) }
    catch {
        $problem = $_.Exception.GetBaseException()
        if ($problem -is [OrganizerJsonException]) { [void]$result.Errors.Add("not valid JSON at line $($problem.Line), position $($problem.Column): $($problem.Message)") }
        else { [void]$result.Errors.Add("not valid JSON: $($problem.Message)") }
        return $result
    }
    if ($parsed -isnot [Collections.Specialized.OrderedDictionary]) { [void]$result.Errors.Add('the file must hold one { } with the settings, such as { "MinFolderFiles": 1 }'); return $result }
    $known = @($script:DefaultSettings.Keys)
    $unknown = New-Object 'System.Collections.Generic.List[object]'
    $retired = New-Object 'System.Collections.Generic.List[string]'
    foreach ($key in @($parsed.Keys)) {
        $name = [string]$key
        if ($name.StartsWith('_')) { continue }
        # A setting the organizer no longer uses: accepted and ignored, with one note. The file is not changed.
        if ($script:RetiredSettings.Contains($name)) { [void]$retired.Add($script:RetiredSettings[$name]); continue }
        $canonical = @($known | Where-Object { $_ -eq $name })
        if (-not $canonical.Count) { [void]$unknown.Add([pscustomobject]@{ Name = $name; Closest = (Get-ClosestSettingName $name $known) }); continue }
        $canonical = [string]$canonical[0]
        try { $result.Values[$canonical] = ConvertTo-SettingValue $canonical $parsed[$key] $script:DefaultSettings[$canonical] }
        catch { [void]$result.Errors.Add("invalid setting '$canonical': $(Get-ErrorWords $_)") }
    }
    $result.Unknown = @($unknown.ToArray())
    $result.Retired = @($retired.ToArray())
    foreach ($name in $script:RuleRegexBuilders.Keys) {
        $value = $result.Values[$name]
        $badItem = $false
        $lists = if ($value -is [Collections.IDictionary]) { @($value.Keys | ForEach-Object { @{ Where = " ($_)"; Items = $value[$_] } }) } else { @(@{ Where = ''; Items = $value }) }
        foreach ($list in $lists) {
            foreach ($item in @($list.Items)) {
                try { [void](New-Object regex('(?i)' + [string]$item)) }
                catch { [void]$result.Errors.Add("invalid setting '$name'$($list.Where) regex '$item': $($_.Exception.GetBaseException().Message)"); $badItem = $true }
            }
        }
        if ($badItem) { continue }
        try { [void](& $script:RuleRegexBuilders[$name] $value) }
        catch { [void]$result.Errors.Add("invalid setting '$name' regex: $($_.Exception.GetBaseException().Message)") }
    }
    return $result
}

# Puts checked settings in use and prepares the list of effective settings (file or default; * = changed).
function Set-SettingsState($Loaded) {
    foreach ($name in @($script:DefaultSettings.Keys)) { $Settings[$name] = $Loaded.Values[$name] }
    $script:SettingsStamp = $Loaded.Stamp
    $script:SettingsOrigin = $Loaded.Origin
    $before = (@($script:UnknownSettings | ForEach-Object { $_.Name }) | Sort-Object) -join '|'
    $script:UnknownSettings = @($Loaded.Unknown)
    $script:RetiredNotes = @($Loaded.Retired)
    $now = (@($script:UnknownSettings | ForEach-Object { $_.Name }) | Sort-Object) -join '|'
    # The same unknown names, once acknowledged, need no second acknowledgment.
    if (-not $script:UnknownSettings.Count) { $script:SettingsAcknowledged = $true }
    elseif ($now -ne $before) { $script:SettingsAcknowledged = $false }
    $script:SettingsNote = if ($Loaded.Wrote) { "Rules written to $($script:SettingsPath) with the built-in defaults" } else { "Rules loaded from $($script:SettingsPath)" }
    $script:SettingsSummary = New-Object 'System.Collections.Generic.List[string]'
    [void]$script:SettingsSummary.Add("Effective settings (source: $($script:SettingsOrigin); * differs from built-in defaults):")
    foreach ($name in @($Settings.Keys | Sort-Object)) {
        $changed = (Format-SettingValue $Settings[$name] -Sorted) -cne (Format-SettingValue $script:DefaultSettings[$name] -Sorted)
        $marker = if ($changed) { '*' } else { ' ' }
        [void]$script:SettingsSummary.Add("  $marker $name = $(Format-SettingValue $Settings[$name])")
    }
}

# The settings on the console, in short: the built-in defaults, or only the settings that differ from them, so the page's
# address is not lost under a long list (every setting is in the log, when the server starts and when the file changes).
# Unknown names give a warning that cannot be missed (printed again right before the page's address when the server starts).
function Write-SettingsSummary {
    $changed = @($script:SettingsSummary | Where-Object { $_.StartsWith('  *') })
    if ($changed.Count) {
        Write-Host 'Settings that differ from the built-in defaults (every setting is in the log file):'
        foreach ($line in $changed) { Write-Host $line -ForegroundColor Cyan }
    } else { Write-Host 'Settings: the built-in defaults.' }
    foreach ($note in $script:RetiredNotes) { Write-Host $note }
    Write-SettingsWarning
}
function Write-SettingsWarning {
    if ($script:UnknownSettings.Count) {
        $bar = '!' * 100
        Write-Host ''
        Write-Host $bar -ForegroundColor Yellow
        Write-Host '!!  WARNING: the settings file has names the organizer does not know. They are IGNORED:' -ForegroundColor Yellow
        foreach ($unknownSetting in $script:UnknownSettings) { Write-Host "!!    Unknown setting '$($unknownSetting.Name)' was ignored. Did you mean '$($unknownSetting.Closest)'?" -ForegroundColor Yellow }
        Write-Host '!!  Fix the file, or click "Acknowledge" at the top of the page. No scan starts until then.' -ForegroundColor Yellow
        Write-Host $bar -ForegroundColor Yellow
        Write-Host ''
    }
}

# Whether the organizer can write into its own folder (it keeps its settings, logs and results there): $null when it can,
# else the reason Windows gives. A file made and removed at once (DeleteOnClose), so nothing stays. Asked before the settings
# are read, because the first write of a start (the default settings file, the Reports folder) is where a folder under
# Program Files fails, and its message would otherwise blame the settings file.
function Test-AppFolderWritable([string]$Folder) {
    $probe = Join-Path $Folder ('Organize-Files.write-test-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp')
    try {
        $stream = New-Object IO.FileStream($probe, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 1, [IO.FileOptions]::DeleteOnClose)
        $stream.Dispose()
        return $null
    } catch {
        $problem = $_.Exception.GetBaseException()
        # The message of an access denied names the probe file, which says nothing to a friend.
        if ($problem -is [UnauthorizedAccessException] -or $problem -is [Security.SecurityException]) { return 'Windows denies access to it' }
        return $problem.Message
    }
}

function Get-AppFolderErrorText([string]$Folder, [string]$Reason) {
    return "File Organizer did not start: the organizer's own folder '$Folder' cannot be written to ($Reason)`n" +
        "The organizer keeps its settings, logs and results in its own folder, so it cannot run from a folder that your account cannot write to, such as Program Files.`n" +
        'Extract the ZIP archive to a folder you can write to, such as Downloads, and start it from there.'
}

function Get-SettingsErrorText($Errors, [string]$Lead) {
    return "$Lead'$($script:SettingsPath)' must be fixed first:`n" + ((@($Errors) | ForEach-Object { "  - $_" }) -join "`n")
}

# At start Write-Log does not exist yet: the problem goes to a log file of its own in the same folder.
function Write-SettingsErrorLog([string]$Text) {
    try {
        $folder = Join-Path $script:AppRoot 'Reports'
        if (-not (Test-Path -LiteralPath $folder)) { [void](New-Item -ItemType Directory -Path $folder) }
        $path = Join-Path $folder ('FileOrganizer-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
        $lines = foreach ($line in ($Text -split "`n")) { '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $line }
        [IO.File]::AppendAllText($path, (($lines -join [Environment]::NewLine) + [Environment]::NewLine), [Text.Encoding]::UTF8)
        return $path
    } catch { return $null }
}

# Everything built from the settings: name sets and rule expressions. Built again when the file changes.
function Update-RuleState {
    $script:JunkSet = New-RuleSet $Settings.JunkFiles
    # Removal side: a copy with any of these names in its path is never removed. The names of the standing rules
    # are always in it, whatever the settings file says.
    $script:ProtectedNameSet = New-RuleSet (@($Settings.ProtectedFolderNames) + $script:StandingProtectedNames)
    # Scanning and moving: these names are left out at any depth. Windows and the two Program Files names are not
    # among them: they are left out only where they belong to Windows (see Get-ScanSkip).
    $script:AnyDepthNameSet = New-RuleSet @(@($Settings.ProtectedFolderNames) + $script:StandingProtectedNames | Where-Object { -not $script:WindowsPlaceSet.Contains([string]$_) })
    $script:ProtectedNameRegex = & $script:RuleRegexBuilders.ProtectedFolderPatterns $Settings.ProtectedFolderPatterns
    $script:DriveRootSkipSet = New-RuleSet $Settings.SkipAtDriveRoot
    $script:ProtectedSegmentSet = New-RuleSet $Settings.ProtectedSegments
    $script:NeverRemoveSet = New-RuleSet $Settings.NeverRemoveNames
    # Names that say little about what a folder holds. A copy under such a name is the one to remove.
    $script:GenericNameRegex = & $script:RuleRegexBuilders.GenericNames $Settings.GenericNames
    # Library folders (Pictures, Music...) hold other folders; they are neither descriptive nor a unit.
    $script:LibraryNameRegex = & $script:RuleRegexBuilders.LibraryNames $Settings.LibraryNames
    # Catch-all chosen folders (Downloads, New folder, Unsorted...): their items are sorted one by one.
    $script:ContainerNameRegex = & $script:RuleRegexBuilders.ContainerNames $Settings.ContainerNames
    $script:EventNameRegex = & $script:RuleRegexBuilders.EventWords $Settings.EventWords
    # Words for an old copy or a backup in a folder's name: the path under it scores lower (Get-SegmentScore -Folder).
    $script:OldCopyWordRegex = & $script:RuleRegexBuilders.OldCopyWords $Settings.OldCopyWords
    $script:YearRegex = & $script:RuleRegexBuilders.YearPattern $Settings.YearPattern
    # Names a camera or a website made up (IMG_1234, 20161219_182622...) say nothing either.
    $script:MachineNameRegex = & $script:RuleRegexBuilders.MachineNamePattern $Settings.MachineNamePattern
    $script:CopyNameRegex = & $script:RuleRegexBuilders.CopyNamePatterns $Settings.CopyNamePatterns
    # Personal papers are shown for review only, never ticked for you.
    $script:PapersRegex = & $script:RuleRegexBuilders.PersonalPaperPatterns $Settings.PersonalPaperPatterns
    # A folder named like a lab, a version or a project is one unit.
    $script:UnitNameRegex = & $script:RuleRegexBuilders.UnitNamePatterns $Settings.UnitNamePatterns
    $script:ProjectDirNames = New-RuleSet $Settings.ProjectFolderMarkers
    $script:ProjectFileNames = New-RuleSet $Settings.ProjectFileMarkers
    $script:ProjectExtensions = New-RuleSet $Settings.ProjectExtensions
    # Games and programs: marker files (exact names, and names with * or ? as one expression), marker
    # folders, program folders (bin...), and the folders games and programs are installed in.
    $exactGameFiles = @(@($Settings.GameFileMarkers) | Where-Object { $_ -notmatch '[*?]' })
    $wildGameFiles = @(@($Settings.GameFileMarkers) | Where-Object { $_ -match '[*?]' } | ForEach-Object { [regex]::Escape($_).Replace('\*', '.*').Replace('\?', '.') })
    $script:GameFileNames = New-RuleSet $exactGameFiles
    $script:GameFileWildcard = New-RuleRegex $wildGameFiles '^' '$'
    $script:GameFolderSet = New-RuleSet $Settings.GameFolderMarkers
    $script:ProgramBinSet = New-RuleSet $Settings.ProgramBinFolders
    $script:GameLibraryTails = [string[]]@(foreach ($libraryName in (Get-LanguageItems $Settings.GameLibraryNames)) { '\' + $libraryName.Trim('\') })
    # Their last names, for a quick first check of the folder above each folder (Get-GamesFolderAbove).
    $script:GameLibraryLeafSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($libraryTail in $script:GameLibraryTails) { [void]$script:GameLibraryLeafSet.Add([IO.Path]::GetFileName($libraryTail)) }
    $script:AppLibraryTails = [string[]]@(foreach ($libraryName in (Get-LanguageItems $Settings.AppLibraryNames)) { '\' + $libraryName.Trim('\') })
    # Folders of game data (Documents\BioWare...): the tails, and their last names for a quick first check.
    $script:GameDataTails = [string[]]@(foreach ($dataName in (Get-LanguageItems $Settings.GameDataFolders)) { '\' + $dataName.Trim('\') })
    $script:GameDataLeafSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($dataTail in $script:GameDataTails) { [void]$script:GameDataLeafSet.Add([IO.Path]::GetFileName($dataTail)) }
    # Name scores are kept per name, and depend on the rules above.
    $script:SegmentScores = New-Object 'System.Collections.Generic.Dictionary[string,int]'
}

# Before a scan starts, the settings file is read again if it changed since it was last read. A broken file
# stops the organizer, as at start: the error goes to the page, the console and the log, and the server
# exits with code 1. A good file is used from this scan on. Unknown names must be acknowledged first.
function Sync-SettingsFile {
    if ((Get-SettingsStamp $script:SettingsPath) -ne $script:SettingsStamp) {
        $loaded = Read-OrganizerSettings $script:SettingsPath
        if ($loaded.Errors.Count) {
            $text = Get-SettingsErrorText $loaded.Errors 'The organizer stopped before scanning: '
            Write-Host $text -ForegroundColor Red
            foreach ($line in ($text -split "`n")) { Write-Log $line }
            $script:SettingsFatal = $text
            $script:StopServer = $true
            throw $text
        }
        Set-SettingsState $loaded
        Update-RuleState
        Write-Log 'The settings file changed; its rules are used from this scan on.'
        foreach ($line in $script:SettingsSummary) { Write-Log $line }
        foreach ($note in $script:RetiredNotes) { Write-Log $note }
        foreach ($unknownSetting in $script:UnknownSettings) { Write-Log "WARNING: Unknown setting '$($unknownSetting.Name)' ignored; closest valid key: '$($unknownSetting.Closest)'." }
        Write-Host 'The settings file changed; its rules are used from this scan on.'
        Write-SettingsSummary
    }
    if (-not $script:SettingsAcknowledged) {
        $names = (@($script:UnknownSettings) | ForEach-Object { "'$($_.Name)' (did you mean '$($_.Closest)'?)" }) -join ', '
        throw "Unknown names in the settings file: $names. Acknowledge the warning at the top of the page, or fix the file, before a scan starts."
    }
}

$script:DefaultSettings = @{}
foreach ($name in @($Settings.Keys)) { $script:DefaultSettings[$name] = Copy-SettingValue $Settings[$name] }
# Settings the organizer no longer uses. A file that still has one is read as before: the name is ignored, with
# this note on the console and in the log, and the file is never changed for it.
$script:RetiredSettings = @{
    AllowWholeSystemDrive = 'Note: the setting AllowWholeSystemDrive is no longer used and is ignored. Any drive can be chosen to scan, the Windows drive too; Windows and its system folders are always left out.'
}
$script:RetiredNotes = @()

# ---- Windows installations (built in: the settings file can add protection, never take any away)
# The names of the standing rules: never removed at any depth, whatever ProtectedFolderNames says.
$script:StandingProtectedNames = @('Windows', 'Program Files', 'Program Files (x86)', 'System Volume Information', '$RECYCLE.BIN', 'WindowsApps', 'AppData')
# Names left out of a scan only where they belong to Windows, not wherever the name turns up.
$script:WindowsPlaceSet = New-RuleSet @('Windows', 'Program Files', 'Program Files (x86)')
# A folder that holds a real Windows folder (Windows\System32 with its config folder or ntoskrnl.exe) is the root
# of a Windows installation: a drive such as C:\ or J:\, or the copy of a whole PC inside a backup. A folder that
# holds bootmgr, Boot\BCD, EFI\Microsoft\Boot\BCD, Recovery\WindowsRE\Winre.wim or a $WINRE... marker is the root of a
# boot or recovery partition (the "System Reserved" drive, an EFI or recovery partition given a letter), and is
# treated the same way. Right in either, these folders and files belong to Windows and are never scanned, compared,
# moved or removed; so does every name that starts with $WINRE.
$script:InstallFolderSet = New-RuleSet @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Recovery', 'System Volume Information', '$Recycle.Bin', 'Boot', 'EFI', 'Config.Msi', '$WinREAgent', '$Windows.~BT', '$Windows.~WS', '$SysReset', '$GetCurrent', 'Windows.old', 'ESD', 'PerfLogs', 'WindowsApps', 'WpSystem', 'Documents and Settings')
$script:InstallFileSet = New-RuleSet @('pagefile.sys', 'hiberfil.sys', 'swapfile.sys', 'DumpStack.log', 'DumpStack.log.tmp', 'bootmgr', 'BOOTNXT', 'BOOTSECT.BAK', '$WINRE_BACKUP_PARTITION.MARKER')
$script:InstallPrefix = '$WINRE'
# At the top of every drive, with or without Windows: folders where installers put programs.
$script:DriveRootProgramSet = New-RuleSet @('Program Files', 'Program Files (x86)', 'WpSystem')
# The registry files of a user profile (Users\<name>\NTUSER.DAT and its logs, ntuser.ini, ntuser.pol).
$script:ProfileHiveRegex = New-Object regex('^ntuser\.(dat|ini|pol)', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:RealWindowsCache = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)
$script:BootRootCache = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)
# Boot or recovery partitions themselves (Test-BootPartitionRoot), and the folders one is mounted on above the chosen
# folders ($null until looked up again).
$script:BootPartitionCache = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)
$script:BootMounts = $null
$script:BootPartitionReason = 'On a boot or recovery partition: searched for duplicates, never moved or removed'
$script:SettingsPath = Join-Path $script:AppRoot 'Organize-Files.settings.json'
$script:SettingsNote = $null
$script:SettingsOrigin = 'built-in defaults'
$script:UnknownSettings = @()
$script:SettingsAcknowledged = $true
$script:SettingsStamp = 'missing'
$script:SettingsFatal = $null
$script:SettingsSummary = New-Object 'System.Collections.Generic.List[string]'
$folderProblem = Test-AppFolderWritable $script:AppRoot
if ($folderProblem) {
    $folderError = Get-AppFolderErrorText $script:AppRoot $folderProblem
    Write-Host $folderError -ForegroundColor Red
    $folderLog = Write-SettingsErrorLog $folderError
    if ($folderLog) { Write-Host "This is also written to $folderLog" }
    $script:ExitNow = 1
    return
}
$loadedSettings = Read-OrganizerSettings $script:SettingsPath
if ($loadedSettings.Errors.Count) {
    $settingsError = Get-SettingsErrorText $loadedSettings.Errors 'File Organizer did not start: '
    Write-Host $settingsError -ForegroundColor Red
    $settingsLog = Write-SettingsErrorLog $settingsError
    if ($settingsLog) { Write-Host "This is also written to $settingsLog" }
    # `exit` in a part would end only that part: the entry script stops after it.
    $script:ExitNow = 1
    return
}
Set-SettingsState $loadedSettings
Write-SettingsSummary
Update-RuleState

$script:Categories = @('Movies', 'Music', 'Pictures', 'Documents', 'Books', 'Games', 'Applications', 'Other')
$script:CategoryExtensions = [ordered]@{
    Movies       = @('.avi', '.mkv', '.mp4', '.mov', '.wmv', '.flv', '.webm', '.m4v', '.mpg', '.mpeg', '.3gp', '.ts', '.vob')
    Music        = @('.mp3', '.flac', '.wav', '.aac', '.ogg', '.m4a', '.wma', '.mid', '.midi', '.opus', '.aiff', '.ape')
    Pictures     = @('.jpg', '.jpeg', '.png', '.gif', '.bmp', '.tif', '.tiff', '.svg', '.heic', '.raw', '.webp', '.ico', '.cr2', '.nef', '.arw', '.dng')
    Books        = @('.epub', '.mobi', '.azw', '.azw3', '.cbz', '.cbr', '.djvu', '.fb2')
    Games        = @('.rom', '.nes', '.sfc', '.smc', '.gba', '.gb', '.gbc', '.nds', '.3ds', '.xci', '.nsp', '.n64', '.z64')
    # Disk images (.iso, .img) are installers as often as games; a loose one is asked (see Get-Classification).
    Applications = @('.exe', '.msi', '.appx', '.msix', '.bat', '.cmd', '.ps1', '.iso', '.img')
    Documents    = @('.doc', '.docx', '.pdf', '.txt', '.rtf', '.odt', '.xls', '.xlsx', '.ppt', '.pptx', '.csv', '.md', '.ods', '.odp')
}
$script:ExtensionCategory = @{}
foreach ($categoryName in $script:CategoryExtensions.Keys) {
    foreach ($extension in $script:CategoryExtensions[$categoryName]) { $script:ExtensionCategory[$extension] = $categoryName }
}
$script:AssetExtensions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($extension in @('.pak', '.bundle', '.assets', '.dxn', '.bsa', '.ba2', '.vpk', '.wad', '.big', '.forge', '.rpf', '.unity3d', '.pck', '.ucas', '.utoc')) { [void]$script:AssetExtensions.Add($extension) }
# Junk files, protected names and the other sets made from the settings are built by Update-RuleState.
# On the Windows drive (usually C:), folders whose name starts with a dot (.git, .vscode, .cache and
# the like) hold program settings and tool data, so they are skipped at any depth.
$script:SystemDrivePrefix = ([Environment]::GetEnvironmentVariable('SystemDrive') + '\')
function Test-SystemDotFolder([string]$Path, [string]$Name) {
    return ($Name.StartsWith('.') -and $Path.StartsWith($script:SystemDrivePrefix, [StringComparison]::OrdinalIgnoreCase))
}
# On every drive, folders and files whose names start with a dot (.git, .idea, .gitignore, .cache…) hold
# tool and program data: they are never scanned, compared, moved or removed, and are listed separately.
# Junk files such as .DS_Store are simply ignored, as everywhere else.
function Test-DotName([string]$Name) { return ($Name.StartsWith('.') -and -not $script:JunkSet.Contains($Name)) }
# A folder's size is the one the scan measured (Invoke-EnumerateStep), or none: a folder right in a chosen folder is not
# measured.
function Add-DotItem($Info, $ParentRecord, $FolderSize = $null) {
    $isFolder = $Info -is [IO.DirectoryInfo]
    [void]$script:DotItems.Add([pscustomobject]@{
        Name = $Info.Name; Path = $Info.FullName; Location = [IO.Path]::GetDirectoryName($Info.FullName); IsFolder = $isFolder
        Size = $(if (-not $isFolder) { [long]$Info.Length } elseif ($null -ne $FolderSize) { [long]$FolderSize } else { $null })
    })
    if ($ParentRecord) { $ParentRecord.Dots = $(if ($ParentRecord.Dots) { $ParentRecord.Dots + '|' + $Info.Name } else { $Info.Name }) }
}
$script:EmptyHash = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855'

class FileRec {
    [string]$Path
    [string]$Name
    [string]$Dir
    [long]$Size
    [long]$Ticks
    [string]$Extension
    [string]$Category
    [string]$Partial
    [string]$Hash
    # The hash of the book a zip holds, or of a plain copy of it: copies of one book share it.
    [string]$Ident
    [int]$RootLength
}

class DirRec {
    [string]$Path
    [string]$Name
    [string]$Parent
    [int]$Depth
    [string]$TopId
    [System.Collections.Generic.List[object]]$Files = [System.Collections.Generic.List[object]]::new()
    [System.Collections.Generic.List[string]]$Subdirs = [System.Collections.Generic.List[string]]::new()
    [long]$Size
    [int]$Count
    [long]$SharedBytes
    # Fingerprint with the names of the files and subfolders inside (never the folder's own name).
    [string]$Fp
    # Content-set hash: the same, with every name left out.
    [string]$Cp
    [string]$Volume
    # Names starting with a dot found directly inside (not scanned), joined with '|'.
    [string]$Dots
    # True when this folder or any folder below it holds such names.
    [bool]$HasDots
    # A link, junction or mount point found directly inside (not followed), or empty.
    [string]$Links
    # An online-only file or folder found directly inside (not downloaded, so not compared), or empty.
    [string]$Online
    # How many folders found directly inside the scan does not list: links, online-only and dot folders, the folders it
    # leaves out. A folder that holds one is no music album (Get-AlbumSign).
    [int]$Unlisted
    # A name ending in a dot or a space, or one Windows reserves for a device, found directly inside (Test-LeftOutName:
    # never opened, so not compared), the folder's own path when its path holds one (a saved step 1 changed by hand:
    # Invoke-EnumerateStep), or empty. Named for the first kind; Get-LeftOutWhat tells which it is.
    [string]$Trimmed
    # A folder you excluded from the scan, found directly inside (never listed, opened or measured, so this folder was not
    # fully compared), or empty.
    [string]$Excluded
    # Step 4 only: 1 = suggested for removal by a match, 2 = keeps the files of a folder suggested for removal,
    # 3 = the copy kept in a group of matching folders, 4 = reported as an overlap.
    [int]$Mark
    # Step 4 only: .exe and .dll files in this folder and below, and the first file or folder below that
    # marks a game (steam_api.dll, a Unity _Data folder...). They tell games and programs apart.
    [int]$Exe
    [int]$Dll
    [string]$GameHint
}

# One item of the list: a file or folder right in a chosen folder. The scan makes it (Add-TopLevelEntries); saved
# results (Import-ScanResults) and saved step 1 progress (Start-ScanStateRestore) make it again. The fields have no
# type, so each keeps the value it is given, as the [pscustomobject] before it did, and their order is the order of its
# JSON. A group item (New-GroupTop) is not one: it has Kind and Members too.
class TopRec {
    $Id
    $Path
    $Name
    $IsDirectory
    $Size
    $MoveSize
    $FileCount
    $Root
    $RootLength
    $UnsafeReason
    $Stats
    $Class
    $Modified
    # What it holds that the scan does not read, in bytes by kind (New-UnscannedParts): MoveSize is Size plus these.
    # The scan report notes them (Get-UnscannedNote).
    $Unscanned
}

# The kinds of what an item holds that the scan does not read: names starting with a dot (Dot), Windows' own files in a
# copied Windows installation (Windows), and junk files such as Thumbs.db (Junk, JunkFiles).
function New-UnscannedParts { return @{ Dot = [long]0; Windows = [long]0; Junk = [long]0 } }

# Bytes an item holds that the scan does not read: the move takes them along, so they count in the size a move takes
# (MoveSize), and by kind in Unscanned.
function Add-UnscannedBytes($Top, [string]$Kind, [long]$Bytes) {
    $Top.MoveSize += $Bytes
    if ($null -eq $Top.Unscanned) { $Top.Unscanned = New-UnscannedParts }
    $Top.Unscanned[$Kind] += $Bytes
}

# The collections of one scan's results and their caches, made empty: when the organizer starts (below) and when a
# scan starts (Start-ScanJob, which then adds the running programs and installed apps to LockRootSet). Saved results
# that are loaded fill them from what was saved instead (Import-ScanResults).
function Reset-ScanCollections {
    $script:Files = New-Object 'System.Collections.Generic.List[object]'
    $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:Tops = New-Object 'System.Collections.Generic.List[object]'
    $script:TopById = @{}
    $script:DupGroups = @()
    $script:EmptyFolders = @()
    $script:Skipped = New-Object 'System.Collections.Generic.List[object]'
    $script:DotItems = New-Object 'System.Collections.Generic.List[object]'
    # The Windows installations and boot or recovery partitions met in the scan (saved with its results).
    $script:InstallRoots = New-Object 'System.Collections.Generic.List[string]'
    $script:UnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:OuterUnitCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    # The game, program or project ABOVE a chosen folder (not part of the scan), by folder; and the folders of
    # running programs and installed apps inside the scanned folders, as a set (from the scan's start).
    $script:AncestorCache = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $script:LockRootSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    # Step 4: the chosen folders themselves, as folder records (see New-RootRecords), and the games, programs
    # and projects found (outermost ones only; saved with the results).
    $script:RootRecs = $null
    $script:AppUnits = @()
    $script:ItemCategory = @{}
    $script:ItemSkipped = @{}
    # Each chosen folder's role (container or group, see Set-RootRoles), the group items made for chosen
    # folders and for profile folders side by side on a drive (kept apart from $script:Tops), and the roles you switched.
    $script:RootRoles = New-Object 'System.Collections.Generic.List[object]'
    $script:GroupTops = New-Object 'System.Collections.Generic.List[object]'
    $script:RoleOverrides = @{}
    $script:RecycleBinCache = @{}
}

$script:Desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
if ([string]::IsNullOrWhiteSpace($script:Desktop)) { $script:Desktop = Join-Path $HOME 'Desktop' }

$script:Job = $null
$script:ApplyJob = $null
$script:ScanId = 0
$script:Scanned = $false
# When the scan behind the results shown finished ('yyyy-MM-dd HH:mm'); the page header shows it.
$script:ScanFinished = $null
# Where the last copy of these results was saved for comparing (Reports\Baselines\...), for the page.
$script:SavedScanPath = $null
$script:Finished = $false
$script:StopServer = $false
$script:LastHeartbeat = Get-Date
# When Test-SelfStop last ran: a long gap means the PC slept, or one step held up the server.
$script:LastStopCheck = $null
$script:ClosingAt = $null
$script:ScanRoots = @()
Reset-ScanCollections
# Step 4: the games, programs and projects found, by top-level item.
$script:TopUnits = @{}
$script:CategoryDestinations = @{}
$script:CategorySkipped = @{}
$script:ProtectedRoots = New-Object 'System.Collections.Generic.List[string]'
$script:ReviewedSignature = $null
$script:OpLog = New-Object 'System.Collections.Generic.List[string]'
$script:LastReportPath = $null
$script:LastCsvPath = $null
$script:RecycleVolumes = $null
$script:HashCache = $null
# Chosen folders inside a chosen Windows installation (scanned on their own, skipped by its walk), and why saved
# results were not loaded.
$script:NestedRoots = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$script:NestedParents = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
# The folders you excluded from the scan behind the results (saved with them, Set-ScanExcluded): the list as chosen, the
# same as a set for the walk, and the folders that hold one inside a chosen folder (nothing in those is removed: what
# marks a game or program may be in the part that was not read).
$script:ScanExcluded = @()
$script:ScanExcludedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$script:ExcludedHolders = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
$script:ResultsNote = $null
# The context of a folder outside every Windows installation (Get-ScanSkip), made once.
$script:PlainSkipContext = @{ Folder = $null; IsDriveRoot = $false; IsInstallRoot = $false; InstallRoot = $null; Kind = $null }

