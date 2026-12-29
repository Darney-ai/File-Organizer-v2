# Page tests: runs page-test.js under Node.js against the organizer's own web\index.html, with a DOM stand-in and a
# fixture of made-up names (fixture-state.json). Nothing is started, written or changed: the organizer is not run, no
# server is opened, and no drive letters are used.
#
# Usage, from anywhere:
#   powershell -NoProfile -ExecutionPolicy Bypass -File run-page-tests.ps1 [-Root <organizer folder>]
# -Root is the folder that holds Organize-Files.ps1, src, csharp and web. Left out, it is the folder two levels up
# (tests\page inside the organizer's repository).
# Before the page tests, every .ps1 of the organizer is parsed (no code runs) and checked for its UTF-8 byte order
# mark. Exit code: 0 when every check passed, 1 otherwise.
param([string]$Root)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot) }
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath
$page = Join-Path $Root 'web\index.html'
if (-not (Test-Path -LiteralPath $page -PathType Leaf)) { throw "No web\index.html in '$Root': give the organizer's folder with -Root." }
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) { throw 'Node.js is needed for the page tests (node was not found).' }

$failed = 0
# 1. Every .ps1 of the organizer parses, and starts with the UTF-8 byte order mark.
$scripts = @(Get-ChildItem -LiteralPath $Root -Filter *.ps1 -File) + @(Get-ChildItem -LiteralPath (Join-Path $Root 'src') -Filter *.ps1 -File)
foreach ($file in $scripts) {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) { "FAIL  parse: $($file.Name) line $($e.Extent.StartLineNumber): $($e.Message)"; $failed++ }
    $head = [byte[]](Get-Content -LiteralPath $file.FullName -Encoding Byte -TotalCount 3)
    if ($head.Count -lt 3 -or $head[0] -ne 0xEF -or $head[1] -ne 0xBB -or $head[2] -ne 0xBF) { "FAIL  no UTF-8 byte order mark: $($file.Name)"; $failed++ }
}
"Parsed: $($scripts.Count) .ps1 files, problems: $failed"

# 2. The page tests: page-test.js for web\index.html, review-test.js for web\review.html (the photo review). Each line
# they print starts with PASS or FAIL; after the last check each prints one line starting with END. A run that ends
# without it stopped early (a check that waits for something that never comes ends Node quietly), and fails.
$env:PAGE_FILE = $page
$env:REVIEW_FILE = Join-Path $Root 'web\review.html'
foreach ($test in 'page-test.js', 'review-test.js') {
    $lines = @(& $node.Source (Join-Path $PSScriptRoot $test) 2>&1 | ForEach-Object { "$_" })
    $nodeExit = $LASTEXITCODE
    $pass = @($lines | Where-Object { $_ -like 'PASS  *' }).Count
    $fail = @($lines | Where-Object { $_ -like 'FAIL  *' })
    $ended = @($lines | Where-Object { $_ -like 'END  *' }).Count
    $other = @($lines | Where-Object { $_ -notlike 'PASS  *' -and $_ -notlike 'FAIL  *' -and $_ -notlike 'END  *' -and $_.Trim() })
    foreach ($line in $fail) { $line }
    foreach ($line in $other) { "      $line" }
    "Page tests ($test): $pass passed, $($fail.Count) failed (node exit code $nodeExit)"
    if (-not $ended) { "FAIL  $test stopped before its last check (no END line after $pass checks)"; $failed++ }
    if ($fail.Count -or $nodeExit -or $pass -eq 0) { $failed++ }
}
Remove-Item Env:PAGE_FILE, Env:REVIEW_FILE
if ($failed) { 'RESULT: FAILED'; exit 1 }
'RESULT: all passed'
exit 0
