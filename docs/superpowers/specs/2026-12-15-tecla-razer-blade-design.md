# Tecla y el teclado integrado del Razer Blade 2020: diseño

Fecha: 2026-12-15. Pedido del usuario: «Razer Blade 2020: quiero que revises la documentación del
teclado para que se pueda también configurar un teclado que esté dentro del mismo laptop. Que te dé
la opción y te lo detecte.»

Se apoya en el diseño de Windows y Linux (`2026-12-13-tecla-windows-linux-design.md`) y en su
contrato (`desktop/PUENTE.md`). Las notas de la investigación, con cada dato y su fuente, están en
`docs/investigacion/notas/razer_blade_protocolo.md` y `razer_blade_plataforma.md`.

## Qué se quiere y por qué

Tecla hoy solo configura teclados AULA. Se quiere que, en un Razer Blade de 2020, Tecla encuentre
sola el teclado del propio laptop, lo ofrezca como un teclado más y deje configurarlo. En Windows
eso hoy exige Razer Synapse (pesado, con cuenta); en Linux Razer no ofrece nada.

## Lo que dice la documentación

- **Razer no publica cómo se le habla al teclado.** Lo único oficial es el Chroma SDK: solo
  Windows, exige Synapse abierto, las luces duran mientras la app está viva y no maneja el brillo.
  No sirve para una app que también corre en Linux y sin Synapse.
- El protocolo se conoce por tres proyectos abiertos que lo usan en estos mismos laptops:
  OpenRazer, OpenRGB y razer-laptop-control. Los tres son GPL y Tecla es MIT: **se reimplementa
  desde los hechos (bytes, posiciones, tiempos); no se copia código, tablas ni dibujos.**
- **Solo luces.** El teclado no guarda teclas ni macros (Synapse lo hace por software), así que no
  hay nada de eso que configurar.
- **No se puede leer qué luces tiene.** Se lee el brillo, la versión del firmware y la
  distribución del teclado; el efecto y los colores solo se escriben.
- **El mismo dispositivo USB maneja los ventiladores, el modo de energía y el límite de carga de
  la batería.** Eso no se toca nunca.
- Synapse (Windows) y OpenRazer (Linux) también le escriben: el último que escribe gana.
- Nadie reporta un Blade dañado por comandos de luces.

Los siete modelos de 2020 (fabricante USB `1532`), y lo que las fuentes confirman de cada uno:

| Id | Modelo | Luces | Efectos confirmados |
|---|---|---|---|
| `0253` | Blade 15 Advanced (2020) | por tecla, 6×16 | apagado, estático, respiración, espectro, onda, reactivo, por tecla |
| `0256` | Blade Pro 17 (2020) | por tecla, 6×16 | apagado, estático, espectro, onda, reactivo, por tecla |
| `0255` | Blade 15 Base (principios de 2020) | una zona | apagado, estático, respiración, espectro, reactivo |
| `0268` | Blade 15 Base (finales de 2020) | una zona | los mismos |
| `0252` | Blade Stealth 13 (principios de 2020) | una zona | los mismos |
| `0259` | Blade Stealth 13 (finales de 2020) | una zona | los mismos |
| `026A` | Razer Book 13 (2020) | una zona | los mismos |

OpenRGB trata al `0268` y al Book como «por tecla», pero nadie documenta haberlo probado: aquí
quedan como una zona.

## Metas

- En Windows y Linux, Tecla detecta sola el teclado integrado de esos siete modelos y dice cuál
  es («Razer Blade 15 Base (principios de 2020) · Teclado integrado»).
- Si además hay un teclado AULA conectado, la persona **elige** cuál configurar.
- Iluminación: brillo, efecto, color y velocidad donde aplican; **colores por tecla** en el
  15 Advanced y el Pro 17.
- Funciona sin Synapse y sin OpenRazer, y sin permisos de administrador en Windows.
- Se puede ver funcionando sin tener el laptop (teclado simulado).
- La app del Mac y todo el camino de los teclados AULA no cambian.

## Lo que no entra

- Teclas y macros: el teclado no las guarda.
- Ventiladores, modos de energía, límite de carga, modo de dispositivo: **nunca**.
- El logo de la tapa (encender/apagar en los modelos por tecla). Queda para después.
- Otros años de Blade y los demás productos Razer: siguen como «reconocidos».
- Efectos «starlight», respiración de dos colores y «ripple».
- Volver a poner las luces sola al encender o al despertar. No se sabe qué conserva el teclado;
  se decide cuando alguien lo pruebe en un Blade.
