<#
  Test-ModPatchCompile.ps1 - comprueba que el parche de ZK-Custom sobre Translucent Windows COMPILA (x64 y x86) con el
  compilador que trae Windhawk, en modo solo sintaxis: no instala, no escribe en Windhawk y no necesita administrador.
  Sale con 0 si compila en las dos arquitecturas (o si Windhawk no esta instalado: 0 con aviso).
#>
param([string]$Root = (Split-Path $PSScriptRoot -Parent), [string]$Source = (Join-Path $env:ProgramData 'Windhawk\ModsSource\translucent-windows.wh.cpp'))
$ErrorActionPreference = 'Continue'
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
$comp = Join-Path $env:ProgramFiles 'Windhawk\Compiler'
if (-not (Test-Path (Join-Path $comp 'bin\clang++.exe')) -or -not (Test-Path $Source)) { Write-Host '[--] Windhawk o el codigo del mod no estan instalados: compilacion omitida'; exit 0 }
$patched = ConvertTo-ZKPatchedTranslucentSource -Source ([IO.File]::ReadAllText($Source))
if (-not $patched) { Write-Host '[XX] El parche no encaja en esta version del mod (anclajes)'; exit 1 }
$dir = Join-Path $Root 'cache\selftest\modcompile'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$file = Join-Path $dir 'translucent-windows.zk.cpp'
[IO.File]::WriteAllText($file, $patched, (New-Object Text.UTF8Encoding($false)))
$opts = if ($patched -match '(?m)^//\s*@compilerOptions\s+(.+)$') { $Matches[1].Trim() -split '\s+' | Where-Object { $_ -notlike '-l*' } } else { @() }
$fail = 0
foreach ($target in 'x86_64-w64-mingw32', 'i686-w64-mingw32') {
    $args = @('-x', 'c++', '-std=c++23', '-target', $target, '-fsyntax-only', '-DUNICODE', '-D_UNICODE', '-DWINVER=0x0A00', '-D_WIN32_WINNT=0x0A00',
              '-D_WIN32_IE=0x0A00', '-DNTDDI_VERSION=0x0A000008', '-D__USE_MINGW_ANSI_STDIO=0', '-DWH_MOD', '-DWH_MOD_ID=L\"local@translucent-windows\"',
              '-DWH_MOD_VERSION=L\"zk\"', '-include', 'windhawk_api.h', "-I$comp\include", '-Wno-pragma-pack', '-Wno-pragma-system-header-outside-header') + @($opts) + @($file)
    $out = & (Join-Path $comp 'bin\clang++.exe') @args 2>&1 | Out-String
    $errs = @($out -split "`r?`n" | Where-Object { $_ -match ': error:' })
    if ($LASTEXITCODE -ne 0 -or $errs) { $fail++; Write-Host "[XX] $target : $($errs.Count) errores"; $errs | Select-Object -First 12 | ForEach-Object { Write-Host "     $_" } }
    else { Write-Host "[OK] $target : el parche compila" }
}
exit $(if ($fail) { 1 } else { 0 })
