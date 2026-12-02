# Windows: instalar e recuperar a Aretha Voice Universal

## Instalação

Abra o PowerShell na pasta do projeto e execute:

    Set-ExecutionPolicy -Scope Process Bypass
    .\install.ps1

O instalador fixa as dependências em dependencies.json, valida seus hashes, monta a versão em uma pasta temporária, executa uma validação local do Whisper e só então atualiza o caminho ativo. O diretório padrão é %LOCALAPPDATA%\Aretha Voice Universal. A configuração inicial usa revisão manual e não ativa a inicialização automática pelo Windows.

## Migrar do perfil anterior

    .\install.ps1 -MigrateLegacy

A origem padrão permanece em %USERPROFILE%\.local\share\voice-opencode. O instalador reconhece tanto a instalação antiga que inicia global-voice.ps1 diretamente e não possui active.json, quanto a estrutura mais recente que já usa active.json. Também reconhece a instalação anterior em %LOCALAPPDATA%\Voice-PT.

A migração importa idioma, atalho de troca, microfone, glossário e demais preferências reconhecidas. Regionalizações como pt-BR, pt_BR e en-US são convertidas aos modos suportados. A configuração de destino recebe uma cópia de segurança antes de ser atualizada. O glossário antigo é combinado aos termos técnicos padrão sem remover os termos pessoais válidos.

O instalador só tenta parar a sessão antiga quando identifica um único listener no caminho esperado e confirma o caminho e o processo pai do servidor Whisper. Se detectar outro processo ou mais de um listener, cancela a troca para não encerrar um aplicativo alheio. A pasta de origem não é apagada e continua disponível para retorno.

## Atalhos e idioma

- Alt+A inicia e encerra a gravação.
- Alt+X cancela a operação atual.
- Alt+L percorre Auto, português brasileiro e inglês.

Durante uma gravação, modo e glossário ficam fixos para essa sessão. A próxima gravação usa a escolha mais recente. Auto começa como padrão para avaliação. Se preferir iniciar no modo manual salvo, defina `startInAuto` como `false` em `%LOCALAPPDATA%\Aretha Voice Universal\data\config.json`. Atualizações acrescentam termos padrão ao glossário e preservam suas entradas pessoais. A prévia beta ainda não completou o benchmark de 120 gravações nem a validação com microfone físico.

## Diagnóstico, rollback e remoção

    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" doctor
    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" start
    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" stop
    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" rollback
    & "$env:LOCALAPPDATA\Aretha Voice Universal\aretha-voice-universal.ps1" uninstall

O rollback usa a versão válida anterior registrada na pasta da aplicação. A remoção encerra somente o listener da Aretha Voice Universal, remove os binários e preserva configurações e modelos.

## QA

A validação de código roda com PowerShell:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Source.ps1

A aceitação de uma versão distribuível exige instalação limpa, migração em ambiente de teste, rollback, uso offline e fala PT-BR, EN e mista com microfone real. Os testes automatizados não substituem o aceite em uma sessão física do Windows 11.