- Copias de seguridad de este teclado: no hay nada que se pueda leer para copiar.
- Coordinarse con Synapse (su candado interno). Se avisa y nada más.

## Lo que haría de esto un fracaso

- Que un comando fuera de la lista llegue al controlador del laptop.
- Cambiar algo del Mac o del camino AULA.
- Decir «guardado» sin que el teclado lo haya aceptado, o prometer una copia que no existe.
- Dar acceso en Linux a lo que la persona teclea en su laptop (ver «Linux»).
- Publicarlo como estable sin que nadie lo haya probado en un Blade.

## Restricción que manda

Aquí no hay ningún Razer Blade. Todo se construye contra un teclado simulado y se compila en
Windows y Linux por GitHub Actions. Por eso: es **beta**, la primera vez pide confirmación
diciendo que nadie lo ha probado, la compuerta solo deja pasar formas exactas, y el diagnóstico
que la persona puede copiar trae todo lo necesario para corregir a distancia (modelo, interfaces
encontradas, firmware, último estado que contestó el teclado).

## Caminos considerados

1. **Un camino propio, en paralelo al de AULA (elegido).** La familia Razer vive aparte en
   `TeclaKit/Razer/`, con su monitor, su compuerta y su modelo en el núcleo; el puente decide cuál
   teclado mostrar. No toca ningún tipo compartido con el Mac ni con AULA. Costo: algo de
   estructura repetida (un segundo monitor, un segundo modelo de guardado).
2. **Meterlo en el camino AULA** (casos nuevos en `ConnectionKind`, `DeviceTransport`,
   `KeyboardState`, `SaveLink` y cada `switch` de `AppModel`). Obliga a tocar código que el Mac
   ejecuta, para un teclado que el Mac nunca verá. Más riesgo y ninguna ventaja.
3. **El Chroma SDK oficial.** Solo Windows con Synapse, sin brillo ni permanencia. Descartado.
4. **Apoyarse en OpenRazer en Linux.** Exige instalar un módulo del kernel aparte y no existe en
   Windows. Descartado.

## Protocolo (lo que Tecla envía)

Informe de 90 bytes, enviado y leído como informe de *feature* con id 0: por hidapi son **91
bytes**, el primero `00`.

| Posición (en los 90) | Campo |
|---|---|
| 0 | estado: `00` al enviar; respuesta `01` ocupado, `02` bien, `03` falló, `04` sin respuesta, `05` no soportado |
| 1 | id de transacción: **`FF`** |
| 2–3 | paquetes restantes: `00 00` |
| 4 | tipo: `00` |
| 5 | tamaño de los datos |
| 6 | clase |
| 7 | comando (bit 7 = lectura) |
| 8–87 | datos, resto en cero |
| 88 | suma: XOR de los bytes 2 a 87 |
| 89 | `00` |

Ejemplo, estático rojo: `00 FF 00 00 00 04 03 0A 06 FF 00 00`, ceros, suma `F4`, `00`.

Comandos permitidos (la lista completa; cualquier otra cosa se rechaza):

| Qué | Clase, comando | Tamaño | Datos |
|---|---|---|---|
| Leer firmware | `00 81` | `02` | — (respuesta: mayor, menor) |
| Leer distribución | `00 86` | `02` | — (respuesta: id de distribución, variante) |
| Leer brillo (A) | `0E 84` | `02` | `01` (respuesta: brillo en el 2.º dato) |
| Poner brillo (A) | `0E 04` | `02` | `01 b` |
| Leer brillo (B) | `03 83` | `03` | `00 05` (respuesta: brillo en el 3.er dato) |
| Poner brillo (B) | `03 03` | `03` | `00 05 b` |
| Apagado | `03 0A` | `01` | `00` |
| Estático | `03 0A` | `04` | `06 R G B` |
| Espectro | `03 0A` | `01` | `04` |
| Respiración de un color | `03 0A` | `08` | `03 01 R G B` |
| Respiración al azar | `03 0A` | `08` | `03 03` |
| Onda | `03 0A` | `02` | `01 d`, `d` = `01` o `02` |
| Reactivo | `03 0A` | `05` | `02 v R G B`, `v` de `01` a `03` |
| Fila de colores | `03 0B` | `34` | `FF fila 00 0F` + 16 × `R G B`, fila de 0 a 5 |
| Mostrar los colores por tecla | `03 0A` | `02` | `05 00` (sin guardar en la memoria flash) |

