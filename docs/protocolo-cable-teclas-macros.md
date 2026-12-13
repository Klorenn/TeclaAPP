# Mapa de teclas y macros por cable en el AULA HUB (lectura estática del JS oficial)

Fecha: 2026-12-13. No se ejecutó nada del JS ni se habló con ningún dispositivo HID. Los datos reales se decodificaron en local con Python.
Sigue el método y las convenciones de [protocolo-cable-hub.md](protocolo-cable-hub.md) (PCH) y [colores-por-tecla.md](colores-por-tecla.md) (CPT).

## 0. Resumen

- **Mapa de teclas = 126 entradas de 4 bytes big-endian (504 B) por capa.** La entrada *i* es la tecla con `pos = 8 + 4·i`, el mismo índice que los colores por tecla. Por cable y por receptor se decodifican con **la misma función** (`Os`), así que el bloque del receptor (`0x41`) y el del cable (`0x83`) tienen el mismo formato.
- **Leer:** `06 83 LL 00 01 00 F8 01` + ceros, donde `LL = (capa & 3) | (sistema & 1) << 2`. El HUB siempre usa sistema 0 y capas 0, 1 y 2. Es 1 SET y 1 GET.
- **Escribir una tecla:** leer la capa (`0x83`), cambiar **solo** esa entrada y reescribir el bloque entero con **1 SET** `06 03 LL 00 01 00 F8 01` + 504 B + relleno. El HUB pone **`5A A5` en los datos 510–511** (bytes 518–519 de la trama), fuera de los 504 B. No hay checksum, ni orden de «guardar», ni GET de confirmación.
- **Macros:** una sola página de **512 B**. Lectura: `06 85 00 00 01 00 00 02`. Escritura: **1 SET** `06 05 00 00 01 00 00 00` + 512 B. El campo de longitud va a **0** porque `512 & 0xFF = 0` (es así en el código del HUB). Dentro de la página hay un directorio `[offset u16 LE, tamaño u16 LE]` por macro y, después, para cada macro, `[largo del nombre][nombre UTF-8][eventos de 4 B]`.
- **Una tecla que lanza una macro** vale `03 MM NN II`: MM = modo (1 = N veces, 2 = repetir hasta que se pulse otra tecla, 4 = repetir mientras se mantenga), NN = número de veces (solo en el modo 1; si no, 1) e II = índice de la macro en el directorio. El HUB **escribe primero la tecla y después la página de macros**.
- **«Restaurar» en el HUB no lee nada del teclado.** Escribe el `keyValue` de la tabla del modelo que lleva el JS (`Device_Pos_F99Pro`). **En el F99 Pro esa tabla no coincide con el teclado real**: la fila F está corrida una posición (el HUB llama «F2» a la posición donde el teclado tiene F1), le falta RCtrl y tiene marcadores falsos en el bloque de navegación (§E, §G). Tecla debe restaurar desde una copia del mapa del propio teclado, nunca desde esa tabla.
- **Peligro:** la capa 1 (Fn) del F99 Pro real contiene `07 00 00 04` en Esc (según la comunidad, borra el teclado a valores de fábrica si se mantiene pulsada), `07 00 00 05..08` (conexiones) y `07 00 00 18/19/1A` (modo del sistema). El HUB nunca escribe entradas `07`/`08` ni `0`, porque solo ofrece los 150 valores de `keysMap_f87`. Tecla debe hacer lo mismo con una lista blanca.

## 1. Fuentes y método

- `DPk7Oogo.js` (drivers): offsets en bytes del archivo **crudo** `hubjs/DPk7Oogo.js`. El código del cable es `jpt` (@1925327–1967490) y el del receptor `i3t` (@2034162–2070665). Las demás coincidencias son clases muertas (PCH 2.5).
- **Novedad respecto a PCH/CPT:** los chunks que allí faltaban **sí están** en `webdrivers/dl1/hub_aula/`: `Bd0l4rHf.js` (Key_Class, mapDeps 0x31 de `Ge`), `CFqtti8j.js` (Info_Class), `DhYlHwi2.js` (tablas de posiciones) y `BNXf5eL7.js` (Version_Class). Sus offsets «crudo» son de esos archivos. Cuando el texto crudo está cifrado con RC4, cito la copia descifrada `derived/aula_Bd0l4rHf.deob.js` o `derived/aula_CFqtti8j.clean.js` (desof., offset de carácter).
- Datos reales: `Backups/2026-12-12_174629-f99Pro-receptor/` (`keymap-0.bin`, idéntico a `docs/datos-reales/f99pro-receptor-keymap0.bin`; `keymap-1.bin`; `macros.bin`), leídos por el receptor.

