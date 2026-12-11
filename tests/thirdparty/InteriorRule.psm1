# InteriorRule.psm1 - BUG-009: decide si la bateria de terceros puede medir el interior de una ventana con el telon
# negro/blanco. La medida compara la misma zona sobre los dos fondos: solo sirve si el efecto MEZCLA lo que hay detras.
#   acrylicblur / acrylicsystem : mezclan el fondo -> se mide ('cristal' y 'opaco').
#   mica / mica_tabbed / none   : no lo mezclan (Mica tine con el fondo de escritorio) -> la diferencia es 0 con cristal
#                                 y sin el: NO-APLICA con motivo, en los dos sentidos.
#   GlassSource 'familia'       : el cristal es el desenfoque propio de la familia (#32770, Tk oscuro), no el efecto
#                                 elegido -> se mide siempre.
#   efecto desconocido/no leido : PENDIENTE-1A1 (nunca PASS por suposicion).
# Funcion pura: sin E/S. La usan Invoke-ZKThirdPartyGlass.ps1 y TEST 21 del SelfTest.

$script:MixingEffects    = @('acrylicblur', 'acrylicsystem')
$script:NonMixingEffects = @('mica', 'mica_tabbed', 'none')

function Get-ZKInteriorMeasureMode {
    param(
        [AllowEmptyString()][string]$Effect,
        [Parameter(Mandatory)][ValidateSet('cristal', 'opaco')][string]$Expected,
        [ValidateSet('efecto', 'familia')][string]$GlassSource = 'efecto'
    )
    if ($GlassSource -eq 'familia') {
        return [pscustomobject]@{ Mode = 'MEDIR'; Reason = 'cristal propio de la familia: no depende del efecto elegido' }
    }
    if ($Effect -in $script:MixingEffects) {
        return [pscustomobject]@{ Mode = 'MEDIR'; Reason = "$Effect mezcla el fondo de detras" }
    }
    if ($Effect -in $script:NonMixingEffects) {
        $why = if ($Effect -eq 'none') { 'sin efecto de fondo' } else { "$Effect tine con el fondo de escritorio y no mezcla las ventanas de detras" }
        return [pscustomobject]@{ Mode = 'NO-APLICA'; Reason = "$($why): el telon negro/blanco no puede medir el interior $Expected (BUG-009)" }
    }
    $shown = if ($Effect) { "'$Effect'" } else { 'no leido' }
    [pscustomobject]@{ Mode = 'PENDIENTE-1A1'; Reason = "efecto activo $shown`: no se sabe si el telon puede medir el interior" }
}

# V2-010: segunda fuente del efecto. DWMWA_SYSTEMBACKDROP_TYPE (atributo 38) que deja el mod en la ventana, medido el
# 11/12/2026 en control-panel (explorer.exe, lista blanca, build 26300): 2 corridas por efecto, lecturas a 2 s y 5 s,
# sin variacion. acrylicblur -> 0 AUTO (el gancho lo fuerza: el cristal va por SetWindowCompositionAttribute);
# acrylicsystem -> 3; mica -> 2; mica_tabbed -> 4. Mod desactivado -> 3 (linea base nativa del Explorador), asi que
# acrylicsystem no se distingue de ella. Solo se cruza en la ruta medida (interior 'cristal' por 'efecto'): las ventanas
# de solo marco ('opaco') pasan por otra ruta del mod (ZkCaptionOnlyEffects, p. ej. acrylicblur -> 3) sin medir.
$script:BackdropByEffect = @{ acrylicblur = 0; acrylicsystem = 3; mica = 2; mica_tabbed = 4 }
$script:NativeBackdrop = 3
$script:BackdropNames = @{ 0 = 'AUTO'; 1 = 'NONE'; 2 = 'MAINWINDOW'; 3 = 'TRANSIENTWINDOW'; 4 = 'TABBEDWINDOW' }

function Test-ZKBackdropAgreement {
    <# Cruza el efecto leido de Windhawk con el atributo 38 de la ventana. Funcion pura: COINCIDE, DISCREPA o SIN-DATO,
       siempre con motivo. Solo DISCREPA cambia el veredicto (la bateria lo pasa a PENDIENTE-1A1). #>
    param(
        [AllowEmptyString()][string]$Effect,
        [int]$BackdropType = -1,
        [int]$HResult = 0,
        [ValidateSet('cristal', 'opaco')][string]$Expected = 'cristal',
        [ValidateSet('efecto', 'familia')][string]$GlassSource = 'efecto'
    )
    $name = { param([int]$v) if ($script:BackdropNames.ContainsKey($v)) { "$v $($script:BackdropNames[$v])" } else { "$v" } }
    if ($GlassSource -eq 'familia') {
        return [pscustomobject]@{ State = 'SIN-DATO'; Reason = 'cristal propio de la familia: el atributo 38 no depende del efecto elegido' }
    }
    if ($HResult -ne 0) {
        return [pscustomobject]@{ State = 'SIN-DATO'; Reason = ('DwmGetWindowAttribute(38) fallo (HRESULT 0x{0:X8})' -f $HResult) }
    }
    if ($Expected -eq 'opaco') {
        return [pscustomobject]@{ State = 'SIN-DATO'; Reason = "atributo 38 = $(& $name $BackdropType): ruta de solo marco sin mapa medido (V2-010)" }
    }
    if (-not $Effect -or -not $script:BackdropByEffect.ContainsKey($Effect)) {
        $shown = if ($Effect) { "'$Effect'" } else { 'no leido' }
        return [pscustomobject]@{ State = 'SIN-DATO'; Reason = "atributo 38 = $(& $name $BackdropType): efecto $shown sin valor medido" }
    }
    $want = $script:BackdropByEffect[$Effect]
    if ($BackdropType -eq $want) {
        $why = "atributo 38 = $(& $name $BackdropType), el esperado para $Effect"
        if ($want -eq $script:NativeBackdrop) { $why += ' (tambien es la linea base sin el mod: no prueba que lo aplicara)' }
        return [pscustomobject]@{ State = 'COINCIDE'; Reason = $why }
    }
    [pscustomobject]@{ State = 'DISCREPA'; Reason = "Windhawk dice $Effect (atributo 38 esperado $(& $name $want)) pero la ventana tiene $(& $name $BackdropType)" }
}

Export-ModuleMember -Function Get-ZKInteriorMeasureMode, Test-ZKBackdropAgreement
