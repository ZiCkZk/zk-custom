# Test-UnitSuite.ps1 - Bateria 1: BOM UTF-8, AST, Get-ZKOsCapabilities, SelectionEngine, ArchiveSafe y validador XAML.
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$SandboxDir)

$allScripts = @(Get-ChildItem -Path $Root -Include *.ps1, *.psm1 -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\(cache|backups)\\' })

# 1. BOM UTF-8 (EF BB BF)
$noBom = @()
foreach ($f in $allScripts) {
    $b = [IO.File]::ReadAllBytes($f.FullName)
    if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) { $noBom += $f.Name }
}
Add-ZKTestResult 'Unit' "UTF-8 con BOM en $($allScripts.Count) archivos .ps1/.psm1" $(if ($noBom.Count -eq 0) { 'PASS' } else { 'FAIL' }) $(if ($noBom.Count -eq 0) { 'todos EF BB BF' } else { "sin BOM: $($noBom -join ', ')" })

# 2. Sintaxis AST
$astFails = @()
foreach ($f in $allScripts) {
    $errs = $null
    [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) { $astFails += "$($f.Name)($($errs.Count))" }
}
Add-ZKTestResult 'Unit' "Sintaxis AST en $($allScripts.Count) archivos" $(if ($astFails.Count -eq 0) { 'PASS' } else { 'FAIL' }) $(if ($astFails.Count -eq 0) { '0 errores' } else { $astFails -join ', ' })

# 3. Get-ZKOsCapabilities (Win10 Home vs Win11 real)
$c10 = Get-ZKOsCapabilities -OverrideBuild 19045 -OverrideEdition 'Core'
$c11 = Get-ZKOsCapabilities
$okCap = (-not $c10.IsWin11) -and (-not $c10.SupportsPersonalizationCSP) -and (-not $c10.TarSupports7zRar) -and $c11.IsWin11
Add-ZKTestResult 'Unit' 'Get-ZKOsCapabilities (Win10/Home vs Win11)' $(if ($okCap) { 'PASS' } else { 'FAIL' }) "real: $($c11.ReleaseLabel) ($($c11.Build)) / $($c11.Edition)"

# 4. SelectionEngine.psm1 (dominio puro sin WPF: orbs array + dict + settings + huella)
$ofArr = Resolve-ZKOrbFiles -Apply ([ordered]@{ type = 'orb'; files = @('assets/orbs/a.png', 'assets/orbs/a-h.png', 'assets/orbs/a-p.png') })
$ofDic = Resolve-ZKOrbFiles -Apply ([ordered]@{ type = 'orb'; files = [ordered]@{ normal = 'assets/orbs/b.png' } })
$built = New-ZKOrbModSettings -Files $ofArr -Options ([ordered]@{ orbSize = 36 })
$mCfg  = [ordered]@{ windhawk = [ordered]@{ mods = @() }; modules = [ordered]@{ Windhawk = $false } }
[void](Set-ZKConfigWindhawkEntry -Config $mCfg -ModId 'start-button-replacer' -ModName 'Start Button Replacer' -Settings $built.Settings -Enabled $true)
$okSel = ($ofArr.normal -eq 'assets/orbs/a.png') -and ($ofDic.normal -eq 'assets/orbs/b.png') -and ($built.Settings['images.iconSize'] -eq 36) -and ($mCfg.windhawk.mods.Count -eq 1)
Add-ZKTestResult 'Unit' 'SelectionEngine.psm1 (orbs array/dict y mods sin WPF)' $(if ($okSel) { 'PASS' } else { 'FAIL' }) "iconSize=$($built.Settings['images.iconSize']), mods=$($mCfg.windhawk.mods.Count)"