## A. Leer el mapa (`0x83`)

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| A.1 | Petición: `[0x83, (capa&3) \| (sistema&1)<<2, 0, 1, 0, 0xF8, 0x01]` (total 1, índice 0, len 0x01F8 = 504). En la trama: `06 83 LL 00 01 00 F8 01` + 512×`00`. Luego GET inmediato, sin reintento y con 3 s de timeout (PCH 3.4). | `DPk7Oogo.js` @1931121, crudo: `[131,a&3\|((e[…]??0)&1)<<2,0,1,0,248,1]` | alta |
| A.2 | La respuesta se trata como siempre: se quita el ID, se exige longitud ≥7 y los datos son `t.slice(7)`. Con **todos** los grupos de 4 bytes de esos datos se forma `c = b0<<24\|b1<<16\|b2<<8\|b3` (big-endian). **No se exige que midan exactamente 504**: si llegan 512, salen 128 entradas. | @1953939, crudo: `a[s]<<24\|a[s+1]<<16…` | alta |
| A.3 | Cada valor *i* se convierte en `{value, pos: 8+4·i, light_pos: 8+i, type, macroIndex…}`. `pos` es el mismo índice que el de los colores por tecla (CPT 2.4). **Se confirma `(pos−8)/4`.** | `Os` @1914769; `pos:8+a*4` @1915559 | alta |
| A.4 | Capas: el UI de teclas (`getFnList`) ofrece 3: «Base Layer», «Fn1 Layer» y «Fn1 Layer» (etiqueta repetida), que son `FnLevel` 0, 1 y 2. El receptor las guarda como `normal`, `fn` y `fn1`. | `derived/aula_Bd0l4rHf.deob.js` getFnList (desof. ~31429); `i3t` @2038164 | alta |
| A.5 | Win/Mac: el driver admite `sistema` (bit 2 de `LL`), pero Info_Class fija `FnMode:'win'` y todo el UI pasa `system: FnMode==='win' ? 0 : 1`, así que **el HUB solo usa sistema 0**. No sé si el firmware tiene tablas aparte para sistema 1. | `aula_CFqtti8j.clean.js` desof. @6990/@7907 (`'FnMode':'win'`); Key_Class setKey @10578 | alta (HUB); desconocido (firmware) |
| A.6 | El mismo bloque por el receptor: `[0x41, 0, sistema<<7, capa<<4, 0,0,0]`, en paquetes de 14 B que se decodifican con el mismo `Os`. **El formato del bloque es el mismo en `jpt` y en `i3t`.** | `i3t` @2038164; `pos:8+a*4` @2040117 | alta |

## B. Codificación de una entrada (4 bytes, big-endian `[b3 b2 b1 b0]`)

Tablas: `UV` (nombres para leer, @1891389), `Ti` (códigos de los eventos de macro, @1917005), `Os` (tipo, @1914892–1915021) y **`keysMap_f87`** (lo que el UI deja asignar: 150 valores, `DhYlHwi2.js` crudo @135742).

| b3 (tipo) | Forma | Qué es | Fuente | Conf. |
|---|---|---|---|---|
| `00` | `00 00 00 UU` | Tecla HID (A = `04`, Esc = `29`, F9 = `42`) | `keysMap_f87`; `UV` | alta |
| `00` | `00 MM 00 00` | Modificador solo, un bit por tecla: `01` LCtrl, `02` LShift, `04` LAlt, `08` LWin, `10` RCtrl, `20` RShift, `40` RAlt, `80` RWin | `UV` (`131072,"L_shift"`…) | alta |
| `00` | `00 MM UU 00` **o** `00 MM 00 UU` | Combinación de modificadores y tecla. `UV` da las dos formas como alias. `keysMap_f87` usa casi siempre `00 MM UU 00` (Alt+Tab `00 04 2B 00`, Ctrl+X `00 01 1B 00`, Ctrl+Alt+Supr `00 05 4C 00`), salvo Ctrl+Esc `00 01 00 29`. La capa Fn real usa `00 04 00 2B` y `00 08 00 08`. | `UV` (pares `0x42b00`/`0x4002b`) | alta (que existan); baja (en qué se diferencian para el firmware) |
| `01` | `01 BB 01 00` o `01 BB 00 01` | Botón del ratón: 1 izq., 2 der., 3 central, 4 atrás, 5 adelante. **Solo aparece en `UV`**: `keysMap_f87` no lo ofrece, así que el HUB de esta familia no lo escribe. | `UV` (`0x1010100 mouse-left`…) | alta |
| `02` | `02 00 HH LL` | Uso *consumer* de 16 bits: `CD` reproducir/pausa, `E2` silencio, `E9`/`EA` volumen +/−, `B5`/`B6` siguiente/anterior, `0223` navegador, `0192` calculadora, `018A` correo, `0194` Mi PC, `022A` favoritos, `006F`/`0070` brillo de pantalla ±. `UV` acepta también `02 LL HH 00`. | `keysMap_f87`; `UV` | alta |
| `03` | `03 MM NN II` | Macro (§D.6). Al leer, `Os` toma `macroType = b2`, `macroNum = b1` y `macroIndex = b0`. | `case 3:u="M"` @1914959; @1940784 | alta |
| `07` | `07 00 00 XX` | «Especial». `Os` solo le pone nombre («S») si la capa ≠ 0. **El HUB no tiene ninguna tabla de estas funciones ni las escribe.** Significados (solo comunidad): `04` restablecer de fábrica al mantener, `05/06/07` BT 1–3, `08` 2,4G, `18/1A/19` Win/Mac/Android, `01` bloqueo de Win, `11` indicador de batería. | `case 7:e!=0` @1915021; `bakiakyol…docs_protocol.md` «Default Fn layer» | alta (que el HUB no las toca); baja (significados) |
| `08` | `08 FF SS 00` / `08 00 00 0X` | Control de la iluminación (brillo y velocidad ±, efecto, color). **No aparece en el HUB.** Significados solo de la comunidad. | ausencia en `UV`/`keysMap_f87` | baja |
| `0D` | `0D 00 00 00` / `0D 01 00 00` | Fn / «Fn1» | `oet` @1914046 (`218103808`); `UV` `0xd010000 Fn1` | alta |
| `20`/`21`/`22` | — | SOCD / MT / TGL (teclas avanzadas, otra ruta: `sendKeyConfiguration`, §C.7) | `case 32:u="SOCD"` @1914892 | alta (tipo); fuera de alcance |
| `00 00 00 00` | — | Vacío. En la capa 1 real hay muchos ceros, seguramente «transparente», sin confirmar. **El HUB no ofrece «desactivar tecla»**: nunca escribe 0. | `keysMap_f87` sin el valor 0 | alta (HUB); baja (semántica) |

