#requires -version 5.1
[CmdletBinding()]
param(
  [switch]$StartWithWindows,
  [switch]$MigrateLegacy,
  [switch]$UseDefaultProfile,
  [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Aretha Voice Universal'),
  [string]$LegacyRoot = (Join-Path $env:USERPROFILE (Join-Path '.local' (Join-Path 'share' 'voice-opencode'))),
  [string]$LegacyInstallRoot = (Join-Path $env:LOCALAPPDATA 'Voice-PT'),
  [string]$StartupFolder = [Environment]::GetFolderPath('Startup')
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot)
$LegacyRoot = [IO.Path]::GetFullPath($LegacyRoot)
$LegacyInstallRoot = [IO.Path]::GetFullPath($LegacyInstallRoot)
$StartupFolder = [IO.Path]::GetFullPath($StartupFolder)
$packageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifest = Get-Content -LiteralPath (Join-Path $packageRoot 'dependencies.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$manifest.appVersion -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') { throw 'dependencies.json has an invalid appVersion.' }
if ($UseDefaultProfile -and -not $MigrateLegacy) { throw '-UseDefaultProfile requires -MigrateLegacy.' }
$version = [string]$manifest.appVersion
$dataRoot = Join-Path $InstallRoot 'data'
$versionsRoot = Join-Path $InstallRoot 'versions'
$versionRoot = Join-Path $versionsRoot $version
$launcherPath = Join-Path $InstallRoot 'aretha-voice-universal.ps1'
$activePath = Join-Path $InstallRoot 'active.json'
$lastGoodPath = Join-Path $InstallRoot 'last-good.json'
$startupPath = Join-Path $StartupFolder 'Aretha Voice Universal.lnk'
$legacyStartupPath = Join-Path $StartupFolder 'Voice PT.lnk'
$legacyLauncherPaths = @((Join-Path $LegacyRoot 'global-voice.ps1'), (Join-Path $LegacyInstallRoot 'voice-pt.ps1'))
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
$legacyStartupRequested = $false
$legacyStartupBackupPath = $null
$startupCreated = $false
$legacyActive = $null
$legacyListenerWasRunning = $false

function Get-Sha256([string]$Path) {
  (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

if (-not ('ArethaPathTools' -as [type])) {
  Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
using System.Text;
public static class ArethaPathTools {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  public static extern uint GetLongPathName(string shortPath, StringBuilder longPath, uint bufferLength);
}
'@
}

function Get-CanonicalPath([string]$Path) {
  $fullPath = [IO.Path]::GetFullPath($Path)
  $buffer = New-Object Text.StringBuilder 32768
  $length = [ArethaPathTools]::GetLongPathName($fullPath, $buffer, [uint32]$buffer.Capacity)
  if ($length -gt 0 -and $length -lt $buffer.Capacity) { $fullPath = [IO.Path]::GetFullPath($buffer.ToString()) }
  return $fullPath.TrimEnd('\')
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
  $handle = [System.Threading.Mutex]::OpenExisting('Local\ArethaVoiceUniversalListener_' + (Get-ListenerInstanceId $VersionPath))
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

function Get-LegacyListenerInstanceId([string]$VersionPath) {
  $hash = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($VersionPath).ToLowerInvariant())
    return (([BitConverter]::ToString($hash.ComputeHash($bytes)) -replace '-', '').Substring(0, 16))
  } finally { $hash.Dispose() }
}

function Test-LegacyListenerRunning([string]$VersionPath) {
  $names = @('Local\VoicePTListener', ('Local\VoicePTListener_' + (Get-LegacyListenerInstanceId $VersionPath)))
  foreach ($name in $names) {
    $handle = $null
    try {
      $handle = [System.Threading.Mutex]::OpenExisting($name)
      try {
        if ($handle.WaitOne(0)) { $handle.ReleaseMutex(); continue }
        return $true
      } catch [System.Threading.AbandonedMutexException] {
        try { $handle.ReleaseMutex() } catch {}
      }
    } catch [System.Threading.WaitHandleCannotBeOpenedException] {
      continue
    } finally {
      if ($handle) { $handle.Dispose() }
    }
  }
  return $false
}

function Stop-LegacyListener([string]$VersionPath) {
  if (-not (Test-LegacyListenerRunning $VersionPath)) { return }
  $stopScript = Join-Path $VersionPath 'global-voice.ps1'
  if (-not (Test-Path -LiteralPath $stopScript -PathType Leaf)) { throw 'The legacy listener cannot be stopped because its script is missing.' }
  $allListeners = @(Get-CimInstance Win32_Process -Filter "name='powershell.exe'" -ErrorAction Stop | Where-Object {
    $_.CommandLine -and $_.CommandLine -match '(?i)global-voice\.ps1' -and $_.CommandLine -notmatch '(?i)\-Stop|\-Command'
  })
  $targetListeners = @($allListeners | Where-Object { $_.CommandLine.IndexOf($stopScript, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
  if ($targetListeners.Count -ne 1 -or $allListeners.Count -ne 1) {
    throw 'Multiple or unrecognized legacy listeners are present. They were left running to avoid stopping another process.'
  }
  $expectedServer = [IO.Path]::GetFullPath((Join-Path $VersionPath 'whisper\Release\whisper-server.exe'))
  $legacyListenerProcessId = [uint32]$targetListeners[0].ProcessId
  $otherServers = @(Get-CimInstance Win32_Process -Filter "name='whisper-server.exe'" -ErrorAction SilentlyContinue | Where-Object {
    $serverPath = [string]$_.ExecutablePath
    if (-not $serverPath) { $serverPath = [string]$_.CommandLine }
    $belongsToListener = [uint32]$_.ParentProcessId -eq $legacyListenerProcessId
    -not $serverPath -or $serverPath.IndexOf($expectedServer, [StringComparison]::OrdinalIgnoreCase) -lt 0 -or -not $belongsToListener
  })
  if ($otherServers.Count -gt 0) { throw 'A Whisper server is not owned by the identified legacy listener. The legacy listener was not stopped.' }
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $powershell -NoProfile -File $stopScript -Stop | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'The legacy Voice PT listener did not accept the stop request.' }
  $deadline = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $deadline) {
    if (-not (Test-LegacyListenerRunning $VersionPath)) { return }
    Start-Sleep -Milliseconds 200
  }
  if (Test-LegacyListenerRunning $VersionPath) { throw 'The legacy Voice PT listener did not stop within 10 seconds.' }
}

function Start-LegacyListener($Target) {
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $startScript = Join-Path $Target.versionPath 'start-voice.ps1'
  if (-not (Test-Path -LiteralPath $startScript -PathType Leaf)) { throw 'The previous Voice PT listener startup script is missing.' }
  $oldDataDirectory = $env:VOICE_PT_DATA_DIR
  try {
    $env:VOICE_PT_DATA_DIR = $Target.dataPath
    & $powershell -NoProfile -File $startScript
    if ($LASTEXITCODE -ne 0) { throw ('The previous Voice PT listener failed to restart with exit code ' + $LASTEXITCODE) }
    if (-not (Test-LegacyListenerRunning $Target.versionPath)) { throw 'The previous Voice PT listener did not remain active.' }
  } finally {
    $env:VOICE_PT_DATA_DIR = $oldDataDirectory
  }
}

function Stop-VersionListener([string]$VersionPath) {
  if (-not (Test-ListenerRunning $VersionPath)) { return }
  $stopScript = Join-Path $VersionPath 'global-voice.ps1'
  if (-not (Test-Path -LiteralPath $stopScript -PathType Leaf)) { throw 'The active listener cannot be stopped because its script is missing.' }
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  & $powershell -NoProfile -File $stopScript -Stop | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'The active Aretha Voice Universal listener did not accept the stop request.' }
  $deadline = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $deadline) {
    if (-not (Test-ListenerRunning $VersionPath)) { return }
    Start-Sleep -Milliseconds 200
  }
  if (Test-ListenerRunning $VersionPath) { throw 'The Aretha Voice Universal listener did not stop within 10 seconds.' }
}

function Start-VersionListener($Target) {
  $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $startScript = Join-Path $Target.versionPath 'start-voice.ps1'
  if (-not (Test-Path -LiteralPath $startScript -PathType Leaf)) { throw 'The new listener startup script is missing.' }
  $oldDataDirectory = $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR
  try {
    $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR = $Target.dataPath
    & $powershell -NoProfile -File $startScript
    if ($LASTEXITCODE -ne 0) { throw ('The new listener failed to start with exit code ' + $LASTEXITCODE) }
    if (-not (Test-ListenerRunning $Target.versionPath)) { throw 'The new listener did not remain active.' }
  } finally {
    $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR = $oldDataDirectory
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
  $testRoot = Join-Path $env:TEMP ('aretha-voice-universal-install-check-' + [guid]::NewGuid().ToString('N'))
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

function Normalize-LanguagePreference([string]$Value, [string]$Default) {
  $normalized = ([string]$Value).Trim().ToLowerInvariant().Replace('_', '-')
  switch ($normalized) {
    'pt' { return 'pt' }
    'pt-br' { return 'pt' }
    'en' { return 'en' }
    'en-us' { return 'en' }
    'en-gb' { return 'en' }
    default { return $Default }
  }
}

function Get-HotkeyIdentity([string]$Spec) {
  $parts = @(([string]$Spec).ToLowerInvariant().Split('+') | ForEach-Object { $_.Trim() })
  if ($parts.Count -lt 2 -or @($parts | Where-Object { -not $_ }).Count -gt 0) { return $null }
  $modifiers = @($parts | Where-Object { $_ -in @('alt', 'ctrl', 'shift') })
  if ($modifiers.Count -eq 0 -or $modifiers.Count -ne (@($modifiers | Select-Object -Unique)).Count) { return $null }
  $keys = @($parts | Where-Object { $_ -notin @('alt', 'ctrl', 'shift') })
  if ($keys.Count -ne 1 -or $keys[0] -notmatch '^(?:[a-z0-9]|f(?:[1-9]|1[0-2])|space)$') { return $null }
  $modifierOrder = @('alt', 'ctrl', 'shift')
  $orderedModifiers = @($modifierOrder | Where-Object { $modifiers -contains $_ })
  return (($orderedModifiers + [string]$keys[0]) -join '+')
}

function Normalize-HotkeyPreference([string]$Value, [string]$Default, [string]$Record, [string]$Cancel) {
  $candidate = Get-HotkeyIdentity $Value
  if (-not $candidate) { return $Default }
  if ($candidate -eq (Get-HotkeyIdentity $Record) -or $candidate -eq (Get-HotkeyIdentity $Cancel)) { return $Default }
  return $candidate
}

function Merge-Vocabulary($Defaults, $Legacy) {
  $result = New-Object System.Collections.Generic.List[string]
  $seen = @{}
  foreach ($item in @($Defaults) + @($Legacy)) {
    $term = ([string]$item).Trim()
    if (-not $term -or $seen.ContainsKey($term)) { continue }
    $seen[$term] = $true
    $result.Add($term)
  }
  return ,@($result.ToArray())
}

function Normalize-AutoPreference($Value, [bool]$Default = $true) {
  if ($Value -is [bool]) { return $Value }
  if ($null -eq $Value) { return $Default }
  $parsed = $false
  if ([bool]::TryParse([string]$Value, [ref]$parsed)) { return $parsed }
  return $Default
}

function Merge-ConfigurationDefaults($Current, $Defaults) {
  $currentVocabulary = @($Current.vocabulary | ForEach-Object { [string]$_ })
  $mergedVocabulary = Merge-Vocabulary $Defaults.vocabulary $Current.vocabulary
  $currentVocabularyText = [string]::Join([char]0, [string[]]$currentVocabulary)
  $mergedVocabularyText = [string]::Join([char]0, [string[]]$mergedVocabulary)
  $startInAutoExists = $Current.PSObject.Properties.Name -contains 'startInAuto'
  $startInAuto = Normalize-AutoPreference $Current.startInAuto ([bool]$Defaults.startInAuto)
  $changed = (-not $startInAutoExists) -or ($startInAuto -ne [bool]$Current.startInAuto) -or ($mergedVocabularyText -cne $currentVocabularyText)
  if ($startInAutoExists) { $Current.startInAuto = $startInAuto }
  else { $Current | Add-Member -NotePropertyName startInAuto -NotePropertyValue $startInAuto }
  $Current.vocabulary = $mergedVocabulary
  return [pscustomobject]@{ Config = $Current; Changed = $changed }
}

try {
  if ([Environment]::Is64BitOperatingSystem -eq $false) { throw 'Aretha Voice Universal requires Windows x64.' }
  if ($MigrateLegacy) {
    $legacyConfigPath = Join-Path $LegacyRoot 'config.json'
    if (-not (Test-Path -LiteralPath $legacyConfigPath -PathType Leaf)) { throw 'Legacy config.json was not found. No migration was performed.' }
    $legacyConfig = Get-Content -LiteralPath $legacyConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (Test-Path -LiteralPath $legacyStartupPath -PathType Leaf) {
      $shell = New-Object -ComObject WScript.Shell
      $legacyShortcut = $shell.CreateShortcut($legacyStartupPath)
      $shortcutScriptMatch = [regex]::Match([string]$legacyShortcut.Arguments, '(?i)(?:^|\s)-File\s+(?:"(?<script>[^"]+)"|(?<script>\S+))')
      $legacyShortcutMatches = $false
      if ($shortcutScriptMatch.Success -and ([IO.Path]::GetFileName([string]$legacyShortcut.TargetPath) -match '^(?i:powershell|pwsh)\.exe$')) {
        $shortcutScriptPath = Get-CanonicalPath $shortcutScriptMatch.Groups['script'].Value
        $legacyShortcutMatches = @($legacyLauncherPaths | Where-Object {
          (Test-Path -LiteralPath $_ -PathType Leaf) -and
            [String]::Equals((Get-CanonicalPath $_), $shortcutScriptPath, [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0
      }
      if ($legacyShortcutMatches) {
        $legacyStartupRequested = $true
        $startupRequested = $true
      } else {
        Write-Warning 'Voice PT.lnk does not point to the expected legacy launcher. It was left unchanged.'
      }
    }
    $legacyActivePath = Join-Path $LegacyInstallRoot 'active.json'
    if (Test-Path -LiteralPath $legacyActivePath -PathType Leaf) {
      $legacyActive = Get-Content -LiteralPath $legacyActivePath -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($legacyActive.versionPath) {
        $legacyVersionsPrefix = [IO.Path]::GetFullPath((Join-Path $LegacyInstallRoot 'versions')).TrimEnd('\') + '\'
        $legacyVersionPath = [IO.Path]::GetFullPath([string]$legacyActive.versionPath)
        if ($legacyVersionPath.StartsWith($legacyVersionsPrefix, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath (Join-Path $legacyVersionPath 'global-voice.ps1') -PathType Leaf)) {
          $legacyActive.versionPath = $legacyVersionPath
          $legacyListenerWasRunning = Test-LegacyListenerRunning $legacyVersionPath
        } else {
          Write-Warning 'The legacy active version points outside its managed versions folder. It will not be stopped automatically.'
          $legacyActive = $null
        }
      }
    } elseif ((Test-Path -LiteralPath (Join-Path $LegacyRoot 'global-voice.ps1') -PathType Leaf) -and (Test-Path -LiteralPath (Join-Path $LegacyRoot 'start-voice.ps1') -PathType Leaf)) {
      $legacyActive = @{ versionPath = $LegacyRoot; dataPath = $LegacyRoot }
      $legacyListenerWasRunning = Test-LegacyListenerRunning $LegacyRoot
    }
  }
  if ($startupRequested -and (Test-Path -LiteralPath $startupPath)) {
    $shell = New-Object -ComObject WScript.Shell
    $existingShortcut = $shell.CreateShortcut($startupPath)
    $ownedByCurrent = $existingShortcut.Arguments.IndexOf($launcherPath, [StringComparison]::OrdinalIgnoreCase) -ge 0
    $ownedByLegacy = $MigrateLegacy -and $existingShortcut.Arguments.IndexOf($LegacyRoot, [StringComparison]::OrdinalIgnoreCase) -ge 0
    if (-not $ownedByCurrent -and -not $ownedByLegacy) { throw 'Aretha Voice Universal.lnk belongs to another target. The shortcut was not changed.' }
  }
  $lock = New-Object System.Threading.Mutex($false, 'Local\ArethaVoiceUniversalInstall')
  if (-not $lock.WaitOne(0)) { throw 'Another Aretha Voice Universal installation is already running.' }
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
        foreach ($key in @('device', 'language', 'alternateLanguage', 'startInAuto', 'languageHotkey', 'model', 'threads', 'maxSeconds', 'minSeconds', 'recordHotkey', 'cancelHotkey', 'engine', 'serverPort', 'vad', 'silenceGate', 'restoreClipboard', 'audioFilter', 'warmup', 'keepRecordings')) {
        if ($null -ne $legacyConfig.$key) { $newConfig | Add-Member -NotePropertyName $key -NotePropertyValue $legacyConfig.$key -Force }
      }
        $newConfig.language = Normalize-LanguagePreference ([string]$newConfig.language) 'pt'
        $newConfig.alternateLanguage = Normalize-LanguagePreference ([string]$newConfig.alternateLanguage) 'en'
        $newConfig.startInAuto = Normalize-AutoPreference $newConfig.startInAuto $true
        if ($newConfig.alternateLanguage -eq $newConfig.language) {
          $newConfig.alternateLanguage = if ($newConfig.language -eq 'pt') { 'en' } else { 'pt' }
        }
        $newConfig.languageHotkey = Normalize-HotkeyPreference ([string]$newConfig.languageHotkey) 'alt+l' ([string]$newConfig.recordHotkey) ([string]$newConfig.cancelHotkey)
        $newConfig.vocabulary = Merge-Vocabulary $newConfig.vocabulary $legacyConfig.vocabulary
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
      foreach ($key in @('device', 'language', 'alternateLanguage', 'languageHotkey', 'threads', 'maxSeconds', 'minSeconds', 'recordHotkey', 'cancelHotkey', 'silenceGate', 'audioFilter')) {
        if ($null -ne $legacyConfig.$key) { $newConfig | Add-Member -NotePropertyName $key -NotePropertyValue $legacyConfig.$key -Force }
      }
      $newConfig.language = Normalize-LanguagePreference ([string]$newConfig.language) 'pt'
      $newConfig.alternateLanguage = Normalize-LanguagePreference ([string]$newConfig.alternateLanguage) 'en'
      $newConfig.startInAuto = Normalize-AutoPreference $newConfig.startInAuto $true
      if ($newConfig.alternateLanguage -eq $newConfig.language) {
        $newConfig.alternateLanguage = if ($newConfig.language -eq 'pt') { 'en' } else { 'pt' }
      }
      $newConfig.languageHotkey = Normalize-HotkeyPreference ([string]$newConfig.languageHotkey) 'alt+l' ([string]$newConfig.recordHotkey) ([string]$newConfig.cancelHotkey)
      $newConfig.vocabulary = Merge-Vocabulary $newConfig.vocabulary $legacyConfig.vocabulary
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
  } else {
    $existingConfig = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $defaultConfig = Get-Content -LiteralPath (Join-Path $packageRoot 'config.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $mergeResult = Merge-ConfigurationDefaults $existingConfig $defaultConfig
    if ($mergeResult.Changed) {
      $configBackupPath = $configPath + '.pre-universal-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N')
      Copy-Item -LiteralPath $configPath -Destination $configBackupPath
      $updatedConfigPath = $configPath + '.new'
      $mergeResult.Config | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $updatedConfigPath -Encoding UTF8
      Move-Item -LiteralPath $updatedConfigPath -Destination $configPath -Force
    }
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
  Copy-Item -LiteralPath (Join-Path $packageRoot 'aretha-voice-universal.ps1') -Destination ($launcherPath + '.new') -Force
  Move-Item -LiteralPath ($launcherPath + '.new') -Destination $launcherPath -Force
  Save-JsonAtomic $activePath $active
  $activeChanged = $true

  if ($startupRequested) {
    if ($legacyStartupRequested) {
      $legacyStartupBackupPath = $legacyStartupPath + '.migrated'
      if (Test-Path -LiteralPath $legacyStartupBackupPath) {
        $legacyStartupBackupPath = $legacyStartupPath + '.migrated-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
      }
      Move-Item -LiteralPath $legacyStartupPath -Destination $legacyStartupBackupPath
    }
    $startupExisted = Test-Path -LiteralPath $startupPath
    $temporaryShortcut = $startupPath + '.new.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($temporaryShortcut)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcut.Arguments = '-NoProfile -WindowStyle Hidden -File "' + $launcherPath + '" start'
    $shortcut.WorkingDirectory = $InstallRoot
    $shortcut.Save()
    Move-Item -LiteralPath $temporaryShortcut -Destination $startupPath -Force
    if (-not $startupExisted) { $startupCreated = $true }
  }
  if ($legacyListenerWasRunning) { Stop-LegacyListener ([string]$legacyActive.versionPath) }
  if ($listenerWasRunning -or $legacyListenerWasRunning) {
    Start-VersionListener $active
  }
  Write-Output ('Aretha Voice Universal installed. Version: ' + $version)
  Write-Output ('Verify: & "' + $launcherPath + '" doctor')
  Write-Output ('Start: & "' + $launcherPath + '" start')
} catch {
  if ($startupCreated -and (Test-Path -LiteralPath $startupPath)) { Remove-Item -LiteralPath $startupPath -Force -ErrorAction SilentlyContinue }
  if ($legacyStartupBackupPath -and (Test-Path -LiteralPath $legacyStartupBackupPath) -and -not (Test-Path -LiteralPath $legacyStartupPath)) {
    Move-Item -LiteralPath $legacyStartupBackupPath -Destination $legacyStartupPath -Force -ErrorAction SilentlyContinue
  }
  if (($listenerWasRunning -or $legacyListenerWasRunning) -and (Test-ListenerRunning $versionRoot)) { try { Stop-VersionListener $versionRoot } catch {} }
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
  if ($legacyListenerWasRunning -and $legacyActive -and (Test-Path -LiteralPath (Join-Path $legacyActive.versionPath 'start-voice.ps1') -PathType Leaf)) {
    try { Start-LegacyListener $legacyActive } catch { Write-Warning ('The legacy listener could not be restarted automatically: ' + $_.Exception.Message) }
  }
  throw
} finally {
  if ($stagingRoot -and (Test-Path -LiteralPath $stagingRoot)) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue }
  if ($lockHeld) { $lock.ReleaseMutex() }
  if ($lock) { $lock.Dispose() }
}
