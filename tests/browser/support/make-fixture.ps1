param([Parameter(Mandatory)][string]$Root, [switch]$WithTrimmed)
# Makes the made-up files the browser tests scan: real small JPEG pictures, text files and a few mp3 stand-ins.
# Everything is written under $Root only. The same files every time (the random numbers are seeded).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (Test-Path -LiteralPath $Root) { throw "Fixture folder exists: $Root" }
$rnd = New-Object System.Random 4711
function Put([string]$rel, [byte[]]$bytes) {
    $p = Join-Path $Root $rel
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p))
    [IO.File]::WriteAllBytes($p, $bytes)
}
function Text([string]$s) { return ,([Text.Encoding]::UTF8.GetBytes($s)) }
function Photo([int]$seed) {
    $w = 160; $h = 120
    $bmp = New-Object Drawing.Bitmap $w, $h
    $g = [Drawing.Graphics]::FromImage($bmp)
    $r = New-Object System.Random $seed
    for ($k = 0; $k -lt 4; $k++) {
        $c = [Drawing.Color]::FromArgb(255, $r.Next(256), $r.Next(256), $r.Next(256))
        $g.FillRectangle((New-Object Drawing.SolidBrush $c), $r.Next(0, 100), $r.Next(0, 70), $r.Next(30, 100), $r.Next(25, 70))
    }
    $g.Dispose()
    $ms = New-Object IO.MemoryStream
    $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Jpeg)
    $bmp.Dispose()
    return ,$ms.ToArray()
}
# Photo folders: two identical folders (8 photos), a folder inside another (twice), one photo twice in one folder.
for ($i = 1; $i -le 8; $i++) {
    $b = Photo (100 + $i)
    Put "Pictures\Holiday\IMG_$(1000 + $i).jpg" $b
    Put "Pictures\Holiday copy\IMG_$(1000 + $i).jpg" $b
    if ($i -le 3) { Put "Pictures\Phone upload\photo $i.jpg" $b }
}
for ($i = 1; $i -le 4; $i++) { $b = Photo (200 + $i); Put "Pictures\Trip A\t$i.jpg" $b; Put "Pictures\Trip B\t$i copy.jpg" $b }
Put 'Pictures\Trip B\only here.jpg' (Photo 299)
$twin = Photo 399
Put 'Pictures\Misc2\Photo.jpg' $twin
Put ("Pictures\Misc2\" + [string]::new([char[]](0x41A, 0x43E, 0x43F, 0x438, 0x44F)) + ' Photo.jpg') $twin
# 60 more pairs of identical photo folders, so the lists have more than 50 rows.
for ($f = 1; $f -le 60; $f++) {
    for ($i = 1; $i -le 2; $i++) {
        $b = Photo (1000 + $f * 10 + $i)
        Put ('Pictures\Many\Set{0:D2}\p{1}.jpg' -f $f, $i) $b
        Put ('Pictures\Many\Set{0:D2} copy\p{1}.jpg' -f $f, $i) $b
    }
}
# Documents: 20 notes, 12 of them also in Backup.
for ($i = 1; $i -le 20; $i++) {
    $b = Text ("Quarterly note $i" + [Environment]::NewLine + ('lorem ipsum ' * (20 + $i)))
    Put "Documents\Notes\note-$i.txt" $b
    if ($i -le 12) { Put "Backup\Documents\note-$i.txt" $b }
}
# Music stand-ins: an album and its backup.
for ($i = 1; $i -le 6; $i++) { $b = New-Object byte[] (30000 + $i * 11); $rnd.NextBytes($b); Put "Music\Album\track-$i.mp3" $b; Put "Music\Album backup\track-$i.mp3" $b }
# Names that carry a copy mark (older Windows, macOS): the plain name is the one to keep. The marks are built from code
# points, so this file stays plain ASCII. ru = "Kopiya" (Russian), ua = "Kopiya" (Ukrainian), as in "Копия" and "Копія".
$ru = [string]::new([char[]](0x41A, 0x43E, 0x43F, 0x438, 0x44F)); $ruLow = $ru.ToLower()
$ua = [string]::new([char[]](0x41A, 0x43E, 0x43F, 0x456, 0x44F))
$namePairs = @(
    @('report-a.txt', "$ru report-a.txt"),
    @('report-b.txt', "$ru (2) report-b.txt"),
    @('report-c.txt', "$ua report-c.txt"),
    @('report-d.txt', 'Copy (2) of report-d.txt'),
    @('report-e.txt', 'report-e copy 2.txt'),
    @('report-f.txt', "report-f $ruLow 2.txt")
)
$n = 0
foreach ($pair in $namePairs) { $n++; $b = Text ("Copy-name pair $n" + [Environment]::NewLine + ('dolor sit amet ' * (30 + $n))); foreach ($name in $pair) { Put "Documents\Names\$name" $b } }
# Music albums: a cover and a folder.jpg inside an album are never offered alone; two whole copies of an album are one row.
foreach ($copy in 'Album', 'Album backup') { Put "Music\$copy\cover.jpg" (Photo 777); Put "Music\$copy\folder.jpg" (Photo 778) }
$bt = [string][char]96   # the backtick in the disc folders' names: CD, backtick, 1
for ($disc = 1; $disc -le 2; $disc++) {
    $cover = Photo (780 + $disc)
    for ($song = 1; $song -le 2; $song++) {
        $b = New-Object byte[] (40000 + $disc * 100 + $song); $rnd.NextBytes($b)
        foreach ($copy in 'Box set', 'Box set backup') { Put ("Music\$copy\CD$bt$disc\0$song.mp3") $b }
    }
    foreach ($copy in 'Box set', 'Box set backup') { Put ("Music\$copy\CD$bt$disc\folder.jpg") $cover }
}
# Two different albums that share the same cover pictures: the covers must never be offered alone (they are the albums' own).
$sharedCover = Photo 790; $sharedBack = Photo 791
foreach ($name in 'Duo A', 'Duo B') {
    for ($song = 1; $song -le 3; $song++) { $b = New-Object byte[] (35000 + $song * 7); $rnd.NextBytes($b); Put "Music\$name\0$song.mp3" $b }
    Put "Music\$name\cover.jpg" $sharedCover
}
foreach ($name in 'Duo C', 'Duo D') {
    for ($disc = 1; $disc -le 2; $disc++) {
        for ($song = 1; $song -le 2; $song++) { $b = New-Object byte[] (38000 + $song * 5); $rnd.NextBytes($b); Put "Music\$name\CD$bt$disc\0$song.mp3" $b }
        Put "Music\$name\CD$bt$disc\folder.jpg" $sharedBack
    }
}
# A game is never a music album, even when its disc folders hold music: Quest, in two copies. Each parent holds a file
# of its own, so the parents are not twins themselves.
function Stub([int]$size) { $b = New-Object byte[] $size; $rnd.NextBytes($b); return ,$b }
$questFiles = [ordered]@{ 'CD1\setup.exe' = (Stub 60000); 'CD1\x.dll' = (Stub 30000); 'CD1\intro.wav' = (Stub 90000); 'CD2\data2.cab' = (Stub 50000); 'CD2\theme.wav' = (Stub 80000) }
foreach ($parent in 'Old games', 'Old games backup') { foreach ($k in $questFiles.Keys) { Put "$parent\Quest\$k" $questFiles[$k] } }
Put 'Old games\readme.txt' (Text 'made-up readme of the old games folder')
Put 'Old games backup\notes.txt' (Text 'made-up notes of the backup folder, a different file')
# Songs outnumbered by other files are not an album: two small midi files among many documents, in two copies.
$mid1 = Stub 3000; $mid2 = Stub 3200
$docs = 1..10 | ForEach-Object { ,(Text ("Floppy document $_" + [Environment]::NewLine + ('data ' * (3000 + $_ * 100)))) }
foreach ($parent in 'Old floppies', 'Old floppies backup') {
    Put "$parent\Disk 1\song.mid" $mid1; Put "$parent\Disk 2\x.mid" $mid2
    for ($i = 0; $i -lt 10; $i++) { Put ("$parent\Disk {0}\doc-{1}.txt" -f (1 + ($i % 2)), ($i + 1)) $docs[$i] }
}
Put 'Old floppies\label.txt' (Text 'made-up label of the first floppy box')
Put 'Old floppies backup\label2.txt' (Text 'made-up label of the second floppy box, different')
# Names in File Explorer order (IMG_2 before IMG_10, "Trip 9" before "Trip 10", whatever the case): a photo folder and its copy
# (one Visual compare row), and text files shared by two folders that each have a file of their own (file-level groups).
$orderNames = 'IMG_1.jpg', 'IMG_2.jpg', 'IMG_10.jpg', 'IMG_11.jpg', 'img_20.jpg', 'Trip 9.jpg', 'Trip 10.jpg'
$seed = 900
foreach ($name in $orderNames) { $seed++; $b = Photo $seed; Put "Pictures\Order\$name" $b; Put "Pictures\Order copy\$name" $b }
$n = 0
foreach ($name in 'file1.txt', 'file2.txt', 'file10.txt', 'File11.txt') { $n++; $b = Text ("Ordered file $n" + [Environment]::NewLine + ('sit amet ' * (40 + $n))); Put "Documents\Order A\$name" $b; Put "Documents\Order B\$name" $b }
Put 'Documents\Order A\only-a.txt' (Text 'made-up file only in the first folder')
Put 'Documents\Order B\only-b.txt' (Text 'made-up file only in the second folder, a bit different')
# Movies: one clip with no copy, so the Movies page has items and no duplicates ("No duplicates in Movies.").
Put 'Movies\Short film\clip.mp4' (Text ('made-up stand-in for a video ' * 40))
# Names Windows would trim (S24), only with -WithTrimmed: a name ending in a dot or a space is made, and later removed, ONLY through
# \\?\ paths (an ordinary path drops the dot: 'a.jpg.' would be 'a.jpg'). Each twin holds other text of the same size
# (400 bytes), so the files differ. The 'Dot' pair holds the same file twice.
if ($WithTrimmed) {
    function PutRaw([string]$rel, [string]$text) {
        $p = '\\?\' + (Join-Path $Root $rel)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p))
        [IO.File]::WriteAllBytes($p, [Text.Encoding]::ASCII.GetBytes($text * 100))
    }
    PutRaw 'Odd\a.jpg.' 'adot'; PutRaw 'Odd\a.jpg' 'atwn'
    PutRaw 'Dot.\b.jpg' 'bsam'; PutRaw 'Dot\b.jpg' 'bsam'
    PutRaw 'Lone.\f.jpg' 'flon'
    # A trimmed FOLDER below a folder, two files inside (2d28e0c: "Not touched" names the folder once, not each file).
    PutRaw 'Odd\Gone.\c1.jpg' 'gon1'; PutRaw 'Odd\Gone.\c2.jpg' 'gon2'
}
$count = @([IO.Directory]::EnumerateFiles('\\?\' + $Root, '*', [IO.SearchOption]::AllDirectories)).Count
"fixture: $count files at $Root"
