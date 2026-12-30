# Patchdeck

Aplicación de escritorio nativa para **Linux, Windows y macOS** (Flutter/Dart) para **analizar git patches** estilo code review de GitHub:
pegas uno o varios patches, seleccionas líneas, las comentas con etiquetas y llevas tus notas en Markdown.

![Panel de reviews y workspace](docs/screenshots/workspace.png)

## Funcionalidades

- **Panel lateral de reviews** (como la lista de conversaciones de un chat): siempre disponible, con búsqueda,
  crear / renombrar / eliminar. Se colapsa al abrir una review y se vuelve a mostrar con el botón de panel de
  la barra superior. El menú ≡ tiene *Nueva review* y *Configuración*.
- **Barra de título propia, fina** (sin la barra nativa gruesa): arrastrar para mover, doble clic para maximizar,
  botones discretos de minimizar / maximizar / cerrar.
- **Workspace** por review:
  - Columna izquierda (colapsable, redimensionable y animada) con cuatro pestañas:
    - **Contexto**: Markdown libre, p. ej. la descripción del PR.
    - **Comentarios**: los comentarios de los patches visibles, agrupados por patch y ordenados por posición.
      Clic en uno → el diff salta a esas líneas y lo abre en edición. Cada comentario tiene *copiar*, y cada
      patch un *Copiar todos*.
    - **Diff** (`Ctrl+G`): árbol de carpetas y archivos de los patches visibles (carpetas de un solo hijo
      compactadas), con estado, `+/−`, comentarios y *visto*. Clic en un archivo → el diff salta a él.
    - **Archivos** (`Ctrl+E`): una carpeta del sistema de archivos (p. ej. el repositorio del patch) como árbol. Empieza
      vacía: *Abrir carpeta…* la elige a mano, o la abre un agente con la herramienta `set_folder` del servidor
      MCP (la pestaña se muestra sola). Se guarda con la review. Los botones de la cabecera actualizan, cambian o
      cierran la carpeta. Clic en un archivo → se abre en una **pestaña** del workspace, en lugar del diff, con
      números de línea y resaltado de sintaxis. Se pueden tener varios archivos abiertos a la vez; cada uno conserva
      su scroll. Con un archivo abierto, `Ctrl+F` busca en él, `Ctrl+P` abre otro archivo de la carpeta (escribe para
      filtrar, flechas y `Enter`) y `Esc` cierra la búsqueda y después la pestaña actual (también su cruz o el clic
      central). Al cerrar la última, o con *Cerrar todos los archivos*, se vuelve a lo que se veía antes de abrirlos.
  - Columna derecha **Notas** (colapsable y redimensionable): anotaciones libres en Markdown con vista previa.
  - **Varios patches por review**, cada uno en su pestaña, nombrados `A`, `B`, `C`, … `Z`, `AA`… (renombrables).
  - **Varios patches lado a lado**: `Ctrl+clic` en una pestaña (o menú ▾ → *Ver lado a lado*). Con dos patches
    cada uno ocupa la mitad; con tres o más se desbordan horizontalmente y se navega con `Shift+rueda`.
  - **Scroll horizontal** del código (Shift+rueda, rueda/trackpad horizontal o la barra inferior). En vista
    dividida ambos lados se mueven juntos; los encabezados de archivo y hunk quedan fijos. Al llegar al borde,
    Shift+rueda pasa al siguiente patch (sobre la barra superior de un patch, siempre mueve entre patches).
  - Vista **unificada** o **dividida** (split).
  - **Búsqueda** con `Ctrl+F` en el código de los patches visibles: resalta todas las coincidencias, `Enter` /
    `Shift+Enter` (o `F3` / `Shift+F3`) van a la siguiente / anterior, `Aa` distingue mayúsculas, `Esc` cierra.
  - **Seleccionar y copiar código**: arrastrar sobre el código selecciona texto (también entre líneas; en la
    vista dividida, de un solo lado), doble clic selecciona una palabra y triple clic la línea. `Ctrl+C` o clic
    derecho → *Copiar*. Con una selección de una línea, `Ctrl+F` la usa como búsqueda y salta a esa coincidencia.
    `Ctrl+A` selecciona todo el código del archivo enfocado (el último en que se hizo clic).
  - **Atajos de paneles**: `Ctrl+L` abre/cierra el panel izquierdo, `Ctrl+R` el derecho (notas), `Ctrl+D` los diagramas, `Ctrl+E` abre
    el izquierdo directamente en *Archivos* y `Ctrl+G` en *Diff* (otra vez lo cierran; en macOS, con la búsqueda
    abierta, `⌘G` sigue yendo a la siguiente coincidencia). Funcionan aunque el foco esté en un editor.
  - **Copiar ruta**: el icono junto al nombre de cada archivo copia su ruta relativa.
  - **Encabezados de archivo fijos (sticky)**: al hacer scroll el encabezado del archivo actual queda arriba; el
    siguiente lo empuja.
  - **Marcar archivos como vistos**: checkbox *Visto* en cada encabezado (como en GitHub). Al marcarlo el archivo se
    colapsa; se guarda con la review y la barra del patch muestra el progreso (`3/5 vistos`).
  - **Resaltado de sintaxis** para JavaScript / TypeScript / CSS (SCSS/LESS básico).
  - Soporta `git diff`, `git show`, `git format-patch` (muestra el mensaje del commit) y `diff -u`; renombres,
    archivos nuevos/eliminados y binarios.
