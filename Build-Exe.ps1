param([string]$Output = (Join-Path $PSScriptRoot 'dist\Injikawa.exe'))

$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not [IO.File]::Exists($compiler)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not [IO.File]::Exists($compiler)) { throw '.NET Framework C# compiler was not found.' }

$target = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
$arguments = @('/nologo', '/target:winexe', '/optimize+', '/reference:System.Windows.Forms.dll', "/out:$target")
foreach ($name in @('Injikawa.ps1', 'LocalModel.ps1', 'Tasks.ps1', 'ChatTasks.ps1', 'WindowsControls.ps1', 'CodexBridge.ps1', 'Schedule.ps1', 'Pomodoro.ps1', 'GoogleCalendar.ps1')) {
    $arguments += '/resource:' + (Join-Path $PSScriptRoot $name) + ',' + $name
}
$arguments += Join-Path $PSScriptRoot 'InjikawaLauncher.cs'
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { throw "C# build failed: $LASTEXITCODE" }
Get-Item -LiteralPath $target
