# Core.psm1 - utilidades compartidas por todos los modulos de ZK-Custom

$script:Ctx = @{ Root = $null; BackupDir = $null; CacheDir = $null; DryRun = $false; InteractiveUser = $null; UserAppData = $env:APPDATA; UserLocalAppData = $env:LOCALAPPDATA }
$script:BackedUp = New-Object System.Collections.Generic.HashSet[string]
# Extensiones que jamas se conservan de un paquete descargado (lista comun para todos los extractores)
$script:ZKForbiddenExt = @('.exe', '.dll', '.msstyles', '.msi', '.bat', '.cmd', '.vbs', '.js', '.ps1', '.scr', '.com', '.hta', '.lnk', '.jar', '.reg')
# Extensiones binarias/ejecutables que exigen SHA-256 obligatorio (Fail-Closed) en Save-Download
$script:ZKExecutableExt = @('.exe', '.scr', '.msi', '.dll', '.ps1')

function Get-ZKInteractiveUserContext {
    <# Resuelve el usuario interactivo real (dueno de explorer.exe) cuando el script se eleva por UAC bajo una cuenta
       de administrador distinta. Devuelve SID, usuario, ProfilePath, AppData, LocalAppData, RegHiveRoot e IsDifferentAccount. #>
    param([switch]$ForceRefresh)
    if (-not $ForceRefresh -and $script:Ctx.InteractiveUser) { return $script:Ctx.InteractiveUser }
    $curId = [Security.Principal.WindowsIdentity]::GetCurrent()
    $curSid = $curId.User.Value
    $curName = $curId.Name
    $targetSid = $curSid; $targetUser = $curName; $targetDomain = $env:USERDOMAIN; $targetShort = $env:USERNAME
    try {
        $exp = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Select-Object -First 1
        if ($exp) {
            $sidRes = Invoke-CimMethod -InputObject $exp -MethodName GetOwnerSid -ErrorAction Stop
            $ownRes = Invoke-CimMethod -InputObject $exp -MethodName GetOwner -ErrorAction Stop
            if ($sidRes -and $sidRes.Sid) {
                $targetSid = [string]$sidRes.Sid
                if ($ownRes -and $ownRes.User) {
                    $targetShort  = [string]$ownRes.User
                    $targetDomain = [string]$ownRes.Domain
                    $targetUser   = if ($targetDomain) { "$targetDomain\$targetShort" } else { $targetShort }
                }
            }
        }
    } catch { }
    $isDiff = ($targetSid -ne $curSid)
    $profPath = $env:USERPROFILE
    if ($isDiff) {
        try {
            $pl = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$targetSid" -ErrorAction Stop
            if ($pl.ProfileImagePath) { $profPath = [Environment]::ExpandEnvironmentVariables([string]$pl.ProfileImagePath) }
        } catch { }
    }
    $appData      = if ($isDiff -and $profPath) { Join-Path $profPath 'AppData\Roaming' } else { $env:APPDATA }
    $localAppData = if ($isDiff -and $profPath) { Join-Path $profPath 'AppData\Local' }   else { $env:LOCALAPPDATA }
    $hkuLoaded    = $isDiff -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$targetSid")
    $regHiveRoot  = if ($hkuLoaded) { "Registry::HKEY_USERS\$targetSid" } else { 'HKCU:' }
    $info = [pscustomobject]@{
        SID                = $targetSid
        UserName           = $targetUser
        ShortName          = $targetShort
        Domain             = $targetDomain
        ProfilePath        = $profPath
        AppData            = $appData
        LocalAppData       = $localAppData
        RegHiveRoot        = $regHiveRoot
        IsDifferentAccount = $isDiff
        HiveRedirected     = $hkuLoaded
        CurrentSID         = $curSid
    }
    $info
}

function Resolve-ZKUserRegPath {
    <# Si el proceso esta elevado bajo otra cuenta de administrador y el hive HKU\<SID> del usuario interactivo esta
       cargado, redirige HKCU:\... hacia Registry::HKEY_USERS\<SID>\... para no escribir en el perfil del admin auxiliar. #>
    param([Parameter(Mandatory)][string]$Path)
    $iu = $script:Ctx.InteractiveUser
    if ($iu -and $iu.HiveRedirected -and $Path -match '^HKCU:\\(.*)$') {
        return "$($iu.RegHiveRoot)\$($Matches[1])"
    }
    $Path
}

function Find-ZKUnsafeBinaries {
    <# Lista los archivos con extension prohibida dentro de las carpetas dadas (assets\, cache\...). Las DLL de iconos
       compiladas localmente por IconTools.ps1 (assets\imported\icons\<pack>\zk-icons-*.dll) son la unica excepcion. #>
    param([Parameter(Mandatory)][string[]]$Paths)
    foreach ($p in $Paths) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Extension.ToLowerInvariant() -in $script:ZKForbiddenExt -and
            -not ($_.Name -like 'zk-icons-*.dll' -and $_.FullName -match '\\assets\\imported\\icons\\')
        }
    }
}

function Get-ZKOsCapabilities {
    <# Matriz central de capacidades del sistema (Win10 vs Win11 22H2/23H2/24H2/26300+, Home vs Pro, tar .7z/.rar,
       decodificador WIC WebP, Windows Terminal, winget y proteccion de TaskbarDa). Permite parametros opcionales para pruebas. #>
    param([int]$OverrideBuild = 0, [string]$OverrideEdition = '')
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $build = if ($OverrideBuild -gt 0) { $OverrideBuild } elseif ($cv -and $cv.CurrentBuild) { [int]$cv.CurrentBuild } else { [Environment]::OSVersion.Version.Build }
    $ubr   = if ($cv -and $null -ne $cv.UBR) { [int]$cv.UBR } else { 0 }
    $ed    = if ($OverrideEdition) { $OverrideEdition } elseif ($cv -and $cv.EditionID) { [string]$cv.EditionID } else { 'Unknown' }
    $isWin11 = ($build -ge 22000)
    $rel = if (-not $isWin11) { 'Win10' } elseif ($build -ge 26100) { 'Win11 24H2+' } elseif ($build -ge 22631) { 'Win11 23H2' } elseif ($build -ge 22621) { 'Win11 22H2' } else { 'Win11 21H2' }
    $isHome = ($ed -match '(?i)^Core')
    $hasTar = [bool](Get-Command 'tar.exe' -ErrorAction SilentlyContinue)
    $tar7zRar = $hasTar -and ($build -ge 22631)
    $wicWebP = $isWin11 -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Classes\CLSID\{7693E886-51C9-4070-8419-9F70738EC8FA}')
    $hasWt = [bool](Get-Command 'wt.exe' -ErrorAction SilentlyContinue) -or (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal'))
    $hasWinget = [bool](Get-Command 'winget.exe' -ErrorAction SilentlyContinue)
    [pscustomobject]@{
        Build                      = $build
        UBR                        = $ubr
        OsFamily                   = $(if ($isWin11) { 'Win11' } else { 'Win10' })
        ReleaseLabel               = $rel
        IsWin11                    = $isWin11
        Edition                    = $ed
        IsHomeEdition              = $isHome
        SupportsPersonalizationCSP = (-not $isHome)
        HasTar                     = $hasTar
        TarSupports7zRar           = $tar7zRar
        SupportsWicWebP            = $wicWebP
        HasWindowsTerminal         = $hasWt
        HasWinget                  = $hasWinget
        TaskbarDaProtected         = ($build -ge 26100)
        SupportsWin11Stylers       = $isWin11
    }
}

