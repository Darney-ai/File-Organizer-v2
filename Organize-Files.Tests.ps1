# Tests for Organize-Files.ps1 (Pester 3.4):  Invoke-Pester .\Organize-Files.Tests.ps1
# Every run works in a new folder %TEMP%\organize-files-tests-<time>-<id>, which stays there afterwards. Scans read a
# small fixture in that folder through a temporary subst drive, because %TEMP% sits under AppData, which the
# organizer never scans. Removal is only tried where it must be refused, or with Windows' Recycle Bin call stood in for
# (step 15), so the real Recycle Bin is never used. Moving (step 9) only happens between two
# folders of that test folder, and what it removes goes to _to_delete inside it: a subst drive has no Recycle Bin.
$ErrorActionPreference = 'Stop'
$projectRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$sourceScript = Join-Path $projectRoot 'Organize-Files.ps1'
$runRoot = Join-Path $env:TEMP ('organize-files-tests-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
$copyRoot = Join-Path $runRoot 'organizer'
New-Item -ItemType Directory -Path $copyRoot | Out-Null
# The organizer is several files (step 19): its script, src\*.ps1, csharp\*.cs and web\index.html. A copy takes all of them.
function Copy-OrganizerTree([string]$Destination) {
    Copy-Item -LiteralPath $sourceScript -Destination $Destination
    foreach ($folder in 'src', 'csharp', 'web') { Copy-Item -LiteralPath (Join-Path $projectRoot $folder) -Destination $Destination -Recurse }
}
# The text of all its files, the script first (with -ScriptsOnly: the .ps1 files, as one script).
function Get-OrganizerSourceText([string]$Root, [switch]$ScriptsOnly) {
    $files = @(Join-Path $Root 'Organize-Files.ps1') + @(Get-ChildItem -LiteralPath (Join-Path $Root 'src') -Filter *.ps1 | Sort-Object Name | ForEach-Object FullName)
    if (-not $ScriptsOnly) { $files += @(Get-ChildItem -LiteralPath (Join-Path $Root 'csharp') -Filter *.cs | Sort-Object Name | ForEach-Object FullName); $files += @('index', 'review' | ForEach-Object { Join-Path $Root "web\$_.html" }) }
    return (($files | ForEach-Object { [IO.File]::ReadAllText($_) }) -join "`n")
}
Copy-OrganizerTree $copyRoot
Write-Host "Test folder (kept afterwards): $runRoot"

# Starts a copy of the organizer in its own process (-TestMode: no server) with the given settings file.
# With a probe, the probe script dot-sources the copy and prints what it finds. With $null as the settings,
# there is no file: the copy writes its defaults. With -Prepare, that script block gets the copy's folder first.
function Invoke-SettingsCase($SettingsJson, [string]$Probe = $null, [scriptblock]$Prepare = $null) {
    $caseRoot = Join-Path $runRoot ('case-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $caseRoot | Out-Null
    $scriptCopy = Join-Path $caseRoot 'Organize-Files.ps1'
    Copy-OrganizerTree $caseRoot
    if ($Prepare) { & $Prepare $caseRoot }
    if ($null -ne $SettingsJson) { [IO.File]::WriteAllText((Join-Path $caseRoot 'Organize-Files.settings.json'), $SettingsJson, (New-Object System.Text.UTF8Encoding($false))) }
    $entry = $scriptCopy
    if ($Probe) {
        $entry = Join-Path $caseRoot 'probe.ps1'
        # The probe stands in for Windows' list of partitions too (step 20), so no probe depends on this PC's partitions.
        [IO.File]::WriteAllText($entry, ". '$($scriptCopy.Replace("'", "''"))' -TestMode`n`$script:PartitionTypeReader = { @() }`n" + $Probe, (New-Object System.Text.UTF8Encoding($true)))
    }
    $stdout = Join-Path $caseRoot 'stdout.txt'; $stderr = Join-Path $caseRoot 'stderr.txt'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"{1}' -f $entry, $(if ($Probe) { '' } else { ' -TestMode' })
    $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $log = @(Get-ChildItem -LiteralPath (Join-Path $caseRoot 'Reports') -Filter 'FileOrganizer-*.log' -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = ([IO.File]::ReadAllText($stdout) + "`n" + [IO.File]::ReadAllText($stderr)); Log = $log; Folder = $caseRoot }
}

function Get-FreeDriveLetter {
    $used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
    foreach ($letter in 'Z', 'Y', 'X', 'W', 'V', 'U', 'T', 'S', 'R', 'Q', 'P', 'O', 'N', 'M') { if ($used -notcontains $letter) { return $letter } }
    throw 'No free drive letter for the test fixture.'
}

# The fixture: Small sits wholly inside Big; "Kyiv 2019" and "Backup" share 9 of their 10 files.
$fixtureRoot = Join-Path $runRoot 'fixture'
function New-FixtureFile([string]$Relative, [int]$Seed) {
    $path = Join-Path $fixtureRoot $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $bytes = New-Object byte[] 4096
    (New-Object Random $Seed).NextBytes($bytes)
    [IO.File]::WriteAllBytes($path, $bytes)
}
New-FixtureFile 'Inside\Small\p1.dat' 1
New-FixtureFile 'Inside\Big\p1.dat' 1
New-FixtureFile 'Inside\Big\p2.dat' 2
foreach ($k in 1..9) { New-FixtureFile "Overlap\Kyiv 2019\q$k.jpg" (10 + $k); New-FixtureFile "Overlap\Backup\q$k.jpg" (10 + $k) }
New-FixtureFile 'Overlap\Kyiv 2019\qa.jpg' 20
New-FixtureFile 'Overlap\Backup\qb.jpg' 21
$fixtureLetter = Get-FreeDriveLetter
$fixtureDrive = "$($fixtureLetter):\"
[void](& subst.exe "$($fixtureLetter):" $fixtureRoot)

# Games and programs: a game with three language packs (the same files) and a sound folder inside another, a
# loose copy of one language pack, a second copy of the whole game, two copies of a game in a folder of
# games, a program with two language folders, and a second game whose sound folder is whole inside the first.
$gamesRoot = Join-Path $runRoot 'games'
function New-GameFile([string]$Relative, [int]$Seed) {
    $path = Join-Path $gamesRoot $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $bytes = New-Object byte[] 4096
    (New-Object Random $Seed).NextBytes($bytes)
    [IO.File]::WriteAllBytes($path, $bytes)
}
foreach ($game in 'Games\Dragon Age Origins', 'Backup\Dragon Age Origins') {
    New-GameFile "$game\bin_ship\DAOrigins.exe" 100; New-GameFile "$game\bin_ship\binkw32.dll" 101
    foreach ($language in 'en-us', 'pl-pl', 'ru-ru') { foreach ($k in 1..4) { New-GameFile "$game\Addins\dao_prc_str\module\audio\vo\$language\v$k.fsb" (110 + $k) } }
    foreach ($k in 1..4) { New-GameFile "$game\packages\core\sound\all\s$k.fsb" (120 + $k) }
    foreach ($k in 1..3) { New-GameFile "$game\packages\core\sound\part\s$k.fsb" (120 + $k) }
}
foreach ($k in 1..4) { New-GameFile "Music\vo\v$k.fsb" (110 + $k) }
foreach ($game in 'GameA', 'GameA backup') { New-GameFile "Games\Strategy\$game\GameA.exe" 200; New-GameFile "Games\Strategy\$game\engine.dll" 201; New-GameFile "Games\Strategy\$game\data1.pak" 202 }
New-GameFile 'Programs\Tool\tool.exe' 300; New-GameFile 'Programs\Tool\tool.dll' 301; New-GameFile 'Programs\Tool\lang\en\t.txt' 302; New-GameFile 'Programs\Tool\lang\de\t.txt' 302
New-GameFile 'Other games\GameB\bin_ship\GameB.exe' 400; New-GameFile 'Other games\GameB\bin_ship\binkw32.dll' 401
foreach ($k in 1..2) { New-GameFile "Other games\GameB\sound\shared\s$k.fsb" (120 + $k) }
# Old add-ins kept loose in Documents: one language pack, so the whole folder is inside the game's own.
foreach ($k in 1..4) { New-GameFile "Documents\Old add-ins\dao_prc_str\module\audio\vo\en-us\v$k.fsb" (110 + $k) }
# A user profile with the game's data in Documents\BioWare (two language packs with a file of their own, so
# they are not whole inside the game, and a save), and a loose copy of a language pack.
foreach ($language in 'en-us', 'ru-ru') { foreach ($k in 1..4) { New-GameFile "Profile\Documents\BioWare\Dragon Age\packs\$language\v$k.fsb" (110 + $k) } }
New-GameFile 'Profile\Documents\BioWare\Dragon Age\packs\readme.txt' 601
New-GameFile 'Profile\Documents\BioWare\Dragon Age\Characters\Hero\Hero.das' 600
foreach ($k in 1..4) { New-GameFile "Profile\Documents\Loose vo\v$k.fsb" (110 + $k) }
# Files over 128 KB (twice PartialHashBytes) for steps 2 and 3, in two folders that only the tests of the reading
# order and of continuing a scan choose. Mid.bin has the size and the first and last 64 KB of Same.bin but
# another middle: only step 3's full SHA-256 tells them apart. The note.txt files are small: step 2 reads them whole.
function New-LargeFile([string]$Relative, [int]$EndsSeed, [int]$MiddleSeed) {
    $path = Join-Path $gamesRoot $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $bytes = New-Object byte[] 300000
    (New-Object Random $EndsSeed).NextBytes($bytes)
    $middle = New-Object byte[] 100000
    (New-Object Random $MiddleSeed).NextBytes($middle)
    [Array]::Copy($middle, 0, $bytes, 100000, 100000)
    [IO.File]::WriteAllBytes($path, $bytes)
}
foreach ($set in 'Reading order', 'Continue') {
    New-LargeFile "$set\b\Same.bin" 700 701; New-LargeFile "$set\A\Same.bin" 700 701; New-LargeFile "$set\c\Mid.bin" 700 702
    New-LargeFile "$set\D\Other.bin" 710 711; New-LargeFile "$set\e\Other.bin" 710 711
    New-GameFile "$set\b\note.txt" 720; New-GameFile "$set\D\note.txt" 720
}
$gamesLetter = Get-FreeDriveLetter
$gamesDrive = "$($gamesLetter):"
[void](& subst.exe $gamesDrive $gamesRoot)

# What moves together (step 8). A drive with profile folders side by side, a folder of music, an archive next to
# its folder, a disk image, two shortcuts, two empty folders (Sorted is the destination in the tests); and below
# Holder, chosen folders of their own: a backup (one group; its .git folder and Thumbs.db are skipped by the scan
# but move with it), a catch-all folder (sorted item by item), and an old copy with a protected folder deep inside.
$organizeRoot = Join-Path $runRoot 'organize'
function New-OrganizeFile([string]$Relative, [int]$Seed, [int]$Size = 4096) {
    $path = Join-Path $organizeRoot $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $bytes = New-Object byte[] $Size
    (New-Object Random $Seed).NextBytes($bytes)
    [IO.File]::WriteAllBytes($path, $bytes)
}
New-OrganizeFile 'Desktop\note.txt' 801; New-OrganizeFile 'Documents\letter.docx' 802; New-OrganizeFile 'Downloads\setup.exe' 803; New-OrganizeFile 'Pictures\cat.jpg' 804
foreach ($k in 1..3) { New-OrganizeFile "Music Collection\s$k.mp3" (805 + $k) }
New-OrganizeFile 'Lab5\Main.java' 810; New-OrganizeFile 'Lab5\Notes.txt' 811; New-OrganizeFile 'Lab5.zip' 812
New-OrganizeFile 'Setup.iso' 813; New-OrganizeFile 'Shop.lnk' 814 100; New-OrganizeFile 'Site.url' 815 100
foreach ($empty in '3D Objects', 'Nothing', 'Sorted') { [void][IO.Directory]::CreateDirectory((Join-Path $organizeRoot $empty)) }
New-OrganizeFile 'Holder\Backup\docs\a.docx' 820; New-OrganizeFile 'Holder\Backup\docs\b.docx' 821; New-OrganizeFile 'Holder\Backup\photos\p1.jpg' 822; New-OrganizeFile 'Holder\Backup\tool.exe' 823
New-OrganizeFile 'Holder\Backup\.git\objects\x' 824 1000; New-OrganizeFile 'Holder\Backup\Thumbs.db' 825 100
New-OrganizeFile 'Holder\Unsorted\x.pdf' 826; New-OrganizeFile 'Holder\Unsorted\y.jpg' 827; New-OrganizeFile 'Holder\Unsorted\Trip\t1.jpg' 828
New-OrganizeFile 'Holder\Old copy\stuff\AppData\cfg.txt' 829; New-OrganizeFile 'Holder\Old copy\readme.txt' 830
$organizeLetter = Get-FreeDriveLetter
$organizeDrive = "$($organizeLetter):"
[void](& subst.exe $organizeDrive $organizeRoot)

# Windows and its folders, wherever they are (steps 10 and 13). Nothing here is a real Windows: a folder is the
# Windows of an installation when it holds System32\config. Two drives:
#  - a data drive: a Unity project with an Editor\Windows folder, a loose copy of a file in it, folders with
#    AppData, System Volume Information and .Trash-1000 deep inside, a folder that only has the name Windows, a git
#    project, Program Files at the top, the copy of an old PC (a Windows installation inside a folder), and Sorted
#    (the destination in the tests);
#  - a Windows drive: Windows, the program folders, ProgramData, Recovery, a page file, two user profiles with their
#    registry files and Default, a file and a folder right at the top. stray.jpg has the bytes of Ann's photo.jpg.
function New-TreeFile([string]$Root, [string]$Relative, [int]$Seed, [int]$Size = 4096) {
    $path = Join-Path $Root $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $bytes = New-Object byte[] $Size
    (New-Object Random $Seed).NextBytes($bytes)
    [IO.File]::WriteAllBytes($path, $bytes)
}
$protectRoot = Join-Path $runRoot 'protect'
New-TreeFile $protectRoot 'Unity proj\Library\PackageCache\pkg\Editor\Windows\Win.cs' 1001; New-TreeFile $protectRoot 'Unity proj\Assets\Main.cs' 1002
New-TreeFile $protectRoot 'Loose\Win.cs' 1001
New-TreeFile $protectRoot 'Has AppData\cfg\AppData\x.txt' 1003; New-TreeFile $protectRoot 'Has AppData\a.txt' 1004
New-TreeFile $protectRoot 'Has SVI\d\System Volume Information\x.txt' 1005; New-TreeFile $protectRoot 'Has SVI\a.txt' 1006
New-TreeFile $protectRoot 'Has Trash\d\.Trash-1000\x.txt' 1007; New-TreeFile $protectRoot 'Has Trash\a.txt' 1008
New-TreeFile $protectRoot 'Plain\Windows\notes.txt' 1009
New-TreeFile $protectRoot 'Git project\.git\objects\pack.bin' 1010 3000; New-TreeFile $protectRoot 'Git project\.gitignore' 1011 50
New-TreeFile $protectRoot 'Git project\code\main.c' 1012; New-TreeFile $protectRoot 'Git project\Thumbs.db' 1013 100
New-TreeFile $protectRoot 'Program Files\Tool\tool.exe' 1014
New-TreeFile $protectRoot 'Old PC\Windows\System32\config\SYSTEM' 1015; New-TreeFile $protectRoot 'Old PC\Program Files\App\app.exe' 1016
New-TreeFile $protectRoot 'Old PC\Users\Ann\NTUSER.DAT' 1017; New-TreeFile $protectRoot 'Old PC\Users\Ann\Pictures\cat.jpg' 1018
New-TreeFile $protectRoot 'Old PC\Users\Default\NTUSER.DAT' 1019; New-TreeFile $protectRoot 'Old PC\pagefile.sys' 1020; New-TreeFile $protectRoot 'Old PC\Stuff\doc.txt' 1021
[void][IO.Directory]::CreateDirectory((Join-Path $protectRoot 'Sorted'))
$protectLetter = Get-FreeDriveLetter
$protectDrive = "$($protectLetter):"
[void](& subst.exe $protectDrive $protectRoot)
$windowsRoot = Join-Path $runRoot 'windows-drive'
New-TreeFile $windowsRoot 'Windows\System32\config\SYSTEM' 1101; New-TreeFile $windowsRoot 'Windows\explorer.exe' 1102
New-TreeFile $windowsRoot 'Program Files\App\app.exe' 1103; New-TreeFile $windowsRoot 'Program Files (x86)\Old\old.exe' 1104
New-TreeFile $windowsRoot 'ProgramData\Vendor\data.bin' 1105; New-TreeFile $windowsRoot 'Recovery\r.bin' 1106; New-TreeFile $windowsRoot 'pagefile.sys' 1107
New-TreeFile $windowsRoot 'Users\Ann\NTUSER.DAT' 1108; New-TreeFile $windowsRoot 'Users\Ann\ntuser.dat.LOG1' 1109; New-TreeFile $windowsRoot 'Users\Ann\AppData\Local\cache.bin' 1110
New-TreeFile $windowsRoot 'Users\Ann\Desktop\photo.jpg' 1111; New-TreeFile $windowsRoot 'Users\Ann\Downloads\setup.exe' 1112; New-TreeFile $windowsRoot 'Users\Ann\Downloads\Trip\t1.jpg' 1113
New-TreeFile $windowsRoot 'Users\Default\NTUSER.DAT' 1114; New-TreeFile $windowsRoot 'Users\Default\Desktop\template.txt' 1115
New-TreeFile $windowsRoot 'Users\Public\Documents\p.txt' 1116
New-TreeFile $windowsRoot 'stray.jpg' 1111; New-TreeFile $windowsRoot 'Data\notes.txt' 1117
$windowsLetter = Get-FreeDriveLetter
$windowsDrive = "$($windowsLetter):"
[void](& subst.exe $windowsDrive $windowsRoot)

# Folders not to move (step 11). A drive with photos already sorted (Photos, kept in place), a loose copy of one of
# them (a.jpg is in three folders, so it is one row of files), a folder that holds a kept folder (Outer\Inner), a kept
# folder that is also a destination (Docs) and a file to move into it, an archive next to its folder, three profile
# folders side by side, and a backup that becomes a chosen folder of its own with a kept folder inside.
$keepRoot = Join-Path $runRoot 'keep'
New-TreeFile $keepRoot 'Photos\2019\a.jpg' 3001; New-TreeFile $keepRoot 'Photos\2019\b.jpg' 3002
New-TreeFile $keepRoot 'Photos\2020\a.jpg' 3001; New-TreeFile $keepRoot 'Photos\2020\c.jpg' 3003
New-TreeFile $keepRoot 'Loose\a.jpg' 3001; New-TreeFile $keepRoot 'Loose\d.jpg' 3004
New-TreeFile $keepRoot 'Outer\Inner\keep.txt' 3005; New-TreeFile $keepRoot 'Outer\other.txt' 3006
New-TreeFile $keepRoot 'Docs\x.pdf' 3007; New-TreeFile $keepRoot 'letter.docx' 3008
New-TreeFile $keepRoot 'Album\s1.mp3' 3009; New-TreeFile $keepRoot 'Album.zip' 3010
New-TreeFile $keepRoot 'Desktop\n.txt' 3011; New-TreeFile $keepRoot 'Downloads\setup.exe' 3012; New-TreeFile $keepRoot 'Pictures\p.jpg' 3013
New-TreeFile $keepRoot 'Backup 2018\sub\deep.txt' 3014; New-TreeFile $keepRoot 'Backup 2018\top.txt' 3015
$keepLetter = Get-FreeDriveLetter
$keepDrive = "$($keepLetter):"
[void](& subst.exe $keepDrive $keepRoot)

# Biggest saving first (step 14): three groups of identical files in one folder each, found small, big, middle.
$orderRoot = Join-Path $runRoot 'order'
foreach ($spec in @(@('a small', 5000, 4101), @('b big', 40000, 4102), @('c middle', 15000, 4103))) {
    New-TreeFile $orderRoot "$($spec[0])\one.bin" $spec[2] $spec[1]; New-TreeFile $orderRoot "$($spec[0])\two.bin" $spec[2] $spec[1]
}
$orderLetter = Get-FreeDriveLetter
$orderDrive = "$($orderLetter):"
[void](& subst.exe $orderDrive $orderRoot)

# Moving to another drive (step 9): two folders reached through two drive letters, so that a move between them is a
# move to another drive. Each test makes the items it moves.
$moveRoot = Join-Path $runRoot 'move'
foreach ($side in 'src', 'dst') { [void][IO.Directory]::CreateDirectory((Join-Path $moveRoot $side)) }
$moveSrcLetter = Get-FreeDriveLetter
$moveSrc = "$($moveSrcLetter):"
[void](& subst.exe $moveSrc (Join-Path $moveRoot 'src'))
$moveDstLetter = Get-FreeDriveLetter
$moveDst = "$($moveDstLetter):"
[void](& subst.exe $moveDst (Join-Path $moveRoot 'dst'))

# Testing data after steps 8 to 14: names a person could be told by, on a drive of their own. Profile folders side by
# side, a folder kept in place with an archive next to it, a family archive with a kept folder inside and a copy of a
# file of the kept folder, and the copy of an old PC (a Windows installation inside a folder). What moves to another
# drive is made on the move drives by the test.
$tdRoot = Join-Path $runRoot 'testing-private'
New-TreeFile $tdRoot 'Desktop\Лист Олені.txt' 5001; New-TreeFile $tdRoot 'Documents\Заповіт Петренка.docx' 5002; New-TreeFile $tdRoot 'Pictures\Весілля Зоряни 2019.jpg' 5003
New-TreeFile $tdRoot 'Документи Ярини\Рецепти бабусі.pdf' 5004; New-TreeFile $tdRoot 'Документи Ярини\Мій план.txt' 5009; New-TreeFile $tdRoot 'Документи Ярини.zip' 5005
New-TreeFile $tdRoot 'Сімейний архів Петренків\Листи від Тараса\лист1.txt' 5006; New-TreeFile $tdRoot 'Сімейний архів Петренків\Рецепти бабусі.pdf' 5004
New-TreeFile $tdRoot "Комп'ютер Тараса\Windows\System32\config\SYSTEM" 5007; New-TreeFile $tdRoot "Комп'ютер Тараса\Мої фото\фото1.jpg" 5008
$tdLetter = Get-FreeDriveLetter
$tdDrive = "$($tdLetter):"
[void](& subst.exe $tdDrive $tdRoot)

# Removing (step 15): a folder of its own on a drive letter, where the Recycle Bin can take nothing. Each test makes its
# items; what a stand-in for the Recycle Bin takes goes to _bin in it.
$removeRoot = Join-Path $runRoot 'remove'
[void][IO.Directory]::CreateDirectory((Join-Path $removeRoot '_bin'))
$removeLetter = Get-FreeDriveLetter
$removeDrive = "$($removeLetter):"
[void](& subst.exe $removeDrive $removeRoot)

# Boot and recovery partitions:
#  - a "System Reserved" drive: bootmgr (hidden and system, as on a real one), BOOTNXT, Boot\BCD, Recovery,
#    System Volume Information, the $WINRE marker (hidden only, as on a real one), and a file and a folder of the user
#    (Stuff, with a folder in it that holds an empty one; its a.txt has a twin on the other drive, in Twin);
#  - a drive of folders: the copy of a boot partition inside a backup, folders that hold only one sign and a file (the
#    $WINRE marker, EFI\Microsoft\Boot\BCD, Recovery\WindowsRE\Winre.wim), one that only has the names (Boot, EFI and
#    Recovery without those files, bootmgr.txt), a chosen folder twice in different case, chosen folders that hold
#    nothing the scan reads (only a .git, only an AppData), and a copied PC that also holds bootmgr, with stray boot
#    signs in its Users and Users\Ann (a nearer root that must not take away the profile rules).
$bootRoot = Join-Path $runRoot 'boot-drive'
New-TreeFile $bootRoot 'bootmgr' 1201; New-TreeFile $bootRoot 'BOOTNXT' 1202 10; New-TreeFile $bootRoot 'Boot\BCD' 1203; New-TreeFile $bootRoot 'Boot\en-US\bootmgr.exe.mui' 1204
New-TreeFile $bootRoot 'Recovery\WindowsRE\Winre.wim' 1205; New-TreeFile $bootRoot 'System Volume Information\tracking.log' 1206
New-TreeFile $bootRoot '$WINRE_BACKUP_PARTITION.MARKER' 1207 0; New-TreeFile $bootRoot 'notes.txt' 1208; New-TreeFile $bootRoot 'Stuff\a.txt' 1209
New-TreeFile $bootRoot 'Stuff\Deep\d.bin' 1236
[IO.File]::SetAttributes((Join-Path $bootRoot 'bootmgr'), [IO.FileAttributes]'Hidden, System')
[IO.File]::SetAttributes((Join-Path $bootRoot '$WINRE_BACKUP_PARTITION.MARKER'), [IO.FileAttributes]::Hidden)
$bootLetter = Get-FreeDriveLetter
$bootDrive = "$($bootLetter):"
[void](& subst.exe $bootDrive $bootRoot)
$bootCopyRoot = Join-Path $runRoot 'boot-copies'
New-TreeFile $bootCopyRoot 'Backup\SysRes\bootmgr' 1211; New-TreeFile $bootCopyRoot 'Backup\SysRes\Boot\BCD' 1212; New-TreeFile $bootCopyRoot 'Backup\SysRes\Stuff\s.txt' 1213; New-TreeFile $bootCopyRoot 'Backup\b.txt' 1214
New-TreeFile $bootCopyRoot 'Marker only\$WINRE_BACKUP_PARTITION.MARKER' 1215 100; New-TreeFile $bootCopyRoot 'Marker only\m.txt' 1216
New-TreeFile $bootCopyRoot 'EFI only\EFI\Microsoft\Boot\BCD' 1222; New-TreeFile $bootCopyRoot 'EFI only\e.txt' 1223
New-TreeFile $bootCopyRoot 'Recovery only\Recovery\WindowsRE\Winre.wim' 1224; New-TreeFile $bootCopyRoot 'Recovery only\r.txt' 1225
New-TreeFile $bootCopyRoot 'Names only\Boot\readme.txt' 1217; New-TreeFile $bootCopyRoot 'Names only\bootmgr.txt' 1218
New-TreeFile $bootCopyRoot 'Names only\EFI\Microsoft\Boot\notes.txt' 1226; New-TreeFile $bootCopyRoot 'Names only\Recovery\WindowsRE\info.txt' 1227
New-TreeFile $bootCopyRoot 'Case\c1.bin' 1219; New-TreeFile $bootCopyRoot 'Case\c2.bin' 1219
New-TreeFile $bootCopyRoot 'Only git\.git\objects\p.bin' 1220 3000; New-TreeFile $bootCopyRoot 'Only AppData\AppData\x.txt' 1221
New-TreeFile $bootCopyRoot 'PC copy\Windows\System32\config\SYSTEM' 1228; New-TreeFile $bootCopyRoot 'PC copy\bootmgr' 1229; New-TreeFile $bootCopyRoot 'PC copy\Data\d.txt' 1230
New-TreeFile $bootCopyRoot 'PC copy\Users\$WINRE stray.txt' 1231; New-TreeFile $bootCopyRoot 'PC copy\Users\Default\NTUSER.DAT' 1232
New-TreeFile $bootCopyRoot 'PC copy\Users\Ann\NTUSER.DAT' 1233; New-TreeFile $bootCopyRoot 'PC copy\Users\Ann\bootmgr' 1234; New-TreeFile $bootCopyRoot 'PC copy\Users\Ann\Pictures\p.jpg' 1235
New-TreeFile $bootCopyRoot 'Twin\a.txt' 1209
[void][IO.Directory]::CreateDirectory((Join-Path $bootRoot 'Stuff\Deep\Empty')); [void][IO.Directory]::CreateDirectory((Join-Path $bootCopyRoot 'Twin\Empty'))
$bootCopyLetter = Get-FreeDriveLetter
$bootCopyDrive = "$($bootCopyLetter):"
[void](& subst.exe $bootCopyDrive $bootCopyRoot)

# OneDrive and the other cloud providers: a sync root of its own on a drive letter, named as a work OneDrive is. The tests
# stand in for what Windows says about its items (Describe 'OneDrive and other cloud providers'): every item in it carries
# the cloud tag, and a name with "(online)" is online-only. The real junction in it stays a link; what it points to is
# outside every chosen folder, with a twin in "Мої документи" that would make a group if the junction were followed.
# Notes and a photo only in the sync root keep its folders from being found whole inside "Мої документи".
$cloudRoot = Join-Path $runRoot 'cloud'
$cloudSyncName = 'OneDrive - Компанія Остапа'
New-TreeFile $cloudRoot "$cloudSyncName\Документи\Звіт Остапа.pdf" 6001; New-TreeFile $cloudRoot "$cloudSyncName\Документи\Кошторис (online).xlsx" 6002
New-TreeFile $cloudRoot "$cloudSyncName\Архів (online)\старе.txt" 6003; New-TreeFile $cloudRoot "$cloudSyncName\Документи\Нотатки.txt" 6006
New-TreeFile $cloudRoot "$cloudSyncName\Фото\море.jpg" 6004
New-TreeFile $cloudRoot 'Мої документи\Звіт Остапа.pdf' 6001; New-TreeFile $cloudRoot 'Мої документи\Кошторис.xlsx' 6002; New-TreeFile $cloudRoot 'Мої документи\за посиланням.txt' 6005
$cloudTarget = Join-Path $runRoot 'cloud-target'
New-TreeFile $cloudTarget 'за посиланням.txt' 6005
[void](New-Item -ItemType Junction -Path (Join-Path $cloudRoot "$cloudSyncName\Посилання") -Target $cloudTarget)
# Its drive letter is taken only while that Describe runs: the other drives of the fixture hold every letter from M to Z
# but one, which the tests that take a letter of their own need.
$script:CloudTestDrive = $null
# The photo review's drive letter, also taken only while its Describe runs.
$script:PhotoTestDrive = $null

. (Join-Path $copyRoot 'Organize-Files.ps1') -TestMode
# Step 20: the tests stand in for Windows' list of partitions, so that no test depends on this PC's partitions. The
# step 20 tests give their own lists, and one reads the real list (read-only).
$realPartitionTypeReader = $script:PartitionTypeReader
$script:PartitionTypeReader = { @() }
# The copy of the testing zip in the Downloads folder: no test asks this PC where that is. The tests of the copy give their own
# folder. A test that starts a separate organizer process (Invoke-SettingsCase) must stand in for Get-DownloadsFolder itself.
function Get-DownloadsFolder { return $null }
# Prevent sleep: the tests stand in for Windows' call too, so no test changes this PC's power state. Each call is
# recorded instead (ES_CONTINUOUS | ES_SYSTEM_REQUIRED to keep the PC awake, ES_CONTINUOUS alone to let go).
$script:PowerCalls = New-Object 'System.Collections.Generic.List[uint32]'
$script:ExecutionStateCall = { param([uint32]$Flags) [void]$script:PowerCalls.Add($Flags) }
# The cloud sync roots: the tests stand in for the registry, so no test reads this PC's (they name the user's SID and
# account ID), and the OneDrive folders the environment names are left out while the tests run.
$script:SyncRootRegistry = { @() }
$savedOneDriveVariables = @{}
foreach ($oneDriveVariable in 'OneDrive', 'OneDriveConsumer', 'OneDriveCommercial') {
    $savedOneDriveVariables[$oneDriveVariable] = [Environment]::GetEnvironmentVariable($oneDriveVariable)
    [Environment]::SetEnvironmentVariable($oneDriveVariable, $null)
}

function Invoke-TestScan([string[]]$Paths) {
    Start-ScanJob $Paths $false
    $slices = 0
    while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
    if (Test-ScanRunning) { throw 'The test scan did not finish.' }
}
function Get-ErrorText([scriptblock]$Action) {
    try { & $Action; return '' } catch { return $_.Exception.Message }
}
# The paths of a step 2 or step 3 list, below the chosen folder, joined with commas.
function Get-RelativeQueue($List, [string]$Under) {
    return (@($List | ForEach-Object { $_.Path.Substring($Under.Length + 1) }) -join ',')
}
# The text of every entry of a zip, read as UTF-8, by entry name.
function Read-ZipTexts([string]$Path) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $texts = [ordered]@{}
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $zip.Entries) {
            $reader = New-Object IO.StreamReader($entry.Open(), [Text.Encoding]::UTF8)
            try { $texts[$entry.FullName] = $reader.ReadToEnd() } finally { $reader.Dispose() }
        }
    } finally { $zip.Dispose() }
    return $texts
}
# Where any of the names turns up in the zip: in the raw text, HTML-decoded, URL-decoded and JSON-unescaped. A name
# counts as a whole word (not inside a longer one); a name of one or two letters counts after a backslash (in a path).
# With -WhereNamed (for names that are also words the organizer writes itself, such as "note"), a name counts only
# where it stands as a name: after a backslash, as a whole field of a table, or with an extension (note.txt).
function Find-NamesInZip($Texts, [string[]]$Names, [switch]$AnyCase, [switch]$WhereNamed) {
    $hits = New-Object 'System.Collections.Generic.List[string]'
    $options = if ($AnyCase) { [Text.RegularExpressions.RegexOptions]'IgnoreCase, Multiline' } else { [Text.RegularExpressions.RegexOptions]::Multiline }
    foreach ($entryName in $Texts.Keys) {
        $raw = $Texts[$entryName]
        $unescaped = [regex]::Replace($raw, '\\u([0-9a-fA-F]{4})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) }).Replace('\\', '\')
        $forms = @($raw, [Net.WebUtility]::HtmlDecode($raw), [Net.WebUtility]::UrlDecode($raw), $unescaped)
        foreach ($name in $Names) {
            $escaped = [regex]::Escape($name)
            $pattern = if ($name.Length -le 2) { '\\' + $escaped + '(?=[\\."\t,;]|$)' }
            elseif ($WhereNamed) { '\\' + $escaped + '(?![\p{L}\p{N}])|(?<=^|[\t\n])' + $escaped + '(?=[\t\r\n]|$)|(?<![\p{L}\p{N}])' + $escaped + '\.[\p{L}\p{N}]{1,10}(?![\p{L}\p{N}])' }
            else { '(?<![\p{L}\p{N}])' + $escaped + '(?![\p{L}\p{N}])' }
            foreach ($form in $forms) {
                $found = [regex]::Match($form, $pattern, $options)
                if ($found.Success) { $from = [Math]::Max(0, $found.Index - 40); [void]$hits.Add("$entryName '$name': ..." + $form.Substring($from, [Math]::Min(100, $form.Length - $from)) + '...'); break }
            }
        }
    }
    return , $hits.ToArray()
}

try {
    Describe 'Settings file: strict reading' {
        It 'refuses a stray comma before } and points at it' {
            $result = Invoke-SettingsCase "{`n  `"CheckpointMinutes`": 3,`n}"
            $result.ExitCode | Should Be 1
            $result.Output | Should Match 'line 2, position 25: a stray comma before'
        }
        It 'refuses a stray comma in a list and points at it' {
            $result = Invoke-SettingsCase "{`n  `"JunkFiles`": [`"Thumbs.db`",],`n  `"CheckpointMinutes`": 3`n}"
            $result.ExitCode | Should Be 1
            $result.Output | Should Match 'line 2, position 28: a stray comma before'
        }
        It 'refuses comments, single quotes, names without quotes and a repeated name' {
            (Invoke-SettingsCase "{`n  // note`n  `"CheckpointMinutes`": 3`n}").Output | Should Match 'line 2, position 3: comments are not allowed'
            (Invoke-SettingsCase "{'CheckpointMinutes': 3}").Output | Should Match 'line 1, position 2: names must be in double quotes'
            (Invoke-SettingsCase '{CheckpointMinutes: 3}').Output | Should Match 'line 1, position 2: expected a name in double quotes'
            $twice = Invoke-SettingsCase "{`n  `"CheckpointMinutes`": 3,`n  `"checkpointminutes`": 4`n}"
            $twice.ExitCode | Should Be 1
            $twice.Output | Should Match 'line 3, position 3: the name "checkpointminutes" appears twice'
        }
        It 'refuses a single backslash in a regular expression (bad JSON escape)' {
            $result = Invoke-SettingsCase '{"YearPattern": "(19|20)\d\d"}'
            $result.ExitCode | Should Be 1
            $result.Output | Should Match 'line 1, position 25: unknown escape \\d'
        }
        It 'stops for a regular expression that does not compile, naming the setting' {
            $result = Invoke-SettingsCase '{"YearPattern": "("}'
            $result.ExitCode | Should Be 1
            $result.Output | Should Match "invalid setting 'YearPattern' regex '\('"
            $list = Invoke-SettingsCase '{"GenericNames": {"en": ["temp", "(old"]}}'
            $list.ExitCode | Should Be 1
            $list.Output | Should Match "invalid setting 'GenericNames' \(en\) regex '\(old'"
        }
        It 'keeps word lists per language and stops for a list in the old flat form or a wrong language code' {
            (Invoke-SettingsCase '{"GenericNames": ["temp"]}').Output | Should Match "invalid setting 'GenericNames': must be lists per language in \{ \}"
            (Invoke-SettingsCase '{"EventWords": {"UA": ["літо"]}}').Output | Should Match "invalid setting 'EventWords': language 'UA' must be a short language code in small letters"
            (Invoke-SettingsCase '{"LibraryNames": {"ua": ["фото", 5]}}').Output | Should Match "invalid setting 'LibraryNames': language 'ua': item 2 must be non-empty text"
            (Invoke-SettingsCase '{"GameLibraryNames": {"en": ["F:\\Games"]}}').Output | Should Match "invalid setting 'GameLibraryNames': language 'en': item 1 \('F:\\Games'\) must be a folder name"
            $another = Invoke-SettingsCase '{"GameLibraryNames": {"en": ["steamapps\\common"], "de": ["Spiele"]}}'
            $another.ExitCode | Should Be 0
            $another.Output | Should Match '\* GameLibraryNames = \{ en: \["steamapps\\common"\]; de: \["Spiele"\] \}'
            (Invoke-SettingsCase '{"CopyNamePattern": "x"}').Output | Should Match "Unknown setting 'CopyNamePattern' was ignored\. Did you mean 'CopyNamePatterns'\?"
        }
        It 'stops for a wrong type or a value out of range' {
            (Invoke-SettingsCase '{"FreeSpaceMarginBytes": 0}').Output | Should Match "invalid setting 'FreeSpaceMarginBytes': must be at least 1 \(bytes\), not 0"
            (Invoke-SettingsCase '{"KeepAwakeWhileScanning": "true"}').Output | Should Match "invalid setting 'KeepAwakeWhileScanning': must be true or false"
            (Invoke-SettingsCase '{"MostlyDuplicatePercent": 101}').Output | Should Match "invalid setting 'MostlyDuplicatePercent': must be from 1 to 100 \(percent\), not 101"
            (Invoke-SettingsCase '{"MostlyDuplicatePercent": 99.5}').Output | Should Match "invalid setting 'MostlyDuplicatePercent': must be a whole number"
            (Invoke-SettingsCase '{"ProjectExtensions": ["sln"]}').Output | Should Match "invalid setting 'ProjectExtensions': item 1 \('sln'\) must be a file extension"
            (Invoke-SettingsCase '{"FolderNameMode": "by_name"}').Output | Should Match "invalid setting 'FolderNameMode': must be one of"
            (Invoke-SettingsCase '{"JunkFiles": "Thumbs.db"}').Output | Should Match "invalid setting 'JunkFiles': must be a list"
        }
        It 'writes the reason to the log file as well' {
            $result = Invoke-SettingsCase '{"CheckpointMinutes": 0}'
            $result.ExitCode | Should Be 1
            $result.Log | Should Match "did not start.*must be fixed first"
            $result.Log | Should Match "invalid setting 'CheckpointMinutes'"
        }
        It 'names the folder, not the settings file, when the organizer''s own folder cannot be written to (Program Files stands in for by a Deny rule), with and without a settings file' {
            # A temp folder of this run, closed to the user running the tests for new files and folders. The rule comes off at the end.
            $script:DeniedCases = New-Object 'System.Collections.Generic.List[string]'
            $deny = New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User, ([Security.AccessControl.FileSystemRights]'CreateFiles,CreateDirectories'), [Security.AccessControl.AccessControlType]::Deny)
            # The two files the child's output goes to exist before the folder is closed: Start-Process does not make them in a closed folder.
            $close = { param($root) $script:DeniedCases.Add($root); foreach ($leaf in 'stdout.txt', 'stderr.txt') { [IO.File]::WriteAllText((Join-Path $root $leaf), '') }; $acl = [IO.Directory]::GetAccessControl($root); $acl.AddAccessRule($deny); [IO.Directory]::SetAccessControl($root, $acl) }
            try {
                $without = Invoke-SettingsCase $null $null $close
                $with = Invoke-SettingsCase $null $null { param($root) [IO.File]::WriteAllText((Join-Path $root 'Organize-Files.settings.json'), '{}', (New-Object System.Text.UTF8Encoding($false))); & $close $root }
                foreach ($case in $without, $with) {
                    $case.ExitCode | Should Be 1
                    $case.Output | Should Match "Organize-Files did not start: the organizer's own folder '.*' cannot be written to \(Windows denies access to it\)"
                    $case.Output | Should Match 'Extract the ZIP archive to a folder you can write to, such as Downloads, and start it from there'
                    $case.Output | Should Not Match 'must be fixed first'
                    $case.Output | Should Not Match 'settings\.json'
                    @(Get-ChildItem -LiteralPath $case.Folder -Filter 'Organize-Files.write-test*' -Force).Count | Should Be 0
                }
            } finally {
                foreach ($root in $script:DeniedCases) { $acl = [IO.Directory]::GetAccessControl($root); [void]$acl.RemoveAccessRule($deny); [IO.Directory]::SetAccessControl($root, $acl) }
            }
            # A folder that can be written to starts as usual and leaves no probe file.
            $open = Invoke-SettingsCase $null
            $open.ExitCode | Should Be 0
            @(Get-ChildItem -LiteralPath $open.Folder -Filter 'Organize-Files.write-test*' -Force).Count | Should Be 0
        }
        It 'accepts margin 0, a drive written as F:\ and repeated _ notes' {
            $result = Invoke-SettingsCase '{"_note": "a", "_note": "b", "ClassifySureMargin": 0, "KeepDrivePreference": ["F:\\", "G:"]}'
            $result.ExitCode | Should Be 0
            $result.Output | Should Match '\* ClassifySureMargin = 0'
        }
        It 'prints the effective settings and marks values that differ from the defaults' {
            $result = Invoke-SettingsCase '{"CheckpointMinutes": 3}'
            $result.ExitCode | Should Be 0
            $result.Output | Should Match '\* CheckpointMinutes = 3'
            $result.Output | Should Match '(?m)^    MinFolderFiles = 1'
            # Regular expressions read as they are meant, without JSON escapes.
            $result.Output | Should Match '(?m)^    YearPattern = "\(\?<!\\d\)\(19\[5-9\]\\d\|20\[0-4\]\\d\)\(\?!\\d\)"'
        }
        It 'writes a readable default file that reads back unchanged' {
            $result = Invoke-SettingsCase $null
            $result.ExitCode | Should Be 0
            $result.Output | Should Not Match '(?m)^  \* '
            $written = [IO.File]::ReadAllText((Join-Path $result.Folder 'Organize-Files.settings.json'))
            $written | Should Match '"ua": \['
            $written | Should Not Match '\\u003c'
            (Invoke-SettingsCase $written).Output | Should Not Match '(?m)^  \* '
        }
        It 'warns about an unknown name, suggests the closest one, and blocks scans until acknowledged' {
            $probe = @'
if (-not $script:SettingsAcknowledged) { 'ACK_REQUIRED' }
try { Start-ScanJob @() $false } catch { if ($_.Exception.Message -match 'Acknowledge the warning') { 'SCAN_BLOCKED' } else { throw } }
[void](Get-ApiResponse '/api/settings-ack' 'POST' '')
try { Start-ScanJob @() $false } catch { if ($_.Exception.Message -match 'Choose at least one folder') { 'SCAN_ALLOWED_AFTER_ACK' } else { throw } }
'@
            $result = Invoke-SettingsCase '{"MaxDifferingFileShown": 300}' $probe
            $result.ExitCode | Should Be 0
            $result.Output | Should Match "Unknown setting 'MaxDifferingFileShown' was ignored\. Did you mean 'MaxDifferingFilesShown'\?"
            $result.Output | Should Match 'ACK_REQUIRED'
            $result.Output | Should Match 'SCAN_BLOCKED'
            $result.Output | Should Match 'SCAN_ALLOWED_AFTER_ACK'
        }
        It "accepts the project's own settings file" {
            # The file is made by the organizer when it is missing (it is not part of the download), so a fresh checkout has none: the one a start writes stands in.
            $ownSettings = Join-Path $projectRoot 'Organize-Files.settings.json'
            if (-not [IO.File]::Exists($ownSettings)) { $ownSettings = Join-Path (Invoke-SettingsCase $null).Folder 'Organize-Files.settings.json' }
            $result = Invoke-SettingsCase ([IO.File]::ReadAllText($ownSettings))
            $result.ExitCode | Should Be 0
            $result.Output | Should Not Match 'must be fixed first'
        }
    }

    Describe 'Name rules' {
        It 'treats only whole generic names, with " (n)" or " - Copy", as generic' {
            foreach ($name in @('temp', 'Temp', 'Downloads', 'Desktop', 'New folder (2)', 'Camera', 'DCIM')) { (Test-GenericFolderName $name) | Should Be $true }
            foreach ($name in @('Temple Run', 'Oldtown 2019 summer', 'Something', 'Phone photos 2019', 'Cameraman Trip', 'Downloaded Games', 'From Lviv trip')) { (Test-GenericFolderName $name) | Should Be $false }
        }
        It 'never calls a name with a year or an event word generic' {
            (Test-GenericFolderName 'Camera 2019') | Should Be $false
            (Test-GenericFolderName 'Old summer') | Should Be $false
        }
        It 'anchors the copy, machine-name, event and unit rules' {
            $script:CopyNameRegex.IsMatch('Photos (2019)') | Should Be $false
            $script:CopyNameRegex.IsMatch('Photos (2)') | Should Be $true
            $script:CopyNameRegex.IsMatch('Photos - Copy (123)') | Should Be $true
            $script:MachineNameRegex.IsMatch('20161219 Kyiv trip') | Should Be $false
            $script:MachineNameRegex.IsMatch('20161219_182622') | Should Be $true
            $script:EventNameRegex.IsMatch('Fallout') | Should Be $false
            $script:EventNameRegex.IsMatch('Stripe') | Should Be $false
            $script:EventNameRegex.IsMatch('Kyiv trip') | Should Be $true
            $script:EventNameRegex.IsMatch('поїздка до Львова') | Should Be $true
            $script:UnitNameRegex.IsMatch('Laboratory') | Should Be $false
            $script:UnitNameRegex.IsMatch('Lab 12') | Should Be $true
        }
        It 'counts event words joined by _ or digits, but not inside another word' {
            foreach ($name in @('summer_2019', 'Trip_Kyiv', 'Літо2019', 'весілля_Олі', 'Свадьба Оли')) { $script:EventNameRegex.IsMatch($name) | Should Be $true }
            foreach ($name in @('Fallout', 'Stripe', 'Springfield', 'Святой')) { $script:EventNameRegex.IsMatch($name) | Should Be $false }
        }
        It 'treats phone and camera names as made up by a machine' {
            foreach ($name in @('IMG_20190101_123456', 'WP_20140705_013', 'VID_20200101_101010', 'IMG-20190101-WA0001', 'Screenshot_20190101-123456')) { $script:MachineNameRegex.IsMatch($name) | Should Be $true }
            $script:MachineNameRegex.IsMatch('IMG_Kyiv') | Should Be $false
        }
        It 'knows copy marks and generic names in English, Ukrainian and Russian' {
            foreach ($name in @('Фото - копія', 'Фото - копия (3)', 'Copy of Photos')) { $script:CopyNameRegex.IsMatch($name) | Should Be $true }
            $script:CopyNameRegex.IsMatch('Копійка') | Should Be $false
            foreach ($name in @('New folder - Copy', 'Нова папка - копія', 'Новая папка (2)', 'Бекап', 'Робочий стіл')) { (Test-GenericFolderName $name) | Should Be $true }
            foreach ($name in @('Нова пошта', 'Старе місто')) { (Test-GenericFolderName $name) | Should Be $false }
            foreach ($name in @('Лаба 3', 'лабораторна 2', 'Проєкт дім')) { $script:UnitNameRegex.IsMatch($name) | Should Be $true }
        }
        It 'protects Trash folders and the project folder names' {
            (Test-ProtectedFolderName '.Trash-1000') | Should Be $true
            (Test-ProtectedFolderName '.Trash-2048') | Should Be $true
            (Test-ProtectedFolderName '.Trash-name') | Should Be $false
            (Test-ProtectedFolderName 'Windows') | Should Be $true
            foreach ($name in @('src', 'lib', 'include', 'plugins', 'resources', 'res', 'sound', 'sounds', 'maps', 'models', 'materials', 'textures', 'cfg', 'gfx', 'engine')) { $script:ProtectedSegmentSet.Contains($name) | Should Be $true }
        }
        # The copy names of older Windows and macOS (built in: $script:StandingCopyMarks). Before them, "Копия DSC00332.JPG"
        # scored as a word over a camera's name and was kept, with the plain "DSC00332.JPG" ticked.
        It 'reads the copy marks of older Windows and macOS, and leaves names that only start or end like one' {
            $bare = { param([string]$Name) if ($script:CopyNameRegex.IsMatch($Name)) { $script:CopyNameRegex.Replace($Name, '').Trim() } else { '-' } }
            (@('Копия DSC00332', 'Копия (2) DSC00332', 'Копія IMG_1234', 'Copy of IMG_1234', 'Copy (2) of IMG_1234', 'IMG_1234 copy', 'IMG_1234 copy 2', 'DSC00332 копия 2', 'Фото копія 3') | ForEach-Object { & $bare $_ }) -join '|' |
                Should Be 'DSC00332|DSC00332|IMG_1234|IMG_1234|IMG_1234|IMG_1234|IMG_1234|DSC00332|Фото'
            # The newer Windows marks of the settings file still come off whole, with their dash.
            (@('IMG_1234 - Copy', 'IMG_1234 - Copy (2)', 'Фото - копія', 'Фото - копия (3)', 'PhotosCopy', 'Photos (2)') | ForEach-Object { & $bare $_ }) -join '|' |
                Should Be 'IMG_1234|IMG_1234|Фото|Фото|Photos|Photos'
            # A copy's number has at most 3 digits: a year or a phone number after "copy" is part of the name.
            (@('Копійка', 'Копировальная техника', 'Копиязаказ', 'Копії документів', 'Copyright 2019', 'Copywriting', 'Copy editing notes', 'Копия', 'copy', 'Photos (2019)', 'Photos copy 2019', 'Downloads copy 0501234567') | ForEach-Object { & $bare $_ }) -join '|' |
                Should Be '-|-|-|-|-|-|-|-|-|-|-|-'
        }
        It 'keeps the plain name over the same file named as a copy in one folder; a copy whose name says more still stays' {
            $folder = 'Q:\Фото\на диплом'
            $member = { param([string]$Name) [pscustomobject]@{ Path = "$folder\$Name"; Name = $Name; Location = $folder; Score = (Get-PathScore "$folder\$Name" $false); Ticks = 1; Depth = 3; Locked = $false; KeptIn = $null; Protected = $false; Synced = $false; Note = $null; Keep = $false; Tie = $false; Delete = $false } }
            $kept = foreach ($pair in @(@('Копия DSC00332.JPG', 'DSC00332.JPG'), @('Копия (2) DSC00332.JPG', 'DSC00332.JPG'), @('Копія IMG_1234.jpg', 'IMG_1234.jpg'), @('Copy (2) of IMG_1234.jpg', 'IMG_1234.jpg'), @('DSC00332 копия 2.JPG', 'DSC00332.JPG'), @('Копия Свадьба 2019.jpg', 'IMG_1234.jpg'))) {
                $group = [pscustomobject]@{ Kind = 'files'; Relation = 'IDENTICAL'; Members = @((& $member $pair[0]), (& $member $pair[1])); Tie = $false; KeepReason = $null; Note = $null }
                Set-GroupKeeper $group $null $true
                "$(@($group.Members | Where-Object { $_.Keep })[0].Name) > $(@($group.Members | Where-Object { $_.Delete })[0].Name)"
            }
            # The last pair: the copy's name says more (an event and a year) than a camera's, so it stays, as decided.
            ($kept -join '|') | Should Be 'DSC00332.JPG > Копия DSC00332.JPG|DSC00332.JPG > Копия (2) DSC00332.JPG|IMG_1234.jpg > Копія IMG_1234.jpg|IMG_1234.jpg > Copy (2) of IMG_1234.jpg|DSC00332.JPG > DSC00332 копия 2.JPG|Копия Свадьба 2019.jpg > IMG_1234.jpg'
        }
        It 'uses the built-in copy marks whatever the settings file lists: the list written by 2.0-beta.1 to beta.11, or one that leaves them out' {
            $probe = "foreach (`$name in 'Копия DSC00332', 'Copy (2) of IMG_1234', 'DSC00332 копия 2', 'PhotosCopy') { 'BARE ' + `$script:CopyNameRegex.Replace(`$name, '').Trim() }"
            $written = '{"CopyNamePatterns": {"any": ["\\s?\\(\\d{1,2}\\)$"], "en": ["\\s-\\s?copy(\\s?\\(\\d+\\))?$", "^copy of\\s", "[\\s_-]copy$", "\\scopy\\s?\\(\\d+\\)$", "(?-i:(?<=\\p{Ll})Copy\\d*)$"], "ua": ["\\s-\\s?копія(\\s?\\(\\d+\\))?$"], "ru": ["\\s-\\s?копия(\\s?\\(\\d+\\))?$"]}}'
            $bareOf = { param($Case) (@(($Case.Output -split "`r?`n") | Where-Object { $_ -like 'BARE *' }) -join '|') }
            & $bareOf (Invoke-SettingsCase $written $probe) | Should Be 'BARE DSC00332|BARE IMG_1234|BARE DSC00332|BARE Photos'
            # Only "(n)" in the file: its own marks are the file's to keep or leave out ("PhotosCopy" is not one then), and
            # the built-in marks stay.
            & $bareOf (Invoke-SettingsCase '{"CopyNamePatterns": {"any": ["\\s?\\(\\d{1,2}\\)$"]}}' $probe) | Should Be 'BARE DSC00332|BARE IMG_1234|BARE DSC00332|BARE PhotosCopy'
            # An option a pattern of the file sets, such as (?-i), holds only inside that pattern: the built-in marks still
            # read "Copy of" and "Копия" in any case.
            $own = & $script:RuleRegexBuilders.CopyNamePatterns ([ordered]@{ en = @('(?-i)Kopie$') })
            "$($own.IsMatch('Copy of IMG_1234')) $($own.Replace('Копия DSC00332', '').Trim()) $($own.IsMatch('Fotos kopie'))" | Should Be 'True DSC00332 False'
        }
        It 'leaves a copy of a readable name readable in the testing zip, and codes a copy of a private one' {
            $coder = New-NameCoder
            (@('Копия IMG_1234', 'Copy (2) of DSC00332', 'DSC00332 копия 2') | Where-Object { -not $coder.IsReadable($_) }) -join '|' | Should Be ''
            (@('Копия паспорта Петра', 'Копія Ганна', 'Ганна copy 2', 'Downloads copy 0501234567', 'Копия (0501234567) Documents') | Where-Object { $coder.IsReadable($_) }) -join '|' | Should Be ''
        }
        It 'keeps the plain name in a scan: "DSC00332.JPG" stays and "Копия DSC00332.JPG" in the same folder is ticked' {
            $copyLetter = Get-FreeDriveLetter
            $copyNames = Join-Path $runRoot 'copy-names'
            [void][IO.Directory]::CreateDirectory("$copyNames\Фото")
            $bytes = New-Object byte[] 4096
            (New-Object Random 1919).NextBytes($bytes)
            foreach ($name in 'Копия DSC00332.JPG', 'DSC00332.JPG') { [IO.File]::WriteAllBytes("$copyNames\Фото\$name", $bytes) }
            [void](& subst.exe "$($copyLetter):" $copyNames)
            try {
                Invoke-TestScan @("$($copyLetter):\")
                $group = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'DSC00332.JPG' }).Count })
                $group.Count | Should Be 1
                "$(@($group[0].Members | Where-Object { $_.Keep })[0].Name) > $(@($group[0].Members | Where-Object { $_.Delete })[0].Name) $([bool]$group[0].Tie)" | Should Be 'DSC00332.JPG > Копия DSC00332.JPG False'
                $group[0].KeepReason | Should Match '^better described by its name or drive'
            } finally {
                if (Test-ScanRunning) { Stop-ScanJob }
                [void](& subst.exe "$($copyLetter):" /D)
            }
        }
    }

    Describe 'A folder is a duplicate only when 100% of it is in the other folder' {
        It 'with the default (100): the inside folder can go, the 90% folders are a pair row that is never removed' {
            $Settings.MostlyDuplicatePercent | Should Be 100
            Invoke-TestScan @($fixtureDrive)
            $inside = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'INSIDE' })
            $inside.Count | Should Be 1
            $small = @($inside[0].Members | Where-Object { $_.Role -eq 'inside' })[0]
            $small.Path | Should Be "$($fixtureDrive)Inside\Small"
            [bool]$small.Locked | Should Be $false
            @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'OVERLAP' }).Count | Should Be 0
            $pair = @($script:DupGroups | Where-Object { $_.Kind -eq 'pair' })
            $pair.Count | Should Be 1
            @($script:DupGroups | Where-Object { $_.ParentId -eq $pair[0].Id }).Count | Should Be 9
            $refused = Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $pair[0].Id; delete = @($pair[0].Members[0].Path) }) }) }
            $refused | Should Match 'never removed'
        }
        It 'reads the matches of an inside folder back from saved results, so the copy that stays is still checked before a removal' {
            # The results the scan above saved, read again (as after a restart). From 2.0-beta.1 the matches were read back
            # as an empty list (an empty list counts as false in Windows PowerShell), so the check of the folder that stays
            # had nothing to check: the inside folder could go even when its copies there had changed.
            $id = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'INSIDE' })[0].Id
            Import-ScanResults
            $group = @($script:DupGroups | Where-Object { $_.Id -eq $id })[0]
            $kept = "$($fixtureDrive)Inside\Big\p1.dat"
            (@(foreach ($match in $group.Matches) { "$($match.Path)|$($match.Size)|$([bool]$match.Hash)" }) -join ',') | Should Be "$kept|4096|True"
            # foreach and .Count, not @(): Checks is a List[object], and @() around one can throw "Argument types do not match"
            # in Windows PowerShell 5.1.
            $plan = Get-KeptCopyPlan $group @() @()
            "$($plan.Ok) $($plan.Checks.Count) $($plan.Path)" | Should Be "True 1 $($fixtureDrive)Inside\Big"
            # The copy that stays changed since the scan (its time here, put back after): refused, as right after a scan.
            # (Only the check is asked: nothing is removed here, whatever it answers.)
            $time = [IO.File]::GetLastWriteTimeUtc($kept)
            try {
                [IO.File]::SetLastWriteTimeUtc($kept, $time.AddMinutes(-5))
                $changed = Get-KeptCopyPlan $group @() @()
                "$($changed.Ok) $($changed.Reason)" | Should Be "False the kept copy '$kept' is missing or changed"
            } finally { [IO.File]::SetLastWriteTimeUtc($kept, $time) }
            [IO.File]::GetLastWriteTimeUtc($kept) | Should Be $time
        }
        It 'never removes an inside folder when nothing was listed to check in the folder that keeps its files' {
            # Results saved without the list of matching files, or with an empty one: the plan had nothing to check, and the
            # check right before the removal then found nothing wrong, so the inside folder could go unchecked.
            $real = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'INSIDE' })[0]
            $withEmpty = [pscustomobject]@{ Id = $real.Id; Kind = 'contained'; Relation = 'INSIDE'; Members = $real.Members; Matches = (New-Object 'System.Collections.Generic.List[object]') }
            $withNull = [pscustomobject]@{ Id = $real.Id; Kind = 'contained'; Relation = 'INSIDE'; Members = $real.Members; Matches = $null }
            $without = [pscustomobject]@{ Id = $real.Id; Kind = 'contained'; Relation = 'INSIDE'; Members = $real.Members }
            foreach ($made in $withEmpty, $withNull, $without) {
                $plan = Get-KeptCopyPlan $made @() @()
                "$($plan.Ok) $($plan.Reason)" | Should Be 'False no list of its files in the folder that keeps them was kept: scan again first'
            }
            # The check right before and after each removal: a plan with nothing to check is never taken as the copy still there.
            $outer = @($real.Members | Where-Object { $_.Role -eq 'container' })[0].Path
            Test-KeptStill @{ Path = $outer; Checks = (New-Object 'System.Collections.Generic.List[object]') } | Should Be $false
            Test-KeptStill @{ Path = $outer } | Should Be $false
            # The real row, with its one file to check, still passes both.
            $plan = Get-KeptCopyPlan $real @() @()
            "$($plan.Ok) $($plan.Checks.Count) $(Test-KeptStill $plan)" | Should Be 'True 1 True'
        }
        It 'with a lower MostlyDuplicatePercent: the overlap row is shown, its folder is locked and removal is refused' {
            $Settings.MostlyDuplicatePercent = 60
            Invoke-TestScan @($fixtureDrive)
            $overlap = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'OVERLAP' })
            $overlap.Count | Should Be 1
            $inner = @($overlap[0].Members | Where-Object { $_.Role -eq 'inside' })[0]
            [bool]$inner.Locked | Should Be $true
            [bool]$inner.Delete | Should Be $false
            $inner.Tier | Should Be ''
            $inner.LockReason | Should Match '1 of its 10 files are not in the other folder.*only when 100%'
            $overlap[0].KeepReason | Should Be $script:OverlapKeepReason
            @($script:DupGroups | Where-Object { $_.ParentId -eq $overlap[0].Id }).Count | Should Be 9
            $refused = Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $overlap[0].Id; delete = @($inner.Path) }) }) }
            $refused | Should Match 'only when 100%'
            Test-Path -LiteralPath $inner.Path | Should Be $true
        }
        It 'locks the overlap folder in results saved before the rule, and keeps their finish time' {
            $resultsPath = $script:ResultsPath
            $overlapId = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' -and $_.Relation -eq 'OVERLAP' })[0].Id
            # Make the saved results look like the old ones: the inside folder unlocked, the old keep reason, no finish time.
            $members = [IO.File]::ReadAllLines((Join-Path $resultsPath 'members.tsv'))
            for ($i = 0; $i -lt $members.Length; $i++) {
                $p = $members[$i].Split("`t")
                if ($p[0] -eq $overlapId -and $p[10] -eq 'inside') { $p[9] = '0'; $p[13] = ''; $p[20] = 'R'; $members[$i] = $p -join "`t" }
            }
            [IO.File]::WriteAllLines((Join-Path $resultsPath 'members.tsv'), $members)
            $groups = [IO.File]::ReadAllLines((Join-Path $resultsPath 'groups.tsv'))
            for ($i = 0; $i -lt $groups.Length; $i++) {
                $p = $groups[$i].Split("`t")
                if ($p[0] -eq $overlapId) { $p[20] = 'nothing is removed automatically in an overlap'; $groups[$i] = $p -join "`t" }
            }
            [IO.File]::WriteAllLines((Join-Path $resultsPath 'groups.tsv'), $groups)
            $meta = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $resultsPath 'meta.json')))
            $meta.PSObject.Properties.Remove('Finished')
            [IO.File]::WriteAllText((Join-Path $resultsPath 'meta.json'), (ConvertTo-Json -InputObject $meta -Depth 8 -Compress))

            Import-ScanResults
            $group = @($script:DupGroups | Where-Object { $_.Id -eq $overlapId })[0]
            $inner = @($group.Members | Where-Object { $_.Role -eq 'inside' })[0]
            [bool]$inner.Locked | Should Be $true
            $inner.LockReason | Should Match 'only when 100%'
            $inner.Tier | Should Be ''
            $group.KeepReason | Should Be $script:OverlapKeepReason
            $script:ScanFinished | Should Be $meta.Saved
            $refused = Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $overlapId; delete = @($inner.Path) }) }) }
            $refused | Should Match 'only when 100%'
        }
    }

    Describe 'Games and programs: compared only as a whole' {
        $game = "$gamesDrive\Games\Dragon Age Origins"
        It 'does not compare what is inside one game with itself, but finds a loose copy of a part of it' {
            $Settings.MostlyDuplicatePercent = 100
            Invoke-TestScan @("$gamesDrive\Games", "$gamesDrive\Music", "$gamesDrive\Programs")
            @($script:DupGroups | Where-Object { -not @($_.Members | Where-Object { -not $_.Path.StartsWith("$game\") }).Count }).Count | Should Be 0
            $packs = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$gamesDrive\Music\vo" }).Count })
            $packs.Count | Should Be 1
            @($packs[0].Members | Where-Object { $_.Path.StartsWith("$game\") -and $_.Locked -and $_.LockReason -match 'inside the game .* only the whole game can be removed' }).Count | Should Be 3
            [bool]@($packs[0].Members | Where-Object { $_.Path -eq "$gamesDrive\Music\vo" })[0].Delete | Should Be $true
            @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -like '*\lang\*' }).Count }).Count | Should Be 0
            [IO.File]::ReadAllText($script:LogPath) | Should Match 'matches were not listed because every copy sits inside one and the same game'
        }
        It 'still finds two copies of a game, each a whole game' {
            $copies = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$gamesDrive\Games\Strategy\GameA backup" }).Count })
            $copies.Count | Should Be 1
            @($copies[0].Members | Where-Object { $_.Unit -eq 'Game' -and $_.UnitPath -eq $_.Path -and -not $_.Locked }).Count | Should Be 2
        }
        It 'lists the games and programs found and sorts them into Games and Applications' {
            (@($script:AppUnits | ForEach-Object { "$($_.Kind):$($_.Path.Substring(3))" } | Sort-Object) -join ', ') | Should Be 'App:Programs\Tool, Game:Games\Dragon Age Origins, Game:Games\Strategy\GameA, Game:Games\Strategy\GameA backup'
            @($script:AppUnits | Where-Object { $_.Path -eq $game })[0].Reason | Should Be 'game (has bin_ship\DAOrigins.exe)'
            $byName = @{}
            foreach ($top in $script:Tops) { $byName[$top.Name] = $top.Class.Category }
            $byName['Dragon Age Origins'] | Should Be 'Games'
            $byName['Strategy'] | Should Be 'Games'
            $byName['Tool'] | Should Be 'Applications'
            (Get-OrganizerState).UnitCount | Should Be 4
        }
        It 'keeps the game of each row after a reload' {
            $before = @($script:DupGroups | ForEach-Object { $_.Members | ForEach-Object { "$($_.Path)|$($_.Unit)|$($_.UnitPath)" } }) -join "`n"
            Import-ScanResults
            (@($script:DupGroups | ForEach-Object { $_.Members | ForEach-Object { "$($_.Path)|$($_.Unit)|$($_.UnitPath)" } }) -join "`n") | Should Be $before
            @($script:AppUnits).Count | Should Be 4
        }
        It 'finds a second copy of the whole game' {
            Invoke-TestScan @("$gamesDrive\Games", "$gamesDrive\Backup")
            $whole = @($script:DupGroups | Where-Object { $_.Kind -eq 'folders' -and @($_.Members | Where-Object { $_.Path -eq "$gamesDrive\Backup\Dragon Age Origins" }).Count })
            $whole.Count | Should Be 1
            [bool]@($whole[0].Members | Where-Object { $_.Path -eq "$gamesDrive\Backup\Dragon Age Origins" })[0].Delete | Should Be $true
        }
        It 'lists a match between two different games in a section of its own, not counted as space to free' {
            Invoke-TestScan @("$gamesDrive\Games", "$gamesDrive\Other games")
            # Listed at the highest matching folder: GameB\sound holds only the shared folder.
            $shared = "$gamesDrive\Other games\GameB\sound"
            $rows = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq $shared }).Count })
            $rows.Count | Should Be 1
            @($rows[0].Members | Where-Object { $_.Path -ne $shared })[0].Path | Should Be "$gamesDrive\Games\Dragon Age Origins\packages\core\sound\part"
            @($rows[0].Members | Where-Object { -not $_.Locked }).Count | Should Be 0
            Test-BetweenUnits $rows[0] | Should Be $true
            $pageState = Get-OrganizerState
            $pageState.DupSummary.Between | Should Be 1
            $pageState.DupSummary.Groups | Should Be (@($script:DupGroups | Where-Object { -not $_.ParentId }).Count - 1)
            [bool]@($pageState.Duplicates | Where-Object { $_.Id -eq $rows[0].Id })[0].Between | Should Be $true
            @($pageState.Duplicates | Where-Object { $_.Between -and $_.Id -ne $rows[0].Id }).Count | Should Be 0
            [double]$freeable = 0
            foreach ($group in $script:DupGroups) { if ($group.Id -ne $rows[0].Id) { $freeable += Get-ExtraBytes $group } }
            [double]$pageState.DupSummary.WastedBytes | Should Be $freeable
            $reportText = [IO.File]::ReadAllText((Save-ScanReport))
            $section = $reportText.IndexOf('<h2>Matches between different games, programs, projects and photo sets</h2>')
            $section | Should BeGreaterThan 0
            $reportText.IndexOf((Get-HtmlText $shared), $section) | Should BeGreaterThan $section
        }
        It 'counts the duplicates in the scan report the way the page does, without the matches between games' {
            # The scan above left one row between two games.
            $betweenIds = Get-BetweenUnitIds -Fresh
            $betweenIds.Count | Should Be 1
            [double]$betweenBytes = 0
            [double]$allBytes = 0
            foreach ($group in $script:DupGroups) {
                $allBytes += Get-ExtraBytes $group
                if ($betweenIds.Contains([string]$group.Id) -or ($group.ParentId -and $betweenIds.Contains([string]$group.ParentId))) { $betweenBytes += Get-ExtraBytes $group }
            }
            $betweenBytes | Should BeGreaterThan 0
            $pageState = Get-OrganizerState
            $totals = Get-DupTotalsByCategory $betweenIds
            [double]$counted = 0
            foreach ($entry in $totals.Values) { $counted += $entry.Bytes }
            $counted | Should Be ([double]$pageState.DupSummary.WastedBytes)
            $counted | Should Be ($allBytes - $betweenBytes)
            $report = [IO.File]::ReadAllText((Save-ScanReport))
            $summary = $report.Substring($report.IndexOf('<h2>Summary by category</h2>'))
            $summary = $summary.Substring(0, $summary.IndexOf('<h2>', 4))
            foreach ($name in 'Files found', 'Size of files', 'Items to sort (top level)', 'Rows in the duplicates list', 'Extra copies (a folder counts as one)', 'Space to free (up to)') {
                $summary | Should Match ([regex]::Escape("<th class=""num"">$name</th>"))
            }
            $summary | Should Not Match '>Duplicate groups<|>Top-level items<|>Size of duplicates<'
            foreach ($key in '<b>Files found</b>, <b>Size of files</b>: every file in the scanned folders, counted one by one by its own type',
                '<b>Items to sort (top level)</b>: the items right inside the scanned folders, each judged as a whole',
                '<b>Rows in the duplicates list</b>: the rows of the main duplicates list', 'Matches between different games, programs, projects and photo sets are not counted',
                '<b>Extra copies</b>: the copies beyond the one that stays', 'A duplicate folder counts as one copy',
                '<b>Space to free (up to)</b>: the space those extra copies take', 'The total is the page&rsquo;s &ldquo;up to &hellip; to free&rdquo;',
                'the progress card on the page counts duplicate files one by one') {
                $summary | Should Match ([regex]::Escape($key))
            }
            # The total to free is the page's "up to ... to free".
            $summary | Should Match ([regex]::Escape("<td class='num'>$(Format-Bytes $pageState.DupSummary.WastedBytes)</td></tr></tfoot>"))
            # Per category: rows, extra copies and space to free say the same as the page.
            $checked = 0
            foreach ($category in $pageState.Categories) {
                $row = [regex]::Match($summary, "<tr><td>$([regex]::Escape($category.Name))</td>((?:<td[^>]*>[^<]*</td>){6})</tr>")
                $row.Success | Should Be $true
                $cells = @([regex]::Matches($row.Groups[1].Value, '<td[^>]*>([^<]*)</td>') | ForEach-Object { $_.Groups[1].Value })
                $cells[3] | Should Be (Format-Count ([int]$pageState.DupSummary.TotalsByCategory.($category.Name)))
                $cells[4] | Should Be (Format-Count $category.DupCount)
                $cells[5] | Should Be (Format-Bytes $totals[$category.Name].Bytes)
                if ($category.DupCount) { $checked++ }
            }
            $checked | Should BeGreaterThan 0
            # The "Where files were found" lines are escaped once: a dot between drives, not the text "&middot;".
            $report | Should Not Match '&amp;middot;'
            # The page shows the same number, worded as extra copies; the progress card counts duplicate files.
            $script:Html | Should Match ([regex]::Escape("function extraCopies(n) { return num(n) + (Number(n) === 1 ? ' extra copy' : ' extra copies'); }"))
            $script:Html | Should Match ([regex]::Escape("extraCopies(c.DupCount) + ' in this category'"))
            $script:Html | Should Match ([regex]::Escape('<th class="num">Duplicate files</th><th class="num">Size of files</th><th class="num">Size of duplicate files</th>'))
            $script:Html | Should Not Match "plural\(c\.DupCount, 'duplicate'\)"
        }
        It 'counts a row under a pair with the pair''s category, and the pair row only through the rows under it' {
            $copy = { param([string]$Path) [pscustomobject]@{ Path = $Path; Locked = $false; Role = 'copy'; UnitPath = '' } }
            $rows = @(
                [pscustomobject]@{ Id = 'p1'; Kind = 'pair'; Relation = 'OVERLAP'; Category = 'Pictures'; Size = 900; DifferingBytes = 0; ParentId = ''; Members = @((& $copy 'X:\A'), (& $copy 'X:\B')) }
                [pscustomobject]@{ Id = 'f1'; Kind = 'files'; Relation = 'IDENTICAL'; Category = 'Documents'; Size = 100; DifferingBytes = 0; ParentId = 'p1'; Members = @((& $copy 'X:\A\n.txt'), (& $copy 'X:\B\n.txt')) }
                [pscustomobject]@{ Id = 'f2'; Kind = 'files'; Relation = 'IDENTICAL'; Category = 'Documents'; Size = 50; DifferingBytes = 0; ParentId = ''; Members = @((& $copy 'X:\C\m.txt'), (& $copy 'X:\D\m.txt'), (& $copy 'X:\E\m.txt')) }
                [pscustomobject]@{ Id = 'c1'; Kind = 'contained'; Relation = 'INSIDE'; Category = 'Music'; Size = 700; DifferingBytes = 200; ParentId = ''; Members = @((& $copy 'X:\Big'), (& $copy 'X:\Small')) }
                [pscustomobject]@{ Id = 'b1'; Kind = 'folders'; Relation = 'IDENTICAL'; Category = 'Games'; Size = 1000; DifferingBytes = 0; ParentId = ''; Members = @((& $copy 'X:\G1\s'), (& $copy 'X:\G2\s')) }
                [pscustomobject]@{ Id = 'b2'; Kind = 'files'; Relation = 'IDENTICAL'; Category = 'Games'; Size = 10; DifferingBytes = 0; ParentId = 'b1'; Members = @((& $copy 'X:\G1\s\x'), (& $copy 'X:\G2\s\x')) }
            )
            $between = New-Object 'System.Collections.Generic.HashSet[string]'
            [void]$between.Add('b1')
            $totals = Get-DupTotalsByCategory $between $rows
            # The pair row counts 0 itself; its Documents file counts with it, under Pictures.
            "$($totals['Pictures'].Rows) $($totals['Pictures'].Copies) $($totals['Pictures'].Bytes)" | Should Be '1 1 100'
            "$($totals['Documents'].Rows) $($totals['Documents'].Copies) $($totals['Documents'].Bytes)" | Should Be '1 2 100'
            # A folder inside another is one copy, and only its part that is also elsewhere is space to free.
            "$($totals['Music'].Rows) $($totals['Music'].Copies) $($totals['Music'].Bytes)" | Should Be '1 1 500'
            # The row between two games and the row under it are not counted.
            "$($totals['Games'].Rows) $($totals['Games'].Copies) $($totals['Games'].Bytes)" | Should Be '0 0 0'
        }
        It 'stores the between-games answer for these results, the same as a fresh one, through plan updates and refused removals' {
            # The scan above left one row between two games; finishing it (its report) stored the answer.
            [object]::ReferenceEquals($script:BetweenStore.Groups, $script:DupGroups) | Should Be $true
            $stored = Get-BetweenUnitIds
            $stored.Count | Should Be 1
            $stored.SetEquals((Get-BetweenUnitIds -Fresh)) | Should Be $true
            # The caller gets a set of its own: changing it changes nothing stored.
            $stored.Clear()
            (Get-BetweenUnitIds).Count | Should Be 1
            # A plan update and a refused removal leave the rows as they are, so the stored answer stays.
            $kept = $script:BetweenStore
            [void](Get-ApiResponse '/api/update' 'POST' '{"categories":[],"overrides":[],"skips":[]}')
            $row = @($script:DupGroups | Where-Object { Test-BetweenUnits $_ })[0]
            (Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $row.Id; delete = @($row.Members[0].Path) }) }) }) | Should Match 'cannot be removed|never removed'
            [object]::ReferenceEquals($script:BetweenStore, $kept) | Should Be $true
            (Get-BetweenUnitIds).SetEquals((Get-BetweenUnitIds -Fresh)) | Should Be $true
            # A copy changed in place and announced with Update-ResultsVersion is worked out again.
            $copy = @($row.Members | Where-Object { $_.Role -notin @('container', 'pairA', 'pairB') })[0]
            try {
                $copy.Locked = $false; Update-ResultsVersion
                (Get-BetweenUnitIds).Count | Should Be 0
                (Get-BetweenUnitIds).SetEquals((Get-BetweenUnitIds -Fresh)) | Should Be $true
            } finally { $copy.Locked = $true; Update-ResultsVersion }
            (Get-BetweenUnitIds).Count | Should Be 1
        }
        It 'works the between-games answer out again when a scan starts, when it finishes and when saved results are loaded' {
            # The saved results with the row between two games, kept aside to load again below (nothing is deleted).
            $betweenResults = Join-Path $runRoot 'results-between-games'
            Copy-Item -LiteralPath $script:ResultsPath -Destination $betweenResults -Recurse
            (Get-BetweenUnitIds).Count | Should Be 1
            Start-ScanJob @("$gamesDrive\Games", "$gamesDrive\Documents") $false
            (Get-BetweenUnitIds).Count | Should Be 0
            $slices = 0
            while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
            # Rows again, none of them between two games: a stale answer would still hold the old row.
            @($script:DupGroups).Count | Should BeGreaterThan 0
            (Get-BetweenUnitIds).Count | Should Be 0
            (Get-BetweenUnitIds).SetEquals((Get-BetweenUnitIds -Fresh)) | Should Be $true
            $resultsPath = $script:ResultsPath
            try { $script:ResultsPath = $betweenResults; Import-ScanResults } finally { $script:ResultsPath = $resultsPath }
            $stored = Get-BetweenUnitIds
            $stored.Count | Should Be 1
            $stored.SetEquals((Get-BetweenUnitIds -Fresh)) | Should Be $true
            (Get-OrganizerState).DupSummary.Between | Should Be 1
        }
        It 'knows every place that writes the rows or what the between-games check reads' {
            # The stored answer (and the stored part of the page state, step 12) holds while rows, their copies and the
            # lists of the results are changed only before they are put in place (a new array or list each time: a scan
            # starting, step 4 finishing, saved results loaded) or announced with Update-ResultsVersion after. Step 12
            # widened the check from what the between-games check reads (Locked, Role, UnitPath, ParentId, Members, Id) to
            # every field of a row, a copy, an empty folder, a game or program, a skipped item and a name starting with a
            # dot that the page state reads, written by =, +=, ++ or --, also through an index ($g.Members[0] = ...), and
            # to Add, Clear and Remove on those lists. Same names on other things (a scanned file, a top-level item, a move
            # under way) are listed too. A new place found here must do one of these; then add it to the list.
            $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-OrganizerSourceText $projectRoot -ScriptsOnly), [ref]$null, [ref]$null)
            $fields = 'Alias', 'Badges', 'Category', 'ChildCount', 'CountA', 'Delete', 'Differing', 'DifferingBytes', 'DifferingCount', 'FileCount', 'Files', 'FolderFiles',
                'FolderPct', 'Freed', 'Full', 'Id', 'IsFolder', 'Keep', 'KeepReason', 'KeptIn', 'Kind', 'Location', 'LockReason', 'Locked', 'MatchedCountA', 'Members', 'Modified',
                'Name', 'NamesDiffer', 'Note', 'OnlyInB', 'OnlyInBBytes', 'OnlyInBCount', 'ParentId', 'Path', 'Pct', 'PctB', 'Reason', 'Relation', 'Role', 'Size', 'Tie', 'Tier',
                'Unit', 'UnitPath', 'Volume'
            $lists = '^\$script:(DupGroups|EmptyFolders|DotItems|Skipped|AppUnits|InstallRoots|GroupTops|RootRoles)\b'
            $changes = 'Add', 'AddRange', 'Clear', 'Insert', 'InsertRange', 'Remove', 'RemoveAt', 'RemoveAll', 'RemoveRange', 'Reverse', 'Sort'
            $steps = 'PlusPlus', 'MinusMinus', 'PostfixPlusPlus', 'PostfixMinusMinus'
            $nameOf = { param($Node) $parent = $Node.Parent; while ($parent -and $parent -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $parent = $parent.Parent }; if ($parent) { $parent.Name } else { 'script' } }
            # What a write changes: a field (also through an index) or one of the lists.
            $fieldOf = {
                param($Target)
                while ($Target -is [System.Management.Automation.Language.ConvertExpressionAst]) { $Target = $Target.Child }
                if ($Target -is [System.Management.Automation.Language.IndexExpressionAst]) { $Target = $Target.Target }
                if ($Target -is [System.Management.Automation.Language.MemberExpressionAst] -and $Target.Member.Extent.Text -in $fields) { $Target.Member.Extent.Text } elseif ($Target.Extent.Text -match $lists) { $Matches[1] }
            }
            $writers = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::Ordinal)
            foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
                $what = & $fieldOf $node.Left
                if ($what) { [void]$writers.Add((& $nameOf $node) + '.' + $what) }
            }
            foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.UnaryExpressionAst] -and [string]$n.TokenKind -in $steps }, $true)) {
                $what = & $fieldOf $node.Child
                if ($what) { [void]$writers.Add((& $nameOf $node) + '.' + $what) }
            }
            foreach ($node in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
                if ($node.Member.Extent.Text -notin $changes) { continue }
                $what = if ($node.Expression.Extent.Text -match $lists) { $Matches[1] } elseif ($node.Expression -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.Expression.Member.Extent.Text -in @('Members', 'Differing', 'OnlyInB', 'Badges')) { $node.Expression.Member.Extent.Text }
                if ($what) { [void]$writers.Add((& $nameOf $node) + '.' + $what + '.' + $node.Member.Extent.Text) }
            }
            $expected = @(
                'Add-DotItem.DotItems.Add', 'Add-ScannedFile.Category', 'Add-ScannedFile.FileCount', 'Add-ScannedFile.Name', 'Add-ScannedFile.Path',
                'Add-ScannedFile.Size', 'Add-SkippedEntry.Skipped.Add', 'Add-TopLevelEntries.InstallRoots.Add', 'Add-TopLevelEntries.Name', 'Add-TopLevelEntries.Path',
                'Add-TopLevelEntries.Volume', 'Complete-Group.Alias', 'Complete-Group.Badges', 'Complete-Group.Delete', 'Complete-Group.Freed',
                'Complete-Group.LockReason', 'Complete-Group.Locked', 'Complete-Group.Note', 'Complete-Group.Tier', 'Get-FolderFingerprint.Size',
                'Get-PhotoInfo.Modified', 'Get-PhotoInfo.Size', 'Import-ScanResults.AppUnits', 'Import-ScanResults.ChildCount', 'Import-ScanResults.Delete', 'Import-ScanResults.Differing',
                'Import-ScanResults.Differing.Add', 'Import-ScanResults.DupGroups', 'Import-ScanResults.EmptyFolders', 'Import-ScanResults.GroupTops',
                'Import-ScanResults.GroupTops.Add', 'Import-ScanResults.InstallRoots', 'Import-ScanResults.InstallRoots.Add', 'Import-ScanResults.Keep',
                'Import-ScanResults.KeepReason', 'Import-ScanResults.LockReason', 'Import-ScanResults.Locked', 'Import-ScanResults.Members',
                'Import-ScanResults.Members.Add', 'Import-ScanResults.OnlyInB', 'Import-ScanResults.OnlyInB.Add', 'Import-ScanResults.ParentId',
                'Import-ScanResults.RootRoles', 'Import-ScanResults.RootRoles.Add', 'Import-ScanResults.Skipped', 'Import-ScanResults.Skipped.Add',
                'Import-ScanResults.Tier', 'Invoke-EnumerateStep.InstallRoots.Add', 'Invoke-EnumerateStep.Name', 'Invoke-EnumerateStep.Path',
                'Invoke-EnumerateStep.Volume', 'Invoke-FolderStep.Category', 'Invoke-FolderStep.ChildCount', 'Invoke-FolderStep.CountA', 'Invoke-FolderStep.Delete',
                'Invoke-FolderStep.Differing', 'Invoke-FolderStep.DifferingBytes', 'Invoke-FolderStep.DifferingCount', 'Invoke-FolderStep.DupGroups',
                'Invoke-FolderStep.EmptyFolders', 'Invoke-FolderStep.FileCount', 'Invoke-FolderStep.Freed', 'Invoke-FolderStep.Full', 'Invoke-FolderStep.Id',
                'Invoke-FolderStep.Keep', 'Invoke-FolderStep.KeepReason', 'Invoke-FolderStep.LockReason', 'Invoke-FolderStep.Locked',
                'Invoke-FolderStep.MatchedCountA', 'Invoke-FolderStep.Members', 'Invoke-FolderStep.OnlyInB', 'Invoke-FolderStep.OnlyInBBytes',
                'Invoke-FolderStep.OnlyInBCount', 'Invoke-FolderStep.ParentId', 'Invoke-FolderStep.Pct', 'Invoke-FolderStep.PctB', 'Invoke-FolderStep.Role',
                'Invoke-FolderStep.Size', 'Invoke-RestoreStep.Category', 'Invoke-RestoreStep.Name', 'Invoke-RestoreStep.Path', 'Invoke-RestoreStep.Size', 'Invoke-ZipLookStep.Category',
                'Measure-FolderPair.CountA', 'Measure-FolderPair.Differing.Add', 'Measure-FolderPair.DifferingBytes', 'Measure-FolderPair.DifferingCount',
                'Measure-FolderPair.OnlyInB.Add', 'Measure-FolderPair.OnlyInBBytes', 'Measure-FolderPair.OnlyInBCount', 'New-PairGroup.CountA',
                'New-PairGroup.Differing', 'New-PairGroup.DifferingBytes', 'New-PairGroup.DifferingCount', 'New-PairGroup.Full', 'New-PairGroup.KeepReason',
                'New-PairGroup.MatchedCountA', 'New-PairGroup.Note', 'New-PairGroup.OnlyInB', 'New-PairGroup.OnlyInBBytes', 'New-PairGroup.OnlyInBCount',
                'New-PairGroup.Pct', 'New-PairGroup.PctB', 'New-PairGroup.Size', 'New-ProbeRecord.Name', 'New-ProbeRecord.Path', 'New-RootRecords.Name', 'New-RootRecords.Path', 'New-RootRecords.Size',
                'Read-DotItems.DotItems', 'Read-DotItems.DotItems.Add', 'Save-ScanReport.Files', 'Set-GroupKeeper.Delete', 'Set-GroupKeeper.Keep',
                'Set-GroupKeeper.KeepReason', 'Set-GroupKeeper.Members', 'Set-GroupKeeper.Note', 'Set-GroupKeeper.Tie', 'Set-RootRoles.GroupTops',
                'Set-RootRoles.GroupTops.Add', 'Set-RootRoles.RootRoles', 'Set-RootRoles.RootRoles.Add', 'Start-ScanJob.AppUnits', 'Start-ScanJob.DotItems',
                'Start-ScanJob.DotItems.Clear', 'Start-ScanJob.DupGroups', 'Start-ScanJob.EmptyFolders', 'Start-ScanJob.GroupTops', 'Start-ScanJob.InstallRoots',
                'Start-ScanJob.RootRoles', 'Start-ScanJob.Skipped', 'Start-ScanJob.Skipped.Clear', 'Start-ScanStateRestore.InstallRoots.Add',
                'Start-ScanStateRestore.Name', 'Start-ScanStateRestore.Path', 'Start-ScanStateRestore.Volume', 'Step-CopyMove.Reason', 'Stop-CopyMove.Reason',
                'Update-ClusterMarks.NamesDiffer', 'Update-ScanAfterEmptyFolder.EmptyFolders', 'Update-TopUnits.AppUnits', 'script.AppUnits', 'script.DotItems', 'script.DupGroups', 'script.EmptyFolders',
                'script.GroupTops', 'script.InstallRoots', 'script.RootRoles', 'script.Skipped'
            ) -join ', '
            (@($writers) -join ', ') | Should Be $expected
        }
        It 'does not list copies that are all inside one game after a loose copy leaves their row' {
            # The old add-ins folder is whole inside the game's own, so its copy of a language pack leaves the
            # row of identical language packs, and what is left of that row is all inside one game.
            Invoke-TestScan @("$gamesDrive\Games", "$gamesDrive\Documents")
            @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path.StartsWith("$gamesDrive\Documents\") }).Count }).Count | Should BeGreaterThan 0
            @($script:DupGroups | Where-Object { -not @($_.Members | Where-Object { -not $_.Path.StartsWith("$game\") }).Count }).Count | Should Be 0
            @($script:DupGroups | Where-Object { Test-BetweenUnits $_ }).Count | Should Be 0
        }
        It 'treats the game data in Documents\BioWare as part of the game: locked, not compared with itself, not moved' {
            Invoke-TestScan @("$gamesDrive\Games", "$gamesDrive\Profile\Documents")
            $data = "$gamesDrive\Profile\Documents\BioWare\Dragon Age"
            $unit = @($script:AppUnits | Where-Object { $_.Path -eq $data })
            $unit.Count | Should Be 1
            $unit[0].Kind | Should Be 'Game'
            $unit[0].Reason | Should Be 'game (its saves, settings and add-ins in Documents\BioWare)'
            # Its own language packs (en-us = ru-ru) are never compared with each other.
            @($script:DupGroups | Where-Object { -not @($_.Members | Where-Object { -not $_.Path.StartsWith("$data\") }).Count }).Count | Should Be 0
            # Its copies stay, locked; the loose copy is the one suggested.
            $packs = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$gamesDrive\Profile\Documents\Loose vo" }).Count })
            $packs.Count | Should Be 1
            $inData = @($packs[0].Members | Where-Object { $_.Path.StartsWith("$data\") })
            $inData.Count | Should Be 2
            @($inData | Where-Object { $_.Locked -and -not $_.Delete -and $_.LockReason -match '^inside the game \(its saves, settings and add-ins in Documents\\BioWare\) at ' }).Count | Should Be 2
            [bool]@($packs[0].Members | Where-Object { $_.Path -eq "$gamesDrive\Profile\Documents\Loose vo" })[0].Delete | Should Be $true
            @($script:DupGroups | ForEach-Object { $_.Members } | Where-Object { $_.Path.StartsWith("$data\") -and -not $_.Locked }).Count | Should Be 0
            # The BioWare folder stays where the game looks for it.
            @($script:Tops.ToArray() | Where-Object { $_.Name -eq 'BioWare' })[0].UnsafeReason | Should Match '^Game data in Documents\\BioWare: '
            @($script:Tops.ToArray() | Where-Object { $_.Name -eq 'Loose vo' })[0].UnsafeReason | Should BeNullOrEmpty
        }
        It 'treats a chosen game folder as one game: nothing inside is listed or moved one by one' {
            Invoke-TestScan @($game)
            @($script:DupGroups).Count | Should Be 0
            @($script:AppUnits)[0].Path | Should Be $game
            @($script:Tops.ToArray() | Where-Object { $_.UnsafeReason -match '^Part of the game' }).Count | Should Be $script:Tops.Count
        }
    }

    Describe 'Steps 2 and 3: reading order, the log, and continuing a scan' {
        It 'reads the files of steps 2 and 3 in path order, and tells a different middle apart' {
          # A failure must not leave the scan running for the tests after this one.
          try {
            $orderRoot = "$gamesDrive\Reading order"
            Start-ScanJob @($orderRoot) $false
            while ($script:Job.Phase -eq 'enumerate') { Invoke-EnumerateStep }
            $script:Job.Phase | Should Be 'partial'
            Get-RelativeQueue $script:Job.PartialQueue $orderRoot | Should BeExactly 'A\Same.bin,b\note.txt,b\Same.bin,c\Mid.bin,D\note.txt,D\Other.bin,e\Other.bin'
            $watch = [Diagnostics.Stopwatch]::StartNew()
            while ($script:Job.Phase -eq 'partial') { Invoke-PartialStep $watch 600000 }
            $script:Job.Phase | Should Be 'hash'
            Get-RelativeQueue $script:Job.HashQueue $orderRoot | Should BeExactly 'A\Same.bin,b\Same.bin,c\Mid.bin,D\Other.bin,e\Other.bin'
            $slices = 0
            while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
            Test-ScanRunning | Should Be $false
            $fullHash = @{}
            foreach ($file in $script:Files) { $fullHash[$file.Path.Substring($orderRoot.Length + 1)] = $file.Hash }
            $fullHash['A\Same.bin'] | Should Be $fullHash['b\Same.bin']
            $fullHash['c\Mid.bin'] | Should Not BeNullOrEmpty
            $fullHash['c\Mid.bin'] | Should Not Be $fullHash['A\Same.bin']
          } finally { if (Test-ScanRunning) { Stop-ScanJob } }
        }
        It 'logs what steps 2 and 3 read, how much came from the hash cache, and how long they took' {
            $log = [IO.File]::ReadAllText($script:LogPath)
            # 5 big files x 128 KB (start and end) + 2 small files read whole = 663,552 bytes.
            $log | Should Match 'Step 2, quick check, done in [\d.,]+ s: 7 files share a size with another file; 0 known from the hash cache, 7 read \(648[.,]0 KB\), 0 could not be read\.'
            # 5 x 300,000 bytes.
            $log | Should Match 'Step 3, byte-for-byte check \(SHA-256\), done in [\d.,]+ s: 5 possible duplicates read in full \(1[.,]4 MB\), 0 could not be read; 0 more were already known from the hash cache\.'
        }
        It 'shows step 3 as the byte-for-byte check on the page and in the scan report' {
            $script:Html | Should Match ([regex]::Escape("['hash','3 Byte-for-byte check (SHA-256)']"))
            $script:Html | Should Not Match 'Full SHA-256'
            $report = [IO.File]::ReadAllText($script:ScanReportPath)
            $report | Should Match ([regex]::Escape('3 Byte-for-byte check (SHA-256) <b>'))
            $report | Should Not Match 'Full SHA-256'
        }
        It 'continues a scan stopped in step 2 or 3, whatever order it was read in, without skipping or rereading a file' {
          try {
            $continueRoot = "$gamesDrive\Continue"
            $all = 'A\Same.bin,b\note.txt,b\Same.bin,c\Mid.bin,D\note.txt,D\Other.bin,e\Other.bin'
            Start-ScanJob @($continueRoot) $false
            while ($script:Job.Phase -eq 'enumerate') { Invoke-EnumerateStep }
            # What "Continue unfinished scan" keeps holds no position in the lists of steps 2 and 3, so a scan
            # saved by a version that read them in another order continues the same way.
            $meta = [IO.File]::ReadAllText((Join-Path $script:ScanStatePath 'meta.json')) | ConvertFrom-Json
            @($meta.PSObject.Properties.Name | Where-Object { $_ -match 'Partial|Hash|Queue' }).Count | Should Be 0
            # Step 2 in the old order (here: backwards), stopped after 3 files.
            # ToArray, not @(): in Windows PowerShell 5.1, @() around a list made by New-Object fails ("Argument types do not match").
            $queued = $script:Job.PartialQueue.ToArray()
            $older = New-Object 'System.Collections.Generic.List[object]'
            foreach ($i in ($queued.Count - 1)..($queued.Count - 3)) { [void]$older.Add($queued[$i]) }
            $script:Job.PartialQueue = $older
            $watch = [Diagnostics.Stopwatch]::StartNew()
            while ($script:Job.Phase -eq 'partial') { Invoke-PartialStep $watch 600000 }
            $script:Job.PartialRead | Should Be 3
            Stop-ScanJob

            # Continued (the hash cache is read from disk again): the 3 come from the cache, the other 4 are read once.
            Start-ScanJob @($continueRoot) $true
            $script:Job.Phase | Should Be 'restore'
            while ($script:Job.Phase -eq 'restore') { Invoke-RestoreStep $watch 600000 }
            Get-RelativeQueue $script:Job.PartialQueue $continueRoot | Should BeExactly $all
            while ($script:Job.Phase -eq 'partial') { Invoke-PartialStep $watch 600000 }
            $script:Job.CacheHits | Should Be 3
            $script:Job.PartialRead | Should Be 4
            @($script:Job.PartialQueue.ToArray() | Where-Object { -not $_.Partial }).Count | Should Be 0
            # Step 3 in the old order (backwards), stopped after 2 files.
            $candidates = $script:Job.HashQueue.ToArray()
            Get-RelativeQueue $candidates $continueRoot | Should BeExactly 'A\Same.bin,b\Same.bin,c\Mid.bin,D\Other.bin,e\Other.bin'
            $older = New-Object 'System.Collections.Generic.List[object]'
            [void]$older.Add($candidates[4]); [void]$older.Add($candidates[3])
            $script:Job.HashQueue = $older
            while ($script:Job.Phase -eq 'hash') { Invoke-HashStep $watch 600000 }
            $script:Job.FullRead | Should Be 2
            Stop-ScanJob

            # Continued again: all 7 from the cache, the 2 full hashes too, and only the other 3 are read in full.
            Start-ScanJob @($continueRoot) $true
            while ($script:Job.Phase -eq 'restore') { Invoke-RestoreStep $watch 600000 }
            while ($script:Job.Phase -eq 'partial') { Invoke-PartialStep $watch 600000 }
            $script:Job.CacheHits | Should Be 7
            $script:Job.PartialRead | Should Be 0
            $script:Job.FullKnown | Should Be 2
            Get-RelativeQueue $script:Job.HashQueue $continueRoot | Should BeExactly 'A\Same.bin,b\Same.bin,c\Mid.bin'
            $slices = 0
            while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
            Test-ScanRunning | Should Be $false
            $script:Job.FullRead | Should Be 3
            $fullHash = @{}
            foreach ($file in $script:Files) { $fullHash[$file.Path.Substring($continueRoot.Length + 1)] = $file.Hash }
            @($fullHash.Values | Where-Object { -not $_ }).Count | Should Be 0
            $fullHash['A\Same.bin'] | Should Be $fullHash['b\Same.bin']
            $fullHash['D\Other.bin'] | Should Be $fullHash['e\Other.bin']
            $fullHash['c\Mid.bin'] | Should Not Be $fullHash['A\Same.bin']
          } finally { if (Test-ScanRunning) { Stop-ScanJob } }
        }
    }

    Describe 'Scan finish time and reports' {
        It 'keeps the finish time of the scan for the page header' {
            Invoke-TestScan @($fixtureDrive)
            $script:ScanFinished | Should Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$'
            (Get-OrganizerState).ScanFinished | Should Be $script:ScanFinished
            $script:Html | Should Match 'id="scanStamp"'
            $script:Html | Should MatchExactly "'Scan finished on '"
        }
        It 'names the reports as before' {
            [IO.Path]::GetFileName($script:ScanReportPath) | Should Match '^Scan-Report-\d{8}-\d{4}\.html$'
            @(Get-ChildItem -LiteralPath $script:ReportFolder -Filter 'Scan-Report-*-duplicates.csv').Count | Should BeGreaterThan 0
        }
    }

    # The page asks the organizer to save: a browser inside an editor cannot save a page. Explorer is never opened here.
    Describe 'Saving a copy of a scan for comparing' {
        It 'puts the report, the CSV, the log, the settings and the results in a folder of their own, never over another' {
            Invoke-TestScan @($fixtureDrive)
            $first = Save-ScanCopy
            Split-Path $first.Path | Should Be (Join-Path $script:ReportFolder 'Baselines')
            (Split-Path $first.Path -Leaf) | Should Be ('Scan-' + ([datetime]::ParseExact($script:ScanFinished, 'yyyy-MM-dd HH:mm', $null)).ToString('yyyyMMdd-HHmm'))
            foreach ($expected in @([IO.Path]::GetFileName($script:ScanReportPath), ([IO.Path]::GetFileName($script:ScanReportPath) -replace '\.html$', '-duplicates.csv'),
                    [IO.Path]::GetFileName($script:LogPath), 'Organize-Files.settings.json', 'last-scan.json', 'results\meta.json', 'results\groups.tsv', 'README.txt')) {
                Join-Path $first.Path $expected | Should Exist
            }
            $first.Files | Should BeGreaterThan 8
            $readme = [IO.File]::ReadAllText((Join-Path $first.Path 'README.txt'))
            $readme | Should Match ([regex]::Escape("Scan finished: $($script:ScanFinished)"))
            $readme | Should Match ([regex]::Escape("  $fixtureDrive"))
            $readme | Should Match 'main list: \d+ rows'
            $second = Save-ScanCopy
            $second.Path | Should Be ($first.Path + '-2')
            Join-Path $first.Path 'README.txt' | Should Exist
            (Get-OrganizerState).SavedScanPath | Should Be $second.Path
            $response = Get-ApiResponse '/api/save-scan' 'POST' ''
            $response.Status | Should Be 200
            ($response.Body | ConvertFrom-Json).Path | Should Be ($first.Path + '-3')
        }
        It 'writes every date it shows or saves in one form on a PC with another calendar and time separator: the results, the CSV, the scan report, the saved progress, a saved copy and the duplicates found so far; the usual settings write the same text as before' {
            $dateCulture = [Threading.Thread]::CurrentThread.CurrentCulture
            $dateForm = 'yyyy-MM-dd HH:mm'; $fixed = [Globalization.CultureInfo]::InvariantCulture
            try {
                # Thai: the Buddhist calendar (2026 is 2569), here with "." between hours and minutes, as Finnish has.
                $thai = New-Object Globalization.CultureInfo 'th-TH'
                $thai.DateTimeFormat.TimeSeparator = '.'
                [Threading.Thread]::CurrentThread.CurrentCulture = $thai
                $dateBefore = (Get-Date).ToString($dateForm, $fixed)
                Invoke-TestScan @($fixtureDrive)
                $dateAfter = (Get-Date).ToString($dateForm, $fixed)
                @($dateBefore, $dateAfter) -contains $script:ScanStarted | Should Be $true
                # Every copy and folder of the duplicates, as the pages, the photo review and the CSV get it.
                $dated = @($script:DupGroups | ForEach-Object { $_.Members } | Where-Object { $_.Ticks })
                $dated.Count | Should BeGreaterThan 3
                # Folders of both kinds are among them: a folder inside another (New-FolderMember) and a pair of folders.
                foreach ($folderKind in 'contained', 'pair') { @($script:DupGroups | Where-Object { $_.Kind -eq $folderKind -and @($_.Members | Where-Object { $_.Ticks }).Count }).Count | Should BeGreaterThan 0 }
                foreach ($member in $dated) {
                    $time = ([DateTime]::new([long]$member.Ticks, [DateTimeKind]::Utc)).ToLocalTime()
                    $member.Modified | Should BeExactly $time.ToString($dateForm, $fixed)
                    $member.Modified | Should Not Be $time.ToString($dateForm, $thai)
                }
                # The items at the top of the scanned folders (the Organize page).
                # ToArray, not @(): Windows PowerShell 5.1 throws "Argument types do not match" for @() around a List[object].
                $scanTops = $script:Tops.ToArray()
                $scanTops.Count | Should BeGreaterThan 0
                foreach ($top in $scanTops) { $top.Modified | Should BeExactly ((Get-Item -LiteralPath $top.Path -Force).LastWriteTime.ToString($dateForm, $fixed)) }
                # The CSV of every duplicate copy.
                $csvText = [IO.File]::ReadAllText(($script:ScanReportPath -replace '\.html$', '-duplicates.csv'))
                $csvDates = @([regex]::Matches($csvText, '\d{4}-\d\d-\d\d \d\d.\d\d') | ForEach-Object { $_.Value })
                $csvDates.Count | Should BeGreaterThan 3
                @($csvDates | Where-Object { $_ -notmatch '^20\d\d-\d\d-\d\d \d\d:\d\d$' }).Count | Should Be 0
                # The times only shown, each in the fixed form and within the minutes it was written in (the form sorts as text).
                $shownBetween = { param([string]$Text, [string]$From, [string]$To)
                    $Text -cmatch '^\d{4}-\d\d-\d\d \d\d:\d\d$' -and [string]::CompareOrdinal($Text, $From) -ge 0 -and [string]::CompareOrdinal($Text, $To) -le 0 }
                # The scan report's "Created".
                $created = [regex]::Match([IO.File]::ReadAllText($script:ScanReportPath), "<p class='muted'>Created ([^&]*) &middot;").Groups[1].Value
                "Created $created`: $(& $shownBetween $created $dateBefore $dateAfter)" | Should Be "Created $created`: True"
                # When an unfinished scan's progress was saved ("(saved …)" on the first screen), and "Progress saved at" on the
                # page, which has the hour and minute alone.
                try {
                    $stateBefore = (Get-Date).ToString($dateForm, $fixed)
                    Save-ScanState $false
                    $stateAfter = (Get-Date).ToString($dateForm, $fixed)
                    $stateSaved = [string](ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $script:ScanStatePath 'summary.json')))).SavedAt
                    "saved $stateSaved`: $(& $shownBetween $stateSaved $stateBefore $stateAfter)" | Should Be "saved $stateSaved`: True"
                    $progressSaved = (Get-ScanProgress).SavedAt
                    $progressSaved | Should BeExactly $script:Job.SavedAt.ToString('HH:mm', $fixed)
                    $progressSaved | Should Not Be $script:Job.SavedAt.ToString('HH:mm', $thai)
                } finally { Remove-ScanState }
                # A saved copy's "this copy saved".
                $copyBefore = (Get-Date).ToString($dateForm, $fixed)
                $thaiCopy = Save-ScanCopy
                $copyAfter = (Get-Date).ToString($dateForm, $fixed)
                $copySaved = [regex]::Match([IO.File]::ReadAllText((Join-Path $thaiCopy.Path 'README.txt')), 'this copy saved ([^\r\n]*)').Groups[1].Value
                "copy saved $copySaved`: $(& $shownBetween $copySaved $copyBefore $copyAfter)" | Should Be "copy saved $copySaved`: True"
                # In the same README, when the organizer's script last changed.
                $scriptChanged = [regex]::Match([IO.File]::ReadAllText((Join-Path $thaiCopy.Path 'README.txt')), 'Organizer script: last changed ([^\r\n]*)').Groups[1].Value
                $scriptChanged | Should BeExactly ((Get-Item -LiteralPath $script:OrganizerFiles[0]).LastWriteTime.ToString($dateForm, $fixed))
                # The duplicates listed while a scan runs.
                $savedLive = @{ Job = $script:Job; Files = $script:Files; Keep = $script:ScanKeepFolders }
                try {
                    $script:Files = New-Object 'System.Collections.Generic.List[object]'
                    $liveTicks = [long]636000000000000000
                    $expected = @{}
                    foreach ($relative in 'Photos\2019\a.jpg', 'Photos\2020\a.jpg', 'Loose\a.jpg') {
                        $path = "$keepDrive\$relative"
                        [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = 'a.jpg'; Dir = (Split-Path $path); Size = [long]4096; Ticks = $liveTicks; Hash = 'H11'; Category = 'Pictures' })
                        $expected[$path] = ([DateTime]::new($liveTicks, [DateTimeKind]::Utc)).ToLocalTime().ToString($dateForm, $fixed)
                        $liveTicks += 10000000
                    }
                    $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count['H11'] = 3
                    $script:ScanKeepFolders = @()
                    $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                        Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                    $live = @((Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })).Groups[0].Members)
                    $live.Count | Should Be 3
                    foreach ($copy in $live) { $copy.Modified | Should BeExactly $expected[[string]$copy.Path] }
                } finally { $script:Job = $savedLive.Job; $script:Files = $savedLive.Files; $script:ScanKeepFolders = $savedLive.Keep }
                # On a PC with the usual settings the text is the one written before: only the form is fixed.
                $sample = [datetime]'2026-12-28T14:05:00'
                foreach ($name in 'en-US', 'en-GB', 'uk-UA', 'ru-RU', 'de-DE', 'pl-PL') { $sample.ToString($dateForm, [Globalization.CultureInfo]::GetCultureInfo($name)) | Should BeExactly '2026-12-28 14:05' }
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $dateCulture }
        }
        It 'saves a copy on a PC set to the Persian calendar, also of results saved there before on a day no Gregorian date has' {
            $faCulture = [Threading.Thread]::CurrentThread.CurrentCulture
            $faMeta = Join-Path $script:ResultsPath 'meta.json'
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fa-IR')
                # A scan on this PC: when it finished and when its results were saved are in the Gregorian calendar, as the
                # page shows them; its log, whose lines are in this PC's calendar, is still found for the copy.
                $faBefore = (Get-Date).ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
                Invoke-TestScan @($fixtureDrive)
                $faAfter = (Get-Date).ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
                @($faBefore, $faAfter) -contains $script:ScanFinished | Should Be $true
                [IO.File]::ReadAllText($faMeta) | Should Match ('"Saved"\s*:\s*"(' + [regex]::Escape($faBefore) + '|' + [regex]::Escape($faAfter) + ')"')
                [IO.Path]::GetFileName((Find-ScanLog)) | Should Be ([IO.Path]::GetFileName($script:LogPath))
                # Results saved before 2.0-beta.4 on this PC: the scan finished on 31 Ordibehesht 1405, a text no Gregorian
                # date reads ("February 31"). They load as they are, and a copy of them is saved under the Gregorian date.
                $faBytes = [IO.File]::ReadAllBytes($faMeta)
                $faBom = $faBytes.Length -ge 3 -and $faBytes[0] -eq 0xEF -and $faBytes[1] -eq 0xBB -and $faBytes[2] -eq 0xBF
                $faText = [IO.File]::ReadAllText($faMeta) -replace '"Finished"\s*:\s*"[^"]*"', '"Finished":"1405-02-31 12:00"'
                [IO.File]::WriteAllText($faMeta, $faText, (New-Object System.Text.UTF8Encoding($faBom)))
                Import-ScanResults
                "$($script:Scanned) $($script:ScanFinished)" | Should Be 'True 1405-02-31 12:00'
                $faCopy = Save-ScanCopy
                (Split-Path $faCopy.Path -Leaf) | Should Match '^Scan-20260521-1200(-\d+)?$'
                [IO.File]::ReadAllText((Join-Path $faCopy.Path 'README.txt')) | Should Match ([regex]::Escape('Scan finished: 1405-02-31 12:00'))
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $faCulture }
        }
        It 'opens only the Reports folder and the folders inside it' {
            (Get-ErrorText { Open-ReportFolder 'C:\Windows' }) | Should Match 'Only the Reports folder'
            (Get-ErrorText { Open-ReportFolder (Join-Path $script:ReportFolder '..\..') }) | Should Match 'Only the Reports folder'
            (Get-ErrorText { Open-ReportFolder ($script:ReportFolder + ' other') }) | Should Match 'Only the Reports folder'
            (Get-ErrorText { Open-ReportFolder (Join-Path $script:ReportFolder 'Baselines\no such folder') }) | Should Match 'no longer there'
            # The server loop turns the refusal into a 400 answer for the page.
            (Get-ErrorText { Get-ApiResponse '/api/open-folder' 'POST' '{"path":"C:\\Windows"}' }) | Should Match 'Only the Reports folder'
        }
        It 'does not save while a scan runs, and forgets the saved folder when a new scan starts' {
            Start-ScanJob @($fixtureDrive) $false
            $script:SavedScanPath | Should BeNullOrEmpty
            (Get-ErrorText { Save-ScanCopy }) | Should Match 'A scan is running'
            $slices = 0
            while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
            Test-ScanRunning | Should Be $false
        }
    }

    # Testers send one zip. Every folder and file name in it is a code; the key stays next to the zip, not in it.
    Describe 'Testing data: one zip to send, with names hidden' {
        It 'hides every name of the fixture, the user and the computer, in every entry and every form' {
            # Names a person could be told by: Latin and Cyrillic, spaces, an apostrophe. Two identical folders of each.
            foreach ($tdFolder in "Сімейне\Taras O'Brien", 'Копія для Ярини') {
                New-FixtureFile "$tdFolder\Лист до Олени.txt" 900; New-FixtureFile "$tdFolder\Mykola's notes 2020.txt" 901
            }
            foreach ($tdFolder in 'Zoryana Kovalenko', 'Весілля Зоряни') { New-FixtureFile "$tdFolder\IMG_20190615_142233.jpg" 902 }
            # The tester's own words in the settings file.
            [IO.File]::WriteAllText($script:SettingsPath, '{ "NeverRemoveNames": ["dont remove please", "Олесин архів"], "_note": "Settings of Ostap Petrenko" }', (New-Object System.Text.UTF8Encoding($false)))
            Invoke-TestScan @($fixtureDrive, "$gamesDrive\")
            $tdGroup = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Delete }).Count })[0]
            [void](Export-Selection ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $tdGroup.Id; delete = @($tdGroup.Members | Where-Object { $_.Delete } | ForEach-Object { $_.Path }) }) }))
            # Made while the real-path lookup is missing (step 17), with the compiler's message as the organizer keeps it.
            $tdLookupWas = $script:PhysicalLookupError
            $script:PhysicalLookupError = $copyRoot.Substring(0, 1).ToLowerInvariant() + $copyRoot.Substring(1) + "\csharp\OrganizerPhysical.cs(15) : Invalid expression term ';'"
            try { $script:tdResult = New-TestingDataZip ([pscustomobject]@{ UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) test'; Window = '1280x720'; PageErrors = @("TypeError while showing $($fixtureDrive)Сімейне\Taras O'Brien") }) }
            finally { $script:PhysicalLookupError = $tdLookupWas }
            $tdFolderPath = Join-Path $script:ReportFolder 'Testing data'
            Split-Path $script:tdResult.Path | Should Be $tdFolderPath
            [IO.Path]::GetFileName($script:tdResult.Path) | Should Match '^Testing-data-\d{8}-\d{6}\.zip$'
            # The key: next to the zip, named so it is not sent, never in it.
            Split-Path $script:tdResult.KeyPath | Should Be $tdFolderPath
            [IO.Path]::GetFileName($script:tdResult.KeyPath) | Should Be ([IO.Path]::GetFileNameWithoutExtension($script:tdResult.Path) + ' - KEY, keep it, do not send.txt')
            $script:tdTexts = Read-ZipTexts $script:tdResult.Path
            $tdEntries = @($script:tdTexts.Keys)
            foreach ($tdExpected in @('README.txt', 'run-info.json', ('reports/' + [IO.Path]::GetFileName($script:ScanReportPath)), ('reports/' + ([IO.Path]::GetFileName($script:ScanReportPath) -replace '\.html$', '-duplicates.csv')),
                    ('logs/' + [IO.Path]::GetFileName($script:LogPath)), 'settings/Organize-Files.settings.json', 'data/last-scan.json', 'data/results/meta.json', 'data/results/groups.tsv', 'data/results/members.tsv')) {
                $tdEntries -contains $tdExpected | Should Be $true
            }
            @($tdEntries | Where-Object { $_ -match '^reports/Selected-Duplicates-\d{8}-\d{6}\.csv$' }).Count | Should Be 1
            @($tdEntries | Where-Object { $_ -match 'hash-cache|KEY' }).Count | Should Be 0
            Test-Path -LiteralPath $script:HashCachePath | Should Be $true
            @($script:tdTexts.Values | Where-Object { $_ -match 'KEEP THIS FILE' }).Count | Should Be 0
            # Every name of the fixture folders (without its extension), except the ones the organizer's default lists
            # know, which stay readable on purpose.
            $tdCoder = New-NameCoder
            $tdNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
            $tdReadable = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($tdItem in @(Get-ChildItem -LiteralPath $fixtureRoot, $gamesRoot -Recurse)) {
                $tdBase = if ($tdItem.PSIsContainer) { $tdItem.Name } else { [IO.Path]::GetFileNameWithoutExtension($tdItem.Name) }
                if ($tdCoder.IsReadable($tdItem.Name) -or $tdCoder.IsReadable($tdBase)) { [void]$tdReadable.Add($tdBase) } else { [void]$tdNames.Add($tdBase) }
            }
            # (en-us, pl-pl, ru-ru: a game's folders of translations, named for a language and region.)
            (@($tdReadable) -join ',') | Should Be 'A,all,b,Backup,binkw32,bin_ship,BioWare,c,D,Documents,e,en,en-us,engine,Games,IMG_20190615_142233,Inside,Music,Other,Overlap,packages,pl-pl,Programs,readme,ru-ru,sound,t'
            $tdHidden = @($tdNames) + @('Олесин архів', 'Ostap Petrenko', (Split-Path -Leaf $runRoot), 'fixture')
            $tdHidden -contains "Taras O'Brien" | Should Be $true
            $tdHidden -contains 'Лист до Олени' | Should Be $true
            # A name that is also a word of the organizer's own text ("Same" in "2 Same size", the column "note") is
            # looked for only where it stands as a name. The names a person could be told by are none of them.
            $tdOwnWords = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
            foreach ($tdWord in [regex]::Matches((Get-OrganizerSourceText $copyRoot), '[\p{L}\p{N}_]+')) { [void]$tdOwnWords.Add($tdWord.Value) }
            $tdWordNames = @($tdHidden | Where-Object { $tdOwnWords.Contains($_) })
            foreach ($tdPersonal in "Taras O'Brien", 'Лист до Олени', 'Копія для Ярини', "Mykola's notes 2020", 'Zoryana Kovalenko', 'Весілля Зоряни', 'Сімейне', 'Kyiv 2019', 'Олесин архів', 'Ostap Petrenko') {
                $tdHidden -contains $tdPersonal | Should Be $true
                $tdWordNames -contains $tdPersonal | Should Be $false
            }
            (Find-NamesInZip $script:tdTexts @($tdHidden | Where-Object { $tdWordNames -notcontains $_ })) -join "`n" | Should BeNullOrEmpty
            (Find-NamesInZip $script:tdTexts $tdWordNames -WhereNamed) -join "`n" | Should BeNullOrEmpty
            # Only names are coded: the organizer's own words around a path stay readable.
            $tdAll = $script:tdTexts.Values -join "`n"
            $tdAll | Should Match '[A-Z]:\\Games\\N\d+ is one game \(has bin_ship\\N\d+\.exe\): its parts are not compared'
            $tdAll | Should Match 'inside the game \(has bin_ship\\N\d+\.exe\) at [A-Z]:\\N\d+\\N\d+'
            # The test folder is in %TEMP%, inside the user's profile: the user name really is there to find.
            $script:LogPath | Should Match ([regex]::Escape("\$env:USERNAME\"))
            (Find-NamesInZip $script:tdTexts @($env:USERNAME, $env:COMPUTERNAME, (Split-Path -Leaf $env:USERPROFILE)) -AnyCase) -join "`n" | Should BeNullOrEmpty
            # What the README says, and the facts about this run.
            $tdReadme = $script:tdTexts['README.txt']
            $tdReadme | Should Match 'WHAT IS HIDDEN'
            $tdReadme | Should Match ([regex]::Escape([IO.Path]::GetFileName($script:tdResult.KeyPath)))
            $tdReadme | Should Match 'hash-cache\.tsv \(.+\): every file the organizer has read'
            $tdReadme | Should Match 'Time per step: 1 Find files \d\d:\d\d:\d\d'
            $tdReadme | Should Match 'PowerShell 5\.1'
            $tdInfo = $script:tdTexts['run-info.json'] | ConvertFrom-Json
            $tdInfo.System.Windows.Name | Should Match 'Windows'
            $tdInfo.System.Language.UI | Should Be (Get-UICulture).Name
            $tdInfo.System.DotNet.Clr | Should Be ([Environment]::Version.ToString())
            $tdInfo.Organizer.Sha256 | Should Be (Get-FileHash -LiteralPath $script:OrganizerFiles[0] -Algorithm SHA256).Hash
            $tdInfo.Browser.UserAgent | Should Match 'Mozilla/5\.0'
            @($tdInfo.Drives | Where-Object { $_.Drive -eq $fixtureDrive -and $_.Scanned }).Count | Should Be 1
            @($tdInfo.Scan.FoldersChosen) -join ',' | Should Be "$fixtureDrive,$gamesDrive\"
            $tdInfo.Browser.PageErrors[0] | Should Match '^TypeError while showing [A-Z]:\\N\d+\\N\d+$'
            # Why the real-path lookup is missing is in the facts and in the README, with the organizer's own file readable.
            $tdInfo.State.PhysicalLookupError | Should Match '^[a-z]:\\.+\\csharp\\OrganizerPhysical\.cs\(15\) : Invalid expression term'
            if ($env:USERNAME) { $tdInfo.State.PhysicalLookupError | Should Not Match ([regex]::Escape($env:USERNAME)) }
            $tdReadme | Should Match 'Real-path lookup is not available: [a-z]:\\.+\\csharp\\OrganizerPhysical\.cs\(15\) : Invalid expression term'
        }
        It 'keeps a key that turns the codes back into the names, so the rows still line up' {
            $tdKey = @{}
            foreach ($tdLine in [IO.File]::ReadAllLines($script:tdResult.KeyPath)) { if ($tdLine -match '^(N\d+|USER|COMPUTER|DOMAIN)\t(.+)$') { if (-not $tdKey.ContainsKey($Matches[1])) { $tdKey[$Matches[1]] = $Matches[2] } } }
            $tdKey['USER'] | Should Be $env:USERNAME
            @($tdKey.Values) -contains "Taras O'Brien" | Should Be $true
            $tdCsvName = [IO.Path]::GetFileName($script:ScanReportPath) -replace '\.html$', '-duplicates.csv'
            $tdOriginal = @(Import-Csv -LiteralPath (Join-Path $script:ReportFolder $tdCsvName) -Encoding UTF8)
            $tdCoded = @($script:tdTexts["reports/$tdCsvName"].TrimStart([char]0xFEFF) | ConvertFrom-Csv)
            $tdCoded.Count | Should Be $tdOriginal.Count
            $tdCoded.Count | Should BeGreaterThan 5
            for ($i = 0; $i -lt $tdCoded.Count; $i++) {
                $tdBack = (@($tdCoded[$i].Path.Split('\') | ForEach-Object { if ($_ -match '^(N\d+|USER|COMPUTER)(\..+)?$' -and $tdKey.ContainsKey($Matches[1])) { $tdKey[$Matches[1]] + $Matches[2] } else { $_ } }) -join '\')
                $tdBack | Should Be $tdOriginal[$i].Path
            }
            @($tdOriginal | Where-Object { $_.Path -like "*Taras O'Brien*" }).Count | Should BeGreaterThan 0
        }
        It 'never overwrites a zip or a key, and the page can ask for it' {
            $tdNow = [datetime]'2026-12-22 01:10:00'
            $tdFirst = New-TestingDataZip $null $tdNow
            $tdSecond = New-TestingDataZip $null $tdNow
            $tdSecond.Path | Should Be ($tdFirst.Path -replace '\.zip$', '-2.zip')
            $tdDecoy = $tdFirst.Path -replace '\.zip$', '-3.zip'
            [IO.File]::WriteAllText($tdDecoy, 'not a zip, must stay')
            $tdThird = New-TestingDataZip $null $tdNow
            $tdThird.Path | Should Be ($tdFirst.Path -replace '\.zip$', '-4.zip')
            [IO.File]::ReadAllText($tdDecoy) | Should Be 'not a zip, must stay'
            (Get-Item -LiteralPath $tdFirst.Path).Length | Should Be $tdFirst.Bytes
            Test-Path -LiteralPath $tdThird.KeyPath | Should Be $true
            @(Get-ChildItem -LiteralPath (Split-Path $tdFirst.Path) -Filter '*.partial*').Count | Should Be 0
            $tdResponse = Get-ApiResponse '/api/testing-data' 'POST' '{"browser":{"UserAgent":"page"}}'
            $tdResponse.Status | Should Be 200
            ($tdResponse.Body | ConvertFrom-Json).Path | Should Match '\\Testing-data-\d{8}-\d{6}(-\d+)?\.zip$'
            (Get-OrganizerState).TestingZip.Path | Should Be ($tdResponse.Body | ConvertFrom-Json).Path
        }
        It 'writes the times of the testing data in one form on a PC with another calendar and time separator' {
            $tdCulture = [Threading.Thread]::CurrentThread.CurrentCulture
            $tdFixed = [Globalization.CultureInfo]::InvariantCulture
            $tdNow = [datetime]'2026-12-22 01:10:00'
            try {
                # Thai: the Buddhist calendar (2026 is 2569), here with "." between hours and minutes, as Finnish has.
                $tdThai = New-Object Globalization.CultureInfo 'th-TH'
                $tdThai.DateTimeFormat.TimeSeparator = '.'
                [Threading.Thread]::CurrentThread.CurrentCulture = $tdThai
                $tdThaiZip = New-TestingDataZip $null $tdNow
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $tdCulture }
            $tdThaiTexts = Read-ZipTexts $tdThaiZip.Path
            $tdThaiInfo = $tdThaiTexts['run-info.json'] | ConvertFrom-Json
            # When it was collected, in the facts and in the README.
            $tdThaiInfo.Collected | Should BeExactly '2026-12-22 01:10:00'
            $tdThaiTexts['README.txt'] | Should Match 'Collected 2026-12-22 01:10:00\. Send this zip to us as it is\.'
            # When the organizer's files last changed, and since when it runs.
            $tdThaiInfo.Organizer.Changed | Should Match '^20\d\d-\d\d-\d\d \d\d:\d\d:\d\d$'
            $tdThaiInfo.System.OrganizerProcess.RunningSince | Should BeExactly ((Get-Process -Id $PID).StartTime.ToString('yyyy-MM-dd HH:mm:ss', $tdFixed))
            # When each scan whose report or list of duplicates is taken finished, as the README lists them: the time in that
            # report's name, in the fixed form. The name keeps the form of the PC that wrote it (the Thai scan of an earlier It
            # names its report 2569…), so the README says 2569 there too; through the Thai calendar it said 3112, and 2569 for
            # a report named 2026, each with ".".
            $tdFinished = @([regex]::Matches($tdThaiTexts['README.txt'], 'reports/Scan-Report-(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)\S*\s+[^\r\n]*?the scan finished at (.+?)(?: \(open it|, one line each)') |
                    ForEach-Object { "$($_.Groups[6].Value) = $($_.Groups[1].Value)-$($_.Groups[2].Value)-$($_.Groups[3].Value) $($_.Groups[4].Value):$($_.Groups[5].Value)" })
            $tdFinished.Count | Should BeGreaterThan 0
            @($tdFinished | Where-Object { $_ -cnotmatch '^(.+) = \1$' }) -join ' | ' | Should Be ''
        }
        It 'works when no scan has finished: nothing scanned yet, then a scan that stopped' {
            $tdProbe = @'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
function Show-Zip($Result, [string]$Tag) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Result.Path)
    try {
        "$Tag ENTRIES=" + (($zip.Entries | ForEach-Object { $_.FullName }) -join '|')
        $all = @(foreach ($entry in $zip.Entries) { $reader = New-Object IO.StreamReader($entry.Open(), [Text.Encoding]::UTF8); $reader.ReadToEnd(); $reader.Dispose() }) -join "`n"
        $readme = $zip.GetEntry('README.txt'); $reader = New-Object IO.StreamReader($readme.Open(), [Text.Encoding]::UTF8); $text = $reader.ReadToEnd(); $reader.Dispose()
        "$Tag SCAN=" + ([regex]::Match($text, '(?m)^  Scan: .*$').Value.Trim())
        "$Tag STEPS=" + ([regex]::Match($text, '(?m)^  Time per step: .*$').Value.Trim())
        "$Tag LEAK=" + [regex]::Matches($all, "Ostap|Секрет|$([regex]::Escape($env:USERNAME))", 'IgnoreCase').Count
        "$Tag KEY=" + (Test-Path -LiteralPath $Result.KeyPath)
    } finally { $zip.Dispose() }
}
Show-Zip (New-TestingDataZip ([pscustomobject]@{ UserAgent = 'probe' })) 'FRESH'
# A scan that stopped in step 1: the folders chosen, its saved state, and a hash cache.
[IO.File]::WriteAllText($script:HashCachePath, "Z:\Ostap's unfinished\Секрет\a.txt`t1`t2`tabc`n")
[IO.File]::WriteAllText($script:LastScanPath, '{"Roots":["Z:\\Ostap''s unfinished"],"Started":"2026-12-22 01:00","Completed":false}')
[void](New-Item -ItemType Directory -Path $script:ScanStatePath -Force)
[IO.File]::WriteAllText((Join-Path $script:ScanStatePath 'summary.json'), '{"FilesFound":12,"Complete":false,"SavedAt":"2026-12-22 01:05"}')
[IO.File]::WriteAllText((Join-Path $script:ScanStatePath 'meta.json'), '{"Version":1,"Roots":["Z:\\Ostap''s unfinished"],"Complete":false,"StepStart":{"enumerate":0},"Elapsed":42,"Tops":[{"Path":"Z:\\Ostap''s unfinished\\Секрет","Name":"Секрет"}]}')
[IO.File]::WriteAllText((Join-Path $script:ScanStatePath 'files.tsv'), "Z:\Ostap's unfinished\Секрет\a.txt`t1`t2`tOther`tZ:\Ostap's unfinished\Секрет`t3`n")
Show-Zip (New-TestingDataZip $null) 'STOPPED'
'@
            $tdCase = Invoke-SettingsCase $null $tdProbe
            $tdCase.ExitCode | Should Be 0
            $tdOut = $tdCase.Output
            $tdFresh = [regex]::Match($tdOut, 'FRESH ENTRIES=(.*)').Groups[1].Value.Trim()
            foreach ($tdExpected in @('README.txt', 'run-info.json', 'settings/Organize-Files.settings.json')) { ($tdFresh -split '\|') -contains $tdExpected | Should Be $true }
            $tdFresh | Should Not Match 'data/results/|reports/Scan-Report'
            $tdOut | Should Match 'FRESH SCAN=Scan: no scan yet'
            $tdOut | Should Match 'FRESH KEY=True'
            $tdStopped = [regex]::Match($tdOut, 'STOPPED ENTRIES=(.*)').Groups[1].Value.Trim()
            foreach ($tdExpected in @('data/last-scan.json', 'data/scan-state/meta.json', 'data/scan-state/summary.json')) { ($tdStopped -split '\|') -contains $tdExpected | Should Be $true }
            $tdStopped | Should Not Match 'files\.tsv|hash-cache'
            # The first zip wrote the session's first log line, so the second zip has the log.
            $tdStopped | Should Match 'logs/FileOrganizer-\d{8}-\d{6}\.log'
            $tdOut | Should Match 'STOPPED SCAN=Scan: did not finish \(started 2026-12-22 01:00; 12 files found before it stopped\)'
            $tdOut | Should Match 'STOPPED STEPS=Time per step: 1 Find files 00:00:42 \S+ total 00:00:42 \(from the saved state of the unfinished scan\)'
            $tdOut | Should Match 'STOPPED LEAK=0'
            $tdOut | Should Match 'FRESH LEAK=0'
        }
    }

    Describe 'What moves together: a chosen folder moves as one group or is sorted item by item' {
        $holder = "$organizeDrive\Holder"
        $profileNames = @('3D Objects', 'Desktop', 'Documents', 'Downloads', 'Pictures')
        # The items of the page state with this name that are not a group.
        $plainItem = { param($State, [string]$Name) @($State.Items | Where-Object { $_.Name -eq $Name -and -not $_.Kind }) }
        It 'sorts a drive item by item; its profile folders side by side are one group, always asked' {
            Invoke-TestScan @("$organizeDrive\")
            $state = Get-OrganizerState
            $roots = @($state.Roots)
            $roots.Count | Should Be 1
            "$($roots[0].Role) $($roots[0].CanSwitch) $($roots[0].Fixed)" | Should Be 'container False always sorted item by item'
            (@($roots[0].ProfileSet) | Sort-Object) -join ',' | Should Be ($profileNames -join ',')
            $set = @($state.Items | Where-Object { $_.Kind -eq 'profiles' })
            $set.Count | Should Be 1
            $set[0].Name | Should Be "Profile folders from $organizeLetter"
            $set[0].Location | Should Be "$organizeDrive\"
            "$($set[0].Status): $($set[0].Reason)" | Should Be 'ask: A group that moves as one: please choose where'
            "$($set[0].Size) $($set[0].FileCount)" | Should Be "$(4 * 4096) 4"
            $set[0].GroupNote | Should Match ('^Profile folders side by side on ' + [regex]::Escape("$organizeDrive\") + ' \(.*\): they move together into one new folder')
            # The profile folders are not items of their own; everything else on the drive is.
            (@($state.Items | Where-Object { -not $_.Kind } | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'Holder,Lab5,Lab5.zip,Music Collection,Nothing,Setup.iso,Shop.lnk,Site.url,Sorted'
            # Holder is not chosen here, so it is one item, kept by the protected folder deep inside it.
            (& $plainItem $state 'Holder')[0].Status | Should Be 'blocked'
            # Shortcuts and empty folders stay where they are.
            foreach ($name in 'Shop.lnk', 'Site.url') { $item = (& $plainItem $state $name)[0]; "$($item.Status): $($item.Reason)" | Should Be 'blocked: Shortcut: stays where it is' }
            foreach ($name in 'Nothing', 'Sorted') { $item = (& $plainItem $state $name)[0]; "$($item.Status): $($item.Reason)" | Should Be 'blocked: Empty folder (no files found in it): stays where it is' }
            # A disk image is a program's installer or a game: asked, with Applications as the best guess and Games offered.
            $image = (& $plainItem $state 'Setup.iso')[0]
            "$($image.Category) $($image.Sure) $($image.Status)" | Should Be 'Applications False ask'
            (@($image.Choices | ForEach-Object { $_.Name }) -join ',') | Should Be 'Applications,Games,Other'
            # The archive waits for the folder of the same name next to it.
            (& $plainItem $state 'Lab5')[0].Status | Should Be 'ask'
            $archive = (& $plainItem $state 'Lab5.zip')[0]
            "$($archive.Status): $($archive.Reason)" | Should Be "follow: Goes with the folder 'Lab5' next to it, once you choose for that folder"
            # A drive is never switched, and a role must be one of the two.
            (Get-ErrorText { Set-OrganizerPlan ([pscustomobject]@{ roles = @([pscustomobject]@{ path = "$organizeDrive\"; role = 'group' }) }) }) | Should Be "This chosen folder cannot be switched: $organizeDrive\"
            (Get-ErrorText { Set-OrganizerPlan ([pscustomobject]@{ roles = @([pscustomobject]@{ path = "$organizeDrive\"; role = 'whole' }) }) }) | Should Be 'Unknown role: whole'
        }
        It 'moves the profile folders into one new folder named after the drive, and an archive with its folder' {
            $sorted = "$organizeDrive\Sorted"
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            $payload = [pscustomobject]@{
                categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $sorted; skip = $false } })
                overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
            }
            Set-OrganizerPlan $payload
            $review = Get-ReviewSummary
            $moves = @{}
            foreach ($move in @($review.Moves)) { $moves[$move.Name] = $move }
            (@($moves.Keys | Sort-Object) -join ',') | Should Be "Lab5,Lab5.zip,Music Collection,Profile folders from $organizeLetter,Setup.iso"
            $set = $moves["Profile folders from $organizeLetter"]
            $set.From | Should Match ('^' + [regex]::Escape("$organizeDrive\ (") + '.+\)$')
            (($set.From -replace '^.*\(|\)$', '').Split(',') | ForEach-Object { $_.Trim() } | Sort-Object) -join ',' | Should Be ($profileNames -join ',')
            $set.To | Should Be "$sorted\Profile folders from $organizeLetter"
            $moves['Lab5'].To | Should Be "$sorted\Lab5"
            $moves['Lab5.zip'].To | Should Be "$sorted\Lab5.zip"
            # Staying: Holder, two shortcuts, two empty folders.
            $review.Staying | Should Be 5
            # The archive stays when its folder stays, and can be left out on its own.
            $payload.skips = @(@((Get-OrganizerState).Items | Where-Object { $_.Name -eq 'Lab5' })[0].Id)
            Set-OrganizerPlan $payload
            $archive = (& $plainItem (Get-OrganizerState) 'Lab5.zip')[0]
            "$($archive.Status): $($archive.Reason)" | Should Be "skip: Stays with the folder 'Lab5' next to it"
            $payload.skips = @(@((Get-OrganizerState).Items | Where-Object { $_.Name -eq 'Lab5.zip' })[0].Id)
            Set-OrganizerPlan $payload
            $state = Get-OrganizerState
            "$((& $plainItem $state 'Lab5')[0].Status) $((& $plainItem $state 'Lab5.zip')[0].Status)" | Should Be 'move skip'
            # Nothing was made or moved: the plan only.
            Test-Path -LiteralPath "$sorted\Profile folders from $organizeLetter" | Should Be $false
            Test-Path -LiteralPath "$organizeDrive\Desktop\note.txt" | Should Be $true
        }
        It 'makes a chosen folder of its own one asked group, sorts a catch-all folder item by item, and blocks a group that holds a protected folder' {
            Invoke-TestScan @("$holder\Backup", "$holder\Unsorted", "$holder\Old copy")
            $state = Get-OrganizerState
            $roots = @{}
            foreach ($root in @($state.Roots)) { $roots[(Split-Path -Leaf $root.Path)] = $root }
            "$($roots['Backup'].Role) $($roots['Backup'].CanSwitch)" | Should Be 'group True'
            "$($roots['Unsorted'].Role) $($roots['Unsorted'].CanSwitch)" | Should Be 'container True'
            $roots['Unsorted'].Reason | Should Match '^a catch-all name'
            $roots['Old copy'].Role | Should Be 'group'
            $roots['Old copy'].GroupBlocked | Should Be "Holds an item that is never moved, stuff: Contains a protected Windows folder: $holder\Old copy\stuff\AppData"
            $backup = @($state.Items | Where-Object { $_.Kind -eq 'group' -and $_.Path -eq "$holder\Backup" })
            $backup.Count | Should Be 1
            "$($backup[0].Status): $($backup[0].Reason)" | Should Be 'ask: A group that moves as one: please choose where'
            # It moves whole: its size is all of it, the .git folder and Thumbs.db the scan skips included.
            $backup[0].Size | Should Be (4 * 4096 + 1000 + 100)
            $backup[0].GroupNote | Should Match '^One group: the 3 item\(s\) in this chosen folder move together, as this folder \(a folder of its own'
            @($state.Items | Where-Object { $_.Location -eq "$holder\Backup" }).Count | Should Be 0
            (@($state.Items | Where-Object { $_.Location -eq "$holder\Unsorted" } | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'Trip,x.pdf,y.jpg'
            @($state.Items | Where-Object { $_.Path -eq "$holder\Unsorted" }).Count | Should Be 0
            $old = @($state.Items | Where-Object { $_.Kind -eq 'group' -and $_.Path -eq "$holder\Old copy" })
            "$($old[0].Status): $($old[0].Reason)" | Should Be "blocked: $($roots['Old copy'].GroupBlocked)"
            @($state.Items | Where-Object { $_.Location -eq "$holder\Old copy" }).Count | Should Be 0
            # The log says how each chosen folder moves, with the path at the end.
            $log = [IO.File]::ReadAllText($script:LogPath)
            $log | Should Match ([regex]::Escape("Chosen folder moved as one group (a folder of its own): $holder\Backup"))
            $log | Should Match ([regex]::Escape("Chosen folder sorted item by item (a catch-all name): $holder\Unsorted"))
            $log | Should Match 'Chosen folders: 2 moved as one group, 1 sorted item by item, 0 set\(s\) of profile folders'
        }
        It 'switches a chosen folder between one group and item by item, and keeps the switch after a reload' {
            $body = ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{ categories = @(); overrides = @(); skips = @(); roles = @(
                        [pscustomobject]@{ path = "$holder\Backup"; role = 'container' }, [pscustomobject]@{ path = "$holder\Unsorted"; role = 'group' }) })
            $state = (Get-ApiResponse '/api/update' 'POST' $body).Body | ConvertFrom-Json
            $check = {
                param($State)
                $roots = @{}
                foreach ($root in @($State.Roots)) { $roots[(Split-Path -Leaf $root.Path)] = $root }
                "$($roots['Backup'].Role) $($roots['Backup'].Overridden) $($roots['Unsorted'].Role) $($roots['Unsorted'].Overridden)" | Should Be 'container True group True'
                (@($State.Items | Where-Object { $_.Location -eq "$holder\Backup" } | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'docs,photos,tool.exe'
                @($State.Items | Where-Object { $_.Path -eq "$holder\Backup" }).Count | Should Be 0
                $unsorted = @($State.Items | Where-Object { $_.Path -eq "$holder\Unsorted" })
                "$($unsorted.Count) $($unsorted[0].Kind) $($unsorted[0].Status) $($unsorted[0].Size)" | Should Be "1 group ask $(3 * 4096)"
                @($State.Items | Where-Object { $_.Location -eq "$holder\Unsorted" }).Count | Should Be 0
            }
            & $check $state
            [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("Chosen folder switched to sorted item by item: $holder\Backup"))
            Test-Path -LiteralPath (Join-Path $script:ResultsPath 'roles.json') | Should Be $true
            # An update that sends no roles leaves them; a restart reads them back.
            Set-OrganizerPlan ([pscustomobject]@{ categories = @(); overrides = @(); skips = @() })
            & $check (Get-OrganizerState)
            Import-ScanResults
            & $check (Get-OrganizerState)
            # Switched back, the group has its whole size again.
            Set-OrganizerPlan ([pscustomobject]@{ categories = @(); overrides = @(); skips = @(); roles = @() })
            $backup = @((Get-OrganizerState).Items | Where-Object { $_.Path -eq "$holder\Backup" })
            "$($backup[0].Kind) $($backup[0].Size)" | Should Be "group $(4 * 4096 + 1000 + 100)"
            # A new scan starts from each folder's own role.
            Set-OrganizerPlan ([pscustomobject]@{ roles = @([pscustomobject]@{ path = "$holder\Backup"; role = 'container' }) })
            Invoke-TestScan @("$holder\Backup", "$holder\Unsorted", "$holder\Old copy")
            @((Get-OrganizerState).Roots | Where-Object { $_.Overridden }).Count | Should Be 0
            Test-Path -LiteralPath (Join-Path $script:ResultsPath 'roles.json') | Should Be $false
        }
        It 'moves a chosen game folder only as a whole: one group, always asked, that cannot be switched' {
            $game = "$gamesDrive\Games\Dragon Age Origins"
            Invoke-TestScan @($game)
            $state = Get-OrganizerState
            $root = @($state.Roots)[0]
            "$($root.Role) $($root.CanSwitch) $($root.Fixed)" | Should Be 'group False always moves as a whole'
            $items = @($state.Items)
            $items.Count | Should Be 1
            "$($items[0].Kind) $($items[0].Status) $($items[0].Category)" | Should Be 'group ask Games'
            $items[0].Size | Should Be (Get-FolderSize $game)
            (Get-ErrorText { Set-OrganizerPlan ([pscustomobject]@{ roles = @([pscustomobject]@{ path = $game; role = 'container' }) }) }) | Should Be "This chosen folder cannot be switched: $game"
        }
        It 'knows catch-all names in English, Ukrainian and Russian, with copy marks' {
            foreach ($name in @('New folder (3)', 'Downloads - Copy', 'Unsorted', 'Нова папка', 'Розібрати', 'Несортированное', 'To sort')) { Test-ContainerName $name | Should Be $true }
            foreach ($name in @('Backup', 'Old copy', 'Photos 2019', 'Sorted things', 'Інше місто')) { Test-ContainerName $name | Should Be $false }
        }
        It 'reads ContainerNames strictly, per language, and uses a changed list' {
            (Invoke-SettingsCase '{"ContainerNames": ["unsorted"]}').Output | Should Match "invalid setting 'ContainerNames': must be lists per language in \{ \}"
            (Invoke-SettingsCase '{"ContainerNames": {"en": ["(inbox"]}}').Output | Should Match "invalid setting 'ContainerNames' \(en\) regex '\(inbox'"
            $probe = @'
'CONTAINER ' + ((@('Unsortiert (2)', 'Unsorted', 'New folder - Copy') | ForEach-Object { Test-ContainerName $_ }) -join ',')
'@
            $result = Invoke-SettingsCase '{"ContainerNames": {"en": ["new folder"], "de": ["unsortiert"]}}' $probe
            $result.ExitCode | Should Be 0
            $result.Output | Should Match 'CONTAINER True,False,True'
        }
    }

    Describe 'Windows folders: a name alone is not Windows (step 10)' {
        $unity = "$protectDrive\Unity proj"
        $deepWindows = "$unity\Library\PackageCache\pkg\Editor\Windows"
        $sorted = "$protectDrive\Sorted"
        $topNamed = { param([string]$Name) @($script:Tops.ToArray() | Where-Object { $_.Name -eq $Name })[0] }
        It 'scans a folder that only has the name Windows (Unity Editor\Windows, a plain Windows folder), and moves what holds it' {
            Invoke-TestScan @("$protectDrive\")
            (& $topNamed 'Unity proj').UnsafeReason | Should BeNullOrEmpty
            @($script:Files | Where-Object { $_.Path -eq "$deepWindows\Win.cs" }).Count | Should Be 1
            (& $topNamed 'Plain').UnsafeReason | Should BeNullOrEmpty
            @($script:Files | Where-Object { $_.Path -eq "$protectDrive\Plain\Windows\notes.txt" }).Count | Should Be 1
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $sorted; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            $items = @((Get-OrganizerState).Items | Where-Object { ($_.Name -eq 'Unity proj' -or $_.Name -eq 'Plain') -and -not $_.Kind })
            (@($items | ForEach-Object { "$($_.Name) $($_.Status)" } | Sort-Object) -join ', ') | Should Be 'Plain move, Unity proj move'
            $moves = @{}
            foreach ($move in @((Get-ReviewSummary).Moves)) { $moves[$move.Name] = $move }
            $moves['Unity proj'].To | Should Be "$sorted\Unity proj"
            $moves['Plain'].To | Should Be "$sorted\Plain"
        }
        It 'still keeps a folder with AppData, System Volume Information or .Trash-1000 deep inside, with the same reason' {
            foreach ($case in @(@('Has AppData', 'cfg\AppData'), @('Has SVI', 'd\System Volume Information'), @('Has Trash', 'd\.Trash-1000'))) {
                (& $topNamed $case[0]).UnsafeReason | Should Be "Contains a protected Windows folder: $protectDrive\$($case[0])\$($case[1])"
            }
            @($script:Files | Where-Object { $_.Path -match '\\(AppData|System Volume Information|\.Trash-1000)\\' }).Count | Should Be 0
        }
        It 'leaves out a real Windows folder (with System32) inside a chosen folder, and keeps the folder that holds it' {
            # The reason names the first of its system folders the scan meets (Program Files or Windows).
            $inside = "$protectDrive\Old PC\"
            (& $topNamed 'Old PC').UnsafeReason | Should Match ('^Contains a protected Windows folder: ' + [regex]::Escape($inside) + '(Windows|Program Files)$')
            # The copy of an old PC is a Windows installation: its system parts and registry files are not scanned.
            (@($script:Files | Where-Object { $_.Path.StartsWith($inside) } | ForEach-Object { $_.Path.Substring($inside.Length) } | Sort-Object) -join ',') | Should Be 'Stuff\doc.txt,Users\Ann\Pictures\cat.jpg'
            @($script:InstallRoots) -contains "$protectDrive\Old PC" | Should Be $true
            # Program Files at the top of a drive is not scanned; it is listed as not touched.
            @($script:Files | Where-Object { $_.Path.StartsWith("$protectDrive\Program Files\") }).Count | Should Be 0
            @($script:Skipped | Where-Object { $_.Path -eq "$protectDrive\Program Files" })[0].Reason | Should Be 'Program folder at the top of a drive (not scanned)'
        }
        It 'lists a dot folder of a project, counts its size, and does not keep the project for it' {
            $git = & $topNamed 'Git project'
            $git.UnsafeReason | Should BeNullOrEmpty
            @($script:DotItems | Where-Object { $_.Path -eq "$protectDrive\Git project\.git" }).Count | Should Be 1
            @($script:Files | Where-Object { $_.Path.StartsWith("$protectDrive\Git project\.git\") }).Count | Should Be 0
            $git.MoveSize | Should Be (3000 + 50 + 4096 + 100)
        }
        It 'gives every folder that can move the size the move check finds' {
            $movable = @($script:Tops.ToArray() | Where-Object { $_.IsDirectory -and -not $_.UnsafeReason })
            $movable.Count | Should BeGreaterThan 3
            foreach ($top in $movable) { "$($top.Name) $($top.MoveSize)" | Should Be "$($top.Name) $(Get-FolderSize $top.Path)" }
        }
        It 'never removes anything with a protected name in its path, where the scan looks in as well' {
            Get-ProtectionReason "$deepWindows\Win.cs" $false @() $true | Should Be 'Protected Windows folder'
            Get-ProtectionReason "$deepWindows\Win.cs" $false @() | Should BeNullOrEmpty
            Get-ProtectionReason "$protectDrive\Plain\Windows" $true @() $true | Should Be 'Protected Windows folder'
            (Get-ErrorText { Get-LiveSnapshot $unity }) | Should Be "Contains a protected folder: $deepWindows"
            (Get-ErrorText { Get-LiveSnapshot "$protectDrive\Plain" }) | Should Be "Contains a protected folder: $protectDrive\Plain\Windows"
            # The copy inside is locked with its reason, also on the page; it is the copy kept, so no group loses every copy.
            $groups = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path.StartsWith($deepWindows) }).Count })
            $groups.Count | Should BeGreaterThan 0
            foreach ($group in $groups) {
                foreach ($member in @($group.Members | Where-Object { $_.Path.StartsWith($deepWindows) })) {
                    "$([bool]$member.Locked) $([bool]$member.Delete)" | Should Be 'True False'
                    $member.LockReason | Should Match "named 'Windows', a protected Windows name: never removed$"
                }
                @($group.Members | Where-Object { $_.Delete }).Count | Should BeLessThan @($group.Members).Count
            }
            $shown = @((Get-OrganizerState).Duplicates | ForEach-Object { $_.Members } | Where-Object { $_.Path.StartsWith($deepWindows) })
            $shown.Count | Should BeGreaterThan 0
            @($shown | Where-Object { $_.LockReason -notmatch 'a protected Windows name: never removed$' }).Count | Should Be 0
            $locked = @($groups[0].Members | Where-Object { $_.Path.StartsWith($deepWindows) })[0].Path
            (Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $groups[0].Id; delete = @($locked) }) }) }) | Should Match 'a protected Windows name: never removed'
            Test-Path -LiteralPath $locked | Should Be $true
        }
        It 'does not load results or step 1 progress saved by an older version, and says so' {
            $metaPath = Join-Path $script:ResultsPath 'meta.json'
            $saved = [IO.File]::ReadAllText($metaPath)
            $meta = ConvertFrom-Json $saved
            $meta.Version | Should Be 2
            @($meta.InstallRoots) -contains "$protectDrive\Old PC" | Should Be $true
            $note = 'The saved results were saved by an older version of the organizer, so they are not shown; scan again.'
            try {
                $meta.Version = 1
                [IO.File]::WriteAllText($metaPath, (ConvertTo-Json -InputObject $meta -Depth 8 -Compress))
                $script:Scanned = $false; $script:DupGroups = @(); $script:ResultsNote = $null
                Import-ScanResults
                "$([bool]$script:Scanned) $(@($script:DupGroups).Count)" | Should Be 'False 0'
                $script:ResultsNote | Should Be $note
                (Get-OrganizerState).ResultsNote | Should Be $note
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("$note (saved results version 1, this organizer needs 2): $($script:ResultsPath)"))
                # Saved with no version at all (before versions were written): the same, and the files stay as they are.
                $meta.PSObject.Properties.Remove('Version')
                $older = ConvertTo-Json -InputObject $meta -Depth 8 -Compress
                [IO.File]::WriteAllText($metaPath, $older)
                Import-ScanResults
                [bool]$script:Scanned | Should Be $false
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("(saved results version none, this organizer needs 2): $($script:ResultsPath)"))
                [IO.File]::ReadAllText($metaPath) | Should BeExactly $older
            } finally { [IO.File]::WriteAllText($metaPath, $saved) }
            Import-ScanResults
            [bool]$script:Scanned | Should Be $true
            $script:ResultsNote | Should BeNullOrEmpty
            $script:Html | Should Match ([regex]::Escape('if (state.ResultsNote && !resultsNoteShown)'))
            # Step 1 progress: a scan stopped while finding files, its saved state made to look older.
            try {
                Start-ScanJob @("$protectDrive\") $false
                Invoke-EnumerateStep; Invoke-EnumerateStep
                Stop-ScanJob
                $statePath = Join-Path $script:ScanStatePath 'meta.json'
                (ConvertFrom-Json ([IO.File]::ReadAllText($statePath))).Version | Should Be 2
                [bool](Get-UnfinishedScan).OlderVersion | Should Be $false
                foreach ($path in @($statePath, (Join-Path $script:ScanStatePath 'summary.json'))) {
                    $json = ConvertFrom-Json ([IO.File]::ReadAllText($path)); $json.Version = 1
                    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $json -Depth 8 -Compress))
                }
                [bool](Get-UnfinishedScan).OlderVersion | Should Be $true
                Start-ScanJob @("$protectDrive\") $true
                $script:Job.Phase | Should Be 'enumerate'
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("Saved step 1 progress was saved by an older version of the organizer, so step 1 starts again: $($script:ScanStatePath)"))
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                [bool]$script:Scanned | Should Be $true
            } finally { if (Test-ScanRunning) { Stop-ScanJob } }
            $script:Html | Should Match 'saved by an older version of the organizer, so continuing starts again'
        }
    }

    Describe 'Windows installations on any drive (step 13)' {
        $sorted = "$protectDrive\Sorted"
        It 'knows the root of a Windows installation by its Windows\System32\config, on any drive and inside a folder' {
            Test-InstallRoot "$windowsDrive\" | Should Be $true
            Test-InstallRoot "$protectDrive\Old PC" | Should Be $true
            Test-InstallRoot "$protectDrive\" | Should Be $false
            Test-InstallRoot "$protectDrive\Plain" | Should Be $false
            Get-InstallRootOf "$windowsDrive\Users\Ann\Desktop" | Should Be "$windowsDrive\"
            Get-InstallRootOf "$protectDrive\Old PC\Users\Ann" | Should Be "$protectDrive\Old PC"
            Get-InstallRootOf "$protectDrive\Plain\Windows" | Should BeNullOrEmpty
            # The running Windows is known by its own folder; nothing else on its drive is read for this.
            Test-Path -LiteralPath $env:SystemRoot | Should Be $true
            Test-InstallRoot ([IO.Path]::GetDirectoryName($env:SystemRoot)) | Should Be $true
        }
        It 'lets any drive be chosen, and refuses what belongs to Windows, as a scan folder or a destination' {
            Resolve-SafeScanRoot "$windowsDrive\" @() | Should Be "$windowsDrive\"
            Resolve-SafeScanRoot "$windowsDrive\Users\Ann\Desktop" @() | Should Be "$windowsDrive\Users\Ann\Desktop"
            Resolve-SafeScanRoot "$protectDrive\Plain\Windows" @() | Should Be "$protectDrive\Plain\Windows"
            $refused = [ordered]@{
                "$windowsDrive\Windows" = 'Part of the Windows installation (not scanned)'
                "$windowsDrive\Windows\System32" = 'Part of the Windows installation (not scanned)'
                "$windowsDrive\Program Files" = 'Part of the Windows installation (not scanned)'
                "$windowsDrive\ProgramData" = 'Part of the Windows installation (not scanned)'
                "$windowsDrive\Users\Default" = 'Template of new Windows user profiles (not scanned)'
                "$windowsDrive\Users\Ann\AppData" = 'Protected Windows folder'
                "$protectDrive\Program Files" = 'Program folder at the top of a drive (not scanned)'
                "$protectDrive\Old PC\Windows" = 'Part of the Windows installation (not scanned)'
            }
            foreach ($path in @($refused.Keys)) { "$path : $(Get-ErrorText { Resolve-SafeScanRoot $path @() })" | Should Be "$path : This folder is never scanned. $($refused[$path])" }
            # The page is told which chosen folders hold Windows.
            $body = ConvertTo-Json -Compress -InputObject ([pscustomobject]@{ purpose = 'scan'; paths = @("$windowsDrive\", "$windowsDrive\Users\Ann\Desktop", "$protectDrive\Old PC", "$windowsDrive\Windows") })
            $results = @(((Get-ApiResponse '/api/validate' 'POST' $body).Body | ConvertFrom-Json).Results)
            (@($results | ForEach-Object { [string]$_.HoldsWindows }) -join ',') | Should Be 'True,False,True,False'
            $results[3].Error | Should Match '^This folder is never scanned\. '
            # Destinations: the root of any Windows installation, and every protected name, as before.
            (Get-ErrorText { Resolve-SafeDestination "$windowsDrive\" @() }) | Should Be "The root of a Windows installation cannot be used as a destination: $windowsDrive\"
            (Get-ErrorText { Resolve-SafeDestination "$protectDrive\Old PC" @() }) | Should Be "The root of a Windows installation cannot be used as a destination: $protectDrive\Old PC"
            (Get-ErrorText { Resolve-SafeDestination "$protectDrive\Plain\Windows" @() }) | Should Be 'Protected Windows folders cannot be used.'
            (Get-ErrorText { Resolve-SafeDestination "$protectDrive\Program Files" @() }) | Should Be 'Protected Windows folders cannot be used.'
            (Get-ErrorText { Resolve-SafeDestination "$windowsDrive\ProgramData" @() }) | Should Be 'This folder cannot be used as a destination. Part of the Windows installation (not scanned)'
            Resolve-SafeDestination "$windowsDrive\Users\Ann\Desktop" @() | Should Be "$windowsDrive\Users\Ann\Desktop"
        }
        It 'does not offer what belongs to Windows in the folder browser, and marks a drive that holds Windows' {
            $browse = Get-BrowseState "$windowsDrive\"
            (@($browse.Folders | ForEach-Object { $_.Name }) -join ',') | Should Be 'Data,Users'
            [bool]@($browse.Drives | Where-Object { $_.Root -eq "$windowsDrive\" })[0].HoldsWindows | Should Be $true
            [bool]@($browse.Drives | Where-Object { $_.Root -eq "$protectDrive\" })[0].HoldsWindows | Should Be $false
            (@((Get-BrowseState "$windowsDrive\Users").Folders | ForEach-Object { $_.Name }) -join ',') | Should Be 'Ann,Public'
            (@((Get-BrowseState "$windowsDrive\Users\Ann").Folders | ForEach-Object { $_.Name }) -join ',') | Should Be 'Desktop,Downloads'
            (@((Get-BrowseState "$protectDrive\").Folders | ForEach-Object { $_.Name }) -join ',') | Should Be 'Git project,Has AppData,Has SVI,Has Trash,Loose,Old PC,Plain,Sorted,Unity proj'
            (Get-ErrorText { Get-BrowseState "$windowsDrive\Windows" }) | Should Be 'Protected Windows folders cannot be browsed.'
        }
        It 'scans a whole Windows drive: its own parts are left out, the rest is searched for duplicates, and nothing right in it moves' {
            # Downloads is chosen as well: it stays a chosen folder of its own, and is sorted.
            Invoke-TestScan @("$windowsDrive\", "$windowsDrive\Users\Ann\Downloads")
            (@($script:ScanRoots) -join ',') | Should Be "$windowsDrive\,$windowsDrive\Users\Ann\Downloads"
            (@($script:InstallRoots) -join ',') | Should Be "$windowsDrive\"
            (@($script:Files | ForEach-Object { $_.Path.Substring(3) } | Sort-Object) -join ',') | Should Be 'Data\notes.txt,stray.jpg,Users\Ann\Desktop\photo.jpg,Users\Ann\Downloads\setup.exe,Users\Ann\Downloads\Trip\t1.jpg,Users\Public\Documents\p.txt'
            $skipped = @{}
            foreach ($entry in $script:Skipped) { $skipped[$entry.Name] = $entry.Reason }
            foreach ($name in 'Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Recovery', 'pagefile.sys') { "$name : $($skipped[$name])" | Should Be "$name : Part of the Windows installation (not scanned)" }
            $tops = @{}
            foreach ($top in $script:Tops) { $tops[$top.Path] = $top }
            $stay = 'Right in a Windows installation: searched for duplicates, never moved (choose the folder itself to sort it)'
            $tops["$windowsDrive\stray.jpg"].UnsafeReason | Should Be $stay
            $tops["$windowsDrive\Data"].UnsafeReason | Should Be $stay
            $tops["$windowsDrive\Users"].UnsafeReason | Should Be 'Windows user folders: searched for duplicates, never moved'
            @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$windowsDrive\stray.jpg" -or $_.Path -eq "$windowsDrive\Users\Ann\Desktop\photo.jpg" }).Count -eq 2 }).Count | Should Be 1
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $sorted; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            $state = Get-OrganizerState
            foreach ($name in 'stray.jpg', 'Data') { $item = @($state.Items | Where-Object { $_.Name -eq $name })[0]; "$($item.Status): $($item.Reason)" | Should Be "blocked: $stay" }
            (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'setup.exe,Trip'
            Test-Path -LiteralPath "$windowsDrive\Users\Ann\Downloads\setup.exe" | Should Be $true
        }
        It 'never moves a user profile of any Windows as a whole; its items can be sorted one by one' {
            $ann = "$windowsDrive\Users\Ann"
            Invoke-TestScan @($ann)
            $reason = "A Windows user profile (it holds the registry files of the Windows in $windowsDrive\): never moved as a whole; its items can be sorted one by one"
            $root = @((Get-OrganizerState).Roots)[0]
            "$($root.Role) $($root.CanSwitch)" | Should Be 'group True'
            $root.GroupBlocked | Should Be $reason
            $group = @((Get-OrganizerState).Items | Where-Object { $_.Kind -eq 'group' })[0]
            "$($group.Status): $($group.Reason)" | Should Be "blocked: $reason"
            foreach ($name in 'NTUSER.DAT', 'ntuser.dat.LOG1') { "$name : $(@($script:Skipped | Where-Object { $_.Name -eq $name })[0].Reason)" | Should Be "$name : Registry file of a Windows user profile (not scanned)" }
            (@($script:Files | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'photo.jpg,setup.exe,t1.jpg'
            Set-OrganizerPlan ([pscustomobject]@{ roles = @([pscustomobject]@{ path = $ann; role = 'container' }) })
            $items = @((Get-OrganizerState).Items | Where-Object { $_.Location -eq $ann })
            (@($items | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'Desktop,Downloads'
            @($items | Where-Object { $_.Status -eq 'blocked' }).Count | Should Be 0
        }
        It 'reads the retired AllowWholeSystemDrive with one note, asks nothing, and leaves the file as it is' {
            $json = "{`n  `"AllowWholeSystemDrive`": true,`n  `"CheckpointMinutes`": 3`n}"
            $result = Invoke-SettingsCase $json "'ACK ' + [bool]`$script:SettingsAcknowledged"
            $result.ExitCode | Should Be 0
            $result.Output | Should Match ([regex]::Escape('Note: the setting AllowWholeSystemDrive is no longer used and is ignored.'))
            $result.Output | Should Not Match 'Unknown setting'
            $result.Output | Should Match 'ACK True'
            [IO.File]::ReadAllText((Join-Path $result.Folder 'Organize-Files.settings.json')) | Should BeExactly $json
            # Read again when a scan starts: the note goes to the log too, and the scan starts.
            $before = [IO.File]::ReadAllText($script:SettingsPath)
            try {
                [IO.File]::WriteAllText($script:SettingsPath, $json, (New-Object System.Text.UTF8Encoding($false)))
                Invoke-TestScan @("$protectDrive\Plain")
                [bool]$script:Scanned | Should Be $true
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape('Note: the setting AllowWholeSystemDrive is no longer used and is ignored.'))
                [IO.File]::ReadAllText($script:SettingsPath) | Should BeExactly $json
            } finally { [IO.File]::WriteAllText($script:SettingsPath, $before, (New-Object System.Text.UTF8Encoding($false))) }
        }
        It 'keeps Windows out when ProtectedFolderNames leaves its names out' {
            $probe = @(
                "'SKIP ' + (Get-SystemPathReason '$windowsDrive\Windows' `$true)"
                "'NAMES ' + (Test-ProtectedFolderName 'Windows') + ' ' + (Test-ProtectedFolderName 'Program Files') + ' ' + (Test-ProtectedFolderName 'AppData')"
                "'VAULT ' + (Get-ScanSkip 'Q:\x' 'My vault' `$true `$script:PlainSkipContext)"
                "'LOCK ' + (Get-LockReason '$protectDrive\Plain\Windows\notes.txt' `$false)"
            ) -join "`n"
            $result = Invoke-SettingsCase '{"ProtectedFolderNames": ["My vault"]}' $probe
            $result.ExitCode | Should Be 0
            $result.Output | Should Match 'SKIP Part of the Windows installation \(not scanned\)'
            $result.Output | Should Match 'NAMES True True True'
            $result.Output | Should Match 'VAULT Protected Windows folder'
            $result.Output | Should Match "LOCK inside a folder named 'Windows', a protected Windows name: never removed"
        }
    }

    Describe 'Moving to another drive: copied, checked, and only then the original removed (step 9)' {
        # An item to move: a big file read in several pieces, an empty file, a read-only hidden file with old times, a
        # dot folder and Thumbs.db (the scan skips them, they move too), and an empty folder.
        $newItem = {
            param([string]$Name)
            $root = "$moveSrc\$Name"
            New-TreeFile $root 'a.jpg' 2001 300000; New-TreeFile $root 'empty.txt' 2002 0; New-TreeFile $root 'docs\b.docx' 2003 5000
            New-TreeFile $root 'docs\deep\c.txt' 2004 100; New-TreeFile $root '.git\objects\x' 2005 1000; New-TreeFile $root 'Thumbs.db' 2006 100
            [void][IO.Directory]::CreateDirectory("$root\Empty folder")
            $old = [DateTime]::new(2015, 6, 1, 12, 0, 0, [DateTimeKind]::Utc)
            [IO.File]::SetCreationTimeUtc("$root\docs\deep\c.txt", $old); [IO.File]::SetLastWriteTimeUtc("$root\docs\deep\c.txt", $old.AddDays(3))
            [IO.File]::SetAttributes("$root\docs\deep\c.txt", [IO.FileAttributes]'ReadOnly, Hidden')
            [IO.Directory]::SetLastWriteTimeUtc("$root\docs\deep", $old.AddDays(5))
            return $root
        }
        # Everything below a folder: names, sizes, SHA-256, times and attributes, in one text to compare. Times are read
        # from each item itself (a folder's time in the listing of its parent can be a moment behind).
        $print = {
            param([string]$Root)
            (@(Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName | ForEach-Object {
                        $_.Refresh()
                        $rel = $_.FullName.Substring($Root.Length)
                        if ($_.PSIsContainer) { "D $rel $($_.LastWriteTimeUtc.Ticks) $([int]$_.Attributes -band 7)" }
                        else { "F $rel $($_.Length) $(Get-WholeFileHash $_.FullName) $($_.CreationTimeUtc.Ticks) $($_.LastWriteTimeUtc.Ticks) $([int]$_.Attributes -band 7)" }
                    }) -join "`n")
        }
        # Runs a move to another drive to its end, one smallest piece at a time; the number of pieces it took.
        $runCopy = {
            param($Copy)
            $slices = 0
            while (-not $Copy.Outcome -and -not $Copy.Wait -and $slices -lt 5000) { Invoke-CopyMove $Copy ([Diagnostics.Stopwatch]::StartNew()) 0; $slices++ }
            return $slices
        }
        # Runs a move to another drive until Done says so (given the move); one that ends, pauses or stops short of it
        # fails the test at once rather than running on.
        $runUntil = {
            param($Copy, [scriptblock]$Done)
            $slices = 0
            while (-not (& $Done $Copy) -and -not $Copy.Outcome -and -not $Copy.Wait -and $slices -lt 5000) { Invoke-CopyMove $Copy ([Diagnostics.Stopwatch]::StartNew()) 0; $slices++ }
            if (-not (& $Done $Copy)) { throw "The move stopped short, at stage $($Copy.Stage): $($Copy.Outcome) $($Copy.Reason)" }
        }
        $leftovers = { @(Get-ChildItem -LiteralPath "$moveDst\" -Force -Filter '.organizer-moving-*').Count }
        $script:CopyChunkBytes = 64KB

        It 'counts two drive letters as two drives, and two folders of one drive as one' {
            Test-SameVolume "$moveSrc\" "$moveDst\" | Should Be $false
            Test-SameVolume "$moveSrc\" "$moveSrc\" | Should Be $true
            Test-SameVolume $copyRoot $runRoot | Should Be $true
        }
        It 'copies a folder in pieces, checks every file, and only then moves the original out of the way' {
            $source = & $newItem 'Album'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Album" (Get-FolderSize $source) 'T1'
            $stages = New-Object 'System.Collections.Generic.List[string]'
            $journal = $false
            while (-not $copy.Outcome) {
                Invoke-CopyMove $copy ([Diagnostics.Stopwatch]::StartNew()) 0
                if ($stages.Count -eq 0 -or $stages[$stages.Count - 1] -ne $copy.Stage) { [void]$stages.Add($copy.Stage) }
                if ($copy.Stage -eq 'copy' -and [IO.File]::Exists($script:MoveJournalPath)) { $journal = $true }
                # The original stays whole until the copy is in place and checked.
                if (-not $copy.Placed) { Test-Path -LiteralPath "$source\a.jpg" | Should Be $true }
            }
            ($stages -join ',') | Should Be 'list,space,copy,recheck,place,remove'
            "$($copy.Outcome) $($copy.Reason)" | Should Be 'moved '
            $journal | Should Be $true
            [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            # The copy has every file with its content, times and attributes; the original is whole in _to_delete.
            (& $print "$moveDst\Album") | Should Be $before
            $copy.Parked | Should Be "$moveSrc\_to_delete\T1\Album"
            (& $print $copy.Parked) | Should Be $before
            Test-Path -LiteralPath $source | Should Be $false
            $copy.Undo | Should Be "move '$moveDst\Album' back to '$source' (the original is also in $moveSrc\_to_delete\T1\Album)"
            & $leftovers | Should Be 0
        }
        It 'never touches the original of a copy that is stopped midway, and moves what was copied out of the way' {
            $source = & $newItem 'Stopped'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Stopped" (Get-FolderSize $source) 'T2'
            & $runUntil $copy { param($c) $c.Part -and $c.Part.Phase -eq 'write' -and $c.Part.Pos -gt 0 }
            Stop-CopyMove $copy 'you stopped moving'
            "$($copy.Outcome) $($copy.Reason)" | Should Be 'failed you stopped moving'
            (& $print $source) | Should Be $before
            Test-Path -LiteralPath "$moveDst\Stopped" | Should Be $false
            & $leftovers | Should Be 0
            $parked = "$moveDst\_to_delete\T2\$(Split-Path -Leaf $copy.Temp)"
            Test-Path -LiteralPath "$parked\a.jpg" | Should Be $true
            $copy.Leftover | Should Be "What was copied of it was moved to _to_delete: $($copy.Temp) -> $parked"
            [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
        }
        It 'leaves a folder alone when a file in it is in use, and says which file' {
            $source = & $newItem 'Locked'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Locked" (Get-FolderSize $source) 'T3'
            $lock = [IO.File]::Open("$source\docs\b.docx", 'Open', 'ReadWrite', 'None')
            try { [void](& $runCopy $copy) } finally { $lock.Dispose() }
            "$($copy.Outcome) $($copy.Reason)" | Should Be "failed file is in use: $source\docs\b.docx"
            (& $print $source) | Should Be $before
            Test-Path -LiteralPath "$moveDst\Locked" | Should Be $false
            & $leftovers | Should Be 0
        }
        It 'leaves a folder alone when a file in it changes after it was copied' {
            $source = & $newItem 'Changed'
            $copy = New-CopyMove $source $true "$moveDst\Changed" (Get-FolderSize $source) 'T4'
            & $runUntil $copy { param($c) $c.Stage -eq 'recheck' }
            $bytes = New-Object byte[] 300000; (New-Object Random 9).NextBytes($bytes); [IO.File]::WriteAllBytes("$source\a.jpg", $bytes)
            $after = & $print $source
            [void](& $runCopy $copy)
            "$($copy.Outcome) $($copy.Reason)" | Should Be "failed changed while it was copied: $source\a.jpg"
            (& $print $source) | Should Be $after
            Test-Path -LiteralPath "$moveDst\Changed" | Should Be $false
            & $leftovers | Should Be 0
        }
        It 'pauses when the destination drive is full, cuts off what it wrote of that file, and goes on after the pause' {
            $source = & $newItem 'Full'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Full" (Get-FolderSize $source) 'T5'
            & $runUntil $copy { param($c) $c.Part -and $c.Part.Phase -eq 'write' -and $c.Part.Pos -gt 0 }
            $partial = (Get-CopyPaths $copy $copy.List.Files[$copy.Index])[1]
            function Write-CopyChunk { throw (New-Object IO.IOException('There is not enough space on the disk.', -2147024784)) }
            [void](& $runCopy $copy)
            Remove-Item Function:\Write-CopyChunk
            $copy.Outcome | Should Be $null
            "$($copy.Stage) $($copy.Wait.ByUser) $($copy.Wait.Drive) $($copy.Wait.Path)" | Should Be "space False $moveDst\ $source"
            (Get-Item -LiteralPath $partial).Length | Should Be 0
            $copy.Wait = $null
            [void](& $runCopy $copy)
            $copy.Outcome | Should Be 'moved'
            (& $print "$moveDst\Full") | Should Be $before
            (& $print $copy.Parked) | Should Be $before
        }
        It 'copies a folder that only has the name Windows, and refuses one that holds a Windows installation' {
            New-TreeFile "$moveSrc\Unity" 'Library\Editor\Windows\Win.cs' 2301; New-TreeFile "$moveSrc\Unity" 'Assets\Main.cs' 2302
            New-TreeFile "$moveSrc\Old PC" 'Windows\System32\config\SYSTEM' 2303; New-TreeFile "$moveSrc\Old PC" 'Stuff\doc.txt' 2304
            $unity = New-CopyMove "$moveSrc\Unity" $true "$moveDst\Unity" (Get-FolderSize "$moveSrc\Unity") 'T6'
            [void](& $runCopy $unity)
            $unity.Outcome | Should Be 'moved'
            Test-Path -LiteralPath "$moveDst\Unity\Library\Editor\Windows\Win.cs" | Should Be $true
            $before = & $print "$moveSrc\Old PC"
            $old = New-CopyMove "$moveSrc\Old PC" $true "$moveDst\Old PC" (Get-FolderSize "$moveSrc\Old PC") 'T6'
            [void](& $runCopy $old)
            "$($old.Outcome) $($old.Reason)" | Should Be "failed Contains a protected Windows folder: $moveSrc\Old PC\Windows"
            $old.Leftover | Should Be $null
            (& $print "$moveSrc\Old PC") | Should Be $before
            Test-Path -LiteralPath "$moveDst\Old PC" | Should Be $false
        }
        It 'keeps the original when neither the Recycle Bin nor _to_delete can take it, and says where both are' {
            $source = & $newItem 'Kept'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Kept" (Get-FolderSize $source) 'T7'
            $Settings.UseToDeleteFolder = $false
            try { [void](& $runCopy $copy) } finally { $Settings.UseToDeleteFolder = $true }
            $copy.Outcome | Should Be 'copied'
            $copy.Reason | Should Match '^the original could not be removed: .+, so it could not go to the Recycle Bin$'
            (& $print $source) | Should Be $before
            (& $print "$moveDst\Kept") | Should Be $before
        }
        It 'tells at the next start what a move that was cut off left where' {
            $source = & $newItem 'Cut'
            $before = & $print $source
            [void][IO.Directory]::CreateDirectory("$moveDst\Cut here")
            $copy = New-CopyMove $source $true "$moveDst\Cut here\Cut" (Get-FolderSize $source) 'T8'
            & $runUntil $copy { param($c) $c.Part -and $c.Part.Pos -gt 0 }
            # As when the window is closed now: the files are closed, and nothing else happens.
            Close-CopyPart $copy $false
            [IO.File]::Exists($script:MoveJournalPath) | Should Be $true
            $script:MoveNote = $null; $script:MoveNoteScanId = $null
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off while copying. The original was not touched. What was copied is in a folder whose name starts with a dot; you can delete it. The original, then what was copied: $source | $($copy.Temp)"
            (Get-OrganizerState).MoveNote | Should Be $script:MoveNote
            # The note carries the ScanId of the results shown now, so the page leaves out DRY RUN on those only.
            $script:MoveNoteScanId -is [int] | Should Be $true
            "$($script:MoveNoteScanId) $((Get-OrganizerState).MoveNoteScanId)" | Should Be "$($script:ScanId) $($script:ScanId)"
            [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("Interrupted move found (started $($copy.Started)). A move to another drive was cut off while copying."))
            (& $print $source) | Should Be $before
            # The original is no longer where it was (the organizer did not touch it): what was copied may be all that is
            # left of it, so deleting it is not offered.
            [IO.Directory]::Move($source, "$source (moved)")
            try {
                [void](Write-MoveJournal @{ Source = $source; Target = $copy.Target; Temp = $copy.Temp; Started = 'then' } 'copying')
                Read-InterruptedMove
                $script:MoveNote | Should Be "A move to another drive was cut off while copying. The original is no longer where it was (the organizer did not touch it). What was copied is under a name that starts with a dot and may not be whole: check it, and keep what you need, before you delete it. Where the original was, then what was copied: $source | $($copy.Temp)"
            } finally { [IO.Directory]::Move("$source (moved)", $source) }
            # Cut off after the copy was in place: both are there.
            $placedCopy = "$moveDst\Cut here\Cut"
            [IO.Directory]::Move($copy.Temp, $placedCopy)
            $placed = @{ Source = $source; Target = $placedCopy; Temp = $copy.Temp; Started = 'then' }
            Write-MoveJournal $placed 'placed'
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The original was not removed and is still where it was. Check both and remove one yourself. The copy, then the original: $placedCopy | $source"
            # Only what is still there is named: an original removed meanwhile (to the Recycle Bin, or _to_delete), a copy
            # gone, or both.
            $away = "$source (away)"
            [IO.Directory]::Move($source, $away)
            Write-MoveJournal $placed 'placed'
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The original is no longer where it was: it may be in the Recycle Bin, or in _to_delete on its drive. The copy: $placedCopy"
            [IO.Directory]::Move($placedCopy, "$placedCopy (away)")
            Write-MoveJournal $placed 'placed'
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. Neither the copy nor the original is where it was any more: the original may be in the Recycle Bin, or in _to_delete on its drive. Where the copy and the original were: $placedCopy | $source"
            [IO.Directory]::Move($away, $source)
            Write-MoveJournal $placed 'placed'
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The copy is no longer where it was put. The original was not removed and is still where it was: $source"
            (& $print $source) | Should Be $before
            $script:MoveNote = $null; $script:MoveNoteScanId = $null
        }
        It 'names where the checked copy goes before it gets that name, so a start after a stop in between says where the copy is' {
            $source = & $newItem 'Placing'
            $copy = New-CopyMove $source $true "$moveDst\Placing" (Get-FolderSize $source) 'T9'
            # What each write of the record says, and what is where as it is written (the real write follows).
            $realWrite = ${function:Write-MoveJournal}
            $written = New-Object 'System.Collections.Generic.List[string]'
            $ids = New-Object 'System.Collections.Generic.List[string]'
            function Write-MoveJournal {
                param($Copy, [string]$Stage)
                [void]$written.Add($(if ($Copy) { "$Stage|$($Copy.Target)|$(Test-Path -LiteralPath $Copy.Temp)|$(Test-Path -LiteralPath $Copy.Target)" } else { 'end' }))
                $done = & $realWrite $Copy $Stage
                # The copy's file ID as the copy holds it, as the copy under its dot name has it, and as the record says it.
                if ($Stage -eq 'placing') { [void]$ids.Add("$($Copy.TempId)|$((Get-PhysicalId $Copy.Temp).Id)|$((ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).TempId)") }
                $done
            }
            $fatWritten = $null
            try {
                & $runUntil $copy { param($c) $c.Stage -eq 'place' }
                # The name was taken meanwhile: the copy gets a new one, and the record names that one before.
                [void][IO.Directory]::CreateDirectory("$moveDst\Placing")
                [void](& $runCopy $copy)
                # On a drive where the rename changes the copy's file ID (FAT, exFAT; a stand-in here), the record's ID no
                # longer finds the copy, so 'placed' is written too.
                $fatSource = & $newItem 'Placing on FAT'
                $fat = New-CopyMove $fatSource $true "$moveDst\Placing on FAT" (Get-FolderSize $fatSource) 'T9F'
                function Test-ItemId { return $false }
                try {
                    $from = $written.Count
                    [void](& $runCopy $fat)
                    $fatWritten = @($written | Select-Object -Skip ($from + 1)) -join "`n"
                } finally { Remove-Item Function:\Test-ItemId }
            } finally { Remove-Item Function:\Write-MoveJournal }
            $copy.Outcome | Should Be 'moved'
            $copy.Target | Should Not Be "$moveDst\Placing"
            # Here (NTFS) the rename keeps the copy's file ID, which the record has: a start reads 'placing' as placed, so
            # 'placed' is not written, a record write fewer.
            @($written[1..2]) -join "`n" | Should Be (@("placing|$($copy.Target)|True|False", 'end') -join "`n")
            $fat.Outcome | Should Be 'moved'
            $fatWritten | Should Be (@("placing|$($fat.Target)|True|False", "placed|$($fat.Target)|False|True", 'end') -join "`n")
            $written[0] | Should Match '^copying\|'
            $ids.Count | Should Be 2
            $id = $ids[0].Split('|')
            $id[0] | Should Not BeNullOrEmpty
            "$($id[1]) $($id[2])" | Should Be "$($id[0]) $($id[0])"
            # A start after a stop in between: the copy under its name with a dot, under its new name, or in neither place.
            $original = & $newItem 'Placing again'
            $temp = "$moveDst\.organizer-moving-T9-Placing again"; $named = "$moveDst\Placing again (2)"; $away = "$original (away)"
            $placing = 'A move to another drive was cut off just as its copy, complete and checked, got its name. '
            try {
                [void][IO.Directory]::CreateDirectory($temp)
                $record = @{ Source = $original; Target = $named; Temp = $temp; Started = 'then'; TempId = (Get-PhysicalId $temp).Id }
                [void](Write-MoveJournal $record 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "$($placing)The original was not touched. The copy is under a name that starts with a dot: rename it yourself, or delete it. The original, then the copy: $original | $temp"
                # The original is no longer there (the organizer did not touch it): the copy may be the only one, so
                # deleting it is not offered.
                [IO.Directory]::Move($original, $away)
                [void](Write-MoveJournal $record 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "$($placing)The original is no longer where it was (the organizer did not touch it), so this copy may be the only one: keep it, and give it its name yourself. The copy, then the name to give it: $temp | $named"
                $script:MoveNote | Should Not Match 'delete'
                [IO.Directory]::Move($away, $original)
                # The copy got its name: what has the name has the copy's file ID.
                [IO.Directory]::Move($temp, $named)
                [void](Write-MoveJournal $record 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The original was not removed and is still where it was. Check both and remove one yourself. The copy, then the original: $named | $original"
                # Another item has the name (another file ID), or the record has no ID (from before it was written): that
                # item is not taken for the copy.
                [IO.Directory]::Delete($named); [void][IO.Directory]::CreateDirectory($named)
                foreach ($recorded in $record.TempId, '') {
                    [void](Write-MoveJournal @{ Source = $original; Target = $named; Temp = $temp; Started = 'then'; TempId = $recorded } 'placing')
                    Read-InterruptedMove
                    $script:MoveNote | Should Be "$($placing)The original was not touched. The copy is not where it was put, and what has its name now is not known to be the copy: check it before you remove anything. That name, then the original: $named | $original"
                }
                # The same with the original gone: removed by the organizer once the copy had its name, while the record
                # could not say 'placed', and the copy's file ID changed by the rename (FAT, exFAT). The original is not
                # called untouched.
                [IO.Directory]::Move($original, $away)
                [void](Write-MoveJournal @{ Source = $original; Target = $named; Temp = $temp; Started = 'then'; TempId = 'another' } 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "$($placing)The original is no longer where it was: it may be in the Recycle Bin, or in _to_delete on its drive. What has the copy's name now is not known to be the copy (on some drives, FAT or exFAT, the organizer cannot tell it after a rename): check it before you remove anything. That name, then where the original was: $named | $original"
                [IO.Directory]::Delete($named)
                [void](Write-MoveJournal $record 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "$($placing)Neither the copy nor the original is where it was any more: the original may be in the Recycle Bin, or in _to_delete on its drive. Where the copy and the original were: $named | $original"
                [IO.Directory]::Move($away, $original)
                [void](Write-MoveJournal $record 'placing')
                Read-InterruptedMove
                $script:MoveNote | Should Be "$($placing)The original was not touched. The copy is not where it was put. The original: $original"
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            } finally {
                # Nothing of this case is left in the destination for the checks of the cases after it.
                foreach ($left in $temp, $named) { if ([IO.Directory]::Exists($left)) { Remove-Item -LiteralPath $left -Recurse -Force } }
                if ([IO.Directory]::Exists($away) -and -not [IO.Directory]::Exists($original)) { [IO.Directory]::Move($away, $original) }
                if ([IO.File]::Exists($script:MoveJournalPath)) { [IO.File]::Delete($script:MoveJournalPath) }
                $script:MoveNote = $null; $script:MoveNoteScanId = $null
            }
        }
        It 'writes the checked copy''s new name onto the disk itself before the original goes: its folder, or the copy where the folder is refused; when both are refused the move goes on, and the log says so once per run' {
            $flLogged = $script:CopyNameFlushLogged
            # The log since a length of it; there is none yet when this It runs alone.
            $flLength = { if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
            $flSaid = { param([int]$From) if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Substring($From) } else { '' } }
            $flFolder = [IO.Path]::GetDirectoryName("$moveDst\Flushed")
            $flushes = New-Object 'System.Collections.Generic.List[string]'
            $flFolderCode = 0; $flItemCode = 0; $flThrow = $false; $flCopy = $null; $made = @()
            # Each flush (a stand-in, whose answer each case sets): the path, and what is where just then (the copy under
            # its dot name, under its new name, the original) and what the record says.
            function Invoke-PhysicalFlush {
                param([string]$Path)
                [void]$flushes.Add("$Path|$(Test-Path -LiteralPath $flCopy.Temp)|$(Test-Path -LiteralPath $flCopy.Target)|$(Test-Path -LiteralPath $flCopy.Source)|$((ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).Stage)")
                if ($flThrow) { throw 'no handle' }
                if ($Path -eq $flFolder) { return $flFolderCode }
                return $flItemCode
            }
            $flMove = {
                param([string]$Name, [string]$Id)
                $source = & $newItem $Name
                New-CopyMove $source $true "$moveDst\$Name" (Get-FolderSize $source) $Id
            }
            try {
                $script:CopyNameFlushLogged = $false
                # Its folder takes it: once, with the copy under its new name, the original still where it was, and the
                # record naming that name (here, NTFS, 'placing': a start reads it as placed by the copy's file ID).
                $flCopy = & $flMove 'Flushed' 'T14'; $made += $flCopy
                [void](& $runCopy $flCopy)
                "$($flCopy.Outcome) $($flCopy.Reason)" | Should Be 'moved '
                ($flushes -join "`n") | Should Be "$flFolder|False|True|True|placing"
                # On a drive where the rename changes the copy's file ID (FAT, exFAT; a stand-in here): after 'placed'.
                $flushes.Clear()
                $flCopy = & $flMove 'Flushed on FAT' 'T15'; $made += $flCopy
                function Test-ItemId { return $false }
                try { [void](& $runCopy $flCopy) } finally { Remove-Item Function:\Test-ItemId }
                $flCopy.Outcome | Should Be 'moved'
                ($flushes -join "`n") | Should Be "$flFolder|False|True|True|placed"
                # Its folder refused (some network drives refuse it): the copy itself, and the log says nothing.
                $flushes.Clear(); $flFolderCode = 5
                $from = & $flLength
                $flCopy = & $flMove 'Flushed itself' 'T16'; $made += $flCopy
                [void](& $runCopy $flCopy)
                $flCopy.Outcome | Should Be 'moved'
                ($flushes -join "`n") | Should Be (@("$flFolder|False|True|True|placing", "$($flCopy.Target)|False|True|True|placing") -join "`n")
                (& $flSaid $from) | Should Not Match 'onto the disk itself'
                # Both refused: the moves go on all the same, and the log says so once in this run, with both reasons.
                $flItemCode = 50
                $from = & $flLength
                $flCopy = & $flMove 'Flushed neither' 'T17'; $made += $flCopy; $first = $flCopy
                [void](& $runCopy $flCopy)
                $flCopy = & $flMove 'Flushed neither again' 'T18'; $made += $flCopy
                [void](& $runCopy $flCopy)
                "$($first.Outcome) $($flCopy.Outcome)" | Should Be 'moved moved'
                $said = & $flSaid $from
                [regex]::Matches($said, 'onto the disk itself').Count | Should Be 1
                $said | Should Match ([regex]::Escape('The new name of a copy moved to another drive could not be written onto the disk itself (its folder: Windows error 5, ') + '.+' + [regex]::Escape('; the copy: Windows error 50, ') + '.+' + [regex]::Escape("), so a power cut just after such a move may leave the copy under the name it was copied to; moves go on. This is logged once per run: $($first.Target)"))
                # A flush that throws counts as refused: the move is never stopped for it.
                $flThrow = $true
                $flCopy = & $flMove 'Flushed with a throw' 'T19'; $made += $flCopy
                [void](& $runCopy $flCopy)
                "$($flCopy.Outcome) $($flCopy.Reason)" | Should Be 'moved '
            } finally {
                Remove-Item Function:\Invoke-PhysicalFlush
                $script:CopyNameFlushLogged = $flLogged
                foreach ($done in $made) { foreach ($left in $done.Target, $done.Parked) { if ($left -and [IO.Directory]::Exists($left)) { Remove-Item -LiteralPath $left -Recurse -Force } } }
            }
            # The flush itself: a folder and a file are written out (0); a path with nothing there gives Windows' error.
            $real = Join-Path $runRoot ('flush-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            New-TreeFile $real 'f.txt' 2701
            "$([OrganizerPhysical]::Flush($real)) $([OrganizerPhysical]::Flush("$real\f.txt")) $([OrganizerPhysical]::Flush("$real\none"))" | Should Be '0 0 2'
            # A folder that is a link (a junction, or another drive mounted there) is followed to where the rename happened,
            # not flushed as its own entry: one whose folder is gone gives Windows' error.
            $junction = "$real\link"; $there = "$real\there"
            [void][IO.Directory]::CreateDirectory($there)
            [void](& cmd.exe /c mklink /J ('"' + $junction + '"') ('"' + $there + '"'))
            try {
                [IO.Directory]::Exists($junction) | Should Be $true
                [OrganizerPhysical]::Flush($junction) | Should Be 0
                [IO.Directory]::Delete($there)
                [OrganizerPhysical]::Flush($junction) | Should Not Be 0
            } finally { if ([IO.Directory]::Exists($junction) -or [IO.File]::Exists($junction)) { [IO.Directory]::Delete($junction) } }
        }
        It 'records a checked copy that could not get its name as copying again before what was copied goes, so a start after a stop then does not take what has that name for the copy' {
            $source = & $newItem 'Taken'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Taken" (Get-FolderSize $source) 'T10'
            # Something else takes the name just as the record names it, so the copy cannot get it. The record's last
            # removal is left out, as when the organizer is stopped right before it: the record stays for the next start.
            $realWrite = ${function:Write-MoveJournal}
            $written = New-Object 'System.Collections.Generic.List[string]'
            function Write-MoveJournal {
                param($Copy, [string]$Stage)
                [void]$written.Add($(if ($Copy) { "$Stage|$(Test-Path -LiteralPath $Copy.Temp)" } else { 'end' }))
                if ($Stage -eq 'placing') { New-TreeFile $Copy.Target 'theirs.txt' 2501 }
                if ($Copy) { & $realWrite $Copy $Stage }
            }
            try {
                & $runUntil $copy { param($c) $c.Stage -eq 'place' }
                $theirs = $copy.Target
                [void](& $runCopy $copy)
            } finally { Remove-Item Function:\Write-MoveJournal }
            $copy.Outcome | Should Be 'failed'
            @($written | Select-Object -Skip 1) -join ',' | Should Be 'placing|True,copying|True,end'
            Test-Path -LiteralPath $copy.Temp | Should Be $false
            (& $print $source) | Should Be $before
            @(Get-ChildItem -LiteralPath $theirs -Force | ForEach-Object Name) -join ',' | Should Be 'theirs.txt'
            # The next start: cut off before the copy got its name; the item that has the name is not called the copy.
            $script:MoveNote = $null; $script:MoveNoteScanId = $null
            Read-InterruptedMove
            $script:MoveNote | Should Be "A move to another drive was cut off before anything was copied. The original was not touched: $source"
            [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            $script:MoveNote = $null; $script:MoveNoteScanId = $null
        }
        It 'keeps what was copied when the record cannot say copying again, since a record that cannot be written may stay, naming it under its dot name' {
            $source = & $newItem 'Held'
            $before = & $print $source
            $copy = New-CopyMove $source $true "$moveDst\Held" (Get-FolderSize $source) 'T11'
            # Something else takes the name just as the record names it, so the copy cannot get it; after that the record
            # cannot be written (a program holds it, say), though it can still be removed at the end.
            $realFile = ${function:Write-MoveJournalFile}
            function Write-MoveJournalFile {
                param($Record)
                if ($Record.Stage -eq 'copying' -and $Record.TempId) { throw 'The process cannot access the file because it is being used by another process.' }
                & $realFile $Record
                if ($Record.Stage -eq 'placing') { New-TreeFile $Record.Target 'theirs.txt' 2503 }
            }
            $from = if ([IO.File]::Exists($script:LogPath)) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 }
            try {
                & $runUntil $copy { param($c) $c.Stage -eq 'place' }
                [void](& $runCopy $copy)
            } finally { Remove-Item Function:\Write-MoveJournalFile }
            try {
                $copy.Outcome | Should Be 'failed'
                $copy.Leftover | Should Be "What was copied of it stays, as the record of the move could not be written; delete it yourself: $($copy.Temp)"
                (& $print $copy.Temp) | Should Be $before
                (& $print $source) | Should Be $before
                @(Get-ChildItem -LiteralPath $copy.Target -Force | ForEach-Object Name) -join ',' | Should Be 'theirs.txt'
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match 'The record of the move under way could not be written: The process cannot access the file'
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            } finally {
                foreach ($left in $copy.Temp, $copy.Target) { if ([IO.Directory]::Exists($left)) { Remove-Item -LiteralPath $left -Recurse -Force } }
            }
        }
        It 'copies nothing, and gives the checked copy no name, while the record of the move cannot be written; the original stays' {
            # A program holds the record (a backup or a virus scanner, say) for one stage of the move: the move stops there.
            $realFile = ${function:Write-MoveJournalFile}
            $refuse = $null
            function Write-MoveJournalFile {
                param($Record)
                if ($Record.Stage -eq $refuse) { throw 'The process cannot access the file because it is being used by another process.' }
                & $realFile $Record
            }
            try {
                foreach ($case in @(@{ Stage = 'copying'; Name = 'Unrecorded'; Id = 'T12'; Why = 'the record of the move could not be written, so nothing was copied' },
                        @{ Stage = 'placing'; Name = 'Unnamed'; Id = 'T13'; Why = 'the record of the move could not be written, so the checked copy did not get its name' })) {
                    $source = & $newItem $case.Name
                    $before = & $print $source
                    $copy = New-CopyMove $source $true "$moveDst\$($case.Name)" (Get-FolderSize $source) $case.Id
                    $refuse = $case.Stage
                    try { [void](& $runCopy $copy) } finally { $refuse = $null }
                    "$($case.Stage): $($copy.Outcome) $($copy.Reason)" | Should Be "$($case.Stage): failed $($case.Why)"
                    (& $print $source) | Should Be $before
                    Test-Path -LiteralPath $copy.Target | Should Be $false
                    # The record of the move goes with it; what was copied goes as after any stop before the copy's name.
                    Test-Path -LiteralPath $copy.Temp | Should Be $false
                    [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                }
            } finally {
                Remove-Item Function:\Write-MoveJournalFile
                # Nothing of this case is left in the destination, also when a check failed halfway: later cases count the
                # dot items there.
                foreach ($left in "$moveDst\Unrecorded", "$moveDst\Unnamed") { if ([IO.Directory]::Exists($left)) { Remove-Item -LiteralPath $left -Recurse -Force } }
                foreach ($filter in '.organizer-moving-T12-*', '.organizer-moving-T13-*') { Get-ChildItem -LiteralPath "$moveDst\" -Force -Filter $filter | Remove-Item -Recurse -Force }
                if ([IO.File]::Exists($script:MoveJournalPath)) { [IO.File]::Delete($script:MoveJournalPath) }
            }
        }
        It 'moves a chosen folder whole to another drive and the scan list follows it; a folder sorted item by item stays, with pause and resume on the way' {
            New-TreeFile "$moveSrc\Holder" 'Backup\docs\a.docx' 2401; New-TreeFile "$moveSrc\Holder" 'Backup\photos\p.jpg' 2402 200000; New-TreeFile "$moveSrc\Holder" 'Backup\.git\x' 2403 500
            New-TreeFile "$moveSrc\Holder" 'Unsorted\x.pdf' 2404; New-TreeFile "$moveSrc\Holder" 'Unsorted\y.jpg' 2405
            [void][IO.Directory]::CreateDirectory("$moveDst\Sorted")
            $backupBefore = & $print "$moveSrc\Holder\Backup"
            Invoke-TestScan @("$moveSrc\Holder\Backup", "$moveSrc\Holder\Unsorted")
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = "$moveDst\Sorted"; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            $review = Get-ReviewSummary
            (@($review.Moves | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'Backup,x.pdf,y.jpg'
            $review.OtherDrive | Should Be 3
            Start-ApplyJob
            $script:MoveSliceMs = 1
            try {
                $steps = 0; $paused = $false
                while ((Test-ApplyRunning) -and $steps -lt 5000) {
                    if (-not $paused -and $script:ApplyJob.Copy -and $script:ApplyJob.Copy.Part) {
                        Suspend-ApplyJob; $paused = $true
                        $status = Get-ApplyStatus
                        "$($status.Phase) $($status.Pause.ByUser) $($status.Copy.Stage)" | Should Be 'paused True copy'
                        Invoke-ApplyStep | Should Be $false
                        Resume-ApplyJob 'retry'
                    }
                    [void](Invoke-ApplyStep); $steps++
                }
            } finally { $script:MoveSliceMs = 150 }
            $paused | Should Be $true
            $job = $script:ApplyJob
            "$($job.Phase) $($job.Moved) $($job.Copied) $($job.LeftAlone)" | Should Be 'done 3 0 0'
            (& $print "$moveDst\Sorted\Backup") | Should Be $backupBefore
            Test-Path -LiteralPath "$moveSrc\Holder\Backup" | Should Be $false
            Test-Path -LiteralPath "$moveDst\Sorted\x.pdf" | Should Be $true
            Test-Path -LiteralPath "$moveSrc\Holder\Unsorted" | Should Be $true
            # The scan list follows the folder that moved whole; the folder sorted item by item stays.
            $expected = "$moveDst\Sorted\Backup|$moveSrc\Holder\Unsorted"
            (@($script:ScanRoots) -join '|') | Should Be $expected
            (@((Get-OrganizerState).ScanRoots) -join '|') | Should Be $expected
            (@((ConvertFrom-Json ([IO.File]::ReadAllText($script:LastScanPath))).Roots) -join '|') | Should Be $expected
            (@((ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $script:ResultsPath 'meta.json')))).ScanRoots) -join '|') | Should Be $expected
            Import-ScanResults
            (@($script:ScanRoots) -join '|') | Should Be $expected
            # The log and the CSV: what happened, with the paths at the end, and how to undo it.
            $parked = "$moveSrc\_to_delete\$($job.Stamp)\Holder\Backup"
            $log = [IO.File]::ReadAllText($script:LogPath)
            $log | Should Match ([regex]::Escape("Moved to another drive (copied and checked; the original was moved to _to_delete on its drive): $moveSrc\Holder\Backup -> $moveDst\Sorted\Backup; the original is now at $parked"))
            $log | Should Match ([regex]::Escape("The list of folders to scan follows the folder that moved: $moveSrc\Holder\Backup -> $moveDst\Sorted\Backup"))
            $log | Should Match ([regex]::Escape('Moving paused by you at: '))
            $rows = @(Import-Csv -LiteralPath $script:LastCsvPath)
            $rows.Count | Should Be 3
            $backupRow = @($rows | Where-Object { $_.Item -eq "$moveSrc\Holder\Backup" })[0]
            $backupRow.Result | Should Be "Moved: copied and checked, the original moved to $parked"
            $backupRow.Undo | Should Be "move '$moveDst\Sorted\Backup' back to '$moveSrc\Holder\Backup' (the original is also in $parked)"
        }
        It 'pauses before copying when the destination drive has too little room; skip leaves that item, stop the next' {
            New-TreeFile "$moveSrc\Roomy" 'Unsorted\p1.jpg' 2501; New-TreeFile "$moveSrc\Roomy" 'Unsorted\p2.jpg' 2502
            Invoke-TestScan @("$moveSrc\Roomy\Unsorted")
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = "$moveDst\Sorted"; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            (Get-ReviewSummary).Moves.Count | Should Be 2
            Start-ApplyJob
            $run = { $steps = 0; while ($script:ApplyJob.Phase -eq 'moving' -and $steps -lt 1000) { [void](Invoke-ApplyStep); $steps++ } }
            $margin = $Settings.FreeSpaceMarginBytes
            $Settings.FreeSpaceMarginBytes = 1PB
            try {
                & $run
                $pause = (Get-ApplyStatus).Pause
                "$($script:ApplyJob.Phase) $($pause.ByUser) $($pause.Drive) $($pause.Missing -gt 0)" | Should Be "paused False $moveDst\ True"
                $first = $pause.Path
                Resume-ApplyJob 'skip'
                & $run
                $second = (Get-ApplyStatus).Pause.Path
                Stop-ApplyJob
                [void](Invoke-ApplyStep)
            } finally { $Settings.FreeSpaceMarginBytes = $margin }
            "$($script:ApplyJob.Phase) $($script:ApplyJob.Moved) $($script:ApplyJob.LeftAlone)" | Should Be 'done 0 2'
            (@($first, $second) | Sort-Object) -join ',' | Should Be "$moveSrc\Roomy\Unsorted\p1.jpg,$moveSrc\Roomy\Unsorted\p2.jpg"
            Test-Path -LiteralPath $first | Should Be $true
            Test-Path -LiteralPath $second | Should Be $true
            & $leftovers | Should Be 0
            $log = [IO.File]::ReadAllText($script:LogPath)
            $log | Should Match ([regex]::Escape("Left alone (you skipped it because drive $moveDst\ was too full): $first"))
            $log | Should Match ([regex]::Escape("Left alone (you stopped moving when the drive was full): $second"))
        }
        $script:CopyChunkBytes = 1MB
    }

    # Step 11: folders not to move. Plan only: nothing is moved or removed (the one move tried is refused first).
    Describe 'Duplicate groups come biggest saving first (step 14)' {
        It 'puts the group that frees the most first, the same for equal savings in the order found, and numbers the rows in that order' {
            Invoke-TestScan @($orderDrive)
            $rows = @($script:DupGroups | Where-Object { -not $_.ParentId })
            $rows.Count | Should Be 3
            (@($rows | ForEach-Object { Split-Path (Split-Path $_.Members[0].Path) -Leaf }) -join ',') | Should Be 'b big,c middle,a small'
            (@($rows | ForEach-Object { $_.Id }) -join ',') | Should Be 'g1,g2,g3'
            $savings = @($rows | ForEach-Object { [double]$_.Size * ($_.Members.Count - 1) })
            for ($i = 1; $i -lt $savings.Count; $i++) { ($savings[$i - 1] -ge $savings[$i]) | Should Be $true }
            # What the page lists first is what frees the most.
            $pageState = Get-OrganizerState
            (@($pageState.Duplicates | Where-Object { -not $_.ParentId } | ForEach-Object { $_.Size }) -join ',') | Should Be '40000,15000,5000'
        }
        It 'sorts names and folders the way File Explorer does in Duplicates found so far: "IMG_2" before "IMG_10"' {
            # Before, the comparer never loaded (its Add-Type failed with "String cannot have zero length"), so names sorted
            # letter by letter: "IMG_10" before "IMG_2", and "Trip 10" before "trip 1".
            "$($script:NaturalComparer.GetType().Name)|$script:NaturalComparerError" | Should Be 'OrganizerNaturalComparer|'
            $savedLive = @{ Job = $script:Job; Files = $script:Files }
            try {
                # Three groups of two identical copies each, as the list is built while folders are being compared.
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $hashCount = @{}
                $n = 0
                foreach ($pair in @(@('IMG_10.jpg', 'Q:\Фото\Trip 9'), @('IMG_2.jpg', 'Q:\Фото\Trip 10'), @('img_1.jpg', 'Q:\Фото\trip 1'))) {
                    $n++
                    foreach ($copy in 'a', 'b') { [void]$script:Files.Add([pscustomobject]@{ Name = $pair[0]; Dir = "$($pair[1])\$copy"; Size = 1000 * $n; Hash = "H$n"; Ticks = 0 }) }
                    $hashCount["H$n"] = 2
                }
                $script:Job = @{ Phase = 'folders'; HashCount = $hashCount }
                # foreach, not a pipeline: Get-LiveOrder returns the list as one object (a pipeline would get it whole).
                (@(foreach ($group in (Get-LiveOrder 'name')) { $group[0].Name }) -join ',') | Should Be 'img_1.jpg,IMG_2.jpg,IMG_10.jpg'
                (@(foreach ($group in (Get-LiveOrder 'location')) { $group[0].Dir }) -join ',') | Should Be 'Q:\Фото\trip 1\a,Q:\Фото\Trip 9\a,Q:\Фото\Trip 10\a'
            } finally { $script:Job = $savedLive.Job; $script:Files = $savedLive.Files }
        }
    }

    Describe 'Folders not to move: still searched for duplicates, never moved (step 11)' {
        $listFile = { [IO.File]::ReadAllText($script:KeepInPlacePath) }
        # As the page does it: the new list, with the list it loaded ("base").
        $setList = { param([string[]]$Folders) Sync-KeepInPlace; [void](Set-KeepInPlace ([pscustomobject]@{ folders = @($Folders); base = @($script:KeepInPlace) })); Get-OrganizerState }
        $itemOf = { param($State, [string]$Path) @($State.Items | Where-Object { $_.Path -eq $Path -and $_.Kind -ne 'profiles' })[0] }
        $runScan = {
            param([string[]]$Paths, [bool]$DuplicatesOnly)
            Start-ScanJob $Paths $false $DuplicatesOnly
            $slices = 0
            while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
            if (Test-ScanRunning) { throw 'The test scan did not finish.' }
        }
        # The row of a.jpg (in Photos\2019, Photos\2020 and Loose).
        $photoRow = { @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$keepDrive\Loose\a.jpg" }).Count })[0] }

        It 'reads the list strictly, keeps a .bak before every write, and writes a temporary file that then takes its place' {
            Sync-KeepInPlace
            $script:KeepInPlacePath | Should Be (Join-Path (Split-Path $script:HashCachePath) 'keep-in-place.json')
            @($script:KeepInPlace).Count | Should Be 0
            $script:KeepInPlaceError | Should BeNullOrEmpty
            [void](& $setList @("$keepDrive\Photos", "$keepDrive\Outer\Inner"))
            Test-Path -LiteralPath ($script:KeepInPlacePath + '.tmp') | Should Be $false
            (Read-KeepInPlaceFile $script:KeepInPlacePath).Folders -join '|' | Should Be "$keepDrive\Photos|$keepDrive\Outer\Inner"
            [void](& $setList @("$keepDrive\Photos"))
            # The file before this write is kept as .bak; nothing is left as .tmp.
            (Read-KeepInPlaceFile ($script:KeepInPlacePath + '.bak')).Folders -join '|' | Should Be "$keepDrive\Photos|$keepDrive\Outer\Inner"
            (Read-KeepInPlaceFile $script:KeepInPlacePath).Folders -join '|' | Should Be "$keepDrive\Photos"
            Test-Path -LiteralPath ($script:KeepInPlacePath + '.tmp') | Should Be $false
            # Written to .tmp first: when that cannot be written, the file stays exactly as it was.
            $good = & $listFile
            [void][IO.Directory]::CreateDirectory($script:KeepInPlacePath + '.tmp')
            try { (Get-ErrorText { & $setList @("$keepDrive\Loose") }) | Should Not BeNullOrEmpty }
            finally { [IO.Directory]::Delete($script:KeepInPlacePath + '.tmp') }
            & $listFile | Should Be $good
            @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
            # A folder not sent is refused; a folder that does not exist is refused; never in the settings file.
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ other = 1 }) }) | Should Match 'was not sent'
            (Get-ErrorText { & $setList @("$keepDrive\No such folder") }) | Should Match 'does not exist'
            [IO.File]::ReadAllText($script:SettingsPath) | Should Not Match 'Photos'
            # A broken file: the line and position, the list in use is not emptied, no scan starts, nothing is written over it.
            $broken = "{`n  `"Folders`": [`"$($keepDrive)\\Photos`",]`n}"
            [IO.File]::WriteAllText($script:KeepInPlacePath, $broken, (New-Object System.Text.UTF8Encoding($false)))
            Sync-KeepInPlace
            $script:KeepInPlaceError | Should Match 'is not valid JSON at line 2, position \d+: a stray comma before'
            @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
            $state = Get-OrganizerState
            $state.KeepInPlaceError | Should Match 'line 2, position \d+'
            (Get-ErrorText { Start-ScanJob @($keepDrive + '\') $false }) | Should Match 'line 2, position \d+: a stray comma.*No scan starts until it is fixed'
            Test-ScanRunning | Should Be $false
            (Get-ErrorText { & $setList @() }) | Should Match 'does not write over it'
            & $listFile | Should Be $broken
            [IO.File]::ReadAllText($script:LogPath) | Should Match 'STOPPED: The list of folders not to move .* line 2, position'
            # Other mistakes, each named.
            foreach ($case in @(
                    @('{"Folders": ["X:\\a"], "Extra": 1}', "a name the organizer does not know: 'Extra'"),
                    @('{"Folders": "X:\\a"}', '"Folders" must be a list'),
                    @('{"Folders": ["relative\\a"]}', 'item 1 of "Folders" must be a full path'),
                    @('["X:\\a"]', 'must hold one \{ \}'),
                    @('{"_note": "no list"}', 'has no "Folders" list'))) {
                [IO.File]::WriteAllText($script:KeepInPlacePath, $case[0], (New-Object System.Text.UTF8Encoding($false)))
                (Read-KeepInPlaceFile $script:KeepInPlacePath).Error | Should Match $case[1]
            }
            # Fixed by hand: read again, used at once.
            [IO.File]::WriteAllText($script:KeepInPlacePath, '{ "_about": "x", "Folders": [] }', (New-Object System.Text.UTF8Encoding($false)))
            Sync-KeepInPlace
            $script:KeepInPlaceError | Should BeNullOrEmpty
            @($script:KeepInPlace).Count | Should Be 0
        }
        It 'accepts any folder or drive as a folder not to move, the Windows drive too; scan folders are checked as before' {
            $keep = ((Get-ApiResponse '/api/validate' 'POST' (ConvertTo-Json -Compress ([pscustomobject]@{ purpose = 'keep'; paths = @('C:\', "$windowsDrive\", "$windowsDrive\Windows", "$keepDrive\Photos", "$keepDrive\Nothing here") }))).Body | ConvertFrom-Json).Results
            "$($keep[0].Path)|$($keep[0].HoldsWindows)" | Should Be 'C:\|True'
            "$($keep[1].Path)|$($keep[1].HoldsWindows)" | Should Be "$windowsDrive\|True"
            $keep[2].Path | Should Be "$windowsDrive\Windows"
            $keep[3].Path | Should Be "$keepDrive\Photos"
            "$($keep[4].Path)|$($keep[4].Error)" | Should Match '^\|Folder not to move does not exist'
            $scan = ((Get-ApiResponse '/api/validate' 'POST' (ConvertTo-Json -Compress ([pscustomobject]@{ purpose = 'scan'; paths = @("$windowsDrive\", "$windowsDrive\Windows") }))).Body | ConvertFrom-Json).Results
            "$($scan[0].Path)|$($scan[0].HoldsWindows)" | Should Be "$windowsDrive\|True"
            $scan[1].Error | Should Match '^This folder is never scanned'
            $destination = ((Get-ApiResponse '/api/validate' 'POST' (ConvertTo-Json -Compress ([pscustomobject]@{ purpose = 'destination'; paths = @("$windowsDrive\") }))).Body | ConvertFrom-Json).Results
            $destination[0].Error | Should Match 'cannot be used as a destination'
            # Choosing C:\ to keep in place changes nothing in the folders to scan.
            @($script:ScanRoots | Where-Object { $_ -eq 'C:\' }).Count | Should Be 0
        }
        It 'keeps a listed folder at once in the plan, not re-ranking the duplicates; profile folders by their own paths' {
            & $runScan @("$keepDrive\") $false
            $row = & $photoRow
            $row.Members.Count | Should Be 3
            @($row.Members | Where-Object { $_.KeptIn }).Count | Should Be 0
            # With no folder kept, a copy in Photos is suggested for removal.
            @($row.Members | Where-Object { $_.Path.StartsWith("$keepDrive\Photos\") -and $_.Delete }).Count | Should BeGreaterThan 0
            $before = @($row.Members | ForEach-Object { "$($_.Path)|$($_.Keep)|$($_.Delete)|$($_.Tier)" }) -join ';'
            $version = $script:ResultsVersion
            $state = & $setList @("$keepDrive\Photos")
            # The plan follows at once.
            $photos = & $itemOf $state "$keepDrive\Photos"
            "$($photos.Status): $($photos.Reason)" | Should Be "stay: You chose not to move $keepDrive\Photos"
            (& $itemOf $state "$keepDrive\Loose").Status | Should Not Be 'stay'
            @($state.KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
            # The rows stay as the scan ranked them (the keeper follows at the next scan), so the stored results stay valid.
            (@($row.Members | ForEach-Object { "$($_.Path)|$($_.Keep)|$($_.Delete)|$($_.Tier)" }) -join ';') | Should Be $before
            $script:ResultsVersion | Should Be $version
            # The profile folders side by side (Path = the drive) do not hold Photos: they are judged by their own folders.
            $set = @($state.Items | Where-Object { $_.Kind -eq 'profiles' })
            $set.Count | Should Be 1
            $set[0].Status | Should Be 'ask'
        }
        It 'keeps an item that is, sits in or holds a listed folder, an archive with its folder, and still moves other items into a listed destination' {
            $state = & $setList @("$keepDrive\Photos", "$keepDrive\Outer\Inner", "$keepDrive\Docs", "$keepDrive\Album", "$keepDrive\Pictures")
            $payload = [pscustomobject]@{ categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = "$keepDrive\Docs"; skip = $false } }); overrides = @(); skips = @() }
            Set-OrganizerPlan $payload
            # What is still asked gets its best guess, so the plan can be reviewed.
            $payload.overrides = @(@((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' }) | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } })
            Set-OrganizerPlan $payload
            $state = Get-OrganizerState
            $state.AskCount | Should Be 0
            $why = { param([string]$Path) $item = & $itemOf $state $Path; "$($item.Status): $($item.Reason)" }
            & $why "$keepDrive\Photos" | Should Be "stay: You chose not to move $keepDrive\Photos"
            & $why "$keepDrive\Outer" | Should Be "stay: Holds $keepDrive\Outer\Inner, which you chose not to move"
            & $why "$keepDrive\Docs" | Should Be "stay: You chose not to move $keepDrive\Docs"
            & $why "$keepDrive\Album" | Should Be "stay: You chose not to move $keepDrive\Album"
            & $why "$keepDrive\Album.zip" | Should Be "stay: Stays with the folder 'Album' next to it"
            # Unticked by you, the archive still stays with its kept folder, like the folder.
            $zipTop = @($script:Tops.ToArray() | Where-Object { $_.Path -eq "$keepDrive\Album.zip" })[0]
            $script:ItemSkipped[$zipTop.Id] = $true
            try {
                $plan = Get-Plan
                $zip = @($plan | Where-Object { $_.Top.Path -eq "$keepDrive\Album.zip" })[0]
                "$($zip.Status): $($zip.Reason)" | Should Be "stay: Stays with the folder 'Album' next to it"
            } finally { [void]$script:ItemSkipped.Remove($zipTop.Id) }
            # Profile folders side by side: one of them is kept, so the set stays whole.
            $set = @($state.Items | Where-Object { $_.Kind -eq 'profiles' })[0]
            "$($set.Status): $($set.Reason)" | Should Be "stay: Holds $keepDrive\Pictures, which you chose not to move"
            # Another item still moves into the kept Docs folder, its destination.
            $letter = & $itemOf $state "$keepDrive\letter.docx"
            "$($letter.Status) $($letter.Target)" | Should Be "move $keepDrive\Docs\letter.docx"
            # They count as staying, and the page lists them under Not touched (blocked or stay).
            $review = Get-ReviewSummary
            @($review.Moves | Where-Object { $_.From -like "$keepDrive\Photos*" -or $_.From -like "$keepDrive\Outer*" -or $_.Name -eq 'Album.zip' }).Count | Should Be 0
            $review.Staying | Should Be (@($state.Items).Count - @($review.Moves).Count)
            # A change to the list after the review is caught when moving is confirmed: the plan is no longer the one reviewed.
            $loose = & $itemOf $state "$keepDrive\Loose"
            $loose.Status | Should Not Be 'stay'
            [void](& $setList @("$keepDrive\Photos", "$keepDrive\Outer\Inner", "$keepDrive\Docs", "$keepDrive\Album", "$keepDrive\Pictures", "$keepDrive\Loose"))
            try {
                (Get-ErrorText { Start-ApplyJob }) | Should Be 'The plan changed since you reviewed it. Review it again before confirming.'
                $script:ApplyJob | Should BeNullOrEmpty
            } finally { $script:ApplyJob = $null }
            Test-Path -LiteralPath "$keepDrive\Loose\a.jpg" | Should Be $true
            [void](& $setList @("$keepDrive\Photos", "$keepDrive\Outer\Inner", "$keepDrive\Docs", "$keepDrive\Album", "$keepDrive\Pictures"))
            # The scan copy of the list file goes with Save scan.
            $copy = Save-ScanCopy
            [IO.File]::ReadAllText((Join-Path $copy.Path 'keep-in-place.json')) | Should Be (& $listFile)
            (Get-Content -LiteralPath (Join-Path $copy.Path 'README.txt') -Raw) | Should Match 'keep-in-place\.json\s+the folders not to move'
        }
        It 'prefers a copy in a kept folder as the keeper from the next scan; another copy there stays listed, unticked, tier R' {
            & $runScan @("$keepDrive\") $false
            $row = & $photoRow
            $inPhotos = @($row.Members | Where-Object { $_.Path.StartsWith("$keepDrive\Photos\") })
            $inPhotos.Count | Should Be 2
            @($inPhotos | Where-Object { $_.KeptIn -eq "$keepDrive\Photos" }).Count | Should Be 2
            @($inPhotos | Where-Object { $_.Keep }).Count | Should Be 1
            $other = @($inPhotos | Where-Object { -not $_.Keep })[0]
            "$($other.Delete) $($other.Tier) $($other.Locked)" | Should Be 'False R False'
            $loose = @($row.Members | Where-Object { $_.Path -eq "$keepDrive\Loose\a.jpg" })[0]
            "$($loose.Keep) $($loose.Delete) $($loose.KeptIn)" | Should Be 'False True '
            $row.KeepReason | Should Not BeNullOrEmpty
            # The page gets the folder for the badge.
            $pageRow = @((Get-OrganizerState).Duplicates | Where-Object { $_.Id -eq $row.Id })[0]
            @($pageRow.Members | Where-Object { $_.KeptIn -eq "$keepDrive\Photos" }).Count | Should Be 2
            $script:Html | Should Match '📌 in a folder you keep in place'
            # Saved with the results: the list the scan started with, and each copy's kept folder and tier.
            $meta = [IO.File]::ReadAllText((Join-Path $script:ResultsPath 'meta.json')) | ConvertFrom-Json
            (@($meta.KeepInPlace) -join '|') | Should Be (@($script:KeepInPlace) -join '|')
            [bool]$meta.DuplicatesOnly | Should Be $false
            $script:ScanKeepFolders = @(); $script:ScanDuplicatesOnly = $true
            Import-ScanResults
            (@($script:ScanKeepFolders) -join '|') | Should Be (@($script:KeepInPlace) -join '|')
            $script:ScanDuplicatesOnly | Should Be $false
            $again = & $photoRow
            $otherAgain = @($again.Members | Where-Object { $_.Path -eq $other.Path })[0]
            "$($otherAgain.KeptIn) $($otherAgain.Tier) $($otherAgain.Delete)" | Should Be "$keepDrive\Photos R False"
        }
        It 'keeps a group whole when a listed folder is inside it, never calls a group with no files empty, and keeping a drive wins over the folders chosen on it' {
            [void](& $setList @("$keepDrive\Backup 2018\sub"))
            & $runScan @("$keepDrive\Backup 2018") $false
            $state = Get-OrganizerState
            $group = @($state.Items | Where-Object { $_.Kind -eq 'group' -and $_.Path -eq "$keepDrive\Backup 2018" })
            $group.Count | Should Be 1
            "$($group[0].Status): $($group[0].Reason)" | Should Be "stay: Holds $keepDrive\Backup 2018\sub, which you chose not to move"
            # A group gets its file count from its items: with none, it is still not an empty folder.
            $hollow = [pscustomobject]@{ Id = 'x'; Kind = 'group'; Path = "$keepDrive\Hollow"; Name = 'Hollow'; IsDirectory = $true; FileCount = 0; Members = @() }
            Get-StayReason $hollow | Should BeNullOrEmpty
            $plain = [pscustomobject]@{ Id = 'y'; Kind = ''; Path = "$keepDrive\Hollow"; Name = 'Hollow'; IsDirectory = $true; FileCount = 0 }
            (Get-StayReason $plain).Status | Should Be 'blocked'
            # A whole drive on the list keeps everything on it, a folder chosen on it too.
            [void](& $setList @("$keepDrive\"))
            & $runScan @("$keepDrive\Loose", "$keepDrive\Outer") $false
            $state = Get-OrganizerState
            @($state.Items).Count | Should BeGreaterThan 0
            @($state.Items | Where-Object { $_.Status -ne 'stay' }).Count | Should Be 0
            @($state.Items | Where-Object { $_.Reason -ne "You chose not to move $keepDrive\" }).Count | Should Be 0
        }
        It 'moves nothing from a scan for duplicates only, says so for every item, and keeps that with the results' {
            [void](& $setList @())
            & $runScan @("$keepDrive\") $true
            @($script:DupGroups).Count | Should BeGreaterThan 0
            $state = Get-OrganizerState
            $state.DuplicatesOnly | Should Be $true
            @($state.Items | Where-Object { $_.Status -ne 'stay' -or $_.Reason -ne 'This scan was for duplicates only' }).Count | Should Be 0
            $state.MoveCount | Should Be 0
            ([IO.File]::ReadAllText((Join-Path $script:ResultsPath 'meta.json')) | ConvertFrom-Json).DuplicatesOnly | Should Be $true
            [IO.File]::ReadAllText($script:LogPath) | Should Match 'This scan is for duplicates only: nothing from it is moved'
            $script:ScanDuplicatesOnly = $false
            Import-ScanResults
            $script:ScanDuplicatesOnly | Should Be $true
            @((Get-OrganizerState).Items | Where-Object { $_.Status -ne 'stay' }).Count | Should Be 0
            # The next scan is a normal one again (the box is not remembered).
            & $runScan @("$keepDrive\Loose") $false
            $script:ScanDuplicatesOnly | Should Be $false
            (Get-OrganizerState).DuplicatesOnly | Should Be $false
        }
        It 'shows a protection reason before a kept folder: a protected item inside one stays blocked with that reason' {
            [void](& $setList @("$keepDrive\Photos", "$keepDrive\Loose"))
            & $runScan @("$keepDrive\") $false
            $photosTop = @($script:Tops.ToArray() | Where-Object { $_.Path -eq "$keepDrive\Photos" })[0]
            $looseTop = @($script:Tops.ToArray() | Where-Object { $_.Path -eq "$keepDrive\Loose" })[0]
            $was = $photosTop.UnsafeReason
            try {
                # Photos is protected (as a link inside it or a folder that could not be read would make it) and on the list.
                $photosTop.UnsafeReason = 'Contains a link or junction: test'
                $plan = Get-Plan
                $photos = @($plan | Where-Object { $_.Top.Path -eq "$keepDrive\Photos" })[0]
                "$($photos.Status): $($photos.Reason)" | Should Be 'blocked: Contains a link or junction: test'
                # Its neighbour on the list, not protected, stays because you chose so.
                $loose = @($plan | Where-Object { $_.Top.Path -eq "$keepDrive\Loose" })[0]
                "$($loose.Status): $($loose.Reason)" | Should Be "stay: You chose not to move $keepDrive\Loose"
                # The page shows the same.
                $state = Get-OrganizerState
                $item = & $itemOf $state "$keepDrive\Photos"
                "$($item.Status): $($item.Reason)" | Should Be 'blocked: Contains a link or junction: test'
            } finally { $photosTop.UnsafeReason = $was }
            [void](& $setList @())
        }
        It 'keeps the protection reason of a protected item in a scan for duplicates only; everything else stays for that scan' {
            [void](& $setList @())
            & $runScan @("$keepDrive\") $true
            $photosTop = @($script:Tops.ToArray() | Where-Object { $_.Path -eq "$keepDrive\Photos" })[0]
            $was = $photosTop.UnsafeReason
            try {
                $photosTop.UnsafeReason = 'Contains a link or junction: test'
                $plan = Get-Plan
                $photos = @($plan | Where-Object { $_.Top.Path -eq "$keepDrive\Photos" })[0]
                "$($photos.Status): $($photos.Reason)" | Should Be 'blocked: Contains a link or junction: test'
                @($plan | Where-Object { -not $_.Top.UnsafeReason }).Count | Should BeGreaterThan 0
                @($plan | Where-Object { -not $_.Top.UnsafeReason -and ($_.Status -ne 'stay' -or $_.Reason -ne 'This scan was for duplicates only') }).Count | Should Be 0
                @($plan | Where-Object { $_.Top.UnsafeReason -and $_.Status -ne 'blocked' }).Count | Should Be 0
                @($plan | Where-Object { $_.Status -eq 'move' -or $_.Status -eq 'ask' }).Count | Should Be 0
            } finally { $photosTop.UnsafeReason = $was; $script:ScanDuplicatesOnly = $false }
        }
        It 'refuses a save from a page that loaded an older list (another tab, or a hand edit), and logs paths in quotes' {
            [void](& $setList @("$keepDrive\Photos"))
            $loaded = @($script:KeepInPlace)
            # Two pages loaded [Photos]. The first adds Loose; the second, still on [Photos], must not put Photos alone back.
            [void](Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Photos", "$keepDrive\Loose"); base = $loaded }))
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Photos", "$keepDrive\Docs"); base = $loaded }) }) | Should Be 'The list changed since this page loaded. Reload the page.'
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = $loaded }) }) | Should Be 'The list changed since this page loaded. Reload the page.'
            (Read-KeepInPlaceFile $script:KeepInPlacePath).Folders -join '|' | Should Be "$keepDrive\Photos|$keepDrive\Loose"
            # A hand edit counts the same: the first page's list is now the older one.
            $second = @($script:KeepInPlace)
            [IO.File]::WriteAllText($script:KeepInPlacePath, "{ `"Folders`": [`"$($keepDrive)\\Docs`"] }", (New-Object System.Text.UTF8Encoding($false)))
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Photos"); base = $second }) }) | Should Be 'The list changed since this page loaded. Reload the page.'
            @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Docs"
            # Without the list it loaded, nothing is saved either; with the current one (any case) it is.
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Photos") }) }) | Should Match 'was not sent \("base"\)'
            # Compared folder by folder: one text with the folders joined is not the list.
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Photos"); base = "$keepDrive\Docs" }) }) | Should Match 'must be sent as a list'
            [void](Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Docs", "$keepDrive\Photos"); base = @("$keepDrive\Docs") }))
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = @("$keepDrive\Docs|$keepDrive\Photos") }) }) | Should Be 'The list changed since this page loaded. Reload the page.'
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = "$keepDrive\Docs|$keepDrive\Photos" }) }) | Should Match 'must be sent as a list'
            (Get-ErrorText { Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = @("$keepDrive\Photos", "$keepDrive\Docs") }) }) | Should Be 'The list changed since this page loaded. Reload the page.'
            [void](Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Docs"); base = @("$keepDrive\Docs", "$keepDrive\Photos") }))
            [void](Set-KeepInPlace ([pscustomobject]@{ folders = @("$keepDrive\Docs", "$keepDrive\Photos"); base = @("$keepDrive\DOCS") }))
            @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Docs|$keepDrive\Photos"
            $log = [IO.File]::ReadAllText($script:LogPath)
            $log.Contains("Folders not to move changed; added: `"$keepDrive\Photos`". Now: `"$keepDrive\Docs`", `"$keepDrive\Photos`"") | Should Be $true
            [void](& $setList @())
        }
        It 'reads the list again at the next look when it could not be read at all (in use), with the plain reason' {
            [void](& $setList @("$keepDrive\Photos"))
            [IO.File]::WriteAllText($script:KeepInPlacePath, "{ `"Folders`": [`"$($keepDrive)\\Loose`"] }", (New-Object System.Text.UTF8Encoding($false)))
            $hold = New-Object IO.FileStream($script:KeepInPlacePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            try {
                Sync-KeepInPlace
                $script:KeepInPlaceError | Should Match 'is in use; try again \('
                $script:KeepInPlaceError | Should Not Match 'Exception calling'
                @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
            } finally { $hold.Dispose() }
            # The file itself did not change, and it is read again all the same.
            Sync-KeepInPlace
            $script:KeepInPlaceError | Should BeNullOrEmpty
            @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Loose"
            [void](& $setList @())
        }
        It 'prefers a copy in a kept folder in the live duplicates too, never ticks it, and lists a single group' {
            $saved = @{ Job = $script:Job; Files = $script:Files; Keep = $script:ScanKeepFolders }
            try {
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $ticks = [long]636000000000000000
                foreach ($relative in 'Photos\2019\a.jpg', 'Photos\2020\a.jpg', 'Loose\a.jpg') {
                    $path = "$keepDrive\$relative"
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = 'a.jpg'; Dir = (Split-Path $path); Size = [long]4096; Ticks = $ticks; Hash = 'H11'; Category = 'Pictures' })
                    $ticks += 10000000
                }
                $newJob = {
                    $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count['H11'] = 3
                    $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                        Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                }
                # Exactly one duplicate group is listed as one group, in every order.
                $script:ScanKeepFolders = @()
                & $newJob
                $plain = Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })
                "$($plain.Total) $(@($plain.Groups).Count) $(@($plain.Groups[0].Members).Count)" | Should Be '1 1 3'
                foreach ($sort in 'name', 'location', 'size', 'modified') {
                    @((Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = $sort; desc = $true })).Groups).Count | Should Be 1
                }
                $first = @($plain.Groups[0].Members | Where-Object { $_.Keep })[0].Path
                @($plain.Groups[0].Members | Where-Object { $_.KeptIn }).Count | Should Be 0
                # The kept folder is one the keeper was not in: its copy becomes the keeper, before score and date.
                $other = if ($first -like "$keepDrive\Loose\*") { "$keepDrive\Photos" } else { "$keepDrive\Loose" }
                $script:ScanKeepFolders = @($other)
                & $newJob
                $live = Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })
                $members = @($live.Groups[0].Members)
                $keeper = @($members | Where-Object { $_.Keep })
                $keeper.Count | Should Be 1
                $keeper[0].Path.StartsWith("$other\") | Should Be $true
                $keeper[0].KeptIn | Should Be $other
                $members[0].Path | Should Be $keeper[0].Path
                @($members | Where-Object { $_.Path.StartsWith("$other\") -and $_.KeptIn -ne $other }).Count | Should Be 0
                @($members | Where-Object { -not $_.Path.StartsWith("$other\") -and $_.KeptIn }).Count | Should Be 0
                # The page never ticks a copy in a kept folder for removal.
                $script:Html.Contains('!m.Keep && !m.KeptIn && !m.LockReason && !m.Note') | Should Be $true
            } finally { $script:Job = $saved.Job; $script:Files = $saved.Files; $script:ScanKeepFolders = $saved.Keep }
        }
        It 'sorts the live duplicates for real: biggest saving first, and by name and by size' {
            $saved = @{ Job = $script:Job; Files = $script:Files; Keep = $script:ScanKeepFolders }
            try {
                $script:ScanKeepFolders = @()
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                # H0 first in the list: two copies of 100 bytes (saves 100), named a.txt; H1: two of 5000 (saves 5000), z.txt.
                foreach ($spec in @(@('H0', 'a.txt', 100, 'Loose'), @('H0', 'a.txt', 100, 'Docs'), @('H1', 'z.txt', 5000, 'Loose'), @('H1', 'z.txt', 5000, 'Docs'))) {
                    $path = "$keepDrive\$($spec[3])\$($spec[1])"
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $spec[1]; Dir = (Split-Path $path); Size = [long]$spec[2]; Ticks = [long]636000000000000000; Hash = $spec[0]; Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count['H0'] = 2; $count['H1'] = 2
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $order = { param([string]$Sort, [bool]$Desc) (@((Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = $Sort; desc = $Desc })).Groups) | ForEach-Object { $_.Id }) -join ',' }
                & $order '' $false | Should Be 'H1,H0'
                & $order 'name' $false | Should Be 'H0,H1'
                & $order 'name' $true | Should Be 'H1,H0'
                & $order 'size' $false | Should Be 'H0,H1'
                & $order 'size' $true | Should Be 'H1,H0'
            } finally { $script:Job = $saved.Job; $script:Files = $saved.Files; $script:ScanKeepFolders = $saved.Keep }
        }
        It 'keeps the list a move was confirmed with until it ends: no change from the page, a hand edit counts after it' {
            [void](& $setList @("$keepDrive\Photos"))
            $write = { param([string]$Text) [IO.File]::WriteAllText($script:KeepInPlacePath, $Text, (New-Object System.Text.UTF8Encoding($false))) }
            $newJob = { param([string]$Phase)
                $script:ApplyJob = @{ Phase = $Phase; Entries = @(); Index = 0; Reserved = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)); Stamp = 'test'; Copy = $null
                    Roots = @(); Pause = $null; Moved = 0; Copied = 0; LeftAlone = 0; Csv = (New-Object 'System.Collections.Generic.List[object]') } }
            try {
                foreach ($phase in 'moving', 'paused') {
                    & $newJob $phase
                    (Get-ErrorText { & $setList @("$keepDrive\Loose") }) | Should Be 'Finish or stop the move to change this list'
                    (Get-ErrorText { & $setList @() }) | Should Be 'Finish or stop the move to change this list'
                }
                (Read-KeepInPlaceFile $script:KeepInPlacePath).Folders -join '|' | Should Be "$keepDrive\Photos"
                # A hand edit while moving is not used until the move ends.
                & $write "{ `"Folders`": [`"$($keepDrive)\\Loose`"] }"
                Sync-KeepInPlace
                @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
                @((Get-OrganizerState).KeepInPlace) -join '|' | Should Be "$keepDrive\Photos"
                $script:ApplyJob.Phase = 'done'
                Sync-KeepInPlace
                @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Loose"
                [IO.File]::ReadAllText($script:LogPath).Contains("Folders not to move (the file was changed while moving; used from now on): `"$keepDrive\Loose`"") | Should Be $true
                # A file broken while moving neither stops nor changes the move; it shows once the move has ended.
                & $newJob 'paused'
                & $write '{ "Folders": ['
                Sync-KeepInPlace
                $script:KeepInPlaceError | Should BeNullOrEmpty
                @($script:KeepInPlace) -join '|' | Should Be "$keepDrive\Loose"
                $script:ApplyJob.Phase = 'done'
                Sync-KeepInPlace
                $script:KeepInPlaceError | Should Match 'is not valid JSON at line 1'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'STOPPED: The list of folders not to move .*\(The file was changed while moving and is read now that moving has ended\.\)'
                # Moving reads the list when it ends, and no more while it runs.
                (Get-Command Complete-ApplyJob).ScriptBlock.ToString() | Should Match 'Sync-KeepInPlace'
                (Get-Command Invoke-ApplyStep).ScriptBlock.ToString() | Should Not Match 'KeepInPlace'
                (Get-Command Step-CopyMove).ScriptBlock.ToString() | Should Not Match 'Keep'
            } finally {
                $script:ApplyJob = $null
                & $write '{ "Folders": [] }'
                Sync-KeepInPlace
            }
            $script:KeepInPlaceError | Should BeNullOrEmpty
        }
        It 'shows the block, the box, the status and the badge on the page' {
            foreach ($text in 'Folders not to move · still searched for duplicates', '📁 Choose folders not to move…', '✕ Clear', 'Only look for duplicates in this scan: nothing from it is moved',
                    '📌 Stays: ', 'you chose not to move it', '📌 in a folder you keep in place', 'Removing duplicates and moving are separate jobs', 'Moving and removing duplicates are separate jobs', "purpose: 'keep'") {
                $script:Html.Contains($text) | Should Be $true
            }
            # No button to never move one item.
            $script:Html.Contains('Never move this folder') | Should Be $false
            [void](& $setList @())
        }
    }

    # Step 12: the part of the page state that comes from the results alone (duplicate rows and their copies, empty
    # folders, games and programs, skipped items, names starting with a dot, the duplicates per category) is built once
    # per set of results, with its JSON; the rest follows the plan and is built for every request. Plan only: nothing is
    # moved or removed (every removal and move tried here is refused first).
    Describe 'The page state: the part from the results is built once per set of results (step 12)' {
        $sorted = "$organizeDrive\Sorted"
        $stateBody = { (Get-ApiResponse '/api/state' 'GET' '').Body }
        # The text built fresh, without anything stored: the state turned into JSON at once, as before step 12, which is
        # also the text of the parts turned into JSON one by one.
        $freshBody = {
            $whole = ConvertTo-JsonResponse (Get-OrganizerState (Get-ResultsPart -Fresh))
            $whole | Should BeExactly (Get-StateJson -Fresh)
            $whole
        }
        # The stored JSON of the results part, against one built fresh.
        $freshPartJson = { $json = ConvertTo-JsonResponse ([pscustomobject](Get-ResultsPart -Fresh).Fields); $json.Substring(1, $json.Length - 2) }
        # The free space of the destination drive (a subst drive of %TEMP%) changes by itself between two requests: it is
        # held still while texts are compared, and put back after.
        $realFree = ${function:Get-FreeBytes}
        $holdFree = { ${function:script:Get-FreeBytes} = { param([string]$Path) [long]1TB } }
        $freeAgain = { ${function:script:Get-FreeBytes} = $realFree }
        $scanAll = @("$gamesDrive\Games", "$gamesDrive\Other games", "$organizeDrive\")

        It 'sends the same text as a fresh build: after a scan, after plan updates, after settings-ack, after loading saved results, and during a scan' {
            & $holdFree
            try {
                Invoke-TestScan $scanAll
                $state = Get-OrganizerState
                # Every field of the results part has something in it.
                @($state.Duplicates).Count | Should BeGreaterThan 0
                $state.DupSummary.Between | Should BeGreaterThan 0
                @($state.EmptyFolders).Count | Should BeGreaterThan 0
                $state.UnitCount | Should BeGreaterThan 0
                @($state.DotItems).Count | Should BeGreaterThan 0
                @($state.Categories | Where-Object { $_.DupCount -gt 0 }).Count | Should BeGreaterThan 0
                $body = & $stateBody
                $body | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore.Groups, $script:DupGroups) | Should Be $true
                # A skip, a category chosen by hand and a destination: the reply shows them, and is the text built fresh.
                $plain = @($state.Items | Where-Object { -not $_.Kind -and $_.Status -ne 'blocked' })
                $plain.Count | Should BeGreaterThan 1
                $payload = ConvertTo-Json -Depth 5 -Compress ([pscustomobject]@{
                        categories = @([pscustomobject]@{ name = 'Documents'; destination = $sorted; skip = $false })
                        overrides = @([pscustomobject]@{ id = $plain[1].Id; category = 'Documents' }); skips = @($plain[0].Id) })
                $reply = (Get-ApiResponse '/api/update' 'POST' $payload).Body
                $reply | Should BeExactly (& $freshBody)
                $after = ConvertFrom-Json $reply
                [bool]@($after.Items | Where-Object { $_.Id -eq $plain[0].Id })[0].UserSkipped | Should Be $true
                $overridden = @($after.Items | Where-Object { $_.Id -eq $plain[1].Id })[0]
                "$($overridden.Overridden) $($overridden.Category)" | Should Be 'True Documents'
                @($after.Categories | Where-Object { $_.Name -eq 'Documents' })[0].Destination | Should Be $sorted
                (Get-ApiResponse '/api/settings-ack' 'POST' '').Body | Should BeExactly (& $freshBody)
                # Saved results loaded: a new set of results.
                $kept = $script:ResultsPartStore
                Import-ScanResults
                $body = & $stateBody
                $body | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $false
                (ConvertFrom-Json $body).Scanned | Should Be $true
                # During a scan: the fields before the results only, the same as the whole state turned into JSON.
                $reply = (Get-ApiResponse '/api/scan' 'POST' (ConvertTo-Json -Compress ([pscustomobject]@{ paths = $scanAll })))
                $started = ConvertFrom-Json $reply.Body
                $started.Scanned | Should Be $false
                $started.PSObject.Properties['Duplicates'] | Should BeNullOrEmpty
                Set-ScanPaused $true
                $body = & $stateBody
                $body | Should BeExactly (ConvertTo-JsonResponse (Get-OrganizerState))
                $body | Should BeExactly (Get-StateJson -Fresh)
                $body.Contains('"Duplicates"') | Should Be $false
                Set-ScanPaused $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                & $stateBody | Should BeExactly (& $freshBody)
            } finally { & $freeAgain }
        }
        It 'keeps the stored part through state requests, plan updates, reviews, exports, saved copies and the keep-in-place list' {
            & $holdFree
            try {
                $body = & $stateBody
                $kept = $script:ResultsPartStore
                $version = $script:ResultsVersion
                $row = @($script:DupGroups | Where-Object { $_.Kind -ne 'pair' -and @($_.Members).Count -ge 2 })[0]
                $row | Should Not BeNullOrEmpty
                $keep = ConvertTo-Json -Compress ([pscustomobject]@{ folders = @("$organizeDrive\Lab5"); base = @($script:KeepInPlace) })
                $calls = @(
                    @('/api/state', 'GET', ''),
                    @('/api/update', 'POST', '{"categories":[],"overrides":[],"skips":[]}'),
                    @('/api/review', 'POST', ''),
                    @('/api/export-selection', 'POST', (ConvertTo-Json -Depth 5 -Compress ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $row.Id; delete = @($row.Members[1].Path) }) }))),
                    @('/api/save-scan', 'POST', ''),
                    @('/api/keep-in-place', 'POST', $keep))
                foreach ($call in $calls) {
                    # A refusal (a review with folders still to choose for, say) is fine: nothing is changed either way.
                    [void](Get-ErrorText { [void](Get-ApiResponse $call[0] $call[1] $call[2]) })
                    "$($call[0]): $([object]::ReferenceEquals($script:ResultsPartStore, $kept)) $($script:ResultsVersion)" | Should Be "$($call[0]): True $version"
                }
                & $stateBody | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $true
                # The state given to the organizer's own callers holds the stored objects (read-only by rule).
                [object]::ReferenceEquals((Get-OrganizerState).Duplicates, $kept.Fields.Duplicates) | Should Be $true
            } finally {
                & $freeAgain
                Sync-KeepInPlace
                [void](Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = @($script:KeepInPlace) }))
            }
        }
        It 'builds the part again for Update-ResultsVersion, for every route not on the read-only list, at a scan''s step 4 and for saved results' {
            & $holdFree
            try {
                [void](& $stateBody)
                $kept = $script:ResultsPartStore
                Update-ResultsVersion
                & $stateBody | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $false
                # Each of these is refused or does nothing here; each still counts as a change to the results.
                $script:ReviewedSignature = $null
                $refused = @(
                    @('/api/dedupe', '{"groups":[]}', 'Nothing is selected'),
                    @('/api/remove-empty', '{"paths":[]}', ''),
                    @('/api/live-remove', '{"groups":[]}', '^The scan has finished: its duplicates are in the results\.$'),
                    @('/api/apply', '', 'The plan changed since you reviewed it'),
                    @('/api/apply-pause', '', 'Moving is not running'),
                    @('/api/apply-stop', '', 'Moving is not running'),
                    @('/api/apply-resume', '{"action":"retry"}', 'Moving is not paused'),
                    @('/api/scan-pause', '{"paused":true}', 'No scan is running'))
                foreach ($call in $refused) {
                    $kept = $script:ResultsPartStore
                    $version = $script:ResultsVersion
                    $message = Get-ErrorText { [void](Get-ApiResponse $call[0] 'POST' $call[1]) }
                    if ($call[2]) { $message | Should Match $call[2] } else { $message | Should BeNullOrEmpty }
                    $script:ApplyJob | Should BeNullOrEmpty
                    $script:ResultsVersion | Should Be ($version + 1)
                    & $stateBody | Should BeExactly (& $freshBody)
                    "$($call[0]): $([object]::ReferenceEquals($script:ResultsPartStore, $kept))" | Should Be "$($call[0]): False"
                }
                # A scan: the results are new arrays from its start; step 4 puts the new rows in place at its end.
                $kept = $script:ResultsPartStore
                $oldRows = $script:DupGroups
                Start-ScanJob $scanAll $false
                # The old rows and their JSON are let go at once, not kept until the next state is built.
                $script:ResultsPartStore | Should BeNullOrEmpty
                $script:BetweenStore | Should BeNullOrEmpty
                (Get-ResultsPart -Fresh).Groups.Count | Should Be 0
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                [object]::ReferenceEquals($script:DupGroups, $oldRows) | Should Be $false
                & $stateBody | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $false
                [object]::ReferenceEquals($script:ResultsPartStore.Groups, $script:DupGroups) | Should Be $true
                # Saved results loaded.
                $kept = $script:ResultsPartStore
                Import-ScanResults
                & $stateBody | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $false
            } finally { & $freeAgain }
        }
        It 'calls Update-ResultsVersion for every POST route but the read-only ones; a new route counts as a change until it is put on the list' {
            $function = (Get-Command Get-ApiResponse).ScriptBlock.Ast
            $switches = @($function.FindAll({ param($n) $n -is [System.Management.Automation.Language.SwitchStatementAst] }, $true) | Where-Object { @($_.Clauses | Where-Object { $_.Item1.Extent.Text -eq "'/api/quit'" }).Count })
            $switches.Count | Should Be 1
            $routes = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::Ordinal)
            foreach ($clause in $switches[0].Clauses) { [void]$routes.Add([string]$clause.Item1.Value) }
            # Every POST route, so that a new one is noticed here and classified.
            (@($routes) -join ', ') | Should Be ('/api/apply, /api/apply-pause, /api/apply-resume, /api/apply-stop, /api/browse, /api/dedupe, /api/export-selection, /api/forget-move, /api/keep-in-place, ' +
                '/api/list, /api/live-dups, /api/live-remove, /api/open-folder, /api/photo-open, /api/photo-ticks, /api/prevent-sleep, /api/quit, /api/removal-check, /api/remove-empty, /api/review, /api/save-scan, /api/scan, /api/scan-cancel, ' +
                '/api/scan-pause, /api/settings-ack, /api/testing-data, /api/ticks, /api/update, /api/validate')
            $readOnly = New-Object 'System.Collections.Generic.SortedSet[string]' ([StringComparer]::Ordinal)
            foreach ($route in $script:ReadOnlyRoutes) { [void]$readOnly.Add($route) }
            (@($readOnly) -join ', ') | Should Be ('/api/browse, /api/export-selection, /api/keep-in-place, /api/list, /api/live-dups, /api/open-folder, /api/photo-open, /api/photo-ticks, /api/quit, /api/removal-check, /api/review, ' +
                '/api/save-scan, /api/settings-ack, /api/testing-data, /api/ticks, /api/update, /api/validate')
            $readOnly.IsSubsetOf($routes) | Should Be $true
            (@($routes | Where-Object { -not $readOnly.Contains($_) }) -join ', ') | Should Be '/api/apply, /api/apply-pause, /api/apply-resume, /api/apply-stop, /api/dedupe, /api/forget-move, /api/live-remove, /api/prevent-sleep, /api/remove-empty, /api/scan, /api/scan-cancel, /api/scan-pause'
            # A route the organizer does not know yet counts as a change; a read-only one does not.
            $version = $script:ResultsVersion
            (Get-ApiResponse '/api/not-yet-classified' 'POST' '').Status | Should Be 404
            $script:ResultsVersion | Should Be ($version + 1)
            [void](Get-ApiResponse '/api/validate' 'POST' '{"paths":[]}')
            [void](Get-ApiResponse '/api/settings-ack' 'POST' '')
            $script:ResultsVersion | Should Be ($version + 1)
        }
        It 'gives the organizer''s own callers the full state, and leaves the stored part as it was after a review, a saved copy and a testing zip' {
            & $holdFree
            try {
                Invoke-TestScan $scanAll
                [void](& $stateBody)
                $kept = $script:ResultsPartStore
                $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
                Set-OrganizerPlan ([pscustomobject]@{
                        categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $sorted; skip = $false } })
                        overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                    })
                $review = Get-ReviewSummary
                @($review.Moves).Count | Should BeGreaterThan 0
                [void](Save-ScanCopy)
                [void](New-TestingDataZip $null)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $true
                $kept.Json | Should BeExactly (& $freshPartJson)
                & $stateBody | Should BeExactly (& $freshBody)
                # The full data, the same as a fresh build.
                $full = Get-OrganizerState
                $fresh = Get-OrganizerState (Get-ResultsPart -Fresh)
                foreach ($name in $script:ResultsFields + 'Categories') { (ConvertTo-JsonResponse $full.$name) | Should BeExactly (ConvertTo-JsonResponse $fresh.$name) }
                @($full.Duplicates).Count | Should BeGreaterThan 0
                # No move was started: the review only.
                $script:ApplyJob | Should BeNullOrEmpty
                $script:ReviewedSignature = $null
            } finally { & $freeAgain }
        }
        It 'shows a change to the keep-in-place list at once, and a move under way in every reply' {
            & $holdFree
            try {
                [void](& $stateBody)
                $kept = $script:ResultsPartStore
                $lab = { param($Body) @((ConvertFrom-Json $Body).Items | Where-Object { $_.Path -eq "$organizeDrive\Lab5" -and -not $_.Kind })[0] }
                (& $lab (& $stateBody)).Status | Should Not Be 'stay'
                $reply = (Get-ApiResponse '/api/keep-in-place' 'POST' (ConvertTo-Json -Compress ([pscustomobject]@{ folders = @("$organizeDrive\Lab5"); base = @($script:KeepInPlace) }))).Body
                $item = & $lab $reply
                "$($item.Status): $($item.Reason)" | Should Be "stay: You chose not to move $organizeDrive\Lab5"
                @((ConvertFrom-Json $reply).KeepInPlace) -join '|' | Should Be "$organizeDrive\Lab5"
                $reply | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $true
                # A move under way (made up here, nothing moves): its stage and the bytes copied are in the next reply.
                $copy = @{ Stage = 'copy'; Part = $null; CopiedBytes = [long]1000; CheckedBytes = [long]400; List = @{ Files = @(1, 2, 3); Bytes = [long]5000 }; Index = 1; Current = "$organizeDrive\Lab5\Main.java" }
                $script:ApplyJob = @{ Phase = 'moving'; Entries = @(); Index = 0; Copy = $copy; Pause = $null; Moved = 2; Copied = 0; LeftAlone = 1 }
                $apply = (ConvertFrom-Json (& $stateBody)).Apply
                "$($apply.Phase) $($apply.Moved) $($apply.LeftAlone) $($apply.Copy.Stage) $($apply.Copy.Copied) $($apply.Copy.Checked) $($apply.Copy.Files)" | Should Be 'moving 2 1 copy 1000 400 3'
                $copy.CopiedBytes = [long]3000; $script:ApplyJob.Phase = 'paused'
                $body = & $stateBody
                $apply = (ConvertFrom-Json $body).Apply
                "$($apply.Phase) $($apply.Copy.Copied)" | Should Be 'paused 3000'
                (ConvertFrom-Json $body).CanConfirm | Should Be $false
                $body | Should BeExactly (& $freshBody)
                [object]::ReferenceEquals($script:ResultsPartStore, $kept) | Should Be $true
            } finally {
                $script:ApplyJob = $null
                & $freeAgain
                Sync-KeepInPlace
                [void](Set-KeepInPlace ([pscustomobject]@{ folders = @(); base = @($script:KeepInPlace) }))
            }
            @($script:KeepInPlace).Count | Should Be 0
            # Stopping a scan is not read-only either; here none is running, and the results are put aside.
            $version = $script:ResultsVersion
            (ConvertFrom-Json (Get-ApiResponse '/api/scan-cancel' 'POST' '').Body).Scanned | Should Be $false
            $script:ResultsVersion | Should Be ($version + 1)
        }
    }

    # Testing data after steps 8 to 14: what came since is in the zip only with its names coded, or left out and named in
    # the README. Folders not to move and why items stay, groups blocked by an item in them, profile folders side by
    # side, a switched role, a move to another drive stopped midway and one cut off, a scan stopped, a broken list file,
    # results of an older version, and what writes cut off left in the Data folder.
    Describe 'Testing data: what came since steps 8 to 14 is coded or left out too' {
        $tdArchive = "$moveSrc\Архів Остапа"
        $tdSorted = "$moveDst\Розібране Остапом"
        $tdUtf8 = New-Object System.Text.UTF8Encoding($false)
        # Every name of these tests a person could be told by (a file's without its extension).
        $tdPrivate = @('Лист Олені', 'Заповіт Петренка', 'Весілля Зоряни 2019', 'Документи Ярини', 'Рецепти бабусі', 'Мій план', 'Сімейний архів Петренків', 'Листи від Тараса', 'лист1',
            "Комп'ютер Тараса", 'Мої фото', 'фото1', 'Подорож до Львова', 'Квитки', 'квиток1', 'Архів Остапа', 'Щоденник Остапа', 'Відео з Говерли', 'Записник Остапа',
            'Ігри Ярини', "Ярина's Game", 'save1', 'Розібране Остапом', 'testing-private', (Split-Path -Leaf $runRoot))
        # The serial numbers of the drives here: only their codes (VOL1...) may be in the zip.
        $tdSerials = @(Get-CimInstance Win32_LogicalDisk | ForEach-Object { [string]$_.VolumeSerialNumber } | Where-Object { $_ })
        # A name that is also a word of the organizer's own text is looked for only where it stands as a name.
        $tdOwnWords = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        foreach ($tdWord in [regex]::Matches((Get-OrganizerSourceText $copyRoot), '[\p{L}\p{N}_]+')) { [void]$tdOwnWords.Add($tdWord.Value) }
        # Where any of them turns up, one line each (Find-NamesInZip gives its hits as one array).
        $tdLeaks = {
            param($Texts, [string[]]$Names)
            $words = @($Names | Where-Object { $tdOwnWords.Contains($_) })
            $plain = Find-NamesInZip $Texts @($Names | Where-Object { $words -notcontains $_ })
            $named = Find-NamesInZip $Texts $words -WhereNamed
            return ((@($plain) + @($named)) -join "`n")
        }
        # Each pattern must be found in the text; the ones not found are named.
        $tdMissing = { param([string]$Text, [string[]]$Patterns) (@($Patterns | Where-Object { $Text -notmatch $_ }) -join "`n") }

        It 'codes the folders not to move and why items stay, blocked groups, profile folders, a switched role, and moves to another drive stopped and cut off' {
            # On the move drive: a trip (a folder of its own: one group, moved whole), an archive whose diary is in use
            # during the scan (a group blocked by it, switched to be sorted item by item), and game saves.
            New-TreeFile "$moveSrc\Подорож до Львова" 'Квитки\квиток1.pdf' 5101; New-TreeFile "$moveSrc\Подорож до Львова" 'Лист Олені.txt' 5001
            New-TreeFile $tdArchive 'Щоденник Остапа.txt' 5102; New-TreeFile $tdArchive 'Відео з Говерли.mp4' 5103 400000; New-TreeFile $tdArchive 'Записник Остапа.txt' 5104
            New-TreeFile "$moveSrc\Ігри Ярини" "Saved Games\Ярина's Game\save1.sav" 5105
            [void][IO.Directory]::CreateDirectory($tdSorted)
            $tdCoder = New-NameCoder
            (@($tdPrivate | Where-Object { $tdCoder.IsReadable($_) }) -join ',') | Should Be ''
            # The folders not to move, set before the scan: its keeper choice uses them.
            Sync-KeepInPlace
            [void](Set-KeepInPlace ([pscustomobject]@{ folders = @("$tdDrive\Документи Ярини", "$tdDrive\Сімейний архів Петренків\Листи від Тараса"); base = @($script:KeepInPlace) }))
            $tdLock = [IO.File]::Open("$tdArchive\Щоденник Остапа.txt", 'Open', 'ReadWrite', 'None')
            try { Invoke-TestScan @("$moveSrc\Подорож до Львова", "$moveSrc\Ігри Ярини\Saved Games", "$tdDrive\", $tdArchive) } finally { $tdLock.Dispose() }
            # What the scan found: a copy in a kept folder, two groups that cannot move and why, the profile folders, the old PC.
            $tdRow = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq "$tdDrive\Документи Ярини\Рецепти бабусі.pdf" }).Count })[0]
            @($tdRow.Members | Where-Object { $_.KeptIn -eq "$tdDrive\Документи Ярини" }).Count | Should Be 1
            $tdGroups = @{}
            foreach ($tdTop in $script:GroupTops) { $tdGroups[[string]$tdTop.Path] = $tdTop }
            $tdGroups[$tdArchive].UnsafeReason | Should Be 'Holds an item that was left out of the scan, Щоденник Остапа.txt: File is in use'
            $tdGroups["$moveSrc\Ігри Ярини\Saved Games"].UnsafeReason | Should Match "^Holds an item that is never moved, Ярина's Game: Game data in Saved Games"
            $tdGroups["$tdDrive\"].Name | Should Be "Profile folders from $tdLetter"
            @($script:InstallRoots) -contains "$tdDrive\Комп'ютер Тараса" | Should Be $true
            # The archive is sorted item by item (its role is saved in roles.json); everything goes to one folder on the other drive.
            $tdRoles = @([pscustomobject]@{ path = $tdArchive; role = 'container' })
            Set-OrganizerPlan ([pscustomobject]@{ roles = $tdRoles })
            Test-Path -LiteralPath (Join-Path $script:ResultsPath 'roles.json') | Should Be $true
            $tdPlan = [pscustomobject]@{ categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $tdSorted; skip = $false } }); overrides = @(); skips = @(); roles = $tdRoles }
            Set-OrganizerPlan $tdPlan
            $tdPlan.overrides = @(@((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' }) | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } })
            Set-OrganizerPlan $tdPlan
            $tdState = Get-OrganizerState
            $tdState.AskCount | Should Be 0
            $tdWhy = { param([string]$Path) $item = @($tdState.Items | Where-Object { $_.Path -eq $Path -and $_.Kind -ne 'profiles' })[0]; "$($item.Status): $($item.Reason)" }
            & $tdWhy "$tdDrive\Документи Ярини" | Should Be "stay: You chose not to move $tdDrive\Документи Ярини"
            & $tdWhy "$tdDrive\Документи Ярини.zip" | Should Be "stay: Stays with the folder 'Документи Ярини' next to it"
            & $tdWhy "$tdDrive\Сімейний архів Петренків" | Should Be "stay: Holds $tdDrive\Сімейний архів Петренків\Листи від Тараса, which you chose not to move"
            $tdMoves = @((Get-ReviewSummary).Moves | ForEach-Object { $_.Name })
            foreach ($tdName in 'Подорож до Львова', 'Відео з Говерли.mp4', 'Записник Остапа.txt') { "$tdName $($tdMoves -contains $tdName)" | Should Be "$tdName True" }
            # Moved one smallest piece at a time, and stopped while the video is being copied: what was copied of it goes
            # to _to_delete, the diary's notebook after it is not moved.
            Start-ApplyJob
            $script:CopyChunkBytes = 64KB; $script:MoveSliceMs = 0
            try {
                $tdSteps = 0; $tdStopped = $false
                while ((Test-ApplyRunning) -and $tdSteps -lt 5000) {
                    $tdCopy = $script:ApplyJob.Copy
                    if (-not $tdStopped -and $tdCopy -and $tdCopy.Source -eq "$tdArchive\Відео з Говерли.mp4" -and $tdCopy.Part -and $tdCopy.Part.Pos -gt 0) { Stop-ApplyJob; $tdStopped = $true }
                    [void](Invoke-ApplyStep); $tdSteps++
                }
            } finally { $script:CopyChunkBytes = 1MB; $script:MoveSliceMs = 150 }
            $tdStopped | Should Be $true
            $script:ApplyJob.Phase | Should Be 'done'
            $tdLog = [IO.File]::ReadAllText($script:LogPath)
            $tdLog | Should Match ([regex]::Escape("Folder made for the profile folders that move together: $tdSorted\Profile folders from $tdLetter"))
            $tdLog | Should Match ([regex]::Escape("The list of folders to scan follows the folder that moved: $moveSrc\Подорож до Львова -> $tdSorted\Подорож до Львова"))
            $tdLog | Should Match ([regex]::Escape("Left alone (you stopped moving): $tdArchive\Відео з Говерли.mp4"))
            $tdLog | Should Match ([regex]::Escape("Not moved (stopped): $tdArchive\Записник Остапа.txt"))
            # A move cut off by a crash: what the next start finds and tells. Then a move under way, its record left for the zip.
            $tdCut = "$tdSorted\.organizer-moving-20261222-010000-Щоденник Остапа.txt"
            [IO.File]::WriteAllText($tdCut, 'part')
            Write-MoveJournal @{ Source = "$tdArchive\Щоденник Остапа.txt"; Target = "$tdSorted\Щоденник Остапа.txt"; Temp = $tdCut; Started = '2026-12-22T01:00:00' } 'copy'
            Read-InterruptedMove
            $script:MoveNote | Should Match ([regex]::Escape("The original, then what was copied: $tdArchive\Щоденник Остапа.txt | $tdCut"))
            Write-MoveJournal @{ Source = "$tdArchive\Записник Остапа.txt"; Target = "$tdSorted\Записник Остапа.txt"; Temp = "$tdSorted\.organizer-moving-20261222-010500-Записник Остапа.txt"; Started = '2026-12-22T01:05:00' } 'copy'

            $tdZip = New-TestingDataZip ([pscustomobject]@{ UserAgent = 'test'; PageErrors = @("TypeError while showing $tdArchive\Записник Остапа.txt") })
            $tdTexts = Read-ZipTexts $tdZip.Path
            $tdEntries = @($tdTexts.Keys)
            (@('data/keep-in-place.json', 'data/keep-in-place.json.bak', 'data/moving.json', 'data/results/roles.json', 'data/results/meta.json', 'data/results/members.tsv') | Where-Object { $tdEntries -notcontains $_ }) -join ',' | Should Be ''
            @($tdEntries | Where-Object { $_ -match '^reports/Decisions-Moves-\d{8}-\d{6}\.csv$' }).Count | Should BeGreaterThan 0
            # No name of the tester, no serial number of a drive, no user or computer name: in any entry, in any form.
            & $tdLeaks $tdTexts $tdPrivate | Should BeNullOrEmpty
            (Find-NamesInZip $tdTexts (@($tdSerials) + @($env:USERNAME, $env:COMPUTERNAME)) -AnyCase) -join "`n" | Should BeNullOrEmpty
            # Only names are coded: what the organizer says around them stays readable.
            $tdAll = $tdTexts.Values -join "`n"
            & $tdMissing $tdAll @(
                "Folder made for the profile folders that move together: [A-Z]:\\N\d+\\Profile folders from $tdLetter"
                # (A known name is coded wherever it stands as a word: the games fixture has a folder named Profile.)
                '(Profile|N\d+) folders side by side on a drive \(Desktop, Documents, Pictures\) are one group'
                'Holds an item that was left out of the scan, N\d+\.txt: File is in use'
                'Holds an item that is never moved, N\d+: Game data in Saved Games'
                'Folders not to move changed; added: "[A-Z]:\\N\d+(\\N\d+)?", "[A-Z]:\\N\d+(\\N\d+)?"'
                'You chose not to move [A-Z]:\\N\d+'
                'Holds [A-Z]:\\N\d+\\N\d+, which you chose not to move'
                "Stays with the folder 'N\d+' next to it"
                'Moved to another drive \(copied and checked; the original was moved to _to_delete on its drive\): [A-Z]:\\N\d+ -> [A-Z]:\\N\d+\\N\d+; the original is now at [A-Z]:\\_to_delete\\\d{8}-\d{6}\\N\d+'
                'The list of folders to scan follows the folder that moved: [A-Z]:\\N\d+ -> [A-Z]:\\N\d+\\N\d+'
                "move '[A-Z]:\\N\d+\\N\d+' back to '[A-Z]:\\N\d+' \(the original is also in [A-Z]:\\_to_delete\\\d{8}-\d{6}\\N\d+\)"
                'Left alone \(you stopped moving\): [A-Z]:\\N\d+\\N\d+\.mp4'
                'What was copied of it was moved to _to_delete: [A-Z]:\\N\d+\\\.organizer-moving-\d{8}-\d{6}-N\d+\.mp4 -> [A-Z]:\\_to_delete\\'
                'Not moved \(stopped\): [A-Z]:\\N\d+\\N\d+\.txt'
                'Interrupted move found \(started 2026-12-22T01:00:00\)\. A move to another drive was cut off while copying\..*: [A-Z]:\\N\d+\\N\d+\.txt \| [A-Z]:\\N\d+\\\.organizer-moving-20261222-010000-N\d+\.txt'
                '\t[A-Z]: VOL\d+\t'
                '"[A-Z]: VOL\d+"'
                # The folder a copy is kept in, the next-to-last column of members.tsv (the last, the cloud provider, is empty here).
                '(?m)\t[A-Z]:\\N\d+\t\r?$') | Should Be ''
            # The saved results: the Windows installation met, the folders not to move, the groups and why they cannot move.
            $tdMeta = $tdTexts['data/results/meta.json'] | ConvertFrom-Json
            (@($tdMeta.InstallRoots) -join '|') | Should Match '^[A-Z]:\\N\d+$'
            @($tdMeta.KeepInPlace | Where-Object { $_ -match '^[A-Z]:\\N\d+(\\N\d+)?$' }).Count | Should Be 2
            @($tdMeta.Groups | Where-Object { $_.UnsafeReason -match '^Holds an item that was left out of the scan, N\d+\.txt: File is in use$' }).Count | Should Be 1
            @(($tdTexts['data/results/roles.json'] | ConvertFrom-Json).Roles | Where-Object { $_.Path -match '^[A-Z]:\\N\d+$' -and $_.Role -eq 'container' }).Count | Should Be 1
            ($tdTexts['data/moving.json'] | ConvertFrom-Json).Temp | Should Match '^[A-Z]:\\N\d+\\\.organizer-moving-20261222-010500-N\d+\.txt$'
            # What the page shows besides the results, in run-info.json and the README.
            $tdInfo = $tdTexts['run-info.json'] | ConvertFrom-Json
            $tdInfo.State.MoveNote | Should Match 'cut off while copying.*: [A-Z]:\\N\d+\\N\d+\.txt \| [A-Z]:\\N\d+\\\.organizer-moving-20261222-010000-N\d+\.txt$'
            @($tdInfo.State.KeepInPlace | Where-Object { $_ -match '^[A-Z]:\\N\d+(\\N\d+)?$' }).Count | Should Be 2
            $tdInfo.State.Moving.Phase | Should Be 'done'
            # Prevent sleep: off, with nothing running (the move is done).
            "$($tdInfo.State.PreventSleep.On) $($tdInfo.State.PreventSleep.Active) '$($tdInfo.State.PreventSleep.Work)'" | Should Be "False False ''"
            $tdInfo.Browser.PageErrors[0] | Should Match '^TypeError while showing [A-Z]:\\N\d+\\N\d+\.txt$'
            $tdReadme = $tdTexts['README.txt']
            $tdReadme | Should Match 'Folders not to move: 2\r?\n'
            $tdReadme | Should Match 'Move cut off: A move to another drive was cut off while copying'
            # The key turns each serial number's code back, and each code in the files is one of the key's.
            $tdKey = [IO.File]::ReadAllText($tdZip.KeyPath)
            (@($tdSerials | Where-Object { $tdKey -notmatch "(?m)^VOL\d+\t$_\r?$" }) -join ',') | Should Be ''
            $tdVols = @(@($tdEntries | Where-Object { $_ -ne 'README.txt' }) | ForEach-Object { [regex]::Matches($tdTexts[$_], 'VOL\d+') } | ForEach-Object { $_.Value } | Sort-Object -Unique)
            $tdVols.Count | Should BeGreaterThan 0
            (@($tdVols | Where-Object { $tdKey -notmatch "(?m)^$_\t[0-9A-Fa-f]{8}\r?$" }) -join ',') | Should Be ''
        }
        It 'codes names only the words around them point at, short names in quotes, a serial number, the words outside the strings of a broken JSON file and an icon written as an entity' {
            $tdCoder = New-NameCoder
            [void]$tdCoder.AddForced('Ян', $null)
            $tdCoder.LearnPath("$tdDrive\Олена Ковальчук")
            $tdCoder.Learn('ОП')
            # Why a folder is one game or project: the file or folder named there is in no path.
            $tdLines = @('Project (has Остапів облік.sln)', 'Game (has a Ярина Quest_Data folder next to its program)')
            foreach ($tdLine in $tdLines) { $tdCoder.LearnText($tdLine, $true) }
            $tdCoder.Code($tdLines[0]) | Should Match '^Project \(has N\d+(\.sln)?\)$'
            $tdCoder.Code($tdLines[1]) | Should Match '^Game \(has a N\d+ folder next to its program\)$'
            # A name of two letters is coded where quotes or brackets hold it, a tester's word and a known name alike.
            $tdCoder.Code("Owner: 'Ян', (ОП)") | Should Match "^Owner: 'N\d+', \(N\d+\)$"
            # A name after an icon, as the report shows a folder, and the same icon written as an entity in a page.
            $tdCoder.Code('📁 Олена Ковальчук') | Should Match '^📁 N\d+$'
            $tdCoder.CodeHtml('<td>&#128193; Олена Ковальчук</td>') | Should Not Match 'Олена|Ковальчук'
            # A serial number in a table's Volume field, and the same number elsewhere in any case.
            $tdTableRow = "a`tF: 0BADF00D`tb"
            $tdCoder.LearnFields($tdTableRow)
            $tdCoder.Code($tdTableRow) | Should Match '^a\tF: VOL\d+\tb$'
            $tdCoder.Code('serial 0badf00d') | Should Match '^serial VOL\d+$'
            # A JSON file broken by hand: its comments and bare words are coded, JSON's own words and numbers are not.
            $tdBroken = Join-Path $runRoot 'td-broken.json'
            try {
                [IO.File]::WriteAllText($tdBroken, "{`n  // Папки Олени`n  `"Folders`": [ Секрети, true, 12 ]`n}", $tdUtf8)
                $tdCoder.LearnFile($tdBroken, 'json')
                $tdStream = New-Object IO.MemoryStream
                $tdCoder.CodeFile($tdBroken, 'json', $tdStream)
                $tdUtf8.GetString($tdStream.ToArray()) | Should Match '// N\d+ N\d+\r?\n  "Folders": \[ N\d+, true, 12 \]'
            } finally { if ([IO.File]::Exists($tdBroken)) { [IO.File]::Delete($tdBroken) } }
            # A known name in any case, Latin and Cyrillic; the organizer's own word in lower case stays its word.
            $tdCoder.LearnPath("$tdDrive\olenka")
            $tdCoder.LearnPath("$tdDrive\оксана коваль")
            $tdCoder.LearnPath("$tdDrive\Games\Profile")
            $tdCoder.Code('Olenka said OLENKA and olenka') | Should Match '^N\d+ said N\d+ and N\d+$'
            $tdCoder.Code('Оксана Коваль, ОКСАНА КОВАЛЬ') | Should Match '^N\d+, N\d+$'
            $tdCoder.Code('Folder made for the profile folders that move together') | Should Be 'Folder made for the profile folders that move together'
            # A language and region name stays readable, also when a program's folder of translations has it ("en-us").
            $tdCoder.LearnPath("$tdDrive\Games\Квест Оксани\en-us\strings.txt")
            $tdCoder.Code('Windows display en-US, formats uk-UA') | Should Be 'Windows display en-US, formats uk-UA'
            # The profile folders listed without their paths: the organizer's list stays readable, any other name is coded.
            $tdProfiles = "Profile folders side by side on $tdDrive\ (Desktop, Olenka Docs, Pictures): they move together into one new folder"
            $tdCoder.LearnText($tdProfiles, $false)
            $tdCoder.Code($tdProfiles) | Should Match '^N\d+ folders side by side on [A-Z]:\\ \(Desktop, N\d+, Pictures\): they move together into one new folder$'
            # A disk's model: the maker's, never the name a virtual or pooled disk was given; a disk with only a name of
            # its own has it coded, wherever it turns up in any case; a plain one ("Disk") leaves the organizer's words.
            (Get-DiskModel ([pscustomobject]@{ BusType = 17; Model = 'Samsung SSD 970 EVO'; FriendlyName = 'Samsung SSD 970 EVO' })).Model | Should Be 'Samsung SSD 970 EVO'
            (Get-DiskModel ([pscustomobject]@{ BusType = 16; Model = 'Storage Space'; FriendlyName = 'Пул Оксани' })).Model | Should Be 'Storage Spaces disk'
            (Get-DiskModel ([pscustomobject]@{ BusType = 15; Model = 'Virtual Disk'; FriendlyName = 'Диск Оксани' })).Model | Should Be 'virtual disk'
            $tdNamed = Get-DiskModel ([pscustomobject]@{ BusType = 7; Model = ''; FriendlyName = 'Флешка Оксани' })
            "$($tdNamed.Model) $($tdNamed.ModelIsName)" | Should Be 'Флешка Оксани True'
            $tdDisks = @([pscustomobject]([ordered]@{ Drive = 'E:\'; Model = 'Флешка Оксани'; ModelIsName = $true }), [pscustomobject]([ordered]@{ Drive = 'C:\'; Model = 'Samsung SSD 970 EVO' }))
            Hide-DriveNames $tdCoder $tdDisks
            $tdCoder.CodeJson((ConvertTo-Json -InputObject $tdDisks -Compress), $true) | Should Match '^\[\{"Drive":"E:\\\\","Model":"N\d+"\},\{"Drive":"C:\\\\","Model":"Samsung SSD 970 EVO"\}\]$'
            $tdCoder.Code('флешка оксани is full') | Should Match '^N\d+ is full$'
            Hide-DriveNames $tdCoder @([pscustomobject]([ordered]@{ Drive = 'F:\'; Model = 'Disk'; ModelIsName = $true }))
            $tdCoder.Code('a virtual disk or a Storage Spaces disk') | Should Be 'a virtual disk or a Storage Spaces disk'
            # Removal lines from a log no other file knows (step 15 and older): every name coded, the file name on its
            # own too, a name of two letters and a name that is a word of the organizer's; its words kept.
            $tdRemoval = @(
                "Left alone (the kept copy '$tdDrive\Зоряна\фото Зоряни.jpg' is missing or changed, so nothing more in this group is removed): $tdDrive\Копія\фото Зоряни.jpg"
                "Moved to Recycle Bin: $tdDrive\Копія\Ді  | undo: restore 'Ді' from the Recycle Bin (it goes back to $tdDrive\Копія\Ді)"
                "WARNING: the kept copy '$tdDrive\Зоряна\report' is gone after this removal; restore 'report' from the Recycle Bin"
                # Where a link really leads (a path no other file knows), and names Windows quotes in an error.
                "Left alone (It is really at $tdDrive\Оксана\Таємні папери\Звіт Оксани.docx, through a link: Drive is not a fixed drive): $tdDrive\Посилання Оксани\Звіт Оксани.docx"
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Access to the path 'Таємні нотатки' is denied.); scan again before you remove more: $tdDrive\Оксана\лист2.txt"
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Could not find file 'Ярина's Game.sav'.); scan again before you remove more: $tdDrive\Оксана\save.sav"
                # A copy on a boot or recovery partition that a removal was asked for (names known from nowhere else).
                "'$tdDrive\Резерв Петра\Звіт Петра.docx' cannot be removed: on a boot or recovery partition: never removed."
                # Paths Windows quotes in an error, the file named only there.
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Cannot find path '$tdDrive\Квіти Петра\чернетка.tmp' because it does not exist.); scan again before you remove more: $tdDrive\Квіти Петра\лист3.txt"
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Access to the path '$tdDrive\Нотатки Петра\копія.tmp' is denied.); scan again before you remove more: $tdDrive\Нотатки Петра\лист4.txt"
                # The file to restore named otherwise than the kept copy; a quoted name with quotes of its own.
                "WARNING: the kept copy '$tdDrive\Петро\Дід (1).jpg' is gone after this removal; restore 'Дідусь Петра.jpg' from the Recycle Bin"
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Could not find file 'Rock 'n' Roll Петра.mp3'.); scan again before you remove more: $tdDrive\Петро\пісня.mp3")
            foreach ($tdLine in $tdRemoval) { $tdCoder.LearnText($tdLine, $false) }
            $tdCoder.Code($tdRemoval[0]) | Should Match "^Left alone \(the kept copy '[A-Z]:\\N\d+\\N\d+\.jpg' is missing or changed, so nothing more in this group is removed\): [A-Z]:\\N\d+\\N\d+\.jpg$"
            $tdCoder.Code($tdRemoval[1]) | Should Match "^Moved to Recycle Bin: [A-Z]:\\N\d+\\N\d+  \| undo: restore 'N\d+' from the Recycle Bin \(it goes back to [A-Z]:\\N\d+\\N\d+\)$"
            $tdCoder.Code($tdRemoval[2]) | Should Match "^WARNING: the kept copy '[A-Z]:\\N\d+\\N\d+' is gone after this removal; restore 'N\d+' from the Recycle Bin$"
            $tdCoder.Code($tdRemoval[3]) | Should Match '^Left alone \(It is really at [A-Z]:\\N\d+\\N\d+\\N\d+\.docx, through a link: Drive is not a fixed drive\): [A-Z]:\\N\d+\\N\d+\.docx$'
            $tdCoder.Code($tdRemoval[4]) | Should Match "\(Access to the path 'N\d+' is denied\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.txt$"
            $tdCoder.Code($tdRemoval[5]) | Should Match "\(Could not find file 'N\d+\.sav'\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.sav$"
            $tdCoder.Code($tdRemoval[6]) | Should Match "^'[A-Z]:\\N\d+\\N\d+\.docx' cannot be removed: on a boot or recovery partition: never removed\.$"
            $tdCoder.Code($tdRemoval[7]) | Should Match "\(Cannot find path '[A-Z]:\\N\d+\\N\d+\.tmp' because it does not exist\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.txt$"
            $tdCoder.Code($tdRemoval[8]) | Should Match "\(Access to the path '[A-Z]:\\N\d+\\N\d+\.tmp' is denied\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.txt$"
            $tdCoder.Code($tdRemoval[9]) | Should Match "^WARNING: the kept copy '[A-Z]:\\N\d+\\N\d+( \(1\))?\.jpg' is gone after this removal; restore 'N\d+\.jpg' from the Recycle Bin$"
            $tdCoder.Code($tdRemoval[10]) | Should Match "\(Could not find file 'N\d+\.mp3'\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.mp3$"
            # A name learned with capitals is coded in lower case too, and a capitalized name that is also a word the
            # organizer uses (Mark, a page's "mark") in any case; the organizer's own words in lower case or capitals,
            # spelled its way, stay when a folder has their name in another case.
            $tdCoder.LearnPath("$tdDrive\Olena\Warning\Left")
            $tdCoder.LearnPath("$tdDrive\mark\x.txt")
            $tdCoder.Code('The folder olena was looked at') | Should Match '^The folder N\d+ was looked at$'
            $tdCoder.Code('Photos from Mark') | Should Match '^Photos from N\d+$'
            $tdCoder.Code('WARNING: the folder was left alone') | Should Be 'WARNING: the folder was left alone'
            # A folder typed without its drive, quoted in the organizer's own error.
            $tdTyped = "Request /scan failed: Invalid scan folder 'Ганна Сидоренко': Scan folder does not exist or cannot be opened: Ганна Сидоренко"
            $tdCoder.LearnText($tdTyped, $false)
            $tdCoder.Code($tdTyped) | Should Match "^Request /scan failed: Invalid scan folder 'N\d+': Scan folder does not exist or cannot be opened: N\d+$"
            # Names Windows quotes after other words of an error, also in .NET's double quotes.
            $tdVerbs = @(
                "WARNING: could not move it (Cannot create 'Тарасові нотатки' because a file or folder with the same name already exists.): $tdDrive\Тарас\лист5.txt"
                "WARNING: could not move it (Cannot rename because item at 'Олексин архів' does not exist.): $tdDrive\Олекса\лист6.txt"
                "WARNING: could not move it (Cannot create `"Олексин архів 2`" because a file or directory with the same name already exists.): $tdDrive\Олекса\лист7.txt"
                "WARNING: could not move it (Cannot copy 'Фото Ірини.jpg' to 'Резерв Ірини' because the disk is full.): $tdDrive\Ірина\лист8.txt")
            foreach ($tdLine in $tdVerbs) { $tdCoder.LearnText($tdLine, $false) }
            $tdCoder.Code($tdVerbs[0]) | Should Match "\(Cannot create 'N\d+' because a file or folder with the same name already exists\.\): [A-Z]:\\N\d+\\N\d+\.txt$"
            $tdCoder.Code($tdVerbs[1]) | Should Match "\(Cannot rename because item at 'N\d+' does not exist\.\): [A-Z]:\\N\d+\\N\d+\.txt$"
            $tdCoder.Code($tdVerbs[2]) | Should Match '\(Cannot create "N\d+" because a file or directory with the same name already exists\.\): [A-Z]:\\N\d+\\N\d+\.txt$'
            $tdCoder.Code($tdVerbs[3]) | Should Match "\(Cannot copy 'N\d+\.jpg' to 'N\d+' because the disk is full\.\): [A-Z]:\\N\d+\\N\d+\.txt$"
            # A word that is only a name in the organizer's code (a variable, a class of its page) is not one of its words.
            $tdCoder.LearnPath("$tdDrive\x\Member")
            $tdCoder.LearnPath("$tdDrive\Max")
            $tdCoder.Code('a member of the group, the max size, MAX') | Should Match '^a N\d+ of the group, the N\d+ size, N\d+$'
            # A chosen folder inside a game, program or project: the unit's reason stays readable.
            $tdInside = "The chosen folder $tdDrive\Ігри\Гра Тараса\Моди Тараса is inside the game (has steam_api.dll) at $tdDrive\Ігри\Гра Тараса: it is searched for duplicates, but nothing in it is moved or removed."
            $tdCoder.LearnText($tdInside, $false)
            $tdCoder.Code($tdInside) | Should Match '^The chosen folder [A-Z]:\\Ігри\\N\d+\\N\d+ is inside the game \(has steam_api\.dll\) at [A-Z]:\\Ігри\\N\d+: it is searched for duplicates, but nothing in it is moved or removed\.$'
            $tdCoder.Code("inside a running program or installed app ($tdDrive\Tools\Bohdan's Tool (x64)): never removed") | Should Match '^inside a running program or installed app \([A-Z]:\\Tools\\N\d+\): never removed$'
            # A path an error closes with "'." right before "): " keeps its quote and its code; a Windows folder that could
            # not be looked up and the temporary file of a failed Add-Type (the user's own folder) read as they should.
            $tdEmpty = "Empty folder left alone (Could not find a part of the path '$tdDrive\Фото Оксани\Зникла Ганни'.): $tdDrive\Фото Оксани\Зникла Ганни"
            $tdCoder.LearnText($tdEmpty, $false)
            $tdCoder.Code($tdEmpty) | Should Match "^Empty folder left alone \(Could not find a part of the path '[A-Z]:\\(N\d+)\\(N\d+)'\.\): [A-Z]:\\\1\\\2$"
            $tdLookup = "WARNING: Real-path lookup is not available (the Windows folder $tdDrive\Windows could not be looked up): nothing is removed or moved, and links are not recognised."
            $tdCoder.LearnText($tdLookup, $false)
            $tdCoder.Code($tdLookup) | Should Be $tdLookup
            $tdAddType = "WARNING: Real-path lookup is not available (c:\Users\$([Environment]::UserName)\AppData\Local\Temp\ab12cd34.0.cs(1) : The name 'handle' does not exist in the current context): nothing is removed or moved, and links are not recognised."
            $tdCoder.LearnText($tdAddType, $false)
            $tdCoder.Code($tdAddType) | Should Match "^WARNING: Real-path lookup is not available \(c:\\Users\\USER\\AppData\\Local\\Temp\\N\d+ : The name 'handle' does not exist in the current context\): nothing is removed or moved, and links are not recognised\.$"
            # A quoted name with "' from " or "' to " in it (a plural's apostrophe) stays one name, here and in every path.
            $tdPlural = @(
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Could not find file 'Kids' from Olena.docx'.); scan again before you remove more: $tdDrive\Документи Олени\Kids' from Olena.docx"
                "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (Cannot remove 'Parents' to Ivanka' because it is not empty.); scan again before you remove more: $tdDrive\Документи Олени\лист9.txt")
            foreach ($tdLine in $tdPlural) { $tdCoder.LearnText($tdLine, $false) }
            $tdCoder.Code($tdPlural[0]) | Should Match "\(Could not find file 'N\d+\.docx'\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.docx$"
            $tdCoder.Code($tdPlural[1]) | Should Match "\(Cannot remove 'N\d+' because it is not empty\.\); scan again before you remove more: [A-Z]:\\N\d+\\N\d+\.txt$"
            # Other words of an error before a quoted name, and the name after "into".
            foreach ($tdVerb in 'move', 'delete', 'overwrite', 'replace', 'open') {
                $tdLine = "Could not $tdVerb 'Тарасів файл $tdVerb.txt' because it is in use."
                $tdCoder.LearnText($tdLine, $false)
                $tdCoder.Code($tdLine) | Should Match "^Could not $tdVerb 'N\d+\.txt' because it is in use\.$"
            }
            $tdInto = "Cannot move 'Звіт Тараса.docx' into 'Архів Тараса' because the folder is full."
            $tdCoder.LearnText($tdInto, $false)
            $tdCoder.Code($tdInto) | Should Match "^Cannot move 'N\d+\.docx' into 'N\d+' because the folder is full\.$"
            $tdFrom = "Cannot copy 'Звіт Олени.txt' from 'Архів Петра' because the disk is full."
            $tdCoder.LearnText($tdFrom, $false)
            $tdCoder.Code($tdFrom) | Should Match "^Cannot copy 'N\d+\.txt' from 'N\d+' because the disk is full\.$"
            $tdPhotoSet = "The chosen folder $tdDrive\Фото\Літо з Ганною\День 1 is inside the photo set ('Літо з Ганною') at $tdDrive\Фото\Літо з Ганною: it is searched for duplicates, but nothing in it is moved or removed."
            $tdCoder.LearnText($tdPhotoSet, $false)
            $tdCoder.Code($tdPhotoSet) | Should Match "^The chosen folder [A-Z]:\\Фото\\(N\d+)\\N\d+ is inside the photo set \('\1'\) at [A-Z]:\\Фото\\\1: it is searched for duplicates, but nothing in it is moved or removed\.$"
            # The organizer's own words come only from what it writes: not from the code in a string, a script's comments,
            # classes, class lists, keys and ${...}, a style, a pattern, an HTTP header or C#; and they are worked out again
            # when the file changes.
            $tdWordsFile = Join-Path $runRoot 'own-words-probe.ps1'
            $tdWordsLines = @(
                '$a = "Moved $($zulu.Name) to the bin"'
                '$b = ''flex-basis:100%;margin:4px 0 0'''
                '$c = ''\d{3}(yankee|xray)\w*'''
                '$e = " <span class=hotel>LOCKED: $($x.Reason)</span> &ldquo;(paused)&rdquo;"'
                '$f = ''under Reports\\Baselines, for comparing later. Nothing is overwritten.'''
                '$g = @(''uniformx?'', ''runx();'', ''^\d\d deltax'', ''\bechox charliex'', ''HKLM:\SOFTWARE\Golfx Hotelx'')'
                '$h = "HTTP/1.1 $s`r`nX-Content-Type-Options: gammaq"'
                '$i = ''text/html; charset=utf-8'''
                'Add-Type -MemberDefinition ''[DllImport("kernel32.dll")] public static extern uint Whiskey(uint victor);'' -Name P -Namespace Q'
                '$page = @'''
                '<!doctype html><html><head><style>.tango{color:red}</style></head><body><p class="sierra" title="romeo label">quebec text</p>'
                '<SCRIPT>'
                '// papa comment'
                'const x = h(''oscar'', { class: ''november'' }, `mike ${lima} words`, ''kilo juliet'');'
                '''use strict''; const y = h(''div'', { id: ''z'', class: on ? ''alphaq betaq'' : ''deltaq'', text: ''kilo'' }); el.className = ''epsilonq zetaq'';'
                '</SCRIPT></body></html>'
                '''@')
            [IO.File]::WriteAllText($tdWordsFile, ($tdWordsLines -join "`n"), $tdUtf8)
            $tdWords = Get-OrganizerWordsText $tdWordsFile
            foreach ($tdWord in 'Moved', 'bin', 'LOCKED', 'paused', 'Baselines', 'overwritten', 'romeo', 'label', 'quebec', 'mike', 'words', 'kilo', 'juliet') { $tdWords | Should Match "\b$tdWord\b" }
            foreach ($tdWord in 'zulu', 'Name', 'Reason', 'hotel', 'ldquo', 'uniformx', 'runx', 'deltax', 'charliex', 'HKLM', 'Golfx', 'Hotelx', 'HTTP', 'gammaq', 'charset', 'use', 'strict', 'alphaq', 'betaq', 'epsilonq', 'zetaq', 'flex', 'margin', 'yankee', 'xray', 'Whiskey', 'victor', 'kernel32', 'tango', 'sierra', 'papa', 'oscar', 'november', 'lima') { $tdWords | Should Not Match "\b$tdWord\b" }
            [IO.File]::WriteAllText($tdWordsFile, '$d = ''foxtrot echo''', $tdUtf8)
            [IO.File]::SetLastWriteTimeUtc($tdWordsFile, [DateTime]::UtcNow.AddMinutes(1))
            Get-OrganizerWordsText $tdWordsFile | Should Be "'foxtrot echo'"
            # The organizer's own files (step 19): each whole file name and its place in the organizer's folder stay
            # readable, not the bare words: a tester's own folder named Scan or web is hidden like any other.
            $tdParts = New-NameCoder
            foreach ($tdWord in 'Settings', 'Protection', 'Storage', 'Scan', 'Duplicates', 'Organize', 'TesterZip', 'Server', 'OrganizerJson', 'index', 'csharp', 'web') { $tdParts.IsReadable($tdWord) | Should Be $false }
            foreach ($tdWord in 'Scan.ps1', 'Duplicates-Removal.ps1', 'OrganizerNameCoder.cs', 'index.html') { $tdParts.IsReadable($tdWord) | Should Be $true }
            $tdParts.LearnPath("$tdDrive\Робота\Scan\a.txt")
            $tdParts.LearnPath("$tdDrive\Робота\web\b.txt")
            $tdParts.Code("$tdDrive\Робота\Scan\a.txt; $tdDrive\Робота\web\b.txt") | Should Match '^[A-Z]:\\N\d+\\N\d+\\a\.txt; [A-Z]:\\N\d+\\N\d+\\b\.txt$'
            $tdParts.Code("At $copyRoot\src\Scan.ps1:120 char:9") | Should Match '\\src\\Scan\.ps1:120 char:9$'
            # Only where it stands whole: a tester's "Ганна web\index.html" or "web\index.html - Ганна.txt" is coded, while
            # the organizer's own place stays readable in any case and after a compiler's line number.
            foreach ($tdOwn in @("$tdDrive\Сайти\Ганна web\index.html", "$tdDrive\Сайти\Петро-src\Settings.ps1", "$tdDrive\Сайти\web\index.html - Ганна.txt", "$tdDrive\Сайти\web\index.html (Петро).txt")) {
                $tdOne = New-NameCoder
                $tdOne.LearnPath($tdOwn)
                $tdOne.LearnText("Scanned: $tdOwn", $false)
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match 'Ганн|Петр'
            }
            $tdParts.LearnPath("$tdDrive\Робота\csharp\x.cs")
            $tdParts.Code("c:\x\csharp\organizerphysical.cs(15) : Invalid expression term ';'") | Should Match '\\csharp\\organizerphysical\.cs\(15\) : Invalid'
            $tdParts.Code("c:/x/csharp/OrganizerPhysical.cs(15,9) : Invalid expression term ';'") | Should Match '/csharp/OrganizerPhysical\.cs\(15,9\) : Invalid'
            $tdParts.Code("c:\x\csharp\OrganizerPhysical.cs(1234,567) : Invalid expression term ';'") | Should Match '\\csharp\\OrganizerPhysical\.cs\(1234,567\) : Invalid'
            # A compiler's line has at most 4 digits (0-9 only): a longer number in brackets after a place is the tester's.
            foreach ($tdOwn in @("$tdDrive\Сайти\web\index.html(12345)", "$tdDrive\Сайти\web\index.html(１２３４)", "$tdDrive\Сайти\src\Scan.ps1(15,1234)", "$tdDrive\Сайти\web\index.html(15,１２３)")) {
                $tdOne = New-NameCoder
                $tdOne.LearnPath($tdOwn)
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match '12345|１２３４|15,1234|１２３'
            }
            # A place in the middle of a field: the names on both sides of it are learned and coded, the place stays.
            $tdOne = New-NameCoder
            $tdOne.LearnFields("1`tПетро\web\index.html\Ганна\a.txt`t3")
            $tdOne.Code("Folder Ганна: 3 files") | Should Match '^Folder N\d+: 3 files$'
            $tdOne.Code("Folder Петро: 3 files") | Should Match '^Folder N\d+: 3 files$'
            $tdOne.Code("Петро\web\index.html\Ганна\a.txt") | Should Match '^N\d+\\web\\index\.html\\N\d+\\a\.txt$'
            # After a whole place only a compiler's line number, spaces and closing marks stay readable: digits, a date or
            # styled letters after it are a tester's own name.
            foreach ($tdOwn in @("$tdDrive\Сайти\web\index.html 380501234567\a.txt", "$tdDrive\Сайти\web\index.html 1985.03.12", "$tdDrive\Сайти\src\Scan.ps1 [123456789]", "$tdDrive\Сайти\web\index.html Ⓖⓐⓝⓝⓐ")) {
                $tdOne = New-NameCoder
                $tdOne.LearnPath($tdOwn)
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match '380501234567|1985|123456789|Ⓖ'
            }
            # A table field below a duplicate folder that ends in a place of the organizer's own, or in one of its
            # protected texts, still gives the tester's folder names before it.
            foreach ($tdField in @('Ганна\web\index.html', 'Ганна\Documents\My Games\save.dat')) {
                $tdOne = New-NameCoder
                $tdOne.LearnFields("1`t$tdField`t12")
                $tdOne.Code("Folder Ганна: 3 files") | Should Match '^Folder N\d+: 3 files$'
            }
            # A protected default word is left as it is only where it stands whole, as a place is: a tester's "Ганна's
            # Documents\My Games", "steamapps\common Петро 380501234567", "Ганна-steamapps\common" or a folder that only
            # holds the text of a pattern ("bcv\backup") is coded. A game's own folder and the settings list keep it.
            foreach ($tdOwn in @("$tdDrive\Копії\Ганна's Documents\My Games\Skyrim\save1.ess", "$tdDrive\Ігри\steamapps\common Петро 380501234567\game.exe", "$tdDrive\Ганна-steamapps\common\Гра\game.exe", "$tdDrive\Навчання\bcv\backup Ганна 380501234567\cv.docx", "$tdDrive\bcv\backup Ганна 380501234567\cv.docx")) {
                $tdOne = New-NameCoder
                $tdOne.LearnPath($tdOwn)
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match 'Ганн|Петр|380501234567'
            }
            $tdOne = New-NameCoder
            $tdOne.Code("$tdDrive\Users\Ганна\Documents\My Games\Skyrim") | Should Match '\\Documents\\My Games\\N\d+$'
            $tdOne.Code("$tdDrive\Ігри\steamapps\common\Гра\game.exe") | Should Match '\\steamapps\\common\\N\d+\\game\.exe$'
            $tdSettingsLine = '    PersonalPaperPatterns = { en: ["passport", "\bssn\b", "\btax(es)?\b", "\bcv\b"] }'
            $tdOne.Code($tdSettingsLine) | Should Be $tdSettingsLine
            # The organizer's own sentence around a protected text stays readable when its words before and after the text
            # are all its own; a tester's folder in the same line is coded.
            $tdReason = 'Game data in Documents\My Games: saves, settings and add-ins that games look for in this place, so it stays where it is'
            $tdOne.Code($tdReason) | Should Be $tdReason
            $tdOne.Code("Part of the game (its saves, settings and add-ins in Documents\My Games) at $tdDrive\Users\Ганна\Documents\My Games\Skyrim: only the whole game can be moved") | Should Match '^Part of the game \(its saves, settings and add-ins in Documents\\My Games\) at [A-Z]:\\Users\\N\d+\\Documents\\My Games\\N\d+: only the whole game can be moved$'
            # Only the organizer's own sentence around it, word for word: anything else in that folder name is the tester's,
            # also a word the organizer uses itself (Will, will).
            foreach ($tdOwn in @("$tdDrive\Копії\my Ганна Documents\My Games\Skyrim\save.ess", "$tdDrive\Ігри\steamapps\common game Петро 380501234567\game.exe", "$tdDrive\Копії\the Will Documents\My Games\Skyrim\save.ess", "$tdDrive\Ігри\steamapps\common Will\game.exe", "$tdDrive\Копії\Will's Documents\My Games\Skyrim\save.ess", "$tdDrive\Ігри\steamapps\common will\game.exe")) {
                $tdOne = New-NameCoder
                $tdOne.LearnPath($tdOwn)
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match 'Ганн|Петр|380501234567|Will|common will'
            }
            $tdOne = New-NameCoder
            $tdInside = "inside the game (its saves, settings and add-ins in Documents\BioWare) at $tdDrive\Users\Ганна\Documents\BioWare\Гра: it stays where it is; it is still searched for duplicates"
            $tdOne.Code("The chosen folder $tdDrive\Ігри\Петро is one game (its saves, settings and add-ins in Documents\BioWare): its parts are not compared with each other or moved one by one.") | Should Not Match 'Петр'
            $tdOne.Code($tdInside) | Should Match '^inside the game \(its saves, settings and add-ins in Documents\\BioWare\) at [A-Z]:\\Users\\N\d+\\Documents\\BioWare\\N\d+: it stays where it is; it is still searched for duplicates$'
            # A tester's own pattern is coded whole, also where it holds one of the organizer's patterns; the organizer's
            # pattern alone stays, also where a tester's word is only part of it.
            $tdOne = New-NameCoder
            foreach ($tdWord in @('\bcv\b|Ганна', 'Petrenko.*\bcv\b', '(?<!\d)(19[5-9]\d|20[0-4]\d)(?!\d)|0671234567', '\bcv')) { [void]$tdOne.AddForced($tdWord, $null) }
            $tdOne.Code('  * PersonalPaperPatterns = { en: ["\bcv\b", "\bcv\b|Ганна", "Petrenko.*\bcv\b"] }') | Should Match '^  \* PersonalPaperPatterns = \{ en: \["\\bcv\\b", "N\d+", "N\d+"\] \}$'
            $tdOne.CodeJson('{"YearPattern":"(?<!\\d)(19[5-9]\\d|20[0-4]\\d)(?!\\d)|0671234567"}', $false) | Should Match '^\{"YearPattern":"N\d+"\}$'
            # A tester's own word that covers only part of a name takes the whole name with it: with a backslash the whole
            # folder name, without one the whole word, unless that word is the organizer's own ("Scanned" for "Ann").
            $tdOne = New-NameCoder
            foreach ($tdWord in @('Steam\steamapps\common', 'Documents\My Games\Skyrim', 'Ігри\Steam', 'Ганна', 'Ann')) { [void]$tdOne.AddForced($tdWord, $null) }
            foreach ($tdOwn in @("$tdDrive\Петро Steam\steamapps\common\Skyrim\game.exe", "$tdDrive\Users\Петро\Documents\My Games\Skyrim Ганна 380501234567\save.ess", "$tdDrive\Ігри\Steam Петро 380501234567\game.exe")) {
                $tdOne.Code("Scanned: $tdOwn") | Should Not Match 'Ганн|Петр|380501234567'
            }
            $tdOne.Code('Folder Ганна2024 and ГаннаПетренко, one file') | Should Match '^Folder N\d+ and N\d+, one file$'
            $tdOne.Code('Scanned: 3 files, Ann and Annette') | Should Match '^Scanned: 3 files, N\d+ and N\d+$'
            $tdOne.Code('a game (its saves, settings and add-ins in Documents\My Games)') | Should Be 'a game (its saves, settings and add-ins in Documents\My Games)'
            # Two of the tester's words over one name: the name is coded once, whole.
            $tdOne = New-NameCoder
            foreach ($tdWord in @('Ганна', 'Ганна\Документи')) { [void]$tdOne.AddForced($tdWord, $null) }
            $tdOne.Code("Scanned: $tdDrive\Ганна\Документи\Ганна.txt") | Should Match '^Scanned: [A-Z]:\\N\d+\\N\d+\.txt$'
            # A name the organizer would leave as it is (it reads as generic) is no cover for a tester's word in it; a
            # word that runs into a name already coded is coded with it, as one; each line of a word with a line break.
            $tdOne = New-NameCoder
            foreach ($tdWord in @('Olena', '380501234567', 'Petrenko Ivanna', 'Olena Petrenko', "family`nЯрина")) { [void]$tdOne.AddForced($tdWord, $null) }
            $tdOne.Code("Scanned: $tdDrive\DCIM\100APPLE_Olena\IMG_0001.JPG") | Should Not Match 'Olena'
            $tdOne.Code("Scanned: $tdDrive\Documents - copy (380501234567)\a.txt") | Should Match '^Scanned: [A-Z]:\\Documents - copy \(N\d+\)\\a\.txt$'
            $tdOne.Code('Folder 100APPLEOlena, one file') | Should Match '^Folder N\d+, one file$'
            $tdOne.Code('Could not move Olena Petrenko Ivanna: busy') | Should Match '^Could not move N\d+: busy$'
            $tdOne.Code('Ярина", "my games') | Should Not Match 'Ярин'
            # What the personal-papers note quotes from a path may be what a tester's own pattern found: coded.
            $tdOne.Code("personal papers? ('Olenka' in the path): review by hand, not ticked for you") | Should Match "^personal papers\? \('N\d+' in the path\): review by hand, not ticked for you$"
            $tdOne.Code('<span class=lock>personal papers? (&#39;Мар&#39;яни&#39; in the path): review by hand</span>') | Should Match '^<span class=lock>personal papers\? \(&#39;N\d+&#39; in the path\): review by hand</span>$'
            # An older log tells settings the tester has changed or taken out since: what may be theirs is coded there,
            # the organizer's own default words stay.
            $tdDefault = '2026-12-20 10:00:00      PersonalPaperPatterns = { en: ["passport", "\bssn\b"] }'
            $tdOne.Code($tdDefault) | Should Be $tdDefault
            $tdOne.Code('2026-12-20 10:00:00    * NeverRemoveNames = ["Taras Shevchenko", "Ганна Петренко"]') | Should Match '^2026-12-20 10:00:00    \* NeverRemoveNames = \["N\d+", "N\d+"\]$'
            $tdOne.Code('2026-12-19 10:00:00    - invalid setting ''UnitNamePatterns'' (ua) regex ''Богдан(а|у'': parsing "(?i)Богдан(а|у" - Not enough )''s.') | Should Match "^2026-12-19 10:00:00    - invalid setting 'UnitNamePatterns' N\d+$"
            $tdOne.Code('2026-12-19 10:00:00    - not valid JSON at line 3, position 5: the name "Roksolana" appears twice') | Should Match '^2026-12-19 10:00:00    - not valid JSON at line 3, position 5: N\d+$'
            $tdOne.Code("2026-12-19 10:00:00  WARNING: Unknown setting 'Olena's names' ignored; closest valid key: 'NeverRemoveNames'.") | Should Match "^2026-12-19 10:00:00  WARNING: Unknown setting 'N\d+' ignored; closest valid key: 'NeverRemoveNames'\.$"
            # A word of the tester's that only a pattern reads as generic is theirs: hidden like any other. So is a default
            # word of one setting typed into another, spelled as there or not ("літо", "winter"; "Весна", "Summer" of
            # EventWords in NeverRemoveNames).
            $tdBefore = [IO.File]::ReadAllBytes($script:SettingsPath)
            try {
                [IO.File]::WriteAllText($script:SettingsPath, '{ "NeverRemoveNames": ["100APPLE_Олена", "Games", "dont remove please", "Весна", "Summer", "літо", "winter"] }', (New-Object System.Text.UTF8Encoding($false)))
                $tdOne = New-NameCoder
                $tdOne.CodeName('100APPLE_Олена') | Should Match '^N\d+$'
                $tdOne.CodeName('Games') | Should Be 'Games'
                $tdOne.Code('Could not move Весна, Summer and dont remove please: busy') | Should Match '^Could not move N\d+, N\d+ and dont remove please: busy$'
                $tdOne.Code('Kept літо and winter: in use') | Should Match '^Kept N\d+ and N\d+: in use$'
                # The file read as the organizer reads it: notes side by side that differ only in case, a setting's name
                # in other letters.
                [IO.File]::WriteAllText($script:SettingsPath, '{ "_note": "a", "_Note": "b", "NeverRemoveNames": ["autumn"] }', (New-Object System.Text.UTF8Encoding($false)))
                $tdOne = New-NameCoder
                $tdOne.Code('Kept autumn: in use') | Should Match '^Kept N\d+: in use$'
                [IO.File]::WriteAllText($script:SettingsPath, '{ "neverremovenames": ["winter"] }', (New-Object System.Text.UTF8Encoding($false)))
                $tdOne = New-NameCoder
                $tdOne.Code('Kept winter: in use') | Should Match '^Kept N\d+: in use$'
            } finally { [IO.File]::WriteAllBytes($script:SettingsPath, $tdBefore) }
            # The time of a log line in any culture's way ("14.53.10" in fi-FI, "14h53h10" in oc-FR, a separator of the
            # user's own or none, a date in a Japanese era, in Taiwan's or the Hebrew calendar): the lines about the
            # settings are coded the same, and the organizer's defaults in them stay.
            $tdOne = New-NameCoder
            foreach ($tdStamp in '2026-12-20 14.53.10', '2026-12-20 14h53h10', '2026-12-20 14:53:10', '2026-12-20 145310', '2026-12-20 14 godz. 53 godz. 10', '08-12-20 14:53:10', '115-12-20 14:53:10', 'תשפ"ז-ד''-י"ד 14:53:10') {
                $tdDefault = "$tdStamp      PersonalPaperPatterns = { en: [""passport"", ""\bssn\b""] }"
                $tdOne.Code($tdDefault) | Should Be $tdDefault
                $tdOne.Code("$tdStamp    * NeverRemoveNames = [""dont remove please"", ""Ганна Петренко""]") | Should Match ('^' + [regex]::Escape($tdStamp) + '    \* NeverRemoveNames = \["dont remove please", "N\d+"\]$')
                $tdOne.Code("$tdStamp    - invalid setting 'UnitNamePatterns': language 'Bohdan' must be a short language code") | Should Match ('^' + [regex]::Escape($tdStamp) + "    - invalid setting 'UnitNamePatterns': N\d+$")
                $tdOne.Code("$tdStamp  WARNING: Unknown setting 'Roksolana' ignored; closest valid key: 'JunkFiles'.") | Should Not Match 'Roksolana'
            }
            # An older log is read first, as the zip reads it (LearnLog): what its lines about the settings show of the
            # tester's own is coded in every file, also a word with a line break or quotes in it, a default word of another
            # setting, a language of theirs and an unknown setting's name; a line that only goes on with such a line is
            # coded whole, with its time or without.
            $tdOne = New-NameCoder
            $tdOld = @(
                '2026-12-20 14.53.10    * NeverRemoveNames = ["dont remove please", "осінь", "Ольга "Леся" Петренко", "family'
                'Ярина", "Bohdan"]'
                '2026-12-20 14.53.10    * GameFolderMarkers = ["__Installer", "_CommonRedist", "EasyAntiCheat", "BattlEye", "Ганна_Saves"]'
                '2026-12-20 14.53.10    * KeepDrivePreference = ["F:", "E:\"]'
                '2026-12-20 14.53.10    * GenericNames = { any: ["dcim", "tmp"]; oks: ["скани Тараса"] }'
                '2026-12-20 14.53.10  WARNING: Unknown setting ''Yevheniia'' ignored; closest valid key: ''JunkFiles''.'
                '2026-12-20 14.53.11  Organize-Files did not start: ''Q:\x\Organize-Files.settings.json'' must be fixed first:'
                '2026-12-20 14.53.11    - invalid setting ''PersonalPaperPatterns'' (en) regex ''olena'
                '2026-12-20 14.53.11  (petro'': parsing "(?i)olena'
                '2026-12-20 14.53.12  (petro" - Not enough )''s.'
                '2026-12-20 14.53.12  Request /api/scan failed: Unknown names in the settings file: ''Svitlana''s rules'' (did you mean ''EventWords''?), ''Мирослава'
                'Ковальчук'' (did you mean ''JunkFiles''?). Acknowledge the warning at the top of the page, or fix the file, before a scan starts.'
                '2026-12-20 14.53.13  Request /api/scan failed: ''Q:\x\Organize-Files.settings.json'' is not valid JSON at line 2, position 33: Invalid object passed in, '':'' or ''}'' expected. (36): {'
                '  "NeverRemoveNames": ["Стефанія" "Гнатюк"]'
                'Kateryna-Lviv-Hutsul 12 03 19  "MinFolderFiles": 1'
                '}')
            $tdOne.LearnLogText($tdOld -join "`r`n")
            $tdCoded = @($tdOld | ForEach-Object { $tdOne.Code($_) }) -join "`n"
            foreach ($tdName in 'Ольг', 'Лес', 'Петренк', 'family', 'Ярин', 'Bohdan', 'Ганн', 'oks', 'Тарас', 'Yevheni', 'осін', 'olena', 'petro', 'Svitlana', 'Мирослав', 'Ковальчук', 'Стефан', 'Гнатюк', 'Kateryna') { $tdCoded | Should Not Match $tdName }
            $tdCoded | Should Match '(?m)^2026-12-20 14\.53\.10    \* GenericNames = \{ any: \["dcim", "tmp"\]; N\d+: \["N\d+"\] \}$'
            $tdCoded | Should Match '(?m)^2026-12-20 14\.53\.11  Organize-Files did not start: ''Q:\\x\\'
            $tdOne.Code("The chosen folder $tdDrive\Ігри\Відьмак is one game (has a Ганна_Saves folder): its parts are not compared") | Should Not Match 'Ганн'
            $tdOne.Code('Could not move Bohdan, Ярина, осінь, Мирослава and Yevheniia: busy') | Should Match '^Could not move N\d+, N\d+, N\d+, N\d+ and N\d+: busy$'
            # A drive of an older list stays a drive.
            $tdOne.Code('drive "F:" and "E:\" are full') | Should Be 'drive "F:" and "E:\" are full'
            # An item of an error whose text breaks into a line like another item's: the line goes on with that item.
            $tdOne = New-NameCoder
            $tdErr = @(
                '2026-12-20 14.53.20  Organize-Files did not start: ''Q:\x\Organize-Files.settings.json'' must be fixed first:'
                '2026-12-20 14.53.20    - invalid setting ''KeepDrivePreference'': item 1 (''Marta'
                '2026-12-20 14.53.20    - Stepanenko'') must be a drive such as "F:"'
                '2026-12-20 14.53.21    - invalid setting ''MinFolderFiles'': must be a whole number')
            $tdOne.LearnLogText($tdErr -join "`n")
            $tdErrCoded = @($tdErr | ForEach-Object { $tdOne.Code($_) })
            ($tdErrCoded -join "`n") | Should Not Match 'Marta|Stepanenko'
            $tdErrCoded[0] | Should Match '^2026-12-20 14\.53\.20  Organize-Files did not start: '
            $tdErrCoded[3] | Should Match "^2026-12-20 14\.53\.21    - invalid setting 'MinFolderFiles': "
            # A time in another calendar still counts its seconds: a line written seconds after an item is not part of it.
            $tdOne = New-NameCoder
            $tdOne.LearnLogText("08-12-20 14:53:20    - invalid setting 'MinFolderFiles': must be a whole number`n08-12-20 14:53:25  Scan stopped by the user")
            $tdOne.Code('08-12-20 14:53:25  Scan stopped by the user') | Should Be '08-12-20 14:53:25  Scan stopped by the user'
            # A log writes its time one way all through: a line of an item that only starts like a time written another
            # way ("24-12-2026 14:30:00", "Olia-Mama-Tato 12 03 19") goes on with the item, coded whole with that start.
            $tdOne = New-NameCoder
            $tdFake = @(
                '2026-12-20 14.53.10    * NeverRemoveNames = ["Photos'
                '24-12-2026 14:30:00  Danylo", "Olia'
                'Olia-Mama-Tato 12 03 19  Mama", "Bohdana"]'
                '2026-12-20 14.53.11  Kept Bohdana: in use')
            $tdOne.LearnLogText($tdFake -join "`n")
            (@($tdFake | ForEach-Object { $tdOne.Code($_) }) -join "`n") | Should Not Match 'Danylo|Olia|Mama|Bohdana'
            # With no log around: a game's folder marker that is not the organizer's, and what an error about a list of
            # folders not to move that was not valid JSON quotes from it (a note's key).
            $tdOne = New-NameCoder
            $tdOne.LearnPath('Q:\x\Data\keep-in-place.json')
            $tdOne.Code('"Reason": "game (has a Мирослава_Saves folder)"') | Should Match '^"Reason": "game \(has a N\d+ folder\)"$'
            $tdOne.Code('one game (has a __Installer folder)') | Should Be 'one game (has a __Installer folder)'
            $tdOne.Code('inside the game (has a Saves (Oksana) folder) at') | Should Match '^inside the game \(has a N\d+ folder\) at$'
            $tdOne.Code("2026-12-20 14.53.10  WARNING: Unknown setting 'Олена") | Should Not Match 'Олен'
            $tdOne.Code("2026-12-20 14.53.12  Request /api/scan failed: Unknown names in the settings file: 'Svitlana's rules' (did you mean 'EventWords'?), 'Мирослава") | Should Not Match 'Svitlana|Мирослав'
            $tdOne.Code('2026-12-21 10.00.00  STOPPED: The list of folders not to move (Q:\x\Data\keep-in-place.json) is not valid JSON at line 2, position 23: expected '':'' after "_Petrenko notes". No scan or move starts until it is fixed; the list in use is not changed.') | Should Match '^2026-12-21 10\.00\.00  STOPPED: The list of folders not to move \(Q:\\x\\Data\\keep-in-place\.json\) is not valid JSON at line 2, position 23: N\d+$'
            # A name reads as generic by a pattern only where the pattern's own part is the whole name: "100APPLE", not
            # "100APPLE_Oleh"; the organizer's own files by their own kinds only.
            foreach ($tdName in '100APPLE_Oleh', '101CANON_Petryk', 'goggame-Olena.info', 'FileOrganizer-Olena-20261220-100000.log', 'Decisions-Olena-20261220-100000.csv') { $tdOne.IsReadable($tdName) | Should Be $false }
            foreach ($tdName in '100APPLE', '101CANON', '100_PANA', 'DCIM', 'New folder (2)', 'FileOrganizer-20261220-100000.log', 'FileOrganizer-Moves-20261220-100000.txt', 'Decisions-Duplicates-20261220-100000.csv') { $tdOne.IsReadable($tdName) | Should Be $true }
            $tdOne.Code("Scanned: $tdDrive\DCIM\100APPLE_Oleh\IMG_0001.JPG; $tdDrive\DCIM\101CANON\IMG_0002.JPG") | Should Match '^Scanned: [A-Z]:\\DCIM\\N\d+\\IMG_0001\.JPG; [A-Z]:\\DCIM\\101CANON\\IMG_0002\.JPG$'
            # A line with thousands of a tester's words, plain or in the names of a path, is coded at once.
            $tdOne = New-NameCoder
            [void]$tdOne.AddForced('Ганна', $null)
            foreach ($tdCount in 5000, 20000) {
                $tdLong = '2026-12-20 10:00:00  ' + ((1..$tdCount | ForEach-Object { 'Ганна' }) -join ' ')
                $tdWatch = [Diagnostics.Stopwatch]::StartNew()
                $tdOut = $tdOne.Code($tdLong)
                $tdWatch.ElapsedMilliseconds | Should BeLessThan 300
                $tdOut | Should Not Match 'Ганн'
            }
            $tdLong = "$tdDrive\" + ((1..5000 | ForEach-Object { "Ганна$_" }) -join '\')
            $tdWatch = [Diagnostics.Stopwatch]::StartNew()
            $tdOut = $tdOne.Code($tdLong)
            $tdWatch.ElapsedMilliseconds | Should BeLessThan 2000
            $tdOut | Should Not Match 'Ганн'
            # A quoted name also ends before "; ", ", " and " with '"; a name with an apostrophe and a space in it is learned
            # whole as well, never across the start of another quoted name.
            $tdQuoted = @(
                "Cannot copy 'Олена Ковальчук.txt'; the disk is full."
                "Cannot copy 'Звіт.txt' from 'Петро Іваненко', the disk is full."
                "Cannot replace 'Нотатки Ганни.txt' with 'Нотатки Петра.txt' because it is in use."
                "Cannot copy 'Kids' not sorted Olena.docx' to 'Q:\B' because the disk is full."
                "Cannot remove 'Petrenkos' has Olena' because it is not empty."
                "Could not open 'Parents' was Olena.xlsx'.")
            foreach ($tdLine in $tdQuoted) {
                $tdOne = New-NameCoder
                $tdOne.LearnText($tdLine, $false)
                $tdOut = $tdOne.Code($tdLine)
                foreach ($tdName in 'Олен', 'Петр', 'Ганн', 'Olena') { $tdOut | Should Not Match $tdName }
            }
            $tdOne = New-NameCoder
            $tdGuard = "Could not find file 'Ганна.txt'. Don't retry."
            $tdOne.LearnText($tdGuard, $false)
            $tdOne.Code($tdGuard) | Should Match "^Could not find file 'N\d+\.txt'\. Don't retry\.$"
            $tdGuard = "Access to the path 'Ганна' is denied; see 'log.txt'."
            $tdOne.LearnText($tdGuard, $false)
            $tdOne.Code($tdGuard) | Should Match "^Access to the path 'N\d+' is denied; see 'log\.txt'\.$"
            $tdOne = New-NameCoder
            $tdWith = "Cannot replace 'Нотатки Ганни.txt' with 'Нотатки Петра.txt' because it is in use."
            $tdOne.LearnText($tdWith, $false)
            $tdOne.Code($tdWith) | Should Match "^Cannot replace 'N\d+\.txt' with 'N\d+\.txt' because it is in use\.$"
            # A folder chosen inside a running program or an installed app (step 21b).
            $tdRunning = "The chosen folder $tdDrive\Робота\Тарасів інструмент\Дані is inside a running program or installed app ($tdDrive\Робота\Тарасів інструмент): it is searched for duplicates, but nothing in it is moved or removed."
            $tdCoder.LearnText($tdRunning, $false)
            $tdCoder.Code($tdRunning) | Should Match "^The chosen folder [A-Z]:\\N\d+\\(N\d+)\\N\d+ is inside a running program or installed app \([A-Z]:\\N\d+\\\1\): it is searched for duplicates, but nothing in it is moved or removed\.$"
            # Windows' error when partition types cannot be read (step 20): the computer's and the tester's names in it are hidden.
            if ($env:COMPUTERNAME -and $env:USERNAME) {
                $tdCim = "Partition types could not be read (The computer $env:COMPUTERNAME refused the user $env:USERNAME): boot and recovery partitions are known by their files only."
                (New-NameCoder).Code($tdCim) | Should Be 'Partition types could not be read (The computer COMPUTER refused the user USER): boot and recovery partitions are known by their files only.'
            }
        }
        It 'codes a stopped scan, a broken list file, results of an older version and what writes left in Data, and names what it does not take' {
            $tdData = Split-Path $script:HashCachePath
            $tdOldLog = Join-Path $script:ReportFolder 'FileOrganizer-20261201-120000.log'
            # A log named in the Persian calendar (fa-IR) on a day no Gregorian date has (month 2, day 31).
            $tdFaLog = Join-Path $script:ReportFolder 'FileOrganizer-14050231-120000.log'
            try {
                # The tester's own words in the settings file, and a setting no longer used.
                [IO.File]::WriteAllText($script:SettingsPath, '{ "AllowWholeSystemDrive": true, "NeverRemoveNames": ["dont remove please", "Скриня Остапа"], "_note": "Налаштування Тараса Петренка" }', $tdUtf8)
                # A scan for duplicates only, stopped at once: one log line with the time of each step so far.
                Start-ScanJob @("$tdDrive\Сімейний архів Петренків", "$moveSrc\Ігри Ярини") $false $true
                Stop-ScanJob
                $tdLog = [IO.File]::ReadAllText($script:LogPath)
                $tdLog | Should Match ([regex]::Escape($script:RetiredSettings['AllowWholeSystemDrive']))
                $tdLog | Should Match ('Scan stopped by the user; checked files are saved for next time\. Time per step so far \(pauses not counted\): 1 Find files \d\d:\d\d:\d\d \S total \d\d:\d\d:\d\d\. Folders chosen: ' + [regex]::Escape("$tdDrive\Сімейний архів Петренків; $moveSrc\Ігри Ярини"))
                # Results saved by an older version: not loaded, and the log and the page say why.
                [void][IO.Directory]::CreateDirectory($script:ResultsPath)
                [IO.File]::WriteAllText((Join-Path $script:ResultsPath 'meta.json'), ('{"Version":1,"ScanRoots":["' + $tdDrive + '\\Таємниця Остапа"]}'), $tdUtf8)
                # Its tables name files the way that version wrote them: never read, so never taken.
                [IO.File]::WriteAllText((Join-Path $script:ResultsPath 'snapshots.tsv'), "g1`tЗнімок Остапа`tЛисти Петра.txt`t12`n", $tdUtf8)
                [IO.File]::WriteAllText((Join-Path $script:ResultsPath 'groups.tsv'), "g1`tfolder`tOther`t12`t1`t100`t1`t0`tСтарий архів Петра`n", $tdUtf8)
                Import-ScanResults
                $script:ResultsNote | Should Match 'older version'
                # The list file broken by hand (a path without quotes, a comment, a bare word), a change of it whose
                # saving did not finish, what other writes cut off left in Data, and a file this version does not know.
                [IO.File]::WriteAllText($script:KeepInPlacePath, "{`n  `"_about`": `"Список Олени`",`n  `"Folders`": [ $tdDrive\Таємне Олени\Щось ]`n  // Папки Олени`n  Секрети`n}", $tdUtf8)
                [IO.File]::WriteAllText($script:KeepInPlacePath + '.tmp', ('{ "Folders": [ "' + $tdDrive + '\\Тимчасове Олени" ] }'), $tdUtf8)
                [IO.File]::WriteAllText($script:HashCachePath + '.tmp', "$tdDrive\Кеш Остапа\a.txt`t1`t2`tabc`n", $tdUtf8)
                [void][IO.Directory]::CreateDirectory($script:ResultsPath + '.tmp')
                [IO.File]::WriteAllText((Join-Path ($script:ResultsPath + '.tmp') 'groups.tsv'), "g1`t$tdDrive\Проміжне Остапа`n", $tdUtf8)
                [IO.File]::WriteAllText((Join-Path $tdData 'Нотатки Остапа.txt'), "$tdDrive\Нотатки Остапа", $tdUtf8)
                (Get-ErrorText { Start-ScanJob @("$tdDrive\") $false }) | Should Match 'is not valid JSON at line 3'
                # The log of an older session: the profile folders it grouped, and a name no other file here knows, in
                # a path and in other cases in its other lines; a name it was told never to remove, taken out of the
                # settings since (with a line break in it, and the time written the Finnish way), in its other lines.
                [IO.File]::WriteAllLines($tdOldLog, @(
                        '2026-12-01 12.00.00  Scan started: Q:\Скарби Оксани (FolderNameMode=ignore_folder_name)'
                        '2026-12-01 12.00.01  Profile folders side by side on a drive (Desktop, Documents, Pictures) are one group: they move together, after you choose where. Q:\'
                        '2026-12-01 12.00.02  The folder СКАРБИ ОКСАНИ and скарби оксани were looked at'
                        '2026-12-01 12.00.03    * NeverRemoveNames = ["dont remove please", "Зоряна'
                        'Бойко"]'
                        '2026-12-01 12.00.04  Kept Зоряна and Бойко: in use'), $tdUtf8)
                [IO.File]::WriteAllLines($tdFaLog, @('1405-02-31 12:00:00  Scan started: Q:\Скриня Дарини (FolderNameMode=ignore_folder_name)'), $tdUtf8)

                $tdZip = New-TestingDataZip $null
                $tdTexts = Read-ZipTexts $tdZip.Path
                $tdEntries = @($tdTexts.Keys)
                (@('data/keep-in-place.json', 'data/keep-in-place.json.tmp', 'data/results/meta.json', 'data/scan-state/meta.json', 'settings/Organize-Files.settings.json') | Where-Object { $tdEntries -notcontains $_ }) -join ',' | Should Be ''
                @($tdEntries | Where-Object { $_ -match 'hash-cache|results\.tmp|scan-state/(files|dirs|dots)|results/(groups|snapshots)\.tsv|\.txt$' -and $_ -notmatch '^(README\.txt|reports/FileOrganizer-[A-Za-z]+-\d{8}-\d{6}\.txt)$' }).Count | Should Be 0
                $tdNames = $tdPrivate + @('Таємниця Остапа', 'Таємне Олени', 'Щось', 'Список Олени', 'Тимчасове Олени', 'Кеш Остапа', 'Проміжне Остапа', 'Нотатки Остапа', 'Скриня Остапа', 'Налаштування Тараса Петренка',
                    'Знімок Остапа', 'Листи Петра', 'Старий архів Петра', 'Олени', 'Секрети', 'Скарби Оксани')
                & $tdLeaks $tdTexts $tdNames | Should BeNullOrEmpty
                $tdEntries -contains 'logs/FileOrganizer-20261201-120000.log' | Should Be $true
                $tdEntries -contains 'logs/FileOrganizer-14050231-120000.log' | Should Be $true
                (Find-NamesInZip $tdTexts @('Скарби Оксани', 'Зоряна', 'Бойко', 'Дарини') -AnyCase) -join "`n" | Should BeNullOrEmpty
                (Find-NamesInZip $tdTexts (@($tdSerials) + @($env:USERNAME, $env:COMPUTERNAME)) -AnyCase) -join "`n" | Should BeNullOrEmpty
                & $tdMissing ($tdTexts.Values -join "`n") @(
                    'Scan stopped by the user; checked files are saved for next time\. Time per step so far \(pauses not counted\): 1 Find files \d\d:\d\d:\d\d \S total \d\d:\d\d:\d\d\. Folders chosen: [A-Z]:\\N\d+; [A-Z]:\\N\d+'
                    'Folders not to move for this scan''s keeper choice: "[A-Z]:\\N\d+(\\N\d+)?", "[A-Z]:\\N\d+(\\N\d+)?"\. This scan is for duplicates only'
                    'saved by an older version of the organizer, so they are not shown; scan again\. \(saved results version 1, this organizer needs 2\): .+\\Data\\results'
                    'Note: the setting AllowWholeSystemDrive is no longer used and is ignored\.'
                    'STOPPED: The list of folders not to move \(.+\\Data\\keep-in-place\.json\) is not valid JSON at line 3'
                    '"Folders": \[ [A-Z]:\\N\d+\\N\d+ \]\r?\n  // N\d+ N\d+\r?\n  N\d+\r?\n'
                    # The name in this reason is in no path of the row (the Decisions list of the move in the test before):
                    # only the words around it say where it is.
                    'Holds an item that is never moved, N\d+: Game data in Saved Games'
                    # The older log: its profile folders as they were, its name coded in every case.
                    '2026-12-01 12\.00\.00  Scan started: Q:\\N\d+ \(FolderNameMode=ignore_folder_name\)'
                    '2026-12-01 12\.00\.01  (Profile|N\d+) folders side by side on a drive \(Desktop, Documents, Pictures\) are one group: they move together, after you choose where\. Q:\\'
                    '2026-12-01 12\.00\.02  The folder N\d+ and N\d+ were looked at') | Should Be ''
                & $tdMissing $tdTexts['README.txt'] @(
                    'Data\\hash-cache\.tsv\.tmp \(.+\): the hash cache, left while it was being written; it may name files, so it is not taken\.'
                    'Data\\results\.tmp\\groups\.tsv \(.+\): results left while they were being written'
                    'Data\\N\d+\.txt \(.+\): a file this version of the organizer does not know'
                    'Data\\results\\groups\.tsv \(.+\): saved results that were not loaded \(saved by an older version\), so the names in them are not known'
                    'Data\\results\\snapshots\.tsv \(.+\): saved results that were not loaded'
                    'Data\\scan-state\\ files\.tsv'
                    'Folders not to move: 2; the list file could not be read: The list of folders not to move \(.+\\Data\\keep-in-place\.json\) is not valid JSON at line 3, position \d+'
                    'Saved results: The saved results were saved by an older version of the organizer, so they are not shown; scan again\.'
                    'Scan: .+\(for duplicates only\)') | Should Be ''
                $tdInfo = $tdTexts['run-info.json'] | ConvertFrom-Json
                $tdInfo.State.KeepInPlaceError | Should Match 'is not valid JSON at line 3'
                [bool]$tdInfo.State.DuplicatesOnly | Should Be $true
                $tdInfo.State.ResultsNote | Should Match 'older version'
            } finally {
                foreach ($tdLeft in @(($script:KeepInPlacePath + '.tmp'), ($script:HashCachePath + '.tmp'), (Join-Path $tdData 'Нотатки Остапа.txt'), $script:MoveJournalPath, $tdOldLog, $tdFaLog)) { if ([IO.File]::Exists($tdLeft)) { [IO.File]::Delete($tdLeft) } }
                if (Test-Path -LiteralPath ($script:ResultsPath + '.tmp')) { Remove-Item -LiteralPath ($script:ResultsPath + '.tmp') -Recurse -Force }
                [IO.File]::WriteAllText($script:KeepInPlacePath, '{ "Folders": [] }', $tdUtf8)
                Sync-KeepInPlace
                $script:MoveNote = $null; $script:MoveNoteScanId = $null; $script:ResultsNote = $null; $script:ScanDuplicatesOnly = $false
            }
            $script:KeepInPlaceError | Should BeNullOrEmpty
            @($script:KeepInPlace).Count | Should Be 0
        }
        It 'codes the paths and names in why the server stopped, a protected folder it could not add and an error that ended it' {
            # The log lines of 2.0-beta.4, written by the organizer's own code: the stops by itself and the console line
            # (no path in them), the protected folders that could not be read again or added (a folder of a running program
            # or installed app the scan never met: on the fixture drive and in the tester's profile, with an apostrophe),
            # and an error that ended the server with a path in its text, as the catch in Organize-Files.ps1 writes it.
            $tdProgram = "$tdDrive\Програми Остапа\Ігри Ярини\Ярина's Game"
            $tdProfileApp = Join-Path $env:USERPROFILE "AppData\Local\Programs\Комп'ютер Тараса"
            $tdGone = "$tdDrive\Таємниця Остапа\Лист Олені.txt"
            $tdSaved = @{ Closing = $script:ClosingAt; Beat = $script:LastHeartbeat; Check = $script:LastStopCheck; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Reason = $script:StopReason; Quit = $script:QuitPressed; Job = $script:Job; Set = $script:LockRootSet }
            try {
                $script:Job = $null; $script:ApplyJob = $null; $script:DedupeJob = $null; $script:QuitPressed = $false
                $script:ClosingAt = (Get-Date).AddSeconds(-16); $script:LastHeartbeat = Get-Date
                Test-SelfStop | Should Be $true
                $script:ClosingAt = $null; $script:LastHeartbeat = (Get-Date).AddMinutes(-6)
                Test-SelfStop | Should Be $true
                $script:StopReason = $null
                Stop-OrganizerWork
                $script:Job = @{ Phase = 'folders'; Paused = $false; GuardRoots = @() }
                function Get-ProtectedRoots { throw "Access to the path '$tdDrive\Скриня Остапа\Секрет.lnk' is denied." }
                Update-GuardRoots
                function Get-ProtectedRoots { return ,(New-Object 'System.Collections.Generic.List[string]') }
                $script:LockRootSet = New-Object psobject
                $script:LockRootSet | Add-Member -MemberType ScriptMethod -Name Add -Value { param($Path) throw "stand-in: '$Path' was refused" }
                foreach ($tdRoot in @($tdProgram, $tdProfileApp)) {
                    function Get-GuardRoots($Roots) { return ,[System.Collections.Generic.List[string]]@($tdRoot) }
                    { Update-GuardRoots } | Should Throw 'was refused'
                }
                $tdError = $null
                try { [void][IO.File]::ReadAllText($tdGone) } catch { $tdError = $_ }
                $tdError | Should Not BeNullOrEmpty
                Write-StopReason "The organizer stopped after an error: $($tdError.Exception.Message)" -LogOnly
            } finally {
                $script:ClosingAt = $tdSaved.Closing; $script:LastHeartbeat = $tdSaved.Beat; $script:LastStopCheck = $tdSaved.Check; $script:ApplyJob = $tdSaved.Apply; $script:DedupeJob = $tdSaved.Dedupe
                $script:StopReason = $tdSaved.Reason; $script:QuitPressed = $tdSaved.Quit; $script:Job = $tdSaved.Job; $script:LockRootSet = $tdSaved.Set
                Sync-PreventSleep
            }
            $tdLog = [IO.File]::ReadAllText($script:LogPath)
            foreach ($tdPath in @($tdProgram, $tdProfileApp, $tdGone)) { $tdLog | Should Match ([regex]::Escape($tdPath)) }

            # The scan reports of the earlier tests of this run (the Reports folder is shared) name folders of the game
            # fixtures, among them "part": a name learned from them is coded in these lines too, which would hide a
            # coder that codes ordinary words. Only this test's own lines are checked, so those reports go first.
            foreach ($tdOldReport in @(Get-ChildItem -LiteralPath $script:ReportFolder -File -Filter 'Scan-Report-*' -ErrorAction SilentlyContinue)) { [IO.File]::Delete($tdOldReport.FullName) }
            $tdZip = New-TestingDataZip $null
            $tdTexts = Read-ZipTexts $tdZip.Path
            # No name of these folders and files, no first name in them, no user or computer name: in any entry, in any form.
            $tdNames = $tdPrivate + @('Програми Остапа', 'Скриня Остапа', 'Секрет', 'Таємниця Остапа', 'Ярина', 'Ярини', 'Остапа', 'Тараса', 'Олені')
            & $tdLeaks $tdTexts $tdNames | Should BeNullOrEmpty
            (Find-NamesInZip $tdTexts (@($tdSerials) + @($env:USERNAME, $env:COMPUTERNAME)) -AnyCase) -join "`n" | Should BeNullOrEmpty
            # What the organizer says around them stays readable, and a folder has one code in a line: the code of the folder
            # the line names is the one in the error after it (not the folder's name run together with the words after it).
            & $tdMissing ($tdTexts.Values -join "`n") @(
                '\d\d  No browser request followed page close; stopping the local server\.'
                '\d\d  No browser heartbeat for five minutes; stopping the local server\.'
                '\d\d  The server was stopped from its console window \(Ctrl\+C or Ctrl\+Break, or the window was closed\)\.'
                '\d\d  WARNING: Running programs and installed apps could not be read again when comparing began, so the list from the start of the scan stays in use: Access to the path ''[A-Z]:\\N\d+\\N\d+\.lnk'' is denied\.'
                '\d\d  WARNING: A folder of a running program or installed app could not be added to the protected folders, so the scan stops: ''([A-Z]:\\N\d+\\N\d+\\N\d+)'': .*stand-in: ''\1'' was refused'
                '\d\d  WARNING: A folder of a running program or installed app could not be added to the protected folders, so the scan stops: ''([A-Z]:\\Users\\USER\\AppData\\Local\\Programs\\N\d+)'': .*stand-in: ''\1'' was refused'
                '\d\d  The organizer stopped after an error: .*Could not find a part of the path ''[A-Z]:\\N\d+\\N\d+\.txt''\.') | Should Be ''
        }
        It 'codes a folder the scan could not read in its line of its own, with the same code in the reason after it' {
            # A folder closed to the user running the tests, inside a folder chosen for the scan: step 1 counts it and lists
            # it as skipped, as before, and writes a line for it as well.
            $tdChosen = "$tdDrive\Горище Остапа"
            $tdClosed = "$tdChosen\Ярина's Game\Комп'ютер Тараса"
            [void][IO.Directory]::CreateDirectory($tdClosed)
            New-TreeFile $tdChosen "Ярина's Game\Щоденник Остапа.txt" 5190
            $tdRule = New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User, [Security.AccessControl.FileSystemRights]::ListDirectory, [Security.AccessControl.AccessControlType]::Deny)
            $tdAcl = [IO.Directory]::GetAccessControl($tdClosed); $tdAcl.AddAccessRule($tdRule); [IO.Directory]::SetAccessControl($tdClosed, $tdAcl)
            try {
                $tdBefore = if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 }
                Invoke-TestScan @($tdChosen)
                $tdLines = @([IO.File]::ReadAllText($script:LogPath).Substring($tdBefore) -split "`r?`n" | ForEach-Object { $_ -replace '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d  ', '' })
                # What the scan does is as before: the folder counted once as unreadable, in the summary too, and listed as
                # skipped with the reason.
                $script:Job.UnreadableFolders | Should Be 1
                @($tdLines | Where-Object { $_ -like 'Scan finished in *' -and $_ -like '* 1 folders unreadable,*' }).Count | Should Be 1
                $tdSkipped = @($script:Skipped | Where-Object { $_.Path -eq $tdClosed })
                $tdSkipped.Count | Should Be 1
                $tdSkipped[0].Reason | Should Match ('^Folder could not be read, so it was not compared: .*' + [regex]::Escape("'$tdClosed'"))
                # One line for it, the path in quotes, with the reason.
                $tdRead = @($tdLines | Where-Object { $_ -like 'Could not read*' })
                $tdRead.Count | Should Be 1
                $tdRead[0] | Should Match ('^' + [regex]::Escape("Could not read the folder '$tdClosed': ") + '.*' + [regex]::Escape("'$tdClosed'"))
            } finally {
                $tdAcl = [IO.Directory]::GetAccessControl($tdClosed); [void]$tdAcl.RemoveAccessRule($tdRule); [IO.Directory]::SetAccessControl($tdClosed, $tdAcl)
                if (Test-ScanRunning) { Stop-ScanJob }
                Remove-Item -LiteralPath $tdChosen -Recurse -Force
            }
            $tdTexts = Read-ZipTexts (New-TestingDataZip $null).Path
            # No name of these folders and files, no first name in them, no user or computer name: in any entry, in any form.
            & $tdLeaks $tdTexts ($tdPrivate + @('Горище Остапа', 'Ярина', 'Остапа', 'Тараса')) | Should BeNullOrEmpty
            (Find-NamesInZip $tdTexts (@($tdSerials) + @($env:USERNAME, $env:COMPUTERNAME)) -AnyCase) -join "`n" | Should BeNullOrEmpty
            # The line stays readable, and the folder has one code in it: the one in the reason after it.
            & $tdMissing ($tdTexts.Values -join "`n") @('\d\d  Could not read the folder ''([A-Z]:\\N\d+\\N\d+\\N\d+)'': .*''\1''') | Should Be ''
        }
    }

    # 2.0-beta.5: the first and the scanning screen show "Collect testing data" only when there is something to send besides
    # the settings and facts about this PC. The organizer works it out from what it holds: an earlier run, looked for once
    # (a log of it, saved results, a scan's record or saved progress), and, as it happens, a scan of this run, results
    # shown, or a warning or an error written to this run's log. The page adds errors of its own.
    Describe 'Testing data: the button only when there is something to send' {
        It 'has nothing to send on a very first start; a log of an earlier run, saved results or a scan''s record count, looked for once' {
            $wSaved = @{ Earlier = $script:TestingEarlier; ThisRun = $script:ScanThisRun; Problem = $script:LogProblem; Scanned = $script:Scanned; Job = $script:Job
                Reports = $script:ReportFolder; Log = $script:LogPath; Results = $script:ResultsPath; Last = $script:LastScanPath; State = $script:ScanStatePath }
            $wRoot = Join-Path $runRoot ('worth-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            try {
                $wData = Join-Path $wRoot 'Data'
                $script:ReportFolder = Join-Path $wRoot 'Reports'
                [void][IO.Directory]::CreateDirectory($script:ReportFolder); [void][IO.Directory]::CreateDirectory($wData)
                $script:LogPath = Join-Path $script:ReportFolder 'FileOrganizer-20261226-120000.log'
                $script:ResultsPath = Join-Path $wData 'results'; $script:LastScanPath = Join-Path $wData 'last-scan.json'; $script:ScanStatePath = Join-Path $wData 'scan-state'
                $script:TestingEarlier = $null; $script:ScanThisRun = $false; $script:LogProblem = $false; $script:Scanned = $false; $script:Job = $null
                # A very first start: the settings, and the first lines of this run's log (the tester's own words in the
                # effective settings are not a warning, whatever they say).
                Write-Log "Rules written to $wRoot\Organize-Files.settings.json with the built-in defaults"
                Write-Log 'Effective settings (source: built-in defaults; * differs from built-in defaults):'
                Write-Log '  * NeverRemoveNames = ["failed", "could not", "WARNING: cannot"]'
                Write-Log 'Organizer started (localhost port 50000).'
                Test-TestingWorth | Should Be $false
                (Get-OrganizerState).TestingWorth | Should Be $false
                ((Get-ApiResponse '/api/ping' 'GET' '').Body | ConvertFrom-Json).TestingWorth | Should Be $false
                # Looked for once: a log that turns up after that is not looked for (nothing is read on each ask).
                $wOld = Join-Path $script:ReportFolder 'FileOrganizer-20261201-090000.log'
                [IO.File]::WriteAllText($wOld, 'x')
                Test-TestingWorth | Should Be $false
                # The next start looks again: a log of an earlier run counts (one named in another calendar too).
                $wStart = { $script:TestingEarlier = Find-EarlierTestingData; Test-TestingWorth }
                & $wStart | Should Be $true
                Remove-Item -LiteralPath $wOld
                [IO.File]::WriteAllText((Join-Path $script:ReportFolder 'FileOrganizer-14050231-120000.log'), 'x')
                & $wStart | Should Be $true
                Remove-Item -LiteralPath (Join-Path $script:ReportFolder 'FileOrganizer-14050231-120000.log')
                # This run's own log, a report of a move and a zip are no log of an earlier run.
                [IO.File]::WriteAllText((Join-Path $script:ReportFolder 'FileOrganizer-Moves-20261201-090000.txt'), 'x')
                [void][IO.Directory]::CreateDirectory((Join-Path $script:ReportFolder 'Testing data'))
                & $wStart | Should Be $false
                # Saved results, the record of a scan (finished or not), or the saved progress of an unfinished one.
                [void][IO.Directory]::CreateDirectory($script:ResultsPath); [IO.File]::WriteAllText((Join-Path $script:ResultsPath 'meta.json'), '{}')
                & $wStart | Should Be $true
                Remove-Item -LiteralPath $script:ResultsPath -Recurse
                [IO.File]::WriteAllText($script:LastScanPath, '{"Completed": false}')
                & $wStart | Should Be $true
                Remove-Item -LiteralPath $script:LastScanPath
                [void][IO.Directory]::CreateDirectory($script:ScanStatePath)
                & $wStart | Should Be $true
                Remove-Item -LiteralPath $script:ScanStatePath
                & $wStart | Should Be $false
            } finally {
                $script:TestingEarlier = $wSaved.Earlier; $script:ScanThisRun = $wSaved.ThisRun; $script:LogProblem = $wSaved.Problem; $script:Scanned = $wSaved.Scanned; $script:Job = $wSaved.Job
                $script:ReportFolder = $wSaved.Reports; $script:LogPath = $wSaved.Log; $script:ResultsPath = $wSaved.Results; $script:LastScanPath = $wSaved.Last; $script:ScanStatePath = $wSaved.State
            }
        }
        It 'notes a warning or an error written to this run''s log, and a scan of this run, as they happen' {
            $wSaved = @{ Earlier = $script:TestingEarlier; ThisRun = $script:ScanThisRun; Problem = $script:LogProblem; Scanned = $script:Scanned; Job = $script:Job; Log = $script:LogPath }
            try {
                # The lines go to a log of their own, so the other tests' log is not changed.
                $script:LogPath = Join-Path $runRoot ('worth-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.log')
                $script:TestingEarlier = $false; $script:ScanThisRun = $false; $script:LogProblem = $false; $script:Scanned = $false; $script:Job = $null
                $wProblem = { param([string]$Text) $script:LogProblem = $false; Write-Log $Text; [bool]$script:LogProblem }
                foreach ($wLine in @(
                        "WARNING: Unknown setting 'MostlyDuplicatePercnt' ignored; closest valid key: 'MostlyDuplicatePercent'."
                        'WARNING: Real-path lookup is not available (stand-in): nothing is removed or moved, and links are not recognised.'
                        'STOPPED: The list of folders not to move (X:\Data\keep-in-place.json) is not valid JSON at line 3'
                        'Request /api/list failed: Access to the path is denied.'
                        'Scan failed: The device is not ready.'
                        "Could not read 'X:\a.txt': The process cannot access the file because it is being used by another process."
                        'Hash cache could not be read, starting fresh: stand-in'
                        'Partition types were not read within 5 seconds: boot and recovery partitions are known by their files only.'
                        'Interrupted move found (started 2026-12-22T01:00:00). A move to another drive was cut off.'
                        "The organizer stopped before scanning: 'X:\Organize-Files.settings.json' must be fixed first:"
                        'The organizer stopped after an error: stand-in'
                        'While the server stopped, saving the unfinished scan failed: stand-in')) {
                    "$wLine => $(& $wProblem $wLine)" | Should Be "$wLine => True"
                }
                foreach ($wLine in @('Scan stopped by the user; checked files are saved for next time.', 'Scan resumed.', 'Organizer closed.', 'Server stopped.',
                        'No browser heartbeat for five minutes; stopping the local server.', 'Unknown settings warning acknowledged.',
                        'Step 2, quick check, done in 0.1 s: 23 files share a size with another file; 0 known from the hash cache, 23 read (92.0 KB), 0 could not be read.',
                        'Step 3, byte-for-byte check (SHA-256), done in 0.0 s: 0 possible duplicates read in full (0 B), 1,234 could not be read; 0 more were already known from the hash cache.',
                        '  * NeverRemoveNames = ["failed"]', '  - line 2, position 25: a stray comma')) {
                    "$wLine => $(& $wProblem $wLine)" | Should Be "$wLine => False"
                }
                Test-TestingWorth | Should Be $false
                Write-Log 'Request /api/browse failed: stand-in'
                Test-TestingWorth | Should Be $true
                ((Get-ApiResponse '/api/ping' 'GET' '').Body | ConvertFrom-Json).TestingWorth | Should Be $true
                # A scan of this run counts from its start, and results shown count (loaded at start, or a scan finished).
                $script:LogProblem = $false
                Test-TestingWorth | Should Be $false
                Invoke-TestScan @($fixtureDrive)
                $script:ScanThisRun | Should Be $true
                # From here on the state is the one this scan left, as after any test that scans.
                $wSaved.Scanned = $script:Scanned; $wSaved.Job = $script:Job
                $script:ScanThisRun = $false
                Test-TestingWorth | Should Be $true
                $script:Scanned = $false; $script:Job = $null
                Test-TestingWorth | Should Be $false
            } finally {
                $script:TestingEarlier = $wSaved.Earlier; $script:ScanThisRun = $wSaved.ThisRun; $script:LogProblem = $wSaved.Problem; $script:Scanned = $wSaved.Scanned; $script:Job = $wSaved.Job; $script:LogPath = $wSaved.Log
            }
        }
    }

    Describe 'Removing: only what the Recycle Bin can take, every group checked first, the kept copy checked before each removal (step 15)' {
        # The fixture drive is a subst drive: the Recycle Bin can take nothing there, as on a network drive. Where a test
        # needs it to take something, $useBin stands in for the check and for Windows' call, which then moves the item to
        # $removeDrive\_bin and records it: the real Recycle Bin is never used. $beforeBin runs inside the check.
        $useBin = {
            function Get-RecycleBinEligibility([string]$Path, [long]$Size) {
                [void]$asked.Add([pscustomobject]@{ Path = $Path; Size = $Size })
                if ($beforeBin) { & $beforeBin $Path }
                return [pscustomobject]@{ Eligible = $true; Reason = $null }
            }
            function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) {
                [void]$sent.Add($Path)
                $target = "$removeDrive\_bin\" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '-' + [IO.Path]::GetFileName($Path)
                if ($IsFolder) { [IO.Directory]::Move($Path, $target) } else { [IO.File]::Move($Path, $target) }
            }
        }
        $newFile = { param([string]$Path, [string]$Text)
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
            [IO.File]::WriteAllText($Path, $Text)
        }
        # A live list (step 4 running) of files below $removeDrive\L, one group per name, in the order given.
        $newLive = { param([hashtable]$Groups)
            $script:Files = New-Object 'System.Collections.Generic.List[object]'
            $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
            $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'
            $ids = @{}
            foreach ($name in @($Groups.Keys | Sort-Object)) {
                foreach ($relative in $Groups[$name]) {
                    $path = "$removeDrive\L\$relative"
                    & $newFile $path "content of $name"
                    $info = Get-Item -LiteralPath $path
                    $hash = Get-WholeFileHash $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = $info.DirectoryName; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = $hash; Category = 'Documents' })
                }
                $count[$hash] = @($Groups[$name]).Count
                $ids[$name] = $hash
            }
            $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase))
                LiveEmptied = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
            return $ids
        }
        $saved = @{ Roots = $script:ScanRoots; Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs }
        $restore = { $script:ScanRoots = $saved.Roots; $script:Job = $saved.Job; $script:Files = $saved.Files; $script:Dirs = $saved.Dirs }
        $L = "$removeDrive\L"

        It 'leaves an empty folder the Recycle Bin cannot take where it is, and says why' {
            try {
                $script:Job = $null
                $script:ScanRoots = @("$removeDrive\E1")
                & $newFile "$removeDrive\E1\Empty\Thumbs.db" 'thumbs'
                & $newFile "$removeDrive\E1\Empty\sub\desktop.ini" '[x]'
                $bin = Get-RecycleBinEligibility "$removeDrive\E1\Empty" 9
                $bin.Eligible | Should Be $false
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$removeDrive\E1\Empty") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '0 1'
                @($r.Lines) -join '|' | Should Be "Empty folder left alone ($($bin.Reason), so it could not go to the Recycle Bin): $removeDrive\E1\Empty"
                Test-Path -LiteralPath "$removeDrive\E1\Empty\Thumbs.db" | Should Be $true
                Test-Path -LiteralPath "$removeDrive\E1\Empty\sub\desktop.ini" | Should Be $true
            } finally { & $restore }
        }
        It 'sends an empty folder the Recycle Bin can take, lists each junk file that went with it, and keeps one that is not empty any more' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $script:Job = $null
                $script:ScanRoots = @("$removeDrive\E2")
                & $newFile "$removeDrive\E2\Empty\Thumbs.db" 'thumbs-12'
                & $newFile "$removeDrive\E2\Empty\sub\desktop.ini" '[x]'
                [void][IO.Directory]::CreateDirectory("$removeDrive\E2\Empty\sub\deeper")
                & $newFile "$removeDrive\E2\Busy\Thumbs.db" 'x'
                & $newFile "$removeDrive\E2\Busy\real.txt" 'not empty'
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$removeDrive\E2\Empty", "$removeDrive\E2\Busy") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '1 1'
                @($sent) -join '|' | Should Be "$removeDrive\E2\Empty"
                "$($asked[0].Path) $($asked[0].Size)" | Should Be "$removeDrive\E2\Empty 12"
                $lines = @("Empty folder left alone (it is not empty any more): $removeDrive\E2\Busy",
                    "Empty folder moved to Recycle Bin: $removeDrive\E2\Empty",
                    "Junk file moved to the Recycle Bin with its folder: $removeDrive\E2\Empty\sub\desktop.ini",
                    "Junk file moved to the Recycle Bin with its folder: $removeDrive\E2\Empty\Thumbs.db")
                @($r.Lines) -join '|' | Should Be ($lines -join '|')
                [IO.File]::ReadAllText($script:LogPath).Contains($lines[3]) | Should Be $true
                Test-Path -LiteralPath "$removeDrive\E2\Busy\real.txt" | Should Be $true
            } finally { & $restore }
        }
        It 'checks every selected group before removing anything: a mistake in a later group removes nothing at all' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $ids = & $newLive @{ one = @('keep\one.txt', 'del\one.txt'); two = @('keep\two.txt', 'del\two.txt'); six = @('keep\six.txt', 'dont remove please\six.txt') }
                $cases = @(
                    @(@{ id = $ids.two; delete = @("$L\keep\two.txt", "$L\del\two.txt") }, 'Keep at least one copy in every group.'),
                    @(@{ id = 'NOT-A-GROUP'; delete = @("$L\del\two.txt") }, 'A selected group is not known. Reopen the list and try again.'),
                    @(@{ id = $ids.two; delete = @("$L\del\one.txt") }, 'A selected file is not part of its group any more. Reopen the list and try again.'),
                    @(@{ id = $ids.one; delete = @("$L\keep\one.txt") }, 'A group was sent twice. Reopen the list and try again.'),
                    @(@{ id = $ids.six; delete = @("$L\dont remove please\six.txt") }, "'$L\dont remove please\six.txt' cannot be removed on its own: inside 'dont remove please', which is never removed."))
                foreach ($case in $cases) {
                    $payload = [pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids.one; delete = @("$L\del\one.txt") }, [pscustomobject]$case[0]) }
                    Get-ErrorText { Remove-LiveDuplicates $payload } | Should Be $case[1]
                    $sent.Count | Should Be 0
                    $script:Job.Removed.Count | Should Be 0
                    Test-Path -LiteralPath "$L\del\one.txt" | Should Be $true
                }
            } finally { & $restore }
        }
        It 'checks the copy that stays again before each removal: once it changed, the rest of its group stays and the next group goes on' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $ids = & $newLive @{ three = @('keep\three.txt', 'del\three-a.txt', 'del\three-b.txt', 'del\three-c.txt'); four = @('keep\four.txt', 'del\four.txt') }
                # Changed (a new time) while the second copy is checked: the first copy went, the other two stay.
                $beforeBin = { param($Path) if ($Path -eq "$L\del\three-b.txt") { [IO.File]::SetLastWriteTimeUtc("$L\keep\three.txt", [DateTime]::UtcNow.AddMinutes(-5)) } }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @(
                            [pscustomobject]@{ id = $ids.three; delete = @("$L\del\three-a.txt", "$L\del\three-b.txt", "$L\del\three-c.txt") },
                            [pscustomobject]@{ id = $ids.four; delete = @("$L\del\four.txt") }) })
                @($sent) -join '|' | Should Be "$L\del\three-a.txt|$L\del\four.txt"
                "$($r.Recycled) $($r.LeftAlone)" | Should Be '2 2'
                $why = "the kept copy '$L\keep\three.txt' is missing or changed, so nothing more in this group is removed"
                @($r.Lines | Where-Object { $_ -like 'Left alone*' }) -join '|' | Should Be "Left alone ($why): $L\del\three-b.txt|Left alone ($why): $L\del\three-c.txt"
                Test-Path -LiteralPath "$L\del\three-b.txt" | Should Be $true
                Test-Path -LiteralPath "$L\del\three-c.txt" | Should Be $true
            } finally { & $restore }
        }
        It 'never removes every copy: when the copy that stays is gone before the next removal, that copy stays' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $ids = & $newLive @{ five = @('keep\five.txt', 'del\five-a.txt', 'del\five-b.txt') }
                # Removed by something else while the second copy is checked.
                $beforeBin = { param($Path) if ($Path -eq "$L\del\five-b.txt") { Remove-Item -LiteralPath "$L\keep\five.txt" } }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids.five; delete = @("$L\del\five-a.txt", "$L\del\five-b.txt") }) })
                @($sent) -join '|' | Should Be "$L\del\five-a.txt"
                "$($r.Recycled) $($r.LeftAlone)" | Should Be '1 1'
                Test-Path -LiteralPath "$L\del\five-b.txt" | Should Be $true
            } finally { & $restore }
        }
        It 'still removes an ordinary selection, with its undo line, written to the log once' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $ids = & $newLive @{ seven = @('keep\seven.txt', 'del\seven.txt') }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids.seven; delete = @("$L\del\seven.txt") }) })
                "$($r.Recycled) $($r.LeftAlone)" | Should Be '1 0'
                $line = "Moved to Recycle Bin: $L\del\seven.txt  | undo: restore 'seven.txt' from the Recycle Bin (it goes back to $L\del\seven.txt)"
                @($r.Lines) -join '|' | Should Be $line
                @([IO.File]::ReadAllLines($script:LogPath) | Where-Object { $_.EndsWith($line) }).Count | Should Be 1
                $script:Job.Removed.Contains("$L\del\seven.txt") | Should Be $true
            } finally { & $restore }
        }
        It 'leaves a duplicate the Recycle Bin cannot take where it is, during step 4 too' {
            # The real check (a subst drive); only Windows' call is stood in for, so a removal would show in $sent.
            $sent = New-Object 'System.Collections.Generic.List[string]'
            function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) { [void]$sent.Add($Path) }
            try {
                $ids = & $newLive @{ eight = @('keep\eight.txt', 'del\eight.txt') }
                $bin = Get-RecycleBinEligibility "$L\del\eight.txt" 16
                $bin.Eligible | Should Be $false
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids.eight; delete = @("$L\del\eight.txt") }) })
                "$($r.Recycled) $($r.LeftAlone) $($sent.Count)" | Should Be '0 1 0'
                @($r.Lines) -join '|' | Should Be "Left alone ($($bin.Reason), so it could not go to the Recycle Bin): $L\del\eight.txt"
                Test-Path -LiteralPath "$L\del\eight.txt" | Should Be $true
                $script:Job.Removed.Count | Should Be 0
            } finally { & $restore }
        }
        It 'reports a removed file as moved even when the lists cannot be updated after it, with a warning (step 15b)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                $ids = & $newLive @{ nine = @('keep\nine.txt', 'only\nine.txt') }
                $script:ScanRoots = @($L)
                # The bookkeeping after the removal throws (no table of removal times); its message is Windows PowerShell's own.
                $script:Job.RemovedAt = $null
                $none = $null; $error1 = try { $none['x'] = 1; '' } catch { $_.Exception.Message }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids.nine; delete = @("$L\only\nine.txt") }) })
                @($r.Lines) -join '|' | Should Be ("Moved to Recycle Bin: $L\only\nine.txt  | undo: restore 'nine.txt' from the Recycle Bin (it goes back to $L\only\nine.txt)|" +
                    "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it ($error1); scan again before you remove more: $L\only\nine.txt")
                "$($r.Recycled) $($r.LeftAlone)" | Should Be '1 0'
                @($sent) -join '|' | Should Be "$L\only\nine.txt"
                $script:Job.Removed.Contains("$L\only\nine.txt") | Should Be $true
                @($r.EmptyAfter) -join '|' | Should Be "$L\only"
            } finally { & $restore }
        }
        # A junction on the fixture drive to a folder beside it. Each drive's own answer is stood in for by path: the folder
        # of junctions counts as a drive the Recycle Bin can take, the place they lead to (really on the drive of %TEMP%) as
        # one it cannot; a test machine has no second kind of drive to point a junction at.
        $useLinks = {
            function Get-DriveBinEligibility([string]$Path, [long]$Size) {
                if ((Normalize-Path $Path).StartsWith("$removeDrive\Links\", [StringComparison]::OrdinalIgnoreCase)) { return [pscustomobject]@{ Eligible = $true; Reason = $null } }
                return [pscustomobject]@{ Eligible = $false; Reason = 'Drive is not a fixed drive' }
            }
            function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) { [void]$sent.Add($Path) }
        }
        $newLinks = {
            & $newFile "$removeDrive\Real\target\a.txt" 'a'
            & $newFile "$removeDrive\Real\empty\Thumbs.db" 't'
            [void][IO.Directory]::CreateDirectory("$removeDrive\Links")
            foreach ($link in @(@('J', 'target'), @('J2', 'empty'))) {
                if (-not (Test-Path -LiteralPath "$removeDrive\Links\$($link[0])")) { [void](New-Item -ItemType Junction -Path "$removeDrive\Links\$($link[0])" -Target "$removeDrive\Real\$($link[1])") }
            }
        }
        It 'refuses what is reached through a link when the drive it really is on cannot take it: empty folder and live duplicate (step 15b)' {
            $sent = New-Object 'System.Collections.Generic.List[string]'
            . $useLinks
            & $newLinks
            try {
                $real = (Get-PhysicalId "$removeDrive\Links\J\a.txt").Real
                $real | Should Not Be "$removeDrive\Links\J\a.txt"
                $bin = Get-RecycleBinEligibility "$removeDrive\Links\J\a.txt" 1
                "$($bin.Eligible) $($bin.Reason)" | Should Be "False It is really at $real, through a link: Drive is not a fixed drive"
                (Get-RecycleBinEligibility "$removeDrive\Links\gone.txt" 1).Reason | Should Be 'Where it really is on disk could not be found'
                # The empty folder that is a junction.
                $script:Job = $null
                $script:ScanRoots = @("$removeDrive\Links")
                $realEmpty = (Get-PhysicalId "$removeDrive\Links\J2").Real
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$removeDrive\Links\J2") })
                @($r.Lines) -join '|' | Should Be "Empty folder left alone (It is really at $realEmpty, through a link: Drive is not a fixed drive, so it could not go to the Recycle Bin): $removeDrive\Links\J2"
                # A live duplicate reached through the junction; the kept copy is a plain file beside it.
                & $newFile "$removeDrive\Links\keep-a.txt" 'a'
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                foreach ($path in "$removeDrive\Links\keep-a.txt", "$removeDrive\Links\J\a.txt") {
                    $info = Get-Item -LiteralPath $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = [IO.Path]::GetDirectoryName($path); Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = (Get-WholeFileHash $path); Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count[$script:Files[0].Hash] = 2
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $script:Files[0].Hash; delete = @("$removeDrive\Links\J\a.txt") }) })
                @($r.Lines) -join '|' | Should Be "Left alone (It is really at $real, through a link: Drive is not a fixed drive, so it could not go to the Recycle Bin): $removeDrive\Links\J\a.txt"
                $sent.Count | Should Be 0
                Test-Path -LiteralPath "$removeDrive\Real\target\a.txt" | Should Be $true
                Test-Path -LiteralPath "$removeDrive\Real\empty\Thumbs.db" | Should Be $true
            } finally { & $restore }
        }
        It 'parks what is reached through a link on the volume it really is on, or keeps it, and never deletes it (step 15b)' {
            $sent = New-Object 'System.Collections.Generic.List[string]'
            . $useLinks
            & $newLinks
            try {
                $real = (Get-PhysicalId "$removeDrive\Links\J\a.txt").Real
                $why = "It is really at $real, through a link: Drive is not a fixed drive"
                # Send-ToBinOrParked calls Windows itself (nothing stands in for it here): it is reached only once the
                # check refuses, so this test can never send the file to the real Recycle Bin.
                "$((Get-RecycleBinEligibility "$removeDrive\Links\J\a.txt" 1).Eligible)" | Should Be 'False'
                # _to_delete off: it stays.
                $Settings.UseToDeleteFolder = $false
                $kept = Send-ToBinOrParked "$removeDrive\Links\J\a.txt" $false 1 'L1'
                "$($kept.How)|$($kept.Reason)" | Should Be "|$why, so it could not go to the Recycle Bin"
                Test-Path -LiteralPath $real | Should Be $true
                # _to_delete on: renamed into _to_delete of its drive, which is the volume it really is on.
                $Settings.UseToDeleteFolder = $true
                $parked = Send-ToBinOrParked "$removeDrive\Links\J\a.txt" $false 1 'L2'
                "$($parked.How)|$($parked.Target)|$($parked.Reason)" | Should Be "parked|$removeDrive\_to_delete\L2\Links\J\a.txt|$why"
                $parked.Undo | Should Be "move '$removeDrive\_to_delete\L2\Links\J\a.txt' back to '$removeDrive\Links\J\a.txt'"
                [IO.File]::ReadAllText("$removeDrive\_to_delete\L2\Links\J\a.txt") | Should Be 'a'
                (Get-PhysicalId "$removeDrive\_to_delete\L2\Links\J\a.txt").Id.Split(':')[0] | Should Be (Get-PhysicalId "$removeDrive\Real\target").Id.Split(':')[0]
            } finally { $Settings.UseToDeleteFolder = $true; & $restore }
        }
        It 'answers exactly as the drive''s own check for a path without a link (step 15b)' {
            & $newFile "$removeDrive\Plain\p.txt" 'p'
            foreach ($path in "$removeDrive\Plain\p.txt", (Join-Path $removeRoot 'Plain\p.txt')) {
                $whole = Get-RecycleBinEligibility $path 1
                $drive = Get-DriveBinEligibility $path 1
                "$($whole.Eligible)|$($whole.Reason)" | Should Be "$($drive.Eligible)|$($drive.Reason)"
            }
            # Only the drive of the path is asked, once: with no link the real path is the same (taken as Windows gives it,
            # so a short 8.3 name in %TEMP% makes no difference).
            $plain = (Get-PhysicalId (Join-Path $removeRoot 'Plain\p.txt')).Real
            $askedDrives = New-Object 'System.Collections.Generic.List[string]'
            function Get-DriveBinEligibility([string]$Path, [long]$Size) { [void]$askedDrives.Add($Path); return [pscustomobject]@{ Eligible = $true; Reason = $null } }
            (Get-RecycleBinEligibility $plain 1).Eligible | Should Be $true
            @($askedDrives) -join '|' | Should Be $plain
        }

        # Step 16: while step 4 runs, an empty folder may go only when removing duplicates in this scan left it empty.
        # One group of two copies below $L\$Name: Gone\x.txt (removed here) and Keep\x.txt; Gone also holds Thumbs.db.
        $emptyAfterLive = { param([string]$Name)
            $ids = & $newLive @{ x = @("$Name\Gone\x.txt", "$Name\Keep\x.txt") }
            & $newFile "$L\$Name\Gone\Thumbs.db" 'thumbs-9'
            $script:ScanRoots = @($L)
            $live = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $ids['x']; delete = @("$L\$Name\Gone\x.txt") }) })
            @($live.EmptyAfter) -join '|' | Should Be "$L\$Name\Gone"
            $asked.Clear(); $sent.Clear()
        }
        It 'sends an empty folder that removing duplicates left empty during step 4, with its junk (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                & $emptyAfterLive 'S1'
                $script:Job.LiveEmptied.Contains("$L\S1\Gone") | Should Be $true
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S1\Gone") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '1 0'
                @($r.Lines) -join '|' | Should Be "Empty folder moved to Recycle Bin: $L\S1\Gone|Junk file moved to the Recycle Bin with its folder: $L\S1\Gone\Thumbs.db"
                @($sent) -join '|' | Should Be "$L\S1\Gone"
                "$($asked[0].Path) $($asked[0].Size)" | Should Be "$L\S1\Gone 8"
                # Its file is in RemovedAt already; the folder itself is not (see the test below).
                "$($script:Job.RemovedAt.ContainsKey("$L\S1\Gone\x.txt")) $($script:Job.RemovedAt.ContainsKey("$L\S1\Gone"))" | Should Be 'True False'
                [IO.File]::ReadAllText($script:LogPath).Contains('Empty folders removed during step 4: 1 moved to the Recycle Bin, 0 left alone.') | Should Be $true
            } finally { & $restore }
        }
        It 'leaves an empty folder alone during step 4 when removing duplicates did not empty it, and never asks Windows (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                & $emptyAfterLive 'S2'
                [void][IO.Directory]::CreateDirectory("$L\S2\Other")
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S2\Other") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '0 1'
                @($r.Lines) -join '|' | Should Be "Empty folder left alone (it was not left empty by removing duplicates during this scan): $L\S2\Other"
                "$($sent.Count) $($asked.Count)" | Should Be '0 0'
                [IO.Directory]::Exists("$L\S2\Other") | Should Be $true
            } finally { & $restore }
        }
        It 'sends only the folder removing duplicates emptied when one outside that set is sent with it (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                & $emptyAfterLive 'S3'
                [void][IO.Directory]::CreateDirectory("$L\S3\Other")
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S3\Other", "$L\S3\Gone") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '1 1'
                @($sent) -join '|' | Should Be "$L\S3\Gone"
                @($r.Lines | Where-Object { $_ -like 'Empty folder left alone*' }) -join '|' | Should Be "Empty folder left alone (it was not left empty by removing duplicates during this scan): $L\S3\Other"
                [IO.Directory]::Exists("$L\S3\Other") | Should Be $true
                [IO.File]::ReadAllText($script:LogPath).Contains('Empty folders removed during step 4: 1 moved to the Recycle Bin, 1 left alone.') | Should Be $true
            } finally { & $restore }
        }
        It 'leaves a folder removing duplicates emptied where it is when the Recycle Bin cannot take it (step 16)' {
            $realBin = ${function:Get-RecycleBinEligibility}
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                & $emptyAfterLive 'S4'
                # From here on the real check: a subst drive has no Recycle Bin.
                function Get-RecycleBinEligibility([string]$Path, [long]$Size) { & $realBin $Path $Size }
                $real = & $realBin "$L\S4\Gone" 8
                $real.Eligible | Should Be $false
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S4\Gone") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '0 1'
                @($r.Lines) -join '|' | Should Be "Empty folder left alone ($($real.Reason), so it could not go to the Recycle Bin): $L\S4\Gone"
                $sent.Count | Should Be 0
                Test-Path -LiteralPath "$L\S4\Gone\Thumbs.db" | Should Be $true
            } finally { & $restore }
        }
        It 'brings step 4 up to date when a folder goes while it runs, inside a folder or right inside the chosen one, keeps the rows of the folders above it, and the scan still finishes (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            # Step 4 waits while $gate.Hold is set; $realStep runs it by hand.
            $realStep = ${function:Invoke-FolderStep}
            $gate = @{ Hold = $true }
            function Invoke-FolderStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) { if ($gate.Hold) { return }; & $realStep $Watch $Milliseconds }
            try {
                # P\E holds a duplicate, junk and an empty folder (listed as empty by step 4); T, right inside the chosen
                # folder, holds only a duplicate.
                $root = "$removeDrive\S16"
                foreach ($n in 'a', 'b', 'c') { & $newFile "$root\P\$n.dat" "data $n"; & $newFile "$root\Q\$n.dat" "data $n" }
                & $newFile "$root\P\E\dup.txt" 'dup'; & $newFile "$root\P\E\Thumbs.db" 'thumbs'; [void][IO.Directory]::CreateDirectory("$root\P\E\Sub")
                & $newFile "$root\K\dup.txt" 'dup'; & $newFile "$root\T\dup2.txt" 'dup 2'; & $newFile "$root\K\dup2.txt" 'dup 2'
                Start-ScanJob @($root) $false
                $slices = 0
                while ((Test-ScanRunning) -and $script:Job.Phase -ne 'folders' -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                $script:Job.Phase | Should Be 'folders'
                # Step 4's first stage (fingerprints and the list of empty folders); duplicates can be removed after it.
                $watch = [Diagnostics.Stopwatch]::StartNew(); & $realStep $watch 60000; & $realStep $watch 60000
                while ($script:Job.Fold.Stage -in @('fingerprint', 'zips')) { & $realStep $watch 60000 }
                $script:Job.Fold.Stage | Should Be 'clusters'
                (@($script:EmptyFolders | ForEach-Object { $_.Path }) -join '|') | Should Be "$root\P\E\Sub"
                $hashOf = { param($Name) (@($script:Files | Where-Object { $_.Name -eq $Name }))[0].Hash }
                $live = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = (& $hashOf 'dup.txt'); delete = @("$root\P\E\dup.txt") },
                            [pscustomobject]@{ id = (& $hashOf 'dup2.txt'); delete = @("$root\T\dup2.txt") }) })
                @($live.EmptyAfter) -join '|' | Should Be "$root\P\E|$root\T"
                # Step 4 goes on before the folders go, so the row "Q inside P" is found after the file removal and before
                # the folder removal. It still holds once E (an empty folder of P) is gone too.
                $stages = 0
                while ($script:Job.Fold.Stage -ne 'files' -and $stages -lt 20) { & $realStep $watch 60000; $stages++ }
                $script:Job.Fold.Stage | Should Be 'files'
                $qInP = { param($Groups) @($Groups | Where-Object { $paths = @($_.Members | ForEach-Object { $_.Path }); $_.Kind -ne 'files' -and $paths -contains "$root\Q" -and $paths -contains "$root\P" }).Count }
                & $qInP $script:Job.Fold.Groups | Should Be 1
                # A removal comes after the row was found, also within one tick of the clock.
                Start-Sleep -Milliseconds 30
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$root\P\E", "$root\T") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '2 0'
                @($sent | Select-Object -Last 2) -join '|' | Should Be "$root\P\E|$root\T"
                @($script:Dirs["$root\P"].Subdirs).Count | Should Be 0
                @($script:RootRecs[$root].Subdirs | Where-Object { $_ -eq "$root\T" }).Count | Should Be 0
                @($script:RootRecs[$root].Subdirs).Count | Should Be 3
                @($script:EmptyFolders).Count | Should Be 0
                $gate.Hold = $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                $script:Job.Phase | Should Be 'done'
                $script:Job.Error | Should BeNullOrEmpty
                @($script:EmptyFolders).Count | Should Be 0
                & $qInP $script:DupGroups | Should Be 1
                [IO.File]::ReadAllText($script:ScanReportPath).Contains("$root\P\E\Sub") | Should Be $false
            } finally { & $restore }
        }
        It 'still waits during steps 1 to 3 and while moving or removing (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            $savedDedupe = $script:DedupeJob
            try {
                & $emptyAfterLive 'S6'
                foreach ($phase in 'enumerate', 'partial', 'hash') {
                    $script:Job.Phase = $phase
                    Get-ErrorText { Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S6\Gone") }) } | Should Be 'Wait until the current task has finished.'
                }
                $script:Job.Phase = 'folders'
                $script:DedupeJob = @{ Phase = 'running' }
                Get-ErrorText { Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S6\Gone") }) } | Should Be 'Wait until the current task has finished.'
                $sent.Count | Should Be 0
                [IO.Directory]::Exists("$L\S6\Gone") | Should Be $true
            } finally { $script:DedupeJob = $savedDedupe; & $restore }
        }
        It 'says so after the moved line when the lists of step 4 cannot be updated for the folder (step 16)' {
            $asked = New-Object 'System.Collections.Generic.List[object]'; $sent = New-Object 'System.Collections.Generic.List[string]'; $beforeBin = $null
            . $useBin
            try {
                & $emptyAfterLive 'S7'
                function Update-ScanAfterEmptyFolder([string]$Path) { throw 'test failure' }
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$L\S7\Gone") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '1 0'
                @($r.Lines) -join '|' | Should Be ("Empty folder moved to Recycle Bin: $L\S7\Gone|Junk file moved to the Recycle Bin with its folder: $L\S7\Gone\Thumbs.db|" +
                    "WARNING: moved to the Recycle Bin, but the lists of this scan could not be updated for it (test failure); scan again before you remove more: $L\S7\Gone")
            } finally { & $restore }
        }
    }

    Describe 'Boot and recovery partitions: treated like a Windows installation (boot follow-up)' {
        $bootPart = 'Part of a boot or recovery partition (not scanned)'
        $bootStay = 'Right in a boot or recovery partition: searched for duplicates, never moved (choose the folder itself to sort it)'
        $partStay = 'On a boot or recovery partition: searched for duplicates, never moved or removed'
        It 'knows one by bootmgr, Boot\BCD, EFI\Microsoft\Boot\BCD, Recovery\WindowsRE\Winre.wim or a $WINRE marker; the names alone are not enough' {
            Clear-InstallRootCache
            $kinds = [ordered]@{
                "$bootDrive\" = 'Boot'; "$bootCopyDrive\Backup\SysRes" = 'Boot'; "$bootCopyDrive\Marker only" = 'Boot'
                "$bootCopyDrive\EFI only" = 'Boot'; "$bootCopyDrive\Recovery only" = 'Boot'
                "$bootCopyDrive\Names only" = ''; "$bootCopyDrive\" = ''; "$bootDrive\Stuff" = ''; "$windowsDrive\" = 'Windows'
            }
            foreach ($path in @($kinds.Keys)) { "$path : $(Get-InstallKind $path)" | Should Be "$path : $($kinds[$path])" }
            Test-InstallRoot "$bootDrive\" | Should Be $true
            Get-InstallRootOf "$bootDrive\Stuff" | Should Be "$bootDrive\"
            Get-InstallRootOf "$bootCopyDrive\Backup\SysRes\Stuff" | Should Be "$bootCopyDrive\Backup\SysRes"
            foreach ($path in "$bootCopyDrive\Names only\Boot", "$bootCopyDrive\Names only\EFI\Microsoft\Boot", "$bootCopyDrive\Names only\Recovery\WindowsRE") { "$path : $(Get-InstallRootOf $path)" | Should Be "$path : " }
            # The marker is left out right in a Windows installation too.
            Get-ScanSkip "$windowsDrive\" '$WINRE_BACKUP_PARTITION.MARKER' $false (New-SkipContext "$windowsDrive\" $true "$windowsDrive\") | Should Be 'Part of the Windows installation (not scanned)'
            Get-ScanSkip "$bootCopyDrive\" '$WINRE_BACKUP_PARTITION.MARKER' $false $script:PlainSkipContext | Should BeNullOrEmpty
        }
        It 'counts a Windows installation that also holds bootmgr as Windows, and keeps its profile rules under stray boot signs' {
            Clear-InstallRootCache
            $pc = "$bootCopyDrive\PC copy"
            $kinds = [ordered]@{ $pc = 'Windows'; "$pc\Users" = 'Boot'; "$pc\Users\Ann" = 'Boot' }
            foreach ($path in @($kinds.Keys)) { "$path : $(Get-InstallKind $path)" | Should Be "$path : $($kinds[$path])" }
            # Windows comes first: only its root is refused as a destination, a folder on it is fine.
            (Get-ErrorText { Resolve-SafeDestination $pc @() }) | Should Be "The root of a Windows installation cannot be used as a destination: $pc"
            Resolve-SafeDestination "$pc\Data" @() | Should Be "$pc\Data"
            # A stray bootmgr in Users\Ann makes it a nearer root; the registry files and Users\Default stay protected.
            $hive = 'Registry file of a Windows user profile (not scanned)'
            Get-SystemPathReason "$pc\Users\Ann\NTUSER.DAT" $false | Should Be $hive
            Get-ProtectionReason "$pc\Users\Ann\NTUSER.DAT" $false @() $true | Should Be $hive
            Get-SystemPathReason "$pc\Users\Default" $true | Should Be 'Template of new Windows user profiles (not scanned)'
            $profile = "A Windows user profile (it holds the registry files of the Windows in $pc): never moved as a whole; its items can be sorted one by one"
            Get-ProfileFolderReason "$pc\Users\Ann" | Should Be $profile
            Invoke-TestScan @("$pc\Users")
            (@($script:Files | ForEach-Object { $_.Path.Substring(3) }) -join ',') | Should Be 'PC copy\Users\Ann\Pictures\p.jpg'
            "$(@($script:Skipped | Where-Object { $_.Path -eq "$pc\Users\Default" })[0].Reason)" | Should Be 'Template of new Windows user profiles (not scanned)'
            "$(@($script:Skipped | Where-Object { $_.Path -eq "$pc\Users\`$WINRE stray.txt" })[0].Reason)" | Should Be $bootPart
            @($script:Tops | Where-Object { $_.Path -eq "$pc\Users\Ann" })[0].UnsafeReason | Should Be $profile
        }
        It 'refuses its boot files as a scan folder, and it and every folder in it as a destination; the page is told' {
            Resolve-SafeScanRoot "$bootDrive\" @() | Should Be "$bootDrive\"
            Resolve-SafeScanRoot "$bootDrive\Stuff" @() | Should Be "$bootDrive\Stuff"
            $refused = [ordered]@{
                "$bootDrive\Boot" = $bootPart; "$bootDrive\Recovery" = $bootPart; "$bootCopyDrive\Backup\SysRes\Boot" = $bootPart
                "$bootCopyDrive\EFI only\EFI" = $bootPart; "$bootCopyDrive\Recovery only\Recovery" = $bootPart
                "$bootDrive\System Volume Information" = 'Protected Windows folder'
            }
            foreach ($path in @($refused.Keys)) { "$path : $(Get-ErrorText { Resolve-SafeScanRoot $path @() })" | Should Be "$path : This folder is never scanned. $($refused[$path])" }
            Resolve-SafeScanRoot "$bootCopyDrive\Names only\EFI" @() | Should Be "$bootCopyDrive\Names only\EFI"
            (Get-ErrorText { Resolve-SafeDestination "$bootDrive\" @() }) | Should Be "The root of a boot or recovery partition cannot be used as a destination: $bootDrive\"
            (Get-ErrorText { Resolve-SafeDestination "$bootCopyDrive\Marker only" @() }) | Should Be "The root of a boot or recovery partition cannot be used as a destination: $bootCopyDrive\Marker only"
            (Get-ErrorText { Resolve-SafeDestination "$bootDrive\Boot" @() }) | Should Be "This folder cannot be used as a destination. $bootPart"
            # A boot or recovery partition is small: no folder in it takes sorted files. In a Windows installation only
            # its root is refused (step 13), and a folder next to a copied partition is fine.
            foreach ($path in "$bootDrive\Stuff", "$bootCopyDrive\Backup\SysRes\Stuff") { "$path : $(Get-ErrorText { Resolve-SafeDestination $path @() })" | Should Be "$path : A folder in a boot or recovery partition cannot be used as a destination: $path" }
            Resolve-SafeDestination "$bootCopyDrive\Backup" @() | Should Be "$bootCopyDrive\Backup"
            Resolve-SafeDestination "$windowsDrive\Data" @() | Should Be "$windowsDrive\Data"
            $body = ConvertTo-Json -Compress -InputObject ([pscustomobject]@{ purpose = 'scan'; paths = @("$bootDrive\", "$bootDrive\Stuff", "$windowsDrive\", "$bootCopyDrive\Marker only") })
            $results = @(((Get-ApiResponse '/api/validate' 'POST' $body).Body | ConvertFrom-Json).Results)
            (@($results | ForEach-Object { "$($_.HoldsWindows)/$($_.BootFiles)/$($_.BootPartition)" }) -join ',') | Should Be 'False/True/True,False/False/True,True/False/False,False/True/False'
            $browse = Get-BrowseState "$bootDrive\"
            (@($browse.Folders | ForEach-Object { $_.Name }) -join ',') | Should Be 'Stuff'
            $drive = @($browse.Drives | Where-Object { $_.Root -eq "$bootDrive\" })[0]
            "$($drive.HoldsWindows)/$($drive.BootFiles)" | Should Be 'False/True'
            $drive = @($browse.Drives | Where-Object { $_.Root -eq "$windowsDrive\" })[0]
            "$($drive.HoldsWindows)/$($drive.BootFiles)" | Should Be 'True/False'
            foreach ($text in "' · boot or recovery partition'", "'is a boot or recovery partition: it holds'", "if (x.BootFiles) bootRoots.add(") { $script:Html | Should Match ([regex]::Escape($text)) }
        }
        It 'scans a boot partition: its boot files are left out even with SkipAtDriveRoot empty, and nothing on it moves' {
            $before = [IO.File]::ReadAllText($script:SettingsPath)
            try {
                [IO.File]::WriteAllText($script:SettingsPath, '{"SkipAtDriveRoot": []}', (New-Object System.Text.UTF8Encoding($false)))
                Invoke-TestScan @("$bootDrive\")
                $script:DriveRootSkipSet.Count | Should Be 0
            } finally { [IO.File]::WriteAllText($script:SettingsPath, $before, (New-Object System.Text.UTF8Encoding($false))) }
            (@($script:InstallRoots) -join ',') | Should Be "$bootDrive\"
            (@($script:Files | ForEach-Object { $_.Path.Substring(3) } | Sort-Object) -join ',') | Should Be 'notes.txt,Stuff\a.txt,Stuff\Deep\d.bin'
            $skipped = @{}
            foreach ($entry in $script:Skipped) { $skipped[$entry.Name] = $entry.Reason }
            foreach ($name in 'Boot', 'Recovery', 'BOOTNXT', '$WINRE_BACKUP_PARTITION.MARKER') { "$name : $($skipped[$name])" | Should Be "$name : $bootPart" }
            (@($script:Tops | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'notes.txt,Stuff'
            foreach ($top in $script:Tops) { "$($top.Name) : $($top.UnsafeReason)" | Should Be "$($top.Name) : $partStay" }
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = "$protectDrive\Sorted"; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            # With a destination for every category, still nothing is to move: both stay, with the reason.
            $state = Get-OrganizerState
            foreach ($name in 'notes.txt', 'Stuff') { $item = @($state.Items | Where-Object { $_.Name -eq $name })[0]; "$($name): $($item.Status): $($item.Reason)" | Should Be "$($name): blocked: $partStay" }
            @($state.Items | Where-Object { $_.Status -eq 'move' }).Count | Should Be 0
            (Get-ErrorText { Get-ReviewSummary }) | Should Be 'Nothing to move yet. Choose a destination for at least one category.'
            # Removal is as strict as before, and refuses the boot files too.
            Get-ProtectionReason "$bootDrive\Boot\BCD" $false @() $true | Should Be $bootPart
            Get-ProtectionReason "$bootDrive\`$WINRE_BACKUP_PARTITION.MARKER" $false @() $true | Should Be $bootPart
        }
        It 'treats the copy of a boot partition inside a folder like one, and so does the move to another drive' {
            Invoke-TestScan @("$bootCopyDrive\Backup", "$bootCopyDrive\Marker only", "$bootCopyDrive\EFI only", "$bootCopyDrive\Recovery only", "$bootCopyDrive\Names only")
            (@($script:InstallRoots | Sort-Object) -join ',') | Should Be "$bootCopyDrive\Backup\SysRes,$bootCopyDrive\EFI only,$bootCopyDrive\Marker only,$bootCopyDrive\Recovery only"
            (@($script:Files | ForEach-Object { $_.Path.Substring(3) } | Sort-Object) -join ',') | Should Be 'Backup\b.txt,Backup\SysRes\Stuff\s.txt,EFI only\e.txt,Marker only\m.txt,Names only\Boot\readme.txt,Names only\bootmgr.txt,Names only\EFI\Microsoft\Boot\notes.txt,Names only\Recovery\WindowsRE\info.txt,Recovery only\r.txt'
            $tops = @{}
            foreach ($top in $script:Tops) { $tops[$top.Path] = $top }
            $tops["$bootCopyDrive\Backup\SysRes"].UnsafeReason | Should Be "Contains a protected Windows folder: $bootCopyDrive\Backup\SysRes\Boot"
            foreach ($path in "$bootCopyDrive\Marker only\m.txt", "$bootCopyDrive\EFI only\e.txt", "$bootCopyDrive\Recovery only\r.txt") { "$path : $($tops[$path].UnsafeReason)" | Should Be "$path : $bootStay" }
            foreach ($name in 'Boot', 'EFI', 'Recovery') { "$name : $($tops["$bootCopyDrive\Names only\$name"].UnsafeReason)" | Should Be "$name : " }
            foreach ($path in "$bootCopyDrive\EFI only\EFI", "$bootCopyDrive\Recovery only\Recovery") { "$path : $(@($script:Skipped | Where-Object { $_.Path -eq $path })[0].Reason)" | Should Be "$path : $bootPart" }
            $listing = New-CopyListing "$bootCopyDrive\Backup" $true
            (Get-ErrorText { [void](Step-CopyListing $listing "$bootCopyDrive\Backup" ([Diagnostics.Stopwatch]::StartNew()) 60000) }) | Should Be "Contains a protected Windows folder: $bootCopyDrive\Backup\SysRes\Boot"
            $listing = New-CopyListing "$bootCopyDrive\Names only" $true
            Step-CopyListing $listing "$bootCopyDrive\Names only" ([Diagnostics.Stopwatch]::StartNew()) 60000 | Should Be $true
        }
    }

    Describe 'Chosen folders: typed twice, or holding nothing the scan reads' {
        It 'scans a folder chosen twice in different case once' {
            Invoke-TestScan @("$bootCopyDrive\Case", "$($bootCopyDrive.ToLowerInvariant())\case")
            (@($script:ScanRoots) -join ',') | Should Be "$bootCopyDrive\Case"
            $script:Files.Count | Should Be 2
            $groups = @($script:DupGroups | ForEach-Object { $_ })
            $groups.Count | Should Be 1
            @($groups[0].Members | ForEach-Object { $_.Path } | Sort-Object) -join ',' | Should Be "$bootCopyDrive\Case\c1.bin,$bootCopyDrive\Case\c2.bin"
            $script:RootRoles.Count | Should Be 1
        }
        It 'moves a chosen folder with only a dot folder whole, at its full size, or blocks one with only a protected folder' {
            Invoke-TestScan @("$bootCopyDrive\Only git", "$bootCopyDrive\Only AppData")
            $script:Tops.Count | Should Be 0
            $groups = @{}
            foreach ($group in $script:GroupTops) { $groups[$group.Path] = $group }
            $git = $groups["$bootCopyDrive\Only git"]
            "$($git.FileCount) $([bool]$git.UnsafeReason) $($git.MoveSize)" | Should Be "0 False $(Get-FolderSize "$bootCopyDrive\Only git")"
            $git.MoveSize | Should Be 3000
            $groups["$bootCopyDrive\Only AppData"].UnsafeReason | Should Be "Contains a protected Windows folder: $bootCopyDrive\Only AppData\AppData"
            $plan = @{}
            foreach ($entry in (Get-Plan)) { $plan[$entry.Top.Path] = $entry }
            $plan["$bootCopyDrive\Only git"].Status | Should Be 'ask'
            $plan["$bootCopyDrive\Only AppData"].Status | Should Be 'blocked'
        }
    }

    Describe 'Boot follow-up 2: nothing on a boot or recovery partition is moved or removed; its files are still compared' {
        $partStay = 'On a boot or recovery partition: searched for duplicates, never moved or removed'
        $partLock = 'on a boot or recovery partition: never removed'
        # A destination for every category, every asked item answered; $Roles switches chosen folders.
        $plan = {
            param([string]$Destination, $Roles = @())
            $payload = [pscustomobject]@{ categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $Destination; skip = $false } }); overrides = @(); skips = @(); roles = @($Roles) }
            Set-OrganizerPlan $payload
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            $payload.overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } })
            Set-OrganizerPlan $payload
        }
        $applyAll = {
            Start-ApplyJob
            $steps = 0
            while ((Test-ApplyRunning) -and $steps -lt 1000) { [void](Invoke-ApplyStep); $steps++ }
            $job = $script:ApplyJob
            "$($job.Phase) $($job.Moved) $($job.LeftAlone) " + (@($job.Csv | Where-Object { $_.Decision -eq 'Move' } | Sort-Object Item | ForEach-Object { "$($_.Item): $($_.Result)" }) -join '|')
        }
        It 'knows the partition itself from the copy of one: the root of a drive; Windows still comes first; the page is told' {
            Clear-InstallRootCache
            $cases = [ordered]@{
                "$bootDrive\" = "$bootDrive\"; "$bootDrive\Stuff\a.txt" = "$bootDrive\"; "$bootDrive\Stuff\Deep" = "$bootDrive\"
                "$bootCopyDrive\Backup\SysRes\Stuff\s.txt" = ''; "$bootCopyDrive\Marker only\m.txt" = ''; "$bootCopyDrive\PC copy\Data\d.txt" = ''
                "$windowsDrive\Data" = ''
            }
            foreach ($path in @($cases.Keys)) { "$path : $(Get-BootPartitionOf $path)" | Should Be "$path : $($cases[$path])" }
            Find-BootPartition "$bootDrive\Stuff\Deep" | Should Be "$bootDrive\"
            Find-BootPartition "$bootCopyDrive\Marker only" | Should BeNullOrEmpty
            # A folder on it can be chosen to scan; as a destination it is refused, as before.
            Resolve-SafeScanRoot "$bootDrive\Stuff\Deep" @() | Should Be "$bootDrive\Stuff\Deep"
            (Get-ErrorText { Resolve-SafeDestination "$bootDrive\Stuff\Deep" @() }) | Should Be "A folder in a boot or recovery partition cannot be used as a destination: $bootDrive\Stuff\Deep"
            $body = ConvertTo-Json -Compress -InputObject ([pscustomobject]@{ purpose = 'scan'; paths = @("$bootDrive\Stuff", "$bootCopyDrive\Backup\SysRes", "$bootCopyDrive\Backup\SysRes\Stuff", "$windowsDrive\") })
            $results = @(((Get-ApiResponse '/api/validate' 'POST' $body).Body | ConvertFrom-Json).Results)
            (@($results | ForEach-Object { "$($_.BootFiles)/$($_.BootPartition)" }) -join ',') | Should Be 'False/True,True/False,False/False,False/False'
            $texts = @(
                "'are on boot or recovery partitions' : 'is on a boot or recovery partition'",
                "' (the files that start Windows): Boot, EFI, Recovery, bootmgr and the other boot files are left out; everything else is searched for duplicates, but nothing on '",
                "'are on boot or recovery partitions, which hold' : 'is on a boot or recovery partition, which holds'",
                "' the files that start Windows.\n\nBoot, EFI, Recovery, bootmgr and the other boot files are left out of the scan. Everything else in '",
                "' is searched for duplicates, but nothing on ' + (part.length > 1 ? 'these partitions' : 'the partition') + ' is moved or removed.'",
                "if (x.BootPartition) bootParts.add(x.Path.toLowerCase()); else if (x.BootFiles) bootRoots.add(",
                "boot = results.filter(x => x.BootFiles && !x.BootPartition)",
                # The copy texts and the Windows text are as they were.
                "'is a boot or recovery partition: it holds'",
                "' is searched for duplicates but never moved; a folder in it that you chose as well is sorted as usual.'"
            )
            foreach ($text in $texts) { $script:Html | Should Match ([regex]::Escape($text)) }
        }
        It 'scans a folder chosen on a partition but moves nothing in it, even from results saved before this rule' {
            Invoke-TestScan @("$bootDrive\Stuff")
            (@($script:Files | ForEach-Object { $_.Path.Substring(3) } | Sort-Object) -join ',') | Should Be 'Stuff\a.txt,Stuff\Deep\d.bin'
            (@($script:Tops | ForEach-Object { "$($_.Name) : $($_.UnsafeReason)" } | Sort-Object) -join '|') | Should Be "a.txt : $partStay|Deep : $partStay"
            # Its empty folder is not offered for removal either.
            @($script:EmptyFolders).Count | Should Be 0
            Get-GroupFolderBlock "$bootDrive\Stuff" @() | Should Be $partStay
            $group = $script:TopById[[string]$script:RootRoles[0].GroupId]
            $group.UnsafeReason | Should Be $partStay
            $destination = "$moveDst\Boot sorted"
            [void][IO.Directory]::CreateDirectory($destination)
            # Item by item (Stuff is a catch-all name), and switched to one group: it stays either way.
            $asGroup = @([pscustomobject]@{ path = "$bootDrive\Stuff"; role = 'group' })
            & $plan $destination
            (@((Get-OrganizerState).Items | ForEach-Object { "$($_.Name): $($_.Status): $($_.Reason)" } | Sort-Object) -join '|') | Should Be "a.txt: blocked: $partStay|Deep: blocked: $partStay"
            (Get-ErrorText { Get-ReviewSummary }) | Should Be 'Nothing to move yet. Choose a destination for at least one category.'
            & $plan $destination $asGroup
            (@((Get-OrganizerState).Items | ForEach-Object { "$($_.Name): $($_.Status): $($_.Reason)" }) -join '|') | Should Be "Stuff: blocked: $partStay"
            (Get-ErrorText { Get-ReviewSummary }) | Should Be 'Nothing to move yet. Choose a destination for at least one category.'
            # Results saved before this rule carry no reason on these items: the check before each move refuses them.
            foreach ($top in $script:Tops) { $top.UnsafeReason = $null }
            $group.UnsafeReason = $null
            & $plan $destination
            (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'a.txt,Deep'
            & $applyAll | Should Be "done 0 2 $bootDrive\Stuff\a.txt: Left alone: $partStay|$bootDrive\Stuff\Deep: Left alone: $partStay"
            & $plan $destination $asGroup
            (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name }) -join ',') | Should Be 'Stuff'
            & $applyAll | Should Be "done 0 1 $bootDrive\Stuff: Left alone: $partStay"
            # The step 9 copy engine refuses it on its own as well.
            (Get-ErrorText { New-CopyMove "$bootDrive\Stuff\Deep" $true "$destination\Deep" (Get-FolderSize "$bootDrive\Stuff\Deep") 'B2' }) | Should Be $partStay
            (Get-ErrorText { New-CopyListing "$bootDrive\Stuff\a.txt" $false }) | Should Be $partStay
            foreach ($path in "$bootDrive\Stuff\a.txt", "$bootDrive\Stuff\Deep\d.bin") { Test-Path -LiteralPath $path | Should Be $true }
            @(Get-ChildItem -LiteralPath $destination -Force).Count | Should Be 0
        }
        It 'keeps the copy on a partition when duplicates are removed, and lets it be the copy that stays' {
            Invoke-TestScan @("$bootDrive\Stuff", "$bootCopyDrive\Twin")
            (@($script:EmptyFolders | ForEach-Object { $_.Path }) -join ',') | Should Be "$bootCopyDrive\Twin\Empty"
            $group = @($script:DupGroups | ForEach-Object { $_ } | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Path -eq "$bootDrive\Stuff\a.txt" }).Count })[0]
            @($group.Members).Count | Should Be 2
            $onPartition = @($group.Members | Where-Object { $_.Path -eq "$bootDrive\Stuff\a.txt" })[0]
            $twin = @($group.Members | Where-Object { $_.Path -eq "$bootCopyDrive\Twin\a.txt" })[0]
            "$($onPartition.Locked): $($onPartition.LockReason)" | Should Be "True: $partLock"
            "$($twin.Locked): $($twin.LockReason)" | Should Be 'False: '
            (Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $group.Id; delete = @($onPartition.Path) }) }) }) | Should Be "'$($onPartition.Path)' cannot be removed: $partLock."
            Get-ProtectionReason $onPartition.Path $false @() $true | Should Be $partStay
            Get-ProtectionReason $twin.Path $false @() $true | Should BeNullOrEmpty
            Get-LockReason "$bootDrive\Stuff\Deep" $true | Should Be $partLock
            Get-EmptyFolderBlock "$bootDrive\Stuff\Deep" | Should Be $partStay
            # Results saved before this rule carry no lock on it: the removal itself refuses it, and the file stays.
            $onPartition.Locked = $false; $onPartition.LockReason = $null
            [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $group.Id; delete = @($onPartition.Path) }) }))
            $steps = 0
            while ($script:DedupeJob.Phase -eq 'running' -and $steps -lt 1000) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 60000); $steps++ }
            $script:DedupeJob.Results["$($group.Id)|$($onPartition.Path)"] | Should Be "Left alone: $partStay"
            Test-Path -LiteralPath $onPartition.Path | Should Be $true
        }
        It 'still sorts a folder chosen inside the copy of a boot partition, and keeps what is right in the copy' {
            Invoke-TestScan @("$bootCopyDrive\Backup\SysRes\Stuff")
            $top = @($script:Tops | Where-Object { $_.Name -eq 's.txt' })[0]
            "$($top.UnsafeReason)" | Should Be ''
            Get-ProtectionReason $top.Path $false @() | Should BeNullOrEmpty
            Get-ProtectionReason $top.Path $false @() $true | Should BeNullOrEmpty
            Get-LockReason $top.Path $false | Should BeNullOrEmpty
            $destination = "$moveDst\Boot sorted"
            [void][IO.Directory]::CreateDirectory($destination)
            & $plan $destination
            (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name }) -join ',') | Should Be 's.txt'
            & $plan $destination @([pscustomobject]@{ path = "$bootCopyDrive\Backup\SysRes\Stuff"; role = 'group' })
            (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name }) -join ',') | Should Be 'Stuff'
            $listing = New-CopyListing "$bootCopyDrive\Backup\SysRes\Stuff" $true
            Step-CopyListing $listing "$bootCopyDrive\Backup\SysRes\Stuff" ([Diagnostics.Stopwatch]::StartNew()) 60000 | Should Be $true
            Invoke-TestScan @("$bootCopyDrive\Backup\SysRes")
            @($script:Tops | Where-Object { $_.Name -eq 'Stuff' })[0].UnsafeReason | Should Be 'Right in a boot or recovery partition: searched for duplicates, never moved (choose the folder itself to sort it)'
        }
        It 'counts a folder a partition is mounted on as the partition (a junction stands in for one); Windows still comes first' {
            $mounted = "$bootCopyDrive\Mounted"; $pcLink = "$bootCopyDrive\PC link"
            if (-not (Test-Path -LiteralPath $mounted)) { [void](New-Item -ItemType Junction -Path $mounted -Target (Join-Path $bootCopyRoot 'Marker only')) }
            if (-not (Test-Path -LiteralPath $pcLink)) { [void](New-Item -ItemType Junction -Path $pcLink -Target (Join-Path $bootCopyRoot 'PC copy')) }
            try {
                Clear-InstallRootCache
                Test-BootPartitionRoot $mounted | Should Be $true
                Test-BootPartitionRoot "$bootCopyDrive\Marker only" | Should Be $false
                # A link to a copied PC that also holds bootmgr: Windows comes first, so it is no boot partition.
                "$(Test-BootRoot $pcLink) $(Get-InstallKind $pcLink) $(Test-BootPartitionRoot $pcLink)" | Should Be 'True Windows False'
                Invoke-TestScan @($mounted)
                Get-BootPartitionOf "$mounted\m.txt" | Should Be $mounted
                (@($script:BootMounts) -join ',') | Should Be $mounted
                (@($script:Tops | ForEach-Object { "$($_.Name) : $($_.UnsafeReason)" }) -join '|') | Should Be "m.txt : $partStay"
                $group = $script:TopById[[string]$script:RootRoles[0].GroupId]
                $group.UnsafeReason | Should Be $partStay
                Get-ProtectionReason "$mounted\m.txt" $false @() $true | Should Be $partStay
                Get-LockReason "$mounted\m.txt" $false | Should Be $partLock
                # The copy itself, by its own path, keeps the rules of a copy.
                Get-BootPartitionOf "$bootCopyDrive\Marker only\m.txt" | Should BeNullOrEmpty
                Get-ProtectionReason "$bootCopyDrive\Marker only\m.txt" $false @() $true | Should BeNullOrEmpty
                # A move on the same drive (a rename, no copy) from results saved before this rule: the check before each
                # move refuses it.
                foreach ($top in $script:Tops) { $top.UnsafeReason = $null }
                $group.UnsafeReason = $null
                $destination = "$bootCopyDrive\Boot sorted here"
                [void][IO.Directory]::CreateDirectory($destination)
                & $plan $destination @([pscustomobject]@{ path = $mounted; role = 'container' })
                (@((Get-ReviewSummary).Moves | ForEach-Object { $_.Name }) -join ',') | Should Be 'm.txt'
                Test-SameVolume "$mounted\m.txt" $destination | Should Be $true
                & $applyAll | Should Be "done 0 1 $mounted\m.txt: Left alone: $partStay"
                Test-Path -LiteralPath "$bootCopyDrive\Marker only\m.txt" | Should Be $true
                @(Get-ChildItem -LiteralPath $destination -Force).Count | Should Be 0
            } finally {
                foreach ($link in $mounted, $pcLink) { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
                Clear-InstallRootCache
            }
        }
        It 'counts a small drive whose Recovery folder cannot be opened as a recovery partition: its Winre.wim needs admin rights' {
            # The real check, on a folder of this run closed to the user running the tests.
            $closed = Join-Path $runRoot 'closed folder'
            [void][IO.Directory]::CreateDirectory($closed)
            $rule = New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User, [Security.AccessControl.FileSystemRights]::ListDirectory, [Security.AccessControl.AccessControlType]::Deny)
            $acl = [IO.Directory]::GetAccessControl($closed); $acl.AddAccessRule($rule); [IO.Directory]::SetAccessControl($closed, $acl)
            try {
                "$(Test-ClosedFolder $closed) $(Test-ClosedFolder $runRoot) $(Test-ClosedFolder (Join-Path $runRoot 'no such folder'))" | Should Be 'True False False'
            } finally { $acl = [IO.Directory]::GetAccessControl($closed); [void]$acl.RemoveAccessRule($rule); [IO.Directory]::SetAccessControl($closed, $acl) }
            Test-ClosedFolder $closed | Should Be $false
            $recovery = Join-Path $bootCopyRoot 'Recovery'
            [void][IO.Directory]::CreateDirectory((Join-Path $recovery 'WindowsRE'))
            try {
                Clear-InstallRootCache
                # One that can be opened and holds no Winre.wim is a name only.
                Get-InstallKind "$bootCopyDrive\" | Should BeNullOrEmpty
                # Stand in for a Recovery folder only an administrator can open, and for the size of the drive.
                $closedPaths = @("$bootCopyDrive\Recovery", "$bootCopyDrive\Names only\Recovery", "$windowsDrive\Recovery")
                function Test-ClosedFolder([string]$Path) { return ($closedPaths -contains $Path) }
                $driveBytes = 1GB
                function Get-VolumeBytes([string]$Root) { return [long]$driveBytes }
                Clear-InstallRootCache
                "$(Get-InstallKind "$bootCopyDrive\") $(Test-BootPartitionRoot "$bootCopyDrive\")" | Should Be 'Boot True'
                Get-BootPartitionOf "$bootCopyDrive\Twin\a.txt" | Should Be "$bootCopyDrive\"
                Test-InstallRootListing "$bootCopyDrive\" (([IO.DirectoryInfo]"$bootCopyDrive\").GetFileSystemInfos()) | Should Be $true
                Get-ScanSkip "$bootCopyDrive\" 'Recovery' $true (Get-SkipContext "$bootCopyDrive\") | Should Be 'Part of a boot or recovery partition (not scanned)'
                # Also when the root of the drive cannot be listed, so that no $WINRE marker can be looked for.
                $rootAcl = [IO.Directory]::GetAccessControl($bootCopyRoot); $rootAcl.AddAccessRule($rule); [IO.Directory]::SetAccessControl($bootCopyRoot, $rootAcl)
                try {
                    { [void][IO.Directory]::GetFiles("$bootCopyDrive\") } | Should Throw
                    Clear-InstallRootCache
                    Get-InstallKind "$bootCopyDrive\" | Should Be 'Boot'
                } finally { $rootAcl = [IO.Directory]::GetAccessControl($bootCopyRoot); [void]$rootAcl.RemoveAccessRule($rule); [IO.Directory]::SetAccessControl($bootCopyRoot, $rootAcl) }
                { [void][IO.Directory]::GetFiles("$bootCopyDrive\") } | Should Not Throw
                # Recovery can be opened but its WindowsRE cannot: the same.
                $closedPaths = @("$bootCopyDrive\Recovery\WindowsRE")
                Clear-InstallRootCache
                Get-InstallKind "$bootCopyDrive\" | Should Be 'Boot'
                # A big drive is a data drive, even with an older Windows' closed Recovery folder left on it.
                $driveBytes = 500GB
                Clear-InstallRootCache
                Get-InstallKind "$bootCopyDrive\" | Should BeNullOrEmpty
                # And one whose size cannot be read is no sign either.
                $driveBytes = -1
                Clear-InstallRootCache
                Get-InstallKind "$bootCopyDrive\" | Should BeNullOrEmpty
                # Only at the root of a drive: in a folder, a closed Recovery folder is no sign. And Windows comes first.
                $closedPaths = @("$bootCopyDrive\Names only\Recovery", "$windowsDrive\Recovery"); $driveBytes = 1GB
                Clear-InstallRootCache
                Get-InstallKind "$bootCopyDrive\Names only" | Should BeNullOrEmpty
                "$(Test-BootRoot "$windowsDrive\") $(Get-InstallKind "$windowsDrive\") $(Test-BootPartitionRoot "$windowsDrive\")" | Should Be 'True Windows False'
            } finally {
                [IO.Directory]::Delete($recovery, $true)
                Clear-InstallRootCache
            }
        }
        It 'counts a folder that leads onto a partition through a junction or a subst drive as on it, also as a destination' {
            $via = "$bootCopyDrive\Via"
            if (-not (Test-Path -LiteralPath $via)) { [void](New-Item -ItemType Junction -Path $via -Target (Join-Path $bootRoot 'Stuff')) }
            try {
                # The test drives are subst drives over plain folders, so Windows' answer for where a link really leads
                # is stood in for: $via into the partition (E:\OEM), Twin into a copy, Case onto the partition's root
                # (given as "B:", the way Windows gives a whole drive).
                $leads = @{ $via = "$bootDrive\Stuff"; "$bootCopyDrive\Twin" = "$bootCopyDrive\Backup\SysRes"; "$bootCopyDrive\Case" = $bootDrive }
                function Get-PhysicalId([string]$Path) {
                    foreach ($from in @($leads.Keys)) {
                        if ($Path.TrimEnd('\').Equals($from, [StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($from + '\', [StringComparison]::OrdinalIgnoreCase)) { return [pscustomobject]@{ Id = 'test'; Real = $leads[$from] + $Path.TrimEnd('\').Substring($from.Length) } }
                    }
                    return $null
                }
                Clear-InstallRootCache
                "$(Find-BootPartition $via)|$(Find-BootPartition "$bootCopyDrive\Twin")|$(Find-BootPartition "$bootCopyDrive\Case")" | Should Be "$via||$bootCopyDrive\Case"
                Invoke-TestScan @($via)
                (@($script:BootMounts) -join ',') | Should Be $via
                (@($script:Tops | ForEach-Object { "$($_.Name) : $($_.UnsafeReason)" } | Sort-Object) -join '|') | Should Be "a.txt : $partStay|Deep : $partStay"
                @($script:EmptyFolders).Count | Should Be 0
                Get-ProtectionReason "$via\a.txt" $false @() $true | Should Be $partStay
                Get-LockReason "$via\Deep\d.bin" $false | Should Be $partLock
                (Get-ErrorText { Resolve-SafeDestination "$via\Deep" @() }) | Should Be "A folder in a boot or recovery partition cannot be used as a destination: $via\Deep"
                Resolve-SafeDestination "$bootCopyDrive\Twin" @() | Should Be "$bootCopyDrive\Twin"
                $body = ConvertTo-Json -Compress -InputObject ([pscustomobject]@{ purpose = 'scan'; paths = @($via, "$bootCopyDrive\Twin") })
                $results = @(((Get-ApiResponse '/api/validate' 'POST' $body).Body | ConvertFrom-Json).Results)
                (@($results | ForEach-Object { "$($_.BootFiles)/$($_.BootPartition)" }) -join ',') | Should Be 'False/True,False/False'
                # A chosen folder that cannot be looked up is kept on the safe side, as if it were on a partition.
                $chosenBefore = $script:ScanRoots
                function Find-BootPartition([string]$Folder) { throw 'cannot be read' }
                try {
                    $script:ScanRoots = @("$bootCopyDrive\Twin"); $script:BootMounts = $null
                    Get-BootPartitionOf "$bootCopyDrive\Twin\a.txt" | Should Be "$bootCopyDrive\Twin"
                    Get-BootPartitionOf "$bootCopyDrive\Backup\SysRes\s.txt" | Should BeNullOrEmpty
                } finally { $script:ScanRoots = $chosenBefore }
            } finally {
                if (Test-Path -LiteralPath $via) { [IO.Directory]::Delete($via) }
                Clear-InstallRootCache
            }
        }
    }

    # Step 21: nothing inside a game, program or project is moved or removed on its own, and identical files in two
    # different games are not offered as duplicates. The fixtures are made inside each test, on the move drive, under U21.
    function New-UnitFile([string]$Relative, [int]$Seed, [int]$Size = 4096) {
        $path = Join-Path "$moveSrc\U21" $Relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        $bytes = New-Object byte[] $Size
        (New-Object Random $Seed).NextBytes($bytes)
        [IO.File]::WriteAllBytes($path, $bytes)
    }
    function Remove-UnitFixture { if (Test-Path -LiteralPath "$moveSrc\U21") { Remove-Item -LiteralPath "$moveSrc\U21" -Recurse -Force -ErrorAction SilentlyContinue } }
    Describe 'The organizer is in several files (step 19)' {
        It 'loads every file of src, lists every part among its own files and has a page' {
            $names = @(Get-ChildItem -LiteralPath (Join-Path $copyRoot 'src') -Filter *.ps1 | ForEach-Object Name | Sort-Object)
            (@($script:SourceParts | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object) -join '|') | Should Be ($names -join '|')
            foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $copyRoot 'csharp') -Filter *.cs) + @(Get-ChildItem -LiteralPath (Join-Path $copyRoot 'web') -Filter *.html)) { $script:PartFiles -contains $file.FullName | Should Be $true }
            @(Get-ChildItem -LiteralPath (Join-Path $copyRoot 'web') -Filter *.html).Count | Should Be 2
            foreach ($part in $script:PartFiles) { $script:OrganizerFiles -contains (Normalize-Path $part) | Should Be $true }
            $script:Html.StartsWith('<!doctype html>') | Should Be $true
            $script:ReviewHtml.StartsWith('<!doctype html>') | Should Be $true
            (Get-OrganizerVersion).PartsSha256 | Should Match '^[0-9A-F]{64}$'
            # "Last changed" is the newest of all the organizer's files, and says which one.
            $serverPart = Join-Path $copyRoot 'src\Server.ps1'
            $serverWritten = [IO.File]::GetLastWriteTimeUtc($serverPart)
            try {
                $newer = (Get-Date).AddHours(1)
                [IO.File]::SetLastWriteTime($serverPart, $newer)
                $version = Get-OrganizerVersion
                $version.Changed | Should Be $newer.ToString('yyyy-MM-dd HH:mm:ss')
                $version.ChangedFile | Should Be 'src\Server.ps1'
            }
            finally { [IO.File]::SetLastWriteTimeUtc($serverPart, $serverWritten) }
        }
        It 'starts from a folder with [ ] in its name with its own files, also next to a folder those brackets would match' {
            # To PowerShell, "Organizer [2]" is a pattern that "Organizer 2" matches. A copy there marks every part and
            # every piece of C# it gives: none of them may be run or compiled. An unmatched "[" and a backtick before a
            # bracket must start too.
            $brRoot = Join-Path $runRoot 'brackets'
            $brDecoy = Join-Path $brRoot 'Organizer 2'
            $brCopies = @((Join-Path $brRoot 'Organizer [2]'), (Join-Path $brRoot 'Organizer [x'), (Join-Path $brRoot 'Organizer `[3]'))
            foreach ($brFolder in @($brDecoy) + $brCopies) {
                # Copy-Item reads a backtick in its destination as an escape: each copy is made under a plain name first.
                $brPlain = Join-Path $brRoot ('copy-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
                [void][IO.Directory]::CreateDirectory($brPlain); Copy-OrganizerTree $brPlain
                [IO.Directory]::Move($brPlain, $brFolder)
            }
            foreach ($brPart in @(Get-ChildItem -LiteralPath (Join-Path $brDecoy 'src') -Filter *.ps1)) { [IO.File]::AppendAllText($brPart.FullName, "`n`$script:WrongParts += @('$($brPart.BaseName)')`n") }
            foreach ($brCs in @(Get-ChildItem -LiteralPath (Join-Path $brDecoy 'csharp') -Filter *.cs)) { [IO.File]::AppendAllText($brCs.FullName, "`npublic static class WrongCopy$($brCs.BaseName) { public static int Mark = 1; }`n") }
            # The probe loads a copy the way Start File Organizer.bat starts it.
            $brProbe = Join-Path $brRoot 'probe.ps1'
            [IO.File]::WriteAllText($brProbe, @'
$script:WrongParts = @()
. ((Join-Path $args[0] 'Organize-Files.ps1') -replace '[`\[\]]', '`$0') -TestMode
Initialize-NameCoder
'root=' + $script:AppRoot
'wrong=' + ((@($script:WrongParts) + @('OrganizerJson', 'OrganizerPhysical', 'OrganizerNameCoder' | Where-Object { "WrongCopy$_" -as [type] })) -join ',')
'loaded=' + @('OrganizerJson', 'OrganizerPhysical', 'OrganizerNameCoder' | Where-Object { $_ -as [type] }).Count + ';' + $script:PhysicalLoadError
'@, (New-Object System.Text.UTF8Encoding($true)))
            foreach ($brCopy in $brCopies) {
                $brOut = Join-Path $brRoot 'probe-out.txt'; $brErr = Join-Path $brRoot 'probe-err.txt'
                $brProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" "{1}"' -f $brProbe, $brCopy) -Wait -PassThru -NoNewWindow -RedirectStandardOutput $brOut -RedirectStandardError $brErr
                $brText = [IO.File]::ReadAllText($brOut) + "`n" + [IO.File]::ReadAllText($brErr)
                $brProcess.ExitCode | Should Be 0
                $brText | Should Match ('(?m)^root=' + [regex]::Escape($brCopy) + '\r?$')
                $brText | Should Match '(?m)^wrong=\r?$'
                $brText | Should Match '(?m)^loaded=3;\r?$'
            }
            # Start File Organizer.bat starts the Organize-Files.ps1 next to it: here stand-ins that write down where they ran.
            $brStdin = Join-Path $brRoot 'stdin.txt'; [IO.File]::WriteAllText($brStdin, '')
            $brStub = "[IO.File]::WriteAllText((Join-Path `$PSScriptRoot 'ran.txt'), `$PSCommandPath, (New-Object System.Text.UTF8Encoding(`$false)))`n"
            $brStarts = @('Start [2]', 'Start [x', 'Start `[3]', "Start O'Neil$([char]0x2019)s & 100% (1)")
            foreach ($brName in @('Start 2') + $brStarts) {
                $brFolder = Join-Path $brRoot $brName
                [void][IO.Directory]::CreateDirectory($brFolder)
                [IO.File]::WriteAllText((Join-Path $brFolder 'Organize-Files.ps1'), $brStub, (New-Object System.Text.UTF8Encoding($true)))
                [IO.File]::Copy((Join-Path $projectRoot 'Start File Organizer.bat'), (Join-Path $brFolder 'Start File Organizer.bat'))
            }
            foreach ($brName in $brStarts) {
                $brFolder = Join-Path $brRoot $brName
                Start-Process -FilePath $env:ComSpec -ArgumentList ('/c ""' + (Join-Path $brFolder 'Start File Organizer.bat') + '""') -Wait -NoNewWindow -RedirectStandardInput $brStdin -RedirectStandardOutput (Join-Path $brRoot 'bat-out.txt') -RedirectStandardError (Join-Path $brRoot 'bat-err.txt')
                [IO.File]::ReadAllText((Join-Path $brFolder 'ran.txt')) | Should Be (Join-Path $brFolder 'Organize-Files.ps1')
            }
            [IO.File]::Exists((Join-Path $brRoot 'Start 2\ran.txt')) | Should Be $false
            # Its command ends as powershell -File did, which keeps the window open on an error: the script's own exit
            # code, 1 when the script cannot run (a mistake in it) or stops on an error, and 0 when it ends.
            $brLine = @([IO.File]::ReadAllLines((Join-Path $projectRoot 'Start File Organizer.bat')) | Where-Object { $_ -like 'powershell.exe *' })
            $brLine.Count | Should Be 1
            $brCases = [ordered]@{ 'ends.ps1' = @("'ended'", 0); 'exits.ps1' = @('exit 3', 3); 'broken.ps1' = @("'broken' + (", 1); 'throws.ps1' = @("`$ErrorActionPreference = 'Stop'; throw 'stopped'", 1) }
            foreach ($brCase in $brCases.Keys) {
                $brScript = Join-Path $brRoot $brCase
                [IO.File]::WriteAllText($brScript, $brCases[$brCase][0] + "`n", (New-Object System.Text.UTF8Encoding($true)))
                $env:ORGANIZER_SCRIPT = $brScript
                try { $brProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $brLine[0].Substring('powershell.exe '.Length) -Wait -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $brRoot 'line-out.txt') -RedirectStandardError (Join-Path $brRoot 'line-err.txt') }
                finally { Remove-Item -LiteralPath Env:\ORGANIZER_SCRIPT }
                $brProcess.ExitCode | Should Be $brCases[$brCase][1]
            }
            # cmd.exe reads the .bat as it is: CRLF line ends and ASCII only (git leaves it as it is, see .gitattributes).
            $brBytes = [IO.File]::ReadAllBytes((Join-Path $projectRoot 'Start File Organizer.bat'))
            @($brBytes | Where-Object { $_ -gt 127 }).Count | Should Be 0
            ([Text.Encoding]::ASCII.GetString($brBytes) -replace "`r`n", '') -match "[`r`n]" | Should Be $false
        }
        It 'keeps everything it makes in its own folder, and does not start without one' {
            # Deleting the organizer's folder removes all it made: every place it writes to is inside that folder.
            $ownFolder = $copyRoot + '\'
            foreach ($ownPath in @($script:ReportFolder, $script:HashCachePath, $script:LogPath, $script:SettingsPath, $script:MoveJournalPath, $script:KeepInPlacePath,
                    $script:LastScanPath, $script:ScanStatePath, $script:ResultsPath)) { "$ownPath $($ownPath.StartsWith($ownFolder, [StringComparison]::OrdinalIgnoreCase))" | Should Be "$ownPath True" }
            $script:ReportFolder | Should Be (Join-Path $copyRoot 'Reports')
            Split-Path $script:HashCachePath | Should Be (Join-Path $copyRoot 'Data')
            $script:OrganizerFiles -contains (Normalize-Path (Join-Path $copyRoot 'Start File Organizer.bat')) | Should Be $true
            # Run as text (pasted, or a selection run in an editor) it has no folder: it says how to start it and makes nothing.
            $ntRoot = Join-Path $runRoot ('as-text-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
            $ntCopy = Join-Path $ntRoot 'organizer'; $ntWork = Join-Path $ntRoot 'work'
            [void][IO.Directory]::CreateDirectory($ntCopy); [void][IO.Directory]::CreateDirectory($ntWork); Copy-OrganizerTree $ntCopy
            $env:ORGANIZER_TEXT_CASE = Join-Path $ntCopy 'Organize-Files.ps1'
            try {
                $ntProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WorkingDirectory $ntWork -Wait -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $ntRoot 'out.txt') -RedirectStandardError (Join-Path $ntRoot 'err.txt') `
                    -ArgumentList '-NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:ORGANIZER_TEXT_CASE))) -TestMode"'
            }
            finally { Remove-Item -LiteralPath Env:\ORGANIZER_TEXT_CASE }
            $ntText = [IO.File]::ReadAllText((Join-Path $ntRoot 'out.txt')) + "`n" + [IO.File]::ReadAllText((Join-Path $ntRoot 'err.txt'))
            $ntProcess.ExitCode | Should Be 1
            $ntText | Should Match 'must be started from its folder: double-click "Start File Organizer\.bat" there'
            @(Get-ChildItem -LiteralPath $ntRoot -Recurse -Force | Where-Object { $_.Name -in @('Reports', 'Data', 'Organize-Files.settings.json') }).Count | Should Be 0
            @(Get-ChildItem -LiteralPath $ntWork -Force).Count | Should Be 0
        }
    }
    Describe 'Nothing inside a game or program is moved or removed on its own (step 21)' {
        It 'does not trust a lock worked out before the folders have their program facts, and says so' {
            Remove-UnitFixture
            try {
                # Bar is a game only by what is found below it (bin\Bar.exe and Bar.dll): not known before step 4 counted it.
                New-UnitFile 'Games\Bar\bin\Bar.exe' 11; New-UnitFile 'Games\Bar\bin\Bar.dll' 12; New-UnitFile 'Games\Bar\assets\a.dat' 13
                New-UnitFile 'Downloads\a.dat' 13
                $realStep = (Get-Command Invoke-FolderStep -CommandType Function).ScriptBlock
                $script:Probe21 = $null
                # Asked right after step 4 has set itself up (its folders are not counted yet), and again once they are.
                function Invoke-FolderStep([Diagnostics.Stopwatch]$Watch, [int]$Milliseconds) {
                    $first = -not $script:Job.Fold
                    & $realStep $Watch $Milliseconds
                    if ($first -and $script:Job.Fold -and -not $script:Probe21) {
                        $page = [pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false }
                        $script:Probe21 = [pscustomobject]@{
                            Stage = $script:Job.Fold.Stage; Ready = (Get-ScanProgress).LiveReady
                            Live = (Get-ErrorText { Get-LiveDuplicates $page }); Remove = (Get-ErrorText { Remove-LiveDuplicates ([pscustomobject]@{ groups = @() }) })
                            Early = (Get-LockReason "$moveSrc\U21\Games\Bar\assets\a.dat" $false); Later = $null
                        }
                    } elseif ($script:Probe21 -and $null -eq $script:Probe21.Later -and $script:Job.Fold -and $script:Job.Fold.Stage -notin @('fingerprint', 'zips')) { $script:Probe21.Later = (Get-ScanProgress).LiveReady }
                }
                Invoke-TestScan @("$moveSrc\U21\Games", "$moveSrc\U21\Downloads")
                # Step 4 had only begun: the duplicates could not be reviewed or removed, and the page was told.
                "$($script:Probe21.Stage) $($script:Probe21.Ready) $($script:Probe21.Later)" | Should Be 'fingerprint False True'
                $script:Probe21.Live | Should Be 'Comparing folders has only just begun: duplicates can be reviewed in a moment.'
                $script:Probe21.Remove | Should Be 'Comparing folders has only just begun: duplicates can be reviewed in a moment.'
                $script:Probe21.Early | Should BeNullOrEmpty
                # What was asked early is not kept: the game is a game for the rest of the scan.
                Get-LockReason "$moveSrc\U21\Games\Bar\assets\a.dat" $false | Should Match '^inside the game \(.*\) at .*Games\\Bar: only the whole game can be removed$'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
        It 'says why duplicates cannot be reviewed while a scan runs: the scan has finished, or step 4 has not begun (the words of the page''s tooltip)' {
            $keepJob = $script:Job
            try {
                # A click that reaches the organizer just after a short scan has finished: the page shows the results next.
                $script:Job = @{ Phase = 'done' }
                Get-ErrorText { Get-LiveGroupList } | Should Be 'The scan has finished: its duplicates are in the results.'
                Get-ErrorText { Remove-LiveDuplicates ([pscustomobject]@{ groups = @() }) } | Should Be 'The scan has finished: its duplicates are in the results.'
                # Before step 4, or with no scan at all (stopped, or only saved results): what the button's tooltip says.
                $early = 'Duplicates can be reviewed here shortly after step 4 (Compare folders) begins.'
                foreach ($phase in @('restore', 'enumerate', 'partial', 'hash', $null)) {
                    $script:Job = $(if ($phase) { @{ Phase = $phase } } else { $null })
                    "$phase $(Get-ErrorText { Get-LiveGroupList })" | Should Be "$phase $early"
                }
                $script:Html | Should Match ([regex]::Escape('<button id="liveBtn" type="button" disabled title="Available shortly after step 4 (Compare folders) begins">'))
            } finally { $script:Job = $keepJob }
        }
        It 'treats a chosen folder inside a game as part of it: searched for duplicates, never moved or removed' {
            Remove-UnitFixture
            try {
                New-UnitFile 'Games\Foo\Foo.exe' 21; New-UnitFile 'Games\Foo\Foo.dll' 22; New-UnitFile 'Games\Foo\Mods\x.dat' 50; New-UnitFile 'Games\Foo\Data\y.dat' 51
                New-UnitFile 'Downloads\x.dat' 50
                $mods = "$moveSrc\U21\Games\Foo\Mods"; $game = "$moveSrc\U21\Games\Foo"
                Invoke-TestScan @($mods, "$moveSrc\U21\Downloads")
                Get-LockReason "$mods\x.dat" $false | Should Match '^inside the game \(.*\) at .*Games\\Foo: only the whole game can be removed$'
                (Get-OutermostUnit $mods).Path | Should Be $game
                $role = @($script:RootRoles | Where-Object { $_.Path -eq $mods })[0]
                "$($role.AutoRole) $($role.CanSwitch)" | Should Be 'group False'
                $role.Reason | Should Match '^inside the game \(.*\) at .*Games\\Foo: it stays where it is; it is still searched for duplicates$'
                $script:TopById[$role.GroupId].UnsafeReason | Should Match '^Part of the game \(.*\) at .*Games\\Foo: only the whole game can be moved$'
                @($script:Tops | Where-Object { $_.Root -eq $mods -and -not $_.UnsafeReason }).Count | Should Be 0
                @($script:Tops | Where-Object { $_.Root -eq "$moveSrc\U21\Downloads" -and $_.UnsafeReason }).Count | Should Be 0
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Chosen folder kept in place as one group \(inside a game\): .*Games\\Foo\\Mods'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'The chosen folder .*Games\\Foo\\Mods is inside the game \(.*\) at .*Games\\Foo: it is searched for duplicates, but nothing in it is moved or removed\.'
                # The duplicate is still found: the game's copy stays (locked, kept), the loose copy may go.
                $groups = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'x.dat' }).Count })
                $groups.Count | Should Be 1
                $inGame = @($groups[0].Members | Where-Object { $_.Path -like '*\Mods\x.dat' })[0]
                $loose = @($groups[0].Members | Where-Object { $_.Path -like '*\Downloads\x.dat' })[0]
                "$($inGame.Locked) $($inGame.Keep) $($loose.Locked) $($loose.Delete)" | Should Be 'True True False True'
                # Two chosen folders in one game are one unit.
                Invoke-TestScan @($mods, "$game\Data")
                (Get-OutermostUnit "$game\Data").Path | Should Be $game
                Test-SameUnit @($mods, "$game\Data") | Should Be $true
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
        It 'blocks a project chosen inside a game, but takes no loose sign above a chosen folder for a unit' {
            Remove-UnitFixture
            try {
                New-UnitFile 'Games\Foo\Foo.exe' 21; New-UnitFile 'Games\Foo\Foo.dll' 22; New-UnitFile 'Games\Foo\Mods\MyMod\.git\HEAD' 23; New-UnitFile 'Games\Foo\Mods\MyMod\m.dat' 24
                $role = $null
                Invoke-TestScan @("$moveSrc\U21\Games\Foo\Mods\MyMod")
                $role = @($script:RootRoles | Where-Object { $_.Path -eq "$moveSrc\U21\Games\Foo\Mods\MyMod" })[0]
                "$($role.AutoRole) $($role.CanSwitch)" | Should Be 'group False'
                $role.Reason | Should Match '^inside the game \(.*\) at .*Games\\Foo: it stays where it is; it is still searched for duplicates$'
                $script:TopById[$role.GroupId].UnsafeReason | Should Match '^Part of the game \(.*\) at .*Games\\Foo: only the whole game can be moved$'
                # A folder with a loose .exe next to a .dll, a "version" name, or a bin folder in a library-named folder is no unit above a chosen folder.
                New-UnitFile 'Work\Notes\n.txt' 31; New-UnitFile 'Work\Reports\r.dat' 32; New-UnitFile 'Work\setup.exe' 40; New-UnitFile 'Work\x.dll' 41
                New-UnitFile 'Old version backups\2019\o.dat' 33
                New-UnitFile 'Tools\bin\curl.exe' 34; New-UnitFile 'Tools\bin\libcurl.dll' 35; New-UnitFile 'Tools\Installers\i.dat' 36
                foreach ($chosen in 'Work\Reports', 'Old version backups\2019', 'Tools\Installers') {
                    $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear()
                    (Get-ChosenFolderRole "$moveSrc\U21\$chosen").Above | Should BeNullOrEmpty
                }
                # A folder of games inside a client folder with a project sign stays a folder of games.
                New-UnitFile 'Steam\.git\HEAD' 37; New-UnitFile 'Steam\steamapps\common\G1\g.exe' 38; New-UnitFile 'Steam\steamapps\common\G1\g.dll' 39
                $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear()
                $steam = Get-ChosenFolderRole "$moveSrc\U21\Steam\steamapps\common"
                "$($steam.Role) $($steam.CanSwitch)" | Should Be 'container True'
                # A folder holding a running program or an installed app is never offered.
                [void]$script:LockRootSet.Add("$moveSrc\U21\Old\Stuff\Prog")
                try { Get-LockReason "$moveSrc\U21\Old\Stuff" $true | Should Match '^holds a running program or installed app \(.*Old\\Stuff\\Prog\): never removed$' }
                finally { $script:LockRootSet.Clear() }
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
        It 'leaves empty folders inside a game, program or project alone, also from the disk alone' {
            Remove-UnitFixture
            try {
                New-UnitFile 'Games\Foo\Foo.exe' 21; New-UnitFile 'Games\Foo\Foo.dll' 22; New-UnitFile 'Games\Foo\Data\y.dat' 51
                [void][IO.Directory]::CreateDirectory("$moveSrc\U21\Games\Foo\Empty"); [void][IO.Directory]::CreateDirectory("$moveSrc\U21\Downloads\Outside")
                New-UnitFile 'Downloads\d.txt' 52
                Invoke-TestScan @("$moveSrc\U21\Games", "$moveSrc\U21\Downloads")
                (@($script:EmptyFolders | ForEach-Object { $_.Path }) -join '|') | Should Be "$moveSrc\U21\Downloads\Outside"
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Empty folders inside games, programs and other units are not listed: 1\.'
                Get-EmptyFolderBlock "$moveSrc\U21\Games\Foo\Empty" | Should Match '^inside the game \(.*\) at .*Games\\Foo: only the whole game can be removed$'
                Get-EmptyFolderBlock "$moveSrc\U21\Downloads\Outside" | Should BeNullOrEmpty
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$moveSrc\U21\Games\Foo\Empty") })
                "$($r.Removed) $($r.LeftAlone)" | Should Be '0 1'
                (@($r.Lines) -join '|') | Should Match 'it is inside the game'
                Test-Path -LiteralPath "$moveSrc\U21\Games\Foo\Empty" | Should Be $true
                # After a restart the scan's records are gone: the disk tells the same.
                $saved = @{ Dirs = $script:Dirs; Roots = $script:RootRecs }
                try {
                    $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase); $script:RootRecs = $null
                    $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear()
                    Get-EmptyFolderBlock "$moveSrc\U21\Games\Foo\Empty" | Should Match '^inside the game'
                    Get-EmptyFolderBlock "$moveSrc\U21\Downloads\Outside" | Should BeNullOrEmpty
                } finally { $script:Dirs = $saved.Dirs; $script:RootRecs = $saved.Roots; $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear() }
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
        It 'does not list a group in the live duplicates when every copy is inside a game or program' {
            Remove-UnitFixture
            $saved = @{ Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs; Roots = $script:RootRecs }
            try {
                New-UnitFile 'Games\Foo\Foo.exe' 21; New-UnitFile 'Games\Foo\Foo.dll' 22; New-UnitFile 'Games\Bar\Bar.exe' 23; New-UnitFile 'Games\Bar\Bar.dll' 24
                New-UnitFile 'Games\Foo\Data\a.bin' 70; New-UnitFile 'Games\Bar\Data\a.bin' 70; New-UnitFile 'Downloads\a.bin' 70
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase); $script:RootRecs = $null
                $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear()
                $newJob = {
                    $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count['H70'] = 3
                    $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                        Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                }
                $make = { param($Relative) $path = "$moveSrc\U21\$Relative"; [pscustomobject]@{ Path = $path; Name = 'a.bin'; Dir = (Split-Path $path); Size = [long]4096; Ticks = [long]636000000000000000; Hash = 'H70'; Category = 'Other' } }
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                [void]$script:Files.Add((& $make 'Games\Foo\Data\a.bin')); [void]$script:Files.Add((& $make 'Games\Bar\Data\a.bin'))
                & $newJob
                $none = Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })
                "$($none.Total) $(@($none.Groups).Count)" | Should Be '0 0'
                [void]$script:Files.Add((& $make 'Downloads\a.bin'))
                & $newJob
                $some = Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })
                "$($some.Total) $(@($some.Groups).Count) $(@($some.Groups[0].Members).Count)" | Should Be '1 1 3'
                $keeper = @($some.Groups[0].Members | Where-Object { $_.Keep })
                $keeper.Count | Should Be 1
                $keeper[0].LockReason | Should Match '^inside the game'
                @($some.Groups[0].Members | Where-Object { $_.Path -like '*\Downloads\a.bin' })[0].LockReason | Should BeNullOrEmpty
            } finally { $script:Job = $saved.Job; $script:Files = $saved.Files; $script:Dirs = $saved.Dirs; $script:RootRecs = $saved.Roots; $script:UnitCache.Clear(); $script:OuterUnitCache.Clear(); $script:AncestorCache.Clear(); Remove-UnitFixture }
        }
        It 'does not report a folder inside a game as sitting inside another folder, but still reports a loose one' {
            Remove-UnitFixture
            try {
                New-UnitFile 'Games\Foo\Foo.exe' 21; New-UnitFile 'Games\Foo\Foo.dll' 22
                New-UnitFile 'Games\Foo\Data\Maps\m1.dat' 60; New-UnitFile 'Games\Foo\Data\Maps\m2.dat' 61
                New-UnitFile 'Downloads\Maps2\m1.dat' 60; New-UnitFile 'Downloads\Maps2\m2.dat' 61; New-UnitFile 'Downloads\Maps2\m3.dat' 62
                New-UnitFile 'Downloads\Small\m1.dat' 60
                Invoke-TestScan @("$moveSrc\U21\Games", "$moveSrc\U21\Downloads")
                $contained = @($script:DupGroups | Where-Object { $_.Kind -eq 'contained' })
                @($contained | Where-Object { @($_.Members | Where-Object { $_.Role -eq 'inside' -and $_.Path -like '*\Games\Foo\*' }).Count }).Count | Should Be 0
                @($contained | Where-Object { @($_.Members | Where-Object { $_.Role -eq 'inside' -and $_.Path -like '*\Downloads\Small' }).Count }).Count | Should Be 1
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
        It 'never offers anything inside a running program or installed app that the scan found' {
            $path = "$moveSrc\U21\Prog"
            [void]$script:LockRootSet.Add($path)
            try {
                Get-LockReason "$path\a\b.txt" $false | Should Be "inside a running program or installed app ($path): never removed"
                Get-LockReason "$path\a" $true | Should Be "inside a running program or installed app ($path): never removed"
                Get-LockReason "$moveSrc\U21\Progress\b.txt" $false | Should BeNullOrEmpty
            } finally { [void]$script:LockRootSet.Remove($path) }
        }
        It 'still offers a whole second copy of a game as a folder to remove' {
            Remove-UnitFixture
            try {
                foreach ($place in 'Games', 'Backup') { New-UnitFile "$place\Foo\Foo.exe" 21; New-UnitFile "$place\Foo\Foo.dll" 22; New-UnitFile "$place\Foo\Data\y.dat" 51 }
                Invoke-TestScan @("$moveSrc\U21\Games", "$moveSrc\U21\Backup")
                $folders = @($script:DupGroups | Where-Object { $_.Kind -eq 'folders' -and @($_.Members).Count -eq 2 })
                $folders.Count | Should Be 1
                @($folders[0].Members | Where-Object { $_.Locked }).Count | Should Be 0
                @($folders[0].Members | Where-Object { $_.Delete }).Count | Should Be 1
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
    }

    Describe 'Real-path lookup missing: a warning when the organizer starts, and nothing removed or moved (step 17)' {
        It 'warns in the log, on the console and on the page when the lookup cannot load, and refuses moves' {
            # The copy's csharp\OrganizerPhysical.cs does not compile, so the type cannot load (the file is there: the
            # organizer stops at once when a file of it is missing).
            $break = { param($Folder)
                $cs = Join-Path $Folder 'csharp\OrganizerPhysical.cs'
                [IO.File]::WriteAllText($cs, [IO.File]::ReadAllText($cs).Replace('public static string Identify(string path) {', 'public static string Identify(string path) { int broken = ;'))
            }
            $probe = @'
'ERR=' + $script:PhysicalLookupError
Write-PhysicalLookupWarning
try { Assert-PhysicalLookup; 'ASSERT=none' } catch { 'ASSERT=' + $_.Exception.Message }
function Get-DriveBinEligibility { [pscustomobject]@{ Eligible = $true; Limit = $null; Reason = $null } }
'BIN=' + (Get-RecycleBinEligibility $env:TEMP 10).Reason
'STATE=' + (Get-OrganizerState).PhysicalLookupError
'@
            $result = Invoke-SettingsCase $null $probe $break
            $result.ExitCode | Should Be 0
            $reason = ([regex]::Match($result.Output, 'ERR=(.*)')).Groups[1].Value.Trim()
            # The first line of the compiler's message: the file, the line and the error.
            $reason | Should Match ('^' + [regex]::Escape((Join-Path $result.Folder 'csharp\OrganizerPhysical.cs')) + '\(\d+\) : \S')
            $warning = "WARNING: Real-path lookup is not available ($reason): nothing is removed or moved, and links are not recognised."
            $result.Output.Contains("!!  $warning") | Should Be $true
            $result.Log.Contains($warning) | Should Be $true
            $result.Output.Contains("ASSERT=Real-path lookup is not available ($reason), so nothing is moved. Restart the organizer; if this message stays, see the log file.") | Should Be $true
            $result.Output | Should Match 'BIN=Real-path lookup is not available\r?\n'
            $result.Output.Contains("STATE=$reason") | Should Be $true
        }
        It 'warns when the server starts, right after the settings warning (read from the script: the tests run no server)' {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $copyRoot 'Organize-Files.ps1'), [ref]$null, [ref]$null)
            $watched = 'Import-ScanResults', 'Write-SettingsWarning', 'Write-PhysicalLookupWarning', 'Start-Process'
            $isCommand = { param($n) $n -is [System.Management.Automation.Language.CommandAst] }
            # The server's own try block: a second start opens the running one's page before it (Start-Process too).
            $server = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] }, $true) | Where-Object { @($_.Body.FindAll($isCommand, $true) | Where-Object { $_.GetCommandName() -eq 'Import-ScanResults' }).Count })
            $server.Count | Should Be 1
            $calls = @($server[0].Body.FindAll($isCommand, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $watched -contains $_ })
            $calls -join ',' | Should Be ($watched -join ',')
        }
        It 'gives no warning when the lookup works' {
            $script:PhysicalLookupError | Should BeNullOrEmpty
            $state = Get-OrganizerState
            [bool]$state.PSObject.Properties['PhysicalLookupError'] | Should Be $true
            $state.PhysicalLookupError | Should BeNullOrEmpty
            $logLength = [IO.File]::ReadAllText($script:LogPath).Length
            Write-PhysicalLookupWarning
            [IO.File]::ReadAllText($script:LogPath).Length | Should Be $logLength
            Get-ErrorText { Assert-PhysicalLookup } | Should Be ''
        }
        It 'names the Windows folder when the lookup loads but finds nothing, keeps one line of a longer message, and a removal names the lookup' {
            try {
                & { function Get-PhysicalId([string]$Path) { return $null }; Test-PhysicalLookup }
                $script:PhysicalLookupError | Should Be "the Windows folder $($env:SystemRoot) could not be looked up"
                $script:PhysicalLoadError = "`r`n  C:\x\OrganizerPhysical.cs(15) :  Invalid   expression`r`n`r`nC:\x\OrganizerPhysical.cs(14) : // code"
                & { function Get-PhysicalId([string]$Path) { return $null }; Test-PhysicalLookup }
                $script:PhysicalLookupError | Should Be 'C:\x\OrganizerPhysical.cs(15) : Invalid expression'
                & {
                    function Get-PhysicalId([string]$Path) { return $null }
                    function Get-DriveBinEligibility { [pscustomobject]@{ Eligible = $true; Limit = $null; Reason = $null } }
                    (Get-RecycleBinEligibility "$removeDrive\nothing" 10).Reason
                } | Should Be 'Real-path lookup is not available'
            } finally { $script:PhysicalLoadError = $null; Test-PhysicalLookup }
            $script:PhysicalLookupError | Should BeNullOrEmpty
        }
        It 'refuses the review and the move while the lookup is missing' {
            $saved = @{ Scanned = $script:Scanned; Finished = $script:Finished; ApplyJob = $script:ApplyJob; KeepError = $script:KeepInPlaceError }
            # What the review and the move read before the check, stood in for: a plan with one move.
            function Get-OrganizerState { [pscustomobject]@{ Scanned = $true; AskCount = 0; MoveCount = 1 } }
            function Get-Plan { @() }
            try {
                $script:Scanned = $true; $script:Finished = $false; $script:KeepInPlaceError = $null
                $script:PhysicalLookupError = 'test reason'
                $refusal = 'Real-path lookup is not available (test reason), so nothing is moved. Restart the organizer; if this message stays, see the log file.'
                Get-ErrorText { Get-ReviewSummary } | Should Be $refusal
                Get-ErrorText { Start-ApplyJob } | Should Be $refusal
                [object]::ReferenceEquals($script:ApplyJob, $saved.ApplyJob) | Should Be $true
            } finally { $script:Scanned = $saved.Scanned; $script:Finished = $saved.Finished; $script:KeepInPlaceError = $saved.KeepError; Test-PhysicalLookup }
            $script:PhysicalLookupError | Should BeNullOrEmpty
        }
        It 'refuses every removal when the type loads but could not look up the Windows folder, as when it cannot load (step 17b)' {
            $sentToBin = New-Object 'System.Collections.Generic.List[string]'
            # Windows' Recycle Bin call stood in: nothing can reach the real Recycle Bin, whatever the checks say.
            function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) { [void]$sentToBin.Add($Path) }
            $root = "$removeDrive\S17b"
            foreach ($file in @(@('Empty\Thumbs.db', 'thumbs'), @('Keep\a.txt', 'same text'), @('Del\a.txt', 'same text'), @('solo.txt', 'solo'))) {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$root\$($file[0])")); [IO.File]::WriteAllText("$root\$($file[0])", $file[1])
            }
            $saved = @{ Roots = $script:ScanRoots; Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs }
            try {
                # The type works here; the lookup is marked missing as Test-PhysicalLookup marks it when the Windows folder fails.
                [bool](Get-PhysicalId "$root\solo.txt") | Should Be $true
                $script:PhysicalLookupError = "the Windows folder $($env:SystemRoot) could not be looked up"
                Get-PhysicalId "$root\solo.txt" | Should BeNullOrEmpty
                # Not parked in _to_delete either (the real drive check: a subst drive has no Recycle Bin, so Windows' call
                # is never reached).
                $Settings.UseToDeleteFolder = $true
                Get-ToDeletePath "$root\solo.txt" 'S17b' | Should BeNullOrEmpty
                $sent = Send-ToBinOrParked "$root\solo.txt" $false 4 'S17b'
                "$($sent.How)|$($sent.Reason)" | Should Be "|$((Get-DriveBinEligibility "$root\solo.txt" 4).Reason), and it could not be moved to _to_delete on its own drive either"
                Test-Path -LiteralPath "$removeDrive\_to_delete\S17b" | Should Be $false
                # From here the drive says yes, so only the lookup can refuse.
                function Get-DriveBinEligibility { [pscustomobject]@{ Eligible = $true; Limit = $null; Reason = $null } }
                (Get-RecycleBinEligibility "$root\solo.txt" 4).Reason | Should Be 'Real-path lookup is not available'
                $script:Job = $null; $script:ScanRoots = @($root)
                $r = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$root\Empty") })
                @($r.Lines) -join '|' | Should Be "Empty folder left alone (Real-path lookup is not available, so it could not go to the Recycle Bin): $root\Empty"
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($path in "$root\Keep\a.txt", "$root\Del\a.txt") {
                    $info = Get-Item -LiteralPath $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = $info.DirectoryName; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = (Get-WholeFileHash $path); Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'; $count[$script:Files[0].Hash] = 2
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)); LiveEmptied = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $r = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $script:Files[0].Hash; delete = @("$root\Del\a.txt") }) })
                @($r.Lines) -join '|' | Should Be "Left alone (Real-path lookup is not available, so it could not go to the Recycle Bin): $root\Del\a.txt"
                $sentToBin.Count | Should Be 0
                "$(Test-Path -LiteralPath "$root\solo.txt") $(Test-Path -LiteralPath "$root\Empty\Thumbs.db") $(Test-Path -LiteralPath "$root\Del\a.txt")" | Should Be 'True True True'
            } finally { $Settings.UseToDeleteFolder = $true; $script:ScanRoots = $saved.Roots; $script:Job = $saved.Job; $script:Files = $saved.Files; $script:Dirs = $saved.Dirs; Test-PhysicalLookup }
            $script:PhysicalLookupError | Should BeNullOrEmpty
        }
    }

    Describe 'Recovery, EFI and OEM partitions known by their partition type too (step 20)' {
        $partStay = 'On a boot or recovery partition: searched for duplicates, never moved or removed'
        $partLock = 'on a boot or recovery partition: never removed'
        $gptRecovery = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'; $gptEfi = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'; $gptData = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
        # Stands in for Windows' list of partitions, read in the real background runspace: one row "path|GPT type|MBR type"
        # each, or the reader's own text ($Body). Starts afresh: nothing read yet, no read running.
        $useTypes = {
            param([string[]]$Rows, [string]$Body = $null)
            if (-not $Body) { $Body = '@(' + ((@($Rows) | ForEach-Object { $part = $_ -split '\|'; "[pscustomobject]@{ Paths = @('$($part[0].Replace("'", "''"))'); GptType = '$($part[1])'; MbrType = $([int]$part[2]) }" }) -join ', ') + ')' }
            if ($script:PartitionTypeRead) { try { $script:PartitionTypeRead.Shell.Dispose() } catch {} }
            $script:PartitionTypeReader = [scriptblock]::Create($Body)
            $script:PartitionTypeMap = $null; $script:PartitionTypeLetters = $null; $script:PartitionTypeRead = $null; $script:PartitionTypeFailed = $false; $script:PartitionTypeLongWaitOver = $false
            Clear-InstallRootCache
        }
        $logLength = { if (Test-Path -LiteralPath $script:LogPath) { ([IO.File]::ReadAllText($script:LogPath)).Length } else { 0 } }
        $logSince = { param([int]$From) $text = if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath) } else { '' }; $text.Substring([Math]::Min($From, $text.Length)) }

        It 'counts a drive of a recovery type as a partition, whatever it holds and however big it is; Windows still comes first' {
            # The boot-copies drive holds no boot files right in it, and is as big as the drive %TEMP% is on.
            & $useTypes @("$bootCopyDrive\|$gptRecovery|0", "$windowsDrive\|$gptEfi|0")
            try {
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                "$(Get-InstallKind "$bootCopyDrive\") $(Test-BootPartitionRoot "$bootCopyDrive\") $(Get-InstallKind "$windowsDrive\") $(Test-BootPartitionRoot "$windowsDrive\")" | Should Be 'Boot True Windows False'
                # The copy of a boot partition in it is on the partition now, like everything else on it.
                Get-BootPartitionOf "$bootCopyDrive\Backup\SysRes\Stuff\s.txt" | Should Be "$bootCopyDrive\"
                $body = ConvertTo-Json -Compress -InputObject ([pscustomobject]@{ purpose = 'scan'; paths = @("$bootCopyDrive\", "$bootCopyDrive\Twin", "$windowsDrive\") })
                $results = @(((Get-ApiResponse '/api/validate' 'POST' $body).Body | ConvertFrom-Json).Results)
                (@($results | ForEach-Object { "$($_.HoldsWindows)/$($_.BootFiles)/$($_.BootPartition)" }) -join ',') | Should Be 'False/True/True,False/False/True,True/False/False'
                Invoke-TestScan @("$bootCopyDrive\Twin")
                (@($script:Tops | ForEach-Object { "$($_.Name) : $($_.UnsafeReason)" } | Sort-Object) -join '|') | Should Be "a.txt : $partStay|Empty : $partStay"
                @($script:EmptyFolders).Count | Should Be 0
                Get-ProtectionReason "$bootCopyDrive\Twin\a.txt" $false @() $true | Should Be $partStay
                Get-LockReason "$bootCopyDrive\Twin\a.txt" $false | Should Be $partLock
                (Get-ErrorText { Resolve-SafeDestination "$bootCopyDrive\Twin" @() }) | Should Be "A folder in a boot or recovery partition cannot be used as a destination: $bootCopyDrive\Twin"
            } finally { & $useTypes -Body '@()' }
        }
        It 'knows the GPT recovery and EFI types and the MBR types 0x27, 0x12 and 0xEF; basic data adds nothing, and boot files still count' {
            $map = ConvertTo-PartitionTypeMap @(
                [pscustomobject]@{ Paths = @('Q:\', '\\?\Volume{0}\'); GptType = $gptRecovery.ToUpperInvariant(); MbrType = 0 },
                [pscustomobject]@{ Paths = @('R:\'); GptType = $gptEfi; MbrType = 0 },
                [pscustomobject]@{ Paths = @('S:\'); GptType = ''; MbrType = 0x27 },
                [pscustomobject]@{ Paths = @('T:\'); GptType = $null; MbrType = 0x12 },
                [pscustomobject]@{ Paths = @('U:\'); GptType = ''; MbrType = 0xEF },
                [pscustomobject]@{ Paths = @('V:\'); GptType = $gptData; MbrType = 0 },
                [pscustomobject]@{ Paths = @('W:\', 'C:\Mount\Data\'); GptType = ''; MbrType = 7 },
                [pscustomobject]@{ Paths = @('C:\Mount\Recovery\'); GptType = ''; MbrType = 0x27 })
            (@($map.Keys | Sort-Object | ForEach-Object { "$_=$($map[$_])" }) -join ' ') | Should Be 'C:\Mount\Recovery=recovery Q:\=recovery R:\=EFI S:\=recovery T:\=OEM U:\=EFI'
            # The boot drive is a plain data partition here (as the "System Reserved" drive of an MBR disk is): its boot files
            # still make it one. The boot-copies drive, type 7 and without them, is none.
            & $useTypes @("$bootDrive\|$gptData|0", "$bootCopyDrive\||7")
            try {
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                "$(Get-InstallKind "$bootDrive\") $(Test-BootPartitionRoot "$bootDrive\") [$(Get-InstallKind "$bootCopyDrive\")]" | Should Be 'Boot True []'
            } finally { & $useTypes -Body '@()' }
        }
        It 'counts a folder a typed partition is mounted on as the partition (a junction stands in for the mount folder)' {
            $mounted = "$bootCopyDrive\Typed mount"
            if (-not (Test-Path -LiteralPath $mounted)) { [void](New-Item -ItemType Junction -Path $mounted -Target (Join-Path $bootCopyRoot 'Twin')) }
            & $useTypes @("$mounted\||39")
            try {
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                "$(Get-InstallKind $mounted) $(Test-BootPartitionRoot $mounted) $(Find-BootPartition "$mounted\Empty")" | Should Be "Boot True $mounted"
                # Only the access path is typed: the folder it leads to, by its own path, is not the partition.
                [string](Get-InstallKind "$bootCopyDrive\Twin") | Should Be ''
                (Get-ErrorText { Resolve-SafeDestination "$mounted\Empty" @() }) | Should Be "A folder in a boot or recovery partition cannot be used as a destination: $mounted\Empty"
            } finally {
                if (Test-Path -LiteralPath $mounted) { [IO.Directory]::Delete($mounted) }
                & $useTypes -Body '@()'
            }
        }
        It 'falls back to the boot files when the read fails: nothing more is protected, one log line, and a scan start tries again' {
            $from = & $logLength
            & $useTypes -Body "throw 'no storage provider'"
            try {
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                "$($script:PartitionTypeFailed) $($script:PartitionTypeMap.Count) [$(Get-InstallKind "$bootCopyDrive\")] $(Get-InstallKind "$bootDrive\")" | Should Be 'True 0 [] Boot'
                ([regex]::Matches((& $logSince $from), [regex]::Escape('Partition types could not be read (no storage provider): boot and recovery partitions are known by their files only.'))).Count | Should Be 1
                # The folder browser does not try again while the drive letters stay; the start of a scan does.
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Browse
                $null -eq $script:PartitionTypeRead | Should Be $true
                $script:PartitionTypeReader = [scriptblock]::Create("@([pscustomobject]@{ Paths = @('$bootCopyDrive\'); GptType = '$gptRecovery'; MbrType = 0 })")
                Invoke-TestScan @("$bootCopyDrive\Twin")
                "$($script:PartitionTypeFailed) $(Get-InstallKind "$bootCopyDrive\")" | Should Be 'False Boot'
            } finally { & $useTypes -Body '@()' }
        }
        It 'does not hold up the folder browser for a slow read; a scan start waits for it; only one start a run waits in vain; a read with no answer is given up' {
            & $useTypes -Body "Start-Sleep -Milliseconds 1500; @([pscustomobject]@{ Paths = @('$bootCopyDrive\'); GptType = ''; MbrType = 39 })"
            try {
                $watch = [Diagnostics.Stopwatch]::StartNew()
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Browse
                $watch.ElapsedMilliseconds -lt 1000 | Should Be $true
                $browse = Get-BrowseState "$bootCopyDrive\"
                # Still running: the browser answered with the boot files only.
                $null -ne $script:PartitionTypeRead | Should Be $true
                (@($browse.Drives | Where-Object { $_.Root -eq "$bootCopyDrive\" } | ForEach-Object { $_.BootFiles }) -join ',') | Should Be 'False'
                Invoke-TestScan @("$bootCopyDrive\Twin")
                Get-ProtectionReason "$bootCopyDrive\Twin\a.txt" $false @() $true | Should Be $partStay
                # A start that waits in vain (here 1 second for a read of 6): written once, and no later start waits.
                $from = & $logLength
                & $useTypes -Body 'Start-Sleep -Milliseconds 6000; @()'
                $script:PartitionTypeWaitMs.Job = 1000
                $watch.Restart(); Sync-PartitionTypes $script:PartitionTypeWaitMs.Job; $first = $watch.ElapsedMilliseconds
                $watch.Restart(); Sync-PartitionTypes $script:PartitionTypeWaitMs.Job; $second = $watch.ElapsedMilliseconds
                "$($first -ge 900) $($second -lt 500) $($script:PartitionTypeLongWaitOver)" | Should Be 'True True True'
                ([regex]::Matches((& $logSince $from), [regex]::Escape('Partition types were not read within 1 seconds: boot and recovery partitions are known by their files only for now.'))).Count | Should Be 1
                # A read with no answer at all is given up (here after 2 seconds): one line, and the next start reads again.
                $script:PartitionTypeWaitMs.GiveUp = 2000
                Start-Sleep -Milliseconds 1200
                $from = & $logLength
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Browse
                "$($null -eq $script:PartitionTypeRead) $($script:PartitionTypeFailed)" | Should Be 'True True'
                ([regex]::Matches((& $logSince $from), [regex]::Escape('Partition types could not be read (no answer within 2 seconds): boot and recovery partitions are known by their files only.'))).Count | Should Be 1
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
                $null -ne $script:PartitionTypeRead | Should Be $true
            } finally {
                $script:PartitionTypeWaitMs.Job = 20000; $script:PartitionTypeWaitMs.GiveUp = 60000
                & $useTypes -Body '@()'
            }
        }
        It 'reads the types again when the drive letters change, also while a read runs, and looks everything up again with a new read' {
            & $useTypes @("$bootCopyDrive\|$gptRecovery|0")
            try {
                # Nothing read yet: the drive is no partition, and that answer is kept until a read comes in.
                [string](Get-InstallKind "$bootCopyDrive\") | Should Be ''
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                Get-InstallKind "$bootCopyDrive\" | Should Be 'Boot'
                Sync-PartitionTypes 0
                $null -eq $script:PartitionTypeRead | Should Be $true
                function Get-DriveLetterSet { 'C:\,Q:\' }
                Sync-PartitionTypes 0
                $null -ne $script:PartitionTypeRead | Should Be $true
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
                $script:PartitionTypeLetters | Should Be 'C:\,Q:\'
                # A letter that comes while a read runs: the start of a scan, a move or a removal reads again for it.
                $script:PartitionTypeReader = [scriptblock]::Create('Start-Sleep -Milliseconds 800; @()')
                function Get-DriveLetterSet { 'C:\,Q:\,R:\' }
                Sync-PartitionTypes 0
                function Get-DriveLetterSet { 'C:\,Q:\,R:\,S:\' }
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
                "$($script:PartitionTypeLetters) $($null -eq $script:PartitionTypeRead)" | Should Be 'C:\,Q:\,R:\,S:\ True'
            } finally { & $useTypes -Body '@()' }
        }
        It 'reads Windows'' own list of partitions without admin rights (read-only), and waits for it at each start (the source)' {
            & $useTypes -Body $realPartitionTypeReader.ToString()
            try {
                Sync-PartitionTypes $script:PartitionTypeWaitMs.Job
                "$($null -eq $script:PartitionTypeRead) $($null -ne $script:PartitionTypeMap)" | Should Be 'True True'
                $rows = try { @(& $realPartitionTypeReader) } catch { @() }
                @($rows | Where-Object { -not ($_.PSObject.Properties['Paths'] -and $_.PSObject.Properties['GptType'] -and $_.PSObject.Properties['MbrType']) }).Count | Should Be 0
            } finally { & $useTypes -Body '@()' }
            $text = Get-OrganizerSourceText $copyRoot -ScriptsOnly
            foreach ($pair in @('Get-BrowseState=Browse', 'Start-ScanJob=Job', 'Start-ApplyJob=Job', 'Invoke-Dedupe=Job', 'Remove-EmptyFolders=Job', 'Remove-LiveDuplicates=Job')) {
                $name, $wait = $pair -split '='
                $body = [regex]::Match($text, "(?s)\nfunction $([regex]::Escape($name))\b.*?\n}\n").Value
                "$name $($body.Contains("Sync-PartitionTypes `$script:PartitionTypeWaitMs.$wait"))" | Should Be "$name True"
            }
            [regex]::IsMatch($text, "'/api/validate' \{\s+\`$roots = Get-ProtectedRoots\s+Sync-PartitionTypes \`$script:PartitionTypeWaitMs\.Check") | Should Be $true
            [regex]::IsMatch($text, "try \{\s+# Partition types[^\n]*\n\s+Sync-PartitionTypes 0\s+\`$script:Token") | Should Be $true
        }
    }

    Describe 'Nothing in a chosen folder inside a running program or installed app is moved or removed (step 21b)' {
        It 'keeps the guard list apart from the roots the scan skips' {
            $savedRoots = $script:ScanRoots
            try {
                $script:ScanRoots = @('X:\a\b')
                $roots = @('X:\a', 'X:\a\b', 'X:\a\b\c', 'X:\z')
                ((Get-AncestorRoots $roots) -join '|') | Should Be 'X:\a'
                ((Get-LocalRoots $roots) -join '|') | Should Be 'X:\a\b|X:\a\b\c'
                ((Get-GuardRoots $roots) -join '|') | Should Be 'X:\a\b|X:\a\b\c|X:\a'
            } finally { $script:ScanRoots = $savedRoots }
        }
        It 'still compares a chosen folder inside an installed app, and locks and blocks all of it' {
            Remove-UnitFixture
            try {
                New-UnitFile 'Apps\Foo\data\x.dat' 60; New-UnitFile 'Apps\Foo\data\Empty\.keep' 61; New-UnitFile 'Downloads\x.dat' 60
                [void][IO.Directory]::CreateDirectory("$moveSrc\U21\Apps\Foo\data\Hollow")
                $app = "$moveSrc\U21\Apps\Foo"; $data = "$app\data"
                # The app is installed or started after the folder was chosen: the first look at the protected roots (when the scan
                # starts) finds nothing, the next one (when step 4 begins) finds it. Choosing the folder is refused otherwise.
                $script:Looks21 = 0
                function Get-ProtectedRoots { $script:Looks21++; if ($script:Looks21 -le 1) { return , (New-Object 'System.Collections.Generic.List[string]') }; return , (New-Object 'System.Collections.Generic.List[string]' (,[string[]]@($app))) }
                Invoke-TestScan @($data, "$moveSrc\U21\Downloads")
                # The scan did not skip the chosen folder: the guard root is not a local root.
                @($script:Job.LocalRoots).Count | Should Be 0
                @($script:Job.GuardRoots) -contains $app | Should Be $true
                $groups = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'x.dat' }).Count })
                $groups.Count | Should Be 1
                $inApp = @($groups[0].Members | Where-Object { $_.Path -like '*\data\x.dat' })[0]
                $loose = @($groups[0].Members | Where-Object { $_.Path -like '*\Downloads\x.dat' })[0]
                "$($inApp.Locked) $($inApp.Keep) $($loose.Locked) $($loose.Delete)" | Should Be 'True True False True'
                $inApp.LockReason | Should Be "inside a running program or installed app ($app): never removed"
                @($script:Tops | Where-Object { $_.Root -eq $data -and $_.UnsafeReason -ne "Belongs to a running program or installed app ($app)" }).Count | Should Be 0
                $role = @($script:RootRoles | Where-Object { $_.Path -eq $data })[0]
                $script:TopById[$role.GroupId].UnsafeReason | Should Be "Belongs to a running program or installed app ($app)"
                "$($role.AutoRole) $($role.CanSwitch)" | Should Be 'group False'
                $role.Reason | Should Be "inside a running program or installed app ($app): it stays where it is; it is still searched for duplicates"
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("Chosen folder kept in place as one group (inside a running program or installed app): $data"))
                (@($script:EmptyFolders | ForEach-Object { $_.Path }) -join '|') | Should BeNullOrEmpty
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("The chosen folder $data is inside a running program or installed app ($app): it is searched for duplicates, but nothing in it is moved or removed."))
                # Removal refuses it: a selected copy, and an empty folder.
                $error21 = Get-ErrorText { Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $groups[0].Id; delete = @($inApp.Path) }) }) }
                $error21 | Should Match 'cannot be removed: inside a running program or installed app'
                Get-EmptyFolderBlock "$data\Hollow" | Should Be "Belongs to a running program or installed app ($app)"
                [void][IO.Directory]::CreateDirectory("$moveSrc\U21\Downloads\Sub")
                Get-EmptyFolderBlock "$moveSrc\U21\Downloads\Sub" | Should BeNullOrEmpty
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
    }
    Describe 'A running program or installed app inside the chosen folders locks what is in it and what holds it (step 21b)' {
        It 'fills the lock set with every root, not only a single one' {
            Remove-UnitFixture
            try {
                New-UnitFile 'P\App\app.exe' 70; New-UnitFile 'P\App\a.dat' 71; New-UnitFile 'P\b.dat' 72
                $app = "$moveSrc\U21\P\App"
                function Get-ProtectedRoots { return , (New-Object 'System.Collections.Generic.List[string]' (,[string[]]@($app, "$app\app.exe"))) }
                Invoke-TestScan @("$moveSrc\U21\P")
                $script:LockRootSet.Count | Should Be 2
                $script:LockRootSet.Contains($app) | Should Be $true
                Get-LockReason "$app\a.dat" $false | Should Be "inside a running program or installed app ($app): never removed"
                Get-LockReason "$moveSrc\U21\P" $true | Should Match '^holds a running program or installed app \('
                Get-LockReason "$moveSrc\U21\P\b.dat" $false | Should BeNullOrEmpty
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-UnitFixture }
        }
    }
    function New-Zip22([string]$Relative, [string[]]$Entries) {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $path = Join-Path "$moveSrc\U22" $Relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        $zip = [IO.Compression.ZipFile]::Open($path, 'Create')
        try {
            foreach ($entry in $Entries) {
                $item = $zip.CreateEntry($entry)
                $writer = New-Object IO.StreamWriter($item.Open())
                try { $writer.Write("text of $entry " * 60) } finally { $writer.Dispose() }
            }
        } finally { $zip.Dispose() }
    }
    function New-ZipAt([string]$Path, [string[]]$Entries) {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
        $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
        try {
            foreach ($entry in $Entries) {
                $item = $zip.CreateEntry($entry)
                $writer = New-Object IO.StreamWriter($item.Open())
                try { $writer.Write("text of $entry " * 60) } finally { $writer.Dispose() }
            }
        } finally { $zip.Dispose() }
    }
    function New-File22([string]$Relative, [int]$Seed, [int]$Size = 4096) {
        $path = Join-Path "$moveSrc\U22" $Relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        $bytes = New-Object byte[] $Size
        (New-Object Random $Seed).NextBytes($bytes)
        [IO.File]::WriteAllBytes($path, $bytes)
    }
    function Remove-Fixture22 { if (Test-Path -LiteralPath "$moveSrc\U22") { Remove-Item -LiteralPath "$moveSrc\U22" -Recurse -Force -ErrorAction SilentlyContinue } }
    Describe 'A zipped book is sorted like the book it holds (step 22)' {
        It 'knows a book or document by the extension before .zip, and only those' {
            Get-Category 'Name.fb2.zip' | Should Be 'Books'
            Get-Category 'Name.EPUB.ZIP' | Should Be 'Books'
            Get-Category 'Name.pdf.zip' | Should Be 'Documents'
            Get-Category 'Name.jpg.zip' | Should Be 'Other'
            Get-Category 'Name.zip' | Should Be 'Other'
            Get-Category '.zip' | Should Be 'Other'
            Get-Category 'Name.fb2' | Should Be 'Books'
            Get-Category 'Name.fb2.rar' | Should Be 'Other'
        }
        It 'looks inside a plain-named zip: only book files make it a book, one document makes it a document' {
            Remove-Fixture22
            try {
                $inner = "$([char]0x417)$([char]0x430)$([char]0x43F)$([char]0x456)$([char]0x432)"
                New-Zip22 'Z\one.zip' @("$inner Ostapa.fb2"); New-Zip22 'Z\two.zip' @('a.fb2', 'b.epub'); New-Zip22 'Z\nested.zip' @('Sub/a.fb2')
                New-Zip22 'Z\junk.zip' @('a.fb2', '__MACOSX/._a.fb2', 'Thumbs.db'); New-Zip22 'Z\doc.zip' @('a.pdf')
                New-Zip22 'Z\cover.zip' @('a.fb2', 'c.jpg'); New-Zip22 'Z\pdfs.zip' @('a.pdf', 'b.pdf'); New-Zip22 'Z\proj.zip' @('main.c', 'util.c')
                New-Zip22 'Z\many.zip' @(1..60 | ForEach-Object { "b$_.fb2" }); New-Zip22 'Z\empty.zip' @()
                New-File22 'Z\corrupt.zip' 7 300
                $look = { param($Name) $item = Get-Item -LiteralPath "$moveSrc\U22\Z\$Name"; $found = Get-ZipContentCategory $item.FullName $item.Length; if ($found) { $found.Category } else { 'none' } }
                (& $look 'one.zip') | Should Be 'Books'
                (& $look 'two.zip') | Should Be 'Books'
                (& $look 'nested.zip') | Should Be 'Books'
                (& $look 'junk.zip') | Should Be 'Books'
                (& $look 'doc.zip') | Should Be 'Documents'
                foreach ($name in 'cover.zip', 'pdfs.zip', 'proj.zip', 'many.zip', 'empty.zip', 'corrupt.zip') { "$name $(& $look $name)" | Should Be "$name none" }
                (Get-ZipContentCategory "$moveSrc\U22\Z\one.zip" ([long]400MB)) | Should BeNullOrEmpty
                # What it reports holds the file types, never a name from inside the zip.
                $found = Get-ZipContentCategory "$moveSrc\U22\Z\one.zip" 4096
                (@($found.Extensions) -join ',') | Should Be '.fb2'
                ($found | ConvertTo-Json -Compress) | Should Not Match $inner
            } finally { Remove-Fixture22 }
        }
        It 'sorts the zips of a chosen folder, counts them in the log, looks inside every plain-named zip, and leaks no name from inside' {
            Remove-Fixture22
            try {
                $inner = "$([char]0x417)$([char]0x430)$([char]0x43F)$([char]0x456)$([char]0x432) $([char]0x41E)$([char]0x441)$([char]0x442)$([char]0x430)$([char]0x43F)$([char]0x430)"
                $d = 'Downloads'
                New-Zip22 "$d\Book.fb2.zip" @("$inner.fb2"); New-Zip22 "$d\Notes.pdf.zip" @('n.pdf'); New-Zip22 "$d\Photo.jpg.zip" @('p.jpg')
                New-Zip22 "$d\One.zip" @("$inner.fb2"); New-Zip22 "$d\Two.zip" @('a.fb2', 'b.epub'); New-Zip22 "$d\Doc.zip" @('d.pdf')
                New-Zip22 "$d\Cover.zip" @('a.fb2', 'c.jpg'); New-Zip22 "$d\Proj.zip" @('main.c', 'util.c'); New-Zip22 "$d\Pair.zip" @('a.pdf', 'b.pdf')
                New-File22 "$d\Corrupt.zip" 9 300; New-Zip22 "$d\Lab5.zip" @('x.c'); New-File22 "$d\Lab5\x.c" 10
                New-Zip22 "$d\Sub\Inner.zip" @("$inner.fb2"); New-File22 "$d\plain.txt" 11
                $reads = $script:ZipLookReads
                Invoke-TestScan @("$moveSrc\U22\$d")
                $category = { param($Name) @($script:Tops | Where-Object { $_.Name -eq $Name })[0].Class.Category }
                $expected = [ordered]@{ 'Book.fb2.zip' = 'Books'; 'Notes.pdf.zip' = 'Documents'; 'Photo.jpg.zip' = 'Other'; 'One.zip' = 'Books'; 'Two.zip' = 'Books'; 'Doc.zip' = 'Documents'
                    'Cover.zip' = 'Other'; 'Proj.zip' = 'Other'; 'Pair.zip' = 'Other'; 'Corrupt.zip' = 'Other'; 'Lab5.zip' = 'Other'; 'plain.txt' = 'Documents'; 'Sub' = 'Books' }
                foreach ($name in $expected.Keys) { "$name $(& $category $name)" | Should Be "$name $($expected[$name])" }
                (Get-TopCategory (@($script:Tops | Where-Object { $_.Name -eq 'One.zip' })[0])) | Should Be 'Books'
                @($script:Tops | Where-Object { $_.Name -eq 'One.zip' })[0].Class.Reasons[0] | Should Be 'zip that holds only book files (.fb2)'
                @($script:Tops | Where-Object { $_.Name -eq 'Book.fb2.zip' })[0].Class.Reasons[0] | Should Be 'zip named like a book (before .zip)'
                # Looked into: every plain-named zip, in a subfolder too, and the two named by type (their inner file is needed to find copies of the book).
                ($script:ZipLookReads - $reads) | Should Be 12
                $log = [IO.File]::ReadAllText($script:LogPath)
                $log | Should Match ([regex]::Escape('Zips recognised by name: 2, by look inside: 4 (Books 4, Documents 2).'))
                # No name from inside a zip is kept anywhere: the testing zip holds the log line but none of those names.
                $zipTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                ($zipTexts.Values -join "`n") | Should Match 'Zips recognised by name: 2, by look inside: 4 \(Books 4, Documents 2\)'
                (Find-NamesInZip $zipTexts @($inner, "$([char]0x417)$([char]0x430)$([char]0x43F)$([char]0x456)$([char]0x432)") -AnyCase) -join "`n" | Should BeNullOrEmpty
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'sorts a folder of zipped books as books, and looks inside the zips in slices so that the page keeps answering' {
            Remove-Fixture22
            try {
                foreach ($k in 1..300) { New-Zip22 ('Fiction\Title ' + $k + '.zip') @("Book $k.fb2") }
                New-File22 'Fiction\readme.txt' 31
                $reads = $script:ZipLookReads
                Start-ScanJob @("$moveSrc\U22") $false
                $slices = 0; $zipSlices = 0; $longest = 0
                while ((Test-ScanRunning) -and $slices -lt 20000) {
                    $clock = [Diagnostics.Stopwatch]::StartNew()
                    Invoke-ScanSlice 20 | Out-Null
                    if ($clock.ElapsedMilliseconds -gt $longest) { $longest = $clock.ElapsedMilliseconds }
                    if ($script:Job.FoldStage -eq 'looking inside zips') { $zipSlices++ }
                    $slices++
                }
                Test-ScanRunning | Should Be $false
                ($script:ZipLookReads - $reads) | Should Be 300
                $zipSlices | Should BeGreaterThan 2
                # A slice is asked for 20 ms and takes about one zip more than that; a pause of a second or more would show.
                $longest | Should BeLessThan 1500
                @($script:Tops | Where-Object { $_.Name -eq 'Fiction' })[0].Class.Category | Should Be 'Books'
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape('Zips recognised by name: 0, by look inside: 300 (Books 300, Documents 0). Looked inside 300 zips'))
                @($script:Files | Where-Object { $_.Extension -eq '.zip' -and $_.Category -ne 'Books' }).Count | Should Be 0
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'counts a zipped book of a duplicate group in its category, in the totals and in the page state' {
            Remove-Fixture22
            try {
                New-Zip22 'Dup\a\One.zip' @('Same.fb2'); New-Zip22 'Dup\a\Two.zip' @('Other.fb2'); New-File22 'Dup\a\note.bin' 41 10
                New-Item -ItemType Directory -Path "$moveSrc\U22\Dup\b" -Force | Out-Null
                Copy-Item -LiteralPath "$moveSrc\U22\Dup\a\One.zip" -Destination "$moveSrc\U22\Dup\b\One.zip"
                New-File22 'Dup\b\other.bin' 42 10
                $reads = $script:ZipLookReads
                Invoke-TestScan @("$moveSrc\U22\Dup")
                # Two zips share a folder (the lock answer is kept per folder) and every one is looked into once.
                ($script:ZipLookReads - $reads) | Should Be 3
                $groups = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'One.zip' }).Count })
                $groups.Count | Should Be 1
                $groups[0].Category | Should Be 'Books'
                (@($groups[0].Members | ForEach-Object { $_.Category }) -join ',') | Should Be 'Books,Books'
                $script:Job.CatFiles['Books'] | Should Be 3
                $script:Job.CatFiles['Other'] | Should Be 2
                $script:Job.CatBytes['Books'] | Should Be (@($script:Files | Where-Object { $_.Category -eq 'Books' } | Measure-Object Size -Sum).Sum)
                (@($script:Tops | Where-Object { $_.Name -eq 'a' })[0].Class.Category) | Should Be 'Books'
                @($script:Tops | Where-Object { $_.Name -eq 'b' })[0].Class.Category | Should Be 'Books'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'sorts a folder of zipped books that is a duplicate of another, listed under Books and not under Other' {
            Remove-Fixture22
            try {
                foreach ($folder in 'Books1', 'Books2') { New-Zip22 "Fold\$folder\One.zip" @('Same.fb2'); New-Zip22 "Fold\$folder\Two.zip" @('Other.fb2') }
                Copy-Item -LiteralPath "$moveSrc\U22\Fold\Books1\One.zip" -Destination "$moveSrc\U22\Fold\Books2\One.zip" -Force
                Copy-Item -LiteralPath "$moveSrc\U22\Fold\Books1\Two.zip" -Destination "$moveSrc\U22\Fold\Books2\Two.zip" -Force
                Invoke-TestScan @("$moveSrc\U22\Fold")
                $folderGroups = @($script:DupGroups | Where-Object { $_.Kind -ne 'files' -and @($_.Members | Where-Object { $_.Name -in 'Books1', 'Books2' }).Count })
                $folderGroups.Count | Should BeGreaterThan 0
                foreach ($group in $folderGroups) {
                    $group.Category | Should Be 'Books'
                    (@($group.Members | ForEach-Object { $_.Category }) -join ',') | Should Be 'Books,Books'
                }
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'gives an overlapping pair of folders the category of their own files, not of the zips below them' {
            Remove-Fixture22
            try {
                foreach ($folder in 'PA', 'PB') { New-File22 "Pair\$folder\s.bin" 51 3000; New-Zip22 "Pair\$folder\sub\y.zip" @('Same.fb2') }
                New-File22 'Pair\PA\a.bin' 52 100; New-File22 'Pair\PB\b.bin' 53 100
                Copy-Item -LiteralPath "$moveSrc\U22\Pair\PA\sub\y.zip" -Destination "$moveSrc\U22\Pair\PB\sub\y.zip" -Force
                Invoke-TestScan @("$moveSrc\U22\Pair")
                $pairs = @($script:DupGroups | Where-Object { $_.Kind -eq 'pair' -and @($_.Members | Where-Object { $_.Name -in 'PA', 'PB' }).Count })
                $pairs.Count | Should Be 1
                (@($pairs[0].Members | ForEach-Object { $_.Category }) -join ',') | Should Be 'Other,Other'
                @($script:Files | Where-Object { $_.Name -eq 'y.zip' -and $_.Category -ne 'Books' }).Count | Should Be 0
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'can be continued after a stop in the middle of the zip pass, and finishes with the same categories' {
            Remove-Fixture22
            try {
                # Three pairs of identical folders of zipped books, so that several groups are worked out again.
                foreach ($n in 1..3) {
                    foreach ($folder in "Books$($n)a", "Books$($n)b") { New-Zip22 "Cont\$folder\One$n.zip" @("Same$n.fb2"); New-Zip22 "Cont\$folder\sub\Two$n.zip" @("Other$n.fb2") }
                    foreach ($relative in "One$n.zip", "sub\Two$n.zip") { Copy-Item -LiteralPath "$moveSrc\U22\Cont\Books$($n)a\$relative" -Destination "$moveSrc\U22\Cont\Books$($n)b\$relative" -Force }
                }
                foreach ($k in 1..200) { New-Zip22 ('Cont\Many\Title ' + $k + '.zip') @("Book $k.fb2") }
                New-Zip22 'Cont\Loose.zip' @('Loose.fb2')
                Start-ScanJob @("$moveSrc\U22\Cont") $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000 -and -not ($script:Job.ZipPass -and $script:Job.ZipPass.Index -gt 5)) { Invoke-ScanSlice 1 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $true
                Stop-ScanJob
                $script:Scanned | Should Be $false
                Start-ScanJob @("$moveSrc\U22\Cont") $true
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000) { Invoke-ScanSlice 20 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $false
                $script:Job.Error | Should BeNullOrEmpty
                $script:Scanned | Should Be $true
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Continued scan: loaded'
                $folderGroups = @($script:DupGroups | Where-Object { $_.Kind -ne 'files' -and @($_.Members | Where-Object { $_.Name -like 'Books?[ab]' }).Count })
                $folderGroups.Count | Should Be 3
                foreach ($group in $folderGroups) { $group.Category | Should Be 'Books' }
                @($script:Files | Where-Object { $_.Extension -eq '.zip' -and $_.Category -ne 'Books' }).Count | Should Be 0
                # A loose book zip of the chosen folder is still a book after the resume (what the pass found is not kept in the saved state).
                $loose = @($script:Tops | Where-Object { $_.Name -eq 'Loose.zip' })[0]
                "$($loose.Class.Category) $(Get-TopCategory $loose)" | Should Be 'Books Books'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'keeps the live review closed while the zips are looked into, and open again after, with the right categories from the start' {
            Remove-Fixture22
            try {
                foreach ($n in 1..2) {
                    foreach ($folder in "Live$($n)a", "Live$($n)b") { New-Zip22 "Live\$folder\One$n.zip" @("Same$n.fb2") }
                    Copy-Item -LiteralPath "$moveSrc\U22\Live\Live$($n)a\One$n.zip" -Destination "$moveSrc\U22\Live\Live$($n)b\One$n.zip" -Force
                }
                foreach ($k in 1..60) { New-Zip22 ('Live\Many\Title ' + $k + '.zip') @("Book $k.fb2") }
                Start-ScanJob @("$moveSrc\U22\Live") $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000 -and -not ($script:Job.ZipPass -and $script:Job.ZipPass.Index -gt 5)) { Invoke-ScanSlice 1 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $true
                Test-LiveReady $script:Job | Should Be $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000 -and -not (Test-LiveReady $script:Job)) { Invoke-ScanSlice 20 | Out-Null; $slices++ }
                Test-LiveReady $script:Job | Should Be $true
                $script:Job.ZipPass | Should BeNullOrEmpty
                @($script:Files | Where-Object { $_.Extension -eq '.zip' -and $_.Category -ne 'Books' }).Count | Should Be 0
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000) { Invoke-ScanSlice 20 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $false
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'opens the zips of a whole chosen drive, but not those in protected folders or a Windows installation' {
            $letter22 = Get-FreeDriveLetter
            $root22 = Join-Path $runRoot 'drive22'
            [void][IO.Directory]::CreateDirectory($root22)
            [void](& subst.exe "$($letter22):" $root22)
            try {
                $drive22 = "$($letter22):\"
                New-ZipAt "$($drive22)Top.zip" @('t.fb2'); New-ZipAt "$($drive22)Fiction\a.zip" @('a.fb2')
                foreach ($protected in 'System Volume Information', '$RECYCLE.BIN', 'WindowsApps', 'WpSystem', 'Windows') { New-ZipAt "$($drive22)$protected\p.zip" @('p.fb2') }
                New-ZipAt "$($drive22)Windows\System32\w.zip" @('w.fb2')
                [void][IO.Directory]::CreateDirectory("$($drive22)Windows\System32\config"); [IO.File]::WriteAllText("$($drive22)Windows\System32\config\SYSTEM", 'x')
                $reads = $script:ZipLookReads
                Invoke-TestScan @($drive22)
                ($script:ZipLookReads - $reads) | Should Be 2
                (@($script:Files | Where-Object { $_.Category -eq 'Books' } | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'a.zip,Top.zip'
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape('Zips recognised by name: 0, by look inside: 2 (Books 2, Documents 0). Looked inside 2 zips'))
            } finally {
                if (Test-ScanRunning) { Stop-ScanJob }
                [void](& subst.exe "$($letter22):" /D)
            }
        }
        It 'holds its place when paused during the zip pass, finishes when continued, and a stopped scan is left unfinished' {
            Remove-Fixture22
            try {
                foreach ($k in 1..400) { New-Zip22 ('Many\Title ' + $k + '.zip') @("Book $k.fb2") }
                $step = {
                    param($Until)
                    $slices = 0
                    while ((Test-ScanRunning) -and $slices -lt 20000 -and -not (& $Until)) { Invoke-ScanSlice 5 | Out-Null; $slices++ }
                }
                Start-ScanJob @("$moveSrc\U22") $false
                & $step { $script:Job.ZipPass -and $script:Job.ZipPass.Index -gt 5 }
                Test-ScanRunning | Should Be $true
                Set-ScanPaused $true
                $held = $script:Job.ZipPass.Index
                $held | Should BeGreaterThan 5
                $held | Should BeLessThan 400
                1..3 | ForEach-Object { Invoke-ScanSlice 50 | Out-Null }
                $script:Job.ZipPass.Index | Should Be $held
                Set-ScanPaused $false
                & $step { $false }
                Test-ScanRunning | Should Be $false
                $script:Scanned | Should Be $true
                [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape('by look inside: 400 (Books 400, Documents 0). Looked inside 400 zips'))
                # Stopped in the middle of the pass: the scan is not kept, and says nothing of a count it did not finish.
                $linesBefore = @(Select-String -LiteralPath $script:LogPath -Pattern 'Zips recognised by name' -SimpleMatch).Count
                Start-ScanJob @("$moveSrc\U22") $false
                & $step { $script:Job.ZipPass -and $script:Job.ZipPass.Index -gt 5 }
                Stop-ScanJob
                $script:Job | Should BeNullOrEmpty
                $script:Scanned | Should Be $false
                Test-ScanRunning | Should Be $false
                @(Select-String -LiteralPath $script:LogPath -Pattern 'Zips recognised by name' -SimpleMatch).Count | Should Be $linesBefore
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'never opens a zip that lies in a game, a program folder or a folder never removed, however deep' {
            Remove-Fixture22
            try {
                New-File22 'Games\Bar\bin\Bar.exe' 21; New-File22 'Games\Bar\bin\Bar.dll' 22; New-File22 'Games\Bar\assets\a.dat' 23; New-Zip22 'Games\Bar\manual.zip' @('a.fb2')
                New-File22 'Games\Baz\bin\Baz.exe' 25; New-File22 'Games\Baz\bin\Baz.dll' 26; New-File22 'Games\Baz\assets\a.dat' 27; New-Zip22 'Games\Baz\docs\book.zip' @('a.fb2')
                New-Zip22 'dont remove please\keep.zip' @('a.fb2'); New-File22 'dont remove please\n.txt' 24
                $reads = $script:ZipLookReads
                Invoke-TestScan @("$moveSrc\U22\Games\Bar")
                ($script:ZipLookReads - $reads) | Should Be 0
                @($script:Tops | Where-Object { $_.Name -eq 'manual.zip' })[0].Class.Category | Should Be 'Other'
                Invoke-TestScan @("$moveSrc\U22\Games")
                ($script:ZipLookReads - $reads) | Should Be 0
                Invoke-TestScan @("$moveSrc\U22\dont remove please")
                ($script:ZipLookReads - $reads) | Should Be 0
                @($script:Tops | Where-Object { $_.Name -eq 'keep.zip' })[0].Class.Category | Should Be 'Other'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
    }
    # Step 22b: a book zipped and the same book plain, or zipped twice, are copies of one book.
    function New-Plain22([string]$Relative, [string]$EntryName) {
        $path = Join-Path "$moveSrc\U22" $Relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path, ("text of $EntryName " * 60), (New-Object System.Text.UTF8Encoding($false)))
    }
    function Get-BookGroups { @($script:DupGroups | Where-Object { $_.Relation -eq 'SAME_BOOK' }) }
    function Invoke-Remove22($Group, [string[]]$Paths) {
        [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $Group.Id; delete = $Paths }) }))
        $steps = 0
        while ($script:DedupeJob.Phase -eq 'running' -and $steps -lt 1000) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 60000); $steps++ }
    }
    Describe 'A zipped book and its plain copy are one group (step 22b)' {
        It 'groups a zip with a plain copy, two zips packed differently, and a plain pair with a zip as one group; never other files of the same size' {
            Remove-Fixture22
            try {
                New-Plain22 'B\a\Book.fb2' 'Book.fb2'; New-Zip22 'B\b\Book.zip' @('Book.fb2')
                New-Zip22 'B\c\Two.zip' @('Two.fb2'); New-Zip22 'B\d\Two.zip' @('Two.fb2', '__MACOSX/._Two.fb2')
                New-Plain22 'B\e\Tri.fb2' 'Tri.fb2'; New-Plain22 'B\f\Tri.fb2' 'Tri.fb2'; New-File22 'B\e\n1.bin' 61 500; New-File22 'B\f\n2.bin' 62 700; New-Zip22 'B\g\Tri.zip' @('Tri.fb2')
                New-Plain22 'B\h\Boox.fb2' 'Boox.fb2'
                New-Zip22 'B\i\Pair.zip' @('One.fb2', 'Two.fb2'); New-Plain22 'B\j\One.fb2' 'One.fb2'
                New-File22 'B\k\Bad.zip' 5 1020
                Invoke-TestScan @("$moveSrc\U22\B")
                $groups = Get-BookGroups
                $groups.Count | Should Be 3
                $count = { param($Name) @($groups | Where-Object { @($_.Members | Where-Object { $_.Name -eq $Name }).Count })[0] }
                @((& $count 'Book.zip').Members).Count | Should Be 2
                @((& $count 'Tri.zip').Members).Count | Should Be 3
                @((& $count 'Two.zip').Members).Count | Should Be 2
                @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -in 'Boox.fb2', 'Pair.zip', 'Bad.zip' }).Count }).Count | Should Be 0
                $book = & $count 'Book.zip'
                $book.Hash | Should Match '^[0-9A-F]{64}$'
                $book.Category | Should Be 'Books'
                @($book.Members | Where-Object Keep).Count | Should Be 1
                # One group per copy of the book: the zip is not also in a group made from the bytes of the zip.
                @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'Tri.zip' }).Count }).Count | Should Be 1
                # The badges on the page state.
                (& $count 'Book.zip').Badges -contains 'SAME BOOK' | Should Be $true
                (& $count 'Book.zip').Badges -contains 'ZIPPED' | Should Be $true
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'keeps the zip when the copies are otherwise equal, and the better place when they are not' {
            Remove-Fixture22
            try {
                New-Plain22 'K\x\Same.fb2' 'Same.fb2'; New-Zip22 'K\y\Same.zip' @('Same.fb2')
                New-Plain22 'K\Fiction\Old.fb2' 'Old.fb2'; New-Zip22 'K\Downloads\Old.zip' @('Old.fb2')
                Invoke-TestScan @("$moveSrc\U22\K")
                $same = @(Get-BookGroups | Where-Object { @($_.Members | Where-Object { $_.Name -eq 'Same.zip' }).Count })[0]
                $same.Tie | Should Be $false
                @($same.Members | Where-Object { $_.Keep })[0].Name | Should Be 'Same.zip'
                $same.KeepReason | Should Match 'zipped copy'
                # The suggested removal is ticked for the user and sure (tier A), because the file inside the zip is checked byte for byte.
                $other = @($same.Members | Where-Object { $_.Name -eq 'Same.fb2' })[0]
                "$($other.Delete) $($other.Tier) $(@($same.Members | Where-Object { $_.Name -eq 'Same.zip' })[0].Delete)" | Should Be 'True A False'
                $old = @(Get-BookGroups | Where-Object { @($_.Members | Where-Object { $_.Name -eq 'Old.zip' }).Count })[0]
                @($old.Members | Where-Object { $_.Keep })[0].Name | Should Be 'Old.fb2'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'removes the copy ticked, checks the file inside the zip first, and never leaves a group without a copy' {
            Remove-Fixture22
            try {
                New-Plain22 'R\x\Book.fb2' 'Book.fb2'; New-Zip22 'R\y\Book.zip' @('Book.fb2')
                New-Plain22 'R\x\Two.fb2' 'Two.fb2'; New-Zip22 'R\y\Two.zip' @('Two.fb2')
                New-Plain22 'R\x\Tre.fb2' 'Tre.fb2'; New-Zip22 'R\y\Tre.zip' @('Tre.fb2')
                New-Plain22 'R\x\Fou.fb2' 'Fou.fb2'; New-Zip22 'R\y\Fou.zip' @('Fou.fb2')
                Invoke-TestScan @("$moveSrc\U22\R")
                $of = { param($Name) @(Get-BookGroups | Where-Object { @($_.Members | Where-Object { $_.Name -eq $Name }).Count })[0] }
                # 1: the plain copy goes, the zip stays.
                $g = & $of 'Book.zip'
                $plain = @($g.Members | Where-Object { $_.Name -eq 'Book.fb2' })[0]
                Invoke-Remove22 $g @($plain.Path)
                "$($script:DedupeJob.Results["$($g.Id)|$($plain.Path)"])" | Should Match '^Moved to'
                Test-Path -LiteralPath $plain.Path | Should Be $false
                Test-Path -LiteralPath "$moveSrc\U22\R\y\Book.zip" | Should Be $true
                # 2: the zip changed after the scan (another book inside): the plain copy is not removed on the strength of it.
                $g = & $of 'Two.zip'
                $plain = @($g.Members | Where-Object { $_.Name -eq 'Two.fb2' })[0]
                Remove-Item -LiteralPath "$moveSrc\U22\R\y\Two.zip" -Force; New-Zip22 'R\y\Two.zip' @('Other.fb2')
                Invoke-Remove22 $g @($plain.Path)
                "$($script:DedupeJob.Results["$($g.Id)|$($plain.Path)"])" | Should Match '^Left alone'
                Test-Path -LiteralPath $plain.Path | Should Be $true
                # 3: the zip ticked, but the plain copy has changed: the zip is left alone.
                $g = & $of 'Tre.zip'
                $zip = @($g.Members | Where-Object { $_.Name -eq 'Tre.zip' })[0]
                New-Plain22 'R\x\Tre.fb2' 'Changed!'
                Invoke-Remove22 $g @($zip.Path)
                "$($script:DedupeJob.Results["$($g.Id)|$($zip.Path)"])" | Should Match '^Left alone'
                Test-Path -LiteralPath $zip.Path | Should Be $true
                # 4: both ticked: refused, one copy stays.
                $g = & $of 'Fou.zip'
                $refused = Get-ErrorText { Invoke-Remove22 $g @($g.Members | ForEach-Object { $_.Path }) }
                $refused | Should Not BeNullOrEmpty
                Test-Path -LiteralPath "$moveSrc\U22\R\x\Fou.fb2" | Should Be $true
                Test-Path -LiteralPath "$moveSrc\U22\R\y\Fou.zip" | Should Be $true
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'never opens or hashes a zip or a plain file inside a game, a program or a folder never removed' {
            Remove-Fixture22
            try {
                New-File22 'G\Bar\bin\Bar.exe' 21; New-File22 'G\Bar\bin\Bar.dll' 22; New-File22 'G\Bar\assets\a.dat' 23
                New-Zip22 'G\Bar\manual.zip' @('Book.fb2'); New-Plain22 'G\Bar\docs\Book.fb2' 'Book.fb2'
                New-Zip22 'G\Free\Book.zip' @('Book.fb2')
                New-Plain22 'G\dont remove please\Book.fb2' 'Book.fb2'
                $reads = $script:ZipLookReads; $hashes = $script:ZipHashReads
                Invoke-TestScan @("$moveSrc\U22\G")
                @(Get-BookGroups).Count | Should Be 0
                # The loose zip is the one zip that may be opened (twice at most: the look and the hash), the others never.
                ($script:ZipLookReads - $reads) | Should Be 1
                ($script:ZipHashReads - $hashes) | Should BeLessThan 2
                Invoke-TestScan @("$moveSrc\U22\G\Bar")
                @(Get-BookGroups).Count | Should Be 0
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'never opens a zip, or a plain copy of its book, inside the internals of a project (node_modules, .git)' {
            Remove-Fixture22
            try {
                New-Zip22 'N\proj\node_modules\Book.zip' @('Book.fb2'); New-Plain22 'N\proj\docs\Book.fb2' 'Book.fb2'
                New-Zip22 'N\other\.git\Book2.zip' @('Book2.fb2')
                New-Zip22 'N\free\Book3.zip' @('Book3.fb2'); New-Plain22 'N\free2\Book3.fb2' 'Book3.fb2'
                $reads = $script:ZipLookReads; $hashes = $script:ZipHashReads
                Invoke-TestScan @("$moveSrc\U22\N")
                @(Get-BookGroups).Count | Should Be 1
                (@((Get-BookGroups)[0].Members | ForEach-Object { $_.Path }) -join ',') | Should Not Match 'node_modules|\.git'
                ($script:ZipLookReads - $reads) | Should Be 1
                ($script:ZipHashReads - $hashes) | Should Be 1
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'leaks no name from inside a zip into the saved results or the testing zip' {
            Remove-Fixture22
            try {
                $inner = "$([char]0x417)$([char]0x430)$([char]0x43F)$([char]0x456)$([char]0x432) $([char]0x41E)$([char]0x441)$([char]0x442)$([char]0x430)$([char]0x43F)"
                New-Plain22 "L\a\Plain.fb2" "$inner.fb2"; New-Zip22 'L\b\Packed.zip' @("$inner.fb2")
                Invoke-TestScan @("$moveSrc\U22\L")
                @(Get-BookGroups).Count | Should Be 1
                $log = [IO.File]::ReadAllText($script:LogPath)
                $log | Should Match 'Zipped books found as copies of one book: 1 '
                $zipTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                ($zipTexts.Values -join "`n") | Should Match 'Zipped books found as copies of one book: 1 '
                (Find-NamesInZip $zipTexts @($inner) -AnyCase) -join "`n" | Should BeNullOrEmpty
                (@(Get-ChildItem -LiteralPath $script:ResultsPath -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n") | Should Not Match ([regex]::Escape($inner))
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'logs each copy it could not read, the path in quotes: the testers'' button comes on, the testing zip codes the path whole; none for one only online' {
            # Three books, each a zip and a plain copy. A reader holds one plain copy open (no one else may read it); one is
            # only online (left unread on purpose); one fails with another reason that only ends in the same word (a
            # stand-in), so it has its line. No other file has their size, so this check is the first to read them.
            Remove-Fixture22
            $zSaved = @{ Earlier = $script:TestingEarlier; ThisRun = $script:ScanThisRun; Problem = $script:LogProblem; Log = $script:LogPath }
            $zLock = $null
            try {
                $zLocked = "$moveSrc\U22\Z\Ярина's Game\Комп'ютер Тараса.fb2"
                New-Plain22 "Z\Ярина's Game\Комп'ютер Тараса.fb2" 'Locked.fb2'; New-Zip22 'Z\b\Locked.zip' @('Locked.fb2')
                New-Plain22 'Z\c\Cloud.fb2' 'Cloud.fb2'; New-Zip22 'Z\d\Cloud.zip' @('Cloud.fb2')
                New-Plain22 'Z\e\Odd.fb2' 'Odd.fb2'; New-Zip22 'Z\f\Odd.zip' @('Odd.fb2')
                [IO.File]::SetAttributes("$moveSrc\U22\Z\c\Cloud.fb2", [IO.FileAttributes]::Offline)
                $zLock = New-Object IO.FileStream($zLocked, 'Open', 'Read', 'None')
                $zRealHash = ${function:Get-WholeFileHash}
                function Get-WholeFileHash([string]$Path) { if ($Path.EndsWith('\Odd.fb2')) { throw 'stand-in: the provider calls this copy online-only' }; & $zRealHash $Path }
                $zBefore = if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 }
                $script:LogProblem = $false
                Invoke-TestScan @("$moveSrc\U22\Z")
                $zLines = @([IO.File]::ReadAllText($script:LogPath).Substring($zBefore) -split "`r?`n" | ForEach-Object { $_ -replace '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d  ', '' })
                # No book found: the two copies that could not be read are counted. The copy only online is not one of the
                # files the check reads: step 1 leaves it out and lists its folder under "Not touched".
                @(Get-BookGroups).Count | Should Be 0
                $zSummary = @($zLines | Where-Object { $_ -like 'Zipped books found as copies of one book:*' })
                $zSummary.Count | Should Be 1
                $zSummary[0] | Should Match '; 4 files read to check them, 2 could not be read\.$'
                @($script:Skipped | Where-Object { $_.Path -eq "$moveSrc\U22\Z\c" } | ForEach-Object { $_.Reason }) -join '|' | Should Be (Get-OnlineFilesReason 1)
                @($script:Files | Where-Object { $_.Path -like '*\Cloud.fb2' }).Count | Should Be 0
                # One line for the copy held open and one for the other reason, each with the reason; none for the one only online.
                $zRead = @($zLines | Where-Object { $_ -like 'Could not read*' })
                $zRead.Count | Should Be 2
                $zHeld = @($zRead | Where-Object { $_ -match ('^' + [regex]::Escape("Could not read '$zLocked': ") + '.*' + [regex]::Escape("'$zLocked'")) })
                $zHeld.Count | Should Be 1
                @($zRead | Where-Object { $_ -ceq "Could not read '$moveSrc\U22\Z\e\Odd.fb2': stand-in: the provider calls this copy online-only" }).Count | Should Be 1
                @($zLines | Where-Object { $_ -match 'Cloud\.fb2' }).Count | Should Be 0
                $script:LogProblem | Should Be $true
                # The button: the summary's count alone does not make the log worth sending; the line of the copy does, by
                # its "Could not read" itself. Each line on its own, written to a log of its own.
                $zScan = @{ Scanned = $script:Scanned; Job = $script:Job }
                try {
                    $script:LogPath = Join-Path $runRoot ('worth-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.log')
                    $script:TestingEarlier = $false; $script:ScanThisRun = $false; $script:Scanned = $false; $script:Job = $null
                    $zWorth = { param([string]$Text) $script:LogProblem = $false; Write-Log $Text; Test-TestingWorth }
                    & $zWorth $zSummary[0] | Should Be $false
                    & $zWorth $zHeld[0] | Should Be $true
                    & $zWorth "Could not read '$zLocked'" | Should Be $true
                } finally { $script:Scanned = $zScan.Scanned; $script:Job = $zScan.Job; $script:LogPath = $zSaved.Log }
                # The testing zip: no name of the folder or the copy, no first name in them, no user or computer name, in
                # any form; the line stays readable, and the copy has one code in it: the one in the reason after it.
                $zTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                (Find-NamesInZip $zTexts @("Ярина's Game", "Комп'ютер Тараса", 'Ярина', 'Тараса', $env:USERNAME, $env:COMPUTERNAME) -AnyCase) -join "`n" | Should BeNullOrEmpty
                ($zTexts.Values -join "`n") | Should Match '\d\d  Could not read ''([A-Z]:\\[^''\r\n]*\\N\d+\\N\d+\.fb2)'': [^\r\n]*''\1'''
            } finally {
                if ($zLock) { $zLock.Dispose() }
                $script:TestingEarlier = $zSaved.Earlier; $script:ScanThisRun = $zSaved.ThisRun; $script:LogProblem = $zSaved.Problem; $script:LogPath = $zSaved.Log
                if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22
            }
        }
        It 'finds the copies in slices, so that the page keeps answering, and keeps its place when paused or continued after a stop' {
            Remove-Fixture22
            try {
                foreach ($k in 1..300) { New-Plain22 ("S\a\Book $k.fb2") "Book $k.fb2"; New-Zip22 ("S\b\Book $k.zip") @("Book $k.fb2") }
                Start-ScanJob @("$moveSrc\U22\S") $false
                $slices = 0; $longest = 0
                while ((Test-ScanRunning) -and $slices -lt 20000) {
                    $clock = [Diagnostics.Stopwatch]::StartNew()
                    Invoke-ScanSlice 20 | Out-Null
                    if ($clock.ElapsedMilliseconds -gt $longest) { $longest = $clock.ElapsedMilliseconds }
                    $slices++
                }
                Test-ScanRunning | Should Be $false
                @(Get-BookGroups).Count | Should Be 300
                $longest | Should BeLessThan 1500
                # Paused in the middle: it holds its place. Stopped: continued later, it ends with the same groups.
                Start-ScanJob @("$moveSrc\U22\S") $false
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000 -and -not ($script:Job.ZipPass -and $script:Job.ZipPass.Index -gt 5)) { Invoke-ScanSlice 5 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $true
                Set-ScanPaused $true
                $held = $script:Job.ZipPass.Index
                1..3 | ForEach-Object { Invoke-ScanSlice 50 | Out-Null }
                $script:Job.ZipPass.Index | Should Be $held
                Set-ScanPaused $false
                Stop-ScanJob
                $script:Scanned | Should Be $false
                Start-ScanJob @("$moveSrc\U22\S") $true
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 20000) { Invoke-ScanSlice 20 | Out-Null; $slices++ }
                Test-ScanRunning | Should Be $false
                $script:Job.Error | Should BeNullOrEmpty
                @(Get-BookGroups).Count | Should Be 300
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
        It 'saves the rows of copies of one book and loads them again with their relation' {
            Remove-Fixture22
            try {
                New-Plain22 'V\a\Book.fb2' 'Book.fb2'; New-Zip22 'V\b\Book.zip' @('Book.fb2')
                Invoke-TestScan @("$moveSrc\U22\V")
                @(Get-BookGroups).Count | Should Be 1
                $before = (Get-BookGroups)[0].Hash
                Import-ScanResults
                $after = @(Get-BookGroups)
                $after.Count | Should Be 1
                $after[0].Hash | Should Be $before
                @($after[0].Members).Count | Should Be 2
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Remove-Fixture22 }
        }
    }
    Describe 'Prevent sleep while a scan, a move or a removal runs; what Quit stops' {
        $psOn = [uint32]2147483649; $psOff = [uint32]2147483648
        $psCalls = { (@($script:PowerCalls | ForEach-Object { if ($_ -eq $psOn) { 'on' } elseif ($_ -eq $psOff) { 'off' } else { "0x{0:X}" -f $_ } }) -join ',') }
        $psShow = { $s = Get-PreventSleepState; "$($s.Work) on=$($s.On) active=$($s.Active) paused=$($s.Paused) next=$($s.OnContinue)" }
        It 'keeps the PC awake only while work runs: on at its start, off at a pause, back at Continue unless turned off, off at its end' {
            $psSaved = @{ Job = $script:Job; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Ready = $script:PowerReady; Auto = $Settings.KeepAwakeWhileScanning }
            try {
                $script:PowerReady = $true; $Settings.KeepAwakeWhileScanning = $true
                $script:Job = $null; $script:ApplyJob = $null; $script:DedupeJob = $null
                Sync-PreventSleep; $script:PowerCalls.Clear()
                & $psShow | Should Be ' on=False active=False paused=False next=False'
                (Get-ErrorText { Set-PreventSleep $true }) | Should Be 'Prevent sleep works while a scan, a move or a removal runs.'
                # A scan: on by itself; a pause lets go and shows off; Continue gives it back.
                $script:Job = @{ Phase = 'hash'; Paused = $false }
                & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                $script:Job.Paused = $true
                & $psShow | Should Be 'scan on=False active=False paused=True next=True'
                (Get-ErrorText { Set-PreventSleep $true }) | Should Be 'The scan is paused, so the PC may sleep. Continue it first.'
                $script:Job.Paused = $false
                & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                # Turned off by the user: it lets go at once, and stays off through a pause and Continue in this run.
                "$((Set-PreventSleep $false).Active)" | Should Be 'False'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Prevent sleep turned off by you: the PC may go to sleep by itself during this scan\.'
                $script:Job.Paused = $true; & $psShow | Should Be 'scan on=False active=False paused=True next=False'
                $script:Job.Paused = $false; & $psShow | Should Be 'scan on=False active=False paused=False next=False'
                "$((Set-PreventSleep $true).Active)" | Should Be 'True'
                # The end of the scan: off. A scan continued later (at the next start) is a new run, on by itself again.
                $script:Job.Phase = 'done'; & $psShow | Should Be ' on=False active=False paused=False next=False'
                $script:Job = @{ Phase = 'restore'; Paused = $false }; & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                [void](Set-PreventSleep $false)
                $script:Job = $null; & $psShow | Should Be ' on=False active=False paused=False next=False'
                # A move: a "drive too full" pause lets go, Retry takes it back, the end lets go.
                $script:ApplyJob = @{ Phase = 'moving' }; & $psShow | Should Be 'move on=True active=True paused=False next=False'
                $script:ApplyJob.Phase = 'paused'; & $psShow | Should Be 'move on=False active=False paused=True next=True'
                $script:ApplyJob.Phase = 'moving'; & $psShow | Should Be 'move on=True active=True paused=False next=False'
                $script:ApplyJob.Phase = 'done'; & $psShow | Should Be ' on=False active=False paused=False next=False'
                # A removal: on until it is done.
                $script:DedupeJob = @{ Phase = 'running' }; & $psShow | Should Be 'removal on=True active=True paused=False next=False'
                $script:DedupeJob.Phase = 'done'; & $psShow | Should Be ' on=False active=False paused=False next=False'
                # KeepAwakeWhileScanning false: each run starts off, and it can still be turned on while it runs.
                $Settings.KeepAwakeWhileScanning = $false
                $script:Job = @{ Phase = 'enumerate'; Paused = $false }; & $psShow | Should Be 'scan on=False active=False paused=False next=False'
                "$((Set-PreventSleep $true).Active)" | Should Be 'True'
                $script:Job = $null; & $psShow | Should Be ' on=False active=False paused=False next=False'
                # Windows was asked once for each change, and for nothing else.
                & $psCalls | Should Be 'on,off,on,off,on,off,on,off,on,off,on,off,on,off,on,off'
                # The page reads it from the state, the status it polls, and the ping; the click goes to its own route.
                $script:ApplyJob = $null; $script:DedupeJob = $null
                (Get-StateJson | ConvertFrom-Json).PreventSleep.Auto | Should Be $false
                ((Get-ApiResponse '/api/ping' 'GET' '').Body | ConvertFrom-Json).PreventSleep.Work | Should Be ''
                $script:ApplyJob = @{ Phase = 'moving'; Index = 0; Entries = @(); Copy = $null }
                ((Get-ApiResponse '/api/apply-status' 'GET' '').Body | ConvertFrom-Json).PreventSleep.Work | Should Be 'move'
                ((Get-ApiResponse '/api/prevent-sleep' 'POST' '{"on":true}').Body | ConvertFrom-Json).Active | Should Be $true
                $script:ApplyJob = $null
                ((Get-ApiResponse '/api/progress' 'GET' '').Body | ConvertFrom-Json).PreventSleep.On | Should Be $false
                (Get-ErrorText { Get-ApiResponse '/api/prevent-sleep' 'POST' '{"on":true}' }) | Should Be 'Prevent sleep works while a scan, a move or a removal runs.'
            } finally {
                $script:Job = $psSaved.Job; $script:ApplyJob = $psSaved.Apply; $script:DedupeJob = $psSaved.Dedupe; $script:PowerReady = $psSaved.Ready; $Settings.KeepAwakeWhileScanning = $psSaved.Auto
                Sync-PreventSleep
            }
        }
        It 'follows a real scan: on when it starts, off when paused or stopped, on for a scan continued later, off when it finishes' {
            try {
                $script:PowerCalls.Clear()
                Start-ScanJob @("$gamesDrive\Continue") $false
                & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                Set-ScanPaused $true; & $psShow | Should Be 'scan on=False active=False paused=True next=True'
                Set-ScanPaused $false; & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                Stop-ScanJob; & $psShow | Should Be ' on=False active=False paused=False next=False'
                Start-ScanJob @("$gamesDrive\Continue") $true
                & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { [void](Invoke-ScanSlice 250); $slices++ }
                $script:Job.Phase | Should Be 'done'
                & $psShow | Should Be ' on=False active=False paused=False next=False'
                & $psCalls | Should Be 'on,off,on,off,on,off'
            } finally { if (Test-ScanRunning) { Stop-ScanJob }; Sync-PreventSleep }
        }
        It 'stops a removal at Quit: nothing more is removed, the rest is reported as left alone, and the PC may sleep again' {
            Remove-Fixture22
            try {
                New-Plain22 'Q\One.txt' 'One'; New-Plain22 'Q\One copy.txt' 'One'; New-Plain22 'Q\Two.txt' 'Two'; New-Plain22 'Q\Two copy.txt' 'Two'
                Invoke-TestScan @("$moveSrc\U22\Q")
                $groups = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and -not $_.ParentId })
                $groups.Count | Should Be 2
                $gone = @($groups | ForEach-Object { @($_.Members | Where-Object { -not $_.Keep })[0].Path })
                [void](Invoke-Dedupe ([pscustomobject]@{ groups = @($groups | ForEach-Object { $g = $_; [pscustomobject]@{ id = $g.Id; delete = @($g.Members | Where-Object { -not $_.Keep } | ForEach-Object Path) } }) }))
                $script:PowerCalls.Clear()
                & $psShow | Should Be 'removal on=True active=True paused=False next=False'
                $script:QuitPressed = $true
                Stop-OrganizerWork
                $script:DedupeJob.Phase | Should Be 'done'
                "$($script:DedupeJob.Result.Recycled) $($script:DedupeJob.Result.Parked) $($script:DedupeJob.Result.LeftAlone) $($script:DedupeJob.Result.Halted)" | Should Be '0 0 2 stopped by Quit'
                foreach ($path in $gone) { Test-Path -LiteralPath $path | Should Be $true }
                @($script:DedupeJob.Result.Lines | Where-Object { $_ -like 'Left alone (not removed: stopped by Quit)*' }).Count | Should Be 2
                Test-Path -LiteralPath $script:DedupeJob.Result.CsvPath | Should Be $true
                $log = [IO.File]::ReadAllText($script:LogPath)
                $log | Should Match 'Removing duplicates stopped by Quit: 0 of 2 done\.'
                $log | Should Match 'Removing duplicates finished: 0 moved to the Recycle Bin, 0 moved to _to_delete, 2 left alone'
                $log | Should Match 'Server stopped\.'
                & $psCalls | Should Be 'on,off'
                & $psShow | Should Be ' on=False active=False paused=False next=False'
            } finally { $script:QuitPressed = $false; Remove-Fixture22 }
        }
        # Folder B (a copy of A) and the file B\x.txt from its own row are removed; the file comes after the folder. A scan
        # folds the files of a copied folder into the folder's row, but the removal takes a file inside a folder it
        # removes as well (it goes with the folder): a row for the file alone stands in for that here.
        # Test-KeptStill stands in: right before the folder goes it finds the kept copy unchanged; after that it waits longer than the slice, so the slice ends right after
        # the folder, and gives the answer the test sets.
        $psFolderAndChild = {
            Remove-Fixture22
            foreach ($place in 'A', 'B') { New-Plain22 "P\$place\x.txt" 'X'; New-Plain22 "P\$place\y.txt" 'Y' }
            $null = Invoke-TestScan @("$moveSrc\U22\P")
            $folderGroup = @($script:DupGroups | Where-Object { $_.Kind -eq 'folders' })[0]
            $drop = @($folderGroup.Members | Where-Object { -not $_.Keep })[0].Path
            $stay = @($folderGroup.Members | Where-Object { $_.Keep })[0].Path
            $fileMember = { param($Path, $Keep) [pscustomobject]@{ Path = $Path; Name = 'x.txt'; Role = 'copy'; Keep = $Keep; Delete = -not $Keep; Tier = 'A'; Size = (Get-Item -LiteralPath $Path).Length; Locked = $false; LockReason = $null } }
            $fileGroup = [pscustomobject]@{ Id = 'gx'; Kind = 'files'; Relation = 'IDENTICAL'; Alias = $null; ParentId = ''; Pct = 100; KeepReason = 'stand-in row'; Category = 'Documents'
                Members = @((& $fileMember "$stay\x.txt" $true), (& $fileMember "$drop\x.txt" $false)) }
            $script:DupGroups = @($script:DupGroups) + $fileGroup
            [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $folderGroup.Id; delete = @($drop) }, [pscustomobject]@{ id = $fileGroup.Id; delete = @("$drop\x.txt") }) }))
            $n = 0
            while ($script:DedupeJob.Index -lt 1 -and $n -lt 500) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 200); $n++ }
            "$($script:DedupeJob.Phase) $($script:DedupeJob.Index) of $($script:DedupeJob.Work.Count), $($script:DedupeJob.Recycled + $script:DedupeJob.Parked) gone" | Should Be 'running 1 of 2, 1 gone'
            Test-Path -LiteralPath $drop | Should Be $false
            [void]$psStamps.Add($script:DedupeJob.Stamp)
            return [pscustomobject]@{ Drop = $drop; Child = "$drop\x.txt"; Key = "$($fileGroup.Id)|$drop\x.txt" }
        }
        $psChildRow = { param($Case) @(Import-Csv -LiteralPath $script:DedupeJob.Result.CsvPath | Where-Object { $_.Path -eq $Case.Child })[0].Result }
        It 'reports an item inside a folder the removal took as removed with it, also when the removal stopped after the folder' {
            $psStamps = New-Object 'System.Collections.Generic.List[string]'
            function Test-KeptStill($Plan) { if (Test-Path -LiteralPath $drop) { return $true }; Start-Sleep -Milliseconds 300; return $keptStill }
            try {
                # Quit right after the folder went.
                $keptStill = $true
                $case = @(& $psFolderAndChild)[-1]
                $script:QuitPressed = $true
                Stop-OrganizerWork
                "$($script:DedupeJob.Result.LeftAlone) $($script:DedupeJob.Result.Halted)" | Should Be '0 stopped by Quit'
                $script:DedupeJob.Results[$case.Key] | Should Be "Removed together with '$($case.Drop)'"
                @($script:DedupeJob.Result.Lines | Where-Object { $_ -eq "Removed together with folder '$($case.Drop)': $($case.Child)" }).Count | Should Be 1
                & $psChildRow $case | Should Be "Removed together with '$($case.Drop)'"
                # The kept copy found changed after the folder went: the removal stops by itself, and Quit after that
                # keeps its reason; the item inside the folder is still reported as gone with it.
                $script:QuitPressed = $false
                $keptStill = $false
                $case = @(& $psFolderAndChild)[-1]
                $script:DedupeJob.Halted | Should Match '^the kept copy .+ could not be found unchanged after removing '
                $script:QuitPressed = $true
                $logBefore = [IO.File]::ReadAllText($script:LogPath).Length
                Stop-OrganizerWork
                $script:DedupeJob.Result.Halted | Should Match '^the kept copy .+ could not be found unchanged after removing '
                @($script:DedupeJob.Result.Lines | Where-Object { $_ -like 'STOPPED:*' }).Count | Should Be 1
                [IO.File]::ReadAllText($script:LogPath).Substring($logBefore) | Should Match 'Removing duplicates stopped by Quit: 1 of 2 done\.'
                $script:DedupeJob.Results[$case.Key] | Should Be "Removed together with '$($case.Drop)'"
                & $psChildRow $case | Should Be "Removed together with '$($case.Drop)'"
                $script:DedupeJob.Result.LeftAlone | Should Be 0
            } finally {
                $script:QuitPressed = $false; Remove-Fixture22
                foreach ($stamp in $psStamps) { Remove-Item -LiteralPath "$moveSrc\_to_delete\$stamp\U22" -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        It 'still stops the removal, lets the PC sleep and logs "Server stopped." when a part of the stop fails' {
            $psSaved = $null
            Remove-Fixture22
            try {
                New-Plain22 'C\One.txt' 'One'; New-Plain22 'C\One copy.txt' 'One'
                Invoke-TestScan @("$moveSrc\U22\C")
                $psSaved = @{ Job = $script:Job; Apply = $script:ApplyJob }
                $group = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and -not $_.ParentId })[0]
                [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $group.Id; delete = @(@($group.Members | Where-Object { -not $_.Keep })[0].Path) }) }))
                # A scan's file and a move's copy that cannot be closed (stand-ins that throw).
                function Close-HashStream { throw 'stand-in: the file could not be closed' }
                function Close-CopyPart { throw 'stand-in: the copy could not be closed' }
                $script:Job = @{ Phase = 'done'; Paused = $false; Current = 1 }
                $script:ApplyJob = @{ Phase = 'done'; Copy = @{ Source = 'X:\stand-in' } }
                Sync-PreventSleep; $script:PowerCalls.Clear()
                & $psShow | Should Be 'removal on=True active=True paused=False next=False'
                $script:QuitPressed = $true
                $logBefore = [IO.File]::ReadAllText($script:LogPath).Length
                Stop-OrganizerWork
                $log = [IO.File]::ReadAllText($script:LogPath).Substring($logBefore)
                $order = @('While the server stopped, closing the file being checked failed: stand-in: the file could not be closed',
                    'While the server stopped, closing the move to another drive failed: stand-in: the copy could not be closed',
                    'Removing duplicates stopped by Quit: 0 of 1 done.', 'Server stopped.') | ForEach-Object { $log.IndexOf($_) }
                ($order -join ',') | Should Not Match '-1'
                (($order | Sort-Object) -join ',') | Should Be ($order -join ',')
                $log | Should Not Match 'Server stopped during a move'
                "$($script:DedupeJob.Phase) $($script:DedupeJob.Result.Halted)" | Should Be 'done stopped by Quit'
                & $psCalls | Should Be 'off'
                & $psShow | Should Be ' on=False active=False paused=False next=False'
            } finally {
                if ($psSaved) { $script:Job = $psSaved.Job; $script:ApplyJob = $psSaved.Apply }
                $script:QuitPressed = $false; Remove-Fixture22; Sync-PreventSleep
            }
        }
        It 'keeps the PC awake for a removal from "Duplicates found so far" while the scan is paused, as the switch would be' {
            $psSaved = @{ Job = $script:Job; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Ready = $script:PowerReady; Auto = $Settings.KeepAwakeWhileScanning }
            # The removal itself stands in: it says what Windows was asked before it ended.
            function Remove-LiveDuplicates($Payload) { return [pscustomobject]@{ Ids = (@($Payload.groups | ForEach-Object { $_.id }) -join ','); During = (& $psCalls) } }
            $liveRemove = { $answer = (Get-ApiResponse '/api/live-remove' 'POST' '{"groups":[{"id":"g1","delete":["Z:\\a"]}]}').Body | ConvertFrom-Json; "$($answer.Ids) [$($answer.During)]" }
            try {
                $script:PowerReady = $true; $Settings.KeepAwakeWhileScanning = $true
                $script:ApplyJob = $null; $script:DedupeJob = $null
                $script:Job = @{ Phase = 'folders'; Paused = $true }
                Sync-PreventSleep; $script:PowerCalls.Clear()
                & $psShow | Should Be 'scan on=False active=False paused=True next=True'
                # Paused: on for the removal, off again after it.
                & $liveRemove | Should Be 'g1 [on]'
                & $psCalls | Should Be 'on,off'
                & $psShow | Should Be 'scan on=False active=False paused=True next=True'
                # Running with the switch on: the scan already keeps the PC awake, nothing more is asked.
                $script:Job.Paused = $false
                & $psShow | Should Be 'scan on=True active=True paused=False next=False'
                $script:PowerCalls.Clear()
                & $liveRemove | Should Be 'g1 []'
                # Turned off by the user in this scan: a removal while paused leaves it off too.
                [void](Set-PreventSleep $false)
                $script:Job.Paused = $true
                & $psShow | Should Be 'scan on=False active=False paused=True next=False'
                $script:PowerCalls.Clear()
                & $liveRemove | Should Be 'g1 []'
                & $psCalls | Should Be ''
            } finally {
                $script:Job = $psSaved.Job; $script:ApplyJob = $psSaved.Apply; $script:DedupeJob = $psSaved.Dedupe; $script:PowerReady = $psSaved.Ready; $Settings.KeepAwakeWhileScanning = $psSaved.Auto
                Sync-PreventSleep
            }
        }
    }
    # Quit while moving: what has moved is in the Moves report and its decisions CSV, as after "Stop moving", and the next
    # "Collect testing data" takes them. Each test moves files of its own between the two move drives (or within one),
    # one smallest piece at a time; nothing outside this run's test folder is moved or removed.
    Describe 'Quit while moving: the Moves report and its decisions CSV say what was done' {
        # Files to sort from a chosen folder of their own (sorted item by item) into $Destination; moving starts.
        $qmStart = {
            param([string]$Folder, [string]$Destination, [string[]]$Names)
            $seed = 7100
            foreach ($name in $Names) { $seed++; New-TreeFile "$moveSrc\$Folder" "Unsorted\$name" $seed 300000 }
            [void][IO.Directory]::CreateDirectory($Destination)
            Invoke-TestScan @("$moveSrc\$Folder\Unsorted")
            $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
            Set-OrganizerPlan ([pscustomobject]@{
                    categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $Destination; skip = $false } })
                    overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } }); skips = @()
                })
            (Get-ReviewSummary).Moves.Count | Should Be $Names.Count
            $script:CopyChunkBytes = 64KB; $script:MoveSliceMs = 0
            Start-ApplyJob
        }
        # Moving goes on, one smallest piece at a time, until $Until is true.
        $qmRunUntil = { param([scriptblock]$Until) $steps = 0; while ((Test-ApplyRunning) -and -not (& $Until) -and $steps -lt 5000) { [void](Invoke-ApplyStep); $steps++ } }
        $qmCopying = { $job.Index -ge 1 -and $job.Copy -and $job.Copy.Part -and $job.Copy.Part.Phase -eq 'write' -and $job.Copy.Part.Pos -gt 0 }
        $qmLines = { @(Get-Content -LiteralPath $script:LastReportPath -Encoding UTF8) }
        $qmRow = { param([string]$Item) @(Import-Csv -LiteralPath $script:LastCsvPath | Where-Object { $_.Item -eq $Item })[0] }
        $qmLogLength = { if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
        $qmEnd = {
            $script:QuitPressed = $false; $script:StopReason = $null; $script:CopyChunkBytes = 1MB; $script:MoveSliceMs = 150
            if ([IO.File]::Exists($script:MoveJournalPath)) { [IO.File]::Delete($script:MoveJournalPath) }
            $script:MoveNote = $null; $script:MoveNoteScanId = $null
            Sync-PreventSleep
        }
        It 'writes them at Quit while a file is copied to another drive: what moved, that file left alone as it is, the rest not moved' {
            $logFrom = & $qmLogLength
            try {
                & $qmStart 'QM1' "$moveDst\QM1 sorted" @('q1.jpg', 'q2.jpg', 'q3.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil $qmCopying
                "$($job.Phase) $($job.Index) $($job.Moved)" | Should Be 'moving 1 1'
                $moved = $job.Entries[0].Top.Path; $under = $job.Copy.Source; $part = $job.Copy.Temp; $rest = $job.Entries[2].Top.Path
                $under | Should Be $job.Entries[1].Top.Path
                $hash = Get-WholeFileHash $under
                # Quit with "Also remove the organizer" is not offered while moving, so the remover never starts now.
                ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match 'Moving or removing duplicates is running'
                $script:QuitPressed = $true
                Stop-OrganizerWork
                "$($job.Phase) $($job.Moved) $($job.Copied) $($job.LeftAlone)" | Should Be 'done 1 0 1'
                # Nothing of ours stays open: the job holds no copy, and the original and what was copied of it can each be
                # opened by one reader alone, which a stream still open (reading the one, writing the other) would refuse.
                $job.Copy | Should Be $null
                foreach ($path in @($under, $part)) { $alone = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None); $alone.Dispose() }
                # The report: each item once, with its whole path.
                $script:LastReportPath | Should Match '\\FileOrganizer-Moves-\d{8}-\d{6}\.txt$'
                $lines = & $qmLines
                $lines.Count | Should Be 4
                @($lines | Where-Object { $_.StartsWith("Moved to another drive (copied and checked; the original was moved to _to_delete on its drive): $moved -> $moveDst\QM1 sorted\") }).Count | Should Be 1
                @($lines | Where-Object { $_ -eq "Left alone (stopped by Quit while it was being copied to another drive; the original was not touched): $under" }).Count | Should Be 1
                @($lines | Where-Object { $_ -eq "What was copied of it so far stays, under a name that starts with a dot; you can delete it: $part" }).Count | Should Be 1
                @($lines | Where-Object { $_ -eq "Not moved (stopped by Quit): $rest" }).Count | Should Be 1
                # The CSV: a row for each, the one that moved with its undo.
                $script:LastCsvPath | Should Match '\\Decisions-Moves-\d{8}-\d{6}\.csv$'
                @(Import-Csv -LiteralPath $script:LastCsvPath).Count | Should Be 3
                (& $qmRow $moved).Result | Should Match '^Moved: copied and checked, the original moved to '
                (& $qmRow $moved).Undo | Should Match ([regex]::Escape("back to '$moved'"))
                (& $qmRow $under).Result | Should Be "Left alone: stopped by Quit while it was being copied to another drive (what was copied so far stays in $part)"
                (& $qmRow $rest).Result | Should Be 'Not moved: stopped by Quit'
                # As it really is: the file under way and the rest where they were, unchanged. What was copied of it stays
                # (Quit removes nothing), and so does the record that tells the next start.
                Test-Path -LiteralPath $moved | Should Be $false
                Get-WholeFileHash $under | Should Be $hash
                Test-Path -LiteralPath $rest | Should Be $true
                Test-Path -LiteralPath $part | Should Be $true
                $log = [IO.File]::ReadAllText($script:LogPath).Substring($logFrom)
                $order = @("Server stopped during a move to another drive; the original is where it was: $under", 'Moving stopped by Quit: 1 of 3 done.',
                    'Moving finished: 1 moved, 0 copied with the original kept, 1 left alone.', 'Server stopped.') | ForEach-Object { $log.IndexOf($_) }
                ($order -join ',') | Should Not Match '-1'
                (($order | Sort-Object) -join ',') | Should Be ($order -join ',')
                $log | Should Match ([regex]::Escape("Decisions written to $($script:LastCsvPath)"))
                Read-InterruptedMove
                $script:MoveNote | Should Be "A move to another drive was cut off while copying. The original was not touched. What was copied is in a folder whose name starts with a dot; you can delete it. The original, then what was copied: $under | $part"
            } finally { & $qmEnd }
        }
        It 'reports a file copied and checked whose original was not yet removed as copied with the original kept, never as moved (Quit while paused)' {
            try {
                & $qmStart 'QM2' "$moveDst\QM2 sorted" @('p1.jpg', 'p2.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Copy -and $job.Copy.Placed }
                $c = $job.Copy
                "$($job.Index) $($c.Stage) [$($c.Outcome)]" | Should Be '0 remove []'
                $source = $c.Source; $target = $c.Target; $rest = $job.Entries[1].Top.Path
                Suspend-ApplyJob
                $job.Phase | Should Be 'paused'
                $script:QuitPressed = $true
                Stop-OrganizerWork
                "$($job.Phase) $($job.Moved) $($job.Copied) $($job.LeftAlone)" | Should Be 'done 0 1 0'
                $lines = & $qmLines
                ($lines -join "`n") | Should Be ("Copied to another drive and checked, but the original stays where it was (stopped by Quit): $source -> $target`nNot moved (stopped by Quit): $rest")
                $row = & $qmRow $source
                "$($row.Target) | $($row.Result) | $($row.Undo)" | Should Be "$target | Copied and checked; the original stays where it was: stopped by Quit | delete the copy '$target'; the original was not removed"
                (& $qmRow $rest).Result | Should Be 'Not moved: stopped by Quit'
                @(Import-Csv -LiteralPath $script:LastCsvPath | Where-Object { $_.Result -like 'Moved*' }).Count | Should Be 0
                # Both are there, the same; the next start says so too.
                Get-WholeFileHash $target | Should Be (Get-WholeFileHash $source)
                Read-InterruptedMove
                $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The original was not removed and is still where it was. Check both and remove one yourself. The copy, then the original: $target | $source"
            } finally { & $qmEnd }
        }
        It 'does not offer to delete what was copied when the original is no longer where it was at Quit (moved while moving was paused)' {
            try {
                & $qmStart 'QM8' "$moveDst\QM8 sorted" @('w1.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Copy -and $job.Copy.Part -and $job.Copy.Part.Phase -eq 'write' -and $job.Copy.Part.Pos -gt 0 }
                $under = $job.Copy.Source; $part = $job.Copy.Temp
                # The pause closes the files; the friend then moves the original elsewhere.
                Suspend-ApplyJob
                [IO.File]::Move($under, "$under (moved)")
                $script:QuitPressed = $true
                Stop-OrganizerWork
                $lines = & $qmLines
                @($lines | Where-Object { $_ -eq "What was copied of it so far stays, under a name that starts with a dot. The original is no longer where it was (the organizer did not touch it), so check what was copied before you delete it: $part" }).Count | Should Be 1
                @($lines | Where-Object { $_ -like '*you can delete it*' }).Count | Should Be 0
                Test-Path -LiteralPath $part | Should Be $true
            } finally { & $qmEnd }
        }
        It 'writes them when the organizer stops from its console window too, and an item already written down is not written again' {
            $logFrom = & $qmLogLength
            try {
                & $qmStart 'QM3' "$moveSrc\QM3 sorted" @('m1.jpg', 'm2.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Index -ge 1 }
                "$($job.Moved) [$($job.Copy)]" | Should Be '1 []'
                $moved = $job.Entries[0].Top.Path; $rest = $job.Entries[1].Top.Path
                # Stopped in the middle of a slice: the move was written down, the slice did not get to the next item.
                $job.Index = 0
                $script:QuitPressed = $false; $script:StopReason = $null
                Stop-OrganizerWork
                "$($job.Phase) $($job.Moved) $($job.LeftAlone)" | Should Be 'done 1 0'
                $lines = & $qmLines
                $lines.Count | Should Be 2
                $lines[0] | Should Be "Moved: $moved -> $moveSrc\QM3 sorted\$(Split-Path -Leaf $moved)"
                $lines[1] | Should Be "Not moved (stopped by the organizer stopping): $rest"
                @(Import-Csv -LiteralPath $script:LastCsvPath).Count | Should Be 2
                (& $qmRow $moved).Result | Should Be 'Moved'
                (& $qmRow $rest).Result | Should Be 'Not moved: stopped by the organizer stopping'
                $log = [IO.File]::ReadAllText($script:LogPath).Substring($logFrom)
                $log | Should Match ([regex]::Escape('The server was stopped from its console window'))
                $log | Should Match ([regex]::Escape('Moving stopped by the organizer stopping: 1 of 2 done.'))
            } finally { & $qmEnd }
        }
        It 'reads from the report and the disk what the item under way did when a console stop came mid-slice: a move on one drive, a copy just renamed, an original already sent away' {
            $logFrom = & $qmLogLength
            try {
                $script:QuitPressed = $false; $script:StopReason = $null
                # A move on one drive whose "Moved:" line was written, the stop before its row: the row is added, once.
                & $qmStart 'QM5' "$moveSrc\QM5 sorted" @('n1.jpg', 'n2.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Index -ge 1 }
                $moved = $job.Entries[0].Top.Path; $target = "$moveSrc\QM5 sorted\$(Split-Path -Leaf $moved)"; $rest = $job.Entries[1].Top.Path
                $job.Csv.RemoveAt($job.Csv.Count - 1); $job.Index = 0; $job.Moved = 0
                Stop-OrganizerWork
                "$($job.Phase) $($job.Moved) $($job.LeftAlone)" | Should Be 'done 1 0'
                ((& $qmLines) -join "`n") | Should Be "Moved: $moved -> $target`nNot moved (stopped by the organizer stopping): $rest"
                $row = & $qmRow $moved
                "$($row.Target) | $($row.Result) | $($row.Undo)" | Should Be "$target | Moved | move '$target' back to '$moved'"
                # A copy to another drive renamed to its name just before the stop, before the job knew: copied, the original kept.
                & $qmStart 'QM6' "$moveDst\QM6 sorted" @('r1.jpg', 'r2.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Copy -and $job.Copy.Stage -eq 'place' }
                $c = $job.Copy; $source = $c.Source; $copyTarget = $c.Target
                $c.Placed | Should Be $false
                # The job reads the copy's file ID before the rename, as Step-CopyMove does; the stop takes the item at
                # that name for the copy only when it has that ID.
                $c.TempId = (Get-PhysicalId $c.Temp).Id
                [IO.File]::Move($c.Temp, $c.Target)
                Stop-OrganizerWork
                "$($job.Moved) $($job.Copied) $($job.LeftAlone)" | Should Be '0 1 0'
                (& $qmLines)[0] | Should Be "Copied to another drive and checked, but the original stays where it was (stopped by the organizer stopping): $source -> $copyTarget"
                Get-WholeFileHash $copyTarget | Should Be (Get-WholeFileHash $source)
                [IO.File]::Delete($script:MoveJournalPath)
                # The original sent away (here into a folder of this test, as the Recycle Bin would take it) when the stop came,
                # before the job heard back: moved, and where to look for the original.
                & $qmStart 'QM7' "$moveDst\QM7 sorted" @('g1.jpg', 'g2.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil { $job.Copy -and $job.Copy.Placed }
                $c = $job.Copy; $source = $c.Source; $copyTarget = $c.Target
                [void][IO.Directory]::CreateDirectory("$moveSrc\QM7 gone")
                [IO.File]::Move($source, "$moveSrc\QM7 gone\$(Split-Path -Leaf $source)")
                $logFrom = & $qmLogLength
                Stop-OrganizerWork
                "$($job.Moved) $($job.Copied) $($job.LeftAlone)" | Should Be '1 0 0'
                (& $qmLines)[0] | Should Be "Moved to another drive (copied and checked; the original is no longer where it was: if the organizer was removing it when it stopped, look for it in the Recycle Bin or in _to_delete on its drive): $source -> $copyTarget"
                $row = & $qmRow $source
                "$($row.Result) | $($row.Undo)" | Should Be "Moved: copied and checked; the original is no longer where it was (if the organizer was removing it when it stopped, look in the Recycle Bin or in _to_delete) | move '$copyTarget' back to '$source' (the original may also be in the Recycle Bin or in _to_delete)"
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("Server stopped during a move to another drive; the original is no longer where it was: $source"))
            } finally { & $qmEnd }
        }
        It 'puts that report and its CSV in the next testing-data zip, with every name coded like the other reports' {
            $private = @('Мирослави', 'Мирославі', 'Богдани', 'Скарби')
            try {
                & $qmStart 'Скарби Мирослави' "$moveDst\Альбом Богдани" @('Лист Мирославі.jpg', 'Фото Богдани.jpg', 'Весілля Мирослави.jpg')
                $job = $script:ApplyJob
                & $qmRunUntil $qmCopying
                $job.Index | Should Be 1
                $script:QuitPressed = $true
                Stop-OrganizerWork
                $report = [IO.Path]::GetFileName($script:LastReportPath); $csv = [IO.Path]::GetFileName($script:LastCsvPath)
                # The next start reads the record of the move cut off; then "Collect testing data" makes the zip.
                Read-InterruptedMove
                $texts = Read-ZipTexts (New-TestingDataZip $null).Path
                "$($texts.Contains("reports/$report")) $($texts.Contains("reports/$csv"))" | Should Be 'True True'
                (Find-NamesInZip $texts $private -AnyCase) -join "`n" | Should BeNullOrEmpty
                $path = '[A-Z]:\\(?:(?:N\d+|Unsorted)\\)*N\d+\.jpg'
                $part = '[A-Z]:\\N\d+\\\.organizer-moving-\d{8}-\d{6}-N\d+\.jpg'
                foreach ($pattern in @(
                        "(?m)^Moved to another drive \(copied and checked; the original was moved to _to_delete on its drive\): $path -> $path; the original is now at [A-Z]:\\_to_delete\\\d{8}-\d{6}\\(?:(?:N\d+|Unsorted)\\)*N\d+\.jpg\r?$"
                        "(?m)^Left alone \(stopped by Quit while it was being copied to another drive; the original was not touched\): $path\r?$"
                        "(?m)^What was copied of it so far stays, under a name that starts with a dot; you can delete it: $part\r?$"
                        "(?m)^Not moved \(stopped by Quit\): $path\r?$")) {
                    $texts["reports/$report"] | Should Match $pattern
                }
                $texts["reports/$csv"] | Should Match ([regex]::Escape('Left alone: stopped by Quit while it was being copied to another drive (what was copied so far stays in ') + $part + '\)')
                $texts["reports/$csv"] | Should Match 'Not moved: stopped by Quit'
            } finally { & $qmEnd }
        }
    }
    Describe 'Why the server stops, in the log; protected folders that cannot be read again' {
        # The log of this session from an offset on; it is made by the first line written, so it may not be there yet.
        $whyLogSince = { param([int]$From) [IO.File]::ReadAllText($script:LogPath).Substring($From) }
        $whyLogLength = { if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
        It 'writes why it stops by itself to the log as well as the console, and where it was stopped from otherwise' {
            $whySaved = @{ Closing = $script:ClosingAt; Beat = $script:LastHeartbeat; Check = $script:LastStopCheck; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Reason = $script:StopReason; Quit = $script:QuitPressed }
            try {
                $script:ApplyJob = $null; $script:DedupeJob = $null; $script:QuitPressed = $false
                $script:ClosingAt = $null; $script:LastHeartbeat = Get-Date
                Test-SelfStop | Should Be $false
                # The page closed, and no request in 15 seconds.
                $script:ClosingAt = (Get-Date).AddSeconds(-16)
                $from = & $whyLogLength
                Test-SelfStop | Should Be $true
                & $whyLogSince $from | Should Match 'No browser request followed page close; stopping the local server\.'
                # Never while moving (or a move is paused).
                $script:ApplyJob = @{ Phase = 'paused' }
                Test-SelfStop | Should Be $false
                # No sign of the page for five minutes; then the stop routine writes nothing about the console window.
                $script:ApplyJob = $null; $script:ClosingAt = $null; $script:LastHeartbeat = (Get-Date).AddMinutes(-6)
                $from = & $whyLogLength
                Test-SelfStop | Should Be $true
                Stop-OrganizerWork
                $log = & $whyLogSince $from
                $log.IndexOf('No browser heartbeat for five minutes; stopping the local server.') | Should Not Be -1
                $log.IndexOf('No browser heartbeat for five minutes') | Should BeLessThan $log.IndexOf('Server stopped.')
                $log | Should Not Match 'console window'
                # No reason recorded (Ctrl+C, or the console window closing): the log says so before "Server stopped.".
                $script:StopReason = $null
                $from = & $whyLogLength
                Stop-OrganizerWork
                $log = & $whyLogSince $from
                $log | Should Match 'The server was stopped from its console window \(Ctrl\+C or Ctrl\+Break, or the window was closed\)\.'
                $log.IndexOf('console window') | Should BeLessThan $log.IndexOf('Server stopped.')
                # Quit writes its own line: no console line then.
                $script:StopReason = $null; $script:QuitPressed = $true
                $from = & $whyLogLength
                Stop-OrganizerWork
                & $whyLogSince $from | Should Not Match 'console window'
            } finally {
                $script:ClosingAt = $whySaved.Closing; $script:LastHeartbeat = $whySaved.Beat; $script:LastStopCheck = $whySaved.Check; $script:ApplyJob = $whySaved.Apply; $script:DedupeJob = $whySaved.Dedupe
                $script:StopReason = $whySaved.Reason; $script:QuitPressed = $whySaved.Quit
                Sync-PreventSleep
            }
        }
        It 'gives the page five minutes again after the PC slept or one step held up the server' {
            $gapSaved = @{ Closing = $script:ClosingAt; Beat = $script:LastHeartbeat; Check = $script:LastStopCheck; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Reason = $script:StopReason; Tabs = [Collections.Generic.Dictionary[string, datetime]]::new($script:ReviewTabs) }
            try {
                # No review tab: one left from another test would move on with the gap and keep the server.
                $script:ApplyJob = $null; $script:DedupeJob = $null; $script:ClosingAt = $null; $script:ReviewTabs.Clear()
                # Seven hours without a check or a sign of the page: the PC slept.
                $script:LastStopCheck = (Get-Date).AddHours(-7); $script:LastHeartbeat = (Get-Date).AddHours(-7)
                $from = & $whyLogLength
                Test-SelfStop | Should Be $false
                & $whyLogSince $from | Should Match 'The server was held up for \d+ seconds'
                Test-SelfStop | Should Be $false
                # The checks ran all the time and the page gave no sign: it stops, as before.
                $script:LastHeartbeat = (Get-Date).AddMinutes(-6)
                Test-SelfStop | Should Be $true
                # The page was closed before the PC slept: it stops.
                $script:LastStopCheck = (Get-Date).AddHours(-7); $script:LastHeartbeat = (Get-Date).AddHours(-7); $script:ClosingAt = (Get-Date).AddHours(-7)
                Test-SelfStop | Should Be $true
            } finally {
                $script:ReviewTabs.Clear(); foreach ($tab in $gapSaved.Tabs.Keys) { $script:ReviewTabs[$tab] = $gapSaved.Tabs[$tab] }
                $script:ClosingAt = $gapSaved.Closing; $script:LastHeartbeat = $gapSaved.Beat; $script:LastStopCheck = $gapSaved.Check
                $script:ApplyJob = $gapSaved.Apply; $script:DedupeJob = $gapSaved.Dedupe; $script:StopReason = $gapSaved.Reason
            }
        }
        It 'keeps a photo review tab open across such a gap: seen a minute before it keeps the server, six minutes before it does not' {
            $tabSaved = @{ Closing = $script:ClosingAt; Beat = $script:LastHeartbeat; Check = $script:LastStopCheck; Main = $script:MainClosed; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob; Reason = $script:StopReason; Tabs = [Collections.Generic.Dictionary[string, datetime]]::new($script:ReviewTabs) }
            try {
                $script:ApplyJob = $null; $script:DedupeJob = $null
                # The Duplicates tab was closed, a review tab stayed open, then the PC slept for seven hours.
                $before = (Get-Date).AddHours(-7)
                $script:ReviewTabs.Clear(); $script:ReviewTabs['tabsleep1234'] = $before.AddMinutes(-1)
                $script:MainClosed = $true; $script:ClosingAt = $before; $script:LastHeartbeat = $before; $script:LastStopCheck = $before; $script:StopReason = $null
                Test-SelfStop | Should Be $false
                Test-ReviewOpen | Should Be $true
                # Moved on by the gap: seen about a minute ago, as before the PC slept.
                $age = ((Get-Date) - $script:ReviewTabs['tabsleep1234']).TotalSeconds
                ($age -ge 55 -and $age -lt 75) | Should Be $true
                # Not heard from for six minutes before the PC slept: it was gone already, and the gap does not bring it back.
                $script:ReviewTabs.Clear(); $script:ReviewTabs['tabsleep1234'] = $before.AddMinutes(-6)
                $script:ClosingAt = $before; $script:LastHeartbeat = $before; $script:LastStopCheck = $before; $script:StopReason = $null
                Test-SelfStop | Should Be $true
                $script:StopReason | Should Be 'No browser request followed page close; stopping the local server.'
                # Heard from after the last check (a ping answered just before the PC slept): moved to now, never past it.
                $script:ReviewTabs.Clear(); $script:ReviewTabs['tabsleep1234'] = (Get-Date).AddSeconds(-10)
                $script:ClosingAt = $before; $script:LastHeartbeat = $before; $script:LastStopCheck = $before; $script:StopReason = $null
                Test-SelfStop | Should Be $false
                ($script:ReviewTabs['tabsleep1234'] -le (Get-Date)) | Should Be $true
                Test-ReviewOpen | Should Be $true
            } finally {
                $script:ReviewTabs.Clear(); foreach ($tab in $tabSaved.Tabs.Keys) { $script:ReviewTabs[$tab] = $tabSaved.Tabs[$tab] }
                $script:ClosingAt = $tabSaved.Closing; $script:LastHeartbeat = $tabSaved.Beat; $script:LastStopCheck = $tabSaved.Check; $script:MainClosed = $tabSaved.Main
                $script:ApplyJob = $tabSaved.Apply; $script:DedupeJob = $tabSaved.Dedupe; $script:StopReason = $tabSaved.Reason
            }
        }
        It 'stops about 15 seconds after the page closed, with the reason in its log (a copy of the organizer in its own process)' {
            $whyRoot = Join-Path $runRoot ('case-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $whyRoot | Out-Null
            Copy-OrganizerTree $whyRoot
            $whyOut = Join-Path $whyRoot 'stdout.txt'; $whyErr = Join-Path $whyRoot 'stderr.txt'
            $whyArgs = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -NoBrowser' -f (Join-Path $whyRoot 'Organize-Files.ps1')
            $whyProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $whyArgs -PassThru -WindowStyle Hidden -RedirectStandardOutput $whyOut -RedirectStandardError $whyErr
            try {
                $whyUrl = $null
                for ($i = 0; $i -lt 240 -and -not $whyUrl; $i++) {
                    Start-Sleep -Milliseconds 250
                    if (Test-Path -LiteralPath $whyOut) { $whyLine = @(Get-Content -LiteralPath $whyOut | Where-Object { $_ -like 'Organizer page:*' })[0]; if ($whyLine) { $whyUrl = ($whyLine -replace '^Organizer page:\s*', '').Trim().TrimEnd('/') } }
                }
                $whyUrl | Should Match '^http://127\.0\.0\.1:\d+/[0-9a-f]{32}$'
                # As the page does when its tab closes; then nothing more comes.
                [void](Invoke-WebRequest -Uri "$whyUrl/close" -Method Post -Body '' -UseBasicParsing -TimeoutSec 10)
                $whyProcess.WaitForExit(60000) | Should Be $true
                $whyLog = @(Get-ChildItem -LiteralPath (Join-Path $whyRoot 'Reports') -Filter 'FileOrganizer-*.log' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
                $whyAt = $whyLog.IndexOf('No browser request followed page close; stopping the local server.')
                $whyAt | Should Not Be -1
                $whyAt | Should BeLessThan $whyLog.IndexOf('Server stopped.')
                $whyLog | Should Not Match 'console window'
                [IO.File]::ReadAllText($whyOut) | Should Match 'No browser request followed page close; stopping the local server\.'
            } finally { if (-not $whyProcess.HasExited) { $whyProcess.Kill() } }
        }
        It 'logs why the protected folders could not be worked out again when comparing began, and keeps the list from the start of the scan' {
            $whySaved = @{ Job = $script:Job; Set = $script:LockRootSet }
            try {
                $script:Job = @{ Phase = 'folders'; Paused = $false; GuardRoots = @('X:\Started\App') }
                $script:LockRootSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                [void]$script:LockRootSet.Add('X:\Started\App')
                # Windows does not answer (a stand-in that throws).
                function Get-ProtectedRoots { throw 'stand-in: Access denied reading the running programs' }
                $from = & $whyLogLength
                Update-GuardRoots
                & $whyLogSince $from | Should Match 'WARNING: Running programs and installed apps could not be read again when comparing began, so the list from the start of the scan stays in use: stand-in: Access denied reading the running programs'
                (@($script:Job.GuardRoots) -join ',') | Should Be 'X:\Started\App'
                $script:LockRootSet.Contains('X:\Started\App') | Should Be $true
                # One folder that cannot be added: the log names it, and the scan stops as it always did (the error goes
                # on to Invoke-ScanSlice, which ends the scan with "Scan failed"), so nothing is compared with it unguarded.
                function Get-ProtectedRoots { return ,(New-Object 'System.Collections.Generic.List[string]') }
                function Get-GuardRoots($Roots) { return ,[System.Collections.Generic.List[string]]@('X:\Good\App', 'X:\Bad\App', 'X:\Later\App') }
                $whyAdded = New-Object 'System.Collections.Generic.List[string]'
                $script:LockRootSet = New-Object psobject
                $script:LockRootSet | Add-Member -MemberType ScriptMethod -Name Add -Value { param($Path) if ($Path -eq 'X:\Bad\App') { throw 'stand-in: the set refused it' }; [void]$whyAdded.Add($Path); return $true }
                $from = & $whyLogLength
                { Update-GuardRoots } | Should Throw 'stand-in: the set refused it'
                & $whyLogSince $from | Should Match 'WARNING: A folder of a running program or installed app could not be added to the protected folders, so the scan stops: ''X:\\Bad\\App'': .*stand-in: the set refused it'
                ($whyAdded -join ',') | Should Be 'X:\Good\App'
            } finally { $script:Job = $whySaved.Job; $script:LockRootSet = $whySaved.Set }
        }
    }
    # One organizer per folder (src\Server.ps1). Every mutex here is named from a folder of this run's own test folder.
    Describe 'One organizer per folder: the folder''s mutex' {
        $ooRoot = Join-Path $runRoot ('one-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($ooRoot)
        $ooEncoded = { param([string]$Code) '-NoProfile -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Code)) }
        # A process of its own that takes the mutex and keeps it until it ends (after $Seconds, or killed).
        $ooHolder = {
            param([string]$Name, [int]$Seconds = 60)
            $ready = Join-Path $ooRoot ('ready-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
            $code = '$m = New-Object System.Threading.Mutex($false, ''' + $Name + '''); [void]$m.WaitOne(0); [IO.File]::WriteAllText(''' + $ready + ''', ''x''); Start-Sleep -Seconds ' + $Seconds
            $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList (& $ooEncoded $code) -PassThru -WindowStyle Hidden
            for ($i = 0; $i -lt 150 -and -not [IO.File]::Exists($ready); $i++) { Start-Sleep -Milliseconds 100 }
            if (-not [IO.File]::Exists($ready)) { throw 'The process that takes the mutex did not start.' }
            return $process
        }
        # Whether another process can take the mutex now (it lets go at once).
        $ooFree = {
            param([string]$Name)
            $code = '$m = New-Object System.Threading.Mutex($false, ''' + $Name + '''); try { $got = $m.WaitOne(0) } catch { $got = $true }; if ($got) { exit 0 }; exit 3'
            $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList (& $ooEncoded $code) -Wait -PassThru -WindowStyle Hidden
            return ($process.ExitCode -eq 0)
        }
        It 'names the mutex from the folder''s real path: the same through another spelling or a junction, another for another folder' {
            $folderA = Join-Path $ooRoot 'Organizer A'; $folderB = Join-Path $ooRoot 'Organizer B'
            [void][IO.Directory]::CreateDirectory($folderA); [void][IO.Directory]::CreateDirectory($folderB)
            $link = Join-Path $ooRoot 'Link to A'
            try {
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $folderA + '"'))
                $name = Get-OrganizerInstanceName $folderA
                $name | Should Match '^Global\\FileOrganizer-[0-9a-f]{32}$'
                Get-OrganizerInstanceName ($folderA.ToUpperInvariant() + '\') | Should Be $name
                Get-OrganizerInstanceName $link | Should Be $name
                Get-OrganizerInstanceName $folderB | Should Not Be $name
            } finally { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
        }
        It 'runs when the mutex is free and holds it until it lets go; finds it held while another has it; Windows lets go when the other is killed' {
            $folder = Join-Path $ooRoot 'Organizer 1'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            try {
                $holder = & $ooHolder $name
                try {
                    $held = Enter-OrganizerInstance $name
                    "$($held.Runs) $($held.Owned) $($held.Held) $($held.Denied) $($held.Abandoned)" | Should Be 'False False True False False'
                    $held.Error | Should Be $null
                    $script:InstanceMutex | Should Be $null
                    Get-InstanceHeldText $held | Should Match '^The File Organizer is already running from this folder, or this copy of it is being removed, so it is not started a second time\. If it runs in another window'
                } finally { $holder.Kill(); $holder.WaitForExit() }
                $mine = Enter-OrganizerInstance $name
                "$($mine.Runs) $($mine.Owned) $($mine.Held) $($mine.Abandoned)" | Should Be 'True True False False'
                $script:InstanceName | Should Be $name
                (& $ooFree $name) | Should Be $false
                Exit-OrganizerInstance
                "$($script:InstanceMutex) $($script:InstanceName)" | Should Be ' '
                (& $ooFree $name) | Should Be $true
            } finally { Exit-OrganizerInstance }
        }
        It 'takes over a mutex whose holder ended without letting go of it (abandoned)' {
            $folder = Join-Path $ooRoot 'Organizer 2'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            # A handle of this process keeps the mutex there when its holder is killed, so Windows marks it abandoned.
            $handle = New-Object System.Threading.Mutex($false, $name)
            try {
                $holder = & $ooHolder $name
                $holder.Kill(); $holder.WaitForExit()
                $mine = Enter-OrganizerInstance $name
                "$($mine.Runs) $($mine.Owned) $($mine.Abandoned)" | Should Be 'True True True'
                Exit-OrganizerInstance
                (& $ooFree $name) | Should Be $true
            } finally { Exit-OrganizerInstance; $handle.Dispose() }
        }
        It 'runs without the mutex when it cannot be made, and says why; names an organizer of another account or run as administrator' {
            $broken = Enter-OrganizerInstance 'Global\FileOrganizer-test\not-a-name'
            "$($broken.Runs) $($broken.Owned) $($broken.Held)" | Should Be 'True False False'
            $broken.Error | Should Not BeNullOrEmpty
            $script:InstanceName | Should Be $null
            Get-InstanceHeldText ([pscustomobject]@{ Denied = $true }) | Should Match 'already running from this folder, as administrator or for another Windows account'
        }
        It 'leaves its page for a second start in shared memory of this session, only while it holds the mutex; nothing of it is left once it lets go' {
            $folder = Join-Path $ooRoot 'Organizer 4'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            Get-InstancePageName $name | Should Be ('Local\' + $name.Substring('Global\'.Length) + '-page')
            try {
                Read-OrganizerPage $name | Should Be $null
                # Without the mutex it leaves nothing.
                Publish-OrganizerPage 'running' 'http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
                Read-OrganizerPage $name | Should Be $null
                [void](Enter-OrganizerInstance $name)
                Publish-OrganizerPage 'starting'
                $page = Read-OrganizerPage $name
                "$($page.State)|$($page.Url)|$($page.Pid)" | Should Be "starting||$PID"
                Publish-OrganizerPage 'running' 'http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
                $page = Read-OrganizerPage $name
                "$($page.State)|$($page.Url)" | Should Be 'running|http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
                Publish-OrganizerPage 'stopping'
                (Read-OrganizerPage $name).State | Should Be 'stopping'
                # A page that is not there yet when the reading starts (a start that has just won the mutex leaves it a
                # moment later) is found on a later try.
                $script:ooOpens = 0
                function Open-OrganizerPage { param([string]$Name) $script:ooOpens++; if ($script:ooOpens -le 2) { throw 'not there yet' }; [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting((Get-InstancePageName $Name), 'Read, ReadPermissions') }
                (Read-OrganizerPage $name).State | Should Be 'stopping'
                $script:ooOpens | Should Be 3
                Exit-OrganizerInstance
                $script:ooOpens = 0
                Read-OrganizerPage $name | Should Be $null
                $script:ooOpens | Should Be 5
            } finally { Exit-OrganizerInstance }
        }
        It 'leaves its page where this Windows account reads it but not its programs at Low integrity, for which a second start has no page; a section another program made first is not used' {
            $folder = Join-Path $ooRoot 'Organizer 7'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            $pageName = Get-InstancePageName $name
            $pageUrl = 'http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
            # A copy of powershell.exe labelled Low (made below), in a folder of this test removed at its end: it runs at Low
            # integrity.
            $low = Join-Path $ooRoot ('low-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            $lowExe = Join-Path $low 'powershell.exe'
            # What a second start does there, with the organizer's own functions, and whether the page opens at all.
            $wanted = 'Get-InstancePageName', 'Open-OrganizerPage', 'Read-OrganizerPage', 'Get-SecondStart', 'Get-InstanceHeldText'
            $functions = @([Management.Automation.Language.Parser]::ParseFile((Join-Path $copyRoot 'src\Server.ps1'), [ref]$null, [ref]$null).FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name }, $false))
            $functions.Count | Should Be 5
            # With the check of whose the page is (the C# part; at Low it cannot be compiled, and is not needed there) and a log
            # that writes nothing.
            $probe = (@($functions | ForEach-Object { $_.Extent.Text }) -join "`n") + @"

function Write-Log { param([string]`$Text) }
try { Add-Type -LiteralPath '$((Join-Path $copyRoot 'csharp\OrganizerPhysical.cs').Replace("'", "''"))' } catch {}
'LEVEL=' + (@(whoami /groups /fo csv /nh) -match '"S-1-16-[0-9]+"' -replace '^.*"(S-1-16-[0-9]+)".*`$', '`$1')
try { `$m = [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting('$pageName', 'Read'); `$m.Dispose(); 'OPEN=yes' } catch { 'OPEN=' + `$_.Exception.InnerException.GetType().Name }
`$s = Get-SecondStart ([pscustomobject]@{ Name = '$name'; Denied = `$false })
'CODE=' + `$s.Code
'URL=' + `$s.Url
'TEXT=' + `$s.Text
"@
            $secondStartIn = {
                param([string]$Exe)
                $out = Join-Path $low ('page-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.txt')
                [void](Start-Process -FilePath $Exe -ArgumentList (& $ooEncoded $probe) -Wait -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -WorkingDirectory $ooRoot)
                [IO.File]::ReadAllText($out)
            }
            $first = $null
            try {
                [void][IO.Directory]::CreateDirectory($low)
                Copy-Item -LiteralPath (Join-Path $PSHOME 'powershell.exe') -Destination $lowExe
                [void](& icacls $lowExe /setintegritylevel low)
                [void](Enter-OrganizerInstance $name)
                Publish-OrganizerPage 'running' $pageUrl
                $medium = & $secondStartIn (Join-Path $PSHOME 'powershell.exe')
                $medium | Should Match 'LEVEL=S-1-16-(8192|8448|12288|16384)\r?\n'
                $medium | Should Match 'OPEN=yes'
                $medium | Should Match ('CODE=0\r?\nURL=' + [regex]::Escape($pageUrl) + '\r?\n')
                $lowSaid = & $secondStartIn $lowExe
                $lowSaid | Should Match 'LEVEL=S-1-16-4096\r?\n'
                $lowSaid | Should Match 'OPEN=UnauthorizedAccessException'
                $lowSaid | Should Match 'CODE=1\r?\nURL=\r?\n'
                $lowSaid.Contains('TEXT=' + (Get-InstanceHeldText ([pscustomobject]@{ Denied = $false }))) | Should Be $true
                # Once it lets go, no handle of the section is left: it is gone.
                Exit-OrganizerInstance
                { [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($pageName, 'Read') } | Should Throw
                # A second start still reading the page of the organizer before holds that section for a moment: the
                # section is made again after a wait, here once the other lets go on the second wait.
                $first = [IO.MemoryMappedFiles.MemoryMappedFile]::CreateOrOpen($pageName, 4096)
                [void](Enter-OrganizerInstance $name)
                $script:ooSleeps = 0
                & {
                    function Start-Sleep { param([int]$Milliseconds) $script:ooSleeps++; if ($script:ooSleeps -eq 2) { $first.Dispose() } }
                    Publish-OrganizerPage 'running' $pageUrl
                }
                $script:ooSleeps | Should Be 2
                (Read-OrganizerPage $name).Url | Should Be $pageUrl
                Exit-OrganizerInstance
                { [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($pageName, 'Read') } | Should Throw
                # A section of that name another program made first and keeps (with default security, as a program at Low
                # integrity can): no page is left in it, the log says why, and no handle of it is kept.
                $first = [IO.MemoryMappedFiles.MemoryMappedFile]::CreateOrOpen($pageName, 4096)
                [void](Enter-OrganizerInstance $name)
                $logFrom = if ([IO.File]::Exists($script:LogPath)) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 }
                $problemBefore = $script:LogProblem
                Publish-OrganizerPage 'running' $pageUrl
                $script:LogProblem = $problemBefore
                $script:InstancePage | Should Be $null
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match 'The page of this organizer could not be left for a second start from this folder: .*another program made a section of that name first'
                $view = $first.CreateViewAccessor(0, 0, [IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read)
                try { $view.ReadInt32(0) | Should Be 0 } finally { $view.Dispose() }
                $first.Dispose(); $first = $null
                { [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($pageName, 'Read') } | Should Throw
            } finally {
                Exit-OrganizerInstance; if ($first) { $first.Dispose() }
                # The Low copy and what the processes wrote (they have ended: -Wait). Tried again for up to 2 seconds, as
                # an antivirus may still be reading the copy.
                for ($try = 0; $try -lt 20 -and [IO.Directory]::Exists($low); $try++) { try { [IO.Directory]::Delete($low, $true) } catch { Start-Sleep -Milliseconds 100 } }
            }
            [IO.Directory]::Exists($low) | Should Be $false
        }
        It 'a second start reads only a page an organizer of this account left at its level: memory of that name another program made first is not read, its address not opened, its "stopping" not waited for' {
            $folder = Join-Path $ooRoot 'Organizer 8'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            $pageName = Get-InstancePageName $name
            $pageUrl = 'http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
            $instance = [pscustomobject]@{ Name = $name; Denied = $false }
            $heldText = Get-InstanceHeldText $instance
            # Memory of the page's name made first by another program, as any program in the session can: default security
            # (no integrity label), and a page as the organizer writes it.
            $forge = {
                param([string]$State)
                $map = [IO.MemoryMappedFiles.MemoryMappedFile]::CreateOrOpen($pageName, 4096)
                $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject ([pscustomobject]@{ State = $State; Url = $pageUrl; Pid = $PID }) -Compress))
                $view = $map.CreateViewAccessor()
                try { $view.Write(0, [int]0); $view.WriteArray(4, $bytes, 0, $bytes.Length); $view.Write(0, [int]$bytes.Length) } finally { $view.Dispose() }
                $map
            }
            $forged = $null; $holder = $null
            try {
                $forged = & $forge 'running'
                $logFrom = & { if ([IO.File]::Exists($script:LogPath)) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
                Read-OrganizerPage $name | Should Be $null
                # No label; or, when the tests run as administrator, first of all another owner (the Administrators group).
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match 'A page for a second start from this folder was found but not read: (it has no integrity label, so no organizer left it|it does not belong to this Windows account)\.'
                $second = Get-SecondStart $instance
                "$($second.Code)|$($second.Url)|$($second.Text)" | Should Be "1||$heldText"
                $forged.Dispose()
                # "stopping" so, while another process holds the mutex: no wait for it, the same text at once.
                $forged = & $forge 'stopping'
                $holder = & $ooHolder $name 60
                $watch = [Diagnostics.Stopwatch]::StartNew()
                $second = Get-SecondStart $instance -StoppingWaitMs 5000
                $watch.ElapsedMilliseconds | Should BeLessThan 4000
                "$($second.Code)|$($second.Url)|$($second.Text)" | Should Be "1||$heldText"
                $script:InstanceMutex | Should Be $null
                $holder.Kill(); [void]$holder.WaitForExit(10000); $holder = $null
                $forged.Dispose(); $forged = $null
                # A label entry of this start's own level that is only for what is made inside the memory (inherit-only),
                # as the program that made the memory can give it afterwards: Windows does not apply it to the memory, so
                # it is no label, and the page is not read.
                Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class OrganizerTestPageLabel {
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string sddl, uint revision, out IntPtr descriptor, out uint size);
    [DllImport("advapi32.dll")] static extern bool GetSecurityDescriptorSacl(IntPtr descriptor, out bool present, out IntPtr sacl, out bool defaulted);
    [DllImport("advapi32.dll")] static extern uint SetSecurityInfo(SafeHandle handle, int objectType, uint information, IntPtr owner, IntPtr group, IntPtr dacl, IntPtr sacl);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr memory);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool ConvertStringSidToSidW(string sid, out IntPtr binary);
    // Makes a section's owner the SID given (this account's own, which a start may always give, run as administrator
    // too); 0 when it took it.
    public static uint SetOwner(SafeHandle section, string sid) {
        IntPtr binary;
        if (!ConvertStringSidToSidW(sid, out binary)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try { return SetSecurityInfo(section, 6, 0x1, binary, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero); } finally { LocalFree(binary); } }
    // Gives a section the label entries of an SDDL SACL, such as (ML;;NWNR;;;LW); 0 when it took them.
    public static uint Set(SafeHandle section, string entries) {
        IntPtr descriptor; uint size;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW("S:" + entries, 1, out descriptor, out size)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try {
            bool present, defaulted; IntPtr sacl;
            if (!GetSecurityDescriptorSacl(descriptor, out present, out sacl, out defaulted)) return 1;
            // SE_KERNEL_OBJECT, LABEL_SECURITY_INFORMATION
            return SetSecurityInfo(section, 6, 0x10, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, sacl);
        } finally { LocalFree(descriptor); } }
}
'@
                $ownLevel = [string](@(whoami /groups /fo csv /nh) -match '"S-1-16-[0-9]+"' -replace '^.*"(S-1-16-[0-9]+)".*$', '$1')
                $ownLevel | Should Match '^S-1-16-[0-9]+$'
                # This account as the owner of the memory in the two cases below, so that each is turned away for its label
                # alone also when the tests run as administrator (memory made then has the Administrators group as owner).
                $ownAccount = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
                $forged = & $forge 'running'
                [OrganizerTestPageLabel]::SetOwner($forged.SafeMemoryMappedFileHandle, $ownAccount) | Should Be 0
                [OrganizerTestPageLabel]::Set($forged.SafeMemoryMappedFileHandle, "(ML;IO;NWNR;;;$ownLevel)") | Should Be 0
                $logFrom = & { if ([IO.File]::Exists($script:LogPath)) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
                Read-OrganizerPage $name | Should Be $null
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match 'A page for a second start from this folder was found but not read: it has no integrity label, so no organizer left it\.'
                $second = Get-SecondStart $instance
                "$($second.Code)|$($second.Url)|$($second.Text)" | Should Be "1||$heldText"
                $forged.Dispose(); $forged = $null
                # Memory labelled Low, as a program at Low integrity makes it: lower than this start's, so not read, and
                # the second start says the text above, not the one for an organizer run without administrator rights.
                $forged = & $forge 'running'
                [OrganizerTestPageLabel]::SetOwner($forged.SafeMemoryMappedFileHandle, $ownAccount) | Should Be 0
                [OrganizerTestPageLabel]::Set($forged.SafeMemoryMappedFileHandle, '(ML;;NWNR;;;LW)') | Should Be 0
                $second = Get-SecondStart $instance
                "$($second.Code)|$($second.Url)|$($second.Text)" | Should Be "1||$heldText"
                $script:OrganizerPageProblem | Should Be 'its integrity label is lower than this start''s'
                $forged.Dispose(); $forged = $null
                # Which label is lower for which start: only Medium (or Medium Plus) for a start run as administrator
                # (High) or above is an organizer run without administrator rights.
                $nonAdministrator = [OrganizerPhysical]::PageOfNonAdministrator
                $nonAdministrator | Should Match 'which runs as administrator: what left it runs without administrator rights$'
                $lowerLabel = 'its integrity label is lower than this start''s'
                [OrganizerPhysical]::PageLabelProblem(0x2000, 0x3000) | Should Be $nonAdministrator
                [OrganizerPhysical]::PageLabelProblem(0x2100, 0x3000) | Should Be $nonAdministrator
                [OrganizerPhysical]::PageLabelProblem(0x2000, 0x4000) | Should Be $nonAdministrator
                [OrganizerPhysical]::PageLabelProblem(0x1000, 0x3000) | Should Be $lowerLabel
                [OrganizerPhysical]::PageLabelProblem(0x3000, 0x4000) | Should Be $lowerLabel
                [OrganizerPhysical]::PageLabelProblem(0x1000, 0x2000) | Should Be $lowerLabel
                [OrganizerPhysical]::PageLabelProblem(-1, 0x3000) | Should Be 'it has no integrity label, so no organizer left it'
                [OrganizerPhysical]::PageLabelProblem(0x2000, 0x2000) | Should Be $null
                [OrganizerPhysical]::PageLabelProblem(0x3000, 0x2000) | Should Be $null
                # The page an organizer leaves itself is read and opened.
                [void](Enter-OrganizerInstance $name)
                Publish-OrganizerPage 'running' $pageUrl
                (Read-OrganizerPage $name).Url | Should Be $pageUrl
                $second = Get-SecondStart $instance
                "$($second.Code)|$($second.Url)" | Should Be "0|$pageUrl"
            } finally {
                Exit-OrganizerInstance
                if ($forged) { $forged.Dispose() }
                if ($holder -and -not $holder.HasExited) { $holder.Kill(); [void]$holder.WaitForExit(10000) }
            }
        }
        It 'a second start opens the page of the one that runs, waits for one that stops, and says so when it starts, has no page, or left an address that is not its page' {
            $folder = Join-Path $ooRoot 'Organizer 5'; [void][IO.Directory]::CreateDirectory($folder)
            $name = Get-OrganizerInstanceName $folder
            $held = [pscustomobject]@{ Name = $name; Denied = $false }
            $pageUrl = 'http://127.0.0.1:50123/0123456789abcdef0123456789abcdef/'
            $script:ooPage = $null
            function Read-OrganizerPage { param([string]$Name) $script:ooPage }
            $script:ooPage = [pscustomobject]@{ State = 'running'; Url = $pageUrl; Pid = 1 }
            $second = Get-SecondStart $held
            "$($second.Code) $($second.Url)" | Should Be "0 $pageUrl"
            $second.Text | Should Be 'The File Organizer is already running from this folder, in another window, so this start opens its page instead of starting a second one.'
            # Anything else in the place of the page is never opened.
            foreach ($other in 'C:\Windows\System32\cmd.exe', 'http://example.com/0123456789abcdef0123456789abcdef/', 'http://127.0.0.1:50123/', ($pageUrl + 'x'), ($pageUrl + "`n")) {
                $script:ooPage = [pscustomobject]@{ State = 'running'; Url = $other; Pid = 1 }
                $second = Get-SecondStart $held
                "$($second.Code) $($second.Url)" | Should Be '1 '
                $second.Text | Should Be (Get-InstanceHeldText $held)
            }
            $script:ooPage = [pscustomobject]@{ State = 'starting'; Url = ''; Pid = 1 }
            $second = Get-SecondStart $held
            "$($second.Code) $($second.Url)" | Should Be '1 '
            $second.Text | Should Match 'is starting from this folder in another window, and its page opens by itself in a moment'
            # No page: the remover of this copy, say, which holds the mutex and leaves none.
            $script:ooPage = $null
            $second = Get-SecondStart $held
            "$($second.Code) $($second.Url)" | Should Be '1 '
            $second.Text | Should Be (Get-InstanceHeldText $held)
            $second.Text | Should Match 'or this copy of it is being removed'
            # No page read, as this start runs as administrator and the one that runs does not (its page is labelled
            # lower, and Read-OrganizerPage says so): it says to use that one's window, not to use it as administrator.
            function Read-OrganizerPage { param([string]$Name) $script:OrganizerPageProblem = [OrganizerPhysical]::PageOfNonAdministrator; $null }
            $second = Get-SecondStart $held
            "$($second.Code) $($second.Url)" | Should Be '1 '
            $second.Text | Should Be (Get-InstanceHeldText $held ([OrganizerPhysical]::PageOfNonAdministrator))
            # The page could have been left by another program of this account, run without administrator rights, that
            # took its name first: the text does not say the organizer runs without them, only what this start does.
            $second.Text | Should Be 'The File Organizer is already running from this folder, so it is not started a second time. This start runs as administrator, and does not read the page an organizer run without administrator rights leaves. If it runs in another window, use that window: it shows the address of its page ("Organizer page: ..."). If that window is closing, start this one again in a moment. To run it as administrator, close that one first.'
            $second.Text | Should Not Match 'running from this folder without administrator rights'
            # Any other reason, and none from an earlier start: the text above.
            function Read-OrganizerPage { param([string]$Name) $script:OrganizerPageProblem = 'its integrity label is lower than this start''s'; $null }
            (Get-SecondStart $held).Text | Should Be (Get-InstanceHeldText $held)
            $script:OrganizerPageProblem = [OrganizerPhysical]::PageOfNonAdministrator
            function Read-OrganizerPage { param([string]$Name) $script:ooPage }
            (Get-SecondStart $held).Text | Should Be (Get-InstanceHeldText $held)
            # One of another account: its page is not even looked for.
            $script:ooPage = [pscustomobject]@{ State = 'running'; Url = $pageUrl; Pid = 1 }
            (Get-SecondStart ([pscustomobject]@{ Name = $name; Denied = $true })).Url | Should Be $null
            # Stopping: it waits for the mutex. Still held after the wait: it says so; let go within it: this start goes on.
            $script:ooPage = [pscustomobject]@{ State = 'stopping'; Url = $pageUrl; Pid = 1 }
            $saved = $script:Instance
            try {
                $holder = & $ooHolder $name 60
                try {
                    $second = Get-SecondStart $held 500
                    "$($second.Code) $($second.Url)" | Should Be '1 '
                    $second.Text | Should Match 'is still stopping in another window'
                } finally { $holder.Kill(); $holder.WaitForExit() }
                $holder = & $ooHolder $name 2
                $second = Get-SecondStart $held 30000
                $second.Code | Should Be $null
                "$($script:Instance.Runs) $($script:Instance.Owned)" | Should Be 'True True'
                $script:InstanceName | Should Be $name
            } finally { Exit-OrganizerInstance; $script:Instance = $saved; if ($holder -and -not $holder.HasExited) { $holder.Kill() } }
        }
        It 'does not run, once the mutex was tried, when the folder was marked for removal meanwhile or its script is gone' {
            $saved = @{ Root = $script:AppRoot; Script = $script:AppScript }
            $folder = Join-Path $ooRoot 'Organizer 3'; [void][IO.Directory]::CreateDirectory($folder)
            try {
                $script:AppRoot = $folder; $script:AppScript = Join-Path $folder 'Organize-Files.ps1'
                [IO.File]::WriteAllText($script:AppScript, '# a stand-in')
                Test-OrganizerRemoved | Should Be $false
                [IO.File]::WriteAllText((Join-Path $folder $script:RemovalMarkerName), $script:RemovalMarkerText)
                Test-OrganizerRemoved | Should Be $true
                [IO.File]::Delete((Join-Path $folder $script:RemovalMarkerName)); [IO.File]::Delete($script:AppScript)
                Test-OrganizerRemoved | Should Be $true
            } finally { $script:AppRoot = $saved.Root; $script:AppScript = $saved.Script }
        }
    }
    # The second guard (src\Moving.ps1): a record of a move to another drive names the organizer it belongs to.
    Describe 'One organizer per folder: the record of a move under way in another organizer stays' {
        $mvFolder = Join-Path $runRoot ('one-move-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($mvFolder)
        $mvSource = Join-Path $mvFolder 'Films\Trip'; $mvTarget = Join-Path $mvFolder 'Other drive\Films\Trip'
        # The original of these records is where it was, as a start finds it after a move cut off before anything was copied.
        [void][IO.Directory]::CreateDirectory($mvSource)
        $mvRecord = {
            param([object]$Id, [string]$Since)
            $fields = [ordered]@{ Stage = 'copying'; Source = $mvSource; Target = $mvTarget; Temp = (Join-Path $mvFolder 'Other drive\Films\.organizer-moving-T3-Trip'); Started = 'then' }
            if ($null -ne $Id) { $fields.Pid = $Id; $fields.ProcessStarted = $Since }
            [IO.File]::WriteAllText($script:MoveJournalPath, (ConvertTo-Json -InputObject ([pscustomobject]$fields) -Compress))
        }
        $mvLogLength = { if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath).Length } else { 0 } }
        $mvCutOff = "A move to another drive was cut off before anything was copied. The original was not touched: $mvSource"
        $mvUnderWay = { param([int]$Id) "A move to another drive is under way in another window of the organizer from this folder (process $Id), so its record was left as it is. Use that window, or wait until the move has finished. The original, then where it goes: $mvSource | $mvTarget" }
        $mvSleeper = { param([int]$Seconds) Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList "-NoProfile -Command Start-Sleep -Seconds $Seconds" -PassThru -WindowStyle Hidden }
        It 'writes which organizer the record belongs to; leaves it while that one runs; reads it as before when that one has ended, its ID was given to another process, it is its own, or it is from before' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $other = $null
            try {
                Write-MoveJournal @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' } 'copying'
                $written = [IO.File]::ReadAllText($script:MoveJournalPath) | ConvertFrom-Json
                "$($written.Pid) $($written.ProcessStarted)" | Should Be "$PID $([Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks)"
                # This process's own record: read as cut off, as always.
                $script:MoveNote = $null
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Match '^A move to another drive was cut off before anything was copied'
                # Another organizer that still runs, standing in: a process of its own.
                $other = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 60' -PassThru -WindowStyle Hidden
                $otherSince = [string]$other.StartTime.ToUniversalTime().Ticks
                & $mvRecord $other.Id $otherSince
                $record = [IO.File]::ReadAllText($script:MoveJournalPath)
                $script:MoveNote = $null; $script:MoveNoteScanId = $null
                $from = & $mvLogLength
                Read-InterruptedMove
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $record
                $script:MoveNote | Should Be "A move to another drive is under way in another window of the organizer from this folder (process $($other.Id)), so its record was left as it is. Use that window, or wait until the move has finished. The original, then where it goes: $mvSource | $mvTarget"
                "$($script:MoveNoteScanId)" | Should Be "$($script:ScanId)"
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match ('WARNING: A move to another drive is under way in another organizer from this folder \(process ' + $other.Id + '; the move started then\), so its record was left as it is')
                # The same ID with another start: Windows gave the ID to another process, so the move was cut off.
                & $mvRecord $other.Id '630000000000000000'
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
                # The organizer it belongs to has ended.
                $other.Kill(); $other.WaitForExit()
                & $mvRecord $other.Id $otherSince
                $script:MoveNote = $null
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
                # A record from before records named their organizer.
                & $mvRecord $null ''
                $script:MoveNote = $null
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
            } finally {
                if ($other -and -not $other.HasExited) { $other.Kill() }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan
            }
        }
        It 'says a drive of a cut-off move is not connected, rather than that something on it is gone, and keeps the record for a start with that drive' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            try {
                # Two drive letters that are not there now, as external drives that were unplugged.
                $gone = @([char[]]'ZYXWVUTSRQPONMLKJIHGFEDBA' | Where-Object { -not [IO.Directory]::Exists("$($_):\") } | Select-Object -First 2 | ForEach-Object { "$($_):\" })
                $gone.Count | Should Be 2
                $original = Join-Path $mvFolder 'Here\Trip'; $copied = Join-Path $mvFolder 'Also here\Trip'
                [void][IO.Directory]::CreateDirectory($original); [void][IO.Directory]::CreateDirectory($copied)
                $cases = @(
                    @{ Stage = 'placed'; Source = "$($gone[0])Films\Trip"; Target = $copied; Drives = "the drive $($gone[0]) is"; Them = 'it' },
                    @{ Stage = 'placing'; Source = $original; Target = "$($gone[0])Films\Trip"; Drives = "the drive $($gone[0]) is"; Them = 'it' },
                    @{ Stage = 'copying'; Source = "$($gone[0])Films\Trip"; Target = "$($gone[1])Films\Trip"; Drives = "the drives $($gone[0]) and $($gone[1]) are"; Them = 'them' })
                foreach ($case in $cases) {
                    # The folder by name only: Split-Path and Join-Path would look for the drive.
                    $record = @{ Source = $case.Source; Target = $case.Target; Temp = ([IO.Path]::GetDirectoryName($case.Target) + '\.organizer-moving-T3-Trip'); Started = 'then' }
                    Write-MoveJournal $record $case.Stage
                    $kept = [IO.File]::ReadAllText($script:MoveJournalPath)
                    $script:MoveNote = $null; $script:MoveNoteScanId = $null
                    $from = & $mvLogLength
                    Read-InterruptedMove
                    $script:MoveNote | Should Be "A move to another drive was cut off, and $($case.Drives) not connected now, so what is where cannot be told yet. Connect $($case.Them) and start the organizer again: this note then says what is where. The original, then where it goes: $($case.Source) | $($case.Target)"
                    "$($script:MoveNoteScanId)" | Should Be "$($script:ScanId)"
                    [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $kept
                    [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match ('Interrupted move found \(started then\)\. A move to another drive was cut off, and .+ Its record is kept for that start: ' + [regex]::Escape($script:MoveJournalPath))
                }
                # With both drives there, the start says what is where, and the record goes.
                Write-MoveJournal @{ Source = $original; Target = $copied; Temp = 'unused'; Started = 'then' } 'placed'
                Read-InterruptedMove
                $script:MoveNote | Should Be "A move to another drive was cut off after its copy was complete and checked. The original was not removed and is still where it was. Check both and remove one yourself. The copy, then the original: $copied | $original"
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
            } finally {
                if ([IO.File]::Exists($script:MoveJournalPath)) { [IO.File]::Delete($script:MoveJournalPath) }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveKeptDrives = $null
            }
        }
        It 'keeps the record for a drive that is not connected until that drive is back or the move is forgotten: no other move to another drive starts meanwhile, Quit names the drive, and "Forget this move" drops only the record' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Kept = $script:MoveKeptDrives; Was = $script:MoveKeptWas }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $temporary = $script:MoveJournalPath + '.tmp'
            try {
                $gone = @([char[]]'ZYXWVUTSRQPONMLKJIHGFEDBA' | Where-Object { -not [IO.Directory]::Exists("$($_):\") } | Select-Object -First 1 | ForEach-Object { "$($_):\" })
                $gone.Count | Should Be 1
                $original = Join-Path $mvFolder 'Here\Forget'
                New-TreeFile $original 'a.txt' 2601
                $originalBefore = [IO.File]::ReadAllText((Join-Path $original 'a.txt'))
                $record = @{ Source = $original; Target = "$($gone[0])Films\Forget"; Temp = "$($gone[0])Films\.organizer-moving-T3-Forget"; Started = 'then' }
                [void](Write-MoveJournal $record 'copying')
                $kept = [IO.File]::ReadAllText($script:MoveJournalPath)
                $script:MoveNote = $null; $script:MoveNoteScanId = $null
                Read-InterruptedMove
                # The page gets the drive, for "Forget this move" by the note.
                (@((Get-StateJson | ConvertFrom-Json).MoveKeptDrives) -join ',') | Should Be $gone[0]
                # A new move to another drive is refused: its record would take this one's place.
                Get-MoveRecordBlock | Should Be "a move to another drive that was cut off is not finished, and its record waits until the drive $($gone[0]) is connected again; connect it, or use ""Forget this move"" by its note in Review & move"
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $kept
                # While the drive is not there, an item held back does not read the record again: nothing is added to the
                # log, and the note keeps the results it came with.
                $from = & $mvLogLength
                $script:MoveNoteScanId = -7
                [void](Get-MoveRecordBlock)
                "$([IO.File]::ReadAllText($script:LogPath).Substring($from))|$($script:MoveNoteScanId)" | Should Be '|-7'
                # Two drives not there: both named.
                $two = @([char[]]'ZYXWVUTSRQPONMLKJIHGFEDBA' | Where-Object { -not [IO.Directory]::Exists("$($_):\") } | Select-Object -First 2 | ForEach-Object { "$($_):\" })
                $script:MoveKeptDrives = $two
                Get-MoveRecordBlock | Should Be "a move to another drive that was cut off is not finished, and its record waits until the drives $($two[0]) and $($two[1]) are connected again; connect them, or use ""Forget this move"" by its note in Review & move"
                ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match ([regex]::Escape("($($two[0]), $($two[1])), and Data keeps its record until those drives are connected again. Connect them and start the organizer again"))
                # The drive is connected again (a drive that is there stands in for it), but a program holds the record
                # just now, shared for deleting but not for reading: "Forget this move" reads it first, cannot, and
                # forgets nothing; the record stays, its note says why, and moves to another drive wait for it.
                $script:MoveKeptDrives = @([IO.Path]::GetPathRoot($mvFolder))
                $held = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Delete)
                try {
                    $from = & $mvLogLength
                    Clear-KeptMoveRecord | Should Be 'unread'
                    [IO.File]::Exists($script:MoveJournalPath) | Should Be $true
                    "$($script:MoveKeptDrives)|$($script:MoveRecordUnread)|$($script:MoveNoteScanId)" | Should Be '|True|-7'
                    $script:MoveNote | Should Be "A record of a move to another drive that was cut off is in the organizer's Data folder, but it could not be read just now (the log says why), so no move to another drive starts until it can be: its own record would take this one's place. Close the program that holds it, or start the organizer again later. The record: $($script:MoveJournalPath)"
                    [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Not Match 'was forgotten'
                    Get-MoveRecordBlock | Should Be 'a move to another drive that was cut off is not finished, and its record could not be read just now (the log says why); close the program that holds it, or try again later'
                } finally { $held.Dispose() }
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $kept
                # Readable again, and tried again (at most every ten seconds): the hold waits for the drive once more.
                $script:MoveReadAt = [DateTime]::MinValue
                [void](Get-MoveRecordBlock)
                "$($script:MoveRecordUnread)|$($script:MoveKeptDrives)|$($script:MoveNoteScanId)" | Should Be "False|$($gone[0])|-7"
                # Quit with the removal ticked names the drive and the way out.
                ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match ([regex]::Escape("cut off on a drive that is not connected now ($($gone[0])), and Data keeps its record until that drive is connected again. Connect it and start") + '.+' + [regex]::Escape('use "Forget this move" by its note'))
                # Forgotten, as the page asks: the record and the note go, the log keeps the record, and no file is touched.
                # A program holds the record just now, shared for deleting but not for reading: the log still keeps what
                # the record said, as the start read it. A whole .tmp of it, however young (a write cut off), goes too: a
                # later start would take it in the record's place and bring the move back.
                $from = & $mvLogLength
                [IO.File]::WriteAllText($temporary, $kept)
                $held = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Delete)
                try { $response = Get-ApiResponse '/api/forget-move' 'POST' '{}' } finally { $held.Dispose() }
                $response.Status | Should Be 200
                "$(($response.Body | ConvertFrom-Json).MoveNote)" | Should Be ''
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'False False'
                "$($script:MoveNote)|$($script:MoveKeptDrives)" | Should Be '|'
                # What the record said, in plain words like the rest of the log (which the testing data codes), not as JSON.
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match ([regex]::Escape("($($gone[0])) was forgotten, as asked on the page. No file was touched. The record said: stage copying; the original, then where it goes: $original | $($record.Target); what was copied: $($record.Temp)"))
                [IO.File]::ReadAllText((Join-Path $original 'a.txt')) | Should Be $originalBefore
                "$(Get-MoveRecordBlock)" | Should Be ''
                @((Get-StateJson | ConvertFrom-Json).MoveKeptDrives).Count | Should Be 0
                # Nothing waits now, so there is nothing to forget.
                { Get-ApiResponse '/api/forget-move' 'POST' '{}' } | Should Throw 'There is no record of a cut-off move waiting for a drive.'
                # The drive connected again before the press: the record is read as at a start and says what is where, and
                # nothing is forgotten; the note stays with the results it came with. A record whose drives are all there,
                # and a drive that is there as the one it waits for, stand in for that drive back.
                [void](Write-MoveJournal $record 'copying')
                Read-InterruptedMove
                "$($script:MoveKeptDrives)" | Should Be $gone[0]
                [void](Write-MoveJournal @{ Source = $original; Target = (Join-Path $mvFolder 'Also here\Forget'); Temp = (Join-Path $mvFolder 'Also here\.organizer-moving-T3-Forget'); Started = 'then' } 'copying')
                $script:MoveKeptDrives = @([IO.Path]::GetPathRoot($mvFolder)); $script:MoveNoteScanId = -7
                $from = & $mvLogLength
                Clear-KeptMoveRecord | Should Be 'read'
                $script:MoveNote | Should Be "A move to another drive was cut off before anything was copied. The original was not touched: $original"
                "$($script:MoveKeptDrives)|$($script:MoveNoteScanId)" | Should Be '|-7'
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Not Match 'was forgotten'
                # The record gone before the press, removed outside the organizer: nothing is read, no drive is called
                # connected again (the note goes, so the page says the move was forgotten), and the log says what happened.
                [void](Write-MoveJournal $record 'copying')
                Read-InterruptedMove
                "$($script:MoveKeptDrives)" | Should Be $gone[0]
                [IO.File]::Delete($script:MoveJournalPath)
                [IO.File]::WriteAllText($temporary, $kept)
                $from = & $mvLogLength
                Clear-KeptMoveRecord | Should Be 'gone'
                "$((Get-StateJson | ConvertFrom-Json).MoveNote)|$($script:MoveKeptDrives)|$($script:MoveKeptWas)|$([IO.File]::Exists($temporary))" | Should Be '|||False'
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match ([regex]::Escape("($($gone[0])) was to be forgotten, as asked on the page, but it was no longer in Data: something else removed it. No file was touched. The record said: stage copying; the original, then where it goes: $original | $($record.Target)"))
            } finally {
                foreach ($file in @($script:MoveJournalPath, $temporary)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveKeptDrives = $mvSaved.Kept; $script:MoveKeptWas = $mvSaved.Was
                $script:MoveRecordUnread = $false; $script:MoveReadAt = [DateTime]::MinValue
            }
        }
        It 'holds back moves to another drive while the record of a cut-off move cannot be read at a start, and sets a damaged one aside with a note on where to look' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Kept = $script:MoveKeptDrives; Was = $script:MoveKeptWas }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            try {
                $original = Join-Path $mvFolder 'Here\Unread'
                New-TreeFile $original 'a.txt' 2611
                $record = @{ Source = $original; Target = (Join-Path $mvFolder 'There\Unread'); Temp = (Join-Path $mvFolder 'There\.organizer-moving-T4-Unread'); Started = 'then' }
                [void](Write-MoveJournal $record 'copying')
                $kept = [IO.File]::ReadAllText($script:MoveJournalPath)
                # A program holds the record at the start, shared for deleting but not for reading: tried a few times, then
                # kept, with a note that says so, and every move to another drive waits for it.
                $held = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Delete)
                try {
                    $from = & $mvLogLength
                    $script:MoveNote = $null
                    Read-InterruptedMove
                    "$($script:MoveRecordUnread)|$(@($script:MoveKeptDrives | Where-Object { $_ }).Count)" | Should Be 'True|0'
                    $script:MoveNote | Should Match '^A record of a move to another drive that was cut off is in the organizer''s Data folder, but it could not be read just now'
                    [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match 'The record of an interrupted move could not be read \(.+\), so it stays and moves to another drive wait for it'
                    Get-MoveRecordBlock | Should Be 'a move to another drive that was cut off is not finished, and its record could not be read just now (the log says why); close the program that holds it, or try again later'
                    # Within ten seconds of the last try, an item held back does not try again: nothing more in the log.
                    $from = & $mvLogLength
                    [void](Get-MoveRecordBlock)
                    [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Be ''
                    # The page offers no "Forget this move" for it: no drive is waited for. Quit's removal says why it waits.
                    @((Get-StateJson | ConvertFrom-Json).MoveKeptDrives).Count | Should Be 0
                    ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match ([regex]::Escape('it could not be read, mended or set aside just now. Its note in Review & move says why and what to do.'))
                } finally { $held.Dispose() }
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $kept
                # Readable again: the next try (ten seconds on) reads it as at a start, and the hold goes.
                $script:MoveReadAt = [DateTime]::MinValue
                "$(Get-MoveRecordBlock)" | Should Be ''
                $script:MoveRecordUnread | Should Be $false
                $script:MoveNote | Should Be "A move to another drive was cut off before anything was copied. The original was not touched: $original"
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                # Nothing copied is left, and the original is no longer where it was: it is not called untouched in place.
                [IO.Directory]::Move($original, "$original (moved)")
                try {
                    [void](Write-MoveJournal $record 'copying')
                    Read-InterruptedMove
                    $script:MoveNote | Should Be "A move to another drive was cut off, and nothing it copied is where it would be. The original is no longer where it was (the organizer did not touch it); it was: $original"
                } finally { [IO.Directory]::Move("$original (moved)", $original) }
                # A damaged record (cut short, as a power cut may leave one): set aside in Data, kept, with a note on where
                # to look; moves to another drive go on. What it held is not written to the log, which the testing data
                # codes only for whole records.
                [IO.File]::WriteAllText($script:MoveJournalPath, $kept.Substring(0, 40))
                $from = & $mvLogLength
                Read-InterruptedMove
                $aside = @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File)
                $aside.Count | Should Be 1
                [IO.File]::ReadAllText($aside[0].FullName) | Should Be $kept.Substring(0, 40)
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be "A record of a move to another drive was found damaged, so what is where cannot be told. It was set aside, kept for a look: $($aside[0].FullName). If a move to another drive was cut off, look in the folder it was moving to for an item whose name starts with .organizer-moving-: that is what was copied. Before you delete it, check that its original is still where it was."
                "$($script:MoveRecordUnread)|$(Get-MoveRecordBlock)" | Should Be 'False|'
                $log = [IO.File]::ReadAllText($script:LogPath).Substring($from)
                $log | Should Match ([regex]::Escape("The record of an interrupted move is damaged (40 characters that are not a whole record), so it was set aside: $($aside[0].FullName)"))
                $log | Should Not Match ([regex]::Escape($kept.Substring(0, 40)))
                $aside[0].Delete()
                # The testing data takes a record set aside as damaged, every name in it coded: a record writes its paths
                # with doubled backslashes. One cut short ends inside a string, with only JSON outside its strings, and is
                # coded as JSON; one with stray bytes after it (as a power cut may leave) is coded line by line, as a
                # settings file edited by hand. The name cut short is checked too.
                $private = @('Мирослави', 'Богдани', 'Скар')
                $start = '{"Stage":"placing","Source":' + (ConvertTo-Json (Join-Path $mvFolder 'Скарби Мирослави\Фото.jpg')) + ',"Target":"D:\\Альбом Богдани\\Скар'
                foreach ($damaged in @($start, ($start + 'би"' + ([string][char]0 * 8)))) {
                    [IO.File]::WriteAllText($script:MoveJournalPath, $damaged)
                    Read-InterruptedMove
                    $aside = @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File)
                    $aside.Count | Should Be 1
                    $texts = Read-ZipTexts (New-TestingDataZip $null).Path
                    $texts.Contains("data/$($aside[0].Name)") | Should Be $true
                    "$($texts["data/$($aside[0].Name)"])" | Should Not BeNullOrEmpty
                    (Find-NamesInZip $texts $private -AnyCase) -join "`n" | Should BeNullOrEmpty
                    $aside[0].Delete()
                }
                # Damaged, and a program holds it without delete sharing so it cannot be set aside: it stays, with a note
                # of its own, and moves wait; once let go, the next try sets it aside.
                [IO.File]::WriteAllText($script:MoveJournalPath, $kept.Substring(0, 40))
                $held = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try {
                    Read-InterruptedMove
                    "$($script:MoveRecordUnread)|$(@(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File).Count)" | Should Be 'True|0'
                    $script:MoveNote | Should Be "A record of a move to another drive that was cut off was found damaged in the organizer's Data folder, and it could not be mended or set aside just now (the log says why), so no move to another drive starts until it can be: its own record would take this one's place. Close the program that holds it, or start the organizer again later. If it stays so, look at it, then move it out of the Data folder. The record: $($script:MoveJournalPath)"
                } finally { $held.Dispose() }
                $script:MoveReadAt = [DateTime]::MinValue
                "$(Get-MoveRecordBlock)|$($script:MoveRecordUnread)|$(@(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File).Count)" | Should Be '|False|1'
                foreach ($file in @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File)) { $file.Delete() }
                # Damaged, with a whole record in its .tmp beside it, as a write in place cut off by a power cut leaves
                # it (here one kept for a drive that is not connected, so that it stays to be compared), and a hard link
                # at the record's name. While its .tmp cannot be read, it stays, and moves wait. Once it can, that takes
                # its place whole and is read as always: nothing is set aside, nothing is written through the link (what
                # it leads to stays as it was), and the mend's own temporary name is gone (the .tmp, under a minute old,
                # stays for a later start).
                $gone = @([char[]]'ZYXWVUTSRQPONMLKJIHGFEDBA' | Where-Object { -not [IO.Directory]::Exists("$($_):\") } | Select-Object -First 1 | ForEach-Object { "$($_):\" })
                [void](Write-MoveJournal @{ Source = $original; Target = "$($gone[0])Films\Unread"; Temp = "$($gone[0])Films\.organizer-moving-T4-Unread"; Started = 'then' } 'copying')
                $whole = [IO.File]::ReadAllText($script:MoveJournalPath)
                [IO.File]::Delete($script:MoveJournalPath)
                $outside = Join-Path $mvFolder 'outside.txt'; [IO.File]::WriteAllText($outside, $whole.Substring(0, 40))
                [void](& cmd.exe /c mklink /H ('"' + $script:MoveJournalPath + '"') ('"' + $outside + '"'))
                [IO.File]::WriteAllText("$($script:MoveJournalPath).tmp", $whole)
                $held = New-Object IO.FileStream("$($script:MoveJournalPath).tmp", [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try {
                    Read-InterruptedMove
                    "$($script:MoveRecordUnread)|$(@($script:MoveKeptDrives | Where-Object { $_ }).Count)" | Should Be 'True|0'
                    $script:MoveNote | Should Match '^A record of a move to another drive that was cut off was found damaged in the organizer''s Data folder, and it could not be mended or set aside just now'
                } finally { $held.Dispose() }
                "$([IO.File]::ReadAllText($script:MoveJournalPath))|$(@(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File).Count)" | Should Be "$($whole.Substring(0, 40))|0"
                $from = & $mvLogLength
                $script:MoveReadAt = [DateTime]::MinValue
                Get-MoveRecordBlock | Should Match ([regex]::Escape("its record waits until the drive $($gone[0]) is connected again"))
                "$($script:MoveKeptDrives)|$($script:MoveRecordUnread)|$(@(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File).Count)" | Should Be "$($gone[0])|False|0"
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $whole
                [IO.File]::ReadAllText($outside) | Should Be $whole.Substring(0, 40)
                [IO.File]::Exists("$($script:MoveJournalPath).mend") | Should Be $false
                [IO.File]::ReadAllText($script:LogPath).Substring($from) | Should Match ([regex]::Escape("The record of an interrupted move was damaged (40 characters that are not a whole record), and its temporary file held it whole, as a write cut off leaves it, so that took its place: $($script:MoveJournalPath)"))
            } finally {
                foreach ($file in @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json*' -File)) { $file.Delete() }
                if ([IO.File]::Exists((Join-Path $mvFolder 'outside.txt'))) { [IO.File]::Delete((Join-Path $mvFolder 'outside.txt')) }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveKeptDrives = $mvSaved.Kept; $script:MoveKeptWas = $mvSaved.Was
                $script:MoveRecordUnread = $false; $script:MoveReadAt = [DateTime]::MinValue
            }
        }
        It 'leaves a move to another drive alone while a record waits for a drive that is not connected, and says why on its row' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Kept = $script:MoveKeptDrives }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            try {
                $gone = @([char[]]'ZYXWVUTSRQPONMLKJIHGFEDBA' | Where-Object { -not [IO.Directory]::Exists("$($_):\") } | Select-Object -First 1 | ForEach-Object { "$($_):\" })
                [void](Write-MoveJournal @{ Source = (Join-Path $mvFolder 'Here\Waits'); Target = "$($gone[0])Films\Waits"; Temp = "$($gone[0])Films\.organizer-moving-T3-Waits"; Started = 'then' } 'copying')
                Read-InterruptedMove
                $kept = [IO.File]::ReadAllText($script:MoveJournalPath)
                # One item to move, its destination taken for another drive. This folder is under AppData, which the
                # organizer protects: stand-ins say it is not, as on a scanned drive.
                New-TreeFile (Join-Path $mvFolder 'Here') 'Waits.txt' 2602
                $item = Join-Path $mvFolder 'Here\Waits.txt'; $itemBefore = [IO.File]::ReadAllText($item)
                $destination = Join-Path $mvFolder 'Elsewhere'; [void][IO.Directory]::CreateDirectory($destination)
                function Test-SameVolume { return $false }
                function Get-ProtectionReason { return $null }
                function Resolve-SafeDestination { param([string]$Path) return $Path }
                $top = [pscustomobject]@{ Path = $item; IsDirectory = $false; Name = 'Waits.txt'; MoveSize = ([IO.FileInfo]$item).Length; Kind = 'file'; Class = [pscustomobject]@{ Score = 0 } }
                $script:ApplyJob = @{ Phase = 'moving'; Entries = @(@{ Top = $top; Destination = $destination; Category = 'Other' }); Index = 0; Stamp = 'test'; Copy = $null
                    Reserved = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)); Roots = @(); Pause = $null; Moved = 0; Copied = 0; LeftAlone = 0
                    Csv = (New-Object 'System.Collections.Generic.List[object]') }
                [void](Invoke-ApplyStep)
                $job = $script:ApplyJob
                "$($null -eq $job.Copy) $($job.LeftAlone) $($job.Index)" | Should Be 'True 1 1'
                $job.Csv[0].Result | Should Be "Left alone: a move to another drive that was cut off is not finished, and its record waits until the drive $($gone[0]) is connected again; connect it, or use ""Forget this move"" by its note in Review & move"
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $kept
                [IO.File]::ReadAllText($item) | Should Be $itemBefore
                @(Get-ChildItem -LiteralPath $destination -Force).Count | Should Be 0
            } finally {
                $script:ApplyJob = $null
                if ([IO.File]::Exists($script:MoveJournalPath)) { [IO.File]::Delete($script:MoveJournalPath) }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveKeptDrives = $mvSaved.Kept
            }
        }
        It 'while this organizer holds the folder''s mutex: the owner of a record gets a few seconds to end, and one whose start cannot be read counts as ended at a start and as running while moving' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Wait = $script:MoveOwnerWaitMs; UnderWay = $script:MoveUnderWay }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $staying = $null; $holder = $null
            try {
                [void](Enter-OrganizerInstance (Get-OrganizerInstanceName $mvFolder))
                # One that ends within the wait, as an organizer that was stopping when this one took over: cut off.
                $script:MoveOwnerWaitMs = 20000
                $ending = & $mvSleeper 2
                & $mvRecord $ending.Id ([string]$ending.StartTime.ToUniversalTime().Ticks)
                $script:MoveNote = $null
                Read-InterruptedMove
                $ending.HasExited | Should Be $true
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
                # One that goes on after the wait: left as it is.
                $script:MoveOwnerWaitMs = 500
                $staying = & $mvSleeper 60
                $stayingSince = [string]$staying.StartTime.ToUniversalTime().Ticks
                & $mvRecord $staying.Id $stayingSince
                $said = @(Read-InterruptedMove 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
                $said | Should Match "\(process $($staying.Id)\) is still ending, and its record of a move to another drive is here\. This start waits for it \(up to \d+ seconds\)"
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $true
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
                # Its start cannot be read any more after the wait (its ID given to a process of another account): ended.
                $script:mvStarts = @($stayingSince, 'unreadable')
                function Get-ProcessStartText { param([int]$Id) $first, $rest = $script:mvStarts; $script:mvStarts = @($rest); $first }
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
                & $mvRecord $staying.Id $stayingSince
                # A start that cannot be read (a process of another account, standing in): ended while the mutex is held,
                # running without it.
                function Get-ProcessStartText { param([int]$Id) 'unreadable' }
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Be $mvCutOff
                # Judged so at the start and kept for a drive that is not connected: read again while moving once that
                # drive is back, the verdict stays (that process ID may since be another account's process).
                & $mvRecord $staying.Id $stayingSince
                & { function Get-MoveDrivesNotConnected { param([string]$Source, [string]$Target) $list = New-Object 'System.Collections.Generic.List[string]'; $list.Add('L:\'); return , $list }; Read-InterruptedMove }
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath)) $($script:MoveKeptDrives -join ',')" | Should Be 'False True L:\'
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'False False'
                $script:MoveNote | Should Be $mvCutOff
                # Not another record file, written there once that one was gone, also of that process (its next move, by an
                # organizer without the mutex): read as first seen, so running.
                & $mvRecord $staying.Id $stayingSince
                & { function Get-MoveDrivesNotConnected { param([string]$Source, [string]$Target) $list = New-Object 'System.Collections.Generic.List[string]'; $list.Add('L:\'); return , $list }; Read-InterruptedMove }
                $script:MoveKeptDrives -join ',' | Should Be 'L:\'
                [IO.File]::Delete($script:MoveJournalPath)
                & $mvRecord $staying.Id $stayingSince
                [IO.File]::WriteAllText($script:MoveJournalPath, ([IO.File]::ReadAllText($script:MoveJournalPath) -replace '"Started":"then"', '"Started":"a moment later"'))
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'True True'
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
                [IO.File]::Delete($script:MoveJournalPath); $script:MoveUnderWay = $false
                # So for one that could not be read at the start (a program held it): the first read of it is judged as at
                # a start.
                & $mvRecord $staying.Id $stayingSince
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove } } finally { $holder.Dispose(); $holder = $null }
                $script:MoveRecordUnread | Should Be $true
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $($script:MoveRecordUnread) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'False False False'
                $script:MoveNote | Should Be $mvCutOff
                # And for one there only as its .tmp, which could not be read at the start.
                & $mvRecord $staying.Id $stayingSince
                $temporary = $script:MoveJournalPath + '.tmp'
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove } } finally { $holder.Dispose(); $holder = $null }
                $script:MoveRecordUnread | Should Be $true
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $($script:MoveRecordUnread) $([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'False False False False'
                $script:MoveNote | Should Be $mvCutOff
                # But not a record that another organizer wrote just as that .tmp was to take its place: read as first seen.
                & $mvRecord $staying.Id $stayingSince
                $newer = [IO.File]::ReadAllText($script:MoveJournalPath) -replace '"Started":"then"', '"Started":"a moment later"'
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove } } finally { $holder.Dispose(); $holder = $null }
                $script:MoveRecordUnread | Should Be $true
                $realNew = ${function:Write-NewFile}
                & { function Write-NewFile { param([string]$Path, [string]$Temporary, [byte[]]$Bytes) [IO.File]::WriteAllText($Path, $newer); & $realNew $Path $Temporary $Bytes }; Read-InterruptedMove -NoWait }
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'True True'
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
                foreach ($file in @($script:MoveJournalPath, $temporary)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveUnderWay = $false
                # Read again while moving, running even while the mutex is held: an organizer without the mutex (one run
                # as administrator, say) may have started that move since this one started.
                & $mvRecord $staying.Id $stayingSince
                Read-InterruptedMove -NoWait
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $true
                "$($script:MoveUnderWay)" | Should Be 'True'
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
                [IO.File]::Delete($script:MoveJournalPath); $script:MoveUnderWay = $false
                Exit-OrganizerInstance
                & $mvRecord $staying.Id 'unread'
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $true
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
                # Without the mutex too, the record file this run judged keeps its verdict: one whose process had ended
                # (kept here for a drive), read again once that process ID shows a start that cannot be read; and one whose
                # process ran with a start that could be read, once it cannot (its ID went to another process).
                [IO.File]::Delete($script:MoveJournalPath); $script:MoveUnderWay = $false
                & $mvRecord $staying.Id $stayingSince
                function Get-ProcessStartText { param([int]$Id) $null }
                & { function Get-MoveDrivesNotConnected { param([string]$Source, [string]$Target) $list = New-Object 'System.Collections.Generic.List[string]'; $list.Add('L:\'); return , $list }; Read-InterruptedMove }
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath)) $($script:MoveKeptDrives -join ',')" | Should Be 'False True L:\'
                function Get-ProcessStartText { param([int]$Id) 'unreadable' }
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'False False'
                $script:MoveNote | Should Be $mvCutOff
                & $mvRecord $staying.Id $stayingSince
                function Get-ProcessStartText { param([int]$Id) $stayingSince }
                Read-InterruptedMove
                $script:MoveUnderWay | Should Be $true
                function Get-ProcessStartText { param([int]$Id) 'unreadable' }
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'False False'
                $script:MoveNote | Should Be $mvCutOff
                # But one that could not be read at a start without the mutex is not judged as at a start later: a process
                # whose start cannot be read counts as running there.
                & $mvRecord $staying.Id $stayingSince
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove } } finally { $holder.Dispose(); $holder = $null }
                $script:MoveRecordUnread | Should Be $true
                Read-InterruptedMove -NoWait
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'True True'
                $script:MoveNote | Should Be (& $mvUnderWay $staying.Id)
            } finally {
                if ($holder) { $holder.Dispose() }
                Exit-OrganizerInstance
                if ($staying -and -not $staying.HasExited) { $staying.Kill() }
                foreach ($file in @($script:MoveJournalPath, ($script:MoveJournalPath + '.tmp'))) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveOwnerWaitMs = $mvSaved.Wait; $script:MoveUnderWay = $mvSaved.UnderWay
                $script:MoveRecordUnread = $false; $script:MoveKeptDrives = $null; $script:MoveOwnerSeen = $null
            }
        }
        It 'a stop marks its own record as cut off, so the next start reports it at once while that process lives on; the record of another organizer (another mutex name) stays' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Wait = $script:MoveOwnerWaitMs; UnderWay = $script:MoveUnderWay }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $other = $null; $stopper = $null
            try {
                # An organizer of its own, in a process of its own (so the stop acts on its state only, not on what other tests
                # left in this one): its record, as a move under way writes it; the stop (Quit) leaves it without Pid and
                # ProcessStarted; then its process lives on, as a console it was run in by hand would.
                $part = Join-Path $mvFolder 'Other drive\Films\.organizer-moving-T3-Trip'
                $stopCase = Join-Path $runRoot ('case-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
                [void][IO.Directory]::CreateDirectory($stopCase)
                Copy-OrganizerTree $stopCase
                $stopped = Join-Path $stopCase 'stopped.txt'
                $quote = { param([string]$Text) "'" + $Text.Replace("'", "''") + "'" }
                $stopProbe = @"
. $(& $quote (Join-Path $stopCase 'Organize-Files.ps1')) -TestMode
`$script:PartitionTypeReader = { @() }
`$script:MoveJournalPath = $(& $quote $script:MoveJournalPath)
Write-MoveJournal @{ Source = $(& $quote $mvSource); Target = $(& $quote $mvTarget); Temp = $(& $quote $part); Started = 'then' } 'copying'
`$written = (ConvertFrom-Json ([IO.File]::ReadAllText(`$script:MoveJournalPath))).Pid
`$script:QuitPressed = `$true
Stop-OrganizerWork
[IO.File]::WriteAllText($(& $quote ($stopped + '.part')), "`$written `$PID")
[IO.File]::Move($(& $quote ($stopped + '.part')), $(& $quote $stopped))
Start-Sleep -Seconds 60
"@
                [IO.File]::WriteAllText((Join-Path $stopCase 'stop.ps1'), $stopProbe, (New-Object System.Text.UTF8Encoding($true)))
                # Its output and errors go to files of its own (the marker is written whole, under another name first).
                $stopper = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $stopCase 'stop.ps1')) -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $stopCase 'stdout.txt') -RedirectStandardError (Join-Path $stopCase 'stderr.txt')
                for ($i = 0; $i -lt 600 -and -not [IO.File]::Exists($stopped) -and -not $stopper.HasExited; $i++) { Start-Sleep -Milliseconds 100 }
                [IO.File]::Exists($stopped) | Should Be $true
                # The record named that process while the move was under way.
                [IO.File]::ReadAllText($stopped) | Should Be "$($stopper.Id) $($stopper.Id)"
                $record = ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))
                (@($record.PSObject.Properties | ForEach-Object Name) -join ',') | Should Be 'Stage,Source,Target,Temp,TempId,Started'
                "$($record.Stage)|$($record.Source)|$($record.Target)|$($record.Temp)|$($record.Started)" | Should Be "copying|$mvSource|$mvTarget|$part|then"
                # The next start, in a process of its own that holds the folder's mutex, while the process that wrote the
                # record lives on: cut off, at once.
                $probe = @"
`$script:MoveJournalPath = '$($script:MoveJournalPath.Replace("'", "''"))'
[void](Enter-OrganizerInstance (Get-OrganizerInstanceName '$($mvFolder.Replace("'", "''"))'))
`$script:MoveOwnerWaitMs = 20000
`$watch = [Diagnostics.Stopwatch]::StartNew()
Read-InterruptedMove
'MS=' + `$watch.ElapsedMilliseconds
'LEFT=' + [IO.File]::Exists(`$script:MoveJournalPath)
'UNDERWAY=' + `$script:MoveUnderWay
'NOTE=' + `$script:MoveNote
"@
                $next = Invoke-SettingsCase $null $probe
                $next.ExitCode | Should Be 0
                $next.Output | Should Match 'MS=\d+\r?\n'
                [int]([regex]::Match($next.Output, 'MS=(\d+)').Groups[1].Value) | Should BeLessThan 5000
                $next.Output | Should Match 'LEFT=False'
                $next.Output | Should Match 'UNDERWAY=False'
                $next.Output.Contains("NOTE=$mvCutOff") | Should Be $true
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $stopper.HasExited | Should Be $false
                [void](Enter-OrganizerInstance (Get-OrganizerInstanceName $mvFolder))
                # The record of another organizer that runs from this folder under another mutex name (through a link, when
                # the real path cannot be read): the stop leaves it as it is, and a start keeps it, the paths in the log.
                $other = & $mvSleeper 60
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                $written = [IO.File]::ReadAllText($script:MoveJournalPath)
                Set-MoveJournalCutOff
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $written
                $script:MoveOwnerWaitMs = 300
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $written
                $script:MoveNote | Should Be (& $mvUnderWay $other.Id)
                $script:MoveUnderWay | Should Be $true
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("so its record was left as it is: $($script:MoveJournalPath). The original: $mvSource. Where it goes: $mvTarget. What is copied so far: $(Join-Path $mvFolder 'Other drive\Films\.organizer-moving-T3-Trip')"))
            } finally {
                Exit-OrganizerInstance
                if ($other -and -not $other.HasExited) { $other.Kill() }
                if ($stopper -and -not $stopper.HasExited) { $stopper.Kill(); [void]$stopper.WaitForExit(10000) }
                if ([IO.File]::Exists((Join-Path $mvFolder 'moving.json'))) { [IO.File]::Delete((Join-Path $mvFolder 'moving.json')) }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveOwnerWaitMs = $mvSaved.Wait; $script:MoveUnderWay = $mvSaved.UnderWay
            }
        }
        It 'writes the record whole, never in place, so a process killed meanwhile leaves it as it was; a .tmp left so is removed at a later start with the record read, or with none once a minute old, unless another organizer''s move is under way or the record cannot be read' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; UnderWay = $script:MoveUnderWay; Ways = $script:MoveJournalWaysLogged }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $script:MoveJournalWaysLogged = @{}
            $temporary = $script:MoveJournalPath + '.tmp'
            $reader = $null; $other = $null; $holder = $null
            # A reader that had the record open before a rewrite (sharing it, so the rewrite may go on): what it reads then.
            $openRecord = { New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)) }
            $readOpen = { param($Stream) $Stream.Position = 0; $text = New-Object IO.StreamReader($Stream, (New-Object Text.UTF8Encoding($false)), $false, 1024, $true); try { $text.ReadToEnd() } finally { $text.Dispose() } }
            $copy = @{ Source = $mvSource; Target = $mvTarget; Temp = (Join-Path $mvFolder 'Other drive\Films\.organizer-moving-T3-Trip'); Started = 'then' }
            try {
                Write-MoveJournal $copy 'copying'
                $copying = [IO.File]::ReadAllText($script:MoveJournalPath)
                (ConvertFrom-Json $copying).Stage | Should Be 'copying'
                [IO.File]::Exists($temporary) | Should Be $false
                # Each rewrite takes the record's place whole: up to that moment the record that was there is all there,
                # unchanged (a write in place would have emptied it first, and the reader would see the new text).
                $reader = & $openRecord
                Write-MoveJournal $copy 'placed'
                & $readOpen $reader | Should Be $copying
                $placed = [IO.File]::ReadAllText($script:MoveJournalPath)
                (ConvertFrom-Json $placed).Stage | Should Be 'placed'
                [IO.File]::Exists($temporary) | Should Be $false
                $reader.Dispose(); $reader = & $openRecord
                Set-MoveJournalCutOff
                & $readOpen $reader | Should Be $placed
                (@((ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).PSObject.Properties | ForEach-Object Name) -join ',') | Should Be 'Stage,Source,Target,Temp,TempId,Started'
                [IO.File]::Exists($temporary) | Should Be $false
                $reader.Dispose(); $reader = $null
                # A drive that does not take the rename that replaces a record being read (a FAT, exFAT or network drive; a
                # stand-in here): the plain rename does it, and the log says so once per run, with Windows' error.
                $logFrom = & $mvLogLength
                & {
                    function Write-ReplacingFile { param([string]$Path, [string]$Temporary, [byte[]]$Bytes) [IO.File]::WriteAllBytes($Path, $Bytes); 'movefileex:87' }
                    [void](Write-MoveJournal $copy 'copying'); [void](Write-MoveJournal $copy 'placed')
                }
                (ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).Stage | Should Be 'placed'
                $plain = [regex]::Escape("The record of a move to another drive was written with a plain rename (MoveFileEx), as this drive does not take the rename that replaces a record being read (Windows error 87). This is logged once per run: $($script:MoveJournalPath)")
                $said = if ([IO.File]::Exists($script:LogPath)) { [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) } else { '' }
                [regex]::Matches($said, $plain).Count | Should Be 1
                # Whatever has the .tmp name before is removed by that name, never written through, and the record still
                # takes its place whole: a hard link to a file of its own, or a junction to a folder. What they lead to stays.
                $script:MoveJournalWaysLogged = @{}
                $logFrom = & $mvLogLength
                $outside = Join-Path $mvFolder 'outside.txt'; [IO.File]::WriteAllText($outside, 'outside')
                [void](& cmd.exe /c mklink /H ('"' + $temporary + '"') ('"' + $outside + '"'))
                [IO.File]::Exists($temporary) | Should Be $true
                [void](Write-MoveJournal $copy 'copying')
                (ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).Stage | Should Be 'copying'
                [IO.File]::ReadAllText($outside) | Should Be 'outside'
                [IO.File]::Exists($temporary) | Should Be $false
                $outsideFolder = Join-Path $mvFolder 'outside'; New-TreeFile $outsideFolder 'kept.txt' 2604
                [void](& cmd.exe /c mklink /J ('"' + $temporary + '"') ('"' + $outsideFolder + '"'))
                [IO.Directory]::Exists($temporary) | Should Be $true
                [void](Write-MoveJournal $copy 'placed')
                (ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).Stage | Should Be 'placed'
                "$([IO.Directory]::Exists($temporary)) $([IO.File]::Exists($temporary))" | Should Be 'False False'
                @(Get-ChildItem -LiteralPath $outsideFolder -Force | ForEach-Object Name) -join ',' | Should Be 'kept.txt'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Not Match 'was written in place'
                # A program that holds the record open without letting it be replaced (no delete sharing, as some backup,
                # antivirus or sync tools do): after a few tries the record is written in place, as before; no .tmp is left.
                # The log says so once per run, with why.
                $logFrom = & $mvLogLength
                $reader = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                Write-MoveJournal $copy 'placed'
                $reader.Dispose(); $reader = $null
                $record = ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))
                "$($record.Stage) $($record.Pid)" | Should Be "placed $PID"
                [IO.File]::Exists($temporary) | Should Be $false
                $inPlace = [regex]::Escape("The record of a move to another drive was written in place, not whole, as it could not take the record's place after 5 tries (") + '.+' + [regex]::Escape("). This is logged once per run: $($script:MoveJournalPath)")
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match $inPlace
                # A .tmp left before, held so by such a program (one that lets others write it, too), with another record
                # in it: the record is not written in place either, as a power cut on that write would leave an older
                # record whole beside a damaged one, which a start takes for the newest (Read-InterruptedMove). The write
                # fails (a move stops with it, Step-CopyFiles); the record and the .tmp stay as they were.
                [IO.File]::WriteAllText($temporary, 'left')
                $before = [IO.File]::ReadAllText($script:MoveJournalPath)
                $reader = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try { $written = Write-MoveJournal $copy 'placing' } finally { $reader.Dispose(); $reader = $null }
                $written | Should Be $false
                "$([IO.File]::ReadAllText($script:MoveJournalPath) -eq $before) $([IO.File]::ReadAllText($temporary))" | Should Be 'True left'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape('The record of the move under way could not be written: the record could not take its place after 5 tries (') + '.+' + [regex]::Escape("), and its temporary file, which a program holds, holds another record or cannot be read, so the record is not written in place either (a start could take that file for the newest record): $temporary"))
                [IO.File]::Delete($temporary)
                # Without one, a stop's mark is written in place as before while the record is held, and the .tmp that the
                # tries left (this very record) goes.
                $reader = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try { Set-MoveJournalCutOff } finally { $reader.Dispose(); $reader = $null }
                (@((ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath))).PSObject.Properties | ForEach-Object Name) -join ',') | Should Be 'Stage,Source,Target,Temp,TempId,Started'
                [IO.File]::Exists($temporary) | Should Be $false
                [regex]::Matches([IO.File]::ReadAllText($script:LogPath).Substring($logFrom), 'was written in place, not whole').Count | Should Be 1
                # The record of a move that has ended is removed also when such a program lets go of it only after a moment
                # (here at the second wait); when it keeps it, the log says so.
                $cutOff = [IO.File]::ReadAllText($script:MoveJournalPath)
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $script:mvSleeps = 0
                & {
                    function Start-Sleep { param([int]$Milliseconds) $script:mvSleeps++; if ($script:mvSleeps -eq 2) { $holder.Dispose() } }
                    Write-MoveJournal $null
                }
                $holder.Dispose(); $holder = $null
                $script:mvSleeps | Should Be 2
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                [IO.File]::WriteAllText($script:MoveJournalPath, $cutOff)
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $logFrom = & $mvLogLength
                & { function Start-Sleep { param([int]$Milliseconds) }; Write-MoveJournal $null }
                $holder.Dispose(); $holder = $null
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $cutOff
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match 'The record of the move under way could not be removed: '
                # A start reads such a record and removes it with the same tries (here the program lets go at the second
                # wait); when the program keeps it, the log says the record was read but could not be removed, and the
                # note is made all the same.
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $script:mvSleeps = 0; $script:MoveNote = $null
                & {
                    function Start-Sleep { param([int]$Milliseconds) $script:mvSleeps++; if ($script:mvSleeps -eq 2) { $holder.Dispose() } }
                    Read-InterruptedMove
                }
                $holder.Dispose(); $holder = $null
                $script:mvSleeps | Should Be 2
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Match '^A move to another drive was cut off after its copy was complete and checked'
                [IO.File]::WriteAllText($script:MoveJournalPath, $cutOff)
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $script:MoveNote = $null
                $logFrom = & $mvLogLength
                & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove }
                $holder.Dispose(); $holder = $null
                $script:MoveNote | Should Match '^A move to another drive was cut off after its copy was complete and checked'
                $said = [IO.File]::ReadAllText($script:LogPath).Substring($logFrom)
                $said | Should Match ([regex]::Escape('The record of an interrupted move was read, but could not be removed (') + '.+' + [regex]::Escape("), so the next start reads it again: $($script:MoveJournalPath)"))
                $said | Should Not Match 'could not be read'
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $cutOff
                # A .tmp left half written by an organizer stopped while it wrote the record: the next start reads the
                # record as it was and removes the .tmp with it, however young, and says so in the log. With no record, one
                # a minute old or more goes too.
                $leave = { [IO.File]::WriteAllText($temporary, '{"Stage":"cop'); [IO.File]::SetLastWriteTimeUtc($temporary, [DateTime]::UtcNow.AddMinutes(-2)) }
                [IO.File]::WriteAllText($temporary, '{"Stage":"cop')
                $script:MoveNote = $null
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                [IO.File]::Exists($temporary) | Should Be $false
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $script:MoveNote | Should Match '^A move to another drive was cut off after its copy was complete and checked'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("The temporary file of a record of a move to another drive, left by a write that was cut off, was removed, as that move's record has been read: $temporary"))
                & $leave
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                [IO.File]::Exists($temporary) | Should Be $false
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("A record of a move left half written by an organizer that was stopped while it wrote it was removed: $temporary"))
                # One that a program holds without delete sharing stays, and the log says it could not be removed, not that it
                # was; one held with delete sharing goes as that program lets go of it.
                & $leave
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                $holder.Dispose(); $holder = $null
                [IO.File]::Exists($temporary) | Should Be $true
                $said = [IO.File]::ReadAllText($script:LogPath).Substring($logFrom)
                $said | Should Match ([regex]::Escape('A record of a move left half written could not be removed (') + '.+' + [regex]::Escape("): $temporary"))
                $said | Should Not Match 'was removed'
                & $leave
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                Read-InterruptedMove
                $holder.Dispose(); $holder = $null
                [IO.File]::Exists($temporary) | Should Be $false
                # The start opens such a .tmp without delete sharing: a rename of it just then by another organizer (with
                # MoveFileEx, once its own handle is closed) gets a sharing error and tries again, rather than going ahead
                # and its record going as the start's handle closes. Opened here as the start opens it.
                $text = (Get-Command Remove-MoveJournalTemporary).ScriptBlock.ToString()
                $text -match 'New-Object IO\.FileStream\(\$temporary, \[IO\.FileMode\]::Open, \[IO\.FileAccess\]::Read, \(?(?<share>\[IO\.FileShare\]::\w+(?: -bor \[IO\.FileShare\]::\w+)*)\)?, 1, \[IO\.FileOptions\]::DeleteOnClose\)' | Should Be $true
                $share = [IO.FileShare]((($Matches.share -replace '\[IO\.FileShare\]::', '') -split ' -bor ') -join ',')
                & $leave
                $opened = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share, 1, [IO.FileOptions]::DeleteOnClose)
                try { [IO.File]::Move($temporary, "$temporary.renamed"); $renamed = 'renamed' } catch { $renamed = (Get-InnerException $_.Exception).GetType().Name } finally { $opened.Dispose() }
                $renamed | Should Be 'IOException'
                "$([IO.File]::Exists($temporary)) $([IO.File]::Exists("$temporary.renamed"))" | Should Be 'False False'
                # A link at the .tmp name is never the organizer's: the start removes it by its name, the link itself,
                # however young, and never opens it; what it leads to stays as it was.
                [void](& cmd.exe /c mklink /J ('"' + $temporary + '"') ('"' + $outsideFolder + '"'))
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                [IO.Directory]::Exists($temporary) | Should Be $false
                @(Get-ChildItem -LiteralPath $outsideFolder -Force | ForEach-Object Name) -join ',' | Should Be 'kept.txt'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("A link at the name of the record's temporary file was removed (only the link): $temporary"))
                # A younger one stays for a later start: another organizer from this folder may be writing its record just now.
                [IO.File]::WriteAllText($temporary, '{"Stage":"cop')
                Read-InterruptedMove
                [IO.File]::Exists($temporary) | Should Be $true
                # Nor is it removed, however old, beside a damaged record: the .tmp may be the newer of the two. The damaged
                # record is set aside, kept (Read-InterruptedMove).
                [IO.File]::WriteAllText($script:MoveJournalPath, '{"Stage":')
                & $leave
                Read-InterruptedMove
                [IO.File]::Exists($script:MoveJournalPath) | Should Be $false
                $aside = @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File)
                @($aside | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join ',' | Should Be '{"Stage":'
                foreach ($file in $aside) { $file.Delete() }
                [IO.File]::Exists($temporary) | Should Be $true
                # While another organizer's move is under way, its .tmp stays, however old: that organizer may be writing it.
                $other = & $mvSleeper 60
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                & $leave
                Read-InterruptedMove
                $script:MoveUnderWay | Should Be $true
                [IO.File]::Exists($temporary) | Should Be $true
            } finally {
                if ($reader) { $reader.Dispose() }
                if ($holder) { $holder.Dispose() }
                if ($other -and -not $other.HasExited) { $other.Kill() }
                foreach ($file in @($script:MoveJournalPath, $temporary, "$temporary.renamed")) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                foreach ($file in @(Get-ChildItem -LiteralPath $mvFolder -Filter 'moving.json.damaged-*' -File)) { $file.Delete() }
                # A junction left at the .tmp name by a check that failed: the link itself (RemoveDirectory, not recursive).
                if ([IO.Directory]::Exists($temporary)) { [IO.Directory]::Delete($temporary) }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveUnderWay = $mvSaved.UnderWay; $script:MoveJournalWaysLogged = $mvSaved.Ways
            }
        }
        It 'takes a whole .tmp in the place of a record that is not there, as a rename cut off on some drives leaves it; a .tmp of a move that ended goes with its record' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; UnderWay = $script:MoveUnderWay }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $temporary = $script:MoveJournalPath + '.tmp'; $mend = $script:MoveJournalPath + '.mend'
            $holder = $null; $other = $null
            try {
                # The record of a move cut off before anything was copied, whole only in its .tmp, however young (a power
                # cut as a plain rename removed the record, on a FAT, exFAT or network drive): it takes the record's place
                # through a name of its own, and is read as always. Nothing of it is left.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $script:MoveNote = $null; $script:MoveUnderWay = $false
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                $script:MoveNote | Should Be $mvCutOff
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary)) $([IO.File]::Exists($mend))" | Should Be 'False False False'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("There was no record of a move to another drive, but its temporary file held one whole, as a write cut off on some drives leaves it, so that took the record's place: $($script:MoveJournalPath)"))
                # The record of another organizer's move under way, whole in its .tmp as that organizer writes it: taken so,
                # it names that organizer, and is left for it.
                $other = & $mvSleeper 60
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $script:MoveNote = $null
                Read-InterruptedMove
                $script:MoveUnderWay | Should Be $true
                $script:MoveNote | Should Be (& $mvUnderWay $other.Id)
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'True False'
                $other.Kill(); $other.WaitForExit(); [IO.File]::Delete($script:MoveJournalPath); $script:MoveUnderWay = $false; $script:MoveNote = $null
                # A whole one that cannot take the record's place just now (a stand-in fails), or cannot be read (a program
                # holds it without sharing), stays, however old, and the log says why. Like a record that cannot be read, it
                # holds back every move to another drive, with a note, as a new move's record would be written at its name;
                # it is tried again at most every ten seconds.
                $unread = 'a move to another drive that was cut off is not finished, and its record could not be read just now (the log says why); close the program that holds it, or try again later'
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                [IO.File]::SetLastWriteTimeUtc($temporary, [DateTime]::UtcNow.AddMinutes(-5))
                $whole = [IO.File]::ReadAllText($temporary)
                $logFrom = & $mvLogLength
                & { function Write-NewFile { param([string]$Path, [string]$Temporary, [byte[]]$Bytes) [IO.File]::WriteAllBytes($Temporary, $Bytes); throw 'no room' }; Read-InterruptedMove }
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary)) $([IO.File]::Exists($mend)) $($script:MoveRecordUnread)" | Should Be 'False True False True'
                $script:MoveNote | Should Be "A record of a move to another drive that was cut off is in the organizer's Data folder only in its temporary file, and it could not take the record's place just now (the log says why), so no move to another drive starts until it can: a new move's record would be written in its place. Close the program that holds it, or start the organizer again later. The file: $temporary"
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("There is no record of a move to another drive, and its temporary file holds one whole, but that could not take the record's place (no room), so it stays and moves to another drive wait for it: $temporary"))
                Get-MoveRecordBlock | Should Be $unread
                ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match ([regex]::Escape('(or only a temporary file of it), and it could not be read, mended or set aside just now.'))
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                & { function Write-NewFile { param([string]$Path, [string]$Temporary, [byte[]]$Bytes) [IO.File]::WriteAllBytes($Temporary, $Bytes); throw 'no room' }; Get-MoveRecordBlock } | Should Be $unread
                [IO.File]::ReadAllText($temporary) | Should Be $whole
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                $logFrom = & $mvLogLength
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                try {
                    Get-MoveRecordBlock | Should Be $unread
                    "$([IO.File]::Exists($script:MoveJournalPath)) $($script:MoveRecordUnread)" | Should Be 'False True'
                    $script:MoveNote | Should Be "The organizer's Data folder holds the temporary file of a record of a move to another drive, with no record beside it, and it could not be read just now (the log says why). It may hold the record of a move that was cut off, so no move to another drive starts until it can be read: a new move's record would be written in its place. Close the program that holds it, or start the organizer again later. The file: $temporary"
                } finally { $holder.Dispose(); $holder = $null }
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape('There is no record of a move to another drive, and its temporary file, which may hold one whole, could not be read (') + '.+' + [regex]::Escape("), so it stays and moves to another drive wait for it: $temporary"))
                # Let go, ten seconds on it takes the record's place and is read: the hold goes, the note says what is
                # where, and nothing of it is left.
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                "$(Get-MoveRecordBlock)|$($script:MoveRecordUnread)" | Should Be '|False'
                $script:MoveNote | Should Be $mvCutOff
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'False False'
                # One that cannot be read, then removed outside the organizer with nothing left: the hold and its note go at
                # once, without waiting ten seconds, and the log says so.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { Read-InterruptedMove } finally { $holder.Dispose(); $holder = $null }
                $script:MoveRecordUnread | Should Be $true
                [IO.File]::Delete($temporary)
                $logFrom = & $mvLogLength
                "$(Get-MoveRecordBlock)|$($script:MoveRecordUnread)|$($null -eq $script:MoveNote)" | Should Be '|False|True'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape('The record of a move to another drive that could not be read before is no longer in Data, nor a temporary file of it: it was moved or removed outside the organizer, so what it said is not known. Moves to another drive go on.'))
                # A whole record, and beside it a whole .tmp of the same move a stage on, however young (the window closed
                # while that write was flushed): the record is read, and the .tmp goes with it, so a later start does not
                # report the move a second time.
                & $mvRecord $null ''
                [IO.File]::WriteAllText($temporary, ([IO.File]::ReadAllText($script:MoveJournalPath) -replace '"Stage":"copying"', '"Stage":"placing"'))
                [IO.File]::ReadAllText($temporary) | Should Match '"Stage":"placing"'
                $script:MoveNote = $null
                $logFrom = & $mvLogLength
                Read-InterruptedMove
                $script:MoveNote | Should Be $mvCutOff
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'False False'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("The temporary file of a record of a move to another drive, left by a write that was cut off, was removed, as that move's record has been read: $temporary"))
                $script:MoveNote = $null
                Read-InterruptedMove
                $null -eq $script:MoveNote | Should Be $true
                # Another organizer from this folder writes its own record just as the .tmp is to take the missing record's
                # place (on FAT, exFAT or a network drive the plain rename leaves a moment between; a stand-in writes it
                # here): that newer record stays and is read instead, and the .tmp is not put in its place.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $elsewhere = Join-Path $mvFolder ('Elsewhere-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
                $newer = ConvertTo-Json -InputObject ([pscustomobject]@{ Stage = 'copying'; Source = $elsewhere; Target = (Join-Path $mvFolder 'Other drive\Elsewhere'); Temp = (Join-Path $mvFolder 'Other drive\.organizer-moving-T5-Elsewhere'); Started = 'now' }) -Compress
                $realNew = ${function:Write-NewFile}
                $script:MoveNote = $null
                $logFrom = & $mvLogLength
                & { function Write-NewFile { param([string]$Path, [string]$Temporary, [byte[]]$Bytes) [IO.File]::WriteAllText($Path, $newer); & $realNew $Path $Temporary $Bytes }; Read-InterruptedMove }
                $script:MoveNote | Should Be "A move to another drive was cut off, and nothing it copied is where it would be. The original is no longer where it was (the organizer did not touch it); it was: $elsewhere"
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary)) $([IO.File]::Exists($mend))" | Should Be 'False False False'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("There was no record of a move to another drive, and its temporary file held one whole, but a record was written meanwhile (another organizer from this folder), so that one is read and the temporary file was not put in its place. The temporary file said: stage copying; the original, then where it goes: $mvSource | $mvTarget; what was copied: $(Join-Path $mvFolder 'Other drive\Films\.organizer-moving-T3-Trip'). The record: $($script:MoveJournalPath)"))
                # Held only for a moment, as another organizer holds its .tmp while it writes it: tried a few times, and
                # taken once it can be read.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                $script:mvSleeps = 0; $script:MoveNote = $null
                & { function Start-Sleep { param([int]$Milliseconds) $script:mvSleeps++; if ($script:mvSleeps -eq 2) { $holder.Dispose() } }; Read-InterruptedMove }
                $holder.Dispose(); $holder = $null
                "$($script:mvSleeps) $($script:MoveRecordUnread) $([IO.File]::Exists($temporary))" | Should Be '2 False False'
                $script:MoveNote | Should Be $mvCutOff
                # Renamed into the record's place meanwhile, as that organizer's write ends: that record is read.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                $script:mvSleeps = 0; $script:MoveNote = $null
                & { function Start-Sleep { param([int]$Milliseconds) $script:mvSleeps++; if ($script:mvSleeps -eq 1) { $holder.Dispose(); [IO.File]::Move($temporary, $script:MoveJournalPath) } }; Read-InterruptedMove }
                $holder.Dispose(); $holder = $null
                "$($script:mvSleeps) $($script:MoveRecordUnread) $([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be '1 False False False'
                $script:MoveNote | Should Be $mvCutOff
                # Held all along, and a record written meanwhile: that record is read, without more tries.
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                $script:mvSleeps = 0; $script:MoveNote = $null
                try {
                    & { function Start-Sleep { param([int]$Milliseconds) $script:mvSleeps++; if ($script:mvSleeps -eq 1) { & $mvRecord $null '' } }; Read-InterruptedMove }
                    "$($script:mvSleeps) $($script:MoveRecordUnread) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be '1 False False'
                    $script:MoveNote | Should Be $mvCutOff
                } finally { $holder.Dispose(); $holder = $null }
                [IO.File]::Delete($temporary)
                # A move that ends takes a .tmp left beside its record with it (one that a write in place could not remove):
                # a later start would take it for that move, cut off.
                $copy = @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' }
                Write-MoveJournal $copy 'copying' | Should Be $true
                [IO.File]::Copy($script:MoveJournalPath, $temporary)
                Write-MoveJournal $null | Should Be $true
                "$([IO.File]::Exists($script:MoveJournalPath)) $([IO.File]::Exists($temporary))" | Should Be 'False False'
                # A file index of all zeros (some network drives and NAS servers give every file that one) tells nothing: an
                # item with it is not taken for the copy. Another index is, as before (stand-ins give both).
                & { function Get-PhysicalId { param([string]$Path) [pscustomobject]@{ Id = '1A2B3C4D:0000000000000000'; Real = $Path } }; Test-ItemId $mvSource '1A2B3C4D:0000000000000000' } | Should Be $false
                & { function Get-PhysicalId { param([string]$Path) [pscustomobject]@{ Id = '1A2B3C4D:00000000000000A1'; Real = $Path } }; Test-ItemId $mvSource '1A2B3C4D:00000000000000A1' } | Should Be $true
            } finally {
                if ($holder) { $holder.Dispose() }
                if ($other -and -not $other.HasExited) { $other.Kill() }
                foreach ($file in @($script:MoveJournalPath, $temporary, $mend)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveUnderWay = $mvSaved.UnderWay
                $script:MoveRecordUnread = $false; $script:MoveReadAt = [DateTime]::MinValue
            }
        }
        It 'writes the record in place only when its .tmp holds this very record, byte for byte, and the record''s file has no other name' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Ways = $script:MoveJournalWaysLogged }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $script:MoveJournalWaysLogged = @{}
            $temporary = $script:MoveJournalPath + '.tmp'; $other = Join-Path $mvFolder 'other name.json'
            $holder = $null
            $copy = @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' }
            try {
                Write-MoveJournal $copy 'placed' | Should Be $true
                $placed = [IO.File]::ReadAllBytes($script:MoveJournalPath)
                Write-MoveJournal $copy 'copying' | Should Be $true
                $copying = [IO.File]::ReadAllText($script:MoveJournalPath)
                # A .tmp left, held by a program (no delete sharing), whose bytes differ from the new record's only where
                # their Base64 differs in the case of one letter: another record, so nothing is written in place.
                $text = [Convert]::ToBase64String($placed)
                $at = 0; while (-not [char]::IsLetter($text[$at])) { $at++ }
                $flipped = $text.Substring(0, $at) + $(if ([char]::IsUpper($text[$at])) { [char]::ToLowerInvariant($text[$at]) } else { [char]::ToUpperInvariant($text[$at]) }) + $text.Substring($at + 1)
                [IO.File]::WriteAllBytes($temporary, [Convert]::FromBase64String($flipped))
                $holder = New-Object IO.FileStream($temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try { $written = Write-MoveJournal $copy 'placed' } finally { $holder.Dispose(); $holder = $null }
                $written | Should Be $false
                [IO.File]::ReadAllText($script:MoveJournalPath) | Should Be $copying
                [IO.File]::Delete($temporary)
                # The record's file with another name (a hard link), and held so that it cannot be replaced: after the tries
                # it is not written in place either, as that would change the file under its other name too.
                [void](& cmd.exe /c mklink /H ('"' + $other + '"') ('"' + $script:MoveJournalPath + '"'))
                [OrganizerPhysical]::Links($script:MoveJournalPath) | Should Be 2
                $logFrom = & $mvLogLength
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try { $written = Write-MoveJournal $copy 'placed' } finally { $holder.Dispose(); $holder = $null }
                $written | Should Be $false
                "$([IO.File]::ReadAllText($script:MoveJournalPath) -eq $copying) $([IO.File]::ReadAllText($other) -eq $copying)" | Should Be 'True True'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape('The record of the move under way could not be written: the record could not take its place after 5 tries (') + '.+' + [regex]::Escape("), and its file has 2 names (hard links), so it is not written in place either: that would change the file under each of them: $($script:MoveJournalPath)"))
                # With one name, as before: written in place while held.
                [IO.File]::Delete($other)
                [OrganizerPhysical]::Links($script:MoveJournalPath) | Should Be 1
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try { $written = Write-MoveJournal $copy 'placed' } finally { $holder.Dispose(); $holder = $null }
                $written | Should Be $true
                [IO.File]::ReadAllBytes($script:MoveJournalPath) -join ',' | Should Be ($placed -join ',')
            } finally {
                if ($holder) { $holder.Dispose() }
                foreach ($file in @($script:MoveJournalPath, $temporary, $other)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveJournalWaysLogged = $mvSaved.Ways
            }
        }
        It 'holds back moves to another drive while another organizer''s move is under way, reading its record again at most every ten seconds and never waiting for that organizer' {
            $mvSaved = @{ Path = $script:MoveJournalPath; Note = $script:MoveNote; Scan = $script:MoveNoteScanId; Wait = $script:MoveOwnerWaitMs; UnderWay = $script:MoveUnderWay }
            $script:MoveJournalPath = Join-Path $mvFolder 'moving.json'
            $other = $null; $holder = $null; $temporary = $script:MoveJournalPath + '.tmp'
            $hold = 'a move to another drive is under way in another window of the organizer from this folder, and its record is in Data; wait until it has finished there'
            # A record of a move cut off that cannot be read just now (held without sharing): what the next move to another
            # drive is told, then, once it is gone, what the move after that is told; and whether the hold and its note went.
            $holdsUnread = {
                & $mvRecord $null ''
                $held = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { $first = & { function Start-Sleep { param([int]$Milliseconds) }; Get-MoveRecordBlock } } finally { $held.Dispose() }
                [IO.File]::Delete($script:MoveJournalPath)
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                $after = Get-MoveRecordBlock
                "$first|$after|$($script:MoveRecordUnread)|$($null -eq $script:MoveNote)"
            }
            $heldThenGone = '^a move to another drive that was cut off is not finished, and its record could not be read just now .*\|\|False\|True$'
            try {
                [void](Enter-OrganizerInstance (Get-OrganizerInstanceName $mvFolder))
                $script:MoveOwnerWaitMs = 500
                $other = & $mvSleeper 60
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                $script:MoveNote = $null
                [void](Read-InterruptedMove 6>&1)
                $script:MoveUnderWay | Should Be $true
                Get-MoveRecordBlock | Should Be $hold
                ((Get-OrganizerRemovalOffer $true).Reasons -join ' ') | Should Match ([regex]::Escape('A move to another drive is under way in another window of the organizer from this folder, and Data holds its record. Wait until it has finished there.'))
                # Within ten seconds of the last look, not read again: the log gains nothing.
                $logFrom = & $mvLogLength
                Get-MoveRecordBlock | Should Be $hold
                & $mvLogLength | Should Be $logFrom
                # Ten seconds on, read again without the wait a start gives that organizer to end (here 30 s).
                $script:MoveOwnerWaitMs = 30000
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                $logFrom = & $mvLogLength
                $clock = [Diagnostics.Stopwatch]::StartNew()
                $said = @(Get-MoveRecordBlock 6>&1 | ForEach-Object { [string]$_ })
                $clock.ElapsedMilliseconds | Should BeLessThan 5000
                $said[-1] | Should Be $hold
                ($said -join "`n") | Should Not Match 'This start waits for it'
                # Each such look logs the move under way once more; the looks between them add nothing (above).
                [regex]::Matches([IO.File]::ReadAllText($script:LogPath).Substring($logFrom), 'WARNING: A move to another drive is under way').Count | Should Be 1
                # That organizer has ended: at the next look its record is read as cut off, and moves go on.
                $other.Kill(); $other.WaitForExit()
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                "$(Get-MoveRecordBlock)" | Should Be ''
                "$($script:MoveUnderWay) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'False False'
                $script:MoveNote | Should Be $mvCutOff
                # Its record removed by that organizer as its move ended: the hold ends, and its note goes with it.
                $other = & $mvSleeper 60
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                $script:MoveOwnerWaitMs = 500
                [void](Read-InterruptedMove 6>&1)
                $script:MoveUnderWay | Should Be $true
                [IO.File]::Delete($script:MoveJournalPath)
                $script:MoveReadAt = [DateTime]::UtcNow.AddSeconds(-11)
                $logFrom = & $mvLogLength
                "$(Get-MoveRecordBlock)" | Should Be ''
                "$($script:MoveUnderWay) $($null -eq $script:MoveNote)" | Should Be 'False True'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Match ([regex]::Escape("The record of the move to another drive under way in another organizer from this folder is no longer in Data: that item's move has ended there, so moves to another drive go on here."))
                # Nothing held, and that organizer starts its next move meanwhile: its record is read before this one's next
                # move to another drive, which holds back too rather than writing its own record over it. The note goes with
                # the results of now. This organizer's own record (one the end of a move could not remove) holds nothing
                # back: the next move writes over it.
                $script:MoveNote = $null; $script:MoveNoteScanId = 'an earlier scan'
                & $mvRecord $PID (Get-ProcessStartText $PID)
                "$(Get-MoveRecordBlock)|$([IO.File]::Exists($script:MoveJournalPath))|$($null -eq $script:MoveNote)" | Should Be '|True|True'
                & $mvRecord $other.Id ([string]$other.StartTime.ToUniversalTime().Ticks)
                # So does a move that passed its look before that record was written (its files were being listed, say):
                # it looks again just before it first writes its own record, and copies nothing; stopped so, it leaves that
                # record as it is, as it wrote none.
                $late = @{ Made = $false; Placed = $false; Stage = 'copy'; Temp = (Join-Path $mvFolder 'never-made'); IsDirectory = $false }
                { Step-CopyFiles $late $null 0 } | Should Throw $hold
                Stop-CopyMove $late $hold
                "$($late.Outcome) $($late.Made) $([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'failed False True'
                Get-MoveRecordBlock | Should Be $hold
                $script:MoveUnderWay | Should Be $true
                $script:MoveNote | Should Be (& $mvUnderWay $other.Id)
                "$($script:MoveNoteScanId)" | Should Be "$($script:ScanId)"
                # A record that names another organizer is not taken for this one's own when the end of a move here cannot
                # remove it (that organizer wrote it at that very moment, a known limit): it holds moves back as always.
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Write-MoveJournal $null } | Should Be $false } finally { $holder.Dispose(); $holder = $null }
                $script:MoveUnderWay = $false; $script:MoveNote = $null
                Get-MoveRecordBlock | Should Be $hold
                # This organizer's own record, left as its move ended (a program held it without sharing, so it could not
                # be removed): no hold and no note for it, while it cannot be read nor once it can, and it is not reported
                # as cut off; the next move's record is written over it.
                $other.Kill(); $other.WaitForExit(); [IO.File]::Delete($script:MoveJournalPath)
                $script:MoveUnderWay = $false; $script:MoveNote = $null
                Write-MoveJournal @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' } 'placed' | Should Be $true
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                $logFrom = & $mvLogLength
                try {
                    & { function Start-Sleep { param([int]$Milliseconds) }; Write-MoveJournal $null } | Should Be $false
                    "$(Get-MoveRecordBlock)|$($null -eq $script:MoveNote)" | Should Be '|True'
                } finally { $holder.Dispose(); $holder = $null }
                "$(Get-MoveRecordBlock)|$($null -eq $script:MoveNote)|$([IO.File]::Exists($script:MoveJournalPath))" | Should Be '|True|True'
                [IO.File]::ReadAllText($script:LogPath).Substring($logFrom) | Should Not Match 'Interrupted move found'
                # The next move writes its record over it and removes it as that move ends: what is in Data after that is
                # not taken for this organizer's own.
                Write-MoveJournal @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' } 'copying' | Should Be $true
                Write-MoveJournal $null | Should Be $true
                & $holdsUnread | Should Match $heldThenGone
                # Its own leftover removed by something else, and another record written there since, which a program holds
                # so that it cannot be read: that is another file, not this organizer's leftover, so it holds moves back.
                Write-MoveJournal @{ Source = $mvSource; Target = $mvTarget; Temp = 'unused'; Started = 'then' } 'placed' | Should Be $true
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try { & { function Start-Sleep { param([int]$Milliseconds) }; Write-MoveJournal $null } | Should Be $false } finally { $holder.Dispose(); $holder = $null }
                [IO.File]::Delete($script:MoveJournalPath)
                & $holdsUnread | Should Match $heldThenGone
                # A move whose first write of its record fails part way (written in place, and cut short): stopped, it
                # removes what it wrote, as no later start may take that for a move cut off.
                $realWrite = ${function:Write-MoveJournal}
                $cut = @{ Made = $false; Placed = $false; Stage = 'copy'; Temp = (Join-Path $mvFolder 'never-made'); IsDirectory = $false }
                $script:mvThrown = $null
                & { function Write-MoveJournal($Copy, [string]$Stage) { if ($Copy) { [IO.File]::WriteAllText($script:MoveJournalPath, '{"Stage":"cop'); return $false }; & $realWrite $Copy $Stage }
                    try { Step-CopyFiles $cut $null 0 } catch { $script:mvThrown = $_.Exception.Message }
                    Stop-CopyMove $cut $script:mvThrown }
                "$($script:mvThrown)|$($cut.Made)|$([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'the record of the move could not be written, so nothing was copied|False|False'
                # But a whole record of another organizer, written in that very moment, stays.
                $cut = @{ Made = $false; Placed = $false; Stage = 'copy'; Temp = (Join-Path $mvFolder 'never-made'); IsDirectory = $false }
                $script:mvThrown = $null
                & { function Write-MoveJournal($Copy, [string]$Stage) { if ($Copy) { & $mvRecord 4 'then'; return $false }; & $realWrite $Copy $Stage }
                    try { Step-CopyFiles $cut $null 0 } catch { $script:mvThrown = $_.Exception.Message }
                    Stop-CopyMove $cut $script:mvThrown }
                "$($script:mvThrown)|$([IO.File]::Exists($script:MoveJournalPath))" | Should Be 'the record of the move could not be written, so nothing was copied|True'
                ConvertFrom-Json ([IO.File]::ReadAllText($script:MoveJournalPath)) | ForEach-Object { "$($_.Pid) $($_.Stage)" } | Should Be '4 copying'
                [IO.File]::Delete($script:MoveJournalPath)
                # So for the record of a move cut off that a start read and reported but could not remove: a move in this
                # run does not report it again.
                [IO.File]::Delete($script:MoveJournalPath)
                & $mvRecord $null ''
                $holder = New-Object IO.FileStream($script:MoveJournalPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                $logFrom = & $mvLogLength
                try {
                    & { function Start-Sleep { param([int]$Milliseconds) }; Read-InterruptedMove }
                    $script:MoveNote | Should Be $mvCutOff
                    $script:MoveNote = $null
                    "$(Get-MoveRecordBlock)|$($null -eq $script:MoveNote)" | Should Be '|True'
                } finally { $holder.Dispose(); $holder = $null }
                "$(Get-MoveRecordBlock)|$($null -eq $script:MoveNote)" | Should Be '|True'
                [regex]::Matches([IO.File]::ReadAllText($script:LogPath).Substring($logFrom), 'Interrupted move found').Count | Should Be 1
                # So for a damaged record that its whole .tmp mended: what was dealt with is the mended record.
                [IO.File]::Delete($script:MoveJournalPath)
                & $mvRecord $null ''
                [IO.File]::Move($script:MoveJournalPath, $temporary)
                [IO.File]::WriteAllText($script:MoveJournalPath, '{"Stage":"copying","Sou')
                $logFrom = & $mvLogLength
                & { function Remove-MoveJournalFile { throw 'held by another program' }; Read-InterruptedMove }
                $script:MoveNote | Should Be $mvCutOff
                $script:MoveNote = $null
                "$(Get-MoveRecordBlock)|$($null -eq $script:MoveNote)" | Should Be '|True'
                $logged = [IO.File]::ReadAllText($script:LogPath).Substring($logFrom)
                $logged | Should Match 'and its temporary file held it whole'
                [regex]::Matches($logged, 'Interrupted move found').Count | Should Be 1
                # Once Data has been read again (here it holds nothing), what this organizer left there is no longer taken
                # for its own: a record that cannot be read holds moves back again, and the hold goes with it.
                [IO.File]::Delete($script:MoveJournalPath)
                Read-InterruptedMove
                & $holdsUnread | Should Match $heldThenGone
            } finally {
                if ($holder) { $holder.Dispose() }
                Exit-OrganizerInstance
                if ($other -and -not $other.HasExited) { $other.Kill() }
                foreach ($file in @($script:MoveJournalPath, $temporary)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
                $script:MoveJournalPath = $mvSaved.Path; $script:MoveNote = $mvSaved.Note; $script:MoveNoteScanId = $mvSaved.Scan; $script:MoveOwnerWaitMs = $mvSaved.Wait; $script:MoveUnderWay = $mvSaved.UnderWay
                $script:MoveReadAt = [DateTime]::MinValue; $script:MoveJournalLeft = $null; $script:MoveRecordUnread = $false; $script:MoveOwnerSeen = $null
            }
        }
    }
    # Real organizers, each started from a copy in this run's test folder with -NoBrowser, as in the test of why the server stops.
    Describe 'One organizer per folder: real organizers in processes of their own' {
        $ooCase = { $root = Join-Path $runRoot ('case-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)); [void](New-Item -ItemType Directory -Path $root); Copy-OrganizerTree $root; $root }
        $ooStart = {
            param([string]$Entry)
            $id = [Guid]::NewGuid().ToString('N').Substring(0, 8)
            $out = Join-Path $runRoot "one-$id-out.txt"; $err = Join-Path $runRoot "one-$id-err.txt"
            $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -NoBrowser' -f $Entry) -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err
            # Read once now, so that its exit code can be read when it has ended.
            $null = $process.Handle
            return [pscustomobject]@{ Process = $process; Out = $out; Err = $err }
        }
        $ooText = { param($Run) (@($Run.Out, $Run.Err) | ForEach-Object { Get-Content -LiteralPath $_ -Raw -ErrorAction SilentlyContinue }) -join "`n" }
        $ooUrl = {
            param($Run)
            for ($i = 0; $i -lt 240; $i++) {
                $line = @(Get-Content -LiteralPath $Run.Out -ErrorAction SilentlyContinue | Where-Object { $_ -like 'Organizer page:*' })[0]
                if ($line) { return ($line -replace '^Organizer page:\s*', '').Trim() }
                if ($Run.Process.HasExited) { return $null }
                Start-Sleep -Milliseconds 250
            }
            return $null
        }
        $ooQuit = {
            param($Run, [string]$Url)
            [void](Invoke-WebRequest -Uri ($Url.TrimEnd('/') + '/api/quit') -Method Post -Body '{}' -ContentType 'application/json' -UseBasicParsing -TimeoutSec 20)
            $Run.Process.WaitForExit(60000) | Should Be $true
        }
        $ooStop = { param($Run) if ($Run -and -not $Run.Process.HasExited) { $Run.Process.Kill(); [void]$Run.Process.WaitForExit(30000) } }
        $ooLogs = { param([string]$Folder) @(Get-ChildItem -LiteralPath (Join-Path $Folder 'Reports') -Filter 'FileOrganizer-*.log' -ErrorAction SilentlyContinue) }
        $ooRecord = '{"Stage":"copying","Source":"X:\\Films\\Trip","Target":"Y:\\Films\\Trip","Temp":"Y:\\Films\\.organizer-moving-T1-Trip","Started":"then"}'
        It 'a second start from the same folder, also through a junction, opens the page of the first one instead of running: no server of its own, no log, and the record of a move under way stays' {
            $root = & $ooCase
            $link = Join-Path $runRoot ('one-link-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            $first = & $ooStart (Join-Path $root 'Organize-Files.ps1')
            try {
                $url = & $ooUrl $first
                $url | Should Match '^http://127\.0\.0\.1:\d+/[0-9a-f]{32}/$'
                # Its page is left for a second start a moment after it names it: a second start before that is told the
                # page opens by itself.
                $name = Get-OrganizerInstanceName $root
                for ($i = 0; $i -lt 40 -and [string](Read-OrganizerPage $name).State -ne 'running'; $i++) { Start-Sleep -Milliseconds 250 }
                "$((Read-OrganizerPage $name).State) $((Read-OrganizerPage $name).Url)" | Should Be "running $url"
                # Written after the first one started, as its own record of a move under way would be.
                [IO.File]::WriteAllText((Join-Path $root 'Data\moving.json'), $ooRecord)
                $logs = @(& $ooLogs $root).Count
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $root + '"'))
                foreach ($entry in (Join-Path $root 'Organize-Files.ps1'), (Join-Path $link 'Organize-Files.ps1')) {
                    $second = & $ooStart $entry
                    $second.Process.WaitForExit(90000) | Should Be $true
                    $second.Process.ExitCode | Should Be 0
                    $text = & $ooText $second
                    $text | Should Match 'The File Organizer is already running from this folder, in another window, so this start opens its page'
                    # The first one's page (with -NoBrowser it is only named, as the first one names its own).
                    $text | Should Match ('Organizer page: ' + [regex]::Escape($url))
                    $text | Should Not Match 'listening on'
                }
                @(& $ooLogs $root).Count | Should Be $logs
                [IO.File]::ReadAllText((Join-Path $root 'Data\moving.json')) | Should Be $ooRecord
                $first.Process.HasExited | Should Be $false
            } finally { & $ooStop $first; if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
        }
        It 'after the first one quits, or is killed (its window closed), the next start from the folder runs and reads the record of a move cut off, as before' {
            $root = & $ooCase
            $runs = New-Object 'System.Collections.Generic.List[object]'
            try {
                $first = & $ooStart (Join-Path $root 'Organize-Files.ps1'); $runs.Add($first)
                $url = & $ooUrl $first
                $url | Should Match '^http://127\.0\.0\.1:\d+/'
                [IO.File]::WriteAllText((Join-Path $root 'Data\moving.json'), $ooRecord)
                & $ooQuit $first $url
                $first.Process.ExitCode | Should Be 0
                $second = & $ooStart (Join-Path $root 'Organize-Files.ps1'); $runs.Add($second)
                $url2 = & $ooUrl $second
                $url2 | Should Match '^http://127\.0\.0\.1:\d+/'
                $url2 | Should Not Be $url
                # It is the only one now, so it reads the record and deletes it, as an organizer always did at its start.
                [IO.File]::Exists((Join-Path $root 'Data\moving.json')) | Should Be $false
                & $ooStop $second
                $third = & $ooStart (Join-Path $root 'Organize-Files.ps1'); $runs.Add($third)
                $url3 = & $ooUrl $third
                $url3 | Should Match '^http://127\.0\.0\.1:\d+/'
                & $ooQuit $third $url3
                (@(& $ooLogs $root) | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n" | Should Match 'Interrupted move found \(started then\)\.'
            } finally { foreach ($run in $runs) { & $ooStop $run } }
        }
        It 'lets go of the folder''s mutex when the start ends on an error before the server runs, also when it was run by hand and its process lives on' {
            $root = & $ooCase
            # The copy stops on an error right after it took the mutex; a script runs it as one would by hand in a console,
            # then stays.
            $entry = Join-Path $root 'Organize-Files.ps1'
            $line = '$script:Instance = Enter-OrganizerInstance (Get-OrganizerInstanceName $script:AppRoot)'
            $text = [IO.File]::ReadAllText($entry)
            $text.Contains($line) | Should Be $true
            [IO.File]::WriteAllText($entry, $text.Replace($line, $line + "`n    throw 'stopped on purpose after the mutex'"), (New-Object System.Text.UTF8Encoding($true)))
            $ready = Join-Path $root 'by-hand-ready.txt'
            $byHand = Join-Path $root 'by-hand.ps1'
            [IO.File]::WriteAllText($byHand, ("param([switch]`$NoBrowser)`ntry {{ & '{0}' -NoBrowser }} catch {{ 'caught: ' + `$_.Exception.Message }}`n[IO.File]::WriteAllText('{1}', 'x')`nStart-Sleep -Seconds 60`n" -f $entry, $ready), (New-Object System.Text.UTF8Encoding($true)))
            $console = & $ooStart $byHand
            try {
                for ($i = 0; $i -lt 240 -and -not [IO.File]::Exists($ready); $i++) { Start-Sleep -Milliseconds 250 }
                [IO.File]::Exists($ready) | Should Be $true
                (& $ooText $console) | Should Match 'caught: stopped on purpose after the mutex'
                $console.Process.HasExited | Should Be $false
                # Free, not left behind by a process that ended: this test process takes it at once.
                $taken = Enter-OrganizerInstance (Get-OrganizerInstanceName $root)
                "$($taken.Runs) $($taken.Owned) $($taken.Abandoned)" | Should Be 'True True False'
            } finally { Exit-OrganizerInstance; & $ooStop $console }
        }
    }
    # OneDrive and the other cloud providers (Windows' Cloud Files). What Windows says about the items of the fixture's sync
    # roots is stood in for: their attributes, their reparse tags and the registry's list of sync roots. The files, the
    # junction and the Offline attribute of the first test are real. Nothing of this PC's own sync roots is read.
    Describe 'OneDrive and other cloud providers: synced copies are compared, never moved or removed; online-only items are never opened' {
        $cloudDrive = "$(Get-FreeDriveLetter):"
        [void](& subst.exe $cloudDrive $cloudRoot)
        $script:CloudTestDrive = $cloudDrive
        $syncRoot = "$cloudDrive\$cloudSyncName"
        $outside = "$cloudDrive\Мої документи"
        $dropboxRoot = "$cloudDrive\Пари\В\Dropbox"
        $inCloud = "$syncRoot\Документи\Звіт Остапа.pdf"
        $outCopy = "$outside\Звіт Остапа.pdf"
        $onlineFile = "$syncRoot\Документи\Кошторис (online).xlsx"
        $onlineFolder = "$syncRoot\Архів (online)"
        $fakeSid = 'S-1-5-21-1111111111-2222222222-3333333333-1001'
        $oneDriveReason = "in the OneDrive sync root '$syncRoot': never moved or removed, because OneDrive would sync the change to the cloud and to your other devices"
        $cloudTagged = 'kept in sync by a cloud provider: never moved or removed, because the provider would sync the change to the cloud and to your other devices'
        $onlineReason = 'online-only (not stored on this PC): never opened, moved or removed, so nothing is downloaded'
        $unreadable = 'The cloud sync folders registered with Windows (OneDrive and other providers) could not be read (SecurityException), so nothing is moved or removed. Try again; if this message stays, see the log file.'
        $upper = { param([string]$Text) $Text.Substring(0, 1).ToUpperInvariant() + $Text.Substring(1) }
        $logText = { if (Test-Path -LiteralPath $script:LogPath) { [IO.File]::ReadAllText($script:LogPath) } else { '' } }
        # Paths a provider began to keep in sync, or made online-only, after the scan.
        $cloudExtra = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $cloudOnline = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        # Paths that became a reparse point whose tag cannot be read: a link, to the organizer.
        $linkNow = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        # When Open-ReadStream reads $flip.When, $flip.Then runs once: a change on the disk in the middle of a removal.
        $flip = @{ When = $null; Then = $null }
        $isCloud = { param([string]$Path)
            $p = $Path.TrimEnd('\')
            foreach ($root in $syncRoot, $dropboxRoot) { if ($p.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true } }
            return $cloudExtra.Contains($p)
        }
        $isOnline = { param([string]$Path)
            $p = $Path.TrimEnd('\')
            return ($p.StartsWith($syncRoot + '\', [StringComparison]::OrdinalIgnoreCase) -and $p.Substring($syncRoot.Length).Contains('(online)')) -or $cloudOnline.Contains($p)
        }
        $attributeReader = { param([string]$Path, [int]$Attributes)
            if ($flip.When -and $Path.Equals($flip.When, [StringComparison]::OrdinalIgnoreCase) -and @(Get-PSCallStack | Where-Object { $_.Command -eq 'Open-ReadStream' }).Count) { $then = $flip.Then; $flip.When = $null; & $then }
            # A real junction stays what it is.
            if ($Attributes -band 0x400) { return $Attributes }
            if ($linkNow.Contains($Path.TrimEnd('\'))) { return $Attributes -bor 0x400 }
            # Online-only as OneDrive leaves them: a file 0x401620 (RECALL_ON_DATA_ACCESS, OFFLINE), a folder RECALL_ON_OPEN.
            if (& $isOnline $Path) { return $(if ($Attributes -band 0x10) { 0x40410 } else { 0x401620 }) }
            if (& $isCloud $Path) { return $Attributes -bor 0x400 }
            return $Attributes
        }
        $tagReader = { param([string]$Folder)
            $tags = [OrganizerPhysical]::ReparseTags($Folder)
            if ($null -eq $tags) { return $null }
            foreach ($entry in ([IO.DirectoryInfo]$Folder).GetFileSystemInfos()) {
                if ($tags.ContainsKey($entry.Name) -or -not (& $isCloud $entry.FullName)) { continue }
                # IO_REPARSE_TAG_CLOUD for a folder, one of its numbered variants (IO_REPARSE_TAG_CLOUD_7) for a file.
                $tags[$entry.Name] = $(if ($entry -is [IO.DirectoryInfo]) { [uint32]'0x9000001A' } else { [uint32]'0x9000701A' })
            }
            return , $tags
        }
        $singleReader = { param([string]$Path)
            if ($linkNow.Contains($Path.TrimEnd('\'))) { return $script:NoTag }
            $tag = [OrganizerPhysical]::ReparseTag($Path)
            if ($tag -eq 0 -and (& $isCloud $Path)) { return [uint32]'0x9000001A' }
            return $tag
        }
        # The registry's sync roots: each key names the provider, the user's SID and the account ID.
        $registry = { @([pscustomobject]@{ Key = "OneDrive!$fakeSid!Business1"; Paths = @($syncRoot) }, [pscustomobject]@{ Key = "Dropbox!$fakeSid!7d1e0c0ffee42"; Paths = @($dropboxRoot) }) }
        $useCloud = {
            $script:AttributeReader = $attributeReader; $script:ReparseTagReader = $tagReader; $script:SingleTagReader = $singleReader
            $script:SyncRootRegistry = $registry; $script:OpenedFiles = New-Object 'System.Collections.Generic.List[string]'
            $cloudExtra.Clear(); $cloudOnline.Clear(); $linkNow.Clear(); $flip.When = $null
        }
        $dropCloud = {
            $script:AttributeReader = $null; $script:ReparseTagReader = $null; $script:SingleTagReader = $null
            $script:SyncRootRegistry = { @() }; $script:OpenedFiles = $null
            $cloudExtra.Clear(); $cloudOnline.Clear(); $linkNow.Clear(); $flip.When = $null
            $script:ScanSyncRoots.Clear(); Update-SyncRoots $false
        }
        # The Recycle Bin stood in for, on every way to it: what goes is moved to .bin at the top of its drive and listed in
        # $binned. The real Recycle Bin is never used.
        $useBin = {
            function Get-RecycleBinEligibility([string]$Path, [long]$Size) { return [pscustomobject]@{ Eligible = $true; Reason = $null } }
            function Send-ToBinOrParked([string]$Path, [bool]$IsFolder, [long]$Size, [string]$Stamp, $ExpectedId = $null, [string[]]$KeptPaths = @()) {
                Move-ToRecycleBin $Path $IsFolder
                return [pscustomobject]@{ How = 'bin'; Target = $null; Reason = $null; Undo = "restore '$([IO.Path]::GetFileName($Path))' from the Recycle Bin (it goes back to $Path)" }
            }
            function Move-ToRecycleBin([string]$Path, [bool]$IsFolder, $ExpectedId = $null, [string[]]$KeptPaths = @()) {
                [void]$binned.Add($Path)
                $bin = [IO.Path]::GetPathRoot($Path) + '.bin'
                [void][IO.Directory]::CreateDirectory($bin)
                $target = "$bin\" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '-' + [IO.Path]::GetFileName($Path)
                if ($IsFolder) { [IO.Directory]::Move($Path, $target) } else { [IO.File]::Move($Path, $target) }
            }
        }
        $groupOf = { param([string]$Path) @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq $Path }).Count }) }
        $memberOf = { param($Group, [string]$Path) @($Group.Members | Where-Object { $_.Path -eq $Path })[0] }
        $removeNow = { param($Group, [string[]]$Paths)
            [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $Group.Id; delete = $Paths }) }))
            $steps = 0
            while ($script:DedupeJob.Phase -eq 'running' -and $steps -lt 1000) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 60000); $steps++ }
            $script:DedupeJob.Results["$($Group.Id)|$($Paths[0])"]
        }
        $refusedBy = { param($Group, [string[]]$Paths) Get-ErrorText { [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $Group.Id; delete = $Paths }) })) } }

        It 'tells an item a cloud provider keeps in sync, an online-only item and a link apart, by their attributes and reparse tag' {
            $rows = @(
                @(0x20, '0', ''), @(0x10, '0', ''), @(0x20, '0x9000001A', ''),
                @(0x410, '0x9000001A', 'cloud'), @(0x420, '0x9000701A', 'cloud'), @(0x431, '0x9000F01A', 'cloud'), @(0x420, '0x9000101A', 'cloud'),
                @(0x401620, '0x9000701A', 'online'), @(0x1000, '0', 'online'), @(0x40410, '0x9000001A', 'online'), @(0x400020, '0', 'online'),
                @(0x410, '0xA0000003', 'link'), @(0x420, '0xA000000C', 'link'), @(0x420, '0x8000001B', 'link'), @(0x420, '0x80000017', 'link'),
                @(0x420, '0x80000013', 'link'), @(0x420, '0xFFFFFFFF', 'link'), @(0x420, '0x9000001B', 'link'), @(0x420, '0x8000001A', 'link'), @(0x420, '0x9001001A', 'link'))
            $wrong = @(foreach ($row in $rows) {
                    $kind = Get-ItemKind ([int]$row[0]) ([uint32]$row[1])
                    if ($kind -ne $row[2]) { "0x{0:X} {1}: '{2}', not '{3}'" -f $row[0], $row[1], $kind, $row[2] }
                })
            $wrong -join '; ' | Should Be ''
            # Real items, without the stand-ins: the fixture's junction is a link, a plain folder lists no tag, and a file
            # with the Offline attribute is online-only: it is not opened.
            $tags = [OrganizerPhysical]::ReparseTags($syncRoot)
            "$($tags.Count) " + ('0x{0:X8}' -f $tags['Посилання']) | Should Be '1 0xA0000003'
            '0x{0:X8}' -f [OrganizerPhysical]::ReparseTag("$syncRoot\Посилання") | Should Be '0xA0000003'
            Get-PathKind "$syncRoot\Посилання" | Should Be 'link'
            (Get-ReparseTags "$syncRoot\Документи").Count | Should Be 0
            Get-PathKind $inCloud | Should Be ''
            $offline = Join-Path $runRoot 'cloud-offline\Зошит.txt'
            [void][IO.Directory]::CreateDirectory((Split-Path $offline))
            [IO.File]::WriteAllText($offline, 'kept here, marked Offline')
            [IO.File]::SetAttributes($offline, [IO.FileAttributes]::Offline)
            try {
                $script:OpenedFiles = New-Object 'System.Collections.Generic.List[string]'
                Get-PathKind $offline | Should Be 'online'
                (Get-ErrorText { Open-ReadStream $offline }) | Should Be 'online-only'
                (Get-ErrorText { Test-FileInUse $offline }) | Should Be "'$offline' is online-only (not stored on this PC), so it is not opened"
                Test-Readable $offline $false | Should Be $false
                Get-SyncReason $offline $false $true | Should Be $onlineReason
                $script:OpenedFiles.Count | Should Be 0
                Test-Readable $inCloud $false | Should Be $true
            } finally { $script:OpenedFiles = $null; [IO.File]::SetAttributes($offline, [IO.FileAttributes]::Normal) }
        }
        It 'reads the sync roots from the registry and the environment, keeps only the provider and the path, and refuses to move or remove anything when they cannot be read' {
            $cases = [ordered]@{
                "OneDrive!$fakeSid!Business1" = 'OneDrive'; "Dropbox!$fakeSid!7d1e0c0ffee42" = 'Dropbox'; "iCloudDrive!$fakeSid!x" = 'iCloudDrive'; "Box!$fakeSid!1" = 'Box'
                "Nextcloud-2!$fakeSid!a" = 'Nextcloud-2'; "$fakeSid!OneDrive" = ''; '{A1B2C3D4-0000-1111-2222-333344445555}!x' = ''; ('P' * 41 + '!x') = ''; '!x' = ''
            }
            foreach ($key in @($cases.Keys)) { "$key -> $(Get-SyncProviderName $key)" | Should Be "$key -> $($cases[$key])" }
            & $useCloud
            try {
                [Environment]::SetEnvironmentVariable('OneDriveConsumer', "$cloudDrive\Особистий OneDrive")
                $roots = @(Read-SyncRoots)
                (@($roots | ForEach-Object { "$($_.Provider)=$($_.Path)" }) -join '|') | Should Be "OneDrive=$syncRoot|Dropbox=$dropboxRoot|OneDrive=$cloudDrive\Особистий OneDrive"
                (@($roots | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique) -join ',') | Should Be 'Path,Provider'
            } finally { [Environment]::SetEnvironmentVariable('OneDriveConsumer', $null); & $dropCloud }
            $logBefore = (& $logText).Length
            $script:SyncRootRegistry = { throw (New-Object System.Security.SecurityException "Requested registry access is not allowed: OneDrive!$fakeSid!Business1") }
            try {
                (Get-ErrorText { Update-SyncRoots $true }) | Should Be $unreadable
                Update-SyncRoots $false
                $log = (& $logText).Substring($logBefore)
                $log.Contains('WARNING: The cloud sync folders registered with Windows (OneDrive and other providers) could not be read (SecurityException) when the scan started. Synced items are still recognised by their cloud tags.') | Should Be $true
                $log.Contains('WARNING: The cloud sync folders registered with Windows (OneDrive and other providers) could not be read (SecurityException), so nothing is moved or removed.') | Should Be $true
                "$($log.Contains($fakeSid)) $($log.Contains('Business1'))" | Should Be 'False False'
            } finally { & $dropCloud }
        }
        It 'compares the copies kept on this PC: the one in OneDrive is locked and kept, the one outside is never ticked for you; no online-only item is opened, no junction followed' {
            & $useCloud
            try {
                Invoke-TestScan @($cloudDrive)
                $group = @(& $groupOf $outCopy)
                $group.Count | Should Be 1
                $group = $group[0]
                $kept = & $memberOf $group $inCloud
                $other = & $memberOf $group $outCopy
                "$($kept.Keep) $($kept.Delete) $($kept.Locked) $($kept.Synced)" | Should Be 'True False True OneDrive'
                $kept.LockReason | Should Be $oneDriveReason
                "$($other.Keep) $($other.Delete) $($other.Locked) $($other.Tier) [$($other.Synced)]" | Should Be 'False False False R []'
                $other.Note | Should Be 'the kept copy is in the OneDrive sync root, so this copy is not ticked for you: OneDrive can make the kept copy online-only on this PC, and deleting it on another device deletes it here too. Tick it by hand to remove this copy'
                @($group.Badges) -contains 'REVIEW' | Should Be $true
                # The synced copy kept on this PC was read; nothing online-only was opened or listed, and the junction was not followed.
                $script:OpenedFiles -contains $inCloud | Should Be $true
                @($script:OpenedFiles | Where-Object { $_ -like '*(online)*' }).Count | Should Be 0
                @($script:Files | Where-Object { $_.Path -like '*(online)*' -or $_.Path -like '*\Посилання\*' }).Count | Should Be 0
                $script:Dirs.ContainsKey($onlineFolder) | Should Be $false
                @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -like '*посиланням*' -or $_.Path -like '*Кошторис*' }).Count }).Count | Should Be 0
                $script:Dirs[$syncRoot].Links | Should Be "$syncRoot\Посилання"
                $script:Dirs["$syncRoot\Документи"].Online | Should Be $onlineFile
                Get-SubtreeBlock $script:Dirs["$syncRoot\Документи"] | Should Be "holds an online-only item ($onlineFile) that is not downloaded, so this folder was not fully compared"
                # Listed under Not touched: the online-only folder once, the online-only files of a folder in one entry.
                (@($script:Skipped | Where-Object { $_.Path -like "$syncRoot*" } | ForEach-Object { "$($_.Path): $($_.Reason)" } | Sort-Object) -join "`n") |
                    Should Be (@("$($onlineFolder): $script:OnlineFolderReason", "$syncRoot\Документи: Holds 1 online-only file (not stored on this PC): not downloaded, so not compared") -join "`n")
                "$($script:Job.OnlineOnly) $($script:Job.OnlineFolders)" | Should Be '1 1'
                [IO.File]::ReadAllText($script:LogPath).Contains('1 online-only files and 1 online-only folders left out (not downloaded)') | Should Be $true
                # Never moved: the review says why. A folder that holds a sync root is locked too; the zip pass still looks into a synced zip.
                @($script:Tops | Where-Object { $_.Path -eq $syncRoot })[0].UnsafeReason | Should Be (& $upper $oneDriveReason)
                @($script:Tops | Where-Object { $_.Path -eq $outside })[0].UnsafeReason | Should BeNullOrEmpty
                Get-LockReason "$syncRoot\Документи" $true | Should Be $oneDriveReason
                Get-LockReason "$cloudDrive\Пари" $true | Should Be "holds the Dropbox sync root '$dropboxRoot': never moved or removed, because Dropbox would sync the change to the cloud and to your other devices"
                Get-LockReason $outCopy $false | Should BeNullOrEmpty
                Get-LockReason $inCloud $false $false | Should BeNullOrEmpty
                $zipPass = @{ LockedDirs = (New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)) }
                Test-ZipPassLocked $zipPass "$syncRoot\Документи" "$syncRoot\Документи\Книга.zip" | Should Be $false
                # Saved with the results: the provider and the path of each sync root, never the SID or the account ID.
                $saved = @(Get-ChildItem -LiteralPath $script:ResultsPath -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
                "$($saved.Contains($fakeSid)) $($saved.Contains('Business1')) $($saved.Contains('7d1e0c0ffee42'))" | Should Be 'False False False'
                $meta = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $script:ResultsPath 'meta.json')))
                (@($meta.SyncRoots | ForEach-Object { "$($_.Provider)=$($_.Path)" }) -join '|') | Should Be "OneDrive=$syncRoot|Dropbox=$dropboxRoot"
                # Loaded again with no sync root listed now: the saved ones still lock what is in them.
                $script:SyncRootRegistry = { @() }
                $script:ScanSyncRoots.Clear(); Update-SyncRoots $false
                Get-SyncRootOf $inCloud | Should BeNullOrEmpty
                Import-ScanResults
                (Get-SyncRootOf $inCloud).Provider | Should Be 'OneDrive'
                $loaded = @(& $groupOf $outCopy)[0]
                $kept = & $memberOf $loaded $inCloud
                $other = & $memberOf $loaded $outCopy
                "$($kept.Keep) $($kept.Locked) $($kept.Synced) | $($kept.LockReason)" | Should Be "True True OneDrive | $oneDriveReason"
                "$($other.Delete) $($other.Tier) [$($other.Synced)] $($other.Note)" | Should Be "False R [] $(Get-SyncedKeeperNote 'OneDrive')"
                $log = [IO.File]::ReadAllText($script:LogPath)
                "$($log.Contains($fakeSid)) $($log.Contains('Business1')) $($log.Contains('7d1e0c0ffee42'))" | Should Be 'False False False'
            } finally { & $dropCloud }
        }
        It 'knows a synced folder by its cloud tag alone when Windows lists no sync root, and says so in the log' {
            & $useCloud
            $script:SyncRootRegistry = { @() }
            try {
                Invoke-TestScan @($cloudDrive)
                (@($script:ScanSyncRoots | ForEach-Object { "[$($_.Provider)] $($_.Path)" }) -join '|') | Should Be "[] $syncRoot"
                $group = @(& $groupOf $outCopy)[0]
                $kept = & $memberOf $group $inCloud
                "$($kept.Keep) $($kept.Locked) $($kept.Synced)" | Should Be 'True True a cloud provider'
                $kept.LockReason | Should Be "in a cloud sync root '$syncRoot': never moved or removed, because the cloud provider would sync the change to the cloud and to your other devices"
                (& $memberOf $group $outCopy).Note | Should Be 'the kept copy is in a cloud sync root, so this copy is not ticked for you: the cloud provider can make the kept copy online-only on this PC, and deleting it on another device deletes it here too. Tick it by hand to remove this copy'
                [IO.File]::ReadAllText($script:LogPath).Contains("Found an item a cloud provider keeps in sync outside the sync folders Windows lists: '$syncRoot'. It is compared, never moved or removed.") | Should Be $true
                # Saved with step 1's progress too, and read back from it, as when a stopped scan is continued.
                $logBefore = (& $logText).Length
                Save-ScanState $false
                $log = (& $logText).Substring($logBefore)
                "$($log.Contains('Step 1 progress saved: ')) $($log.Contains('could not be saved'))" | Should Be 'True False'
                $state = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $script:ScanStatePath 'meta.json')))
                (@($state.SyncRoots | ForEach-Object { "[$($_.Provider)] $($_.Path)" }) -join '|') | Should Be "[] $syncRoot"
                "$($state.OnlineOnly) $($state.OnlineFolders)" | Should Be '1 1'
                $script:ScanSyncRoots.Clear()
                Restore-SyncRoots $state.SyncRoots
                (@($script:ScanSyncRoots | ForEach-Object { "[$($_.Provider)] $($_.Path)" }) -join '|') | Should Be "[] $syncRoot"
            } finally { Remove-ScanState; & $dropCloud }
        }
        It 'puts no sync root key, SID or account ID in the testing zip, and codes the names in the sync roots' {
            & $useCloud
            try {
                Invoke-TestScan @($cloudDrive)
                $zip = New-TestingDataZip ([pscustomobject]@{ UserAgent = 'test'; Window = '1280x720'; PageErrors = @() })
                $texts = Read-ZipTexts $zip.Path
                foreach ($entry in 'data/results/meta.json', 'data/results/members.tsv') { @($texts.Keys) -contains $entry | Should Be $true }
                (Find-NamesInZip $texts @($fakeSid, 'Business1', '7d1e0c0ffee42') -AnyCase) -join "`n" | Should BeNullOrEmpty
                (Find-NamesInZip $texts @('Компанія Остапа', 'Остапа', 'Кошторис', 'Посилання', 'посиланням', 'старе')) -join "`n" | Should BeNullOrEmpty
            } finally { & $dropCloud }
        }
        It 'never removes a synced or online-only copy: refused before anything starts, and read again before and right after the check (layers a, b and f)' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            try {
                Invoke-TestScan @($cloudDrive)
                $group = @(& $groupOf $outCopy)[0]
                $kept = & $memberOf $group $inCloud
                # a: the lock, as for any locked copy; without it (results saved before this rule), the sync root read now.
                & $refusedBy $group @($inCloud) | Should Be "'$inCloud' cannot be removed: $oneDriveReason."
                $kept.Locked = $false; $kept.LockReason = $null
                & $refusedBy $group @($inCloud) | Should Be "'$inCloud' cannot be removed: $oneDriveReason."
                # a: in no sync root Windows lists, but synced by its cloud tag or that of a folder above it, or online-only.
                [void]$cloudExtra.Add($outside)
                & $refusedBy $group @($outCopy) | Should Be "'$outCopy' cannot be removed: inside '$outside', which a cloud provider keeps in sync: never moved or removed, because the provider would sync the change to the cloud and to your other devices."
                $cloudExtra.Clear(); [void]$cloudExtra.Add($outCopy)
                & $refusedBy $group @($outCopy) | Should Be "'$outCopy' cannot be removed: $cloudTagged."
                $cloudExtra.Clear(); [void]$cloudOnline.Add($outCopy)
                & $refusedBy $group @($outCopy) | Should Be "'$outCopy' cannot be removed: $onlineReason."
                $cloudOnline.Clear()
                $script:SyncRootRegistry = { throw (New-Object System.Security.SecurityException 'denied') }
                & $refusedBy $group @($outCopy) | Should Be $unreadable
                $script:SyncRootRegistry = $registry
                # b: ticked by hand and accepted, then synced before its turn: left alone.
                $script:OpenedFiles.Clear()
                [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $group.Id; delete = @($outCopy) }) }))
                [void]$cloudExtra.Add($outCopy)
                $steps = 0
                while ($script:DedupeJob.Phase -eq 'running' -and $steps -lt 1000) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 60000); $steps++ }
                $script:DedupeJob.Results["$($group.Id)|$outCopy"] | Should Be ('Left alone: ' + (& $upper $cloudTagged))
                $script:OpenedFiles.Count | Should Be 0
                $cloudExtra.Clear()
                # b: synced while the copies were hashed again (here: when the kept copy is read): left alone right before it would go.
                $flip.When = $inCloud; $flip.Then = { [void]$cloudExtra.Add($outCopy) }
                & $removeNow $group @($outCopy) | Should Be ('Left alone: ' + (& $upper $cloudTagged))
                $flip.When | Should BeNullOrEmpty
                $cloudExtra.Clear()
                # f: the kept copy is online-only now: it is not downloaded to be hashed again, and nothing goes.
                [void]$cloudOnline.Add($inCloud)
                $script:OpenedFiles.Clear()
                & $removeNow $group @($outCopy) | Should Be "Left alone: '$inCloud' is online-only now (not stored on this PC), so it is not downloaded to be checked again"
                "$($script:OpenedFiles -contains $inCloud) $($script:OpenedFiles -contains $outCopy)" | Should Be 'False True'
                $binned.Count | Should Be 0
                foreach ($path in $inCloud, $outCopy) { Test-Path -LiteralPath $path | Should Be $true }
            } finally { & $dropCloud }
        }
        It 'keeps a folder that holds a sync root, and leaves alone a folder ticked by hand once it holds a synced or online-only item (layer c)' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $pairs = "$cloudDrive\Пари"
            try {
                foreach ($folder in 'А', 'В') { New-TreeFile "$pairs\$folder" 'x.txt' 6301; New-TreeFile "$pairs\$folder" 'y.txt' 6302; New-TreeFile "$pairs\$folder" 'Dropbox\z.txt' 6303 }
                Invoke-TestScan @($pairs)
                $group = @($script:DupGroups | Where-Object { $_.Kind -ne 'files' -and @($_.Members | Where-Object { $_.Path -eq "$pairs\А" }).Count })
                $group.Count | Should Be 1
                $group = $group[0]
                $holder = & $memberOf $group "$pairs\В"
                $plain = & $memberOf $group "$pairs\А"
                $holds = "holds the Dropbox sync root '$dropboxRoot': never moved or removed, because Dropbox would sync the change to the cloud and to your other devices"
                "$($holder.Keep) $($holder.Locked) $($holder.Synced) | $($holder.LockReason)" | Should Be "True True Dropbox | $holds"
                "$($plain.Keep) $($plain.Delete) $($plain.Tier)" | Should Be 'False False R'
                $plain.Note | Should Be 'the kept copy holds the Dropbox sync root, so this copy is not ticked for you: Dropbox can make what is in it online-only on this PC, and deleting it on another device deletes it here too. Tick it by hand to remove this copy'
                @($script:Tops | Where-Object { $_.Path -eq "$pairs\В" })[0].UnsafeReason | Should Be (& $upper $holds)
                # a: refused, also without the lock.
                $holder.Locked = $false; $holder.LockReason = $null
                & $refusedBy $group @("$pairs\В") | Should Be "'$pairs\В' cannot be removed: $holds."
                # b and c: the plain folder, ticked by hand, then holds an online-only file or a synced folder: left alone.
                [void]$cloudOnline.Add("$pairs\А\y.txt")
                & $removeNow $group @("$pairs\А") | Should Be "Left alone: Holds an online-only item (not stored on this PC, so not downloaded): $pairs\А\y.txt"
                $cloudOnline.Clear(); [void]$cloudExtra.Add("$pairs\А\Dropbox")
                & $removeNow $group @("$pairs\А") | Should Be "Left alone: Holds an item a cloud provider keeps in sync: $pairs\А\Dropbox"
                $binned.Count | Should Be 0
                foreach ($path in "$pairs\А\x.txt", "$pairs\А\y.txt", "$pairs\А\Dropbox\z.txt") { Test-Path -LiteralPath $path | Should Be $true }
            } finally { & $dropCloud }
        }
        It 'never moves a synced item or into a sync root, checks again when moving, and leaves alone a folder that holds an online-only item (layer d)' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $destination = "$moveDst\Хмара"
            [void][IO.Directory]::CreateDirectory("$destination\Глибше")
            $plan = {
                $payload = [pscustomobject]@{ categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $destination; skip = $false } }); overrides = @(); skips = @(); roles = @() }
                Set-OrganizerPlan $payload
                $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
                $payload.overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } })
                Set-OrganizerPlan $payload
                [void](Get-ReviewSummary)
            }
            $applyFor = { param([string]$Path)
                Start-ApplyJob
                $steps = 0
                while ((Test-ApplyRunning) -and $steps -lt 1000) { [void](Invoke-ApplyStep); $steps++ }
                $row = @($script:ApplyJob.Csv | Where-Object { $_.Item -eq $Path })[0]
                "$($script:ApplyJob.Phase) $($row.Decision): $($row.Result)"
            }
            $refusedAt = { param([string]$Who, [string]$Path) "A folder that $Who keeps in sync cannot be used as a destination (the files moved into it would be uploaded to the cloud and synced to your other devices): $Path" }
            try {
                Update-SyncRoots $false
                # The destination: never in a sync root, by the registry or by the cloud tag of it or a folder above it.
                (Get-ErrorText { Resolve-SafeDestination "$syncRoot\Документи" @() }) | Should Be (& $refusedAt 'OneDrive' "$syncRoot\Документи")
                (Get-ErrorText { Resolve-SafeDestination $syncRoot @() }) | Should Be (& $refusedAt 'OneDrive' $syncRoot)
                Resolve-SafeDestination "$destination\Глибше" @() | Should Be "$destination\Глибше"
                # A folder above it is read once per refresh of the sync roots (each move, removal or scan starts one).
                [void]$cloudExtra.Add($destination)
                Update-SyncRoots $false
                (Get-ErrorText { Resolve-SafeDestination "$destination\Глибше" @() }) | Should Be (& $refusedAt 'a cloud provider' "$destination\Глибше")
                $cloudExtra.Clear()
                # The item: by the registry, and on the disk now.
                Get-ProtectionReason $inCloud $false @() | Should Be (& $upper $oneDriveReason)
                Get-ProtectionReason "$cloudDrive\Пари" $true @() | Should Be "Holds the Dropbox sync root '$dropboxRoot': never moved or removed, because Dropbox would sync the change to the cloud and to your other devices"
                Get-ProtectionReason $outCopy $false @() | Should BeNullOrEmpty
                [void]$cloudOnline.Add($outCopy)
                Get-ProtectionReason $outCopy $false @() | Should Be (& $upper $onlineReason)
                # The last line: listing what moves to another drive, and measuring a folder, stop at it.
                $stop = "Holds an online-only item (not stored on this PC, so not downloaded): $outCopy"
                (Get-ErrorText { Get-FolderSize $outside }) | Should Be $stop
                $listing = New-CopyListing $outside $true
                (Get-ErrorText { [void](Step-CopyListing $listing $outside ([Diagnostics.Stopwatch]::StartNew()) 60000) }) | Should Be $stop
                $cloudOnline.Clear()
                (Get-ErrorText { New-CopyListing $inCloud $false }) | Should Be (& $upper $oneDriveReason)
                # A file made online-only after it was listed is not opened to be copied.
                $copy = New-CopyMove $outside $true "$moveDst\Хмара-копія" (Get-FolderSize $outside) 'OD1'
                $slices = 0
                while ($copy.Stage -in @('list', 'space') -and -not $copy.Outcome -and $slices -lt 1000) { Invoke-CopyMove $copy ([Diagnostics.Stopwatch]::StartNew()) 0; $slices++ }
                [void]$cloudOnline.Add($outCopy)
                while (-not $copy.Outcome -and -not $copy.Wait -and $slices -lt 5000) { Invoke-CopyMove $copy ([Diagnostics.Stopwatch]::StartNew()) 0; $slices++ }
                "$($copy.Outcome) $($copy.Reason)" | Should Be "failed online-only now (not stored on this PC), so it is not downloaded to be copied: $outCopy"
                Test-Path -LiteralPath "$moveDst\Хмара-копія" | Should Be $false
                $cloudOnline.Clear()
                # The plan: the sync root stays and says why; the folder outside would move, until it is synced after the review.
                Invoke-TestScan @($cloudDrive)
                & $plan
                $entries = @{}
                foreach ($entry in (Get-Plan)) { $entries[$entry.Top.Path] = $entry }
                "$($entries[$syncRoot].Status): $($entries[$syncRoot].Reason)" | Should Be ('blocked: ' + (& $upper $oneDriveReason))
                $entries[$outside].Status | Should Be 'move'
                [void]$cloudExtra.Add($outside)
                & $applyFor $outside | Should Be ('done Move: Left alone: ' + (& $upper $cloudTagged))
                $cloudExtra.Clear()
                # Or it holds an online-only file now: left alone.
                Invoke-TestScan @($cloudDrive)
                & $plan
                [void]$cloudOnline.Add($outCopy)
                $script:SyncRootRegistry = { throw (New-Object System.Security.SecurityException 'denied') }
                (Get-ErrorText { Start-ApplyJob }) | Should Be $unreadable
                $script:SyncRootRegistry = $registry
                & $applyFor $outside | Should Be "done Move: Left alone: $stop"
                foreach ($path in $inCloud, $outCopy) { Test-Path -LiteralPath $path | Should Be $true }
                @(Get-ChildItem -LiteralPath $destination -Force | Where-Object { $_.Name -ne 'Глибше' }).Count | Should Be 0
            } finally { $script:ApplyJob = $null; & $dropCloud }
        }
        It 'refuses removal during step 4 and empty-folder removal of what a cloud provider keeps in sync, read again right before (layer e)' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $kept = @{ Roots = $script:ScanRoots; Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs }
            try {
                Update-SyncRoots $false
                # The live list of step 4: the two copies of the report.
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($path in $inCloud, $outCopy) {
                    $info = Get-Item -LiteralPath $path
                    $hash = Get-WholeFileHash $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = $info.DirectoryName; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = $hash; Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'
                $count[$hash] = 2
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase))
                    LiveEmptied = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $script:ScanRoots = @($syncRoot, $outside)
                $live = @((Get-LiveDuplicates ([pscustomobject]@{ category = 'All'; offset = 0; limit = 100; sort = ''; desc = $false })).Groups)
                $live.Count | Should Be 1
                (@($live[0].Members | ForEach-Object { "$($_.Path)|$($_.Keep)|$($_.LockReason)|$($_.Note)" }) -join "`n") | Should Be ("$inCloud|True|$oneDriveReason|`n$outCopy|False||" + (Get-SyncedKeeperNote 'OneDrive'))
                $payload = { param([string]$Path) [pscustomobject]@{ groups = @([pscustomobject]@{ id = $hash; delete = @($Path) }) } }
                (Get-ErrorText { Remove-LiveDuplicates (& $payload $inCloud) }) | Should Be "'$inCloud' cannot be removed on its own: $oneDriveReason."
                [void]$cloudOnline.Add($outCopy)
                $result = Remove-LiveDuplicates (& $payload $outCopy)
                (@($result.Lines) -join '|') | Should Be "Left alone ($(& $upper $onlineReason)): $outCopy"
                $cloudOnline.Clear()
                $script:SyncRootRegistry = { throw (New-Object System.Security.SecurityException 'denied') }
                (Get-ErrorText { Remove-LiveDuplicates (& $payload $outCopy) }) | Should Be $unreadable
                (Get-ErrorText { Remove-EmptyFolders ([pscustomobject]@{ paths = @("$syncRoot\Порожня") }) }) | Should Be $unreadable
                $script:SyncRootRegistry = $registry
                # Empty folders: one in the sync root, and one that holds only an online-only file.
                $script:Job = $null
                [void][IO.Directory]::CreateDirectory("$syncRoot\Порожня")
                New-TreeFile $outside 'Порожня\хмарний.txt' 6401
                [void]$cloudOnline.Add("$outside\Порожня\хмарний.txt")
                $result = Remove-EmptyFolders ([pscustomobject]@{ paths = @("$syncRoot\Порожня", "$outside\Порожня") })
                "$($result.Removed) $($result.LeftAlone)" | Should Be '0 2'
                # Exactly: the sync check of empty folders words it as a reason inside the line ("it is in the ... sync root").
                (@($result.Lines) -join '|') | Should BeExactly "Empty folder left alone (it is $oneDriveReason): $syncRoot\Порожня|Empty folder left alone (it is not empty any more): $outside\Порожня"
                $binned.Count | Should Be 0
                foreach ($path in $outCopy, "$syncRoot\Порожня", "$outside\Порожня\хмарний.txt") { Test-Path -LiteralPath $path | Should Be $true }
            } finally {
                $script:ScanRoots = $kept.Roots; $script:Job = $kept.Job; $script:Files = $kept.Files; $script:Dirs = $kept.Dirs
                foreach ($path in "$syncRoot\Порожня", "$outside\Порожня") { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force } }
                & $dropCloud
            }
        }
        It 'leaves out a file made online-only between step 1 and its read in step 2 or 3, without opening it or calling it unreadable' {
            & $useCloud
            $small = "$syncRoot\Гонка\малий.bin"; $big = "$syncRoot\Гонка\великий.bin"
            try {
                New-TreeFile $syncRoot 'Гонка\малий.bin' 6501; New-TreeFile "$cloudDrive\Гонка" 'малий.bin' 6501
                New-TreeFile $syncRoot 'Гонка\великий.bin' 6502 300000; New-TreeFile "$cloudDrive\Гонка" 'великий.bin' 6502 300000
                $logBefore = (& $logText).Length
                Start-ScanJob @("$syncRoot\Гонка", "$cloudDrive\Гонка") $false
                $steps = 0
                while ($script:Job.Phase -eq 'enumerate' -and $steps -lt 1000) { Invoke-EnumerateStep; $steps++ }
                [void]$cloudOnline.Add($small)
                while ($script:Job.Phase -eq 'partial' -and $steps -lt 2000) { Invoke-PartialStep ([Diagnostics.Stopwatch]::StartNew()) 60000; $steps++ }
                $script:Job.Phase | Should Be 'hash'
                [void]$cloudOnline.Add($big)
                $slices = 0
                while ((Test-ScanRunning) -and $slices -lt 5000) { Invoke-ScanSlice 250 | Out-Null; $slices++ }
                (@($script:Skipped | Where-Object { $_.Path -in @($small, $big) } | ForEach-Object { "$($_.Path): $($_.Reason)" } | Sort-Object) -join "`n") |
                    Should Be (@("$($big): $script:OnlineFileReason", "$($small): $script:OnlineFileReason") -join "`n")
                "$($script:Job.OnlineOnly) $($script:Job.HashFailed)" | Should Be '2 0'
                $script:OpenedFiles -contains $small | Should Be $false
                @($script:OpenedFiles | Where-Object { $_ -eq $big }).Count | Should Be 1
                @(& $groupOf $small).Count + @(& $groupOf $big).Count | Should Be 0
                (& $logText).Substring($logBefore).Contains('Could not read') | Should Be $false
            } finally { & $dropCloud }
        }
        It 'removes the copy outside OneDrive when it is ticked by hand' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            try {
                Invoke-TestScan @($cloudDrive)
                $group = @(& $groupOf $outCopy)[0]
                & $removeNow $group @($outCopy) | Should Be 'Moved to Recycle Bin'
                (@($binned) -join '|') | Should Be $outCopy
                "$(Test-Path -LiteralPath $outCopy) $(Test-Path -LiteralPath $inCloud)" | Should Be 'False True'
            } finally { & $dropCloud }
        }
        It 'lists a row whose copies are all in cloud sync roots: every copy locked, and one line that says to delete the extra copies in the provider' {
            & $useCloud
            # Two copies in one OneDrive folder; a copy in two OneDrive folders and in Dropbox; two OneDrive folders alike.
            $new = [ordered]@{
                "$syncRoot\Документи\Протокол.docx" = 6101; "$syncRoot\Документи\Протокол (копія).docx" = 6101
                "$syncRoot\Фото\Карта.png" = 6102; "$syncRoot\Документи\Карта.png" = 6102; "$dropboxRoot\Карта.png" = 6102
                "$syncRoot\Звіти 2024\a.txt" = 6103; "$syncRoot\Звіти 2024\b.txt" = 6104; "$syncRoot\Звіти 2024 (копія)\a.txt" = 6103; "$syncRoot\Звіти 2024 (копія)\b.txt" = 6104
            }
            # Folders this test makes, removed after it (the deepest first); folders that were there stay.
            $madeFolders = @(@("$syncRoot\Звіти 2024", "$syncRoot\Звіти 2024 (копія)", $dropboxRoot, "$cloudDrive\Пари\В", "$cloudDrive\Пари") | Where-Object { -not (Test-Path -LiteralPath $_) })
            try {
                foreach ($path in @($new.Keys)) { New-TreeFile ([IO.Path]::GetDirectoryName($path)) ([IO.Path]::GetFileName($path)) $new[$path] }
                # The two sync roots alone: the folders around the Dropbox root (Пари) are not compared with it.
                Invoke-TestScan @($syncRoot, $dropboxRoot)
                $oneDriveLine = 'Every copy is in the OneDrive sync root, so the organizer removes none of them: delete the extra copies in OneDrive itself, and OneDrive syncs the deletion to your other devices.'
                $mixedLine = 'Every copy is in a cloud sync root (Dropbox, OneDrive), so the organizer removes none of them: delete each extra copy in the provider that keeps it in sync, and the provider syncs the deletion to your other devices.'
                $dropboxReason = "in the Dropbox sync root '$dropboxRoot': never moved or removed, because Dropbox would sync the change to the cloud and to your other devices"
                $page = @((Get-ResultsPart -Fresh).Fields.Duplicates)
                $report = [IO.File]::ReadAllText((Save-ScanReport))
                $cases = @(
                    @{ Copy = "$syncRoot\Документи\Протокол.docx"; Kind = 'files'; Count = 2; Line = $oneDriveLine }
                    @{ Copy = "$syncRoot\Фото\Карта.png"; Kind = 'files'; Count = 3; Line = $mixedLine }
                    @{ Copy = "$syncRoot\Звіти 2024"; Kind = 'folders'; Count = 2; Line = $oneDriveLine })
                foreach ($case in $cases) {
                    $group = @(& $groupOf $case.Copy)
                    "$($case.Copy): $($group.Count)" | Should Be "$($case.Copy): 1"
                    $group = $group[0]
                    "$($group.Kind) $(@($group.Members).Count) $($group.Freed)" | Should Be "$($case.Kind) $($case.Count) 0"
                    foreach ($member in $group.Members) {
                        $reason = if ($member.Path.StartsWith($dropboxRoot + '\')) { $dropboxReason } else { $oneDriveReason }
                        "$($member.Path): $($member.Locked) $($member.Delete) [$($member.Note)] $($member.LockReason)" | Should Be "$($member.Path): True False [] $reason"
                    }
                    @($group.Badges) -contains 'REVIEW' | Should Be $true
                    @($page | Where-Object { $_.Id -eq $group.Id })[0].SyncNote | Should Be $case.Line
                    $report.Contains($case.Line) | Should Be $true
                }
                # The files of the folders alike are not listed on their own: the folder row stands for them.
                @(& $groupOf "$syncRoot\Звіти 2024\a.txt").Count | Should Be 0
                # Their space is not in "up to ... to free" (every row here is in a sync root): it is shown apart, on the page,
                # in the report under its total and in a saved copy's README. 4 KB, 8 KB and the 8 KB folder: 20 KB.
                $part = Get-ResultsPart
                $summary = $part.Fields.DupSummary
                "$($summary.WastedBytes) $($summary.SyncedRows) $($summary.SyncedBytes)" | Should Be '0 3 20480'
                $report.Contains("<td class='num'>$(Format-Bytes 0)</td></tr></tfoot>") | Should Be $true
                $report.Contains("&#9729; Not in the space to free: $(Format-Bytes 20480) in 3 rows whose copies are all in cloud sync roots (OneDrive and the like).") | Should Be $true
                # Each category's heading in the report: its space to free, then the space of those rows apart.
                $apart = 0
                foreach ($category in $script:Categories) {
                    $totals = $part.DupTotals[$category]
                    if (-not $totals.SyncedRows) { continue }
                    $apart += $totals.SyncedBytes
                    $report.Contains("$(Format-Bytes $totals.Bytes) in extra copies &middot; $(Format-Bytes $totals.SyncedBytes) more in rows whose copies are all in cloud sync roots") | Should Be $true
                }
                $apart | Should Be 20480
                [IO.File]::ReadAllText((Join-Path (Save-ScanCopy).Path 'README.txt')).Contains("  rows whose copies are all in cloud sync roots: 3, with $(Format-Bytes 20480) not counted as space to free") | Should Be $true
                # The stored page part follows the sync roots: with none known, the rows are plain rows again.
                [object]::ReferenceEquals((Get-ResultsPart), $part) | Should Be $true
                $savedRoots = $script:SyncRoots
                try {
                    $script:SyncRoots = @()
                    $plain = Get-ResultsPart
                    [object]::ReferenceEquals($plain, $part) | Should Be $false
                    "$($plain.Fields.DupSummary.WastedBytes) $($plain.Fields.DupSummary.SyncedRows) $($plain.Fields.DupSummary.SyncedBytes)" | Should Be '20480 0 0'
                    @($plain.Fields.Duplicates | Where-Object { $_.SyncNote }).Count | Should Be 0
                } finally { $script:SyncRoots = $savedRoots }
                # No line for a row with a copy outside every sync root, a pair row, an overlap, a row whose copies are one
                # item, or one copy. A folder found whole inside another has it.
                $row = { param([string]$Kind, [string]$Alias, [string[]]$Paths, [string]$Relation = 'IDENTICAL') [pscustomobject]@{ Kind = $Kind; Relation = $Relation; Alias = $Alias; Members = @($Paths | ForEach-Object { [pscustomobject]@{ Path = $_ } }) } }
                $twoInCloud = @("$syncRoot\Документи\Карта.png", "$syncRoot\Фото\Карта.png")
                Get-SyncedGroupNote (& $row 'files' '' @($inCloud, $outCopy)) | Should Be ''
                Get-SyncedGroupNote (& $row 'pair' '' @("$syncRoot\Документи", "$syncRoot\Фото")) | Should Be ''
                Get-SyncedGroupNote (& $row 'contained' '' @("$syncRoot\Документи", "$syncRoot\Фото") 'OVERLAP') | Should Be ''
                Get-SyncedGroupNote (& $row 'contained' '' @("$syncRoot\Документи", "$syncRoot\Фото") 'INSIDE') | Should Be $oneDriveLine
                Get-SyncedGroupNote (& $row 'files' 'the same item on disk' $twoInCloud) | Should Be ''
                Get-SyncedGroupNote (& $row 'files' '' @($inCloud)) | Should Be ''
                Get-SyncedGroupNote (& $row 'files' '' $twoInCloud) | Should Be $oneDriveLine
                # In the totals: the row in the sync root apart, the row with a copy outside counted as space to free.
                $sized = { param($Row, [string]$Id) $Row | Add-Member -NotePropertyMembers @{ Id = $Id; ParentId = ''; Category = 'Documents'; Size = 100 } -PassThru }
                $mine = @((& $sized (& $row 'files' '' $twoInCloud) 's1'), (& $sized (& $row 'files' '' @($inCloud, $outCopy)) 'm1'))
                $documents = (Get-DupTotalsByCategory (New-Object 'System.Collections.Generic.HashSet[string]') $mine)['Documents']
                "$($documents.Rows) $($documents.Copies) $($documents.Bytes) $($documents.SyncedRows) $($documents.SyncedBytes)" | Should Be '2 2 100 1 100'
                # Rows under a pair count once, as the pair, like Rows; their space apart.
                $pairRow = & $sized (& $row 'pair' '' @("$syncRoot\Документи", "$syncRoot\Фото")) 'p1'
                $under = @((& $sized (& $row 'files' '' $twoInCloud) 'c1'), (& $sized (& $row 'files' '' $twoInCloud) 'c2'))
                foreach ($child in $under) { $child.ParentId = 'p1' }
                $documents = (Get-DupTotalsByCategory (New-Object 'System.Collections.Generic.HashSet[string]') (@($pairRow) + $under))['Documents']
                "$($documents.Rows) $($documents.Copies) $($documents.Bytes) $($documents.SyncedRows) $($documents.SyncedBytes)" | Should Be '1 2 0 1 200'
                # A folder whose name only starts like the sync root's is not in it.
                Get-SyncedGroupNote (& $row 'files' '' @("$syncRoot (2)\a.txt", "$syncRoot (2)\b.txt")) | Should Be ''
                # A provider not known by name, and one provider with two sync roots.
                $savedRoots = $script:SyncRoots
                try {
                    $script:SyncRoots = @([pscustomobject]@{ Path = $syncRoot; Provider = '' })
                    Get-SyncedGroupNote (& $row 'files' '' $twoInCloud) | Should Be 'Every copy is in a cloud sync root, so the organizer removes none of them: delete each extra copy in the provider that keeps it in sync, and the provider syncs the deletion to your other devices.'
                    $script:SyncRoots = @([pscustomobject]@{ Path = "$syncRoot\Документи"; Provider = 'OneDrive' }, [pscustomobject]@{ Path = "$syncRoot\Фото"; Provider = 'OneDrive' })
                    Get-SyncedGroupNote (& $row 'files' '' $twoInCloud) | Should Be 'Every copy is in OneDrive sync roots, so the organizer removes none of them: delete the extra copies in OneDrive itself, and OneDrive syncs the deletion to your other devices.'
                    $script:SyncRoots = @()
                    Get-SyncedGroupNote (& $row 'files' '' $twoInCloud) | Should Be ''
                } finally { $script:SyncRoots = $savedRoots }
            } finally {
                foreach ($path in @($new.Keys)) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
                foreach ($folder in $madeFolders) { if (Test-Path -LiteralPath $folder) { [IO.Directory]::Delete($folder) } }
                & $dropCloud
            }
        }
        It 'never lists a folder made online-only after the scan found it: the copy that stays, a folder step 1 has still to list, a chosen folder' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $plain = "$cloudDrive\Звичайна"; $synced = "$syncRoot\Нова"
            $pair = @("$cloudDrive\Пара 1", "$cloudDrive\Пара 2")
            try {
                New-TreeFile $plain 'лист.txt' 6401; New-TreeFile $synced 'лист.txt' 6402
                foreach ($folder in $pair) { New-TreeFile $folder 'x.txt' 6403; New-TreeFile $folder 'y.txt' 6404 }
                Invoke-TestScan @($cloudDrive)
                # Read now, before it is listed: an online-only folder is not listed, whether it stays or would be removed.
                @((Get-LiveSnapshot $plain $true).Keys) -join '|' | Should Be 'лист.txt'
                [void]$cloudOnline.Add($plain)
                (Get-ErrorText { Get-LiveSnapshot $plain $true }) | Should Be "Online-only now (not stored on this PC), so it is not opened: $plain"
                (Get-ErrorText { Get-LiveSnapshot $plain }) | Should Be "Online-only now (not stored on this PC), so it is not opened: $plain"
                $cloudOnline.Clear()
                # A synced folder is read as the scan read it when it stays, and is never one to be removed; a junction is not followed.
                @((Get-LiveSnapshot $synced $true).Keys) -join '|' | Should Be 'лист.txt'
                (Get-ErrorText { Get-LiveSnapshot $synced }) | Should Be "Kept in sync by a cloud provider: $synced"
                (Get-ErrorText { Get-LiveSnapshot "$syncRoot\Посилання" $true }) | Should Be "Is a link or junction (not followed): $syncRoot\Посилання"
                # The copy that stays in a folder row became online-only before the removal: the other copy is left alone.
                $group = @(& $groupOf $pair[0])[0]
                $kept = @($group.Members | Where-Object { $_.Keep })[0]
                $other = @($group.Members | Where-Object { -not $_.Keep })[0]
                [void]$cloudOnline.Add($kept.Path)
                & $removeNow $group @($other.Path) | Should Match '^Left alone.*the copy you keep is missing, changed, or also being removed'
                "$($binned.Count) $(Test-Path -LiteralPath $other.Path)" | Should Be '0 True'
                $cloudOnline.Clear()
                # Step 1 goes on (as after "Continue unfinished scan") with a folder made online-only meanwhile: not listed.
                $job = $script:Job
                $record = $script:Dirs[$plain]
                $top = @($script:Tops | Where-Object { $_.Path -eq $plain })[0]
                $top.UnsafeReason = $null; $record.Online = $null
                $before = @{ Online = $job.OnlineFolders; Dirs = $job.DirsScanned; Tops = $script:Tops.Count }
                [void]$cloudOnline.Add($plain)
                $job.Stack.Push(@{ Path = $plain; Top = $top; Dir = $record; Install = $null })
                Invoke-EnumerateStep
                "$($job.OnlineFolders - $before.Online) $($job.DirsScanned - $before.Dirs) $($job.Stack.Count)" | Should Be '1 0 0'
                "$($record.Online) | $($top.UnsafeReason)" | Should Be "$plain | $(Get-KindStop 'online' $plain)"
                @($script:Skipped | Where-Object { $_.Path -eq $plain })[0].Reason | Should Be $script:OnlineFolderReason
                # A chosen folder made online-only: not listed either.
                Add-TopLevelEntries $plain
                "$($job.OnlineFolders - $before.Online) $($script:Tops.Count - $before.Tops)" | Should Be '2 0'
                @($script:Skipped | Where-Object { $_.Path -eq $plain }).Count | Should Be 2
            } finally {
                & $dropCloud
                foreach ($path in "$plain\лист.txt", "$synced\лист.txt", "$($pair[0])\x.txt", "$($pair[0])\y.txt", "$($pair[1])\x.txt", "$($pair[1])\y.txt") { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
                foreach ($folder in @($plain, $synced) + $pair) { if (Test-Path -LiteralPath $folder) { [IO.Directory]::Delete($folder) } }
            }
        }
        It 'never sends a synced, online-only or sync-root-holding item to the Recycle Bin or _to_delete, whoever asks' {
            & $useCloud
            # A Recycle Bin that takes nothing, and no _to_delete folder: an item that got past the check would only come
            # back as one that could not go, so nothing moves even if the check were missing.
            function Get-RecycleBinEligibility([string]$Path, [long]$Size) { return [pscustomobject]@{ Eligible = $false; Reason = 'stand-in Recycle Bin' } }
            $savedToDelete = $Settings.UseToDeleteFolder
            $Settings.UseToDeleteFolder = $false
            $send = { param([string]$Path, [bool]$IsFolder) Get-ErrorText { [void](Send-ToBinOrParked $Path $IsFolder 4096 'test') } }
            $plain = "$outside\на видалення.txt"
            try {
                New-TreeFile $outside 'на видалення.txt' 6501
                Update-SyncRoots $true
                # By the sync roots Windows lists: an item in one, and a folder that holds one.
                & $send $inCloud $false | Should BeExactly (& $upper $oneDriveReason)
                & $send "$cloudDrive\Пари" $true | Should BeExactly "Holds the Dropbox sync root '$dropboxRoot': never moved or removed, because Dropbox would sync the change to the cloud and to your other devices"
                # By the disk alone, with no sync root known: a synced file, an online-only one, an item inside a synced folder.
                $script:SyncRoots = @()
                & $send $inCloud $false | Should BeExactly (& $upper $cloudTagged)
                & $send $onlineFile $false | Should BeExactly (& $upper $onlineReason)
                & $send "$syncRoot\Документи\новий.txt" $false | Should BeExactly "Inside '$syncRoot\Документи', which a cloud provider keeps in sync: never moved or removed, because the provider would sync the change to the cloud and to your other devices"
                # The same last check where empty folders and step 4's copies go (Move-ToRecycleBin). The path is not
                # there, so nothing could reach the Recycle Bin even without the check.
                Update-SyncRoots $true
                Test-Path -LiteralPath "$syncRoot\Документи\немає.txt" | Should Be $false
                (Get-ErrorText { Move-ToRecycleBin "$syncRoot\Документи\немає.txt" $false }) | Should BeExactly (& $upper $oneDriveReason)
                # A plain file outside them gets past the check, and only the stand-in Recycle Bin turns it away.
                (Send-ToBinOrParked $plain $false 4096 'test').Reason | Should BeExactly 'stand-in Recycle Bin, so it could not go to the Recycle Bin'
                "$(Test-Path -LiteralPath $inCloud) $(Test-Path -LiteralPath $onlineFile) $(Test-Path -LiteralPath $plain)" | Should Be 'True True True'
            } finally {
                if (Test-Path -LiteralPath $plain) { Remove-Item -LiteralPath $plain -Force }
                $Settings.UseToDeleteFolder = $savedToDelete
                & $dropCloud
            }
        }
        It 'never removes a file or folder whose reparse tag cannot be read: it counts as a link, and a link is left alone' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $base = "$cloudDrive\Теги"
            $kept = @{ Roots = $script:ScanRoots; Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs }
            try {
                New-TreeFile $base 'a.txt' 6511; New-TreeFile $base 'b.txt' 6511
                foreach ($folder in 'Папка 1', 'Папка 2') { New-TreeFile "$base\$folder" 'x.txt' 6512; New-TreeFile "$base\$folder" 'y.txt' 6513 }
                Invoke-TestScan @($base)
                # Read as plain by the scan; a reparse point with a tag that cannot be read by the time it would be removed.
                foreach ($copy in "$base\a.txt", "$base\Папка 1") {
                    $group = @(& $groupOf $copy)
                    "$copy`: $($group.Count)" | Should Be "$copy`: 1"
                    $other = @($group[0].Members | Where-Object { -not $_.Keep })[0]
                    [void]$linkNow.Add($other.Path)
                    Get-PathKind $other.Path | Should Be 'link'
                    & $removeNow $group[0] @($other.Path) | Should BeExactly "Left alone: Is a link or junction (not followed): $($other.Path)"
                    "$($binned.Count) $(Test-Path -LiteralPath $other.Path)" | Should Be '0 True'
                    $linkNow.Clear()
                }
                # The same during step 4: a copy in its live list that became such a reparse point is left alone.
                New-TreeFile $base 'c.txt' 6514; New-TreeFile $base 'd.txt' 6514
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($path in "$base\c.txt", "$base\d.txt") {
                    $info = Get-Item -LiteralPath $path
                    $hash = Get-WholeFileHash $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = $info.DirectoryName; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = $hash; Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'
                $count[$hash] = 2
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase))
                    LiveEmptied = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $script:ScanRoots = @($base)
                [void]$linkNow.Add("$base\d.txt")
                $result = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $hash; delete = @("$base\d.txt") }) })
                (@($result.Lines) -join '|') | Should BeExactly "Left alone (Is a link or junction (not followed): $base\d.txt): $base\d.txt"
                "$($binned.Count) $(Test-Path -LiteralPath "$base\d.txt")" | Should Be '0 True'
            } finally {
                $script:ScanRoots = $kept.Roots; $script:Job = $kept.Job; $script:Files = $kept.Files; $script:Dirs = $kept.Dirs
                & $dropCloud
                if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
            }
        }
        It 'never lists an online-only folder: browsing, the folder tree, the empty-folder check and a chosen folder''s group check' {
            & $useCloud
            $onlineEmpty = "$syncRoot\Порожня (online)"; $plainEmpty = "$outside\Порожня"
            try {
                foreach ($folder in $onlineEmpty, $plainEmpty) { [void][IO.Directory]::CreateDirectory($folder) }
                Invoke-TestScan @($cloudDrive)
                # Browsing: the folder is not listed, and the drives are still offered (Windows' check of each drive for an
                # installation is stood in for, so that no folder of this PC's drives is read).
                function Get-InstallKind([string]$Folder) { return $null }
                $browse = Get-BrowseState $onlineFolder
                "$($browse.CurrentPath)|$(@($browse.Folders).Count)|$($browse.ListingError)" | Should BeExactly "$onlineFolder|0|This folder is online-only (not stored on this PC), so it is not opened: opening it would download it."
                (Get-ErrorText { [void](Get-FolderListing $onlineFolder) }) | Should BeExactly 'Online-only folders (not stored on this PC) cannot be opened here: opening one would download it.'
                @((Get-FolderListing $outside).Dirs | ForEach-Object { $_.Name }) -contains 'Порожня' | Should Be $true
                # Empty on the disk, but an online-only folder is never empty to the organizer. A link is read through, as
                # before (where it really is decides whether the Recycle Bin can take it).
                "$(Test-FolderHasNothing $onlineEmpty) $(Test-FolderHasNothing $plainEmpty)" | Should Be 'False True'
                [void]$linkNow.Add($plainEmpty)
                Test-FolderHasNothing $plainEmpty | Should Be $true
                $linkNow.Clear()
                # The group check of a chosen folder, with the check of protected places stood in for (it stops an
                # online-only folder first): the folder is still not listed.
                function Get-ProtectionReason { return $null }
                Get-GroupFolderBlock $onlineFolder @() | Should BeExactly "Online-only (not stored on this PC), so it is not opened: $onlineFolder"
                Get-GroupFolderBlock $plainEmpty @() | Should BeNullOrEmpty
            } finally {
                & $dropCloud
                foreach ($folder in $onlineEmpty, $plainEmpty) { if (Test-Path -LiteralPath $folder) { [IO.Directory]::Delete($folder) } }
            }
        }
        It 'never moves an item that became a link after the review: a reparse point whose tag cannot be read, and a real junction' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $root = "$cloudDrive\Перенос"; $source = "$root\Джерело"; $swapped = "$root\Підміна"; $target = "$cloudDrive\Ціль підміни"
            $sameDrive = "$cloudDrive\Перенесено"
            $planTo = { param([string]$To)
                # Each folder in the chosen one moves on its own (not the chosen folder as one group).
                $payload = [pscustomobject]@{ categories = @($script:Categories | ForEach-Object { [pscustomobject]@{ name = $_; destination = $To; skip = $false } }); overrides = @(); skips = @(); roles = @([pscustomobject]@{ path = $root; role = 'container' }) }
                Set-OrganizerPlan $payload
                $asked = @((Get-OrganizerState).Items | Where-Object { $_.Status -eq 'ask' })
                $payload.overrides = @($asked | ForEach-Object { [pscustomobject]@{ id = $_.Id; category = $_.Category } })
                Set-OrganizerPlan $payload
                [void](Get-ReviewSummary)
            }
            # The plan this test sets points at this test drive, which goes at the end of this Describe: put back as it was.
            $planWas = @{ Roles = $script:RoleOverrides; Destinations = @{}; Skipped = @{} }
            foreach ($name in @($script:CategoryDestinations.Keys)) { $planWas.Destinations[$name] = $script:CategoryDestinations[$name] }
            foreach ($name in @($script:CategorySkipped.Keys)) { $planWas.Skipped[$name] = $script:CategorySkipped[$name] }
            try {
                New-TreeFile $source 'лист.txt' 6601; New-TreeFile $swapped 'лист.txt' 6602
                Invoke-TestScan @($root)
                [void][IO.Directory]::CreateDirectory($sameDrive)
                & $planTo $sameDrive
                $entries = @{}
                foreach ($entry in (Get-Plan)) { $entries[$entry.Top.Path] = $entry }
                "$($entries[$source].Status) $($entries[$swapped].Status)" | Should Be 'move move'
                # After the review, one folder becomes a reparse point whose tag cannot be read (the tests' stand-in), and
                # the other is replaced by a real junction to where its files now are.
                [void]$linkNow.Add($source)
                [IO.Directory]::Move($swapped, $target)
                [void](New-Item -ItemType Junction -Path $swapped -Target $target)
                Start-ApplyJob
                $steps = 0
                while ((Test-ApplyRunning) -and $steps -lt 1000) { [void](Invoke-ApplyStep); $steps++ }
                foreach ($path in $source, $swapped) {
                    $row = @($script:ApplyJob.Csv | Where-Object { $_.Item -eq $path })[0]
                    "$path`: $($row.Decision): $($row.Result)" | Should Be "$path`: Move: Left alone: $(Get-KindStop 'link' $path)"
                }
                "$(Test-Path -LiteralPath "$source\лист.txt") $(Test-Path -LiteralPath "$target\лист.txt") $(@(Get-ChildItem -LiteralPath $sameDrive -Force).Count) $($binned.Count)" | Should Be 'True True 0 0'
                # To another drive, the list of what is copied stops at the item itself too.
                (Get-ErrorText { [void](New-CopyListing $source $true) }) | Should Be (Get-KindStop 'link' $source)
                (Get-ErrorText { [void](New-CopyListing $swapped $true) }) | Should Be (Get-KindStop 'link' $swapped)
            } finally {
                $script:ApplyJob = $null
                $script:RoleOverrides = $planWas.Roles
                foreach ($name in @($script:CategoryDestinations.Keys)) { if (-not $planWas.Destinations.ContainsKey($name)) { $script:CategoryDestinations.Remove($name) } }
                foreach ($name in $planWas.Destinations.Keys) { $script:CategoryDestinations[$name] = $planWas.Destinations[$name] }
                foreach ($name in $planWas.Skipped.Keys) { $script:CategorySkipped[$name] = $planWas.Skipped[$name] }
                & $dropCloud
                # Links first, each on its own (never followed), then the folders.
                foreach ($folder in $root, $sameDrive) {
                    if (-not (Test-Path -LiteralPath $folder)) { continue }
                    foreach ($item in @(Get-ChildItem -LiteralPath $folder -Force)) { if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($item.FullName) } }
                    Remove-Item -LiteralPath $folder -Recurse -Force
                }
                if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
            }
        }
        It 'never removes the other copies when the copy that stays became a link: a file, a folder (a real junction to the copy being removed), a folder found inside another, and step 4' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $base = "$cloudDrive\Що лишається"; $away = "$cloudDrive\Перенесена копія"
            $kept = @{ Roots = $script:ScanRoots; Job = $script:Job; Files = $script:Files; Dirs = $script:Dirs }
            try {
                New-TreeFile $base 'a.txt' 6611; New-TreeFile $base 'b.txt' 6611
                foreach ($name in 'e1.txt', 'e2.txt', 'e3.txt') { New-TreeFile $base $name 6615 }
                foreach ($folder in 'Папка 1', 'Папка 2') { New-TreeFile "$base\$folder" 'x.txt' 6612; New-TreeFile "$base\$folder" 'y.txt' 6613 }
                Invoke-TestScan @($base)
                # The file that stays: a reparse point whose tag cannot be read (the tests' stand-in) after the scan.
                $group = @(& $groupOf "$base\a.txt")[0]
                $stays = @($group.Members | Where-Object { $_.Keep })[0].Path
                $goes = @($group.Members | Where-Object { -not $_.Keep })[0].Path
                [void]$linkNow.Add($stays)
                & $removeNow $group @($goes) | Should BeExactly "Left alone: $(Get-KeptLinkReason $stays)"
                $linkNow.Clear()
                # The folder that stays: replaced by a real junction to the very folder that would be removed.
                $group = @(& $groupOf "$base\Папка 1")[0]
                $stays = @($group.Members | Where-Object { $_.Keep })[0].Path
                $goes = @($group.Members | Where-Object { -not $_.Keep })[0].Path
                [IO.Directory]::Move($stays, $away)
                [void](New-Item -ItemType Junction -Path $stays -Target $goes)
                & $removeNow $group @($goes) | Should BeExactly "Left alone: $(Get-KeptLinkReason $stays)"
                "$($binned.Count) $(Test-Path -LiteralPath "$goes\x.txt") $(Test-Path -LiteralPath "$goes\y.txt")" | Should Be '0 True True'
                [IO.Directory]::Delete($stays); [IO.Directory]::Move($away, $stays)
                # A folder found inside another: one of the files in the folder that stays.
                $inner = [pscustomobject]@{ Path = "$base\b.txt"; Size = [long]4096; Ticks = (Get-Item -LiteralPath "$base\b.txt").LastWriteTimeUtc.Ticks; Hash = 'X' }
                $contained = [pscustomobject]@{ Kind = 'contained'; Matches = @($inner); Members = @([pscustomobject]@{ Path = $base; Role = 'container' }) }
                [void]$linkNow.Add("$base\b.txt")
                $plan = Get-KeptCopyPlan $contained @() @()
                "$($plan.Ok) $($plan.Reason)" | Should BeExactly "False $(Get-KeptLinkReason "$base\b.txt" $base)"
                $linkNow.Clear()
                # Or a folder on the way to one of its files: a real junction into the very folder being removed, whose
                # file the scan read there (same size and time, same contents).
                New-TreeFile "$cloudDrive\Окрема" 'f.txt' 6616
                [void](New-Item -ItemType Junction -Path "$base\Вкладена" -Target "$cloudDrive\Окрема")
                $through = Get-Item -LiteralPath "$base\Вкладена\f.txt"
                $inner = [pscustomobject]@{ Path = $through.FullName; Size = $through.Length; Ticks = $through.LastWriteTimeUtc.Ticks; Hash = 'X' }
                $contained = [pscustomobject]@{ Kind = 'contained'; Matches = @($inner); Members = @([pscustomobject]@{ Path = $base; Role = 'container' }) }
                $plan = Get-KeptCopyPlan $contained @("$cloudDrive\Окрема") @("$cloudDrive\Окрема")
                "$($plan.Ok) $($plan.Reason)" | Should BeExactly "False $(Get-KeptLinkReason "$base\Вкладена" $base)"
                [IO.Directory]::Delete("$base\Вкладена")
                # Made a link after the plan (the plan is made once per row): Test-KeptStill reads the kinds again.
                New-TreeFile "$base\Вкладена" 'f.txt' 6616
                $through = Get-Item -LiteralPath "$base\Вкладена\f.txt"
                $inner = [pscustomobject]@{ Path = $through.FullName; Size = $through.Length; Ticks = $through.LastWriteTimeUtc.Ticks; Hash = 'X' }
                $contained = [pscustomobject]@{ Kind = 'contained'; Matches = @($inner); Members = @([pscustomobject]@{ Path = $base; Role = 'container' }) }
                $plan = Get-KeptCopyPlan $contained @() @()
                "$($plan.Ok) $(Test-KeptStill $plan)" | Should Be 'True True'
                [void]$linkNow.Add("$base\Вкладена")
                "$(Test-KeptStill $plan) $(Get-KeptLink $plan)" | Should Be "False $base\Вкладена"
                $linkNow.Clear()
                # The copy that stays became a link while its row is being removed (here: while the second ticked copy is
                # hashed again): read again right before each removal, so the rest of the row stays.
                $flipOn = @{}
                $realHash = ${function:Get-WholeFileHash}
                function Get-WholeFileHash([string]$Path) { if ($flipOn.ContainsKey($Path)) { [void]$linkNow.Add($flipOn[$Path]) }; & $realHash $Path }
                $group = @(& $groupOf "$base\e1.txt")[0]
                $stays = @($group.Members | Where-Object { $_.Keep })[0].Path
                $goes = @($group.Members | Where-Object { -not $_.Keep } | ForEach-Object { $_.Path })
                $flipOn = @{ $goes[1] = $stays }
                & $removeNow $group $goes | Should BeExactly 'Moved to Recycle Bin'
                $script:DedupeJob.Results["$($group.Id)|$($goes[1])"] | Should BeExactly "Left alone: $(Get-KeptLinkReason $stays)"
                "$($binned -join '|') $(Test-Path -LiteralPath $goes[1]) $(Test-Path -LiteralPath $stays)" | Should Be "$($goes[0]) True True"
                $linkNow.Clear(); $binned.Clear(); $flipOn = @{}
                # Step 4: the copy that stays in its live list.
                New-TreeFile $base 'c.txt' 6614; New-TreeFile $base 'd.txt' 6614; New-TreeFile $base 'e.txt' 6614
                $script:Files = New-Object 'System.Collections.Generic.List[object]'
                $script:Dirs = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
                foreach ($path in "$base\c.txt", "$base\d.txt", "$base\e.txt") {
                    $info = Get-Item -LiteralPath $path
                    $hash = Get-WholeFileHash $path
                    [void]$script:Files.Add([pscustomobject]@{ Path = $path; Name = $info.Name; Dir = $info.DirectoryName; Size = $info.Length; Ticks = $info.LastWriteTimeUtc.Ticks; Hash = $hash; Category = 'Documents' })
                }
                $count = New-Object 'System.Collections.Generic.Dictionary[string,int]'
                $count[$hash] = 3
                $script:Job = @{ Phase = 'folders'; HashCount = $count; LiveGroups = $null; LiveByHash = $null; LiveTotals = $null; LiveSorted = $null; RemovedBytes = [long]0; RemovedAt = @{}
                    Removed = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase))
                    LiveEmptied = (New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)) }
                $script:ScanRoots = @($base)
                [void]$linkNow.Add("$base\c.txt")
                $result = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $hash; delete = @("$base\d.txt") }) })
                (@($result.Lines) -join '|') | Should BeExactly "Left alone ($(Get-KeptLinkReason "$base\c.txt" '' 'so nothing in this group is removed')): $base\d.txt"
                "$($binned.Count) $(Test-Path -LiteralPath "$base\a.txt") $(Test-Path -LiteralPath "$base\b.txt") $(Test-Path -LiteralPath "$base\d.txt")" | Should Be '0 True True True'
                $linkNow.Clear()
                # Step 4 the same: the copy that stays became a link while the second file is hashed again.
                $flipOn = @{ "$base\e.txt" = "$base\c.txt" }
                $result = Remove-LiveDuplicates ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $hash; delete = @("$base\d.txt", "$base\e.txt") }) })
                @($result.Lines)[0] | Should BeExactly "Moved to Recycle Bin: $base\d.txt  | undo: restore 'd.txt' from the Recycle Bin (it goes back to $base\d.txt)"
                @($result.Lines)[1] | Should BeExactly "Left alone ($(Get-KeptLinkReason "$base\c.txt" '' 'so nothing more in this group is removed')): $base\e.txt"
                "$($binned -join '|') $(Test-Path -LiteralPath "$base\e.txt")" | Should Be "$base\d.txt True"
                $linkNow.Clear(); $binned.Clear()
            } finally {
                $script:ScanRoots = $kept.Roots; $script:Job = $kept.Job; $script:Files = $kept.Files; $script:Dirs = $kept.Dirs
                & $dropCloud
                # Links first, each on its own (never followed), then the folders.
                foreach ($folder in $base) {
                    if (-not (Test-Path -LiteralPath $folder)) { continue }
                    foreach ($item in @(Get-ChildItem -LiteralPath $folder -Force)) { if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($item.FullName) } }
                    Remove-Item -LiteralPath $folder -Recurse -Force
                }
                if (Test-Path -LiteralPath $away) { Remove-Item -LiteralPath $away -Recurse -Force }
                if (Test-Path -LiteralPath "$cloudDrive\Окрема") { Remove-Item -LiteralPath "$cloudDrive\Окрема" -Recurse -Force }
            }
        }
        It 'removes nothing when the item or the copy that stays changed while they were hashed again' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $base = "$cloudDrive\Зміни під час перевірки"
            # What happens once, right after a file was hashed again.
            $after = @{}
            $realHash = ${function:Get-WholeFileHash}
            function Get-WholeFileHash([string]$Path) {
                $hash = & $realHash $Path
                if ($after.ContainsKey($Path)) { $then = $after[$Path]; $after.Remove($Path); & $then }
                return $hash
            }
            try {
                New-TreeFile $base 'a.txt' 6621; New-TreeFile $base 'b.txt' 6621
                foreach ($name in 'c1.txt', 'c2.txt', 'c3.txt') { New-TreeFile $base $name 6622 }
                foreach ($folder in 'Папка 1', 'Папка 2') { New-TreeFile "$base\$folder" 'x.txt' 6623; New-TreeFile "$base\$folder" 'y.txt' 6624 }
                Invoke-TestScan @($base)
                # A new file saved in the folder that would go.
                $group = @(& $groupOf "$base\Папка 1")[0]
                $goes = @($group.Members | Where-Object { -not $_.Keep })[0].Path
                $after["$goes\x.txt"] = { [IO.File]::WriteAllText("$goes\новий.txt", 'new') }
                & $removeNow $group @($goes) | Should BeExactly 'Left alone: folder changed since the scan'
                "$($after.Count) $($binned.Count) $(Test-Path -LiteralPath "$goes\новий.txt")" | Should Be '0 0 True'
                # The file that would go was changed after it was read.
                $group = @(& $groupOf "$base\a.txt")[0]
                $goes = @($group.Members | Where-Object { -not $_.Keep })[0].Path
                $after[$goes] = { [IO.File]::AppendAllText($goes, 'more') }
                & $removeNow $group @($goes) | Should BeExactly "Left alone: '$goes' changed since the scan"
                "$($after.Count) $($binned.Count) $(Test-Path -LiteralPath $goes)" | Should Be '0 0 True'
                # The copy that stays was changed after it was read: nothing in its row goes.
                $group = @(& $groupOf "$base\c1.txt")[0]
                $stays = @($group.Members | Where-Object { $_.Keep })[0].Path
                $goes = @($group.Members | Where-Object { -not $_.Keep } | ForEach-Object { $_.Path })
                $after[$stays] = { [IO.File]::AppendAllText($stays, 'more') }
                $why = "Left alone: the kept copy '$stays' is missing or changed, so nothing more in this group is removed"
                & $removeNow $group $goes | Should BeExactly $why
                $script:DedupeJob.Results["$($group.Id)|$($goes[1])"] | Should BeExactly $why
                "$($after.Count) $($binned.Count) $(Test-Path -LiteralPath $goes[0]) $(Test-Path -LiteralPath $goes[1])" | Should Be '0 0 True True'
            } finally {
                & $dropCloud
                if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
            }
        }
        It 'hashes a big file again in slices, and closes it when the removal is stopped in the middle of it' {
            & $useCloud
            $binned = New-Object 'System.Collections.Generic.List[string]'
            . $useBin
            $base = "$cloudDrive\Великі файли"
            $sizes = @($script:RecheckSliceBytes, $script:RecheckChunkBytes)
            $isOpen = { param([string]$Path) try { ([IO.File]::Open($Path, 'Open', 'ReadWrite', 'None')).Dispose(); $false } catch { $true } }
            try {
                New-TreeFile $base 'a.txt' 6631; New-TreeFile $base 'b.txt' 6631
                Invoke-TestScan @($base)
                $group = @(& $groupOf "$base\a.txt")[0]
                $goes = @($group.Members | Where-Object { -not $_.Keep })[0].Path
                # The file is 4096 bytes: two pieces of 2048, then the end. One piece a call, then the same hash as in one go.
                $script:RecheckSliceBytes = 0; $script:RecheckChunkBytes = 2048
                $item = @{ Part = $null }
                $watch = [Diagnostics.Stopwatch]::StartNew()
                Step-RecheckHash $item $goes $watch 0 | Should BeNullOrEmpty
                Step-RecheckHash $item $goes $watch 0 | Should BeNullOrEmpty
                & $isOpen $goes | Should Be $true
                Step-RecheckHash $item $goes $watch 0 | Should BeExactly (Get-WholeFileHash $goes)
                "$($null -eq $item.Part) $(& $isOpen $goes)" | Should Be 'True False'
                # Quit in the middle of the file: it is closed and stays.
                $script:RecheckChunkBytes = 1
                [void](Invoke-Dedupe ([pscustomobject]@{ groups = @([pscustomobject]@{ id = $group.Id; delete = @($goes) }) }))
                $steps = 0
                while (-not ($script:DedupeJob.Item -and $script:DedupeJob.Item.Part) -and $steps -lt 1000) { [void](Invoke-DedupeStep ([Diagnostics.Stopwatch]::StartNew()) 5); $steps++ }
                "$($script:DedupeJob.Phase) $($script:DedupeJob.Hashed) $(& $isOpen $goes)" | Should Be 'running 0 True'
                Stop-DedupeJob 'Quit'
                "$($script:DedupeJob.Phase) $($binned.Count) $(& $isOpen $goes)" | Should Be 'done 0 False'
                # And to the end, in pieces: it goes.
                $script:RecheckChunkBytes = 4096
                & $removeNow $group @($goes) | Should BeExactly 'Moved to Recycle Bin'
            } finally {
                $script:RecheckSliceBytes = $sizes[0]; $script:RecheckChunkBytes = $sizes[1]
                if ($script:DedupeJob) { Close-RecheckPart $script:DedupeJob.Item }
                & $dropCloud
                if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
            }
        }
        [void](& subst.exe $cloudDrive /d)
        $script:CloudTestDrive = $null
    }
    Describe 'Settings file read again when a scan starts' {
        It 'uses a changed, valid file from that scan on' {
            [IO.File]::WriteAllText($script:SettingsPath, '{"MostlyDuplicatePercent": 70}', (New-Object System.Text.UTF8Encoding($false)))
            Invoke-TestScan @($fixtureDrive)
            $Settings.MostlyDuplicatePercent | Should Be 70
        }
        It 'asks again for acknowledgment when unknown names appear' {
            [IO.File]::WriteAllText($script:SettingsPath, '{"MaxDifferingFileShown": 3}', (New-Object System.Text.UTF8Encoding($false)))
            (Get-ErrorText { Start-ScanJob @($fixtureDrive) $false }) | Should Match "Unknown names in the settings file: 'MaxDifferingFileShown' \(did you mean 'MaxDifferingFilesShown'\?\)"
            [bool]$script:SettingsAcknowledged | Should Be $false
            [void](Get-ApiResponse '/api/settings-ack' 'POST' '')
            Invoke-TestScan @($fixtureDrive)
            [bool]$script:Scanned | Should Be $true
        }
        It 'stops for a broken file: the error goes to the caller and the log, and the server is told to exit' {
            [IO.File]::WriteAllText($script:SettingsPath, "{`n  `"CheckpointMinutes`": 3,`n}", (New-Object System.Text.UTF8Encoding($false)))
            $message = Get-ErrorText { Start-ScanJob @($fixtureDrive) $false }
            $message | Should Match 'stopped before scanning'
            $message | Should Match 'line 2, position 25: a stray comma'
            [bool]$script:SettingsFatal | Should Be $true
            [bool]$script:StopServer | Should Be $true
            [IO.File]::ReadAllText($script:LogPath) | Should Match 'line 2, position 25: a stray comma'
            Test-ScanRunning | Should Be $false
            $script:SettingsFatal = $null; $script:StopServer = $false
        }
    }
    Describe 'Testing data: every scan report of the sessions whose logs are taken' {
        It 'holds the report and the list of duplicates of each scan of those sessions, coded, and leaves out a report older than the logs taken' {
            $rSaved = @{ Reports = $script:ReportFolder; Log = $script:LogPath; Scan = $script:ScanReportPath }
            $rRoot = Join-Path $runRoot ('reports-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            try {
                $script:ReportFolder = Join-Path $rRoot 'Reports'
                [void][IO.Directory]::CreateDirectory($script:ReportFolder)
                # The test before this one left a broken settings file on purpose.
                [IO.File]::WriteAllText($script:SettingsPath, '{}', (New-Object System.Text.UTF8Encoding($false)))
                $rNow = Get-Date
                # Eleven session logs: this one (five minutes ago) and ten older, a day apart. The ten newest are taken.
                $rLogTimes = @($rNow.AddMinutes(-5)) + @(1..10 | ForEach-Object { $rNow.AddDays(-$_) })
                foreach ($rTime in $rLogTimes) { [IO.File]::WriteAllText((Join-Path $script:ReportFolder ('FileOrganizer-' + $rTime.ToString('yyyyMMdd-HHmmss') + '.log')), "$($rTime.ToString('yyyy-MM-dd HH:mm:ss'))  Organizer started (localhost port 50000).`r`n") }
                $script:LogPath = Join-Path $script:ReportFolder ('FileOrganizer-' + $rLogTimes[0].ToString('yyyyMMdd-HHmmss') + '.log')
                $rOldestTaken = $rLogTimes[9]; $rFirstLeftOut = $rLogTimes[10]
                $rStamp = { param([datetime]$Time) $Time.ToString('yyyyMMdd-HHmm') }
                # Four scans of folders with names a person could be told by (Latin and Cyrillic, an apostrophe).
                $rNames = @(@("Ostap Prokopenko", 'Ярина Бондар'), @("Mykola O'Hara", 'Дмитро Мельник'), @('Zoryana Kovalenko', 'Весілля Оксани Гуменюк'), @("Taras O'Brien", 'Лист Олесі Шевчук'))
                $rExpected = New-Object 'System.Collections.Generic.List[string]'
                for ($k = 0; $k -lt 4; $k++) {
                    foreach ($rFolder in $rNames[$k]) { New-FixtureFile "tdrep$k\$rFolder\Звіт Левка.dat" (6100 + $k) }
                    Invoke-TestScan @("$($fixtureDrive)tdrep$k")
                    $rHtml = $script:ScanReportPath; $rCsv = $rHtml -replace '\.html$', '-duplicates.csv'
                    Test-Path -LiteralPath $rHtml | Should Be $true
                    Test-Path -LiteralPath $rCsv | Should Be $true
                    # A scan a minute after the one before: its report is named by the minute it was made in.
                    $rStamps = @(if ($k -eq 0) { (& $rStamp $rOldestTaken.AddMinutes(1)); (& $rStamp $rFirstLeftOut.AddMinutes(1)) } else { & $rStamp $rNow.AddMinutes(-5 + $k) })
                    foreach ($rOne in $rStamps) {
                        Copy-Item -LiteralPath $rHtml -Destination (Join-Path $script:ReportFolder "Scan-Report-$rOne.html")
                        Copy-Item -LiteralPath $rCsv -Destination (Join-Path $script:ReportFolder "Scan-Report-$rOne-duplicates.csv")
                    }
                    Remove-Item -LiteralPath $rHtml, $rCsv
                    $script:ScanReportPath = Join-Path $script:ReportFolder "Scan-Report-$($rStamps[0]).html"
                    if ($k -ge 1) { [void]$rExpected.Add($rStamps[0]) }
                    if ($k -eq 0) { $rInStamp = $rStamps[0]; $rOutStamp = $rStamps[1] }
                }
                [void]$rExpected.Add($rInStamp)
                # A report of an older version (no format mark in it): its list of duplicates goes in, the report does not.
                $rOldStamp = & $rStamp $rNow.AddMinutes(-1)
                $rOldText = [IO.File]::ReadAllText((Join-Path $script:ReportFolder "Scan-Report-$rInStamp.html")) -replace '<meta name="organizer-report-format" content="2">', ''
                $rOldText | Should Not Match 'organizer-report-format'
                [IO.File]::WriteAllText((Join-Path $script:ReportFolder "Scan-Report-$rOldStamp.html"), $rOldText, (New-Object System.Text.UTF8Encoding($true)))
                Copy-Item -LiteralPath (Join-Path $script:ReportFolder "Scan-Report-$rInStamp-duplicates.csv") -Destination (Join-Path $script:ReportFolder "Scan-Report-$rOldStamp-duplicates.csv")
                $rZip = New-TestingDataZip $null
                $rTexts = Read-ZipTexts $rZip.Path
                $rEntries = @($rTexts.Keys)
                # The report and the list of each scan of the sessions taken: the three of this session and the one of the
                # oldest session taken; every one named in README.txt.
                foreach ($rOne in $rExpected) {
                    foreach ($rEntry in "reports/Scan-Report-$rOne.html", "reports/Scan-Report-$rOne-duplicates.csv") {
                        $rEntries -contains $rEntry | Should Be $true
                        $rTexts['README.txt'] | Should Match ([regex]::Escape($rEntry))
                    }
                }
                @($rEntries | Where-Object { $_ -match '^reports/Scan-Report-' }).Count | Should Be 9
                $rEntries -contains "reports/Scan-Report-$rOldStamp-duplicates.csv" | Should Be $true
                $rEntries -contains "reports/Scan-Report-$rOldStamp.html" | Should Be $false
                $rTexts['README.txt'] | Should Match ([regex]::Escape("Reports\Scan-Report-$rOldStamp.html") + ' \(.*made by an older version of the organizer')
                # One of the session older than the oldest log taken: not in the zip, only counted.
                @($rEntries | Where-Object { $_ -match [regex]::Escape($rOutStamp) }).Count | Should Be 0
                $rTexts['README.txt'] | Should Not Match ([regex]::Escape($rOutStamp))
                $rTexts['README.txt'] | Should Match 'Reports\\ \d+ older logs, scan reports'
                # Every list of duplicates still has all its rows, and no name of any of the four scans is left in the zip.
                foreach ($rOne in $rExpected) {
                    $rCoded = @($rTexts["reports/Scan-Report-$rOne-duplicates.csv"].TrimStart([char]0xFEFF) | ConvertFrom-Csv)
                    $rCoded.Count | Should BeGreaterThan 1
                    $rCoded.Count | Should Be @(Import-Csv -LiteralPath (Join-Path $script:ReportFolder "Scan-Report-$rOne-duplicates.csv") -Encoding UTF8).Count
                }
                $rAll = @($rNames | ForEach-Object { $_ }) + @('Звіт Левка')
                (Find-NamesInZip $rTexts $rAll -AnyCase) -join "`n" | Should BeNullOrEmpty
                (Find-NamesInZip $rTexts @("O'Hara", "O'Brien", 'Prokopenko', 'Kovalenko', 'Мельник', 'Бондар', 'Гуменюк', 'Шевчук') -AnyCase) -join "`n" | Should BeNullOrEmpty
            } finally {
                $script:ReportFolder = $rSaved.Reports; $script:LogPath = $rSaved.Log; $script:ScanReportPath = $rSaved.Scan
            }
        }
        It 'codes a name that stands bare in the organizer''s own words and is known only from an older scan''s list of duplicates' {
            # The names are in no path of any file: the unit's reason ("(has <exe>)", "named like a lab, version or project"),
            # the item left out of the scan, and the personal papers note carry them between the organizer's words. They
            # are learned from those words in the list of an older scan (taken as a CSV), and must be coded in the log of
            # the session too, where each of them stands in plain sentences.
            $rSaved = @{ Reports = $script:ReportFolder; Log = $script:LogPath; Scan = $script:ScanReportPath }
            $rRoot = Join-Path $runRoot ('reports-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            try {
                $script:ReportFolder = Join-Path $rRoot 'Reports'
                [void][IO.Directory]::CreateDirectory($script:ReportFolder)
                [IO.File]::WriteAllText($script:SettingsPath, '{}', (New-Object System.Text.UTF8Encoding($false)))
                $rNow = Get-Date
                $rBare = @('Ліхтар Остапенка.exe', 'Prokop Atlas.exe', 'Лаб 5 Дмитра Коваля', 'Таємний Лист Ганни.txt', 'Паспорт Левка Шевченка.pdf')
                $rLog = Join-Path $script:ReportFolder ('FileOrganizer-' + $rNow.AddMinutes(-30).ToString('yyyyMMdd-HHmmss') + '.log')
                $script:LogPath = $rLog
                [IO.File]::WriteAllLines($rLog, @(
                        "$($rNow.AddMinutes(-30).ToString('yyyy-MM-dd HH:mm:ss'))  Organizer started (localhost port 50000)."
                        "$($rNow.AddMinutes(-29).ToString('yyyy-MM-dd HH:mm:ss'))  Looked at Ліхтар Остапенка.exe and Prokop Atlas.exe, then Лаб 5 Дмитра Коваля."
                        "$($rNow.AddMinutes(-28).ToString('yyyy-MM-dd HH:mm:ss'))  Kept Таємний Лист Ганни.txt and Паспорт Левка Шевченка.pdf: in use"), (New-Object System.Text.UTF8Encoding($true)))
                $rStamp = $rNow.AddMinutes(-10).ToString('yyyyMMdd-HHmm')
                $rRows = @(
                    @{ Path = 'Q:\Фото Миколи\Гра Оксани'; Note = 'One game (has Ліхтар Остапенка.exe)'; Locked = ''; Keep = '' }
                    @{ Path = 'Q:\Фото Миколи\Копія Оксани'; Note = 'One game (has Prokop Atlas.exe)'; Locked = ''; Keep = '' }
                    @{ Path = 'Q:\Фото Миколи\Курс'; Note = ''; Locked = ''; Keep = "One project, named like a lab, version or project: 'Лаб 5 Дмитра Коваля'" }
                    @{ Path = 'Q:\Фото Миколи\Архів'; Note = ''; Locked = 'Holds an item that was left out of the scan, Таємний Лист Ганни.txt: File is in use'; Keep = '' }
                    @{ Path = 'Q:\Фото Миколи\Папка'; Note = 'personal papers inside? (Паспорт Левка Шевченка.pdf): review by hand, not ticked for you'; Locked = ''; Keep = '' })
                $rObjects = foreach ($rRow in $rRows) {
                    $rObject = [ordered]@{}
                    foreach ($rColumn in 'Category', 'Group', 'Kind', 'Match', 'Copies', 'Size', 'Files', 'SuggestedKeep', 'Path', 'Modified', 'Relation', 'Role', 'CoverageThisInOther', 'CoverageOtherInThis', 'Tie', 'SuggestedRemove', 'LockedBecause', 'Note', 'FolderDuplicatePct', 'Volume', 'Tier', 'Badges', 'Parent', 'KeepReason', 'Freed') { $rObject[$rColumn] = '' }
                    $rObject['Category'] = 'Folders'; $rObject['Kind'] = 'folder'; $rObject['Path'] = $rRow.Path; $rObject['Note'] = $rRow.Note; $rObject['LockedBecause'] = $rRow.Locked; $rObject['KeepReason'] = $rRow.Keep
                    [pscustomobject]$rObject
                }
                $rCsvText = (@($rObjects | ConvertTo-Csv -NoTypeInformation) -join "`r`n") + "`r`n"
                [IO.File]::WriteAllText((Join-Path $script:ReportFolder "Scan-Report-$rStamp-duplicates.csv"), $rCsvText, (New-Object System.Text.UTF8Encoding($true)))
                # No last scan: the zip takes the reports by the logs, as for a scan of an earlier session.
                $script:ScanReportPath = $null
                $rTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                $rTexts.Keys -contains "reports/Scan-Report-$rStamp-duplicates.csv" | Should Be $true
                (Find-NamesInZip $rTexts @('Ліхтар Остапенка', 'Prokop Atlas', 'Лаб 5 Дмитра Коваля', 'Таємний Лист Ганни', 'Паспорт Левка Шевченка', 'Остапенка', 'Prokop', 'Ганни', 'Левка', 'Шевченка', 'Коваля') -AnyCase) -join "`n" | Should BeNullOrEmpty
                # The organizer's words stay readable around the codes, in the list and in the log.
                $rAllText = $rTexts.Values -join "`n"
                foreach ($rPattern in @(
                        'One game \(has N\d+(\.exe)?\)'
                        "named like a lab, version or project: 'N\d+'"
                        'Holds an item that was left out of the scan, N\d+\.txt: File is in use'
                        'personal papers inside\? \(N\d+\.pdf\): review by hand, not ticked for you'
                        'Looked at N\d+\.exe and N\d+\.exe, then N\d+\.')) { $rAllText | Should Match $rPattern }
                # One code for one name, in the list and in the log.
                $rLogText = ($rTexts.Keys | Where-Object { $_ -match '^logs/' } | ForEach-Object { $rTexts[$_] }) -join "`n"
                $rLogCode = [regex]::Match($rLogText, 'Looked at (N\d+)\.exe').Groups[1].Value
                $rLogCode | Should Not BeNullOrEmpty
                $rTexts["reports/Scan-Report-$rStamp-duplicates.csv"] | Should Match "\(has $rLogCode(\.exe)?\)"
            } finally {
                $script:ReportFolder = $rSaved.Reports; $script:LogPath = $rSaved.Log; $script:ScanReportPath = $rSaved.Scan
            }
        }
        It 'takes only the last scan report when no session log is taken to say which sessions count' {
            $rSaved = @{ Reports = $script:ReportFolder; Log = $script:LogPath; Scan = $script:ScanReportPath }
            $rRoot = Join-Path $runRoot ('reports-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            try {
                $script:ReportFolder = Join-Path $rRoot 'Reports'
                [void][IO.Directory]::CreateDirectory($script:ReportFolder)
                $script:LogPath = Join-Path $script:ReportFolder 'FileOrganizer-20990101-000000.log.missing'
                foreach ($rOne in '20250101-0900', '20250102-0900') {
                    [IO.File]::WriteAllText((Join-Path $script:ReportFolder "Scan-Report-$rOne.html"), '<html><body>Scan report</body></html>')
                    [IO.File]::WriteAllText((Join-Path $script:ReportFolder "Scan-Report-$rOne-duplicates.csv"), '"Category","Path"')
                }
                $script:ScanReportPath = Join-Path $script:ReportFolder 'Scan-Report-20250102-0900.html'
                $rTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                @($rTexts.Keys | Where-Object { $_ -match '^reports/Scan-Report-' }) -join ',' | Should Be 'reports/Scan-Report-20250102-0900.html,reports/Scan-Report-20250102-0900-duplicates.csv'
            } finally {
                $script:ReportFolder = $rSaved.Reports; $script:LogPath = $rSaved.Log; $script:ScanReportPath = $rSaved.Scan
            }
        }
    }
    Describe 'Testing data: the verified copy in the Downloads folder' {
        # Everything here is in folders of this run's own test folder: the Downloads folder, the OneDrive roots, the Desktop,
        # the drive type and the free space are stood in (the functions the copy asks), so no real folder is touched.
        $bStand = {
            function Get-DownloadsFolder { return $script:BDownloads }
            function Get-OneDriveRoots { return @($script:BOneDrive | Where-Object { $_ }) }
            function Get-DesktopFolders { return @($script:BDesktop | Where-Object { $_ }) }
            function Get-CopyDriveType([string]$Path) { return $script:BType }
            function Get-FreeBytes([string]$Path) { return $script:BFree }
        }
        # A fresh Downloads folder, and a zip with its key as New-TestingDataZip leaves them.
        $bNew = {
            $root = Join-Path $runRoot ('copy-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            $made = [pscustomobject]@{ Root = $root; Downloads = (Join-Path $root 'Downloads'); Source = (Join-Path $root 'Reports\Testing data') }
            [void][IO.Directory]::CreateDirectory($made.Downloads); [void][IO.Directory]::CreateDirectory($made.Source)
            $bytes = New-Object byte[] 300000; (New-Object Random 7).NextBytes($bytes)
            $zip = Join-Path $made.Source 'Testing-data-20260101-120000.zip'
            $key = Join-Path $made.Source 'Testing-data-20260101-120000 - KEY, keep it, do not send.txt'
            [IO.File]::WriteAllBytes($zip, $bytes); [IO.File]::WriteAllText($key, 'KEY for the zip.' + [char]13 + [char]10 + 'N1' + [char]9 + 'something' + [char]13 + [char]10)
            $made | Add-Member -NotePropertyName Zip -NotePropertyValue $zip -PassThru | Add-Member -NotePropertyName Key -NotePropertyValue $key -PassThru
        }
        $bReset = { $script:BOneDrive = @(); $script:BDesktop = @(); $script:BType = 'Fixed'; $script:BFree = [long]50GB; $script:CopyFault = $null; $script:TestingCopy = $null }
        $bHash = { param([string]$Path) (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
        It 'saves the zip and its key in a folder of their own, byte for byte, and records it' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $true
                $copy.Error | Should BeNullOrEmpty
                $copy.Folder | Should Be (Join-Path $m.Downloads 'File Organizer testing data')
                [IO.Path]::GetFileName($copy.Zip) | Should Be 'Testing-data-20260101-120000.zip'
                [IO.Path]::GetFileName($copy.Key) | Should Be 'Testing-data-20260101-120000 - KEY, keep it, do not send.txt'
                (& $bHash $copy.Zip) | Should Be (& $bHash $m.Zip)
                (& $bHash $copy.Key) | Should Be (& $bHash $m.Key)
                $copy.Sha256 | Should Be (& $bHash $m.Zip)
                $copy.KeySha256 | Should Be (& $bHash $m.Key)
                $copy.Bytes | Should Be 300000
                $copy.InOneDrive | Should Be $false; $copy.OnDesktop | Should Be $false
                @(Get-ChildItem -LiteralPath $copy.Folder -Force).Count | Should Be 2
                @(Get-ChildItem -LiteralPath $m.Downloads -Force).Count | Should Be 1
                $script:TestingCopy.Zip | Should Be $copy.Zip
                (Test-TestingCopy $m.Source) | Should BeNullOrEmpty
                # The original pair is where it was.
                (& $bHash $m.Zip) | Should Be $copy.Sha256
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Testing data copy verified \(SHA-256 [0-9a-f]{64}, .*\): .*File Organizer testing data'
                (Get-OrganizerState).TestingCopy.Zip | Should Be $copy.Zip
            } finally { $script:TestingZip = $saved }
        }
        It 'records when the copy was saved in one form on a PC with another calendar and time separator' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            $culture = [Threading.Thread]::CurrentThread.CurrentCulture
            $form = 'yyyy-MM-dd HH:mm:ss'; $fixed = [Globalization.CultureInfo]::InvariantCulture
            try {
                # Thai: the Buddhist calendar (2026 is 2569), here with "." between hours and minutes, as Finnish has.
                $thai = New-Object Globalization.CultureInfo 'th-TH'
                $thai.DateTimeFormat.TimeSeparator = '.'
                [Threading.Thread]::CurrentThread.CurrentCulture = $thai
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $before = (Get-Date).ToString($form, $fixed)
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $after = (Get-Date).ToString($form, $fixed)
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture; $script:TestingZip = $saved }
            $copy.Verified | Should Be $true
            $inForm = $copy.SavedAt -cmatch '^20\d\d-\d\d-\d\d \d\d:\d\d:\d\d$' -and [string]::CompareOrdinal($copy.SavedAt, $before) -ge 0 -and [string]::CompareOrdinal($copy.SavedAt, $after) -le 0
            "saved $($copy.SavedAt): $inForm" | Should Be "saved $($copy.SavedAt): True"
        }
        It 'never writes over a file: a taken name gives the pair -2, then -3, and a foreign file stays' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $first = Copy-TestingDataToDownloads $script:TestingZip
                [IO.File]::WriteAllText((Join-Path $first.Folder 'Mine.txt'), 'foreign')
                $before = & $bHash $first.Zip
                $second = Copy-TestingDataToDownloads $script:TestingZip
                $third = Copy-TestingDataToDownloads $script:TestingZip
                [IO.Path]::GetFileName($second.Zip) | Should Be 'Testing-data-20260101-120000-2.zip'
                [IO.Path]::GetFileName($second.Key) | Should Be 'Testing-data-20260101-120000-2 - KEY, keep it, do not send.txt'
                [IO.Path]::GetFileName($third.Zip) | Should Be 'Testing-data-20260101-120000-3.zip'
                (& $bHash $first.Zip) | Should Be $before
                (& $bHash $third.Key) | Should Be (& $bHash $m.Key)
                [IO.File]::ReadAllText((Join-Path $first.Folder 'Mine.txt')) | Should Be 'foreign'
                @(Get-ChildItem -LiteralPath $first.Folder -Force).Count | Should Be 7
                # A half-made file of an earlier try is not written over either.
                [IO.File]::WriteAllText((Join-Path $first.Folder 'Testing-data-20260101-120000-4.zip.partial'), 'half')
                [IO.Path]::GetFileName((Copy-TestingDataToDownloads $script:TestingZip).Zip) | Should Be 'Testing-data-20260101-120000-5.zip'
                [IO.File]::ReadAllText((Join-Path $first.Folder 'Testing-data-20260101-120000-4.zip.partial')) | Should Be 'half'
            } finally { $script:TestingZip = $saved }
        }
        It 'says that the folder is synced by OneDrive or is the Desktop, and still saves the copy' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $script:BOneDrive = @($m.Root)
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $true
                $copy.InOneDrive | Should Be $true; $copy.OnDesktop | Should Be $false
                ($copy.Notes -join ' ') | Should Match 'inside a OneDrive folder this PC names.*key.*your own OneDrive account'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Note on the testing data copy: This folder is inside a OneDrive folder this PC names'
                $script:BOneDrive = @(); $script:BDesktop = @($m.Downloads)
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $true
                $copy.OnDesktop | Should Be $true; $copy.InOneDrive | Should Be $false
                ($copy.Notes -join ' ') | Should Match 'Desktop'
                # A OneDrive root that merely starts the same is not the folder.
                $script:BDesktop = @(); $script:BOneDrive = @($m.Downloads.Substring(0, $m.Downloads.Length - 3))
                (Copy-TestingDataToDownloads $script:TestingZip).InOneDrive | Should Be $false
            } finally { $script:TestingZip = $saved }
        }
        It 'makes no copy, and says why, when the place is wrong, and leaves nothing behind' {
            . $bStand; . $bReset
            $m = & $bNew
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $script:BDownloads = Join-Path $m.Root 'NoDownloads'
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $false; $copy.Error | Should Match 'is not there, and the organizer does not create it'
                Test-Path -LiteralPath $script:BDownloads | Should Be $false
                $script:BDownloads = $null
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'did not say where the Downloads folder is'
                $script:BDownloads = $m.Downloads
                foreach ($type in 'Network', 'Removable', 'Unknown') {
                    $script:BType = $type
                    (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match "not on a local hard drive \(it is on a '$type' drive\)"
                }
                $script:BType = 'Fixed'; $script:BFree = [long]1MB
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'Not enough free space'
                $script:BFree = [long]50GB
                [IO.File]::Delete($m.Key)
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'is not there to copy'
                @(Get-ChildItem -LiteralPath $m.Downloads -Force).Count | Should Be 0
                (Test-TestingCopy $m.Source) | Should Match 'No verified copy'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Testing data copy not made: Not enough free space'
            } finally { $script:TestingZip = $saved }
        }
        It 'copies twice into a Downloads and a "File Organizer testing data" folder that sync like a cloud folder (attributes 0x410, cloud tag), but refuses a link, an unreadable tag and an online-only folder' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            $ownFolder = Join-Path $m.Downloads 'File Organizer testing data'
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                # Stand-ins for a sync root: the folders read as 0x410 plus the extra bits of the case; no real sync folder is read.
                $script:BExtraBits = 0
                $script:AttributeReader = { param($p, $a) if ($p -eq $script:BDownloads -or $p -eq $script:BOwn) { return ([int]$a -bor 0x410 -bor $script:BExtraBits) } return $a }
                $script:BOwn = $ownFolder
                $script:BTag = [uint32]'0x9000701A'
                $script:SingleTagReader = { param($p) return $script:BTag }
                $first = Copy-TestingDataToDownloads $script:TestingZip
                $first.Error | Should BeNullOrEmpty; $first.Verified | Should Be $true
                $second = Copy-TestingDataToDownloads $script:TestingZip
                $second.Error | Should BeNullOrEmpty; $second.Verified | Should Be $true
                [IO.Path]::GetFileName($second.Zip) | Should Be 'Testing-data-20260101-120000-2.zip'
                @(Get-ChildItem -LiteralPath $ownFolder -Force).Count | Should Be 4
                # A tag that is not a cloud tag (a junction) or one that could not be read: a link, nothing is copied.
                foreach ($tag in [uint32]'0xA0000003', [uint32]'0xFFFFFFFF') {
                    $script:BTag = $tag
                    (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'is a link to another place'
                }
                # Online-only (recall bits): never copied into.
                $script:BTag = [uint32]'0x9000701A'; $script:BExtraBits = 0x400000
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'online-only folder'
                @(Get-ChildItem -LiteralPath $ownFolder -Force).Count | Should Be 4
            } finally { $script:TestingZip = $saved; $script:AttributeReader = $null; $script:SingleTagReader = $null; $script:TestingCopy = $null }
        }
        It 'checks the folder again after it exists and before each file: a folder swapped for a junction in between gets nothing, and the record says why' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            $own = Join-Path $m.Downloads 'File Organizer testing data'
            $elsewhere = Join-Path $m.Root 'elsewhere'; [void][IO.Directory]::CreateDirectory($elsewhere)
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                # The folder is there and plain (so the first check passes), then, at the Nth check, it becomes a junction.
                foreach ($swapAt in 1, 2, 3) {
                    if (Test-Path -LiteralPath $own) { if ((Get-Item -LiteralPath $own -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($own) } else { Remove-Item -LiteralPath $own -Recurse -Force } }
                    [void][IO.Directory]::CreateDirectory($own)
                    $script:BChecks = 0; $script:BSwapAt = $swapAt; $script:BOwn = $own; $script:BElsewhere = $elsewhere
                    $script:CopyFault = { param($what, $path)
                        if ($what -ne 'target') { return }
                        $script:BChecks++
                        if ($script:BChecks -eq $script:BSwapAt) { [IO.Directory]::Delete($script:BOwn); [void](& cmd.exe /c mklink /J ('"' + $script:BOwn + '"') ('"' + $script:BElsewhere + '"')) }
                    }
                    $copy = Copy-TestingDataToDownloads $script:TestingZip
                    $copy.Verified | Should Be $false
                    $copy.Error | Should Match 'is a link to another place'
                    @(Get-ChildItem -LiteralPath $elsewhere -Force).Count | Should Be 0
                    $script:CopyFault = $null
                    # The link is still there and was not removed by the cleanup.
                    ((Get-Item -LiteralPath $own -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) | Should Not Be 0
                    [IO.Directory]::Delete($own)
                }
            } finally { $script:TestingZip = $saved; $script:CopyFault = $null; $script:TestingCopy = $null; if ((Test-Path -LiteralPath $own) -and ((Get-Item -LiteralPath $own -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { [IO.Directory]::Delete($own) } }
        }
        It 'refuses when the Downloads folder above the target is swapped for a link to a folder that holds a plain one of the same name, and deletes nothing there by name' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            $elsewhere = Join-Path $m.Root 'elsewhere2'; $theirs = Join-Path $elsewhere 'File Organizer testing data'
            [void][IO.Directory]::CreateDirectory($theirs)
            [IO.File]::WriteAllText((Join-Path $theirs 'Testing-data-20260101-120000.zip'), 'not ours')
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $script:BChecks = 0; $script:BDl = $m.Downloads; $script:BElsewhere = $elsewhere
                $script:CopyFault = { param($what, $path)
                    if ($what -ne 'target') { return }
                    $script:BChecks++
                    # At the first check (right after the folder was made) Downloads itself becomes a junction.
                    if ($script:BChecks -eq 1) { Remove-Item -LiteralPath $script:BDl -Recurse -Force; [void](& cmd.exe /c mklink /J ('"' + $script:BDl + '"') ('"' + $script:BElsewhere + '"')) }
                }
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $false
                $copy.Error | Should Match 'no longer where it was'
                @(Get-ChildItem -LiteralPath $theirs -Force).Count | Should Be 1
                [IO.File]::ReadAllText((Join-Path $theirs 'Testing-data-20260101-120000.zip')) | Should Be 'not ours'
            } finally {
                $script:TestingZip = $saved; $script:CopyFault = $null; $script:TestingCopy = $null
                if ((Test-Path -LiteralPath $m.Downloads) -and ((Get-Item -LiteralPath $m.Downloads -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { [IO.Directory]::Delete($m.Downloads) }
            }
        }
        It 'never copies into the organizer''s own folder, or a link, but does into the folder that holds the organizer' {
            . $bStand; . $bReset
            $m = & $bNew
            $saved = $script:TestingZip
            $link = $null
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                # Downloads inside the organizer's folder (a made-up one inside the test copy of it), and the folder itself.
                $inside = Join-Path $script:AppRoot 'Downloads-test'
                [void][IO.Directory]::CreateDirectory($inside)
                try {
                    $script:BDownloads = $inside
                    (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'inside the organizer''s own folder'
                    $script:BDownloads = $script:AppRoot
                    (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'inside the organizer''s own folder'
                    @(Get-ChildItem -LiteralPath $inside -Force).Count | Should Be 0
                } finally { [IO.Directory]::Delete($inside) }
                Test-Path -LiteralPath (Join-Path $script:AppRoot 'File Organizer testing data') | Should Be $false
                # The folder that holds the organizer is fine: the copy sits beside it, not in it.
                $script:BDownloads = Split-Path -Parent $script:AppRoot
                $beside = Copy-TestingDataToDownloads $script:TestingZip
                $beside.Verified | Should Be $true
                (Test-TestingCopy $script:AppRoot) | Should BeNullOrEmpty
                (Test-TestingCopy (Split-Path -Parent $script:AppRoot)) | Should Match 'inside the folder to be removed'
                [IO.File]::Delete($beside.Zip); [IO.File]::Delete($beside.Key); [IO.Directory]::Delete($beside.Folder)
                # A "File Organizer testing data" that is a link goes nowhere: nothing is written through it.
                $script:BDownloads = $m.Downloads
                $elsewhere = Join-Path $m.Root 'Elsewhere'
                [void][IO.Directory]::CreateDirectory($elsewhere)
                $link = Join-Path $m.Downloads 'File Organizer testing data'
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $elsewhere + '"'))
                (Get-Item -LiteralPath $link -Force).Attributes.ToString() | Should Match 'ReparsePoint'
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'is a link to another place'
                @(Get-ChildItem -LiteralPath $elsewhere -Force).Count | Should Be 0
            } finally {
                $script:TestingZip = $saved
                if ($link -and (Test-Path -LiteralPath $link)) { [IO.Directory]::Delete($link) }
            }
        }
        It 'refuses, and tells step C, when where the copy really is cannot be found' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $good = Copy-TestingDataToDownloads $script:TestingZip
                $good.Verified | Should Be $true
                # The lookup of real paths gives nothing (as when it is missing): plain paths are not compared instead.
                function Get-PhysicalId([string]$Path) { return $null }
                (Test-TestingCopy $m.Source) | Should Match 'could not be found'
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $false; $copy.Error | Should Match 'could not be found'
                @(Get-ChildItem -LiteralPath $good.Folder -Force).Count | Should Be 2
            } finally { $script:TestingZip = $saved }
        }
        It 'leaves no file of its own when a copy reads back wrong or a later step fails' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                # One byte changes in the copy of the key (the second file) after it was written: the zip's copy goes too.
                $script:CopyFault = { param($stage, $path) if ($stage -eq 'written' -and $path -like '*KEY*') { [IO.File]::AppendAllText($path, 'x') } }
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                $copy.Verified | Should Be $false; $copy.Error | Should Match 'did not read back the same'
                $copy.Folder | Should BeNullOrEmpty; $copy.Sha256 | Should BeNullOrEmpty
                Test-Path -LiteralPath (Join-Path $m.Downloads 'File Organizer testing data') | Should Be $false
                (Test-TestingCopy $m.Source) | Should Match 'No verified copy'
                # The write of the second file fails outright.
                $script:CopyFault = { param($stage, $path) if ($stage -eq 'written' -and $path -like '*KEY*') { throw 'stand-in: disk full' } }
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'disk full'
                @(Get-ChildItem -LiteralPath $m.Downloads -Force -Recurse).Count | Should Be 0
                # The rename of the second file fails every time: the first file, already renamed, is removed again.
                $script:CopyFault = { param($stage, $path) if ($stage -eq 'rename' -and $path -like '*KEY*') { throw 'stand-in: locked' } }
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'locked'
                @(Get-ChildItem -LiteralPath $m.Downloads -Force -Recurse).Count | Should Be 0
                # A rename that fails twice and then works is retried.
                $script:BFault = 0
                $script:CopyFault = { param($stage, $path) if ($stage -eq 'rename' -and $path -like '*KEY*' -and $script:BFault++ -lt 2) { throw 'stand-in: locked for a moment' } }
                (Copy-TestingDataToDownloads $script:TestingZip).Verified | Should Be $true
                # A folder that was there before stays, with what was in it.
                $folder = Join-Path $m.Downloads 'File Organizer testing data'
                [IO.File]::WriteAllText((Join-Path $folder 'Mine.txt'), 'foreign')
                [IO.File]::Delete((Join-Path $folder 'Testing-data-20260101-120000.zip')); [IO.File]::Delete((Join-Path $folder 'Testing-data-20260101-120000 - KEY, keep it, do not send.txt'))
                $script:CopyFault = { param($stage, $path) if ($stage -eq 'written') { throw 'stand-in: stop' } }
                (Copy-TestingDataToDownloads $script:TestingZip).Verified | Should Be $false
                @(Get-ChildItem -LiteralPath $folder -Force | ForEach-Object Name) -join ',' | Should Be 'Mine.txt'
            } finally { $script:TestingZip = $saved; $script:CopyFault = $null }
        }
        It 'codes a personal name in the Downloads folder that stands in the message of a failed copy' {
            . $bStand; . $bReset
            $m = & $bNew
            $saved = $script:TestingZip
            $inside = Join-Path $script:AppRoot "Тека Дмитра's"
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                # A folder that is not there; a folder on a network drive; one with no room; one inside the organizer's own folder.
                $script:BDownloads = Join-Path $m.Root "Завантаження Оксани's"
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'is not there'
                $script:BDownloads = Join-Path $m.Root "Мої завантаження Левка's"; [void][IO.Directory]::CreateDirectory($script:BDownloads)
                $script:BType = 'Network'
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'not on a local hard drive'
                $script:BType = 'Fixed'; $script:BFree = [long]1MB
                $script:BDownloads = Join-Path $m.Root "Папка Ганни's"; [void][IO.Directory]::CreateDirectory($script:BDownloads)
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'Not enough free space'
                $script:BFree = [long]50GB
                [void][IO.Directory]::CreateDirectory($inside); $script:BDownloads = $inside
                (Copy-TestingDataToDownloads $script:TestingZip).Error | Should Match 'inside the organizer''s own folder'
                [IO.File]::ReadAllText($script:LogPath) | Should Match 'Testing data copy not made: .*Оксани'
                $rTexts = Read-ZipTexts (New-TestingDataZip $null).Path
                (Find-NamesInZip $rTexts @('Завантаження Оксани', 'Мої завантаження Левка', 'Папка Ганни', 'Тека Дмитра', 'Оксани', 'Левка', 'Ганни', 'Дмитра') -AnyCase) -join "`n" | Should BeNullOrEmpty
                ($rTexts.Values -join "`n") | Should Match 'Testing data copy not made: The Downloads folder ''[^'']*\\N\d+'
            } finally { $script:TestingZip = $saved; if ([IO.Directory]::Exists($inside)) { [IO.Directory]::Delete($inside) } }
        }
        It 'tells step C when the copy cannot be relied on: older zip, a file gone or changed' {
            . $bStand; . $bReset
            $m = & $bNew; $script:BDownloads = $m.Downloads
            $saved = $script:TestingZip
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $copy = Copy-TestingDataToDownloads $script:TestingZip
                (Test-TestingCopy $m.Source) | Should BeNullOrEmpty
                # No folder given never approves.
                (Test-TestingCopy $null) | Should Match 'No folder to remove was given'
                (Test-TestingCopy '') | Should Match 'No folder to remove was given'
                (Test-TestingCopy $copy.Folder) | Should Match 'inside the folder to be removed'
                (Test-TestingCopy $m.Downloads) | Should Match 'inside the folder to be removed'
                # A copy of the other zip: a newer one was made since.
                $script:TestingZip = [pscustomobject]@{ Path = (Join-Path $m.Source 'Testing-data-20260102-000000.zip'); KeyPath = $m.Key }
                (Test-TestingCopy $m.Source) | Should Match 'older zip'
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                (Test-TestingCopy $m.Source) | Should BeNullOrEmpty
                # The tester changes the copy of the zip, then deletes it.
                $stream = [IO.File]::Open($copy.Zip, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite); $stream.WriteByte(1); $stream.WriteByte(2); $stream.Dispose()
                (Test-TestingCopy $m.Source) | Should Match 'has changed since it was saved'
                [IO.File]::Delete($copy.Zip)
                (Test-TestingCopy $m.Source) | Should Match 'no longer there'
            } finally { $script:TestingZip = $saved }
        }
        It 'finds a Windows known folder by its id, and opens from the page only the Reports folder and the copy''s folder' {
            # The Windows folder, not Downloads: no real user folder is asked.
            $windows = Get-KnownFolderPath ([guid]'F38BF404-1D43-42F2-9305-67DE0B28FC23')
            $windows | Should Be ([IO.Path]::GetFullPath($env:SystemRoot).TrimEnd('\'))
            Get-KnownFolderPath ([guid]'00000000-0000-0000-0000-000000000001') | Should BeNullOrEmpty
            $script:TestingCopy = $null
            { Open-ReportFolder $runRoot } | Should Throw 'can be opened from the page'
            $script:TestingCopy = [pscustomobject]@{ Verified = $true; Folder = (Join-Path $runRoot 'somewhere-else') }
            try { { Open-ReportFolder $runRoot } | Should Throw 'can be opened from the page' } finally { $script:TestingCopy = $null }
        }
    }
    Describe 'Quit with "Also remove the organizer from this PC": the guards and the remover' {
        # Everything is a stand-in organizer folder inside this run's own test folder; the real organizer folder, the real
        # Downloads folder and every user folder are only ever named as strings, never looked into or changed.
        $cNew = {
            param([string]$Name = 'File-Organizer-v2-main', [string]$OuterName = '', [string]$TmpName = 'tmp')
            if (-not $OuterName) { $OuterName = $Name }
            $root = Join-Path $runRoot ('rem-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
            $outer = Join-Path $root "Downloads\$OuterName"
            $folder = Join-Path $outer $Name
            [void][IO.Directory]::CreateDirectory($folder)
            # Copied file by file with .NET: a folder named with [ ] is a pattern to Copy-Item's -Destination.
            [IO.File]::Copy((Join-Path $copyRoot 'Organize-Files.ps1'), (Join-Path $folder 'Organize-Files.ps1'))
            foreach ($part in 'src', 'csharp', 'web') {
                foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $copyRoot $part) -Recurse -File)) {
                    $target = Join-Path $folder ($file.FullName.Substring($copyRoot.Length + 1))
                    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)); [IO.File]::Copy($file.FullName, $target)
                }
            }
            [IO.File]::WriteAllText((Join-Path $folder 'README.md'), 'readme')
            # The user guide comes in the ZIP archive too, so the remover takes it as one of the organizer's own files.
            [IO.File]::WriteAllText((Join-Path $folder 'USER-GUIDE.md'), 'guide')
            [IO.File]::WriteAllText((Join-Path $folder 'Organize-Files.settings.json'), '{}')
            [IO.File]::WriteAllText((Join-Path $folder 'Organize-Files.settings.json.2026.bak'), '{}')
            [void][IO.Directory]::CreateDirectory((Join-Path $folder 'Data\results')); [IO.File]::WriteAllText((Join-Path $folder 'Data\results\a.tsv'), 'x')
            [void][IO.Directory]::CreateDirectory((Join-Path $folder 'Reports\Testing data'))
            $zip = Join-Path $folder 'Reports\Testing data\Testing-data-20260101-120000.zip'
            $key = Join-Path $folder 'Reports\Testing data\Testing-data-20260101-120000 - KEY, keep it, do not send.txt'
            $bytes = New-Object byte[] 50000; (New-Object Random 3).NextBytes($bytes)
            [IO.File]::WriteAllBytes($zip, $bytes); [IO.File]::WriteAllText($key, 'key')
            # The verified copy, outside the folder (as step B leaves it).
            $copyFolder = Join-Path $root 'Downloads\File Organizer testing data'
            [void][IO.Directory]::CreateDirectory($copyFolder)
            $copyZip = Join-Path $copyFolder 'Testing-data-20260101-120000.zip'; $copyKey = Join-Path $copyFolder 'Testing-data-20260101-120000 - KEY, keep it, do not send.txt'
            Copy-Item -LiteralPath $zip -Destination $copyZip; Copy-Item -LiteralPath $key -Destination $copyKey
            $record = [pscustomobject]@{ Verified = $true; Source = $zip; Zip = $copyZip; Key = $copyKey; Sha256 = (Get-FileHash -LiteralPath $copyZip -Algorithm SHA256).Hash.ToLowerInvariant(); KeySha256 = (Get-FileHash -LiteralPath $copyKey -Algorithm SHA256).Hash.ToLowerInvariant() }
            [pscustomobject]@{ Root = $root; Outer = $outer; Folder = $folder; Zip = $zip; Key = $key; CopyFolder = $copyFolder; CopyZip = $copyZip; CopyKey = $copyKey; Record = $record
                Tmp = (Join-Path $root $TmpName); Message = (Join-Path $root 'message.txt'); Result = (Join-Path $root 'result.json') }
        }
        # Starts the removal as the organizer does (the real Start-OrganizerRemoval and the real remover script, in a process
        # of its own) and waits for it and for its own temp folder to be gone.
        $cRun = {
            param($m, [bool]$NoData, [int[]]$WaitPids = @(), [int]$Timeout = 30)
            [void][IO.Directory]::CreateDirectory($m.Tmp)
            $script:TestingCopy = $m.Record
            $info = Start-OrganizerRemoval $NoData @{ Folder = $m.Folder; WaitPids = $WaitPids; TempRoot = $m.Tmp; MessageFile = $m.Message; ResultFile = $m.Result; Retries = 3; RetryDelayMs = 200; TimeoutSeconds = $Timeout }
            try { Wait-Process -Id $info.ProcessId -Timeout 90 -ErrorAction Stop } catch {}
            for ($wait = 0; $wait -lt 100 -and [IO.Directory]::Exists($info.Work); $wait++) { Start-Sleep -Milliseconds 200 }
            return $info
        }
        $cResult = { param($m) if ([IO.File]::Exists($m.Result)) { [IO.File]::ReadAllText($m.Result) | ConvertFrom-Json } else { $null } }
        $cCount = { param($path) @(Get-ChildItem -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue).Count }
        It 'removes the organizer''s own items and the outer folder, silently, and leaves the copy and its own temp folder nothing' {
            $m = & $cNew
            $before = & $cCount $m.CopyFolder
            $info = & $cRun $m $false
            Test-Path -LiteralPath $m.Folder | Should Be $false
            Test-Path -LiteralPath $m.Outer | Should Be $false
            Test-Path -LiteralPath (Join-Path $m.Root 'Downloads') | Should Be $true
            (& $cCount $m.CopyFolder) | Should Be $before
            (Get-FileHash -LiteralPath $m.CopyZip -Algorithm SHA256).Hash.ToLowerInvariant() | Should Be $m.Record.Sha256
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Message | Should Be $false
            Test-Path -LiteralPath $info.Work | Should Be $false
            @(Get-ChildItem -LiteralPath $m.Tmp -Force).Count | Should Be 0
        }
        It 'is not held by the folder it removes: it starts from another folder even when the organizer''s current folder is that folder' {
            $m = & $cNew
            Push-Location -LiteralPath $m.Folder
            try { [void](& $cRun $m $false) } finally { Pop-Location }
            Test-Path -LiteralPath $m.Folder | Should Be $false
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Message | Should Be $false
        }
        It 'keeps a name that is not the organizer''s own, removes the rest, and says which and why' {
            $m = & $cNew
            [IO.File]::WriteAllText((Join-Path $m.Folder 'My notes.txt'), 'mine')
            [void][IO.Directory]::CreateDirectory((Join-Path $m.Folder 'My pictures')); [IO.File]::WriteAllText((Join-Path $m.Folder 'My pictures\a.jpg'), 'pic')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'src\extra-note.txt'), 'in a program folder')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Data\thesis.docx'), 'not the organizer''s')
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'kept-unknown'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'My notes.txt')) | Should Be 'mine'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'My pictures\a.jpg')) | Should Be 'pic'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'src\extra-note.txt')) | Should Be 'in a program folder'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'Data\thesis.docx')) | Should Be 'not the organizer''s'
            Test-Path -LiteralPath (Join-Path $m.Folder 'Data\results') | Should Be $false
            @(Get-ChildItem -LiteralPath $m.Folder -Force | ForEach-Object Name | Sort-Object) -join '|' | Should Be 'Data|FILE ORGANIZER REMOVAL NOTE.txt|My notes.txt|My pictures|src'
            Test-Path -LiteralPath (Join-Path $m.Folder 'Organize-Files.ps1') | Should Be $false
            Test-Path -LiteralPath $m.Outer | Should Be $true
            $text = [IO.File]::ReadAllText($m.Message)
            $text | Should Match 'My notes\.txt'; $text | Should Match 'thesis\.docx'; $text | Should Match 'My pictures'; $text | Should Match 'extra-note\.txt'; $text | Should Match 'is still here because of them'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'FILE ORGANIZER REMOVAL NOTE.txt')) | Should Match 'My notes\.txt'
        }
        It 'takes as the organizer''s own only the names it writes in Data and Reports: a friend''s file there stays, with the folder' {
            $m = & $cNew
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\notes.txt'), 'my notes'); [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\budget.json'), '{"mine":1}')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Data\results\my.docx'), 'in results')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\Testing data\my-scan.zip'), 'my zip')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\FileOrganizer-20260101-120000.log'), 'log')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Data\keep-in-place.json.bak'), '{}')
            [void][IO.Directory]::CreateDirectory((Join-Path $m.Folder 'Reports\Baselines\Scan-20260101-1200\results')); [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\Baselines\Scan-20260101-1200\results\groups.tsv'), 'x')
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\Scan-Report-20260101-1200.html'), '<html></html>'); [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\Scan-Report-20260101-1200-duplicates.csv'), 'a')
            $plan = Get-RemovalPlan $m.Folder
            ($plan.Unknown | Sort-Object) -join '|' | Should Be 'Data\results\my.docx|Reports\budget.json|Reports\notes.txt|Reports\Testing data\my-scan.zip'
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'kept-unknown'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'Reports\notes.txt')) | Should Be 'my notes'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'Reports\budget.json')) | Should Be '{"mine":1}'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'Data\results\my.docx')) | Should Be 'in results'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'Reports\Testing data\my-scan.zip')) | Should Be 'my zip'
            Test-Path -LiteralPath (Join-Path $m.Folder 'Reports\Baselines') | Should Be $false
            Test-Path -LiteralPath (Join-Path $m.Folder 'Data\results\a.tsv') | Should Be $false
            Test-Path -LiteralPath (Join-Path $m.Folder 'Reports\FileOrganizer-20260101-120000.log') | Should Be $false
            Test-Path -LiteralPath (Join-Path $m.Folder 'Reports\Testing data\Testing-data-20260101-120000.zip') | Should Be $false
            $text = [IO.File]::ReadAllText($m.Message)
            $text | Should Match 'notes\.txt'; $text | Should Match 'budget\.json'
        }
        It 'never goes through a link: a junction inside refuses the whole removal and the place it points to is untouched' {
            $m = & $cNew
            $sentinel = Join-Path $m.Root 'Sentinel'; [void][IO.Directory]::CreateDirectory($sentinel); [IO.File]::WriteAllText((Join-Path $sentinel 'keep.txt'), 'keep')
            $link = Join-Path $m.Folder 'Data\J'
            try {
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $sentinel + '"'))
                (Get-Item -LiteralPath $link -Force).Attributes.ToString() | Should Match 'ReparsePoint'
                $before = & $cCount $m.Folder
                [void](& $cRun $m $false)
                (& $cResult $m).Outcome | Should Be 'refused'
                [IO.File]::ReadAllText($m.Message) | Should Match 'is a link, junction or mount point'
                (& $cCount $m.Folder) | Should Be $before
                [IO.File]::ReadAllText((Join-Path $sentinel 'keep.txt')) | Should Be 'keep'
                Test-Path -LiteralPath (Join-Path $m.Folder 'THIS COPY WAS MARKED FOR REMOVAL.txt') | Should Be $false
            } finally { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
        }
        It 'removes what it can when another program has a file open, marks and explains the rest, and what is left does not start' {
            $m = & $cNew
            $locked = Join-Path $m.Folder 'Reports\FileOrganizer-20260101-120000.log'; [IO.File]::WriteAllText($locked, 'open')
            $entry = Join-Path $m.Folder 'Organize-Files.ps1'
            $stream = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            $entryStream = [IO.File]::Open($entry, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try { [void](& $cRun $m $false) } finally { $stream.Dispose(); $entryStream.Dispose() }
            (& $cResult $m).Outcome | Should Be 'partly-removed'
            [IO.File]::ReadAllText($locked) | Should Be 'open'
            Test-Path -LiteralPath (Join-Path $m.Folder 'THIS COPY WAS MARKED FOR REMOVAL.txt') | Should Be $true
            Test-Path -LiteralPath (Join-Path $m.Folder 'src') | Should Be $false
            $text = [IO.File]::ReadAllText($m.Message)
            $text | Should Match 'FileOrganizer-20260101-120000\.log'; $text | Should Match 'Organize-Files\.ps1'; $text | Should Match 'will not start'
            [IO.File]::ReadAllText((Join-Path $m.Folder 'FILE ORGANIZER REMOVAL NOTE.txt')) | Should Match 'FileOrganizer-20260101-120000\.log'
            # The entry script was held open, so only the marker stops it: it refuses at once.
            $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $entry + '" -TestMode') -Wait -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $m.Root 'out.txt') -RedirectStandardError (Join-Path $m.Root 'err.txt')
            $process.ExitCode | Should Be 1
            [IO.File]::ReadAllText((Join-Path $m.Root 'out.txt')) | Should Match 'marked for removal and does not start'
        }
        It 'holds the folder''s mutex (one organizer per folder), and removes nothing when the organizer was started again from the folder after it quit' {
            $m = & $cNew
            # Another process holds the mutex named for this stand-in folder, as an organizer started again from it would.
            $ready = Join-Path $m.Root 'ready.txt'
            $code = '$m = New-Object System.Threading.Mutex($false, ''' + (Get-OrganizerInstanceName $m.Folder) + '''); [void]$m.WaitOne(0); [IO.File]::WriteAllText(''' + $ready + ''', ''x''); Start-Sleep -Seconds 60'
            $holder = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -PassThru -WindowStyle Hidden
            try {
                for ($i = 0; $i -lt 150 -and -not [IO.File]::Exists($ready); $i++) { Start-Sleep -Milliseconds 100 }
                [IO.File]::Exists($ready) | Should Be $true
                $before = & $cCount $m.Folder
                [void](& $cRun $m $false)
                (& $cResult $m).Outcome | Should Be 'refused'
                [IO.File]::ReadAllText($m.Message) | Should Be 'The organizer was not removed: it was started again from this folder. Nothing was changed.'
                (& $cCount $m.Folder) | Should Be $before
                Test-Path -LiteralPath (Join-Path $m.Folder 'THIS COPY WAS MARKED FOR REMOVAL.txt') | Should Be $false
            } finally { if (-not $holder.HasExited) { $holder.Kill(); [void]$holder.WaitForExit(10000) } }
            # Free again: the same folder is removed, and the remover lets go of the mutex when it ends.
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'removed'
            $code = '$m = New-Object System.Threading.Mutex($false, ''' + (Get-OrganizerInstanceName $m.Folder) + '''); if ($m.WaitOne(0)) { exit 0 }; exit 3'
            (Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))) -Wait -PassThru -WindowStyle Hidden).ExitCode | Should Be 0
        }
        It 'waits for the window that ran the organizer to end, and removes nothing when it does not end in time' {
            $m = & $cNew
            # A process whose current folder is inside the folder, standing in for the .bat's command prompt.
            $holder = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 5' -WorkingDirectory (Join-Path $m.Folder 'Data') -PassThru -WindowStyle Hidden
            try {
                [void][IO.Directory]::CreateDirectory($m.Tmp); $script:TestingCopy = $m.Record
                $info = Start-OrganizerRemoval $false @{ Folder = $m.Folder; WaitPids = @($holder.Id); TempRoot = $m.Tmp; MessageFile = $m.Message; ResultFile = $m.Result; Retries = 3; RetryDelayMs = 200; TimeoutSeconds = 60 }
                Start-Sleep -Milliseconds 2000
                Test-Path -LiteralPath $m.Folder | Should Be $true
                Test-Path -LiteralPath (Join-Path $m.Folder 'src') | Should Be $true
                try { Wait-Process -Id $info.ProcessId -Timeout 60 -ErrorAction Stop } catch {}
                for ($wait = 0; $wait -lt 100 -and [IO.Directory]::Exists($info.Work); $wait++) { Start-Sleep -Milliseconds 200 }
                Test-Path -LiteralPath $m.Folder | Should Be $false
                (& $cResult $m).Outcome | Should Be 'removed'
            } finally { if (-not $holder.HasExited) { Stop-Process -Id $holder.Id -Force } }
            # One that stays: the time runs out and nothing is changed.
            $m = & $cNew
            $holder = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 30' -WorkingDirectory (Join-Path $m.Folder 'Data') -PassThru -WindowStyle Hidden
            try {
                $before = & $cCount $m.Folder
                [void](& $cRun $m $false @($holder.Id) 2)
                (& $cResult $m).Outcome | Should Be 'still-running'
                (& $cCount $m.Folder) | Should Be $before
                Test-Path -LiteralPath (Join-Path $m.Folder 'THIS COPY WAS MARKED FOR REMOVAL.txt') | Should Be $false
                [IO.File]::ReadAllText($m.Message) | Should Match 'did not end within 2 seconds'
            } finally { if (-not $holder.HasExited) { Stop-Process -Id $holder.Id -Force } }
        }
        It 'removes nothing when the copy of the testing data is gone, changed, not the newest, or inside the folder' {
            foreach ($case in 'missing', 'changed', 'newer', 'inside') {
                $m = & $cNew
                switch ($case) {
                    'missing' { [IO.File]::Delete($m.CopyKey) }
                    'changed' { [IO.File]::AppendAllText($m.CopyZip, 'x') }
                    'newer' { [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\Testing data\Testing-data-20260102-000000.zip'), 'newer') }
                    'inside' { $m.Record.Zip = Join-Path $m.Folder 'Reports\Testing data\Testing-data-20260101-120000.zip'; $m.Record.Key = Join-Path $m.Folder 'Reports\Testing data\Testing-data-20260101-120000 - KEY, keep it, do not send.txt' }
                }
                $before = & $cCount $m.Folder
                [void](& $cRun $m $false)
                (& $cResult $m).Outcome | Should Be 'refused'
                (& $cCount $m.Folder) | Should Be $before
                Test-Path -LiteralPath (Join-Path $m.Folder 'THIS COPY WAS MARKED FOR REMOVAL.txt') | Should Be $false
            }
            # "I don't need the testing data" lifts the copy check and nothing else.
            $m = & $cNew
            [IO.File]::Delete($m.CopyKey)
            [void](& $cRun $m $true)
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Folder | Should Be $false
        }
        It 'refuses the folders that are never the organizer''s own, without looking into them' {
            $profileParent = Split-Path -Parent $env:USERPROFILE
            foreach ($never in @("$($env:SystemDrive)\", $env:USERPROFILE, $profileParent, [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('MyPictures'),
                    $env:SystemRoot, $env:ProgramFiles, (Join-Path $env:SystemRoot 'System32'), (Join-Path $env:ProgramFiles 'Common Files'))) {
                (Get-RemovalPlan $never).Refusal | Should Not BeNullOrEmpty
            }
            # A Downloads folder named by the organizer (as an extra), and a folder that holds one of the never folders.
            (Get-RemovalPlan $runRoot '' @($runRoot)).Refusal | Should Match 'folder of the user'
            (Get-RemovalPlan (Split-Path -Parent $runRoot) '' @($runRoot)).Refusal | Should Match 'holds'
            $m = & $cNew
            (Get-RemovalPlan $m.Folder).Refusal | Should BeNullOrEmpty
            (Get-RemovalPlan $m.Folder (Join-Path $m.Root 'somewhere else')).Refusal | Should Match 'not where it was'
            [void][IO.Directory]::CreateDirectory((Join-Path $m.Folder '.git'))
            (Get-RemovalPlan $m.Folder).Refusal | Should Match 'git checkout'
            (Get-RemovalPlan (Join-Path $m.Root 'no such folder')).Refusal | Should Match 'is not there'
            # A folder reached through a link has no real path to compare.
            $link = Join-Path $m.Root 'LinkToOrganizer'
            try {
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $m.Outer + '"'))
                (Get-RemovalPlan (Join-Path $link 'File-Organizer-v2-main')).Refusal | Should Match 'is a link to another place'
            } finally { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
        }
        It 'offers the removal only when it is safe, and Quit with it ticked does not quit or start anything when it is not' {
            $m = & $cNew
            $saved = @{ Copy = $script:TestingCopy; Zip = $script:TestingZip; Journal = $script:MoveJournalPath }
            function Get-RemovalFolder { return $m.Folder }
            try {
                $script:TestingZip = [pscustomobject]@{ Path = $m.Zip; KeyPath = $m.Key }
                $script:TestingCopy = $null
                $offer = Get-OrganizerRemovalOffer $false
                $offer.Available | Should Be $false; $offer.NeedsNoData | Should Be $true; ($offer.Reasons -join ' ') | Should Match 'No verified copy'
                (Get-OrganizerRemovalOffer $true).Available | Should Be $true
                $script:TestingCopy = $m.Record
                $offer = Get-OrganizerRemovalOffer $false
                $offer.Available | Should Be $true; $offer.Folder | Should Be $m.Folder
                [IO.File]::WriteAllText((Join-Path $m.Folder 'My notes.txt'), 'mine')
                (Get-OrganizerRemovalOffer $false).Unknown -join ',' | Should Be 'My notes.txt'
                [IO.File]::Delete((Join-Path $m.Folder 'My notes.txt'))
                # A move to another drive that was cut off: Data holds the only record of how to finish it.
                $script:MoveJournalPath = Join-Path $m.Root 'moving.json'; [IO.File]::WriteAllText($script:MoveJournalPath, '{}')
                $offer = Get-OrganizerRemovalOffer $false
                $offer.Available | Should Be $false; ($offer.Reasons -join ' ') | Should Match 'cut off'
                [IO.File]::Delete($script:MoveJournalPath)
                # A scan or a move under way.
                function Test-ScanRunning { return $true }
                ((Get-OrganizerRemovalOffer $false).Reasons -join ' ') | Should Match 'scan is running'
                Remove-Item Function:\Test-ScanRunning
                # Quit with the box ticked, when it is not offered: an error, the organizer stays open, nothing is started.
                function Start-OrganizerRemoval { throw 'must not start' }
                $script:TestingCopy = $null
                $script:StopServer = $false
                $response = Get-ApiResponse '/api/quit' 'POST' '{"remove":true,"noData":false}'
                $response.Status | Should Be 409
                $response.Body | Should Match 'is still open'
                [bool]$script:StopServer | Should Be $false
                $check = Get-ApiResponse '/api/removal-check' 'POST' '{"noData":false}'
                $check.Status | Should Be 200
                ($check.Body | ConvertFrom-Json).Available | Should Be $false
            } finally { $script:TestingCopy = $saved.Copy; $script:TestingZip = $saved.Zip; $script:MoveJournalPath = $saved.Journal; $script:StopServer = $false }
        }
        It 'takes a program file by its exact name only: a friend''s file in src, csharp or web, or in a folder of Reports the organizer does not make, stays' {
            $m = & $cNew
            [IO.File]::WriteAllText((Join-Path $m.Folder 'src\mytool.ps1'), 'mine'); [IO.File]::WriteAllText((Join-Path $m.Folder 'web\x.css'), 'mine'); [IO.File]::WriteAllText((Join-Path $m.Folder 'csharp\y.cs'), 'mine')
            [void][IO.Directory]::CreateDirectory((Join-Path $m.Folder 'Reports\My stuff')); [IO.File]::WriteAllText((Join-Path $m.Folder 'Reports\My stuff\a.txt'), 'mine')
            ((Get-RemovalPlan $m.Folder).Unknown | Sort-Object) -join '|' | Should Be 'csharp\y.cs|Reports\My stuff|src\mytool.ps1|web\x.css'
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'kept-unknown'
            foreach ($kept in 'src\mytool.ps1', 'web\x.css', 'csharp\y.cs', 'Reports\My stuff\a.txt') { [IO.File]::ReadAllText((Join-Path $m.Folder $kept)) | Should Be 'mine' }
            Test-Path -LiteralPath (Join-Path $m.Folder 'src\Server.ps1') | Should Be $false
            Test-Path -LiteralPath (Join-Path $m.Folder 'web\index.html') | Should Be $false
        }
        It 'knows every program file the loader reads, and no other (the list in the remover cannot drift from PartFiles)' {
            $loaded = @($script:PartFiles | ForEach-Object { $_.Substring($script:AppRoot.Length + 1).ToLowerInvariant() } | Sort-Object)
            (@($script:RemovalCodeFiles | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object) -join '|') | Should Be ($loaded -join '|')
        }
        It 'takes everything a real session of the organizer wrote as its own: nothing in the test run''s own organizer folder is unknown' {
            # The test run's own organizer folder has had the scans, reports, saved results, testing data, settings backups, hash cache
            # and move records of every test written into it by the organizer's own code.
            $plan = Get-RemovalPlan $script:AppRoot
            $plan.Refusal | Should BeNullOrEmpty
            ($plan.Unknown | Sort-Object) -join '|' | Should BeNullOrEmpty
            $plan.Files.Count | Should BeGreaterThan 15
        }
        It 'refuses when a move to another drive was cut off, even if the organizer did not know' {
            $m = & $cNew
            [IO.File]::WriteAllText((Join-Path $m.Folder 'Data\moving.json'), '{}')
            $before = & $cCount $m.Folder
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'refused'
            [IO.File]::ReadAllText($m.Message) | Should Match 'cut off'
            (& $cCount $m.Folder) | Should Be $before
        }
        It 'stays open and cleans up when the remover cannot start' {
            $m = & $cNew
            $script:TestingCopy = $m.Record
            [void][IO.Directory]::CreateDirectory($m.Tmp)
            # A program that ends at once stands in for a remover that an execution policy or a virus scanner stopped.
            $failure = $null
            try { [void](Start-OrganizerRemoval $false @{ Folder = $m.Folder; TempRoot = $m.Tmp; Executable = (Join-Path $env:SystemRoot 'System32\cmd.exe'); Arguments = '/c exit 3' }) } catch { $failure = $_.Exception.Message }
            $failure | Should Match 'ended at once \(exit code 3\)'
            @(Get-ChildItem -LiteralPath $m.Tmp -Force).Count | Should Be 0
            Test-Path -LiteralPath (Join-Path $m.Folder 'src') | Should Be $true
            # The route says so and does not quit: a stand-in for the start that fails.
            function Get-RemovalFolder { return $m.Folder }
            function Start-OrganizerRemoval { throw 'the remover ended at once (exit code 3)' }
            $script:StopServer = $false
            try {
                $response = Get-ApiResponse '/api/quit' 'POST' '{"remove":true,"noData":true}'
                $response.Status | Should Be 409
                $response.Body | Should Match 'could not be started'
                [bool]$script:StopServer | Should Be $false
            } finally { $script:StopServer = $false }
        }
        It 'removes a folder named with brackets, an apostrophe and Cyrillic, from a temp folder with a space in it' {
            $m = & $cNew "Org [2] O'Hara Олена" '' 'tmp with space'
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Folder | Should Be $false
            Test-Path -LiteralPath $m.Outer | Should Be $false
            Test-Path -LiteralPath $m.Message | Should Be $false
            @(Get-ChildItem -LiteralPath $m.Tmp -Force).Count | Should Be 0
        }
        It 'leaves the outer folder when it is not empty or has another name, and says nothing about it' {
            $m = & $cNew
            [IO.File]::WriteAllText((Join-Path $m.Outer 'other.txt'), 'in the outer folder')
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Folder | Should Be $false
            [IO.File]::ReadAllText((Join-Path $m.Outer 'other.txt')) | Should Be 'in the outer folder'
            $m = & $cNew 'File-Organizer-v2-main' 'Some other name'
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'removed'
            Test-Path -LiteralPath $m.Folder | Should Be $false
            Test-Path -LiteralPath $m.Outer | Should Be $true
        }
        It 'says what a cloud file is when it carries the mark of a link, and keeps refusing' {
            (Get-RemovalLinkText 'Data\a.tsv' ([Enum]::ToObject([IO.FileAttributes], 0x400400))) | Should Match 'sync programs such as OneDrive use for files kept online'
            (Get-RemovalLinkText 'Data\a.tsv' ([Enum]::ToObject([IO.FileAttributes], 0x40400))) | Should Match 'treated as a link, so nothing is removed'
            (Get-RemovalLinkText 'Data\J' ([IO.FileAttributes]([int][IO.FileAttributes]::ReparsePoint -bor [int][IO.FileAttributes]::Directory))) | Should Match 'is a link, junction or mount point'
        }
        It 'is not offered for a folder at or under a OneDrive folder (stand-in root), with a reason of its own; a folder elsewhere is not refused for it' {
            $m = & $cNew
            $script:TestingCopy = $m.Record
            function Get-RemovalFolder { return $m.Folder }
            function Get-RemovalOneDriveRoots { return @($m.Root) }
            $offer = Get-OrganizerRemovalOffer $true
            $offer.Available | Should Be $false
            (@($offer.Reasons) -join '|') | Should Match 'This folder is in OneDrive\. The organizer does not remove folders that OneDrive keeps; delete it by hand\.'
            (Get-RemovalPlan $m.Folder '' @() @($m.Folder)).Refusal | Should Match 'is in OneDrive'
            (Get-RemovalPlan $m.Folder '' @() @((Join-Path $m.Root 'elsewhere'))).Refusal | Should BeNullOrEmpty
            # The remover refuses by itself, whatever the organizer said, and nothing is removed.
            $before = & $cCount $m.Folder
            [void](& $cRun $m $false)
            (& $cResult $m).Outcome | Should Be 'refused'
            [IO.File]::ReadAllText($m.Message) | Should Match 'is in OneDrive'
            (& $cCount $m.Folder) | Should Be $before
        }
        It 'does not delete what is a link at the moment of the delete, or sits in one' {
            $m = & $cNew
            $sentinel = Join-Path $m.Root 'Sentinel2'; [void][IO.Directory]::CreateDirectory($sentinel); [IO.File]::WriteAllText((Join-Path $sentinel 'keep.txt'), 'keep')
            $link = Join-Path $m.Folder 'Data\J2'
            try {
                [void](& cmd.exe /c mklink /J ('"' + $link + '"') ('"' + $sentinel + '"'))
                Remove-RemovalItem $link $true 1 10 | Should Be $false
                Remove-RemovalItem (Join-Path $link 'keep.txt') $false 1 10 | Should Be $false
                # A link higher up than the parent is seen too, when the organizer's folder is given.
                [void][IO.Directory]::CreateDirectory((Join-Path $sentinel 'sub')); [IO.File]::WriteAllText((Join-Path $sentinel 'sub\deep.txt'), 'keep')
                Remove-RemovalItem (Join-Path $link 'sub\deep.txt') $false 1 10 $m.Folder | Should Be $false
                [IO.File]::ReadAllText((Join-Path $sentinel 'sub\deep.txt')) | Should Be 'keep'
                [IO.File]::ReadAllText((Join-Path $sentinel 'keep.txt')) | Should Be 'keep'
                Test-Path -LiteralPath $link | Should Be $true
            } finally { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } }
        }
        It 'a copy marked for removal does not start' {
            $result = Invoke-SettingsCase $null $null { param($caseRoot) [IO.File]::WriteAllText((Join-Path $caseRoot 'THIS COPY WAS MARKED FOR REMOVAL.txt'), 'marked') }
            $result.ExitCode | Should Be 1
            $result.Output | Should Match 'marked for removal and does not start'
            Test-Path -LiteralPath (Join-Path $result.Folder 'Data') | Should Be $false
            $script:TestingCopy = $null
        }
    }
    Describe 'Recycle Bin safety: no desktop, the item looked at again at the call, Windows user folders locked' {
        # Nothing here reaches the real Recycle Bin: where a call could, the path is one that is not there, or the Recycle Bin
        # check is stood in for and _to_delete is off.
        $binSafe = Join-Path $runRoot 'bin-safety'
        [void][IO.Directory]::CreateDirectory($binSafe)
        $newPlainFile = { param([string]$Path, [string]$Text) [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)); [IO.File]::WriteAllText($Path, $Text); return $Path }
        It 'sends nothing to the Recycle Bin when the process has no desktop' {
            $savedReader = $script:InteractiveReader; $savedParked = $Settings.UseToDeleteFolder
            $script:InteractiveReader = { $false }; $Settings.UseToDeleteFolder = $false
            try {
                $file = & $newPlainFile (Join-Path $binSafe 'no-desktop\a.txt') 'a'
                $drive = Get-DriveBinEligibility $file 1
                "$($drive.Eligible)|$($drive.Reason)" | Should BeExactly "False|$($script:BinNotInteractiveReason)"
                (Get-RecycleBinEligibility $file 1).Eligible | Should Be $false
                $sent = Send-ToBinOrParked $file $false 1 'nd'
                $sent.How | Should BeNullOrEmpty
                $sent.Reason | Should Be "$($script:BinNotInteractiveReason), so it could not go to the Recycle Bin"
                Test-Path -LiteralPath $file | Should Be $true
                # The call itself refuses too, whoever skipped the check. The path is not there, so nothing could be sent anyway.
                (Get-ErrorText { Move-ToRecycleBin (Join-Path $binSafe 'no-desktop\not there.txt') $false }) | Should Be $script:BinNotInteractiveReason
            } finally { $script:InteractiveReader = $savedReader; $Settings.UseToDeleteFolder = $savedParked }
        }
        It 'looks at the item again right at the call: a link, a replaced item, a swapped folder, the same item as the copy that stays' {
            $base = Join-Path $binSafe 'again'
            $file = & $newPlainFile "$base\plain\a.txt" 'one'
            $id = Get-PhysicalId $file
            $id | Should Not BeNullOrEmpty
            Get-ErrorText { Assert-ItemUnchanged $file $id @() } | Should Be ''
            # Written to again, it is still the same item (a change of content is the hash's to find).
            [IO.File]::WriteAllText($file, 'two')
            Get-ErrorText { Assert-ItemUnchanged $file $id @() } | Should Be ''
            # Replaced by another file of the same name.
            [void](& $newPlainFile "$base\plain\b.txt" 'other')
            [IO.File]::Delete($file); [IO.File]::Move("$base\plain\b.txt", $file)
            Get-ErrorText { Assert-ItemUnchanged $file $id @() } | Should Match '^It is not the item that was checked any more'
            # Gone: with an identity to match, where it is cannot be found again; with none, the Recycle Bin check decides.
            [IO.File]::Delete($file)
            Get-ErrorText { Assert-ItemUnchanged $file $id @() } | Should Match '^where it really is on disk could not be found again'
            # A folder above it swapped for a junction to another folder with a file of the same name.
            [void](& $newPlainFile "$base\swap\a.txt" 'one')
            [void](& $newPlainFile "$base\elsewhere\a.txt" 'one')
            $swapId = Get-PhysicalId "$base\swap\a.txt"
            [IO.Directory]::Move("$base\swap", "$base\swap-old")
            New-Item -ItemType Junction -Path "$base\swap" -Target "$base\elsewhere" | Out-Null
            try {
                Get-ErrorText { Assert-ItemUnchanged "$base\swap\a.txt" $swapId @() } | Should Match '^It is not the item that was checked any more'
                # The junction itself is a link, whatever else is asked.
                Get-ErrorText { Assert-ItemUnchanged "$base\swap" $null @() } | Should Match '^Is a link or junction \(not followed\)'
                # The same item on disk as a copy that stays, reached through the junction.
                Get-ErrorText { Assert-ItemUnchanged "$base\elsewhere\a.txt" $null @("$base\swap\a.txt") } | Should Match '^ALIAS'
            } finally { if (Test-Path -LiteralPath "$base\swap") { [IO.Directory]::Delete("$base\swap") } }
            Test-Path -LiteralPath "$base\elsewhere\a.txt" | Should Be $true
            # A separate copy that stays is fine.
            Get-ErrorText { Assert-ItemUnchanged "$base\elsewhere\a.txt" $null @("$base\swap-old\a.txt") } | Should Be ''
        }
        It 'hashes a big file again a piece at a time, to the same hash as in one go, and closes it when it is let go' {
            $file = & $newPlainFile (Join-Path $binSafe 'slices\big.bin') 'x'
            [IO.File]::WriteAllBytes($file, [byte[]](1..255 * 1200))
            $saved = @($script:RecheckSliceBytes, $script:RecheckChunkBytes)
            $isOpen = { param([string]$Path) try { ([IO.File]::Open($Path, 'Open', 'ReadWrite', 'None')).Dispose(); $false } catch { $true } }
            try {
                $script:RecheckSliceBytes = 0; $script:RecheckChunkBytes = 2048
                $item = @{ Part = $null }
                $watch = [Diagnostics.Stopwatch]::StartNew()
                # A call with no time left reads one piece and says there is more.
                Step-RecheckHash $item $file $watch 0 | Should BeNullOrEmpty
                & $isOpen $file | Should Be $true
                $calls = 1; $hash = $null
                while (-not $hash -and $calls -lt 1000) { $hash = Step-RecheckHash $item $file $watch 0; $calls++ }
                $hash | Should BeExactly (Get-WholeFileHash $file)
                $calls | Should BeGreaterThan 50
                "$($null -eq $item.Part) $(& $isOpen $file)" | Should Be 'True False'
                # Let go in the middle (the removal was stopped): closed.
                [void](Step-RecheckHash $item $file $watch 0)
                & $isOpen $file | Should Be $true
                Close-RecheckPart $item
                "$($null -eq $item.Part) $(& $isOpen $file)" | Should Be 'True False'
                # A file not over the limit is read in one go.
                $script:RecheckSliceBytes = 16MB
                Step-RecheckHash $item $file $watch 0 | Should BeExactly (Get-WholeFileHash $file)
                $null -eq $item.Part | Should Be $true
            } finally { $script:RecheckSliceBytes = $saved[0]; $script:RecheckChunkBytes = $saved[1]; Close-RecheckPart $item }
        }
        It 'hands what was checked to the call on every way to the Recycle Bin, and checks it before Windows is asked' {
            $text = Get-OrganizerSourceText $projectRoot -ScriptsOnly
            $text | Should Match ([regex]::Escape('Id = $itemId'))
            $text | Should Match ([regex]::Escape('Send-ToBinOrParked $path $isFolder $member.Size $job.Stamp $item.Id @($plan.Path)'))
            $text | Should Match ([regex]::Escape('Move-ToRecycleBin $file.Path $false $fileId @($keeperOk.Path)'))
            $text | Should Match ([regex]::Escape('Move-ToRecycleBin $path $true $folderId'))
            $text | Should Match ([regex]::Escape('Send-ToBinOrParked $c.Source $c.IsDirectory $c.Expected $c.Stamp $c.SourceId @($c.Target)'))
            $text | Should Match ([regex]::Escape('SourceId = (Get-PhysicalId $Source)'))
            $move = [regex]::Match($text, '(?s)function Move-ToRecycleBin\(.*?\n\}\r?\n').Value
            $send = [regex]::Match($text, '(?s)function Send-ToBinOrParked\(.*?\n\}\r?\n').Value
            $move.IndexOf('Assert-ItemUnchanged') | Should BeGreaterThan 0
            $move.IndexOf('Test-BinSessionInteractive') | Should BeGreaterThan $move.IndexOf('Assert-ItemUnchanged')
            $move.IndexOf('::DeleteFile') | Should BeGreaterThan $move.IndexOf('Test-BinSessionInteractive')
            $move.IndexOf('::DeleteDirectory') | Should BeGreaterThan $move.IndexOf('Test-BinSessionInteractive')
            $send.IndexOf('Assert-ItemUnchanged') | Should BeGreaterThan 0
            $send.IndexOf('Assert-ItemUnchanged') | Should BeGreaterThan $send.IndexOf('Get-RecycleBinEligibility')
            $send.IndexOf('Test-BinSessionInteractive') | Should BeGreaterThan $send.IndexOf('Assert-ItemUnchanged')
        }
        It 'locks a whole Windows user folder, and a folder that holds one, against removal; what is inside stays removable' {
            $savedFolders = $script:UserFolders
            $home1 = 'R:\Locked-Home\me'
            $script:UserFolders = New-Object 'System.Collections.Generic.List[string]'
            foreach ($folder in $home1, "$home1\Documents", "$home1\Pictures", "$home1\Downloads") { [void]$script:UserFolders.Add($folder) }
            try {
                foreach ($folder in "$home1\Documents", "$home1\Pictures", $home1, 'R:\Locked-Home') {
                    Get-LockReason $folder $true | Should Match '^a Windows user folder \(or holds one\): never removed as a whole'
                    Get-ProtectionReason $folder $true @() $true | Should Match '^Is a Windows user folder'
                }
                # Inside one, a file or a folder is still an ordinary item; and a file with such a name is not a folder.
                [string](Get-LockReason "$home1\Documents\Trip" $true) | Should Not Match 'Windows user folder'
                [string](Get-LockReason "$home1\Documents\Trip\a.jpg" $false) | Should Not Match 'Windows user folder'
                [string](Get-LockReason "$home1\Documents" $false) | Should Not Match 'Windows user folder'
                [string](Get-ProtectionReason "$home1\Documents\Trip" $true @() $true) | Should Not Match 'Windows user folder'
                # Moves and scans keep their own rule: only a removal asks.
                [string](Get-ProtectionReason "$home1\Documents" $true @() $false) | Should Not Match 'Windows user folder'
                # With no scan yet (results saved before a restart), Windows' own list is read.
                $script:UserFolders = $null
                Get-LockReason ([Environment]::GetFolderPath('MyDocuments')) $true | Should Match '^a Windows user folder'
            } finally { $script:UserFolders = $savedFolders }
        }
        It 'locks every other account''s profile in the running Windows'' Users folder the same way, and no old copy of one on another drive' {
            $savedFolders = $script:UserFolders; $savedUsers = $script:UsersFolderReader; $savedProfiles = $script:UserProfileReader
            $users = 'R:\Locked-Users'
            $script:UserFolders = New-Object 'System.Collections.Generic.List[string]'
            [void]$script:UserFolders.Add('R:\Locked-Home\me')
            $script:UsersFolderReader = { 'R:\Locked-Users' }
            $script:UserProfileReader = { param($folder) @("$folder\alice", "$folder\Public", "$folder\Default") }
            $script:UsersFolderCache = $null; $script:OtherProfileCache = $null
            try {
                # Another profile, its standard folders, Public and Default, and the Users folder that holds them: locked.
                foreach ($folder in "$users\alice", "$users\alice\Documents", "$users\alice\Desktop", "$users\alice\Downloads", "$users\alice\Music", "$users\alice\Pictures", "$users\alice\Videos", "$users\Public", "$users\Public\Desktop", "$users\Default", $users, 'R:\') {
                    Get-LockReason $folder $true | Should Match '^a Windows user folder \(or holds one\): never removed as a whole'
                    Get-ProtectionReason $folder $true @() $true | Should Match '^Is a Windows user folder'
                }
                # Inside them, a folder that is not one of the standard ones, a file named like one, and a move: ordinary.
                foreach ($folder in "$users\alice\Documents\Trip", "$users\alice\Other", "$users\alice\AppData2", "$users\Public\Documents\Shared") {
                    [string](Get-LockReason $folder $true) | Should Not Match 'Windows user folder'
                    [string](Get-ProtectionReason $folder $true @() $true) | Should Not Match 'Windows user folder'
                }
                [string](Get-LockReason "$users\alice\Documents" $false) | Should Not Match 'Windows user folder'
                [string](Get-ProtectionReason "$users\alice\Documents" $true @() $false) | Should Not Match 'Windows user folder'
                # An old copy of a Users folder on another drive is not the running Windows' Users folder.
                $oldUsers = 'J:\' + 'Users'
                foreach ($folder in $oldUsers, "$oldUsers\alice", "$oldUsers\alice\Documents", "$oldUsers\Public") {
                    [string](Get-LockReason $folder $true) | Should Not Match 'Windows user folder'
                    [string](Get-ProtectionReason $folder $true @() $true) | Should Not Match 'Windows user folder'
                }
                # A Users folder that is a whole drive is not taken for one: nothing on that drive is locked by it.
                $script:UsersFolderReader = { 'D:\' }; $script:UsersFolderCache = $null; $script:OtherProfileCache = $null
                [string](Get-LockReason 'D:\Photos' $true) | Should Not Match 'Windows user folder'
                [string](Get-LockReason 'D:\Photos\Documents' $true) | Should Not Match 'Windows user folder'
            } finally { $script:UserFolders = $savedFolders; $script:UsersFolderReader = $savedUsers; $script:UserProfileReader = $savedProfiles; $script:UsersFolderCache = $null; $script:OtherProfileCache = $null }
        }
    }
    Describe 'Photo review (Visual compare): identical photos as pictures the organizer makes, asked for by number; the ticks shared; the server stays while a review tab is open' {
        Add-Type -AssemblyName PresentationCore, WindowsBase
        # Made-up photos, made here and now (no picture is kept in the repository): four coloured quarters, red and green
        # above, blue and white below, so a test can see which way up a picture came out. $Tint makes another photo that
        # looks the same (another file).
        function New-QuarterPhoto([string]$Format, [int]$Orientation = 1, [int]$Tint = 0) {
            $width = 64; $height = 48; $stride = $width * 3
            $pixels = New-Object byte[] ($stride * $height)
            for ($y = 0; $y -lt $height; $y++) {
                for ($x = 0; $x -lt $width; $x++) {
                    $bgr = if ($y -lt $height / 2) { if ($x -lt $width / 2) { 0, 0, 255 } else { 0, 255, 0 } } elseif ($x -lt $width / 2) { 255, 0, 0 } else { 255, 255, 255 }
                    $i = $y * $stride + $x * 3; $pixels[$i] = $bgr[0]; $pixels[$i + 1] = $bgr[1]; $pixels[$i + 2] = $bgr[2]
                }
            }
            $pixels[0] = [byte]$Tint
            $bitmap = [Windows.Media.Imaging.BitmapSource]::Create($width, $height, 96, 96, [Windows.Media.PixelFormats]::Bgr24, $null, $pixels, $stride)
            $encoder = switch ($Format) {
                'jpg' { New-Object Windows.Media.Imaging.JpegBitmapEncoder } 'png' { New-Object Windows.Media.Imaging.PngBitmapEncoder } 'gif' { New-Object Windows.Media.Imaging.GifBitmapEncoder }
                'bmp' { New-Object Windows.Media.Imaging.BmpBitmapEncoder } 'tif' { New-Object Windows.Media.Imaging.TiffBitmapEncoder }
            }
            if ($Format -eq 'jpg') { $encoder.QualityLevel = 100 }
            $metadata = $null
            if ($Orientation -gt 1) { $metadata = New-Object Windows.Media.Imaging.BitmapMetadata 'jpg'; $metadata.SetQuery('/app1/ifd/{ushort=274}', [uint16]$Orientation) }
            $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap, $null, $metadata, $null))
            $stream = New-Object IO.MemoryStream
            $encoder.Save($stream)
            return , $stream.ToArray()
        }
        # The size of a picture and the colour of its four corners: top left, top right, bottom left, bottom right.
        function Get-PictureCorners([byte[]]$Jpeg) {
            $decoder = [Windows.Media.Imaging.BitmapDecoder]::Create((New-Object IO.MemoryStream (, $Jpeg)), [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $frame = New-Object Windows.Media.Imaging.FormatConvertedBitmap $decoder.Frames[0], ([Windows.Media.PixelFormats]::Bgr24), $null, 0
            $width = $frame.PixelWidth; $height = $frame.PixelHeight; $stride = $width * 3
            $pixels = New-Object byte[] ($stride * $height)
            $frame.CopyPixels($pixels, $stride, 0)
            $corners = foreach ($at in @(@(4, 4), @(($width - 5), 4), @(4, ($height - 5)), @(($width - 5), ($height - 5)))) {
                $i = $at[1] * $stride + $at[0] * 3; $b = $pixels[$i]; $g = $pixels[$i + 1]; $r = $pixels[$i + 2]
                if ($r -gt 180 -and $g -gt 180 -and $b -gt 180) { 'W' } elseif ($r -gt 180) { 'R' } elseif ($g -gt 180) { 'G' } elseif ($b -gt 180) { 'B' } else { '?' }
            }
            return "$width x $height " + (@($corners) -join '')
        }
        # The fixture: a pair of folders sharing two photos (one turned by its EXIF, one PNG), a GIF in three folders, a
        # HEIC Windows cannot read in two, a PDF in two (no photo), and two photo sets sharing one photo (view only).
        $photoRoot = Join-Path $runRoot 'photo-review'
        function Write-TestPhoto([string]$Relative, [byte[]]$Bytes) {
            $path = Join-Path $photoRoot $Relative
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            [IO.File]::WriteAllBytes($path, $Bytes)
        }
        $turned = New-QuarterPhoto 'jpg' 6
        $png = New-QuarterPhoto 'png'
        $gif = New-QuarterPhoto 'gif'
        $shared = New-QuarterPhoto 'jpg' 1 40
        foreach ($folder in 'Камера Остапа', 'Копії Остапа') { Write-TestPhoto "$folder\IMG_1.jpg" $turned; Write-TestPhoto "$folder\IMG_2.png" $png }
        New-TreeFile $photoRoot 'Камера Остапа\нотатки.txt' 7001; New-TreeFile $photoRoot 'Копії Остапа\інше.txt' 7002
        $seed = 7010
        foreach ($folder in 'Різне', 'Інше', 'Ще') { Write-TestPhoto "$folder\kit.gif" $gif; New-TreeFile $photoRoot "$folder\$folder.txt" ($seed++) }
        New-TreeFile $photoRoot 'Різне\Мушля.heic' 7020; New-TreeFile $photoRoot 'Ще\Мушля.heic' 7020
        New-TreeFile $photoRoot 'Різне\Звіт Остапа.pdf' 7030; New-TreeFile $photoRoot 'Інше\Звіт Остапа.pdf' 7030
        $seed = 7100
        foreach ($set in 'Весілля Зоряни 2019', 'Родина Остапа 2020') { Write-TestPhoto "$set\Спільне.jpg" $shared; foreach ($k in 1..3) { New-TreeFile $photoRoot "$set\Кадр $k.jpg" ($seed++) } }
        # Its drive letter is taken only while this Describe runs (as for the cloud providers').
        $photoDrive = "$(Get-FreeDriveLetter):"
        [void](& subst.exe $photoDrive $photoRoot)
        $script:PhotoTestDrive = $photoDrive
        $photoTable = { (Get-ApiResponse '/api/photos' 'GET' '').Body | ConvertFrom-Json }
        $copyOf = { param([string]$Path) foreach ($row in @((& $photoTable).Groups)) { foreach ($member in @($row.Members)) { if ($member.Path -eq $Path) { return $member } } } }

        It 'lists the groups of identical photos, each copy with a number; copies in two photo sets are a row of their own between units, view only' {
            Invoke-TestScan @("$photoDrive\")
            $table = & $photoTable
            $table.Rv | Should Not BeNullOrEmpty
            (@($table.Groups | ForEach-Object { $_.Members[0].Name } | Sort-Object) -join '|') | Should Be ((@('IMG_1.jpg', 'IMG_2.png', 'kit.gif', 'Мушля.heic', 'Спільне.jpg') | Sort-Object) -join '|')
            (@($table.Groups | ForEach-Object { $_.Members } | ForEach-Object { [int]$_.Pid } | Sort-Object) -join ',') | Should Be ((0..10) -join ',')
            @(@($table.Groups | Where-Object { $_.Members[0].Name -eq 'kit.gif' })[0].Members).Count | Should Be 3
            $sets = @($table.Groups | Where-Object { $_.Between })
            $sets.Count | Should Be 1
            $sets[0].Members[0].Name | Should Be 'Спільне.jpg'
            @($sets[0].Members | Where-Object { $_.Locked -and -not $_.Delete -and $_.Unit -eq 'Photos' -and $_.LockReason -match 'photo set' }).Count | Should Be 2
            # In the results: never under a pair of folders, in the section between units, nothing to remove (before,
            # such a group was only counted in the log).
            $row = @($script:DupGroups | Where-Object { $_.Kind -eq 'files' -and @($_.Members | Where-Object { $_.Name -eq 'Спільне.jpg' }).Count })[0]
            $row.PhotoSets | Should Be $true
            $row.Parent | Should BeNullOrEmpty
            Test-BetweenUnits $row | Should Be $true
            ((Get-OrganizerState).DupSummary.Between -ge 1) | Should Be $true
            @($row.Members | Where-Object { $_.Delete }).Count | Should Be 0
        }
        It 'makes every picture itself: a new JPEG turned as its EXIF says, never the file''s own bytes, by version and number only' {
            $table = & $photoTable
            $first = & $copyOf "$photoDrive\Камера Остапа\IMG_1.jpg"
            $script:OpenedFiles = New-Object 'System.Collections.Generic.List[string]'
            try {
                $reply = Get-ApiResponse "/photo/$($table.Rv)/$($first.Pid)/thumb" 'GET' ''
                $reply.Status | Should Be 200
                $reply.Type | Should Be 'image/jpeg'
                $reply.Policy | Should Be "default-src 'none'; sandbox"
                ($reply.Body -is [byte[]]) | Should Be $true
                ('{0:X2}{1:X2}' -f $reply.Body[0], $reply.Body[1]) | Should Be 'FFD8'
                ([Convert]::ToBase64String($reply.Body) -eq [Convert]::ToBase64String($turned)) | Should Be $false
                Get-PictureCorners $reply.Body | Should Be '48 x 64 BRWG'
                # Kept in memory: asked again, the photo is not read again.
                [void](Get-ApiResponse "/photo/$($table.Rv)/$($first.Pid)/thumb" 'GET' '')
                $script:OpenedFiles.Count | Should Be 1
            } finally { $script:OpenedFiles = $null }
            # Every EXIF orientation, and the other formats Windows reads.
            $expected = @{ 1 = '64 x 48 RGBW'; 2 = '64 x 48 GRWB'; 3 = '64 x 48 WBGR'; 4 = '64 x 48 BWRG'; 5 = '48 x 64 RBGW'; 6 = '48 x 64 BRWG'; 7 = '48 x 64 WGBR'; 8 = '48 x 64 GWRB' }
            foreach ($orientation in 1..8) {
                $picture = ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto 'jpg' $orientation))) 320 80
                "$orientation $(Get-PictureCorners $picture.Bytes)" | Should Be "$orientation $($expected[$orientation])"
            }
            foreach ($format in 'png', 'gif', 'bmp', 'tif') {
                $picture = ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto $format))) 320 80
                "$format $(Get-PictureCorners $picture.Bytes) $('{0:X2}{1:X2}' -f $picture.Bytes[0], $picture.Bytes[1])" | Should Be "$format 64 x 48 RGBW FFD8"
            }
            # The decoder is chosen by what the file is inside (Windows' own five), never by its name or by Windows' own
            # search for one: a PNG named .jpg is read as a PNG. HEIC, WebP and RAW photos are never decoded here.
            $kinds = foreach ($format in 'jpg', 'png', 'gif', 'bmp', 'tif') { Get-PhotoKind (New-Object IO.MemoryStream (, (New-QuarterPhoto $format))) '.jpg' }
            (@($kinds) -join ' ') | Should Be 'Jpeg Png Gif Bmp Tiff'
            Get-PictureCorners (ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto 'png'))) 320 80 '.jpg').Bytes | Should Be '64 x 48 RGBW'
            (Get-ErrorText { [void](ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto 'jpg'))) 320 80 '.HEIC') }) | Should Be 'Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this HEIC photo in the photo app'
            (Get-ErrorText { [void](ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto 'tif'))) 320 80 '.cr2') }) | Should Be 'Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this CR2 photo in the photo app'
            Get-PhotoDecoderRefusal ([pscustomobject]@{ CodecInfo = [pscustomobject]@{ Author = 'Another maker'; FriendlyName = 'Their decoder' } }) | Should Be "only Windows' own picture decoders are used, and Windows gave another one (Their decoder, by Another maker)"
            # A copy changed since the scan gets no small picture (its tile would show the new photo under the scan's
            # mark); the large view shows it, and says it changed. A copy gone since: no picture, said plainly.
            $kit = & $copyOf "$photoDrive\Ще\kit.gif"
            $savedTime = [IO.File]::GetLastWriteTimeUtc($kit.Path)
            try {
                [IO.File]::SetLastWriteTimeUtc($kit.Path, $savedTime.AddHours(1))
                ((Get-ApiResponse "/photo/$($table.Rv)/$($kit.Pid)/thumb" 'GET' '').Body | ConvertFrom-Json).Error | Should Be 'No preview: it changed since the scan; scan again to compare it.'
                (Get-ApiResponse "/photo/$($table.Rv)/$($kit.Pid)/view" 'GET' '').Status | Should Be 200
                ((Get-ApiResponse "/api/photo-info/$($table.Rv)/$($kit.Pid)" 'GET' '').Body | ConvertFrom-Json).Changed | Should Be $true
            } finally { [IO.File]::SetLastWriteTimeUtc($kit.Path, $savedTime) }
            (Get-ApiResponse "/photo/$($table.Rv)/$($kit.Pid)/thumb" 'GET' '').Status | Should Be 200
            [IO.File]::Move($kit.Path, "$($kit.Path).away")
            try {
                ((Get-ApiResponse "/photo/$($table.Rv)/$($kit.Pid)/view" 'GET' '').Body | ConvertFrom-Json).Error | Should Be 'No preview: it is no longer there.'
                ((Get-ApiResponse "/api/photo-info/$($table.Rv)/$($kit.Pid)" 'GET' '').Body | ConvertFrom-Json).Problem | Should Be 'it is no longer there'
            } finally { [IO.File]::Move("$($kit.Path).away", $kit.Path) }
            # The large ones are logged: the friend looked at that photo.
            $png = & $copyOf "$photoDrive\Камера Остапа\IMG_2.png"
            foreach ($kind in 'view', 'full') { "$kind $((Get-ApiResponse "/photo/$($table.Rv)/$($png.Pid)/$kind" 'GET' '').Status)" | Should Be "$kind 200" }
            # The decoders' memory is given back at once after each large view, and after every 50 small pictures made.
            $script:PhotoMadeSinceCleanup | Should Be 0
            foreach ($n in 1..49) { Clear-PhotoWork $false }
            $script:PhotoMadeSinceCleanup | Should Be 49
            Clear-PhotoWork $false
            $script:PhotoMadeSinceCleanup | Should Be 0
            Clear-PhotoWork $false; Clear-PhotoWork $true
            $script:PhotoMadeSinceCleanup | Should Be 0
            [IO.File]::ReadAllText($script:LogPath) | Should Match ([regex]::Escape("Photo review: shown full size: $photoDrive\Камера Остапа\IMG_2.png"))
            # Another version of the results, another number, another kind or a path: no picture.
            $stale = Get-ApiResponse "/photo/$($table.Rv + 1)/$($first.Pid)/thumb" 'GET' ''
            $stale.Status | Should Be 409
            ($stale.Body | ConvertFrom-Json).Stale | Should Be $true
            (Get-ApiResponse "/photo/$($table.Rv)/999999/thumb" 'GET' '').Status | Should Be 404
            # Another spelling of the kind, or digits of another script (\d would take them, and they could not be read as
            # a number): no route either, never a second entry in the picture cache or an error.
            $otherOne = [string][char]0x0661
            foreach ($route in "/photo/$($table.Rv)/$($first.Pid)/original", "/photo/$($table.Rv)/-1/thumb", "/photo/$($table.Rv)/$($first.Pid)/thumb/x", "/photo/$photoDrive/Камера Остапа/IMG_1.jpg", "/api/photo-info/$($table.Rv)/x",
                "/photo/$($table.Rv)/$($first.Pid)/THUMB", "/photo/$($table.Rv)/$($first.Pid)/View", "/photo/$($table.Rv)/$otherOne/thumb", "/api/photo-info/$otherOne/$($first.Pid)", "/api/ticks/$otherOne", "/api/photo-ticks/$otherOne") {
                "$route $((Get-ApiResponse $route 'GET' '').Status)" | Should Be "$route 404"
            }
            $info = (Get-ApiResponse "/api/photo-info/$($table.Rv)/$($first.Pid)" 'GET' '').Body | ConvertFrom-Json
            "$($info.Width) x $($info.Height) $($info.Changed) $($info.Problem)" | Should Be '48 x 64 False '
        }
        It 'shows no preview, with the reason, for a photo Windows cannot read, remembers why, and refuses pictures too large' {
            $table = & $photoTable
            $heic = & $copyOf "$photoDrive\Різне\Мушля.heic"
            $script:OpenedFiles = New-Object 'System.Collections.Generic.List[string]'
            try {
                $reply = Get-ApiResponse "/photo/$($table.Rv)/$($heic.Pid)/thumb" 'GET' ''
                $reply.Status | Should Be 422
                ($reply.Body | ConvertFrom-Json).Error | Should Be 'No preview: Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this HEIC photo in the photo app.'
                # Its large view, asked twice (the page asks again for the reason): one log line.
                foreach ($time in 1, 2) { (Get-ApiResponse "/photo/$($table.Rv)/$($heic.Pid)/view" 'GET' '').Status | Should Be 422 }
                # Never opened: there is nothing here that could read it.
                $script:OpenedFiles.Count | Should Be 0
            } finally { $script:OpenedFiles = $null }
            $logLine = "Photo review: not shown (Visual compare shows JPEG, PNG, GIF, BMP and TIFF photos; open this HEIC photo in the photo app): $($heic.Path)"
            ([regex]::Matches([IO.File]::ReadAllText($script:LogPath), [regex]::Escape($logLine))).Count | Should Be 1
            # Not a picture of the five kinds at all: no bytes, a few, and a web page named .jpg.
            $notPictures = @((New-Object byte[] 0), [byte[]](1..200 | ForEach-Object { [byte]($_ * 7 % 256) }), [Text.Encoding]::UTF8.GetBytes('<html><script>alert(1)</script></html>'))
            foreach ($bytes in $notPictures) {
                (Get-ErrorText { [void](ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, [byte[]]$bytes)) 320 80) }) | Should Be 'it is not a JPEG, PNG, GIF, BMP or TIFF picture inside, the kinds Visual compare shows'
            }
            # A broken JPEG: what Windows' decoder says, wherever it fails.
            (Get-ErrorText { [void](ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, [byte[]](0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5))) 320 80) }) | Should Match '^Windows could not read it as a picture \('
            $savedPixels = $script:PhotoMaxPixels; $savedBytes = $script:PhotoMaxBytes
            try {
                $script:PhotoMaxPixels = 1000
                (Get-ErrorText { [void](ConvertTo-PhotoJpeg (New-Object IO.MemoryStream (, (New-QuarterPhoto 'png'))) 320 80) }) | Should Be 'it has 0 megapixels, too large to show here'
                $script:PhotoMaxBytes = 100
                (Get-ErrorText { (Open-PhotoFile "$photoDrive\Камера Остапа\IMG_2.png").Dispose() }) | Should Match 'too large to show here$'
            } finally { $script:PhotoMaxPixels = $savedPixels; $script:PhotoMaxBytes = $savedBytes }
        }
        It 'never reads an online-only photo, nor one through a link or junction, and checks where the open handle really leads' {
            $table = & $photoTable
            $png = & $copyOf "$photoDrive\Копії Остапа\IMG_2.png"
            [IO.File]::SetAttributes($png.Path, [IO.FileAttributes]::Offline)
            $script:OpenedFiles = New-Object 'System.Collections.Generic.List[string]'
            $script:ShellRunner = { param($How, $Path) throw 'must not run' }
            try {
                $reply = Get-ApiResponse "/photo/$($table.Rv)/$($png.Pid)/thumb" 'GET' ''
                $reply.Status | Should Be 422
                ($reply.Body | ConvertFrom-Json).Error | Should Match 'online-only'
                ((Invoke-PhotoOpen ([pscustomobject]@{ rv = $table.Rv; pid = $png.Pid; how = 'folder' })).Body | ConvertFrom-Json).Error | Should Match '^Not shown in File Explorer: it is online-only'
                ((Get-ApiResponse "/api/photo-info/$($table.Rv)/$($png.Pid)" 'GET' '').Body | ConvertFrom-Json).Problem | Should Match 'online-only'
                $script:OpenedFiles.Count | Should Be 0
            } finally { [IO.File]::SetAttributes($png.Path, [IO.FileAttributes]::Normal); $script:OpenedFiles = $null }
            # The folder of a copy swapped for a junction to it after the scan.
            $img = & $copyOf "$photoDrive\Копії Остапа\IMG_1.jpg"
            $junction = Join-Path $photoRoot 'Копії Остапа'
            $real = Join-Path $photoRoot 'Копії Остапа (справжні)'
            [IO.Directory]::Move($junction, $real)
            [void](New-Item -ItemType Junction -Path $junction -Target $real)
            try {
                Get-PathKind "$photoDrive\Копії Остапа" | Should Be 'link'
                (Get-ApiResponse "/photo/$($table.Rv)/$($img.Pid)/thumb" 'GET' '').Body | ConvertFrom-Json | ForEach-Object { $_.Error } | Should Match '^No preview: the way to it leads through a link or junction'
                ((Invoke-PhotoOpen ([pscustomobject]@{ rv = $table.Rv; pid = $img.Pid; how = 'folder' })).Body | ConvertFrom-Json).Error | Should Match '^Not shown in File Explorer: the way to it leads through a link or junction'
                # The open itself checks too: its handle leads to the folder the junction points to, not to the path given.
                $why = $null
                [OrganizerPhysical]::OpenReadExact($img.Path, [ref]$why) | Should BeNullOrEmpty
                $why | Should Match '^the path leads elsewhere on disk now \('
            } finally {
                # The junction is removed on its own, never with what it points to; then the folder is put back.
                if (Test-Path -LiteralPath $junction) { [IO.Directory]::Delete($junction) }
                [IO.Directory]::Move($real, $junction)
                $script:ShellRunner = $null
            }
            $why = $null
            $stream = [OrganizerPhysical]::OpenReadExact($img.Path, [ref]$why)
            $stream | Should Not BeNullOrEmpty
            $stream.Dispose()
            $saved = $script:PhysicalLookupError
            try { $script:PhysicalLookupError = 'stand-in'; Get-PhotoRefusal $img.Path | Should Be 'the real-path lookup is not available' } finally { $script:PhysicalLookupError = $saved }
            Get-PhotoRefusal "$photoDrive\Різне\Звіт Остапа.pdf" | Should Be 'it is not a photo'
            # A drive letter stands for what QueryDosDevice says: a folder (subst) or a network share (a mapped drive), so
            # the open handle's real path is compared with that; a drive of its own is compared as it is.
            $targets = foreach ($device in '\??\C:\Фото\', '\??\UNC\server\share', '\Device\LanmanRedirector\;Z:0000000000012345\server\share', '\Device\Mup\;LanmanRedirector\;Z:00000000000abc\nas\photos\', '\Device\HarddiskVolume3', '') { "[$([OrganizerPhysical]::DosTargetToPath($device))]" }
            (@($targets) -join ' ') | Should Be '[C:\Фото] [\\server\share] [\\server\share] [\\nas\photos] [] []'
        }
        It 'shows a photo in File Explorer or opens it in its app, never runs it, refuses when unsure, waits while work runs, and logs each' {
            $table = & $photoTable
            $one = & $copyOf "$photoDrive\Камера Остапа\IMG_1.jpg"
            # The reply as the page reads it: its body, with the status.
            $open = { param([string]$How, $Rv = $table.Rv) $reply = Invoke-PhotoOpen ([pscustomobject]@{ rv = $Rv; pid = $one.Pid; how = $How }); $body = $reply.Body | ConvertFrom-Json; $body | Add-Member -NotePropertyName Status -NotePropertyValue $reply.Status; $body }
            Get-ExplorerSelectArgument 'Z:\Фото з відпустки\IMG 1.jpg' | Should BeExactly '/select,"Z:\Фото з відпустки\IMG 1.jpg"'
            $script:PhotoRan = New-Object 'System.Collections.Generic.List[string]'
            # While Windows is asked, the photo checked is held: it cannot be renamed (or swapped for a link).
            $script:ShellRunner = {
                param($How, $Path)
                $state = 'held'
                try { [IO.File]::Move($Path, "$Path.moved"); [IO.File]::Move("$Path.moved", $Path); $state = 'movable' } catch {}
                [void]$script:PhotoRan.Add("$How $Path $state")
            }
            $savedPathExt = $env:PATHEXT
            try {
                $script:AssociationReader = { param($Extension, $AppId) if ($AppId) { $null } else { '"C:\Program Files\Viewer\view.exe" "%1"' } }
                (& $open 'app').ok | Should Be $true
                (& $open 'folder').ok | Should Be $true
                (@($script:PhotoRan) -join '|') | Should Be "app $($one.Path) held|folder $($one.Path) held"
                foreach ($command in '"%1" /show', '%1', '"%L"', '%0 -x') {
                    $script:AssociationReader = { param($Extension, $AppId) if ($AppId) { $null } else { $command } }.GetNewClosure()
                    "$command $((& $open 'app').Error)" | Should Be "$command Not opened: the app set for .jpg files is the file itself."
                }
                $script:AssociationReader = { param($Extension, $AppId) $null }
                (& $open 'app').Error | Should Be 'Not opened: Windows has no app set for .jpg files.'
                # A Store app (Photos): no command, an app id.
                $script:AssociationReader = { param($Extension, $AppId) if ($AppId) { 'AppX43hnxtbyyps62jhe9sqpdzxn1790zetc' } else { $null } }
                (& $open 'app').ok | Should Be $true
                # A kind of file Windows runs as a program is never opened, whatever app is set.
                $env:PATHEXT = $savedPathExt + ';.JPG'
                (& $open 'app').Error | Should Be 'Not opened: .jpg files are programs on this PC (PATHEXT).'
                $env:PATHEXT = $savedPathExt
                (& $open 'run').Error | Should Be 'Unknown action.'
                # A tab older than the results is told so (409), as for its pictures, and the refusal is logged.
                $stale = & $open 'folder' ($table.Rv + 1)
                "$($stale.Status) $($stale.Stale) $($stale.Error)" | Should Be '409 True The results changed since this page was loaded: reload it.'
                $script:PhotoRan.Count | Should Be 3
                $log = [IO.File]::ReadAllText($script:LogPath)
                foreach ($line in "Photo review: opened in the photo app: $($one.Path)", "Photo review: shown in File Explorer: $($one.Path)",
                    "Photo review: not opened in the photo app (the app set for .jpg files is the file itself): $($one.Path)",
                    "Photo review: not opened in the photo app (.jpg files are programs on this PC (PATHEXT)): $($one.Path)",
                    "Photo review: not shown in File Explorer (The results changed since this page was loaded: reload it): photo $($one.Pid) of an older or busy page") { "$line $($log.Contains($line))" | Should Be "$line True" }
                # A removal running: nothing is read or opened, and the page is told why (503, as for its pictures).
                $script:DedupeJob = [pscustomobject]@{ Phase = 'running' }
                $busy = & $open 'folder'
                "$($busy.Status) $($busy.Busy) $($busy.Error)" | Should Be '503 True Duplicates are being removed: the photo review waits until that finishes.'
                [IO.File]::ReadAllText($script:LogPath).Contains("Photo review: not shown in File Explorer (Duplicates are being removed: the photo review waits until that finishes): photo $($one.Pid) of an older or busy page") | Should Be $true
                (Get-ApiResponse "/photo/$($table.Rv)/$($one.Pid)/thumb" 'GET' '').Status | Should Be 503
                (Get-ApiResponse "/api/photo-info/$($table.Rv)/$($one.Pid)" 'GET' '').Status | Should Be 503
                ((Get-ApiResponse '/api/photo-ping/tabbusy1234' 'GET' '').Body | ConvertFrom-Json).Busy | Should Match 'being removed'
                $script:PhotoRan.Count | Should Be 3
                $script:DedupeJob = $null
                # What Windows is asked to start, both through ShellExecute (no handle of the organizer passed on), and
                # the process object let go at once, also when Windows gives none back.
                $script:ShellRunner = $null
                $script:AssociationReader = { param($Extension, $AppId) if ($AppId) { $null } else { '"C:\Program Files\Viewer\view.exe" "%1"' } }
                $script:PhotoStarted = New-Object 'System.Collections.Generic.List[string]'
                $script:ProcessStarter = {
                    param($Info)
                    $fake = [pscustomobject]@{ Info = "$($Info.FileName)|$($Info.Arguments)|$($Info.Verb)|$($Info.UseShellExecute)" }
                    $fake | Add-Member -MemberType ScriptMethod -Name Dispose -Value { [void]$script:PhotoStarted.Add("disposed $($this.Info)") }
                    $fake
                }
                (& $open 'folder').ok | Should Be $true
                (& $open 'app').ok | Should Be $true
                $explorer = Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
                (@($script:PhotoStarted) -join "`n") | Should Be ((@("disposed $explorer|/select,`"$($one.Path)`"||True", "disposed $($one.Path)||open|True")) -join "`n")
                $script:ProcessStarter = { param($Info) $null }
                (& $open 'app').ok | Should Be $true
            } finally { $env:PATHEXT = $savedPathExt; $script:AssociationReader = $null; $script:ShellRunner = $null; $script:ProcessStarter = $null; $script:DedupeJob = $null; $script:ReviewTabs.Clear() }
        }
        It 'only reads: its routes and the ticks change no row and no version of the results' {
            $table = & $photoTable
            $one = & $copyOf "$photoDrive\Камера Остапа\IMG_2.png"
            [void](Get-ApiResponse '/api/state' 'GET' '')
            $kept = $script:ResultsPartStore
            $version = $script:ResultsVersion
            $ticks = Get-TicksReply
            $empty = ConvertTo-Json -Compress -Depth 4 ([pscustomobject]@{ scanId = $ticks.ScanId; changes = @() })
            $script:ShellRunner = { param($How, $Path) }
            try {
                $calls = @(
                    @('/photos', 'GET', ''), @('/api/photos', 'GET', ''), @("/photo/$($table.Rv)/$($one.Pid)/thumb", 'GET', ''), @("/api/photo-info/$($table.Rv)/$($one.Pid)", 'GET', ''),
                    @('/api/photo-ticks', 'GET', ''), @("/api/ticks/$($ticks.Seq)", 'GET', ''), @('/api/photo-ping/tabread1234', 'GET', ''),
                    @('/api/photo-open', 'POST', (ConvertTo-Json -Compress ([pscustomobject]@{ rv = $table.Rv; pid = $one.Pid; how = 'folder' }))),
                    @('/api/ticks', 'POST', $empty), @('/api/photo-ticks', 'POST', $empty), @('/close-review/tabread1234', 'POST', ''))
                foreach ($call in $calls) {
                    $status = (Get-ApiResponse $call[0] $call[1] $call[2]).Status
                    "$($call[0]): $status $([object]::ReferenceEquals($script:ResultsPartStore, $kept)) $($script:ResultsVersion)" | Should Be "$($call[0]): 200 True $version"
                }
                (Get-ApiResponse '/photos' 'GET' '').Body | Should BeExactly $script:ReviewHtml
            } finally { $script:ShellRunner = $null; $script:ReviewTabs.Clear(); $script:ClosingAt = $null; $script:MainClosed = $false }
        }
        It 'gives the photo table a new version when a copy is locked or kept since, so an open tab reloads; the same results keep their version' {
            $table = & $photoTable
            $one = & $copyOf "$photoDrive\Камера Остапа\IMG_2.png"
            $row = @($script:DupGroups | Where-Object { @($_.Members | Where-Object { $_.Path -eq $one.Path }).Count })[0]
            $member = @($row.Members | Where-Object { $_.Path -eq $one.Path })[0]
            $saved = @{ Locked = $member.Locked; Keep = $member.Keep }
            try {
                Update-ResultsVersion
                (& $photoTable).Rv | Should Be $table.Rv
                $member.Locked = -not $saved.Locked; Update-ResultsVersion
                $locked = & $photoTable
                $locked.Rv | Should Be ($table.Rv + 1)
                @($locked.Groups | ForEach-Object { @($_.Members) } | Where-Object { $_.Pid -eq $one.Pid })[0].Locked | Should Be (-not $saved.Locked)
                # A request made with the version before is told to reload.
                (Get-ApiResponse "/photo/$($table.Rv)/$($one.Pid)/thumb" 'GET' '').Status | Should Be 409
                $member.Locked = $saved.Locked; $member.Keep = -not $saved.Keep; Update-ResultsVersion
                (& $photoTable).Rv | Should Be ($table.Rv + 2)
            } finally { $member.Locked = $saved.Locked; $member.Keep = $saved.Keep; Update-ResultsVersion }
            (& $photoTable).Rv | Should Be ($table.Rv + 3)
        }
        It 'holds the ticks for both tabs: the suggested copies first, never a locked copy, one copy of every group stays; a new scan starts again' {
            $suggestedOf = { @(foreach ($row in @((Get-ResultsPart).Fields.Duplicates)) { foreach ($member in @($row.Members)) { if ($member.Delete -and -not $member.Locked) { [string]$row.Id + '|' + $member.Path } } }) | Sort-Object }
            $suggested = @(& $suggestedOf)
            ($suggested.Count -gt 0) | Should Be $true
            $start = Get-TicksReply
            (@($start.Keys | Sort-Object) -join "`n") | Should Be ($suggested -join "`n")
            (Get-TicksReply $start.Seq).Same | Should Be $true
            $scanId = $start.ScanId
            $post = { param([string]$Route, $Changes, [string]$For = $scanId) (Get-ApiResponse $Route 'POST' (ConvertTo-Json -Compress -Depth 5 ([pscustomobject]@{ scanId = $For; changes = @($Changes) }))).Body | ConvertFrom-Json }
            $change = { param([string]$Key, [bool]$On) [pscustomobject]@{ key = $Key; on = $On } }
            # A locked copy (in a photo set) and a copy not listed are never ticked; nothing changed, the same version.
            $between = @((& $photoTable).Groups | Where-Object { $_.Between })[0]
            $locked = $between.Id + '|' + $between.Members[0].Path
            $reply = & $post '/api/photo-ticks' @((& $change $locked $true), (& $change 'g0|Z:\nowhere.jpg' $true))
            (@($reply.Refused) -join '|') | Should Be "$locked|g0|Z:\nowhere.jpg"
            $reply.Seq | Should Be $start.Seq
            # One copy of every row stays: all three copies of the GIF untick, then tick in order: the last is refused.
            $row = @((& $photoTable).Groups | Where-Object { $_.Members[0].Name -eq 'kit.gif' })[0]
            $keys = @($row.Members | ForEach-Object { $row.Id + '|' + $_.Path })
            $reply = & $post '/api/photo-ticks' @($keys | ForEach-Object { & $change $_ $false })
            $reply.Seq | Should Be ($start.Seq + 1)
            $reply = & $post '/api/photo-ticks' @($keys | ForEach-Object { & $change $_ $true })
            (@($reply.Refused) -join '|') | Should Be $keys[2]
            # (The organizer keeps them as a set: in no order.)
            (@(@($reply.Keys) | Where-Object { $keys -contains $_ } | Sort-Object) -join '|') | Should Be ((@($keys[0], $keys[1]) | Sort-Object) -join '|')
            $seq = $reply.Seq
            $seq | Should Be ($start.Seq + 2)
            # The Duplicates tab's route holds the same ticks: asked with the version it has, only "the same".
            ((Get-ApiResponse "/api/ticks/$seq" 'GET' '').Body | ConvertFrom-Json).Same | Should Be $true
            $reply = & $post '/api/ticks' @(& $change $keys[0] $false)
            @($reply.Keys) -contains $keys[0] | Should Be $false
            $reply.Seq | Should Be ($seq + 1)
            @(((Get-ApiResponse "/api/photo-ticks/$seq" 'GET' '').Body | ConvertFrom-Json).Keys) -contains $keys[0] | Should Be $false
            # Ticks sent for other results are not taken.
            $reply = & $post '/api/photo-ticks' @(& $change $keys[0] $true) 'other'
            $reply.Error | Should Be 'These ticks are for other results: reload the page.'
            @($reply.Keys) -contains $keys[0] | Should Be $false
            # While a scan runs, no ticks are given or taken: its results are not there yet.
            $savedJob = $script:Job
            try {
                $script:Job = @{ Phase = 'hash'; Paused = $false }
                (Get-TicksReply).ScanId | Should Be ''
                (& $post '/api/ticks' @(& $change $keys[0] $true)).Error | Should Be 'A scan is running: ticks wait until it finishes.'
            } finally { $script:Job = $savedJob }
            # A new scan: the ticks start again from the copies it suggests.
            Invoke-TestScan @("$photoDrive\")
            $again = Get-TicksReply
            $again.ScanId | Should Not Be $scanId
            (@($again.Keys | Sort-Object) -join "`n") | Should Be (@(& $suggestedOf) -join "`n")
        }
        It 'keeps running while a review tab is open: closing only the Duplicates tab, or only the review tab, never stops it' {
            $saved = @{ Closing = $script:ClosingAt; Beat = $script:LastHeartbeat; Check = $script:LastStopCheck; Reason = $script:StopReason; Main = $script:MainClosed; Job = $script:Job; Apply = $script:ApplyJob; Dedupe = $script:DedupeJob }
            try {
                $script:Job = $null; $script:ApplyJob = $null; $script:DedupeJob = $null; $script:ReviewTabs.Clear()
                $script:ClosingAt = $null; $script:MainClosed = $false; $script:LastHeartbeat = Get-Date
                # The review tab says it is open; then the Duplicates tab closes.
                [void](Get-ApiResponse '/api/photo-ping/tabone12345' 'GET' '')
                [void](Get-ApiResponse '/close' 'POST' '')
                $script:ClosingAt | Should Not BeNullOrEmpty
                $script:ClosingAt = (Get-Date).AddSeconds(-16)
                Test-SelfStop | Should Be $false
                # The review tab's own requests are no sign the Duplicates tab came back, and they stop nothing.
                foreach ($route in '/api/photos', '/api/photo-ping/tabone12345', '/api/photo-ticks', '/photos') { [void](Get-ApiResponse $route 'GET' '') }
                $script:ClosingAt | Should Not BeNullOrEmpty
                $script:MainClosed | Should Be $true
                Test-SelfStop | Should Be $false
                # The review tab closes too: now the 15 seconds start.
                [void](Get-ApiResponse '/close-review/tabone12345' 'POST' '')
                $script:ReviewTabs.Count | Should Be 0
                (((Get-Date) - $script:ClosingAt).TotalSeconds -lt 5) | Should Be $true
                Test-SelfStop | Should Be $false
                $script:ClosingAt = (Get-Date).AddSeconds(-16)
                Test-SelfStop | Should Be $true
                $script:StopReason | Should Be 'No browser request followed page close; stopping the local server.'
                # With the Duplicates tab open, closing the review tab starts nothing.
                $script:StopReason = $null; $script:ClosingAt = $null; $script:MainClosed = $false
                [void](Get-ApiResponse '/api/photo-ping/tabtwo12345' 'GET' '')
                [void](Get-ApiResponse '/close-review/tabtwo12345' 'POST' '')
                $script:ClosingAt | Should BeNullOrEmpty
                Test-SelfStop | Should Be $false
                # The Duplicates tab loaded again after /close: as before.
                [void](Get-ApiResponse '/close' 'POST' '')
                [void](Get-ApiResponse '/api/state' 'GET' '')
                $script:ClosingAt | Should BeNullOrEmpty
                $script:MainClosed | Should Be $false
                # A review tab not heard from for five minutes is not open any more.
                $script:ReviewTabs['tabold12345'] = (Get-Date).AddMinutes(-6)
                Test-ReviewOpen | Should Be $false
                $script:ReviewTabs['tabold12345'] = Get-Date
                Test-ReviewOpen | Should Be $true
                # The list of review tabs never grows with each page load: a ping forgets the tabs not heard from for five
                # minutes, and at most 50 are kept, the ones heard from last.
                $script:ReviewTabs.Clear()
                foreach ($n in 1..5) { $script:ReviewTabs["tabgone$n"] = (Get-Date).AddMinutes(-6) }
                foreach ($n in 1..60) { [void](Get-ApiResponse "/api/photo-ping/tabpage$('{0:D4}' -f $n)" 'GET' ''); $script:ReviewTabs["tabpage$('{0:D4}' -f $n)"] = (Get-Date).AddSeconds($n - 100) }
                [void](Get-ApiResponse '/api/photo-ping/tablast12345' 'GET' '')
                "$($script:ReviewTabs.Count) $($script:ReviewTabs.ContainsKey('tabgone1')) $($script:ReviewTabs.ContainsKey('tabpage0001')) $($script:ReviewTabs.ContainsKey('tabpage0060')) $($script:ReviewTabs.ContainsKey('tablast12345'))" | Should Be '50 False False True True'
                # An id that is not one: no such route.
                (Get-ApiResponse '/api/photo-ping/x' 'GET' '').Status | Should Be 404
            } finally {
                $script:ReviewTabs.Clear()
                $script:ClosingAt = $saved.Closing; $script:LastHeartbeat = $saved.Beat; $script:LastStopCheck = $saved.Check; $script:StopReason = $saved.Reason; $script:MainClosed = $saved.Main
                $script:Job = $saved.Job; $script:ApplyJob = $saved.Apply; $script:DedupeJob = $saved.Dedupe
            }
        }
        It 'codes the paths of its log lines in the testing zip, in every form a name could be read' {
            # The tests above logged photos shown full size, shown in File Explorer and opened, and refusals with a
            # junction's path in the reason.
            $log = [IO.File]::ReadAllText($script:LogPath)
            foreach ($sentence in 'Photo review: shown full size: ', 'Photo review: shown in File Explorer: ', 'Photo review: opened in the photo app: ', 'Photo review: not opened in the photo app (', "Photo review: not shown in File Explorer (the way to it leads through a link or junction ($photoDrive\Копії Остапа)") {
                "$sentence $($log.Contains($sentence))" | Should Be "$sentence True"
            }
            $texts = Read-ZipTexts (New-TestingDataZip $null).Path
            (Find-NamesInZip $texts @('Камера Остапа', 'Копії Остапа', 'Весілля Зоряни 2019', 'Родина Остапа 2020', 'Мушля', 'Спільне', 'Звіт Остапа', 'Остапа', 'справжні')) -join "`n" | Should Be ''
            $zipLog = (@($texts.Keys | Where-Object { $_ -like 'logs/*' } | ForEach-Object { $texts[$_] })) -join "`n"
            $zipLog | Should Match 'Photo review: shown in File Explorer: [A-Z]:\\[^\r\n]+\.jpg'
            $zipLog | Should Match 'Photo review: shown full size: [A-Z]:\\[^\r\n]+\.png'
            $zipLog | Should Match 'Photo review: not shown in File Explorer \(the way to it leads through a link or junction \([A-Z]:\\'
        }
        It 'shows a whole folder of photos as one row: each photo once, from the folder that stays, 60 at a time; its tick is the row''s own; the same from saved results' {
            # Identical folders (three photos and a note), and a folder inside another: two of its photos are one file
            # twice, so both match one photo there, and the other folder has one photo more. Scanned on their own.
            $albums = "$photoDrive\Альбоми"
            # Six different photos: their tints lie 30 apart, because a JPEG can blur a smaller change away, and two
            # tints then make one file (62 and 63 did, and 64 to 66).
            $frames = @{}
            foreach ($k in 1..6) { $frames[$k] = New-QuarterPhoto 'jpg' 1 (70 + 30 * $k) }
            foreach ($folder in 'Карпати', 'Карпати (2)') { foreach ($k in 1..3) { Write-TestPhoto "Альбоми\$folder\Кадр $k.jpg" $frames[$k] }; New-TreeFile $photoRoot "Альбоми\$folder\опис.txt" 7301 100 }
            Write-TestPhoto 'Альбоми\Море з телефона\Море 1.jpg' $frames[4]; Write-TestPhoto 'Альбоми\Море з телефона\Море 1 (2).jpg' $frames[4]; Write-TestPhoto 'Альбоми\Море з телефона\Море 2.jpg' $frames[5]
            foreach ($k in 4..6) { Write-TestPhoto "Альбоми\Море\Море $($k - 3).jpg" $frames[$k] }
            Invoke-TestScan @($albums)
            $table = & $photoTable
            $same = @($table.Groups | Where-Object { $_.Kind -eq 'folders' }); $inside = @($table.Groups | Where-Object { $_.Kind -eq 'contained' })
            "$($same.Count) $($inside.Count) $(@($table.Groups).Count)" | Should Be '1 1 2'
            $kept = @($same[0].Members | Where-Object { $_.Keep })[0]; $copy = @($same[0].Members | Where-Object { -not $_.Keep })[0]
            "$($same[0].Relation) $($same[0].PhotoCount) $($same[0].OtherCount) $($same[0].Source -eq $kept.Path) $(@($same[0].Members).Count)" | Should Be 'IDENTICAL 3 1 True 2'
            $inner = @($inside[0].Members | Where-Object { $_.Role -eq 'inside' })[0]; $outer = @($inside[0].Members | Where-Object { $_.Role -eq 'container' })[0]
            "$($inside[0].Relation) $($inside[0].PhotoCount) $($inside[0].OtherCount) $($inside[0].OnlyInBCount) $($inner.Path) $($inside[0].Source)" | Should Be "INSIDE 2 0 1 $albums\Море з телефона $albums\Море"
            # On the line only: the photos are asked for when the row is opened.
            @($table.Groups | ForEach-Object { $_.PSObject.Properties.Name } | Where-Object { $_ -in 'Photos', 'Snapshot', 'Matches' }).Count | Should Be 0
            # Each photo numbered once, never one of the folder that goes.
            $entries = (Get-PhotoTable).Entries.ToArray()
            @($entries | Group-Object Path | Where-Object { $_.Count -gt 1 }).Count | Should Be 0
            @($entries | Where-Object { $_.Path.StartsWith($copy.Path + '\') -or $_.Path.StartsWith($inner.Path + '\') }).Count | Should Be 0
            $listOf = { param($Row, [int]$From = 0, [int]$Rv = $table.Rv) $reply = Get-ApiResponse "/api/photo-folder/$Rv/$($Row.Id)/$From" 'GET' ''; [pscustomobject]@{ Status = $reply.Status; Body = ($reply.Body | ConvertFrom-Json) } }
            $list = (& $listOf $same[0]).Body
            (@($list.Photos | ForEach-Object { $_.Path }) -join '|') | Should Be ((1..3 | ForEach-Object { "$($kept.Path)\Кадр $_.jpg" }) -join '|')
            "$($list.Count) $($list.More) $($list.Photos[0].Name) $($list.Photos[0].Location -eq $kept.Path)" | Should Be '3 0 Кадр 1.jpg True'
            (@((& $listOf $inside[0]).Body.Photos | ForEach-Object { $_.Path }) -join '|') | Should Be "$albums\Море\Море 1.jpg|$albums\Море\Море 2.jpg"
            # 60 at a time (two here): the next ones from where the last stopped.
            $savedPage = $script:PhotoFolderPage
            try {
                $script:PhotoFolderPage = 2
                $first = (& $listOf $same[0]).Body; $next = (& $listOf $same[0] 2).Body
                "$(@($first.Photos).Count) $($first.More) $(@($next.Photos).Count) $($next.More) $($next.Photos[0].Name)" | Should Be '2 1 1 0 Кадр 3.jpg'
            } finally { $script:PhotoFolderPage = $savedPage }
            # Another version: reload. A row not listed, a start past the end, another spelling: none. Busy: wait.
            (& $listOf $same[0] 0 ($table.Rv + 1)).Status | Should Be 409
            (& $listOf $same[0] 3).Status | Should Be 404
            $otherOne = [string][char]0x0661
            foreach ($route in "/api/photo-folder/$($table.Rv)/g999999/0", "/api/photo-folder/$($table.Rv)/$($same[0].Id.ToUpperInvariant())/0", "/api/photo-folder/$($table.Rv)/g$otherOne/0", "/api/photo-folder/$($table.Rv)/$($same[0].Id)/-1") {
                "$route $((Get-ApiResponse $route 'GET' '').Status)" | Should Be "$route 404"
            }
            $savedJob = $script:Job
            try { $script:Job = @{ Phase = 'hash'; Paused = $false }; (& $listOf $same[0]).Status | Should Be 503 } finally { $script:Job = $savedJob }
            # A photo of the row is a picture the organizer makes, as for any copy.
            $thumb = Get-ApiResponse "/photo/$($table.Rv)/$($list.Photos[0].Pid)/thumb" 'GET' ''
            "$($thumb.Status) $($thumb.Type)" | Should Be '200 image/jpeg'
            Get-PictureCorners $thumb.Body | Should Match 'RGBW$'
            # The tick of a folder is the row's own key (the Duplicates page's): the folder that keeps the files is never
            # ticked, and one of identical folders stays. Ticks are no new version of the photos.
            $ticks = Get-TicksReply
            $post = { param($Changes) (Get-ApiResponse '/api/photo-ticks' 'POST' (ConvertTo-Json -Compress -Depth 5 ([pscustomobject]@{ scanId = $ticks.ScanId; changes = @($Changes) }))).Body | ConvertFrom-Json }
            $change = { param([string]$Key, [bool]$On) [pscustomobject]@{ key = $Key; on = $On } }
            $innerKey = "$($inside[0].Id)|$($inner.Path)"; $outerKey = "$($inside[0].Id)|$($outer.Path)"; $keptKey = "$($same[0].Id)|$($kept.Path)"; $copyKey = "$($same[0].Id)|$($copy.Path)"
            $reply = & $post @((& $change $outerKey $true), (& $change $innerKey $true))
            "$(@($reply.Refused) -join '|') $(@($reply.Keys) -contains $innerKey)" | Should Be "$outerKey True"
            $reply = & $post @((& $change $copyKey $true), (& $change $keptKey $true))
            "$(@($reply.Refused) -join '|') $(@($reply.Keys) -contains $copyKey)" | Should Be "$keptKey True"
            (& $photoTable).Rv | Should Be $table.Rv
            [void](& $post @((& $change $copyKey (@($ticks.Keys) -contains $copyKey)), (& $change $innerKey (@($ticks.Keys) -contains $innerKey))))
            # The results read again (as after a restart): the same photos, from what the scan saved.
            $listed = { param($Table) @(foreach ($row in @($Table.Groups | Where-Object { $_.Kind })) { foreach ($photo in @((& $listOf $row 0 $Table.Rv).Body.Photos)) { "$($row.Id)|$($photo.Pid)|$($photo.Path)|$($photo.Size)|$($photo.Modified)" } }) -join "`n" }
            $before = & $listed $table
            Import-ScanResults
            # The matches of the folder inside another are read back too, so the removal checks again that the folder that
            # stays still has each of them (before, an empty list read as false and none was read back: none was checked).
            $loaded = @($script:DupGroups | Where-Object { $_.Id -eq $inside[0].Id })[0]
            $plan = Get-KeptCopyPlan $loaded @() @()
            "$($loaded.Matches.Count) $($plan.Ok) $($plan.Checks.Count) $($plan.Path)" | Should Be "3 True 3 $albums\Море"
            $again = & $photoTable
            & $listed $again | Should Be $before
            ($before.Split("`n").Count) | Should Be 5
        }
        [void](& subst.exe $photoDrive /d)
        $script:PhotoTestDrive = $null
    }
    Describe 'The registry keys the protected-roots reading opens are closed right away' {
        $uninstallPaths = @(
            'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
            'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
            'Registry::HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')
        It 'reads the same three values per application as the registry provider does' {
            $checked = 0
            foreach ($path in $uninstallPaths) {
                $entries = Read-UninstallEntries $path
                if ($null -eq $entries) { Test-Path -LiteralPath $path | Should Be $false; continue }
                $providerKeys = @(Get-ChildItem -LiteralPath $path -ErrorAction Stop)
                try {
                    $entries.Count | Should Be $providerKeys.Count
                    for ($i = 0; $i -lt $providerKeys.Count; $i++) {
                        $app = Get-ItemProperty -LiteralPath $providerKeys[$i].PSPath -ErrorAction Stop
                        [string]$entries[$i].InstallLocation | Should BeExactly ([string]$app.InstallLocation)
                        [string]$entries[$i].DisplayIcon | Should BeExactly ([string]$app.DisplayIcon)
                        [string]$entries[$i].UninstallString | Should BeExactly ([string]$app.UninstallString)
                        $checked++
                    }
                } finally { foreach ($key in $providerKeys) { $key.Dispose() } }
            }
            $checked | Should BeGreaterThan 0
        }
        It 'answers $null for a key that does not exist and refuses a path it does not know' {
            (Read-UninstallEntries 'Registry::HKEY_CURRENT_USER\SOFTWARE\Organizer-no-such-key-for-the-test') | Should BeNullOrEmpty
            $threw = $false; try { [void](Read-UninstallEntries 'C:\Windows') } catch { $threw = $true }
            $threw | Should Be $true
        }
        It 'leaves no registry key open behind it, without a garbage collection' {
            [void](Read-UninstallEntries $uninstallPaths[0])
            $me = [Diagnostics.Process]::GetCurrentProcess(); $me.Refresh(); $before = $me.HandleCount
            for ($round = 0; $round -lt 3; $round++) { foreach ($path in $uninstallPaths) { [void](Read-UninstallEntries $path) } }
            $me.Refresh(); $after = $me.HandleCount
            # About 300 per call before: the provider kept one key open per application until a garbage collection.
            ($after - $before) | Should BeLessThan 40
        }
        It 'Get-ProtectedRoots uses it, and a reading that fails still stops with the same message' {
            $source = ${function:Get-ProtectedRoots}.ToString()
            $source | Should Match 'Read-UninstallEntries'
            $source | Should Not Match 'Get-ChildItem'
            $source | Should Not Match 'Get-ItemProperty'
            $saved = ${function:Read-UninstallEntries}
            try {
                function Read-UninstallEntries([string]$RegistryPath) { throw 'access denied (stand-in)' }
                $message = ''; try { [void](Get-ProtectedRoots) } catch { $message = $_.Exception.Message }
                $message | Should Match "^Cannot inspect installed-application registry data safely at 'Registry::HKEY_LOCAL_MACHINE.*Uninstall': access denied \(stand-in\)$"
            } finally { Set-Item -Path function:Read-UninstallEntries -Value $saved }
        }
    }
} finally {
    if (Test-ScanRunning) { Stop-ScanJob }
    [void](& subst.exe "$($fixtureLetter):" /d)
    [void](& subst.exe $gamesDrive /d)
    [void](& subst.exe $organizeDrive /d)
    [void](& subst.exe $protectDrive /d)
    [void](& subst.exe $windowsDrive /d)
    [void](& subst.exe $keepDrive /d)
    [void](& subst.exe $orderDrive /d)
    [void](& subst.exe $moveSrc /d)
    [void](& subst.exe $moveDst /d)
    [void](& subst.exe $tdDrive /d)
    [void](& subst.exe $removeDrive /d)
    [void](& subst.exe $bootDrive /d)
    [void](& subst.exe $bootCopyDrive /d)
    if ($script:CloudTestDrive) { [void](& subst.exe $script:CloudTestDrive /d) }
    if ($script:PhotoTestDrive) { [void](& subst.exe $script:PhotoTestDrive /d) }
    foreach ($oneDriveVariable in $savedOneDriveVariables.Keys) { [Environment]::SetEnvironmentVariable($oneDriveVariable, $savedOneDriveVariables[$oneDriveVariable]) }
}
