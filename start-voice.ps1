# Starts the dictation hotkey listener beside this launcher.
$voiceScript = Join-Path $PSScriptRoot 'global-voice.ps1'
if (-not (Test-Path -LiteralPath $voiceScript)) {
  throw "Aretha Voice Universal was not found at $voiceScript"
}
$powershell = Join-Path $env:SystemRoot (Join-Path 'System32' (Join-Path 'WindowsPowerShell' (Join-Path 'v1.0' 'powershell.exe')))
$instanceHash = [System.Security.Cryptography.SHA256]::Create()
try {
  $instanceBytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($PSScriptRoot).ToLowerInvariant())
  $instanceId = ([BitConverter]::ToString($instanceHash.ComputeHash($instanceBytes)) -replace '-', '').Substring(0, 16)
} finally { $instanceHash.Dispose() }
$readyName = 'Local\ArethaVoiceUniversalReady_' + $instanceId
$mutexName = 'Local\ArethaVoiceUniversalListener_' + $instanceId
$existing = $null
try {
  $existing = [System.Threading.Mutex]::OpenExisting($mutexName)
  if (-not $existing.WaitOne(0)) {
    Write-Output 'started already_running=true'
    exit 0
  }
  $existing.ReleaseMutex()
} catch [System.Threading.WaitHandleCannotBeOpenedException] {
} catch [System.Threading.AbandonedMutexException] {
  try { $existing.ReleaseMutex() } catch {}
} finally {
  if ($existing) { $existing.Dispose() }
}
$created = $false
$ready = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, $readyName, [ref]$created)
try {
  $p = Start-Process -FilePath $powershell -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-File', ('"' + $voiceScript + '"')) -WindowStyle Hidden -PassThru
  if (-not $ready.WaitOne(10000)) {
    if (-not $p.HasExited) { try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch {} }
    if ($p.HasExited) { throw ('Aretha Voice Universal encerrou na inicialização. Código: ' + $p.ExitCode) }
    throw 'Aretha Voice Universal não confirmou o registro dos atalhos em 10 segundos.'
  }
  if ($p.HasExited) { throw ('Aretha Voice Universal encerrou depois de registrar os atalhos. Código: ' + $p.ExitCode) }
  Write-Output ('started pid=' + $p.Id)
} finally {
  $ready.Dispose()
}
