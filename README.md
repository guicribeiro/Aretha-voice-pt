# Voice PT

Ditado local em português brasileiro para OpenCode Desktop no Windows.

Alt+A inicia e termina a gravação. Alt+X cancela. O texto abre numa prévia para revisão e cópia. O Voice PT nunca envia a mensagem.

## Situação

Beta em preparação. A prévia é o comportamento padrão. A inserção direta depende de validação do compositor e da versão do OpenCode Desktop.

Alvo inicial: Windows 11 x64 e Windows PowerShell 5.1. A transcrição ocorre localmente depois que modelo e binários forem instalados. O instalador e os binários da beta ainda estão sendo preparados.

## Configuração

Copie config.example.json para config.json. Selecione o microfone ou use auto. A configuração de exemplo usa prévia, gravação de arquivos desativada e o modelo base.

Configurações, logs, gravações de teste, modelos e dependências pessoais não fazem parte do repositório.

## Desenvolvimento

Instale localmente Whisper.cpp, o modelo indicado e FFmpeg. Inicie o listener executando start-voice.ps1 no Windows PowerShell. A instalação do atalho de inicialização automática ainda está sendo preparada.

Os parâmetros de diagnóstico incluem Status, ListDevices e Stop. O Stop solicita o encerramento do listener Voice PT e não encerra servidores Whisper de outros programas.

## Privacidade

Após a instalação, a captura e a transcrição ocorrem no computador. A configuração padrão mostra a transcrição para revisão e só altera a área de transferência quando você seleciona Copiar.

## Testes

Os testes automatizados validam a análise dos scripts, o arquivo de configuração, a parada isolada do listener, a redação dos logs e a duração WAV com blocos RIFF adicionais. O desempenho e a precisão dos modelos ainda precisam de avaliação com fala em português brasileiro e o compositor real do OpenCode.

## Dependências

O projeto pode usar Whisper.cpp, modelos Whisper, Silero VAD e FFmpeg. Licenças dos componentes são independentes. Consulte os avisos da versão exata antes de redistribuir binários. A build FFmpeg de referência é GPL e não está incluída neste repositório.

## Licença

O código do Voice PT é publicado sob MIT. Veja o arquivo LICENSE.
