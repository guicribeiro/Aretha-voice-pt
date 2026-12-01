#requires -version 5.1
[CmdletBinding()]
param(
  [switch]$StartWithWindows,
  [switch]$MigrateLegacy,
  [switch]$UseDefaultProfile,
  [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Voice-PT'),
  [string]$LegacyRoot = (Join-Path $env:USERPROFILE (Join-Path '.local' (Join-Path 'share' 'voice-opencode')))
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot)
$LegacyRoot = [IO.Path]::GetFullPath($LegacyRoot)
$packageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifest = Get-Content -LiteralPath (Join-Path $packageRoot 'dependencies.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$manifest.appVersion -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') { throw 'dependencies.json has an invalid appVersion.' }
if ($UseDefaultProfile -and -not $MigrateLegacy) { throw '-UseDefaultProfile requires -MigrateLegacy.' }
$version = [string]$manifest.appVersion
$dataRoot = Join-Path $InstallRoot 'data'
$versionsRoot = Join-Path $InstallRoot 'versions'
$versionRoot = Join-Path $versionsRoot $version
$launcherPath = Join-Path $InstallRoot 'voice-pt.ps1'
$activePath = Join-Path $InstallRoot 'active.json'
$lastGoodPath = Join-Path $InstallRoot 'last-good.json'
$startupPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Voice PT.lnk'
$startupRequested = $StartWithWindows -or ($MigrateLegacy -and (Test-Path -LiteralPath $startupPath))
$lock = $null
$lockHeld = $false
$currentActive = $null
$activeChanged = $false
$configBackupPath = $null
$createdConfig = $false
$stagingRoot = $null
$versionBackupPath = $null
$versionWasMoved = $false
$listenerWasRunning = $false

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
  try {
    Write-Output ('Baixando componente ' + $Artifact.version)
    Invoke-WebRequest -Uri $Artifact.url -OutFile $partial -UseBasicParsing
    if ((Get-Sha256 $partial) -ne $Artifact.sha256.ToLowerInvariant()) { throw ('SHA-256 invalido para ' + $Artifact.url) }
    Move-Item -LiteralPath $partial -Destination $Destination -Force
  } catch {
    Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    throw
  }
}

function Expand-VerifiedArchive([string]$Archive, [string]$Destination) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead($Archive)
  try {
    if ($zip.Entries.Count -gt 20000) { throw 'ZIP exceeds the expected file count.' }
    $totalBytes = [long]0
    foreach ($entry in $zip.Entries) {
      $normalizedName = $entry.FullName.Replace('\', '/')
      $segments = $normalizedName -split '/'
      if ($normalizedName.StartsWith('/') -or $normalizedName -match '^[A-Za-z]:' -or $segments -contains '..') { throw ('ZIP contains an invalid path: ' + $entry.FullName) }
      $totalBytes += $entry.Length
      if ($totalBytes -gt 2000000000) { throw 'ZIP exceeds the expected extraction size.' }
    }
  } finally { $zip.Dispose() }
  Expand-Archive -LiteralPath $Archive -DestinationPath $Destination -Force
}

function Get-ListenerInstanceId([string]$VersionPath) {
  $hash = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($VersionPath).ToLowerInvariant())
    return (([BitConverter]::ToString($hash.ComputeHash($bytes)) -replace '-', '').Substring(0, 16))
  } finally { $hash.Dispose() }
}

function Test-ListenerRunning([string]$VersionPath) {
  $handle = $null
  try {
    $handle = [System.Threading.Mutex]::OpenExisting('Local\VoicePTListener_' + (Get-ListenerInstanceId $VersionPath))
    try {
      if ($handle.WaitOne(0)) { $handle.ReleaseMutex(); return $false }
      return $true
    } catch [System.Threading.AbandonedMutexException] {
      try { $handle.ReleaseMutex() } catch {}
      return $false
    }
  } catch [System.Threading.WaitHandleCannotBeOpenedException] { return $false }
  finally { if ($handle) { $handle.Dispose() } }
}

