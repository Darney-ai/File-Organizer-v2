# ---------------------------------------------------------------- HTTP

function ConvertTo-JsonResponse($Object) { return ConvertTo-Json -InputObject $Object -Depth 12 -Compress }

function New-JsonResponse($Object, [int]$Status = 200) {
    return [pscustomobject]@{ Status = $Status; Type = 'application/json; charset=utf-8'; Body = (ConvertTo-JsonResponse $Object) }
}

# Requests read while the organizer waited for Windows (Invoke-WindowsQuery), answered in order once the wait has ended,
# before any new one; and the connections taken during the wait, until a request arrives on them.
$script:HeldRequests = New-Object 'System.Collections.Generic.Queue[object]'
$script:WaitConnections = New-Object 'System.Collections.Generic.List[object]'

# The route of a request under this run's token (/api/state), or $null when it is not under it.
function Get-RequestRoute($Request) {
    $rawPath = ($Request.Target -split '\?', 2)[0]
    $decodedPath = [Uri]::UnescapeDataString($rawPath)
    $prefix = '/' + $script:Token
    if (-not $decodedPath.StartsWith($prefix, [StringComparison]::Ordinal) -or
        ($decodedPath.Length -gt $prefix.Length -and $decodedPath[$prefix.Length] -ne '/')) { return $null }
    $route = $decodedPath.Substring($prefix.Length)
    if ([string]::IsNullOrEmpty($route)) { $route = '/' }
    return $route
}

# Answers one request and closes its connection. $ReadError: why it could not be read (answered "Bad request"); no
# request and no error: the browser closed the connection without one.
function Complete-HttpRequest($Client, $Request, $ReadError = $null) {
    try {
        if ($ReadError) { throw $ReadError }
        if ($null -eq $Request) { return }
        $route = Get-RequestRoute $Request
        if ($null -eq $route) {
            Write-HttpResponse $Request.Stream 404 'application/json; charset=utf-8' '{"error":"Not found"}'
            return
        }
        try {
            $response = Get-ApiResponse $route $Request.Method $Request.Body
            Write-HttpResponse $Request.Stream $response.Status $response.Type $response.Body $response.Policy
        } catch {
            $message = (Get-ErrorWords $_)
            Write-Host "Request failed: $message"
            Write-Log "Request $route failed: $message"
            Write-HttpResponse $Request.Stream 400 'application/json; charset=utf-8' (ConvertTo-JsonResponse ([pscustomobject]@{ Error = $message; Fatal = [bool]$script:SettingsFatal }))
        }
    } catch {
        Write-Host "Local request error: $(Get-ErrorWords $_)"
        try { Write-HttpResponse $Client.GetStream() 400 'application/json; charset=utf-8' '{"error":"Bad request"}' } catch {}
    } finally {
        $Client.Close()
        $script:LastHeartbeat = Get-Date
    }
}

# What is answered while the organizer waits for Windows: the page's ping, a photo review tab's ping and the waiting line.
# They only read the state, so a held request can never see a change half made.
function Test-AnsweredWhileWaiting($Request) {
    if ($Request.Method -ne 'GET') { return $false }
    $route = Get-RequestRoute $Request
    return [bool]($route -and ($route -eq '/api/ping' -or $route -eq '/api/waiting' -or $route -cmatch '^/api/photo-ping/[A-Za-z0-9]{8,40}$'))
}

# While Windows is waited for: new connections are taken, and a request is read only once it has arrived (a browser's
# spare connection that sends nothing never holds the wait), and within a second in all (one that stops halfway, or
# comes a byte at a time, is answered "Bad request"; a short pause is no error). What Test-AnsweredWhileWaiting names is
# answered at once; any
# other request is held (Complete-HttpRequest after the wait).
function Receive-RequestsWhileWaiting {
    $listener = $script:Listener
    if ($null -eq $listener) { return }
    while ($listener.Pending()) {
        [void]$script:WaitConnections.Add($listener.AcceptTcpClient())
    }
    $i = 0
    while ($i -lt $script:WaitConnections.Count) {
        $client = $script:WaitConnections[$i]
        $arrived = $true
        try { $arrived = $client.Available -gt 0 } catch {}
        if (-not $arrived) { $i++; continue }
        $script:WaitConnections.RemoveAt($i)
        $request = $null; $readError = $null
        try { $request = Read-HttpRequest $client ([Diagnostics.Stopwatch]::StartNew()) 1000 } catch { $readError = $_ }
        if ($readError -or $null -eq $request -or (Test-AnsweredWhileWaiting $request)) { Complete-HttpRequest $client $request $readError }
        else { $script:HeldRequests.Enqueue(@{ Client = $client; Request = $request }) }
    }
}

# When a wait ends: a connection that has sent nothing yet goes to the main loop, after the requests held, which reads
# it as any other.
function Close-WaitConnections {
    foreach ($client in $script:WaitConnections) { $script:HeldRequests.Enqueue(@{ Client = $client; Request = $null }) }
    $script:WaitConnections.Clear()
}

# When a wait starts while connections that sent nothing are still to be read by the main loop: they are watched in this
# wait (a ping sent on one is answered at once); the requests held stay held, in their order.
function Resume-WaitConnections {
    if (-not $script:HeldRequests.Count) { return }
    $kept = New-Object 'System.Collections.Generic.Queue[object]'
    foreach ($held in $script:HeldRequests.ToArray()) {
        if ($held.Request) { $kept.Enqueue($held) } else { [void]$script:WaitConnections.Add($held.Client) }
    }
    $script:HeldRequests = $kept
}

# When the server stops: the connections still held, or still waited on, are closed (no answer comes for them).
function Close-HeldConnections {
    foreach ($held in $script:HeldRequests.ToArray()) { try { $held.Client.Close() } catch {} }
    foreach ($client in $script:WaitConnections.ToArray()) { try { $client.Close() } catch {} }
    $script:HeldRequests.Clear(); $script:WaitConnections.Clear()
}

