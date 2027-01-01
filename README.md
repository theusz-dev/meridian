<p align="center">
  <img src="docs/assets/icon-512.png" width="128" alt="Ícone do Meridian">
</p>

<h1 align="center">Meridian</h1>

<p align="center"><strong>Suas fotos e vídeos, no ponto mais alto.</strong><br>
Visualizador de fotos e vídeos nativo, rápido e minimalista para macOS.</p>

<p align="center">
  <a href="https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip"><strong>Baixar para Mac</strong></a> ·
  <a href="https://theusz-dev.github.io/meridian/">Site</a> ·
  <a href="https://github.com/theusz-dev/meridian/releases">Versões</a>
</p>

O Meridian abre suas fotos e vídeos na hora e sai do caminho. Navegue por pastas inteiras, compare imagens lado a lado em janelas independentes, amplie até o último pixel, gire sem perder qualidade e recorte numa cópia ou no próprio arquivo. GIFs e PNGs animados se movem, vídeos tocam com controles próprios e podem repetir sem parar, qualquer quadro pode virar uma foto, e PDFs se leem como num leitor dedicado, com busca, sumário, destaques, notas e formulários. Funciona no macOS 14 ou posterior, em Macs com Apple Silicon e Intel. Interface em português.

## Instalar

1. Baixe o [Meridian-macOS.zip](https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip) da versão mais recente.
2. Abra o ZIP e arraste o **Meridian** para a pasta **Aplicativos**.
3. Abra o Meridian. Na primeira vez, o macOS avisa que não consegue verificar o desenvolvedor, porque o app é gratuito e ainda não é autenticado pela Apple. Feche o aviso, abra **Ajustes do Sistema › Privacidade e Segurança**, role até o fim e clique em **Abrir Mesmo Assim**. Isso só é necessário uma vez.

Se preferir o Terminal, este comando faz o mesmo que o passo 3:

```bash
xattr -dr com.apple.quarantine /Applications/Meridian.app
```

## Usar como visualizador padrão

1. Instale o Meridian em **Aplicativos** e abra o app.
2. Na barra de menus do macOS, escolha **Meridian › Usar como visualizador padrão…**.
3. Marque o que deve abrir no Meridian: **Imagens**, **Vídeos** e **Documentos PDF**. Na primeira vez, imagens e vídeos já vêm marcados. Clique em **Definir**.
4. Confirme as solicitações do macOS, se aparecerem.

Para voltar a usar outro app em uma categoria, use **Obter Informações › Abrir com › Alterar Tudo…** no Finder, como descrito abaixo.

### Pelo Finder

Se estiver usando uma versão anterior do Meridian sem essa opção, defina o visualizador padrão pelo Finder.

1. Selecione uma imagem no Finder e pressione **⌘I** para abrir **Obter Informações**.
2. Em **Abrir com**, escolha **Meridian**. Se ele não aparecer na lista, escolha **Outra…** e selecione o Meridian na pasta **Aplicativos**.
3. Clique em **Alterar Tudo…** e confirme.

