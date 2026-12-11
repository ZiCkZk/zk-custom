# Targets.ps1 - Objetivos de la bateria de terceros: fixtures ligeros y deterministas, uno por familia grafica.
# Se carga con dot-source desde Invoke-ZKThirdPartyGlass.ps1 ($Root, $Work y [ZKThird.*] ya disponibles).
#
# Campos:
#   Id / Family   Nombre del objetivo y familia de ventana (clase Win32) a la que representa.
#   Bug           Bugs de BUGS_V1.md que reproduce.
#   Prepare       (opcional) Preparacion previa; devuelve $false + motivo en $ctx.Skip si no se puede ejecutar.
#   Start         Arranca el fixture y guarda en $ctx lo necesario (procesos, rutas).
#   Find          Devuelve el HWND de la ventana evaluada (o [IntPtr]::Zero si aun no existe).
#   Controls      (opcional) name -> @{ Rect; Kind }. Kind: text (contraste WCAG del texto), edge (borde del
#                 control distinguible del fondo) o mark (marca de una casilla).
#   Size          (opcional) Tamaño al que se lleva la ventana (ancho, alto).
#   Interior      (opcional) 'cristal' u 'opaco' (BUG-006/007): lo que tiene que ser el interior con la regla de lista
#                 blanca. Probe = zona vacia del interior en fracciones de la ventana (x0, y0, x1, y1).
#   GlassSource   (opcional) 'efecto' (por defecto: el interior depende del efecto elegido en Translucent Windows, lista
#                 blanca) o 'familia' (cristal propio de la familia: #32770, Tk oscuro). BUG-009: con un efecto que no mezcla
#                 el fondo (mica, mica_tabbed) el interior 'efecto' sale NO-APLICA; el de 'familia' se mide siempre.
#   Expected      Textos que el OCR tiene que leer; alternativas por idioma separadas por '|'.
#   Stop          Cierra el fixture sin dejar nada abierto (nunca acepta el dialogo de seguridad).

$ThirdTmp = Join-Path $env:TEMP 'ZK-ThirdParty'

# Compila en local un fixture C# (cero binarios descargados). Devuelve $null o el motivo del fallo.
function New-ZKThirdExe([string]$Source, [string]$Out) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) { return 'csc.exe no disponible para compilar los fixtures.' }
    New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null
    & $csc /nologo /target:winexe "/out:$Out" (Join-Path $Root "tests\thirdparty\fixtures\$Source") | Out-Null
    if ($LASTEXITCODE -ne 0) { return "No se pudo compilar $Source." }
    $null
}
# Ejecutable vacio con marca de la web (zona Internet): Windows mostrara su dialogo real de seguridad
$PrepareDummyExe = {
    $ctx.Exe = Join-Path $ThirdTmp 'ZK-Prueba-Cristal.exe'
    $ctx.Skip = New-ZKThirdExe 'ZKDummy.cs' $ctx.Exe
    if (-not $ctx.Skip) { Set-Content -LiteralPath $ctx.Exe -Stream 'Zone.Identifier' -Value "[ZoneTransfer]`r`nZoneId=3" -Encoding Ascii }
}
$SecurityDialogExpected = @('desea ejecutar este software|want to run this software', 'Editor desconocido|Unknown Publisher', 'Ejecutar|Run', 'Cancelar|Cancel', 'firma digital|digital signature')
$SecurityDialogControls = {
    $o = [ordered]@{}
    foreach ($c in [ZKThird.Native]::Children($ctx.Hwnd)) {
        $label = ($c.Title -replace '&', '')
        if ($c.Class -eq 'Button' -and $label -and $c.WindowRect.Width -gt 40) { $o["boton '$label'"] = @{ Rect = $c.WindowRect; Kind = 'edge' } }
        elseif ($c.Class -in 'Static', 'SysLink' -and $label.Trim() -and $c.WindowRect.Width -gt 20) { $o["texto '$($label.Substring(0, [Math]::Min(24, $label.Length)))'"] = @{ Rect = $c.WindowRect; Kind = 'text' } }
    }
    $o
}
$StopSecurityDialog = {
    # WM_CLOSE en este dialogo equivale a Cancelar: el ejecutable nunca se lanza
    if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
    if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(4000)) { try { $ctx.Proc.Kill() } catch { } }
    # Si el dialogo no salio y el archivo llego a ejecutarse, se cierra (es un ejecutable vacio)
    Get-Process -Name 'ZK-Prueba-Cristal' -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch { } }
    [ZKThird.Native]::Pump(500)
    if ($ctx.Exe) { Remove-Item -LiteralPath $ctx.Exe -Force -ErrorAction SilentlyContinue }
}

