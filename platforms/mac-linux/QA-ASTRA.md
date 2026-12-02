# QA local da Aretha Voice Universal em 1º de dezembro de 2026

**Parecer.** O protótipo pode seguir para testes em máquinas reais. O fluxo principal tinha um bloqueio na exportação da transcrição. A versão corrigida passou por 23 regressões em Node e três cenários do instalador em Bash. O próximo marco de aceitação é gravar e entregar uma frase em cada desktop de destino.

## Achados e correções

| Prioridade | Falha e consequência | Mudança aplicada e evidência |
| --- | --- | --- |
| Crítica | O processo saía com código zero, mas o aplicativo tentava ler um TXT inexistente. | Reproduzido com FFmpeg, Whisper e modelo base reais no Windows. A mesma chamada gerou o TXT ao adicionar `-otxt`. |
| Alta | O Whisper transcreveu um segundo de silêncio digital como “(MÚSICA DE FUNDO)”. Com colagem habilitada, texto inventado poderia chegar ao editor. | O aplicativo verifica WAV PCM mono de 16 kHz antes da inferência. O mesmo WAV real foi rejeitado. Também rejeita gravações abaixo de 0,7 s ou truncadas. Ruído ambiente ainda precisa ser avaliado. |
| Alta | A limpeza na abertura percorria o diretório temporário geral e apagava pastas com um prefixo comum. | As novas sessões usam uma pasta privada do aplicativo. A limpeza considera o formato específico dos nomes de sessão. O teste preservou uma pasta vizinha. A limpeza automática não procura gravações legadas fora dessa pasta. |
| Alta | A colagem estava ligada por padrão e a aplicação podia mudar de foco enquanto o Whisper trabalhava. | Revisão por padrão nas novas configurações. Colagem opcional somente ao iniciar por atalho, com identificação anterior do destino e nova leitura ao entregar. No X11 a unidade é a janela. No macOS é o processo, portanto duas janelas do mesmo app ainda podem ser confundidas. |
| Alta | Cancelar liberava o estado para outra gravação antes de terminar a limpeza anterior. | O cancelamento permanece em andamento até o encerramento e a limpeza, e chamadas repetidas compartilham a operação. Testados cancelamento durante captura e inferência, ausência de entrega e limpeza. |
| Alta | O instalador copiava somente o executável de um build que podia depender de bibliotecas na pasta temporária. | O CMake solicita bibliotecas estáticas do projeto e CPU, e o script chama a ajuda do CLI antes de instalar. A preparação no Bash foi exercitada com ferramentas de build substituídas. A compilação nativa e o carregamento do executável instalado continuam pendentes. |
| Média | Um JSON válido com valor `null` impedia a inicialização. Gravações concorrentes de preferências podiam se sobrepor. | O carregamento aceita somente um objeto e os salvamentos usam fila e substituição por arquivo temporário. Ambas as regressões passaram. |
| Média | O modelo vinha de uma revisão mutável. Downloads concorrentes compartilhavam um arquivo parcial. | URL com revisão fixa e SHA-256 compatíveis com o manifesto Windows. Cada tentativa prepara seu próprio arquivo. O instalador recusou conteúdo incorreto e reutilizou o modelo correto. |
| Média | Captura sem limite e sessão Wayland reconhecida por uma única variável de ambiente. | FFmpeg recebe limite de 180 s. O app também reconhece `XDG_SESSION_TYPE=wayland` e oferece revisão manual. A duração real, o atalho do portal e o foco visual ainda precisam de QA nativo. |

As duas páginas locais agora declaram uma política de conteúdo que limita scripts e estilos aos arquivos do app. Os comandos de empacotamento passam `--publish never`. Na colagem automática o texto ocupa a área de transferência, inclusive se o aplicativo de destino recusar a colagem. Fechar a revisão apaga os arquivos da sessão, mas não apaga texto que já foi copiado.

## O que foi executado

