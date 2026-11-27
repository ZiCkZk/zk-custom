# ZK-Custom

**Personalizador visual nativo, portable y 100 % reversible para Windows 11** con vista previa en vivo, integración con **Windhawk**, **Lively Wallpaper**, **VSThemes** y monitor nativo de batería inalámbrica.

- **Cero daños al sistema:** nunca modifica `System32` ni instala parches `.msstyles` (`UltraUXThemePatcher`, `StartAllBack`, etc.).
- **Cero ejecutables externos:** cualquier archivo `.exe`, `.dll` o `.msstyles` proveniente de paquetes descargados se purga automáticamente antes de guardar recursos.
- **100 % reversible:** cada aplicación respalda claves `HKCU`, mods de Windhawk y archivos creados en `backups\<fecha>\`, restaurables en un clic o con `Restore.ps1`.
- **Portable:** todas tus elecciones quedan en `config.json` para replicarlas en cualquier PC con `Install.cmd`.

---

## Requisitos

- **Windows 11** (compilación `22000` o superior; soporte optimizado para `22621+` / `26100+` / `26300`).
- **PowerShell 5.1** y **.NET Framework 4** (incluidos de serie en Windows 11).
- Permisos de administrador al aplicar cambios (`ZK-Custom.exe` / `Wizard.cmd` solicitan elevación automáticamente).
- **Windhawk** y **Lively Wallpaper** se instalan automáticamente si eliges opciones que los requieren.

---

## Inicio rápido

1. Abre **`ZK-Custom.exe`** (o **`Wizard.cmd`**).
2. Navega por el menú lateral, elige un **Tema listo** o personaliza cada sección con la **vista previa en vivo** (refleja al instante cada opción seleccionada y al pasar el ratón por variantes).
3. Pulsa **«Aplicar a mi PC»** para aplicar solo lo que cambió, con copia de seguridad automática.
4. Si algo no te convence, pulsa **«Deshacer último cambio»** o ejecuta `.\Restore.ps1`.

### Comandos útiles (CLI)

```powershell
# Abrir el asistente gráfico
.\Wizard.cmd

# Aplicar config.json de forma desatendida (útil para replicar en otro PC)
.\Install.cmd

# Simular aplicación sin tocar Windows
.\Install.cmd -DryRun

# Revertir la última aplicación (o una copia específica)
.\Restore.ps1
.\Restore.ps1 -BackupDir .\backups\20261127-152919

# Ejecutar batería completa de pruebas automatizadas (9 suites)
powershell -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest

# Regenerar vistas previas de fuentes (PrivateFontCollection + glifos Nerd Font)
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-FontPreviews.ps1

# Reconstruir catálogos e índice cromático
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-Catalog.ps1 -IndexOnly
```

---

## Secciones del asistente (`Wizard.ps1`)

### Inicio y Colores
- **Mis perfiles:** guarda, carga, exporta o importa configuraciones completas (`profiles\`).
- **Temas listos:** 22+ combinaciones curadas + **Creador de temas IA** (*Crear tema*, *Sorpréndeme*, *Nuevas sugerencias*) y traducción nativa a Windhawk de temas de `vsthemes.org/en/themes/windows11/`.
- **Paleta de colores:** 32 paletas (oscuras y claras) que actualizan acento de Windows, bordes, Terminal, Notepad++ y variantes sincronizadas. La interfaz de **ZK-Custom** detecta siempre el tema y color de acento activos de Windows.
- **Día y noche:** cambio automático de paleta según horario mediante tarea programada (`tools\Switch-DayNight.ps1`).

### Escritorio
- **Fondo de pantalla:** 600+ fondos por categoría, búsqueda en Wallhaven, fondos de VSThemes o imagen local (con opción de pantalla de bloqueo).
- **Fondo animado:** plantillas HTML reactivas a tu paleta (Aurora, Constelación, Synthgrid, Cyber HUD Reticle, Anime Aura Pulse, Console Flow Waves) o vídeo/GIF propio con **Lively Wallpaper** (gestión limpia alrededor del reinicio de `explorer.exe`).
- **Barra de tareas:** 32 familias agrupadas (incluyendo *Luminosity*, *Liquid Glass*, *OS26 Liquid Glass*, *TranslucentTaskbar*, etc.) con variantes clicables en *Ajustes*.
- **Tamaño de la barra:** altura de barra e iconos proporcionales (con salvaguarda automática de `48 px` si usas reloj de 3 líneas).
- **Botón Inicio:** logo nativo por color, **16 Orbs vectoriales HD** (`64x64` y `128x128` en PNG transparente), packs de `vsthemes.org/en/icon/startorb/` y packs locales en `assets\orbs\packs\` (conversión automática de `.bmp` con fondo `#FF00FF`/`#000000` a alfa; agrupación de packs multicolor y despliegue individual de Mega Packs).
- **Reloj de la barra:** constructor interactivo en vivo de **1, 2 o 3 líneas** sin recortes (`%newline%` en Windows 11 + `TimeStyle.LineHeight=11` + `TextSpacing=-2`). Combina hora (12h/24h), segundos, fecha, CPU %, RAM %, GPU %, red ▲/▼, batería, clima (ciudad) y multimedia, con **3 modos de color por línea** (*Paleta del escritorio*, *Paleta de ZK-Custom* o *Color fijo*).
- **Batería inalámbrica:** monitor nativo en C# (`tools\battery\ZK-BatteryBar.exe`) para auriculares, ratones, teclados y mandos inalámbricos (Bluetooth, USB 2.4 GHz y Xbox) con píldora automática sobre barras transparentes.
- **Menú Inicio:** interfaz unificada en **2 pestañas** (*Diseño del Menú* con 25 familias Windhawk y *Personaje / Arte PNG* en cuadrícula ancha + importar PNG propio, con velo oscuro automático para contraste).
- **Notificaciones:** 16 familias agrupadas (*Window Glass*, *Glass*, *Translucent Shell*, *BetterControl11*, *OS26 Tahoe Glass*, etc.).