**Entradas peligrosas** (no deben poder escribirse desde Tecla): todas las de tipo `07` (sobre todo `07 00 00 04`, `07 00 00 05..08` y `07 00 00 18/19/1A`), las de tipo `08`, `0D` en un sitio que no sea el de Fn, **cualquier cambio en la posición de Fn (244 en el F99 Pro)** y cualquier cambio en la capa 1 sobre Esc (pos 8): sin Fn+Esc no queda la vía de recuperación por teclado. Las `20/21/22` dependen de tablas que Tecla no conoce.

## C. Escribir el mapa (`0x03`)

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| C.1 | `setKeyboardKeys({layer, system, pos, value})`: (1) lee la capa con `0x83` (A.1); (2) busca la entrada con ese `pos` y lanza un error si no existe; (3) cambia **solo** su `value`; (4) serializa **todas** las entradas leídas (big-endian, 4 B) y rellena con ceros hasta **512**, cortando en 512; (5) arma `[0x03, LL, 0, 1, 0, 0xF8, 0x01, …512]` = 519 B y pone `0x5A` y `0xA5` en las dos últimas posiciones (datos 510–511, bytes 518–519 de la trama contando el ID); (6) 1 SET. | @1933174, crudo: `new Uint8Array([3,o&3`…; @1933251: `c[u-1]=90,c[u]=165`; `formatKeyPayload` @1954513 (`r=512`) | alta |
| C.2 | Los datos 504–509 llevan lo que trajo la lectura después de los 504 B (si el GET devolvió más) o ceros (si devolvió exactamente 504). El `5A A5` **pisa** los datos 510–511 en cualquier caso. Por eso hace falta saber la longitud real de la respuesta por cable (I.3). | C.1, A.2 | alta (código); desconocido (qué viene del teclado) |
| C.3 | La capa va en el byte 2 (`LL`), igual que en la lectura. El total es 1 y el índice 0. No hay checksum. | C.1 | alta |
| C.4 | Tiempos: cada SET pasa por la cola con 30 ms de espera (PCH 3.3). El GET va justo después del SET, y el `0x03` **no** usa debounce. No hay GET de confirmación dentro del driver. El UI, después, relee la capa (`getKeyCode` → `0x83`), pero solo para pintar; no compara. | `processQueue` @1951066; Key_Class setKey (desof. ~10578) | alta |
| C.5 | **Cambiar varias teclas** = un ciclo completo de leer y escribir **por tecla** (bucle sobre `activeKey`). | Key_Class `setKey` (desof. ~10578) | alta |
| C.6 | **Restaurar una tecla** (`resetKey`): para cada tecla seleccionada cuyo valor actual (`fnValue`, leído del teclado) sea distinto del `keyValue` de la **tabla del JS**, llama a `setKeyboardKeys({layer: FnLevel, pos: col, value: keyValue})`. El valor por defecto sale **siempre de la tabla de posiciones del modelo** (`DhYlHwi2.js`), nunca del teclado, y es **el mismo para todas las capas**: restaurar una tecla en la capa Fn le pone el valor de la capa base. `unBindMacro` y `deleteHighAction` hacen lo mismo. | Key_Class `resetKey` (desof. ~11271), `unBindMacro` (~31726); Info_Class `initDeviceLayout` (`aula_CFqtti8j.clean.js` desof. ~7942, misma tabla para cualquier capa) | alta |
| C.7 | Hay una segunda cabecera `0x03`, `[3,0,0,1,0,0,2,…]` (len 0x0200, capa 0, `5A A5` al final), que usa `sendKeyConfiguration` para las teclas avanzadas (SOCD/MT/TGL; ruta `highSet`, solo en F87/F87 Pro). No hace falta para remapear. | @1952374 | alta |
| C.8 | Por el receptor la escritura del mapa es el comando **`0x01`** en 37 paquetes de 14 B, con `5A A5` en los datos **504–505** (último paquete). Por cable, `0x03` con `5A A5` en 510–511: **la posición del marcador cambia según el canal**. Ojo también con el receptor: allí `0x03` es la **escritura de macros**. | `i3t` @2042329: `[1,u&255,…,o<<4\|14,…]`, `g[C+1]=90,g[C+2]=165`; @2052065: `[3,A&255,x&255,14` | alta |