function Initialize-ZKCustom {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$BackupDir, [switch]$DryRun)
    $script:Ctx.Root      = $Root
    $script:Ctx.BackupDir = $BackupDir
    $script:Ctx.CacheDir  = Join-Path $Root 'cache'
    $script:Ctx.DryRun    = [bool]$DryRun
    $iu = Get-ZKInteractiveUserContext -ForceRefresh
    $script:Ctx.InteractiveUser  = $iu
    $script:Ctx.UserAppData      = $iu.AppData
    $script:Ctx.UserLocalAppData = $iu.LocalAppData
    $script:BackedUp.Clear()
    New-Item -ItemType Directory -Force -Path $script:Ctx.CacheDir | Out-Null
}

function Get-ZKContext { [pscustomobject]$script:Ctx }

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host ("=== {0} " -f $Title).PadRight(60, '=') -ForegroundColor Magenta
}

function Write-Step {
    param([string]$Message, [ValidateSet('Info','Ok','Skip','Warn','Error')][string]$Level = 'Info')
    $map = @{ Info = @('[..]','Cyan'); Ok = @('[OK]','Green'); Skip = @('[--]','DarkGray'); Warn = @('[!!]','Yellow'); Error = @('[XX]','Red') }
    $prefix = $map[$Level][0]; if ($script:Ctx.DryRun) { $prefix = "$prefix[sim]" }
    Write-Host "$prefix $Message" -ForegroundColor $map[$Level][1]
}

function ConvertTo-Hashtable {
    # ConvertFrom-Json devuelve PSCustomObject; los modulos prefieren hashtables.
    param($InputObject)
    $h = [ordered]@{}
    if ($null -eq $InputObject) { return $h }
    # Diccionarios (hashtable / [ordered]): se copian sus entradas. Por PSObject.Properties PowerShell 5.1 expone las
    # claves pero con valor $null, y así llegaban vacíos a Windhawk todos los ajustes ya resueltos con la paleta.
    if ($InputObject -is [Collections.IDictionary]) { foreach ($k in @($InputObject.Keys)) { $h[[string]$k] = $InputObject[$k] }; return $h }
    foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = $p.Value }
    $h
}

# ---------- Registro ----------

function ConvertTo-RegExePath {
    param([string]$Path)
    $p = Resolve-ZKUserRegPath $Path
    $p -replace '^Registry::', '' -replace '^HKCU:\\', 'HKEY_CURRENT_USER\' -replace '^HKLM:\\', 'HKEY_LOCAL_MACHINE\'
}

function Backup-RegistryKey {
    <# Exporta la clave a .reg una sola vez por ejecucion. Si no existia, la apunta en missing-keys.txt
       para que Restore.ps1 pueda borrarla. #>
    param([Parameter(Mandatory)][string]$Path)
    $eff = Resolve-ZKUserRegPath $Path
    if (-not $script:BackedUp.Add($eff)) { return }
    if ($script:Ctx.DryRun) { return }
    if (Test-Path -LiteralPath $eff) {
        $file = Join-Path $script:Ctx.BackupDir (($eff -replace '[:\\ ]', '_') + '.reg')
        & reg.exe export (ConvertTo-RegExePath $eff) $file /y | Out-Null
    } else {
        Add-Content -LiteralPath (Join-Path $script:Ctx.BackupDir 'missing-keys.txt') -Value $eff -Encoding UTF8
    }
}

function Set-RegValue {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory)][AllowEmptyString()]$Value,
        [ValidateSet('DWord','QWord','String','ExpandString','Binary','MultiString')][string]$Type = 'DWord'
    )
    $eff = Resolve-ZKUserRegPath $Path
    Backup-RegistryKey -Path $eff
    $shown = if ($Value -is [byte[]]) { "[$($Value.Length) bytes]" } else { $Value }
    $label = if ($Name) { $Name } else { '(predeterminado)' }
    if ($script:Ctx.DryRun) { Write-Step "$eff\$label = $shown ($Type)" -Level Skip; return }
    if (-not (Test-Path -LiteralPath $eff)) { New-Item -Path $eff -Force | Out-Null }
    if ($Name) {
        New-ItemProperty -LiteralPath $eff -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
    } else {
        Set-Item -LiteralPath $eff -Value $Value -ErrorAction Stop
    }
}

function Remove-RegValue {
    <# Borra un valor (o la clave entera si no se indica nombre), con copia de seguridad previa. #>
    param([Parameter(Mandatory)][string]$Path, [string]$Name)
    $eff = Resolve-ZKUserRegPath $Path
    if (-not (Test-Path -LiteralPath $eff)) { return }
    if ($Name -and $null -eq (Get-ItemProperty -LiteralPath $eff -Name $Name -ErrorAction SilentlyContinue)) { return }
    Backup-RegistryKey -Path $eff
    if ($script:Ctx.DryRun) { Write-Step "Borrar $eff$(if ($Name) { "\$Name" })" -Level Skip; return }
    if ($Name) { Remove-ItemProperty -LiteralPath $eff -Name $Name -Force -ErrorAction Stop }
    else { Remove-Item -LiteralPath $eff -Recurse -Force -ErrorAction Stop }
}

function Register-CreatedFile {
    # Apunta archivos creados por ZK-Custom para que Restore.ps1 los borre.
    param([Parameter(Mandatory)][string]$Path)
    if ($script:Ctx.DryRun) { return }
    Add-Content -Path (Join-Path $script:Ctx.BackupDir 'created-files.txt') -Value $Path -Encoding UTF8
}

# ---------- Colores ----------

function ConvertFrom-Hex {
    param([Parameter(Mandatory)][string]$Hex)
    $h = $Hex.TrimStart('#')
    [pscustomobject]@{
        R = [Convert]::ToByte($h.Substring(0,2),16)
        G = [Convert]::ToByte($h.Substring(2,2),16)
        B = [Convert]::ToByte($h.Substring(4,2),16)
    }
}

function ConvertTo-Int32Bits {
    # El registro guarda DWORD con signo en PowerShell; reinterpreta un uint32 sin perder bits.
    param([uint32]$Value)
    [BitConverter]::ToInt32([BitConverter]::GetBytes($Value), 0)
}

function Get-ColorDword {
    <# Devuelve el color como DWORD en formato ABGR (AccentColor, AccentColorMenu)
       o ARGB (ColorizationColor). #>
    param([Parameter(Mandatory)][string]$Hex, [ValidateSet('ABGR','ARGB')][string]$Format = 'ABGR', [byte]$Alpha = 0xFF)
    $c = ConvertFrom-Hex $Hex
    if ($Format -eq 'ABGR') { $u = ([uint32]$Alpha -shl 24) -bor ([uint32]$c.B -shl 16) -bor ([uint32]$c.G -shl 8) -bor [uint32]$c.R }
    else                    { $u = ([uint32]$Alpha -shl 24) -bor ([uint32]$c.R -shl 16) -bor ([uint32]$c.G -shl 8) -bor [uint32]$c.B }
    ConvertTo-Int32Bits $u
}

function Get-ShadeHex {
    # Factor > 0 aclara hacia blanco, < 0 oscurece hacia negro.
    param([Parameter(Mandatory)][string]$Hex, [double]$Factor)
    $c = ConvertFrom-Hex $Hex
    $f = { param($v) if ($Factor -ge 0) { [int]($v + (255 - $v) * $Factor) } else { [int]($v * (1 + $Factor)) } }
    '#{0:X2}{1:X2}{2:X2}' -f (& $f $c.R), (& $f $c.G), (& $f $c.B)
}