function Read-JsonBody([string]$Body) {
    if ([string]::IsNullOrWhiteSpace($Body)) { return [pscustomobject]@{} }
    return ConvertFrom-Json -InputObject $Body -ErrorAction Stop
}

# The POST routes that change neither the rows of the results nor any list the stored part of the state reads
# (Get-ResultsPart). Every other POST route calls Update-ResultsVersion before it runs, so a new route is safe until it is
# put here; a test pins the routes and this list. Why each one is here:
#   quit, browse, list, validate, open-folder: nothing of the results is touched (folders are only read or shown);
#   settings-ack, onedrive-ack: only the settings warning, or the OneDrive one, is marked as read;
#   update: the plan only (destinations, categories, skips, chosen folder roles), never a row;
#   keep-in-place: the list of folders not to move; the plan follows at once, the rows only at the next scan;
#   review, export-selection, save-scan, testing-data: they read the results and write files of their own;
#   live-dups: reads the files of a scan under way (its own list, not the results);
#   ticks, photo-ticks: the ticks of the duplicates list, which the page held alone before the photo review (no row changes);
#   photo-open: shows a photo in File Explorer or opens it in the photo app;
#   open-location: shows a row's file or folder in File Explorer, found in the results by the row the page names.
$script:ReadOnlyRoutes = @('/api/browse', '/api/export-selection', '/api/keep-in-place', '/api/list', '/api/live-dups', '/api/onedrive-ack', '/api/open-folder', '/api/open-location', '/api/photo-open', '/api/photo-ticks', '/api/quit', '/api/removal-check', '/api/review', '/api/save-scan', '/api/settings-ack', '/api/testing-data', '/api/ticks', '/api/update', '/api/validate')
# Whether "Got it" was pressed under the OneDrive warning in this run (/api/onedrive-ack); never saved.
$script:OneDriveAcknowledged = $false

