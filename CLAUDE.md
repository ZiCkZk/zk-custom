# ZK-Custom — reglas para agentes

Contexto técnico completo: [AI_CONTEXT.md](AI_CONTEXT.md). Bugs: [BUGS_V1.md](BUGS_V1.md). Ideas: [BACKLOG_V2.md](BACKLOG_V2.md).
Línea base estable: etiqueta `v1.0.0`.

## Puertas de calidad (obligatorias antes de CUALQUIER commit)

Ejecutar desde la raíz del repositorio. Si una puerta falla, no se hace el commit: se arregla la causa o se informa al usuario.

| # | Puerta | Comando exacto | Criterio de verde |
|---|---|---|---|
| 1 | SelfTest | `powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest` | `ExitCode 0`, ningún `FAIL`, TEST 21 (interior medible según el efecto, BUG-009) en `[PASS]`, TEST 18 (`catalog\generated\` intacto), TEST 19 (`config.example.json`) y TEST 20 (`assets\orbs\packs\`, `assets\orbs\library\`, `assets\imported\` y `assets\sounds\imported\` intactos) en `[PASS]` |
| 2 | Banco Golden | `powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\golden\Invoke-ZKGolden.ps1` | `67/67`, 0 avisos |
| 3 | Batería de terceros | `powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1` | Línea `RESUMEN` con `0 FAIL` y `0 PENDIENTE-1A1`. Referencia con `acrylicblur`: 224/224 PASS con `-IncludeHeavyApps` (zk22), `NO-APLICA 0`. Con `mica` o `mica_tabbed`: exactamente `NO-APLICA 11` (BUG-009) y el resto en PASS |

Además, como hasta ahora: `& .\Install.cmd -DryRun` debe salir con `ExitCode 0`.

Notas:
- **Puerta 3** necesita el escritorio real: sin Remote Control ni sesión remota, y sin tocar el ratón durante ~1 minuto. Si Windows no deja activar las ventanas, las pruebas salen como `PENDIENTE-1A1`. Eso **no** es verde: el commit espera a que el usuario la ejecute frente al monitor y confirme el resultado.
- `-IncludeHeavyApps` añade apps pesadas reales (UVR) a la puerta 3.
- **`NO-APLICA` en la puerta 3 (BUG-009)**: la batería lee de Windhawk (solo lectura, `windhawk-cli`) el efecto que el mod activo (`local@translucent-windows` o, si no, `translucent-windows`) aplica a cada proceso, respetando `RuledPrograms[i]`. Si ese efecto no mezcla el fondo (`mica`, `mica_tabbed`, `none`), el telón negro/blanco no puede medir el interior y la fila «interior …» de los objetivos con cristal por `efecto` sale `NO-APLICA` con su motivo, en los dos sentidos (`cristal` y `opaco`). `NO-APLICA` solo se admite en esas filas y no rompe la puerta. Con `mica` son 11: `control-panel` (cristal) y los 10 objetivos `opaco` (`GlassSource = 'efecto'`); los de cristal por `familia` (`security-dialog`, `tk-fixture-dark`, `uvr-real`) se miden siempre. Si sale otro número, o el efecto no se puede leer (las filas salen `PENDIENTE-1A1`), la puerta no está en verde. Si cambian los objetivos de `tests\thirdparty\Targets.ps1`, actualiza esta cifra.
- Una imagen base de Golden solo se regenera (`-Update -Only <id>`) con autorización expresa del usuario, después de enseñarle el antes y el después.
- El banco rápido (`tests\Invoke-ZKTestBench.ps1`) escribe sus informes en `cache\testbench\` (`last-run.csv`, `REPORT-PENDIENTES-1A1.md`; V2-001), fuera de Git: no ensucia `git status`. `-Golden` añade la regresión visual al banco (fila `Golden`); no sustituye a la puerta 2.

## Reglas de trabajo

- 1 bug = 1 cambio = 1 commit. Todo bug que se repita se añade a una batería automática.
- Las ideas nuevas van a `BACKLOG_V2.md` antes de implementarse.
- Nunca se suben ni se modifican estos archivos personales del usuario: `config.json`, `profiles/`, `catalog/generated/*.json`, `palacio-mental/`. Desde V2-002 están en `.gitignore` y fuera de Git (salvo los catálogos de `Build-Catalog.ps1` que ya estaban). Una instalación nueva parte de `config.example.json`: si cambian las claves de `New-ZKDefaultConfig` (`Wizard.ps1`), actualiza la plantilla (TEST 19).
- Nunca ejecutar como prueba: `Install.ps1` sin `-DryRun`, `Restore.ps1` ni el reinicio de fábrica.
- Cristal interior por lista blanca (`compat.glassApps`, BUG-006/007): fuera de la lista blanca, solo marco nativo por diseño. Dentro de ella, los arreglos siguen siendo por clase de ventana o familia de control, nunca por ejecutable, y nunca se quita el cristal para arreglar la legibilidad.
- Codificación: `.ps1`/`.psm1` en UTF-8 con BOM. `.json`/`.md` en UTF-8 sin BOM. Respetar el salto de línea que ya tenga cada archivo.