- Brillo `b` de `00` a `FF`. Variante A es la de OpenRazer para laptops; la B, la de OpenRGB. Al
  conectar Tecla lee con A; si el teclado contesta `03` o `05`, usa B para leer y poner. La
  variante elegida sale en el diagnóstico.
- Onda, filas y «mostrar» solo para los modelos por tecla (`0253`, `0256`); respiración no para
  el `0256`.
- La columna 0 no tiene luz en ninguna fila: va siempre en negro.
- **Nunca**: clase `0D` (ventiladores, energía), `07` (batería), `00 04` (modo de dispositivo),
  `02`, `0F`, `03 00`/`03 02` (logo), «mostrar» con `01` (escribe en flash), y todo lo no listado.

Intercambio: enviar, esperar 2 ms, leer. Una respuesta vale si mide 91 bytes, empieza por `00` y
trae la misma clase y el mismo comando. No se le exige más: OpenRazer, que es quien usa `FF` en
estos modelos, no compara el id de transacción ni la suma de la respuesta; si no cuadran, se anota
en el diagnóstico y se sigue. Si no vale, o viene con estado `00` o `01`, se relee cada
10 ms hasta 5 veces. `02` es éxito; `03`, `04` y `05` son error y no se reintenta. Si tras las
relecturas la respuesta válida sigue en `01` (ocupado), se da por aceptado, como hace OpenRazer, y
el diagnóstico cuenta cuántas veces pasó. Sin ninguna respuesta válida se reenvía el mismo informe
una vez más (todos son repetibles) y luego se da por fallado. 10 ms entre comandos. Un intercambio
a la vez.

## Arquitectura

```
TeclaKit/Razer/            protocolo, catálogo, compuerta, escritor, dibujo, Blade simulado  (Swift puro)
TeclaKit/Portable/         BuiltInKeyboardMonitor (hidapi; no existe en el Mac)
TeclaApp/BuiltIn/          BuiltInKeyboardModel (estado, borrador, guardado, lo último guardado)
TeclaApp/Bridge/           el puente elige qué teclado mostrar y a cuál van los pedidos
desktop/src/               selector de teclado, cabecera y notas para el teclado integrado
```

- **Catálogo** (`BladeCatalog`): los siete ids → nombre, si es por tecla, efectos. Es la única
  lista de ids; de ella salen el monitor, la regla de Linux y la exclusión de «reconocidos».
- **Compuerta** (`RazerSafetyGate`): comprueba el informe entero antes de enviarlo —91 bytes,
  cabecera, suma, relleno en cero y una de las formas exactas de la tabla, según el modelo—. Se
  comprueba dos veces, como en AULA: en el escritor y otra vez en el transporte.
- **Transporte** (`RazerTransport`: `exchange(informe) → respuesta`): sobre `HidHandle`
  (`sendFeature` / `getFeature(reportID: 0, length: 91)`), con la misma cola en serie, tiempo
  límite de 3 s y «muerto tras dos fallos seguidos» del transporte de cable.
- **Monitor** (`BuiltInKeyboardMonitor`): busca solo los ids del catálogo. Abre la entrada con
  **interfaz 2, página de uso `0x01`, uso `0x02`** (la que usan OpenRGB y OpenRazer). No abre las
  interfaces por las que se teclea, y nunca en exclusiva. Si el teclado está pero esa entrada no
  aparece o no abre, lo dice y deja la lista de interfaces en el diagnóstico. En Windows mira la
  foto de presencia sin tráfico y enumera solo cuando cambia; en Linux enumera cada 5 s.
- **Escritor** (`BladeLightingWriter`, actor): identifica (firmware, distribución, brillo) y
  guarda. Respeta la misma regla de teclado quieto que AULA, también para leer: nada sale mientras
  hay una tecla pulsada ni dentro de los 400 ms siguientes; en Wayland, solo con la ventana delante.
- **Modelo del núcleo** (`BuiltInKeyboardModel`): estado del teclado integrado, borrador, guardado
  con su confirmación, y lo último que Tecla guardó (un archivo por modelo en la carpeta de datos).
  `AppModel` no cambia.
- **Reconocidos**: los siete ids dejan de salir en «otros teclados reconocidos».

### Guardar

