# Voice PT

Ditado local em português brasileiro para OpenCode Desktop no Windows.

## Instalar pelo PowerShell

Antes de executar scripts baixados, confira que o SHA-256 do ZIP corresponde à release. Em sistemas com política RemoteSigned, desbloqueie somente os scripts desse pacote verificado, se o PowerShell pedir:

```powershell
Get-ChildItem -Path . -Filter *.ps1 | Unblock-File
```


Baixe o ZIP de uma versão publicada, confira o SHA-256 informado na página da versão e extraia os arquivos. No PowerShell 5.1, dentro da pasta extraída, execute:

```powershell
.\install.ps1
```

O instalador prepara o Voice PT em `%LOCALAPPDATA%\Voice-PT`, valida os hashes das dependências e usa a prévia de transcrição como padrão. Ele não requer Git, Node.js ou privilégios administrativos. Para registrar o início com o Windows, execute `.\install.ps1 -StartWithWindows`.

Confira o ambiente e os microfones com:

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" doctor
```

Para iniciar ou parar:

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" start
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" stop
```

As dependências baixadas são Whisper.cpp b5907, o modelo Whisper Base multilíngue e FFmpeg 7.1.1 full build. FFmpeg usa licença GPL. Consulte os avisos incluídos e avalie as obrigações da licença antes de redistribuir componentes ou pacote combinado.

Para migrar uma instalação existente, primeiro faça backup da pasta antiga. O comando `.\install.ps1 -MigrateLegacy` importa opções compatíveis e altera o perfil para Base/CLI/prévia. A migração não instala automaticamente o atalho de inicialização quando a cópia anterior não tinha esse atalho.

O atalho **Alt+A** inicia e termina a gravação. **Alt+X** cancela. O texto transcrito abre numa prévia para revisão. Use **Copiar** para levar o texto ao compositor. O Voice PT nunca envia a mensagem.

## Situação

Esta é uma versão beta em preparação. O modo de prévia é o comportamento padrão. A inserção direta fica disponível somente depois de validar o compositor e a versão do OpenCode que você usa.

Alvo inicial de teste: Windows 11 x64 e Windows PowerShell 5.1. A transcrição acontece no computador depois que modelo e binários forem instalados. O instalador e o manifesto de dependências fazem parte do código-fonte. Confira a página de releases para obter um pacote versionado.

## Requisitos

- Windows 11 x64
- Microfone permitido pelas configurações de privacidade do Windows
- Whisper.cpp, modelo Whisper multilíngue e FFmpeg instalados localmente
- Windows PowerShell 5.1

## Configuração

Copie `config.example.json` para `config.json`. Escolha o microfone em `device` ou use `auto`. Se o `config.json` não existir, o programa usa os valores padrão, incluindo `deliveryMode: preview`.

Os arquivos `config.json`, logs, gravações de teste, modelos e dependências ficam locais e não fazem parte do repositório.

## Rodar durante o desenvolvimento

Coloque os binários e o modelo nos caminhos esperados pelo programa. Inicie o listener com:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\start-voice.ps1
```

O atalho de inicialização do Windows ainda não é instalado automaticamente por esta versão de desenvolvimento.

## Diagnóstico

```powershell
powershell.exe -NoProfile -File .\global-voice.ps1 -Status
powershell.exe -NoProfile -File .\global-voice.ps1 -ListDevices
powershell.exe -NoProfile -File .\global-voice.ps1 -Stop
```

`-Stop` solicita o encerramento do listener Voice PT. Ele não encerra outros processos Whisper.

## Privacidade

O processamento de áudio e fala é local depois da instalação das dependências. A primeira instalação precisa baixar modelo e programas de terceiros. O modo de prévia não altera a área de transferência até você clicar em **Copiar**. Desative `keepRecordings` para apagar gravações de diagnóstico ao terminar.

## Testes antes da beta

O roteiro de execução cobre parser no Windows PowerShell 5.1, atalhos, cancelamento, foco, clipboard, microfones, latência, benchmark PT-BR, migração, atualização e desinstalação. A qualidade dos modelos ainda não foi validada com corpus de fala.

## Componentes de terceiros

Voice PT usa Whisper.cpp, modelos Whisper, Silero VAD e FFmpeg quando esses componentes estão instalados. Consulte as licenças e avisos das versões exatas antes de redistribuir binários. A build de FFmpeg encontrada na máquina de referência é GPL e não será incluída neste repositório.

## Licença

Código do Voice PT: MIT, veja `LICENSE`. Licenças de modelos e dependências de terceiros são independentes.




