$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$scriptPaths = @(
  (Join-Path $projectRoot 'global-voice.ps1'),
  (Join-Path $projectRoot 'start-voice.ps1'),
  (Join-Path $projectRoot 'install.ps1'),
  (Join-Path $projectRoot 'voice-pt.ps1'),
  (Join-Path $PSScriptRoot 'Validate-Install.ps1')
)

foreach ($scriptPath in $scriptPaths) {
  $tokens = $null
  $parseErrors = $null
  [System.Management.Automation.Language.Parser]::ParseFile(
    $scriptPath,
    [ref]$tokens,
    [ref]$parseErrors
  ) | Out-Null

  if ($parseErrors.Count -gt 0) {
    $messages = $parseErrors | ForEach-Object { $_.Message }
    throw ('PowerShell syntax errors in {0}: {1}' -f $scriptPath, ($messages -join '; '))
  }
}

$configPath = Join-Path $projectRoot 'config.example.json'
$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($config.deliveryMode -ne 'preview') { throw 'Preview must be the example delivery mode.' }
if ($config.device -ne 'auto') { throw 'The example must not bind to a personal microphone name.' }
if ($config.keepRecordings) { throw 'Recordings must be disabled by default.' }
$manifest = Get-Content -LiteralPath (Join-Path $projectRoot 'dependencies.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.appVersion -ne '2.2.0-beta.2') { throw 'The dependency manifest must be the single source for the beta version.' }

$source = Get-Content -LiteralPath (Join-Path $projectRoot 'global-voice.ps1') -Raw -Encoding UTF8
$stopBlock = ($source -split 'if \(\$Stop\) \{', 2)[1] -split 'exit 0', 2 | Select-Object -First 1
if ($stopBlock -match 'Get-CimInstance|Get-Process|Stop-Process|taskkill') {
  throw 'The stop command must not terminate processes by name.'
}
if ($source -notmatch 'OpenExisting\(\$script:stopEventName\)') {
  throw 'The stop command must signal the Voice PT listener.'
}
if ($source -match 'error\.detail|ReadToEnd\(\)') {
  throw 'Raw stderr must not be written to diagnostic logs.'
}
if ($source -notmatch 'microphone=no_devices' -or $source -notmatch 'microphone=selected_device_missing') {
  throw 'Doctor must distinguish missing microphones from a missing installation.'
}
if ($source -match '2\.2\.0-beta\.[0-9]') { throw 'The runtime must read its version from install metadata.' }

$functionAst = [System.Management.Automation.Language.Parser]::ParseInput(
  $source,
  [ref]$tokens,
  [ref]$parseErrors
).Find({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Get-WavSeconds'
}, $true)
if (-not $functionAst) { throw 'Get-WavSeconds was not found.' }
Invoke-Expression $functionAst.Extent.Text

$testDirectory = Join-Path ([IO.Path]::GetTempPath()) ('voice-pt-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testDirectory | Out-Null
try {
  $wavPath = Join-Path $testDirectory 'wav-with-extra-chunk.wav'
  $stream = [IO.File]::Create($wavPath)
  $writer = New-Object IO.BinaryWriter($stream)
  try {
    $writer.Write([Text.Encoding]::ASCII.GetBytes('RIFF'))
    $writer.Write([uint32]32048)
    $writer.Write([Text.Encoding]::ASCII.GetBytes('WAVE'))
    $writer.Write([Text.Encoding]::ASCII.GetBytes('fmt '))
    $writer.Write([uint32]16)
    $writer.Write([uint16]1)
    $writer.Write([uint16]1)
    $writer.Write([uint32]16000)
    $writer.Write([uint32]32000)
    $writer.Write([uint16]2)
    $writer.Write([uint16]16)
    $writer.Write([Text.Encoding]::ASCII.GetBytes('JUNK'))
    $writer.Write([uint32]4)
    $writer.Write([byte[]](1, 2, 3, 4))
    $writer.Write([Text.Encoding]::ASCII.GetBytes('data'))
    $writer.Write([uint32]32000)
    $writer.Write((New-Object byte[] 32000))
  } finally {
    $writer.Dispose()
  }

  $duration = Get-WavSeconds $wavPath
  if ($duration -ne 1) { throw ('WAV duration expected 1 second, got {0}.' -f $duration) }

  $brokenPath = Join-Path $testDirectory 'truncated.wav'
  [IO.File]::WriteAllBytes($brokenPath, [byte[]](82, 73, 70, 70, 0, 0, 0, 0))
  if ((Get-WavSeconds $brokenPath) -ne 0) { throw 'Truncated WAV should be rejected.' }
} finally {
  Remove-Item -LiteralPath $testDirectory -Recurse -Force
}

$deviceFunctions = [System.Management.Automation.Language.Parser]::ParseInput(
  $source,
  [ref]$tokens,
  [ref]$parseErrors
).FindAll({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -in @('Normalize-DeviceName', 'Resolve-Device')
}, $true)
foreach ($functionAst in $deviceFunctions) { Invoke-Expression $functionAst.Extent.Text }
function Get-AudioDevices { return @('Microphone A', 'Microphone B') }
if ((Resolve-Device 'auto') -ne 'audio=Microphone A') { throw 'Automatic microphone selection must be explicit and deterministic.' }
if ((Resolve-Device 'Microphone B') -ne 'audio=Microphone B') { throw 'The selected microphone must resolve by exact name.' }
$missingDeviceFailed = $false
try { Resolve-Device 'Not connected' | Out-Null } catch { $missingDeviceFailed = $_.Exception.Message -match '(?i)disponivel|not available' }
if (-not $missingDeviceFailed) { throw 'An unavailable selected microphone must fail instead of silently selecting another device.' }

$modelFunction = [System.Management.Automation.Language.Parser]::ParseInput(
  $source,
  [ref]$tokens,
  [ref]$parseErrors
).Find({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Resolve-ModelPath'
}, $true)
Invoke-Expression $modelFunction.Extent.Text
$script:cfg = @{ model = 'small-q5_1' }
$script:data = Join-Path $testDirectory 'model-data'
$script:base = Join-Path $testDirectory 'version'
$script:baseModel = Join-Path $script:data 'ggml-base.bin'
New-Item -ItemType Directory -Path $script:data, $script:base -Force | Out-Null
[IO.File]::WriteAllBytes($script:baseModel, [byte[]](1))
if (Resolve-ModelPath) { throw 'An unavailable requested model must not silently fall back to Base.' }
$smallPath = Join-Path $script:data 'ggml-small-q5_1.bin'
[IO.File]::WriteAllBytes($smallPath, [byte[]](1))
if ((Resolve-ModelPath) -ne $smallPath) { throw 'A compatible requested model should resolve from the data folder.' }

$previewAst = [System.Management.Automation.Language.Parser]::ParseInput(
  $source,
  [ref]$tokens,
  [ref]$parseErrors
).Find({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Show-TranscriptPreview'
}, $true)
if (-not $previewAst -or $previewAst.Extent.Text -match '\$editor\.ReadOnly\s*=\s*\$true') { throw 'The preview editor must allow corrections.' }
if ($previewAst.Extent.Text -notmatch 'Set-Clipboard\s+-Value\s+\$editor\.Text') { throw 'Copy must use the corrected preview text.' }
if ($previewAst.Extent.Text -notmatch '\$script:stopSignal\.WaitOne\(0\)' -or $previewAst.Extent.Text -notmatch 'PeekMessage') {
  throw 'The modal preview must continue to observe stop and cancel hotkeys.'
}

$installer = Get-Content -LiteralPath (Join-Path $projectRoot 'install.ps1') -Raw -Encoding UTF8
if ($installer -match '\$version\s*=\s*''2\.2\.0-beta\.1''') { throw 'The installer must not contain a separate hard-coded app version.' }
foreach ($expected in @('last-good.json', 'Stop-VersionListener', 'Test-WhisperModel', 'File]::Replace', '-UseDefaultProfile', 'Voice PT.lnk belongs to another target')) {
  if ($installer -notmatch [regex]::Escape($expected)) { throw ('Installer is missing a safety check: ' + $expected) }
}
$installerAst = [System.Management.Automation.Language.Parser]::ParseInput($installer, [ref]$tokens, [ref]$parseErrors)
$integrityFunctions = $installerAst.FindAll({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -in @('Get-PayloadFileHashes', 'Test-InstallFiles', 'Save-JsonAtomic')
}, $true)
foreach ($functionAst in $integrityFunctions) { Invoke-Expression $functionAst.Extent.Text }
function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
$version = [string]$manifest.appVersion
$packageRoot = $projectRoot
$integrityRoot = Join-Path $env:TEMP ('voice-pt-integrity-' + [guid]::NewGuid().ToString('N'))
try {
  foreach ($relative in @('global-voice.ps1', 'start-voice.ps1', 'whisper\Release\whisper-cli.exe', 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe')) {
    $destination = Join-Path $integrityRoot $relative
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force
    if ($relative -like '*.ps1') { Copy-Item -LiteralPath (Join-Path $projectRoot $relative) -Destination $destination }
    else { [IO.File]::WriteAllBytes($destination, [byte[]](1, 2, 3)) }
  }
  $marker = [ordered]@{
    version = $version
    sourceGlobalSha256 = Get-Sha256 (Join-Path $integrityRoot 'global-voice.ps1')
    sourceStartSha256 = Get-Sha256 (Join-Path $integrityRoot 'start-voice.ps1')
    files = @(Get-PayloadFileHashes $integrityRoot)
  }
  $marker | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $integrityRoot 'version.json') -Encoding UTF8
  if (-not (Test-InstallFiles $integrityRoot)) { throw 'A valid staged file inventory should pass installation integrity checks.' }
  [IO.File]::WriteAllBytes((Join-Path $integrityRoot 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe'), [byte[]](3, 2, 1))
  if (Test-InstallFiles $integrityRoot) { throw 'A modified installed dependency must be detected for repair.' }

  $atomicPath = Join-Path $integrityRoot 'atomic.json'
  Save-JsonAtomic $atomicPath @{ version = 'before' }
  Save-JsonAtomic $atomicPath @{ version = 'after' }
  $atomicValue = Get-Content -LiteralPath $atomicPath -Raw -Encoding UTF8 | ConvertFrom-Json
  if ($atomicValue.version -ne 'after') { throw 'Atomic JSON replacement did not preserve the new configuration.' }
  if (Get-ChildItem -LiteralPath $integrityRoot -Filter 'atomic.json.*.bak' -File) { throw 'Atomic JSON replacement left a backup file behind.' }
} finally {
  Remove-Item -LiteralPath $integrityRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output 'PASS: PowerShell parsing, profile defaults, stop isolation, privacy, WAV parsing, model and device selection, editable preview, listener control, and dependency integrity checks.'