function Get-ApiResponse([string]$Route, [string]$Method, [string]$Body) {
    # The page closed (/close): the server stops 15 seconds later unless a request follows (Test-SelfStop). A request from
    # a photo review tab is no sign that the Duplicates tab is open, so it does not count here: while a review tab is open
    # the server stays, and when the last one closes after the Duplicates tab did, the 15 seconds start then.
    if ($Route -eq '/close') { $script:MainClosed = $true }
    elseif ($Route.StartsWith('/close-review/')) {
        [void]$script:ReviewTabs.Remove($Route.Substring('/close-review/'.Length))
        if ($script:MainClosed -and -not (Test-ReviewOpen)) { $script:ClosingAt = Get-Date }
        return New-JsonResponse ([pscustomobject]@{ ok = $true })
    }
    elseif (-not (Test-ReviewRoute $Route)) { $script:ClosingAt = $null; $script:MainClosed = $false }
    if ($Route -eq '/' -and $Method -eq 'GET') { return [pscustomobject]@{ Status = 200; Type = 'text/html; charset=utf-8'; Body = $script:Html } }
    if ($Method -eq 'GET') {
        # The photo review (src\Photos.ps1): its page, its list, its pictures by number, the ticks, and its ping. Matched
        # case-sensitively and with ASCII digits only ([0-9], not \d, which takes other scripts' digits too): another
        # spelling is no route, never a second entry in the picture cache or a number that cannot be read.
        if ($Route -eq '/photos') { return [pscustomobject]@{ Status = 200; Type = 'text/html; charset=utf-8'; Body = $script:ReviewHtml } }
        if ($Route -eq '/api/photos') { return Get-PhotosReply }
        if ($Route -cmatch '^/photo/([0-9]{1,9})/([0-9]{1,9})/(thumb|view|full)$') { return Get-PhotoReply ([int]$Matches[1]) ([int]$Matches[2]) $Matches[3] }
        if ($Route -cmatch '^/api/photo-info/([0-9]{1,9})/([0-9]{1,9})$') { return Get-PhotoInfo ([int]$Matches[1]) ([int]$Matches[2]) }
        if ($Route -cmatch '^/api/photo-folder/([0-9]{1,9})/(g[0-9]{1,9})/([0-9]{1,9})$') { return Get-PhotoFolderReply ([int]$Matches[1]) $Matches[2] ([int]$Matches[3]) }
        if ($Route -cmatch '^/api/(photo-)?ticks(/([0-9]{1,9}))?$') { return New-JsonResponse (Get-TicksReply $(if ($Matches[3]) { [int]$Matches[3] } else { -1 })) }
        if ($Route -cmatch '^/api/photo-ping/([A-Za-z0-9]{8,40})$') {
            Set-ReviewTabSeen $Matches[1]
            return New-JsonResponse ([pscustomobject]@{ ok = $true; Busy = (Get-PhotoBusyReason); TicksSeq = $script:SelectionSeq; RowsSeq = $script:RowsSeq })
        }
        switch ($Route) {
            # The ping also says whether testing data has something to send, so the first screen follows it (Test-TestingWorth).
            # TicksSeq: the version of the ticks (Photos.ps1), so the page reads them again after the photo review changed them.
            # RowsSeq: the version of the rows after a removal (Photos.ps1), so a tab that did not remove can say its rows are
            # out of date; the photo review's ping sends both too.
            '/api/ping' { return New-JsonResponse ([pscustomobject]@{ ok = $true; PreventSleep = Get-PreventSleepState; TestingWorth = Test-TestingWorth; TicksSeq = $script:SelectionSeq; RowsSeq = $script:RowsSeq }) }
            '/api/state' { return New-StateResponse }
            # The line the page shows while a request waits for Windows; answered during the wait as well.
            '/api/waiting' { return New-JsonResponse ([pscustomobject]@{ Waiting = Get-WaitingText }) }
            '/api/progress' { return New-JsonResponse (Add-PreventSleepState (Get-ScanProgress)) }
            '/api/apply-status' { return New-JsonResponse (Add-PreventSleepState (Get-ApplyStatus)) }
            # /api/photo-dedupe-status is the photo review's name for it (Test-ReviewRoute), as for the POST routes below.
            { $_ -eq '/api/dedupe-status' -or $_ -eq '/api/photo-dedupe-status' } { return New-JsonResponse (Add-PreventSleepState (Get-DedupeStatus)) }
            '/api/keep-in-place' { Sync-KeepInPlace; return New-JsonResponse ([pscustomobject]@{ Folders = @($script:KeepInPlace); Except = @($script:KeepExcept); Error = $script:KeepInPlaceError; Path = $script:KeepInPlacePath }) }
            '/report' {
                if (-not $script:ScanReportPath -or -not (Test-Path -LiteralPath $script:ScanReportPath)) { return New-JsonResponse ([pscustomobject]@{ Error = 'No scan report yet. It is created when a scan finishes.' }) 404 }
                return [pscustomobject]@{ Status = 200; Type = 'text/html; charset=utf-8'; Body = [IO.File]::ReadAllText($script:ScanReportPath, [Text.Encoding]::UTF8) }
            }
        }
    }
    if ($Route -eq '/close') { $script:ClosingAt = Get-Date; return New-JsonResponse ([pscustomobject]@{ ok = $true }) }
    if ($Method -ne 'POST') { return New-JsonResponse ([pscustomobject]@{ Error = 'Not found' }) 404 }
    # A route not on the read-only list may change the results, so the stored part of the state is built again.
    if ($script:ReadOnlyRoutes -notcontains $Route) { Update-ResultsVersion }
    $payload = Read-JsonBody $Body
    switch ($Route) {
        '/api/removal-check' { return New-JsonResponse (Get-OrganizerRemovalOffer ([bool]$payload.noData)) }
        '/api/quit' {
            # With "Also remove the organizer": checked again here, and the remover started before anything stops. When it
            # cannot be, the organizer stays open and says why.
            $removing = $false
            if ([bool]$payload.remove) {
                $offer = Get-OrganizerRemovalOffer ([bool]$payload.noData)
                if (-not $offer.Available) { return New-JsonResponse ([pscustomobject]@{ Error = 'The organizer was not removed and is still open: ' + (@($offer.Reasons) -join ' ') }) 409 }
                try { [void](Start-OrganizerRemoval ([bool]$payload.noData)); $removing = $true }
                catch { return New-JsonResponse ([pscustomobject]@{ Error = "The organizer was not removed and is still open: the remover could not be started ($(Get-ErrorWords $_))" }) 409 }
            }
            $script:StopServer = $true; $script:QuitPressed = $true; Write-Log 'Organizer closed.'
            return New-JsonResponse ([pscustomobject]@{ ok = $true; Removing = $removing })
        }
        # Removing ticked copies, the empty folders after it, and Prevent sleep: /api/photo-dedupe, /api/photo-remove-empty
        # and /api/photo-prevent-sleep are the photo review's names for them (Test-ReviewRoute), the very same handlers and
        # checks, and changes like them (not read-only). Matched like the other routes here, with case ignored.
        { $_ -eq '/api/prevent-sleep' -or $_ -eq '/api/photo-prevent-sleep' } { return New-JsonResponse (Set-PreventSleep ([bool]$payload.on)) }
        '/api/browse' { return New-JsonResponse (Get-BrowseState ([string]$payload.path) ([string]$payload.view)) }
        '/api/list' { return New-JsonResponse (Get-FolderListing ([string]$payload.path)) }
        '/api/validate' {
            $roots = Get-ProtectedRoots
            Sync-PartitionTypes $script:PartitionTypeWaitMs.Check
            Clear-InstallRootCache
            $results = foreach ($path in @($payload.paths)) {
                if (-not $path) { continue }
                try {
                    # 'keep' (folders not to move): any folder or drive that exists, the Windows drive too. It only takes
                    # things out of moving, so nothing else is refused.
                    $resolved = switch ([string]$payload.purpose) {
                        'scan' { Resolve-SafeScanRoot ([string]$path) $roots }
                        'keep' { Resolve-ExistingFolder ([string]$path) 'Folder not to move' }
                        default { Resolve-SafeDestination ([string]$path) $roots }
                    }
                    # HoldsWindows, BootFiles: a chosen folder that is the root of a Windows installation, or of a boot or
                    # recovery partition (the page notes what is left out). BootPartition: on a boot or recovery partition
                    # itself, the folder or one above it (the page notes that nothing on it moves).
                    $kind = Get-InstallKind $resolved
                    [pscustomobject]@{ Input = [string]$path; Path = $resolved; Error = $null; HoldsWindows = ($kind -eq 'Windows'); BootFiles = ($kind -eq 'Boot'); BootPartition = [bool](Find-BootPartition $resolved) }
                } catch { [pscustomobject]@{ Input = [string]$path; Path = $null; Error = (Get-ErrorWords $_); HoldsWindows = $false; BootFiles = $false; BootPartition = $false } }
            }
            return New-JsonResponse ([pscustomobject]@{ Results = @($results) })
        }
        '/api/settings-ack' {
            $script:SettingsAcknowledged = $true
            Write-Log 'Unknown settings warning acknowledged.'
            return New-StateResponse
        }
        # "Got it" under the OneDrive warning: remembered for this run only (in memory), so a reload doesn't show it again.
        '/api/onedrive-ack' {
            $script:OneDriveAcknowledged = $true
            return New-StateResponse
        }
        '/api/scan' { Start-ScanJob @($payload.paths | ForEach-Object { [string]$_ }) ([bool]$payload.resume) @($payload.excluded | Where-Object { $_ } | ForEach-Object { [string]$_ }); return New-StateResponse }
        '/api/keep-in-place' { [void](Set-KeepInPlace $payload); return New-StateResponse }
        '/api/scan-cancel' { Stop-ScanJob; return New-StateResponse }
        '/api/scan-pause' { Set-ScanPaused ([bool]$payload.paused); return New-JsonResponse (Get-ScanProgress) }
        '/api/update' { Set-OrganizerPlan $payload; return New-StateResponse }
        { $_ -eq '/api/dedupe' -or $_ -eq '/api/photo-dedupe' } { return New-JsonResponse (Invoke-Dedupe $payload) }
        { $_ -eq '/api/remove-empty' -or $_ -eq '/api/photo-remove-empty' } { return New-JsonResponse (Remove-EmptyFolders $payload) }
        '/api/live-dups' { return New-JsonResponse (Get-LiveDuplicates $payload) }
        '/api/export-selection' { return New-JsonResponse (Export-Selection $payload) }
        '/api/review' { return New-JsonResponse (Get-ReviewSummary) }
        '/api/save-scan' { return New-JsonResponse (Save-ScanCopy) }
        '/api/open-folder' { return New-JsonResponse (Open-ReportFolder ([string]$payload.path)) }
        # The ticks: /api/photo-ticks is the photo review's name for /api/ticks. Matched like the other routes here, with
        # case ignored.
        { $_ -eq '/api/ticks' -or $_ -eq '/api/photo-ticks' } { return New-JsonResponse (Set-Ticks $payload) }
        '/api/photo-open' { return (Invoke-PhotoOpen $payload) }
        '/api/open-location' { return (Invoke-LocationOpen $payload) }
        '/api/testing-data' {
            # The zip is made first; its copy in the Downloads folder is a second step that cannot fail the first.
            $zip = New-TestingDataZip $payload.browser
            [void](Copy-TestingDataToDownloads $zip)
            return New-JsonResponse ($zip | Select-Object *, @{ Name = 'Copy'; Expression = { $script:TestingCopy } })
        }
        '/api/apply' { Start-ApplyJob; return New-JsonResponse (Get-ApplyStatus) }
        '/api/apply-resume' { Resume-ApplyJob ([string]$payload.action); return New-JsonResponse (Get-ApplyStatus) }
        '/api/apply-pause' { Suspend-ApplyJob; return New-JsonResponse (Get-ApplyStatus) }
        '/api/apply-stop' { Stop-ApplyJob; return New-JsonResponse (Get-ApplyStatus) }
        '/api/forget-move' { [void](Clear-KeptMoveRecord); return New-StateResponse }
    }
    return New-JsonResponse ([pscustomobject]@{ Error = 'Not found' }) 404
}

