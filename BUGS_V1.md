# BUGS_V1 — Lista cerrada de errores para la v1.0

Reglas de trabajo (estrictas):

1. **Feature freeze:** aquí solo entran bugs. Las mejoras van a [BACKLOG_V2.md](BACKLOG_V2.md).
2. **1 bug = 1 cambio = 1 commit.** Nunca dos bugs a la vez.
3. **Ciclo por bug:**
   1. Elegir un único bug de esta lista y marcarlo `EN CURSO`.
   2. Comprobar el árbol limpio en Git (`git status`).
   3. Aplicar el arreglo mínimo y aislado (estilos y estado dentro de la vista afectada).
   4. Ejecutar la regresión visual: `powershell -STA -ExecutionPolicy Bypass -File tests\golden\Invoke-ZKGolden.ps1`.
      Si el bug es de cristal o de apps de terceros, ejecutar además
      `powershell -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1`
      (abre y cierra ventanas durante unos 15 s: no uses el ratón).
   5. Solo pueden cambiar las vistas que el bug debía cambiar. Se aprueban con `-Update -Only <vista>`.
      Si cambió cualquier otra vista → revertir (`git checkout -- <archivo>`), no poner parches encima.
   6. `Wizard.ps1 -SelfTest` y `Install.cmd -DryRun` con ExitCode 0 → commit exclusivo `fix(BUG-NNN): …`.
4. **Bug repetido:** si el bug ya había ocurrido antes, se añade su escenario a
   `tests\golden\Scenarios.ps1` (sección «Regresiones») o un fixture a `tests\thirdparty\Targets.ps1` antes de cerrarlo.
5. **Cristal: corregir por familia gráfica, nunca por ejecutable.** Antes de tocar reglas de Windhawk, mira la
   tabla «Familias de ventana» de `cache\thirdparty\report.md` (clase `TkTopLevel`, `#32770`,
   `CabinetWClass/DirectUIHWND`, estilos `WS_POPUP`/`WS_CAPTION`). La corrección se expresa como regla de clase o estilo y
   tiene que pasar en **todas** las familias de la batería. Excepción: cuando el proceso anfitrión cambia el
   comportamiento (p. ej., un `#32770` dentro de un navegador), la regla se combina clase + proceso anfitrión y se
   documenta el motivo.

## Estados

`ABIERTO` · `EN CURSO` · `CERRADO (commit)` · `NO SE REPRODUCE`

## Lista

