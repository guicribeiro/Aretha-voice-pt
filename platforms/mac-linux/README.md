# Aretha Voice Universal — macOS e Linux (alpha)

Este diretório contém o protótipo multiplataforma de código-fonte **0.1.0-alpha.1**. Ele pode ser avaliado em máquinas macOS/Linux, mas ainda não é uma distribuição pronta para uso diário. Não há instaladores publicados; permissões e áudio precisam de QA em sistemas nativos.

## O que já foi implementado

- Aplicativo desktop Electron com isolamento entre a interface e os processos locais.
- Atalho global `Alt+A` para iniciar e parar a gravação e `Alt+X` para cancelar.
- Preferência de inicialização automática na sessão do usuário no macOS e Linux.
- Captura mono em 16 kHz pelo FFmpeg, usando AVFoundation no macOS e PulseAudio/compatibilidade Pulse no Linux.
- Transcrição local com `whisper.cpp` e o modelo multilíngue Whisper base.
- Colagem automática opcional no aplicativo ativo no macOS e no Linux X11; no Wayland ou quando a automação não estiver disponível, abre uma janela para revisar e copiar o texto.
- Seleção e gravação local da preferência de microfone.
- Remoção do áudio temporário após inserção, revisão/cópia, cancelamento e na próxima inicialização se o processo tiver sido encerrado à força.

No macOS, a colagem automática depende da autorização do sistema para enviar o atalho de colar. No Linux X11, depende de `xdotool`. Em ambos os casos, a preferência pode ser desativada na janela. No Wayland, o protótipo usa a revisão manual para evitar automação de teclado que o compositor pode bloquear.

## Requisitos

### macOS

Use Node.js 24 e npm no Mac ou Linux. No Mac, instale Xcode Command Line Tools e Homebrew; depois:

```sh
brew install ffmpeg cmake git
```

O macOS pedirá acesso ao microfone na primeira gravação e autorização de Automação para colar texto. A inicialização automática precisa de app empacotado, assinado e notarizado para funcionar de forma confiável.

### Linux

Em Debian/Ubuntu, instale as ferramentas de build e áudio:

```sh
sudo apt update
sudo apt install ffmpeg cmake build-essential git curl pulseaudio-utils xdotool
```

`pactl` é usado para listar as entradas de áudio. Em sessões PipeWire, precisa estar disponível o serviço de compatibilidade Pulse. `xdotool` permite colagem automática em X11; é ignorado em Wayland.

### Atalhos em Wayland

No Wayland, o Electron solicita os atalhos globais pelo portal do desktop; o ambiente pode pedir consentimento. O identificador `com.aretha.voicept` é definido para corresponder ao arquivo `.desktop` do aplicativo. Durante a gravação, o protótipo mantém a janela visível no Wayland para que ainda exista um botão de parada caso o portal não registre o atalho. A compatibilidade precisa ser verificada em GNOME e KDE reais antes de qualquer beta.

## Preparação e execução local

Use macOS ou Linux para estes comandos. O runtime compila o `whisper-cli` para a arquitetura da máquina e instala o modelo em uma pasta de dados do usuário; nenhum binário/modelo é gravado neste repositório.

```sh
npm install
npm run prepare:runtime
npm start
```

No macOS, o runtime fica em `~/Library/Application Support/Aretha Voice PT/runtime`; no Linux, fica em `${XDG_DATA_HOME:-~/.local/share}/aretha-voice-pt/runtime`. Os diretórios legados permanecem iguais durante esta prévia para preservar os dados locais existentes.

## Como usar

1. Abra o aplicativo e selecione o microfone.
2. Pressione `Alt+A` ou clique em **Iniciar ditado**. A revisão é o padrão. Ative a colagem nas preferências para iniciar o ditado por atalho e colar no destino. Quando o ditado começa pelo botão, o Aretha abre a revisão. A janela se oculta quando o sistema permite usar o atalho global; no Wayland, fica visível como controle de parada.
3. Pressione `Alt+A` de novo para parar e transcrever. `Alt+X` cancela e apaga a gravação temporária.
4. Se a colagem automática estiver ativada e permitida pelo sistema, o texto é inserido no aplicativo que estava ativo. Caso contrário, revise a transcrição, copie e cole no aplicativo desejado.

Os atalhos podem conflitar com atalhos do sistema ou de outros aplicativos. A próxima etapa deve permitir configurar as combinações.

## Empacotamento

Os instaladores devem ser gerados em runners nativos de cada sistema e arquitetura, com teste real de microfone, atalhos e instalação:

```sh
# macOS
npm run dist:mac

# Linux
npm run dist:linux
```

Os arquivos saem em `release/`. A configuração inclui o texto de privacidade do microfone no `Info.plist` do macOS e um nome estável de aplicativo no Linux.

## Próximas etapas antes de uma beta pública

1. Validar compilação e áudio em macOS Apple Silicon e Intel, Linux X11 e Linux Wayland (GNOME e KDE).
2. Validar colagem automática no macOS e X11 e manter o fallback para copiar/colar quando o sistema não permitir automação.
3. Criar configuração de atalhos e documentar a remoção da inicialização automática.
4. Criar build/instaladores assinados, revisar licenças e dependências, e executar testes de instalação/atualização/desinstalação.
5. Revisar privacidade, documentação e acessibilidade para a beta.

## Dependências e dados

- [Electron](https://www.electronjs.org/) para a interface e os atalhos globais.
- [FFmpeg](https://ffmpeg.org/) do sistema para captura de áudio.
- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) compilado localmente pelo script de preparação.
- Modelo `ggml-base.bin` distribuído pelo [repositório de modelos whisper.cpp](https://huggingface.co/ggerganov/whisper.cpp).

O fluxo de gravação e transcrição não envia áudio ou texto para um servidor. O instalador do runtime baixa o código-fonte do `whisper.cpp` e o modelo quando executado pela pessoa usuária.

## Validação

Execute `npm test` para repetir as regressões locais com Node.js. Os ensaios com binários reais, as limitações e a matriz de aceitação por sistema estão no [relatório de QA](QA-ASTRA.md).
