# Windhawk.psm1 - instalar Windhawk y gestionar sus mods de forma automatica y oculta.
# Se usa Windhawk 2.x porque incluye windhawk-cli.exe: los mods se instalan, configuran,
# respaldan y deshacen por script, sin abrir la ventana de Windhawk.

function Resolve-ZKWindhawkPaths {
    <# Resuelve las rutas de datos/ModsSource de Windhawk soportando instalacion estandar (%ProgramData%\Windhawk),
       instalacion portable (junto a windhawk.exe) y respaldo offline en vendor\windhawk\ModsSource. #>
    param([string]$Root = '')
    $info = Get-WindhawkInfo
    $cands = New-Object System.Collections.Generic.List[string]
    if ($info -and $info.Exe) {
        $exeDir = Split-Path $info.Exe -Parent
        foreach ($rel in 'Data\ModsSource', 'ModsSource', 'Engine\ModsSource') {
            $p = Join-Path $exeDir $rel
            if (Test-Path -LiteralPath $p) { $cands.Add($p) }
        }
    }
    $pd = Join-Path $env:ProgramData 'Windhawk\ModsSource'
    if (Test-Path -LiteralPath $pd) { $cands.Add($pd) }
    $effRoot = if ($Root) { $Root } elseif ((Get-Command Get-ZKContext -ErrorAction SilentlyContinue) -and (Get-ZKContext).Root) { (Get-ZKContext).Root } else { '' }
    $vendorSrc = if ($effRoot) { Join-Path $effRoot 'vendor\windhawk\ModsSource' } else { '' }
    if ($vendorSrc -and (Test-Path -LiteralPath $vendorSrc)) { $cands.Add($vendorSrc) }
    $modsSource = if ($cands.Count) { $cands[0] } else { $pd }
    $isPortable = ($info -and $info.Exe -and $modsSource.StartsWith((Split-Path $info.Exe -Parent), [StringComparison]::OrdinalIgnoreCase))
    [pscustomobject]@{
        Installed      = [bool]($info -and $info.Installed)
        IsPortable     = $isPortable
        Exe            = if ($info) { $info.Exe } else { $null }
        Cli            = if ($info) { $info.Cli } else { $null }
        ModsSourceDir  = $modsSource
        VendorSourceDir = $vendorSrc
        SearchPaths    = $cands.ToArray()
    }
}

function Get-WindhawkInfo {
    $keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $u = Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Windhawk*' } | Select-Object -First 1
    $dirs = @()
    if ($u -and $u.InstallLocation) { $dirs += $u.InstallLocation.Trim('"') }
    if ($u -and $u.UninstallString)  { $dirs += Split-Path ($u.UninstallString.Trim('"') -replace '"\s.*$', '') -Parent }
    $dirs += "$env:ProgramFiles\Windhawk", "${env:ProgramFiles(x86)}\Windhawk"
    $cli = $null; $exe = $null
    foreach ($d in ($dirs | Where-Object { $_ } | Select-Object -Unique)) {
        if (-not $cli -and (Test-Path (Join-Path $d 'windhawk-cli.exe'))) { $cli = Join-Path $d 'windhawk-cli.exe' }
        if (-not $exe -and (Test-Path (Join-Path $d 'windhawk.exe')))     { $exe = Join-Path $d 'windhawk.exe' }
    }
    $ver = if ($u) { $u.DisplayVersion } else { $null }
    if (-not $ver -and $cli) { try { $ver = ((& $cli --version 2>$null) -replace '^\S+\s+', '').Trim() } catch { } }
    [pscustomobject]@{ Installed = [bool]($u -or $exe); Version = $ver; Exe = $exe; Cli = $cli }
}

function Install-Windhawk {
    <# Instala (o actualiza a) la ultima Windhawk 2.x de GitHub, que trae la CLI. Se verifica por SHA-256. #>
    $info = Get-WindhawkInfo
    if ($info.Cli) { Write-Step "Windhawk $($info.Version) ya esta instalado" -Level Skip; return }
    # En simulacion no se consulta GitHub: el -DryRun debe funcionar sin conexion a internet
    if ((Get-ZKContext).DryRun) { Write-Step 'Descargar e instalar Windhawk 2.x (GitHub, verificado por SHA-256) en silencio' -Level Skip; return }
    $a = Get-GitHubReleaseAsset -Repo 'ramensoftware/windhawk' -Pattern '^windhawk_setup\.exe$' -IncludePrerelease
    if (-not $a.Sha256) { throw "GitHub no publica el hash de Windhawk $($a.Tag); no se instala sin verificar." }
    $file = Save-Download -Url $a.Url -FileName "windhawk-$($a.Tag)-setup.exe" -Sha256 $a.Sha256 -Size $a.Size -RequireSha256
    $sig = Get-AuthenticodeSignature -LiteralPath $file
    if ($sig.Status -ne 'Valid') { Write-Step "El instalador no tiene firma digital valida ($($sig.Status)); el SHA-256 si coincide con el publicado en GitHub." -Level Warn }
    Write-Step "Instalando Windhawk $($a.Tag) en segundo plano..."
    $p = Start-Process -FilePath $file -ArgumentList '/S', '/STANDARD' -Wait -PassThru -WindowStyle Hidden
    # El instalador descargado no se conserva en cache\ (ningun .exe de internet se guarda tras usarlo)
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if ($p.ExitCode -ne 0) { throw "El instalador de Windhawk devolvio $($p.ExitCode)." }
    for ($i = 0; $i -lt 20 -and -not (Get-WindhawkInfo).Cli; $i++) { Start-Sleep -Milliseconds 500 }
    if (-not (Get-WindhawkInfo).Cli) { throw 'Windhawk se instalo pero no aparece windhawk-cli.exe.' }
    Write-Step "Windhawk $($a.Tag) instalado" -Level Ok
}

function Invoke-WindhawkCli {
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$AllowFailure)
    $cli = (Get-WindhawkInfo).Cli
    if (-not $cli) { throw 'windhawk-cli.exe no esta disponible.' }
    $out = & $cli @Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -and -not $AllowFailure) { throw "windhawk-cli $($Arguments -join ' ') fallo ($LASTEXITCODE): $out" }
    [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $out }
}

function Hide-Windhawk {
    <# Quita el icono de la bandeja, evita que se abran ventanas y cierra la interfaz si se abrio. #>
    if ((Get-ZKContext).DryRun) { Write-Step 'Ocultar Windhawk (sin icono ni ventanas)' -Level Skip; return }
    $failed = @()
    foreach ($kv in @(@('hideTrayIcon', 'true'), @('dontAutoShowToolkit', 'true'), @('disableToolkitHotkey', 'true'), @('disableUpdateCheck', 'true'))) {
        $r = Invoke-WindhawkCli -Arguments @('app', 'settings', 'set', $kv[0], $kv[1], '--quiet') -AllowFailure
        if ($r.ExitCode -ne 0) { $failed += $kv[0] }
    }
    if ($failed) { Write-Step "No se pudo ocultar Windhawk ($($failed -join ', ')): ejecuta ZK-Custom como administrador" -Level Warn }
    Get-Process windhawk-ui -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    # El proceso de bandeja (no el servicio) se cierra para que desaparezca el icono; los mods siguen activos
    $tray = Get-CimInstance Win32_Process -Filter "Name='windhawk.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'tray-only' }
    foreach ($t in $tray) { Stop-Process -Id $t.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-Step 'Windhawk trabaja oculto (sin icono en la bandeja)' -Level Ok
}

function Get-WindhawkModList {
    $r = Invoke-WindhawkCli -Arguments @('mod', 'list') -AllowFailure
    @($r.Output -split "`r?`n" | Where-Object { $_ -match '\S' } | ForEach-Object { ($_ -split "`t")[0].Trim() })
}

function Set-WindhawkMod {
    <# Instala (si falta) un mod, aplica sus ajustes y lo activa. Devuelve $true si lo ha instalado ahora. #>
    param([Parameter(Mandatory)][string]$Id, $Settings, [bool]$Enabled = $true, [string[]]$Installed = @())
    $ctx = Get-ZKContext
    # BUG-003: ningun perfil o archivo importado puede dejar la barra sin Inicio ni iconos de apps
    if ($Id -eq 'windows-11-taskbar-styler' -and $Enabled -and $Settings) { $Settings = ConvertTo-ZKSafeTaskbarSettings $Settings }
    $pairs = @()
    foreach ($p in (ConvertTo-Hashtable $Settings).GetEnumerator()) {
        $v = if ($p.Value -is [bool]) { $p.Value.ToString().ToLower() } else { [string]$p.Value }
        $pairs += "$($p.Key)=$v"
    }
    if (-not $Enabled) {
        # "Sin estilo": se desactiva si esta instalado; nunca se instala para desactivarlo
        if ($ctx.DryRun) { Write-Step "Desactivar mod $Id (si esta instalado)" -Level Skip; return $false }
        if ($Id -in $Installed) {
            Invoke-WindhawkCli -Arguments @('mod', 'disable', $Id, '--quiet') -AllowFailure | Out-Null
            Write-Step "Mod $Id desactivado" -Level Ok
        } else { Write-Step "Mod $Id no esta instalado; nada que desactivar" -Level Skip }
        $whPaths = Resolve-ZKWindhawkPaths
        if ($Id -eq 'translucent-windows' -and (Test-Path -LiteralPath (Join-Path $whPaths.ModsSourceDir "$script:ZKPatchedTwId.wh.cpp"))) {
            Invoke-WindhawkCli -Arguments @('mod', 'disable', $script:ZKPatchedTwId, '--quiet') -AllowFailure | Out-Null   # la copia con el parche de texto
        }
        return $false
    }
    if ($ctx.DryRun) { Write-Step "Mod $Id$(if ($pairs) { ': ' + ($pairs -join ', ') })" -Level Skip; return $false }
    $added = $false
    if ($Id -notin $Installed) {
        Write-Step "Instalando mod $Id..."
        Invoke-WindhawkCli -Arguments @('mod', 'install', $Id, '--quiet') | Out-Null
        $added = $true
    }
    # Politica P0: nunca ejecutar 'mod update' automatico en caliente al aplicar estilos diarios (evita romper el parche
    # zk11 o los stylers XAML en vivo). Las versiones probadas se fijan en vendor\windhawk\mods-lock.json y solo se
    # actualizan de forma controlada desde tools\Watch-WindowsUpdate.ps1 con respaldo previo del .wh.cpp.
    $applyId = if ($Id -eq 'translucent-windows') { [string](Install-ZKTranslucentTextPatch | Select-Object -Last 1) } else { $Id }
    # Con el mod original (sin parche) el "cristal en el marco" no existe: esos programas pasan a "Sin intervencion"
    if ($Id -eq 'translucent-windows' -and $applyId -eq 'translucent-windows') { $Settings = ConvertTo-ZKUnpatchedSafeSettings $Settings }
    if ($pairs) { Write-WindhawkModSettings -Id $applyId -Settings $Settings }
    # Exclusion mutua en el Boton Inicio: el orb y el coloreador del logo nunca deben quedar activos a la vez
    if ($Id -eq 'start-button-replacer' -and 'taskbar-start-button-colorizer' -in $Installed) {
        Invoke-WindhawkCli -Arguments @('mod', 'disable', 'taskbar-start-button-colorizer', '--quiet') -AllowFailure | Out-Null
    } elseif ($Id -eq 'taskbar-start-button-colorizer' -and 'start-button-replacer' -in $Installed) {
        Invoke-WindhawkCli -Arguments @('mod', 'disable', 'start-button-replacer', '--quiet') -AllowFailure | Out-Null
    }
    Invoke-WindhawkCli -Arguments @('mod', 'enable', $applyId, '--quiet') -AllowFailure | Out-Null
    $shown = @($pairs | Where-Object { $_ -notmatch '^(controlStyles|themeResourceVariables)\[' })
    $extra = @($pairs).Count - $shown.Count
    Write-Step "Mod $Id activo$(if ($shown) { ': ' + ($shown -join ', ') })$(if ($extra) { " (+$extra ajustes de color/forma)" })" -Level Ok
    $added
}

function Test-ZKSafeStylerValue {
    <# $true si un valor de estilo (XAML de los stylers de Windhawk) no contiene construcciones que puedan ejecutar o
       cargar codigo: ObjectDataProvider, x:Class, x:Code, clr-namespace/assembly, XamlReader, Process, ResourceDictionary
       remotos (Source=http/UNC). Los estilos vienen de catalogos y paquetes descargados. #>
    param([AllowEmptyString()][string]$Value)
    if (-not $Value) { return $true }
    $bad = 'ObjectDataProvider|x:Class|x:Code|x:FactoryMethod|clr-namespace|assembly\s*=|XamlReader|System\.Diagnostics|Process\.Start|MethodName\s*=|ObjectType\s*=|Source\s*=\s*"(https?:|\\\\|file:)'
    -not ($Value -match $bad)
}

function ConvertTo-ZKSafeStylerSettings($Settings) {
    <# Quita (y avisa) los estilos con XAML peligroso antes de escribirlos en Windhawk. #>
    $h = ConvertTo-Hashtable $Settings
    $dropped = @()
    foreach ($k in @($h.Keys)) {
        $v = $h[$k]
        if ($v -is [string] -and $k -match '(styles|Styles|resourceVariables|themeResourceVariables|styleConstants)' -and -not (Test-ZKSafeStylerValue -Value $v)) { $h.Remove($k); $dropped += $k }
    }
    if ($dropped) { Write-Step "Estilos con XAML no permitido descartados ($($dropped -join ', '))" -Level Warn }
    $h
}

function Set-ZKGlassStatus([string]$State, [string]$Version, [string]$Detail, [string]$Sha256 = '') {
    <# cache\glass-status.json: la cabecera del asistente avisa si el cristal usa la red de seguridad.
       Escritura atomica (temporal + reemplazo): nunca queda a medias. Sin contexto de instalacion (llamada suelta,
       proceso elevado) usa la carpeta del proyecto; antes salia en silencio y el estado quedaba desfasado. #>
    try {
        $root = (Get-ZKContext).Root
        if (-not $root) { $root = Split-Path $PSScriptRoot -Parent }
        $dir = Join-Path $root 'cache'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $p = Join-Path $dir 'glass-status.json'
        $data = [ordered]@{ state = $State; version = $Version; sha256 = $Sha256; detail = $Detail; when = (Get-Date -Format 's') }
        $tmp = "$p.$PID.tmp"
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json $data), (New-Object Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $p) { [IO.File]::Replace($tmp, $p, [NullString]::Value) }   # $null llegaria como '' (ruta invalida) else { [IO.File]::Move($tmp, $p) }
    } catch {
        Remove-Item -LiteralPath "$p.$PID.tmp" -Force -ErrorAction SilentlyContinue
        if (Get-Command Write-Step -ErrorAction SilentlyContinue) { Write-Step "No se pudo actualizar cache\glass-status.json: $($_.Exception.Message)" -Level Warn }
    }
}

function Get-ZKSourceHash([AllowEmptyString()][string]$Source) {
    <# SHA-256 del codigo de un mod normalizado (saltos de linea LF, sin espacios al final): decide si hay que recompilar. #>
    $norm = ($Source -replace "`r`n", "`n").TrimEnd()
    $sha = [Security.Cryptography.SHA256]::Create()
    try { -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($norm)) | ForEach-Object { $_.ToString('x2') }) } finally { $sha.Dispose() }
}

