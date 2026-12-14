#Requires -Version 5.1
# 22-Sounds.ps1 - Esquemas de sonido reversibles en Windows 11 (HKCU:\AppEvents\Schemes)
# Normaliza todos los .wav a PCM 44.1 kHz / 16-bit con pico al 90 % para audio nítido y alto.
# Escribe tanto en .Current como en el esquema activo y respalda todo en backups\<fecha>\.
param($Config, $Root)

function ConvertTo-ZKNormalizedWav {
    <# Convierte/normaliza un archivo .wav PCM a 44.1 kHz / 16-bit con ganancia al 90 % de amplitud pico. #>
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        [double]$PeakRatio = 0.90
    )
    if (-not (Test-Path -LiteralPath $InputPath)) { return $false }
    New-Item -ItemType Directory -Force -Path (Split-Path $OutputPath) | Out-Null
    $bytes = [IO.File]::ReadAllBytes($InputPath)
    if ($bytes.Length -lt 44 -or [Text.Encoding]::ASCII.GetString($bytes, 0, 4) -ne 'RIFF') {
        Copy-Item -LiteralPath $InputPath -Destination $OutputPath -Force
        return $true
    }
    # Parsear chunks fmt y data
    $pos = 12; $audioFmt = 0; $channels = 1; $sampleRate = 44100; $bitsPerSample = 16; $dataOff = -1; $dataLen = 0
    while ($pos + 8 -le $bytes.Length) {
        $cid = [Text.Encoding]::ASCII.GetString($bytes, $pos, 4)
        $clen = [BitConverter]::ToInt32($bytes, $pos + 4)
        if ($cid -eq 'fmt ' -and $clen -ge 16) {
            $audioFmt      = [BitConverter]::ToInt16($bytes, $pos + 8)
            $channels      = [BitConverter]::ToInt16($bytes, $pos + 10)
            $sampleRate    = [BitConverter]::ToInt32($bytes, $pos + 12)
            $bitsPerSample = [BitConverter]::ToInt16($bytes, $pos + 22)
        } elseif ($cid -eq 'data') {
            $dataOff = $pos + 8; $dataLen = [Math]::Min($clen, $bytes.Length - $dataOff)
            break
        }
        $pos += 8 + $clen + ($clen % 2)
    }
    # Si no es PCM 8/16-bit, copiar tal cual
    if ($audioFmt -ne 1 -or $dataOff -lt 0 -or $dataLen -le 0 -or ($bitsPerSample -notin 8, 16)) {
        Copy-Item -LiteralPath $InputPath -Destination $OutputPath -Force
        return $true
    }
    # Decodificar muestras a mono/estéreo float [-1..1]
    $bytesPerSample = [int]($bitsPerSample / 8)
    $frameSize = $bytesPerSample * $channels
    $srcFrames = [int]($dataLen / $frameSize)
    if ($srcFrames -le 0) { Copy-Item -LiteralPath $InputPath -Destination $OutputPath -Force; return $true }

    $targetRate = 44100
    $dstFrames = if ($sampleRate -eq $targetRate) { $srcFrames } else { [int][Math]::Max(1, [Math]::Round($srcFrames * ($targetRate / [double]$sampleRate))) }
    $samples = New-Object double[] ($dstFrames * $channels)
    $peak = 0.0001
    for ($i = 0; $i -lt $dstFrames; $i++) {
        $srcIdx = if ($sampleRate -eq $targetRate) { $i } else { [Math]::Min($srcFrames - 1, [int]($i * ($sampleRate / [double]$targetRate))) }
        for ($ch = 0; $ch -lt $channels; $ch++) {
            $off = $dataOff + $srcIdx * $frameSize + $ch * $bytesPerSample
            $val = if ($bitsPerSample -eq 16) { [BitConverter]::ToInt16($bytes, $off) / 32768.0 } else { ($bytes[$off] - 128) / 128.0 }
            $absV = [Math]::Abs($val)
            if ($absV -gt $peak) { $peak = $absV }
            $samples[$i * $channels + $ch] = $val
        }
    }
    $gain = $PeakRatio / $peak
    $outDataLen = $samples.Length * 2
    $ms = New-Object IO.MemoryStream (44 + $outDataLen)
    $bw = New-Object IO.BinaryWriter $ms
    $bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF'))
    $bw.Write([int32](36 + $outDataLen))
    $bw.Write([Text.Encoding]::ASCII.GetBytes('WAVE'))
    $bw.Write([Text.Encoding]::ASCII.GetBytes('fmt '))
    $bw.Write([int32]16)
    $bw.Write([int16]1)
    $bw.Write([int16]$channels)
    $bw.Write([int32]$targetRate)
    $bw.Write([int32]($targetRate * $channels * 2))
    $bw.Write([int16]($channels * 2))
    $bw.Write([int16]16)
    $bw.Write([Text.Encoding]::ASCII.GetBytes('data'))
    $bw.Write([int32]$outDataLen)
    for ($j = 0; $j -lt $samples.Length; $j++) {
        $v = [Math]::Max(-1.0, [Math]::Min(1.0, $samples[$j] * $gain))
        $bw.Write([int16][Math]::Round($v * 32767.0))
    }
    $bw.Flush()
    [IO.File]::WriteAllBytes($OutputPath, $ms.ToArray())
    $bw.Dispose(); $ms.Dispose()
    $true
}

