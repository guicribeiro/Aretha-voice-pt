# Aretha Voice Universal — execução da prévia beta.2

## Mudanças preparadas

- O Windows inicia em Auto e Alt+L percorre Auto, Português e English. Idioma e prompt ficam fixos por gravação.
- O Auto envia `-l auto` ao Whisper.cpp. O prompt informa que o áudio pode ser PT ou EN e usa o mesmo glossário nos três modos.
- O glossário padrão inclui `landing page`. Atualizações de configuração adicionam termos padrão novos e mantêm os termos pessoais.
- A coleta do prompt continua após um item que ultrapassa o limite, para considerar termos curtos seguintes.
- A alteração está preparada para o repositório existente `guicribeiro/Aretha-voice-pt`.

## Validação

- `tests/Validate-Source.ps1` passou no Windows PowerShell 5.1.
- `tests/Validate-Install.ps1` não terminou neste ambiente. O download do runtime Whisper falhou ao conectar ao servidor de distribuição.
- O workflow de instalação no GitHub ainda precisa executar na branch da mudança.

## Pendências de produto

- Faltam o conjunto anotado de 120 clipes, a gravação com microfone físico e as medições de qualidade e latência.
- A prévia beta.2 pode ser avaliada como Auto/PT/EN, mas não há ainda medição que prove a qualidade de fala mista PT-BR e inglês.