# The status the page polls while a scan, a move or a removal runs also carries the Prevent sleep switch, so the switch
# follows the run. With no status yet ($null), the answer holds the switch alone, which the page reads as no status.
function Add-PreventSleepState($Status) {
    $answer = if ($null -eq $Status) { [pscustomobject]@{} } else { $Status }
    $answer | Add-Member -NotePropertyName PreventSleep -NotePropertyValue (Get-PreventSleepState) -Force
    return $answer
}

# When the server stops (Quit, the page closed, no sign of the page for five minutes): the work under way is closed so
# that the next start can go on from it, and the PC may sleep again. Closing the console window ends the process within
# seconds instead, so this may not run: Windows lets the PC sleep again anyway, and the next start finds the scan's last
# checkpoint and the record of a move cut off, as before. Each part has its own try, so one that fails is logged and the
# rest still runs, in this order: the scan's and the move's files, the scan's progress, the moves report, the removal,
# the keep-awake, then "Server stopped.". The reports of a move or a removal cut short are written to Reports here,
# before the process ends, and the next "Collect testing data" takes them. Quit with "Also remove the organizer" is not
# offered while either runs (Get-OrganizerRemovalOffer), so the remover never starts with one of them under way.
# Why it stops is in the log before that: Quit and a broken settings file write their own lines; the stops by itself
# and an error that ends the server loop go through Write-StopReason; anything else came from its console window.
$script:QuitPressed = $false
$script:StopReason = $null
function Write-StopReason([string]$Text, [switch]$LogOnly) {
    $script:StopReason = $Text
    if (-not $LogOnly) { Write-Host $Text }
    Write-Log $Text
}
# The server stops by itself when the page was closed and no request followed within 15 seconds, or after five
# minutes without any sign of the page. $true when it stops; the reason is then on the console and in the log.
# Work under way changes that, in two ways:
# - Moving or removing (or a move paused): it never stops by itself, page closed or not (Test-ApplyRunning).
# - A scan that runs (not paused): the five minutes without a sign do not stop it, because a tab can sleep or freeze
#   for hours on a PC that keeps scanning. Closing the page still stops it 15 seconds later, as the friend chose; the
#   scan's progress is saved (Stop-OrganizerWork), and "Continue unfinished scan" goes on from there.
# For both, the five minutes count from when the work ended (or was paused), not from the page's last sign before it.
# The page can give no sign while the PC sleeps or one long step (a very big file) holds up the server, and its requests
# wait until this has run: after such a gap, the five minutes start again, and a photo review tab keeps the time it had
# left before it.
function Test-SelfStop {
    $why = $null
    $now = Get-Date
    $applying = Test-ApplyRunning
    if ($applying -or ((Test-ScanRunning) -and -not $script:Job.Paused)) { $script:LastHeartbeat = $now }
    $gap = if ($null -ne $script:LastStopCheck) { ($now - $script:LastStopCheck).TotalSeconds } else { 0 }
    $script:LastStopCheck = $now
    if ($gap -gt 60) {
        $script:LastHeartbeat = $now
        # Each review tab is moved on by the gap, so the time lost does not count against it either: one gone before the
        # gap stays gone. Never past now: a ping answered just before the PC slept would be moved past it.
        foreach ($tab in @($script:ReviewTabs.Keys)) {
            $moved = $script:ReviewTabs[$tab].AddSeconds($gap)
            $script:ReviewTabs[$tab] = $(if ($moved -gt $now) { $now } else { $moved })
        }
        Write-Log "The server was held up for $([Math]::Round($gap)) seconds (the PC slept, or one step took that long); the page has five minutes again to give a sign."
    }
    # A photo review tab still open keeps the server: closing the Duplicates tab alone does not stop it.
    if ($null -ne $script:ClosingAt -and ((Get-Date) - $script:ClosingAt).TotalSeconds -gt 15 -and -not (Test-ReviewOpen)) { $why = 'No browser request followed page close; stopping the local server.' }
    elseif (((Get-Date) - $script:LastHeartbeat).TotalSeconds -gt 300) { $why = 'No browser heartbeat for five minutes; stopping the local server.' }
    if (-not $why -or $applying) { return $false }
    Write-StopReason $why
    return $true
}
function Invoke-StopPart([string]$What, [scriptblock]$Part) {
    try { & $Part } catch { Write-Log "While the server stopped, $What failed: $(Get-ErrorWords $_ -Log)" }
}
function Stop-OrganizerWork {
    if (-not ($script:StopReason -or $script:QuitPressed -or $script:SettingsFatal)) { Write-Log 'The server was stopped from its console window (Ctrl+C or Ctrl+Break, or the window was closed).' }
    Invoke-StopPart 'closing the file being checked' { if ($script:Job -and $script:Job.Current) { Close-HashStream } }
    # A move to another drive under way: its files are closed; Data\moving.json tells the next start what is where.
    # (A stop from the console window while the original was being removed finds it gone: the log says so.)
    Invoke-StopPart 'closing the move to another drive' { if ($script:ApplyJob -and $script:ApplyJob.Copy) { $source = $script:ApplyJob.Copy.Source; Close-CopyPart $script:ApplyJob.Copy $false; Write-Log "Server stopped during a move to another drive; the original $(if (Test-Path -LiteralPath $source) { 'is where it was' } else { 'is no longer where it was' }): $source" } }
    Invoke-StopPart 'saving the unfinished scan' { if ($script:Job -and $script:Job.Phase -eq 'enumerate') { Save-ScanState $false } }
    Invoke-StopPart "closing the scan's folder reader" { if ($script:Job -and $script:Job.Reader) { $script:Job.Reader.Dispose() } }
    Invoke-StopPart 'saving the files the scan has checked' { if (Test-ScanRunning) { Save-HashCache; Write-Log 'Server stopped during a scan; progress is saved, use "Continue unfinished scan" next time.' } }
    # Moving under way or paused: what has moved, the item under way as it ended, and the rest, in the Moves report and
    # its decisions CSV, as after "Stop moving".
    Invoke-StopPart 'writing the moves report' { Stop-ApplyJobAtExit $(if ($script:QuitPressed) { 'Quit' } else { 'the organizer stopping' }) }
    if (Test-DedupeRunning) {
        try { Stop-DedupeJob $(if ($script:QuitPressed) { 'Quit' } else { 'the organizer stopping' }) }
        catch { Write-Log "Removing duplicates stopped; its report could not be written: $(Get-ErrorWords $_ -Log)" }
    }
    # Its own record of a move that is left is one cut off now (src\Moving.ps1), before the folder's mutex is let go.
    Invoke-StopPart 'marking the record of the move as cut off' { Set-MoveJournalCutOff }
    Invoke-StopPart 'letting the PC sleep again' { Stop-PreventSleep }
    Write-Log 'Server stopped.'
}