$script:ZKStylerAutoFixKeys = @(
    'windows-11-notification-center-styler|Densy'
    'windows-11-notification-center-styler|WindowGlass'
    'windows-11-notification-center-styler|WindowGlass_variant_alternative'
    'windows-11-settings-styler|Translucent_Seamless'
    'windows-11-settings-styler|Translucent_Settings11'
    'windows-11-settings-styler|WindowGlass'
    'windows-11-settings-styler|StoreFrame11'
    'windows-11-settings-styler|OLED_variant_ModrinthGreen'
    'windows-11-settings-styler|OLED_variant_SystemAscent'
)

function Test-ZKStylerThemeAutoFixed {
    <# $true si ZK-Custom corrige automaticamente los errores XAML de este tema de serie (o si no tiene errores propios,
       como Fluid que solo heredo el aviso de Densy en la auditoria). #>
    param([Parameter(Mandatory)][string]$ModId, [Parameter(Mandatory)][string]$ThemeName)
    $k = "$ModId|$ThemeName"
    ($k -in $script:ZKStylerAutoFixKeys) -or ($k -eq 'windows-11-notification-center-styler|Fluid')
}

function ConvertFrom-ZKCSharpWideString([string]$Raw) {
    <# Desescapa una cadena C++ L"..." (\", \\, \uXXXX, \n, \r, \t) conservando todos los glifos Unicode. #>
    if (-not $Raw) { return '' }
    [regex]::Replace($Raw, '\\(u([0-9A-Fa-f]{4})|"|\\|n|r|t)', {
        param($m)
        $g = $m.Groups[1].Value
        if ($g.StartsWith('u')) { return [string][char]([Convert]::ToInt32($m.Groups[2].Value, 16)) }
        switch ($g) {
            '"'  { '"' }
            '\'  { '\' }
            'n'  { "`n" }
            'r'  { "`r" }
            't'  { "`t" }
            default { $m.Value }
        }
    })
}

function Resolve-ZKFixedStylerTheme {
    <# Expande y repara al vuelo los 9 temas de serie de Windhawk con errores XAML comprobados (P4) leyendo su definicion
       exacta del .wh.cpp instalado y corrigiendo solo las erratas/constantes faltantes SIN quitar efectos visuales.
       Conserva ademas cualquier controlStyle/constante/variable extra que el usuario haya ajustado en ZK-Custom. #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]$Settings,
        [string]$ModSourcePath = ''
    )
    $h = ConvertTo-Hashtable $Settings
    $themeName = [string]$h['theme']
    if (-not $themeName -or ("$Id|$themeName" -notin $script:ZKStylerAutoFixKeys)) { return $h }

    $srcPath = $ModSourcePath
    if (-not $srcPath) {
        $whp = Resolve-ZKWindhawkPaths
        foreach ($d in @($whp.SearchPaths)) {
            $cand = Join-Path $d "$Id.wh.cpp"
            if (Test-Path -LiteralPath $cand) { $srcPath = $cand; break }
        }
        if (-not $srcPath) { $srcPath = Join-Path $whp.ModsSourceDir "$Id.wh.cpp" }
    }
    if (-not (Test-Path -LiteralPath $srcPath)) { return $h }

    $src = [IO.File]::ReadAllText($srcPath, [Text.Encoding]::UTF8)
    $marker = "const Theme g_theme$themeName ="
    $start = $src.IndexOf($marker, [StringComparison]::Ordinal)
    if ($start -lt 0) { return $h }
    $next = $src.IndexOf('const Theme g_theme', $start + $marker.Length, [StringComparison]::Ordinal)
    $endMap = $src.IndexOf('std::unordered_map', $start + $marker.Length, [StringComparison]::Ordinal)
    $stop = if ($next -gt 0 -and ($endMap -lt 0 -or $next -lt $endMap)) { $next } elseif ($endMap -gt 0) { $endMap } else { $src.Length }
    $block = $src.Substring($start, $stop - $start)

    # Helper: encuentra el '}' de cierre que corresponde a un '{' ignorando llaves dentro de cadenas C++ "..."
    $findCloseBrace = {
        param([string]$Text, [int]$OpenIdx)
        $depth = 0; $inStr = $false; $esc = $false
        for ($j = $OpenIdx; $j -lt $Text.Length; $j++) {
            $ch = $Text[$j]
            if ($inStr) {
                if ($esc) { $esc = $false }
                elseif ($ch -eq '\') { $esc = $true }
                elseif ($ch -eq '"') { $inStr = $false }
            } else {
                if ($ch -eq '"') { $inStr = $true }
                elseif ($ch -eq '{') { $depth++ }
                elseif ($ch -eq '}') { $depth--; if ($depth -eq 0) { return $j } }
            }
        }
        -1
    }

    # 1. Extraer los ThemeTargetStyles{L"target", { L"style1", ... }} respetando {{...}} y {ThemeResource ...} dentro de cadenas
    $targets = New-Object System.Collections.Generic.List[object]
    $rxStr = 'L"((?:[^"\\]|\\.)*)"'
    $lastTargetEnd = 0
    $pos = 0
    while ($pos -lt $block.Length) {
        $idx = $block.IndexOf('ThemeTargetStyles', $pos, [StringComparison]::Ordinal)
        if ($idx -lt 0) { break }
        $openOuter = $block.IndexOf('{', $idx)
        if ($openOuter -lt 0) { break }
        $closeOuter = & $findCloseBrace $block $openOuter
        if ($closeOuter -lt 0) { break }
        $entry = $block.Substring($openOuter + 1, $closeOuter - $openOuter - 1)
        $lastTargetEnd = $closeOuter + 1
        $pos = $lastTargetEnd

        $mTgt = [regex]::Match($entry, $rxStr)
        if (-not $mTgt.Success) { continue }
        $tgt = ConvertFrom-ZKCSharpWideString $mTgt.Groups[1].Value
        $openInner = $entry.IndexOf('{', $mTgt.Index + $mTgt.Length)
        if ($openInner -lt 0) { continue }
        $closeInner = & $findCloseBrace $entry $openInner
        if ($closeInner -lt 0) { continue }
        $inner = $entry.Substring($openInner + 1, $closeInner - $openInner - 1)

        $stList = New-Object System.Collections.Generic.List[string]
        foreach ($sm in [regex]::Matches($inner, $rxStr)) {
            $sv = ConvertFrom-ZKCSharpWideString $sm.Groups[1].Value
            # Reparaciones quirurgicas sin perdida de efectos:
            if ($sv -match '^Heigt=(.+)$') { $sv = "Height=$($Matches[1])" }
            elseif ($sv -match '^Background\s*=\s*$') { $sv = 'Background=Transparent' }
            elseif ($sv -ceq 'Visibility=Hidden') { $sv = 'Visibility=Collapsed' }
            elseif ($sv -eq 'Background:=$$Frosted') { $sv = 'Background:=$Frosted' }
            elseif ($tgt -eq 'SplitView#RootSplitView' -and $sv -match '^PaneBorder(Thickness|Brush)\s*:?=') { continue }
            $stList.Add($sv)
        }
        if ($stList.Count) { $targets.Add([pscustomobject]@{ Target = $tgt; Styles = $stList.ToArray() }) }
    }
    if (-not $targets.Count) { return $h }

    # 2. Extraer los bloques opcionales { styleConstants } y { themeResourceVariables } tras el ultimo ThemeTargetStyles
    $tail = $block.Substring($lastTargetEnd)
    $tailGroups = New-Object System.Collections.Generic.List[string]
    $ti = 0
    while ($ti -lt $tail.Length) {
        $open = $tail.IndexOf('{', $ti)
        if ($open -lt 0) { break }
        $close = & $findCloseBrace $tail $open
        if ($close -lt 0) { break }
        $tailGroups.Add($tail.Substring($open + 1, $close - $open - 1))
        $ti = $close + 1
    }
    $consts = New-Object System.Collections.Generic.List[string]
    $resVars = New-Object System.Collections.Generic.List[string]
    if ($tailGroups.Count -ge 1) {
        foreach ($cm in [regex]::Matches($tailGroups[0], $rxStr)) { $consts.Add((ConvertFrom-ZKCSharpWideString $cm.Groups[1].Value)) }
    }
    if ($tailGroups.Count -ge 2) {
        foreach ($rm in [regex]::Matches($tailGroups[1], $rxStr)) { $resVars.Add((ConvertFrom-ZKCSharpWideString $rm.Groups[1].Value)) }
    }

    # 3. Completar constantes/recursos que el autor del tema uso pero olvido declarar (restaura los efectos que fallaban)
    $allStylesText = ($targets | ForEach-Object { $_.Styles }) -join "`n"
    $hasConst = { param([string]$n) @($consts | Where-Object { $_ -match "^$([regex]::Escape($n))\s*=" }).Count -gt 0 }
    $hasRes   = { param([string]$n) @($resVars | Where-Object { $_ -match "^$([regex]::Escape($n))(@|\s*=)" }).Count -gt 0 }
    if ($allStylesText -match '\$MainContentBG\b' -and -not (& $hasConst 'MainContentBG')) {
        $consts.Add('MainContentBG=$overlay')
    }
    if ($allStylesText -match '\$BgBorder\b' -and -not (& $hasConst 'BgBorder')) {
        $consts.Add('BgBorder=<SolidColorBrush Color="{ThemeResource Border}" />')
        if (-not (& $hasRes 'Border')) { $resVars.Add('Border@Light=#0F000000'); $resVars.Add('Border@Dark=#19000000') }
    }
    if ($allStylesText -match '\$OutRadius\b' -and -not (& $hasConst 'OutRadius')) { $consts.Add('OutRadius=8') }
    if ($allStylesText -match '\$InRadius\b'  -and -not (& $hasConst 'InRadius'))  { $consts.Add('InRadius=12') }
    if ($allStylesText -match '\{ThemeResource Accent\}' -and -not (& $hasRes 'Accent')) {
        $resVars.Add('Accent@Dark={ThemeResource SystemAccentColorLight2}')
        $resVars.Add('Accent@Light={ThemeResource SystemAccentColorDark1}')
    }

    # 4. Conservar cualquier ajuste extra del usuario (transparencia, radio, borde...) y anexarlo al final
    $extraCs = @{}
    $extraConsts = New-Object System.Collections.Generic.List[string]
    $extraRes = New-Object System.Collections.Generic.List[string]
    $out = [ordered]@{}
    foreach ($k in @($h.Keys)) {
        if ($k -eq 'theme') { continue }
        if ($k -match '^controlStyles\[(\d+)\]\.(target|styles\[(\d+)\])$') {
            $idx = [int]$Matches[1]
            if (-not $extraCs.ContainsKey($idx)) { $extraCs[$idx] = @{ Target = ''; Styles = @{} } }
            if ($Matches[2] -eq 'target') { $extraCs[$idx].Target = [string]$h[$k] }
            else { $extraCs[$idx].Styles[[int]$Matches[3]] = [string]$h[$k] }
        } elseif ($k -match '^styleConstants\[(\d+)\]$') {
            $extraConsts.Add([string]$h[$k])
        } elseif ($k -match '^themeResourceVariables\[(\d+)\]$') {
            $extraRes.Add([string]$h[$k])
        } else {
            $out[$k] = $h[$k]
        }
    }

    $out['theme'] = ''
    $ci = 0
    foreach ($t in $targets) {
        $out["controlStyles[$ci].target"] = $t.Target
        for ($si = 0; $si -lt $t.Styles.Count; $si++) { $out["controlStyles[$ci].styles[$si]"] = $t.Styles[$si] }
        $ci++
    }
    foreach ($idx in ($extraCs.Keys | Sort-Object)) {
        $ec = $extraCs[$idx]
        if (-not $ec.Target) { continue }
        $out["controlStyles[$ci].target"] = $ec.Target
        $si = 0
        foreach ($sk in ($ec.Styles.Keys | Sort-Object)) { $out["controlStyles[$ci].styles[$si]"] = $ec.Styles[$sk]; $si++ }
        $ci++
    }
    $ki = 0
    foreach ($c in $consts)      { $out["styleConstants[$ki]"] = $c; $ki++ }
    foreach ($c in $extraConsts) { if ($c) { $out["styleConstants[$ki]"] = $c; $ki++ } }
    $ri = 0
    foreach ($r in $resVars)     { $out["themeResourceVariables[$ri]"] = $r; $ri++ }
    foreach ($r in $extraRes)    { if ($r) { $out["themeResourceVariables[$ri]"] = $r; $ri++ } }

    if (Get-Command Write-Step -ErrorAction SilentlyContinue) {
        Write-Step "Tema $themeName ($Id): errores XAML corregidos automaticamente (sin quitar efectos)" -Level Ok
    }
    $out
}

# Opacidad minima del tinte del cristal de Translucent Windows (AARRGGBB). Medido el 02/12/2026 con un fondo BLANCO detras
# (peor caso de un fondo animado de Lively): 3A -> 1,59:1 · 70 -> 2,60 · 90 -> 3,63 · A0 -> 4,33 · B0 -> 5,19 · C0 -> 6,26.
# B0 es la primera que cumple WCAG 4,5:1 con cualquier fondo; el desenfoque sigue visible.
$script:ZKMinGlassTintAlpha = 0xB0
function ConvertTo-ZKLegibleGlassTint {
    param([Parameter(Mandatory)][string]$Tint)
    if ($Tint -notmatch '^[0-9A-Fa-f]{8}$') { return $Tint }
    if ([Convert]::ToInt32($Tint.Substring(0, 2), 16) -ge $script:ZKMinGlassTintAlpha) { return $Tint.ToUpper() }
    ('{0:X2}' -f $script:ZKMinGlassTintAlpha) + $Tint.Substring(2).ToUpper()
}

function Write-WindhawkModSettings {
    <# Escribe TODOS los ajustes del mod: los valores por defecto + los elegidos. Asi no quedan restos
       de una personalizacion anterior (por ejemplo, colores que ya no se usan). #>
    param([Parameter(Mandatory)][string]$Id, $Settings)
    $wanted = Resolve-ZKFixedStylerTheme -Id $Id -Settings (ConvertTo-ZKSafeStylerSettings $Settings)
    if ($Id -match 'translucent-windows$') {   # tinte legible con cualquier fondo (perfiles, temas importados, reparacion)
        foreach ($k in @($wanted.Keys | Where-Object { $_ -like '*AccentBlurBehind' })) { $wanted[$k] = ConvertTo-ZKLegibleGlassTint ([string]$wanted[$k]) }
    }
    $all = [ordered]@{}
    $r = Invoke-WindhawkCli -Arguments @('mod', 'settings', 'defaults', $Id, '--json') -AllowFailure
    try { $def = ($r.Output | ConvertFrom-Json).data.settings; foreach ($p in $def.PSObject.Properties) { $all[$p.Name] = $p.Value } } catch { }
    # Ajustes que la versión instalada del mod ya no declara (p. ej. 'position' en lock-screen-clock-styler 0.6): se
    # omiten con aviso en vez de que windhawk-cli rechace el mod entero. Las listas (clave[N].x) se comparan con [0].
    if ($all.Count) {
        $dropped = @()
        foreach ($k in @($wanted.Keys)) {
            $norm = $k -replace '\[\d+\]', '[0]'
            if (-not $all.Contains($k) -and -not $all.Contains($norm)) { $dropped += $k; $wanted.Remove($k) }
        }
        if ($dropped.Count) { Write-Step "Mod ${Id}: ajustes no declarados en esta versión omitidos ($($dropped -join ', '))" -Level Warn }
    }
    # Las listas por defecto traen una entrada vacia [0]; si se rellena la lista, se quitan
    foreach ($list in 'controlStyles', 'themeResourceVariables', 'styleConstants', 'RuledPrograms') {
        if (@($wanted.Keys | Where-Object { $_ -like "$list[[]*" }).Count) {
            foreach ($k in @($all.Keys | Where-Object { $_ -like "$list[[]*" })) { $all.Remove($k) }
        }
    }
    foreach ($k in @($wanted.Keys)) {
        $v = $wanted[$k]
        if ($v -is [bool]) { $v = [int]$v }
        $all[$k] = $v
    }
    $tmp = Join-Path $env:TEMP "zk-wh-$Id.json"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json $all -Depth 4), (New-Object Text.UTF8Encoding($false)))
    try { Invoke-WindhawkCli -Arguments @('mod', 'settings', 'write', $Id, $tmp, '--quiet') | Out-Null }
    finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
}