## D. Macros (`0x85` / `0x05`)

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| D.1 | Lectura: `[0x85,0,0,1,0,0x00,0x02]` (len 0x0200 = 512) → `06 85 00 00 01 00 00 02` + ceros. Datos = `slice(7)`. Es **una sola página de 512 B**: el `macros.bin` del receptor (512 B) es el almacén entero que usa el HUB. | @1940509, crudo: `[133,0,0,1,0,0,2]` | alta |
| D.2 | Directorio: `n = u16LE(datos[0..1])`. Si `n<4`, `n>len` o `n%4≠0`, no hay macros. Hay `n/4` entradas `[offset u16 LE][tamaño u16 LE]`, válidas si `0 < tamaño < 10000`, `offset ≥ n` y `offset + tamaño ≤ len`. Los cuerpos se recortan **seguidos** a partir de `n`, usando solo los tamaños: **el HUB no usa los offsets para leer**, solo los valida. Key_Class (`E()`) hace lo mismo. | `extractPossibleHeaders` @1955279 (`e[1]<<8\|e[0]`), @1955442 (`A>0&&A<1e4`) | alta |
| D.3 | Cuerpo: `[L][nombre UTF-8, L bytes][eventos de 4 B]`. Tamaño = `1 + L + 4·eventos`. **Los nombres se guardan en el teclado**, y el HUB identifica las macros por el nombre (al leer filtra los bytes 0, así que también entiende nombres UTF-16LE). | @1941445; `setKeyBoardMacroKey` @1946392 (`C=[0,0,0,0];C[0]=4`, `[v.length].concat(v)`) | alta |
| D.4 | Evento: `[(F<<4) \| (dur>>16 & 0xF), (dur>>8) & 0xFF, dur & 0xFF, código]`. F = `0` pulsar tecla, `8` soltar; `1`/`9` modificador, con el código en el orden HID: `E0` Control izq., `E1` Shift izq., `E2` Alt izq., `E3` Meta izq., `E4` Control der., `E5` Shift der., `E6` Alt der.; **no hay `E7`** (Meta der. no está y sale como F=0 con código 0). La lista ShiftLeft, ControlLeft, MetaLeft, AltLeft, AltRight, ShiftRight, ControlRight es solo la lista `Y` con la que el codificador elige el tipo, no el orden de los códigos; el código sale de `Ti.find(…name)`. `2`/`A` ratón (código `01` izq., `02` der., `04` central, `08` adelante, `10` atrás). Para teclas, el código es el uso HID (tabla `Ti`). Al leer, `F & 8` significa soltar y `F & 7` el tipo. | @1944616 (`?1:9`), @1944658 (`?2:10`), @1944746 (`J<<4\|w…`); `Ti` @1917005 (offset de bytes en el archivo crudo; ControlLeft→`E0` … AltRight→`E6`), `Ti.find(…name)` en el codificador @~1944477; Key_Class `x()` crudo @4073 (`&0x7`) | alta |
| D.5 | Duración: 20 bits (máx. 0xFFFFF) y **mínimo 10**, que el UI impone al guardar (`<10 → 10`). La unidad no aparece en el código; la comunidad dice ms y «hasta el siguiente evento». Valores ≥ 2²⁰ se truncan sin aviso (`&15`). | Key_Class crudo @49828 (`<0xa?0xa`), @33290 | alta (codificación); media (ms, y que sea la espera después del evento) |
| D.6 | Tecla que lanza una macro: valor `"0x03" + hex2(type) + hex2(num) + hex2(índice)` = `03 MM NN II`. El UI pasa `type = behaviorMode` (1, 2 o 4) y `num = behaviorMode==1 ? clickCount : 1`. Textos de esos modos: 1 «Repeticiones fijas», 2 «Repetir hasta que se presione cualquier tecla», 4 «Repetir mientras se mantenga, detener al soltar». **Para 2 y 4 esto contradice a la comunidad** (que dice 2 = mientras se mantiene y 4 = hasta otra tecla). Los nombres del driver al leer están cruzados (`id=b2, type=b1, num=b0`), pero el UI los usa bien. | @1943454/@1943938 (`+u+l+`); `getKeyBoardMacroIndex` @1940784; Key_Class crudo @50746; MACROOptions (desof. ~7595); `9buCg5ET.js` `macro.text21..23` | alta (bytes); media (semántica de 2/4) |
| D.7 | Índice II = posición en el directorio: si ya hay una macro con ese nombre, su índice; si no, el número de macros que había (se añade al final). | `setKeyBoardMacroKey` (desof. jpt ~20154) | alta |
| D.8 | **Guardar una macro** (`setMACROToDevice` → `setKeyBoardMacroKey`), en orden: lectura `0x85` (Key_Class) → 3 lecturas `0x85` más (lista de nombres, espacio libre, almacén) → **`setKeyboardKeys`** (`0x83` + `0x03`; la tecla apunta ya a II) → **SET `0x05`** con la página entera. Después: `0x83` (getKeyCode), `0x85` (comprueba y solo escribe en el log), `0x83` (getAllHighList) y, por cada tecla con macro, `0x83` + `0x85`. | Key_Class `setMACROToDevice` (desof. ~37256); jpt @1942811–1947047 | alta |
| D.9 | Trama de escritura: `new Uint8Array([5,0,0,1,0,A.length,0,…A])` con `A.length = 512` ⇒ **`06 05 00 00 01 00 00 00`** + 512 B (exactamente 519 sin el ID). No hay `5A A5` ni checksum. Como el byte de len es un `Uint8Array`, 512 queda en 0, y el lenHi es un 0 literal. | @1947047, crudo: `[5,0,0,1,0,A[t(530)],0,...A]` | alta |
| D.10 | Comprobaciones antes de escribir: espacio libre (bytes desde el primer `00 00 00 00` hasta el final) ≥ `5 + L + 4·eventos`, salvo si se reemplaza una macro con el mismo nombre. Además, tiene que existir algún `00 00 00 00` en la página. El UI solo ofrece **4 macros** (`c3t = Eet(4)`, ids 0–3, nombres por defecto `M1..M4`), exige que haya una tecla seleccionada, una macro elegida y al menos una acción. No limita la longitud del nombre (L es un byte). | @1942811 (`o=5+new TextEncoder…`); `Eet(4)` @2094986; Key_Class getMacroList (desof. ~25488) | alta |
| D.11 | Al **añadir con otras macros ya guardadas**, el HUB recalcula los offsets con aritmética de un solo byte (`g[0]=g[0]+x+4`, `f[x-1][0]+f[x-1][2]`). Cuando un offset pasa de 255, el byte alto queda mal. Si una macro que se edita cambia de tamaño, los offsets de las siguientes no se corrigen. Tecla debe construir el directorio bien (offset = 4·n + suma de tamaños anteriores, u16 LE). Así sale lo mismo que en el HUB cuando no hay acarreo. | @1945312, @1944993 | alta (el fallo); media (que el firmware use los offsets) |
| D.12 | **Borrar una macro**: Key_Class **no** llama nunca a `deleteKeyBoardMacroKey`. «Desvincular» (`unBindMacro`) solo devuelve las teclas a su `keyValue` y la macro **se queda en la página**. El driver tiene `deleteKeyBoardMacroKey(i)`: lee, quita la entrada, rehace offsets (otra vez de un byte), escribe `0x05` (igual que D.9), lee la **capa 0** y reescribe **todas** las teclas `03……` de la capa 0 con `II−1` si `II ≥ i`. **Fallo:** la tecla que apuntaba a la macro borrada pasa a apuntar a la anterior. No lo veo usado en ningún chunk disponible. | @1941952, @1942232, @1942319 (`4278190080)===50331648`) | alta (código); media (que ningún UI lo use: falta la página de macros) |
| D.13 | Por el receptor, las macros se leen con `0x43` y se escriben con **`0x03`** en paquetes de 14 B. El formato de la página es el mismo (mismo `extractPossibleHeaders`). | `i3t` @2052065; Key_Class crudo @28641 | alta |
| D.14 | Comunidad (receptor, F75): el firmware sobrescribe los datos 126–127 de la página de macros con `5A A5`, así que una macro que pase por ahí se corrompe. El HUB **no lo evita**. Tecla escribe siempre la página con ceros en 126–127 y no ocupa más de 126 B, pero al leer (del teclado o de una copia) da por buena una página con `5A A5` justo ahí si, con esos dos bytes a cero, es la que Tecla escribiría; y la relectura tras un `0x05` se confirma si solo difiere en ese marcador. | `bakiakyol…aula_macros.py` (`RESERVED = (126, 128)`) | media |