# Eventos que asigna un esquema. «Open» (Abrir programa) queda fuera a propósito (BUG-010):
# Windows lo dispara cada vez que arranca un proceso, también en segundo plano (navegador,
# consolas, tareas programadas), así que el sonido suena «solo» sin que el usuario haga nada.
$script:ZKSoundEvents = @('Notification.Default','SystemHand','SystemExclamation','DeviceConnect','DeviceDisconnect','EmptyRecycleBin')

function Test-ZKOwnedSoundPath {
    <# True si la ruta es un .wav que ZK-Custom dejó en assets\sounds\ (normalizado o importado). #>
    param([AllowNull()][AllowEmptyString()][string]$Path, [Parameter(Mandatory)][string]$RootDir)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $own = (Join-Path $RootDir 'assets\sounds').TrimEnd('\') + '\'
    try { $full = [IO.Path]::GetFullPath($Path) } catch { return $false }
    $full.StartsWith($own, [StringComparison]::OrdinalIgnoreCase)
}

function Get-ZKSoundSchemeMap {
    <# Devuelve los 6 eventos de $script:ZKSoundEvents con su archivo .wav (normalizado en assets\sounds\normalized\<scheme>\). #>
    param([Parameter(Mandatory)][string]$Scheme, [Parameter(Mandatory)][string]$RootDir, [switch]$Normalize)
    $mediaDir = Join-Path $env:WINDIR 'Media'
    $pickWav = {
        param([string[]]$names)
        foreach ($n in $names) {
            $p = Join-Path $mediaDir $n
            if (Test-Path -LiteralPath $p) { return $p }
        }
        ''
    }
    # Packs importados de vsthemes.org/en/sounds/ en assets\sounds\imported\<pack>\
    $impPackDir = Join-Path $RootDir "assets\sounds\imported\$Scheme"
    if (Test-Path -LiteralPath $impPackDir) {
        $wavs = @(Get-ChildItem -LiteralPath $impPackDir -Filter '*.wav' -File -ErrorAction SilentlyContinue | Sort-Object Name)
        if ($wavs.Count -gt 0) {
            $events = $script:ZKSoundEvents
            $m = [ordered]@{}
            for ($i = 0; $i -lt $events.Count; $i++) { $m[$events[$i]] = $wavs[$i % $wavs.Count].FullName }
            return $m
        }
    }

    $rawMap = switch ($Scheme) {
        'cyber-hud' {
            [ordered]@{
                'Notification.Default' = (& $pickWav @('Windows Notify Messaging.wav', 'Windows Notify System Generic.wav'))
                'SystemHand'           = (& $pickWav @('Windows Critical Stop.wav', 'Windows Foreground.wav'))
                'SystemExclamation'    = (& $pickWav @('Windows Foreground.wav', 'Windows Exclamation.wav'))
                'DeviceConnect'        = (& $pickWav @('Windows Hardware Insert.wav'))
                'DeviceDisconnect'     = (& $pickWav @('Windows Hardware Remove.wav'))
                'EmptyRecycleBin'      = (& $pickWav @('Windows Recycle.wav', 'recycle.wav'))
            }
        }
        'console' {
            [ordered]@{
                'Notification.Default' = (& $pickWav @('Windows Notify Calendar.wav', 'Windows Notify.wav'))
                'SystemHand'           = (& $pickWav @('Windows Foreground.wav', 'Windows Critical Stop.wav'))
                'SystemExclamation'    = (& $pickWav @('Windows Proximity Notification.wav', 'Windows Unlock.wav'))
                'DeviceConnect'        = (& $pickWav @('Windows Hardware Insert.wav'))
                'DeviceDisconnect'     = (& $pickWav @('Windows Hardware Remove.wav'))
                'EmptyRecycleBin'      = (& $pickWav @('Windows Recycle.wav', 'recycle.wav'))
            }
        }
        'minimal' {
            [ordered]@{
                'Notification.Default' = (& $pickWav @('Windows Background.wav'))
                'SystemHand'           = (& $pickWav @('Windows Foreground.wav'))
                'SystemExclamation'    = (& $pickWav @('Windows Background.wav'))
                'DeviceConnect'        = (& $pickWav @('Windows Hardware Insert.wav'))
                'DeviceDisconnect'     = (& $pickWav @('Windows Hardware Remove.wav'))
                'EmptyRecycleBin'      = ''
            }
        }
        'retro' {
            [ordered]@{
                'Notification.Default' = (& $pickWav @('chimes.wav', 'ding.wav'))
                'SystemHand'           = (& $pickWav @('chord.wav', 'ding.wav'))
                'SystemExclamation'    = (& $pickWav @('tada.wav', 'chord.wav'))
                'DeviceConnect'        = (& $pickWav @('notify.wav', 'ding.wav'))
                'DeviceDisconnect'     = (& $pickWav @('recycle.wav', 'ding.wav'))
                'EmptyRecycleBin'      = (& $pickWav @('recycle.wav', 'ding.wav'))
            }
        }
        default {
            [ordered]@{
                'Notification.Default' = (& $pickWav @('Windows Notify System Generic.wav', 'Windows Ding.wav'))
                'SystemHand'           = (& $pickWav @('Windows Critical Stop.wav', 'Windows Foreground.wav'))
                'SystemExclamation'    = (& $pickWav @('Windows Background.wav', 'Windows Exclamation.wav'))
                'DeviceConnect'        = (& $pickWav @('Windows Hardware Insert.wav'))
                'DeviceDisconnect'     = (& $pickWav @('Windows Hardware Remove.wav'))
                'EmptyRecycleBin'      = (& $pickWav @('Windows Recycle.wav', 'recycle.wav'))
            }
        }
    }

    if (-not $Normalize) { return $rawMap }
    $normDir = Join-Path $RootDir "assets\sounds\normalized\$Scheme"
    New-Item -ItemType Directory -Force -Path $normDir | Out-Null
    $normMap = [ordered]@{}
    foreach ($kv in $rawMap.GetEnumerator()) {
        if (-not $kv.Value -or -not (Test-Path -LiteralPath $kv.Value)) { $normMap[$kv.Key] = ''; continue }
        $safeKey = ($kv.Key -replace '[^\w\-]+', '_')
        $dstWav = Join-Path $normDir "$safeKey.wav"
        if (-not (Test-Path -LiteralPath $dstWav)) {
            [void](ConvertTo-ZKNormalizedWav -InputPath $kv.Value -OutputPath $dstWav -PeakRatio 0.90)
        }
        $normMap[$kv.Key] = $dstWav
    }
    $normMap
}

# Cuando se invoca desde Install.ps1 con $Config y $Root, aplicar el esquema en HKCU
if ($Config -and $Root) {
    $sc = if ($Config.sounds -and $Config.sounds.scheme) { [string]$Config.sounds.scheme } else { 'none' }
    if (-not $sc -or $sc -eq 'none') { Write-Step 'Esquema de sonidos sin cambios' -Level Skip; return }

    $baseKey = 'HKCU:\AppEvents\Schemes'
    Backup-RegistryKey -Path $baseKey
    $activeScheme = '.Default'
    try {
        $curVal = (Get-ItemProperty -Path $baseKey -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        if ($curVal -and $curVal -ne '.None') { $activeScheme = [string]$curVal }
    } catch { }

    # En simulacion no se escribe nada en assets\ (la normalizacion a 44.1 kHz / 16-bit genera archivos)
    $map = Get-ZKSoundSchemeMap -Scheme $sc -RootDir $Root -Normalize:(-not (Get-ZKContext).DryRun)
    if ($map.Count -eq 0) { Write-Step "Esquema de sonidos desconocido: $sc" -Level Warn; return }
    foreach ($kv in $map.GetEnumerator()) {
        $evBase = "$baseKey\Apps\.Default\$($kv.Key)"
        Set-RegValue -Path "$evBase\.Current" -Name '' -Value ([string]$kv.Value) -Type String
        if ($activeScheme -and $activeScheme -ne '.Current') {
            Set-RegValue -Path "$evBase\$activeScheme" -Name '' -Value ([string]$kv.Value) -Type String
        }
    }
    # BUG-010: versiones anteriores asignaban «Open» (suena al arrancar cualquier proceso). Se vacía solo si
    # apunta a un .wav de ZK-Custom; un sonido que el usuario eligió por su cuenta no se toca.
    foreach ($sub in @('.Current', $activeScheme) | Select-Object -Unique) {
        $openKey = "$baseKey\Apps\.Default\Open\$sub"
        $openVal = (Get-ItemProperty -Path $openKey -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        if (Test-ZKOwnedSoundPath -Path $openVal -RootDir $Root) {
            Set-RegValue -Path $openKey -Name '' -Value '' -Type String
            Write-Step "Sonido «Abrir programa» de ZK-Custom quitado de $sub (sonaba con cada proceso en segundo plano)" -Level Ok
        }
    }
    Set-RegValue -Path $baseKey -Name '' -Value $activeScheme -Type String
    Write-Step "Esquema de sonidos '$sc' aplicado y normalizado al 90 % ($($map.Count) eventos en .Current + $activeScheme)" -Level Ok
}
