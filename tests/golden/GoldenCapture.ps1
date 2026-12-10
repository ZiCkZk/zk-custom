# GoldenCapture.ps1 - Fotografia cada vista/estado del asistente para la regresion visual.
# NO se ejecuta solo: Wizard.ps1 lo carga con dot-source cuando recibe -SelfTest -Golden <carpeta>,
# despues de construir la ventana. Lo lanza tests\golden\Invoke-ZKGolden.ps1 en un proceso aparte.
#
# Determinismo:
#   - config.json fijo (tests\golden\fixture-config.json via -ConfigPath), nunca el del usuario.
#   - Tema de la ventana fijo (Get-WindowsPalette devuelve acento #4CC2FF en modo Golden).
#   - Ventana fuera de pantalla, tamaño fijo y RenderTargetBitmap a 96 ppp (no depende del monitor ni del DPI).
#   - Se espera a que dos fotogramas seguidos sean identicos. Si una vista no se queda quieta (animaciones),
#     los pixeles que se mueven se guardan como <id>.volatile.png y la comparacion los ignora.
#   - Elementos con datos del equipo en vivo ($GoldenMaskElements) se enmascaran por nombre.

# C-7: Golden nunca pinta los perfiles reales del usuario (cambian al usar la app y rompian 01-profiles)
if ($ProfileDir -ne (Join-Path $Root 'tests\golden\fixture-profiles')) { throw "C-7: Golden tiene que leer los perfiles congelados de tests\golden\fixture-profiles, no '$ProfileDir'." }
Add-Type -Path (Join-Path $Root 'tests\golden\GoldenPixels.cs') -ReferencedAssemblies System.Drawing
. (Join-Path $Root 'tests\golden\Scenarios.ps1')

$goldenOnly = @(([string]$env:ZK_GOLDEN_ONLY).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$goldenManifest = New-Object System.Collections.Generic.List[object]
New-Item -ItemType Directory -Force -Path $Golden | Out-Null

function Invoke-GoldenPump([int]$Milliseconds) {
    $until = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
    do {
        $Window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
        Start-Sleep -Milliseconds 25
    } while ([DateTime]::UtcNow -lt $until)
}

# Se fotografia el contenido raiz (area cliente): la Window incluye el hueco del marco no-cliente en blanco
function Get-GoldenTarget { if ($Window.Content -is [Windows.FrameworkElement]) { $Window.Content } else { $Window } }

function Get-GoldenFrame {
    $target = Get-GoldenTarget
    $w = [int][Math]::Round($target.ActualWidth); $h = [int][Math]::Round($target.ActualHeight)
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($target)
    $px = New-Object int[] ($w * $h)
    $rtb.CopyPixels($px, $w * 4, 0)
    @{ Bitmap = $rtb; Px = $px; W = $w; H = $h }
}

function Save-GoldenPng($frame, [string]$path) {
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($frame.Bitmap))
    $fs = [IO.File]::Create($path)
    try { $enc.Save($fs) } finally { $fs.Dispose() }
}

function Add-GoldenRectMask([bool[]]$mask, [int]$w, [int]$h, $el) {
    $pt = $el.TransformToAncestor((Get-GoldenTarget)).Transform((New-Object Windows.Point 0, 0))
    [ZKGolden.Pixels]::MarkRect($mask, $w, $h, [int][Math]::Floor($pt.X) - 2, [int][Math]::Floor($pt.Y) - 2,
        [int][Math]::Ceiling($el.ActualWidth) + 4, [int][Math]::Ceiling($el.ActualHeight) + 4)
}

# Enmascara textos con datos en vivo (tamaños de disco, contadores...) segun la regex MaskText del escenario
function Add-GoldenTextMasks([bool[]]$mask, [int]$w, [int]$h, [string]$pattern) {
    if (-not $pattern) { return 0 }
    $n = 0
    $stack = New-Object System.Collections.Generic.Stack[object]
    $stack.Push((Get-GoldenTarget))
    while ($stack.Count) {
        $v = $stack.Pop()
        $txt = $null
        if ($v -is [Windows.Controls.TextBlock]) { $txt = $v.Text }
        elseif ($v -is [Windows.Controls.ContentControl] -and $v.Content -is [string]) { $txt = $v.Content }
        if ($txt -and $v.IsVisible -and $v.ActualWidth -gt 0 -and $txt -match $pattern) {
            # Un boton con datos en vivo cambia de ancho y desplaza a sus vecinos: se enmascara su fila entera
            $target = $v
            if ($v -is [Windows.Controls.Primitives.ButtonBase]) {
                $parent = [Windows.Media.VisualTreeHelper]::GetParent($v)
                if ($parent -is [Windows.Controls.Panel]) { $target = $parent }
            }
            try { Add-GoldenRectMask $mask $w $h $target; $n++ } catch { }
            continue
        }
        $count = [Windows.Media.VisualTreeHelper]::GetChildrenCount($v)
        for ($k = 0; $k -lt $count; $k++) { $stack.Push([Windows.Media.VisualTreeHelper]::GetChild($v, $k)) }
    }
    $n
}

