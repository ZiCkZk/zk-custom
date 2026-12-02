# ZK-Custom · Banco de pruebas total · Informe y pendientes «1 a 1»

Fecha: 30/11/2026 · Equipo real: Windows 11 compilación 26300, 3 monitores (2560×1440 al 100 % principal, 2560×1600 al **125 %**, 1920×1080 al 100 %), Windhawk 2.0.0-alpha.8, Translucent Windows 1.8.2 + parche ZK `1.8.2-zk9`.

Herramienta: `tools\audit\Invoke-ZKTotalTestBench.ps1 -Visual` (como administrador). Resultados en `tools\audit\last-run.csv`; capturas de la suite visual en `cache\selftest\visual\<fecha>\`.

---

## 1. Resumen de pruebas ejecutadas

| | Cantidad |
|---|---|
| Pruebas en la pasada final (`-Visual`, elevada) | **114** |
| `[PASS]` | **111** |
| `[FAIL]` | **1**: la expectativa de la propia prueba `/json-html` estaba mal; corregida después (ver §3, último bloque) |
| `[PEND]` en esta pasada | **2** (DPI de la caché del mod, registros XAML) |
| Fallos del **producto** encontrados y corregidos automáticamente (`FAIL` → `PASS`) | **15** |
| Fallos del **banco de pruebas** encontrados y corregidos (no eran del producto) | **7** |
| Pasada de cierre sin `-Visual` (tras todas las correcciones) | **76 pruebas: 74 PASS, 0 FAIL, 2 PEND** |
| Pendientes 1 a 1 (no viables automáticamente) | **8** (§4) |

Aislamiento comprobado en cada pasada: `profiles\autosave-anterior.json` con el mismo SHA-256 al empezar y al terminar (`0939005AA65CBEA5…`), las 15 carpetas `backups\*-aplicar` intactas y `cache\testbench-sandbox\` borrado al terminar.

Las 5 baterías:
- **1. Visual y Explorador:** estabilidad, ventanas por nivel, DPI, barra, mods, recursos y Bajos recursos real.
- **2. Fuzzing:** config.json corrupto con 6 variantes, rutas trampa, `.inf`, orbs, `.wav`, pincel WPF, AST y BOM de 58 archivos.
- **3. Concurrencia y GDI+.**
- **4. Seguridad y red:** Zip Slip, Zip Bomb, binarios, inyección, UNC, XAML, servidor HTTP local con 429/500/cuelgue/HTML.
- **5. Recuperación y UpdateGuard.**

---

## 2. Diagnóstico del error `0xc0000005` en `explorer.exe`

**Qué dice el Visor de eventos de este equipo:**
- **Cierres reales** (`Application`, ID 1000, `explorer.exe`): 6, todos el **25/11/2026**, con módulo `KERNELBASE.dll` versión 10.0.26100.9818 y desplazamiento `0x00000000000b5fd0`. Ese desplazamiento es el punto genérico desde el que se relanza una excepción; el culpable está más arriba en la pila y el evento no lo registra. **0 cierres en las últimas 48 h.**
- **Avisos** «Exception Processing Message 0xc0000005 – Unexpected parameters» (`System`, ID 26): 11 en total, el último el 29/11 a las 23:49:58. No cierran el Explorador: son excepciones capturadas al procesar un mensaje de ventana, y por eso Windows no guarda volcado ni módulo.

**Patrón encontrado** (cruzando horas con las aplicaciones de ZK-Custom):
- Todos los avisos recientes coinciden con **aplicaciones completas** (28/11 00:18, 29/11 21:18, 21:55 y 23:49).
- Salen **siempre en una ventana de carpeta** («Downloads», «Este equipo»…), que vive en su propio proceso `explorer.exe /factory,{75dff2b7…} -Embedding`.
- Ocurren **antes** del reinicio del Explorador, mientras los módulos de tema, cursores y fuentes cambian el sistema.
- El proceso de esa ventana **se quedaba colgado**, y entonces `Shell.Application.Windows()` bloqueaba el reinicio de ZK-Custom indefinidamente. Reproducido en vivo el 29/11 a las 23:50: la aplicación de Bajos recursos quedó parada más de 4 minutos.

**Medidas aplicadas:**
1. **`Close-ZKFolderWindows`:** al empezar una aplicación que toca tema, cursores, fuentes o mods, se anotan las carpetas abiertas y se cierran solo los procesos de ventana de carpeta (`/factory`). Se reabren al final.
2. **`Restart-Explorer` serializado:**
   - Detiene `ZK-BatteryBar` y cierra todos los `explorer.exe`, también los que Windows relance por COM antes de cada mod.
   - Espera a que termine el compilador de Windhawk antes de lanzar el Explorador.
   - Espera a que exista `Shell_TrayWnd` y añade 2500 ms; solo entonces hace `SHChangeNotify`, relanza la batería y reabre las carpetas.
3. **`Get-ZKOpenFolderPaths`:** la consulta COM se hace en un proceso aparte que se mata a los 3 s. Un runspace no basta: su hilo colgado impedía cerrar PowerShell.
4. **`Clear-IconCache`** ya no lanza `ie4uinit -show` con el Explorador cerrado, porque podía relanzar un `explorer.exe` a mitad de la escritura de mods.
5. **`Test-ZKExplorerHealth`** vigila 10 s después de cada aplicación. Si el módulo con error es el DLL de un mod, ese mod pasa a perfil seguro (`cache\zk-safe-mode.json`).

**Resultado medido después de las medidas:** 6 ciclos de aplicación con una carpeta abierta y 4 aplicaciones completas reales (2 en Bajos recursos y 2 de vuelta): **0 cierres y 0 avisos.** El módulo exacto del aviso sigue sin identificar (pendiente P1).

---

## 3. Fallos corregidos automáticamente (evidencia `FAIL` → `PASS`)

| # | Fallo (producto) | Evidencia antes | Corrección | Después |
|---|---|---|---|---|
| 1 | `Restart-Explorer` colgado indefinidamente | Bajos recursos: `Install.ps1` ExitCode −1 (detenido tras más de 4 min) | Consulta COM en proceso con límite de 3 s | Bajos recursos ExitCode 0 (×2) |
| 2 | Aviso 0xc0000005 durante una aplicación | 1 aviso a las 23:49:58 | `Close-ZKFolderWindows` + reinicio serializado | 0 avisos en 4 aplicaciones completas |
| 3 | Importar paquetes con emoji o Unicode en la ruta | 0 archivos conservados | Copia y extracción en rutas temporales ASCII; vía .NET sin `tar` | Conservados: 1, sin fugas |
| 4 | Zip Bomb sin límite | `Expand-ZKSafeArchive` extraía todo | Tamaño medido con `tar -tv` antes de extraer (2048 MB / 20 000 entradas, también en anidados) | 300 MB rechazados; 0 MB escritos |
| 5 | Descarga de vsthemes.org con ZK-Custom elevado | 429 → vacío en 0,1 s (Edge sin interfaz no arranca elevado; se contaba como «sin respuesta») | Vía alternativa .NET HTTP/1.1 con detección de 429 | 429 detectado en 0,2 s; cuelgue cortado a los 30 s |
| 6 | Estado de red bloqueado por otro proceso | Excepción en `WriteAllText` | 5 reintentos + estado en memoria | Sin excepción; la pausa se respeta |
| 7 | Rutas externas con `-Path` (los `[ ]` son comodines) | 12 usos | `-LiteralPath` | 0 |
| 8 | Objetos GDI+ sin `Dispose` en `finally` | 26 de 38 | `try/finally` en OrbPremium, ThemeComposerAgent y Build-Font/Icon/CursorPreviews | 38/38 liberados |
| 9 | El asistente no abría con `config.json` corrupto | `Read-Json` sin protección | `Read-ZKConfigSafe`: aparta `.corrupt-<fecha>` y recupera la versión anterior o la predeterminada | Recupera |
| 10 | XAML peligroso en estilos importados | Sin filtro | `Test-ZKSafeStylerValue` / `ConvertTo-ZKSafeStylerSettings` antes de escribir en Windhawk | 4/4 rechazados, el legítimo aceptado |
| 11 | La cabecera no avisaba si el cristal estaba en modo seguro | No existía el estado | `cache\glass-status.json` + aviso en la cabecera | `patched 1.8.2-zk9` |
| 12 | UpdateGuard ciego a actualizaciones del mod | Solo miraba `CurrentBuild`/`UBR` | Huella (versión + SHA-256) del mod + salud de 5 s | Detecta los dos cambios |
| 13 | Editor del Registro y herramientas clásicas | Sin nivel propio | Matriz de 4 niveles (Solo marco Glass, Arreglo de texto, Sin intervención) | Registro 17,2:1; msiexec 7,7:1 |
| 14 | Mensaje de Compat obsoleto | «Sin Cristal (con colores)» | Texto por niveles | — |
| 15 | Servidor colgado: espera duplicada | `/hang` tardaba 60 s (Edge 30 s + vía alternativa 30 s) | La vía alternativa no se usa si Edge agotó el tiempo | 30 s |

Fallos del **banco** (no del producto), corregidos y documentados:
- **Métrica de contraste:** el texto escaso del Editor del Registro (0,3 % de la ventana) daba 2,79:1 cuando la captura se lee bien. Ahora da 15,9:1, y un texto emborronado ×2 sigue fallando con 4,35:1.
- **`$true -eq 'PEND'`:** PowerShell lo da por verdadero, y todas las pruebas aprobadas salían como PEND.
- **`$r` y `$R` son la misma variable:** la lista de resultados se machacaba y el banco devolvía ExitCode 0 con el resumen vacío.
- **Dependencias del pincel WPF sin cargar.**
- **Recorrido de `cache\`:** más de 10 minutos; ahora unos 37 s sin la parte visual.
- **Límite de 8 s para Edge y expectativa de `/json-html`:** la página corta se rechaza a propósito.
- **Copias `.reg` en `cache\`:** la suite visual dejaba en `cache\selftest\visual\` las copias `.reg` de sus aplicaciones de prueba, que la regla 3 prohíbe y que detectó el SelfTest (TEST 10g). Ahora la suite las borra al terminar y el banco lo comprueba (regla 3 → 0 archivos).

---

## 4. Pendientes «1 a 1» (no viables automáticamente), de mayor a menor impacto

### P1 · Módulo exacto del aviso `0xc0000005` en ventanas de carpeta
- **Síntoma:** ventana «Exception Processing Message 0xc0000005 – Unexpected parameters» sobre una ventana de carpeta durante una aplicación; a veces el proceso de esa carpeta queda colgado. Mitigado (0 avisos tras las medidas), pero la causa raíz no está identificada.
- **Cómo reproducirlo:** era intermitente; 4 veces en 3 días, siempre con una carpeta abierta durante una aplicación completa. Aislado, 0 de 9: mensajes de configuración, transparencias encendidas y apagadas, y 12 fuentes reales con `WM_FONTCHANGE`.
- **Por qué no es automático:** es una excepción **capturada**, así que Windows no crea volcado ni registra el módulo, y el desplazamiento de `KERNELBASE` del 25/11 es el punto genérico de relanzamiento. Para saber qué mod de terceros es, hay que capturar la excepción en primera instancia (first-chance) dentro de `explorer.exe`.
- **Opciones:**
  - **A. ProcDump de Sysinternals** (Microsoft, firmado; lo instalas tú): `procdump -accepteula -e 1 -f C0000005 -ma -w explorer.exe` sobre el proceso de carpeta, y analizar el volcado con WinDbg (`!analyze -v`) → módulo exacto.
  - **B. Bisección automática:** apagar un mod por ronda con una carpeta abierta y repetir tema + cursores + fuentes (unas 15 rondas; reinicia el Explorador en cada una).
  - **C.** Quedarse con la mitigación actual y la vigilancia de 10 s, que ya desactiva un mod si aparece como módulo en un cierre.

### P2 · Monitor al 125 %: la caché de piezas del tema de Translucent Windows usa la escala del monitor principal
- **Síntoma:** en el monitor al 125 %, las flechas, casillas y barras de desplazamiento dibujadas por el mod salen a escala del 100 % y estiradas. Medido: el Editor del Registro en ese monitor se lee perfectamente (16,1:1) y los bordes y el cristal se alinean bien (los pone DWM por ventana). Es un detalle de nitidez, no un fallo de legibilidad.
- **Cómo reproducirlo:** abre el Editor del Registro en el monitor al 125 % y compara las flechas del árbol con las del monitor principal.
- **Por qué no es automático:** `g_Dpi` se lee una vez por proceso y lo usan 32 funciones de `CThemeCache` del mod (código de terceros). No hay `SM_CXSCREEN`/`SM_CYSCREEN` que sustituir. Hacer la caché por DPI implica reescribir esa parte del mod, y fijar otra escala global estropearía los monitores al 100 %.
- **Opciones:**
  - **A.** Parche que duplique la caché por DPI (clave por DPI de la ventana; cambio grande, a probar con la suite).
  - **B.** Usar el DPI más alto de todos los monitores: más nítido al 125 %, ligeramente grande al 100 %.
  - **C.** Reportarlo al autor del mod (Undisputed00x).
  - **D.** Aceptarlo.

### P3 · Escala al 150 % sin medir
- **Síntoma:** no se sabe si hay problemas al 150 % porque ningún monitor está a esa escala.
- **Por qué no es automático:** cambiar la escala de un monitor es un ajuste tuyo de pantalla (y algunas apps piden cerrar sesión).
- **Opciones:**
  - **A.** Pones temporalmente un monitor al 150 % (Configuración → Pantalla) y ejecuto `tools\Test-ZKVisualSuite.ps1`.
  - **B.** Lo dejamos para cuando uses esa escala.

### P4 · Registros XAML de los estilos (barra, Inicio, Explorador, notificaciones, reloj de bloqueo)
- **Síntoma:** se comprueba que cada mod está activo y compilado (13/13), pero no se pueden leer sus errores XAML.
- **Por qué no es automático:** Windhawk 2.0 solo emite esos registros a un depurador (`OutputDebugString`); `windhawk-cli` no los expone.
- **Opciones:**
  - **A.** DebugView de Sysinternals (lo instalas tú) capturando durante una aplicación; ZK-Custom filtra las líneas de error XAML.
  - **B.** Verificación visual con capturas y métricas de la barra, Inicio y notificaciones (ampliar la suite).
  - **C.** Ambas.

### P5 · Instaladores Inno Setup y NSIS reales sin ejecutar
- **Síntoma:** su nivel 3 (arreglo de texto) está implementado (`*\is-*.tmp\*.tmp`, detección NSIS por `.ndata`, controles VCL `TNewStaticText`/`TRichEditViewer`) y compila, pero no se ha visto sobre un instalador real. Sí están medidos msiexec y el instalador de Windows.
- **Por qué no es automático:** ejecutar instaladores descargados está prohibido por seguridad sin tu confirmación, y abrirlos modifica el sistema.
- **Opciones:**
  - **A.** Me indicas un instalador de confianza que ya tengas (por ejemplo el oficial de Notepad++ o 7-Zip) y lo abro solo hasta su primera página, sin instalar.
  - **B.** Probarlo en una máquina virtual.

### P6 · Programas con controles propios no listados
- **Síntoma:** cualquier programa Win32 con dibujo propio (owner-draw) puede verse mal con el cristal completo.
- **Por qué no es automático:** no se puede reconocer de antemano cómo dibuja cada programa del mundo.
- **Opciones:**
  - **A.** «Excluir ventana abierta» (1 clic a Solo marco Glass o Sin intervención), ya disponible.
  - **B.** Ir añadiendo cada caso que encuentres a las listas predeterminadas y a la suite visual.

### P7 · `Restore.ps1` de extremo a extremo
- **Síntoma:** se han probado sus primitivas en el sandbox: elegir la última copia buena frente a la interrumpida, ida y vuelta real del registro y claves inexistentes. El script completo no se ha ejecutado.
- **Por qué no es automático:** quita tareas programadas, reinicia el Explorador y restaura Windhawk entero; en tu equipo deshace tu personalización.
- **Opciones:**
  - **A.** Añadir a `Restore.ps1` un modo `-Sandbox`/`-WhatIf` que se pueda probar sin efectos.
  - **B.** Ejecutarlo en una máquina virtual o en una cuenta de prueba.

### P8 · Futuras versiones de Translucent Windows
- **Síntoma:** si el autor cambia `HandleEffects` u otro punto donde se engancha el parche, este deja de aplicarse.
- **Estado:** red de seguridad comprobada. Si el parche no encaja, se usa el mod original, el nivel 2 queda sin cristal y el nivel 3 sin intervención, y la cabecera muestra «Cristal en modo seguro». Pero el arreglo de texto del instalador se pierde hasta adaptar el parche.
- **Por qué no es automático:** adaptar el parche a código nuevo requiere leer ese código.
- **Opciones:**
  - **A.** Que UpdateGuard no actualice `translucent-windows` automáticamente (fijar la versión probada).
  - **B.** Adaptar el parche cuando ocurra; `tools\Test-ModPatchCompile.ps1` lo detecta sin instalar nada.

---

## 4 bis. Resolución «1 a 1» (30/11/2026, con tus decisiones)

| # | Tu decisión | Qué se hizo | Evidencia |
|---|---|---|---|
| P1 | Las dos (bisección y luego ProcDump) | **Causa raíz encontrada sin necesidad de ProcDump.** No era un mod: `Send-SettingChange` (Core.psm1) difundía `WM_FONTCHANGE`/`WM_SYSCOLORCHANGE` con `lParam` **no nulo**, porque PowerShell convierte `$null` en `""` al pasarlo a un parámetro `string` de .NET. Esos mensajes exigen `lParam = 0`, y las ventanas de carpeta (procesos `explorer.exe /factory`) lanzaban «Unexpected parameters». Ahora, sin área, se llama a `SendMessageTimeoutNull` con `IntPtr.Zero`. Además se quitó el cierre previo de carpetas. | `tools\audit\Invoke-ZKExplorerPopupRepro.ps1`: antes se reproducía; después 0 de 6 rondas. Prueba de regresión P1 en el banco. |
| P2 | Parche de caché por DPI | El parche (ahora `zk11`) guarda una caché de piezas del tema **por DPI** (`g_zkThemeCaches[8]`) y elige la del DC/ventana que se pinta (`ZkSetDpiFromDC`, gancho de `BeginBufferedPaint`). Es todo o nada: si una ancla no encaja, el parche se aplica sin esa parte. | Suite visual en el monitor al 125 %: flechas y casillas a la escala correcta. Compila en x64 y x86 (`tools\Test-ModPatchCompile.ps1`). |
| P3 | Cámbialo tú | `tools\audit\Set-ZKMonitorScale.ps1` cambia la escala en vivo (`DisplayConfigSetDeviceInfo`), se midió y se devolvió el monitor al 125 %. | 150 %: contraste 13,29:1 (WCAG ≥ 4,5). |
| P4 | Verificar todo el catálogo | Ver la sección «P4 · resultado del barrido» más abajo. | `tools\audit\Test-ZKCatalogThemes.ps1` + `Read-ZKCatalogThemeAudit.ps1` |
| P5 | Descargar los oficiales | Se probaron NSIS (Notepad++) e Inno Setup (instalador oficial, firma Authenticode comprobada antes de abrirlo). Con texto sobre cristal salían ilegibles; ahora el instalador **NSIS se detecta por la sección `.ndata`** y los de Inno por `*\is-*.tmp\*.tmp`, y ambos van al **nivel 2 (solo marco)**, que conserva el efecto en el marco. **Incidente:** la primera versión de `Test-ZKInstallers.ps1` enviaba Intro y llegó a instalar Inno Setup 7.1.1 e interrumpir una reinstalación de Notepad++. Con tu permiso se desinstaló Inno (verificado) y se reinstaló Notepad++ 8.9.9.1 en silencio (firma, NppShell y registro verificados). La herramienta ya **nunca** envía teclas. WinSCP (tuyo) no se tocó. | NSIS 14,02:1 · Inno 9,25:1. |
| P6 | — | Cubierto por «Excluir ventana abierta» (1 clic a nivel 2 o 4). | Documentado. |
| P7 | Modo `-WhatIf` | `Restore.ps1 -WhatIf` simula sin cambios ni elevación: valida la exportación de Windhawk (JSON aunque se llame `.zip`), las cabeceras de los `.reg`, el XML y las tareas. La selección automática ignora copias de prueba (`-prueba`, `-parche`, `-selftest`, `-test`); 11 copias de prueba se movieron a `cache\selftest\backups-de-prueba`. | 12 pasos válidos sobre `20261129-221105-aplicar`, ExitCode 0. |
| P8 | Fijar la versión probada | UpdateGuard excluye `translucent-windows` de `mod update` y guarda la huella (versión + hash) del mod para detectar cambios. | `Watch-WindowsUpdate.ps1 -Simulate`. |

### P4 · resultado del barrido
- **Método.** `tools\audit\Test-ZKCatalogThemes.ps1` (elevado) recorre los 118 temas de serie del catálogo: 43 de barra, 33 de Inicio, 16 del Explorador, 17 de notificaciones y 9 de Configuración.
  - Lo hace en 43 rondas. En cada una pone un tema nuevo a cada estilo con el Explorador cerrado y `loggingEnabled` activo, y abre Inicio, notificaciones, una carpeta y Configuración.
  - `Watch-ZKDebugOutput.ps1` (sin elevar) captura `OutputDebugString` con marcas `ZKROUND`, y `Read-ZKCatalogThemeAudit.ps1` atribuye cada error al tema de esa ronda.
  - Antes de empezar se guarda una copia exacta de los ajustes de los 5 mods, y al final se restaura.
- **Resultado.** 43/43 rondas, 118/118 temas probados, ajustes restaurados **idénticos** (comprobado). **10 temas con errores XAML propios**:
  - Notificaciones: `Densy` y `Fluid` tienen la errata `Heigt` en lugar de `Height`. `WindowGlass` y `WindowGlass_variant_alternative` dan E_FAIL.
  - Configuración: `Translucent_Seamless` usa `PaneBorderThickness`, que no existe en `SplitView`. `Translucent_Settings11` (**tu tema actual**) y `WindowGlass` dan «Error catastrófico». `StoreFrame11`, `OLED_variant_ModrinthGreen` y `OLED_variant_SystemAscent` dan E_FAIL.
  - Barra, Inicio y Explorador: ningún tema con errores propios.
- **Errores del propio mod (no dependen del tema):**
  - `file-explorer-styler`: «Double from 'Auto'» en 16/16 temas.
  - `taskbar-styler`: E_FAIL en `GetResolvedPropertyOverrides` en 43/43.
  - No marcan ningún tema.
- **En ZK-Custom.** `catalog\generated\styler-xaml-errors.json` alimenta la etiqueta «⚠ Errores XAML» y una nota en la descripción de esas 10 tarjetas (`Get-ZKStylerXamlWarning` en Wizard.ps1). Los temas se pueden seguir aplicando: un error XAML solo hace que no se vea esa parte del estilo, no rompe nada. Los mods no se modificaron.
- **Repetirlo** tras actualizar los mods: lanzar el escuchador y el barrido como se describe en la cabecera de `Test-ZKCatalogThemes.ps1` (unos 40 min) y después `Read-ZKCatalogThemeAudit.ps1`. Antes, comprueba que no queda otro escuchador DBWIN abierto: el primer intento se perdió por eso.

---

## 5. Verificación de cierre (salida real, 30/11/2026)

| Comando | Resultado |
|---|---|
| BOM `EF BB BF` en todos los `.ps1`/`.psm1` | 0 sin BOM → ExitCode 0 |
| `powershell -ExecutionPolicy Bypass -File tools\battery\Build-BatteryBar.ps1` | «Compilado correctamente» → ExitCode 0 |
| `powershell -STA -ExecutionPolicy Bypass -File tools\audit\Invoke-ZKTotalTestBench.ps1` | 80 pruebas: 79 PASS, 0 FAIL, 1 PEND (suite visual: requiere `-Visual` elevado) → ExitCode 0 |
| `powershell -STA -ExecutionPolicy Bypass -File Wizard.ps1 -SelfTest` | 15 `[PASS]` → ExitCode 0 |
| `Install.cmd -DryRun` | ExitCode 0 |
| `profiles\autosave-anterior.json` | SHA-256 `0939005AA65CBEA5…`, el mismo al empezar y al terminar |
| `cache\testbench-sandbox\` | borrado |
| `backups\*-aplicar` | 15 carpetas, intactas |