- **Selección de líneas estilo GitHub**:
  - clic en el `+` de una línea;
  - arrastrar el `+` para seleccionar un rango (con auto-scroll en los bordes);
  - `Ctrl+clic` / `Ctrl+arrastrar` para agregar (o quitar) líneas sueltas, **incluso de otros archivos y otros patches**;
  - `Shift+clic` extiende desde la última línea marcada;
  - el botón de comentario del encabezado de un archivo selecciona el **archivo completo** (con `Ctrl+clic` se
    suma a la selección, así un comentario puede combinar archivos completos y líneas sueltas).
- **Comentarios**: al seleccionar aparece el editor; primero el input de **etiquetas** (escribe para filtrar,
  `Enter` agrega, `Backspace` quita), luego el texto. `Ctrl+Enter` guarda, `Esc` cancela. Un comentario aplica a
  todas las líneas seleccionadas de todos los archivos. Clic en un comentario para editarlo.
- **Referencias de un comentario**: `Ctrl+clic` en un comentario (en el diff o en la pestaña Comentarios) abre,
  sobre la zona central, un panel tipo "buscar referencias" con sólo las líneas a las que apunta, agrupadas por
  patch y archivo (`⋯` entre tramos no contiguos). La cruz o `Esc` lo cierran y el diff queda exactamente donde
  estaba; doble clic en una línea (o en el encabezado de un archivo) salta a ella en el diff y la resalta.