# 5. ArchiveSafe.psm1 (firma + extraccion segura + purga .exe)
$uDir = Join-Path $SandboxDir 'unit-arc'; $uSrc = Join-Path $uDir 'src'; $uDst = Join-Path $uDir 'dst'
New-Item -ItemType Directory -Force -Path $uSrc | Out-Null
[IO.File]::WriteAllBytes((Join-Path $uSrc 'sample.png'), (New-Object byte[] 128))
[IO.File]::WriteAllText((Join-Path $uSrc 'evil.exe'), 'MZ')
$uZip = Join-Path $uDir 'unit.zip'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($uSrc, $uZip)
$sigOk = Test-ZKArchiveSignature -Path $uZip
$exRes = Expand-ZKSafeArchive -ArchivePath $uZip -DestDir $uDst
Add-ZKTestResult 'Unit' 'ArchiveSafe.psm1 (firma .zip y lista blanca)' $(if ($sigOk -and $exRes.KeptFiles.Count -eq 1 -and $exRes.PurgedCount -ge 1) { 'PASS' } else { 'FAIL' }) "sig=$sigOk, kept=$($exRes.KeptFiles.Count), purged=$($exRes.PurgedCount)"

# 6. Validador XAML de Windhawk Stylers (reparacion de los 9 temas P4 sin quitar efectos)
$whp = Resolve-ZKWindhawkPaths -Root $Root
$stSrc = Join-Path $whp.ModsSourceDir 'windows-11-settings-styler.wh.cpp'
$ncSrc = Join-Path $whp.ModsSourceDir 'windows-11-notification-center-styler.wh.cpp'
if ((Test-Path -LiteralPath $stSrc) -and (Test-Path -LiteralPath $ncSrc)) {
    $badXaml = @()
    foreach ($pair in @(@('windows-11-notification-center-styler', 'Densy'), @('windows-11-notification-center-styler', 'WindowGlass'), @('windows-11-settings-styler', 'Translucent_Settings11'), @('windows-11-settings-styler', 'WindowGlass'), @('windows-11-settings-styler', 'StoreFrame11'))) {
        $fixed = Resolve-ZKFixedStylerTheme -Id $pair[0] -Settings ([ordered]@{ theme = $pair[1] })
        $txt = (@($fixed.Values) | ForEach-Object { [string]$_ }) -join "`n"
        if ($fixed['theme'] -ne '' -or $txt -match '(?m)^(Heigt=|Background\s*=\s*$|Visibility=Hidden$)' -or $txt -match '\$\$Frosted') { $badXaml += "$($pair[0])/$($pair[1])" }
    }
    Add-ZKTestResult 'Unit' 'Validador XAML Stylers (Heigt, Visibility=Hidden, $$, BgBorder)' $(if ($badXaml.Count -eq 0) { 'PASS' } else { 'FAIL' }) $(if ($badXaml.Count -eq 0) { '5/5 temas reparados sin defectos XAML' } else { $badXaml -join ', ' })
} else {
    Add-ZKTestResult 'Unit' 'Validador XAML Stylers (ModsSource local)' 'PENDIENTE-1A1' 'ModsSource de Windhawk no presente en este entorno'
}

# 7. Sin quitar el efecto (02/12/2026): instalador de Windows/MediaCreationTool en nivel 3 y Rufus en nivel 1 (cristal
#    completo), dialogos #32770 sin degradar (zk15) y tinte minimo B0 (>= 4,5:1 con un fondo blanco detras)
$gr = Get-ZKGlassRules $null
$ts = Get-ZKTranslucentSettings -Type 'acrylicblur'
$okRules = ($gr.TextFix -contains 'mediacreationtool*.exe') -and ($gr.TextFix -contains 'setuphost.exe') -and
           ($gr.Untouched -notcontains 'mediacreationtool*.exe') -and ($gr.NoGlass -notcontains 'rufus*.exe') -and ($ts['ZkUntouchedApps'] -notmatch 'mediacreationtool|setup')
