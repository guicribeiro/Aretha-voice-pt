# Aretha Voice PT

Aplicativo de ditado por voz local em português. O repositório mantém a instalação PowerShell para Windows e um protótipo desktop para macOS/Linux. A transcrição é feita localmente com Whisper.cpp; gravações e textos não são enviados a um servidor pelo fluxo do aplicativo.

## Estado por plataforma

| Plataforma | Versão/caminho | Estado |
| --- | --- | --- |
| Windows 11 x64 | `2.2.0-beta.2`, instalador PowerShell | Código e testes automatizados disponíveis. A migração de uma instalação pessoal, a instalação limpa no Windows 11 e o microfone físico ainda precisam de aceite manual. |
| macOS e Linux | `0.1.0-alpha.1`, `platforms/mac-linux/` | Protótipo de código-fonte. Não há instaladores prontos nem validação em máquinas nativas; use apenas para avaliação técnica. |

A versão para macOS/Linux é uma base experimental, não substitui ainda a instalação Windows. Wayland usa revisão manual para colagem; permissões, atalhos globais, áudio, empacotamento e login automático precisam de validação nativa. Veja o [relatório de QA macOS/Linux](platforms/mac-linux/QA-ASTRA.md).

## Windows: instalação

Requisitos: Windows 11 x64, Windows PowerShell 5.1, microfone habilitado para aplicativos desktop e internet na primeira instalação.

Na pasta do repositório, execute:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1
```

Para migrar preferências compatíveis da instalação antiga em `%USERPROFILE%\.local\share\voice-opencode`:

```powershell
.\install.ps1 -MigrateLegacy
```

A instalação usa `%LOCALAPPDATA%\Voice-PT`; o instalador preserva a pasta antiga e cria uma cópia de segurança das configurações antes da migração. O perfil padrão inicia com prévia para revisão. Para ativar inicialização com o Windows, use `-StartWithWindows`.

Atalhos: `Alt+A` inicia/encerra a gravação; `Alt+X` cancela. Para verificar a instalação:

```powershell
& "$env:LOCALAPPDATA\Voice-PT\voice-pt.ps1" doctor
```

Veja mais detalhes, rollback e desinstalação em [`docs/windows.md`](docs/windows.md).

## macOS e Linux: protótipo de desenvolvimento

O código e os pré-requisitos ficam em [`platforms/mac-linux/README.md`](platforms/mac-linux/README.md). Use Node.js 24 em um Mac ou Linux. O primeiro uso requer FFmpeg, CMake e compilador C/C++; o script prepara o Whisper.cpp e baixa o modelo multilíngue em uma pasta privada do usuário.

```sh
cd platforms/mac-linux
npm install
npm run prepare:runtime
npm start
```

O protótipo usa `Alt+A` para gravar/parar e `Alt+X` para cancelar. Por padrão, apresenta a transcrição para revisão. Colagem automática é opcional e depende das permissões do macOS ou do X11; no Wayland, use revisão e copiar/colar. Os atalhos ainda não são configuráveis.

Não há instaladores DMG, AppImage ou DEB publicados. As instruções de empacotamento são experimentais e precisam de build e testes em cada plataforma e arquitetura.

## Testes

Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1
```

macOS/Linux (Node.js):

```sh
cd platforms/mac-linux
npm test
bash -n scripts/prepare-runtime.sh
```

Os testes locais de código não substituem testes de fala e microfone em equipamento real. A matriz e os limites atuais de validação estão nos relatórios de QA por plataforma.

## Privacidade e dependências

A gravação e inferência são locais depois de instalar os componentes. A primeira instalação Windows e a preparação macOS/Linux baixam componentes de seus projetos upstream. Modelos, binários, configuração pessoal, áudio e transcrições não devem ser adicionados ao Git. Consulte [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md) e [`platforms/mac-linux/THIRD-PARTY-NOTICES.md`](platforms/mac-linux/THIRD-PARTY-NOTICES.md) antes de redistribuir binários.

## Mais informações

- [Histórico de versões](CHANGELOG.md)
- [Instalação e recuperação no Windows](docs/windows.md)
- [Relatório de QA macOS/Linux](platforms/mac-linux/QA-ASTRA.md)

## Licença

O código do projeto está sob MIT. Whisper.cpp, modelo Whisper e FFmpeg mantêm suas próprias licenças.