function Add-GoldenElementMasks([bool[]]$mask, [int]$w, [int]$h) {
    foreach ($name in $GoldenMaskElements) {
        $el = $Window.FindName($name)
        if (-not $el -or -not $el.IsVisible -or $el.ActualWidth -le 0) { continue }
        try {
            $pt = $el.TransformToAncestor((Get-GoldenTarget)).Transform((New-Object Windows.Point 0, 0))
            [ZKGolden.Pixels]::MarkRect($mask, $w, $h, [int][Math]::Floor($pt.X) - 2, [int][Math]::Floor($pt.Y) - 2,
                [int][Math]::Ceiling($el.ActualWidth) + 4, [int][Math]::Ceiling($el.ActualHeight) + 4)
        } catch { }
    }
}

# Espera a que la vista se quede quieta. Devuelve el ultimo fotograma y la mascara de pixeles volatiles.
function Wait-GoldenStable {
    $settleMs = 700; $stepMs = 250; $maxFrames = 16; $tailFrames = 6
    Invoke-GoldenPump $settleMs
    $frames = New-Object System.Collections.Generic.List[object]
    $prev = Get-GoldenFrame; $frames.Add($prev)
    $equalRun = 0
    for ($f = 0; $f -lt $maxFrames; $f++) {
        Invoke-GoldenPump $stepMs
        $cur = Get-GoldenFrame; $frames.Add($cur)
        if ($frames.Count -gt ($tailFrames + 1)) { $frames.RemoveAt(0) }
        if ([ZKGolden.Pixels]::CountDiff($prev.Px, $cur.Px, 0) -eq 0) { $equalRun++; if ($equalRun -ge 2) { break } } else { $equalRun = 0 }
        $prev = $cur
    }
    $mask = New-Object bool[] ($prev.W * $prev.H)
    $volatile = 0
    if ($equalRun -lt 2) {
        # Nunca se quedo quieta: solo cuentan como volatiles los pixeles que cambian en el tramo final
        for ($k = 1; $k -lt $frames.Count; $k++) {
            if ($frames[$k].Px.Length -eq $frames[$k - 1].Px.Length) { [void][ZKGolden.Pixels]::MarkDiff($frames[$k - 1].Px, $frames[$k].Px, 0, $mask) }
        }
        $volatile = [ZKGolden.Pixels]::CountMask($mask)
    }
    @{ Frame = $prev; Mask = $mask; Stable = ($equalRun -ge 2); Volatile = $volatile }
}

$goldenStepKeys = @($Steps | ForEach-Object { $_.Key })

# Aislamiento entre escenarios: algunas vistas escriben en la configuracion solo con abrirlas (p. ej. Reloj crea
# su constructor por defecto). Cada escenario parte del estado inicial, asi el resultado no depende del orden.
$goldenCfgJson = ConvertTo-Json $State.Config -Depth 40 -Compress
$goldenPending = @($State.Pending)
$goldenScalars = @{}
foreach ($k in @($State.Keys)) {
    $v = $State[$k]
    if ($null -eq $v -or $v -is [ValueType] -or $v -is [string]) { $goldenScalars[$k] = $v }
}
function Test-GoldenConfigChanged { (ConvertTo-Json $State.Config -Depth 40 -Compress) -ne $goldenCfgJson }
function Reset-GoldenState([bool]$ConfigChanged) {
    foreach ($k in @($goldenScalars.Keys)) { $State[$k] = $goldenScalars[$k] }
    $State.Pending.Clear(); foreach ($p in $goldenPending) { [void]$State.Pending.Add($p) }
    if ($State.SectionSearchText -is [System.Collections.IDictionary]) { $State.SectionSearchText.Clear() }
    if ($ConfigChanged) {
        # Solo si la vista anterior toco la configuracion: reconstruir tarjetas es lo mas caro
        $State.Config = ConvertTo-Plain ($goldenCfgJson | ConvertFrom-Json)
        $State.AllItems.Clear()
    }
    Update-StepList
}
$goldenCfgDirty = $false