$okTint = ($ts['BackgroundEffects.AccentBlurBehind'] -eq 'B0232323') -and ((ConvertTo-ZKLegibleGlassTint '3A232323') -eq 'B0232323') -and ((ConvertTo-ZKLegibleGlassTint 'C0102030') -eq 'C0102030')
$twSrcPath = Join-Path $whp.ModsSourceDir 'translucent-windows.wh.cpp'
$okPatch = $true
if (Test-Path -LiteralPath $twSrcPath) {
    $patchedTw = ConvertTo-ZKPatchedTranslucentSource -Source ([IO.File]::ReadAllText($twSrcPath))
    $okPatch = [bool]$patchedTw -and $patchedTw.Contains('ZK-PATCH text-contrast v16') -and $patchedTw.Contains('ZkUntouchedApps') -and -not $patchedTw.Contains('ZkIsClassicDialog') -and
               $patchedTw.Contains('(iStateId == ETS_HOT) ? MyD2D1Color(160, 160, 160, 160) : MyD2D1Color(128, 128, 128, 128);   // ZK-PATCH control-edge')
}
Add-ZKTestResult 'Unit' 'Cristal conservado: instalador/MCT nivel 3, Rufus nivel 1, #32770 sin degradar, tinte >= B0 (zk16)' $(if ($okRules -and $okTint -and $okPatch) { 'PASS' } else { 'FAIL' }) "rules=$okRules, tint=$okTint, zk16=$okPatch"

# 8. Recompilacion por contenido (10/12/2026): el instalador compara el SHA-256 del codigo, no solo "@version zkNN".
#    Mismo texto de version con distinto codigo -> hash distinto; CRLF/LF y espacios finales -> mismo hash.
$hA = Get-ZKSourceHash "// @version 1.8.2-zk16`nBORDE 96`n"
$hB = Get-ZKSourceHash "// @version 1.8.2-zk16`nBORDE 128`n"
$hC = Get-ZKSourceHash "// @version 1.8.2-zk16`r`nBORDE 96`r`n"
$okHash = ($hA -ne $hB) -and ($hA -eq $hC) -and ($hA -match '^[0-9a-f]{64}$')
Add-ZKTestResult 'Unit' 'Instalador del cristal: recompila por SHA-256 del codigo (no solo por version)' $(if ($okHash) { 'PASS' } else { 'FAIL' }) "distinto=$($hA -ne $hB), crlf=$($hA -eq $hC)"

# 9. BUG-003 (07/12/2026): un tema de la barra no puede dejar Windows sin boton Inicio ni iconos de apps. Regla por
#    elemento (no por nombre): fuera TaskbarToStatusbar y los que ocultan Inicio entero; los que solo cambian el logo, dentro.
$tbSrc = Join-Path $env:ProgramData 'Windhawk\ModsSource\windows-11-taskbar-styler.wh.cpp'
if (Test-Path -LiteralPath $tbSrc) {
    $tbCard = { param($th) [pscustomobject]@{ id = $th; name = $th; apply = [pscustomobject]@{ type = 'windhawk'; mod = 'windows-11-taskbar-styler'; settings = [pscustomobject]@{ theme = $th } } } }
    $tbOut = @('TaskbarToStatusbar', 'RosePine' | Where-Object { Test-ZKCatalogItemValid -Item (& $tbCard $_) -SectionKey 'taskbar' })
    $tbIn  = @('WinXP', 'Windows7' | Where-Object { -not (Test-ZKCatalogItemValid -Item (& $tbCard $_) -SectionKey 'taskbar') })
    Add-ZKTestResult 'Unit' 'Barra de tareas: sin temas que oculten Inicio o los iconos (BUG-003)' $(if (-not $tbOut.Count -and -not $tbIn.Count) { 'PASS' } else { 'FAIL' }) "aceptados por error: $($tbOut -join ',') · rechazados por error: $($tbIn -join ',')"
} else {
    Add-ZKTestResult 'Unit' 'Barra de tareas: sin temas que oculten Inicio o los iconos (BUG-003)' 'PENDIENTE-1A1' 'codigo de windows-11-taskbar-styler no instalado'
}