function Get-WindhawkModSettings {
    <# Todos los ajustes guardados de un mod (solo lectura, una llamada a la CLI). $null si no se pueden leer. #>
    param([Parameter(Mandatory)][string]$Id)
    $r = Invoke-WindhawkCli -Arguments @('mod', 'settings', 'get', $Id, '--json') -AllowFailure
    if ($r.ExitCode -ne 0) { return $null }
    try { ($r.Output | ConvertFrom-Json).data.settings } catch { $null }
}

function Get-WindhawkModSetting {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Key)
    $s = Get-WindhawkModSettings -Id $Id
    if ($s) { $s.$Key } else { $null }
}

function Get-ZKActiveTranslucentModId {
    <# Id de Translucent Windows que Windhawk tiene ACTIVO (solo lectura): el parche 'local@translucent-windows' si esta
       activado, si no el original 'translucent-windows'; $null si ninguno lo esta (BUG-009). #>
    $r = Invoke-WindhawkCli -Arguments @('mod', 'list', '--json') -AllowFailure
    if ($r.ExitCode -ne 0) { return $null }
    try { $mods = @(($r.Output | ConvertFrom-Json).data.mods) } catch { return $null }
    foreach ($id in $script:ZKPatchedTwId, 'translucent-windows') {
        if (@($mods | Where-Object { $_.id -eq $id -and $_.enabled }).Count) { return $id }
    }
    $null
}

function Restore-SystemColors {
    <# Translucent Windows puede dejar cambiados los colores de sistema (HKCU\Control Panel\Colors) al quitarlo.
       Se vuelve a la copia tomada antes de activarlo por primera vez. #>
    param([Parameter(Mandatory)][string]$Baseline)
    if ((Get-ZKContext).DryRun) { Write-Step 'Restaurar colores de sistema' -Level Skip; return }
    if (-not (Test-Path $Baseline)) { return }
    Backup-RegistryKey -Path 'HKCU:\Control Panel\Colors'
    & reg.exe import $Baseline 2>$null
    if ($LASTEXITCODE -eq 0) {
        Send-SettingChange -Message 0x0015                       # WM_SYSCOLORCHANGE
        Send-SettingChange -Message 0x001A -Area 'ImmersiveColorSet'
        Remove-Item $Baseline -Force -ErrorAction SilentlyContinue   # la proxima activacion toma una copia nueva
        Write-Step 'Colores de sistema restaurados (sin restos del cristal)' -Level Ok
    } else { Write-Step 'No se pudieron restaurar los colores de sistema; cambia a otro tema de Windows y vuelve' -Level Warn }
}

function Clear-IconCache {
    <# Los iconos nuevos no se ven hasta vaciar la cache de iconos del Explorador. #>
    if ((Get-ZKContext).DryRun) { Write-Step 'Vaciar la cache de iconos' -Level Skip; return }
    # Sin "ie4uinit -show": se llama con el Explorador cerrado y podia relanzar un explorer.exe mientras se escribian
    # mods. El refresco lo hace Restart-Explorer con SHChangeNotify cuando la barra ya existe (+2500 ms).
    $dir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
    Get-ChildItem $dir -Filter 'iconcache_*.db' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Step 'Cache de iconos vaciada (se regenera al reiniciar el Explorador)' -Level Ok
}

function Invoke-PendingIconChange {
    <# Cambia el pack de iconos con el Explorador cerrado (lo llama Restart-Explorer al final de Install.ps1).
       Asi el mod no muestra su pregunta de la cache ni el Explorador se reinicia dos veces. #>
    $p = $global:ZKPendingIcon
    if (-not $p) { return }
    $global:ZKPendingIcon = $null
    try {
        if (Set-WindhawkMod -Id 'icon-resource-redirect' -Settings $p.Settings -Enabled $p.Enabled -Installed $p.Installed) {
            Add-Content $p.AddedFile 'icon-resource-redirect' -Encoding UTF8
        }
        Start-Sleep -Seconds 2   # el mod descarga el pack
        Clear-IconCache
    } catch { Write-Step "Mod icon-resource-redirect: $($_.Exception.Message)" -Level Error }
}

# ---------- Parche de contraste de texto para Translucent Windows ----------
# Con "Windows theme custom rendering" el mod vuelve transparente el fondo de los programas de tema claro, pero
# compone su texto GDI con el color original: texto negro sobre cristal oscuro, ilegible/emborronado (caso real:
# Programa de instalacion de Windows / Media Creation Tool). El parche, al componer cada texto, mira el fondo real
# bajo el texto; si texto y fondo son oscuros, aclara el texto (conserva el tono). El cristal no se toca.
# Se aplica sobre el codigo del mod instalado (no es una copia fija), asi sobrevive a sus actualizaciones.
$script:ZKTextPatchMarker = 'ZK-PATCH text-contrast v16'
$script:ZKTextPatchColorOld = @'
    BYTE pxBlue = GetBValue(GetTextColor(hdc));
    BYTE pxGreen = GetGValue(GetTextColor(hdc));
    BYTE pxRed = GetRValue(GetTextColor(hdc));
'@
$script:ZKTextPatchColorNew = @'
    COLORREF zkTextColor = ZkReadableTextColor(hdc, pTextRect, GetTextColor(hdc));
    BYTE pxBlue = GetBValue(zkTextColor);
    BYTE pxGreen = GetGValue(zkTextColor);
    BYTE pxRed = GetRValue(zkTextColor);
'@
$script:ZKTextPatchHelper = @'
// ZK-PATCH text-contrast v1 (ZK-Custom): texto oscuro sobre fondo oscuro/cristal -> se aclara conservando el tono.
static INT ZkLuma(COLORREF c) { return (GetRValue(c) * 299 + GetGValue(c) * 587 + GetBValue(c) * 114) / 1000; }
static COLORREF ZkReadableTextColor(HDC hdc, LPCRECT rc, COLORREF txt)
{
    if (!rc || ZkLuma(txt) >= 110)
        return txt;
    const POINT pts[4] = { {rc->left, rc->top}, {rc->right - 1, rc->top}, {rc->left, rc->bottom - 1}, {rc->right - 1, rc->bottom - 1} };
    INT sum = 0, n = 0;
    for (const POINT& p : pts) {
        COLORREF c = GetPixel(hdc, p.x, p.y);
        if (c == CLR_INVALID)
            continue;
        sum += ZkLuma(c);
        n++;
    }
    if (n && sum / n >= 110)   // fondo claro real (botones, cuadros blancos): el texto oscuro ya se lee
        return txt;
    auto up = [](BYTE v) -> BYTE { return (BYTE)(v + ((255 - v) * 7) / 8); };
    return RGB(up(GetRValue(txt)), up(GetGValue(txt)), up(GetBValue(txt)));
}

BOOL ExtTextOutComposition(HDC hdc, HPAINTBUFFER hpb, LPCRECT pTextRect)
'@
$script:ZKTextPatchPaint = @'
// ZK-PATCH text-contrast v16 (ZK-Custom). Matriz de niveles por proceso (ajustes ZkUntouchedApps / ZkFrameOnlyApps /
// ZkTextFixApps que escribe Compat.psm1; listas separadas por ';', admiten * y ?, y rutas completas si llevan '\'):
//  - Nivel 4, sin intervencion (ZkUntouchedApps): desactiva ganchos y efectos por completo (Notepad++ y apps con tema propio).
//  - Nivel 2, solo marco (predeterminado desde zk19; tambien ZkFrameOnlyApps): efecto solo en barra de titulo y bordes,
//    interior nativo. Las familias #32770 y TkTopLevel (y sus hijos) conservan el cristal interior con tinte.
//  - Nivel 3, arreglo de texto (msiexec, instalador de Windows, MediaCreationTool): recompone texto RichEdit/Static/#32770 sobre el cristal.
static decltype(&BeginPaint) ZkBeginPaint_orig = nullptr;
static decltype(&EndPaint) ZkEndPaint_orig = nullptr;
struct ZkPaintRedirect { HWND hwnd; HDC realDC; HPAINTBUFFER hpb; };
static thread_local ZkPaintRedirect g_zkPaint[8];
static thread_local INT g_zkPaintDepth = 0;
static INT g_zkUntouched = -1;   // -1 = sin calcular
static INT g_zkFrameOnly = -1;
static INT g_zkTextFix = -1;
static BOOL ZkIsGlassFamily(HWND hWnd);   // zk19/zk20: definidas con el cristal con tinte
static HWND ZkFamilyRoot(HWND hWnd);
static VOID ZkFamilyWatch(HWND root);

static BOOL ZkWildMatch(const WCHAR* pat, const WCHAR* str)
{
    // * y ? sin distinguir mayusculas (con retroceso para *)
    const WCHAR* star = nullptr; const WCHAR* back = nullptr;
    while (*str) {
        if (*pat == L'*') { star = pat++; back = str; continue; }
        if (*pat == L'?' || towlower(*pat) == towlower(*str)) { pat++; str++; continue; }
        if (star) { pat = star + 1; str = ++back; continue; }
        return FALSE;
    }
    while (*pat == L'*') pat++;
    return *pat == 0;
}

static BOOL ZkProcessInList(LPCWSTR list)
{
    if (!list || !*list)
        return FALSE;
    WCHAR path[MAX_PATH] = {0};
    GetModuleFileNameW(nullptr, path, MAX_PATH);
    const WCHAR* name = wcsrchr(path, L'\\');
    name = name ? name + 1 : path;
    std::wstring all(list), item;
    size_t start = 0;
    while (start <= all.size()) {
        size_t end = all.find(L';', start);
        if (end == std::wstring::npos) end = all.size();
        item = all.substr(start, end - start);
        while (!item.empty() && iswspace(item.front())) item.erase(item.begin());
        while (!item.empty() && iswspace(item.back())) item.pop_back();
        if (!item.empty() && ZkWildMatch(item.c_str(), item.find(L'\\') != std::wstring::npos ? path : name))
            return TRUE;
        start = end + 1;
    }
    return FALSE;
}

static BOOL ZkIsNsisInstaller()
{
    // Los instaladores NSIS tienen una seccion PE ".ndata" (su nombre de .exe es libre)
    BYTE* base = (BYTE*)GetModuleHandleW(nullptr);
    if (!base) return FALSE;
    auto dos = (PIMAGE_DOS_HEADER)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return FALSE;
    auto nt = (PIMAGE_NT_HEADERS)(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return FALSE;
    PIMAGE_SECTION_HEADER sec = IMAGE_FIRST_SECTION(nt);
    for (WORD i = 0; i < nt->FileHeader.NumberOfSections; i++)
        if (memcmp(sec[i].Name, ".ndata", 6) == 0)
            return TRUE;
    return FALSE;
}

static VOID ZkLoadProcessLevels()
{
    auto untouched = WindhawkUtils::StringSetting(Wh_GetStringSetting(L"ZkUntouchedApps"));
    auto frame = WindhawkUtils::StringSetting(Wh_GetStringSetting(L"ZkFrameOnlyApps"));
    auto fix = WindhawkUtils::StringSetting(Wh_GetStringSetting(L"ZkTextFixApps"));
    auto glass = WindhawkUtils::StringSetting(Wh_GetStringSetting(L"ZkGlassApps"));
    // zk19 (BUG-006/007): el cristal interior es una LISTA BLANCA (ZkGlassApps: lista blanca + navegadores). Orden:
    // N4 (ZkUntouchedApps) > N3 (ZkTextFixApps) > lista blanca > N2 solo marco (ZkFrameOnlyApps, NSIS y TODO lo demas).
    // Sin lista (ajustes de una version anterior): Explorador y Configuracion, para no dejar el Explorador sin cristal.
    LPCWSTR glassList = (glass.get() && *glass.get()) ? glass.get() : L"explorer.exe;SystemSettings.exe;ApplicationFrameHost.exe";
    g_zkUntouched = ZkProcessInList(untouched.get()) ? 1 : 0;
    g_zkTextFix = (!g_zkUntouched && ZkProcessInList(fix.get())) ? 1 : 0;
    g_zkFrameOnly = (!g_zkUntouched && !g_zkTextFix && (!ZkProcessInList(glassList) || ZkProcessInList(frame.get()) || ZkIsNsisInstaller())) ? 1 : 0;
}
static BOOL ZkIsUntouchedApp() { if (g_zkUntouched < 0) ZkLoadProcessLevels(); return g_zkUntouched == 1; }
static BOOL ZkIsPaintApp() { if (g_zkTextFix < 0) ZkLoadProcessLevels(); return g_zkTextFix == 1; }
static BOOL ZkIsCaptionApp() { if (g_zkFrameOnly < 0) ZkLoadProcessLevels(); return g_zkFrameOnly == 1; }

static BOOL ZkCaptionOnlyEffects(HWND hWnd)
{
    if (ZkIsUntouchedApp())
        return TRUE;
    if (!ZkIsCaptionApp())
        return FALSE;
    if (isWindowFlyout(hWnd) || g_settings.BgType == g_settings.Default)
        return TRUE;
    if (ZkFamilyRoot(hWnd)) {
        if (ZkIsGlassFamily(hWnd))
            return FALSE;   // zk20: #32770/TkTopLevel con fondo oscuro -> cristal interior con tinte
        ZkFamilyWatch(GetAncestor(hWnd, GA_ROOT));   // clara o sin decidir: solo marco, y se vigila su fondo pintado
    }
    if (g_IsSysThemeDarkMode)
        DwmSetWindowAttribute(hWnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &ENABLE, sizeof(UINT));
    UINT backdrop = MAINWINDOW;
    if (g_settings.BgType == g_settings.AccentBlurBehind || g_settings.BgType == g_settings.AcrylicSystemBackdrop)
        backdrop = TRANSIENTWINDOW;   // "Cristal" (desenfoque) -> acrilico del sistema, solo en el marco
    else if (g_settings.BgType == g_settings.MicaAlt)
        backdrop = TABBEDWINDOW;
    auto setAttr = DwmSetWindowAttribute_orig ? DwmSetWindowAttribute_orig : &DwmSetWindowAttribute;
    setAttr(hWnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(UINT));
    return TRUE;
}

static BOOL ZkIsTextControl(HWND hWnd)
{
    WCHAR cls[64] = {0};
    if (!GetClassNameW(hWnd, cls, 64))
        return FALSE;
    if (_wcsnicmp(cls, L"RichEdit", 8) == 0 || wcscmp(cls, L"#32770") == 0)   // #32770: fondo de los dialogos
        return TRUE;
    if (_wcsicmp(cls, L"Static") == 0) {
        LONG type = GetWindowLongW(hWnd, GWL_STYLE) & SS_TYPEMASK;   // solo texto (no iconos ni imagenes)
        return type == SS_LEFT || type == SS_CENTER || type == SS_RIGHT || type == SS_LEFTNOWORDWRAP || type == SS_SIMPLE;
    }
    // Botones: enlaces dibujados por la app (BS_OWNERDRAW: "Soporte tecnico", "Avisos legales"...), botones de opcion y
    // casillas ("Actualizar este equipo ahora"), marcos de grupo y botones normales (Atras/Siguiente). Su texto se pinta
    // por dentro de comctl32 con alfa 0 sobre el cristal (emborronado/apagado): se recompone igual que el de los Static.
    if (_wcsicmp(cls, L"Button") == 0) {
        LONG bt = GetWindowLongW(hWnd, GWL_STYLE) & BS_TYPEMASK;
        return bt == BS_OWNERDRAW || bt == BS_PUSHBUTTON || bt == BS_DEFPUSHBUTTON || bt == BS_CHECKBOX || bt == BS_AUTOCHECKBOX ||
               bt == BS_RADIOBUTTON || bt == BS_AUTORADIOBUTTON || bt == BS_3STATE || bt == BS_AUTO3STATE || bt == BS_GROUPBOX;
    }
    // Inno Setup (VCL): textos y visor de licencia
    if (_wcsicmp(cls, L"TNewStaticText") == 0 || _wcsnicmp(cls, L"TRichEditViewer", 15) == 0)
        return TRUE;
    return FALSE;
}

static BOOL ZkHasDarkBackdrop(HWND hWnd)
{
    BOOL dark = FALSE;
    HWND root = GetAncestor(hWnd, GA_ROOT);
    if (root && SUCCEEDED(DwmGetWindowAttribute(root, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark))))
        return dark;
    return g_IsSysThemeDarkMode;
}