## E. Modelos y tablas de posiciones

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| E.1 | Usan la familia `Ge` (mismo driver `jpt`/`i3t`, mismo Key_Class, mismos formatos): F75 `0x300000000cd`, F87 `0x3000000008f`, F87 Pro `0x300000003e3`, F99 `0x300000000a4`, F99 Pro `0x30000000158` y F68 `0x600000000b6`. En el driver no hay ninguna diferencia por modelo: 126 entradas, 504/512 B, capas 0–2, página de macros de 512 B y 4 macros en el UI. | `CFqtti8j.js` crudo @9993–10400 (`[0x30000000158,{…'layout':…}]`); PCH 2.1 | alta |
| E.2 | Tablas `{x,y,keyValue,row,col}` (col = `pos`): F99 Pro `Device_Pos_F99Pro` (99 teclas), F99 `Device_Pos_F99` (99), F75 `Device_Pos_F75` (80) y F87/F87 Pro `Device_Pos_F87` (87). El UI **solo** deja elegir teclas que estén en esa tabla. | `DhYlHwi2.js` crudo @119242 (`,n=[{`), @109393 (`c`), @62761 (`d`), @70705 (`x`); Info_Class `initDeviceLayout` | alta |
| E.3 | Ruta `highSet` (teclas avanzadas) solo para F87 y F87 Pro. Los demás modelos solo tienen luz, teclas, rendimiento y versión. | `aula_CFqtti8j.clean.js` `deviceRoute` (desof. ~2760) | alta |
| E.4 | **La tabla del F99 Pro del HUB no coincide con el teclado real.** Fila 0: le falta F1 y pone F2 en la pos 56, F3 en la 80 … F12 en la 296, Supr en la 320, «↑» en la 344, Inicio en la 368 y Fin en la 392. Además tiene `52` (↑) repetido en 344/348/352/356 como relleno, y **no tiene RCtrl**. La del F99 (`c`) sí trae F1 en la 32, que en el F99 Pro real está vacía. | `DhYlHwi2.js` @119242; §G | alta |
| E.5 | Tecla **no** usa ninguna tabla fija: `KeyIndexMap.swift` saca las posiciones del `0x83`/`0x41` capa 0 del propio teclado (CPT 2.4). Es lo correcto, en vista de E.4. | `Tecla/Sources/TeclaKit/Cable/KeyIndexMap.swift` | alta |