# 10. BUG-003 en la capa de aplicacion: un perfil antiguo o un archivo importado tampoco puede dejar la barra sin Inicio
#     ni iconos (Set-WindhawkMod -> ConvertTo-ZKSafeTaskbarSettings): tema peligroso -> sin tema; estilo propio que
#     oculta el panel de iconos -> descartado; tema y estilos legitimos intactos.
if (Test-Path -LiteralPath $tbSrc) {
    $sA = ConvertTo-ZKSafeTaskbarSettings ([ordered]@{ theme = 'TaskbarToStatusbar'; 'controlStyles[0].target' = 'Taskbar.TaskbarFrame'; 'controlStyles[0].styles[0]' = 'Background=Red' }) 6>$null
    $sB = ConvertTo-ZKSafeTaskbarSettings ([ordered]@{ theme = 'WinXP' }) 6>$null
    $sC = ConvertTo-ZKSafeTaskbarSettings ([ordered]@{ 'controlStyles[0].target' = 'Grid#IconPanel'; 'controlStyles[0].styles[0]' = 'Visibility = Collapsed'; 'controlStyles[0].styles[1]' = 'Opacity=0.9' }) 6>$null
    $sD = ConvertTo-ZKSafeTaskbarSettings ([ordered]@{ 'controlStyles[0].target' = 'Taskbar.ExperienceToggleButton#LaunchListButton[AutomationProperties.AutomationId=StartButton] > Taskbar.TaskListButtonPanel > Grid'; 'controlStyles[0].styles[0]' = 'Visibility=Collapsed' }) 6>$null
    $okProf = ($sA['theme'] -eq '') -and ($sA['controlStyles[0].styles[0]'] -eq 'Background=Red') -and ($sB['theme'] -eq 'WinXP') -and
              (-not $sC.Contains('controlStyles[0].styles[0]')) -and ($sC['controlStyles[0].styles[1]'] -eq 'Opacity=0.9') -and $sD.Contains('controlStyles[0].styles[0]')
    Add-ZKTestResult 'Unit' 'Perfiles importados: la barra conserva Inicio e iconos (BUG-003)' $(if ($okProf) { 'PASS' } else { 'FAIL' }) "tema=$($sA['theme'] -eq ''), legitimo=$($sB['theme'] -eq 'WinXP'), estiloPropio=$(-not $sC.Contains('controlStyles[0].styles[0]')), parteInterna=$($sD.Contains('controlStyles[0].styles[0]'))"
} else {
    Add-ZKTestResult 'Unit' 'Perfiles importados: la barra conserva Inicio e iconos (BUG-003)' 'PENDIENTE-1A1' 'codigo de windows-11-taskbar-styler no instalado'
}

