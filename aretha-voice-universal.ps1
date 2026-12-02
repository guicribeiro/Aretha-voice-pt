#requires -version 5.1
[CmdletBinding()]
param(
  [Parameter(Position=0)]
  [ValidateSet('doctor', 'start', 'stop', 'rollback', 'uninstall')]
  [string]$Command = 'doctor'
)
$ErrorActionPreference = 'Stop'
$installRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$activePath = Join-Path $installRoot 'active.json'
$lastGoodPath = Join-Path $installRoot 'last-good.json'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $activePath -PathType Leaf)) { throw 'Aretha Voice Universal is not installed in this profile.' }
$active = Get-Content -LiteralPath $activePath -Raw -Encoding UTF8 | ConvertFrom-Json
$scriptPath = Join-Path $active.versionPath 'global-voice.ps1'
$env:ARETHA_VOICE_UNIVERSAL_DATA_DIR = $active.dataPath

function Get-InstanceId([string]$VersionPath) {
  $hash = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($VersionPath).ToLowerInvariant())
    return (([BitConverter]::ToString($hash.ComputeHash($bytes)) -replace '-', '').Substring(0, 16))
  } finally { $hash.Dispose() }
}

function Test-ListenerRunning([string]$VersionPath) {
  $listenerMutex = $null
  try {
    $name = 'Local\ArethaVoiceUniversalListener_' + (Get-InstanceId $VersionPath)
    $listenerMutex = [System.Threading.Mutex]::OpenExisting($name)
    try {
      if ($listenerMutex.WaitOne(0)) {
        $listenerMutex.ReleaseMutex()
        return $false
      }
      return $true
    } catch [System.Threading.AbandonedMutexException] {
      try { $listenerMutex.ReleaseMutex() } catch {}
      return $false
    }
  } catch [System.Threading.WaitHandleCannotBeOpenedException] {
    return $false
  } finally {
    if ($listenerMutex) { $listenerMutex.Dispose() }
  }
}

function Stop-Listener([string]$VersionPath, [int]$TimeoutSeconds = 10) {
  if (-not (Test-ListenerRunning $VersionPath)) { return $true }
  $listenerScript = Join-Path $VersionPath 'global-voice.ps1'
  & $powershell -NoProfile -File $listenerScript -Stop | Out-Null
  if ($LASTEXITCODE -ne 0) { return $false }
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    if (-not (Test-ListenerRunning $VersionPath)) { return $true }
    Start-Sleep -Milliseconds 200
  }
  return (-not (Test-ListenerRunning $VersionPath))
}

function Start-Listener($Target) {
  $listenerScript = Join-Path $Target.versionPath 'start-voice.ps1'
  if (-not (Test-Path -LiteralPath $listenerScript -PathType Leaf)) { throw ('Listener startup script is missing: ' + $listenerScript) }
  $previousDataDirectory = $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR
  try {
    $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR = $Target.dataPath
    & $powershell -NoProfile -File $listenerScript
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { throw ('Listener startup failed with exit code ' + $exitCode) }
    if (-not (Test-ListenerRunning $Target.versionPath)) { throw 'Listener startup did not leave a running instance.' }
  } finally {
    $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR = $previousDataDirectory
  }
}

function Save-Active($Target) {
  $tempPath = $activePath + '.new'
  $Target | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $tempPath -Encoding UTF8
  Move-Item -LiteralPath $tempPath -Destination $activePath -Force
}

switch ($Command) {
  'doctor' {
    $requiredFiles = @(
      $scriptPath,
      (Join-Path $active.versionPath 'start-voice.ps1'),
      (Join-Path $active.versionPath 'whisper/Release/whisper-cli.exe'),
      (Join-Path $active.versionPath 'ffmpeg/node_modules/ffmpeg-static/ffmpeg.exe'),
      (Join-Path $active.dataPath 'config.json')
    )
    foreach ($path in $requiredFiles) {
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Required file is missing: ' + $path) }
    }
    & $powershell -NoProfile -File $scriptPath -Status
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    & $powershell -NoProfile -File $scriptPath -ListDevices
  }
  'start' {
    if (Test-ListenerRunning $active.versionPath) {
    Write-Output 'Aretha Voice Universal is already running.'
    } else {
      Start-Listener $active
    }
  }
  'stop' {
    if (-not (Stop-Listener $active.versionPath)) { throw 'The listener did not stop within 10 seconds.' }
    Write-Output 'Aretha Voice Universal stopped.'
  }
  'rollback' {
    if (-not (Test-Path -LiteralPath $lastGoodPath -PathType Leaf)) { throw 'No known-good version is recorded for rollback.' }
    $previous = Get-Content -LiteralPath $lastGoodPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not (Test-Path -LiteralPath (Join-Path $previous.versionPath 'global-voice.ps1') -PathType Leaf)) { throw 'The known-good version is incomplete.' }
    if (-not (Stop-Listener $active.versionPath)) { throw 'The active listener could not be stopped; rollback was cancelled.' }
    $current = $active
    try {
      Save-Active $previous
      Start-Listener $previous
      $current | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $lastGoodPath -Encoding UTF8
      Write-Output ('Rolled back to version ' + $previous.version)
    } catch {
      Save-Active $current
      try { Start-Listener $current } catch {}
      throw
    }
  }
  'uninstall' {
    $startupPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Aretha Voice Universal.lnk'
    if (Test-Path -LiteralPath $startupPath) {
      $shell = New-Object -ComObject WScript.Shell
      $shortcut = $shell.CreateShortcut($startupPath)
      if ($shortcut.Arguments -notlike ('*' + $installRoot + '*')) { throw 'Aretha Voice Universal.lnk belongs to another installation and was kept.' }
    }
    if (-not (Stop-Listener $active.versionPath)) { throw 'The listener is still running. No files were removed.' }
    if (Test-Path -LiteralPath $startupPath) { Remove-Item -LiteralPath $startupPath -Force }
    foreach ($path in @((Join-Path $installRoot 'versions'), (Join-Path $installRoot 'downloads'))) {
      if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
    }
    Remove-Item -LiteralPath $lastGoodPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $activePath -Force
    Write-Warning ('The data folder was preserved with config.json, models and logs: ' + (Join-Path $installRoot 'data'))
  }
}