function Get-AccentPalette {
    <# 8 tonos x 4 bytes (R,G,B,0) que Windows usa para menus, hover y botones. #>
    param([Parameter(Mandatory)][string]$Hex)
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($f in 0.6, 0.4, 0.2, 0.0, -0.25, -0.45, -0.65, -0.8) {
        $c = ConvertFrom-Hex (Get-ShadeHex $Hex $f)
        $bytes.AddRange([byte[]]@($c.R, $c.G, $c.B, 0))
    }
    ,$bytes.ToArray()
}

# ---------- Descargas ----------

function Get-GitHubReleaseAsset {
    <# Busca un archivo en una release de GitHub. Devuelve URL, tamano y SHA-256 (si GitHub lo publica). #>
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Pattern,
        [string]$Tag = 'latest',
        [switch]$IncludePrerelease
    )
    $h = @{ 'User-Agent' = 'zk-custom'; 'Accept' = 'application/vnd.github+json' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = if ($IncludePrerelease) { "https://api.github.com/repos/$Repo/releases?per_page=5" } elseif ($Tag -eq 'latest') { "https://api.github.com/repos/$Repo/releases/latest" } else { "https://api.github.com/repos/$Repo/releases/tags/$Tag" }
    # La API de GitHub permite 60 consultas por hora: la respuesta se guarda 24 h en cache\github
    $cacheDir = Join-Path $script:Ctx.CacheDir 'github'; New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    $cacheFile = Join-Path $cacheDir (($url -replace '^https://api\.github\.com/repos/', '' -replace '[^\w.-]', '_') + '.json')
    $rel = $null
    if ((Test-Path $cacheFile) -and ((Get-Date) - (Get-Item $cacheFile).LastWriteTime).TotalHours -lt 24) { $rel = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json }
    if (-not $rel) {
        try {
            $raw = (Invoke-WebRequest $url -Headers $h -UseBasicParsing).Content
            [IO.File]::WriteAllText($cacheFile, $raw, (New-Object Text.UTF8Encoding($false)))
            $rel = $raw | ConvertFrom-Json
        } catch {
            if (Test-Path -LiteralPath $cacheFile) { $rel = Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json }
            else {
                $isBinaryPattern = ($Pattern -match '(?i)\\?\.(exe|scr|msi|dll|ps1)(\$|$)') -or ($Pattern -match '(?i)screensaver|setup')
                if ($isBinaryPattern) {
                    throw "GitHub API no disponible (limite 403 o sin red) para '$Repo' ($Pattern): modo Fail-Closed activo para binarios ejecutables. Usa la cache local o un paquete offline verificado en vendor\."
                } elseif ($Tag -eq 'latest' -and -not $IncludePrerelease -and $Pattern -match '^\^?([\w.\\-]+?)\$?$') {
                    # Solo para recursos no ejecutables (p. ej. packs de fuentes/cursores .zip): enlace directo
                    $name = $Matches[1] -replace '\\', ''
                    Write-Step "GitHub limita las consultas; se descarga $name por enlace directo (no ejecutable)" -Level Warn
                    return [pscustomobject]@{ Repo = $Repo; Tag = 'latest'; Name = $name; Url = "https://github.com/$Repo/releases/latest/download/$name"; Size = 0; Sha256 = $null }
                } else { throw }
            }
        }
    }
    if ($rel -is [array]) { $rel = $rel[0] }
    $asset = $rel.assets | Where-Object { $_.name -match $Pattern } | Select-Object -First 1
    if (-not $asset) { throw "No hay ningun archivo que coincida con '$Pattern' en $Repo ($($rel.tag_name))." }
    $sha = $null
    if ($asset.digest -and $asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $sha = $Matches[1] }
    [pscustomobject]@{ Repo = $Repo; Tag = $rel.tag_name; Name = $asset.name; Url = $asset.browser_download_url; Size = [long]$asset.size; Sha256 = $sha }
}

function Save-Download {
    <# Descarga a cache\downloads y verifica SHA-256 o tamano.
       Modo Fail-Closed: -RequireSha256 (activado automaticamente para .exe/.scr/.msi/.dll/.ps1) rechaza cualquier
       descarga sin SHA-256 de 64 hex valido o cuyo hash no coincida, sin conservar el archivo. #>
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$FileName,
        [string]$Sha256,
        [long]$Size = 0,
        [switch]$RequireSha256
    )
    $ext = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    $urlExt = ''
    try { $urlExt = [IO.Path]::GetExtension(([uri]$Url).LocalPath).ToLowerInvariant() } catch { }
    $mustHash = [bool]$RequireSha256 -or ($ext -in $script:ZKExecutableExt) -or ($urlExt -in $script:ZKExecutableExt)
    if ($mustHash -and ($Sha256 -notmatch '^[0-9a-fA-F]{64}$')) {
        throw "Fail-Closed: '$FileName' requiere un hash SHA-256 valido de 64 caracteres antes de descargar o usar."
    }
    $dir = Join-Path $script:Ctx.CacheDir 'downloads'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $out = Join-Path $dir ($FileName -replace '[\\/:*?"<>|]', '_')
    $valid = {
        param($p)
        if (-not (Test-Path -LiteralPath $p)) { return $false }
        if ($Sha256) { return ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -eq $Sha256.ToUpper()) }
        if ($Size -gt 0) { return ((Get-Item -LiteralPath $p).Length -eq $Size) }
        return ((Get-Item -LiteralPath $p).Length -gt 0)
    }
    if (& $valid $out) { Write-Step "En cache: $FileName" -Level Skip; return $out }
    if ($script:Ctx.DryRun) { Write-Step "Descargar $Url" -Level Skip; return $out }
    Write-Step "Descargando $FileName..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try { Invoke-WebRequest -Uri $Url -OutFile $out -UseBasicParsing -Headers @{ 'User-Agent' = 'zk-custom' } }
    catch { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue; throw }
    finally { $ProgressPreference = $old }
    if (-not (& $valid $out)) {
        Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
        throw "Fail-Closed: la descarga de $FileName no supera la verificacion de integridad (SHA-256 o tamano distinto). Se ha eliminado."
    }
    if (-not $Sha256) { Write-Step "$FileName verificado solo por tamano (el origen no publica hash)" -Level Warn }
    $out
}

function Expand-ToCache {
    # Descomprime un .zip en cache\extracted\<nombre> (limpio en cada uso).
    param([Parameter(Mandatory)][string]$ZipPath, [Parameter(Mandatory)][string]$Name)
    $dest = Join-Path $script:Ctx.CacheDir ("extracted\" + ($Name -replace '[\\/:*?"<>|]', '_'))
    if ($script:Ctx.DryRun) { return $dest }
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $dest -Force
    # Nunca se conservan ejecutables ni scripts de terceros (p. ej. uninstall.bat de los packs de cursores)
    Get-ChildItem -LiteralPath $dest -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension.ToLowerInvariant() -in $script:ZKForbiddenExt } |
        Remove-Item -LiteralPath { $_.FullName } -Force -ErrorAction SilentlyContinue
    $dest
}

function Get-Resource {
    <# Resuelve una fuente de recurso de config.json y devuelve la ruta local del archivo descargado.
       Formatos: @{ source='github'; repo; asset }  |  @{ source='url'; url; fileName; sha256 } #>
    param([Parameter(Mandatory)]$Spec)
    switch ($Spec.source) {
        'github' {
            $a = Get-GitHubReleaseAsset -Repo $Spec.repo -Pattern $Spec.asset
            return Save-Download -Url $a.Url -FileName $a.Name -Sha256 $a.Sha256 -Size $a.Size
        }
        'url' {
            $name = if ($Spec.fileName) { $Spec.fileName } else { [IO.Path]::GetFileName(([uri]$Spec.url).LocalPath) }
            return Save-Download -Url $Spec.url -FileName $name -Sha256 $Spec.sha256
        }
        default { throw "Origen de recurso desconocido: '$($Spec.source)'" }
    }
}

