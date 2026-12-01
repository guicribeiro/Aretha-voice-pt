# Starts the dictation hotkey listener beside this launcher.
$voiceScript = Join-Path $PSScriptRoot 'global-voice.ps1'
if (-not (Test-Path -LiteralPath $voiceScript)) {
  throw "Voice PT was not found at $voiceScript"
}
$powershell = Join-Path $env:SystemRoot (Join-Path 'System32' (Join-Path 'WindowsPowerShell' (Join-Path 'v1.0' 'powershell.exe')))
$instanceHash = [System.Security.Cryptography.SHA256]::Create()
try {
  $instanceBytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($PSScriptRoot).ToLowerInvariant())
  $instanceId = ([BitConverter]::ToString($instanceHash.ComputeHash($instanceBytes)) -replace '-', '').Substring(0, 16)
} finally { $instanceHash.Dispose() }
$readyName = 'Local\VoicePTReady_' + $instanceId
$created = $false
$ready = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, $readyName, [ref]$created)
try {
  $p = Start-Process -FilePath $powershell -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-File', ('"' + $voiceScript + '"')) -WindowStyle Hidden -PassThru
  if (-not $ready.WaitOne(10000)) {
    if ($p.HasExited) { throw ('Voice PT encerrou na inicialização. Código: ' + $p.ExitCode) }
    throw 'Voice PT não confirmou o registro dos atalhos em 10 segundos.'
  }
  Write-Output ('started pid=' + $p.Id)
} finally {
  $ready.Dispose()
}