static VOID ZkComposeTextBuffer(HPAINTBUFFER hpb, BOOL darkBackdrop)
{
    RGBQUAD* px = nullptr;
    INT stride = 0;
    RECT rc{};
    if (FAILED(GetBufferedPaintBits(hpb, &px, &stride)) || FAILED(GetBufferedPaintTargetRect(hpb, &rc)) || !px)
        return;
    const INT w = rc.right - rc.left, h = rc.bottom - rc.top;
    if (w <= 0 || h <= 0)
        return;
    auto packed = [](const RGBQUAD& q) -> DWORD { return (DWORD)q.rgbRed << 16 | (DWORD)q.rgbGreen << 8 | q.rgbBlue; };
    // Fondo = color mas repetido (muestreo); texto = lo que se aleja de el
    DWORD cand[32]; INT cnt[32]; INT nc = 0;
    const INT step = (w * h > 20000) ? 7 : 1;
    for (INT i = 0; i < w * h; i += step) {
        DWORD c = packed(px[(i / w) * stride + (i % w)]);
        INT k = 0;
        while (k < nc && cand[k] != c) k++;
        if (k < nc) cnt[k]++;
        else if (nc < 32) { cand[nc] = c; cnt[nc] = 1; nc++; }
    }
    if (!nc)
        return;
    INT best = 0;
    for (INT k = 1; k < nc; k++) if (cnt[k] > cnt[best]) best = k;
    const INT bgR = (cand[best] >> 16) & 0xFF, bgG = (cand[best] >> 8) & 0xFF, bgB = cand[best] & 0xFF;
    auto dist = [&](const RGBQUAD& q) -> INT {
        INT dr = abs(q.rgbRed - bgR), dg = abs(q.rgbGreen - bgG), db = abs(q.rgbBlue - bgB);
        return dr > dg ? (dr > db ? dr : db) : (dg > db ? dg : db);
    };
    INT maxd = 0;
    RGBQUAD ink{};
    for (INT y = 0; y < h; y++) for (INT x = 0; x < w; x++) {
        INT d = dist(px[y * stride + x]);
        if (d > maxd) { maxd = d; ink = px[y * stride + x]; }
    }
    // Color del texto = su tinta original (conserva enlaces azules, acentos...), ajustada al cristal REAL de la ventana:
    // cristal oscuro -> tinta oscura se aclara 7/8; cristal claro -> tinta clara se oscurece 7/8. Se mira la ventana
    // (DWMWA_USE_IMMERSIVE_DARK_MODE), no el tema global: al cambiar de tema con la ventana abierta su cristal no cambia.
    INT tr = ink.rgbRed, tg = ink.rgbGreen, tb = ink.rgbBlue;
    const INT inkLuma = (tr * 299 + tg * 587 + tb * 114) / 1000;
    if (darkBackdrop && inkLuma < 110) {
        tr += ((255 - tr) * 7) / 8; tg += ((255 - tg) * 7) / 8; tb += ((255 - tb) * 7) / 8;
    } else if (!darkBackdrop && inkLuma > 150) {
        tr /= 8; tg /= 8; tb /= 8;
    }
    for (INT y = 0; y < h; y++) {
        RGBQUAD* row = px + y * stride;
        for (INT x = 0; x < w; x++) {
            INT a = (maxd < 32) ? 0 : (dist(row[x]) * 255) / maxd;
            BYTE alpha = g_textAlphaGammaLUT[a > 255 ? 255 : a];
            row[x].rgbRed = (BYTE)((tr * alpha) / 255);   // premultiplicado
            row[x].rgbGreen = (BYTE)((tg * alpha) / 255);
            row[x].rgbBlue = (BYTE)((tb * alpha) / 255);
            row[x].rgbReserved = alpha;
        }
    }
}

// Los dialogos (#32770) pintan su fondo blanco en su propio WM_PAINT y su DC no recorta a los hijos: al copiar el bufer
// recompuesto se excluye la zona de los controles hijos visibles, que se pintan por su cuenta (si no, se borrarian).
static VOID ZkExcludeChildren(HWND hWnd, HDC hdc)
{
    for (HWND child = GetWindow(hWnd, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT)) {
        if (!IsWindowVisible(child))
            continue;
        RECT rc;
        GetWindowRect(child, &rc);
        MapWindowPoints(HWND_DESKTOP, hWnd, (LPPOINT)&rc, 2);
        ExcludeClipRect(hdc, rc.left, rc.top, rc.right, rc.bottom);
    }
}

HDC WINAPI ZkHookedBeginPaint(HWND hWnd, LPPAINTSTRUCT ps)
{
    HDC hdc = ZkBeginPaint_orig(hWnd, ps);
    if (!hdc || !ps || g_zkPaintDepth >= 8 || IsRectEmpty(&ps->rcPaint) || !ZkIsTextControl(hWnd))
        return hdc;
    BP_PAINTPARAMS params = { sizeof(BP_PAINTPARAMS) };
    params.dwFlags = BPPF_ERASE;
    HDC memDC = nullptr;
    HPAINTBUFFER hpb = BeginBufferedPaint(hdc, &ps->rcPaint, BPBF_TOPDOWNDIB, &params, &memDC);
    if (!hpb || !memDC)
        return hdc;
    g_zkPaint[g_zkPaintDepth++] = { hWnd, hdc, hpb };
    ps->hdc = memDC;
    return memDC;
}

BOOL WINAPI ZkHookedEndPaint(HWND hWnd, const PAINTSTRUCT* ps)
{
    if (g_zkPaintDepth > 0 && g_zkPaint[g_zkPaintDepth - 1].hwnd == hWnd) {
        ZkPaintRedirect r = g_zkPaint[--g_zkPaintDepth];
        ZkComposeTextBuffer(r.hpb, ZkHasDarkBackdrop(hWnd));
        INT saved = SaveDC(r.realDC);
        ZkExcludeChildren(hWnd, r.realDC);
        EndBufferedPaint(r.hpb, TRUE);   // sin mezcla: copia color y alfa tal cual
        RestoreDC(r.realDC, saved);
        PAINTSTRUCT real = *ps;
        real.hdc = r.realDC;
        return ZkEndPaint_orig(hWnd, &real);
    }
    return ZkEndPaint_orig(hWnd, ps);
}

// El fondo blanco de los dialogos lo borra user32 por dentro (WM_ERASEBKGND de DefDlgProc), sin pasar por BeginPaint:
// se subclasifica cada #32770 de estos procesos para borrar en negro con alfa 0 (= cristal). Windhawk retira las
// subclases al descargar el mod (RemoveAllWindowSubclasses en Wh_ModUninit).
static BOOL g_zkPaintActive = FALSE;

static LRESULT CALLBACK ZkDialogSubclass(HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam, DWORD_PTR)
{
    if (msg == WM_ERASEBKGND && wParam) {
        RECT rc;
        GetClientRect(hWnd, &rc);
        FillRect((HDC)wParam, &rc, (HBRUSH)GetStockObject(BLACK_BRUSH));
        return 1;
    }
    return DefSubclassProc(hWnd, msg, wParam, lParam);
}

static VOID ZkSubclassDialog(HWND hWnd)
{
    WCHAR cls[16] = {0};
    if (!g_zkPaintActive || !hWnd || !GetClassNameW(hWnd, cls, 16) || wcscmp(cls, L"#32770") != 0)
        return;
    WindhawkUtils::SetWindowSubclassFromAnyThread(hWnd, ZkDialogSubclass, 0);
}

static BOOL CALLBACK ZkSubclassChild(HWND hWnd, LPARAM) { ZkSubclassDialog(hWnd); return TRUE; }
static BOOL CALLBACK ZkSubclassTop(HWND hWnd, LPARAM)
{
    DWORD pid = 0;
    if (!GetWindowThreadProcessId(hWnd, &pid) || pid != GetCurrentProcessId())
        return TRUE;
    ZkSubclassDialog(hWnd);
    EnumChildWindows(hWnd, ZkSubclassChild, 0);
    RedrawWindow(hWnd, nullptr, nullptr, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_FRAME);
    return TRUE;
}

static VOID ZkSubclassExistingDialogs()
{
    if (g_zkPaintActive)
        EnumWindows(ZkSubclassTop, 0);
}

static VOID ZkPaintRedirectHooks()
{
    if (!g_settings.FillBg || g_settings.BgType == g_settings.Default || !ZkIsPaintApp())
        return;
    WindhawkUtils::SetFunctionHook(BeginPaint, ZkHookedBeginPaint, &ZkBeginPaint_orig);
    WindhawkUtils::SetFunctionHook(EndPaint, ZkHookedEndPaint, &ZkEndPaint_orig);
    g_zkPaintActive = TRUE;
}

