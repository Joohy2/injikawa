# Use the signed-in Codex Calendar connector. No model turn, shell tool,
# calendar mutation, or saved OAuth token is needed for this read.
$calendarReader = {
param([DateTime]$First, [DateTime]$Until, $control)
$ErrorActionPreference = 'Stop'
$limit = [DateTime]::UtcNow.AddSeconds(75)
function Invoke-CalendarRpc([string]$Method, $Parameters) {
    $id = [guid]::NewGuid().ToString('N')
    $json = ConvertTo-Json -InputObject @{method=$Method; id=$id; params=$Parameters} -Depth 10 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json + [Environment]::NewLine)
    $proc.StandardInput.BaseStream.Write($bytes,0,$bytes.Length)
    $proc.StandardInput.BaseStream.Flush()
    while ($true) {
        $pending = $proc.StandardOutput.ReadLineAsync()
        while (-not $pending.Wait(250)) {
            if ($control.Cancel -or [DateTime]::UtcNow -gt $limit) { throw 'TIMEOUT' }
        }
        if ($null -eq $pending.Result -or $control.Cancel) { throw 'RUNTIME' }
        $reply = ConvertFrom-Json -InputObject $pending.Result
        if ($reply.method -and $null -ne $reply.id) { throw 'APPROVAL' }
        if ($reply.id -ne $id) { continue }
        if ($reply.error) { throw 'RPC' }
        return $reply.result
    }
}
function Read-CalendarTool([ValidateSet('google_calendar.search_events','google_calendar.list_calendars')][string]$Name, $Options) {
    $result = Invoke-CalendarRpc 'mcpServer/tool/call' @{threadId=$tid;server='codex_apps';tool=$Name;arguments=$Options}
    if ($result.isError -or -not $result.structuredContent) { throw 'CONNECT' }
    $result.structuredContent
}
$exe = Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin\codex.exe'
if (-not [IO.File]::Exists($exe)) {
    $exe = (Get-Command codex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}
if (-not $exe) { throw 'CLI' }
$start = [Diagnostics.ProcessStartInfo]::new($exe,'app-server --listen stdio://')
$start.UseShellExecute = $false
$start.CreateNoWindow = $true
$start.RedirectStandardInput = $true
$start.RedirectStandardOutput = $true
$start.RedirectStandardError = $true
$start.StandardOutputEncoding = [Text.Encoding]::UTF8
$start.StandardErrorEncoding = [Text.Encoding]::UTF8
$start.WorkingDirectory = $env:LOCALAPPDATA
$start.EnvironmentVariables.Remove('OPENAI_API_KEY')
$start.EnvironmentVariables.Remove('CODEX_API_KEY')
$proc = [Diagnostics.Process]::Start($start)
try {
    $errors = $proc.StandardError.ReadToEndAsync()
    $null = Invoke-CalendarRpc 'initialize' @{clientInfo=@{name='injikawa';title='Injikawa';version='1.0.0'};capabilities=@{experimentalApi=$true}}
    $proc.StandardInput.WriteLine('{"method":"initialized"}')
    $thread = Invoke-CalendarRpc 'thread/start' @{ephemeral=$true;sandbox='read-only'}
    $tid = $thread.thread.id

    $sources = @('primary')
    $list = Read-CalendarTool 'google_calendar.list_calendars' @{max_results=250}
    foreach ($calendar in $list.calendars) {
        if ($calendar.selected -and -not $calendar.hidden -and $calendar.id -like '*#holiday@group.v.calendar.google.com') {
            $sources += [string]$calendar.id
        }
    }
    $culture = [Globalization.CultureInfo]::InvariantCulture
    foreach ($source in $sources) {
        $options = @{
            calendar_id = $source
            timezone_str = 'Asia/Seoul'
            time_min = ([DateTimeOffset]::new($First)).ToString('o',$culture)
            time_max = ([DateTimeOffset]::new($Until)).ToString('o',$culture)
            max_results = 100
        }
        do {
            if ($control.Cancel -or [DateTime]::UtcNow -gt $limit) { throw 'TIMEOUT' }
            $page = Read-CalendarTool 'google_calendar.search_events' $options
            if (-not $page.PSObject.Properties['events']) { throw 'FORMAT' }
            foreach ($item in $page.events) {
                if (-not $item.id -or $item.status -eq 'cancelled' -or $item.my_response_status -eq 'declined') { continue }
                # Only keep fields used by the calendar view.
                [pscustomobject]@{
                    id = "$source/$($item.id)"
                    title = [string]$item.summary
                    start = $item.start; end = $item.end
                    start_date = $item.start_date; end_date = $item.end_date
                    url = if ($item.display_url) { $item.display_url } else { $item.url }
                    meeting = [bool]$item.hangout_link
                }
            }
            $options.next_page_token = $page.next_page_token
        } while ($page.next_page_token)
    }
} finally {
    $proc.StandardInput.Close()
    if (-not $proc.WaitForExit(2000)) { $proc.Kill() }
    $proc.Dispose()
}
}

