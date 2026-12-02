# Reglas y estado — ZK-Custom

## Reglas que no se rompen
- `.ps1`/`.psm1` en UTF-8 **con** BOM (PS 5.1 lee sin BOM como ANSI). JSON en UTF-8 **sin** BOM.
- Nunca tocar `System32`, `uxtheme.dll` ni instalar `.msstyles`.
- Cero binarios externos conservados/ejecutados (salvo DLL de iconos compiladas en local).
- WPF nunca se bloquea: red/IO/compilación en runspaces.
- Todo cambio respaldado en `backups/<yyyyMMdd-HHmmss>[-etiqueta]/` y reversible con `Restore.ps1`.
- Datos del usuario intocables: limpiezas nunca borran por nombre/formato; importar sobre copias.
- Cada tarjeta validada (`Test-ZKCatalogItemValid`); cada `apply.type` con rama en `Set-SelectionCore`.
- Mods de Windhawk solo con `explorer.exe` cerrado (cola `$global:ZKPendingMods`).
- VSThemes: respetar `robots.txt`, presupuesto diario (inicial 150, máx 300) y pausas 1h→6h→24h→72h.
- Sin técnicas anti-bot; descargas de VSThemes solo manuales.
- `catalog/static/themes.json` nunca se escribe desde código.
- Nunca quitar el cristal para arreglar legibilidad: tinte mínimo `B0`.
- No ejecutar `Install.ps1` sin `-DryRun`, `Restore.ps1` ni reinicio de fábrica como prueba.
- Antes de commit: `Wizard.ps1 -SelfTest` (15 PASS) + `Install.cmd -DryRun`, ambos ExitCode 0.

## Rutas y formatos dinámicos
- Raíz relativa al script (`$Root`); nada de rutas absolutas quemadas.
- Orbs a `%APPDATA%\ZK-Custom\orbs\`; batería en `%APPDATA%\ZK-Custom\battery.json`.
- Ajustes de Windhawk planos (`controlStyles[0].target`), booleanos `0`/`1`.
- Temas propios: `theme-<yyyyMMdd-HHmmss>-<slug>.json` (HHmmss, no HHMMSS).
- Tokens de paleta en mods: `{primary}` `{secondary}` `{highlight}` `{text}` `{base}`.
- SelfTest aislado en `cache/selftest/`; no toca autosave ni `backups/`.
- AppUserModelID: `ZiCk.ZK-Custom`. Tareas: `ZK-Custom Bateria inalambrica`, `ZK-Custom-UpdateGuard`.

## Bugs resueltos (no reintroducir)
- `0xc0000005 Unexpected parameters`: `$null`→`""` en P/Invoke `string`; usar `SendMessageTimeoutNull`.
- Explorador colgado en ventanas de carpeta: cerrar/reabrir, reinicio serializado, COM en proceso aparte (3 s).
- `ConvertTo-Hashtable` con `[ordered]` vaciaba mods: comprobar `IDictionary` antes de `PSObject.Properties`.
- Orden en `Write-WindhawkModSettings`: primero omitir claves no declaradas, luego vaciar listas.
- Fechas `HHMMSS` metían el mes en nombres de tema.
- Python con cadenas no-raw metió `\v \b \a` como chars de control en rutas/regex.
- `tar.exe` no abre rutas Unicode/emoji: extraer en temporales ASCII.
- Zip Bomb / Zip Slip: medir con `tar -tv` antes (2048 MB / 20 000 entradas).
- `config.json` corrupto: se aparta como `.corrupt-<fecha>` y se recupera.
- Recursión en `Get-StepItems` → usar `Get-Palette $null`, no `Get-CurrentSel`.
- Panel de control (build 26300) blanco con cristal: parche zk15 oscurece DirectUI tipo 1 y 4.
- Navegadores con `ThemeBackground=1`: inputs blanco sobre blanco → se mantiene 0.

## Casos borde Windows
- Lively 2.x no trae `Livelycu.exe`: usar `Lively.exe`.
- Mica antes de build 22621 → acrílico. `TaskbarDa` bloqueado en algunas builds (aviso, no error).
- `UpdateResource` falla (`ERROR_INVALID_DATA`) en packs grandes: usar `csc /win32res`.
- `ZK-BatteryBar.exe` bloqueado por instancia elevada: compilar con otro nombre y renombrar.
- `powershell -Command` desde Bash puede bloquear módulos: usar `-ExecutionPolicy Bypass -File`.
- `OrderedDictionary` con clave entera busca por posición; `@(List[object])` puede fallar.
- Ventanas de Panel de control abiertas al recargar el mod pierden elementos: reabrirlas.
- Copias `-prueba|-parche|-selftest|-test` en `backups/` se ignoran en restauración automática.
