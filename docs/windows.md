# Windows: instalação e recuperação

## Instalar

Abra o PowerShell na pasta extraída do repositório e execute:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1
```

O instalador verifica os hashes SHA-256 em `dependencies.json`, prepara a versão em uma pasta de staging, testa FFmpeg/Whisper com WAV silencioso e só então ativa a instalação em `%LOCALAPPDATA%\Voice-PT`. Não precisa de administrador. A instalação limpa usa Whisper Base, CLI, VAD desligado e prévia. O início automático fica desativado até `-StartWithWindows`.

## Migrar a instalação antiga

```powershell
.\install.ps1 -MigrateLegacy
```

A origem padrão é `%USERPROFILE%\.local\share\voice-opencode`. O instalador tenta preservar idioma, atalhos, tempos, vocabulário, microfone e opções de inferência compatíveis. A cópia antiga não é removida. O arquivo de configuração existente no destino recebe backup. Se o perfil antigo depender de modelo/VAD não suportado, confira as opções do instalador antes de usar `-UseDefaultProfile`.

Esta migração ainda não foi confirmada nesta instalação real. Faça uma cópia de segurança da pasta antiga antes de executar.

## Doctor, início e parada

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" doctor
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" start
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" stop
```

## Rollback e remoção

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" rollback
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" uninstall
```

Rollback só funciona após uma atualização que tenha versão anterior registrada. A remoção encerra o listener e remove binários do app; dados do usuário permanecem para recuperação.

## Testes e limites

Execute `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1`. O workflow GitHub Actions também valida uma instalação limpa, inferência com silêncio, migração de perfil padrão e desinstalação em Windows Server. Isso não substitui teste no Windows 11 com microfone real. Consulte a PR e o histórico de CI para estado atualizado.