Pelo Finder, a mudança vale para o formato do arquivo selecionado. Repita com um arquivo de cada formato que quiser abrir no Meridian. [Instruções do Finder no Suporte da Apple](https://support.apple.com/pt-br/guide/mac-help/mh35597/mac).

## Atualizar

Depois de instalar a primeira versão em **Aplicativos**, você pode atualizar pelo próprio Meridian. O app consulta novas versões automaticamente, em intervalos de cerca de seis horas enquanto estiver aberto. Você também pode consultar agora em **Meridian › Buscar atualizações…**.

Quando o aviso aparecer, clique em **Instalar Atualização**. O Meridian baixa a nova versão, verifica a assinatura EdDSA e substitui o app instalado. Se a janela mostrar **Instalar e Reabrir**, clique para voltar ao Meridian na versão nova.

No aviso, você pode optar por **Baixar e instalar atualizações futuras automaticamente**. Para desativar a consulta periódica, desmarque **Meridian › Buscar atualizações automaticamente**. Se você estiver com uma versão anterior à introdução desse recurso, instale a versão atual uma vez pelo [ZIP oficial](https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip).

## Usar

Abra uma pasta para navegar pelas fotos, vídeos e PDFs em ordem natural de nome. Você pode filtrar a lista pelo nome do arquivo. Quando a pasta tem mais de um tipo, botões **Todos · Fotos · Vídeos · PDFs** aparecem acima da lista, e as setas ← e → passam só pelos arquivos do tipo escolhido. Nas miniaturas, vídeos mostram ▶ e a duração, e PDFs mostram o número de páginas.

A lista acompanha a pasta. Fotos que você adicionar, renomear ou apagar por outro app, como o Finder, aparecem ou saem dela em instantes, sem trocar o arquivo que está na tela. Num disco de rede, mudanças feitas por outro computador podem não ser percebidas; use **Arquivo › Atualizar pasta** (⌘R).

Arraste um arquivo para uma janela do Meridian para abri-lo ali. Ao arrastar vários arquivos de uma vez, selecionar vários com ⌘O ou abrir uma seleção pelo Finder, cada arquivo abre em uma janela com navegação, zoom, rotação e recorte próprios. Uma janela vazia pode receber o primeiro arquivo. Para comparar fotos da mesma pasta, clique com o botão direito em uma miniatura e escolha **Abrir em nova janela**.

Para manter vários arquivos na mesma janela, use abas: ⌘T abre uma aba vazia, e **Abrir em nova aba**, no clique com o botão direito numa miniatura ou em **Arquivo › Abrir arquivo atual em nova aba**, abre o arquivo numa aba ao lado. Cada aba tem a própria pasta, posição e barra lateral. Arraste uma aba para fora para separá-la, ou use **Janela › Combinar Todas as Janelas** para juntar as janelas abertas. Se o macOS estiver ajustado para preferir abas ao abrir documentos, os arquivos abertos pelo Finder também chegam em abas.

Abra o menu **Janela** e escolha **Colocar duas janelas lado a lado** para organizar a janela ativa e outra janela visível na mesma tela. Também é possível mover e redimensionar cada janela livremente.

Para ver várias fotos ao mesmo tempo na mesma janela, escolha **Arquivo › Novo layout…** (⌃⌘L). Marque as fotos da pasta na ordem em que devem aparecer, ou use **Adicionar…** para trazer fotos e pastas de outros lugares, escolha o monitor e se o layout abre em tela cheia, e clique em **Montar layout**. As fotos dividem a tela inteira, sem sobras, em **Grade**, **Colunas**, **Linhas** ou **Mosaico**, que corta a tela em quadros de tamanhos variados. O botão de embaralhar muda a ordem e gera outro mosaico, e o botão ao lado alterna entre preencher cada quadro e mostrar a foto inteira. Para montar um layout em cada monitor, abra um novo layout para cada um e use o botão de monitor da barra para levá-lo à tela certa.

Cada quadro tem o próprio zoom: amplie com a pinça, a roda do mouse ou ⌘ com rolagem, arraste para mover a foto e dê um clique duplo para alternar entre o zoom e o enquadramento inicial. Arraste o vão entre dois quadros para mudar o tamanho deles, e os vizinhos se ajustam; um clique duplo no vão deixa os dois iguais. Para mudar um quadro de lugar, arraste pela alça que aparece no canto dele: solte perto da borda de outro quadro para encaixá-lo daquele lado, ou no centro para trocar os dois de lugar. Clique com o botão direito num quadro para **Trocar imagem…** ou **Remover do layout**. Arrastar fotos do Finder para a janela as acrescenta ao layout. Mudar o arranjo, embaralhar ou escolher as fotos de novo monta o layout do zero.

## Atalhos

| Ação | Atalho |
| --- | --- |
| Nova janela | ⌘N |
| Nova aba | ⌘T |
| Aba seguinte ou anterior | ⌃Tab ou ⌃⇧Tab |
| Abrir um ou vários arquivos | ⌘O |
| Abrir pasta | ⇧⌘O |
| Abrir o arquivo atual em outra janela | ⇧⌘N |
| Colocar duas janelas lado a lado | ⌥⌘T |
| Novo layout com várias fotos na mesma janela | ⌃⌘L |
| Arquivo anterior ou seguinte | ← ou → |
| Filtrar arquivos | ⌘F, ou ⌥⌘F com um PDF aberto |
| Ajustar à janela ou exibir a 100% | ⌘0 ou ⌘1 |
| Ajustar a janela ao tamanho da foto | ⌥⌘0 ou clique duplo no nome da foto |
| Aumentar ou diminuir zoom | ⌘+ ou ⌘− |
| Girar à esquerda ou à direita | ⌘L ou ⇧⌘L |
| Recortar | ⌘K |
| Com o recorte aberto, substituir o original ou salvar uma cópia | ⌘S ou ⇧⌘S |
| Mover o arquivo atual para o Lixo | ⌘⌫ |
| Cancelar recorte, sair do modo leitura ou ajustar a imagem à janela | Esc |
| Mostrar ou ocultar a barra lateral, com a lista de arquivos | ⌥⌘S |
| Modo leitura: só o arquivo na tela | ⌥⌘R |
| Salvar cópia | ⇧⌘S |

### Vídeos

| Ação | Atalho |
| --- | --- |
| Reproduzir ou pausar | Espaço ou clique no vídeo |
| Voltar ou avançar 5 segundos | ⇧← ou ⇧→ |
| Ativar ou desativar o som | M |
| Repetir o vídeo ao terminar | R ou menu ⋯ da barra do vídeo › Repetir |
| Salvar o quadro que está na tela como imagem | ⇧⌘S |

Para salvar um quadro do vídeo, pare no ponto que quiser e clique no botão de câmera da barra do vídeo, clique no vídeo com o botão direito ou escolha **Arquivo › Salvar quadro como imagem…** (⇧⌘S). A imagem sai em PNG ou JPEG, na resolução do vídeo. Se ele estiver tocando, pausa enquanto você escolhe onde salvar e depois continua. O Meridian sugere a pasta do vídeo e um nome com o momento do quadro.

### PDFs

| Ação | Atalho |
| --- | --- |
| Buscar no documento | ⌘F |
| Resultado seguinte ou anterior | ⌘G ou ⇧⌘G, ou Return e ⇧Return no campo de busca |
| Fechar a busca | Esc |
| Rolar o documento | ↑ ou ↓ |
| Página anterior ou seguinte | Page Up ou Page Down; no modo leitura, também ← ou → |
| Ir para uma página | ⌥⌘G ou clique no número da página |
| Voltar ao ponto de onde saiu, ou refazer o salto | ⌘[ ou ⌘] |
| Mostrar as páginas ou o sumário na barra lateral | ⌥⌘2 ou ⌥⌘3 |
| Ajustar à janela, 100%, aumentar ou diminuir zoom | ⌘0, ⌘1, ⌘+ ou ⌘− |
| Ajustar à largura | ⌘2 |
| Girar a página à esquerda ou à direita, só na tela | ⌘L ou ⇧⌘L; com ⌥, todas as páginas |
| Destacar, sublinhar ou riscar o texto selecionado | ⌃⌘H, ⌃⌘U ou ⌃⌘S |
| Adicionar uma nota | ⌃⌘N |
| Desfazer ou refazer uma marcação ou nota | ⌘Z ou ⇧⌘Z |
| Salvar as marcações, as notas e os campos preenchidos no próprio arquivo | ⌘S |
| Salvar tudo numa cópia, sem alterar o original | ⌥⇧⌘S |
| Exportar a página como imagem | ⇧⌘S |
| Apresentar ou encerrar a apresentação | ⌥⌘P |
| Imprimir | ⌘P |

A busca ignora maiúsculas e acentos, destaca todas as ocorrências e começa pela página atual. Com a busca aberta, o mesmo texto é buscado em cada PDF que você abrir em seguida. O menu ⋯ da barra de páginas reúne **Buscar…**, os ajustes, a exibição, o tema, a marcação, **Ir para página…**, **Salvar**, **Salvar cópia do PDF…** e **Imprimir…**.

Em **Visualizar › Exibição do PDF**, ou no menu ⋯, escolha entre **Rolagem contínua**, **Página por vez** e **Duas páginas**. Em duas páginas, **Capa separada** deixa a capa sozinha e forma os pares como num livro aberto. O modo fica guardado com a posição de cada PDF. Em **Visualizar › Tema de leitura**, o tema **Sépia** deixa a página creme e o **Noturno** a deixa escura, com texto claro. O tema vale para todos os PDFs e muda só a tela: o arquivo e a impressão continuam como são.

Para ler uma página escaneada de lado, gire-a com ⌘L ou ⇧⌘L. Com ⌥ (⌥⌘L ou ⌥⇧⌘L), giram todas as páginas. As mesmas opções, e **Voltar à orientação original**, ficam em **⋯ › Girar**. O giro vale só para a tela, o arquivo não muda, e fica guardado com a posição de cada PDF.

Para usar uma página em outro lugar, escolha **Arquivo › Exportar página como imagem…** (⇧⌘S) ou **⋯ › Exportar página como imagem…**. A página atual sai em PNG ou JPEG, de 72 a 600 ppp, girada como na tela e com as cores originais, mesmo com um tema de leitura ativo. A imagem traz só o conteúdo da página, sem marcações, notas nem campos de formulário. O Meridian lembra o formato e a resolução da última exportação. PDFs que não permitem copiar o conteúdo não podem ser exportados.

Para marcar um trecho, selecione o texto e escolha **Editar › Destacar** (⌃⌘H), **Sublinhar** (⌃⌘U) ou **Riscar** (⌃⌘S), ou clique na seleção com o botão direito. Para marcar vários trechos seguidos, ligue o marcador, o botão de caneta na barra de páginas: cada texto que você selecionar ganha o destaque ao soltar o botão do mouse. Clique no marcador com o botão direito para escolher a cor (amarelo, verde, azul, rosa ou roxo) e o estilo. **Editar › Adicionar nota** (⌃⌘N), ou **Adicionar nota aqui** no clique com o botão direito, põe uma nota na página e abre um balão para escrever; um clique na nota abre o texto de novo. Clique com o botão direito numa marcação ou nota para trocar a cor ou apagá-la. ⌘Z desfaz e ⇧⌘Z refaz. Campos de formulário podem ser preenchidos direto na página. PDFs protegidos que não permitem comentários não aceitam marcações nem notas.

Marcações, notas e campos preenchidos ficam guardados enquanto o app estiver aberto, mesmo se você passar a outro arquivo e voltar, e um ponto ao lado do nome mostra que há alterações não salvas. **Arquivo › Salvar** (⌘S) grava tudo no próprio arquivo; se ele não puder ser alterado, o Meridian oferece salvar uma cópia. Para manter o original como está, escolha **Arquivo › Salvar cópia do PDF…** (⌥⇧⌘S), e a janela passa a mostrar a cópia. Nos dois casos, o PDF mantém a senha que tinha e sai sem o giro da tela. **Arquivo › Descartar alterações do PDF…** volta ao arquivo como está no disco. Ao encerrar o Meridian com alterações não salvas, ele pergunta antes. Enquanto houver alterações, o PDF não é recarregado quando o arquivo muda no disco.

Para mostrar um PDF como slides, escolha **Visualizar › Apresentar** (⌥⌘P) ou **⋯ › Apresentar**. A partir da página atual, cada página ocupa a tela inteira sobre fundo preto, sem a barra de menus e o Dock, e a tela não apaga. Avance com →, ↓, Espaço, Return, Page Down ou um clique, e volte com ←, ↑, ⇧Espaço, Page Up ou o botão direito; um gesto no trackpad troca uma página. Digite o número de uma página e pressione Return para ir até ela. B deixa a tela preta e W, branca; qualquer tecla volta ao slide. Ao mexer o mouse, uma barra discreta mostra a página e o botão **Sair**. Esc, ⌥⌘P ou ⌘W encerram a apresentação, e a leitura continua na página em que ela parou; ⌘[ volta ao ponto de antes. As páginas aparecem giradas como na tela e com as cores originais, mesmo com um tema de leitura ativo.

Com um PDF aberto, a barra lateral ganha as abas **Pasta · Páginas · Sumário**: as miniaturas e o sumário marcam onde você está, e um clique leva até a página ou a seção. O Sumário só aparece nos PDFs que têm um. Se a janela tiver espaço, a barra lateral fica ao lado do documento, sem cobri-lo, e continua aberta enquanto você lê.

Depois de seguir um link, uma seção do sumário, uma miniatura ou **Ir para página…**, o botão **Voltar** aparece na barra de páginas e leva de volta ao ponto de onde você saiu (⌘[); ⌘] refaz o salto. Rolar ou trocar de página com ‹ e › não conta como salto. Quando o arquivo muda no disco, por exemplo ao recompilar um documento LaTeX, o Meridian recarrega o PDF e continua no mesmo ponto.

O Meridian lembra a página e o zoom de cada PDF e volta a esse ponto quando o documento é aberto de novo. PDFs protegidos por senha pedem a senha na própria janela, e ela vale até o Meridian ser fechado; enquanto o campo estiver vazio, ← e → continuam trocando de arquivo.

Use a pinça do trackpad ou a roda do mouse para ampliar. Quando a imagem estiver ampliada, arraste para mover. No recorte, arraste os cantos para redimensionar ou arraste a área selecionada para movê-la.

A foto ocupa a janela inteira. Os controles flutuam sobre ela em vidro: o nome no topo, as ferramentas numa coluna à direita e as miniaturas da pasta numa tira na base, que acompanha a imagem atual. Quando o mouse fica parado, tudo some; basta mexer o mouse para os controles voltarem. Para ler ou assistir sem nada por cima, use o **Modo leitura** (⌥⌘R, **Visualizar › Modo leitura** ou o botão de óculos na coluna de ferramentas): o nome, as ferramentas, a tira de miniaturas, as barras de páginas e de vídeo e os botões da janela saem da tela e não voltam com o mouse. O modo continua ao passar de arquivo com ← e →. Num PDF, ← e → passam as páginas enquanto o modo estiver ativo; para ir a outro arquivo, saia do modo. A busca (⌘F), o campo de página (⌥⌘G) e a barra lateral (⌥⌘S, ⌥⌘2 ou ⌥⌘3) ainda abrem quando você pede. Esc ou ⌥⌘R saem do modo. A lista completa da pasta, com filtro por nome, abre com ⌥⌘S ou ⌘F (⌥⌘F quando um PDF está aberto). Pressione Esc para ajustar uma imagem ampliada à janela. O botão de informações reúne as dimensões, o formato e o tamanho do arquivo; em PDFs, também título, autor, tamanho do papel, datas e proteções.

O Meridian mantém a foto na tela enquanto prepara a próxima e carrega mais detalhes conforme a resolução da janela e o zoom. A transição respeita a opção Reduzir Movimento do macOS.

Girar uma foto com ⌘L ou ⇧⌘L, pelo botão na coluna de ferramentas ou durante o recorte, muda o próprio arquivo, sem recomprimir a imagem e sem perda de qualidade. A gravação acontece logo depois do último clique; para voltar atrás, gire para o outro lado. Vale para JPG, PNG, HEIC, TIFF e BMP. Nos outros formatos, em imagens animadas, em TIFF de várias páginas e em arquivos que você não pode alterar, o giro fica só na tela, e o Meridian avisa. Cancelar o recorte não desfaz o giro.

Para excluir o arquivo atual, pressione ⌘⌫, clique no botão de lixeira ou escolha **Arquivo › Mover para o Lixo**. O comando também aparece ao clicar com o botão direito numa miniatura. O Meridian pede confirmação, que você pode dispensar com **Não perguntar novamente**, e passa ao arquivo seguinte. O arquivo vai para o Lixo do macOS e pode ser recuperado de lá.

Ao recortar, **Salvar cópia** (⇧⌘S) cria um arquivo novo em PNG ou JPEG, na resolução da imagem de origem, e o original continua inteiro. **Substituir original** (⌘S) grava o recorte no próprio arquivo, no mesmo formato e com os metadados da foto, como data, câmera e local. O Meridian pede confirmação, porque o que ficou de fora não pode ser recuperado. Substituir funciona com JPG, PNG, HEIC, TIFF e BMP; nos outros formatos, salve uma cópia. Em imagens animadas, o recorte e a cópia usam o quadro principal. TIFF de múltiplas páginas aparece como imagem estática.

## Formatos

- **Fotos:** JPG, PNG, HEIC, WebP, AVIF, TIFF, BMP, PSD, RAW de câmeras (DNG, CR2, CR3, NEF, ARW, RAF, ORF, RW2 e outros que o macOS reconhece).
- **Imagens animadas:** GIF, PNG animado (APNG), WebP animado e HEICS se movem como no navegador, repetindo o número de vezes gravado no arquivo. Com **Reduzir Movimento** ativo no macOS, aparecem paradas.
- **Vídeos:** MP4, MOV, M4V e 3GP, nos codecs que o macOS reproduz (como H.264, HEVC e ProRes). WebM e MKV não são compatíveis.
- **PDF:** leitura em rolagem contínua, uma página por vez ou duas lado a lado, com zoom, ajuste à largura, busca, sumário, miniaturas das páginas, temas sépia e noturno, seleção de texto e impressão, inclusive de documentos protegidos por senha. Também destaca, sublinha e risca texto, aceita notas e preenchimento de formulários, e salva tudo no próprio PDF ou numa cópia. Em PDFs, o giro vale só para a tela, e Salvar cópia (⇧⌘S) exporta a página atual como imagem; o recorte fica disponível só para fotos.

## Compilar

Execute `./Scripts/build-app.sh` com as ferramentas de linha de comando do Xcode. O script cria o aplicativo universal e o ZIP em `dist/`, com assinatura ad hoc.

Depois de configurar a chave na seção abaixo, use estes comandos para incluir o atualizador na compilação local.

```bash
sparkle="$(./Scripts/fetch-sparkle.sh)"
publica="$("$sparkle/bin/generate_keys" --account io.github.theusz-dev.meridian -p)"
MERIDIAN_UPDATE_PUBLIC_KEY="$publica" ./Scripts/build-app.sh
```

## Configurar a assinatura de atualizações

O Sparkle guarda a chave privada no **Acesso às Chaves**. Para que o GitHub Actions publique automaticamente por tag, faça esta configuração uma vez no Mac, com o GitHub CLI autenticado e acesso de administração ao repositório. O workflow usa a variável `MERIDIAN_UPDATE_PUBLIC_KEY` para incluir a chave pública no app e o segredo `MERIDIAN_UPDATE_PRIVATE_KEY` para assinar o ZIP e o feed.

```bash
(
  set -eu
  umask 077
  sparkle="$(./Scripts/fetch-sparkle.sh)"
  repo="theusz-dev/meridian"
  conta="io.github.theusz-dev.meridian"

  "$sparkle/bin/generate_keys" --account "$conta"
  publica="$("$sparkle/bin/generate_keys" --account "$conta" -p)"
  gh variable set MERIDIAN_UPDATE_PUBLIC_KEY --repo "$repo" --body "$publica"

  chave_dir="$(mktemp -d "${TMPDIR:-/tmp}/meridian-sparkle.XXXXXXXX")"
  trap 'rm -f "$chave_dir/chave-privada"; rmdir "$chave_dir"' EXIT
  "$sparkle/bin/generate_keys" --account "$conta" -x "$chave_dir/chave-privada"
  gh secret set MERIDIAN_UPDATE_PRIVATE_KEY --repo "$repo" < "$chave_dir/chave-privada"
)
```

O comando envia a chave privada diretamente ao segredo do GitHub e apaga o arquivo temporário ao terminar. Preserve a chave no Acesso às Chaves para assinar versões futuras. [Guia de assinatura do Sparkle](https://sparkle-project.org/documentation/), [documentação do GitHub CLI para segredos](https://cli.github.com/manual/gh_secret_set).

## Publicar uma versão

O app consulta o repositório público `theusz-dev/meridian` no GitHub. Na primeira publicação, configure esse repositório como `origin` e envie a branch `main`. Para publicar a landing page, selecione **main** e **/docs** nas configurações do GitHub Pages. [Configurar o GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site).

Atualize `CFBundleShortVersionString` e incremente `CFBundleVersion` em `Resources/Info.plist`. Envie o commit com as mudanças antes de publicar.

### Assinar neste Mac

Use a chave do **Acesso às Chaves** para assinar localmente. O GitHub recebe o ZIP e o catálogo assinados.

```bash
sparkle="$(./Scripts/fetch-sparkle.sh)"
conta="io.github.theusz-dev.meridian"
publica="$("$sparkle/bin/generate_keys" --account "$conta" -p)"
versao="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
tag="v$versao"
MERIDIAN_UPDATE_PUBLIC_KEY="$publica" ./Scripts/build-app.sh
MERIDIAN_KEYCHAIN_ACCOUNT="$conta" ./Scripts/generate-appcast.sh "$tag" dist/Meridian-macOS.zip dist/appcast.xml
gh release create "$tag" dist/Meridian-macOS.zip dist/appcast.xml \
  --repo theusz-dev/meridian --target "$(git rev-parse HEAD)" --latest --generate-notes
```

### Publicar pelo GitHub Actions

1. Configure a variável e o segredo do workflow conforme a seção anterior.
2. Crie e envie uma tag com o mesmo número de versão:

   ```bash
   versao="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
   git tag "v$versao" && git push origin "v$versao"
   ```

3. O GitHub Actions compila o app, assina o ZIP e o feed com a chave do Sparkle e publica os dois na página de [Releases](https://github.com/theusz-dev/meridian/releases).

As instalações com o atualizador ativo consultam o [feed da última versão pública](https://github.com/theusz-dev/meridian/releases/latest/download/appcast.xml). [Guia de publicação do Sparkle](https://sparkle-project.org/documentation/publishing/).

## Licença

[MIT](LICENSE). A identidade visual está descrita em [BRAND.md](BRAND.md).

O pacote do app inclui a licença do [Sparkle](https://github.com/sparkle-project/Sparkle).
