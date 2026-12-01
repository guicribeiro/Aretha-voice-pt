#requires -version 5.1
[CmdletBinding()]
param(
  [switch]$StartWithWindows,
  [switch]$MigrateLegacy,
  [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Voice-PT'),
  [string]$LegacyRoot = (Join-Path $env:USERPROFILE (Join-Path '.local' (Join-Path 'share' 'voice-opencode')))
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot)
$packageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifest = Get-Content -LiteralPath (Join-Path $packageRoot 'dependencies.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$dataRoot = Join-Path $InstallRoot 'data'
$versionsRoot = Join-Path $InstallRoot 'versions'
$version = '2.2.0-beta.1'
$versionRoot = Join-Path $versionsRoot $version
$launcherPath = Join-Path $InstallRoot 'voice-pt.ps1'
$activePath = Join-Path $InstallRoot 'active.json'
$startupPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Voice PT.lnk'
$lock = $null
$lockHeld = $false

function Get-Sha256([string]$Path) {
  (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-VerifiedDownload($Artifact, [string]$Destination) {
  if (Test-Path -LiteralPath $Destination -PathType Leaf) {
    if ((Get-Sha256 $Destination) -eq $Artifact.sha256.ToLowerInvariant()) { return }
    Remove-Item -LiteralPath $Destination -Force
  }
  $partial = $Destination + '.part'
  Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
  Write-Output ('Baixando componente ' + $Artifact.version)
  Invoke-WebRequest -Uri $Artifact.url -OutFile $partial -UseBasicParsing
  if ((Get-Sha256 $partial) -ne $Artifact.sha256.ToLowerInvariant()) {
    Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    throw ('SHA-256 inválido para ' + $Artifact.url)
  }
  Move-Item -LiteralPath $partial -Destination $Destination -Force
}

function Expand-VerifiedArchive([string]$Archive, [string]$Destination) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead($Archive)
  try {
    if ($zip.Entries.Count -gt 20000) { throw 'ZIP excede o limite de arquivos esperado.' }
    $totalBytes = [long]0
    foreach ($entry in $zip.Entries) {
      $segments = $entry.FullName -split '[\/]'
      if ($entry.FullName.StartsWith('/') -or $entry.FullName -match '^[A-Za-z]:' -or $segments -contains '..') {
        throw ('ZIP contem caminho inválido: ' + $entry.FullName)
      }
      $totalBytes += $entry.Length
      if ($totalBytes -gt 2000000000) { throw 'ZIP excede o limite de extração esperado.' }
    }
  } finally { $zip.Dispose() }
  Expand-Archive -LiteralPath $Archive -DestinationPath $Destination -Force
}

try {
  if ([Environment]::Is64BitOperatingSystem -eq $false) { throw 'Voice PT exige Windows x64.' }
  $lock = New-Object System.Threading.Mutex($false, 'Local\VoicePTInstall')
  if (-not $lock.WaitOne(0)) { throw 'Outra instalação do Voice PT está em andamento.' }
  $lockHeld = $true
  $null = New-Item -ItemType Directory -Path $InstallRoot, $dataRoot, $versionsRoot -Force
  $archiveRoot = Join-Path $InstallRoot 'downloads'
  $null = New-Item -ItemType Directory -Path $archiveRoot -Force
  $whisperZip = Join-Path $archiveRoot 'whisper-bin-x64.zip'
  $ffmpegZip = Join-Path $archiveRoot 'ffmpeg-7.1.1-full_build.zip'
  $baseModel = Join-Path $dataRoot 'ggml-base.bin'
  Get-VerifiedDownload $manifest.whisperCpp $whisperZip
  Get-VerifiedDownload $manifest.ffmpeg $ffmpegZip
  Get-VerifiedDownload $manifest.modelBase $baseModel

  if (-not (Test-Path -LiteralPath $versionRoot)) {
    $stagingRoot = Join-Path $versionsRoot ($version + '.staging-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $stagingRoot -Force
    try {
      Copy-Item -LiteralPath (Join-Path $packageRoot 'global-voice.ps1') -Destination $stagingRoot
      Copy-Item -LiteralPath (Join-Path $packageRoot 'start-voice.ps1') -Destination $stagingRoot
      $whisperExtract = Join-Path $stagingRoot 'whisper-extract'
      $ffmpegExtract = Join-Path $stagingRoot 'ffmpeg-extract'
      Expand-VerifiedArchive $whisperZip $whisperExtract
      Expand-VerifiedArchive $ffmpegZip $ffmpegExtract
      $whisperRelease = Join-Path $stagingRoot (Join-Path 'whisper' 'Release')
      $null = New-Item -ItemType Directory -Path $whisperRelease -Force
      Copy-Item -Path (Join-Path $whisperExtract (Join-Path 'Release' '*')) -Destination $whisperRelease -Recurse -Force
      $ffmpegExe = Get-ChildItem -LiteralPath $ffmpegExtract -Filter ffmpeg.exe -File -Recurse | Select-Object -First 1
      if (-not $ffmpegExe) { throw 'O ZIP do FFmpeg não contém ffmpeg.exe.' }
      $ffmpegTarget = Join-Path $stagingRoot (Join-Path 'ffmpeg' (Join-Path 'node_modules' 'ffmpeg-static'))
      $null = New-Item -ItemType Directory -Path $ffmpegTarget -Force
      Copy-Item -Path (Join-Path $ffmpegExe.Directory.FullName '*') -Destination $ffmpegTarget -Recurse -Force
      Remove-Item -LiteralPath $whisperExtract, $ffmpegExtract -Recurse -Force
      if (-not (Test-Path -LiteralPath (Join-Path $whisperRelease 'whisper-cli.exe'))) { throw 'whisper-cli.exe ausente após extração.' }
      if (-not (Test-Path -LiteralPath (Join-Path $ffmpegTarget 'ffmpeg.exe'))) { throw 'ffmpeg.exe ausente após extração.' }
      Move-Item -LiteralPath $stagingRoot -Destination $versionRoot
    } catch {
      Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue
      throw
    }
  }

  if ($MigrateLegacy -and (Test-Path -LiteralPath (Join-Path $LegacyRoot 'config.json'))) {
    $old = Get-Content -LiteralPath (Join-Path $LegacyRoot 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $new = Get-Content -LiteralPath (Join-Path $packageRoot 'config.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in @('device', 'language', 'threads', 'maxSeconds', 'minSeconds', 'recordHotkey', 'cancelHotkey', 'audioFilter', 'keepRecordings')) {
      if ($null -ne $old.$key) { $new | Add-Member -NotePropertyName $key -NotePropertyValue $old.$key -Force }
    }
    $new.model = 'base'
    $new.engine = 'cli'
    $new.vad = $false
    $new.deliveryMode = 'preview'
    if (Test-Path -LiteralPath (Join-Path $dataRoot 'config.json')) {
      $backup = Join-Path $dataRoot ('config.migrated-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
      Copy-Item -LiteralPath (Join-Path $dataRoot 'config.json') -Destination $backup
    }
    $new | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $dataRoot 'config.json') -Encoding UTF8
    Write-Warning 'Perfil importado. A nova instalação usa base/CLI/preview. A instalação antiga permanece para retorno.'
  } elseif (-not (Test-Path -LiteralPath (Join-Path $dataRoot 'config.json'))) {
    Copy-Item -LiteralPath (Join-Path $packageRoot 'config.example.json') -Destination (Join-Path $dataRoot 'config.json')
  }

  $active = @{ version = $version; versionPath = $versionRoot; dataPath = $dataRoot } | ConvertTo-Json
  $tempActive = $activePath + '.new'
  Set-Content -LiteralPath $tempActive -Value $active -Encoding UTF8
  Move-Item -LiteralPath $tempActive -Destination $activePath -Force
  Copy-Item -LiteralPath (Join-Path $packageRoot 'voice-pt.ps1') -Destination $launcherPath -Force

  if ($StartWithWindows -or ($MigrateLegacy -and (Test-Path -LiteralPath $startupPath))) {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($startupPath)
    $shortcut.TargetPath = Join-Path $env:SystemRoot (Join-Path 'System32' (Join-Path 'WindowsPowerShell' (Join-Path 'v1.0' 'powershell.exe')))
    $shortcut.Arguments = '-NoProfile -WindowStyle Hidden -File "' + $launcherPath + '" start'
    $shortcut.WorkingDirectory = $InstallRoot
    $shortcut.Save()
  }
  Write-Output ('Voice PT instalado. Versão: ' + $version)
  Write-Output ('Verificar: & "' + $launcherPath + '" doctor')
  Write-Output ('Iniciar: & "' + $launcherPath + '" start')
} finally {
  if ($lockHeld) { $lock.ReleaseMutex() }
  if ($lock) { $lock.Dispose() }
}