function ConvertTo-GoogleEntries([object[]]$Rows, [DateTime]$First, [DateTime]$Until) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $culture = [Globalization.CultureInfo]::InvariantCulture
    foreach ($row in $Rows) {
        if (-not $row.id -or -not $seen.Add([string]$row.id)) { continue }
        $allDay = [bool]$row.start_date
        if ($allDay) {
            $begin = [datetime]::ParseExact($row.start_date, 'yyyy-MM-dd', $culture)
            $end = if ($row.end_date) { [datetime]::ParseExact($row.end_date, 'yyyy-MM-dd', $culture) } else { $begin.AddDays(1) }
        } else {
            $begin = [datetimeoffset]::Parse($row.start,$culture,[Globalization.DateTimeStyles]::AssumeLocal).LocalDateTime
            $end = if ($row.end) { [datetimeoffset]::Parse($row.end,$culture,[Globalization.DateTimeStyles]::AssumeLocal).LocalDateTime } else { $begin }
            if ($end -le $begin) { $end = $begin.AddSeconds(1) }
        }
        $day = if ($begin.Date -lt $First) { $First } else { $begin.Date }
        $title = if ($row.title) { ($row.title -replace '[\r\n\t]+',' ').Trim() } else { '(제목 없음)' }
        # A multi-day event ends exclusively, including midnight and all-day events.
        while ($day -lt $end -and $day -lt $Until) {
            [pscustomobject]@{
                id = $row.id; date = $day.ToString('yyyy-MM-dd',$culture)
                time = if (-not $allDay -and $day -eq $begin.Date) { $begin.ToString('HH:mm',$culture) } else { '' }
                title = $title; kind = 'google'; google = $true; url = [string]$row.url
                meeting = $row.meeting -and $day -eq $begin.Date
            }
            $day = $day.AddDays(1)
        }
    }
}

function Open-GoogleEvent($Entry) {
    $url = [uri]::new([string]$Entry.url, [UriKind]::RelativeOrAbsolute)
    if (-not $url.IsAbsoluteUri -or $url.Scheme -ne 'https' -or $url.UserInfo -or -not $url.IsDefaultPort -or
        $url.Host -notin 'calendar.google.com','www.google.com' -or $url.AbsolutePath -notlike '/calendar/*') {
        $url = [uri]('https://calendar.google.com/calendar/r/day/' + $Entry.date.Replace('-','/'))
    }
    Start-Process -FilePath $url.AbsoluteUri
}

function Get-GoogleDraftUrl([DateTime]$Day,[string]$Time,[string]$Title,[string]$Notes) {
    $culture = [Globalization.CultureInfo]::InvariantCulture
    if ($Time) {
        $start = $Day.Date.Add([DateTime]::ParseExact($Time,'HH:mm',$culture).TimeOfDay).ToUniversalTime()
        $range = $start.ToString('yyyyMMddTHHmmssZ',$culture) + '/' + $start.AddHours(1).ToString('yyyyMMddTHHmmssZ',$culture)
    } else {
        $range = $Day.ToString('yyyyMMdd',$culture) + '/' + $Day.AddDays(1).ToString('yyyyMMdd',$culture)
    }
    'https://calendar.google.com/calendar/render?action=TEMPLATE&dates=' + [uri]::EscapeDataString($range) +
        '&text=' + [uri]::EscapeDataString($Title) + '&details=' + [uri]::EscapeDataString($Notes)
}

# Only the opt-in flag is stored locally. Month results stay in memory.
$googleFlag = Join-Path $PSScriptRoot 'GoogleCalendar.enabled'
$googleSwitch = $scheduleView.FindName('GoogleSwitch')
$googleRefresh = $scheduleView.FindName('GoogleRefresh')
$googleStatus = $scheduleView.FindName('GoogleStatus')
$googleSync = @{
    Month = $null; Events = @(); Worker = $null; Pending = $null; Next = [datetime]::MinValue
}
$googleSwitch.IsChecked = [IO.File]::Exists($googleFlag)

function Set-GoogleStatus([string]$Text, [string]$Tip = '') {
    $googleStatus.Text = $Text
    $googleStatus.ToolTip = if ($Tip) { $Tip } else { $Text }
}