VOID ApplyHooks()
{
    if (ZkIsUntouchedApp()) {
        g_settings.FillBg = FALSE;
        g_settings.AccentColorize = FALSE;
        g_settings.BgType = g_settings.Default;
        g_settings.FlyoutsEffects = FALSE;
        return;
    }
    ZkPaintRedirectHooks();
'@
# zk16 (C-5 / BUG-001): cristal legible por FAMILIA de ventana, nunca por ejecutable. Los dialogos clasicos (#32770) y
# las ventanas Tk (TkTopLevel) pintan texto GDI sobre el cristal. El acrilico y la Mica del SISTEMA no admiten tinte:
# medido el 09/12/2026 con un fondo blanco detras, su texto quedaba en ~3,1:1 (y el dialogo de seguridad dentro de
# Opera, sin el renderizado del tema, perdia el texto). Estas familias usan el desenfoque con el tinte de la regla
# (minimo C0 para estas familias): sigue siendo cristal y se lee con cualquier fondo. Intento 1 (B0, 09/12): quedaban
# el desplegable Tk en 1,24:1 y el texto gris del dialogo dentro de Opera en 4,3:1 sobre blanco.
$script:ZKTintedGlassFamily = @'
// ZK-PATCH tinted-glass (ZK-Custom, zk16): familias con texto GDI sobre el cristal (#32770, TkTopLevel). Con un fondo
// del sistema (acrilico/Mica, sin tinte) usan el desenfoque con el tinte de la regla, con opacidad minima C0: legible
// con fondos claros detras y todavia translucido sobre fondos oscuros.
// zk20 (BUG-005/006/007): familias #32770 y TkTopLevel en procesos de SOLO MARCO (fuera de ZkGlassApps). Sin el
// renderizado del mod pintan su interior nativo: si es claro, el cristal se satura a blanco y el texto oscuro deja ver el
// fondo (texto gris sobre fondos claros: 'Aplicacion' 4,3:1 en el dialogo de Opera). Por eso solo llevan cristal si su
// fondo PINTADO es oscuro (UVR, dialogos en modo oscuro). El estado vive en la ventana RAIZ y los hijos lo consultan:
//   sin propiedad = sin decidir, 1 = clara (opaca, solo marco), 2 = oscura (cristal con tinte),
//   3 = degradada (opaca definitiva: aparecio la vista del Explorador despues de promover; zk22).
// Tk crea la ventana clara y pinta el lienzo oscuro despues: durante ~6 s tras crearse se muestrea el fondo cada 250 ms
// y se PROMUEVE de opaca a cristal. En los procesos de la lista blanca (renderizado del mod: fondo oscuro garantizado)
// las familias llevan cristal como hasta ahora.
// zk22 (V2-007): la promocion exige 2 muestras oscuras SEGUIDAS (~500 ms; una clara reinicia la cuenta). Tras promover se
// sigue vigilando hasta agotar los ~6 s: si aparece despues la vista del Explorador (dialogo de archivo que pinta oscuro
// antes de montarla), la familia se DEGRADA una sola vez a 3 = opaca definitiva y ya no vuelve a cristal (sin bucles).
static ATOM g_zkFamilyAtom = 0, g_zkFamilyTickAtom = 0, g_zkFamilyDarkAtom = 0;
static const UINT_PTR ZK_FAMILY_TIMER = 0x5A4B2001;
static const INT ZK_FAMILY_TICKS = 24;
static const INT ZK_FAMILY_DARK_TICKS = 2;
static BOOL ZkFamilyAtoms()
{
    if (!g_zkFamilyAtom) g_zkFamilyAtom = GlobalAddAtomW(L"ZK.FamilyGlass");
    if (!g_zkFamilyTickAtom) g_zkFamilyTickAtom = GlobalAddAtomW(L"ZK.FamilyTicks");
    if (!g_zkFamilyDarkAtom) g_zkFamilyDarkAtom = GlobalAddAtomW(L"ZK.FamilyDark");
    return g_zkFamilyAtom && g_zkFamilyTickAtom && g_zkFamilyDarkAtom;
}
static BOOL ZkIsFamilyClass(HWND w)
{
    WCHAR cls[16] = {0};
    return w && GetClassNameW(w, cls, 16) && (wcscmp(cls, L"#32770") == 0 || wcscmp(cls, L"TkTopLevel") == 0);
}
// La familia se decide por la RAIZ: los controles hijos (Static, Button, Edit) heredan el trato de su dialogo
static HWND ZkFamilyRoot(HWND hWnd)
{
    HWND root = hWnd ? GetAncestor(hWnd, GA_ROOT) : nullptr;
    return ZkIsFamilyClass(root) ? root : nullptr;
}
static INT ZkFamilyState(HWND root)
{
    return (root && ZkFamilyAtoms()) ? (INT)(INT_PTR)GetPropW(root, MAKEINTATOM(g_zkFamilyAtom)) : 0;
}
// Cristal de familia EFECTIVO para una ventana o cualquiera de sus hijos
static BOOL ZkIsGlassFamily(HWND hWnd)
{
    HWND root = ZkFamilyRoot(hWnd);
    if (!root)
        return FALSE;
    return !ZkIsCaptionApp() || ZkFamilyState(root) == 2;
}
// Fondo pintado: 25 puntos del area cliente leidos de la ventana mas profunda en cada punto (los hijos pintan en la
// misma superficie). Oscuro si al menos el 60 % de las muestras validas tiene luminancia < 96.
static BOOL ZkFamilyPaintedDark(HWND root)
{
    RECT rc;
    if (!GetClientRect(root, &rc) || rc.right < 40 || rc.bottom < 40)
        return FALSE;
    INT n = 0, dark = 0;
    for (INT gy = 1; gy <= 5; gy++)
        for (INT gx = 1; gx <= 5; gx++) {
            POINT pt = { rc.right * gx / 6, rc.bottom * gy / 6 };
            HWND w = root;
            for (INT depth = 0; depth < 16; depth++) {
                HWND c = ChildWindowFromPointEx(w, pt, CWP_SKIPINVISIBLE | CWP_SKIPTRANSPARENT);
                if (!c || c == w)
                    break;
                MapWindowPoints(w, c, &pt, 1);
                w = c;
            }
            HDC dc = GetDC(w);
            if (!dc)
                continue;
            COLORREF px = GetPixel(dc, pt.x, pt.y);
            ReleaseDC(w, dc);
            if (px == CLR_INVALID)
                continue;
            n++;
            if ((GetRValue(px) * 299 + GetGValue(px) * 587 + GetBValue(px) * 114) / 1000 < 96)
                dark++;
        }
    return n >= 8 && dark * 10 >= n * 6;
}
// BUG-008: los dialogos de archivo (IFileDialog: #32770 con la vista del Explorador incrustada) pintan en modo oscuro y
// se promovian a cristal: su listado DirectUI quedaba translucido. Esa familia queda siempre opaca (solo marco).
static BOOL CALLBACK ZkFindShellView(HWND hWnd, LPARAM lParam)
{
    WCHAR cls[32] = {0};
    if (GetClassNameW(hWnd, cls, 32) && (wcscmp(cls, L"DUIViewWndClassName") == 0 || wcscmp(cls, L"SHELLDLL_DefView") == 0)) {
        *(BOOL*)lParam = TRUE;
        return FALSE;
    }
    return TRUE;
}
static BOOL ZkHasShellView(HWND root)
{
    BOOL found = FALSE;
    EnumChildWindows(root, ZkFindShellView, (LPARAM)&found);
    return found;
}
static VOID ZkPromoteFamily(HWND root)
{
    SetPropW(root, MAKEINTATOM(g_zkFamilyAtom), (HANDLE)2);
    UINT none = 1;   // DWMSBT_NONE: el fondo del sistema del modo solo marco deja paso al cristal con tinte
    auto setAttr = DwmSetWindowAttribute_orig ? DwmSetWindowAttribute_orig : &DwmSetWindowAttribute;
    setAttr(root, DWMWA_SYSTEMBACKDROP_TYPE, &none, sizeof(UINT));
    HandleEffects(root);
    RedrawWindow(root, nullptr, nullptr, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_FRAME);
}
// zk22 (V2-007): deshace TODO lo que la promocion aplico (ZkPromoteFamily + bloque tinted-glass de HandleEffects):
// acento acrilico -> desactivado, desenfoque DWM -> apagado, margenes {-1} -> {0} (el marco sin invadir el cliente),
// marca ZK.GlassClient de los ganchos de imagen y fondo del sistema DWMSBT_NONE. Con el estado 3, HandleEffects vuelve
// al camino de solo marco (fondo del sistema solo en barra de titulo y bordes; el modo oscuro se conserva).
static BOOL ZkIsDialogClass(HWND w)
{
    WCHAR cls[16] = {0};
    return w && GetClassNameW(w, cls, 16) && wcscmp(cls, L"#32770") == 0;
}
static VOID ZkDemoteFamily(HWND root)
{
    // Solo dialogos #32770 (abrir/guardar con la vista del Explorador; BUG-008): nunca TkTopLevel ni otras clases
    if (!root || !IsWindow(root) || !ZkIsDialogClass(root))
        return;
    SetPropW(root, MAKEINTATOM(g_zkFamilyAtom), (HANDLE)3);
    ACCENT_POLICY accent = {};
    accent.AccentState = ACCENT_STATE_DISABLED;
    WINCOMPATTRDATA data = {};
    data.Attrib = WCA_ACCENT_POLICY;
    data.pvData = &accent;
    data.cbData = sizeof(accent);
    if (SetWindowCompositionAttribute)
        SetWindowCompositionAttribute(root, &data);
    DWM_BLURBEHIND bb = {};
    bb.dwFlags = DWM_BB_ENABLE;
    bb.fEnable = FALSE;
    DwmEnableBlurBehindWindow(root, &bb);
    MARGINS none = {0, 0, 0, 0};
    DwmExtendFrameIntoClientArea(root, &none);   // con el estado 3 el gancho pasa los margenes tal cual
    RemovePropW(root, L"ZK.GlassClient");          // ganchos de imagen (zk18): esta ventana ya no tiene cristal interior
    HandleEffects(root);                           // solo marco: fondo del sistema en el marco en lugar de DWMSBT_NONE
    RedrawWindow(root, nullptr, nullptr, RDW_INVALIDATE | RDW_ERASE | RDW_FRAME | RDW_ALLCHILDREN);
}
static VOID ZkFamilyStopWatch(HWND hWnd)
{
    KillTimer(hWnd, ZK_FAMILY_TIMER);
    RemovePropW(hWnd, MAKEINTATOM(g_zkFamilyDarkAtom));
}
static LRESULT CALLBACK ZkFamilySubclass(HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam, DWORD_PTR)
{
    if (msg == WM_NCDESTROY) {
        KillTimer(hWnd, ZK_FAMILY_TIMER);
        RemovePropW(hWnd, MAKEINTATOM(g_zkFamilyTickAtom));
        RemovePropW(hWnd, MAKEINTATOM(g_zkFamilyDarkAtom));
        RemovePropW(hWnd, MAKEINTATOM(g_zkFamilyAtom));
    } else if (ZkFamilyState(hWnd) == 0) {
        // Primer mensaje en el hilo de la ventana: queda clara (opaca) y empieza la vigilancia
        SetPropW(hWnd, MAKEINTATOM(g_zkFamilyAtom), (HANDLE)1);
        SetTimer(hWnd, ZK_FAMILY_TIMER, 250, nullptr);
    } else if (msg == WM_TIMER && wParam == ZK_FAMILY_TIMER) {
        if (!IsWindow(hWnd))
            return 0;
        INT t = (INT)(INT_PTR)GetPropW(hWnd, MAKEINTATOM(g_zkFamilyTickAtom)) + 1;
        SetPropW(hWnd, MAKEINTATOM(g_zkFamilyTickAtom), (HANDLE)(INT_PTR)t);
        BOOL shellView = ZkHasShellView(hWnd);
        INT state = ZkFamilyState(hWnd);
        if (state == 1 && !shellView) {
            // Promocion con doble confirmacion: 2 muestras oscuras seguidas; una clara reinicia la cuenta
            INT d = ZkFamilyPaintedDark(hWnd) ? (INT)(INT_PTR)GetPropW(hWnd, MAKEINTATOM(g_zkFamilyDarkAtom)) + 1 : 0;
            SetPropW(hWnd, MAKEINTATOM(g_zkFamilyDarkAtom), (HANDLE)(INT_PTR)d);
            if (d >= ZK_FAMILY_DARK_TICKS)
                ZkPromoteFamily(hWnd);
        } else if (state == 2 && shellView && ZkIsDialogClass(hWnd)) {
            ZkDemoteFamily(hWnd);   // degradacion unica: estado 3 definitivo
        }
        state = ZkFamilyState(hWnd);
        if (state == 3 || (state == 1 && shellView) || t >= ZK_FAMILY_TICKS)
            ZkFamilyStopWatch(hWnd);
        return 0;
    }
    return DefSubclassProc(hWnd, msg, wParam, lParam);
}
static VOID ZkFamilyWatch(HWND root)
{
    if (!root || !ZkIsFamilyClass(root) || !ZkFamilyAtoms() || ZkFamilyState(root) != 0)
        return;   // ya vigilada o decidida
    WindhawkUtils::SetWindowSubclassFromAnyThread(root, ZkFamilySubclass, 0);
    PostMessageW(root, WM_NULL, 0, 0);   // asegura un primer mensaje en su hilo
}
static BOOL ZkTintedGlassFamily(HWND hWnd)
{
    if (!hWnd || g_settings.BgType == g_settings.Default || isWindowFlyout(hWnd))
        return FALSE;
    if (g_settings.BgType == g_settings.AccentBlurBehind && !ZkIsCaptionApp())
        return FALSE;
    return ZkIsGlassFamily(hWnd);
}
static VOID ZkEnableTintedBlur(HWND hWnd)
{
    DWM_BLURBEHIND bb = {};
    bb.dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION | DWM_BB_TRANSITIONONMAXIMIZED;
    bb.fEnable = TRUE;
    bb.hRgnBlur = CreateRectRgn(0, 0, -1, -1);
    bb.fTransitionOnMaximized = TRUE;
    DwmEnableBlurBehindWindow(hWnd, &bb);
    DeleteObject(bb.hRgnBlur);
    const DWORD minAlpha = 0xC0;
    DWORD clr = (DWORD)g_settings.AccentBlurBehindClr;
    if (((clr >> 24) & 0xFF) < minAlpha)
        clr = (clr & 0x00FFFFFF) | (minAlpha << 24);
    ACCENT_POLICY accent = {};
    accent.AccentState = ACCENT_STATE_ENABLE_ACRYLICBLURBEHIND;
    accent.GradientColor = (INT)clr;
    WINCOMPATTRDATA data = {};
    data.Attrib = WCA_ACCENT_POLICY;
    data.pvData = &accent;
    data.cbData = sizeof(accent);
    if (SetWindowCompositionAttribute)
        SetWindowCompositionAttribute(hWnd, &data);
}
'@
$script:ZKTintedGlassHandle = @'
    if (ZkTintedGlassFamily(hWnd)) {   // ZK-PATCH tinted-glass
        if (g_IsSysThemeDarkMode)
            DwmSetWindowAttribute(hWnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &ENABLE, sizeof(UINT));
        ZkEnableTintedBlur(hWnd);
        MARGINS margins = {-1, -1, -1, -1};
        DwmExtendFrameIntoClientArea(hWnd, &margins);
        return;
    }
'@
$script:ZKDpiHookBlock = @'
// ZK-PATCH dpi: la escala de la ventana destino cuando se pinta en un bufer (comctl32/uxtheme pintan en memoria)
static decltype(&BeginBufferedPaint) ZkBeginBufferedPaint_orig = nullptr;
HPAINTBUFFER WINAPI ZkHookedBeginBufferedPaint(HDC hdcTarget, const RECT* prcTarget, BP_BUFFERFORMAT dwFormat, BP_PAINTPARAMS* pPaintParams, HDC* phdc)
{
    HWND w = hdcTarget ? WindowFromDC(hdcTarget) : nullptr;
    if (w) { UINT d = GetDpiForWindow(w); if (d) g_zkBufferedDpi = ZkSnapDpi(d); }
    return ZkBeginBufferedPaint_orig(hdcTarget, prcTarget, dwFormat, pPaintParams, phdc);
}
static VOID ZkDpiHooks()
{
    if (g_settings.FillBg)
        WindhawkUtils::SetFunctionHook(BeginBufferedPaint, ZkHookedBeginBufferedPaint, &ZkBeginBufferedPaint_orig);
}
'@
# zk18 (BUG-004): imagenes GDI sobre el cristal (selector de color de Photoshop). Lo que una app copia como imagen
# (BitBlt/StretchBlt/StretchDIBits/SetDIBitsToDevice) llega a DWM con alfa 0; con el cristal en toda la zona de cliente
# DWM lo trata como premultiplicado y lo SUMA al cristal: el campo de color se lavaba y se veia lo de detras. Medido el
# 10/12/2026 con el fixture gdi-image: rojo (220,40,40) se veia (248,68,68) sobre negro y (255,129,129) sobre blanco.
# Correccion por familia de dibujo (no por ejecutable), solo en ventanas a las que el mod extiende el cristal a todo el
# cliente: la copia pasa por una DIB de trabajo por hilo (reutilizada, sin reservas por llamada) y se vuelve opaca ENTERA
# si es una imagen (fuente DIB, o >= 25 % de pixeles con color), negro incluido: en un selector de color el negro es
# contenido. Si es interfaz gris copiada desde un bitmap compatible (Tk), solo sus pixeles con color: un primer intento
# con umbral de gris volvia opacos los fondos de los controles Tk. Opcional (todo o nada).
$script:ZKGdiImageBlock = @'
// ZK-PATCH gdi-image (ZK-Custom, zk18, BUG-004): imagenes copiadas con GDI sobre una ventana con cristal interior.
// Sin esto llegan con alfa 0 y DWM las suma al cristal (colores lavados, se ve lo que hay detras de la ventana).
static decltype(&BitBlt) ZkBitBlt_orig = nullptr;
static decltype(&StretchBlt) ZkStretchBlt_orig = nullptr;
static decltype(&StretchDIBits) ZkStretchDIBits_orig = nullptr;
static decltype(&SetDIBitsToDevice) ZkSetDIBitsToDevice_orig = nullptr;
static decltype(&EndBufferedPaint) ZkEndBufferedPaint_orig = nullptr;
static thread_local INT g_zkImgDepth = 0;   // > 0: dentro de un volcado de bufer del sistema: no se toca

// Ventanas a las que el mod extiende el cristal a TODO el cliente (margenes negativos): marca con un atomo fijo
// (sin atomos nuevos por ventana). Solo esas ventanas pasan por la correccion.
static ATOM g_zkGlassAtom = 0;
static VOID ZkMarkGlassClient(HWND hWnd, const MARGINS* m)
{
    if (!hWnd || !g_zkGlassAtom)
        return;   // sin los ganchos de imagen en este proceso
    // El gancho original fuerza {-1,-1,-1,-1} en las ventanas elegibles (salvo Windows Terminal)
    BOOL sheet = (IsWindowEligible(hWnd) && !IsWindowClass(hWnd, L"CASCADIA_HOSTING_WINDOW_CLASS")) ||
                 (m && (m->cxLeftWidth < 0 || m->cxRightWidth < 0 || m->cyTopHeight < 0 || m->cyBottomHeight < 0));
    if (sheet)
        SetPropW(hWnd, MAKEINTATOM(g_zkGlassAtom), (HANDLE)1);
    else
        RemovePropW(hWnd, MAKEINTATOM(g_zkGlassAtom));
}

// Bufer de trabajo: una DIB de 32 bits por hilo (FLS), reutilizada; solo crece. Se libera al terminar el hilo y al
// descargar el mod (FlsFree llama a la liberacion de cada hilo). Nada se reserva en cada llamada.
struct ZkImgBuf { HDC dc; HBITMAP bmp; HGDIOBJ old; RGBQUAD* bits; INT w, h; };
static DWORD g_zkImgFls = FLS_OUT_OF_INDEXES;
static VOID WINAPI ZkFreeImageBuffer(PVOID p)
{
    ZkImgBuf* b = (ZkImgBuf*)p;
    if (!b)
        return;
    if (b->dc) { if (b->old) SelectObject(b->dc, b->old); DeleteDC(b->dc); }
    if (b->bmp) DeleteObject(b->bmp);
    HeapFree(GetProcessHeap(), 0, b);
}
static ZkImgBuf* ZkGetImageBuffer(INT w, INT h)
{
    if (g_zkImgFls == FLS_OUT_OF_INDEXES || w > 8192 || h > 8192)
        return nullptr;
    ZkImgBuf* b = (ZkImgBuf*)FlsGetValue(g_zkImgFls);
    if (!b) {
        b = (ZkImgBuf*)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(ZkImgBuf));
        if (!b)
            return nullptr;
        b->dc = CreateCompatibleDC(nullptr);
        if (!b->dc || !FlsSetValue(g_zkImgFls, b)) { ZkFreeImageBuffer(b); return nullptr; }
    }
    if (b->bmp && b->w >= w && b->h >= h)
        return b;
    INT nw = ((w > b->w ? w : b->w) + 255) & ~255, nh = ((h > b->h ? h : b->h) + 255) & ~255;
    BITMAPINFO bi = {};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = nw;
    bi.bmiHeader.biHeight = -nh;   // de arriba abajo
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    VOID* bits = nullptr;
    HBITMAP bmp = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bmp || !bits) { if (bmp) DeleteObject(bmp); return nullptr; }
    HGDIOBJ prev = SelectObject(b->dc, bmp);
    if (b->bmp) DeleteObject(b->bmp); else b->old = prev;
    b->bmp = bmp; b->bits = (RGBQUAD*)bits; b->w = nw; b->h = nh;
    return b;
}
static VOID ZkFreeImageBuffers()
{
    if (g_zkImgFls != FLS_OUT_OF_INDEXES) { FlsFree(g_zkImgFls); g_zkImgFls = FLS_OUT_OF_INDEXES; }
    if (g_zkGlassAtom) { GlobalDeleteAtom(g_zkGlassAtom); g_zkGlassAtom = 0; }
}

