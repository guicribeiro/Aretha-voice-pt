# Histórico de versões

## 2.3.0-beta.1 — Aretha Voice Universal (prévia)

- Renomeia a interface e os caminhos novos para Aretha Voice Universal, mantendo o repositório e o histórico Aretha-voice-pt.
- Mantém PT-BR como modo inicial e adiciona inglês via Alt+L; cada gravação conserva o idioma e o glossário escolhidos.
- Envia idioma e glossário às rotas locais do Whisper.cpp, tanto pelo servidor como pelo executável CLI.
- Versiona a configuração e migra preferências, glossário e atalhos reconhecidos.
- Detecta a instalação OpenCode antiga que inicia global-voice.ps1 diretamente, sem active.json, e tenta transferir o listener com verificações de executável, processo pai e recuperação.
- Separa dados, atalhos e mutex da nova instalação; preserva a pasta antiga e cria cópias reversíveis de configuração e atalho.
- A validação automatizada de código passou. Instalação limpa, migração real, microfone físico e benchmark de fala ainda estão pendentes; esta prévia não é um lançamento estável.

## Histórico anterior

A base veio de uma prévia Windows e de protótipos Electron para macOS/Linux e reconhecimento em inglês. Os relatórios permanecem em platforms/ como evidência das pendências por sistema.