**F99 Pro, capa 0 real** (receptor, `pos etiqueta`; las teclas normales llevan su uso HID en el byte bajo; filas `índice % 6`):

| fila | pos → tecla |
|---|---|
| 0 | 8 Esc · 56 F1 · 80 F2 · 104 F3 · 128 F4 · 152 F5 · 176 F6 · 200 F7 · 224 F8 · 248 F9 · 272 F10 · 296 F11 · 320 F12 · 344 Supr · 368 BloqDespl · 392 Calc (`02000192`) · 440 `07 00 00 1D` |
| 1 | 12 \` · 36 1 · 60 2 · 84 3 · 108 4 · 132 5 · 156 6 · 180 7 · 204 8 · 228 9 · 252 0 · 276 - · 300 = · 324 Retroceso · 348 Inicio · 372 BloqNum · 396 KP/ · 420 KP* · 444 KP- |
| 2 | 16 Tab · 40 Q · 64 W · 88 E · 112 R · 136 T · 160 Y · 184 U · 208 I · 232 O · 256 P · 280 [ · 304 ] · 328 \ · 352 RePág · 376 KP7 · 400 KP8 · 424 KP9 · 448 KP+ |
| 3 | 20 BloqMayús · 44 A · 68 S · 92 D · 116 F · 140 G · 164 H · 188 J · 212 K · 236 L · 260 ; · 284 ' · 308 \ (`31`, ranura ISO) · 332 Intro · 356 AvPág · 380 KP4 · 404 KP5 · 428 KP6 |
| 4 | 24 LShift · 48 Z · 72 X · 96 C · 120 V · 144 B · 168 N · 192 M · 216 , · 240 . · 264 / · 288 `87` (Intl1) · 312 `64` (ISO) · 336 RShift · 360 ↑ · 384 KP1 · 408 KP2 · 432 KP3 · 456 KPIntro |
| 5 | 28 LCtrl · 52 LWin · 76 LAlt · 148 Espacio · 220 RAlt · 244 **Fn** · 316 RCtrl · 340 ← · 364 ↓ · 388 → · 412 KP0 · 436 KP. |

**F75, tabla del HUB** (sin datos reales para comprobarla): fila 0 `8 Esc, 56 F1 … 320 F12` (paso 24); fila 1 `12 \`, 36 1 … 324 Retroceso, 348 Supr`; fila 2 `16 Tab … 328 \, 352 RePág`; fila 3 `20 BloqMayús … 332 Intro, 356 AvPág`; fila 4 `24 LShift … 264 /, 288 RShift, 336 ↑, 360 Fin`; fila 5 `28 LCtrl, 52 LWin, 76 LAlt, 148 Espacio, 220 Fn, 244 RCtrl, 316 ←, 340 ↓, 364 →`. **Aviso:** la comunidad midió en un F75 real que el índice 53 (pos 220) es RAlt y el 59 (pos 244) es Fn, igual que en el F99 Pro real. La tabla del HUB pone Fn en la 220. Confianza **media** para las posiciones, **baja** para las etiquetas de la fila inferior.