// Copia directa a una ventana (no a memoria), sin transformaciones, cuya raiz tiene cristal en todo el cliente
static BOOL ZkImageTarget(HDC hdc, INT x, INT y, INT w, INT h, RECT* rc)
{
    if (g_zkImgDepth > 0 || !hdc || !g_zkGlassAtom || !g_settings.FillBg || g_settings.BgType == g_settings.Default)
        return FALSE;
    if (w < 0) { x += w; w = -w; }
    if (h < 0) { y += h; h = -h; }
    if (w == 0 || h == 0 || w > 8192 || h > 8192)
        return FALSE;
    if (GetObjectType(hdc) != OBJ_DC || GetMapMode(hdc) != MM_TEXT)
        return FALSE;
    if (GetGraphicsMode(hdc) == GM_ADVANCED) {   // Photoshop (PSViewC) pinta asi: se admite traslacion y escala, no giros
        XFORM xf;
        if (!GetWorldTransform(hdc, &xf) || xf.eM12 != 0.0f || xf.eM21 != 0.0f)
            return FALSE;
    }
    HWND hWnd = WindowFromDC(hdc);
    HWND root = hWnd ? GetAncestor(hWnd, GA_ROOT) : nullptr;
    if (!root || !GetPropW(root, MAKEINTATOM(g_zkGlassAtom)) || (GetWindowLongPtrW(root, GWL_EXSTYLE) & WS_EX_LAYERED))
        return FALSE;
    rc->left = x; rc->top = y; rc->right = x + w; rc->bottom = y + h;
    return TRUE;
}

// Fuente DIB (StretchDIBits, SetDIBitsToDevice o una seccion DIB seleccionada en el DC de origen) = IMAGEN
static BOOL ZkSourceIsDib(HDC hdcSrc)
{
    HGDIOBJ bmp = hdcSrc ? GetCurrentObject(hdcSrc, OBJ_BITMAP) : nullptr;
    DIBSECTION ds;
    return bmp && GetObjectW(bmp, sizeof(ds), &ds) == sizeof(ds);
}

static BOOL ZkIsChromatic(const RGBQUAD& q)
{
    BYTE mx = q.rgbRed > q.rgbGreen ? q.rgbRed : q.rgbGreen; if (q.rgbBlue > mx) mx = q.rgbBlue;
    BYTE mn = q.rgbRed < q.rgbGreen ? q.rgbRed : q.rgbGreen; if (q.rgbBlue < mn) mn = q.rgbBlue;
    return mx - mn > 32;
}

// Imagen (fuente DIB, o copia con >= 25 % de pixeles con color): opaca ENTERA, el negro tambien (es contenido).
// Interfaz (bitmap compatible gris, p. ej. los controles de Tk): solo sus pixeles con color; los grises y el negro
// siguen siendo cristal, como sin el parche. Lo que ya trae alfa (texto recompuesto, temas) se respeta.
static VOID ZkOpaqueImagePixels(RGBQUAD* px, INT stride, INT w, INT h, BOOL fromDib)
{
    BOOL image = fromDib;
    if (!image) {
        LONGLONG zero = 0, chroma = 0;
        for (INT y = 0; y < h; y++) {
            const RGBQUAD* row = px + y * stride;
            for (INT x = 0; x < w; x++)
                if (!row[x].rgbReserved) { zero++; if (ZkIsChromatic(row[x])) chroma++; }
        }
        if (!chroma)
            return;
        image = chroma * 4 >= zero;
    }
    for (INT y = 0; y < h; y++) {
        RGBQUAD* row = px + y * stride;
        for (INT x = 0; x < w; x++) {
            RGBQUAD& q = row[x];
            if (!q.rgbReserved && (image || ZkIsChromatic(q)))
                q.rgbReserved = 255;
        }
    }
}

template <typename F>
static INT ZkDrawImageOpaque(HDC hdc, const RECT& rc, BOOL fromDib, F draw)
{
    // Rectangulo en coordenadas de DISPOSITIVO (respeta origenes y la transformacion de GM_ADVANCED)
    POINT pt[2] = { { rc.left, rc.top }, { rc.right, rc.bottom } };
    if (!LPtoDP(hdc, pt, 2))
        return draw(hdc);
    RECT d = { pt[0].x < pt[1].x ? pt[0].x : pt[1].x, pt[0].y < pt[1].y ? pt[0].y : pt[1].y,
               pt[0].x < pt[1].x ? pt[1].x : pt[0].x, pt[0].y < pt[1].y ? pt[1].y : pt[0].y };
    const INT w = d.right - d.left, h = d.bottom - d.top;
    ZkImgBuf* b = (w > 0 && h > 0) ? ZkGetImageBuffer(w, h) : nullptr;
    if (!b)
        return draw(hdc);   // sin bufer: como el original
    for (INT y = 0; y < h; y++)
        ZeroMemory(b->bits + (SIZE_T)y * b->w, (SIZE_T)w * sizeof(RGBQUAD));
    // El DC de trabajo reproduce la transformacion y los origenes del destino, desplazado al rectangulo de dispositivo
    const BOOL adv = GetGraphicsMode(hdc) == GM_ADVANCED;
    XFORM xf = { 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f };
    if (adv)
        GetWorldTransform(hdc, &xf);
    POINT vo = {}, wo = {}, bo = {};
    GetViewportOrgEx(hdc, &vo);
    GetWindowOrgEx(hdc, &wo);
    GetBrushOrgEx(hdc, &bo);
    if (adv) { SetGraphicsMode(b->dc, GM_ADVANCED); SetWorldTransform(b->dc, &xf); }
    SetWindowOrgEx(b->dc, wo.x, wo.y, nullptr);
    SetViewportOrgEx(b->dc, vo.x - d.left, vo.y - d.top, nullptr);
    SetBrushOrgEx(b->dc, bo.x - d.left, bo.y - d.top, nullptr);
    SetStretchBltMode(b->dc, GetStretchBltMode(hdc));
    SetTextColor(b->dc, GetTextColor(hdc));
    SetBkColor(b->dc, GetBkColor(hdc));
    INT r = draw(b->dc);
    if (adv) { ModifyWorldTransform(b->dc, nullptr, MWT_IDENTITY); SetGraphicsMode(b->dc, GM_COMPATIBLE); }
    SetWindowOrgEx(b->dc, 0, 0, nullptr);
    SetViewportOrgEx(b->dc, 0, 0, nullptr);
    if (r == 0 || r == (INT)GDI_ERROR)
        return draw(hdc);   // la copia fallo en memoria: se hace como el original
    GdiFlush();
    ZkOpaqueImagePixels(b->bits, b->w, w, h, fromDib);
    // Copia final en coordenadas de dispositivo (el recorte del destino ya esta en dispositivo); estado restaurado
    INT saved = SaveDC(hdc);
    if (adv)
        ModifyWorldTransform(hdc, nullptr, MWT_IDENTITY);
    SetWindowOrgEx(hdc, 0, 0, nullptr);
    SetViewportOrgEx(hdc, 0, 0, nullptr);
    ZkBitBlt_orig(hdc, d.left, d.top, w, h, b->dc, 0, 0, SRCCOPY);   // DIB de 32 bits -> conserva el alfa
    if (saved)
        RestoreDC(hdc, saved);
    return r;
}
BOOL WINAPI ZkHookedBitBlt(HDC hdc, INT x, INT y, INT cx, INT cy, HDC hdcSrc, INT x1, INT y1, DWORD rop)
{
    RECT rc;
    if ((rop & 0x00FFFFFF) != SRCCOPY || !hdcSrc || hdcSrc == hdc || !ZkImageTarget(hdc, x, y, cx, cy, &rc))
        return ZkBitBlt_orig(hdc, x, y, cx, cy, hdcSrc, x1, y1, rop);
    return ZkDrawImageOpaque(hdc, rc, ZkSourceIsDib(hdcSrc), [&](HDC d) -> INT { return ZkBitBlt_orig(d, x, y, cx, cy, hdcSrc, x1, y1, rop); });
}

BOOL WINAPI ZkHookedStretchBlt(HDC hdc, INT x, INT y, INT cx, INT cy, HDC hdcSrc, INT x1, INT y1, INT cx1, INT cy1, DWORD rop)
{
    RECT rc;
    if ((rop & 0x00FFFFFF) != SRCCOPY || !hdcSrc || hdcSrc == hdc || !ZkImageTarget(hdc, x, y, cx, cy, &rc))
        return ZkStretchBlt_orig(hdc, x, y, cx, cy, hdcSrc, x1, y1, cx1, cy1, rop);
    return ZkDrawImageOpaque(hdc, rc, ZkSourceIsDib(hdcSrc), [&](HDC d) -> INT { return ZkStretchBlt_orig(d, x, y, cx, cy, hdcSrc, x1, y1, cx1, cy1, rop); });
}

INT WINAPI ZkHookedStretchDIBits(HDC hdc, INT xDest, INT yDest, INT DestWidth, INT DestHeight, INT xSrc, INT ySrc, INT SrcWidth,
                                 INT SrcHeight, CONST VOID* lpBits, CONST BITMAPINFO* lpbmi, UINT iUsage, DWORD rop)
{
    RECT rc;
    // DIB_PAL_COLORS depende de la paleta del DC destino: se deja como el original
    if ((rop & 0x00FFFFFF) != SRCCOPY || iUsage != DIB_RGB_COLORS || !ZkImageTarget(hdc, xDest, yDest, DestWidth, DestHeight, &rc))
        return ZkStretchDIBits_orig(hdc, xDest, yDest, DestWidth, DestHeight, xSrc, ySrc, SrcWidth, SrcHeight, lpBits, lpbmi, iUsage, rop);
    return ZkDrawImageOpaque(hdc, rc, TRUE, [&](HDC d) -> INT {
        return ZkStretchDIBits_orig(d, xDest, yDest, DestWidth, DestHeight, xSrc, ySrc, SrcWidth, SrcHeight, lpBits, lpbmi, iUsage, rop); });
}

INT WINAPI ZkHookedSetDIBitsToDevice(HDC hdc, INT xDest, INT yDest, DWORD w, DWORD h, INT xSrc, INT ySrc, UINT StartScan, UINT cLines,
                                     CONST VOID* lpvBits, CONST BITMAPINFO* lpbmi, UINT ColorUse)
{
    RECT rc;
    // Solo la imagen entera de una vez: por bandas, el resto del bufer borraria lo ya pintado
    BOOL whole = lpbmi && StartScan == 0 && cLines >= (UINT)abs(lpbmi->bmiHeader.biHeight);
    if (!whole || ColorUse != DIB_RGB_COLORS || w > 8192 || h > 8192 || !ZkImageTarget(hdc, xDest, yDest, (INT)w, (INT)h, &rc))
        return ZkSetDIBitsToDevice_orig(hdc, xDest, yDest, w, h, xSrc, ySrc, StartScan, cLines, lpvBits, lpbmi, ColorUse);
    return ZkDrawImageOpaque(hdc, rc, TRUE, [&](HDC d) -> INT {
        return ZkSetDIBitsToDevice_orig(d, xDest, yDest, w, h, xSrc, ySrc, StartScan, cLines, lpvBits, lpbmi, ColorUse); });
}

// Los volcados de bufer (uxtheme, el propio mod) usan BitBlt por dentro: esos pixeles ya traen su alfa
HRESULT WINAPI ZkHookedEndBufferedPaint(HPAINTBUFFER hBufferedPaint, BOOL fUpdateTarget)
{
    g_zkImgDepth++;
    HRESULT hr = ZkEndBufferedPaint_orig(hBufferedPaint, fUpdateTarget);
    g_zkImgDepth--;
    return hr;
}