# 11. C-1: la vista previa del Asistente IA. En PowerShell 5.1.26100 @() sobre una List[object] lanza «Los tipos de
#     argumentos no coinciden». Se ejecuta el bucle REAL de Update-Preview (sacado del AST de Wizard.ps1) con el tipo
#     real de $State.SearchSeeds vacio, con 1 y con 3 semillas, y se vigila que no vuelva ningun @($State.SearchSeeds).
$wizPath = Join-Path $Root 'Wizard.ps1'
$wizAst = [Management.Automation.Language.Parser]::ParseFile($wizPath, [ref]$null, [ref]$null)
$upFn = $wizAst.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Update-Preview' }, $true)
$seedLoop = if ($upFn) { $upFn.Body.Find({ param($a) $a -is [Management.Automation.Language.ForEachStatementAst] -and $a.Condition.Extent.Text -match 'SearchSeeds' }, $true) }
$c1Res = @()
if ($seedLoop) {
    foreach ($n in 0, 1, 3) {
        $c1Res += & {
            $State = @{ SearchSeeds = New-Object System.Collections.Generic.List[object] }
            for ($i = 1; $i -le $n; $i++) { $State.SearchSeeds.Add([pscustomobject]@{ StepKey = "paso$i"; Id = "id$i" }) }
            $ov = @{}
            function Get-AsstHitCard($Seed) { [pscustomobject]@{ Name = "tarjeta $($Seed.Id)" } }
            try { . ([scriptblock]::Create($seedLoop.Extent.Text)); "$n=$(if ($ov.Count -eq $n) { 'ok' } else { "mal($($ov.Count))" })" } catch { "$n=error($($_.Exception.Message))" }
        }
    }
}
$c1Arroba = @(Select-String -LiteralPath $wizPath -Pattern '@\(\s*\$State\.SearchSeeds\s*\)').Count
$okC1 = $seedLoop -and (@($c1Res | Where-Object { $_ -notmatch '=ok$' }).Count -eq 0) -and $c1Arroba -eq 0
Add-ZKTestResult 'Unit' 'Asistente IA: la vista previa recorre las semillas (C-1, List[object] en PS 5.1)' $(if ($okC1) { 'PASS' } else { 'FAIL' }) "bucle=$([bool]$seedLoop) $($c1Res -join ' ') @()=$c1Arroba"
# 12. V2-003: -Snapshot retirado y Wizard.ps1 rechaza argumentos desconocidos. AST: ni parametro Snapshot en param() ni
#     ninguna variable $Snapshot (el texto "-Snapshot" del mensaje de error es una cadena, no cuenta). Proceso aparte:
#     -SelfTest -Snapshot <carpeta> debe salir con 1, nombrar -Snapshot y no crear la carpeta.
$v3Ast = [Management.Automation.Language.Parser]::ParseFile($wizPath, [ref]$null, [ref]$null)
$v3Params = @($v3Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
$v3Vars = @($v3Ast.FindAll({ param($a) $a -is [Management.Automation.Language.VariableExpressionAst] -and $a.VariablePath.UserPath -eq 'Snapshot' }, $true))
$v3Dir = Join-Path $SandboxDir ('snapshot-probe-' + [guid]::NewGuid().ToString('N'))
$v3Out = Join-Path $SandboxDir 'snapshot-probe.out.txt'; $v3Err = Join-Path $SandboxDir 'snapshot-probe.err.txt'
$v3Proc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$wizPath`"", '-SelfTest', '-Snapshot', "`"$v3Dir`"") -NoNewWindow -PassThru -RedirectStandardOutput $v3Out -RedirectStandardError $v3Err
$null = $v3Proc.Handle   # sin leer Handle al arrancar, ExitCode queda vacio con -PassThru sin -Wait (PS 5.1)
$v3Done = $v3Proc.WaitForExit(60000)
if (-not $v3Done) { try { $v3Proc.Kill() } catch { } }
$v3Text = ((@($v3Out, $v3Err) | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-Content -LiteralPath $_ -Raw -Encoding UTF8 }) -join "`n")
$v3Code = if ($v3Done) { $v3Proc.ExitCode } else { 'timeout' }
$okV3 = ($v3Params -notcontains 'Snapshot') -and $v3Vars.Count -eq 0 -and $v3Done -and $v3Code -eq 1 -and $v3Text -match '-Snapshot' -and -not (Test-Path -LiteralPath $v3Dir)
Add-ZKTestResult 'Unit' 'Wizard.ps1 sin -Snapshot y rechaza argumentos desconocidos (V2-003)' $(if ($okV3) { 'PASS' } else { 'FAIL' }) "param=[$($v3Params -join ',')] `$Snapshot=$($v3Vars.Count) ExitCode=$v3Code mensaje=$([bool]($v3Text -match '-Snapshot')) carpeta=$(Test-Path -LiteralPath $v3Dir)"
# 13. V2-006: interfaz de la lista blanca del cristal (compat.glassApps). Set-AppGlassLevel (sacado del AST de Wizard.ps1)
#     acepta 'glass' y deja cada programa en una sola lista; Get-ZKGlassRules respeta glassApps (también vacía);
#     Select-NoGlassApps guarda glassApps y no la borra; su alto cabe en un área de trabajo de 820x540.
$v6Ast = [Management.Automation.Language.Parser]::ParseFile($wizPath, [ref]$null, [ref]$null)
$v6Fn = @{}
foreach ($nm in 'Set-AppGlassLevel', 'Select-NoGlassApps', 'Get-ZKFitDialogHeight') {
    $v6Fn[$nm] = $v6Ast.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $nm }, $true)
}
$v6Set = @($v6Fn['Set-AppGlassLevel'].Body.ParamBlock.Parameters + $v6Fn['Set-AppGlassLevel'].Parameters | Where-Object { $_ } |
    ForEach-Object { $_.Attributes } | Where-Object { $_.TypeName.Name -eq 'ValidateSet' } | ForEach-Object { $_.PositionalArguments.Value })