function Reset-GoogleView {
    if ($googleSync.Worker) { $googleSync.Control.Cancel = $true }
    $googleSync.Events = @()
    $googleSync.Month = $script:scheduleMonth
    $googleSync.Next = [datetime]::UtcNow.AddMilliseconds(350)
    $googleRefresh.IsEnabled = $googleSwitch.IsChecked -and -not $googleSync.Worker
    if ($googleSwitch.IsChecked) { Set-GoogleStatus '불러오는 중…' }
    else { Set-GoogleStatus '연결하려면 왼쪽을 체크하세요' }
}

function Start-GoogleSync {
    $first = $script:scheduleMonth.AddDays(-[int]$script:scheduleMonth.DayOfWeek)
    $last = $script:scheduleMonth.AddMonths(1)
    $until = $last.AddDays((7 - [int]$last.DayOfWeek) % 7)
    $googleSync.First = $first
    $googleSync.Until = $until
    $googleSync.Control = [hashtable]::Synchronized(@{Cancel=$false})
    $googleRefresh.IsEnabled = $false
    Set-GoogleStatus '불러오는 중…'
    $ps = [PowerShell]::Create()
    try {
        [void]$ps.AddScript($calendarReader.ToString()).AddArgument($first).AddArgument($until).AddArgument($googleSync.Control)
        $googleSync.Pending = $ps.BeginInvoke()
        $googleSync.Worker = $ps
    } catch {
        $ps.Dispose()
        $googleRefresh.IsEnabled = $true
        $googleSync.Next = [datetime]::UtcNow.AddMinutes(10)
        Set-GoogleStatus '실행 실패 · 새로고침'
    }
}

function Complete-GoogleSync {
    $ps = $googleSync.Worker
    try {
        $items = $ps.EndInvoke($googleSync.Pending)
        if ($googleSync.Control.Cancel) { return }
        if ($ps.HadErrors) { throw 'CONNECT' }
        $events = @(ConvertTo-GoogleEntries $items $googleSync.First $googleSync.Until)
        $googleSync.Events = $events
        $stamp = [datetime]::Now.ToString('HH:mm')
        Set-GoogleStatus ("{0}건 · {1} 갱신" -f $items.Count, $stamp) '기본 캘린더와 선택된 공휴일 · 일정 화면을 열어 두면 10분마다 갱신'
        Render-Schedule
    } catch {
        if (-not $googleSync.Control.Cancel) {
            $message = if ($_.Exception.Message -match 'CLI') { 'Codex 설치 필요' }
                elseif ($_.Exception.Message -match 'TIMEOUT') { '시간 초과 · 다시 시도' }
                else { 'Codex 연결 확인' }
            if ($googleSync.Events.Count) { $message += ' · 이전 일정 표시 중' }
            Set-GoogleStatus $message 'Codex 앱에서 Google Calendar 연결과 로그인 상태를 확인한 뒤 새로고침하세요.'
        }
    } finally {
        if (-not $googleSync.Control.Cancel) { $googleSync.Next = [datetime]::UtcNow.AddMinutes(10) }
        $ps.Dispose()
        $googleSync.Worker = $null
        $googleSync.Pending = $null
        $googleRefresh.IsEnabled = [bool]$googleSwitch.IsChecked
    }
}

function Update-GoogleSync {
    if ($googleSync.Worker) {
        if ($googleSync.Pending.IsCompleted) { Complete-GoogleSync }
        return
    }
    if ($googleSwitch.IsChecked -and $scheduleView.IsVisible -and [datetime]::UtcNow -ge $googleSync.Next) {
        Start-GoogleSync
    }
}
$googleSwitch.Add_Click({
    try {
        if ($googleSwitch.IsChecked) { [IO.File]::WriteAllText($googleFlag,'1') }
        elseif ([IO.File]::Exists($googleFlag)) { [IO.File]::Delete($googleFlag) }
    } catch {
        $googleSwitch.IsChecked = -not $googleSwitch.IsChecked
        Set-GoogleStatus '설정을 저장하지 못했어.'
        return
    }
    Reset-GoogleView
    Render-Schedule
    if ($googleSwitch.IsChecked) { Start-GoogleSyncIfIdle }
})
function Start-GoogleSyncIfIdle {
    $googleSync.Next = [datetime]::MinValue
    Update-GoogleSync
}
$googleRefresh.Add_Click({ Start-GoogleSyncIfIdle })
$googleTimer = [Windows.Threading.DispatcherTimer]::new()
$googleTimer.Interval = [TimeSpan]::FromMilliseconds(450)
$googleTimer.Add_Tick({ Update-GoogleSync })
$pet.Add_ContentRendered({ $googleTimer.Start() })
$pet.Add_Closed({
    $googleTimer.Stop()
    if ($googleSync.Worker) {
        $googleSync.Control.Cancel = $true
        $googleSync.Worker.Dispose()
    }
})
Reset-GoogleView
