# Aretha Voice Universal

Ditado local para desktop com suporte explícito a português brasileiro e inglês. A fala é reconhecida no computador com Whisper.cpp. O produto agora se chama **Aretha Voice Universal**; o histórico e os releases continuam no repositório existente **Aretha-voice-pt**.

## Estado por plataforma

| Plataforma | Versão | Estado |
| --- | --- | --- |
| Windows 11 x64 | 2.3.0-beta.2 | Prévia com Auto PT/EN como modo inicial, glossário compartilhado e troca manual PT/EN por Alt+L. A validação automatizada precisa passar; benchmark de 120 gravações e microfone físico estão pendentes. |
| macOS e Linux | 0.1.0-alpha.1 | Protótipo Electron para avaliação. Não há instaladores publicados nem compatibilidade confirmada em máquinas nativas. |

O modo inicial detecta automaticamente português ou inglês. O resultado de fala que mistura os idiomas precisa ser conferido, pois a identificação inicial do idioma não garante acerto de cada termo estrangeiro. Pressione Alt+L para alternar Auto, Português e English. O modo escolhido e o glossário compartilhado ficam fixos durante cada gravação. Você pode definir `startInAuto` como `false` em `config.json` para iniciar no idioma manual salvo.

## Windows

Requisitos: Windows 11 x64, Windows PowerShell 5.1, microfone habilitado para aplicativos desktop e internet na primeira instalação.

Na pasta do projeto, execute:

    Set-ExecutionPolicy -Scope Process Bypass
    .\install.ps1

O diretório padrão é %LOCALAPPDATA%\Aretha Voice Universal. O primeiro uso mostra a transcrição para revisão antes de copiá-la.

### Migrar a instalação anterior

Para migrar preferências e o atalho da instalação antiga, execute:

    .\install.ps1 -MigrateLegacy

O instalador reconhece a instalação OpenCode em %USERPROFILE%\.local\share\voice-opencode, inclusive a estrutura antiga que inicia global-voice.ps1 diretamente e não possui active.json. Também reconhece a instalação anterior em %LOCALAPPDATA%\Voice-PT. A migração salva uma cópia das configurações e do atalho antigo, mantém a origem intacta e só tenta parar o listener quando confirma um único processo, o caminho esperado e o vínculo entre o servidor Whisper e esse listener. Em caso de falha, tenta reativar a versão anterior.

Para conferir a instalação:

    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" doctor

### Atalhos e configurações

| Atalho | Ação |
| --- | --- |
| Alt+A | Inicia ou encerra a gravação |
| Alt+X | Cancela a gravação ou transcrição |
| Alt+L | Alterna entre Auto, português brasileiro e inglês |

As preferências e o glossário ficam em %LOCALAPPDATA%\Aretha Voice Universal\data\config.json. O instalador adiciona os termos padrão novos e preserva seus termos pessoais. O glossário orienta o Whisper, mas não garante uma expressão em toda pronúncia. Para reverter uma atualização:

    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" rollback

Mais detalhes estão em [docs/windows.md](docs/windows.md).

## macOS e Linux

O protótipo de desenvolvimento fica em [platforms/mac-linux](platforms/mac-linux/). Ele precisa de Node.js 24, FFmpeg, CMake e compilador C/C++ para preparar o Whisper.cpp e o modelo local.

    cd platforms/mac-linux
    npm install
    npm run prepare:runtime
    npm start

Esses passos são para desenvolvimento. Atalhos, permissões de microfone, colagem e empacotamento ainda precisam de ensaios no macOS, GNOME, KDE e Wayland.

## Validação

Windows PowerShell 5.1:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1

Protótipo macOS/Linux:

    cd platforms/mac-linux
    npm test
    bash -n scripts/prepare-runtime.sh

Esses testes automatizados não substituem instalação limpa, migração completa e avaliação com microfone físico. O status conhecido está descrito na tabela de plataformas e nos relatórios de QA.

## Privacidade e dependências

Depois da instalação, o áudio e a transcrição são processados localmente. A instalação inicial baixa componentes fixados por versão e hash em dependencies.json. Configurações pessoais, gravações, transcrições, modelos e binários não devem ser adicionados ao Git. Consulte [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) e [o aviso do protótipo](platforms/mac-linux/THIRD-PARTY-NOTICES.md) antes de redistribuir componentes.

## Documentação

- [Histórico de versões](CHANGELOG.md)
- [Instalação e recuperação no Windows](docs/windows.md)
- [QA do protótipo macOS/Linux](platforms/mac-linux/QA-ASTRA.md)

O código do projeto está sob MIT. Whisper.cpp, FFmpeg e os modelos mantêm suas próprias licenças.