$v6Lvl = & {
    $State = @{ Dirty = $false; Config = [ordered]@{ compat = [ordered]@{ noGlassApps = @('foo.exe', 'mmc.exe'); untouchedApps = @('bar.exe') }; wizard = @{ selections = @{} } } }
    $StepByKey = @{}
    function Find-Item { $null }; function Set-Selection { }; function Update-StepList { }; function Update-ApplyButton { }
    . ([scriptblock]::Create($v6Fn['Set-AppGlassLevel'].Extent.Text))
    Set-AppGlassLevel 'foo.exe' 'glass'; Set-AppGlassLevel 'bar.exe' 'glass'; Set-AppGlassLevel 'explorer.exe' 'noGlass'
    $c = $State.Config.compat; $ru = Get-ZKGlassRules $c
    $all = @($c.glassApps) + @($c.noGlassApps) + @($c.textFixApps) + @($c.untouchedApps)
    [pscustomobject]@{ Ok = ($c.glassApps -contains 'foo.exe') -and ($c.glassApps -contains 'bar.exe') -and ($c.glassApps -notcontains 'explorer.exe') -and
            ($c.noGlassApps -notcontains 'foo.exe') -and ($c.untouchedApps -notcontains 'bar.exe') -and ($c.noGlassApps -contains 'explorer.exe') -and
            ($ru.Glass -contains 'foo.exe') -and (@($all | Select-Object -Unique).Count -eq $all.Count) -and $State.Dirty
        Txt = "G=[$($c.glassApps -join ',')] N=[$($c.noGlassApps -join ',')]" }
}
$v6Rules = (((Get-ZKGlassRules ([ordered]@{ glassApps = @('a.exe', 'explorer.exe'); noGlassApps = @('explorer.exe') })).Glass -join ';') -eq 'a.exe') -and
           (@((Get-ZKGlassRules ([ordered]@{ glassApps = @() })).Glass).Count -eq 0) -and
           (((Get-ZKGlassRules $null).Glass -join ';') -eq 'explorer.exe;SystemSettings.exe;ApplicationFrameHost.exe')
$v6Body = if ($v6Fn['Select-NoGlassApps']) { $v6Fn['Select-NoGlassApps'].Extent.Text } else { '' }
$v6Static = ($v6Body -match '\$State\.Config\.compat\.glassApps\s*=\s*@\(\$dlg\.Tag\.G\)') -and ($v6Body -notmatch "Remove\(\s*'glassApps'|'glassApps'\s*,\s*'plainApps'") -and
            ($v6Body -match 'Get-ZKFitDialogHeight') -and ($v6Body -match 'ScrollViewer')
$v6H = & { . ([scriptblock]::Create($v6Fn['Get-ZKFitDialogHeight'].Extent.Text)); Get-ZKFitDialogHeight 780 540 }
$okV6 = ($v6Set -contains 'glass') -and $v6Lvl.Ok -and $v6Rules -and $v6Static -and $v6H -le 540
Add-ZKTestResult 'Unit' 'Lista blanca del cristal editable: 4 niveles y alto adaptable (V2-006)' $(if ($okV6) { 'PASS' } else { 'FAIL' }) "ValidateSet=[$($v6Set -join ',')] niveles=$($v6Lvl.Ok) ($($v6Lvl.Txt)) reglas=$v6Rules estatico=$v6Static alto820x540=$v6H"
