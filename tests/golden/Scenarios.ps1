# Scenarios.ps1 - Catalogo de vistas y estados que fotografia la regresion visual (Golden Images).
# Se carga con dot-source DENTRO de Wizard.ps1 (-SelfTest -Golden), asi que los bloques Setup/After/Teardown
# ven $State, $UI, $Steps, $Window y las funciones del asistente.
#
# Campos de un escenario:
#   Id        Nombre del archivo PNG (unico). Prefijo numerico = orden del menu lateral.
#   Step      Clave del paso ($Steps.Key) que se muestra con Show-Step.
#   Light     $true = ventana en modo claro (por defecto, oscuro).
#   Setup     Bloque que se ejecuta ANTES de Show-Step (estado previo: pestañas, opciones...).
#   After     Bloque que se ejecuta DESPUES de Show-Step (seleccionar tarjeta, escribir en el buscador...).
#   Teardown  Bloque que deja el estado como estaba (obligatorio si Setup/After cambian $State).
#   Sizes     Lista de nombres de $GoldenSizes; por defecto, todos.
#   MaskText  Regex: los textos (TextBlock o contenido de botón) que coincidan no se comparan (datos en vivo).
#
# Regla 5 (blindaje): cada bug repetido que se cierre añade aqui su escenario en «Regresiones», con su ID de BUGS_V1.md.

# Tamaños de ventana: el normal del asistente y el minimo permitido (donde se rompen antes los layouts)
$GoldenSizes = @(
    @{ Name = '1360x840'; Width = 1360; Height = 840 }
    @{ Name = '820x540';  Width = 820;  Height = 540 }
)

# Elementos cuyo contenido depende del equipo en vivo (build de Windows, version de Windhawk, pausa de VSThemes,
# mensajes de estado). Se enmascaran por nombre (x:Name) para que la mascara siga al layout.
$GoldenMaskElements = @('WhStatus', 'Status', 'SyncProgress')

# 1) Una vista por cada seccion del menu lateral (31), en su estado inicial
$GoldenScenarios = New-Object System.Collections.Generic.List[hashtable]
# Textos con datos en vivo del disco por vista (se enmascaran solo esos textos, el resto se compara)
$GoldenLiveText = @{
    deepclean = '\d+([.,]\d+)?\s*(B|KB|MB|GB)\b|\d+\s*(archivo|arch\.|entrada|tema|copia)'
}
for ($gi = 0; $gi -lt $Steps.Count; $gi++) {
    $gk = $Steps[$gi].Key
    $GoldenScenarios.Add(@{ Id = ('{0:00}-{1}' -f ($gi + 1), $gk); Step = $gk; MaskText = $GoldenLiveText[$gk] })
}

# 2) Estados alternativos de vistas
$GoldenScenarios.Add(@{
    Id = '13b-startmenu-art'; Step = 'startmenu'
    Setup    = { $State.StartMenuTab = 'art' }
    Teardown = { $State.StartMenuTab = 'design' }
})
$GoldenScenarios.Add(@{ Id = '02b-themes-light';  Step = 'themes';  Light = $true; Sizes = @('1360x840') })
$GoldenScenarios.Add(@{ Id = '04b-palette-light'; Step = 'palette'; Light = $true; Sizes = @('1360x840') })
$GoldenScenarios.Add(@{
    Id = '06b-wallpaper-search-empty'; Step = 'wallpaper'; Sizes = @('1360x840')
    After    = { $UI.Search.Text = 'zzzz-sin-resultados-zzzz' }
    Teardown = { $UI.Search.Text = '' }
})

# 3) Regresiones (regla 5): un escenario por bug repetido, con su ID
# Ejemplo:
# $GoldenScenarios.Add(@{
#     Id = 'R-BUG-001-clock-3-lineas'; Step = 'clock'; Sizes = @('820x540')
#     Setup    = { ... }
#     Teardown = { ... }
# })