| Verificação | Resultado | Alcance |
| --- | --- | --- |
| `npm test` | 23 passaram, zero falhas e zero ignorados | Carrega o processo principal com Electron, sistema de janelas e processos de mídia simulados. Usa arquivos e operações de disco reais em uma pasta por teste. Inclui contratos de IPC e referências HTML, permissões, seleção de entradas, colagem aceita/recusada, revisão, cancelamento, falha do Whisper, persistência e áudio inválido. |
| FFmpeg + Whisper para Windows | Saída TXT reproduzida antes/depois, modelo conferido por SHA-256 | Um WAV sintético de silêncio, sem uso do microfone. A versão Windows disponível é evidência do contrato da CLI. |
| Instalador Bash no Git Bash | 3 cenários aprovados | Download inválido e limpeza, segunda execução com modelo real já verificado, sistema não suportado. Git, CMake, download e identificação de sistema foram simulados. |
| JavaScript e Bash | Verificação de sintaxe concluída | Arquivos do aplicativo e script de preparação. |
| Verificador de código da versão Windows | `Validate-Source.ps1` passou | Abrange os critérios existentes de análise, seleção de dispositivo e modelo, privacidade e controle do processo. |
| Instalação Windows a partir do zero | Bloqueada no download do componente b5907 | O sistema recusou a conexão por socket. Migração e desinstalação nesse ensaio não chegaram a executar. |
| Interface em Chromium | Tentativas com Brave encerradas por falha de GPU e por tempo excedido | O teste de DOM em navegador foi preparado. O vínculo dos controles com os scripts passou estaticamente. Aparência, foco por teclado e cliques reais permanecem sem evidência. |
| Frase sintética em português | A síntese de voz do Windows não conseguiu produzir a amostra | Acurácia para fala, pontuação, sotaques e latência permanecem sem medida. |
| Build Electron e plataformas nativas | Bloqueados | O registro npm retornou EACCES, não havia dependências no projeto nem uma distribuição WSL executável. Não foram produzidos DMG, ZIP, AppImage ou DEB. |

## Como repetir

Na pasta `platforms/mac-linux`, `npm test` roda com Node.js sem instalar Electron. Para os cenários do instalador, execute `bash tests/prepare-runtime.sh /caminho/ggml-base.bin`. O teste de navegador é opcional e usa um perfil descartável. Para validar permissões e atalhos do sistema, execute também o aplicativo instalado.

## Critérios para autorizar uma beta

| Ambiente | Ensaio em máquina real | Critério de aceite |
| --- | --- | --- |
| macOS Apple Silicon e Intel | Instalar, negar e conceder microfone, usar duas janelas de um editor, verificar revisão e Automação | Uma única sessão por atalho, janela de revisão recuperável e texto entregue ao destino escolhido. Verificar especificamente a troca entre janelas do mesmo app. |
| Linux X11 | Gravar em editor e terminal, mudar o foco, testar sem xdotool e com um atalho ocupado | Revisão acessível quando faltar integração. Confirmar que o campo realmente recebeu o texto, pois o retorno do comando de colagem só confirma o envio de teclas. |
| Wayland GNOME e KDE | Abrir a partir do lançador instalado, aceitar e recusar atalhos, minimizar e reabrir | Em ambas as decisões, conseguir parar e cancelar a gravação, revisar, copiar e iniciar a próxima sessão. |
| Áudio | Microfone integrado, USB, desconexão durante gravação, fala baixa, silêncio com ruído e limite de três minutos | Estado coerente após falha, sem gravação órfã. Registrar transcrição esperada/obtida e tempo entre parar e visualizar o texto. |
| Instalação e atualização | Instalação limpa, nova execução, interrupção, atualização, login, remoção e relançamento offline | Identificar requisitos de primeiro uso. Confirmar pacote DEB com metadados do mantenedor, biblioteca carregável, modelo íntegro, login reversível e nenhuma publicação. |
| Distribuição | Fixar dependências de npm em lockfile após resolver as versões e validar assinatura do Mac | Conseguir reproduzir os artefatos por sistema e arquitetura e documentar o resultado de cada conjunto. |

A QA foi realizada sobre o protótipo local, com a suíte Windows existente como comparação. A instalação pessoal e o plugin TUI não fizeram parte das alterações.
