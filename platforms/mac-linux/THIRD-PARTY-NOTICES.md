# Avisos de componentes de terceiros

O protótipo não distribui executáveis FFmpeg, `whisper-cli` ou o modelo. O script de preparação baixa o código-fonte e o modelo diretamente das origens indicadas e compila o `whisper-cli` na máquina local.

| Componente | Versão/origem | Licença indicada pela origem | Observação |
| --- | --- | --- | --- |
| whisper.cpp | v1.9.6, https://github.com/ggml-org/whisper.cpp | MIT | Compilado localmente pelo script de preparação. |
| Modelo Whisper Base multilíngue | https://huggingface.co/ggerganov/whisper.cpp | MIT | SHA-256 oficial do modelo base verificado pelo script. |
| FFmpeg | Pacote do sistema instalado pela pessoa usuária | Depende da distribuição/build | Não incluído nos instaladores do protótipo. |
| Electron | Versão resolvida pelo npm a partir do package.json | MIT | Runtime da aplicação desktop. |
| electron-builder | Versão resolvida pelo npm a partir do package.json | MIT | Ferramenta de empacotamento, usada apenas no desenvolvimento. |

Antes de distribuir um instalador público, revisar os avisos e as obrigações de licença das builds efetivamente usadas em cada plataforma.
