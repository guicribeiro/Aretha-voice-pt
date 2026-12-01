$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$scriptPaths = @(
  (Join-Path $projectRoot 'global-voice.ps1'),
  (Join-Path $projectRoot 'start-voice.ps1'),
  (Join-Path $projectRoot 'install.ps1'),
  (Join-Path $projectRoot 'voice-pt.ps1')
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

Write-Output 'PASS: PowerShell parsing, sample config, stop isolation, log redaction, RIFF duration.'
