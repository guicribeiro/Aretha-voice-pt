# Voice PT

Ditado de voz local em português brasileiro para o OpenCode Desktop no Windows.

Voice PT grava pelo microfone, transcreve com Whisper.cpp e abre o texto numa janela de prévia. **Alt+A** inicia e encerra a gravação. **Alt+X** cancela. O usuário revisa e copia o texto. O programa não envia mensagens.

## Estado do projeto

O código do instalador está na branch principal, mas **ainda não há uma release pronta para instalação**. Os testes automatizados de fonte e uma inicialização em cópia local passaram. A instalação limpa baixando as dependências, o teste com microfone e a migração da instalação antiga ainda não foram validados.

## Requisitos

- Windows 11 x64.
- Windows PowerShell 5.1.
- Microfone e permissão para aplicativos da área de trabalho acessá-lo.
- Internet durante a primeira instalação para baixar Whisper.cpp, o modelo e FFmpeg.
- Aproximadamente 1 GB de espaço livre temporário para downloads e extração.

Depois da instalação, a transcrição roda localmente e pode funcionar sem internet.

## Instalação pelo PowerShell

Baixe o código da branch principal como ZIP pelo GitHub e extraia. Confira os arquivos antes de executar. Se o Windows bloquear os scripts por causa da política RemoteSigned, desbloqueie os scripts da cópia verificada:

    Get-ChildItem -Path . -Filter *.ps1 | Unblock-File

Na pasta extraída, execute:

    .\install.ps1

O instalador cria a instalação do usuário em %LOCALAPPDATA%\Voice-PT. Baixa versões fixadas de Whisper.cpp, do modelo Whisper Base multilíngue e do FFmpeg, confere os hashes SHA-256 e prepara o programa. Não requer privilégios administrativos, Git, Node.js ou WinGet.

Para iniciar automaticamente com o Windows:

    .\install.ps1 -StartWithWindows

A instalação nova usa Whisper Base, execução pela CLI, VAD desligado e prévia da transcrição. O início automático fica desativado por padrão.

## Uso e diagnóstico

Verifique os arquivos, a configuração e os microfones encontrados:

    & "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" doctor

Inicie ou encerre o listener:

    & "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" start
    & "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" stop

No modo automático, o programa usa o primeiro dispositivo enumerado pelo FFmpeg. Se o computador tiver mais de um microfone, confira a saída de doctor e selecione o dispositivo no config.json dentro da pasta data.

A inicialização confirma o registro de Alt+A e Alt+X. Se outro programa já usa uma dessas combinações, libere o atalho ou altere recordHotkey e cancelHotkey no arquivo de configuração.

## Migração da versão anterior

A opção .\install.ps1 -MigrateLegacy importa algumas preferências da instalação em .local/share/voice-opencode. Ela muda o perfil para Base/CLI/prévia. Faça cópia de segurança do config.json e da pasta antiga antes da migração. A migração ainda não foi validada numa instalação real, então use-a depois de testar a instalação limpa.

## Arquivos e privacidade

Configuração, logs e modelos ficam em %LOCALAPPDATA%\Voice-PT\data. O projeto não inclui configuração pessoal, áudio, transcrições, modelos ou executáveis no repositório.

A primeira instalação baixa software de terceiros. Depois dela, gravação e transcrição ocorrem localmente. Por padrão, o áudio de teste não é mantido. Os logs registram eventos técnicos, sem áudio ou texto transcrito.

## Dependências e licenças

As versões, origens e hashes dos downloads estão em dependencies.json. Whisper.cpp e o modelo vêm do projeto whisper.cpp. O FFmpeg 7.1.1 full build usa GPL-3.0-or-later. Leia THIRD-PARTY-NOTICES.md e as licenças upstream antes de redistribuir um pacote que contenha dependências.

## Testes

Execute os testes de parser, configuração, isolamento de parada e leitura de WAV com:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1

Esse teste não verifica downloads, qualidade de transcrição, microfone ou integração visual com o OpenCode Desktop.

## Licença

O código do Voice PT está sob a licença MIT. Modelos e dependências mantêm suas próprias licenças.