## F. Salvaguardas

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| F.1 | Lo que el HUB deja asignar: solo los 150 valores de `keysMap_f87` (teclas, combinaciones Ctrl/Alt/Win, multimedia, sistema) y macros `03 MM NN II`. Nunca escribe `0`, `01…`, `07…`, `08…` ni `20–22…` desde el editor de teclas. | Key_Class `setPageData` (desof. ~8361, recorre `keyboardMap`) | alta |
| F.2 | No hay una regla explícita contra remapear Fn: Fn (244) está en la tabla y se puede seleccionar. Las teclas que faltan en la tabla (en el F99 Pro, entre otras, RCtrl y la tecla real de F1…) **no se pueden tocar** desde el HUB. | E.2, E.4 | alta |
| F.3 | El driver solo valida que el `pos` exista en la lectura, que la respuesta mida ≥7 y, en macros, el espacio. No valida el valor. | C.1, D.10 | alta |
| F.4 | Qué puede dejar el teclado difícil de usar: Fn reasignado (se pierde la capa 1 y con ella Fn+Esc); Esc de la capa 1 cambiado (se pierde el restablecimiento por teclado); una entrada `07` en la capa 0 (por ejemplo, borrado al mantener); un bloque escrito con otro tamaño o corrido (todas las teclas cambian de sitio); y una macro en bucle (modos 2/4) en una tecla muy usada. | inferencia a partir de B y C | media |
| F.5 | Recuperación: Version_Class «restablecer» → `setKeyboardReset()` = `[0x11,0,0,1,0,1,0,0]` → trama `06 11 00 00 01 00 01 00 00`, sin lectura ni confirmación; después el HUB vuelve a `/checkDevice`. **No sé qué restablece** (¿también el mapa y las macros?) ni qué significa el byte de datos (siempre 0). Por el receptor es otro comando: `0x06` `[06 01 00 e]`. Por teclado: Fn+Esc mantenido, según la comunidad. | `DPk7Oogo.js` @1936690; `BNXf5eL7.js` (`derived/aula_BNXf5eL7.deob.js` `resetDevice`); `i3t` @2036561 | alta (bytes); baja (efecto) |
| F.6 | El propio HUB desconfía de su escritura de macros: el log dice «宏区直写通道不可用，退回 SDK» (canal directo no disponible, se recurre al SDK) y compara lo releído («宏写入未生效» = no tuvo efecto). `writeMacroRegionRaw` (camino directo) no se usa. | Key_Class `setMACROToDevice` (desof.); crudo @30350 | alta |

## G. Contraste con los datos reales (F99 Pro, receptor)