# ---------- Cursores ----------

function Read-CursorInf {
    <# Interpreta el install.inf de un pack de cursores SIN ejecutarlo.
       Devuelve el nombre del esquema, la carpeta de destino (relativa a %SystemRoot%) y el valor de cada puntero.
       Admite los dos formatos habituales: lineas por puntero (Bibata/clickgen) o solo la lista del esquema (Posy). #>
    param([Parameter(Mandatory)][string]$Path)
    $sec = @{}; $cur = $null
    foreach ($raw in Get-Content -LiteralPath $Path -Encoding Default) {
        $line = ($raw -replace '^\s*;.*$', '').Trim()
        if (-not $line) { continue }
        if ($line -match '^\[(.+)\]$') { $cur = $Matches[1].Trim(); $sec[$cur] = New-Object System.Collections.Generic.List[string]; continue }
        if ($cur) { $sec[$cur].Add($line) }
    }
    $strings = @{}   # las claves de [Strings] no distinguen mayusculas
    foreach ($l in $sec['Strings']) { if ($l -match '^([^=]+?)\s*=\s*"?(.*?)"?\s*$') { $strings[$Matches[1].Trim()] = $Matches[2] } }
    $expand = {
        param([string]$s)
        for ($i = 0; $i -lt 5 -and $s -match '%[^%]+%'; $i++) {
            $out = New-Object System.Text.StringBuilder; $pos = 0
            foreach ($m in [regex]::Matches($s, '%([^%]+)%')) {
                [void]$out.Append($s.Substring($pos, $m.Index - $pos))
                $k = $m.Groups[1].Value
                if ($k -eq '10') { [void]$out.Append('%SystemRoot%') } elseif ($strings.ContainsKey($k)) { [void]$out.Append($strings[$k]) } else { [void]$out.Append($m.Value) }
                $pos = $m.Index + $m.Length
            }
            [void]$out.Append($s.Substring($pos)); $s = $out.ToString()
            if ($s -notmatch '%(?!SystemRoot%)[^%]+%') { break }
        }
        $s
    }
    $destRel = $null
    foreach ($l in $sec['DestinationDirs']) { if ($l -match '=\s*10\s*,\s*"?([^"]+)"?') { $destRel = & $expand $Matches[1]; break } }

    $regSections = @()
    foreach ($l in $sec['DefaultInstall']) { if ($l -match '^AddReg\s*=\s*(.+)$') { $regSections += $Matches[1] -split '\s*,\s*' } }
    $values = [ordered]@{}; $scheme = $null; $schemeList = $null
    foreach ($s in $regSections) {
        foreach ($l in $sec[$s]) {
            if ($l -notmatch '^HKCU\s*,\s*"([^"]+)"\s*,\s*"?([^",]*)"?\s*,\s*([^,]*)\s*,\s*"(.*)"\s*$') { continue }
            $key = $Matches[1]; $name = & $expand $Matches[2]; $value = & $expand $Matches[4]
            if ($key -eq 'Control Panel\Cursors\Schemes') { $scheme = $name; $schemeList = $value; continue }
            if ($key -ne 'Control Panel\Cursors') { continue }
            if ($name) { $values[$name] = $value } else { $scheme = $value }
        }
    }
    # Orden estandar de Windows para la lista de un esquema
    $order = 'Arrow','Help','AppStarting','Wait','Crosshair','IBeam','NWPen','No','SizeNS','SizeWE','SizeNWSE','SizeNESW','SizeAll','UpArrow','Hand','Pin','Person'
    if ($schemeList) {
        $parts = $schemeList -split ','
        for ($i = 0; $i -lt [Math]::Min($parts.Count, $order.Count); $i++) {
            if ($parts[$i] -and -not $values.Contains($order[$i])) { $values[$order[$i]] = $parts[$i] }
        }
    }
    [pscustomobject]@{ Scheme = $scheme; DestRel = $destRel; SchemeList = $schemeList; Values = $values }
}

# ---------- Sistema ----------

if (-not ('ZKCustom.Native' -as [type])) {
    Add-Type -Namespace ZKCustom -Name Native -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, string pvParam, uint fWinIni);
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
public static extern int AddFontResource(string lpFileName);
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
}

if (-not ('ZKCustom.NativeMsg' -as [type])) {
    Add-Type -Namespace ZKCustom -Name NativeMsg -MemberDefinition @'
[DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW")]
public static extern IntPtr SendMessageTimeoutNull(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
[DllImport("user32.dll", SetLastError = true, EntryPoint = "SystemParametersInfoW")]
public static extern bool SystemParametersInfoNull(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
'@
}

function Update-SystemParameter {
    # SPI_SETCURSORS = 0x57, SPI_SETDESKWALLPAPER = 0x14, SPI_SETSCREENSAVEACTIVE = 0x11. Flags 3 = guardar + notificar.
    # Sin cadena ($null), se pasa IntPtr.Zero real para evitar que PowerShell convierta $null en "".
    param([Parameter(Mandatory)][uint32]$Action, [string]$Value = $null)
    if ($script:Ctx.DryRun) { return }
    if ($null -ne $Value) { [void][ZKCustom.Native]::SystemParametersInfo($Action, 0, $Value, 3) }
    else { [void][ZKCustom.NativeMsg]::SystemParametersInfoNull($Action, 0, [IntPtr]::Zero, 3) }
}

function Send-SettingChange {
    # Avisa a las apps de que han cambiado fuentes (WM_FONTCHANGE) o ajustes (WM_SETTINGCHANGE).
    # CAUSA RAIZ del aviso "Exception Processing Message 0xc0000005 - Unexpected parameters" (pendiente P1, 30/11/2026):
    # PowerShell convierte $null en "" al pasarlo a un parametro string de .NET, asi que WM_FONTCHANGE y
    # WM_SYSCOLORCHANGE se difundian con lParam = puntero a una cadena vacia de ESTE proceso. Esos mensajes no se
    # serializan entre procesos: las ventanas de carpeta recibian una direccion invalida. Sin area, lParam = NULL real.
    param([uint32]$Message = 0x001A, [string]$Area = $null)
    if ($script:Ctx.DryRun) { return }
    $r = [UIntPtr]::Zero
    if ($Area) { [void][ZKCustom.Native]::SendMessageTimeout([IntPtr]0xffff, $Message, [UIntPtr]::Zero, $Area, 2, 3000, [ref]$r) }
    else { [void][ZKCustom.NativeMsg]::SendMessageTimeoutNull([IntPtr]0xffff, $Message, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 3000, [ref]$r) }
}

function New-SafeRestorePoint {
    param([string]$Description = 'ZK-Custom')
    if ($script:Ctx.DryRun) { Write-Step "Punto de restauracion '$Description'" -Level Skip; return }
    try {
        Checkpoint-Computer -Description $Description -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Step "Punto de restauracion creado" -Level Ok
    } catch {
        Write-Step "No se pudo crear el punto de restauracion (proteccion del sistema desactivada o ya hay uno de las ultimas 24 h). Se continua con la copia del registro." -Level Warn
    }
}

function Install-App {
    param([Parameter(Mandatory)][string]$Id, [string]$Name = $Id, [string]$Source = 'winget')
    $installed = winget list --id $Id -e --source $Source --accept-source-agreements 2>$null | Select-String -SimpleMatch $Id
    if ($installed) { Write-Step "$Name ya esta instalado" -Level Skip; return }
    if ($script:Ctx.DryRun) { Write-Step "winget install $Id" -Level Skip; return }
    Write-Step "Instalando $Name..."
    winget install --id $Id -e --source $Source --silent --accept-package-agreements --accept-source-agreements | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Step "$Name instalado" -Level Ok } else { Write-Step "winget devolvio $LASTEXITCODE al instalar $Name" -Level Warn }
}

if (-not ('ZK.ZKShellNative' -as [type])) {
    Add-Type -Namespace 'ZK' -Name 'ZKShellNative' -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
[DllImport("shell32.dll")] public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
'@ -ErrorAction SilentlyContinue
}

function Read-ZKConfigSafe {
    <# Lee un config.json comprobando que sea un objeto JSON valido. Si esta vacio/truncado/no es un objeto: lo aparta
       como <archivo>.corrupt-<fecha> (nunca se borra) y devuelve la ultima version buena ($FallbackPath) o 'default'.
       Devuelve $null si el archivo no existe (flujo normal: se crea el predeterminado). #>
    param([Parameter(Mandatory)][string]$Path, [string]$FallbackPath)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $parse = { param($p)
        try {
            $raw = [IO.File]::ReadAllText($p)
            if (-not $raw.Trim()) { return $null }
            $o = $raw | ConvertFrom-Json -ErrorAction Stop
            if ($o -is [pscustomobject] -and @($o.PSObject.Properties).Count) { return $o }
        } catch { }
        $null }
    $cfg = & $parse $Path
    if ($cfg) { return [pscustomobject]@{ Recovered = $false; Source = $Path; Config = $cfg } }
    $bad = "$Path.corrupt-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $Path -Destination $bad -Force -ErrorAction SilentlyContinue
    if ($FallbackPath -and (Test-Path -LiteralPath $FallbackPath)) {
        $fb = & $parse $FallbackPath
        if ($fb) { return [pscustomobject]@{ Recovered = $true; Source = $FallbackPath; Config = $fb; CorruptCopy = $bad } }
    }
    [pscustomobject]@{ Recovered = $true; Source = 'default'; Config = $null; CorruptCopy = $bad }
}

function Stop-ZKExplorerProcesses {
    <# Cierra TODOS los explorer.exe (barra + ventanas de carpeta, que viven en procesos /factory aparte) y espera a
       que no quede ninguno. Devuelve cuantos tuvo que cerrar. #>
    param([int]$TimeoutMs = 8000)
    $n = @(Get-Process explorer -ErrorAction SilentlyContinue).Count
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-Process explorer -ErrorAction SilentlyContinue) -and $sw.ElapsedMilliseconds -lt $TimeoutMs) {
        Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 100
    }
    $n
}