function Stop-VersionListener([string]$VersionPath) {
  if (-not (Test-ListenerRunning $VersionPath)) { return }
  $stopScript = Join-Path $VersionPath 'global-voice.ps1'
  if (-not (Test-Path -LiteralPath $stopScript -PathType Leaf)) { throw 'The active listener cannot be stopped because its script is missing.' }
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $powershell -NoProfile -File $stopScript -Stop | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'The active Voice PT listener did not accept the stop request.' }
  $deadline = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $deadline) {
    if (-not (Test-ListenerRunning $VersionPath)) { return }
    Start-Sleep -Milliseconds 200
  }
  if (Test-ListenerRunning $VersionPath) { throw 'The Voice PT listener did not stop within 10 seconds.' }
}

function Start-VersionListener($Target) {
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $startScript = Join-Path $Target.versionPath 'start-voice.ps1'
  if (-not (Test-Path -LiteralPath $startScript -PathType Leaf)) { throw 'The new listener startup script is missing.' }
  $oldDataDirectory = $env:VOICE_PT_DATA_DIR
  try {
    $env:VOICE_PT_DATA_DIR = $Target.dataPath
    & $powershell -NoProfile -File $startScript
    if ($LASTEXITCODE -ne 0) { throw ('The new listener failed to start with exit code ' + $LASTEXITCODE) }
    if (-not (Test-ListenerRunning $Target.versionPath)) { throw 'The new listener did not remain active.' }
  } finally {
    $env:VOICE_PT_DATA_DIR = $oldDataDirectory
  }
}

function Get-PayloadFileHashes([string]$Root) {
  $prefix = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
  $result = @()
  foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse) {
    if ($file.Name -eq 'version.json') { continue }
    $relative = $file.FullName.Substring($prefix.Length).Replace('\', '/')
    $result += [pscustomobject]@{ path = $relative; sha256 = Get-Sha256 $file.FullName }
  }
  return $result
}

function Test-InstallFiles([string]$Root) {
  foreach ($relative in @('global-voice.ps1', 'start-voice.ps1', 'whisper\Release\whisper-cli.exe', 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe')) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root $relative) -PathType Leaf)) { return $false }
  }
  $markerPath = Join-Path $Root 'version.json'
  if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) { return $false }
  try {
    $marker = Get-Content -LiteralPath $markerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($marker.version -ne $version) { return $false }
    if ($marker.sourceGlobalSha256 -ne (Get-Sha256 (Join-Path $Root 'global-voice.ps1'))) { return $false }
    if ($marker.sourceStartSha256 -ne (Get-Sha256 (Join-Path $Root 'start-voice.ps1'))) { return $false }
    if ($marker.sourceGlobalSha256 -ne (Get-Sha256 (Join-Path $packageRoot 'global-voice.ps1'))) { return $false }
    if ($marker.sourceStartSha256 -ne (Get-Sha256 (Join-Path $packageRoot 'start-voice.ps1'))) { return $false }
    if (-not $marker.files -or $marker.files.Count -eq 0) { return $false }
    foreach ($entry in $marker.files) {
      $filePath = Join-Path $Root ([string]$entry.path -replace '/', '\')
      if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) { return $false }
      if ((Get-Sha256 $filePath) -ne $entry.sha256) { return $false }
    }
    return $true
  } catch { return $false }
}

function Test-WhisperModel([string]$WhisperExe, [string]$FfmpegExe, [string]$ModelPath) {
  $testRoot = Join-Path $env:TEMP ('voice-pt-install-check-' + [guid]::NewGuid().ToString('N'))
  $sample = Join-Path $testRoot 'silence.wav'
  $whisperStdout = Join-Path $testRoot 'whisper.stdout'
  $whisperStderr = Join-Path $testRoot 'whisper.stderr'
  $null = New-Item -ItemType Directory -Path $testRoot -Force
  try {
    & $FfmpegExe -hide_banner -loglevel error -f lavfi -i 'anullsrc=r=16000:cl=mono' -t 1 -c:a pcm_s16le -y $sample 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $sample -PathType Leaf)) { throw 'FFmpeg could not create the local validation WAV.' }
    $arguments = '-m "' + $ModelPath + '" -f "' + $sample + '" -l pt -t 1 -nt -np'
    $process = Start-Process -FilePath $WhisperExe -ArgumentList $arguments -NoNewWindow -Wait -PassThru -RedirectStandardOutput $whisperStdout -RedirectStandardError $whisperStderr
    if ($process.ExitCode -ne 0) { throw ('Whisper inference validation failed with exit code ' + $process.ExitCode) }
  } finally {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Save-JsonAtomic([string]$Path, $Value) {
  $suffix = [guid]::NewGuid().ToString('N')
  $temporary = $Path + '.' + $suffix + '.new'
  $backup = $Path + '.' + $suffix + '.bak'
  $Value | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $temporary -Encoding UTF8
  try {
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
      [IO.File]::Replace($temporary, $Path, $backup)
      Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    } else {
      [IO.File]::Move($temporary, $Path)
    }
  } catch {
    if ((Test-Path -LiteralPath $backup -PathType Leaf) -and -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
      [IO.File]::Move($backup, $Path)
    }
    throw
  } finally {
    Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
  }
}

