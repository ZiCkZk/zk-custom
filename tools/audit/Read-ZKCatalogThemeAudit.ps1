<#
  Read-ZKCatalogThemeAudit.ps1 - analiza el registro DBWIN del barrido de temas de serie (Test-ZKCatalogThemes.ps1).
  Cada error "[WH] [mod] ... Error XXXXXXXX" entre "ZKROUND n INICIO" y "ZKROUND n FIN" se atribuye al tema que ese mod
  tenia en la ronda n. Un mismo error (mod + codigo + texto) que sale en mas de la mitad de las rondas no depende del
  tema: se informa aparte como ruido del mod y no marca ningun tema. Escribe catalog\generated\styler-xaml-errors.json
  (lo lee Wizard.ps1 para el aviso de la tarjeta) y un resumen legible en cache\selftest\p4\resumen.txt.
#>
param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent),
      [string]$Log = '', [switch]$NoWrite)
if (-not $Log) { $Log = Join-Path $Root 'cache\selftest\p4\barrido-dbwin.log' }
$rounds = @{}; $cur = -1; $errs = New-Object System.Collections.Generic.List[object]
foreach ($line in [IO.File]::ReadLines($Log)) {
    $txt = ($line -split "`t", 2)[-1]
    if ($txt -match '^ZKROUND (\d+) INICIO') { $cur = [int]$Matches[1]; $rounds[$cur] = @{}; continue }
    if ($txt -match '^ZKROUND (\d+) FIN') { $cur = -1; continue }
    if ($txt -match '^ZKROUND (\d+) (\S+?)=(.+)$') { $rounds[[int]$Matches[1]][$Matches[2]] = $Matches[3].Trim(); continue }
    if ($cur -ge 0 -and $txt -match '^\[WH\] \[([^\]]+)\] .*?Error ([0-9A-F]{8}):\s*(.*)$') {
        $sig = ($Matches[3] -replace '\[Line: \d+ Position: \d+\]', '').Trim()
        $errs.Add([pscustomobject]@{ Round = $cur; Mod = $Matches[1]; Code = $Matches[2]; Text = $Matches[3].Trim(); Sig = "$($Matches[1])|$($Matches[2])|$sig" })
    }
}
$nRounds = $rounds.Count
# Solo cuentan las rondas en las que el mod estrenaba tema: al acabarse su lista conserva el ultimo y repetiria sus errores
$errs = @($errs | Where-Object { $rounds.ContainsKey($_.Round) -and $rounds[$_.Round].ContainsKey($_.Mod) })
# Ruido del mod: misma firma en mas de la mitad de las rondas en las que ese mod tenia tema
$noise = @{}
foreach ($g in ($errs | Group-Object Sig)) {
    $mod = $g.Group[0].Mod
    $modRounds = @($rounds.Keys | Where-Object { $rounds[$_].ContainsKey($mod) }).Count
    $hit = @($g.Group | ForEach-Object Round | Select-Object -Unique).Count
    if ($modRounds -ge 4 -and $hit -gt ($modRounds / 2)) { $noise[$g.Name] = "$hit/$modRounds rondas" }
}
$bad = foreach ($g in ($errs | Where-Object { -not $noise.ContainsKey($_.Sig) } | Group-Object Round, Mod)) {
    $e0 = $g.Group[0]; $theme = $rounds[$e0.Round][$e0.Mod]
    if (-not $theme) { continue }
    [pscustomobject]@{ mod = $e0.Mod; theme = $theme; count = $g.Count
        samples = @($g.Group | Select-Object -ExpandProperty Text -Unique | Select-Object -First 3) }
}
$bad = @($bad | Sort-Object mod, theme)
$tested = @($rounds.Values | ForEach-Object { $_.Count } | Measure-Object -Sum).Sum
$sum = New-Object System.Collections.Generic.List[string]
$sum.Add("Rondas completas: $nRounds · temas probados: $tested · temas con errores XAML propios: $($bad.Count)")
foreach ($b in $bad) { $sum.Add("[XAML] $($b.mod) / $($b.theme): $($b.count) error(es) · $($b.samples[0])") }
foreach ($k in $noise.Keys) { $sum.Add("[RUIDO DEL MOD, no depende del tema] $k ($($noise[$k]))") }
$sum | Set-Content -LiteralPath (Join-Path $Root 'cache\selftest\p4\resumen.txt') -Encoding UTF8
if (-not $NoWrite) {
    $obj = [ordered]@{ generated = (Get-Date -Format 's'); rounds = $nRounds; tested = $tested; source = 'tools\audit\Test-ZKCatalogThemes.ps1'
        themes = $bad; modNoise = @($noise.Keys | ForEach-Object { [ordered]@{ signature = $_; frequency = $noise[$_] } }) }
    [IO.File]::WriteAllText((Join-Path $Root 'catalog\generated\styler-xaml-errors.json'), ($obj | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
}
$sum
