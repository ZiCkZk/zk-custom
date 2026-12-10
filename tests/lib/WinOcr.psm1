# WinOcr.psm1 - OCR nativo de Windows (Windows.Media.Ocr, WinRT) para comprobar que un texto SE PUEDE LEER
# en pantalla, no solo que hay contraste. Sin dependencias externas. Idioma: el del perfil del usuario.

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime]

$script:AsTaskGeneric = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Wait-ZKWinRt($Operation, [Type]$ResultType) {
    $task = $script:AsTaskGeneric.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    if (-not $task.Wait(30000)) { throw 'OCR: la operacion WinRT supero 30 s.' }
    $task.Result
}

function Test-ZKOcrAvailable {
    try { [bool]([Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()) } catch { $false }
}

function Read-ZKOcrText {
    <# Devuelve el texto reconocido en una imagen PNG (lineas separadas por salto de linea). #>
    param([Parameter(Mandatory)][string]$Path)
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
    if (-not $engine) { throw 'OCR: no hay ningun idioma de reconocimiento instalado.' }
    $file = Wait-ZKWinRt ([Windows.Storage.StorageFile]::GetFileFromPathAsync((Resolve-Path -LiteralPath $Path).Path)) ([Windows.Storage.StorageFile])
    $stream = Wait-ZKWinRt ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    try {
        $decoder = Wait-ZKWinRt ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $bitmap = Wait-ZKWinRt ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        try {
            $result = Wait-ZKWinRt ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
            (@($result.Lines) | ForEach-Object { $_.Text }) -join "`n"
        } finally { $bitmap.Dispose() }
    } finally { $stream.Dispose() }
}

function ConvertTo-ZKOcrKey {
    <# Normaliza para comparar: minusculas, sin tildes y solo letras/cifras ("¿Desea ejecutar?" -> "deseaejecutar"). #>
    param([string]$Text)
    $d = ([string]$Text).ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $d.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -eq 'NonSpacingMark') { continue }
        if ([char]::IsLetterOrDigit($ch)) { [void]$sb.Append($ch) }
    }
    $sb.ToString()
}

function Test-ZKOcrExpected {
    <# Cada elemento de -Expected puede tener alternativas separadas por '|' (idiomas). Devuelve los que faltan. #>
    param([string]$OcrText, [string[]]$Expected)
    $key = ConvertTo-ZKOcrKey $OcrText
    @($Expected | Where-Object {
        $alts = @($_ -split '\|' | ForEach-Object { ConvertTo-ZKOcrKey $_ })
        -not ($alts | Where-Object { $_ -and $key.Contains($_) })
    })
}

Export-ModuleMember -Function Test-ZKOcrAvailable, Read-ZKOcrText, ConvertTo-ZKOcrKey, Test-ZKOcrExpected