# Ventana Tkinter (familia TkTopLevel). Modo 'nativo': ttk con el tema del sistema; modo 'uvr': la estructura de
# Ultimate Vocal Remover (BUG-002): sin conciencia de DPI, imagen de cabecera oscura y tema ttk oscuro propio.
function New-ZKTkTarget([string]$Id, [string]$Mode) {
    @{
        Id = $Id; Family = "TkTopLevel ($Mode)"; Bug = 'BUG-002'
        # python.exe no esta en la lista blanca (zk20): TkTopLevel lleva cristal solo si su fondo pintado es oscuro
        Interior = $(if ($Mode -eq 'oscuro') { 'cristal' } else { 'opaco' }); GlassSource = $(if ($Mode -eq 'oscuro') { 'familia' } else { 'efecto' }); Probe = @(0.55, 0.62, 0.92, 0.88)
        Expected = @('Texto de prueba ZK', 'Boton ZK', 'Opcion ZK', 'Casilla ZK', 'Boton ttk ZK', 'Casilla ttk ZK')
        Prepare = {
            $py = Get-Command py.exe -ErrorAction SilentlyContinue
            if (-not $py) { $ctx.Skip = 'Python (py.exe) no esta instalado: no se puede crear la ventana Tkinter.'; return }
            $ctx.Py = $py.Source
        }
        Start = {
            $ctx.Geo = Join-Path $ThirdTmp "$($t.Id)-geometry.json"
            Remove-Item -LiteralPath $ctx.Geo -Force -ErrorAction SilentlyContinue
            $fx = Join-Path $Root 'tests\thirdparty\fixtures\tk_fixture.py'
            $ctx.Proc = Start-Process -FilePath $ctx.Py -ArgumentList @('-3', '-I', "`"$fx`"", '160', '160', "`"$($ctx.Geo)`"", '120', $t.Mode) -WindowStyle Hidden -PassThru
        }
        Find = {
            if (-not (Test-Path -LiteralPath $ctx.Geo)) { return [IntPtr]::Zero }
            $ctx.GeoData = Get-Content -LiteralPath $ctx.Geo -Raw | ConvertFrom-Json
            [IntPtr][long]$ctx.GeoData.hwnd
        }
        Controls = {
            # La geometria se vuelve a pedir tras mover la ventana: se lee del propio Tk al vuelo
            $wi = [ZKThird.Native]::Describe($ctx.Hwnd)
            $dx = $wi.WindowRect.Left - $ctx.InitialRect.Left; $dy = $wi.WindowRect.Top - $ctx.InitialRect.Top
            $o = [ordered]@{}
            foreach ($p in $ctx.GeoData.controls.PSObject.Properties) {
                $v = @($p.Value)
                $o[$p.Name] = @{ Rect = (New-Object System.Drawing.Rectangle ([int]$v[0] + $dx), ([int]$v[1] + $dy), ([int]$v[2]), ([int]$v[3])); Kind = [string]$v[4] }
            }
            $o
        }
        Stop = {
            if ($ctx.Hwnd) { [ZKThird.Native]::Close($ctx.Hwnd) }
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
        }
        Mode = $Mode
    }
}

# Ultimate Vocal Remover real (BUG-002). Pesado (arranca PyTorch, ~10 s): solo con -IncludeHeavyApps.
$UvrTarget = @{
    Id = 'uvr-real'; Family = 'TkTopLevel (UVR 5.6.1 real)'; Bug = 'BUG-002'; Heavy = $true
    Interior = 'cristal'; GlassSource = 'familia'; Probe = @(0.04, 0.55, 0.33, 0.61)   # fondo oscuro propio: cristal por familia sin lista blanca
    Expected = @('Select Input', 'Select Output', 'CHOOSE PROCESS METHOD', 'Start Processing')
    Prepare = {
        $keys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $loc = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Ultimate Vocal Remover' } | ForEach-Object { $_.InstallLocation }) | Select-Object -First 1
        $ctx.Exe = if ($loc) { Join-Path $loc 'UVR.exe' } else { '' }
        if (-not $ctx.Exe -or -not (Test-Path -LiteralPath $ctx.Exe)) { $ctx.Skip = 'Ultimate Vocal Remover no esta instalado.' }
    }
    Start = { $ctx.Proc = Start-Process -FilePath $ctx.Exe -WorkingDirectory (Split-Path $ctx.Exe) -PassThru }
    Find = {
        # La ventana puede vivir en el proceso lanzado o en un hijo suyo
        $ids = @([uint32]$ctx.Proc.Id) + @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($ctx.Proc.Id)" -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.ProcessId })
        foreach ($id in $ids) {
            $w = @([ZKThird.Native]::TopWindows($id, 'TkTopLevel') | Where-Object { $_.WindowRect.Width -gt 300 }) | Select-Object -First 1
            if ($w) { $ctx.WinPid = $w.Pid; return $w.Hwnd }
        }
        [IntPtr]::Zero
    }
    Stop = {
        if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
        foreach ($id in @($ctx.WinPid, $ctx.Proc.Id) | Where-Object { $_ }) {
            $pr = Get-Process -Id $id -ErrorAction SilentlyContinue
            if ($pr -and -not $pr.WaitForExit(5000)) { try { $pr.Kill() } catch { } }
        }
    }
}
$ThirdTargets = @(
    (New-ZKTkTarget 'tk-fixture' 'nativo')
    (New-ZKTkTarget 'tk-fixture-uvr' 'uvr')
    (New-ZKTkTarget 'tk-fixture-dark' 'oscuro')
    $UvrTarget
    @{
        Id = 'security-dialog'; Family = '#32770'; Bug = 'BUG-001'
        Interior = 'cristal'; GlassSource = 'familia'; Probe = @(0.05, 0.58, 0.5, 0.63)
        # La ruta del archivo no se pide al OCR (lee mal las barras); su legibilidad la mide el contraste de su texto
        Expected = $SecurityDialogExpected
        Prepare = $PrepareDummyExe
        Start = {
            # Como un doble clic: el Explorador comprueba la zona y muestra el dialogo real (en explorer.exe).
            # (ShellExecuteEx desde cmd/PowerShell NO lo muestra: ejecutaria el archivo sin preguntar.)
            $ctx.Before = @([ZKThird.Native]::TopWindows(0, '#32770') | ForEach-Object { $_.Hwnd.ToInt64() })
            Start-Process -FilePath (Join-Path $env:WINDIR 'explorer.exe') -ArgumentList "`"$($ctx.Exe)`""
        }
        Find = {
            $w = @([ZKThird.Native]::TopWindows(0, '#32770') | Where-Object { $_.Hwnd.ToInt64() -notin $ctx.Before -and
                ((Get-Process -Id $_.Pid -ErrorAction SilentlyContinue).Name -eq 'explorer') }) | Select-Object -First 1
            if ($w) { $w.Hwnd } else { [IntPtr]::Zero }
        }
        Controls = $SecurityDialogControls
        Stop = $StopSecurityDialog
    }
    @{
        # BUG-001 tal como lo vio el usuario: abrir una descarga desde Opera. El dialogo vive DENTRO del proceso del
        # navegador y recibe su regla de cristal por nombre de proceso. Anfitrion minimo llamado opera.exe que solo
        # llama a IAttachmentExecute::Prompt (nunca Execute).
        Id = 'security-dialog-opera'; Family = '#32770 en opera.exe'; Bug = 'BUG-001, BUG-005'
        Interior = 'opaco'; Probe = @(0.05, 0.58, 0.5, 0.63)   # navegador: solo marco; dialogo claro -> opaco (zk20)
        Expected = $SecurityDialogExpected
        Prepare = {
            . $PrepareDummyExe
            if ($ctx.Skip) { return }
            $ctx.HostExe = Join-Path $ThirdTmp 'browser\opera.exe'
            $ctx.Skip = New-ZKThirdExe 'BrowserPromptHost.cs' $ctx.HostExe
        }
        Start = { $ctx.Proc = Start-Process -FilePath $ctx.HostExe -ArgumentList "`"$($ctx.Exe)`"" -PassThru }
        Find = {
            $w = @([ZKThird.Native]::TopWindows([uint32]$ctx.Proc.Id, '#32770')) | Select-Object -First 1
            if ($w) { $w.Hwnd } else { [IntPtr]::Zero }
        }
        Controls = $SecurityDialogControls
        Stop = $StopSecurityDialog
    }
    @{
        # BUG-004 (selector de color de Photoshop, clase PSDialogBox): ventana de clase propia que pinta IMAGENES con GDI
        # (StretchDIBits de 24 bits, BitBlt desde una DIB de 32 bits con alfa 0 y, como el PSViewC de Photoshop, StretchBlt en
        # GM_ADVANCED con traslacion). Con el cristal en toda la zona de
        # cliente, esas imagenes desaparecian y se veia lo que habia detras. Cada franja tiene que verse con su color.
        Id = 'gdi-image'; Family = 'ventana propia con imagenes GDI'; Bug = 'BUG-004, BUG-007'
        Interior = 'opaco'; Probe = @(0.1, 0.89, 0.9, 0.96)   # proceso fuera de la lista blanca: solo marco nativo
        Expected = @('Imagen Stretch', 'Imagen BitBlt', 'Imagen Avanzada')   # el OCR lee 'DlBits' (I/l): basta con 'Stretch'
        Prepare = {
            $ctx.Exe = Join-Path $ThirdTmp 'ZKImageFixture.exe'
            $ctx.Skip = New-ZKThirdExe 'ZKImageFixture.cs' $ctx.Exe
        }
        Start = {
            $ctx.Geo = Join-Path $ThirdTmp 'gdi-image-geometry.json'
            Remove-Item -LiteralPath $ctx.Geo -Force -ErrorAction SilentlyContinue
            $ctx.Proc = Start-Process -FilePath $ctx.Exe -ArgumentList "`"$($ctx.Geo)`"" -PassThru
        }
        Find = {
            if (-not (Test-Path -LiteralPath $ctx.Geo)) { return [IntPtr]::Zero }
            $ctx.GeoData = Get-Content -LiteralPath $ctx.Geo -Raw | ConvertFrom-Json
            [IntPtr][long]$ctx.GeoData.hwnd
        }
        Controls = {
            # Las franjas se midieron antes de mover la ventana: se desplazan lo mismo que ella
            $wi = [ZKThird.Native]::Describe($ctx.Hwnd)
            $dx = $wi.WindowRect.Left - $ctx.InitialRect.Left; $dy = $wi.WindowRect.Top - $ctx.InitialRect.Top
            $o = [ordered]@{}
            foreach ($p in $ctx.GeoData.controls.PSObject.Properties) {
                $v = @($p.Value)
                $o[$p.Name] = @{ Rect = (New-Object System.Drawing.Rectangle ([int]$v[0] + $dx), ([int]$v[1] + $dy), ([int]$v[2]), ([int]$v[3])); Kind = [string]$v[4]; Color = [string]$v[5] }
            }
            $o
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
        }
    }
    @{
        # BUG-001 en un proceso FUERA de la lista blanca (solo marco): el dialogo #32770 es claro, asi que queda opaco
        # con sus controles hijos (zk20) y su texto legible; con fondo oscuro se promoveria a cristal.
        Id = 'security-dialog-host'; Family = '#32770 en un proceso de solo marco'; Bug = 'BUG-001, BUG-007'
        Interior = 'opaco'; Probe = @(0.05, 0.58, 0.5, 0.63)   # dialogo claro fuera de la lista blanca: opaco (zk20)
        Expected = $SecurityDialogExpected
        Prepare = {
            . $PrepareDummyExe
            if ($ctx.Skip) { return }
            $ctx.HostExe = Join-Path $ThirdTmp 'host\ZK-Anfitrion.exe'
            $ctx.Skip = New-ZKThirdExe 'BrowserPromptHost.cs' $ctx.HostExe
        }
        Start = { $ctx.Proc = Start-Process -FilePath $ctx.HostExe -ArgumentList "`"$($ctx.Exe)`"" -PassThru }
        Find = {
            $w = @([ZKThird.Native]::TopWindows([uint32]$ctx.Proc.Id, '#32770')) | Select-Object -First 1
            if ($w) { $w.Hwnd } else { [IntPtr]::Zero }
        }
        Controls = $SecurityDialogControls
        Stop = $StopSecurityDialog
    }
    @{
        # BUG-006: consola clasica (conhost, ConsoleWindowClass). Fuera de la lista blanca: interior opaco y legible.
        Id = 'console-classic'; Family = 'ConsoleWindowClass'; Bug = 'BUG-006'
        Interior = 'opaco'; Probe = @(0.3, 0.6, 0.9, 0.85); Size = @(820, 480)
        Expected = @('Texto de prueba ZK')
        Start = {
            $ctx.Before = @([ZKThird.Native]::TopWindows(0, 'ConsoleWindowClass') | ForEach-Object { $_.Hwnd.ToInt64() })
            $ctx.Proc = Start-Process -FilePath (Join-Path $env:WINDIR 'System32\conhost.exe') -ArgumentList 'cmd.exe /d /k "title ZK Consola Prueba & echo.    Texto de prueba ZK"' -PassThru   # sangria: el OCR corta la letra pegada al borde
        }
        Find = {
            $w = @([ZKThird.Native]::TopWindows(0, 'ConsoleWindowClass') | Where-Object { $_.Hwnd.ToInt64() -notin $ctx.Before -and $_.Title -like '*ZK Consola Prueba*' }) | Select-Object -First 1
            if ($w) { $w.Hwnd } else { [IntPtr]::Zero }
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
        }
    }
    @{
        # BUG-007: PowerShell ISE real (WPF, pestaña clara). Fuera de la lista blanca: interior opaco, pestaña legible.
        Id = 'powershell-ise'; Family = 'HwndWrapper (WPF) en powershell_ise.exe'; Bug = 'BUG-007'
        Interior = 'opaco'; Probe = @(0.45, 0.28, 0.9, 0.4); Size = @(1000, 700)
        Expected = @('Untitled1|Sin titul', 'PS C:|PS D:')   # el OCR lee 'titulol.psl'
        Prepare = {
            $ctx.Exe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell_ise.exe'
            if (-not (Test-Path -LiteralPath $ctx.Exe)) { $ctx.Skip = 'PowerShell ISE no esta instalado (caracteristica opcional de Windows).' }
        }
        Start = { $ctx.Proc = Start-Process -FilePath $ctx.Exe -ArgumentList '-NoProfile' -PassThru }
        Find = {
            $w = @([ZKThird.Native]::TopWindows([uint32]$ctx.Proc.Id, '') | Where-Object { $_.WindowRect.Width -gt 400 -and $_.Title }) | Select-Object -First 1
            if ($w) { [ZKThird.Native]::Pump(2500); $w.Hwnd } else { [IntPtr]::Zero }   # WPF termina de pintar tras crear la ventana
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(5000)) { try { $ctx.Proc.Kill() } catch { } }
        }
    }
    @{
        # BUG-006/007: ventana Win32 propia dentro de python.exe. python.exe no esta en la lista blanca: su ventana queda
        # opaca, mientras las TkTopLevel del mismo python.exe conservan el cristal por familia (tk-fixture).
        Id = 'python-win32'; Family = 'ZKPyWin32 en python.exe'; Bug = 'BUG-006, BUG-007'
        Interior = 'opaco'; Probe = @(0.1, 0.55, 0.9, 0.85)
        Expected = @('Texto de prueba ZK', 'Ventana Win32 en Python')
        Prepare = {
            $py = Get-Command py.exe -ErrorAction SilentlyContinue
            if (-not $py) { $ctx.Skip = 'Python (py.exe) no esta instalado: no se puede crear la ventana Win32 de Python.'; return }
            $ctx.Py = $py.Source
        }
        Start = {
            $ctx.Geo = Join-Path $ThirdTmp 'python-win32.json'
            Remove-Item -LiteralPath $ctx.Geo -Force -ErrorAction SilentlyContinue
            $fx = Join-Path $Root 'tests\thirdparty\fixtures\py_win32_fixture.py'
            $ctx.Proc = Start-Process -FilePath $ctx.Py -ArgumentList @('-3', '-I', "`"$fx`"", "`"$($ctx.Geo)`"") -WindowStyle Hidden -PassThru
        }
        Find = {
            if (-not (Test-Path -LiteralPath $ctx.Geo)) { return [IntPtr]::Zero }
            [IntPtr][long](Get-Content -LiteralPath $ctx.Geo -Raw | ConvertFrom-Json).hwnd
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
            Get-CimInstance Win32_Process -Filter "ParentProcessId=$($ctx.Proc.Id)" -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        }
    }
    @{
        # BUG-008 (comprobacion): dialogo estandar «Guardar como» (IFileSaveDialog: #32770 con la vista del Explorador
        # DirectUIHWND incrustada) en un proceso FUERA de la lista blanca. Claro -> opaco y legible, listado incluido.
        Id = 'save-dialog'; Family = '#32770 + DirectUIHWND (Guardar como) en un proceso de solo marco'; Bug = 'BUG-008'
        Interior = 'opaco'; Probe = @(0.45, 0.4, 0.9, 0.6); Size = @(900, 560)
        Expected = @('Documento ZK', 'Nombre|Name', 'Guardar|Save', 'Cancelar|Cancel')
        Prepare = {
            $ctx.Exe = Join-Path $ThirdTmp 'save\ZK-Guardar.exe'
            $ctx.Skip = New-ZKThirdExe 'ZKSaveDialog.cs' $ctx.Exe
            $ctx.Dir = Join-Path $ThirdTmp 'save\carpeta'
            New-Item -ItemType Directory -Force -Path $ctx.Dir | Out-Null
            Set-Content -LiteralPath (Join-Path $ctx.Dir 'Documento ZK.txt') -Value 'ZK' -Encoding Ascii
        }
        Start = { $ctx.Proc = Start-Process -FilePath $ctx.Exe -ArgumentList "`"$($ctx.Dir)`"" -PassThru }
        Controls = $SecurityDialogControls   # botones y etiquetas: contraste y OCR control a control
        Find = {
            $w = @([ZKThird.Native]::TopWindows([uint32]$ctx.Proc.Id, '#32770')) | Select-Object -First 1
            if ($w) { [ZKThird.Native]::Pump(1500); $w.Hwnd } else { [IntPtr]::Zero }   # el listado se rellena despues
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }   # = Cancelar
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
        }
    }
    @{
        # V2-007: #32770 que pinta oscuro desde el primer mensaje y monta tarde (~600 ms) un hijo SHELLDLL_DefView, en un
        # proceso FUERA de la lista blanca. Si la familia se promueve a cristal antes de que llegue la vista, tiene que
        # volver a opaco (BUG-008). La vista pinta negro puro: opaca no cambia con el fondo; con cristal, si.
        Id = 'late-shell-dialog'; Family = '#32770 oscuro + SHELLDLL_DefView tardia en un proceso de solo marco'; Bug = 'BUG-008, V2-007'
        Interior = 'opaco'; Probe = @(0.3, 0.45, 0.75, 0.7); Size = @(760, 480)
        Expected = @('Dialogo tardio ZK', 'Vista ZK', 'Cancelar')
        Prepare = {
            $ctx.Exe = Join-Path $ThirdTmp 'late\ZK-Tardio.exe'
            $ctx.Skip = New-ZKThirdExe 'ZKLateShellDialog.cs' $ctx.Exe
        }
        Start = { $ctx.Proc = Start-Process -FilePath $ctx.Exe -PassThru }
        Find = {
            $w = @([ZKThird.Native]::TopWindows([uint32]$ctx.Proc.Id, '#32770')) | Select-Object -First 1
            if ($w) { [ZKThird.Native]::Pump(1500); $w.Hwnd } else { [IntPtr]::Zero }   # la vista llega a los ~600 ms
        }
        Stop = {
            if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) }   # = Cancelar
            if ($ctx.Proc -and -not $ctx.Proc.WaitForExit(3000)) { try { $ctx.Proc.Kill() } catch { } }
        }
    }
    @{
        Id = 'control-panel'; Family = 'CabinetWClass/DirectUIHWND'; Bug = '(Panel de control blanco, ya resuelto: blindaje)'
        Interior = 'cristal'; Probe = @(0.2, 0.8, 0.8, 0.93)   # explorer.exe: lista blanca
        Size = @(1000, 680)
        Expected = @('Panel de control|Control Panel', 'Sistema y seguridad|System and Security|Sistema|System', 'Programas|Programs')
        Start = {
            $ctx.Before = @([ZKThird.Native]::TopWindows(0, 'CabinetWClass') | ForEach-Object { $_.Hwnd.ToInt64() })
            Start-Process -FilePath (Join-Path $env:WINDIR 'System32\control.exe') | Out-Null
        }
        Find = {
            $w = @([ZKThird.Native]::TopWindows(0, 'CabinetWClass') | Where-Object { $_.Hwnd.ToInt64() -notin $ctx.Before }) | Select-Object -First 1
            if ($w) { $w.Hwnd } else { [IntPtr]::Zero }
        }
        Stop = { if ($ctx.Hwnd -and [ZKThird.Native]::Alive($ctx.Hwnd)) { [ZKThird.Native]::Close($ctx.Hwnd) } }
    }
)
