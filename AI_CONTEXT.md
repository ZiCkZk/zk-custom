# ZK-Custom — Contexto técnico para desarrolladores y sesiones de IA

> **Léelo entero antes de tocar código.** Es la fuente de verdad sobre:
> - la arquitectura;
> - los contratos entre módulos;
> - las reglas que no se pueden romper;
> - los fallos reales ya corregidos (no los reintroduzcas).
>
> La guía de uso para el usuario final está en [README.md](README.md).
>
> Ruta del proyecto: `D:\ZiCk\Proyectos\Zk-Custom`. Rama principal: `main`. Remoto: `origin` (GitHub).

---

## 0. Cómo trabajar en este repositorio (protocolo para IA)

1. **Antes de cambiar nada:**
   - Ejecuta la batería de pruebas y anota el resultado base:
     `powershell -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest` (debe dar `ExitCode 0` y 15 `[PASS]`).
   - El SelfTest está aislado en `cache\selftest\`: **no** toca `profiles\autosave-anterior.json` ni `backups\` (TEST 11 lo verifica con hash).
2. **Al editar `.ps1` / `.psm1`:**
   - Guarda siempre en **UTF-8 con BOM**.
   - Si editas con Python, **no uses cadenas no-raw con barras invertidas**. Ya ocurrió que `\v`, `\b` y `\a` se convirtieron en caracteres de control dentro de rutas y regex y rompieron el código en silencio.
   - Tras editar, comprueba que no hay caracteres de control (el TEST 10h revisa BOM + sintaxis, y el escaneo de control chars se documenta en §9).
3. **Al terminar:**
   - Vuelve a ejecutar el SelfTest y `Install.cmd -DryRun`. Ambos con `ExitCode 0`.
   - Si añades un comportamiento nuevo, **añade su prueba** al SelfTest (nuevo `TEST N` antes del bloque `} finally {` final de `if ($SelfTest)` en `Wizard.ps1`).
4. **Nunca:**
   - ejecutes `Restore.ps1`, `Install.ps1` sin `-DryRun` ni el «reinicio de fábrica» como prueba en la máquina del usuario: cambian su Windows de verdad;
   - lances sincronizaciones reales de vsthemes.org en bucle (ver §6.5).
6. **Si tocas el cristal (Translucent Windows, su parche o las reglas de Compat):** ejecuta además la batería de terceros (`tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1`) como administrador, con el Programa de instalación de Windows y Notepad++ abiertos. Recorre 4 efectos × tema oscuro/claro (aplicando con el Explorador cerrado), mide el contraste WCAG del texto (≥ 4,5:1) y que Notepad++ (editor y menú Archivo) no cambie, deja informe y capturas en `cache\glass-tests\<fecha>\` y restaura siempre tu efecto y tu tema. Debe terminar con `ExitCode 0` (2026-11-29: 32/32 aprobados con `-zk8`). **BUG-009:** la medida «interior» de esa batería (telón negro/blanco) solo vale si el efecto que Windhawk aplica al proceso mezcla el fondo; lo lee en solo lectura (`Get-ZKActiveTranslucentModId` + `Get-WindhawkModSettings` en `Windhawk.psm1`, `Resolve-ZKTranslucentEffect -Process` en `Compat.psm1`) y lo decide `Get-ZKInteriorMeasureMode` (`tests\thirdparty\InteriorRule.psm1`). Con `mica`/`mica_tabbed`/`none` los objetivos con `GlassSource = 'efecto'` salen `NO-APLICA` con motivo (11 con Mica); los de `'familia'` se miden siempre. **V2-010:** segunda fuente del efecto: la batería lee `DWMWA_SYSTEMBACKDROP_TYPE` (atributo 38) de la ventana (`[ZKThird.Native]::BackdropType`) y `Test-ZKBackdropAgreement` lo cruza con el efecto de Windhawk según el mapa medido en `control-panel` (`acrylicblur` → 0, `acrylicsystem` → 3, `mica` → 2, `mica_tabbed` → 4; sin el mod, 3). Si no cuadra, la fila «interior» sale `PENDIENTE-1A1` con los dos valores; los objetivos `opaco` (ruta de solo marco, sin medir) y los HRESULT ≠ 0 quedan en `SIN-DATO`, que solo se anota (TEST 22). Cifras de referencia en la tabla de puertas de `CLAUDE.md`.
5. **Comandos sin definir y botones sin acción:** TEST 11b analiza el AST de `Wizard.ps1`. Todo comando invocado debe existir y todo botón de `$OptSpecs` debe tener rama en el `switch` de botones (si no, cae en `default { Select-LocalWallpaper }`).

---

## 1. Reglas inquebrantables

| # | Regla | Dónde se aplica / prueba |
|---|---|---|
| 1 | **UTF-8 con BOM** en todo `.ps1`/`.psm1`. PS 5.1 lee los archivos sin BOM como ANSI y corrompe las tildes. Los JSON van en **UTF-8 sin BOM** (`New-Object Text.UTF8Encoding($false)`). | TEST 10h |
| 2 | **Cero daños al sistema.** Nunca se toca `System32` ni `uxtheme.dll` ni se instalan parches `.msstyles`. Los iconos se cambian con el mod *icon-resource-redirect* de Windhawk apuntando a DLL propias. | — |
| 3 | **Cero binarios externos.** Ningún `.exe`/`.dll`/`.msstyles`/script de un paquete descargado se conserva ni se ejecuta. Única excepción: `assets\imported\icons\<pack>\zk-icons-*.dll`, compiladas localmente con `csc.exe`. `Find-ZKUnsafeBinaries` (Core) audita `assets\` y `cache\`. | TEST 10g |
| 4 | **WPF nunca se bloquea.** Red, extracción, compilación, generación de temas o miniaturas van en otro runspace (`Start-ZKUiJob`, `Start-ZKCatalogSyncJob`, `Start-ZKThemeComposerJob`, `Start-ZKSmartSearch`) y se recogen con un `DispatcherTimer`. | — |
| 5 | **Reversibilidad.** Todo cambio en HKCU, fuentes, sonidos, tareas o Windhawk se respalda en `backups\<fecha>\` y se revierte con `Restore.ps1`. | TEST 10a |
| 6 | **Datos del usuario intocables.** Ninguna limpieza borra archivos del usuario por **nombre o formato**. La purga de orbs solo borra `da-*`/`deviant*`. La limpieza profunda considera «en uso» lo que nombra `config.json` **o** cualquier tarjeta del catálogo. Las importaciones trabajan **sobre una copia** del archivo descargado. | TEST 10f, 12h |
| 7 | **Cero tarjetas muertas.** Cada tarjeta se valida contra su sección (`Test-ZKCatalogItemValid`) al cargarse, y cada `apply.type` tiene rama en `Set-SelectionCore`. | TEST 10i |
| 8 | **Respeto a vsthemes.org.** Se cumple su `robots.txt`, todas las solicitudes pasan por el presupuesto diario y la pausa creciente, y no se usan técnicas de evasión anti-bot (§6.5). | TEST 11c, 13 |
| 9 | **Los mods de Windhawk nunca se escriben con `explorer.exe` en marcha.** Se aplican en el único reinicio del Explorador (§5.3). | TEST 14a |
| 10 | **Subsistema de batería**: tocar `ZK-BatteryBar.cs` solo si el usuario lo pide; tras cambiarlo, compilar (`csc`) para comprobar. | TEST 11f |

---

## 2. Mapa del repositorio

### 2.1 Puntos de entrada

| Archivo | Función |
|---|---|
| `ZK-Custom.exe` | Lanzador compilado desde `tools\launcher\Launcher.cs` (abre `Wizard.ps1` con `-STA` y elevación). |
| `Wizard.cmd` / `Wizard.ps1` | Aplicación WPF (~5 700 líneas). Interfaz, vista previa, agentes, pruebas (`-SelfTest`). |
| `Install.cmd` / `Install.ps1` | Aplicador sin interfaz. Lee `config.json` (o `-ConfigPath`), pasa `Compat`, respalda y ejecuta los módulos `NN-*.ps1` en orden numérico. Parámetros: `-ConfigPath -Only -BackupDir -SkipRestorePoint -NoExplorerRestart -DryRun`. **Sale con código 1** si falla algún módulo. En `-DryRun` el registro va a `cache\dryrun\<fecha>\` (nunca a `backups\`) y no consulta GitHub. |
| `Restore.ps1` | Reversión. Parámetros: `-BackupDir`, `-All` (todas las copias restaurables, de la más nueva a la más antigua), `-Force` (desatendido). Elige automáticamente la última copia **restaurable** (ignora carpetas con solo `install.log`). Si se autoeleva, espera y devuelve el código del proceso elevado. Orden: Windhawk (con Explorador cerrado) → claves nuevas borradas → `.reg` reimportados → archivos creados → Notepad++ → carpetas → Lively → tareas Día/Noche y batería → UpdateGuard → avisos al sistema → reinicio del Explorador. |
| `config.json` | Estado del usuario (§4). **No está en Git** (V2-002). Si falta, el asistente lo crea con `New-ZKDefaultConfig` e `Install.ps1` copia `config.example.json`. |
| `config.example.json` | Plantilla de fábrica, con las mismas claves que `New-ZKDefaultConfig` (TEST 19). `Install.ps1` la copia a `config.json` si este falta y no se pasó `-ConfigPath`; con `-DryRun` la lee sin copiarla. Un `-ConfigPath` que no existe sale con código 1. |

### 2.2 Módulos (`modules\`)

Los **módulos de aplicación** se ejecutan desde `Install.ps1` como `& .\modules\NN-Nombre.ps1 -Config $Config -Root $Root`. Solo se ejecutan si `config.modules.<Nombre>` es verdadero o si están en `-Only`.

| Módulo | Qué hace |
|---|---|
| `10-Theme.ps1` | Modo oscuro/claro, transparencias, color de acento. |
| `15-Tweaks.ps1` | Detalles visuales del registro. |
| `20-Apps.ps1` | Apps auxiliares por winget. |
| `22-Sounds.ps1` | `ConvertTo-ZKNormalizedWav` (PCM 44,1 kHz/16 bits, pico 90 %) y `Get-ZKSoundSchemeMap` (6 eventos; «Open» excluido a propósito, BUG-010). Escribe `.Current` y el esquema activo en `HKCU:\AppEvents\Schemes`. En `-DryRun` no normaliza (no escribe archivos). |
| `25-Taskbar.ps1` | Alineación, búsqueda, vista de tareas y widgets (Windows bloquea `TaskbarDa` por registro en algunas compilaciones: aviso, no error). |
| `30-Windhawk.ps1` | `Resolve-ZKModPaletteTokens` sustituye `{primary}` `{secondary}` `{highlight}` `{text}` `{base}`. Copia los `windhawk.files` y respalda Windhawk. **Encola** todos los mods en `$global:ZKPendingMods` y el de iconos en `$global:ZKPendingIcon` (§5.3). |
| `38-BatteryMonitor.ps1` | Genera `%APPDATA%\ZK-Custom\battery.json`, registra la tarea `ZK-Custom Bateria inalambrica` y arranca `ZK-BatteryBar.exe`. Si `battery.enabled=false`, detiene el proceso y quita la tarea. |
| `40-Cursors.ps1` | Packs de GitHub, URL o carpeta local (`localDir`). `New-ZKAutoCursorInf` genera `zk-auto.inf` (15 roles) si falta el `.inf`. Copia a `C:\Windows\Cursors\<esquema>`. |
| `50-Fonts.ps1` | Instala Nerd Fonts por usuario. |
| `55-Folders.ps1` | Carpetas de colores (`desktop.ini`, respaldo en `folders-before.json`). |
| `60-Wallpaper.ps1` | Fondo por URL (con caché) o archivo; opcionalmente en la pantalla de bloqueo (`PersonalizationCSP`). |
| `62-Animated.ps1` | Lively Wallpaper. `Get-LivelyCu` busca `Livelycu.exe` y, si no está (**Lively 2.x ya no lo trae**), `Lively.exe`, que acepta los mismos comandos (`setwp`, `closewp`). Plantillas HTML o vídeo. Salvapantallas opcional. |
| `70-Terminal.ps1`, `NotepadPP.ps1` | Esquema de Windows Terminal y tema de Notepad++ con la paleta. |
| `75-DayNight.ps1` | Tarea programada que ejecuta `tools\Switch-DayNight.ps1`. |
| `90-DeepClean.ps1` | `Get-ZKDeepCleanReport`, `Invoke-ZKDeepClean` (`Cache`/`UnusedThemes`/`UnusedImports`/`OldBackups`/`AllBackups`/`Total`, con `-DryRun`), `Invoke-ZKFactoryReset` y `Test-ZKRestorableBackupDir`. **No es un módulo de aplicación aunque empiece por número.** |

**Bibliotecas:**

| Archivo | Exporta / contenido clave |
|---|---|
| `Core.psm1` | Contexto (`Initialize-ZKCustom`, `Get-ZKContext`), registro con respaldo (`Set-RegValue`, `Remove-RegValue`, `Backup-RegistryKey`, `Register-CreatedFile`), descargas verificadas (`Save-Download`, `Get-GitHubReleaseAsset`), `Expand-ToCache` (purga ejecutables tras extraer), `Restart-Explorer -WhileStopped`, `Read-CursorInf`, `ConvertTo-Hashtable` (**ver §8.1**), `Find-ZKUnsafeBinaries`, `Test-ZKCatalogItemValid` (validador estricto por sección). |
| `Compat.psm1` | `Repair-ZKConfig` (corrige en memoria combinaciones problemáticas; reglas en §5.2), `Get-ZKSystemProfile` (detección de bajos recursos), `Get-ZKTranslucentSettings`, `Get-ZKGlassRules`, `Get-ZKProp`/`Set-ZKProp` (acceso uniforme a hashtable o PSCustomObject). |
| `Windhawk.psm1` | `Get-WindhawkInfo`, `Install-Windhawk` (SHA-256 de GitHub; no deja el instalador en caché), `Invoke-WindhawkCli`, `Set-WindhawkMod`, `Write-WindhawkModSettings` (omite claves no declaradas, §5.3), `Invoke-PendingWindhawkChanges`, `Invoke-PendingIconChange`, `Hide-Windhawk`, `Backup/Restore-Windhawk`, `Restart-ShellHosts`, `Restore-SystemColors`, `Clear-IconCache`. |
| `CatalogExpanderAgent.psm1` | Catálogo importado (`imported-catalog.json`), `Expand-ZKSafeArchive` (lista blanca + comprimidos anidados), todo el pipeline de VSThemes (§6) y `Start-ZKCatalogSyncJob`. |
| `SearchAgents.psm1` | `Resolve-SearchIntent` (polaridad, acabado, color, ánimos), `Start-ZKSmartSearch` (RunspacePool: Local por Delta-E + Wallhaven + GitHub + VSThemes; **DeviantArt desconectado para siempre**), `Get-ZKSmartSearchResult`, conversores de color (`ConvertFrom-ZKHexToRgb`…). |
| `ThemeComposerAgent.psm1` | Composición de temas (§7), WCAG (`Get-ZKContrastRatio` ≥ 4,5:1), temas propios (`Save/Rename/Copy/Remove-ZKCustomTheme`), temas oficiales ocultos, `Save-ZKSessionAutosave -Path`, `Get-ZKImageDominantColors`, `Get-ZKImageAccentHex`, `Get-ZKUserOwnedCandidates`, `Start-ZKThemeComposerJob`, `Start-ZKThemeBatchJob`, `ConvertFrom-ZKVSThemeToWindhawk`. |
| `OrbArt.ps1`, `OrbPremium.ps1` | Orbs vectoriales (`Build-ZKVectorOrbsHD`, 16 HD), validación (`Test-ZKOrbImageValid`, `Test-ZKOrbStripShape`), `ConvertTo-OrbSet` (3 estados a 256 px, **sin esfera artificial**), `Convert-ZKOrbBmpToPng`, `Import-ZKVSThemesOrbPack`, `Import-ZKOrbPacksFromFolder`, `Invoke-ZKPurgeDeviantArtOrbs` (solo `da-*`/`deviant*`). |
| `IconTools.ps1` | `Get-IconBitmap`, `Test-IconResource` (libera la DLL en `finally`), `Build-ZKIconPackDll` (`.ico` → DLL), `Read-ZKResFile`/`Write-ZKResFile`, `Build-ZKIconDllsFrom7tsp` (§6.4). Los dos generadores aceptan `-IconsDir` (V2-009, por defecto `assets\imported\icons`; vacío = error). `Import-ZKVSThemesSoundPack` acepta `-SoundsDir` (por defecto `assets\sounds\imported`). |
| `Shortcuts.ps1` | Accesos directos con el icono de la app: `Repair-ZKShortcuts` (escritorio, menú Inicio y barra de tareas anclada; solo `.lnk` cuyo destino es `ZK-Custom.exe`/`Wizard.cmd`; corrige destino/icono inexistentes, p. ej. tras mover la carpeta, y pone el AppUserModelID `ZiCk.ZK-Custom` de la ventana vía `IPropertyStore`), `New-ZKShortcut`, `Get-ZKLinkAppId` (lectura por `Shell.Application`; el `GetAppId` de C# no lee bien). |
| `AnimatedPreview.ps1` | `Build-ZKAnimatedPreviews` (captura con Edge de cada plantilla HTML con la paleta, modo `#preview`), `Get-ZKAnimatedPreviewPath`, `Save-ZKVideoThumbnail` (miniatura del Explorador vía `IShellItemImageFactory`). |

### 2.3 Catálogo (`catalog\`)

- **`static\*.json`** (curados a mano, en git):
  - **Paletas y temas:** `palettes` (32), `themes` (22, **nunca se modifica desde código**), `extreme-archetypes` (8 arquetipos + estilos de botones de título).
  - **Botón Inicio:** `startbtn` (16 orbs HD), `startbutton` (logo de color).
  - **Reloj y bloqueo:** `clock` (19), `lockclock` (14; **solo claves declaradas por `lock-screen-clock-styler` 0.6**: `clockStyle timeFormat showSeconds glassOpacity clockFontSize verticalOffset clockAlignment hideDefaultWidgets hideDefaultClock showDateCapsule showBatteryStatus`; `clockAlignment ∈ auto|center|bottomLeft|left|right`).
  - **Ventanas y barra:** `effects`, `corners`, `borders`, `menus`, `selection`, `trail`, `taskbarsize`.
  - **Ratón, fuentes y sonido:** `cursors` (37), `fonts` (23), `sounds` (5).
  - **Fondos animados y otros:** `animated` (11), `battery`, `daynight`, `tweaks`.
  - **Presets y arte:** `hud-presets` (presets HUD por sección), `startmenu-art` (11).
  - **Agentes y VSThemes:** `agent-sources` (fuentes de los agentes), `vsthemes-seed` (72 fichas reales de VSThemes).
- **`generated\*.json`** (regenerables):
  - `Build-Catalog.ps1` genera desde los repos oficiales de Windhawk `taskbar`, `startmenu`, `notifications`, `explorer`, `settings`, `icons`, `cursorsmod` y `wallpapers` (600), además de `search-index.json` (índice cromático).
  - `imported-catalog.json` lo escriben los agentes y `vsthemes-index.json` el crawler.
  - **En Git (V2-002):** `catalog/generated/*.json` está en `.gitignore`. Solo siguen en Git los catálogos de `Build-Catalog.ps1` que ya lo estaban. `imported-catalog.json`, `vsthemes-index.json` y `search-index.json` son locales; si faltan, el código usa un catálogo vacío, la semilla `catalog\static\vsthemes-seed.json` y un índice vacío que la sincronización vuelve a crear.
  - **Las entradas generadas NO llevan `family`/`variant`**: la agrupación la hace solo el asistente (§3.3).
- **Scripts:**
  - `Build-Catalog.ps1` (`-IndexOnly` solo reconstruye el índice, los orbs HD y los packs locales).
  - `Build-FontPreviews.ps1` (`PrivateFontCollection`, texto + glifos Nerd Font, en `previews\fonts\v3\`).
  - `Build-IconPreviews.ps1`, `Build-CursorPreviews.ps1`, `Build-StartMenuArtGallery.ps1`.
  - Mantenimiento: `Evaluate-StableOptions.ps1`, `Expand-CatalogContent.ps1`, `Import-RealCommunity.ps1`, `Upgrade-RealAssets.ps1` (sus bucles de orbs de DeviantArt están desconectados).
- `animated\template.html`: plantilla de Lively. Variables `%STYLE% %BASE% %SURFACE% %PRIMARY% %SECONDARY% %HIGHLIGHT% %TEXT%`. Con `#preview` en la URL (`ZK_PREVIEW`), simula ~4 s antes de capturar. Lively nunca usa ese modo.

### 2.4 Herramientas (`tools\`)

- **`battery\ZK-BatteryBar.cs` + `Build-BatteryBar.ps1`:** monitor nativo (WinForms).
  - **Qué consulta:** propiedades SetupAPI (Bluetooth/BLE), HID de Logitech/Razer/SteelSeries/Corsair/Sony y XInput.
  - **Qué no abre:** lee el fabricante de la **ruta** del dispositivo y no abre los de marcas no soportadas.
  - **Recompilar:** el script detiene la instancia, avisa si falta elevación y la relanza con los mismos argumentos.
  - **Si el `.exe` está bloqueado por una instancia elevada:** compilar con otro nombre y renombrar (Windows permite renombrar un ejecutable en uso). El anterior queda como `*.old.exe` (ignorado por git).
- **`Watch-WindowsUpdate.ps1` (UpdateGuard):**
  - **Opciones:** `-Register`, `-Unregister`, `-Simulate`.
  - **Tarea:** se registra con `RunLevel Highest` para el usuario actual, para que no pida UAC en cada inicio de sesión.
  - **Reaplicación:** vuelve a aplicar con `Install.ps1` en un proceso aparte y lee su código de salida.
- `Switch-DayNight.ps1`: cambio de paleta programado.
- `launcher\`: compila `ZK-Custom.exe`.

### 2.5 Datos en disco

| Ruta | En git | Contenido |
|---|---|---|
| `backups\<yyyyMMdd-HHmmss>[-etiqueta]\` | no (solo `.gitkeep`) | Ver §5.5. |
| `profiles\` | no (V2-002) | Perfiles del usuario, `autosave-anterior.json`, `custom-themes\` (temas propios + `manifest.json`), `hidden-official-themes.json`, `vsthemes-netstate.json` (ignorado). |
| `assets\orbs\hd\`, `assets\orbs\packs\` | parcial | Orbs HD generados. Packs locales que se importan solos. |
| `assets\orbs\library\` | no | «Mis orbs»: archivos sueltos y packs en subcarpetas con `_pack.json` (`{name, mode: MulticolorFamily|MegaPack}`). |
| `assets\imported\` | no | Packs de VSThemes convertidos (`icons\<pack>\zk-icons-*.dll` + `preview.png`, `cursors\<pack>\`, `wallpapers\`). |
| `assets\thumbs\` | no | Miniaturas **persistentes** (`$ThumbDir`): genéricas (hash de URL), `vsthemes\<id>.png`, `animated\<estilo>-<hashPaleta>.png`. |
| `assets\sounds\normalized\`, `assets\sounds\imported\` | parcial | WAV normalizados y packs importados. |
| `cache\` | no | Temporales: `vsthemes\` (listados 24 h, sitemaps 7 días, `robots.txt`, `downloads\`), `dryrun\`, `selftest\`, `wizard-config.json` (la config enviada en el último Aplicar), `wizard-error.log`. Se puede vaciar. |

---

## 3. Arquitectura del asistente (`Wizard.ps1`)

### 3.1 Arranque

1. **Elevación:** se autoeleva si no es administrador (salvo `-SelfTest`).
2. **Rutas:** `$CacheDir`, `$SelfTestDir` (`cache\selftest`) y `$AutosavePath` (en `-SelfTest` apunta a `cache\selftest\`). Además se guarda la huella `$SelfTestGuard` (hash del autosave real y lista de `backups\`).
3. **`$ThumbDir = assets\thumbs`:** migra lo que quede en `cache\thumbs`.
4. **Módulos:** importa `Core`, `Compat`, `Windhawk`, `SearchAgents`, `CatalogExpanderAgent` y `ThemeComposerAgent`; carga con *dot-source* `OrbArt`, `OrbPremium`, `IconTools`, `90-DeepClean`, `AnimatedPreview` y `Shortcuts`.
5. **Orbs** (nunca con `-SelfTest` ni `-Golden`, V2-005)**:** ejecuta `Invoke-ZKPurgeDeviantArtOrbs` (solo restos de DeviantArt), `Build-ZKVectorOrbsHD` si falta `startbtn.json` e `Import-ZKOrbPacksFromFolder`.
6. **Interfaz:** construye `$Steps` (31 secciones, §3.2), `$OptSpecs` (ajustes por sección), el XAML y `$UI`.
7. **Monitor de batería huérfano:** si `battery.enabled` no es verdadero y `ZK-BatteryBar` está en marcha, se detiene y se quita su tarea.
7b. **Accesos directos:** fuera de SelfTest, `Start-ZKUiJob 'repair-shortcuts'` ejecuta `Repair-ZKShortcuts` en segundo plano y refresca la caché de iconos (`ie4uinit -show`) si reparó alguno. Botón `createShortcut` en Mis perfiles → `New-ZKAppShortcuts` (escritorio + menú Inicio).
8. **`$DailySyncTimer`:** cada 30 min comprueba si toca sincronizar VSThemes. Además, al arrancar se muestra el aviso de pausa si lo hay y se lanza la sincronización si `Test-ZKVSThemesAutoSyncNeeded` (no en Bajos recursos ni en SelfTest).

### 3.2 Secciones (`$Steps`)

| Key | Título | Grupo | Kind |
|---|---|---|---|
| profiles | Mis perfiles | Inicio | profiles |
| themes | Temas listos | Inicio | themes |
| assistant | Asistente IA | Inicio | assistant |
| palette | Paleta de colores | Colores | — |
| daynight | Día y noche | Colores | — |
| wallpaper | Fondo de pantalla | Escritorio | — |
| animated | Fondo animado | Escritorio | — |
| taskbar | Barra de tareas | Escritorio | — |
| tbsize | Tamaño de la barra | Escritorio | — |
| startbtn | Botón Inicio | Escritorio | — |
| clock | Reloj de la barra | Escritorio | clock |
| battery | Batería inalámbrica | Escritorio | — |
| startmenu | Menú Inicio | Escritorio | — |
| notifications | Notificaciones | Escritorio | — |
| explorer | Explorador | Ventanas | — |
| settingsapp | App Configuración | Ventanas | — |
| effects | Efectos de ventana | Ventanas | — |
| corners | Esquinas | Ventanas | — |
| borders | Bordes de ventana | Ventanas | — |
| menus | Menús contextuales | Ventanas | — |
| icons | Iconos | Iconos y ratón | — |
| cursors | Cursores | Iconos y ratón | — |
| folders | Carpetas de colores | Iconos y ratón | folders |
| trail | Estela del ratón | Iconos y ratón | — |
| selection | Rectángulo de selección | Iconos y ratón | — |
| lockclock | Reloj de bloqueo | Pantalla de bloqueo | — |
| fonts | Fuente de la terminal | Terminal | — |
| sounds | Esquema de sonidos | Detalles | — |
| tweaks | Detalles visuales | Detalles | tweaks |
| summary | Resumen | — | summary |
| deepclean | Limpieza profunda | Sistema | deepclean |

**Cómo se dibuja cada Kind:**
- **Lista de tarjetas:** las secciones sin Kind usan `ListBox Items`. `themes` y `profiles` también, pero con lógica propia.
- **Paneles propios:** `clock` (`ClockPanel`), `deepclean` (`DeepCleanPanel`), `assistant` (`AssistantPanel`/`AssistantHost`, dibujado por `Build-AssistantPanel`), `tweaks`/`folders` (`TweaksPanel`) y `summary` (`Summary`).
- **Menú Inicio:** tiene dos pestañas (`StartMenuTabs`: diseño / arte PNG en `StartMenuArtPanel`).
- **Cambio de sección:** `Show-Step` conmuta visibilidades y llama al constructor correspondiente.

### 3.3 Tarjetas: de dónde salen (`Get-StepItems`)

`Get-StepItems $step` construye y **cachea** en `$State.AllItems[$step.Key]` (para invalidar: `$State.AllItems.Remove('<key>')`), en este orden:

1. **Catálogo:** cada archivo de `$step.Catalog`. Cada entrada pasa por **`Test-ZKStepCardValid`** (llama a `Test-ZKCatalogItemValid`; lo inválido no se muestra y se cuenta en `$State.RejectedCards`).
2. **Presets HUD** (`hud-presets.json`) en taskbar, startmenu, explorer y notifications.
3. **Botón Inicio:** `Get-LibraryOrbItems` añade «Mis orbs», incluidas las subcarpetas de packs. Ids `lib-<ruta relativa con />`. Si el pack es `MulticolorFamily`, cada orb lleva `family`/`variant`.
4. **Temas:** sugerencias (`$State.SuggestedThemes`) arriba y «Mis temas» (`Get-ZKCustomThemes`) abajo, ocultando los oficiales que el usuario escondió.
5. **Importados:** `imported-catalog.json` (★ Nuevo) en wallpaper, taskbar, startmenu, notifications, explorer, startbtn, icons, cursors y fonts.
6. **VSThemes:** `Get-ZKVSThemesIndexItems` (índice + semilla, insignia `VSThemes`) en startbtn, icons, cursors, animated, wallpaper y sounds.
7. **Familias:** `Group-ZKFamilyCards` en las secciones de `$GroupedFamilySteps` (`explorer notifications taskbar startmenu effects borders icons cursors lockclock startbtn`). Agrupa por `Raw.family` si existe o por `Get-ZKItemFamilyInfo` (heurística por nombre e id) en un `ZK.Card` con `Variants` e insignia «N variantes». El representante es la variante elegida o, con `syncPalette` (por defecto `$true`), `Select-ZKBestVariantForPalette`.
8. **Fondos animados:** `Set-ZKAnimatedCardPreviews` asigna las capturas reales y genera en segundo plano las que falten (**usa `Get-Palette $null`**; ver §8.6).

`Find-Item <key> <id>` busca en la lista y dentro de `Variants`.

### 3.4 Elegir una tarjeta (`Set-Selection` → `Set-SelectionCore`)

`Set-SelectionCore` actúa según `Raw.apply.type`. Tabla completa de tipos y lo que hace cada uno:

| apply.type | Efecto en `$State.Config` |
|---|---|
| `palette` | `palette`, `theme.darkMode`, módulos Theme y Terminal. |
| `windhawk` | `Set-WindhawkEntry mod settings` (ajustes por `Get-ModSettings`; arte PNG en Menú Inicio; extras del Explorador). |
| `windhawk-hud` | Preset HUD con tokens de paleta resueltos. |
| `windhawk-remove` | Desactiva el mod (o lo deja sin tema y con los colores del usuario en los *stylers*). |
| `windhawk-multi` | Varios mods a la vez (bordes). |
| `cursor-pack` / `cursor-none` / `cursor-local` | `cursors` (`source`/`repo`/`asset`/`variant` o `localDir`/`name`); desactiva `mouse-cursor-themes`. |
| `font` / `font-none` | `fonts[]`, `terminal.font`. |
| `wallpaper` | Fondo por URL (Wallhaven o galería). |
| `wallpaper-local` | Con `file`: `wallpaper.file` (imports de VSThemes); sin él, la tarjeta de imagen propia. |
| `animated` | `animated` (`style`, `file` si viene del payload). |
| `daynight`, `battery`, `sounds` | Sus bloques de configuración. |
| `orb` | `Get-OrbFiles` + `Set-OrbEntry` → mod `start-button-replacer` + `windhawk.files` (copia a `%APPDATA%\ZK-Custom\orbs\`). |
| `icon-dll` | `icon-resource-redirect` con `iconTheme=''` y `redirectionResourcePaths[i].original/redirect` (una o varias DLL; ver §6.4). |
| `vsthemes-pending` | `Start-ZKVSThemeHydration`: no cambia la configuración; abre la ficha y vigila Descargas (§6.3). |

Al final guarda `wizard.selections[<key>] = <id>`.

**Botones de Ajustes:** `$OptSpecs` con `T='button'`; cada `K` tiene su rama en el `switch` de `$btn.Add_Click` (`importVst`, `saveSuggested`, `composeFromSel`, `renameTheme`, `duplicateTheme`, `deleteTheme`, `factoryReset`, `manageSources`…).

### 3.5 Vista previa

- **Motor:** `Render-Desktop $sel $focus $scale` dibuja el escritorio simulado. `Update-Preview` calcula los *overrides*: tarjeta bajo el ratón, temas, y en la sección **assistant** «Tu combinación» (`$State.SearchSeeds`) más `$State.AsstPreview`.
- **Panel del botón Inicio:** en *Botón Inicio* se dibuja un panel con los 3 estados del orb, `hoverScale`/`hoverRotation` y su tamaño (si `orbSize` falta, 34).

### 3.6 Trabajo en segundo plano (no bloquear WPF)

| Mecanismo | Uso |
|---|---|
| `Start-ZKUiJob <nombre> <script> <args> <onDone> <context>` + `$ZKJobTimer` (350 ms) | Utilidad general. `onDone($res, $err, $ctx)` se ejecuta en el hilo de la interfaz. `Test-ZKUiJobRunning` evita duplicados. Lo usan: hidratación/importación de VSThemes, reinicio de fábrica, arte PNG del Menú Inicio, guardar/duplicar temas y previas de fondos animados. |
| `$AgentTimer` (220 ms) | Recoge `$State.ExpandJob`, `$State.ThemeJob` (composición o lote) y `$State.SyncJob` (sincronización de catálogo). Con `$State.AsstGoToTheme` lleva a *Temas listos* con el tema nuevo elegido. |
| `$AsstTimer` / `$AsstThumbTimer` | Búsqueda del Asistente IA y reintentos de miniaturas. |
| `$VstWatchTimer` (1,2 s) | Vigila la carpeta de Descargas tras abrir una ficha de VSThemes (§6.3). |
| `$DailySyncTimer` (30 min) | Sincronización diaria de VSThemes. |
| `$Timer` (600 ms) | Sigue el proceso de `Install.ps1`/`Restore.ps1` lanzado por «Aplicar» o «Deshacer» y lee su registro. |

**Regla:** dentro de un runspace hay que importar de nuevo los módulos (`Import-Module …\Core.psm1` y los que se necesiten) y llamar a `Add-Type` si hace falta. Las funciones del script `Wizard.ps1` **no existen** allí.

### 3.7 Aplicar y deshacer

- **«Aplicar a mi PC»:** `Start-Run`.
  1. Escribe `cache\wizard-config.json` con `windhawk.applyOnly` (solo los mods que cambiaron desde la última aplicación).
  2. Lanza `Install.ps1 -ConfigPath … -BackupDir backups\<fecha>-<etiqueta> -Only <módulos pendientes>`, más `-SkipRestorePoint` tras el primer punto y `-NoExplorerRestart` si ninguna sección lo pide.
  3. En `-SelfTest` el `BackupDir` va a `cache\selftest\backups`.
- **«Deshacer último cambio»:** `Restore.ps1 -BackupDir <última de esta sesión>`.
- **Restablecer de fábrica:** `Start-ZKFactoryResetAsync` ejecuta `Invoke-ZKFactoryReset -Relaunch` en un runspace (§5.6).

---

## 4. `config.json`

```text
meta        { name, version, minBuild }
palette     { base, surface, primary, secondary, highlight, text, muted?, ansi? }   # hex #RRGGBB
modules     { Theme, Tweaks, Taskbar, Windhawk, Cursors, Fonts, Wallpaper, Terminal, Animated, DayNight, Folders, BatteryMonitor, Sounds }  # bool
wizard      { selections: { <stepKey>: <cardId> }, options: { <stepKey>: { <optKey>: valor } } }
windhawk    { mods: [ { id, name, enabled, settings: { clave plana: valor } } ], files: [ { from (relativa), to (%APPDATA%\...) } ], applyOnly?: [ids] }
taskbar     { alignment: center|left, hideSearch, hideTaskView, hideWidgets }
terminal    { font, fontSize, opacity }
wallpaper   { file | url, size, name, style: Fill|Fit|Stretch|Center|Span|Tile, lockScreen }
theme       { darkMode, transparency }
animated    { style: none|<plantilla>|video, file, hideLively, screensaver, saverMinutes }
battery     { enabled, style, backdrop, lowThreshold, showCharging, dimIdle, multiMonitor, pollSeconds, lowResources }
performance { lowResources, disableAutoExpand }
cursors     { source: github|url, repo, asset, variant } | { localDir, name }
fonts       [ { family, source, repo|url, asset } ]
daynight    { enabled, day, night, dayHour, nightHour }
sounds      { scheme }
compat?     { glassApps: [], noGlassApps: [], textFixApps: [], untouchedApps: [] }   # sin glassApps -> explorer, SystemSettings, ApplicationFrameHost
```

Los ajustes de Windhawk son **planos** (`controlStyles[0].target`, `RuledPrograms[3].BackgroundEffects.type`…), en el mismo formato que `windhawk-cli mod settings`.

---

## 5. Aplicación (`Install.ps1`) en detalle

### 5.1 Secuencia

1. Autoelevación (salvo `-DryRun`) → `BackupDir` → `Start-Transcript` (`install.log`).
2. Importa `Core` y `Windhawk`. Pone a `$null` `$global:ZKPendingIcon` y `$global:ZKPendingMods`.
3. Comprueba la compilación mínima → `Compat.psm1 › Repair-ZKConfig` (si corrige algo, añade módulos y mods a `-Only`/`applyOnly`).
4. Punto de restauración (`New-SafeRestorePoint`) salvo `-SkipRestorePoint`.
5. Módulos `NN-*.ps1` en orden (salvo `90-DeepClean`, que solo define funciones). Un error en un módulo se registra como `[XX]` y cuenta en `$failed`.
6. **Reinicio único del Explorador** si `-not $NoExplorerRestart -or $ZKPendingIcon -or $ZKPendingMods`. Detiene Lively antes, llama a `Restart-Explorer -WhileStopped { Invoke-PendingWindhawkChanges }` (con `AutoRestartShell=0`) y relanza Lively.
7. Registra UpdateGuard. Sale con `exit 1` si `$failed`.

### 5.2 `Compat.psm1 › Repair-ZKConfig` (reglas)

- **Bajos recursos:**
  - Sin `translucent-windows` y con menús sólidos.
  - Sin estela, con colores sólidos en los *stylers* (incluido `#AARRGGBB`) y sin PNG superpuestos.
  - Sin fondo animado ni transparencias.
  - Batería cada 120 s y sin sondeo automático.
- **Explorador transparente** (`Translucent Explorer11`, `MicaBar`, `MicaTabless`) sin cristal detrás: activa `translucent-windows`.
- **Mica antes de 22621:** pasa a acrílico.
- **Menús transparentes:** tinte mínimo del 40 %.
- **Cristal con transparencias de Windows apagadas:** las enciende.
- **`translucent-windows`: cristal interior por LISTA BLANCA (zk20, BUG-006/007)** (`Get-ZKGlassRules`/`Get-ZKTranslucentSettings`, listas en `config.json -> compat`). Global = solo marco nativo (`ThemeBackground=0`, sin acento, efecto en barra/bordes). Orden N4 > N3 > navegadores > N1 > N2: **N1** `glassApps` (ajuste `ZkGlassApps`; por defecto `explorer SystemSettings ApplicationFrameHost`) con `ThemeBackground=1` y cristal interior; navegadores con su propia regla (`ThemeBackground=0`, efecto en el marco); **N2** solo marco nativo, PREDETERMINADO para todo lo demas (`noGlassApps` = exclusion explicita; sale de la lista blanca). Fuera de la lista, `#32770` y `TkTopLevel` llevan cristal con tinte solo si su fondo pintado es oscuro (estado `ZK.FamilyGlass` en la raiz; promocion opaca -> cristal durante ~6 s y solo tras 2 muestras oscuras SEGUIDAS, ~500 ms; zk22/V2-007: si un `#32770` ya promovido monta despues la vista del Explorador, `ZkDemoteFamily` lo degrada UNA sola vez al estado 3 = opaco definitivo, deshaciendo acento, desenfoque DWM, margenes `{-1}` y la marca `ZK.GlassClient`; blindaje `ZkIsDialogClass`: la degradacion nunca toca `TkTopLevel` ni otras clases, y los procesos de la lista blanca no pasan por la vigilancia); **N3** `textFixApps` = *Arreglo de texto* solo en instaladores (`msiexec setup setupprep setuphost mediacreationtool*` y `*\is-*.tmp\*.tmp`; NSIS se detecta por la seccion PE `.ndata`); **N4** `untouchedApps` = sin intervencion (`notepad++` con su tema nativo de `NotepadPP.ps1`, `ZK-Custom`, `ZK-BatteryBar`). Un programa solo esta en un nivel (4 > 2 > 3). Los niveles 2 y 3 los ejecuta el parche (ajustes `ZkFrameOnlyApps`/`ZkTextFixApps`, declarados en el esquema del mod). El asistente tiene *Programas excluidos del Cristal* (V2-006: 4 listas, de arriba abajo Nivel 1 *Cristal completo* `glassApps` -> Nivel 4; niveles 1 y 4 solo nombres exactos de `.exe`; boton *Restaurar predeterminados del Nivel 1*; alto acotado al area util con `Get-ZKFitDialogHeight`) y *Excluir ventana abierta* (1 clic a N1, N2 o N4; `Set-AppGlassLevel` con `glass`/`noGlass`/`untouched`). TEST 10e5.
- **Iconos más grandes que la barra:** se reducen.
- **Reloj de 3 líneas:** barra de al menos 48 px y fuera las claves `controlStyles*`/`resourceVariables*` del mod de reloj.
- **Esquinas:** como máximo 20 px.
- **Mods incompatibles:** `win11-accent-border` contra `invisible-borders`, y `start-button-replacer` contra `taskbar-start-button-colorizer`.
- **Paneles con texto:** tinte de al menos `#4D` / `TintOpacity` 0,3.
- **Tinte del cristal de `translucent-windows`:** opacidad mínima `B0` (`AccentBlurBehind` `B0232323`), impuesta en `Get-ZKTranslucentSettings` y en `Write-WindhawkModSettings` (`ConvertTo-ZKLegibleGlassTint`). Medido el 02/12/2026 con un fondo blanco detrás: `3A` 1,59:1, `90` 3,63:1, `A0` 4,33:1, `B0` 5,19:1. Herramienta: `tools\audit\glass-tint\Measure-TintWorstCase.ps1`.
- **Batería sobre barra transparente:** píldora (`backdrop`).
- **PNG en Menú Inicio o Explorador:** velo oscuro detrás.

Funciona igual con hashtables (asistente) y PSCustomObject (`config.json`). Ver §8.1.

### 5.3 Windhawk: reglas aprendidas

- **Mods con el Explorador cerrado.** `30-Windhawk.ps1` no escribe mods: los deja en `$global:ZKPendingMods` (`Installed`, `AddedFile`, `RestoreColors`, `Mods=[{Id, Enabled, Settings resueltos}]`). `Invoke-PendingWindhawkChanges` los aplica con el Explorador cerrado, después el pack de iconos (`Invoke-PendingIconChange` + `Clear-IconCache`) y luego `Restart-ShellHosts`. **Motivo:** escribir ~15 mods en caliente con una ventana del Explorador abierta lo tumbaba con `Exception Processing Message 0xc0000005 - Unexpected parameters`. En `-DryRun` se ejecutan en línea (solo imprimen).
- **`Write-WindhawkModSettings`** escribe **todos** los valores por defecto (`mod settings defaults --json`) más los deseados, para que no queden restos.
  - **Primero** omite, con aviso `[!!]`, las claves que la versión instalada del mod no declara. Para las listas se compara normalizando `[N]` a `[0]`.
  - **Después** quita las entradas vacías de lista por defecto (`controlStyles`, `themeResourceVariables`, `styleConstants`, `RuledPrograms`). **El orden importa**: al revés se perderían todos los estilos.
- **Booleanos:** se escriben como `0`/`1`.
- **`taskbar-clock-customization`:**
  - En Windows 11 `MiddleLine` no existe: las 3 líneas se logran con `%newline%` en `BottomLine` más `TimeStyle.LineHeight=11`, `DateStyle.LineHeight=11` y `TextSpacing=-2`.
  - `DataCollection.UpdateInterval` se da en segundos (1 o 2).
  - Este mod no tiene `controlStyles`, `MaxLines` ni `LineStackingStrategy`.
- **`lock-screen-clock-styler` 0.6** no admite fuente ni color (claves en §2.3).
- **`icon-resource-redirect`:** `iconTheme` para packs del catálogo o `redirectionResourcePaths[i].original/.redirect` para DLL propias. La detección de cambios compara `iconTheme` y la primera redirección.
- **`start-button-replacer`:** `images.imageSource`, `hoverImageSource`, `pressedImageSource`, `activatedImageSource` (con `%APPDATA%\ZK-Custom\orbs\…`), `images.iconSize`, `imageAnimation.gifPlayback`, `hoverEffects.hoverScale` y `hoverRotation`.
- **Ocultar Windhawk:** `Hide-Windhawk` ajusta `hideTrayIcon`, `dontAutoShowToolkit`, `disableToolkitHotkey` y `disableUpdateCheck`, y cierra el proceso de bandeja.

- **Reinicio serializado (`Restart-Explorer`, Core.psm1).** Fallo real investigado el 29/11/2026: los avisos *"Exception Processing Message 0xc0000005 - Unexpected parameters"* (System, ID 26; no son cierres: los cierres reales ID 1000 en `KERNELBASE.dll+0xb5fd0` son del 25/11) salieron SIEMPRE en un proceso de **ventana de carpeta** (`explorer.exe /factory,... -Embedding`) mientras los modulos de tema/cursores/fuentes cambiaban el sistema; ese proceso ademas se quedaba **colgado** y la consulta COM `Shell.Application.Windows()` se bloqueaba sin fin. No se pudo reproducir aislado (mensajes, transparencias y fuentes por separado: 0 avisos), asi que la mitigacion es estructural: `Install.ps1` cierra las ventanas de carpeta al empezar (`Close-ZKFolderWindows`, si toca tema/cursores/fuentes/mods) y las reabre al final; `Restart-Explorer` detiene `ZK-BatteryBar`, cierra **todos** los `explorer.exe` (y los que Windows relance por COM antes de cada mod), espera al compilador de Windhawk (`Wait-ZKWindhawkIdle`), lanza el Explorador, espera `Shell_TrayWnd` + 2500 ms (`Wait-ZKShellReady`) y solo entonces `SHChangeNotify`, la bateria y las carpetas. `Get-ZKOpenFolderPaths` consulta COM en un **proceso aparte que se mata a los 3 s** (un runspace no sirve: su hilo colgado impide cerrar PowerShell). `Clear-IconCache` ya no lanza `ie4uinit -show` con el Explorador cerrado.
- **Vigilancia y perfil seguro.** Tras el reinicio, `Test-ZKExplorerHealth` (Compat) revisa 10 s de eventos 1000/26 de `explorer.exe`; si el modulo con error es el DLL de un mod (`<id>_<ver>_<hash>.dll`), `Set-ZKSafeMode` lo desactiva y lo apunta en `cache\zk-safe-mode.json`; `Repair-ZKConfig -SafeModeMods` lo mantiene apagado y la cabecera del asistente lo avisa.
- **Red de seguridad del parche.** `Install-ZKTranslucentTextPatch` publica `cache\glass-status.json` (`patched` / `fallback-original` / `fallback-old-patch`); la cabecera del asistente muestra *"Cristal en modo seguro"* si no es `patched`. Con el mod original, `ConvertTo-ZKUnpatchedSafeSettings` degrada N2 -> sin cristal con colores y N3 -> sin intervencion. `Write-WindhawkModSettings` descarta estilos con XAML peligroso (`Test-ZKSafeStylerValue`: ObjectDataProvider, x:Class, x:Code, clr-namespace, Process...).
- **UpdateGuard** (`tools\Watch-WindowsUpdate.ps1`) guarda tambien la huella (version + SHA-256) del codigo original de Translucent Windows: si cambia Windows **o** el mod, reaplica parche + config.json y hace una comprobacion de salud de 5 s. `-Simulate` informa de los dos tipos de cambio.
- **Importacion de paquetes** (`Expand-ZKSafeArchive`): mide el tamaño descomprimido con `tar -tv` ANTES de extraer (limite 2048 MB / 20 000 entradas, tambien en comprimidos anidados: Zip Bomb), y copia el comprimido y extrae en carpetas temporales ASCII porque `tar.exe` no abre rutas con emoji/Unicode fuera de la pagina de codigos (fallo real: 0 archivos conservados); sin `tar`, extraccion .NET por nombre de archivo (sin rutas: Zip Slip imposible).
- **config.json corrupto** (`Read-ZKConfigSafe`, Core): el asistente aparta el archivo como `.corrupt-<fecha>` y recupera `cache\config.anterior.json` o el predeterminado (antes no abria).

### 5.4 Respaldos (`backups\<carpeta>\`)

| Archivo | Lo escribe | Restore hace |
|---|---|---|
| `*.reg` | `Backup-RegistryKey` (una vez por clave) | `reg import` |
| `missing-keys.txt` | Clave que no existía | La borra (solo HKCU y `PersonalizationCSP`) |
| `windhawk-before.zip` | `Backup-Windhawk` | `data import` (con el Explorador cerrado) |
| `windhawk-added-mods.txt` | Mods instalados en esta aplicación | `mod remove` |
| `created-files.txt` | `Register-CreatedFile` | Los borra |
| `notepadpp-config.*`, `folders-before.json`, `animated-set.txt`, `daynight-task.txt`, `battery-task.txt` | Módulos respectivos | Restauran o quitan |
| `install.log` | Transcript | — |

Una carpeta es **restaurable** si contiene alguno de esos marcadores (`Test-ZKRestorableBackup` en Restore y `Test-ZKRestorableBackupDir` en DeepClean).

### 5.5 Restablecer de fábrica (`Invoke-ZKFactoryReset`)

1. `Restore.ps1 -All -Force` → si el código no es 0, **aborta** (`Aborted=$true`) sin borrar nada.
2. Detiene `ZK-BatteryBar` y quita las tareas `ZK-Custom Bateria inalambrica` y `ZK-Custom-UpdateGuard`.
3. Borra `config.json` y vacía `cache\`, `backups\`, `assets\imported\` y `profiles\custom-themes\`. Borra `imported-catalog.json`. Escribe un `config.json` de fábrica completo (paleta Tokyo Night).
4. `Build-Catalog.ps1 -IndexOnly` → relanza el asistente si se pide.

**No borra:** `assets\thumbs\`, `assets\orbs\library\`, `profiles\vsthemes-netstate.json` ni `catalog\static\themes.json`.

---

## 6. VSThemes (vsthemes.org)

### 6.1 Política del sitio (motivo de todo el diseño)

- **Qué prohíbe su `robots.txt`:** `/*/page/` (paginación), `/dnew/` (descargas), `/*?` (parámetros) y `/go/`, entre otros.
- **Qué permite:** la página 1 de cada categoría, las fichas (`/en/<ruta>/<id>-<slug>.html`), `/uploads/` y los sitemaps.
- **Cómo se descarga de verdad:** mediante JavaScript (`data-download`) y `/dnew/<id>.html`, ambos prohibidos. Por eso **no hay descarga automática**: el usuario descarga en su navegador.
- **Qué servidores responden:**
  - El dominio principal solo responde a **Edge headless con `--disable-http2`**: con HTTP/2 da `ERR_HTTP2_PROTOCOL_ERROR`, y con `Invoke-WebRequest` se agota el tiempo o devuelve 429.
  - `play.vsthemes.org` (miniaturas de los listados) sí responde a `Invoke-WebRequest`.
- **Prohibido añadir:** `--disable-blink-features=AutomationControlled` u otras técnicas para ocultar el bot.

### 6.2 Funciones (`CatalogExpanderAgent.psm1`)

| Función | Papel |
|---|---|
| `Get-ZKVSThemesDom` | Edge headless (`--headless=new --disable-gpu --disable-http2 --no-first-run`, perfil temporal `%TEMP%\zk-vsthemes-edge`, `--dump-dom`). **Antes reserva hueco** (`Request-ZKVSThemesSlot`); sin hueco devuelve `Blocked=$true`. Detecta 429 o páginas vacías (`Limited`). |
| `Get-ZKVSThemesRobotsRules` / `Test-ZKRobotsAllowed` | `robots.txt` cacheado 7 días. Gana la regla más larga y, a igualdad, Allow. Admite `*` y `$`. |
| `ConvertFrom-ZKVSThemesListing` | Extrae fichas de un listado (`<a … class="shorty-img" title="…"><img src="…">`). Filtra navegación (login/about…), otras categorías, `startorb` en iconos, `winrar` e `ipack` (instaladores `.exe`). Parámetro `-Match` para rutas distintas de la base (sonidos: `/en/themes/sounds/`). |
| `ConvertFrom-ZKVSThemesSitemap` / `Import-ZKVSThemesSitemap` | `news_pages.xml`, `news_pages2.xml`, `news_pages3.xml` (cacheados 7 días). Clasifican por sección, usan `/en/<ruta>` y la imagen estable de `/uploads/`, y tienen tope por sección. |
| `Invoke-ZKVSThemesCrawl` | **Pasos:** comprueba la pausa → reglas de robots → página 1 de cada objetivo (`$script:ZKVstTargets`: startbtn `/en/icon/startorb/`, icons `/en/icons/` y `/en/icon/`, cursors, wallpaper, sounds, themes_ref; *live-wallpaper* devuelve una portada sin fichas) → miniaturas → sitemap → `Limit-ZKVSThemesSection` (120 por sección; **siempre conserva** tarjetas con payload nativo y de página 1) → escribe `vsthemes-index.json`. **Protecciones:** 3–5 s entre páginas; listado cacheado 24 h; tras 2 conexiones fallidas seguidas, `unreachable` y pausa; un 429 genera pausa. **Miniaturas:** como máximo 60 por sincronización y parada tras 3 fallos seguidos. **Al acabar:** devuelve resumen (`fetched`, `cached`, `thumbs`, `sitemapAdded`, `waitMessage`, `budgetUsed`/`budget`, `rateLimited`, `unreachable`). **Una sincronización nunca borra los packs importados.** |
| `Get-ZKVSThemesIndexItems` | Índice + `catalog\static\vsthemes-seed.json` (gana el índice por id). Solo fichas reales o payload nativo; nunca `winrar`/`ipack`. Sustituye `preview` por la miniatura local si existe (y guarda la remota en `previewRemote`). **Devuelve un array plano (sin coma unaria).** |
| `Save-ZKVSThemesThumb` / `Sync-ZKVSThemesThumbs` / `Get-ZKVSThemesThumbPath` | Miniaturas en `assets\thumbs\vsthemes\<id>.png` (480 px). `play.*` va por `Invoke-WebRequest` + WIC (WebP nativo); el dominio principal (`/uploads/`), por captura de Edge. |
| `Add-ZKVSThemesIndexItem` / `Set-ZKVSThemesIndexItemReady` | Inserta o actualiza tarjetas con payload nativo. |
| `Resolve-ZKVSThemesDownloadUrl` | Busca un enlace de comprimido directo **permitido** (https, `*.vsthemes.org`, robots). En la práctica devuelve `$null` por la política del sitio. |
| `Test-ZKArchiveSignature` | Firma `PK` / `Rar!` / `7z`. |
| `Expand-ZKSafeArchive` | `tar.exe`. Abre **hasta 2 niveles** de comprimidos anidados (`.zip .7z .rar .7tsp`). Lista blanca `.png .bmp .cur .ani .inf .ico .jpg .jpeg .mp4 .webm .wav .res`; el resto se borra, incluido el comprimido. Aplana nombres (añade sufijo `_xxxx` si se repiten). |
| `Ensure-ZKVSThemeItemReady` | Convierte un comprimido según la sección (§6.4). Devuelve `{Ready, Reason, Section, Payload, PurgedUnsafe, Meta}`. `-AssetsDir` (V2-009, por defecto `<Root>\assets`; vacío = error) es la raíz de todos los destinos: `imported\icons|cursors|wallpapers`, `sounds\imported`, `animated` y `orbs\library`. La extracción sigue en `cache\vsthemes\` y se borra en `finally`. |
| `Get-ZKUserDownloadsFolder` / `Find-ZKNewVSThemesDownload` | Carpeta real de Descargas (registro *User Shell Folders*). Comprimido nuevo terminado: ignora `.crdownload`, `.part` y `.tmp`; exige archivo no bloqueado y firma válida. |
| `Start-ZKCatalogSyncJob` | Runspace: packs de orbs locales → `Invoke-ZKVSThemesCrawl` → `Build-Catalog.ps1 -IndexOnly` → resumen (`OrbError` si falla la importación). `-IndexOutDir` lleva el índice a otra carpeta. `-OrbPacksDir` + `-OrbLibraryDir` (van juntas; vacías = error) llevan la importación de orbs a otras carpetas y pasan `-SkipOrbAssets` a `Build-Catalog.ps1` (sin orbs HD, sin purga, sin importar): así `-SelfTest` no toca `assets\orbs\` (V2-005). `Import-ZKOrbPacksFromFolder` acepta `-PacksDir`/`-LibraryDir` con la misma regla; `Import-ZKVSThemesOrbPack` y `Get-LibraryOrbItems` (solo lectura), `-LibraryDir` (V2-008). |

### 6.3 Flujo del usuario

1. **Clic en una tarjeta `vsthemes-pending`:** `Start-ZKVSThemeHydration` → `Start-ZKVSThemesDownloadWatcher` (anota los comprimidos existentes en Descargas) → abre la ficha → `$VstWatchTimer` durante 10 min.
2. **Al detectar el archivo:** lo copia a `cache\vsthemes\downloads\auto-*` → `Ensure-ZKVSThemeItemReady` en un runspace → `Complete-ZKVSThemeResult`.
3. **Si todo va bien:** la tarjeta pasa a payload nativo, se guarda en el índice (`Set-ZKVSThemesIndexItemReady`) y queda elegida.
4. **Importación manual:** *Ajustes* → «Importar paquete descargado de VSThemes…» (`Import-ZKVSThemesArchive`) → `Add-ZKVSThemesIndexItem` con id `vst-local-<sección>-<slug>`.
5. **Orbs:** van a «Mis orbs» y la sección se recarga.

### 6.4 Conversión por sección

- **`startbtn`** — `Import-ZKVSThemesOrbPack`:
  1. **Duplicados:** agrupa por nombre limpio (sin sufijo `_xxxx`) y conserva la imagen más grande (packs con LARGE/SMALL o x16/x24).
  2. **Formato:** `.bmp` → PNG transparente; después `Test-ZKOrbImageValid` (cuadrado 1:1 ±5 % con al menos 12 % de alfa, o tira de 3 estados con `Test-ZKOrbStripShape`: alto ≥ 1,4 × ancho y relación ancho/alto de cada estado entre 0,55 y 2,2, lo que cubre 54x162, 64x192, 55x120, 55x90, 36x162 y 48x162).
  3. **Estados:** `ConvertTo-OrbSet` genera `normal`, `-hover` y `-pressed` (256 px).
  4. **Destino:** `assets\orbs\library\<Pack>\` + `_pack.json`. El modo es `MulticolorFamily` (2–24 orbs con colores en el nombre o pack de «colors/pack/edition») o `MegaPack`.
  5. **Sin orbs válidos:** `Ready=$false` con el motivo de la primera imagen rechazada.
- **`icons`:**
  - **Con `.ico`:** `Build-ZKIconPackDll` compila una DLL de recursos (`csc.exe /target:library` + `UpdateResource`, ids estándar 3, 4, 8, 15, 31, 32, 109, 184, 113, 200+). Se redirige `System32\shell32.dll`.
  - **Pack 7tsp (`.res`):** `Build-ZKIconDllsFrom7tsp`. Para cada `<archivo>.dll|exe[.mun].res` lee las entradas con `Read-ZKResFile`, filtra RT_ICON (3) y RT_GROUP_ICON (14), escribe un `.res` filtrado con `Write-ZKResFile` y lo compila con **`csc.exe /win32res`**. `UpdateResource` falla con `ERROR_INVALID_DATA` (13) en packs de decenas de MB.
  - **Payload:** `icon-dll` con `redirects=[{original, redirect}]`. El original es `System32\<archivo>` (o `C:\Windows\<archivo>` para `explorer.exe`, `regedit.exe`, `notepad.exe` y `hh.exe`).
- **`cursors`:** copia `.cur/.ani/.inf` a `assets\imported\cursors\<slug>`. Si no hay `.inf`, genera `zk-auto.inf`. Payload `cursor-local`.
- **`sounds`:** normaliza los `.wav` a `assets\sounds\imported\<slug>`. Payload `sounds` (`scheme = <slug>`). Sin ningún `.wav` no hay payload: `Ready = $false` con motivo y sin carpeta vacía (BUG-011). `Test-ZKCatalogItemValid` rechaza una tarjeta de sonidos cuyo `scheme` no sea fijo (`none`, `cyber-hud`, `console`, `minimal`, `retro`) y no tenga ningún `.wav` en esa carpeta. El probador usa `apply.scheme` de la tarjeta (`Get-ZKSoundSchemeOfCard`), no el id guardado en `selections.sounds`.
- **`animated`:** vídeo a `assets\animated\`. Payload `animated` (style `video`).
- **Por defecto (`wallpaper`):** imagen a `assets\imported\wallpapers\`. Payload `wallpaper-local`.

### 6.5 Control de solicitudes (presupuesto y pausa)

- **Estado:** `profiles\vsthemes-netstate.json` (`day`, `used`, `budget`, `failLevel`, `cooldownUntil`, `reason`). Sobrevive a limpiar la caché y al reinicio de fábrica.
- **`Request-ZKVSThemesSlot`:** cuenta **todas** las solicitudes (listados, robots, sitemaps, miniaturas, fichas y descargas). Devuelve `$false` durante una pausa o con el presupuesto del día agotado (`used >= budget`; `used` se reinicia cada día).
- **`Register-ZKVSThemesNetEvent`:**
  - **`ok`** (sincronización con descargas y sin fallos): `failLevel=0`, sin pausa, `budget += 25` (máximo 300).
  - **`limited` (429) o `timeout`:**
    - **Pausa** según `failLevel`: 1 h → 6 h → 24 h → 72 h, o el `Retry-After` si es mayor. Después, `failLevel++`.
    - **Presupuesto:** si `used >= 20`, `budget = max(40, min(budget, used))`, es decir, el límite real observado.
  - **El presupuesto inicial es 150.**
- **`Get-ZKVSThemesWait`:** devuelve `{Until, Reason: 429|timeout|budget, Message}` o `$null`. Alimenta el aviso de la cabecera (`Update-WindhawkStatus`), la barra de estado y `Test-ZKVSThemesAutoSyncNeeded` (que devuelve falso durante una pausa).
- **Ámbito de la raíz:** `Get-ZKVSThemesNetStatePath -Root` fija la raíz del módulo (`$script:ZKVstNetRoot`). **Las pruebas que usan otra raíz deben restaurarla al terminar.**

---

## 7. Temas generados (`ThemeComposerAgent.psm1`)

- **`Invoke-ZKComposeThemeCore`** (base de todo):
  1. Combina `LockedSelections` (semillas o arquetipo) con la intención (`Resolve-SearchIntent`: polaridad, acabado glass/mica/solid, color objetivo y ánimos) y los resultados de `Invoke-ZKSmartSearch`.
  2. Elige paleta, estilos de Windhawk (preferencias por acabado), iconos, cursores, fuente, reloj, reloj de bloqueo, orb, etc.
  3. Valida la compatibilidad (`Invoke-ZKThemeCompatValidation`) y el contraste WCAG (≥ 4,5:1).
  4. Genera la miniatura y guarda (salvo `-DoNotSave`) en `profiles\custom-themes\theme-<yyyyMMdd-HHmmss>-<slug>.json` + `manifest.json` (**formato de fecha `HHmmss`**; antes `HHMMSS` metía el mes).
- **Recursos propios del usuario:** `Get-ZKUserOwnedCandidates` recoge «Mis orbs» (incluidos los packs; el color se toma de normal, hover o pressed con `Get-ZKImageAccentHex`, que ignora negro, blanco, gris y transparencia; los neutros no se eligen por color) y los packs de VSThemes con payload nativo (iconos, cursores y fondos). `$pickOwned` elige el más cercano (distancia RGB ≤ 170 al primario o secundario). Queda registrado en `agentReport.ownedUsed`.
- **Modos:**
  - `New-ZKThemeFromSelections` / `New-ZKThemeFromPrompt`.
  - `Start-ZKThemeComposerJob -Mode from-prompt|from-selections` (en runspace).
  - `Start-ZKThemeBatchJob -Count 6` (lee los 8 arquetipos de `extreme-archetypes.json`).
  - `ConvertFrom-ZKVSThemeToWindhawk` (traduce fichas de `themes_ref` a un tema nativo).
- **Temas oficiales:** `Hide-ZKOfficialTheme` / `Restore-ZKOfficialThemes` usan `profiles\hidden-official-themes.json`. **`themes.json` nunca se escribe.**

---

## 8. Trampas de PowerShell 5.1 ya pagadas (no repetir)

1. **`ConvertTo-Hashtable` y diccionarios.** `$hash.PSObject.Properties` expone las claves **con valor `$null`**. Como `Resolve-ZKModPaletteTokens` devuelve `[ordered]`, todos los mods llegaban vacíos a Windhawk (`Setting 'theme' is declared as a string; got null`, 13 mods fallando en cada aplicación). Ahora, si es `IDictionary`, copia las entradas (TEST 12g). La misma trampa afecta a cualquier `foreach ($p in $x.PSObject.Properties)`: comprueba antes `-is [Collections.IDictionary]`.
2. **`@($lista)` sobre `List[object]`** puede lanzar «Los tipos de argumentos no coinciden». Usa `$lista.ToArray()` o itera la lista directamente.
3. **`OrderedDictionary` con clave entera** hace búsqueda **por posición**. Usa claves de texto (`'k_' + valor`).
4. **`ConvertFrom-Json` de un array** puede envolverlo en otro. Para serializar, `ConvertTo-Json -InputObject $arr`. Devolver `, $array` desde una función y luego hacer `@(...)` en quien llama da un array **anidado**.
5. **Dot-source de módulos con `param($Config, $Root)`** (por ejemplo `22-Sounds.ps1`, `40-Cursors.ps1`): pasa siempre `-Config $null -Root $Root`, o pisarás `$Root` del llamador. `62-Animated.ps1` **se ejecuta al cargarse**: para probar `Get-LivelyCu`, extrae la función del AST.
6. **Recursión:** dentro de `Get-StepItems` no llames a `Get-CurrentSel` (que vuelve a pedir la sección) → «desbordamiento de la profundidad de llamada». Usa `Get-Palette $null`.
7. **Variables con `:` en cadenas:** `"$var: texto"` es un error de sintaxis; usa `"$($var): texto"` o `${var}`.
8. **Cultura española:** formatea decimales para XAML con `InvariantCulture`. Las fechas de `Get-Date` salen en formato local: para comparar, usa `ToString('o')` y `TryParse`.
9. **Colores WPF:** siempre `ConvertTo-ZKSafeColor` / `ConvertTo-ZKSafeBrush` (o `B`, `UiB`). Nunca `ColorConverter` sobre texto no validado (TEST 10d con 9 entradas inválidas).
10. **Bloqueo de archivos por WPF:** escribe los PNG con `MemoryStream` → `WriteAllBytes`.
11. **`Compress-Archive`** falla en consolas sin interfaz: usa `[IO.Compression.ZipFile]`.
12. **Ámbitos:** los *scriptblocks* de eventos WPF ven las funciones del script; los runspaces **no**. `GetNewClosure()` rompe el acceso a las funciones del script: pasa contexto por argumento (`Start-ZKUiJob … $Context`).
13. **Rutas de miniaturas locales:** `Resolve-Img` une rutas no-URL con `catalog\`. Para `assets\…` usa `..\assets\…` (`Get-ZKCatalogRelPath`).
14. **Políticas de ejecución:** `powershell.exe -Command` lanzado desde Bash puede tener prohibida la carga de módulos. Usa la herramienta PowerShell o `-ExecutionPolicy Bypass -File`.
15. **Python como editor:** usa cadenas *raw* o el editor de archivos. `\v`, `\b` y `\a` se convirtieron en caracteres de control (0x0B, 0x08, 0x07) dentro de rutas y regex.

---

## 9. Pruebas

### 9.1 `Wizard.ps1 -SelfTest` (15 suites, aisladas en `cache\selftest\`)

Parámetros de `Wizard.ps1`: solo `-SelfTest`, `-Golden <carpeta>` y `-ConfigPath`. **Las capturas visuales se hacen únicamente con `-Golden`** (`tests\golden\Invoke-ZKGolden.ps1`). El modo antiguo `-Snapshot` se retiró en V2-003. La suite visual (`tests\visual`) se retiró en V2-004: `Capture-ZKWindowBitmap` usaba `PrintWindow` sin composición DWM, dando PASS con ventanas visualmente rotas. Las pruebas de composición están en `tests\thirdparty`. De sus 7 checks: #5 (`Repair-ZKConfig -LowResources`) ya estaba en SelfTest (TEST 1c); #3 (altura barra de tareas), #4 (exclusión mutua orbs) y #6 (cierres `explorer.exe`) eran de escritorio en tiempo real y no son unit-testables; #1-#2 (app sintética WCAG) y #7 (`-RealApps`) dependían de la captura defectuosa.

Cualquier argumento que `Wizard.ps1` no reconozca sale con código 1 y un mensaje que lo nombra; sin `-SelfTest`, también con un cuadro de diálogo, porque `ZK-Custom.exe` abre el asistente con la ventana oculta y le reenvía sus argumentos. Lo comprueba la suite Unit del banco rápido.

| Test | Cubre |
|---|---|
| 1 | `Compat.psm1`: píldora de batería, velo del Menú Inicio, Bajos recursos. |
| 2 | `SearchAgents.psm1`: intención, búsqueda global y por sección en paralelo. |
| 3 | `ThemeComposerAgent.psm1`: temas aditivos, WCAG, `themes.json` intacto, autoguardado aislado. |
| 4 | Catálogos (32 paletas, 22 temas), ocultar y restaurar oficiales, Bajos recursos. |
| 5 | Auditoría: 0 duplicados, 0 tarjetas inválidas, `agent-sources.json`, 8 arquetipos, plantillas Lively, sonidos, UpdateGuard `-Simulate`. |
| 6 | Sincronización asíncrona aislada en `$env:TEMP` (índice y orbs: `.zip` con `zk-selftest-probe-orb.png` + `.bat` descartado; 6a2 comprueba que `assets\orbs\library\` real no cambia) + lista blanca, orbs 1:1/1:3 + BMP, reloj de 3 líneas + 48 px, Menú Inicio en 2 pestañas, familias. |
| 7 | 0 DeviantArt, 16 orbs HD, `ConvertTo-ZKSafeBrush`, DeepClean `-DryRun` + fábrica `-DryRun`. |
| 8 | Vistas previas de fuentes, familias por sección, 14 relojes de bloqueo, colores del reloj, WAV al 90 % + packs de sonido (8e en `zk-selftest-imp-8e-*`). |
| 9 | VSThemes: `.ico` → DLL (9a en `zk-selftest-imp-9a-*`), auto-`.inf` (9b en `zk-selftest-imp-9b-*`), orbs multicolor/MegaPack (9c, en una biblioteca temporal `zk-selftest-orblib-9c-*`: `_pack.json` y 3 estados por orb), traductor de temas. |
| 10 | Casos límite: Restore `-All/-Force`, sin conexión, rutas inexistentes, colores inválidos, Compat con hashtable, limpieza segura, 0 binarios, BOM y sintaxis, 0 tarjetas muertas. |
| 11 | Autoguardado y backups reales intactos (hash), 0 comandos o botones muertos, robots + listado + semilla, orbs ±5 %, Asistente IA, 6 sugerencias de 8 arquetipos, batería. |
| 12 | Tiras StartIsBack/Win7/Win10, packs en «Mis orbs» (12b, `Get-LibraryOrbItems -LibraryDir` sobre `zk-selftest-orblib-12b-*`), 7tsp `.res` → DLL (12c en `zk-selftest-imp-12c-*`), sitemap, miniaturas persistentes, previa de fondos animados, Asistente IA, `ConvertTo-Hashtable` (12g), protección de datos (12h: purga, sincronización sin red, DeepClean), detección de descargas. |
| 13 | Presupuesto y pausa de VSThemes, aviso, sincronización diaria. |
| 14 | Mods con el Explorador cerrado, ajustes no declarados, lockclock 0.6, Lively 2.x, recursos propios en temas generados. |
| 15 | Accesos directos: icono y destino de una ruta antigua reparados, AppUserModelID, idempotencia, `.lnk` ajenos intactos, botón y reparación al abrir. |
| 18 | Guarda final: `catalog\generated\` con los mismos SHA-256 que al arrancar. |
| 19 | `config.example.json` válido y con las mismas claves que `New-ZKDefaultConfig` (V2-002). |
| 20 | Guarda final: `assets\orbs\packs\` (V2-005), `assets\orbs\library\` (V2-008), `assets\imported\` y `assets\sounds\imported\` (V2-009) conservan su estado inicial (`NO_EXISTE` / `VACIA` / mismas rutas relativas, subcarpetas y SHA-256, `Get-ZKGeneratedFingerprint -Dir`). El fallo dice cuál cambió. |

### 9.2 Contrato de verificación (antes de cada commit)

```powershell
# 1) BOM + sintaxis + caracteres de control en todos los scripts
$r = (Get-Location).Path
Get-ChildItem $r -Recurse -Include *.ps1,*.psm1 -File | ? { $_.FullName -notmatch '\\(backups|cache)\\' } | % {
  $b=[IO.File]::ReadAllBytes($_.FullName); $e=$null; [void][Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$null,[ref]$e)
  if (-not ($b[0] -eq 0xEF -and $b[1] -eq 0xBB) -or $e.Count -or [regex]::IsMatch([IO.File]::ReadAllText($_.FullName),'[\x00-\x08\x0B\x0C\x0E-\x1F]')) { $_.FullName } }
# 2) Pruebas
powershell -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest      # ExitCode 0, 15 [PASS]
.\Install.cmd -DryRun                                                      # ExitCode 0, backups\ sin cambios
# 3) Si se tocó el catálogo o las fuentes
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-Catalog.ps1
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-FontPreviews.ps1
# 4) Si se tocó el monitor de batería
powershell -ExecutionPolicy Bypass -File .\tools\battery\Build-BatteryBar.ps1   # o compilar a otro nombre y renombrar
```

**Simulación de Windhawk sin aplicar.** Para cada mod de una config, `Resolve-ZKModPaletteTokens` + `ConvertTo-Hashtable` comparado con `windhawk-cli mod settings defaults <id> --json` permite detectar valores `$null` o tipos incorrectos antes de que el usuario pulse Aplicar.

---


### 9.x Pruebas reales en el PC (ademas de `-SelfTest`)

| Herramienta | Que mide | Requisitos |
|---|---|---|
| `tools\Test-ModPatchCompile.ps1` | El parche de Translucent Windows compila (x64 y x86, solo sintaxis, sin instalar). | Windhawk instalado |
 monitor con otro DPI, barra/mods/recursos, pasada real de Bajos recursos y vuelta. | Admin |
| `tools\audit\Invoke-ZKTotalTestBench.ps1` | Wrapper de compatibilidad: delega en `tests\Invoke-ZKTestBench.ps1`. La suite visual se retiró en V2-004 (las pruebas de composición las hace `tests\thirdparty`). |  |
| `tests\Invoke-ZKTestBench.ps1` | Banco rápido (Unit, Security, Concurrency, Rollback) con guarda SHA-256 de datos reales. `-Golden` (V2-001) ejecuta `tests\golden\Invoke-ZKGolden.ps1 -ResultJson` en otro proceso (`-GoldenOnly` filtra vistas; sin `-Update`): fila de resumen `Golden` en PASS solo con ExitCode 0, JSON nuevo y válido, 0 cambios y 0 avisos, más una fila FAIL por vista distinta de PASS; sección propia en el informe. Informes `last-run.csv`, `REPORT-PENDIENTES-1A1.md` y `golden-results.json` en `-ReportDir` (por defecto `cache\testbench\`, fuera de Git). | `-STA` |

| `tools\audit\Test-ZKCatalogThemes.ps1` + `Watch-ZKDebugOutput.ps1` + `Read-ZKCatalogThemeAudit.ps1` | Barrido de los 118 temas de serie de los estilos (43 rondas, ~40 min): captura `OutputDebugString` de Windhawk (un solo escuchador DBWIN a la vez) y genera `catalog\generated\styler-xaml-errors.json`, que Wizard usa para la etiqueta «⚠ Errores XAML». Restaura los ajustes exactos de los 5 mods. | Admin para el barrido; escuchador sin elevar |
| `tools\audit\Invoke-ZKExplorerPopupRepro.ps1` | Reproduce el aviso `0xc0000005` de las ventanas de carpeta (rondas, `-DisableMods` para bisección). | Admin |
| `tools\audit\Test-ZKInstallers.ps1` | Abre instaladores NSIS/Inno oficiales (firma comprobada) solo hasta la primera página y mide el contraste. **Nunca envía teclas.** | Admin |
| `tools\audit\Set-ZKMonitorScale.ps1` | Cambia la escala de un monitor en vivo (pruebas a 150 %) y la devuelve. | — |

**Lecciones de la auditoría 1 a 1 (30/11/2026):**
- **`0xc0000005` «Unexpected parameters».** Lo causaba `Send-SettingChange`: PowerShell convierte `$null` en `""` al pasarlo a un parámetro `string` de .NET, así que `WM_FONTCHANGE`/`WM_SYSCOLORCHANGE` salían con `lParam` no nulo. Sin área se usa `SendMessageTimeoutNull` (`IntPtr.Zero`). No vuelvas a pasar `$null` a parámetros `string` de P/Invoke.
- **Parche zk11.** Incluye la caché de tema por DPI (`g_zkThemeCaches[8]`; todo o nada) y detecta los instaladores NSIS por la sección `.ndata`. NSIS e Inno van al nivel 2.
- **UpdateGuard.** No actualiza `translucent-windows` (versión fijada) y guarda su huella.

**Lecciones del 02/12/2026 (fallos visuales sin quitar el efecto):**
> **Superado en v1.0.1 (zk20/zk21, BUG-005 a BUG-008):** este registro se conserva como historia. Hoy, fuera de la lista blanca `glassApps` todo va con solo marco nativo; un `#32770` o `TkTopLevel` solo lleva cristal si su fondo pintado es oscuro, y los diálogos de archivo (con la vista del Explorador incrustada) quedan siempre opacos. Los diálogos de los navegadores ya no dependen del tinte `B0`: son opacos. Ver §5 (`translucent-windows`).
- **Regla del usuario: nunca se arregla la lectura quitando el cristal.** zk12 (sin instalar) degradaba todos los `#32770` a solo marco, MediaCreationTool y el instalador de Windows a N4 y Rufus a N2. **zk13** lo revierte: `#32770` con cristal completo, instalador/MCT en N3 y Rufus en N1. Conserva el soporte de comodines de `ZkUntouchedApps`. Prueba unitaria 7 de `tests\unit`.
- **La causa real era el tinte (`3A`, 23 %)** sobre fondos claros: un vídeo de YouTube detrás, Lively, etc. Con `B0` y medido en real, Rufus inactivo sobre un vídeo claro da 5,5-7,1:1 y el «Guardar como» de Opera GX/Edge da 4,8:1 sobre página blanca.
- **zk14:** el nivel 3 también recompone los botones (`BS_PUSHBUTTON/DEFPUSHBUTTON`, casillas, opciones, `BS_GROUPBOX`). Los botones de opción de MediaCreationTool/SetupHost salían emborronados y Atrás/Siguiente apagados; ahora miden 8,5-11,9:1 con cristal.
- **zk15 (Panel de control):** en la build 26300 el lateral, el título y «Organizar» usan el fondo DirectUI de tipo 1 (`cp_hub_frame`), y el mod solo oscurecía el tipo 4: el lateral salía blanco. El parche oscurece 1 y 4 y la página queda sobre cristal. **Una ventana abierta mientras se recarga el mod pierde esos elementos** (no se pintan): tras instalar el parche hay que reabrir las ventanas del Panel de control.
- **Navegadores:** `ThemeBackground=1` deja el texto de los `<input>` de las webs blanco sobre blanco (medido en Edge). Se mantienen en 0, y sus diálogos nativos se leen gracias al tinte `B0`.
- **Pruebas visuales con el usuario delante:** sus ventanas tapan las de prueba. Mide sin traer nada al frente (`DwmGetWindowAttribute` + `CopyFromScreen`) y nunca envíes teclas sin comprobar que la ventana activa es tuya.
- **`Restore.ps1 -WhatIf`.** Simula sin cambios. La selección automática ignora copias con `-prueba|-parche|-selftest|-test`, así que las pruebas nunca deben dejar copias en `backups\` con otro nombre.

Todas escriben solo en `cache\selftest\` o `cache\testbench-sandbox\` y comprueban al final que `profiles\autosave-anterior.json` y `backups\*-aplicar` no cambiaron. Metrica de texto: fondo = luminancia mediana; tinta = pixeles a mas de 0,15 del fondo; contraste WCAG >= 4,5:1 (un texto emborronado x2 da 4,35:1 y falla).

## 10. Limitaciones conocidas y pendientes

- **Descargas de VSThemes:** solo manuales (lo impone el sitio). El vigilante de Descargas y la importación cubren el flujo.
- **Orbs:** no se importan `.gif` animados, `.ico` ni `.webp` (la lista blanca de extracción y el importador solo aceptan `.png`/`.bmp`).
- **Reloj de bloqueo:** sin fuente ni color propios mientras el mod no los soporte.
- **Monitor de batería:** si corre elevado, recompilarlo exige una consola de administrador (o el truco de renombrar, §2.4).
- **Fondos animados de VSThemes:** `live-wallpaper/` no expone fichas en su página 1. Los fondos animados del usuario llegan por vídeo propio o importación.
- **Cristal, promoción de familias (resuelto en zk22, V2-007):** un diálogo de archivo que pintaba su fondo oscuro **antes** de montar la vista del Explorador (`DUIViewWndClassName`/`SHELLDLL_DefView`) se promovía a cristal en el primer tick y no volvía atrás. Reproducido con el objetivo `late-shell-dialog` de la batería (fixture `ZKLateShellDialog.cs`: `#32770` oscuro con un hijo `SHELLDLL_DefView` a los ~600 ms; `ZK.FamilyGlass` 1 -> 2 a los 400 ms): con zk21 interior translúcido (47 por canal), con zk22 opaco (0). zk22: promoción con 2 muestras oscuras seguidas y vigilancia hasta los ~6 s; si aparece la vista, `ZkDemoteFamily` (estado 3 definitivo, solo `#32770`).
- **Interfaz real:** el SelfTest construye la interfaz pero no hace clics. Los cambios visuales (Asistente IA, panel de orbs, avisos) deben probarse a mano.
