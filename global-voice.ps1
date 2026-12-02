#requires -version 5.1
<#
  Aretha Voice Universal - ditado local global para Windows.
  Alt+A inicia/para. Alt+X cancela. Alt+L alterna Auto/PT/EN.
  Todo o audio e a transcricao ficam na maquina (ffmpeg + whisper.cpp).
  Nada de audio ou texto transcrito vai para o log.
  Version is read from the adjacent install metadata.
#>
param(
  [string]$TranscribeFile,
  [string]$Language,
  [switch]$ListDevices,
  [switch]$Status,
  [switch]$Stop
)

$ErrorActionPreference = 'Continue'
$script:base = Split-Path -Parent $MyInvocation.MyCommand.Path
$instanceHash = [System.Security.Cryptography.SHA256]::Create()
try {
  $instanceBytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($script:base).ToLowerInvariant())
  $instanceId = ([BitConverter]::ToString($instanceHash.ComputeHash($instanceBytes)) -replace '-', '').Substring(0, 16)
} finally { $instanceHash.Dispose() }
$script:mutexName = 'Local\ArethaVoiceUniversalListener_' + $instanceId
$script:stopEventName = 'Local\ArethaVoiceUniversalStop_' + $instanceId
$script:readyEventName = 'Local\ArethaVoiceUniversalReady_' + $instanceId

if ($Stop) {
  try {
    $stopSignal = [System.Threading.EventWaitHandle]::OpenExisting($script:stopEventName)
    $stopSignal.Set() | Out-Null
    $stopSignal.Dispose()
    Write-Output 'stop_requested=true'
  } catch {
    Write-Output 'stop_requested=false'
  }
  exit 0
}

$isDiagnostic = [bool]($TranscribeFile -or $ListDevices -or $Status)
if (-not $isDiagnostic) {
  $created = $false
  $script:mutex = New-Object System.Threading.Mutex($true, $script:mutexName, [ref]$created)
  if (-not $created) { exit 0 }
  $eventCreated = $false
  $script:stopSignal = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, $script:stopEventName, [ref]$eventCreated)
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class VoiceHotkeyWin {
  [StructLayout(LayoutKind.Sequential)]
  public struct MSG { public IntPtr hwnd; public uint message; public UIntPtr wParam; public IntPtr lParam; public uint time; public int pt_x; public int pt_y; public uint lPrivate; }
  [DllImport("user32.dll", SetLastError=true)] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
  [DllImport("user32.dll", SetLastError=true)] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
  [DllImport("user32.dll", SetLastError=true)] public static extern bool PeekMessage(out MSG lpMsg, IntPtr hWnd, uint min, uint max, uint removeMsg);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@

$script:data        = if ($env:ARETHA_VOICE_UNIVERSAL_DATA_DIR) { $env:ARETHA_VOICE_UNIVERSAL_DATA_DIR } else { $script:base }
$null = New-Item -ItemType Directory -Path $script:data -Force
$script:ffmpeg      = Join-Path $script:base 'ffmpeg\node_modules\ffmpeg-static\ffmpeg.exe'
$script:whisper     = Join-Path $script:base 'whisper\Release\whisper-cli.exe'
$script:whisperSrv  = Join-Path $script:base 'whisper\Release\whisper-server.exe'
$script:eventLog    = Join-Path $script:data 'events-global.jsonl'
$script:cfgPath     = Join-Path $script:data 'config.json'
$script:baseModel   = Join-Path $script:data 'ggml-base.bin'
$script:smallModel  = Join-Path $script:data 'ggml-small-q5_1.bin'
$script:vadModel    = Join-Path $script:data 'ggml-silero-v5.1.2.bin'
  $script:version     = 'source'
foreach ($metadataName in @('version.json', 'dependencies.json')) {
  $metadataPath = Join-Path $script:base $metadataName
  if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) { continue }
  try {
    $metadata = Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($metadata.version) { $script:version = [string]$metadata.version; break }
    if ($metadata.appVersion) { $script:version = [string]$metadata.appVersion; break }
  } catch {}
}

$script:cfg = @{
  schemaVersion    = 2
  device           = 'auto'
  language         = 'pt'
  model            = 'base'
  threads          = 0
  maxSeconds       = 180
  minSeconds       = 0.7
  recordHotkey     = 'alt+a'
  cancelHotkey     = 'alt+x'
  languageHotkey   = 'alt+l'
  alternateLanguage = 'en'
  startInAuto       = $true
  engine           = 'server'
  serverPort       = 18090
  vad              = $true
  vocabulary       = @('OpenCode')
  silenceGate      = $true
  restoreClipboard = $false
  deliveryMode     = 'preview'
  audioFilter      = 'highpass=f=80'
  readyTimeoutMs   = 2500
  warmup           = $true
  keepRecordings   = $false
  testSource       = ''
}

$script:state          = 'idle'
$script:proc           = $null
$script:job            = $null
$script:jobKind        = $null
$script:jobOut         = $null
$script:jobErr         = $null
$script:jobOutTask     = $null
$script:jobErrTask     = $null
$script:jobErrText     = ''
$script:warm           = $null
$script:warmDir        = $null
$script:warmed         = $false
$script:warmDeadline   = [DateTime]::MinValue
$script:warmKillAt     = [DateTime]::MinValue
$script:jobDeadline    = [DateTime]::MinValue
$script:dir            = $null
$script:wav            = $null
$script:progress       = $null
$script:targetHwnd     = [IntPtr]::Zero
$script:stopHwnd       = [IntPtr]::Zero
$script:ignoreUntil    = [DateTime]::MinValue
$script:stopDeadline   = [DateTime]::MinValue
$script:readyDeadline  = [DateTime]::MinValue
$script:startedAt      = [DateTime]::MinValue
$script:audioSeconds   = 0
$script:icon           = $null
$script:server         = $null
$script:serverPort     = 0
$script:running        = $true
$script:configError    = ''
$script:serverFailures = 0

function Write-Log([string]$event) {
  try {
    $line = @{
      timestamp = (Get-Date).ToString('o')
      event = $event
    } | ConvertTo-Json -Compress
    Add-Content -Path $script:eventLog -Value $line -Encoding UTF8 -ErrorAction Stop
  } catch {}
}

