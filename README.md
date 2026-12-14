# ZK-Custom

Personalizador visual de **Windows 11**: nativo, portable y **100 % reversible**. Con vista previa en vivo de cada cambio antes de aplicarlo.

Combina en una sola aplicación:
- **Windhawk:** estilos de barra, Inicio, Explorador, reloj, botón Inicio, iconos…
- **Lively Wallpaper:** fondos animados.
- **Registro de usuario (HKCU):** colores, cursores, sonidos y fondo.
- **Recursos de vsthemes.org y GitHub.**
- **Un monitor nativo de batería** para dispositivos inalámbricos.

> Documentación técnica para desarrolladores y sesiones de IA: **[AI_CONTEXT.md](AI_CONTEXT.md)**.

---

## Garantías

| Garantía | Qué significa |
|---|---|
| **Cero daños al sistema** | Nunca modifica `System32` ni `uxtheme.dll` ni instala parches `.msstyles` (UltraUXThemePatcher, SecureUxTheme, StartAllBack…). |
| **Cero ejecutables descargados** | Todo `.exe`, `.dll`, `.msstyles` o script que venga en un paquete descargado se descarta antes de guardar nada. Las únicas DLL que se crean son librerías de **iconos** compiladas en tu equipo con el `csc.exe` de Windows. |
| **100 % reversible** | Cada «Aplicar» guarda copia de lo que cambia en `backups\<fecha>-aplicar\`. «Deshacer último cambio» o `Restore.ps1` lo devuelven todo. |
| **Interfaz fluida** | Descargas, conversiones, búsquedas y generación de temas van en segundo plano. La ventana nunca se congela. |
| **Respeto a los sitios web** | Con vsthemes.org se cumple su `robots.txt`, se limita el número de solicitudes al día y se pausa si el sitio lo pide. |
| **Portable** | Tus elecciones quedan en `config.json` (solo en tu equipo, fuera de Git); copia ese archivo junto al programa y con `Install.cmd` las repites en otro PC. |

---

## Requisitos

- **Windows 11**, compilación 22000 o superior. Optimizado para 22621, 26100 y 26300.
- **PowerShell 5.1** y **.NET Framework 4** (vienen con Windows 11).
- **Permisos de administrador** para aplicar cambios. `ZK-Custom.exe` y `Wizard.cmd` los piden solos.
- **Microsoft Edge** instalado (viene con Windows). Se usa en segundo plano para leer vsthemes.org y para generar vistas previas.
- **Windhawk** y **Lively Wallpaper** se instalan solos si eliges algo que los necesita. Windhawk queda oculto (sin icono en la bandeja).

---

## Inicio rápido

1. Abre **`ZK-Custom.exe`** (o `Wizard.cmd`).
2. Recorre las secciones del menú lateral. Al pasar el ratón por una tarjeta, la **vista previa grande** muestra cómo quedará tu escritorio.
3. Ajusta cada sección en el panel **Ajustes** (derecha).
4. Pulsa **«Aplicar a mi PC»**. Se aplica solo lo que cambió, con copia de seguridad automática.
5. ¿No te gusta? Pulsa **«Deshacer último cambio»**.

Al aplicar estilos de Windhawk, el **Explorador se cierra unos segundos y vuelve a abrirse** con todo puesto. Es intencionado: así ningún estilo se recarga dentro de una ventana abierta, que es lo que provocaba el error `Exception Processing Message 0xc0000005`. Las ventanas del Explorador que tengas abiertas se cierran.

---

## Secciones

### Inicio
- **Mis perfiles:** guarda tu estilo con nombre, vuelve a él con un clic, expórtalo o impórtalo (`profiles\`). Desde aquí también puedes **crear el acceso directo** de ZK-Custom en el escritorio y en el menú Inicio (con su icono). Si mueves la carpeta del programa, al abrirlo repara solo los accesos directos antiguos para que no pierdan el icono.
- **Temas listos:** 22 temas curados, tus temas propios («Mis temas») y sugerencias generadas.
  - **«🔄 Refrescar opciones»** crea 6 sugerencias a partir de 8 arquetipos maestros: Desk Anime, Garuda Cyber-Neon, MacOS Spatial Glass, Synthwave 84, Valorant HUD, Nothing OS, Everforest/Night Owl y Windows XP/Aero.
  - **⭐ Guardar** pasa una sugerencia a «Mis temas». También puedes renombrar, duplicar, eliminar y «Crear tema con mis elecciones».
  - Puedes **ocultar** temas oficiales y restaurarlos. `catalog\static\themes.json` no se modifica nunca.
  - Antes de cargar un tema se guarda tu sesión en `profiles\autosave-anterior.json` («Restaurar sesión anterior»).
- **Asistente IA:**
  - Eliges **chips de estilo** (anime, gaming, cyberpunk, minimalista, oled, cristal…), escribes una idea libre y, si quieres, un **color**.
  - Los agentes buscan en tu catálogo y, si marcas la casilla, también en Wallhaven, GitHub y VSThemes.
  - Los resultados salen como **tarjetas con miniatura**. Al pasar el ratón por una, se ve en la vista previa grande combinada con **«Tu combinación»**.
  - **☆ Añadir** fija un resultado (uno por sección). **+ Al menú** lo importa a su sección con la etiqueta ★ Nuevo.
  - **✨ Crear tema con esto** genera el tema en segundo plano y te lleva a él ya elegido en *Temas listos*.
  - **Gestionar fuentes** abre `catalog\static\agent-sources.json`.

**Los temas generados usan lo tuyo.** El creador de temas y las sugerencias consideran tus orbs de «Mis orbs» (incluidos los packs importados) y tus packs de VSThemes ya convertidos (iconos, cursores, fondos). Usan uno de ellos cuando su color encaja con la paleta del tema.

### Colores
- **Paleta de colores:** 32 paletas oscuras y claras. Actualizan el acento de Windows, los bordes, la terminal, Notepad++ y los estilos que siguen la paleta.
- **Día y noche:** cambia de paleta y de modo claro/oscuro según la hora, con una tarea programada.

### Escritorio
- **Fondo de pantalla:** 600 fondos por categorías, búsqueda en **Wallhaven**, fichas de VSThemes o imagen propia. Opcionalmente, también en la pantalla de bloqueo.
- **Fondo animado:**
  - Plantillas HTML que siguen tu paleta (Aurora, Constelación, Lluvia de código, Synthgrid, Ondas, Estrellas, Cyber HUD, Anime Aura, Console Flow), o tu vídeo/GIF con **Lively Wallpaper**.
  - Cada tarjeta muestra una **vista previa real** capturada con tu paleta actual. Tu vídeo usa la miniatura del Explorador.
  - Compatible con Lively 2.x.
- **Barra de tareas:** 32 familias de estilos, agrupadas en una tarjeta por familia con sus variantes en *Ajustes*. Más opciones nativas (alineación, búsqueda, vista de tareas).
- **Tamaño de la barra:** altura e iconos. Con reloj de 3 líneas se garantizan 48 px.
- **Botón Inicio:** ver [Orbs](#orbs-del-botón-inicio).
- **Reloj de la barra:** constructor de 1, 2 o 3 líneas.
  - **Contenido de cada línea:** hora (12/24 h), segundos, fecha, CPU, RAM, GPU, red, batería, clima y multimedia.
  - **Formato:** fuente, tamaño, negrita y tres modos de color (paleta del escritorio, paleta de ZK-Custom o color fijo).
- **Batería inalámbrica:** monitor nativo para ratones, teclados, auriculares y mandos (Bluetooth, Logitech, Razer, SteelSeries, Corsair, Sony, Xbox). Con fondo «píldora» automático sobre barras transparentes. Si lo desactivas, ZK-Custom cierra el proceso y quita su tarea.
- **Menú Inicio:** dos pestañas.
  - **1. Diseño del Menú:** 25 familias.
  - **2. Personaje / Arte PNG:** galería, más «+ Importar mi PNG», con velo oscuro automático para que el texto se lea.
- **Notificaciones:** 16 familias.

### Ventanas
- **Explorador:** 13 familias, más botones de título (Mac OS, Garuda Cyber, Synthwave, Windows XP) y marca de agua PNG opcional.
- **App Configuración, Efectos de ventana (cristal, Mica, acrílico), Esquinas, Bordes, Menús contextuales.**
  - Los navegadores conservan el cristal sin romper el contraste de los formularios web.
  - Notepad++, ZK-Custom y el monitor de batería quedan excluidos del cristal.
  - La lista de programas excluidos es editable.

### Iconos y ratón
- **Iconos:** 125 familias de packs de Windhawk, más packs de VSThemes importados. Ver [VSThemes](#vsthemesorg).
- **Cursores:** 15 familias. Los packs sin `.inf` reciben uno generado (`zk-auto.inf`).
- **Carpetas de colores, Estela del ratón, Rectángulo de selección.**

### Pantalla de bloqueo, terminal, sonidos y sistema
- **Reloj de bloqueo:** 7 familias y 14 estilos (Píxel, Flip, Vintage, Vertical, macOS, Editorial, Cyberpunk, Aura).
  - **Ajustes posibles:** alineación, desplazamiento vertical, tamaño, segundos, formato de 24 h y opacidad del cristal.
  - El mod actual (0.6) **no admite fuente ni color propios**.
- **Fuente de la terminal:** 22 Nerd Fonts con vista previa real (texto y glifos). Se sincronizan con Windows Terminal y Notepad++.
- **Esquema de sonidos:**
  - Hay 5 esquemas, más los packs importados de VSThemes.
  - Todos los `.wav` se normalizan a PCM 44,1 kHz / 16 bits al 90 % de volumen.
  - Cada esquema asigna 6 eventos: notificación, error crítico, aviso, conectar y desconectar dispositivo, y vaciar la papelera. **«Abrir programa» se deja sin sonido a propósito:** Windows lo dispara cada vez que arranca cualquier proceso, también en segundo plano, y parecía sonar solo. Al aplicar, se quita el que hubiera dejado una versión anterior de ZK-Custom; si lo pusiste tú a mano, no se toca.
  - El probador permite volumen 0–100 %, un botón por evento, «▶ Probar todo», «⏹ Detener» y muestra «🔊 Sonando: …». Nunca se acumulan sonidos.
- **Detalles visuales, Resumen.**
- **Limpieza profunda:**
  - Muestra cuánto ocupan la caché, los temas generados no usados, los imports huérfanos y los respaldos antiguos, y permite limpiarlos uno a uno o todos.
  - **«Reiniciar ZK-Custom de fábrica»** revierte **todas** las aplicaciones (`Restore.ps1 -All`). Solo si eso termina bien vacía respaldos e importados. Tus miniaturas y tus orbs se conservan.

---

## Orbs del botón Inicio

- **Fuentes:**
  - 16 orbs vectoriales HD propios.
  - El logo de Windows en colores.
  - Orbs con los colores de tu paleta.
  - **«Mis orbs»** (tu biblioteca en `assets\orbs\library\`).
- **Importar:** con *«Subir mi orb…»*, *«Importar a mi biblioteca»* o **«Importar paquete descargado de VSThemes…»**.
- **Formatos aceptados:**
  - Orbs **cuadrados** con transparencia (1:1 ±5 %).
  - **Tiras de 3 estados** (normal, ratón encima y pulsado): las de Windows 7 (`54x162`, `64x192`), las de StartIsBack/StartAllBack (`55x120`, `55x90`) y las de Windows 10 (`36x162`, `48x162`).
  - `.bmp` con fondo magenta (`#FF00FF`) o negro, que se convierten a PNG transparente.