# ---------------------------------------------------------------- the console window
# The page opens in the default browser. When Windows cannot open it (no default browser, a broken link to one, a
# policy), the address is printed to open by hand, and the organizer keeps running. Windows' call goes through
# OpenBrowserCall, which the tests stand in for.
$script:OpenBrowserCall = { param([string]$Url) Start-Process $Url }
function Open-BrowserPage([string]$Url) {
    try { & $script:OpenBrowserCall $Url }
    catch {
        Write-Host "The browser did not open ($(Get-ErrorWords $_)). Open this address in your browser: $Url" -ForegroundColor Yellow
        Write-Log "The browser did not open: $(Get-ErrorWords $_ -Log)"
    }
}

# While the organizer runs, QuickEdit is off, so a click in the window cannot pause the organizer in the middle of a move
# (with QuickEdit, a click starts a selection, and the organizer waits at its next line until Esc or Enter). It is set back
# when the organizer ends (Restore-OrganizerConsole). Windows' two calls go through ConsoleModeGet and ConsoleModeSet, which
# the tests stand in for; without a console (output to a file) nothing changes. The code page is left as it is: the
# window shows a name in any alphabet as written whatever the code page (PowerShell writes the window in Unicode), and
# output to a file keeps the code page PowerShell started with, even when it is changed later.
$script:ConsoleModeGet = {
    if (-not ('Organizer.ConsoleMode' -as [type])) {
        Add-Type -Namespace Organizer -Name ConsoleMode -MemberDefinition ('[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int nStdHandle);' +
            '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr hConsoleHandle, out uint lpMode);' +
            '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr hConsoleHandle, uint dwMode);')
    }
    $mode = [uint32]0
    # STD_INPUT_HANDLE: QuickEdit belongs to the console's input.
    if ([Organizer.ConsoleMode]::GetConsoleMode([Organizer.ConsoleMode]::GetStdHandle(-10), [ref]$mode)) { return $mode }
    return $null
}
$script:ConsoleModeSet = { param([uint32]$Mode) return [bool][Organizer.ConsoleMode]::SetConsoleMode([Organizer.ConsoleMode]::GetStdHandle(-10), $Mode) }
# ENABLE_QUICK_EDIT_MODE (0x40) off; ENABLE_EXTENDED_FLAGS (0x80) on, without which Windows does not take that change.
function Get-QuickEditOffMode([uint32]$Mode) { return [uint32](([int64]$Mode -band (-bnot [int64]0x40)) -bor 0x80) }
function Set-OrganizerConsole {
    $was = [pscustomobject]@{ Mode = $null }
    try {
        $mode = & $script:ConsoleModeGet
        if ($null -ne $mode) {
            $off = Get-QuickEditOffMode $mode
            if ($off -ne $mode -and (& $script:ConsoleModeSet $off)) { $was.Mode = [uint32]$mode }
        }
    } catch {}
    return $was
}
# The mode as it was; one with QuickEdit goes back with ENABLE_EXTENDED_FLAGS too, or Windows would leave QuickEdit off.
function Get-QuickEditBackMode([uint32]$Mode) { if ($Mode -band 0x40) { return [uint32]([int64]$Mode -bor 0x80) } return $Mode }
function Restore-OrganizerConsole($Was) {
    if (-not $Was) { return }
    if ($null -ne $Was.Mode) { try { [void](& $script:ConsoleModeSet (Get-QuickEditBackMode $Was.Mode)) } catch {} }
}