| # | Resultado | Conf. |
|---|---|---|
| G.1 | `keymap-0.bin` (504 B) se decodifica sin problemas con el formato de A/B: 104 entradas distintas de 0, Esc = `00000029`, BloqMayús = `00000039` (pos 20), LCtrl = `00010000` (pos 28), Fn = `0D000000` (pos 244), filas `i%6` coherentes con un teclado de 99 teclas (tabla de §E). | alta |
| G.2 | **Discrepancias con la tabla del HUB (`Device_Pos_F99Pro`)**: en 18 posiciones el valor real es distinto del `keyValue` del HUB (fila F corrida: 56…320; 344/348/352/356 = Supr/Inicio/RePág/AvPág frente a «↑»; 368 = BloqDespl frente a Inicio; 392 = Calculadora frente a Fin). RCtrl (316), `\` (308), `87` (288), `64` (312) y `07 00 00 1D` (440) existen en el teclado pero no en la tabla. **No se puede descartar que el usuario haya remapeado algo**, pero una fila F1…F12 seguida con paso 24 parece de fábrica. | media-alta |
| G.3 | `keymap-1.bin` = capa Fn: 39 entradas distintas de 0, el resto 0. Esc `07000004`, \` `07000008`, 1/2/3 `07000005/06/07`, Q/W/E `07000019/18/1A`, LWin `07000001`, R `0700001B`, G `0700000A`, B `0700000C`; F1 `02000223`, F2 `0200018A`, F3 `0004002B`, F4 `00080008`, F5/F6 `08030200`/`08030100`, F7–F12 `020000B6/CD/B5/E2/EA/E9`; Supr→Ins (`49`), Inicio→Fin (`4D`), BloqDespl→ImprPant (`46`), Calc→Pausa (`48`); flechas `0803xx00`/`0804xx00`; Tab `08020000`, `\` `08000000`, RShift `08000002`, RAlt `08030002`, `.` `08040002`, `/` `08020002`. Fn sigue en 244 (`0D000000`). Coincide con la capa Fn por defecto que describe la comunidad para el F75. | alta (bytes); baja (significados `07`/`08`) |
| G.4 | `macros.bin` (512 B): **todo ceros**. No hay directorio ni macro de fábrica (la comunidad vio «M1» en el F75) ni `5A A5` en 126–127. El HUB lo leería como «sin macros» (D.2). | alta |
| G.5 | Bytes 496–503 de las dos capas: ceros. No sé qué hay en 504–511 por cable (la copia del receptor se corta en 504). | alta / desconocido |
| G.6 | **¿Coincide la disposición del bloque del receptor con la del cable?** Sí: en `jpt` y en `i3t` las dos lecturas pasan por el mismo `Os` (4 B big-endian, `pos = 8+4i`). Solo cambian el transporte y la posición del `5A A5` al escribir (C.8). Por eso los ejemplos de §H usan la capa 0 real como bloque de partida. | alta |

## H. Ejemplos byte a byte (cable, F99 Pro, ID 0x06, 520 B; «+ceros» = relleno hasta el byte 519)

Notación: `T[n]` = byte *n* de la trama contando el ID; `blk` = los 504 B de datos que devolvió el último GET `0x83` de la misma capa (`resp[8 ..< 512]`); `x504..509` = lo que vino después de esos 504 B, o ceros si no vino nada (C.2). Entre dos SET hay que dejar ≥30 ms; cada GET va justo después de su SET.

**H.1 Bloq Mayús → Control izquierdo (capa 0).** BloqMayús = índice 3 (pos 20).
1. SET `06 83 00 00 01 00 F8 01` +ceros. GET → `blk`. Hay que comprobar que `blk[12..15] = 00 00 00 39`.
2. SET `06 03 00 00 01 00 F8 01` | `T[8..511] = blk` con **`T[20..23] = 00 01 00 00`** (antes `00 00 00 39`) | `T[512..517] = x504..509` | **`T[518]=5A T[519]=A5`**.
3. (Solo el UI del HUB) SET `0x83` como en el paso 1 y un GET, para pintar. Tecla lo usa para verificar: el bloque releído debe ser igual al escrito en los datos 0–503.

**H.2 Macro «a, 50 ms, b» asignada a F9.** F9 real = índice 60, pos 248 (`00 00 00 42`). **El HUB, con su dibujo del F99 Pro, mandaría la pos 224 al pulsar su «F9», que en el teclado real es F8** (E.4). Suposiciones del UI: nombre `M1` (`4D 31`, id 0), modo 1, veces 1, acciones a↓ 10 ms, a↑ 50 ms, b↓ 10 ms y b↑ 10 ms (los 10 ms son el mínimo del HUB; que la espera vaya en a↑ depende de D.5). Partimos de `macros.bin` vacío.
1. Cuatro veces: SET `06 85 00 00 01 00 00 02` +ceros, GET. Datos = 512×`00`, así que hay 0 macros, II = `00` y hay 512 B libres.
2. SET `06 83 00 00 01 00 F8 01` +ceros, GET → `blk`.
3. SET `06 03 00 00 01 00 F8 01` | `blk` con **`T[248..251] = 03 01 01 00`** (antes `00 00 00 42`) | `x504..509` | `T[518..519] = 5A A5`.
4. SET `06 05 00 00 01 00 00 00` | `T[8..30] =` `04 00 13 00` (directorio: offset 4, tamaño 19) `02 4D 31` (nombre) `00 00 0A 04` (a↓, 10) `80 00 32 04` (a↑, 50) `00 00 0A 05` (b↓) `80 00 0A 05` (b↑) | `T[31..519] = 00`.
5. Relecturas del HUB: `0x83`, `0x85`, `0x83`, y luego `0x83` + `0x85` para la tecla con macro (D.8). Ninguna escribe nada.
Entre el paso 3 y el 4, F9 apunta a una macro 0 que aún no existe (es el orden del HUB). Escribir antes el `0x05` y después el `0x03` evitaría esa ventana, pero **no es lo que hace el HUB**.

**H.3 Devolver F9 a su valor por defecto.**
1. SET `06 83 00 00 01 00 F8 01` +ceros, GET → `blk` (`blk[240..243] = 03 01 01 00`).
2. SET `06 03 00 00 01 00 F8 01` | `blk` con **`T[248..251] = 00 00 00 42`** | `x504..509` | `T[518..519] = 5A A5`.
El valor `00 00 00 42` sale de la **copia de seguridad del propio teclado** (capa 0 real), no del HUB. El HUB escribiría el `keyValue` de su tabla para la pos 248, es decir **F10 (`00 00 00 43`)**, que es incorrecto. La macro M1 **sigue en la página `0x85`**, porque el HUB no la borra (D.12). Borrarla con el mismo formato sería un SET `06 05 00 00 01 00 00 00` + 512×`00`, pero esa trama solo la vemos en `deleteKeyBoardMacroKey` (D.12, sin uso conocido) y sin comprobar en un teclado.

## I. Preguntas abiertas (de más a menos importante para escribir sin riesgo)

1. **Longitud real de la respuesta GET `0x83`/`0x85` por cable** (¿8+len o 520?). De ella dependen los datos 504–509 que reenvía el HUB y si sus lecturas de 504 se vuelven 128 entradas. Se resuelve con una captura del HUB o con una lectura de Tecla.
2. **¿Acepta el firmware el `0x05` con len = 0 (como el HUB) o con len 0x0200?** ¿Y el `0x03` con `5A A5` en 510–511? Las dos cosas salen del código del HUB y no de una captura. Hay que copiarlas tal cual y confirmarlas leyendo de nuevo.
3. ¿Usa el firmware los offsets del directorio de macros o, como el HUB, los cuerpos seguidos? (D.11). ¿Sobrescribe también por cable los datos 126–127 de la página de macros? (D.14). Mientras no se sepa, Tecla tolera `5A A5` en 126–127 al leer y al confirmar, nunca al escribir.
4. Semántica de los modos 2 y 4 (el UI del HUB y la comunidad dicen lo contrario) y si la duración es la espera después del evento.
5. Qué restablece `0x11` (y con qué byte de datos), y si Fn+Esc borra también el mapa y las macros.
6. Si hay tablas para sistema 1 (Mac) y para la capa 2 en el F99 Pro, y qué pasa al escribirlas (el HUB nunca usa sistema 1).
7. Si las dos formas de combinación (`00 MM UU 00` y `00 MM 00 UU`) son equivalentes, y qué hace `07 00 00 1D` en la capa 0 (pos 440).
8. Si `keymap-0.bin` es el estado de fábrica (G.2). Sin eso, la «copia de fábrica» de Tecla debe ser la primera copia de seguridad que haga, y hay que avisarlo.
