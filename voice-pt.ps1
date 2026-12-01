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
if (-not (Test-Path -LiteralPath $activePath)) { throw 'Voice PT não está instalado neste perfil.' }
$active = Get-Content -LiteralPath $activePath -Raw -Encoding UTF8 | ConvertFrom-Json
$scriptPath = Join-Path $active.versionPath 'global-voice.ps1'
$env:VOICE_PT_DATA_DIR = $active.dataPath
$powershell = Join-Path $env:SystemRoot (Join-Path 'System32' (Join-Path 'WindowsPowerShell' (Join-Path 'v1.0' 'powershell.exe')))

switch ($Command) {
  'doctor' {
    $requiredFiles = @(
      $scriptPath,
      (Join-Path $active.versionPath 'whisper/Release/whisper-cli.exe'),
      (Join-Path $active.versionPath 'ffmpeg/node_modules/ffmpeg-static/ffmpeg.exe'),
      (Join-Path $active.dataPath 'ggml-base.bin'),
      (Join-Path $active.dataPath 'config.json')
    )
    foreach ($path in $requiredFiles) {
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Arquivo necessário ausente: ' + $path) }
    }
    & $powershell -NoProfile -File $scriptPath -Status
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    & $powershell -NoProfile -File $scriptPath -ListDevices
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  }
  'start' {
    $listener = Join-Path $active.versionPath 'start-voice.ps1'
    & $powershell -NoProfile -File $listener
  }
  'stop' { & $powershell -NoProfile -File $scriptPath -Stop }
  'rollback' {
    $versions = Get-ChildItem -LiteralPath (Join-Path $installRoot 'versions') -Directory | Where-Object Name -ne $active.version | Sort-Object LastWriteTime -Descending
    if (-not $versions) { throw 'Não existe uma versão anterior para restaurar.' }
    $active.version = $versions[0].Name
    $active.versionPath = $versions[0].FullName
    $active | ConvertTo-Json | Set-Content -LiteralPath $activePath -Encoding UTF8
    Write-Output ('Versão restaurada: ' + $active.version)
  }
  'uninstall' {
    $startupPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'Voice PT.lnk'
    if (Test-Path -LiteralPath $startupPath) {
      $shell = New-Object -ComObject WScript.Shell
      $shortcut = $shell.CreateShortcut($startupPath)
      if ($shortcut.Arguments -like ('*' + $installRoot + '*')) { Remove-Item -LiteralPath $startupPath -Force }
    }
    & $powershell -NoProfile -File $scriptPath -Stop
    Remove-Item -LiteralPath (Join-Path $installRoot 'versions') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $installRoot 'downloads') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $activePath, $MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
  }
}