- **Cómo se agrupan:**
  - Un pack de colores (por ejemplo, Asus ROG en 10 colores) aparece como **una familia con variantes**. Un Mega Pack aparece como orbs sueltos.
  - Si el pack trae el mismo orb en varias medidas, se queda la más grande.
- **Qué se rechaza, y por qué:** capturas de pantalla o imágenes rectangulares sin transparencia, `.gif` animados, `.ico` y `.webp`. Si un pack no trae ningún orb válido, la barra de estado dice el motivo.
- **Vista previa de los ajustes:** en *Botón Inicio*, encima de la barra aparece un panel con los 3 estados reales y tus ajustes aplicados: tamaño, crecer y girar al pasar el ratón, y pulsado.

---

## VSThemes (vsthemes.org)

- **Tarjetas:** aparecen con la etiqueta **VSThemes** en Botón Inicio, Iconos, Cursores, Fondo de pantalla y Sonidos.
  - Vienen de la página 1 de cada categoría y del **sitemap oficial**, hasta 120 por sección.
  - Hay una **semilla** (`catalog\static\vsthemes-seed.json`), así que siempre hay tarjetas aunque el sitio no responda.
  - Las miniaturas se guardan en local (`assets\thumbs\vsthemes\`).
- **Descargar:** el sitio solo permite descargar desde su web.
  1. Haz clic en una tarjeta. Se abre su ficha en tu navegador.
  2. Pulsa *Descargar* en VSThemes.
  3. ZK-Custom **detecta el archivo en tu carpeta de Descargas** durante 10 minutos, lo importa y lo selecciona solo.
  4. También puedes hacerlo a mano con **«Importar paquete descargado de VSThemes…»** en *Ajustes*.
- **Conversión segura** (siempre sobre una copia; tu descarga no se toca):
  - Admite `.zip`, `.rar`, `.7z` y `.7tsp`, también con comprimidos dentro de comprimidos.
  - Solo se conservan imágenes, cursores, iconos, vídeos, `.wav` y `.res`. Todo lo demás se descarta.
  - **Packs de iconos `.ico`:** se compila una DLL limpia de iconos.
  - **Packs 7tsp (`.res`):** se compila una DLL por cada archivo de Windows que redecoran (`imageres.dll`, `shell32.dll`…). El mod *Resource Redirect* de Windhawk los redirige sin tocar `System32`.
  - **Cursores sin `.inf`:** se genera `zk-auto.inf`.
  - **Orbs:** ver arriba.
  - **Sonidos:** normalizados al 90 %. Solo se aceptan `.wav`: un pack que solo trae `.mp3` o un instalador no se importa, y la barra de estado dice por qué.
- **Respeto al sitio:**
  - Se cumple su `robots.txt`: nada de paginación, descargas automáticas ni URL con parámetros.
  - 3–5 s de espera entre páginas.
  - **Presupuesto diario adaptativo:** empieza en 150 solicitudes al día y sube 25 tras cada sincronización correcta. Si el sitio dice «demasiadas solicitudes» o deja de responder, baja a lo gastado ese día.
  - **Pausa creciente:** 1 h → 6 h → 24 h → 3 días. Se ve en la cabecera como «⏸ VSThemes en pausa hasta …».
  - **Sincronización automática una vez al día** con ZK-Custom abierto, o con el botón **«Actualizar catálogo»**.

---

## Modo Bajos recursos

Se activa solo con ≤ 8 GB de RAM, ≤ 4 núcleos, una gráfica básica o virtual, o aceleración WPF limitada. También puedes activarlo a mano.

En este modo:
- Desactiva desenfoques, imágenes PNG superpuestas, fondos animados, la estela del ratón y la sincronización automática.
- El monitor de batería sondea cada 120 s.

`Compat.psm1` corrige además combinaciones problemáticas antes de aplicar:
- Explorador transparente sin cristal detrás.
- Mica en compilaciones antiguas.
- Menús transparentes sin tinte.
- Iconos más grandes que la barra.
- Esquinas de más de 20 px.
- Mods que se contradicen.
- Reloj de 3 líneas en una barra baja.

---

## UpdateGuard

Tras una actualización de Windows (cambio de compilación o UBR), una tarea programada actualiza los mods de Windhawk y vuelve a aplicar `config.json`. `Restore.ps1` la elimina.

---

## Línea de comandos

```powershell
# Abrir el asistente gráfico
.\Wizard.cmd

# Aplicar config.json sin interfaz (útil para replicar en otro PC).
# Si no hay config.json, lo crea a partir de la plantilla config.example.json (todo desactivado)
.\Install.cmd

# Simular sin tocar nada (el registro va a cache\dryrun\; no crea nada en backups\)
.\Install.cmd -DryRun

# Deshacer la última aplicación / una concreta / TODAS (de la más nueva a la más antigua)
.\Restore.ps1
.\Restore.ps1 -BackupDir .\backups\20261128-001815-aplicar
.\Restore.ps1 -All -Force

# Batería de pruebas automáticas (15 suites, aislada en cache\selftest\)
powershell -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest

# Recompilar el monitor de batería (lo detiene y lo relanza; si corre como administrador, usa una consola de administrador)
powershell -ExecutionPolicy Bypass -File .\tools\battery\Build-BatteryBar.ps1

# Regenerar vistas previas de fuentes y catálogos
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-FontPreviews.ps1
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-Catalog.ps1
powershell -STA -ExecutionPolicy Bypass -File .\catalog\Build-Catalog.ps1 -IndexOnly
```

---

## Dónde está cada cosa

| Ruta | Contenido |
|---|---|
| `config.json` | Tus elecciones (portable). No va en Git: se crea al abrir el asistente o desde `config.example.json`. |
| `config.example.json` | Plantilla de fábrica (todos los módulos desactivados) para una instalación nueva. |
| `backups\<fecha>-aplicar\` | Respaldo de cada aplicación (para deshacer). |
| `profiles\` | Perfiles, autoguardado, temas propios (`custom-themes\`), temas oficiales ocultos y estado de solicitudes a VSThemes. Solo en tu equipo (fuera de Git). |
| `assets\orbs\library\` | «Mis orbs» (los packs importados van en subcarpetas). |
| `assets\imported\` | Packs de VSThemes convertidos (iconos, cursores, fondos). |
| `assets\thumbs\` | Miniaturas guardadas (persistentes). |
| `cache\` | Temporales, descargas y registros de simulación. Se puede vaciar sin perder nada importante. |

---

## Problemas conocidos y soluciones

| Síntoma | Causa / solución |
|---|---|
| «VSThemes en pausa hasta…» | El sitio pidió esperar o no respondió. Se reanuda solo; no hace falta hacer nada. |
| El orb o los estilos no cambian | Pulsa «Aplicar a mi PC». Si el Registro muestra `[XX]`, revisa la línea, porque indica el mod y el motivo. |
| No se puede recompilar el monitor de batería | Se está ejecutando con permisos de administrador: lanza `Build-BatteryBar.ps1` desde una consola de administrador. |
| Un pack de orbs no entra | Solo se admiten los formatos de la sección [Orbs](#orbs-del-botón-inicio). La barra de estado dice qué imagen se rechazó y por qué. |
