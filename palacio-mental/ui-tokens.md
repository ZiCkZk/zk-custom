# UI tokens — ZK-Custom (WPF)

## Dónde viven
- XAML embebido en `Wizard.ps1` (here-string desde `<Window …>`, ~línea 2467).
- `<Window.Resources>`: estilos `Button`, `Primary`, `Seg`, `Link`, `Card`, `ScrollBar`, `CheckBox`, `TextBox`.
- `$UiKeys` (~línea 2784): mapea hex del XAML → `DynamicResource C_*`.
- `Set-UiTheme $p` (~línea 2893): recalcula los `C_*` desde la paleta activa o la de Windows.
- `UiB 'C_Key'` obtiene un pincel; `B $hex $alpha` crea uno seguro; `Set-Res` enlaza recurso.
- Colores siempre vía `ConvertTo-ZKSafeColor` / `ConvertTo-ZKSafeBrush` (fallback `#7AA2F7`).
- Vista previa dibujada a mano: `Render-Desktop` + `Txt` (DrawingContext).

## Paleta base (Tokyo Night, por defecto)
- `C_Bg` #1A1B26 — fondo ventana.
- `C_Panel` #16161E — paneles laterales.
- `C_Surface` #24283B — tarjetas, botones, cajas.
- `C_Text` #C0CAF5 — texto principal.
- `C_Sub` #9AA5CE — texto secundario.
- `C_Muted` #565F89 — notas, hover de tarjeta.
- `C_Accent` #7AA2F7 — primario, selección, botón Primary.
- `C_Accent2` #BB9AF7 — títulos de grupo.
- `C_Border` #3B4261 — bordes, thumb de scroll.
- `C_Hover` #1F2335 · `C_Sel` #2A3050 (75 % surface + 25 % accent).
- `C_Link` #7DCFFF · `C_Warn` #E0AF68 · `C_Glass` #CC16161E (panel al 80 %).
- Texto sobre acento: `#111111` o `#FFFFFF` según luminancia (`$State.UiOnAccent`).
- Colores de carpetas: `$FolderColors` (10 hex, ~línea 1915).
- Degradado `Wall`: #3D59A1 → #9D7CD8 → #FF9E64.

## Tipografía
- UI: `Segoe UI Variable Text, Segoe UI`, 13 px.
- Display (reloj de previa): `Segoe UI Variable Display`, Light.
- Mono: `Consolas` en previas; Nerd Fonts en catálogo de terminal.
- Pesos: SemiBold para títulos/estado; tamaños 10–15 px en paneles.

## Formas y estados
- Botón: CornerRadius 8, padding 14,7, borde 1; hover → borde acento; deshabilitado opacidad 0,45.
- Tarjeta: CornerRadius 10, borde 2; hover `C_Muted`; seleccionada `C_Accent` + fondo `C_Sel`.
- Segmentado: CornerRadius 6; marcado → fondo `C_Border`.
- Paneles: Border CornerRadius 6–10, padding 10–14.
- Ventana: 1360×840 (mín. 820×540), centrada.

## Animaciones
- Storyboards en DataTemplate de tarjetas (cristal: TranslateX ±34, 2,4 s, AutoReverse; estela: StrokeDashOffset).
- Solo corren en tarjetas visibles con `Animate=Yes`.
- Bajos recursos: se quitan `*.Effect`, escalado LowQuality y 15 fps.
- `wizard.safeRender` en config → render por software.

## Reglas
- No usar `ColorConverter` sobre texto sin validar.
- Decimales en XAML con `InvariantCulture` (cultura española).
- Pinceles nuevos congelados (`Freeze()`) antes de asignarlos a recursos.
