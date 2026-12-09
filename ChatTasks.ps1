$script:waitingForTaskDetail = $false
$taskReplySchema = @{
    type = 'object'
    properties = @{
        action = @{ type = 'string'; enum = @('add', 'clarify', 'chat') }
        tasks = @{
            type = 'array'
            items = @{
                type = 'object'
                properties = @{ title = @{ type = 'string' }; due = @{ type = 'string' } }
                required = @('title', 'due')
            }
        }
        reply = @{ type = 'string' }
    }
    required = @('action', 'tasks', 'reply')
}
$taskReferencePattern = '^(?:(?:이거|그거|전부|위(?:에)?\s*(?:내용|거))\s*(?:를|을)?\s*)?(?:할\s*일(?:\s*목록)?에\s*)?(?:다\s*)?(?:넣|추가|등록|저장)(?:어|어\s*줘|해|해\s*줘|하기)?[.!?\s]*$'

function Add-ChatHistory([string]$Question, [string]$Answer) {
    $script:history.Add(@{ role = 'user'; content = $Question })
    $script:history.Add(@{ role = 'assistant'; content = $Answer })
    if ($script:history.Count -gt 16) { $script:history.RemoveRange(0, 2) }
}

function Get-RecentNumberedTasks([string]$Text) {
    if ($Text -notmatch $taskReferencePattern) { return }
    $recent = @($script:history | Where-Object role -eq 'user')
    $parts = [Collections.Generic.List[string]]::new()
    for ($index = $recent.Count - 1; $index -ge 0; $index--) {
        $content = $recent[$index].content
        if ($content -notmatch '^\s*[1-9]\d?[.)번]\s+') { break }
        $parts.Insert(0, $content)
        if ($content -match '^\s*1[.)번]\s+') { break }
    }
    $numberedText = $parts -join "`n"
    if ($numberedText -match '알림|리마인드|알려\s*줘|\d{1,2}:\d{2}') { return }
    foreach ($match in [regex]::Matches($numberedText, '(?s)(?:^|\s)(?<number>[1-9]\d?)[.)번]\s+(?<title>.*?)(?=\s+[1-9]\d?[.)번]\s+|\z)')) {
        $title = $match.Groups['title'].Value.Trim()
        if ($title) { @{ title = $match.Groups['number'].Value + '. ' + $title; due = '' } }
    }
}

function Test-TaskRequest([string]$Text) {
    $mentionsTasks = $Text -match '할\s*일|투두|알림|리마인드|목록'
    $asksToAdd = $Text -match '추가|등록|넣(?:어|고)|적어|저장|알려|기록|기억해'
    $timedReminder = $Text -match '알려[\s줘]|알려줘' -and $Text -match '오늘|내일|모레|시\s*에|\d{1,2}:\d{2}'
    return ($mentionsTasks -and $asksToAdd) -or $timedReminder -or $Text -match $taskReferencePattern
}

function Get-TaskInstructions {
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm (dddd)'
    @"
현재 사용자 PC 날짜와 시각은 $now 이야. 마지막 사용자 말이 실제 할 일 추가 요청인지 판단해서 JSON으로 답해.
등록 요청이면 action=add. tasks 배열에 실제 작업을 하나씩 넣고, 각 title은 행동만 200자 이내로 적어. 번호가 있으면 원래 번호를 제목 앞에 유지하고 새로 번호를 매기지 마.
사용자가 “이거 할 일에 다 넣어줘”라고 하면 앞 대화에서 사용자가 나열한 작업을 찾아 각각 분리해. 요청 문장 자체, 없는 번호, 도우미가 임의로 덧붙인 제안은 저장하지 마.
예를 들어 “4. CI/CD 조사 5. Cloudflare 설정”은 “4. CI/CD 조사”, “5. Cloudflare 설정” 두 항목이야.
각 작업의 알림 날짜와 시간이 모두 명확하면 그 항목의 due에 현지 시각을 yyyy-MM-dd HH:mm 형식으로 넣어. 알림이 없으면 due는 빈 문자열이야.
앞에서 날짜나 제목을 물었다면 마지막 답과 그 요청을 이어서 해석해. 가리키는 작업을 찾을 수 없거나 요청한 알림 시간이 불명확하면 action=clarify, tasks=[], reply에 질문 하나를 적어.
사용법 질문, 가정, 예시 요청이면 action=chat, tasks=[], reply에 친근한 한국어 답변을 적어. 지금 실제로 저장했다는 말은 쓰지 마.
"@
}

