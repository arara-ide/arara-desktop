# Arara Desktop

Adapter local de acessibilidade e entrada para macOS, Windows e Linux. Comunicação JSON Lines por stdio, sem servidor de rede, conta, modelos ou telemetria. O consumidor decide o escopo e as permissões; `focus_window` responde `focus` sem trazer a janela para frente quando outra janela modal do mesmo app está ativa, para não esconder um diálogo pendente; o adapter valida janela, referências e limites de duração. Áudio não é capturado.

`main` é estável; `development` é a linha diária. As releases da main entregam os binários nativos e checksums. Development produz somente artifacts.

## Desenvolvimento

Node 22/24 para as verificações; Xcode no macOS, .NET 10 no Windows e compilador C com headers X11/XTest, GIO e libei no Linux. X11 conserva entrada por XTest e captura da janela. Wayland usa AT-SPI para interfaces semânticas, o portal Screenshot para capturar todo o desktop e RemoteDesktop/libei para entrada. Não usa ScreenCast, não pede seleção de monitor e não captura áudio.

O helper Wayland executa em um escopo de aplicativo do systemd do usuário, com identidade `br.app.code.arara.Desktop`. Isso permite atribuir as permissões ao aplicativo correto. `setup` registra sua entrada gerenciada no menu e mostra uma janela própria para os diálogos nativos de captura e controle. A pessoa confirma as permissões; nenhuma confirmação é automatizada. A captura autorizada é reutilizada em segundo plano, sem seletor de tela. A sessão de controle dura enquanto o helper permanecer aberto; `stop` e EOF liberam entrada e encerram os pedidos. Uma recusa não inicia outra tentativa automática.

`status` não solicita permissões. `permissionPending: true` indica um diálogo pendente; consulte `status` após a resposta, sem reiniciar o helper. O laço de eventos continua ativo entre chamadas, inclusive durante a espera de autorização. Captura indisponível ou compositor incompatível continua sendo informado explicitamente.

`list_windows` inclui uma superfície `screen` por monitor, com origem e dimensões lógicas. A captura inteira é recortada para o alvo respeitando posição, escala e espaços entre telas; coordenadas negativas também são válidas. O ponteiro usa coordenadas absolutas do compositor por libei. A origem `(0, 0)` fornecida por alguns aplicativos AT-SPI não é usada para presumir a posição de uma janela Wayland. Um frame visual recente é necessário para ponteiro e valida geometria; quando a acessibilidade identifica a janela em foco, sua mudança interrompe a entrada. Aplicativos sem essa informação usam a superfície do desktop e exigem conferir o resultado pela próxima observação.

`launch_app` usa o desktop entry instalado, independentemente da permissão de entrada. O aplicativo tem descritores separados do protocolo, sem execução de shell.

O build macOS reutiliza o cursor original do Arara Browser, incluindo sua licença. Prepare um checkout público de `arara-ide/arara-browser` na mesma branch, ao lado deste repositório ou em `.work/arara-browser`; `ARARA_BROWSER_SOURCE` aceita outro caminho. Não há cópia editável do cursor neste repositório.

```sh
npm ci
npm run typecheck
npm run lint
npm test
npm run check:i18n
npm run build
npm run test:native
```

No macOS, o Arara Desktop recebe Acessibilidade. Gravação da Tela é liberada no app que o contém (Arara Code ou Arara Vibes), e o passo do Launcher indica qual ativar. Consumidores iniciam o helper com `--disclaim`: ele se reexecuta com `responsibility_spawnattrs_setdisclaim`, no mesmo PID e com os mesmos pipes, e o sistema deixa de atribuir as permissões ao app que o iniciou. `status.responsible` informa `self`, `host` ou `unknown`.

Aberto pelo Finder ou com `--permissions`, o app mostra uma janela flutuante com uma barra de progresso e apenas a etapa atual. Primeiro, mova o app para Aplicativos se necessário. Em seguida, use **Abrir Ajustes** para liberar Acessibilidade. Após liberar uma permissão, o assistente abre automaticamente os ajustes da próxima. Ao concluir, mostra a confirmação sem botões de abrir o editor ou aplicar alterações. Sem nenhum deles, abre `https://code.app.br`. Mova o bundle para Aplicativos antes de conceder; o Arara Code instala uma cópia em `Arara Code.app/Contents/Helpers/Arara Desktop.app`, que vale como instalada quando o Arara Code está em Aplicativos e continua aparecendo como "Arara Desktop" nas permissões graças ao `--disclaim`. Áudio e acesso para ignorar o seletor de janela privada não são necessários. Se uma atualização invalidar a autorização mesmo com a chave ativa, remova só a entrada antiga do Arara Desktop, clique em **Abrir Ajustes** de novo na janela e reabra o consumidor. Não apague o banco de permissões.

## Protocolo 1

Cada linha contém `version: 1` e `action`; a resposta possui `version: 1` e `result` ou `error` com código estável. `status`, `list_windows`, `focus_window`, `take_snapshot`, `read`, `act`, `take_screenshot`, `input`, `launch_app` e `stop` são genéricos. `src/protocol.ts` descreve limites e tipos. Capacidades concretas dependem do backend e da sessão gráfica.