function Wait-ZKWindhawkIdle {
    <# Espera a que el compilador de Windhawk (clang/lld de Windhawk\Compiler) termine: ningun explorer.exe debe
       arrancar con un DLL de mod a medio compilar. #>
    param([int]$TimeoutSec = 120)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        $busy = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -like '*\Windhawk\Compiler\*' } catch { $false } })
        if (-not $busy) { return $true }
        Start-Sleep -Milliseconds 250
    } while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec)
    $false
}

function Wait-ZKShellReady {
    <# Tras lanzar explorer.exe: espera a que exista la barra (Shell_TrayWnd) y deja 2500 ms de estabilizacion antes
       de refrescar iconos o arrancar programas que se enganchan a la barra (ZK-BatteryBar, Lively). #>
    param([int]$TimeoutSec = 30, [int]$SettleMs = 2500)
    $sw = [Diagnostics.Stopwatch]::StartNew(); $ok = $false
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if ([ZK.ZKShellNative]::FindWindow('Shell_TrayWnd', $null) -ne [IntPtr]::Zero) { $ok = $true; break }
        Start-Sleep -Milliseconds 200
    }
    Start-Sleep -Milliseconds $SettleMs
    $ok
}

function Get-ZKOpenFolderPaths {
    <# Rutas de las ventanas de carpeta abiertas, consultadas por COM en un PROCESO aparte que se mata si tarda mas de
       $TimeoutMs. Un runspace no sirve: su hilo COM colgado impide que PowerShell termine. Devuelve @() si no responde. #>
    param([int]$TimeoutMs = 3000)
    $tmp = Join-Path $env:TEMP ('zk-folders-' + [Guid]::NewGuid().ToString('N') + '.txt')
    $cmd = "@((New-Object -ComObject Shell.Application).Windows() | ForEach-Object { try { `$_.Document.Folder.Self.Path } catch { } } | Where-Object { `$_ } | Select-Object -Unique -First 8) | Set-Content -LiteralPath '$tmp' -Encoding UTF8"
    try {
        $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-NonInteractive', '-Command', $cmd -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill() } catch { }
            Write-Step 'El Explorador no respondio al pedir las carpetas abiertas (3 s): no se reabriran' -Level Warn
            return @()
        }
        if (-not (Test-Path -LiteralPath $tmp)) { return @() }
        @(Get-Content -LiteralPath $tmp -Encoding UTF8 | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    } catch { @() }
    finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Close-ZKFolderWindows {
    <# Cierra SOLO los procesos de ventanas de carpeta (explorer.exe /factory,... -Embedding), no la barra, y recuerda
       las rutas para que Restart-Explorer las reabra. Motivo (fallo real, 4 veces entre el 27 y el 29/11/2026): el aviso
       "Exception Processing Message 0xc0000005" salio SIEMPRE en una ventana de carpeta mientras los modulos de tema,
       cursores y fuentes cambiaban el sistema, antes del reinicio; ese proceso ademas se quedaba colgado. #>
    if ($script:Ctx.DryRun) { Write-Step 'Cerrar ventanas de carpeta antes de cambiar tema/cursores/fuentes' -Level Skip; return }
    $paths = @(Get-ZKOpenFolderPaths -TimeoutMs 3000)
    $factory = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '/factory' })
    foreach ($p in $factory) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    $global:ZKReopenFolders = @(@($global:ZKReopenFolders) + $paths | Where-Object { $_ } | Select-Object -Unique)
    if ($factory) { Write-Step "Ventanas de carpeta cerradas durante la aplicacion: $($factory.Count) (se reabren al final)" -Level Ok }
}

