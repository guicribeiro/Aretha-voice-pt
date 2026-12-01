# Voice PT

Ditado local em português brasileiro para Windows. O Voice PT grava pelo microfone, transcreve com Whisper.cpp e abre uma prévia que você pode corrigir e copiar. **Alt+A** inicia ou encerra a gravação; **Alt+X** cancela. O programa não envia mensagens.

## Estado

A atualização **2.2.0-beta.2** está em revisão. Ainda não há release publicada nem ZIP oficial. A validação automatizada de código roda em Windows PowerShell 5.1. A instalação limpa no Windows 11, a migração de uma instalação real e o teste com microfone físico ainda precisam ser concluídos antes de uma release.

## Requisitos

- Windows 11 x64 e Windows PowerShell 5.1.
- Microfone disponível para aplicativos de área de trabalho nas configurações de privacidade do Windows.
- Internet na primeira instalação para obter Whisper.cpp, o modelo e FFmpeg.
- Cerca de 1 GB de espaço livre temporário para baixar e extrair os componentes.

Depois da instalação, gravação e transcrição são locais e podem funcionar sem internet.

## Instalação

Baixe e extraia o código-fonte desta branch de revisão. Confira os arquivos antes de executar. No PowerShell aberto na pasta extraída, execute:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1
```

O instalador verifica os SHA-256 publicados em `dependencies.json`, extrai numa pasta de preparação, confirma DirectShow no FFmpeg e faz uma inferência local com um WAV de silêncio antes de ativar a versão. O atalho de inicialização do Windows não é criado por padrão. Para habilitá-lo:

```powershell
.\install.ps1 -StartWithWindows
```

O perfil novo usa Whisper Base, CLI, VAD desligado e prévia editável. A escolha automática do microfone usa a primeira entrada de áudio que o FFmpeg listar; ela é resolvida novamente a cada gravação. Para fixar um dispositivo, configure o nome exato listado pelo comando `doctor`.

## Migrar da instalação anterior

O Voice PT pode importar configurações de `%USERPROFILE%\.local\share\voice-opencode`:

```powershell
.\install.ps1 -MigrateLegacy
```

A migração tenta preservar idioma, atalhos, tempos, vocabulário, microfone e o perfil de inferência. A prévia é ativada para revisar o texto antes de copiar. Se o modelo Small ou o modelo VAD necessário não estiver disponível, o instalador para sem ativar a mudança. Você pode conferir os arquivos ou escolher explicitamente o perfil Base/CLI/VAD desligado:

```powershell
.\install.ps1 -MigrateLegacy -UseDefaultProfile
```

A instalação anterior não é removida. O arquivo de configuração que já existia no destino é guardado antes da migração. O atalho `Voice PT.lnk` só é atualizado se apontar para o Voice PT atual ou para a instalação antiga identificada.

## Uso e diagnóstico

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" doctor
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" start
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" stop
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" rollback
```

`doctor` informa se o modelo e os executáveis estão disponíveis, se o listener está ativo e se o microfone automático, o microfone configurado ou nenhum dispositivo está disponível. Ausência de microfone não é tratada como falha da instalação. Um microfone selecionado que não estiver conectado bloqueia a gravação com orientação para escolher outro.

`rollback` volta para a última versão funcional registrada durante uma atualização. Não existe versão para restaurar numa instalação nova. `uninstall` encerra o listener e remove os componentes, mas mantém `data` com as preferências, os modelos e os logs.

## Privacidade

O repositório não contém configuração pessoal, áudio, transcrições, modelos nem executáveis. O instalador gera um WAV de silêncio temporário para verificar a inferência e o remove ao terminar. As gravações de uso ficam em pastas temporárias e são apagadas; a retenção de amostras precisa ser ativada pelo usuário. Os eventos de diagnóstico não registram áudio nem texto transcrito. Caminhos de fontes de teste também não são gravados no log.

## Dependências e licenças

As versões, origens e hashes estão centralizados em `dependencies.json`. O Whisper.cpp e o modelo seguem suas licenças upstream. O pacote FFmpeg 7.1.1 usado nesta beta tem licença GPL-3.0-or-later. Leia [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) antes de redistribuir dependências ou um pacote binário.

## Testes

Execute a validação local em Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1
```

Ela verifica a sintaxe dos scripts, configuração, WAV, seleção de microfone, prévia editável, cancelamento, isolamento de parada e integridade dos arquivos instalados. O GitHub Actions também executa uma instalação limpa em Windows Server 2022, testa a inferência com um WAV de silêncio, exercita a migração para o perfil padrão e confirma que a desinstalação mantém os dados. Esses cenários não medem a precisão do reconhecimento, não substituem uma instalação no Windows 11 nem testam um microfone físico.

## Licença

O código do Voice PT está sob MIT. Modelos e dependências mantêm suas próprias licenças.
