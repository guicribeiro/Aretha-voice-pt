#requires -version 5.1
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path $env:TEMP ('voice-pt-install-ci-' + [guid]::NewGuid().ToString('N'))
$installRoot = Join-Path $testRoot 'install'
$legacyRoot = Join-Path $testRoot 'legacy'
$launcher = Join-Path $installRoot 'voice-pt.ps1'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Assert-Doctor([string]$ExpectedState) {
  $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File $launcher doctor 2>&1 | Out-String
  $exitCode = $LASTEXITCODE
  if ($exitCode -ne 0) { throw ('doctor returned {0}: {1}' -f $exitCode, $output) }
  foreach ($required in @('model=available', 'whisper=available', 'ffmpeg=available', ('listener=' + $ExpectedState))) {
    if ($output -notmatch [regex]::Escape($required)) { throw ('doctor output did not contain {0}: {1}' -f $required, $output) }
  }
  return $output
}

try {
  $null = New-Item -ItemType Directory -Path $testRoot, $legacyRoot -Force
  & (Join-Path $projectRoot 'install.ps1') -InstallRoot $installRoot -LegacyRoot $legacyRoot
  if (-not (Test-Path -LiteralPath (Join-Path $installRoot 'active.json') -PathType Leaf)) { throw 'Clean install did not create active.json.' }
  $initialDoctor = Assert-Doctor 'stopped'
  if ($initialDoctor -match 'model=missing|whisper=missing|ffmpeg=missing') { throw 'Clean install did not provide the required components.' }

  $legacyConfig = @{
    device = 'auto'
    language = 'pt'
    model = 'small-q5_1'
    threads = 3
    maxSeconds = 90
    minSeconds = 0.8
    recordHotkey = 'ctrl+shift+f11'
    cancelHotkey = 'ctrl+shift+f12'
    engine = 'server'
    serverPort = 18091
    vad = $true
    vocabulary = @('Voice PT CI')
    silenceGate = $true
    restoreClipboard = $false
    deliveryMode = 'paste'
    audioFilter = 'highpass=f=80'
    readyTimeoutMs = 1500
    warmup = $false
    keepRecordings = $false
    testSource = 'must-not-be-imported.wav'
  }
  $legacyConfig | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $legacyRoot 'config.json') -Encoding UTF8
  & (Join-Path $projectRoot 'install.ps1') -InstallRoot $installRoot -LegacyRoot $legacyRoot -MigrateLegacy -UseDefaultProfile
  $migrated = Get-Content -LiteralPath (Join-Path $installRoot 'data\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  if ($migrated.model -ne 'base' -or $migrated.engine -ne 'cli' -or $migrated.vad) { throw 'Explicit fallback did not select Base/CLI/VAD-off.' }
  if ($migrated.deliveryMode -ne 'preview' -or $migrated.testSource) { throw 'Migration did not keep preview mode or clear the test source.' }
  if ($migrated.threads -ne 3 -or $migrated.vocabulary -notcontains 'Voice PT CI') { throw 'Migration did not preserve supported preferences.' }
  $backups = Get-ChildItem -LiteralPath (Join-Path $installRoot 'data') -Filter 'config.migrated-*.json' -File
  if (-not $backups) { throw 'Migration did not back up the previous destination config.' }
  $null = Assert-Doctor 'stopped'

  & $powershell -NoProfile -ExecutionPolicy Bypass -File $launcher uninstall
  if (Test-Path -LiteralPath (Join-Path $installRoot 'active.json')) { throw 'Uninstall left active.json behind.' }
  if (-not (Test-Path -LiteralPath (Join-Path $installRoot 'data\config.json'))) { throw 'Uninstall did not preserve user config.' }
  if (-not (Test-Path -LiteralPath (Join-Path $installRoot 'data\ggml-base.bin'))) { throw 'Uninstall did not preserve the model.' }
  Write-Output 'PASS: clean install, pinned downloads, DirectShow check, local Whisper inference, explicit profile migration, doctor, and data-preserving uninstall.'
} finally {
  if (Test-Path -LiteralPath $testRoot) {
    $tempPrefix = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\'
    $resolvedRoot = [IO.Path]::GetFullPath($testRoot)
    if (-not $resolvedRoot.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $resolvedRoot) -notlike 'voice-pt-install-ci-*') {
      throw 'Safety check failed; test fixture was not removed.'
    }
    Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
  }
}