function Notify([string]$text) {
  if (-not $script:icon) { return }
  try { $script:icon.ShowBalloonTip(3000, 'Aretha Voice Universal', $text, [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
}

function Play-Ready { try { [System.Media.SystemSounds]::Asterisk.Play() } catch {} }
function Play-Stop  { try { [System.Media.SystemSounds]::Beep.Play() } catch {} }

function To-Bool($value, [bool]$default) {
  if ($value -is [bool]) { return $value }
  if ($value -is [string]) {
    if ($value -match '^(?i:true|1|yes|sim|on)$') { return $true }
    if ($value -match '^(?i:false|0|no|nao|off)$') { return $false }
  }
  return $default
}

function Clamp-Int($value, [int]$min, [int]$max, [int]$default) {
  try {
    $v = [int]$value
    if ($v -lt $min -or $v -gt $max) { return $default }
    return $v
  } catch { return $default }
}

if (Test-Path -LiteralPath $script:cfgPath) {
  try {
    $user = Get-Content -Path $script:cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in @($script:cfg.Keys)) {
      if ($user.PSObject.Properties.Name -contains $key) { $script:cfg[$key] = $user.$key }
    }
  } catch {
    $script:configError = 'invalid'
    Write-Log 'config.error'
  }
}

if ($script:cfg.vocabulary -is [string]) { $script:cfg.vocabulary = @($script:cfg.vocabulary) }
if (-not $script:cfg.vocabulary) { $script:cfg.vocabulary = @() }
function Normalize-Language([string]$language) {
  $normalized = ([string]$language).Trim().ToLowerInvariant().Replace('_', '-')
  switch ($normalized) {
    'pt' { return 'pt' }
    'pt-br' { return 'pt' }
    'en' { return 'en' }
    'en-us' { return 'en' }
    'en-gb' { return 'en' }
    default { return $null }
  }
}

function Normalize-TranscriptionMode([string]$language) {
  $normalized = ([string]$language).Trim().ToLowerInvariant().Replace('_', '-')
  if ($normalized -eq 'auto') { return 'auto' }
  return Normalize-Language $normalized
}

function Normalize-AutoPreference($value, [bool]$default = $true) {
  if ($value -is [bool]) { return $value }
  if ($null -eq $value) { return $default }
  $parsed = $false
  if ([bool]::TryParse([string]$value, [ref]$parsed)) { return $parsed }
  return $default
}

function Get-LanguageLabel([string]$language) {
  if ($language -eq 'auto') { return 'Auto (Português e English)' }
  if ($language -eq 'en') { return 'English' }
  return 'Português do Brasil'
}

function Get-NextTranscriptionMode([string]$current, [string]$primary, [string]$alternate) {
  if ($current -eq 'auto') { return $primary }
  if ($current -eq $primary) { return $alternate }
  return 'auto'
}

$normalizedLanguage = Normalize-Language ([string]$script:cfg.language)
if (-not $normalizedLanguage) {
  $script:cfg.language = 'pt'
  $script:configError = 'language'
} else {
  $script:cfg.language = $normalizedLanguage
}
$normalizedAlternateLanguage = Normalize-Language ([string]$script:cfg.alternateLanguage)
if (-not $normalizedAlternateLanguage -or $normalizedAlternateLanguage -eq $script:cfg.language) {
  $script:cfg.alternateLanguage = if ($script:cfg.language -eq 'pt') { 'en' } else { 'pt' }
} else {
  $script:cfg.alternateLanguage = $normalizedAlternateLanguage
}
$script:cfg.startInAuto = Normalize-AutoPreference $script:cfg.startInAuto $true
$script:activeLanguage = if ($script:cfg.startInAuto) { 'auto' } else { [string]$script:cfg.language }
$script:sessionLanguage = $script:activeLanguage
$script:sessionPrompt = ''
if ($script:cfg.engine -notin @('server', 'cli')) { $script:cfg.engine = 'server' }
$script:cfg.vad              = To-Bool $script:cfg.vad $true
$script:cfg.silenceGate      = To-Bool $script:cfg.silenceGate $true
$script:cfg.restoreClipboard = To-Bool $script:cfg.restoreClipboard $false
$script:cfg.deliveryMode     = if ([string]$script:cfg.deliveryMode -in @('preview', 'paste')) { [string]$script:cfg.deliveryMode } else { 'preview' }
$script:cfg.warmup           = To-Bool $script:cfg.warmup $true
$script:cfg.keepRecordings   = To-Bool $script:cfg.keepRecordings $false
$script:cfg.maxSeconds       = Clamp-Int $script:cfg.maxSeconds 5 600 180
$script:cfg.serverPort       = Clamp-Int $script:cfg.serverPort 1024 65535 18090
$script:cfg.readyTimeoutMs   = Clamp-Int $script:cfg.readyTimeoutMs 500 10000 2500
try { $script:cfg.minSeconds = [double]$script:cfg.minSeconds } catch { $script:cfg.minSeconds = 0.7 }
if ($script:cfg.minSeconds -lt 0.2 -or $script:cfg.minSeconds -gt 5) { $script:cfg.minSeconds = 0.7 }

function Resolve-ModelPath {
  $m = [string]$script:cfg.model
  if ([string]::IsNullOrWhiteSpace($m)) { $m = 'small-q5_1' }
  if (Test-Path -LiteralPath $m) { return (Resolve-Path -LiteralPath $m).Path }
  $configuredPath = Join-Path $script:data $m
  if (Test-Path -LiteralPath $configuredPath) { return (Resolve-Path -LiteralPath $configuredPath).Path }
  $file = ''
  switch ($m.ToLowerInvariant()) {
    'small-q5_1' { $file = 'ggml-small-q5_1.bin' }
    'small'      { $file = 'ggml-small-q5_1.bin' }
    'base'       { $file = 'ggml-base.bin' }
  }
  if ($file) {
    $p = Join-Path $script:data $file
    if (-not (Test-Path -LiteralPath $p)) { $p = Join-Path $script:base $file }
    if (Test-Path -LiteralPath $p) { return $p }
  }
  return $null
}

function Resolve-Threads {
  $t = 0
  try { $t = [int]$script:cfg.threads } catch { $t = 0 }
  if ($t -le 0) { $t = [Math]::Min(12, [Environment]::ProcessorCount) }
  if ($t -lt 1) { $t = 1 }
  if ($t -gt 32) { $t = 32 }
  return $t
}

function Build-Prompt([string]$language) {
  $terms = @()
  $seen = @{}
  foreach ($item in @($script:cfg.vocabulary)) {
    $value = [regex]::Replace(([string]$item).Trim(), '[' + [char]34 + [char]13 + [char]10 + ']', '')
    if (-not $value -or $seen.ContainsKey($value)) { continue }
    $seen[$value] = $true
    $terms += $value
  }
  if ($language -eq 'auto') {
    $prefix = 'Portuguese or English. Preserve spoken words. Do not translate.'
    $termsLabel = ' Terms: '
  } else {
    $prefix = if ($language -eq 'en') { 'English. Preserve spoken technical terms.' } else { 'Portugues do Brasil. Preserve termos tecnicos em ingles.' }
    $termsLabel = if ($language -eq 'en') { ' Terms: ' } else { ' Termos: ' }
  }
  $prompt = $prefix
  foreach ($term in $terms) {
    $addition = if ($prompt -eq $prefix) { $termsLabel + $term } else { ', ' + $term }
    if (($prompt.Length + $addition.Length + 1) -gt 220) { continue }
    $prompt += $addition
  }
  if ($prompt -ne $prefix) { $prompt += '.' }
  return $prompt
}

function ConvertTo-WindowsArgument([string]$value) {
  $builder = New-Object System.Text.StringBuilder
  $null = $builder.Append([char]34)
  $backslashes = 0
  foreach ($character in $value.ToCharArray()) {
    if ($character -eq [char]92) {
      $backslashes++
      continue
    }
    if ($character -eq [char]34) {
      $null = $builder.Append(([string][char]92 * (($backslashes * 2) + 1)))
      $null = $builder.Append([char]34)
      $backslashes = 0
      continue
    }
    if ($backslashes -gt 0) {
      $null = $builder.Append(([string][char]92 * $backslashes))
      $backslashes = 0
    }
    $null = $builder.Append($character)
  }
  if ($backslashes -gt 0) { $null = $builder.Append(([string][char]92 * ($backslashes * 2))) }
  $null = $builder.Append([char]34)
  return $builder.ToString()
}

function Toggle-Language {
  $script:activeLanguage = Get-NextTranscriptionMode $script:activeLanguage ([string]$script:cfg.language) ([string]$script:cfg.alternateLanguage)
  $script:prompt = Build-Prompt $script:activeLanguage
  Write-Log ('language.change active=' + $script:activeLanguage)
  $languageNotification = if ($script:activeLanguage -eq 'en') { 'Language: ' } else { 'Idioma: ' }
  Notify ($languageNotification + (Get-LanguageLabel $script:activeLanguage))
}

function Get-KeySpec([string]$spec) {
  $parts = @(([string]$spec).ToLowerInvariant().Split('+') | ForEach-Object { $_.Trim() })
  if ($parts.Count -lt 2 -or @($parts | Where-Object { -not $_ }).Count -gt 0) { return $null }
  $modifiers = @($parts | Where-Object { $_ -in @('alt', 'ctrl', 'shift') })
  if ($modifiers.Count -ne (@($modifiers | Select-Object -Unique)).Count) { return $null }
  $keys = @($parts | Where-Object { $_ -notin @('alt', 'ctrl', 'shift') })
  if ($keys.Count -ne 1 -or $modifiers.Count -eq 0) { return $null }
  $flags = 0
  if ($modifiers -contains 'alt')   { $flags = $flags -bor 0x0001 }
  if ($modifiers -contains 'ctrl')  { $flags = $flags -bor 0x0002 }
  if ($modifiers -contains 'shift') { $flags = $flags -bor 0x0004 }
  $key = [string]$keys[0]
  $vk = 0
  if ($key.Length -eq 1) {
    $vk = [int][char]::ToUpper($key[0])
  } elseif ($key -match '^f([1-9]|1[0-2])$') {
    $vk = 0x70 + [int]$Matches[1] - 1
  } elseif ($key -eq 'space') {
    $vk = 0x20
  } else {
    return $null
  }
  return @{ flags = ($flags -bor 0x4000); vk = $vk }
}

function Get-AudioDevices {
  $list = New-Object System.Collections.Generic.List[string]
  try {
    $out = & $script:ffmpeg -hide_banner -list_devices true -f dshow -i dummy 2>&1
    foreach ($line in @($out)) {
      if ($line -match '"([^"]+)"\s+\(audio\)') { $list.Add($Matches[1]) }
    }
  } catch {}
  return $list
}

function Normalize-DeviceName([string]$name) {
  return ((($name -replace '^audio=', '') -replace '\(\d+-\s*', '(').Trim())
}

function Resolve-Device([string]$configured) {
  $devices = @(Get-AudioDevices)
  if ($devices.Count -eq 0) { throw 'Nenhum microfone DirectShow disponivel. Verifique a conexao e a permissao de microfone do Windows.' }
  $name = ($configured -replace '^audio=', '').Trim()
  if ([string]::IsNullOrWhiteSpace($name) -or $name -eq 'auto') {
    return ('audio=' + $devices[0])
  }
  $normalized = Normalize-DeviceName $name
  foreach ($device in $devices) {
    if ((Normalize-DeviceName $device) -eq $normalized) { return ('audio=' + $device) }
  }
  throw ('O microfone configurado nao esta disponivel: ' + $name + '. Execute doctor e escolha um dispositivo listado, ou defina device como auto.')
}

function Get-ListenerState {
  $listenerMutex = $null
  try {
    $listenerMutex = [System.Threading.Mutex]::OpenExisting($script:mutexName)
    try {
      if ($listenerMutex.WaitOne(0)) {
        $listenerMutex.ReleaseMutex()
        return 'stopped'
      }
      return 'running'
    } catch [System.Threading.AbandonedMutexException] {
      try { $listenerMutex.ReleaseMutex() } catch {}
      return 'stopped'
    }
  } catch [System.Threading.WaitHandleCannotBeOpenedException] {
    return 'stopped'
  } catch {
    return 'unknown'
  } finally {
    if ($listenerMutex) { $listenerMutex.Dispose() }
  }
}

function Get-WavSeconds([string]$path) {
  $stream = $null
  $reader = $null
  try {
    $stream = [System.IO.File]::OpenRead($path)
    $reader = New-Object System.IO.BinaryReader($stream)
    if ([System.Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -ne 'RIFF') { return 0 }
    $null = $reader.ReadUInt32()
    if ([System.Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -ne 'WAVE') { return 0 }
    $bytesPerSecond = 0
    $dataBytes = 0
    while ($stream.Position + 8 -le $stream.Length) {
      $chunk = [System.Text.Encoding]::ASCII.GetString($reader.ReadBytes(4))
      $chunkSize = [long]$reader.ReadUInt32()
      if ($chunkSize -gt ($stream.Length - $stream.Position)) { return 0 }
      if ($chunk -eq 'fmt ' -and $chunkSize -ge 16) {
        $formatStart = $stream.Position
        $null = $reader.ReadUInt16()
        $null = $reader.ReadUInt16()
        $null = $reader.ReadUInt32()
        $bytesPerSecond = $reader.ReadUInt32()
        $stream.Position = $formatStart + $chunkSize
      } elseif ($chunk -eq 'data') {
        $dataBytes = $chunkSize
      } else {
        $stream.Position += $chunkSize
      }
      if (($chunkSize % 2) -ne 0 -and $stream.Position -lt $stream.Length) { $stream.Position++ }
    }
    if ($bytesPerSecond -le 0) { return 0 }
    return [Math]::Round(($dataBytes / [double]$bytesPerSecond), 2)
  } catch { return 0 } finally {
    if ($reader) { $reader.Dispose() }
    elseif ($stream) { $stream.Dispose() }
  }
}

function Test-HasSpeech([string]$path) {
  try {
    $out = & $script:ffmpeg -hide_banner -i $path -af volumedetect -f null NUL 2>&1
    $mean = $null
    $max = $null
    foreach ($line in @($out)) {
      if ($line -match 'mean_volume:\s*(-?\d+(?:\.\d+)?) dB') { $mean = [double]$Matches[1] }
      elseif ($line -match 'max_volume:\s*(-?\d+(?:\.\d+)?) dB') { $max = [double]$Matches[1] }
    }
    if ($null -eq $max) { return $true }
    if ($max -lt -45) { return $false }
    if ($null -ne $mean -and $mean -lt -55) { return $false }
    return $true
  } catch { return $true }
}

function Repair-Text([string]$value) {
  $bad1 = [string][char]0x00C3
  $bad2 = [string][char]0x00C2
  if ($value.IndexOf($bad1) -ge 0 -or $value.IndexOf($bad2) -ge 0) {
    try {
      $bytes = [System.Text.Encoding]::GetEncoding('ISO-8859-1').GetBytes($value)
      $fixed = [System.Text.Encoding]::UTF8.GetString($bytes)
      if ($fixed.IndexOf($bad1) -lt 0 -and $fixed.IndexOf($bad2) -lt 0) { return $fixed }
    } catch {}
  }
  return $value
}

function Clean-Text([string]$value) {
  if (-not $value) { return '' }
  $text = Repair-Text $value
  $text = $text -replace "`e\[[0-?]*[ -/]*[@-~]", ''
  $text = $text -replace '[\x00-\x08\x0b-\x1f\x7f]', ''
  $text = $text -replace '\s+', ' '
  return $text.Trim()
}

function Test-NoiseMarker([string]$text, [double]$seconds) {
  if (-not $text) { return $true }
  if ($text -match '^[\s\.\,\!\?\-\;:]+$') { return $true }
  if ($text -match '^[\[\(].*[\]\)]$' -and $text -match 'm[uú]sica|music|sil[eê]ncio|silence|blank|aplauso|applause|ru[ií]do|noise|inaud[ií]vel|indistinct|legenda|subtitles?') { return $true }
  return $false
}

function Find-FreePort([int]$start) {
  for ($port = $start; $port -lt ($start + 20); $port++) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
      $client.Connect('127.0.0.1', $port)
      $client.Close()
    } catch {
      $client.Close()
      return $port
    }
  }
  return $start
}

function Start-Server {
  if ($script:cfg.engine -ne 'server') { return }
  if (-not (Test-Path -LiteralPath $script:whisperSrv)) { Write-Log 'server.missing'; return }
  if (-not $script:modelPath) { return }
  $port = Find-FreePort ([int]$script:cfg.serverPort)
  $argLine = '-m "' + $script:modelPath + '" -t ' + $script:threads + ' -l ' + $script:activeLanguage
  if ($script:useVad) { $argLine += ' --vad -vm "' + $script:vadModel + '"' }
  if ($script:prompt) { $argLine += ' --prompt "' + $script:prompt + '"' }
  $argLine += ' --host 127.0.0.1 --port ' + $port
  $srvOut = Join-Path $script:base 'server.out.log'
  $srvErr = Join-Path $script:base 'server.err.log'
  foreach ($logPath in @($srvOut, $srvErr)) {
    try {
      if ((Test-Path -LiteralPath $logPath) -and (Get-Item -LiteralPath $logPath).Length -gt 262144) {
        Remove-Item -LiteralPath $logPath -Force -ErrorAction SilentlyContinue
      }
    } catch {}
  }
  try {
    $script:server = Start-Process -FilePath $script:whisperSrv -ArgumentList $argLine -WindowStyle Hidden -PassThru -RedirectStandardOutput $srvOut -RedirectStandardError $srvErr
    $script:serverPort = $port
    Write-Log ('server.start pid=' + $script:server.Id + ' port=' + $port + ' model=' + (Split-Path $script:modelPath -Leaf))
  } catch {
    Write-Log 'server.error'
    $script:server = $null
    $script:serverPort = 0
  }
}

function Test-ServerReady {
  if (-not $script:server) { return $false }
  try { if ($script:server.HasExited) { return $false } } catch { return $false }
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $client.Connect('127.0.0.1', $script:serverPort)
    $client.Close()
    return $true
  } catch { return $false }
}

function Stop-Server {
  if ($script:server) {
    try { if (-not $script:server.HasExited) { $script:server.Kill() } } catch {}
    $script:server = $null
  }
  $script:serverPort = 0
}

function Start-Warmup {
  if (-not (Test-ServerReady)) { return }
  $sil = Join-Path $script:base 'warmup-silence.wav'
  if (-not (Test-Path -LiteralPath $sil)) {
    try { & $script:ffmpeg -hide_banner -loglevel error -f lavfi -i 'anullsrc=r=16000:cl=mono' -t 1 -c:a pcm_s16le -y $sil 2>$null | Out-Null } catch {}
  }
  if (-not (Test-Path -LiteralPath $sil)) { return }
  $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
  $script:warmDir = Join-Path $env:TEMP ('voice-warm-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $script:warmDir | Out-Null
  $argLine = '-s --fail --connect-timeout 5 --max-time 120 -F "file=@' + $sil + '" -F "response_format=json" -o "' + (Join-Path $script:warmDir 'r.json') + '" "http://127.0.0.1:' + $script:serverPort + '/inference"'
  try {
    $script:warm = Start-Process -FilePath $curl -ArgumentList $argLine -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $script:warmDir 'o.txt') -RedirectStandardError (Join-Path $script:warmDir 'e.txt')
    $script:warmKillAt = (Get-Date).AddSeconds(120)
    Write-Log 'warmup.start'
  } catch {
    Write-Log 'warmup.error'
    $script:warm = $null
  }
}

function Reap-Warmup {
  if (-not $script:warm) { return }
  $done = $false
  try { $done = $script:warm.HasExited } catch { $done = $true }
  if (-not $done) {
    if ($script:warmKillAt -and (Get-Date) -gt $script:warmKillAt) {
      try { $script:warm.Kill() } catch {}
      $done = $true
    }
  }
  if (-not $done) { return }
  $body = 0
  try {
    $resp = Join-Path $script:warmDir 'r.json'
    if (Test-Path -LiteralPath $resp) { $body = (Get-Item -LiteralPath $resp).Length }
  } catch {}
  Write-Log ('warmup.done body=' + $body)
  if ($script:warmDir) { Remove-Item -LiteralPath $script:warmDir -Recurse -Force -ErrorAction SilentlyContinue }
  $script:warm = $null
  $script:warmDir = $null
}

function Start-Recording {
  if ($script:state -ne 'idle') { return }
  if ((Get-Date) -lt $script:ignoreUntil) { Write-Log 'hotkey.ignored.cooldown'; return }
  if (-not $script:cfg.testSource) {
    try {
      $script:device = Resolve-Device ([string]$script:cfg.device)
    } catch {
      Write-Log 'record.microphone.unavailable'
      Notify $_.Exception.Message
      return
    }
  }
  $script:sessionLanguage = [string]$script:activeLanguage
  $script:sessionPrompt = Build-Prompt $script:sessionLanguage
  $script:dir = Join-Path $env:TEMP ('aretha-voice-universal-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $script:dir | Out-Null
  $script:wav = Join-Path $script:dir 'recording.wav'
  $script:progress = Join-Path $script:dir 'progress.txt'
  $filterArg = ''
  if ($script:cfg.audioFilter) {
    $filterArg = ' -af "' + ([string]$script:cfg.audioFilter -replace '"', '') + '"'
  }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $script:ffmpeg
  if ($script:cfg.testSource) {
    Write-Log 'record.testSource.enabled'
    $psi.Arguments = '-hide_banner -loglevel error -nostats -progress "' + $script:progress + '" -stats_period 0.2 -re -i "' + $script:cfg.testSource + '"' + $filterArg + ' -t ' + [int]$script:cfg.maxSeconds + ' -ar 16000 -ac 1 -c:a pcm_s16le -y "' + $script:wav + '"'
  } else {
    $psi.Arguments = '-hide_banner -loglevel error -nostats -progress "' + $script:progress + '" -stats_period 0.2 -audio_buffer_size 50 -f dshow -i "' + $script:device + '"' + $filterArg + ' -t ' + [int]$script:cfg.maxSeconds + ' -ar 16000 -ac 1 -c:a pcm_s16le -y "' + $script:wav + '"'
  }
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  try {
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.Start() | Out-Null
    $script:proc = $proc
    $script:targetHwnd = [VoiceHotkeyWin]::GetForegroundWindow()
    $script:startedAt = Get-Date
    $script:readyDeadline = (Get-Date).AddMilliseconds([int]$script:cfg.readyTimeoutMs)
    $script:state = 'preparing'
    Write-Log 'record.start'
    Notify 'Preparando microfone...'
  } catch {
    Write-Log 'record.error'
    Cleanup
    $script:state = 'idle'
    Notify 'Falha ao iniciar a gravacao. Verifique o microfone.'
  }
}

function Test-CaptureReady {
  if (-not $script:progress -or -not (Test-Path -LiteralPath $script:progress)) { return $false }
  try {
    $text = Get-Content -LiteralPath $script:progress -Raw -ErrorAction Stop
    if ($text -match 'total_size=([1-9][0-9]*)') { return $true }
    if ($text -match 'out_time_us=([1-9][0-9]*)') { return $true }
  } catch {}
  return $false
}

function Update-State {
  Reap-Warmup
  if ($script:server) {
    try { if ($script:server.HasExited) { Write-Log 'server.exited'; $script:server = $null; $script:serverPort = 0 } } catch {}
  }
  if (-not $script:warmed -and $script:cfg.warmup) {
    if ((Get-Date) -gt $script:warmDeadline) { $script:warmed = $true }
    elseif (-not $script:warm -and (Test-ServerReady)) { Start-Warmup; $script:warmed = $true }
  }
  switch ($script:state) {
    'preparing' {
      if ($script:proc -and $script:proc.HasExited) {
        Fail-Recording ('capture.exit=' + $script:proc.ExitCode)
        return
      }
      if (Test-CaptureReady) {
        $script:state = 'recording'
        Write-Log 'capture.ready'
        Play-Ready
        Notify 'Fale agora. Alt+A para parar, Alt+X cancela.'
      } elseif ((Get-Date) -gt $script:readyDeadline) {
        $script:state = 'recording'
        Write-Log 'capture.ready.timeout'
        Play-Ready
        Notify 'Fale agora. Alt+A para parar, Alt+X cancela.'
      }
    }
    'recording' {
      if ($script:proc -and $script:proc.HasExited) {
        $code = $script:proc.ExitCode
        if ($code -eq 0) {
          $script:stopHwnd = [VoiceHotkeyWin]::GetForegroundWindow()
          Write-Log 'record.limit'
          Notify 'Limite de gravacao atingido. Transcrevendo...'
          Start-Transcription
        } else {
          Fail-Recording ('capture.exit=' + $code)
        }
      }
    }
    'stopping' {
      if ($script:proc -and $script:proc.HasExited) {
        Start-Transcription
      } elseif ((Get-Date) -gt $script:stopDeadline) {
        try { if ($script:proc -and -not $script:proc.HasExited) { $script:proc.Kill() } } catch {}
        Start-Transcription
      }
    }
    'transcribing' {
      if ($script:job -and $script:job.HasExited) {
        Finish-Job
      } elseif ((Get-Date) -gt $script:jobDeadline) {
        try { if ($script:job -and -not $script:job.HasExited) { $script:job.Kill() } } catch {}
        Fail-Recording 'transcribe.timeout'
      }
    }
  }
}

function Stop-Recording {
  if ($script:state -ne 'preparing' -and $script:state -ne 'recording') { return }
  $script:stopHwnd = [VoiceHotkeyWin]::GetForegroundWindow()
  if ($script:proc -and -not $script:proc.HasExited) {
    try { $script:proc.StandardInput.WriteLine('q'); $script:proc.StandardInput.Flush() } catch {}
    $script:state = 'stopping'
    $script:stopDeadline = (Get-Date).AddSeconds(3)
    Write-Log 'record.stop'
    Play-Stop
    Notify 'Transcrevendo localmente...'
  } else {
    Start-Transcription
  }
}

function Start-Transcription {
  if (-not $script:wav -or -not (Test-Path -LiteralPath $script:wav)) {
    Fail-Recording 'missing.wav'
    return
  }
  $script:audioSeconds = Get-WavSeconds $script:wav
  Write-Log ('audio.seconds=' + $script:audioSeconds)
  if ($script:audioSeconds -lt [double]$script:cfg.minSeconds) {
    Finish-Empty 'too_short'
    return
  }
  if ($script:cfg.silenceGate -and -not (Test-HasSpeech $script:wav)) {
    Finish-Empty 'silent'
    return
  }
  $script:state = 'transcribing'
  $script:jobDeadline = (Get-Date).AddSeconds(180)
  if ($script:cfg.engine -eq 'server' -and (Test-ServerReady)) {
    Start-ServerJob
  } else {
    Start-CliJob
  }
}

function Start-Captured([string]$exe, [string]$arguments) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = $arguments
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  try { $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
  try { $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8 } catch {}
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  if (-not $proc.Start()) { throw 'process not started' }
  $script:jobOutTask = $proc.StandardOutput.ReadToEndAsync()
  $script:jobErrTask = $proc.StandardError.ReadToEndAsync()
  return $proc
}

function Start-ServerJob {
  $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
  if (-not (Test-Path -LiteralPath $curl)) {
    Write-Log 'server.curl.missing'
    Start-CliJob
    return
  }
  $out = Join-Path $script:dir 'response.json'
  $arguments = @(
    '-s', '--fail', '--connect-timeout', '5', '--max-time', '170',
    '-F', ('file=@' + $script:wav),
    '-F', 'response_format=json',
    '--form-string', ('language=' + $script:sessionLanguage),
    '--form-string', ('prompt=' + $script:sessionPrompt),
    '-o', $out,
    ('http://127.0.0.1:' + $script:serverPort + '/inference')
  )
  $argLine = (@($arguments | ForEach-Object { ConvertTo-WindowsArgument ([string]$_) }) -join ' ')
  try {
    $script:job = Start-Captured $curl $argLine
    $script:jobKind = 'server'
    $script:jobOut = $out
    $script:jobErr = $null
    Write-Log 'transcribe.start engine=server'
  } catch {
    Write-Log 'server.request.error'
    Start-CliJob
  }
}

function Start-CliJob {
  if (-not $script:dir) { Fail-Recording 'no_workdir'; return }
  $outBase = Join-Path $script:dir 'transcript'
  $arguments = @('-m', $script:modelPath, '-f', $script:wav, '-l', $script:sessionLanguage, '-t', [string]$script:threads, '-nt', '-np', '-otxt', '-of', $outBase)
  if ($script:useVad) { $arguments += @('--vad', '-vm', $script:vadModel) }
  if ($script:sessionPrompt) { $arguments += @('--prompt', $script:sessionPrompt) }
  $argLine = (@($arguments | ForEach-Object { ConvertTo-WindowsArgument ([string]$_) }) -join ' ')
  try {
    $script:job = Start-Captured $script:whisper $argLine
    $script:jobKind = 'cli'
    $script:jobOut = $outBase + '.txt'
    $script:jobErr = $null
    Write-Log 'transcribe.start engine=cli'
  } catch {
    Fail-Recording 'whisper.start'
  }
}

function Get-JobStderr {
  if ($script:jobErrTask) {
    try {
      if ($script:jobErrTask.Wait(400) -and $script:jobErrTask.IsCompleted) {
        return [string]$script:jobErrTask.Result
      }
    } catch {}
  }
  if ($script:jobErr -and (Test-Path -LiteralPath $script:jobErr)) {
    try { return (Get-Content -LiteralPath $script:jobErr -Raw -ErrorAction Stop) } catch {}
  }
  return ''
}

function Reset-Job {
  $script:job = $null
  $script:jobKind = $null
  $script:jobOut = $null
  $script:jobErr = $null
  $script:jobOutTask = $null
  $script:jobErrTask = $null
}

function Finish-Job {
  $code = $null
  try { $code = $script:job.ExitCode } catch {}
  $errText = Get-JobStderr
  if ($errText) { $script:jobErrText = $errText }
  if ($script:jobKind -eq 'server') {
    $hasBody = $false
    if ($script:jobOut -and (Test-Path -LiteralPath $script:jobOut)) {
      try { $hasBody = (Get-Item -LiteralPath $script:jobOut).Length -gt 2 } catch { $hasBody = $false }
    }
    if ($hasBody) {
      try {
        $json = [System.IO.File]::ReadAllText($script:jobOut, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $raw = [string]$json.text
        Write-Log ('transcribe.ok engine=server chars=' + $raw.Length)
        $script:serverFailures = 0
        if ($raw -and $raw.Trim().Length -gt 0) {
          Complete-Transcript $raw
          return
        }
        Finish-Empty 'vad_empty'
        return
      } catch {
        Write-Log 'server.json.error'
      }
    } else {
      Write-Log ('server.request.exit=' + $code)
      $script:serverFailures++
      if ($script:serverFailures -ge 3) {
        Write-Log 'server.disabled'
        Stop-Server
        $script:cfg.engine = 'cli'
        Notify 'Servidor local desativado. Usando o modo direto.'
      }
    }
    Write-Log 'server.fallback cli'
    Reset-Job
    Start-CliJob
    return
  }
  if ($code -ne 0) {
    Fail-Recording ('whisper.exit=' + $code)
    return
  }
  if (-not $script:jobOut -or -not (Test-Path -LiteralPath $script:jobOut)) {
    Finish-Empty 'no_output'
    return
  }
  try {
    $raw = [System.IO.File]::ReadAllText($script:jobOut, [System.Text.Encoding]::UTF8)
    Write-Log ('transcribe.ok engine=cli chars=' + $raw.Length)
    Complete-Transcript $raw
  } catch {
    Fail-Recording 'whisper.read'
  }
}

function Complete-Transcript([string]$raw) {
  $text = Clean-Text $raw
  if (Test-NoiseMarker $text $script:audioSeconds) {
    Finish-Empty 'marker'
    return
  }
  Paste-Text $text
}

function Paste-Text([string]$text) {
  $foreground = [VoiceHotkeyWin]::GetForegroundWindow()
  if ($script:cfg.deliveryMode -eq 'preview' -or $script:targetHwnd -eq [IntPtr]::Zero -or $foreground -ne $script:targetHwnd) {
    Write-Log 'delivery.preview'
    Show-TranscriptPreview $text
    End-Operation
    return
  }
  $previous = $null
  try { $previous = Get-Clipboard -Raw } catch {}
  try {
    Set-Clipboard -Value $text
    Start-Sleep -Milliseconds 200
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Write-Log 'paste.ok'
    Notify 'Texto colado. Revise antes de enviar.'
  } catch {
    Write-Log 'paste.error'
    Notify 'Nao consegui colar. O texto esta no clipboard.'
    End-Operation
    return
  }
  if ($script:cfg.restoreClipboard -and $previous) {
    Start-Sleep -Milliseconds 1200
    try {
      $current = Get-Clipboard -Raw
      if ($current -eq $text) { Set-Clipboard -Value $previous }
    } catch {}
  }
  End-Operation
}

function Show-TranscriptPreview([string]$text) {
  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'Aretha Voice Universal - Revise a transcricao'
  $form.Size = New-Object System.Drawing.Size(560, 320)
  $form.StartPosition = 'CenterScreen'
  $form.TopMost = $true
  $editor = New-Object System.Windows.Forms.TextBox
  $editor.Multiline = $true
  $editor.ReadOnly = $false
  $editor.ScrollBars = 'Vertical'
  $editor.Dock = 'Fill'
  $editor.Text = $text
  $copy = New-Object System.Windows.Forms.Button
  $copy.Text = 'Copiar'
  $copy.Width = 100
  $copy.DialogResult = [System.Windows.Forms.DialogResult]::OK
  $cancel = New-Object System.Windows.Forms.Button
  $cancel.Text = 'Descartar'
  $cancel.Width = 100
  $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
  $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
  $buttons.Dock = 'Bottom'
  $buttons.Height = 42
  $buttons.FlowDirection = 'RightToLeft'
  $buttons.Controls.Add($cancel)
  $buttons.Controls.Add($copy)
  $form.Controls.Add($editor)
  $form.Controls.Add($buttons)
  $form.AcceptButton = $copy
  $form.CancelButton = $cancel
  $timer = New-Object System.Windows.Forms.Timer
  $timer.Interval = 100
  $timer.Add_Tick(({
    $shouldClose = $false
    if ($script:stopSignal -and $script:stopSignal.WaitOne(0)) {
      $script:running = $false
      $script:previewCancelled = $true
      $shouldClose = $true
    }
    $previewMessage = New-Object 'VoiceHotkeyWin+MSG'
    while ([VoiceHotkeyWin]::PeekMessage([ref]$previewMessage, [IntPtr]::Zero, 0x0312, 0x0312, 1)) {
      $previewHotkeyId = [int]$previewMessage.wParam.ToUInt64()
      if ($previewHotkeyId -eq 2) {
        $script:previewCancelled = $true
        $shouldClose = $true
      } elseif ($previewHotkeyId -eq 3) {
        Toggle-Language
      }
    }
    if ($shouldClose -and -not $form.IsDisposed) { $form.Close() }
  }).GetNewClosure())
  $script:previewCancelled = $false
  $timer.Start()
  try {
    if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
      Set-Clipboard -Value $editor.Text
      Write-Log 'delivery.preview.copy'
    } else {
      Write-Log 'delivery.preview.discard'
    }
  } catch {
    Write-Log 'delivery.preview.error'
  } finally {
    $timer.Stop()
    $timer.Dispose()
    $form.Dispose()
  }
  if ($script:previewCancelled -and $script:running) { Cancel-Operation }
}

function Finish-Empty([string]$reason) {
  Write-Log ('transcript.empty reason=' + $reason + ' audio=' + $script:audioSeconds)
  Notify 'Nenhuma fala detectada. Tente de novo.'
  End-Operation
}

function Fail-Recording([string]$reason) {
  Write-Log ('error ' + $reason)
  Notify 'Falha na captura ou transcricao. Veja o log.'
  End-Operation
}

function End-Operation {
  Save-Sample
  Cleanup
  $script:state = 'idle'
  $script:ignoreUntil = (Get-Date).AddMilliseconds(800)
}

function Save-Sample {
  if (-not $script:cfg.keepRecordings) { return }
  if (-not $script:wav -or -not (Test-Path -LiteralPath $script:wav)) { return }
  try {
    $dest = Join-Path $script:data 'samples'
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $name = 'rec-' + (Get-Date).ToString('yyyyMMdd-HHmmss-fff') + '.wav'
    Copy-Item -LiteralPath $script:wav -Destination (Join-Path $dest $name) -Force
    Write-Log ('sample.saved ' + $name + ' seconds=' + $script:audioSeconds)
  } catch {
    Write-Log 'sample.error'
  }
}

function Cleanup {
  if ($script:proc) { try { if (-not $script:proc.HasExited) { $script:proc.Kill() } } catch {} }
  if ($script:job)  { try { if (-not $script:job.HasExited)  { $script:job.Kill()  } } catch {} }
  $script:proc = $null
  Reset-Job
  $script:jobErrText = ''
  $script:stopHwnd = [IntPtr]::Zero
  if ($script:dir) { Remove-Item -LiteralPath $script:dir -Recurse -Force -ErrorAction SilentlyContinue }
  $script:dir = $null
  $script:wav = $null
  $script:progress = $null
}

function Cancel-Operation {
  if ($script:state -eq 'idle') {
    Notify 'Nada para cancelar.'
    return
  }
  Write-Log ('cancel state=' + $script:state)
  Cleanup
  $script:state = 'idle'
  $script:ignoreUntil = (Get-Date).AddMilliseconds(700)
  Notify 'Cancelado.'
}

# ---------------------------------------------------------------------------
# Configuracao efetiva
# ---------------------------------------------------------------------------
if ((Test-Path -LiteralPath $script:eventLog) -and (Get-Item -LiteralPath $script:eventLog).Length -gt 524288) {
  $tail = Get-Content -LiteralPath $script:eventLog -Tail 300
  [System.IO.File]::WriteAllLines($script:eventLog, $tail, (New-Object System.Text.UTF8Encoding($false)))
}

$script:modelPath = Resolve-ModelPath
if (-not $script:modelPath) {
  Write-Log 'model.missing'
  if (-not $isDiagnostic) { exit 1 }
}
$script:threads = Resolve-Threads
$script:prompt = Build-Prompt $script:activeLanguage
$script:useVad = ([bool]$script:cfg.vad) -and (Test-Path -LiteralPath $script:vadModel)
if ($script:cfg.vad -and -not $script:useVad) { Write-Log 'vad.missing' }
$script:device = $null

# ---------------------------------------------------------------------------
# Modos de diagnostico
# ---------------------------------------------------------------------------
if ($ListDevices) {
  $devices = @(Get-AudioDevices)
  if ($devices.Count -eq 0) { Write-Output 'microphone=no_devices' } else { $devices | ForEach-Object { Write-Output ('microphone=' + $_) } }
  exit 0
}

if ($Status) {
  $diagnosticFailed = $false
  if ($script:modelPath) { Write-Output ('model=available path=' + $script:modelPath) } else { Write-Output 'model=missing' }
  if (-not $script:modelPath) { $diagnosticFailed = $true }
  if (Test-Path -LiteralPath $script:whisper -PathType Leaf) { Write-Output 'whisper=available' } else { Write-Output 'whisper=missing'; $diagnosticFailed = $true }
  if (Test-Path -LiteralPath $script:ffmpeg -PathType Leaf) { Write-Output 'ffmpeg=available' } else { Write-Output 'ffmpeg=missing'; $diagnosticFailed = $true }
  if ($script:configError) { Write-Output 'config=invalid defaults=used' } else { Write-Output 'config=valid' }
  Write-Output ('vad=' + $script:useVad)
  Write-Output ('engine=' + $script:cfg.engine)
  Write-Output ('language=' + $script:activeLanguage)
  Write-Output ('alternateLanguage=' + $script:cfg.alternateLanguage)
  Write-Output ('startInAuto=' + $script:cfg.startInAuto)
  Write-Output ('languageHotkey=' + $script:cfg.languageHotkey)
  Write-Output ('device_configured=' + $script:cfg.device)
  $availableDevices = @(Get-AudioDevices)
  if ($availableDevices.Count -eq 0) {
    Write-Output 'microphone=no_devices'
  } elseif ([string]$script:cfg.device -eq 'auto') {
    Write-Output 'microphone=ready selection=auto'
    Write-Output ('device_resolved=' + $availableDevices[0])
  } else {
    try {
      $resolvedDevice = Resolve-Device ([string]$script:cfg.device)
      Write-Output 'microphone=ready selection=explicit'
      Write-Output ('device_resolved=' + $resolvedDevice)
    } catch {
      Write-Output 'microphone=selected_device_missing'
    }
  }
  Write-Output ('listener=' + (Get-ListenerState))
  Write-Output ('threads=' + $script:threads)
  Write-Output ('prompt=' + $script:prompt)
  if ($script:cfg.testSource) { Write-Output 'testSource=enabled' }
  Write-Output ('keepRecordings=' + $script:cfg.keepRecordings)
  Write-Output ('log=' + $script:eventLog)
  $servers = Get-CimInstance Win32_Process -Filter "Name = 'whisper-server.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like ('*' + $script:base + '*') }
  if ($servers) { Write-Output ('owned_server_pids=' + (($servers | ForEach-Object { $_.ProcessId }) -join ',')) } else { Write-Output 'owned_server_pids=none' }
  if ($diagnosticFailed) { exit 2 }
  exit 0
}

if ($TranscribeFile) {
  if (-not (Test-Path -LiteralPath $TranscribeFile)) { Write-Output 'file_not_found'; exit 1 }
  $seconds = Get-WavSeconds $TranscribeFile
  Write-Output ('audio_seconds=' + $seconds)
  if ($script:cfg.silenceGate -and -not (Test-HasSpeech $TranscribeFile)) { Write-Output 'speech=false'; exit 0 }
  $outBase = Join-Path $env:TEMP ('voice-test-' + [guid]::NewGuid().ToString('N'))
  $diagnosticLanguage = if ($Language) { Normalize-TranscriptionMode $Language } else { $script:activeLanguage }
  if (-not $diagnosticLanguage) { Write-Output 'language=unsupported'; exit 2 }
  $diagnosticPrompt = Build-Prompt $diagnosticLanguage
  $whisperArgs = @('-m', $script:modelPath, '-f', $TranscribeFile, '-l', $diagnosticLanguage, '-t', $script:threads, '-nt', '-np', '-otxt', '-of', $outBase)
  if ($script:useVad) { $whisperArgs += @('--vad', '-vm', $script:vadModel) }
  if ($diagnosticPrompt) { $whisperArgs += @('--prompt', $diagnosticPrompt) }
  & $script:whisper @whisperArgs 2>$null | Out-Null
  $code = $LASTEXITCODE
  $txt = $outBase + '.txt'
  Write-Output ('whisper_exit=' + $code)
  if (Test-Path -LiteralPath $txt) {
    $text = Clean-Text ([System.IO.File]::ReadAllText($txt, [System.Text.Encoding]::UTF8))
    Write-Output ('text=' + $text)
    Remove-Item -LiteralPath $txt -Force -ErrorAction SilentlyContinue
  } else {
    Write-Output 'text='
  }
  exit 0
}

# ---------------------------------------------------------------------------
# Modo normal
# ---------------------------------------------------------------------------
$script:icon = New-Object System.Windows.Forms.NotifyIcon
$script:icon.Icon = [System.Drawing.SystemIcons]::Information
$script:icon.Text = 'Aretha Voice Universal - Alt+A'
$script:icon.Visible = $true
if ($script:configError) { Notify 'config.json invalido ou idioma sem suporte; usando padroes.' }

Write-Log ('start version=' + $script:version + ' model=' + (Split-Path $script:modelPath -Leaf) + ' engine=' + $script:cfg.engine + ' threads=' + $script:threads + ' vad=' + $script:useVad + ' language=' + $script:activeLanguage + ' alternate=' + $script:cfg.alternateLanguage)

$rec = Get-KeySpec $script:cfg.recordHotkey
$cnc = Get-KeySpec $script:cfg.cancelHotkey
$lng = Get-KeySpec $script:cfg.languageHotkey
if (-not $rec -or -not $cnc) {
  Write-Log 'config.hotkey.invalid'
  Notify 'Atalho invalido no config.json.'
  exit 1
}
$okRec = [VoiceHotkeyWin]::RegisterHotKey([IntPtr]::Zero, 1, $rec.flags, $rec.vk)
$okCnc = $false
if ($okRec) {
  $okCnc = [VoiceHotkeyWin]::RegisterHotKey([IntPtr]::Zero, 2, $cnc.flags, $cnc.vk)
}
if ($lng -and (($lng.flags -ne $rec.flags -or $lng.vk -ne $rec.vk) -and ($lng.flags -ne $cnc.flags -or $lng.vk -ne $cnc.vk))) {
  $okLng = [VoiceHotkeyWin]::RegisterHotKey([IntPtr]::Zero, 3, $lng.flags, $lng.vk)
} else {
  $okLng = $false
}
Write-Log ('registered record=' + $script:cfg.recordHotkey + ':' + $okRec + ' cancel=' + $script:cfg.cancelHotkey + ':' + $okCnc + ' language=' + $script:cfg.languageHotkey + ':' + $okLng)
if (-not $okRec -or -not $okCnc) {
  if ($okRec) { [VoiceHotkeyWin]::UnregisterHotKey([IntPtr]::Zero, 1) | Out-Null }
  if ($okCnc) { [VoiceHotkeyWin]::UnregisterHotKey([IntPtr]::Zero, 2) | Out-Null }
  Notify 'Nao foi possivel registrar os dois atalhos. Altere a configuracao e tente novamente.'
  if ($script:icon) { $script:icon.Dispose() }
  if ($script:stopSignal) { $script:stopSignal.Dispose() }
  exit 1
}
if (-not $okLng) { Notify 'Atalho de idioma indisponivel. Revise languageHotkey no config.json.' }
try {
  $readySignal = [System.Threading.EventWaitHandle]::OpenExisting($script:readyEventName)
  $readySignal.Set() | Out-Null
  $readySignal.Dispose()
} catch {}
Start-Server
$script:warmDeadline = (Get-Date).AddSeconds(45)

Get-ChildItem -Path $env:TEMP -Directory -Filter 'aretha-voice-universal-*' -ErrorAction SilentlyContinue | Where-Object {
  $_.LastWriteTime -lt (Get-Date).AddDays(-1)
} | ForEach-Object {
  Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
}

$msg = New-Object 'VoiceHotkeyWin+MSG'
try {
  while ($script:running) {
    if ($script:stopSignal -and $script:stopSignal.WaitOne(0)) {
      $script:running = $false
      continue
    }
    while ([VoiceHotkeyWin]::PeekMessage([ref]$msg, [IntPtr]::Zero, 0, 0, 1)) {
      if ($msg.message -eq 0x0312) {
        $id = [int]$msg.wParam.ToUInt64()
        if ($id -eq 1) {
          if ($script:state -eq 'idle') { Start-Recording }
          elseif ($script:state -eq 'preparing' -or $script:state -eq 'recording') { Stop-Recording }
          else { Write-Log ('hotkey.ignored state=' + $script:state) }
        } elseif ($id -eq 2) {
          Cancel-Operation
        } elseif ($id -eq 3) {
          Toggle-Language
        }
      }
    }
    Update-State
    Start-Sleep -Milliseconds 40
  }
} finally {
  [VoiceHotkeyWin]::UnregisterHotKey([IntPtr]::Zero, 1) | Out-Null
  [VoiceHotkeyWin]::UnregisterHotKey([IntPtr]::Zero, 2) | Out-Null
  [VoiceHotkeyWin]::UnregisterHotKey([IntPtr]::Zero, 3) | Out-Null
  Stop-Server
  Cleanup
  if ($script:stopSignal) { $script:stopSignal.Dispose() }
  if ($script:icon) { $script:icon.Dispose() }
}
