# Teclado integrado del Razer Blade 2020

**Beta sin probar en un Blade real.** Tecla solo cambia la iluminación en Windows y Linux.
Las [notas del protocolo](investigacion/notas/razer_blade_protocolo.md) y
[de plataforma](investigacion/notas/razer_blade_plataforma.md) distinguen los datos encontrados
en las fuentes de las decisiones que aún hay que comprobar.

## Qué se envía

El [catálogo de OpenRazer](https://github.com/openrazer/openrazer/blob/master/daemon/openrazer_daemon/hardware/keyboards.py)
y la [detección en OpenRGB](https://gitlab.com/CalcProgrammer1/OpenRGB/-/tree/master/Controllers/RazerController)
sirven de referencia para los identificadores y la interfaz. Solo se admite el fabricante USB
`1532` y los productos de `BladeCatalog` (los Blade que OpenRazer trata como teclado del portátil).
La interfaz de control es la de uso ratón (página 1, uso 2), no un número de interfaz fijo.
No se abre ninguna interfaz de escritura de texto.

El [formato de OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razercommon.h)
ocupa 90 bytes. hidapi antepone el identificador de informe `00`. Los bytes del informe son
`00 FF 00 00 00`, tamaño, clase, comando, 80 bytes de datos con relleno cero,
[XOR de los bytes 2 a 87](https://github.com/openrazer/openrazer/blob/master/driver/razercommon.c)
y un último cero. El identificador de transacción `FF` procede del
[controlador de teclados](https://github.com/openrazer/openrazer/blob/master/driver/razerkbd_driver.c).

La tabla del [diseño](superpowers/specs/2026-12-15-tecla-razer-blade-design.md#protocolo-lo-que-tecla-envía)
detalla cada tamaño y argumento. La compuerta del escritor y del transporte rechaza cualquier
otra forma, incluso con una suma válida.

| Uso | Clase y comando (hexadecimal) | Referencia |
| --- | --- | --- |
| Leer firmware y distribución | `00 81`, `00 86` | [OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razerchromacommon.c) |
| Leer y poner brillo | `0E 84`, `0E 04` | [OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razerkbd_driver.c) |
| Brillo alternativo si la primera lectura falla con 03 o 05 | `03 83`, `03 03` con LED 05 | [OpenRGB](https://gitlab.com/CalcProgrammer1/OpenRGB/-/tree/master/Controllers/RazerController) |
| Apagar, color estático, espectro, respiración, onda, reactivo y mostrar colores | `03 0A` | [OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razerchromacommon.c) |
| Seis filas de 16 colores, primera columna negra | `03 0B` | [OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razerkbd_driver.c) |

El Advanced 15 y el Pro 17 admiten onda y colores por tecla. En el Pro 17 se omite la
respiración. En los otros cinco modelos solo se configura una zona, incluso donde las fuentes
discrepan. La asignación de luces se aproxima con los datos de 2021 de
[Polychromatic](https://github.com/polychromatic/polychromatic/tree/master/data/devicemaps).
Falta confirmar la geometría, el sentido de las ondas, las respuestas del controlador en
Windows y la duración de los cambios tras suspender o apagar.

## Límites

Nunca se envían órdenes de ventilación, energía, batería, modo de dispositivo, logo, escritura
en flash ni actualización de firmware. El [controlador de portátiles](https://github.com/rnd-ash/razer-laptop-control)
documenta otras funciones que comparten dispositivo. Tecla solo muestra filas con `05 00`.
El guardado aplica primero el efecto y luego el brillo. Solo el brillo se puede releer.
Un estado ocupado que persiste tras las cinco relecturas se cuenta como aceptado y queda en
el diagnóstico. Esta decisión sigue el [tratamiento de respuestas de OpenRazer](https://github.com/openrazer/openrazer/blob/master/driver/razerkbd_driver.c)
y requiere validación con hardware.

## Licencias

Tecla (MIT) implementa el protocolo a partir de los datos observados en las fuentes.
No incorpora código ni dibujos de OpenRazer y OpenRGB (GPL 2 o posterior),
razer-laptop-control (GPL 2) ni Polychromatic (GPL 3). La biblioteca hidapi se distribuye
con sus propias licencias.