# ---------------------------------------------------------------- one organizer per folder
# Two organizers from one folder would share everything in Data: each start reads the record of a move to another drive
# and deletes it (Read-InterruptedMove), even while the other organizer is still copying, and the results, the settings
# and a removal of the folder would be the other's too. So the organizer holds a named mutex for its folder while it runs,
# and a second start from the folder does not run (Organize-Files.ps1). Windows lets go of the mutex when the process
# ends, after a crash or a closed console window too, so nothing is left behind. Global: one organizer per folder on this
# PC, whichever Windows account runs it. The name is made from the folder's real path (links, junctions and subst drives
# resolved), so another way to the same folder finds the same organizer. -TestMode never takes it.
$script:InstanceMutex = $null
$script:InstanceName = $null
function Get-OrganizerInstanceName([string]$Folder) {
    $real = $Folder
    try { $real = Get-CopyRealPath $Folder -Loose } catch {}
    $hash = Get-TextHash ($real.TrimEnd('\').ToUpperInvariant()) -Lower
    return 'Global\FileOrganizer-' + $hash.Substring(0, 32)
}
# Takes the folder's mutex for this organizer. Runs: whether this organizer may run. Owned: it holds the mutex. Held:
# another one has it (an organizer from this folder, or the remover while it removes the folder); Denied: one that runs as
# administrator or for another Windows account has it. Abandoned: the one before ended while it held the mutex (Windows
# hands it on). Error: why the mutex could not be made; the organizer then runs without it, with a warning in the log.
function Enter-OrganizerInstance([string]$Name, [int]$WaitMs = 0) {
    $result = [pscustomobject]@{ Name = $Name; Runs = $false; Owned = $false; Held = $false; Denied = $false; Abandoned = $false; Error = $null }
    $created = $false
    try { $mutex = New-Object System.Threading.Mutex($false, $Name, [ref]$created) }
    catch {
        $inner = Get-InnerException $_.Exception
        if ($inner -is [UnauthorizedAccessException]) { $result.Held = $true; $result.Denied = $true }
        else { $result.Runs = $true; $result.Error = Get-ErrorWords $inner }
        return $result
    }
    try { $result.Owned = $mutex.WaitOne($WaitMs) }
    catch {
        $inner = Get-InnerException $_.Exception
        if ($inner -is [Threading.AbandonedMutexException]) { $result.Owned = $true; $result.Abandoned = $true }
        else { $mutex.Dispose(); $result.Runs = $true; $result.Error = Get-ErrorWords $inner; return $result }
    }
    if ($result.Owned) { $script:InstanceMutex = $mutex; $script:InstanceName = $Name; $result.Runs = $true }
    else { $mutex.Dispose(); $result.Held = $true }
    return $result
}
# Lets go of the folder's mutex and its page: last, when the server stops (on the thread that took the mutex). A process
# that ends lets go of both anyway.
function Exit-OrganizerInstance {
    $mutex = $script:InstanceMutex; $page = $script:InstancePage
    $script:InstanceMutex = $null; $script:InstanceName = $null; $script:InstancePage = $null
    if ($page) { try { $page.Dispose() } catch {} }
    if ($mutex) { try { $mutex.ReleaseMutex() } catch {}; $mutex.Dispose() }
}
# The page of the organizer that runs, for a second start from the folder: State (starting, running, stopping), Url (the
# page with its token, as the console window shows it) and Pid. It is kept in named shared memory of this Windows session,
# which Windows removes with the process, so nothing of it is on disk or left behind. Only this Windows account reads it,
# and not its programs at a lower integrity level than the organizer's; when another program made a section of that name
# first, no page is left (a second start then says the organizer runs, without opening its page).
$script:InstancePage = $null
$script:OrganizerPageProblem = $null
function Get-InstancePageName([string]$Name) { return 'Local\' + $Name.Substring($Name.IndexOf('\') + 1) + '-page' }
function Publish-OrganizerPage([string]$State, [string]$Url = '') {
    if (-not $script:InstanceName) { return }
    try {
        # Readable by this Windows account only, and not by its programs at a lower integrity level (csharp\OrganizerPhysical.cs).
        # A section of that name still there is tried again a few times: a second start may be reading the page of the
        # organizer that stopped just before, for a moment.
        for ($try = 1; -not $script:InstancePage; $try++) {
            $pageName = Get-InstancePageName $script:InstanceName
            try { $section = [OrganizerPhysical]::CreatePageSection($pageName, 4096) }
            catch { if ($try -ge 5 -or -not ((Get-InnerException $_.Exception) -is [IO.IOException])) { throw }; Start-Sleep -Milliseconds 100; continue }
            try { $script:InstancePage = [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($pageName, [IO.MemoryMappedFiles.MemoryMappedFileRights]::ReadWrite) } finally { $section.Dispose() }
        }
        $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject ([pscustomobject]@{ State = $State; Url = $Url; Pid = $PID }) -Compress))
        $view = $script:InstancePage.CreateViewAccessor()
        # The length last: a reader that comes in between reads 0 and tries again.
        try { $view.Write(0, [int]0); $view.WriteArray(4, $bytes, 0, $bytes.Length); $view.Write(0, [int]$bytes.Length) } finally { $view.Dispose() }
    } catch { Write-Log "The page of this organizer could not be left for a second start from this folder: $(Get-ErrorWords $_ -Log)" }
}
# Read, with the right to read the memory's security: whose it is is checked before the page is read (Read-OrganizerPage).
function Open-OrganizerPage([string]$Name) { return [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting((Get-InstancePageName $Name), ([IO.MemoryMappedFiles.MemoryMappedFileRights]::Read -bor [IO.MemoryMappedFiles.MemoryMappedFileRights]::ReadPermissions)) }
# The page the organizer that holds the mutex left; $null when there is none (it runs as administrator or for another
# Windows account, it is the remover, or its page could not be left), when this start may not read it (it runs at a
# lower integrity level), or when that memory is not one an organizer of this account left at this start's level or
# higher (another program made memory of that name first: the log says why). Tried a few times: a start that has just won
# the mutex leaves its page a moment later, and a page being written reads as empty.
function Read-OrganizerPage([string]$Name) {
    for ($try = 0; $try -lt 5; $try++) {
        if ($try) { Start-Sleep -Milliseconds 100 }
        try { $map = Open-OrganizerPage $Name } catch { continue }
        try {
            # Whose it is first (csharp\OrganizerPhysical.cs): what another program left is not read, so its address is not
            # opened and its "stopping" not waited for.
            $problem = [OrganizerPhysical]::PageSectionProblem($map.SafeMemoryMappedFileHandle)
            if ($problem) {
                # Kept for what a second start says (Get-SecondStart).
                $script:OrganizerPageProblem = $problem
                Write-Log "A page for a second start from this folder was found but not read: $problem."; return $null
            }
            $view = $map.CreateViewAccessor(0, 0, [IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read)
            try {
                $length = $view.ReadInt32(0)
                if ($length -gt 0 -and $length -le 4092) {
                    $bytes = New-Object byte[] $length
                    [void]$view.ReadArray(4, $bytes, 0, $length)
                    $page = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($bytes))
                    if ($page.State) { return $page }
                }
            } finally { $view.Dispose() }
        } catch {} finally { $map.Dispose() }
    }
    return $null
}
# A second start from the folder while another holds the mutex: what it does, by the page that one left. Code: the exit
# code, or $null when that one stopped meanwhile and this start goes on (it holds the mutex then). Url: the page to open,
# only an address of this PC's own organizer with its token. Text: what the console window says.
function Get-SecondStart($Instance, [int]$StoppingWaitMs = 60000) {
    # Why a page that was found was not read, if one was (Read-OrganizerPage sets it): for the text at the end.
    $script:OrganizerPageProblem = $null
    $page = if ($Instance.Denied) { $null } else { Read-OrganizerPage $Instance.Name }
    $state = if ($page) { [string]$page.State } else { '' }
    if ($state -eq 'running' -and [string]$page.Url -cmatch '^http://127\.0\.0\.1:[0-9]{1,5}/[0-9a-f]{32}/\z') {
        return [pscustomobject]@{ Code = 0; Url = [string]$page.Url; Text = 'The File Organizer is already running from this folder, in another window, so this start opens its page instead of starting a second one.' }
    }
    if ($state -eq 'starting') { return [pscustomobject]@{ Code = 1; Url = $null; Text = 'The File Organizer is starting from this folder in another window, and its page opens by itself in a moment, so it is not started a second time.' } }
    if ($state -eq 'stopping') {
        Write-Host 'The File Organizer from this folder is stopping in another window. This start waits for it (up to a minute)...'
        $again = Enter-OrganizerInstance $Instance.Name $StoppingWaitMs
        if ($again.Runs) { $script:Instance = $again; return [pscustomobject]@{ Code = $null; Url = $null; Text = 'It has stopped, so this start goes on.' } }
        return [pscustomobject]@{ Code = 1; Url = $null; Text = 'The File Organizer from this folder is still stopping in another window. Start it again in a moment.' }
    }
    return [pscustomobject]@{ Code = 1; Url = $null; Text = (Get-InstanceHeldText $Instance $script:OrganizerPageProblem) }
}
# Whether this copy is being removed, or was: the remover holds the folder's mutex while it removes the folder, and marks
# the folder before it removes anything (src\Remover.ps1). Asked once the mutex was tried, as the mark may have come while
# this start was loading (the check at the top of Organize-Files.ps1 was before), or the files may be gone.
function Test-OrganizerRemoved {
    return ((Test-Path -LiteralPath (Join-Path $script:AppRoot $script:RemovalMarkerName) -PathType Leaf) -or -not [IO.File]::Exists($script:AppScript))
}
# What a second start from the folder says when it does not run and has no page to open: the one that holds the mutex
# runs as administrator or for another account (its page is not looked for, or not seen), is the remover of this copy,
# or is an organizer whose page could not be left (Publish-OrganizerPage logged why). PageProblem: why the page that was
# found was not read (Read-OrganizerPage). A start run as administrator does not read the page of an organizer run
# without it, which runs in its own window.
function Get-InstanceHeldText($Instance, [string]$PageProblem) {
    # Its page was left by a program run without administrator rights: the organizer that runs, most likely, but another
    # program of this account could have made memory of that name first, so the text does not say which.
    if ($PageProblem -and $PageProblem -eq [OrganizerPhysical]::PageOfNonAdministrator) { return 'The File Organizer is already running from this folder, so it is not started a second time. This start runs as administrator, and does not read the page an organizer run without administrator rights leaves. If it runs in another window, use that window: it shows the address of its page ("Organizer page: ..."). If that window is closing, start this one again in a moment. To run it as administrator, close that one first.' }
    if ($Instance.Denied) { return 'The File Organizer is already running from this folder, as administrator or for another Windows account, so it does not start a second time. Use that one, or close it first.' }
    return 'The File Organizer is already running from this folder, or this copy of it is being removed, so it is not started a second time. If it runs in another window, that window shows the address of its page ("Organizer page: ..."). If it runs as administrator or for another Windows account, use it there. Otherwise start it again in a moment.'
}

# $Since and $LimitMs: a request read while Windows is waited for must arrive whole within the limit (the main loop
# gives none: its own read limit stays). Each read then waits for about the time left, renewed at most every 0.1 s (in
# line, as a call per byte is slow), and never for less than 0.25 s: a request still coming in is refused by the check
# here, on a sound connection, not by the socket's own limit (after which Windows says a connection can't be trusted).
function Read-HttpRequest($Client, [Diagnostics.Stopwatch]$Since = $null, [int]$LimitMs = 0) {
    $stream = $Client.GetStream()
    $readLimit = 0
    $headerBuffer = New-Object 'System.Collections.Generic.List[byte]'
    while ($headerBuffer.Count -lt 32768) {
        if ($Since) {
            $left = $LimitMs - [int]$Since.ElapsedMilliseconds
            if ($left -le 0) { throw 'The request did not arrive in time.' }
            $want = [Math]::Max($left, 250)
            if ($readLimit -eq 0 -or $want -le $readLimit - 100) { $Client.ReceiveTimeout = $want; $readLimit = $want }
        }
        $next = $stream.ReadByte()
        if ($next -lt 0) { return $null }
        $headerBuffer.Add([byte]$next)
        $count = $headerBuffer.Count
        if ($count -ge 4 -and $headerBuffer[$count - 4] -eq 13 -and $headerBuffer[$count - 3] -eq 10 -and
            $headerBuffer[$count - 2] -eq 13 -and $headerBuffer[$count - 1] -eq 10) { break }
    }
    if ($headerBuffer.Count -ge 32768) { throw 'HTTP request headers are too large.' }
    $headerText = [Text.Encoding]::ASCII.GetString($headerBuffer.ToArray())
    $headerEnd = $headerText.IndexOf("`r`n`r`n", [StringComparison]::Ordinal)
    if ($headerEnd -lt 0) { throw 'Malformed HTTP request.' }
    $lines = $headerText.Substring(0, $headerEnd) -split "`r`n"
    $requestLine = $lines[0] -split ' '
    if ($requestLine.Count -lt 2) { throw 'Malformed HTTP request line.' }
    $headers = @{}
    foreach ($line in $lines | Select-Object -Skip 1) {
        $colon = $line.IndexOf(':')
        if ($colon -gt 0) { $headers[$line.Substring(0, $colon).Trim().ToLowerInvariant()] = $line.Substring($colon + 1).Trim() }
    }
    [int]$length = 0
    if ($headers.ContainsKey('content-length')) {
        if (-not [int]::TryParse($headers['content-length'], [ref]$length) -or $length -lt 0) { throw 'Invalid request body size.' }
    }
    if ($length -gt 8388608) { throw 'Request body exceeds 8 MB.' }
    $bodyBytes = New-Object byte[] $length
    $offset = 0
    while ($offset -lt $length) {
        if ($Since) {
            $left = $LimitMs - [int]$Since.ElapsedMilliseconds
            if ($left -le 0) { throw 'The request did not arrive in time.' }
            $want = [Math]::Max($left, 250)
            if ($readLimit -eq 0 -or $want -le $readLimit - 100) { $Client.ReceiveTimeout = $want; $readLimit = $want }
        }
        $read = $stream.Read($bodyBytes, $offset, $length - $offset)
        if ($read -le 0) { throw 'Incomplete HTTP request body.' }
        $offset += $read
    }
    return [pscustomobject]@{ Stream = $stream; Method = $requestLine[0].ToUpperInvariant(); Target = $requestLine[1]; Body = [Text.Encoding]::UTF8.GetString($bodyBytes) }
}

# The body is text, or bytes (a picture of the photo review, which also gets its own, stricter Content-Security-Policy).
function Write-HttpResponse($Stream, [int]$Status, [string]$Type, [object]$Body, [string]$Policy = '') {
    $reason = switch ($Status) { 200 { 'OK' } 400 { 'Bad Request' } 404 { 'Not Found' } 409 { 'Conflict' } 422 { 'Unprocessable Entity' } 503 { 'Service Unavailable' } default { 'Internal Server Error' } }
    # (Assigned inside the branches: an if statement's output would hand the bytes on one by one.)
    if ($Body -is [byte[]]) { $bytes = $Body } else { $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes([string]$Body) }
    # A page's pictures: its own, and data: ones, for the empty icon both pages name so the browser asks for no favicon.
    # (img-src takes the place of default-src for pictures, so 'self' is named again.)
    if (-not $Policy) { $Policy = "default-src 'self'; connect-src 'self'; img-src 'self' data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'" }
    $headers = "HTTP/1.1 $Status $reason`r`nContent-Type: $Type`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nReferrer-Policy: no-referrer`r`nContent-Security-Policy: $Policy`r`n`r`n"
    $headerBytes = [Text.Encoding]::ASCII.GetBytes($headers)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($bytes.Length -gt 0) { $Stream.Write($bytes, 0, $bytes.Length) }
    $Stream.Flush()
}

# A page as it is served: what both pages share, next to the page, goes into it at its markers: the styles
# (web\common.css) into its stylesheet where it says /*__COMMON_CSS__*/, and the page code (web\common.js) into its
# script where it says __COMMON__. The testing data reads the pages' words the same way (Get-OrganizerPageWordsText).
function Read-PageText([string]$Path) {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $folder = Split-Path -Parent $Path
    $styles = [IO.File]::ReadAllText((Join-Path $folder 'common.css'), $utf8)
    $common = [IO.File]::ReadAllText((Join-Path $folder 'common.js'), $utf8)
    return [IO.File]::ReadAllText($Path, $utf8).Replace('/*__COMMON_CSS__*/', $styles).Replace('__COMMON__', $common)
}
$script:Html = Read-PageText (Join-Path $script:AppRoot 'web\index.html')
# The photo review's page (src\Photos.ps1), opened in a tab of its own.
$script:ReviewHtml = Read-PageText (Join-Path $script:AppRoot 'web\review.html')
