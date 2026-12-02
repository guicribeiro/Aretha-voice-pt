# Avisos de componentes de terceiros

O instalador baixa dependências diretamente de seus distribuidores e confere o SHA-256 fixado em dependencies.json.

| Componente | Versão/revisão | Licença indicada pelo distribuidor | Origem |
| --- | --- | --- | --- |
| whisper.cpp | b5907 | MIT | https://github.com/ggml-org/whisper.cpp |
| Modelo Whisper Base | revisão 5359861c739e955e79d9a303bcbc70fb988958b1 | MIT | https://huggingface.co/ggerganov/whisper.cpp |
| FFmpeg Windows full build | 7.1.1 | GPL-3.0-or-later | https://www.gyan.dev/ffmpeg/builds/ |

O pacote do Aretha Voice Universal baixa essas dependências durante a instalação. Antes de redistribuir uma versão que inclua executáveis, verifique as licenças completas, avisos e obrigações da build específica do FFmpeg. O Aretha Voice Universal não altera nem substitui os termos dos componentes externos.