function Restart-Explorer {
    <# Reinicio serializado y sin carreras (fallo real: aviso "Exception Processing Message 0xc0000005" en ventanas de
       carpeta cuando un explorer.exe vivo cargaba mods a medio escribir):
         1. AutoRestartShell=0, se detiene ZK-BatteryBar y se cierran TODOS los explorer.exe (incluidas las ventanas de
            carpeta, procesos /factory) recordando las carpetas abiertas.
         2. $WhileStopped escribe mods/iconos. Si Windows relanza un explorer.exe por su cuenta (activacion COM), se
            cierra otra vez antes y despues (queda en el registro).
         3. Se espera a que el compilador de Windhawk termine y se lanza explorer.exe UNA vez.
         4. Se espera a Shell_TrayWnd + 2500 ms y entonces: refresco de iconos (SHChangeNotify), ZK-BatteryBar y las
            carpetas que estaban abiertas. #>
    param([scriptblock]$WhileStopped)
    if ($script:Ctx.DryRun) { Write-Step 'Reiniciar explorer.exe (serializado: cerrar todo, escribir mods, esperar compilacion, Shell_TrayWnd + 2500 ms)' -Level Skip; return }
    Write-Step 'Reiniciando el Explorador para aplicar cambios...'
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $prev = (Get-ItemProperty $key -Name AutoRestartShell -ErrorAction SilentlyContinue).AutoRestartShell
    # Carpetas abiertas (para reabrirlas). Por COM en otro hilo con limite de 3 s: desde un proceso elevado
    # Shell.Application.Windows() puede quedarse esperando al Explorador para siempre (cuelgue real del 29/11/2026).
    $folders = @(@($global:ZKReopenFolders) + @(Get-ZKOpenFolderPaths -TimeoutMs 3000) | Where-Object { $_ } | Select-Object -Unique)
    $global:ZKReopenFolders = @()
    $battery = Get-Process 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Select-Object -First 1
    $batteryExe = $null; if ($battery) { try { $batteryExe = $battery.Path } catch { } }
    $global:ZKExplorerRestartedAt = Get-Date
    try {
        Set-ItemProperty $key -Name AutoRestartShell -Value 0 -Type DWord -ErrorAction SilentlyContinue
        if ($battery) { Get-Process 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
        [void](Stop-ZKExplorerProcesses)
        if ($WhileStopped) { & $WhileStopped }
        $stray = Stop-ZKExplorerProcesses
        if ($stray) { Write-Step "Windows relanzo $stray explorer.exe mientras se escribian los mods: cerrados antes de reiniciar" -Level Warn }
        if (-not (Wait-ZKWindhawkIdle)) { Write-Step 'Windhawk sigue compilando tras 120 s; se reinicia el Explorador igualmente' -Level Warn }
    } finally {
        $restore = if ($null -eq $prev) { 1 } else { $prev }
        Set-ItemProperty $key -Name AutoRestartShell -Value $restore -Type DWord -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
        if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
        $ready = Wait-ZKShellReady
        if (-not $ready) { Write-Step 'La barra de tareas tardo mas de 30 s en aparecer' -Level Warn }
        [ZK.ZKShellNative]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)   # SHCNE_ASSOCCHANGED: iconos nuevos
        if ($batteryExe -and (Test-Path $batteryExe)) { Start-Process $batteryExe -WindowStyle Hidden -ErrorAction SilentlyContinue }
        foreach ($f in $folders) { Start-Process explorer.exe -ArgumentList "`"$f`"" -ErrorAction SilentlyContinue }
        if ($folders) { Write-Step "Carpetas abiertas restauradas: $($folders.Count)" -Level Ok }
    }
}

# ---------- Auditoria y validacion estricta del catalogo ----------

$script:ZKValidBuiltInCache = @{}

function Get-ZKBuiltInThemeSet {
    param([string]$Root, [string]$SectionKey)
    $cacheKey = "$Root|$SectionKey"
    if ($script:ZKValidBuiltInCache.ContainsKey($cacheKey)) { return $script:ZKValidBuiltInCache[$cacheKey] }
    $fileMap = @{
        taskbar       = 'catalog\generated\taskbar.json'
        startmenu     = 'catalog\generated\startmenu.json'
        notifications = 'catalog\generated\notifications.json'
        explorer      = 'catalog\generated\explorer.json'
        settingsapp   = 'catalog\generated\settings.json'
    }
    $set = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
    if ($Root -and $fileMap.ContainsKey($SectionKey)) {
        $fp = Join-Path $Root $fileMap[$SectionKey]
        if (Test-Path $fp) {
            try {
                $raw = Get-Content $fp -Raw -Encoding UTF8 | ConvertFrom-Json
                $arr = if ($raw -is [Array]) { $raw } elseif ($raw) { @($raw) } else { @() }
                foreach ($x in $arr) {
                    if ($x -and $x.id -and $x.id -ne 'none') { [void]$set.Add([string]$x.id) }
                }
            } catch { }
        }
    }
    $script:ZKValidBuiltInCache[$cacheKey] = $set
    $set
}

# BUG-003 (07/12/2026): el tema "TaskbarToStatusbar" dejo Windows sin boton Inicio ni iconos de apps. Regla por ELEMENTO
# de la barra, no por nombre de tema: no se ofrece un tema que oculte ENTERO (Visibility=Collapsed) el boton Inicio o el
# panel de iconos de todos los botones (selector sin calificar). Ocultar partes internas para pintar un logo propio
# (WinXP, Windows 7, Plasma...) sigue permitido. Lee el codigo del mod instalado; sin el, no expulsa nada.
$script:ZKTaskbarEssentialCache = $null
function Get-ZKTaskbarEssentialTarget {
    <# Que elemento esencial de la barra selecciona ENTERO un selector del styler (varios separados por coma), o ''. #>
    param([AllowEmptyString()][string]$Selector)
    foreach ($sel in ($Selector -split ',')) {
        $sel = $sel.Trim()
        if ($sel -match '^(Grid|Taskbar\.TaskListLabeledButtonPanel)#IconPanel$') { return 'iconos de las apps' }
        if ($sel -match 'AutomationId=StartButton\]$') { return 'boton Inicio' }
    }
    ''
}

function ConvertTo-ZKSafeTaskbarSettings {
    <# BUG-003, capa de aplicacion: los ajustes de windows-11-taskbar-styler que llegan de un perfil, un archivo importado
       o una reparacion no pueden dejar Windows sin boton Inicio ni iconos de apps. Un tema que los oculta se sustituye
       por "sin tema" (se conservan los ajustes de color/forma) y un estilo propio que los oculta se descarta; ambos con
       aviso en el registro. El catalogo ya no los ofrece; esto cubre lo que llega por otras vias. #>
    param($Settings, [string]$SourcePath = '')
    $h = ConvertTo-Hashtable $Settings
    $warn = @()
    $theme = [string]$h['theme']
    if ($theme) {
        $lost = @(Get-ZKTaskbarThemeHiddenEssentials -Theme $theme -SourcePath $SourcePath)
        if ($lost.Count) { $h['theme'] = ''; $warn += "tema '$theme' (oculta: $($lost -join ', '))" }
    }
    foreach ($tk in @($h.Keys | Where-Object { $_ -match '^controlStyles\[(\d+)\]\.target$' })) {
        $pre = $tk -replace '\.target$', ''
        $what = Get-ZKTaskbarEssentialTarget ([string]$h[$tk])
        if (-not $what) { continue }
        $styleKeys = @($h.Keys | Where-Object { ([string]$_).StartsWith("$pre.styles[") })   # -like trataria [0] como comodin
        $hiding = @($styleKeys | Where-Object { ([string]$h[$_] -replace '\s', '') -match '^Visibility=Collapsed$' })
        foreach ($k in $hiding) { $h.Remove($k) }
        if ($hiding.Count) { $warn += "estilo propio sobre '$([string]$h[$tk])' (oculta: $what)" }
    }
    if ($warn.Count -and (Get-Command Write-Step -ErrorAction SilentlyContinue)) {
        Write-Step "Barra de tareas: descartado lo que dejaria Windows sin Inicio o sin iconos de apps: $($warn -join '; ')" -Level Warn
    }
    $h
}

function Get-ZKTaskbarThemeHiddenEssentials {
    param([Parameter(Mandatory)][string]$Theme, [string]$SourcePath = '')
    if (-not $SourcePath) { $SourcePath = Join-Path $env:ProgramData 'Windhawk\ModsSource\windows-11-taskbar-styler.wh.cpp' }
    if (-not (Test-Path -LiteralPath $SourcePath)) { return @() }
    $stamp = "$SourcePath|$((Get-Item -LiteralPath $SourcePath).LastWriteTimeUtc.Ticks)"
    if (-not $script:ZKTaskbarEssentialCache -or $script:ZKTaskbarEssentialCache.Stamp -ne $stamp) {
        $src = [IO.File]::ReadAllText($SourcePath)
        $map = @{}
        foreach ($m in [regex]::Matches($src, 'wcscmp\(themeName, L"([^"]+)"\) == 0\)\s*\{\s*theme = &(g_theme\w+);')) {
            $blk = [regex]::Match($src, "const Theme $($m.Groups[2].Value) = \{\{([\s\S]*?)\r?\n\}\};")
            if (-not $blk.Success) { continue }
            $hidden = New-Object System.Collections.Generic.List[string]
            foreach ($t in ($blk.Groups[1].Value -split 'ThemeTargetStyles\{L"' | Select-Object -Skip 1)) {
                $parts = $t -split '", \{', 2
                if ($parts.Count -lt 2 -or $parts[1] -notmatch 'L"Visibility=Collapsed"') { continue }
                foreach ($sel in ($parts[0] -split ',')) {
                    $what = Get-ZKTaskbarEssentialTarget $sel
                    if ($what) { $hidden.Add($what) }
                }
            }
            $map[$m.Groups[1].Value] = @($hidden | Select-Object -Unique)
        }
        $script:ZKTaskbarEssentialCache = @{ Stamp = $stamp; Map = $map }
    }
    $r = $script:ZKTaskbarEssentialCache.Map[$Theme]
    if ($r) { @($r) } else { @() }
}

function Test-ZKCatalogItemValid {
    <# Validador estricto de esquema, pertenencia de seccion y aplicabilidad real ("Si no aplica, no se muestra"). #>
    param(
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][string]$SectionKey,
        [string]$Root = '',
        [switch]$ReturnReason
    )
    $fail = { param([string]$msg) if ($ReturnReason) { return [pscustomobject]@{ Valid = $false; Reason = $msg } } else { return $false } }
    $ok   = { if ($ReturnReason) { return [pscustomobject]@{ Valid = $true; Reason = '' } } else { return $true } }

    if (-not $Item) { return (& $fail 'Elemento nulo') }
    $getP = { param($o, [string]$k)
        if ($null -eq $o) { return $null }
        if ($o -is [Collections.IDictionary]) { if ($o.Contains($k)) { return $o[$k] } else { return $null } }
        $p = $o.PSObject.Properties[$k]; if ($p) { return $p.Value } else { return $null }
    }
    $id   = [string](& $getP $Item 'id')
    $name = [string](& $getP $Item 'name')
    if (-not $id -or -not $name) { return (& $fail 'Falta id o name') }

    if ($SectionKey -eq 'themes') {
        $sel = & $getP $Item 'selections'
        if (-not $sel) { return (& $fail 'Tema sin bloque selections') }
        $cnt = if ($sel -is [Collections.IDictionary]) { $sel.Count } else { @($sel.PSObject.Properties).Count }
        if ($cnt -lt 1) { return (& $fail 'Tema con selections vacio') }
        return (& $ok)
    }

    $apply = & $getP $Item 'apply'
    if (-not $apply) { return (& $fail 'Falta bloque apply') }
    $atype = [string](& $getP $apply 'type')
    if (-not $atype -or $atype -eq 'github-ref') { return (& $fail "Tipo apply no ejecutable: '$atype'") }

    $mod = [string](& $getP $apply 'mod')
    $settings = & $getP $apply 'settings'

    # BUG-003: un tema de la barra no puede dejar Windows sin boton Inicio ni iconos de apps
    if ($mod -eq 'windows-11-taskbar-styler' -and $atype -eq 'windhawk') {
        $th = [string](& $getP $settings 'theme')
        if ($th) {
            $lost = @(Get-ZKTaskbarThemeHiddenEssentials -Theme $th)
            if ($lost.Count) { return (& $fail "El tema oculta elementos esenciales de la barra: $($lost -join ', ')") }
        }
    }

    # Tarjetas de VSThemes pendientes de descarga: solo fichas reales https://vsthemes.org/... y en su seccion
    if ($atype -eq 'vsthemes-pending') {
        $vu = [string](& $getP $apply 'url')
        $vs = [string](& $getP $apply 'section')
        if ($vu -notmatch '^https://vsthemes\.org/.+/\d+-[\w-]+\.html$') { return (& $fail 'Ficha de VSThemes sin URL real') }
        if ($vs -and $vs -ne $SectionKey) { return (& $fail "Cruce de seccion: ficha de '$vs' en $SectionKey") }
        if ($SectionKey -notin 'startbtn', 'icons', 'cursors', 'wallpaper', 'sounds', 'animated') { return (& $fail "VSThemes no aplica en $SectionKey") }
        return (& $ok)
    }
    $sKeys = @()
    if ($settings) {
        $sKeys = if ($settings -is [Collections.IDictionary]) { @($settings.Keys) } else { @($settings.PSObject.Properties | ForEach-Object { $_.Name }) }
    }

    $expectedStyler = @{
        taskbar       = @{ Mod = 'windows-11-taskbar-styler';             TargetRx = 'Taskbar\.|SystemTray\.|Rectangle#BackgroundFill|Rectangle#BackgroundStroke|Grid#RootGrid|TaskListButton|ExperienceToggleButton|TaskbarFrame' }
        startmenu     = @{ Mod = 'windows-11-start-menu-styler';          TargetRx = 'StartMenu\.|Border#AcrylicBorder|Grid#AcrylicOverlay|StartDocked|NavigationPane|AllApps|SearchBox|TopLevelSuggestions' }
        notifications = @{ Mod = 'windows-11-notification-center-styler'; TargetRx = 'NotificationCenter|CalendarCenter|ActionCenter|PageContent|QuickActions|ControlCenter' }
        explorer      = @{ Mod = 'windows-11-file-explorer-styler';       TargetRx = 'NavigationBar|CommandBar|FileExplorer|TabView|ShellTab|ItemsView|TitleBar|MainWindow|RootGrid|DetailsPane|AddressBand|CaptionButton|CloseButton|MinimizeButton|MaximizeButton' }
        settingsapp   = @{ Mod = 'windows-11-settings-styler';            TargetRx = 'SplitView|RootSplitView|ContentRoot|ContentGrid|Settings' }
    }

    if ($expectedStyler.ContainsKey($SectionKey)) {
        $exp = $expectedStyler[$SectionKey]
        if ($atype -eq 'windhawk-remove') {
            if ($mod -ne $exp.Mod) { return (& $fail "Mod incorrecto '$mod' para $SectionKey") }
            return (& $ok)
        }
        if ($atype -notin 'windhawk','windhawk-hud') { return (& $fail "Tipo '$atype' invalido para $SectionKey") }
        if ($mod -ne $exp.Mod) { return (& $fail "Cruce de seccion: mod '$mod' no pertenece a $SectionKey") }
        if (-not $settings -or $sKeys.Count -eq 0) { return (& $fail 'Sin settings de Windhawk') }

        $themeVal = [string](& $getP $settings 'theme')
        $csTargets = @($sKeys | Where-Object { $_ -match '^controlStyles\[\d+\]\.target$' } | ForEach-Object { [string](& $getP $settings $_) } | Where-Object { $_ })
        $csStyles  = @($sKeys | Where-Object { $_ -match '^controlStyles\[\d+\]\.styles\[\d+\]$' } | ForEach-Object { [string](& $getP $settings $_) } | Where-Object { $_ })

        if ($themeVal) {
            if ($Root) {
                $builtIn = Get-ZKBuiltInThemeSet -Root $Root -SectionKey $SectionKey
                if ($builtIn.Count -gt 0 -and -not $builtIn.Contains($themeVal)) {
                    return (& $fail "Tema '$themeVal' no existe compilado en $($exp.Mod) y no trae controlStyles XAML propios")
                }
            }
            return (& $ok)
        }
        # Sin theme integrado: debe traer controlStyles XAML validos que apunten a selectores REALES de esta seccion
        if ($csTargets.Count -eq 0 -or $csStyles.Count -eq 0) {
            return (& $fail "Sin theme valido ni controlStyles XAML ejecutables en $SectionKey")
        }
        $matchedTarget = @($csTargets | Where-Object { $_ -match $exp.TargetRx }).Count
        if ($matchedTarget -eq 0) {
            return (& $fail "Selectores XAML ($($csTargets[0])) no pertenecen a la seccion $SectionKey")
        }
        return (& $ok)
    }

    switch ($SectionKey) {
        'palette' {
            if ($atype -ne 'palette') { return (& $fail "Tipo '$atype' invalido para palette") }
            $pl = & $getP $apply 'palette'
            foreach ($rk in 'base','surface','primary','secondary','highlight','text') {
                if (-not (& $getP $pl $rk)) { return (& $fail "Paleta incompleta (falta $rk)") }
            }
            return (& $ok)
        }
        'wallpaper' {
            if ($atype -eq 'wallpaper-local') {
                $wf = [string](& $getP $apply 'file')
                if ($wf -and $Root -and -not [IO.Path]::IsPathRooted($wf) -and -not (Test-Path -LiteralPath (Join-Path $Root $wf))) { return (& $fail "No existe $wf") }
                return (& $ok)
            }
            if ($atype -ne 'wallpaper') { return (& $fail "Tipo '$atype' invalido para wallpaper") }
            $u = [string](& $getP $apply 'url')
            if ($u -notmatch '^https?://') { return (& $fail 'Wallpaper sin URL valida') }
            return (& $ok)
        }
        'startbtn' {
            if ($atype -in 'windhawk','windhawk-remove') {
                if ($mod -ne 'taskbar-start-button-colorizer') { return (& $fail "Mod '$mod' invalido para startbtn") }
                return (& $ok)
            }
            if ($atype -eq 'orb') { return (& $ok) }
            # 'orb-da' (DeviantArt) esta desconectado para siempre: se rechaza
            return (& $fail "Tipo '$atype' invalido para startbtn")
        }
        'clock' {
            if ($atype -eq 'windhawk-remove' -and $mod -eq 'taskbar-clock-customization') { return (& $ok) }
            if ($atype -ne 'windhawk' -or $mod -ne 'taskbar-clock-customization') { return (& $fail "Mod '$mod' invalido para clock") }
            if (-not (& $getP $settings 'TopLine') -and -not (& $getP $settings 'TimeFormat')) { return (& $fail 'Reloj sin TopLine ni TimeFormat') }
            return (& $ok)
        }
        'lockclock' {
            if ($atype -eq 'windhawk-remove' -and $mod -eq 'lock-screen-clock-styler') { return (& $ok) }
            if ($atype -ne 'windhawk' -or $mod -ne 'lock-screen-clock-styler') { return (& $fail "Mod '$mod' invalido para lockclock") }
            if (-not (& $getP $settings 'clockStyle')) { return (& $fail 'LockClock sin clockStyle') }
            return (& $ok)
        }
        'effects' {
            if ($atype -eq 'windhawk-remove' -and $mod -eq 'translucent-windows') { return (& $ok) }
            if ($atype -ne 'windhawk' -or $mod -ne 'translucent-windows') { return (& $fail "Mod '$mod' invalido para effects") }
            if (-not (& $getP $settings 'BackgroundEffects.type')) { return (& $fail 'Effect sin BackgroundEffects.type') }
            return (& $ok)
        }
        'corners' {
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'custom-corner-radius') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para corners")
        }
        'borders' {
            if ($atype -eq 'windhawk-multi') { return (& $ok) }
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -in 'win11-accent-border','invisible-borders') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para borders")
        }
        'menus' {
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'explorer-translucent-menus') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para menus")
        }
        'tbsize' {
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'taskbar-icon-size') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para tbsize")
        }
        'trail' {
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'cursor-trail') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para trail")
        }
        'selection' {
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'rounded-selection-rectangle') { return (& $ok) }
            return (& $fail "Mod '$mod' invalido para selection")
        }
        'icons' {
            if ($atype -eq 'windhawk-remove' -and $mod -eq 'icon-resource-redirect') { return (& $ok) }
            if ($atype -eq 'windhawk' -and $mod -eq 'icon-resource-redirect' -and (& $getP $settings 'iconTheme')) { return (& $ok) }
            if ($atype -eq 'icon-dll') {
                $dll = [string](& $getP $apply 'dll')
                if ($dll -and $dll -like '*zk-icons-*.dll' -and (Test-Path -LiteralPath $dll)) { return (& $ok) }
                return (& $fail 'DLL de iconos compilada no encontrada')
            }
            return (& $fail "Icono invalido (mod='$mod')")
        }
        'cursors' {
            if ($atype -eq 'cursor-none') { return (& $ok) }
            if ($atype -eq 'cursor-local') {
                $ld = [string](& $getP $apply 'localDir')
                if (-not $ld) { return (& $fail 'cursor-local sin localDir') }
                if ($Root -and -not [IO.Path]::IsPathRooted($ld) -and -not (Test-Path -LiteralPath (Join-Path $Root $ld))) { return (& $fail "No existe $ld") }
                return (& $ok)
            }
            if ($atype -eq 'cursor-pack') {
                $srcC = [string](& $getP $apply 'source')
                if ($srcC -eq 'url' -and ([string](& $getP $apply 'url') -match '^https?://')) { return (& $ok) }
                if ($srcC -eq 'github' -and (& $getP $apply 'repo') -and (& $getP $apply 'asset')) { return (& $ok) }
                return (& $fail 'cursor-pack incompleto')
            }
            if ($atype -in 'windhawk','windhawk-remove' -and $mod -eq 'mouse-cursor-themes') { return (& $ok) }
            return (& $fail "Cursor invalido (type='$atype', mod='$mod')")
        }
        'fonts' {
            if ($atype -eq 'font-none') { return (& $ok) }
            if ($atype -eq 'font' -and (& $getP $apply 'family')) {
                $srcF = [string](& $getP $apply 'source')
                if ($srcF -eq 'url' -and ([string](& $getP $apply 'url') -match '^https?://')) { return (& $ok) }
                if ($srcF -eq 'github' -and (& $getP $apply 'repo') -and (& $getP $apply 'asset')) { return (& $ok) }
            }
            return (& $fail "Fuente invalida (type='$atype')")
        }
        'battery'  { if ($atype -eq 'battery')  { return (& $ok) } else { return (& $fail "Tipo '$atype' invalido para battery") } }
        'animated' { if ($atype -eq 'animated') { return (& $ok) } else { return (& $fail "Tipo '$atype' invalido para animated") } }
        'daynight' { if ($atype -eq 'daynight') { return (& $ok) } else { return (& $fail "Tipo '$atype' invalido para daynight") } }
        'sounds'   {
            if ($atype -ne 'sounds') { return (& $fail "Tipo '$atype' invalido para sounds") }
            $scv = [string](& $getP $apply 'scheme')
            if (-not $scv) { return (& $fail 'Esquema de sonidos sin scheme') }
            # Esquemas fijos de 22-Sounds.ps1; cualquier otro es un pack importado y necesita sus .wav (BUG-011):
            # si no, Get-ZKSoundSchemeMap caería en silencio a los sonidos de Windows por defecto.
            if ($scv -in 'none', 'cyber-hud', 'console', 'minimal', 'retro') { return (& $ok) }
            if ($Root) {
                $impD = Join-Path $Root "assets\sounds\imported\$scv"
                if (-not (Get-ChildItem -LiteralPath $impD -Filter '*.wav' -File -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                    return (& $fail "Pack de sonidos '$scv' sin ningun .wav en assets\sounds\imported")
                }
            }
            return (& $ok)
        }
        default    { return (& $ok) }
    }
}

Export-ModuleMember -Function *
