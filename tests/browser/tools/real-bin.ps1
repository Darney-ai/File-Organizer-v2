# S12 real Recycle Bin test (builds 2 and 3). ASCII only. Runs the organizer's own removal code (Send-ToBinOrParked,
# Invoke-RecycleCall, Get-BinPause) from a PRIVATE COPY of the program (-Program <folder with Organize-Files.ps1>, from
# git archive of the commit under test), in -TestMode (no server, no port). NEVER run by the normal suite. Mode Real touches
# the real Recycle Bin of C:, so it runs only with the user present, in a test turn, one step at a time.
#   -Mode Dry       : lists every path it reads or touches; changes nothing, creates nothing.
#   -Mode Rehearse  : Windows' Recycle Bin call and the bin reader are stood in for (a fake bin folder inside the test folder);
#                     the real bin is never called or changed. Capacity and volume are read (read only).
#   -Mode Real      : the REAL Recycle Bin. Refuses to run without -Go, one step at a time (-Step 1,2,3,4,5,Clean).
# All files live in ONE folder: %TEMP%\e2e-test\bin-real-<stamp> (Rehearse: bin-real-rehearse-<stamp>), found again by -Test.
param(
    [ValidateSet('Dry', 'Rehearse', 'Real')][string]$Mode = 'Dry',
    [string]$Step = 'all',
    [string]$Test = '',
    [switch]$Go,
    [string]$Program = '',
    [switch]$KeepTest
)
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:TEMP 'e2e-test'
$arc = $Program
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $Test) { $Test = Join-Path $base ($(if ($Mode -eq 'Real') { 'bin-real-' } else { 'bin-real-rehearse-' }) + $stamp) }
$onlyUnder = [IO.Path]::GetFullPath($base).TrimEnd('\') + '\'
if (-not ([IO.Path]::GetFullPath($Test).StartsWith($onlyUnder, [StringComparison]::OrdinalIgnoreCase))) { throw "Test folder outside $onlyUnder : $Test" }
# GATE: the test folder is a folder named bin-real-* directly under %TEMP%\e2e-test, nothing else.
if ((Split-Path -Parent ([IO.Path]::GetFullPath($Test))).TrimEnd('\') -ne $onlyUnder.TrimEnd('\') -or (Split-Path -Leaf $Test) -notlike 'bin-real-*') { throw "GATE: the test folder must be %TEMP%\e2e-test\bin-real-*: $Test" }
if ($Mode -ne 'Dry' -and (-not $Program -or -not (Test-Path -LiteralPath (Join-Path $Program 'Organize-Files.ps1')))) { throw 'GATE: -Program must be a folder with Organize-Files.ps1 (a git archive of the commit under test)' }
[Environment]::CurrentDirectory = $base; Set-Location $base

# --- the paths of the test (all inside $Test) ---------------------------------------------------------------------------
$P = [ordered]@{
    One       = Join-Path $Test 'step1\x1.txt'
    Folder    = Join-Path $Test 'step2\fold'
    FolderA   = Join-Path $Test 'step2\fold\a.txt'
    FolderB   = Join-Path $Test 'step2\fold\b.txt'
    Sparse    = Join-Path $Test 'step4\bigger-than-bin.bin'
    Pause     = Join-Path $Test 'step5\just-too-big.bin'
    FakeBin   = Join-Path $Test 'fakebin'
    Copy      = $arc
}
$touch = @(
    "READ   registry HKCU\...\Explorer\BitBucket\Volume (C: volume key, capacity of C:'s bin)",
    "READ   WMI Win32_Volume, C:\ bin size via SHQueryRecycleBinW (read only)",
    "READ   private program copy $arc (settings/halt files are written INSIDE it only)",
    "CREATE $Test and its files: $($P.One), $($P.FolderA), $($P.FolderB), $($P.Sparse) (sparse, no disk space), $($P.Pause) (sparse)",
    "REAL   only in -Mode Real with -Go: step 1 sends $($P.One) to C:'s bin and restores it by that exact path;",
    "       step 2 the same for $($P.Folder); step 4 sends $($P.Sparse) (Windows asks; the user answers No);",
    "       step 5 sends nothing (the item is refused before Windows is called)",
    "DELETE at the end: $Test only (links first; none are made)"
)
if ($Mode -eq 'Dry') { $touch; "Test folder would be: $Test"; return }

function Read-Bin { $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\support\bin-query.ps1') -Root 'C:\'; $a = ([string]$o).Trim().Split(' '); [pscustomobject]@{ Items = [long]$a[0]; Bytes = [long]$a[1] } }

# --- fixture ------------------------------------------------------------------------------------------------------------
function New-Sparse([string]$Path, [long]$Length) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllBytes($Path, [byte[]]@())
    & fsutil.exe sparse setflag $Path | Out-Null
    $fs = [IO.File]::Open($Path, 'Open', 'Write'); try { $fs.SetLength($Length) } finally { $fs.Dispose() }
}
function New-Fixture($Limit, $Margin) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($P.One)); [IO.File]::WriteAllBytes($P.One, [byte[]]@(65))
    [void][IO.Directory]::CreateDirectory($P.Folder)
    [IO.File]::WriteAllBytes($P.FolderA, (New-Object byte[] 100)); [IO.File]::WriteAllBytes($P.FolderB, (New-Object byte[] 200))
    New-Sparse $P.Sparse ($Limit + 1GB)
    New-Sparse $P.Pause ($Limit - $Margin - 1000)
    # GUARD: the pause item fits the bin by size but not by the room left now, which depends on what the bin holds. What it
    # was sized against is written down; step 5 stops if the bin differs (an emptied bin would let the item in).
    $now = Read-Bin
    if ($now.Bytes -lt 600000) { throw "GATE: the bin holds only $($now.Bytes) bytes: no item can fit by size and not by room" }
    [IO.File]::WriteAllText((Join-Path $Test 'sized-against.json'), (ConvertTo-Json @{ Items = $now.Items; Bytes = $now.Bytes; Limit = $Limit; Margin = $Margin } -Compress))
}
function Get-Limits {
    $v = Get-CimInstance Win32_Volume | Where-Object { $_.Name -eq 'C:\' }
    $id = [regex]::Match([string]$v.DeviceID, '\{[0-9A-Fa-f-]{36}\}').Value
    $max = (Get-ItemProperty -LiteralPath "Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$id").MaxCapacity
    $limit = [long]$max * 1MB
    [pscustomobject]@{ Limit = $limit; Margin = [long][Math]::Max([Math]::Ceiling($limit * 0.2), 1GB) }
}

# --- the probe, run in its own PowerShell with the private copy dot-sourced -------------------------------------------
$probe = Join-Path $Test 'probe.ps1'
$probeText = @'
param([string]$Mode, [string]$Step, [string]$Arc, [string]$Test, [string]$OnePath, [string]$FolderPath, [string]$SparsePath, [string]$PausePath, [string]$FakeBin, [string]$BinQuery, [long]$BaseItems = 0, [long]$BaseBytes = 0)
$ErrorActionPreference = 'Stop'
. (Join-Path $Arc 'Organize-Files.ps1') -TestMode
$script:PartitionTypeReader = { @() }
$Settings.UseToDeleteFolder = $false
function Real-Bin { $o = [string](& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $BinQuery -Root 'C:\'); $a = $o.Trim().Split(' '); [pscustomobject]@{ Items = [long]$a[0]; Bytes = [long]$a[1] } }
if ($Mode -eq 'Rehearse') {
    [void][IO.Directory]::CreateDirectory($FakeBin)
    $script:RecycleCall = { param([string]$Path) $dst = Join-Path $FakeBin ([guid]::NewGuid().ToString('N').Substring(0, 8) + '_' + [IO.Path]::GetFileName($Path)); if ([IO.Directory]::Exists($Path)) { [IO.Directory]::Move($Path, $dst) } else { [IO.File]::Move($Path, $dst) }; 0 }
    $script:BinReader = { param([string]$Root) $items = 0L; $bytes = 0L; foreach ($e in [IO.Directory]::GetFileSystemEntries($FakeBin)) { $items++; if ([IO.Directory]::Exists($e)) { $bytes += Get-FolderSize $e } else { $bytes += ([IO.FileInfo]$e).Length } }; [pscustomobject]@{ Bytes = ($bytes + $BaseBytes); Items = ($items + $BaseItems) } }
}
function Out-Line($k, $v) { "{0,-34} {1}" -f $k, $v }
function Restore-FromBin([string]$FullPath) {
    # By the exact original path only. The shell's Recycle Bin folder lists each item's original folder and name.
    $shell = New-Object -ComObject Shell.Application; $bin = $shell.NameSpace(10)
    $folder = [IO.Path]::GetDirectoryName($FullPath); $name = [IO.Path]::GetFileName($FullPath)
    $hits = @($bin.Items() | Where-Object { ($bin.GetDetailsOf($_, 1)).TrimEnd('\') -ieq $folder -and ($_.Name -ieq $name -or ($bin.GetDetailsOf($_, 0)) -ieq $name) })
    if ($hits.Count -ne 1) { throw "Expected exactly one item in the bin for $FullPath, found $($hits.Count): nothing restored" }
    $hits[0].InvokeVerb('undelete')
    Start-Sleep -Milliseconds 800
    return (Test-Path -LiteralPath $FullPath)
}
$limits = Get-DriveBinEligibility $OnePath 1
Out-Line 'mode' $Mode
Out-Line 'step' $Step
Out-Line 'interactive session' (Test-BinSessionInteractive)
Out-Line 'eligibility for a 1 byte file' ("Eligible=$($limits.Eligible) Reason=$($limits.Reason)")
if ($Step -in '1', 'all') {
    $b0 = if ($Mode -eq 'Real') { Real-Bin } else { Read-BinContents 'C:\' }
    $r = Send-ToBinOrParked $OnePath $false 1 'real1'
    $b1 = if ($Mode -eq 'Real') { Real-Bin } else { Read-BinContents 'C:\' }
    Out-Line 'step1 How' $r.How
    Out-Line 'step1 bin before' "$($b0.Items) items, $($b0.Bytes) bytes"
    Out-Line 'step1 bin after' "$($b1.Items) items, $($b1.Bytes) bytes"
    Out-Line 'step1 grew by' "$($b1.Items - $b0.Items) item(s), $($b1.Bytes - $b0.Bytes) byte(s); file length was 1"
    Out-Line 'step1 file gone from place' (-not (Test-Path -LiteralPath $OnePath))
    if ($Mode -eq 'Real') { Out-Line 'step1 restored by its path' (Restore-FromBin $OnePath); Out-Line 'step1 bin after restore' ((Real-Bin) | ForEach-Object { "$($_.Items) items, $($_.Bytes) bytes" }) }
}
if ($Step -in '2', 'all') {
    $size = Get-FolderSize $FolderPath
    $b0 = if ($Mode -eq 'Real') { Real-Bin } else { Read-BinContents 'C:\' }
    $r = Send-ToBinOrParked $FolderPath $true $size 'real2'
    $b1 = if ($Mode -eq 'Real') { Real-Bin } else { Read-BinContents 'C:\' }
    Out-Line 'step2 Get-FolderSize' $size
    Out-Line 'step2 How' $r.How
    Out-Line 'step2 bin before' "$($b0.Items) items, $($b0.Bytes) bytes"
    Out-Line 'step2 bin after' "$($b1.Items) items, $($b1.Bytes) bytes"
    Out-Line 'step2 grew by' "$($b1.Items - $b0.Items) item(s), $($b1.Bytes - $b0.Bytes) byte(s); folder holds 300 byte(s)"
    Out-Line 'step3 bytes equal sizes?' "file: $(($b1.Bytes - $b0.Bytes) -eq 300) (folder 300, Get-FolderSize $size)"
    if ($Mode -eq 'Real') { Out-Line 'step2 restored by its path' (Restore-FromBin $FolderPath); Out-Line 'step2 bin after restore' ((Real-Bin) | ForEach-Object { "$($_.Items) items, $($_.Bytes) bytes" }) }
}
if ($Step -in '4', 'all') {
    $len = ([IO.FileInfo]$SparsePath).Length
    $e = Get-RecycleBinEligibility $SparsePath $len
    Out-Line 'step4 sparse length' $len
    Out-Line 'step4 organizer says (before Windows)' ("Eligible=$($e.Eligible): $($e.Reason)")
    if ($Mode -eq 'Real') {
        # The new helper alone, as the organizer's last call: Windows asks "delete for good?" (no owner window).
        $b0 = Real-Bin
        $code = [OrganizerPhysical]::Recycle($SparsePath)
        $b1 = Real-Bin
        Out-Line 'step4 Recycle() result' "$code (1223 = answered No)"
        Out-Line 'step4 file still there' (Test-Path -LiteralPath $SparsePath)
        Out-Line 'step4 bin change' "$($b1.Items - $b0.Items) item(s), $($b1.Bytes - $b0.Bytes) byte(s)"
    } else { Out-Line 'step4 Windows call' 'not made in this mode' }
}
if ($Step -in '5', 'all') {
    $len = ([IO.FileInfo]$PausePath).Length
    # GUARD: the item is refused only because the room left is a little short. If the bin changed since the item was sized
    # (emptied, or an item restored), the room may now fit it and the organizer would send 6 GB to the real bin: no step 5.
    $sized = Get-Content -LiteralPath (Join-Path $Test 'sized-against.json') -Raw | ConvertFrom-Json
    $nowBin = Real-Bin
    if ([long]$sized.Items -ne $nowBin.Items -or [long]$sized.Bytes -ne $nowBin.Bytes) { throw "GUARD: the bin changed since step 5's item was sized ($($sized.Items) items, $($sized.Bytes) bytes then; $($nowBin.Items) items, $($nowBin.Bytes) bytes now): step 5 is not run" }
    $excess = $len - ([long]$sized.Limit - [long]$sized.Margin - [long]$nowBin.Bytes)
    if ($excess -lt 300000) { throw "GUARD: the item exceeds the room by only $excess bytes: step 5 is not run" }
    Out-Line 'step5 guard' "bin as sized ($($nowBin.Items) items, $($nowBin.Bytes) bytes), item exceeds the room by $excess bytes"
    $e = Get-RecycleBinEligibility $PausePath $len
    $pause = Get-BinPause $PausePath $len 'real5'
    Out-Line 'step5 item length' $len
    Out-Line 'step5 Eligible' $e.Eligible
    Out-Line 'step5 NoRoom' $e.NoRoom
    Out-Line 'step5 reason' $e.Reason
    Out-Line 'step5 pause' $(if ($pause) { "Kind=$($pause.Kind) Needed=$($pause.Needed) Room=$($pause.Room) Margin=$($pause.Margin)" } else { 'none' })
    $s = Send-ToBinOrParked $PausePath $false $len 'real5'
    Out-Line 'step5 Send-ToBinOrParked' "How=$($s.How) NoRoom=$($s.NoRoom) (nothing was sent: $((Test-Path -LiteralPath $PausePath)) = still there)"
}
'@
function Invoke-Probe([string]$StepName) {
    if (-not (Test-Path -LiteralPath $Test)) { [void][IO.Directory]::CreateDirectory($Test) }
    [IO.File]::WriteAllText($probe, $probeText, (New-Object Text.UTF8Encoding($true)))
    $args2 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $probe, '-Mode', $Mode, '-Step', $StepName, '-Arc', $arc, '-Test', $Test, '-OnePath', $P.One, '-FolderPath', $P.Folder, '-SparsePath', $P.Sparse, '-PausePath', $P.Pause, '-FakeBin', $P.FakeBin, '-BinQuery', (Join-Path $PSScriptRoot '..\support\bin-query.ps1'), '-BaseItems', [string]$before.Items, '-BaseBytes', [string]$before.Bytes)
    & powershell.exe @args2 | Where-Object { $_ -notmatch '^(    |Effective settings)' }
}

if ($Mode -eq 'Real' -and -not $Go) { $touch; "Real mode needs -Go (one step at a time). Nothing was done."; return }
$script:before = Read-Bin; $before = $script:before
"C: bin before: $($before.Items) items, $($before.Bytes) bytes"
if (-not (Test-Path -LiteralPath $Test)) { $l = Get-Limits; "C: bin limit $($l.Limit), margin $($l.Margin)"; New-Fixture $l.Limit $l.Margin }
"Test folder: $Test"
if ($Step -eq 'Clean') {
    if ($Mode -eq 'Real' -and -not $Go) { return }
} else { Invoke-Probe $Step }
$after = Read-Bin
"C: bin after: $($after.Items) items, $($after.Bytes) bytes"
if ($after.Items -ne $before.Items -or $after.Bytes -ne $before.Bytes) { "NOTE: the bin changed by $($after.Items - $before.Items) item(s), $($after.Bytes - $before.Bytes) byte(s) during this step" }
if ($Mode -eq 'Rehearse' -and -not $KeepTest -or $Step -eq 'Clean') {
    [IO.Directory]::Delete('\\?\' + $Test, $true)
    "Test folder removed: $Test"
}