1. La persona pulsa «Guardar». La primera vez en cada arranque, Tecla pregunta (ver textos).
2. Espera a que el teclado esté quieto (hasta 10 s; si no, «estabas escribiendo» y no envía nada).
3. Envía el efecto. Por tecla: las 6 filas y luego «mostrar».
4. Envía el brillo (después del efecto: en un Blade antiguo, poner un efecto con el brillo en 0
   dejó la luz apagada).
5. Lee el brillo.
6. Si el teclado aceptó cada comando: «Guardado», y recuerda lo guardado con el brillo que el
   teclado dijo tener. Si ese brillo no es el enviado (el teclado puede redondearlo, o las teclas
   Fn cambiarlo), lo dice: «Guardado. El teclado quedó con el brillo en 78 %.» Si el brillo no se
   pudo leer: «Guardado, pero no se pudo comprobar el brillo.» Si un comando falló: dice cuál y
   con qué estado, y no recuerda nada.

«Guardado» significa aquí que el teclado aceptó cada comando: no hay copia previa (no se puede
leer) ni relectura del efecto (tampoco). Una diferencia en el brillo no es un error, porque no se
sabe si este teclado guarda los 256 niveles tal cual.

### Lo que ve la persona

- **Cabecera:** «Razer Blade 15 Advanced (2020)» / «Teclado integrado». Sin batería.
- **Selector:** solo si hay más de un teclado que Tecla sabe configurar (el integrado y un AULA).
  Con los dos, la primera vez queda elegido el AULA (enchufarlo es lo deliberado) y después se
  respeta lo último que la persona eligió. Con uno solo, se muestra ese. Un Blade detectado
  aparece siempre, aunque todavía no se pueda usar (falta el permiso en Linux, o no aparece la
  interfaz esperada): su renglón lo dice («Falta un permiso») y al elegirlo se ve qué hacer.
- **Teclado:** modelo, «Teclado integrado», firmware, y el dibujo.
- **Iluminación:** efectos del modelo; brillo de 0 a 100 %; velocidad solo en «Reactivo» (3
  niveles); color en «Estático», «Respiración» y «Reactivo»; el interruptor «Multicolor» en
  «Respiración» la pone al azar; «Personalizado» (por tecla) en los dos modelos que lo tienen.
  «Guardar» está siempre disponible con el teclado listo, porque Tecla no sabe qué tiene puesto.
- **Renglones fijos en Iluminación:** «Este teclado no deja leer sus luces: Tecla te muestra lo
  último que guardó ella, que puede no ser lo que tiene ahora.» En Windows además: «Si Razer
  Synapse está abierto puede volver a poner sus propias luces. Ciérralo si las de Tecla no se
  quedan.» En Linux con OpenRazer cargado: «OpenRazer también maneja este teclado y puede cambiar
  lo que guardes aquí.»
- **Copias:** «Hacer copia ahora» apagado, con «El teclado integrado no deja leer lo que tiene,
  así que no hay nada que copiar.»
- **Primera vez que se guarda:** «¿Guardar en el teclado del laptop?» — «Tecla le enviará estas
  luces al teclado integrado de tu Razer. Este teclado no deja leer lo que tiene ahora, así que no
  se puede hacer una copia antes: lo que guardes reemplaza sus luces, y puedes cambiarlas otra vez
  cuando quieras. Esta función es nueva y todavía nadie la ha probado en este modelo.»
- **El dibujo** es el de un Blade de 15" (6 filas). La correspondencia tecla ↔ luz no está
  publicada para 2020: se usa la del mapa de 2021 (Shift derecho largo y flechas en la última
  fila, que es la distribución que estrenaron los modelos de 2020) y se marca como aproximado. Es
  una tabla de datos, para poder corregirla sin tocar código cuando alguien lo pruebe. La barra
  espaciadora se pinta en sus tres celdas posibles (fila 5, columnas 6, 7 y 8).
  Distribución leída `1` (EE. UU.) → dibujo ANSI; cualquier otra → dibujo ISO.

### Cambios al puente (`desktop/PUENTE.md`)

- `state.keyboards`: los teclados presentes que Tecla sabe configurar, se puedan usar ya o no,
  `[{"id":"aula","name":"AULA F99 Pro","detail":"Cable USB","selected":true}, {"id":"builtIn",…}]`.
  Vacía si no hay ninguno. Pedido nuevo `keyboard.select` con `keyboard`: `"aula"` o `"builtIn"`;
  se rechaza mientras se está guardando o hay una pregunta (`confirm`) abierta. Cada teclado
  conserva su propio borrador al cambiar.
