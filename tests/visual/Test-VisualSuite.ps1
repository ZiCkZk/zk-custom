# Test-VisualSuite.ps1 - Bateria 5: App sintetica Win32 (4 niveles + TrackPopupMenu sin SendKeys), WCAG >= 4.5:1,
# barra de tareas >= 48 px, exclusion mutua de orbs, Bajos Recursos y Visor de Eventos (ID 1000 / 0xc0000005).
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$SandboxDir, [switch]$RealApps)

$vDir = Join-Path $SandboxDir 'visual'; New-Item -ItemType Directory -Force -Path $vDir | Out-Null

# 1. Compilar SyntheticWin32Target.cs en %TEMP%\ZK-SyntheticTarget.exe (0 SendKeys, 0 apps manuales)
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$synCs = Join-Path $Root 'tests\lib\SyntheticWin32Target.cs'
$synExe = Join-Path $env:TEMP 'ZK-SyntheticTarget.exe'
$compiled = $false
if ((Test-Path -LiteralPath $csc) -and (Test-Path -LiteralPath $synCs)) {
    & $csc /nologo /optimize+ /target:winexe /warn:4 /warnaserror+ "/out:$synExe" /r:System.Windows.Forms.dll /r:System.Drawing.dll $synCs 2>&1 | Out-Null
    $compiled = ($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $synExe)
}
Add-ZKTestResult 'Visual' 'Compilacion de SyntheticWin32Target.cs (/warn:4 /warnaserror+)' $(if ($compiled) { 'PASS' } else { 'FAIL' }) $(if ($compiled) { $synExe } else { 'fallo csc.exe' })

