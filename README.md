# Lume

Visualizador de imagens para macOS 14 ou posterior, com suporte a Apple Silicon e Intel. Interface em português.

## Abrir

Abra [Lume.app](dist/Lume.app) no Finder. O [ZIP](dist/Lume-macOS.zip) contém o mesmo aplicativo e pode ser extraído para mover o Lume para Aplicativos. A cópia local tem assinatura ad hoc.

Abra uma pasta para navegar pelas imagens em ordem natural de nome. Você pode filtrar a lista pelo nome do arquivo.

Arraste uma imagem para uma janela do Lume para abri-la ali. Ao arrastar várias imagens de uma vez, selecionar vários arquivos com ⌘O ou abrir uma seleção pelo Finder, cada arquivo abre em uma janela com navegação, zoom, rotação e recorte próprios. Uma janela vazia pode receber a primeira imagem. Para comparar fotos da mesma pasta, clique com o botão direito em uma miniatura e escolha **Abrir em nova janela**.

Abra o menu **Janela** e escolha **Colocar duas janelas lado a lado** para organizar a janela ativa e outra janela visível na mesma tela. Também é possível mover e redimensionar cada janela livremente. Em janelas estreitas, o navegador de pasta aparece sobre a imagem ao acionar o botão da barra lateral ou buscar com ⌘F.

## Atalhos

| Ação | Atalho |
| --- | --- |
| Nova janela | ⌘N |
| Abrir uma ou várias imagens | ⌘O |
| Abrir pasta | ⇧⌘O |
| Abrir a imagem atual em outra janela | ⇧⌘N |
| Colocar duas janelas lado a lado | ⌥⌘T |
| Imagem anterior ou seguinte | ← ou → |
| Filtrar imagens | ⌘F |
| Ajustar à janela ou exibir a 100% | ⌘0 ou ⌘1 |
| Aumentar ou diminuir zoom | ⌘+ ou ⌘− |
| Girar à esquerda ou à direita | ⌘L ou ⇧⌘L |
| Recortar | ⌘K |
| Cancelar recorte ou sair do modo só imagem | Esc |
| Salvar cópia | ⇧⌘S |

Use a pinça do trackpad ou a roda do mouse para ampliar. Quando a imagem estiver ampliada, arraste para mover. No recorte, arraste os cantos para redimensionar ou arraste a área selecionada para movê-la.

Quando o zoom preenche toda a janela, o Lume mostra só a imagem. Leve o cursor ao topo para acessar as ferramentas ou pressione Esc para ajustar a imagem e voltar à interface. O botão de informações reúne as dimensões, o formato e o tamanho do arquivo.

O Lume mantém a foto na tela enquanto prepara a próxima e carrega mais detalhes conforme a resolução da janela e o zoom. A transição respeita a opção Reduzir Movimento do macOS.

O recorte e o giro podem ser exportados em PNG ou JPEG, na resolução da imagem de origem. O Lume preserva o arquivo original. Formatos como GIF e TIFF de múltiplas páginas são exibidos como imagem estática.

## Compilar

Execute `./Scripts/build-app.sh` com as ferramentas de linha de comando do Xcode. O script cria o aplicativo universal e o ZIP em `dist/`.
