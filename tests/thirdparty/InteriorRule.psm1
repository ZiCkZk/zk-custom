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

Export-ModuleMember -Function Get-ZKInteriorMeasureMode