Use acessibilidade primeiro. No macOS 14 ou mais novo a captura usa ScreenCaptureKit, já no tamanho final (até 1280 px de largura, sem cursor); no macOS 13 usa `CGWindowListCreateImage`. `take_screenshot {windowId}` devolve a imagem em JPEG no macOS e em PNG no Windows e no Linux. A resposta inclui `frameId`, dimensões da imagem e dimensões lógicas da janela. `input` exige esse frame recente e a mesma janela em foco. `x/y` são coordenadas lógicas relativas à janela, não pixels da imagem nem coordenadas globais. No macOS, `take_snapshot` informa também `application` (bundle ID do app dono da janela), para o consumidor reencontrar a janela ativa do mesmo app quando ela é substituída. No macOS a resposta também traz `imageScale` (pixels da imagem por unidade lógica) e `frameTtlMs` (tempo de validade do frame); depois desse prazo `input` responde `stale` e a janela deve ser capturada de novo. `relative_move` usa `dx/dy`; suporte ao movimento de câmera depende do aplicativo. `keys` e `click` mantêm o input por `durationMs`, no máximo cinco segundos, e liberam ao terminar, cancelar, perder foco ou encerrar o stdin. Não há `key_down`/`mouse_down` sem prazo.

`scroll` recebe `dx/dy` inteiros, cada um entre -2000 e 2000, com ao menos um diferente de zero. Consome o frame observado, conserva a validação de foco e pode ser interrompido por `stop`. macOS e Windows interpolam a rolagem; X11 envia passos de roda. No macOS, movimento e clique usam o cursor original do Browser em uma camada local que não recebe foco nem cliques; ele desaparece com fade após dez segundos ocioso ou `stop`. Digitação é dividida em até cinquenta grupos curtos para manter retorno visual sem demora proporcional ao tamanho do texto. Com `pace: "fast"` em `act` ou `input`, o cursor percorre o trajeto em até 80 ms e a animação do clique continua sem bloquear a ação; consumidores usam isso em sequências já aprovadas para reduzir a espera entre passos.

No macOS, `status.sessionLocked: true` anuncia `input: false`; foco e entrada retornam `session_locked`. Isso exige desbloqueio normal da sessão, sem repetir configuração de permissões. Janelas sem árvore AX podem ser descobertas pela lista do compositor e trabalhadas por captura quando o sistema permitir. `node scripts/test-fixture.mjs --canvas` cobre esse caminho; a fixture exige permissões e sessão desbloqueada antes de abrir seu aplicativo isolado. O overlay visual ainda é exclusivo do macOS; Windows/Linux precisam de validação nativa de suas alterações nesta entrega.

`batch {windowId, steps}` (macOS, Windows e Linux) executa até 20 passos `act`, `input` e `wait` (`durationMs` até 2000) em sequência, com as mesmas validações de cada ação. Para no primeiro erro e devolve `completed`, `results`, `failedStep` e `error`. Os passos compartilham o frame e os elementos observados antes do lote; depois dele, observe de novo.

No macOS, enquanto `act`, `input` ou `batch` controlam o computador, um aviso escuro com cantos arredondados (vidro a partir do macOS 26 com build do Xcode 26 ou posterior, desfoque nos demais casos) aparece no canto inferior esquerdo da tela do ponteiro, acima das janelas e sem receber cliques. Ele surge com fade-in e sai com fade-out em `stop` ou no fim do stdin. O texto vem de `control.notice` nos catálogos.

Nenhum adapter pode garantir que um jogo aceite input sintético; confirme o efeito pela próxima observação. Sistemas sem ambiente gráfico ou sem consentimento retornam capacidade ausente. Testes sem acesso real não comprovam controle nativo.

## Marca

A arara com gradiente verde em `assets/arara.svg` usa a geometria pública de `arara-code/branding/icons/arara.svg`. Os arquivos PNG, ICNS e ICO são derivados versionados. `PLAYWRIGHT_PATH=<caminho de desenvolvimento do Playwright> npm run build:icons` os regenera; o renderizador é ferramenta de desenvolvimento, sem dependência de runtime do adapter. O bundle macOS, o executável Windows e o pacote Linux incluem seus ícones.

## MCP local no Codex

Com Node.js disponível, registre o servidor pelo caminho absoluto do checkout e
do helper nativo:

```sh
codex mcp add arara-desktop -- "$(command -v node)" \
  "/caminho/arara-desktop/scripts/mcp.mjs" \
  "/caminho/para/o/helper/arara-desktop"
codex mcp get arara-desktop
```

No macOS, use o executável em `Arara Desktop.app/Contents/MacOS/arara-desktop`.
Se a IDE inclui o helper, a pasta do bundle fica em `Contents/Helpers` da IDE.
No Windows, use o executável `arara-desktop.exe`.

Abra uma nova sessão do Codex depois do registro. A ferramenta `move_cursor`
recebe `application` (nome exato reportado pelo adapter), `x` e `y` (coordenadas
lógicas inteiras a partir do canto superior esquerdo da janela em foco).
O helper precisa ter entrada e captura disponíveis no sistema. Confirme que a
janela desejada tem foco antes de solicitar o movimento. No Wayland, o uso
depende das capacidades já disponíveis no processo do helper. O MCP não inicia
a configuração do portal.

Para verificar o MCP com um helper nativo sem mover o cursor:

```sh
ARARA_MCP_TEST_HELPER="/caminho/para/o/helper/arara-desktop" npx vitest run scripts/mcp.test.mjs
```