function Copy-VerifiedFile([string]$Source, [string]$Destination) {
  if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { return $false }
  $sourceHash = Get-Sha256 $Source
  Copy-Item -LiteralPath $Source -Destination $Destination -Force
  if ((Get-Sha256 $Destination) -ne $sourceHash) { throw ('Copied model integrity check failed: ' + (Split-Path -Leaf $Source)) }
  return $true
}

try {
  if ([Environment]::Is64BitOperatingSystem -eq $false) { throw 'Voice PT requires Windows x64.' }
  if ($MigrateLegacy) {
    $legacyConfigPath = Join-Path $LegacyRoot 'config.json'
    if (-not (Test-Path -LiteralPath $legacyConfigPath -PathType Leaf)) { throw 'Legacy config.json was not found. No migration was performed.' }
    $legacyConfig = Get-Content -LiteralPath $legacyConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
  }
  if ($startupRequested -and (Test-Path -LiteralPath $startupPath)) {
    $shell = New-Object -ComObject WScript.Shell
    $existingShortcut = $shell.CreateShortcut($startupPath)
    $ownedByCurrent = $existingShortcut.Arguments.IndexOf($launcherPath, [StringComparison]::OrdinalIgnoreCase) -ge 0
    $ownedByLegacy = $MigrateLegacy -and $existingShortcut.Arguments.IndexOf($LegacyRoot, [StringComparison]::OrdinalIgnoreCase) -ge 0
    if (-not $ownedByCurrent -and -not $ownedByLegacy) { throw 'Voice PT.lnk belongs to another target. The shortcut was not changed.' }
  }
  $lock = New-Object System.Threading.Mutex($false, 'Local\VoicePTInstall')
  if (-not $lock.WaitOne(0)) { throw 'Another Voice PT installation is already running.' }
  $lockHeld = $true
  if (Test-Path -LiteralPath $activePath -PathType Leaf) {
    $currentActive = Get-Content -LiteralPath $activePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $listenerWasRunning = Test-ListenerRunning $currentActive.versionPath
  }
  $null = New-Item -ItemType Directory -Path $InstallRoot, $dataRoot, $versionsRoot -Force
  $archiveRoot = Join-Path $InstallRoot 'downloads'
  $null = New-Item -ItemType Directory -Path $archiveRoot -Force
  $whisperZip = Join-Path $archiveRoot 'whisper-bin-x64.zip'
  $ffmpegZip = Join-Path $archiveRoot 'ffmpeg-7.1.1-full_build.zip'
  $baseModel = Join-Path $dataRoot 'ggml-base.bin'
  Get-VerifiedDownload $manifest.whisperCpp $whisperZip
  Get-VerifiedDownload $manifest.ffmpeg $ffmpegZip
  Get-VerifiedDownload $manifest.modelBase $baseModel

  if (-not (Test-InstallFiles $versionRoot)) {
    if ((Test-Path -LiteralPath $versionRoot) -and $currentActive -and ([IO.Path]::GetFullPath($currentActive.versionPath) -eq [IO.Path]::GetFullPath($versionRoot))) {
      Stop-VersionListener $versionRoot
    }
    $stagingRoot = Join-Path $versionsRoot ($version + '.staging-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $stagingRoot -Force
    try {
      Copy-Item -LiteralPath (Join-Path $packageRoot 'global-voice.ps1') -Destination $stagingRoot
      Copy-Item -LiteralPath (Join-Path $packageRoot 'start-voice.ps1') -Destination $stagingRoot
      $whisperExtract = Join-Path $stagingRoot 'whisper-extract'
      $ffmpegExtract = Join-Path $stagingRoot 'ffmpeg-extract'
      Expand-VerifiedArchive $whisperZip $whisperExtract
      Expand-VerifiedArchive $ffmpegZip $ffmpegExtract
      $whisperRelease = Join-Path $stagingRoot 'whisper\Release'
      $null = New-Item -ItemType Directory -Path $whisperRelease -Force
      Copy-Item -Path (Join-Path $whisperExtract 'Release\*') -Destination $whisperRelease -Recurse -Force
      $ffmpegExe = Get-ChildItem -LiteralPath $ffmpegExtract -Filter ffmpeg.exe -File -Recurse | Select-Object -First 1
      if (-not $ffmpegExe) { throw 'The FFmpeg archive does not contain ffmpeg.exe.' }
      $ffmpegTarget = Join-Path $stagingRoot 'ffmpeg\node_modules\ffmpeg-static'
      $null = New-Item -ItemType Directory -Path $ffmpegTarget -Force
      Copy-Item -Path (Join-Path $ffmpegExe.Directory.FullName '*') -Destination $ffmpegTarget -Recurse -Force
      Remove-Item -LiteralPath $whisperExtract, $ffmpegExtract -Recurse -Force
      if (-not (Test-Path -LiteralPath (Join-Path $stagingRoot 'whisper\Release\whisper-cli.exe') -PathType Leaf) -or -not (Test-Path -LiteralPath (Join-Path $stagingRoot 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe') -PathType Leaf)) { throw 'The extracted package is missing a required executable.' }
      $ffmpegFormats = & (Join-Path $ffmpegTarget 'ffmpeg.exe') -hide_banner -formats 2>&1
      if ($LASTEXITCODE -ne 0 -or (($ffmpegFormats -join "`n") -notmatch 'dshow')) { throw 'The FFmpeg build does not advertise DirectShow support.' }
      $versionInfo = [ordered]@{
        version = $version
        whisperCpp = $manifest.whisperCpp.version
        ffmpeg = $manifest.ffmpeg.version
        sourceGlobalSha256 = Get-Sha256 (Join-Path $stagingRoot 'global-voice.ps1')
        sourceStartSha256 = Get-Sha256 (Join-Path $stagingRoot 'start-voice.ps1')
        files = @(Get-PayloadFileHashes $stagingRoot)
      }
      $versionInfo | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stagingRoot 'version.json') -Encoding UTF8
      if (-not (Test-InstallFiles $stagingRoot)) { throw 'The extracted version failed its source integrity checks.' }
      if (Test-Path -LiteralPath $versionRoot) {
        $versionBackupPath = Join-Path $versionsRoot ($version + '.recovery-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Move-Item -LiteralPath $versionRoot -Destination $versionBackupPath
        $versionWasMoved = $true
      }
      Move-Item -LiteralPath $stagingRoot -Destination $versionRoot
      $stagingRoot = $null
    } catch {
      if ($stagingRoot -and (Test-Path -LiteralPath $stagingRoot)) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue }
      throw
    }
  }

  $whisperExe = Join-Path $versionRoot 'whisper\Release\whisper-cli.exe'
  $ffmpegExePath = Join-Path $versionRoot 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe'
  if (-not (Test-InstallFiles $versionRoot)) { throw 'The installed version folder is incomplete.' }
  $ffmpegFormats = & $ffmpegExePath -hide_banner -formats 2>&1
  if ($LASTEXITCODE -ne 0 -or (($ffmpegFormats -join "`n") -notmatch 'dshow')) { throw 'The FFmpeg build does not advertise DirectShow support.' }

  $configPath = Join-Path $dataRoot 'config.json'
  if ($MigrateLegacy -and $currentActive -and ([IO.Path]::GetFullPath($currentActive.versionPath) -eq [IO.Path]::GetFullPath($versionRoot))) {
    Stop-VersionListener $versionRoot
  }
  if ($MigrateLegacy) {
    $newConfig = Get-Content -LiteralPath (Join-Path $packageRoot 'config.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $UseDefaultProfile) {
      foreach ($key in @('device', 'language', 'model', 'threads', 'maxSeconds', 'minSeconds', 'recordHotkey', 'cancelHotkey', 'engine', 'serverPort', 'vad', 'vocabulary', 'silenceGate', 'restoreClipboard', 'audioFilter', 'warmup', 'keepRecordings')) {
        if ($null -ne $legacyConfig.$key) { $newConfig | Add-Member -NotePropertyName $key -NotePropertyValue $legacyConfig.$key -Force }
      }
      if ([string]$newConfig.model -eq 'small-q5_1') {
        $smallModelTarget = Join-Path $dataRoot 'ggml-small-q5_1.bin'
        if (-not (Test-Path -LiteralPath $smallModelTarget)) {
          $smallCandidates = @((Join-Path $LegacyRoot 'ggml-small-q5_1.bin'), (Join-Path $LegacyRoot 'whisper\Release\ggml-small-q5_1.bin'))
          $smallSource = $smallCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
          if (-not $smallSource -or -not (Copy-VerifiedFile $smallSource $smallModelTarget)) { throw 'The legacy Small model is not available. Review it or rerun with -UseDefaultProfile to choose Base/CLI/VAD-off.' }
        }
      }
      if ([bool]$newConfig.vad -and -not (Test-Path -LiteralPath (Join-Path $dataRoot 'ggml-silero-v5.1.2.bin'))) {
        $vadCandidates = @((Join-Path $LegacyRoot 'ggml-silero-v5.1.2.bin'), (Join-Path $LegacyRoot 'whisper\Release\ggml-silero-v5.1.2.bin'))
        $vadSource = $vadCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if ($vadSource) { Copy-VerifiedFile $vadSource (Join-Path $dataRoot 'ggml-silero-v5.1.2.bin') | Out-Null }
        if (-not (Test-Path -LiteralPath (Join-Path $dataRoot 'ggml-silero-v5.1.2.bin'))) { throw 'The legacy profile requires a VAD model that was not found. Review the config or rerun with -UseDefaultProfile.' }
      }
    } else {
      $newConfig.model = 'base'
      $newConfig.engine = 'cli'
      $newConfig.vad = $false
      foreach ($key in @('device', 'language', 'threads', 'maxSeconds', 'minSeconds', 'recordHotkey', 'cancelHotkey', 'vocabulary', 'silenceGate', 'audioFilter')) {
        if ($null -ne $legacyConfig.$key) { $newConfig | Add-Member -NotePropertyName $key -NotePropertyValue $legacyConfig.$key -Force }
      }
      Write-Warning 'Explicit default profile selected: Base/CLI/VAD-off.'
    }
    $newConfig.deliveryMode = 'preview'
    $newConfig.testSource = ''
    $newConfigPath = Join-Path $dataRoot 'config.json.new'
    $newConfig | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $newConfigPath -Encoding UTF8
    if (Test-Path -LiteralPath $configPath) {
      $configBackupPath = Join-Path $dataRoot ('config.migrated-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
      Copy-Item -LiteralPath $configPath -Destination $configBackupPath
    } else { $createdConfig = $true }
    Move-Item -LiteralPath $newConfigPath -Destination $configPath -Force
  } elseif (-not (Test-Path -LiteralPath $configPath)) {
    Copy-Item -LiteralPath (Join-Path $packageRoot 'config.example.json') -Destination $configPath
    $createdConfig = $true
  }

  $active = @{ version = $version; versionPath = $versionRoot; dataPath = $dataRoot }
  $effectiveConfig = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
  $selectedModel = [string]$effectiveConfig.model
  if ($selectedModel -eq 'small-q5_1' -or $selectedModel -eq 'small') { $selectedModel = Join-Path $dataRoot 'ggml-small-q5_1.bin' }
  elseif ($selectedModel -eq 'base') { $selectedModel = $baseModel }
  elseif (-not (Test-Path -LiteralPath $selectedModel -PathType Leaf)) { $selectedModel = Join-Path $dataRoot $selectedModel }
  if (-not (Test-Path -LiteralPath $selectedModel -PathType Leaf)) { throw 'The selected model is missing. The active version was not changed.' }
  if ([string]$effectiveConfig.engine -eq 'server' -and -not (Test-Path -LiteralPath (Join-Path $versionRoot 'whisper\Release\whisper-server.exe') -PathType Leaf)) {
    throw 'The selected server engine is unavailable. Rerun migration with -UseDefaultProfile to choose CLI.'
  }
  Test-WhisperModel $whisperExe $ffmpegExePath $selectedModel

  if ($listenerWasRunning -and $currentActive -and ([IO.Path]::GetFullPath($currentActive.versionPath) -ne [IO.Path]::GetFullPath($versionRoot))) {
    Stop-VersionListener $currentActive.versionPath
  }
  if ($currentActive -and (Test-Path -LiteralPath (Join-Path $currentActive.versionPath 'global-voice.ps1') -PathType Leaf) -and ([IO.Path]::GetFullPath($currentActive.versionPath) -ne [IO.Path]::GetFullPath($versionRoot))) {
    Save-JsonAtomic $lastGoodPath $currentActive
  }
  Copy-Item -LiteralPath (Join-Path $packageRoot 'voice-pt.ps1') -Destination ($launcherPath + '.new') -Force
  Move-Item -LiteralPath ($launcherPath + '.new') -Destination $launcherPath -Force
  Save-JsonAtomic $activePath $active
  $activeChanged = $true

  if ($startupRequested) {
    $temporaryShortcut = $startupPath + '.new.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($temporaryShortcut)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcut.Arguments = '-NoProfile -WindowStyle Hidden -File "' + $launcherPath + '" start'
    $shortcut.WorkingDirectory = $InstallRoot
    $shortcut.Save()
    Move-Item -LiteralPath $temporaryShortcut -Destination $startupPath -Force
  }
  if ($listenerWasRunning) {
    Start-VersionListener $active
  }
  Write-Output ('Voice PT installed. Version: ' + $version)
  Write-Output ('Verify: & "' + $launcherPath + '" doctor')
  Write-Output ('Start: & "' + $launcherPath + '" start')
} catch {
  if ($listenerWasRunning -and (Test-ListenerRunning $versionRoot)) { try { Stop-VersionListener $versionRoot } catch {} }
  if ($activeChanged) {
    if ($currentActive) { Save-JsonAtomic $activePath $currentActive }
    else { Remove-Item -LiteralPath $activePath -Force -ErrorAction SilentlyContinue }
  }
  if ($configBackupPath -and (Test-Path -LiteralPath $configBackupPath)) { Copy-Item -LiteralPath $configBackupPath -Destination (Join-Path $dataRoot 'config.json') -Force }
  elseif ($createdConfig) { Remove-Item -LiteralPath (Join-Path $dataRoot 'config.json') -Force -ErrorAction SilentlyContinue }
  if ($versionWasMoved -and $versionBackupPath -and (Test-Path -LiteralPath $versionBackupPath)) {
    if (Test-Path -LiteralPath $versionRoot) { Remove-Item -LiteralPath $versionRoot -Recurse -Force -ErrorAction SilentlyContinue }
    Move-Item -LiteralPath $versionBackupPath -Destination $versionRoot -Force
  } elseif (-not $currentActive -and (Test-Path -LiteralPath $versionRoot) -and $activeChanged) {
    Remove-Item -LiteralPath $versionRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
  if ($listenerWasRunning -and $currentActive -and (Test-Path -LiteralPath (Join-Path $currentActive.versionPath 'start-voice.ps1') -PathType Leaf)) {
    try { Start-VersionListener $currentActive } catch { Write-Warning ('The previous listener could not be restarted automatically: ' + $_.Exception.Message) }
  }
  throw
} finally {
  if ($stagingRoot -and (Test-Path -LiteralPath $stagingRoot)) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue }
  if ($lockHeld) { $lock.ReleaseMutex() }
  if ($lock) { $lock.Dispose() }
}
