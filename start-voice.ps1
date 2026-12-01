# Starts the dictation hotkey listener beside this launcher.
$voiceScript = Join-Path $PSScriptRoot 'global-voice.ps1'
if (-not (Test-Path -LiteralPath $voiceScript)) {
  throw "Voice PT was not found at $voiceScript"
}
$p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $voiceScript + '"')) -WindowStyle Hidden -PassThru
Write-Output ("started pid=" + $p.Id)