function Get-ExplicitTaskTime([string]$Request) {
    $dayMatch = [regex]::Match($Request, '오늘|내일|모레|\d{4}-\d{2}-\d{2}')
    $timeMatch = [regex]::Match($Request, '(?:(오전|오후|아침|점심|저녁|밤|새벽)\s*)?(?<!\d)(\d{1,2})(?:\s*:\s*([0-5]\d)|\s*시(?:\s*(반|[0-5]?\d\s*분))?)')
    if (-not $dayMatch.Success -or -not $timeMatch.Success) { return $null }
    $day = switch ($dayMatch.Value) {
        '오늘' { [DateTime]::Today }
        '내일' { [DateTime]::Today.AddDays(1) }
        '모레' { [DateTime]::Today.AddDays(2) }
        default {
            $parsedDay = [DateTime]::MinValue
            if ([DateTime]::TryParseExact($dayMatch.Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsedDay)) { $parsedDay }
        }
    }
    if (-not $day) { return $null }
    $hour = [int]$timeMatch.Groups[2].Value
    $period = $timeMatch.Groups[1].Value
    if ($period -and $hour -gt 12) { return $null }
    if ($period -in '오후', '점심', '저녁', '밤') { $hour = ($hour % 12) + 12 }
    if ($period -in '오전', '아침', '새벽') { $hour = $hour % 12 }
    if ($hour -gt 23) { return $null }
    $minute = 0
    if ($timeMatch.Groups[3].Success) { $minute = [int]$timeMatch.Groups[3].Value }
    elseif ($timeMatch.Groups[4].Value -eq '반') { $minute = 30 }
    elseif ($timeMatch.Groups[4].Success) { $minute = [int]($timeMatch.Groups[4].Value -replace '\D', '') }
    return $day.AddHours($hour).AddMinutes($minute)
}

function Resolve-TaskReply([string]$Json) {
    $script:waitingForTaskDetail = $false
    try { $result = ConvertFrom-Json -InputObject $Json } catch { $script:waitingForTaskDetail = $true; return '할 일을 정확히 알아듣지 못했어. 제목과 알림 시간을 다시 한 번 적어 줘.' }
    if ($result.action -ne 'add') {
        $script:waitingForTaskDetail = $result.action -eq 'clarify'
        if ([string]::IsNullOrWhiteSpace($result.reply)) { return '어떤 할 일을 추가할지 한 번 더 알려 줘.' }
        return [string]$result.reply
    }

    $proposed = @($result.tasks | Where-Object { $null -ne $_ })
    if (-not $proposed.Count -or $proposed.Count -gt 20) {
        $script:waitingForTaskDetail = $true
        return '목록에 넣을 실제 할 일을 한 번만 적어 줘.'
    }
    $items = @(
        foreach ($task in $proposed) {
            $title = ([string]$task.title).Trim()
            if (-not $title -or $title.Length -gt 200 -or
                $title -match $taskReferencePattern) {
                $script:waitingForTaskDetail = $true
                return '목록에 넣을 실제 할 일을 한 번만 적어 줘.'
            }
            $dueUtc = $null
            $date = if ($proposed.Count -eq 1) { Get-ExplicitTaskTime $script:pendingTurn.content }
            $dueText = ([string]$task.due).Trim()
            if ($date -or $dueText) {
                if (-not $date) {
                    $date = [DateTime]::MinValue
                    [void][DateTime]::TryParseExact($dueText.Replace('T', ' '), [string[]]@('yyyy-MM-dd HH:mm', 'yyyy-MM-dd HH:mm:ss'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date)
                }
                if ($date -le (Get-Date)) {
                    $script:waitingForTaskDetail = $true
                    return '알림 날짜랑 시각을 다시 알려 줘. 예를 들면 “내일 오전 10시”라고 하면 돼.'
                }
                $dueUtc = [DateTimeOffset]::new($date).ToUniversalTime().ToString('o')
            }
            [pscustomobject]@{ id = [guid]::NewGuid().ToString('n'); title = $title; dueUtc = $dueUtc; done = $false; notified = $false }
        }
    )
    try { Save-Tasks (@($script:tasks) + $items) } catch { return '할 일 목록을 저장하지 못했어.' }
    Render-Tasks
    $lines = @(
        foreach ($item in $items) {
            if ($item.dueUtc) {
                $date = [DateTimeOffset]::Parse($item.dueUtc).ToLocalTime()
                '- ' + $item.title + ' (알림 ' + $date.ToString('MM/dd HH:mm') + ')'
            } else { '- ' + $item.title }
        }
    )
    return ("오, 할 일 " + $items.Count + "개 추가했어.`n" + ($lines -join "`n"))
}