### Ventanas, Iconos y Ratón
- **Explorador:** 13 familias agrupadas (*Explorer11*, *Mica*, *OS26 Liquid Glass*, *Matter*, *Float*, etc.) + **Botones de título** (*Mac OS Traffic Lights*, *Garuda Cyber Bars*, *Synthwave Neon*, *Windows XP Retro*) + marca de agua PNG opcional.
- **App Configuración, Efectos de ventana, Esquinas, Bordes y Menús contextuales:** control completo de cristal/Mica/acrílico, exclusiones por proceso (`Compat.psm1` conserva cristal en navegadores sin romper el contraste de formularios web) y bordes de acento.
- **Iconos:** 125 familias agrupadas + compilación automática de packs `.ico` de VSThemes a `.dll` limpia de recursos Win32 mediante `csc.exe`.
- **Cursores:** 15 familias agrupadas (incluyendo todos los cursores vectoriales dibujados en una sola familia) + generación automática de `zk-auto.inf` cuando un pack externo no incluye `.inf`.
- **Carpetas de colores, Estela del ratón y Rectángulo de selección.**

### Pantalla de bloqueo, Terminal, Sonidos y Sistema
- **Reloj de bloqueo:** 7 familias (14 estilos, incluyendo *Píxel Retro*, *Flip Clock*, *Vertical*, *Editorial Minimal*, *Cyberpunk HUD* y *Aura Flotante* con soporte Nerd Font y color de paleta).
- **Fuente de la terminal:** 23+ Nerd Fonts con vistas previas reales generadas vía `PrivateFontCollection` (texto + glifos Nerd Font reales `\uF121 \uF303 \uF07C \uF418 \uF013`) + sincronización con Windows Terminal y Notepad++.
- **Esquema de sonidos:** 5 esquemas base + importador de `vsthemes.org/en/sounds/`. Todos los `.wav` se normalizan a **PCM 44.1 kHz / 16-bit (90 % amplitud pico)**, con probador WPF sin colas, control de volumen `0–100 %`, 7 botones por evento individual y prueba secuencial con resaltado en vivo.
- **Detalles visuales, Resumen y Limpieza profunda:** diagnóstico de almacenamiento en tiempo real (caché, temas nunca usados, imports huérfanos, backups antiguos), limpieza granular/total y **Reinicio de fábrica** seguro.

---

## Modo Bajos Recursos y Blindaje

- **Detección automática de hardware (`Compat.psm1`):** si el equipo tiene ≤ 8 GB RAM, ≤ 4 núcleos, GPU básica/virtual o WPF Tier < 2, activa *Bajos recursos* automáticamente (desactiva desenfoques, PNG superpuestos, fondos animados y sondeos de red al iniciar).
- **UpdateGuard (`tools\Watch-WindowsUpdate.ps1`):** detecta cambios de compilación tras Windows Update y repara automáticamente los estilos aplicados.

---

## Documentación técnica

Para arquitectura completa, reglas inquebrantables, contratos de módulos, peculiaridades de PowerShell 5.1/Windhawk y guía de continuidad para sesiones de IA, consulta **[AI_CONTEXT.md](AI_CONTEXT.md)**.