- **Siguen al teclado elegido:** `connection`, `keyboard`, `battery`, `lighting`, `confirm`,
  `tray.tooltip`, `backups.canBackupNow` y `backups.note`, y los pedidos `lighting.*`,
  `confirm.*` y `backup.now` (con el integrado elegido, `backup.now` se rechaza).
- **Son de la app, no del teclado elegido:** `app` (con `focusNote`), `others`, `backups.folder`
  y `backups.items` (las copias de los AULA se siguen viendo), `diagnostics` (trae los dos
  teclados) y los avisos `notify` de batería del AULA. `recheck` vuelve a buscar los dos.
- `connection.kind` gana `"builtIn"`.
- `keyboard.hasBattery` (bool): con `false` la ventana no muestra nada de batería.
- `keyboard.code`: en el integrado, el id USB (`"1532:0253"`).
- `lighting.notes`: lista de renglones que la ventana muestra arriba de Iluminación (vacía en AULA).
- `lighting.save.link` gana `"builtIn"`.
- `draft.perKey`: tantos colores como luces tenga ese teclado (126 en AULA, 96 en un Blade por
  tecla); `layout.keys[].index` apunta ahí.
- `backups.note`: `null` o el renglón que explica por qué no se puede copiar.
- Modo demostración: `TECLA_DEMO=blade` (Blade 15 Base simulado), `blade-rgb` (15 Advanced
  simulado) y `ambos` (AULA y 15 Advanced, para ver el selector). `TECLA_DEMO=1` sigue igual.

### Linux

- Hace falta permiso sobre el nodo `hidraw` de la interfaz 2. La regla de Tecla gana dos líneas
  que lo dan **solo a esa interfaz**, no a las dos por las que se teclea: dar acceso a esas dejaría
  que cualquier programa de la persona leyera lo que escribe.
- El comando de una línea que Tecla ofrece cuando falta el permiso escribe la regla completa.
- Si el módulo `razerkbd` (OpenRazer) está cargado, se avisa; no se le quita el teclado.

### Windows

- hidapi abre esa interfaz sin acceso de lectura/escritura (es un «ratón» del sistema) y los
  informes de *feature* funcionan igual. No hace falta administrador. No confirmado en un Blade real.

## Pruebas

- Informe: ida y vuelta, suma (`F4` para el ejemplo), respuesta con cada estado.
- Compuerta: cada forma permitida pasa; cada forma de la lista «nunca», un byte de más, un relleno
  no cero, una suma mala, y un efecto que el modelo no tiene, se rechazan. La prueba enumera el
  conjunto permitido completo, como en AULA.
- Escritor contra el Blade simulado: orden efecto → brillo → relectura; teclado ocupado; estado
  `05` en el brillo A → cambia a B; estado `03` en un paso → error y nada recordado; escribir
  mientras se teclea → no sale nada.
- Monitor con el `FakeHidBackend`: elige la interfaz 2/0x01/0x02 entre varias entradas; teclado
  presente sin esa entrada; sin permiso; desaparece y vuelve.
- Puente: `keyboards`, `keyboard.select`, guardado completo en los tres modos de demostración, la
  confirmación, y que con el integrado elegido ningún pedido llega al teclado AULA ni al revés.
- La regla de Linux del paquete es igual a la constante del núcleo.
- Mac: mismas pruebas de siempre en verde y cero avisos.

## Decisiones tomadas sin preguntar

- Camino paralelo, sin tocar AULA ni el Mac.
- Los siete modelos de 2020; por tecla solo en los dos que las dos fuentes confirman.
- Sin logo, sin reaplicar al arrancar, sin copias: se dice claro en la app.
- Brillo en porcentaje; id de transacción `FF`; variante de brillo A con caída a B.
- «Guardado» = el teclado aceptó cada comando; el brillo releído se informa, no decide. Un
  «ocupado» que no pasa se da por aceptado.
- El mapa de teclas de 2021 para los dos modelos por tecla, marcado como aproximado.
- Un Blade detectado pero no usable aparece igual en el selector, con lo que falta.
- En Linux, permiso solo sobre la interfaz 2.
- Se entrega como beta sin probar en un Blade; se le preguntará al usuario qué modelo tiene y si
  puede probarlo.