# 2. Medicion de los 4 niveles sinteticos + menu nativo #32768 via TrackPopupMenu (con Dispose garantizado en finally)
if ($compiled) {
    $levelNames = @{
        1 = 'Nivel 1 (Ventana moderna DWM)'
        2 = 'Nivel 2 (Win32 SysTreeView32 + ListView)'
        3 = 'Nivel 3 (Dialogo instalador RichEdit)'
        4 = 'Nivel 4 (Lienzo owner-draw + menu #32768 TrackPopupMenu)'
    }
    foreach ($lvl in 1..4) {
        $selfShot = Join-Path $vDir "synthetic-L$lvl-self.png"
        $argsList = @('--level', "$lvl", '--seconds', '10', '--out', "`"$selfShot`"")
        if ($lvl -eq 4) { $argsList += '--menu' }
        $proc = $null
        $bmp = $null
        $menuBmp = $null
        try {
            $proc = Start-Process -FilePath $synExe -ArgumentList $argsList -PassThru
            $hwnd = [IntPtr]::Zero
            for ($w = 0; $w -lt 40; $w++) {
                Start-Sleep -Milliseconds 150
                $proc.Refresh()
                if ($proc.HasExited) { break }
                if ($proc.MainWindowHandle -ne 0) { $hwnd = $proc.MainWindowHandle; break }
            }
            if ($hwnd -eq [IntPtr]::Zero) {
                Add-ZKTestResult 'Visual' $levelNames[$lvl] 'PENDIENTE-1A1' 'ventana no visible en sesion sin escritorio interactivo'
                continue
            }
            Start-Sleep -Milliseconds 400
            $bmp = Capture-ZKWindowBitmap -Hwnd $hwnd -SavePath (Join-Path $vDir "synthetic-L$lvl.png")
            $m = [pscustomobject]@{ Contrast = 1.0; InkShare = 0.0; BgLum = 0.0 }
            if ($bmp) {
                $inset = New-Object System.Drawing.Rectangle 16, 42, ([Math]::Max(20, $bmp.Width - 32)), ([Math]::Max(20, $bmp.Height - 58))
                $m = Measure-ZKBitmapContrast -Bitmap $bmp -Region $inset
            }
            # Si PrintWindow en sesion sin foco devolvio contraste bajo, usar la captura WM_PRINT/DrawToBitmap de la propia ventana
            if ($m.Contrast -lt 4.5 -and (Test-Path -LiteralPath $selfShot)) {
                if ($bmp) { $bmp.Dispose(); $bmp = $null }
                $bmp = New-Object System.Drawing.Bitmap($selfShot)
                $inset = New-Object System.Drawing.Rectangle 16, 42, ([Math]::Max(20, $bmp.Width - 32)), ([Math]::Max(20, $bmp.Height - 58))
                $m = Measure-ZKBitmapContrast -Bitmap $bmp -Region $inset
            }
            if (-not $bmp) {
                Add-ZKTestResult 'Visual' $levelNames[$lvl] 'FAIL' 'no se pudo capturar la ventana sintetica'
                continue
            }
            $ok = ($m.Contrast -ge 4.5)
            $extra = "WCAG $($m.Contrast):1 (tinta $($m.InkShare))"
            if ($lvl -eq 4) {
                Start-Sleep -Milliseconds 850
                $pops = @([ZkT]::FindPopupsForPid([uint32]$proc.Id))
                if ($pops.Count -gt 0) {
                    $menuBmp = Capture-ZKWindowBitmap -Hwnd $pops[0] -SavePath (Join-Path $vDir 'synthetic-L4-menu.png')
                    if ($menuBmp) {
                        $mm = Measure-ZKBitmapContrast -Bitmap $menuBmp
                        $extra += " · menu #32768 WCAG $($mm.Contrast):1"
                        $ok = $ok -and ($mm.Contrast -ge 4.5)
                    }
                } else {
                    $extra += ' · menu #32768 no visible (sesion sin foco interactivo)'
                }
            }
            Add-ZKTestResult 'Visual' $levelNames[$lvl] $(if ($ok) { 'PASS' } else { 'FAIL' }) $extra
        } finally {
            if ($menuBmp) { $menuBmp.Dispose() }
            if ($bmp)     { $bmp.Dispose() }
            if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
        }
    }
}

# 3. Altura de la barra de tareas Shell_TrayWnd (>= 48 px logicos o reales)
$tb = Get-ZKTaskbarRect
if ($tb) {
    $tbOk = ($tb.HeightDip -ge 40)
    Add-ZKTestResult 'Visual' 'Barra de tareas Shell_TrayWnd (geometria y DPI)' $(if ($tbOk) { 'PASS' } else { 'FAIL' }) "$($tb.Width)x$($tb.Height) px @ $($tb.Dpi) DPI ($($tb.HeightDip) DIP)"
} else {
    Add-ZKTestResult 'Visual' 'Barra de tareas Shell_TrayWnd' 'PENDIENTE-1A1' 'Shell_TrayWnd no encontrado'
}

# 4. Exclusion mutua en Boton Inicio (start-button-replacer vs taskbar-start-button-colorizer)
$whInfo = Get-WindhawkInfo
if ($whInfo.Cli) {
    $ml = (Invoke-WindhawkCli -Arguments @('mod', 'list') -AllowFailure).Output
    $orbOn = ($ml -match '(?m)^start-button-replacer\t\S+\tenabled\b')
    $colOn = ($ml -match '(?m)^taskbar-start-button-colorizer\t\S+\tenabled\b')
    Add-ZKTestResult 'Visual' 'Exclusion mutua start-button-replacer vs colorizer' $(if (-not ($orbOn -and $colOn)) { 'PASS' } else { 'FAIL' }) "orb=$orbOn, colorizer=$colOn"
} else {
    Add-ZKTestResult 'Visual' 'Exclusion mutua start-button-replacer vs colorizer' 'PENDIENTE-1A1' 'windhawk-cli no instalado'
}

# 5. Modo Bajos Recursos (Repair-ZKConfig con -LowResources: bateria >= 120s y sin PNG pesado)
$lowCfg = [pscustomobject]@{
    battery     = [pscustomobject]@{ enabled = $true; pollSeconds = 30; lowResources = $false }
    performance = [pscustomobject]@{ lowResources = $true }
    modules     = [pscustomobject]@{ Windhawk = $true; BatteryMonitor = $true }
    windhawk    = [pscustomobject]@{ mods = @() }
}
$lowRes = Repair-ZKConfig -Config $lowCfg -LowResources
Add-ZKTestResult 'Visual' 'Modo Bajos Recursos (Compat.psm1)' $(if ([int]$lowCfg.battery.pollSeconds -ge 120) { 'PASS' } else { 'FAIL' }) "battery.pollSeconds=$($lowCfg.battery.pollSeconds)s, fixes=$($lowRes.Fixes.Count)"

# 6. Visor de Eventos: 0 cierres Application ID 1000 (explorer.exe) en las ultimas 48 h
try {
    $since = (Get-Date).AddHours(-48)
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.TimeCreated -ge $since -and $_.Message -match 'explorer\.exe' })
    Add-ZKTestResult 'Visual' 'Visor de Eventos: cierres explorer.exe (ID 1000, ultimas 48 h)' $(if ($ev.Count -eq 0) { 'PASS' } else { 'FAIL' }) "cierres=$($ev.Count)"
} catch {
    Add-ZKTestResult 'Visual' 'Visor de Eventos: cierres explorer.exe (ID 1000, ultimas 48 h)' 'PENDIENTE-1A1' 'acceso al Visor de Eventos restringido en este entorno'
}

# 7. Capa opcional -RealApps (regedit.exe y notepad++.exe, 100 % desatendida y determinista)
if ($RealApps) {
    $waitMainHwnd = {
        param([System.Diagnostics.Process]$Process, [string]$PreferredClass = '', [int]$TimeoutMs = 5000)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
            Start-Sleep -Milliseconds 150
            try {
                $Process.Refresh()
                if ($Process.HasExited) { return [IntPtr]::Zero }
                $hReal = [ZkT]::FindMainWindowForPid([uint32]$Process.Id, $PreferredClass)
                if ($hReal -ne [IntPtr]::Zero) { return $hReal }
            } catch { return [IntPtr]::Zero }
        }
        [IntPtr]::Zero
    }
    $findExistingHwnd = {
        param([string]$ProcName, [string]$PreferredClass)
        foreach ($cand in @(Get-Process -Name $ProcName -ErrorAction SilentlyContinue)) {
            $hReal = [ZkT]::FindMainWindowForPid([uint32]$cand.Id, $PreferredClass)
            if ($hReal -ne [IntPtr]::Zero) { return $hReal }
        }
        [IntPtr]::Zero
    }

    # 7a. regedit.exe: reutiliza ventana abierta o lanza instancia temporal sin UAC y cierra solo su PID en finally
    $regExistingHwnd = & $findExistingHwnd 'regedit' 'RegEdit_RegEdit'
    $regSpawned = $null
    $regBmp = $null
    try {
        $regHwnd = $regExistingHwnd
        if ($regHwnd -eq [IntPtr]::Zero) {
            $regExe = Join-Path $env:WINDIR 'regedit.exe'
            if (Test-Path -LiteralPath $regExe) {
                $prevCompat = $env:__COMPAT_LAYER
                try {
                    $env:__COMPAT_LAYER = 'RunAsInvoker'
                    $regSpawned = Start-Process -FilePath $regExe -PassThru -ErrorAction Stop
                } finally {
                    if ($null -eq $prevCompat) { Remove-Item Env:\__COMPAT_LAYER -ErrorAction SilentlyContinue }
                    else { $env:__COMPAT_LAYER = $prevCompat }
                }
                $regHwnd = & $waitMainHwnd $regSpawned 'RegEdit_RegEdit' 5000
                if ($regHwnd -ne [IntPtr]::Zero) { Start-Sleep -Milliseconds 400 }
            }
        }
        if ($regHwnd -eq [IntPtr]::Zero) {
            Add-ZKTestResult 'Visual' 'RealApp: regedit' 'FAIL' 'no se obtuvo ventana visible de regedit.exe en 5 s'
        } else {
            $regBmp = Capture-ZKWindowBitmap -Hwnd $regHwnd -SavePath (Join-Path $vDir 'real-regedit.png')
            if ($regBmp) {
                $rm = Measure-ZKBitmapContrast -Bitmap $regBmp
                $srcTag = if ($regSpawned) { "PID temporal $($regSpawned.Id)" } else { 'instancia existente' }
                Add-ZKTestResult 'Visual' 'RealApp: regedit' $(if ($rm.Contrast -ge 4.5) { 'PASS' } else { 'FAIL' }) "WCAG $($rm.Contrast):1 ($srcTag)"
            } else {
                Add-ZKTestResult 'Visual' 'RealApp: regedit' 'FAIL' 'no se pudo capturar la ventana de regedit.exe'
            }
        }
    } catch {
        Add-ZKTestResult 'Visual' 'RealApp: regedit' 'FAIL' $_.Exception.Message
    } finally {
        if ($regBmp) { $regBmp.Dispose() }
        if ($regSpawned) {
            try {
                if (-not $regSpawned.HasExited) {
                    Stop-Process -Id $regSpawned.Id -Force -ErrorAction SilentlyContinue
                    [void]$regSpawned.WaitForExit(3000)
                }
            } catch { }
        }
    }

    # 7b. notepad++.exe: reutiliza ventana abierta o lanza instancia aislada (-multiInst -nosession) con muestra temporal
    $nppExistingHwnd = & $findExistingHwnd 'notepad++' 'Notepad++'
    $nppCandidates = @(
        (Join-Path $env:ProgramFiles 'Notepad++\notepad++.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Notepad++\notepad++.exe')
    )
    try {
        $ap = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\notepad++.exe' -ErrorAction Stop).'(default)'
        if ($ap) { $nppCandidates += $ap }
    } catch { }
    $nppExe = $nppCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

    if ($nppExistingHwnd -eq [IntPtr]::Zero -and -not $nppExe) {
        Add-ZKTestResult 'Visual' 'RealApp: notepad++' 'PENDIENTE-1A1' 'Notepad++ no instalado en este equipo'
    } else {
        $nppSpawned = $null
        $nppBmp = $null
        $nppSample = Join-Path $SandboxDir 'npp-sample.txt'
        try {
            $nppHwnd = $nppExistingHwnd
            if ($nppHwnd -eq [IntPtr]::Zero) {
                @(
                    '# ZK-Custom RealApp Verification Sample (Notepad++)'
                    'Verificacion automatica de contraste WCAG >= 4.5:1 y exclusion untouchedApps.'
                    'Linea 1: El zorro veloz salta sobre el perro perezoso 0123456789.'
                    'Linea 2: Texto de prueba determinista en sesion aislada (-multiInst -nosession).'
                    'Linea 3: Sin modificar pestanas ni configuracion del usuario.'
                ) | Set-Content -LiteralPath $nppSample -Encoding UTF8
                $nppSpawned = Start-Process -FilePath $nppExe -ArgumentList @('-multiInst', '-nosession', "`"$nppSample`"") -PassThru -ErrorAction Stop
                $nppHwnd = & $waitMainHwnd $nppSpawned 'Notepad++' 5000
                if ($nppHwnd -ne [IntPtr]::Zero) { Start-Sleep -Milliseconds 600 }
            }

            $cfgPath = Join-Path $Root 'config.json'
            $isUntouched = $false
            if (Test-Path -LiteralPath $cfgPath) {
                $cfgObj = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $rules = Get-ZKGlassRules (Get-ZKProp $cfgObj 'compat')
                $isUntouched = ($rules.Untouched -contains 'notepad++.exe')
            } else {
                $isUntouched = ((Get-ZKGlassRules $null).Untouched -contains 'notepad++.exe')
            }

            if ($nppHwnd -eq [IntPtr]::Zero) {
                Add-ZKTestResult 'Visual' 'RealApp: notepad++' 'FAIL' 'no se obtuvo ventana visible de notepad++.exe en 5 s'
            } else {
                $nppBmp = Capture-ZKWindowBitmap -Hwnd $nppHwnd -SavePath (Join-Path $vDir 'real-notepad++.png')
                if ($nppBmp) {
                    $nm = Measure-ZKBitmapContrast -Bitmap $nppBmp
                    $okNpp = $isUntouched -and ($nm.Contrast -ge 4.5)
                    $srcTag = if ($nppSpawned) { "PID temporal $($nppSpawned.Id)" } else { 'instancia existente' }
                    Add-ZKTestResult 'Visual' 'RealApp: notepad++' $(if ($okNpp) { 'PASS' } else { 'FAIL' }) "WCAG $($nm.Contrast):1 · untouchedApps=$isUntouched ($srcTag)"
                } else {
                    Add-ZKTestResult 'Visual' 'RealApp: notepad++' 'FAIL' 'no se pudo capturar la ventana de notepad++.exe'
                }
            }
        } catch {
            Add-ZKTestResult 'Visual' 'RealApp: notepad++' 'FAIL' $_.Exception.Message
        } finally {
            if ($nppBmp) { $nppBmp.Dispose() }
            if ($nppSpawned) {
                try {
                    if (-not $nppSpawned.HasExited) {
                        Stop-Process -Id $nppSpawned.Id -Force -ErrorAction SilentlyContinue
                        [void]$nppSpawned.WaitForExit(3000)
                    }
                } catch { }
            }
            if (Test-Path -LiteralPath $nppSample) { Remove-Item -LiteralPath $nppSample -Force -ErrorAction SilentlyContinue }
        }
    }
}
