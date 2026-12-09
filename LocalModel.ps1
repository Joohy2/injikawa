$script:localServer = $null
$script:localEndpoint = $null
$script:modelName = 'qwen3:4b'

function Start-LocalModel {
    if ($script:localServer -and -not $script:localServer.HasExited) { return }
    if ($script:localServer) { $script:localServer.Dispose() }

    $ollama = Get-Command -Name ollama.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $exe = if ($ollama) { $ollama.Source } else { Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe' }
    if (-not (Test-Path -LiteralPath $exe)) { throw '이 PC에서 Ollama를 찾지 못했어.' }

    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    $start = [Diagnostics.ProcessStartInfo]::new($exe, 'serve')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.EnvironmentVariables['OLLAMA_HOST'] = "127.0.0.1:$port"
    $start.EnvironmentVariables['OLLAMA_NO_CLOUD'] = '1'
    $start.EnvironmentVariables['OLLAMA_KEEP_ALIVE'] = '1m'
    $script:localServer = [Diagnostics.Process]::Start($start)
    $script:localEndpoint = "http://127.0.0.1:$port/api/chat"
}

function Stop-LocalModel {
    if (-not $script:localServer) { return }
    try { if (-not $script:localServer.HasExited) { $script:localServer.Kill() } } catch [InvalidOperationException] { }
    $script:localServer.Dispose()
    $script:localServer = $null
}