- **Diagramas** (`Ctrl+D` o el botón de diagramas de la barra superior): para ver cómo está estructurado el código
  (servicios, módulos, archivos, funciones y sus dependencias) o cómo funciona un flujo. Dos tipos, escritos en
  sintaxis [Mermaid](https://mermaid.js.org) y dibujados por la app (sin navegador ni conexión):
  - **Diagrama de flujo** (`flowchart TD|LR|BT|RL` / `graph …`): nodos con forma (rectángulo, redondeado, estadio,
    subrutina, base de datos, círculo, rombo, hexágono, paralelogramo, trapecio, bandera), flechas `-->`, `---`,
    `-.->`, `==>`, `--x`, `--o`, `<-->` con etiquetas, cadenas `A --> B --> C`, `A & B --> C`, `subgraph … end`
    anidados y colores con `classDef` / `class` / `style`.
  - **Diagrama de secuencia** (`sequenceDiagram`): `participant` / `actor` con alias, mensajes `->>`, `-->>`, `->`,
    `-x`, `-)`…, activaciones (`+` / `-`, `activate`), notas (`left of`, `right of`, `over A,B`), bloques `loop`,
    `alt` / `else`, `opt`, `par` / `and`, `critical`, `break`, `rect` y `autonumber`.

  La vista se abre **sobre el diff** (que queda intacto debajo) y deja al lado la columna de **contexto /
  comentarios / archivos** y las **notas**, editables, para anotar mientras se miran los diagramas. Ir a una línea
  o a un archivo desde la columna izquierda la cierra y muestra el diff. Es sólo gráfica: cada diagrama es una pestaña; arrastrar
  mueve, la rueda hace zoom y *Ajustar* lo encuadra. El código Mermaid se edita en un panel *Código* (oculto por
  defecto) con vista previa al instante; lo que no entiende se lista bajo el dibujo, que muestra el resto. Menú ⋯:
  renombrar, duplicar, copiar el código o eliminar. `Esc` cierra. Se guardan con la review y "Copiar review" los
  incluye como bloques ```` ```mermaid ````. Claude puede crearlos con el servidor MCP.
- **Volver a donde estabas**: el archivo, las referencias, los diagramas y *Finalizar review* se abren sobre lo
  que se esté viendo; al cerrarlos (cruz, `Esc` o *Volver al workspace*) se vuelve a la vista anterior, no siempre
  al diff (p. ej. archivo → diagramas → `Esc` vuelve al archivo). Ir a una línea del diff cierra todas. Cada vista
  (cada patch, cada archivo, las referencias de cada comentario, *Finalizar review*) recupera el scroll en que se
  dejó mientras la review siga abierta.
- **Ocultar comentarios**: se pueden ocultar y volver a mostrar todos los de la review (barra superior), los de un
  archivo (contador en su encabezado) o uno solo (botón en la tarjeta). Oculto queda como una pastilla con sus
  etiquetas; clic en ella lo abre, y también se abre al ir a él desde el panel lateral. No se guarda con la review.
- **Copiar**: cada comentario se copia según una **plantilla configurable** (Configuración → Copiar comentarios),
  por defecto `{{fileName + lines}}:  {{commentText}}` → `greet.ts L2-L3 · app.css L11:  texto`. Variables:
  `{{fileName + lines}}`, `{{filePath + lines}}`, `{{fileName}}`, `{{filePath}}`, `{{lines}}`, `{{commentText}}`,
  `{{commentTags}}`, `{{patchName}}`, con texto fijo libre entre ellas. "Copiar todos" los une con una línea en
  blanco. Los comentarios **denegados** nunca se copian.
- **Denegar**: marca un comentario como descartado sin borrarlo; se muestra apagado y tachado en todos lados.
- **Finalizar review**: resumen con estadísticas, filtro por etiqueta, todos los comentarios por patch con
  todas las líneas de código a las que apuntan, y acciones de editar / denegar / eliminar / copiar. Las notas y el contexto
  quedan a la derecha, editables. Desde ahí se copian todos los comentarios o la review completa en Markdown.
- **Fuente del sistema**: la UI y el código usan las fuentes del escritorio (GNOME `gsettings`, KDE
  `kdeglobals`, o los alias `sans-serif` / `monospace` de fontconfig).
- **Configuración** (popup con buscador): tema con vista previa del diff (Grafito, Lino, Oscuro, Claro,
  Medianoche, Arena, Bosque), vista por defecto, fuente y tamaño del código, resaltado on/off, **etiquetas**
  (título, descripción, color; reordenables) y dónde se guardan los datos.
- **Estética sobria** tipo shadcn: superficies neutras, bordes de 1 px, sin sombras ni efectos de Material.
  Se ve igual en Linux, Windows y macOS (Flutter dibuja toda la interfaz; sólo cambia la fuente del sistema).
  En macOS la barra de título conserva los botones nativos (cerrar / minimizar / zoom).
- **Atajos en macOS**: donde este README dice `Ctrl`, en Mac es `⌘` (`⌘F`, `⌘L`, `⌘R`, `⌘E`, `⌘D`, `⌘P`,
  `⌘Enter`, `⌘A`, `⌘C`, `⌘+clic`…). En la búsqueda también funcionan `⌘G` / `⇧⌘G`. Los tooltips y
  textos de ayuda de la app ya muestran el atajo de cada sistema.

| Patches lado a lado | Editor de comentario |
|---|---|
| ![](docs/screenshots/side-by-side.png) | ![](docs/screenshots/composer.png) |
| **Pestaña de comentarios** | **Finalizar review** |
| ![](docs/screenshots/comments-tab.png) | ![](docs/screenshots/finalize.png) |
| **Diagrama de flujo** | **Diagrama de secuencia** |
| ![](docs/screenshots/diagram-flow.png) | ![](docs/screenshots/diagram-sequence.png) |

## Claude (MCP)

En [`mcp/`](mcp/README.md) hay un servidor MCP para que Claude maneje Patchdeck: leer reviews y patches, dejar
comentarios con etiquetas anclados a líneas, editar contexto y notas, marcar archivos como vistos, crear, editar,
reordenar o eliminar etiquetas y dibujar **diagramas** de flujo o de secuencia de cómo funciona el código. La app abierta recarga sola esos cambios, sin perder lo que tengas sin guardar.

```bash
cd mcp && npm install && npm run build
```

```bash
claude mcp add --scope user patchdeck -- node "$PWD/dist/src/index.js"
```

## Descargas

En [Releases](https://github.com/horarodriguezz/patchdeck/releases) hay builds listos:

| Sistema | Archivo |
|---|---|
| Windows 10/11 | `PatchdeckSetup-<versión>.exe` (instalador, sin admin) o `…-windows-x64-portable.zip` |
| Linux x64 | `patchdeck-<versión>-linux-x64.tar.gz` (binario precompilado) |
| macOS 12+ (Apple Silicon e Intel) | Sólo hasta la [v0.4.1](https://github.com/horarodriguezz/patchdeck/releases/tag/v0.4.1): `patchdeck-0.4.1-macos-universal.dmg` (o `.zip`). Para versiones posteriores, [compílala a mano](#compilar-a-mano) |

> En Windows el instalador no está firmado: la primera vez SmartScreen muestra *"Windows protegió tu PC"* →
> **Más información → Ejecutar de todas formas**.
>
> En macOS la app no está notarizada: arrastra *Patchdeck* a *Aplicaciones* y la primera vez ábrela con
> **clic derecho → Abrir** (o *Configuración del Sistema → Privacidad y seguridad → Abrir igualmente*).
> Desde la terminal también vale `xattr -dr com.apple.quarantine /Applications/Patchdeck.app`.

Para publicar una versión: `git tag v0.3.0 && git push origin v0.3.0` (el workflow *Release* compila y sube los builds de Linux y Windows).

## Instalación (Fedora / Ubuntu)

Un solo script que funciona en ambas: instala las dependencias de compilación (`dnf` o `apt`, pide `sudo`),
descarga Flutter si no lo tienes (en `~/.local/share/patchdeck-sdk`, sólo para compilar), compila y
instala la app con su **ícono** y su **lanzador `.desktop`**, así aparece en el menú de aplicaciones.

```bash
curl -fsSL https://raw.githubusercontent.com/horarodriguezz/patchdeck/main/scripts/install.sh | bash
```

Volver a ejecutar el mismo comando **actualiza** la app (el código se guarda en
`~/.local/share/patchdeck-sdk/src`). Para pasar opciones: `curl … | bash -s -- --system`.

Desde un clon del repo también vale `./scripts/install.sh`.

Opciones:

| Comando | Qué hace |
|---|---|
| `./scripts/install.sh` | Instala para tu usuario en `~/.local` (binario, `.desktop`, íconos) |
| `./scripts/install.sh --system` | Instala para todo el sistema en `/usr/local` |
| `./scripts/install.sh --skip-deps` | No toca paquetes del sistema (ya los tienes) |
| `./scripts/install.sh --uninstall` | Desinstala (tus reviews y configuración se conservan) |


### Compilar a mano

Requisitos: Flutter (stable, ≥ 3.32 · Dart ≥ 3.8) y el toolchain nativo (clang, cmake, ninja, pkg-config, GTK 3).

```bash
make deps    # dependencias del sistema (Fedora o Ubuntu)
```

```bash
make build   # binario en build/linux/x64/release/bundle/patchdeck
```

Otros: `make run` (modo debug), `make test`, `make analyze`, `make install` / `make uninstall`.

En macOS (requiere Xcode): `flutter build macos --release` → `build/macos/Build/Products/Release/Patchdeck.app`.

## Dónde se guardan los datos

En Windows todo va en `%APPDATA%\Patchdeck\` (`settings.json` y `reviews\`) y en macOS en
`~/Library/Application Support/Patchdeck/` (`settings.json` y `reviews/`). En Linux, siguiendo la
especificación XDG:

| Qué | Ruta |
|---|---|
| Configuración (temas, etiquetas) | `$XDG_CONFIG_HOME/patchdeck/settings.json` (por defecto `~/.config/patchdeck/settings.json`) |
| Reviews | `$XDG_DATA_HOME/patchdeck/reviews/<id>.json` (por defecto `~/.local/share/patchdeck/reviews/`) |
| Índice de reviews | `~/.local/share/patchdeck/reviews/index.json` |

La configuración es JSON legible y editable a mano. Las reviews van aparte porque pueden ser grandes
(contienen los patches) y así la configuración se puede versionar o sincronizar sin arrastrarlas. Las escrituras
son atómicas (archivo temporal + `rename`) y con debounce.

## Arquitectura y rendimiento

```
lib/
  models/      Review, PatchEntry, ReviewComment, LineAnchor, ReviewLabel, AppSettings
  diff/        diff_parser (unified diff → modelo), syntax (tokenizer JS/TS/CSS), diff_layout (filas virtualizadas)
  diagrams/    parsers de Mermaid (flowchart, sequenceDiagram) y sus layouts, en Dart puro
  services/    rutas XDG, JSON atómico, repositorios de settings y reviews
  state/       controllers (settings, reviews, workspace, selección), PatchModel, export Markdown
  theme/       temas y DiffTheme (ThemeExtension con colores de diff y sintaxis)
  ui/          shell/ (sidebar, barra de título), settings/, workspace/, diff/, comments/, finalize/, diagrams/, common/
mcp/           servidor MCP (TypeScript) que lee y escribe los mismos archivos
```

- **Cambios externos**: la app vigila `reviews/` y `settings.json` (`DirWatcher`). Lo que escribe otro proceso (el
  servidor MCP) se fusiona en tres vías con lo que está abierto (`state/sync_merge.dart`), y antes de cada guardado
  se vuelve a mirar el disco para no pisar nada.
- **Parseo y tokenizado fuera del hilo de UI** (`Isolate.run`) para patches grandes; se hace una sola vez.
- **Virtualización total**: el diff (todos los archivos) se aplana en una lista de filas de **altura conocida**
  (`itemExtentBuilder`), así sólo existen widgets para lo visible y saltar a un archivo, o mapear el puntero a
  una fila durante el arrastre, es una búsqueda binaria sobre offsets precalculados.
  Los panes lado a lado también se virtualizan horizontalmente.
- El layout se cachea y sólo se recalcula al cambiar modo, fuente, archivos colapsados o comentarios.
- Los comentarios se anclan por `(patch, archivo, línea vieja/nueva)`, no por índice, para que sean estables.
- **Diagramas** sin WebView: el código Mermaid se parsea y se distribuye en Dart (`lib/diagrams/`) y se pinta con
  `CustomPainter`. Los diagramas de flujo usan un layout por capas (estilo Sugiyama): ciclos invertidos, rangos por
  camino más largo, nodos ficticios para aristas largas y etiquetas, orden por baricentro que mantiene juntos los
  subgraphs, y posiciones por regresión isotónica hacia los vecinos. El MCP valida con un port de los parsers
  (`mcp/src/mermaid.ts`).
- Líneas gigantes (bundles minificados) se truncan a 2000 caracteres en pantalla.

Probado con un patch de ~3.7 MB / 100k líneas / 200 archivos.
