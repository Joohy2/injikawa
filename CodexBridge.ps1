$script:codexProcess = $null
$script:codexThreadId = $null
$script:codexThreadPersona = ''
$codexProject = Join-Path $PSScriptRoot 'CodexProject'
$codexThreadPath = Join-Path $PSScriptRoot 'CodexThread.txt'
$codexMessagesPath = Join-Path $PSScriptRoot 'CodexMessages.json'
function Update-CodexPersona {
    $script:codexPersonaInstructions = (Get-CharacterInstructions) + ' 현재 메시지와 이 대화를 바탕으로 답해. 도구를 사용하거나 할 일을 등록했다고 말하지 마.'
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $script:codexPersonaKey = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($script:codexPersonaInstructions))).Replace('-', '')
    } finally { $hash.Dispose() }
}
Update-CodexPersona

function Read-CodexThread {
    if (-not [IO.File]::Exists($codexThreadPath)) { return }
    $lines = [IO.File]::ReadAllLines($codexThreadPath)
    if (-not $lines.Length) { return }
    $thread = [guid]::Empty
    if ([guid]::TryParseExact($lines[0].Trim(), 'D', [ref]$thread)) {
        $script:codexThreadId = $thread.ToString('D')
        $script:codexThreadPersona = if ($lines.Length -gt 1) { $lines[1].Trim() } else { '' }
    }
}

function Save-CodexThread([string]$Id) {
    $pathTemp = $codexThreadPath + '.tmp'
    try {
        [IO.File]::WriteAllLines($pathTemp, [string[]]@($Id, $codexPersonaKey))
        if ([IO.File]::Exists($codexThreadPath)) { [IO.File]::Replace($pathTemp, $codexThreadPath, [NullString]::Value) }
        else { [IO.File]::Move($pathTemp, $codexThreadPath) }
    } finally {
        if ([IO.File]::Exists($pathTemp)) { [IO.File]::Delete($pathTemp) }
    }
}

function Open-CodexConversation {
    if (-not $script:codexThreadId) { return }
    try { Start-Process -FilePath ('codex://threads/' + $script:codexThreadId) }
    catch { Add-Bubble '데스크톱 앱에서 대화를 열지 못했어.' $false '인직카와' }
}

function Read-SavedCodexMessages {
    if (-not [IO.File]::Exists($codexMessagesPath)) { return }
    $content = [IO.File]::ReadAllText($codexMessagesPath) | ConvertFrom-Json
    $content | Where-Object { $_ -and $_.question -and $_.answer }
}

function Show-SavedCodexMessages {
    try { $saved = @(Read-SavedCodexMessages | Select-Object -Last 18) } catch { return }
    foreach ($pair in $saved) {
        Add-Bubble ([string]$pair.question) $true '나'
        Add-Bubble ([string]$pair.answer) $false '인직카와'
        Add-ChatHistory ([string]$pair.question) ([string]$pair.answer)
    }
}

