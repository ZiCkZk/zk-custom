# ZK-Custom · Banco de Pruebas Total (P3) · Informe y Pendientes 1 a 1

Fecha: 02/12/2026 11:43:51 · Equipo: Win11 24H2+ (build 26300.9818, Professional) · Modo: Fast=False, Visual=False, Sandbox=False, Offline=False, RealApps=False · Duracion: 178.8 s

## 1. Resumen de metricas

| Metrica | Valor |
|---|---|
| Total de pruebas | **24** |
| `[PASS]` | **24** |
| `[FAIL]` | **0** |
| `[PENDIENTE-1A1]` | **0** |

## 2. Integridad de datos reales (SHA-256)

- `config.json`: `5682CBA9447A2505E54939A2628083DE5D7D724EC309BBA0E28C41C444F171E5`
- `profiles\autosave-anterior.json`: `A8431ECB1CCB84AF765279A04CC6268864022027444EC2646508CEB1517F6542`
- `backups\*-aplicar`: **18** carpetas intactas

## 3. Detalle por suite

| Suite | Prueba | Resultado | Detalle |
|---|---|---|---|
| Unit | UTF-8 con BOM en 67 archivos .ps1/.psm1 | `[PASS]` | todos EF BB BF |
| Unit | Sintaxis AST en 67 archivos | `[PASS]` | 0 errores |
| Unit | Get-ZKOsCapabilities (Win10/Home vs Win11) | `[PASS]` | real: Win11 24H2+ (26300) / Professional |
| Unit | SelectionEngine.psm1 (orbs array/dict y mods sin WPF) | `[PASS]` | iconSize=36, mods=1 |
| Unit | ArchiveSafe.psm1 (firma .zip y lista blanca) | `[PASS]` | sig=True, kept=1, purged=1 |
| Unit | Validador XAML Stylers (Heigt, Visibility=Hidden, $$, BgBorder) | `[PASS]` | 5/5 temas reparados sin defectos XAML |
| Unit | Cristal conservado: instalador/MCT nivel 3, Rufus nivel 1, #32770 sin degradar, tinte >= B0 (zk15) | `[PASS]` | rules=True, tint=True, zk15=True |
| Security | Zip Slip (..\..\ fuera de destino) | `[PASS]` | escaped=False, kept=1 |
| Security | Zip Bomb (rechazo antes de extraer) | `[PASS]` | rejected=True; descomprimido 3 MB en 1 entradas (limite 1 MB / 20000) |
| Security | Bloqueo de ejecutables (.exe/.dll/.scr/.ps1) | `[PASS]` | kept=1, purged=4 |
| Security | Save-Download Fail-Closed (-RequireSha256 y .exe/.scr) | `[PASS]` | explicit=True, autoExeScr=True |
| Security | Test-ZKSafeStylerValue (XAML peligroso vs AcrylicBrush) | `[PASS]` | rechazados=4/4, legitimo=True |
| Security | Bloqueo de rutas UNC en descargas | `[PASS]` | resultado='' |
| Security | Regla 3: cero binarios/scripts en assets\ y cache\ | `[PASS]` | 0 archivo(s) |
| Concurrency | Bloqueo FileShare.None preserva config intacto | `[PASS]` | caughtIO=True, intact=True |
| Concurrency | Guardas anti-reentrancia en Start-Run y Start-Undo | `[PASS]` | reentrancyGuard=True |
| Concurrency | VisualMetrics.psm1 libera Graphics/Bitmap en finally | `[PASS]` | tryFinallyDispose=True |
| Concurrency | Compilacion aislada de ZK-BatteryBar.cs (/warn:4) | `[PASS]` | ExitCode=0 |
| Rollback | Restore.ps1 -WhatIf valida la ultima copia restaurable | `[PASS]` | ExitCode=0 |
| Rollback | Corte abrupto (solo install.log) no cuenta como restaurable | `[PASS]` | buena=True, interrumpida=False |
| Rollback | Ida y vuelta real en rama aislada de HKCU | `[PASS]` | valor tras restaurar='ORIGINAL' |
| Rollback | Export-ZKPortableBundle.ps1 + manifest.sha256.json (100 % offline) | `[PASS]` | 105 archivo(s) SHA-256, 18 .wh.cpp |
| Integrity | config.json, autosave-anterior.json y backups\*-aplicar intactos | `[PASS]` | config=5682CBA9447A... · autosave=A8431ECB1CCB... · backups=18 |
| Integrity | cache\testbench-sandbox limpiado | `[PASS]` | borrado en finally |

## 4. Pendientes 1 a 1

No hay pendientes bloqueantes en esta ejecucion (`0 [PENDIENTE-1A1]`).