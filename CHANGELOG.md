# Histórico de versões

## 2.2.0-beta.2 (Windows, pré-lançamento)

- Adiciona instalador PowerShell com verificação de integridade, staging, teste local do Whisper, rollback e migração opcional.
- Melhora a seleção do microfone, revisão da transcrição, cancelamento e proteção dos arquivos de configuração.
- Adiciona validação de fonte e cenários de integração Windows.
- Limites: migração de uma instalação pessoal, instalação Windows 11 limpa e teste com microfone físico ainda sem aceite manual.

## 0.1.0-alpha.1 (macOS/Linux, protótipo de código-fonte)

- Adiciona aplicativo Electron com captura FFmpeg e inferência Whisper local.
- Adiciona revisão por padrão, atalhos globais e fallback manual para Wayland.
- Corrige a emissão do arquivo de transcrição, a validação do áudio, o cancelamento e a limpeza de sessões.
- Limites: sem instaladores, assinatura ou testes em Mac/Linux reais. Não usar como release estável.