static VOID ZkGdiImageHooks()
{
    if (g_settings.BgType == g_settings.Default || ZkIsUntouchedApp())
        return;   // sin cristal en este proceso: nada que corregir (zk19: el atomo ZK.GlassClient acota las ventanas)
    g_zkGlassAtom = GlobalAddAtomW(L"ZK.GlassClient");
    g_zkImgFls = FlsAlloc(ZkFreeImageBuffer);
    if (!g_zkGlassAtom || g_zkImgFls == FLS_OUT_OF_INDEXES)
        return;
    WindhawkUtils::SetFunctionHook(EndBufferedPaint, ZkHookedEndBufferedPaint, &ZkEndBufferedPaint_orig);
    WindhawkUtils::SetFunctionHook(BitBlt, ZkHookedBitBlt, &ZkBitBlt_orig);
    WindhawkUtils::SetFunctionHook(StretchBlt, ZkHookedStretchBlt, &ZkStretchBlt_orig);
    WindhawkUtils::SetFunctionHook(StretchDIBits, ZkHookedStretchDIBits, &ZkStretchDIBits_orig);
    WindhawkUtils::SetFunctionHook(SetDIBitsToDevice, ZkHookedSetDIBitsToDevice, &ZkSetDIBitsToDevice_orig);
}
'@
# v10 (opcional): cache de piezas del tema por escala de monitor. Si una version del mod no tiene estos anclajes, se
# aplica el resto del parche sin esta parte (el mod sigue usando la escala del monitor principal, como el original).
$script:ZKDpiDef = @'
// ZK-PATCH dpi (ZK-Custom): el original lee el DPI del monitor PRINCIPAL una vez y dibuja la cache de piezas del tema
// (flechas, casillas, scroll...) a esa escala en todos los monitores. Ahora g_Dpi es el DPI de la ventana que se pinta
// en este hilo (redondeado a pasos de 25 %) y hay una cache por escala; si no se conoce, el del principal (como antes).
static UINT ZkSnapDpi(UINT d) { if (d < 96) d = 96; UINT s = 96 + ((d - 96 + 12) / 24) * 24; return s > 264 ? 264 : s; }
UINT g_zkPrimaryDpi = ZkSnapDpi(GetDpiFromMonitor());
static thread_local UINT g_zkCurDpi = 0;
static thread_local UINT g_zkBufferedDpi = 0;
static VOID ZkSetDpiFromDC(HDC hdc)
{
    HWND w = hdc ? WindowFromDC(hdc) : nullptr;
    UINT d = w ? GetDpiForWindow(w) : 0;
    g_zkCurDpi = d ? ZkSnapDpi(d) : g_zkBufferedDpi;
}
#define g_Dpi (g_zkCurDpi ? g_zkCurDpi : g_zkPrimaryDpi)
'@
$script:ZKDpiCache = @'
// ZK-PATCH dpi: una cache por escala (100 % a 275 %, pasos de 25 %); se crea al primer uso de cada escala
static CThemeCache g_zkThemeCaches[8];
static CThemeCache& ZkThemeCacheCur() { UINT d = g_Dpi; INT i = (INT)((d < 96 ? 96 : d) - 96) / 24; if (i > 7) i = 7; return g_zkThemeCaches[i]; }
#define g_themeCache (ZkThemeCacheCur())
'@

function ConvertTo-ZKUnpatchedSafeSettings($Settings) {
    <# Ajustes de Translucent Windows para el mod ORIGINAL (sin parche no hay lista blanca, solo marco ni arreglo de
       texto). Sin el parche, el original extenderia el cristal al interior y el texto GDI quedaria con alfa 0 (invisible):
       - global con interior nativo (ThemeBackground=0, BUG-006/007): sin efecto (el resto de Windows queda nativo);
       - lista blanca (reglas con ThemeBackground=1) y navegadores: conservan su cristal;
       - nivel 2 a mano (ZkFrameOnlyApps, reglas de versiones anteriores): sin cristal, con colores;
       - nivel 3 (instaladores) y cualquier otro cristal sin renderizado: sin intervencion (texto nativo legible). #>
    $h = ConvertTo-Hashtable $Settings
    $browsers = @('opera.exe', 'chrome.exe', 'msedge.exe', 'brave.exe', 'vivaldi.exe', 'firefox.exe')
    $literal = if (Get-Command Get-ZKTextFixLiteral -ErrorAction SilentlyContinue) { @(Get-ZKTextFixLiteral) } else { @('msiexec.exe', 'setup.exe', 'setupprep.exe', 'setuphost.exe') }
    $frame = @(([string]$h['ZkFrameOnlyApps']) -split ';' | Where-Object { $_ })
    if ([int]$h['RenderingMod.ThemeBackground'] -eq 0) { $h['BackgroundEffects.type'] = 'none' }
    $targets = @{}
    foreach ($k in @($h.Keys | Where-Object { $_ -match '^RuledPrograms\[(\d+)\]\.target$' })) {
        $p = $k -replace '\.target$', ''
        $app = [string]$h[$k]
        $targets[$app] = $true
        if ($app -in $frame) { $h["$p.BackgroundEffects.type"] = 'none' }
        elseif ($app -in $literal -or ([int]$h["$p.RenderingMod.ThemeBackground"] -eq 0 -and [string]$h["$p.BackgroundEffects.type"] -ne 'none' -and $app -notin $browsers)) {
            $h["$p.RenderingMod.ThemeBackground"] = 0; $h["$p.RenderingMod.AccentColorControls"] = 0; $h["$p.BackgroundEffects.type"] = 'none'
        }
    }
    $i = @($h.Keys | Where-Object { $_ -match '^RuledPrograms\[(\d+)\]\.target$' }).Count
    foreach ($app in @($literal | Where-Object { -not $targets.ContainsKey($_) })) {
        $h["RuledPrograms[$i].target"] = $app; $h["RuledPrograms[$i].RenderingMod.ThemeBackground"] = 0
        $h["RuledPrograms[$i].RenderingMod.AccentColorControls"] = 0; $h["RuledPrograms[$i].BackgroundEffects.type"] = 'none'
        $h["RuledPrograms[$i].BackgroundEffects.AccentBlurBehind"] = [string]$h['BackgroundEffects.AccentBlurBehind']; $i++
    }
    foreach ($k in 'ZkUntouchedApps', 'ZkFrameOnlyApps', 'ZkTextFixApps', 'ZkGlassApps') { if ($h.Contains($k)) { $h.Remove($k) } }   # el original no los declara
    $h
}

function ConvertTo-ZKPatchedTranslucentSource {
    <# Devuelve el codigo del mod con el parche de contraste, el mismo texto si ya lo tenia, o $null si esta version
       del mod no tiene los puntos de anclaje (entonces no se toca nada). #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Source)
    if ($Source.Contains($script:ZKTextPatchMarker)) { return $Source }
    $nl = if ($Source.Contains("`r`n")) { "`r`n" } else { "`n" }
    $norm = { param($s) ($s -replace "`r`n", "`n") -replace "`n", $nl }
    $colorOld = & $norm $script:ZKTextPatchColorOld.TrimEnd()
    $sig = 'BOOL ExtTextOutComposition(HDC hdc, HPAINTBUFFER hpb, LPCRECT pTextRect)'
    $hooksSig = & $norm "VOID ApplyHooks()`n{"
    # Anclajes extra (v4): creacion de ventanas, fin de la carga y descarga del mod. Admiten espacios al final de linea.
    $rxCreate = '(?m)^(HWND WINAPI HookedNtUserCreateWindowEx\()'
    $rxShown  = '(?m)^([ \t]*)if\s*\(hWnd\)[ \t]*\r?\n[ \t]*NewWindowShown\(hWnd\);'
    $rxAfter  = '(?m)^VOID Wh_ModAfterInit\(\)[ \t]*\r?\n\{'
    $rxUninit = '(?m)^VOID Wh_ModUninit\(VOID\)[ \t]*\r?\n\{'
    # v7: cristal en el marco (Notepad++): extension del marco y aplicacion de efectos por ventana
    $rxExtend = '(?m)^HRESULT WINAPI HookedDwmExtendFrameIntoClientArea\(HWND hWnd, const MARGINS\* pMarInset\)[ \t]*\r?\n\{'
    $rxHandle = '(?m)^VOID HandleEffects\(HWND hWnd\)[ \t]*\r?\n\{'
    # v9: ajustes propios declarados en el esquema del mod (si no, Windhawk/Write-WindhawkModSettings los descartan)
    $rxSchema = '(?m)^- FlyoutsEffects: TRUE[ \t]*\r?$'
    if (-not $Source.Contains($colorOld) -or ([regex]::Matches($Source, [regex]::Escape($sig))).Count -ne 1 -or
        ([regex]::Matches($Source, [regex]::Escape($hooksSig))).Count -ne 1) { return $null }
    foreach ($rx in $rxCreate, $rxShown, $rxAfter, $rxUninit, $rxExtend, $rxHandle, $rxSchema) { if ([regex]::Matches($Source, $rx).Count -ne 1) { return $null } }
    $out = $Source.Replace($colorOld, (& $norm $script:ZKTextPatchColorNew.TrimEnd()))
    $out = $out.Replace($sig, (& $norm $script:ZKTextPatchHelper.TrimEnd()))
    $out = $out.Replace($hooksSig, (& $norm $script:ZKTextPatchPaint.TrimEnd()))
    # v10 (opcional, todo o nada): cache de piezas por escala de monitor
    $rxDpiDef = '(?m)^UINT g_Dpi = GetDpiFromMonitor\(\);[ \t]*\r?$'
    $rxCache  = '(?m)^CThemeCache g_themeCache;[ \t]*\r?$'
    $rxClear  = '(?m)^([ \t]*)g_themeCache\.ClearCache\(\);'
    $rxDtb    = '(?m)^HRESULT WINAPI HookedDrawThemeBackground\(\s*HTHEME hTheme,\s*HDC hdc,\s*INT iPartId,\s*INT iStateId,\s*LPCRECT pRect,\s*LPCRECT pClipRect\)[ \t]*\r?\n\{'
    $rxDtbEx  = '(?m)^HRESULT WINAPI HookedDrawThemeBackgroundEx\(\s*HTHEME hTheme,\s*HDC hdc,\s*INT iPartId,\s*INT iStateId,\s*LPCRECT pRect,\s*const DTBGOPTS\* pOptions\)[ \t]*\r?\n\{'
    $dpiOk = $true
    foreach ($rx in $rxDpiDef, $rxCache, $rxClear, $rxDtb, $rxDtbEx) { if ([regex]::Matches($out, $rx).Count -ne 1) { $dpiOk = $false } }
    if ($dpiOk) {
        $out = [regex]::Replace($out, $rxDpiDef, { param($m) (& $norm $script:ZKDpiDef.TrimEnd()) })
        $out = [regex]::Replace($out, $rxCache, { param($m) (& $norm $script:ZKDpiCache.TrimEnd()) })
        $out = [regex]::Replace($out, $rxClear, { param($m) "$($m.Groups[1].Value)for (auto& zkc : g_zkThemeCaches) zkc.ClearCache();   // ZK-PATCH dpi: todas las escalas" })
        $out = [regex]::Replace($out, $rxDtb, { param($m) "$($m.Value)$nl    ZkSetDpiFromDC(hdc);   // ZK-PATCH dpi" })
        $out = [regex]::Replace($out, $rxDtbEx, { param($m) "$($m.Value)$nl    ZkSetDpiFromDC(hdc);   // ZK-PATCH dpi" })
        $applyAnchor = & $norm "VOID ApplyHooks()`n{`n    if (ZkIsUntouchedApp()) {`n        g_settings.FillBg = FALSE;`n        g_settings.AccentColorize = FALSE;`n        g_settings.BgType = g_settings.Default;`n        g_settings.FlyoutsEffects = FALSE;`n        return;`n    }`n    ZkPaintRedirectHooks();"
        $out = $out.Replace($applyAnchor, (& $norm ($script:ZKDpiHookBlock.TrimEnd() + "`n`nVOID ApplyHooks()`n{`n    if (ZkIsUntouchedApp()) {`n        g_settings.FillBg = FALSE;`n        g_settings.AccentColorize = FALSE;`n        g_settings.BgType = g_settings.Default;`n        g_settings.FlyoutsEffects = FALSE;`n        return;`n    }`n    ZkPaintRedirectHooks();`n    ZkDpiHooks();")))
    }
    $out = [regex]::Replace($out, $rxCreate, { param($m) "static VOID ZkSubclassDialog(HWND hWnd);   // ZK-PATCH$nl$($m.Groups[1].Value)" })
    $out = [regex]::Replace($out, $rxShown, { param($m) "$($m.Groups[1].Value)if (hWnd)$nl$($m.Groups[1].Value)    ZkSubclassDialog(hWnd);   // ZK-PATCH$nl$($m.Value)" })
    $out = [regex]::Replace($out, $rxAfter, { param($m) "$($m.Value)$nl    ZkSubclassExistingDialogs();   // ZK-PATCH" })
    $out = [regex]::Replace($out, $rxUninit, { param($m) "$($m.Value)$nl    WindhawkUtils::RemoveAllWindowSubclasses();   // ZK-PATCH" })
    $out = [regex]::Replace($out, $rxExtend, { param($m)
        "static BOOL ZkIsUntouchedApp();   // ZK-PATCH$nl" + "static BOOL ZkIsCaptionApp();   // ZK-PATCH$nl" + "static BOOL ZkCaptionOnlyEffects(HWND hWnd);   // ZK-PATCH$nl" +
        (& $norm $script:ZKTintedGlassFamily.TrimEnd()) + $nl + $m.Value +
        "$nl    if (ZkIsUntouchedApp() || (ZkIsCaptionApp() && !ZkIsGlassFamily(hWnd)))   // ZK-PATCH: sin cristal interior$nl        return DwmExtendFrameIntoClientArea_orig(hWnd, pMarInset);" })
    $out = [regex]::Replace($out, $rxHandle, { param($m) "$($m.Value)$nl    if (ZkCaptionOnlyEffects(hWnd))   // ZK-PATCH$nl        return;$nl" + (& $norm $script:ZKTintedGlassHandle.TrimEnd()) })
    # zk18 (BUG-004, opcional, todo o nada): imagenes GDI opacas sobre el cristal. El bloque va justo antes de ApplyHooks
    # (ya estan definidos IsWindowEligible, IsWindowClass y los niveles por proceso), se engancha tras los ganchos propios,
    # marca en el gancho de DwmExtendFrameIntoClientArea las ventanas con cristal en todo el cliente y libera sus buferes
    # al descargar el mod.
    $applyHead = & $norm "`nVOID ApplyHooks()`n{`n"
    $paintCall = & $norm "    ZkPaintRedirectHooks();`n"
    $extRet    = & $norm "// ZK-PATCH: sin cristal interior`n        return DwmExtendFrameIntoClientArea_orig(hWnd, pMarInset);"
    $uninitAt  = & $norm "    WindhawkUtils::RemoveAllWindowSubclasses();   // ZK-PATCH"
    $rxExtDecl = '(?m)^static BOOL ZkIsUntouchedApp\(\);   // ZK-PATCH\r?$'
    if (@($applyHead, $paintCall, $extRet, $uninitAt | Where-Object { ([regex]::Matches($out, [regex]::Escape($_))).Count -ne 1 }).Count -eq 0 -and
        [regex]::Matches($out, $rxExtDecl).Count -eq 1) {
        $out = $out.Replace($applyHead, (& $norm ("`n" + $script:ZKGdiImageBlock.TrimEnd() + "`n" + $applyHead)))
        $out = $out.Replace($paintCall, (& $norm ($paintCall + "    ZkGdiImageHooks();   // ZK-PATCH gdi-image`n")))
        $out = $out.Replace($extRet, (& $norm ($extRet + "`n    ZkMarkGlassClient(hWnd, pMarInset);   // ZK-PATCH gdi-image")))
        $out = $out.Replace($uninitAt, (& $norm ($uninitAt + "`n    ZkFreeImageBuffers();   // ZK-PATCH gdi-image")))
        $out = [regex]::Replace($out, $rxExtDecl, { param($m) "static VOID ZkMarkGlassClient(HWND hWnd, const MARGINS* m);   // ZK-PATCH gdi-image$nl$($m.Value)" })
    }
    # zk16 (C-5) / zk17 (BUG-002): borde visible en botones, desplegables y cuadros de texto (BP_PUSHBUTTON, CP_READONLY/CP_BORDER, EP_EDITBORDER). El original los
    # dibuja con un borde gris al 38 % (alfa 96) que se funde con el cristal tintado: 1,11:1 sobre un fondo claro. Al 50 %
    # (alfa 128) se distingue sobre fondos claros (1,47:1) y oscuros (2,2:1) sin cambiar su relleno; al 63 % el OCR ya no leia las etiquetas sobre negro. Opcional (todo o nada).
    $edgeFix = [ordered]@{
        'pRenderTarget->CreateSolidColorBrush(MyD2D1Color(96, 112, 112, 112), &borderBrush);' = 'pRenderTarget->CreateSolidColorBrush(MyD2D1Color(128, 128, 128, 128), &borderBrush);   // ZK-PATCH control-edge'
        '        Brush->SetColor(MyD2D1Color(96, 112, 112, 112));' = '        Brush->SetColor(MyD2D1Color(128, 128, 128, 128));   // ZK-PATCH control-edge'
        '(iStateId == CBXS_HOT) ? MyD2D1Color(128, 160, 160, 160) : MyD2D1Color(96, 128, 128, 128);' = '(iStateId == CBXS_HOT) ? MyD2D1Color(160, 160, 160, 160) : MyD2D1Color(128, 128, 128, 128);   // ZK-PATCH control-edge'
        # zk17 (BUG-002): el borde del cuadro de texto (EP_EDITBORDER, p. ej. ttk.Entry con el tema nativo de Tk) seguia al 38 %: 1,24:1 sobre blanco
        '(iStateId == ETS_HOT) ? MyD2D1Color(128, 160, 160, 160) : MyD2D1Color(96, 112, 112, 112);' = '(iStateId == ETS_HOT) ? MyD2D1Color(160, 160, 160, 160) : MyD2D1Color(128, 128, 128, 128);   // ZK-PATCH control-edge'
    }
    if (@($edgeFix.Keys | Where-Object { ([regex]::Matches($out, [regex]::Escape($_))).Count -ne 1 }).Count -eq 0) {
        foreach ($k in $edgeFix.Keys) { $out = $out.Replace($k, $edgeFix[$k]) }
    }
    # Si la app pide un fondo del sistema para una ventana de estas familias, se mantiene el desenfoque con tinte (opcional)
    $tgAsk = & $norm "        if (g_settings.BgType == g_settings.AccentBlurBehind)`n            return DwmSetWindowAttribute_orig(hWnd, DWMWA_SYSTEMBACKDROP_TYPE, &AUTO, sizeof(UINT));"
    $rxSetAttr = '(?m)^HRESULT WINAPI HookedDwmSetWindowAttribute\(HWND hWnd, DWORD dwAttribute, LPCVOID pvAttribute, DWORD cbAttribute\)[ \t]*\r?$'
    if (([regex]::Matches($out, [regex]::Escape($tgAsk))).Count -eq 1 -and [regex]::Matches($out, $rxSetAttr).Count -eq 1) {
        $out = $out.Replace($tgAsk, $tgAsk.Replace('if (g_settings.BgType == g_settings.AccentBlurBehind)', 'if (g_settings.BgType == g_settings.AccentBlurBehind || ZkTintedGlassFamily(hWnd))   // ZK-PATCH tinted-glass'))
        $out = [regex]::Replace($out, $rxSetAttr, { param($m) "static BOOL ZkTintedGlassFamily(HWND hWnd);   // ZK-PATCH$nl$($m.Value)" })
    }
    $out = [regex]::Replace($out, $rxSchema, { param($m)
        "- ZkUntouchedApps: `"`"$nl  `$name: ZK-Custom - Sin intervencion$nl  `$description: Procesos (separados por ;, admite * y ?) donde Translucent Windows no interviene.$nl" +
        "- ZkFrameOnlyApps: `"`"$nl  `$name: ZK-Custom - Solo marco Glass$nl  `$description: Procesos (separados por ;) con el efecto solo en el marco y el interior solido.$nl" +
        "- ZkGlassApps: `"`"$nl  `$name: ZK-Custom - Cristal interior (lista blanca)$nl  `$description: Procesos (separados por ;, admite * y ?) con cristal en el interior. El resto, solo marco.$nl" +
        "- ZkTextFixApps: `"`"$nl  `$name: ZK-Custom - Arreglo de texto en instaladores$nl  `$description: Procesos (separados por ;, admite * y rutas) cuyo texto RichEdit/Static se recompone sobre el cristal. NSIS se detecta solo.$nl" +
        $m.Value })
    # Panel de control (builds nuevas, p. ej. 26300): el lateral, el titulo y "Organizar" usan el estilo de pagina nuevo
    # (fondo DirectUI de tipo 1, "cp_hub_frame") y el mod solo oscurecia el tipo 4 -> lateral blanco y, tras recargas,
    # elementos sin pintar. Medido el 02/12/2026: con 1 y 4 la pagina completa queda sobre cristal y legible. Opcional.
    $out = $out.Replace('        if (v45 == 4)', '        if (v45 == 4 || v45 == 1)   // ZK-PATCH: Panel de control con el estilo de pagina nuevo')    # Version propia para que se vea en Windhawk que es la version con el parche (sube con cada version del parche)
    [regex]::Replace($out, '(?m)^(//\s*@version\s+)(\S+)\s*$', { param($m) "$($m.Groups[1].Value)$($m.Groups[2].Value)-zk22" }, 1)
}