$Window.ShowActivated = $false
$Window.ShowInTaskbar = $false
$Window.WindowStartupLocation = 'Manual'
$Window.WindowState = 'Normal'
$Window.Left = [Windows.SystemParameters]::VirtualScreenLeft - 3200
$Window.Top = 0
$Window.Show()

try {
    foreach ($size in $GoldenSizes) {
        $sizeDir = Join-Path $Golden $size.Name
        New-Item -ItemType Directory -Force -Path $sizeDir | Out-Null
        $Window.Width = $size.Width; $Window.Height = $size.Height
        Invoke-GoldenPump 300

        foreach ($sc in $GoldenScenarios) {
            if ($sc.Sizes -and $size.Name -notin $sc.Sizes) { continue }
            $fullId = "$($size.Name)/$($sc.Id)"
            if ($goldenOnly.Count -and -not ($goldenOnly | Where-Object { $fullId -like $_ -or $sc.Id -like $_ })) { continue }
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $entry = [ordered]@{ id = $sc.Id; size = $size.Name; stable = $false; volatilePixels = 0; maskedPixels = 0; ms = 0; error = $null; status = ''; mutatesConfig = $false }
            try {
                $idx = [array]::IndexOf($goldenStepKeys, $sc.Step)
                if ($idx -lt 0) { throw "Paso desconocido: $($sc.Step)" }
                Reset-GoldenState $goldenCfgDirty
                $goldenCfgDirty = $false
                $script:ZKGoldenLight = [bool]$sc.Light
                Update-UiTheme
                $UI.Status.Text = ''   # asi el estado registrado pertenece a esta vista (la zona esta enmascarada)
                if ($sc.Setup) { . $sc.Setup }
                Show-Step $idx
                if ($sc.After) { . $sc.After }
                $res = Wait-GoldenStable
                $fr = $res.Frame
                Add-GoldenElementMasks $res.Mask $fr.W $fr.H
                [void](Add-GoldenTextMasks $res.Mask $fr.W $fr.H ([string]$sc.MaskText))
                $png = Join-Path $sizeDir "$($sc.Id).png"
                $volPath = Join-Path $sizeDir "$($sc.Id).volatile.png"
                Save-GoldenPng $fr $png
                [ZKGolden.Pixels]::SaveMask($res.Mask, $fr.W, $fr.H, $volPath)
                $entry.stable = $res.Stable
                $entry.volatilePixels = $res.Volatile
                $entry.maskedPixels = [ZKGolden.Pixels]::CountMask($res.Mask)
                $entry.status = [string]$UI.Status.Text
            } catch {
                $entry.error = "$($_.Exception.Message) [$($_.InvocationInfo.ScriptName | Split-Path -Leaf):$($_.InvocationInfo.ScriptLineNumber)]"
            } finally {
                if ($sc.Teardown) { try { . $sc.Teardown } catch { if (-not $entry.error) { $entry.error = "Teardown: $($_.Exception.Message)" } } }
                $script:ZKGoldenLight = $false
                $goldenCfgDirty = Test-GoldenConfigChanged
                $entry.mutatesConfig = $goldenCfgDirty   # la vista cambio la configuracion solo con abrirla
                $entry.ms = $sw.ElapsedMilliseconds
                $goldenManifest.Add([pscustomobject]$entry)
                $tag = if ($entry.error) { 'ERROR' } elseif ($entry.stable) { 'OK' } else { "VOLATIL $($entry.volatilePixels)px" }
                if ($entry.mutatesConfig) { $tag += ' +CFG' }
                Write-Host ('  [{0,-14}] {1}  ({2} ms){3}' -f $tag, $fullId, $entry.ms, $(if ($entry.error) { "  $($entry.error)" } else { '' }))
            }
        }
    }
} finally {
    $json = ConvertTo-Json -InputObject ([object[]]$goldenManifest.ToArray()) -Depth 4
    [IO.File]::WriteAllText((Join-Path $Golden 'capture.json'), [string]$json, (New-Object Text.UTF8Encoding($false)))
    $State.Dirty = $false; $State.Pending.Clear()
    $Window.Close()
}
