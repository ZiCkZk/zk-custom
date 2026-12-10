# BACKLOG_V2 — Ideas y mejoras congeladas hasta después de la v1.0

Nada de esta lista se implementa mientras haya bugs abiertos en [BUGS_V1.md](BUGS_V1.md).
Cada entrada: qué es, dónde surgió y por qué se aplazó.

| ID | Idea / mejora | Origen | Notas |
|---|---|---|---|
| V2-001 | Integrar la regresión visual (`tests\golden`) como suite opcional `-Golden` de `tests\Invoke-ZKTestBench.ps1` y del informe `REPORT-PENDIENTES-1A1.md`. | Montaje del banco Golden (09/12/2026) | Hoy se ejecuta por separado; unificarlo no es necesario para estabilizar. |
| V2-002 | Sacar `config.json` y `profiles/autosave-anterior.json` del control de versiones (son estado del usuario y ensucian `git status` en cada uso). | Montaje del banco Golden (09/12/2026) | Afecta a la portabilidad documentada en README; decidir con calma. |
| V2-003 | Reparar o retirar el modo antiguo `Wizard.ps1 -SelfTest -Snapshot` (índices de pasos desfasados, espera fija de 9 s y búsqueda en Wallhaven por red). | Análisis del código (09/12/2026) | Sustituido en la práctica por `tests\golden`. |
| V2-004 | Retirar o reescribir la suite antigua `tests\visual` (app sintética): `Capture-ZKWindowBitmap` elige el método de captura con MÁS contraste, y `PrintWindow` dibuja sin la composición de DWM. Por eso da PASS aunque el usuario vea la ventana rota. | Montaje de la batería de terceros (09/12/2026) | La batería `tests\thirdparty` ya mide la pantalla compuesta. Ojo: es código de pruebas, no del producto. |
| V2-005 | Aislar también la importación de paquetes de orbs en `Start-ZKCatalogSyncJob` (`modules\CatalogExpanderAgent.psm1`): hoy importa desde `assets\orbs\packs\` sobre el repositorio real aunque lo llame `-SelfTest`. Añadir un destino configurable (como `-IndexOutDir`) y que TEST 6a lo apunte a `$env:TEMP`. | Aislamiento de `-SelfTest`, commit 357940f (10/12/2026) | En v1.0 no hay riesgo práctico: sin paquetes pendientes no se escribe nada, y TEST 18 fallaría si algo cambiase en `catalog\generated\`. No cubre `assets\orbs\`. |
| V2-006 | Interfaz para la lista blanca del cristal interior (`compat.glassApps`): una cuarta lista en *Programas excluidos del Cristal* y que *Excluir ventana abierta* ofrezca también «Cristal completo». Hoy solo se edita en `config.json`. | Paso 1, lista blanca del cristal (BUG-006/007, 10/12/2026) | Congelación de funciones de la v1.0: la UI tocaría `Wizard.ps1` y el banco Golden. |