$script:ZKPatchedTwId = 'local@translucent-windows'

function Install-ZKTranslucentTextPatch {
    <# Windhawk instala el codigo modificado como mod local aparte ('local@translucent-windows'). Este pasa a ser el
       activo (recibe los ajustes) y el original del repositorio queda instalado pero DESACTIVADO (los dos a la vez
       engancharian las mismas funciones dos veces). Se recompila solo si falta o si el original cambio de version.
       Devuelve el id que debe recibir ajustes y activarse. Llamar con el Explorador cerrado. #>
    $ctx = Get-ZKContext
    if ($ctx.DryRun) { Write-Step 'Translucent Windows: parche de contraste de texto (simulado)' -Level Skip; return 'translucent-windows' }
    $dir   = (Resolve-ZKWindhawkPaths).ModsSourceDir
    $src   = Join-Path $dir 'translucent-windows.wh.cpp'
    $local = Join-Path $dir "$script:ZKPatchedTwId.wh.cpp"
    if (-not (Test-Path $src)) { Write-Step 'Translucent Windows: no se encontro su codigo; parche de texto omitido' -Level Warn; return 'translucent-windows' }
    $patched = ConvertTo-ZKPatchedTranslucentSource -Source ([IO.File]::ReadAllText($src))
    if (-not $patched) {
        Write-Step 'Translucent Windows: esta version del mod no admite el parche de texto; se usa el original' -Level Warn
        Set-ZKGlassStatus 'fallback-original' '' 'esta version del mod cambio el codigo donde se aplica el parche (p. ej. HandleEffects).'
        if (Test-Path $local) { Invoke-WindhawkCli -Arguments @('mod', 'disable', $script:ZKPatchedTwId, '--quiet') -AllowFailure | Out-Null }
        return 'translucent-windows'
    }
    $verOf = { param($code) if ($code -match '(?m)^//\s*@version\s+(\S+)') { $Matches[1] } }
    # Se compara el codigo COMPLETO (SHA-256), no solo la version: un cambio del parche sin subir "zkNN" tambien recompila
    $wantHash = Get-ZKSourceHash $patched
    $upToDate = (Test-Path $local) -and ((Get-ZKSourceHash ([IO.File]::ReadAllText($local))) -eq $wantHash)
    if (-not $upToDate) {
        $isNew = -not (Test-Path $local)
        $tmp = Join-Path $env:TEMP 'zk-translucent-windows.wh.cpp'
        [IO.File]::WriteAllText($tmp, $patched, (New-Object Text.UTF8Encoding($false)))
        try { $r = Invoke-WindhawkCli -Arguments @('mod', 'install', '--file', $tmp, '--yes', '--quiet') -AllowFailure }
        finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
        if ($r.ExitCode -ne 0) {
            if ($isNew) {
                Write-Step "Translucent Windows: no se pudo compilar el parche de texto; se usa el original ($($r.Output.Trim()))" -Level Warn
                Set-ZKGlassStatus 'fallback-original' '' 'el parche no compila con esta version del mod.'
                return 'translucent-windows'
            }
            # Habia una version anterior del parche ya compilada: se conserva (nunca quedan los dos activos)
            Write-Step "Translucent Windows: no se pudo compilar la version nueva del parche; se mantiene la anterior ($($r.Output.Trim()))" -Level Warn
            Invoke-WindhawkCli -Arguments @('mod', 'disable', 'translucent-windows', '--quiet') -AllowFailure | Out-Null
            $old = [IO.File]::ReadAllText($local)
            Set-ZKGlassStatus 'fallback-old-patch' ([string](& $verOf $old)) 'la version nueva del parche no compila; se mantiene la anterior.' (Get-ZKSourceHash $old)
            return $script:ZKPatchedTwId
        }
        # Restore.ps1 desinstala lo que figura aqui (la copia original vuelve a quedar activa con windhawk-before.zip)
        if ($isNew -and $ctx.BackupDir) { Add-Content (Join-Path $ctx.BackupDir 'windhawk-added-mods.txt') $script:ZKPatchedTwId -Encoding UTF8 }
        Write-Step 'Translucent Windows: texto legible sobre el cristal (parche de contraste compilado)' -Level Ok
    } else { Write-Step 'Translucent Windows: parche de contraste de texto al dia' -Level Skip }
    Invoke-WindhawkCli -Arguments @('mod', 'disable', 'translucent-windows', '--quiet') -AllowFailure | Out-Null
    # El estado refleja lo que Windhawk tiene INSTALADO de verdad (no lo que se pidio): si no coincide, queda marcado
    $installed = if (Test-Path $local) { [IO.File]::ReadAllText($local) } else { '' }
    $gotHash = Get-ZKSourceHash $installed
    if ($gotHash -eq $wantHash) { Set-ZKGlassStatus 'patched' ([string](& $verOf $installed)) 'parche de ZK-Custom activo.' $gotHash }
    else {
        Write-Step 'Translucent Windows: el codigo instalado no coincide con el parche esperado (SHA-256 distinto)' -Level Warn
        Set-ZKGlassStatus 'patch-mismatch' ([string](& $verOf $installed)) 'el codigo instalado no coincide con el parche de esta version de ZK-Custom.' $gotHash
    }
    $script:ZKPatchedTwId
}

function Invoke-PendingWindhawkChanges {
    <# Aplica TODO lo pendiente de Windhawk con el Explorador cerrado (lo llama Restart-Explorer al final de Install.ps1):
       primero los mods, luego el pack de iconos, y reinicia Inicio/notificaciones/Configuración para que carguen los
       estilos nuevos. Así ningún mod se recarga dentro de un explorer.exe vivo. #>
    $pm = $global:ZKPendingMods
    $global:ZKPendingMods = $null
    if ($pm) {
        foreach ($m in @($pm.Mods)) {
            # Ningun explorer.exe vivo mientras se escribe un mod (Windows puede relanzar una ventana de carpeta por COM)
            $stray = Stop-ZKExplorerProcesses -TimeoutMs 3000
            if ($stray) { Write-Step "explorer.exe relanzado por Windows antes del mod $($m.Id): cerrado" -Level Warn }
            try {
                if (Set-WindhawkMod -Id $m.Id -Settings $m.Settings -Enabled $m.Enabled -Installed $pm.Installed) {
                    Add-Content $pm.AddedFile $m.Id -Encoding UTF8
                }
            } catch { Write-Step "Mod $($m.Id): $($_.Exception.Message)" -Level Error }
        }
        if ($pm.RestoreColors) { Restore-SystemColors -Baseline $pm.RestoreColors }
    }
    Invoke-PendingIconChange
    if ($pm) { Restart-ShellHosts }
}

function Restart-ShellHosts {
    <# Reinicia menu Inicio, busqueda, notificaciones y Configuracion para que carguen los estilos nuevos. #>
    if ((Get-ZKContext).DryRun) { return }
    'StartMenuExperienceHost', 'SearchHost', 'ShellExperienceHost', 'SystemSettings' | ForEach-Object {
        Get-Process $_ -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}

function Backup-Windhawk {
    param([Parameter(Mandatory)][string]$Path)
    if ((Get-ZKContext).DryRun) { Write-Step 'Copia de seguridad de Windhawk' -Level Skip; return }
    Invoke-WindhawkCli -Arguments @('data', 'export', '--out', $Path, '--force', '--quiet') | Out-Null
    Write-Step 'Copia de seguridad de Windhawk exportada' -Level Ok
}

function Restore-Windhawk {
    param([Parameter(Mandatory)][string]$BackupDir)
    if (-not (Get-WindhawkInfo).Cli) { return }
    $added = Join-Path $BackupDir 'windhawk-added-mods.txt'
    if (Test-Path $added) {
        Get-Content $added -Encoding UTF8 | Where-Object { $_ } | ForEach-Object {
            Invoke-WindhawkCli -Arguments @('mod', 'remove', $_, '--yes', '--quiet') -AllowFailure | Out-Null
            Write-Host "[OK] Mod $_ desinstalado" -ForegroundColor Green
        }
    }
    $zip = Join-Path $BackupDir 'windhawk-before.zip'
    if (Test-Path $zip) {
        # Con el Explorador cerrado, el mod de iconos no pregunta por la cache al cambiar de pack
        Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Invoke-WindhawkCli -Arguments @('data', 'import', $zip, '--on-conflict', 'overwrite', '--yes', '--confirm-app-restart', '--quiet') -AllowFailure | Out-Null
        Write-Host '[OK] Ajustes de Windhawk restaurados' -ForegroundColor Green
        Clear-IconCache
        if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    }
    Hide-Windhawk
}

function Get-ZKWindhawkModsLock {
    <# Lee vendor\windhawk\mods-lock.json con las versiones probadas de cada mod de Windhawk. #>
    param([Parameter(Mandatory)][string]$Root)
    $p = Join-Path $Root 'vendor\windhawk\mods-lock.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
}

function Save-ZKWindhawkModsLock {
    <# Guarda en vendor\windhawk\mods-lock.json el inventario de versiones probadas actualmente instaladas. #>
    param([Parameter(Mandatory)][string]$Root)
    $r = Invoke-WindhawkCli -Arguments @('mod', 'list') -AllowFailure
    if ($r.ExitCode -ne 0) { throw 'No se pudo consultar la lista de mods de Windhawk.' }
    $mods = [ordered]@{}
    foreach ($line in ($r.Output -split "`r?`n")) {
        $cols = $line -split "`t"
        if ($cols.Count -ge 3 -and $cols[0].Trim()) {
            $mods[$cols[0].Trim()] = [ordered]@{ version = $cols[1].Trim(); state = $cols[2].Trim() }
        }
    }
    $out = [ordered]@{ updatedAt = (Get-Date -Format 's'); policy = 'pinned-no-hot-update'; mods = $mods }
    $dst = Join-Path $Root 'vendor\windhawk\mods-lock.json'
    New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
    [IO.File]::WriteAllText($dst, ($out | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    $dst
}

Export-ModuleMember -Function *