function Save-CodexExchange([string]$Question, [string]$Answer) {
    $saved = @(Read-SavedCodexMessages | Select-Object -Last 17)
    $next = $saved + @(@{ question = $Question; answer = $Answer })
    $temp = $codexMessagesPath + '.tmp'
    try {
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject @($next) -Depth 3), [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($codexMessagesPath)) { [IO.File]::Replace($temp, $codexMessagesPath, [NullString]::Value) }
        else { [IO.File]::Move($temp, $codexMessagesPath) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Read-CodexOutput([string]$OutputText) {
    $result = @{ ThreadId = $null; Reply = $null; Completed = $false; ErrorText = $null }
    foreach ($line in ($OutputText -split '\r?\n')) {
        if (-not $line.StartsWith('{')) { continue }
        try { $entry = ConvertFrom-Json -InputObject $line } catch { continue }
        switch ($entry.type) {
            'thread.started' { $result.ThreadId = [string]$entry.thread_id }
            'item.completed' { if ($entry.item.type -eq 'agent_message') { $result.Reply = [string]$entry.item.text } }
            'turn.completed' { $result.Completed = $true }
            'turn.failed' { $result.ErrorText = [string]$entry.error.message }
            'error' { $result.ErrorText = [string]$entry.message }
        }
    }
    return $result
}

function Start-CodexReply([string]$Text, [switch]$Ephemeral, [switch]$StartNew) {
    Update-CodexPersona
    $script:codexIsEphemeral = $Ephemeral.IsPresent
    $useNewThread = $StartNew -or (-not $Ephemeral -and $script:codexThreadId -and $script:codexThreadPersona -ne $codexPersonaKey)
    $cli = Get-Command -Name codex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $exe = if ($cli) { $cli.Source } else { Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin\codex.exe' }
    if (-not [IO.File]::Exists($exe)) { throw [IO.FileNotFoundException]::new('Codex CLI') }
    [void][IO.Directory]::CreateDirectory($codexProject)

    $options = '-a never -s read-only --disable shell_tool --disable view_image --disable apps --disable computer_use --disable browser_use --disable browser_use_external --disable plugins --disable hooks --disable multi_agent -c forced_login_method=chatgpt -c web_search=disabled'
    $options += (' -c model_reasoning_effort=low -c "developer_instructions={0}{1}{0}"' -f [char]39, $codexPersonaInstructions)
    $arguments = $options + ' -C "' + $codexProject + '" exec --ignore-user-config --skip-git-repo-check --json'
    if ($Ephemeral) { $arguments += ' --ephemeral' }
    elseif ($script:codexThreadId -and -not $useNewThread) { $arguments += ' resume ' + $script:codexThreadId }
    $start = [Diagnostics.ProcessStartInfo]::new($exe, ($arguments + ' -'))
    $start.WorkingDirectory = $codexProject
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    $start.EnvironmentVariables.Remove('OPENAI_API_KEY')
    $start.EnvironmentVariables.Remove('CODEX_API_KEY')

    $script:codexProcess = [Diagnostics.Process]::Start($start)
    $script:codexStdout = $script:codexProcess.StandardOutput.ReadToEndAsync()
    $script:codexStderr = $script:codexProcess.StandardError.ReadToEndAsync()
    if ($useNewThread) {
        try { $history = @(Read-SavedCodexMessages | Select-Object -Last 6) } catch { $history = @() }
        if ($history.Count) {
            $historyJson = ConvertTo-Json -InputObject $history -Depth 3 -Compress
            $Text = "Use these saved exchanges for context only and follow the current style instructions. Then answer the latest message.`n$historyJson`n`nLatest message:`n$Text"
        }
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    $stdin = $script:codexProcess.StandardInput.BaseStream
    try { $stdin.Write($bytes, 0, $bytes.Length) } finally { $stdin.Dispose() }
    $script:codexDeadline = [DateTime]::UtcNow.AddMinutes(3)
}

function Stop-CodexReply {
    if (-not $script:codexProcess) { return }
    try { if (-not $script:codexProcess.HasExited) { $script:codexProcess.Kill() } } catch [InvalidOperationException] { }
    $script:codexProcess.Dispose()
    $script:codexProcess = $null
}

function Get-CodexError([string]$FailureText) {
    switch -Regex ($FailureText) {
        'usage limit|rate.limit|quota|insufficient.credits|usage_limit_reached' { return '계정의 사용 한도에 걸렸어. ChatGPT의 사용량 화면을 확인해 줘.' }
        'unauthorized|401|not logged|log in|authentication required' { return 'ChatGPT 계정에 연결하지 못했어. 데스크톱 앱에서 로그인 상태를 확인해 줘.' }
        'thread-store conflict|already has an active writer' { return 'Codex에서 이 대화를 사용 중이야. 잠시 뒤 다시 보내 줘.' }
        'thread.*not found|session.*not found|no (saved )?(session|rollout)' {
            $script:codexThreadId = $null
            $script:codexThreadPersona = ''
            $openCodexThread.IsEnabled = $false
            try { [IO.File]::Delete($codexThreadPath) } catch { }
            return '이전 대화를 찾지 못했어. 한 번 더 보내면 새 대화에서 답할게.'
        }
        default { return '답변을 받지 못했어. 잠시 뒤 다시 보내 줘.' }
    }
}

function Send-CodexMessage([switch]$Ephemeral) {
    $text = $messageInput.Text.Trim()
    if (-not $text -or $script:request -or $script:codexProcess) { return }
    try { Start-CodexReply $text -Ephemeral:$Ephemeral } catch {
        Stop-CodexReply
        if ($_.Exception -is [IO.FileNotFoundException]) { Add-Bubble '이 PC에 설치된 Codex를 찾지 못했어.' $false '인직카와' }
        else { Add-Bubble '답변을 시작하지 못했어. 잠시 뒤 다시 보내 줘.' $false '인직카와' }
        return
    }
    $script:codexPendingText = $text
    $script:codexRetried = $false
    Add-Bubble $text $true '나'
    $messageInput.Clear()
    Set-ChatBusy 'Codex'
    $codexTimer.Start()
}

$codexTimer = [Windows.Threading.DispatcherTimer]::new()
$codexTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$codexTimer.Add_Tick({
    if (-not $script:codexProcess) { $codexTimer.Stop(); return }
    $timeout = [DateTime]::UtcNow -ge $script:codexDeadline
    if (-not $timeout -and (-not $script:codexProcess.HasExited -or -not $script:codexStdout.IsCompleted -or -not $script:codexStderr.IsCompleted)) { return }
    $codexTimer.Stop()
    $sent = $false
    $retrying = $false
    try {
        if ($timeout) { Add-Bubble '응답 시간이 길어졌어. 필요하면 다시 보내 줘.' $false '인직카와'; return }
        $result = Read-CodexOutput ($script:codexStdout.GetAwaiter().GetResult())
        if ($script:codexProcess.ExitCode -ne 0 -or -not $result.Completed -or -not $result.Reply) {
            $failure = $result.ErrorText + "`n" + $script:codexStderr.GetAwaiter().GetResult()
            if (-not $script:codexIsEphemeral -and $script:codexThreadId -and -not $script:codexRetried -and
                $failure -match 'thread-store conflict|already has an active writer') {
                $script:codexRetried = $true
                Stop-CodexReply
                try {
                    Start-CodexReply $script:codexPendingText -StartNew
                    $codexTimer.Start()
                    $retrying = $true
                    return
                } catch {
                    Add-Bubble '새 Codex 대화를 시작하지 못했어. 다시 보내 줘.' $false '인직카와'
                    return
                }
            }
            Add-Bubble (Get-CodexError $failure) $false '인직카와'
            return
        }
        $thread = [guid]::Empty
        if (-not $script:codexIsEphemeral -and [guid]::TryParseExact($result.ThreadId, 'D', [ref]$thread)) {
            $script:codexThreadId = $thread.ToString('D')
            $script:codexThreadPersona = $codexPersonaKey
            try { Save-CodexThread $script:codexThreadId } catch { }
            $openCodexThread.IsEnabled = $true
        }
        Add-Bubble $result.Reply $false '인직카와'
        if (-not $script:codexIsEphemeral) {
            Add-ChatHistory $script:codexPendingText $result.Reply
            try { Save-CodexExchange $script:codexPendingText $result.Reply }
            catch { Add-Bubble '이번 답변은 표시했지만 위젯의 대화 기록에 저장하지 못했어.' $false '인직카와' }
        }
        $sent = $true
    } catch {
        Add-Bubble '응답을 읽지 못했어. 잠시 뒤 다시 보내 줘.' $false '인직카와'
    } finally {
        if (-not $retrying) {
            Stop-CodexReply
            if (-not $sent -and -not $messageInput.Text.Trim()) { $messageInput.Text = $script:codexPendingText }
            $script:codexPendingText = $null
            $script:codexIsEphemeral = $false
            $script:codexRetried = $false
            Set-ChatBusy ''
        }
    }
})
Read-CodexThread
$openCodexThread.IsEnabled = [bool]$script:codexThreadId
