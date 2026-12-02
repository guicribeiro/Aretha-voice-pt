# Histórico de versões

## 2.3.0-beta.2 — Ditado misto PT-BR e inglês (prévia)

- Inicia no modo Auto com português brasileiro e inglês. Alt+L percorre Auto, Português e English. Cada gravação mantém seu modo e glossário fixos.
- Usa o mesmo glossário local nos três modos e acrescenta “landing page” aos termos padrão.
- Atualizações mesclam termos padrão novos com o glossário pessoal e preservam escolha manual explícita.
- Faz o prompt continuar com termos curtos após uma entrada que excede o orçamento.
- Testes automatizados cobrem modos, contexto e migração. Benchmark humano de 120 gravações e validação física do microfone seguem pendentes.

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
