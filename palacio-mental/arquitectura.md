# Arquitectura — ZK-Custom
Fuente de verdad ampliada: `AI_CONTEXT.md` (léelo antes de cambios grandes).

## Stack
- PowerShell 5.1 (`.ps1`/`.psm1`) + WPF (XAML embebido en `Wizard.ps1`).
- C# compilado en local con `csc.exe`: lanzador, monitor de batería, DLL de iconos.
- Windhawk (mods + `windhawk-cli`) para barra, Inicio, Explorador, cristal, iconos.
- Externos: winget, Lively Wallpaper, Edge headless (VSThemes), `tar.exe`, Nerd Fonts (GitHub).
- Datos: JSON (UTF-8 sin BOM). Sin dependencias NuGet/npm.

## Mapa de carpetas
- `ZK-Custom.exe` — lanzador (`tools/launcher/Launcher.cs`), abre Wizard con `-STA` + elevación.
- `Wizard.ps1` / `.cmd` — app WPF (~5 700 líneas): UI, vista previa, agentes, `-SelfTest`.
- `Install.ps1` / `.cmd` — aplicador sin UI: lee `config.json`, respalda, ejecuta `modules/NN-*.ps1`.
- `Restore.ps1` — revierte desde `backups/<fecha>/` (`-All`, `-Force`, `-WhatIf`).
- `config.json` — estado del usuario (paleta, módulos, selecciones, mods de Windhawk).
- `modules/NN-*.ps1` — módulos de aplicación en orden numérico (Theme, Sounds, Windhawk, Cursors…).
- `modules/90-DeepClean.ps1` — limpieza y reinicio de fábrica (no es módulo de aplicación).
- `modules/Core.psm1` — contexto, registro con respaldo, descargas, `Restart-Explorer`, validador.
- `modules/Compat.psm1` — `Repair-ZKConfig`, reglas de cristal por niveles, perfil del sistema.
- `modules/Windhawk.psm1` — instalar/configurar mods, cola de cambios, respaldo.
- `modules/CatalogExpanderAgent.psm1` — VSThemes (crawler, presupuesto), extracción segura.
- `modules/SearchAgents.psm1` — búsqueda inteligente (local Delta-E, Wallhaven, GitHub, VSThemes).
- `modules/ThemeComposerAgent.psm1` — genera temas, WCAG, temas propios, autosave.
- `modules/OrbArt.ps1`, `OrbPremium.ps1`, `IconTools.ps1`, `Shortcuts.ps1`, `AnimatedPreview.ps1` — utilidades dot-source.
- `catalog/static/*.json` — catálogo curado a mano (paletas, temas, relojes, cursores…).
- `catalog/generated/*.json` — catálogo regenerable (`Build-Catalog.ps1`, crawler).
- `catalog/previews/` — miniaturas de cursores, fuentes, iconos.
- `catalog/animated/template.html` — plantilla Lively con variables de paleta.
- `profiles/` — perfiles, `autosave-anterior.json`, `custom-themes/` (+ `manifest.json`).
- `assets/` — orbs HD, sonidos normalizados, arte de Inicio; `imported/`, `thumbs/` (ignorados).
- `tools/` — batería (`ZK-BatteryBar.cs`), UpdateGuard, Día/Noche, pruebas de cristal, `audit/`.
- `tests/` — banco de pruebas (unit, concurrency, security, rollback, visual).
- `vendor/windhawk/mods-lock.json` — versiones fijadas de mods.
- `backups/`, `cache/` — generados en ejecución (ignorados por git).

## Flujo principal
- Wizard arranca → autoeleva → importa módulos → construye `$Steps` (31 secciones) + XAML.
- Tarjetas: `Get-StepItems` (catálogo + presets + importados + VSThemes + familias), validadas.
- Elegir tarjeta → `Set-SelectionCore` según `apply.type` → modifica `$State.Config`.
- «Aplicar» → `cache/wizard-config.json` → proceso `Install.ps1 -Only … -BackupDir …`.
- Install: Compat → punto de restauración → módulos → mods en cola → reinicio único del Explorador.
- «Deshacer» → `Restore.ps1 -BackupDir <última>`.

## Hilos y procesos
- UI WPF en hilo STA; nunca se bloquea.
- Trabajo pesado en runspaces: `Start-ZKUiJob`, `Start-ZKCatalogSyncJob`, `Start-ZKThemeComposerJob`, `Start-ZKSmartSearch`.
- Recogida por `DispatcherTimer`: `$ZKJobTimer` 350 ms, `$AgentTimer` 220 ms, `$Timer` 600 ms, `$VstWatchTimer` 1,2 s, `$DailySyncTimer` 30 min.
- Runspaces no ven funciones de `Wizard.ps1`: reimportar módulos dentro.
- Procesos externos: `Install.ps1`/`Restore.ps1`, `windhawk-cli`, Edge headless, `csc.exe`, `tar.exe`, Lively, `ZK-BatteryBar.exe`.
- Tareas programadas: batería, Día/Noche, `ZK-Custom-UpdateGuard`.