| ID | Prioridad | Vista / pantalla | Descripción | Pasos para reproducir | Repetido | Estado | Commit |
|---|---|---|---|---|---|---|---|
| BUG-001 | **P1** | Cristal en apps de terceros → diálogo de Windows «Advertencia de seguridad de Abrir archivo» (#32770) **alojado en Opera GX** | El diálogo aparece sin ningún texto: no se ve el nombre del archivo, el editor ni la pregunta. Solo se ven los botones Ejecutar/Cancelar, la casilla y los iconos. El usuario no puede saber qué va a ejecutar. **Reproducido el 09/12** con el fixture `security-dialog-opera`: un anfitrión llamado `opera.exe` abre la descarga con `ShellExecuteEx`, igual que Chromium, y el diálogo vive dentro de ese proceso. Recibe la regla de cristal de `opera.exe` (`ThemeBackground=0`, Mica, tinte `B0232323`), y con la ventana activa el cuerpo del diálogo se vuelve transparente y el texto se pinta en rosa/gris claro: sobre fondo claro cae a 2,2–3,1:1 y el OCR ya no lee «Cancelar». El 07/12 (foto) la regla tenía el tinte `3A232323`, mucho más transparente, lo que explica que el texto desapareciera del todo. El mismo diálogo abierto desde el Explorador también falla con fondo claro (3,09:1; ver C-5). Corregido con C-5 (zk16): sobre blanco «Aplicación» pasa de 2,16:1 a 5,04:1 y el OCR lee los 5 textos. | Con el cristal aplicado, descargar un `.exe` en Opera GX y abrirlo desde las descargas. Fixture: `tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1 -Only security-dialog-opera`. | Sí (familia cristal/legibilidad; la prueba unitaria «#32770 sin degradar» pasa, pero el diálogo real falla) | CERRADO (zk16) | — |
| BUG-002 | **P2** | Cristal en apps de terceros → Ultimate Vocal Remover 5.6.1 (Tkinter) | Los controles quedan invisibles: botones, desplegables y casillas pierden el fondo y el borde, y solo queda el texto flotando. El marco de cristal tampoco coincide con la ventana: sobresale por la derecha y por abajo (foto del 07/12, con zk15). **Causa:** la misma que C-5: el acrílico del sistema ignora el tinte y los bordes al 38 % se funden con el cristal. **Corregido por zk16 (`cc7537f`) y zk17:** zk17 sube también el borde del cuadro de texto (`EP_EDITBORDER`, p. ej. `ttk.Entry` con el tema nativo), que el fixture ampliado dejó en 1,24:1 sobre blanco (ahora 1,49:1). **Medido el 10/12 en el UVR real** (`TkTopLevel`, sin conciencia de DPI, modo oscuro de DWM, 84 hijos `TkChild`): marco DWM dentro de la ventana a 100 % (2 px por dentro, 686×737) y a 125 % (3 px por dentro, 858×921, estirada por Windows); al moverla entre monitores de 100 % y 125 % sigue dentro a 0, 50, 200, 1000 y 2500 ms; halo 0 % sobre negro; logo, bordes y casillas visibles sobre negro y blanco. **Blindaje:** `tk_fixture.py` añade imagen de cabecera, controles ttk y DPI sin conciencia explícita; el objetivo `tk-fixture-uvr` usa un tema ttk oscuro propio como UVR; el UVR real solo corre con `-IncludeHeavyApps` (104/104). | `tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1 -Only tk-fixture-uvr`; app real: `-IncludeHeavyApps`. | Sí (familia cristal) | CERRADO (zk16 + zk17) | — |
| BUG-003 | P2 | Barra de tareas (foto 2, 07/12 11:15) | La barra de tareas solo muestra la bandeja del sistema, centrada, con el indicador de idioma truncado («ESP…»). Faltan el botón Inicio y los iconos de las apps. Confirmado por el usuario el 10/12 (opción b). **Causa (10/12):** no era el cristal. El tema de la comunidad `TaskbarToStatusbar` (aplicado a las 11:13:43, foto a las 11:15:33) oculta por diseño `Grid#IconPanel` (iconos de Inicio y de todas las apps), centra la bandeja y trunca el idioma (`TextTrimming`). **Arreglo:** el validador del catálogo deja de ofrecer temas que ocultan entero un elemento esencial de la barra (botón Inicio o panel de iconos), por elemento y no por nombre: fuera TaskbarToStatusbar, RosePine, BottomDensy y su variante; WinXP, Windows 7 y los que solo cambian el logo siguen. Prueba: `tests\thirdparty\Invoke-ZKTaskbarCheck.ps1` (falló 3/5 con el tema, 5/5 sin él). | Elegir el tema «Taskbar To Statusbar» en Barra de tareas y aplicar. | ? (familia barra de tareas / Windhawk) | CERRADO | — |
| C-5 | **P1** | Cristal en todas las familias salvo DirectUI (Tk y #32770) | Con un fondo claro detrás, el tinte mínimo `B0` deja la ventana en gris medio y todo el texto a ~3,1:1 (por debajo de WCAG AA 4,5:1). El valor es idéntico en Tk y en `#32770`, así que la causa está en la fórmula del tinte, no en cada app. Es probablemente la raíz común de BUG-001 y BUG-002. El Panel de control (DirectUI con zk15) sí pasa. **Intento 1 (zk16, 09/12, revertido a zk15):** `#32770` y `TkTopLevel` con desenfoque con tinte B0 en lugar del acrílico del sistema (que ignora el tinte). 23 → 4 FAIL, texto legible en todas las familias y cristal conservado sobre negro, pero los bordes de los botones del `#32770` del Explorador bajan a 1,11–1,13:1 y el desplegable Tk se queda en 1,24:1, y «Aplicación» en Opera marca 4,3:1. **Intento 2 (zk16, 10/12, CORREGIDO):** por familia de ventana (`#32770`, `TkTopLevel`): desenfoque con tinte de opacidad mínima `C0` en lugar del acrílico/Mica del sistema; por familia de control (botón, desplegable): borde al 50 % (alfa 128). Batería de terceros 72/72 en verde (dos pasadas idénticas), texto ≥ 5:1 sobre blanco, el cristal sigue translúcido. Golden sin cambios. | Batería de terceros, fondo blanco. | Sí (familia cristal/legibilidad) | CERRADO (zk16) | — |
| C-1 | ? | ZK-Custom → Asistente IA | *Propuesto por el banco Golden, falta confirmación:* la vista previa no se dibuja («Los tipos de argumentos no coinciden»). | Abrir la sección Asistente IA. | No | PROPUESTO | — |
| C-2 | ? | ZK-Custom → Reloj, Batería, Carpetas, Estela, Sonidos, Detalles visuales | *Propuesto, falta confirmación:* abrir la sección cambia la configuración sin que el usuario elija nada (p. ej., el reloj de la vista previa del resto de secciones). | Abrir Reloj y volver a otra sección. | No | PROPUESTO | — |
| C-3 | ? | ZK-Custom con la ventana al mínimo (820×540) | *Propuesto, falta confirmación:* la cabecera se monta sobre «Bajos recursos», y en Menú Inicio → Arte PNG la lista «Categoría» queda sin ancho. | Reducir la ventana al mínimo. | No | PROPUESTO | — |
| C-4 | ? | ZK-Custom → Limpieza profunda | *Propuesto, falta confirmación:* el botón tapa el texto «Espacio recuperable estimado». | Abrir Limpieza profunda. | No | PROPUESTO | — |

Prioridad: **P1** bloquea el uso o rompe el sistema · **P2** visible y molesto en uso normal · **P3** cosmético.
