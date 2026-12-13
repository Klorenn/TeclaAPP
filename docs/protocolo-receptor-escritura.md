# Escritura de la iluminación por el receptor 2,4 GHz (lectura estática del JS oficial)

Fecha: 2026-12-12. Fuente: `https://hub.aulacn.com/assets/` (copias locales, no incluidas en el repositorio), las mismas de [protocolo-cable-hub.md](protocolo-cable-hub.md) (PCH).
No se ejecutó nada del JS ni se habló con ningún dispositivo HID. Los ejemplos de §9 se calcularon a mano (en Python) a partir de los bloques reales de [datos-reales/](datos-reales/).

## 0. Resumen

- Por el receptor (`3554:FA09`), el HUB escribe con la clase `i3t` (exportada como `cy`). Cada trama es un *output report* 0x13 de 20 bytes: `[13][cmd][total][índice][len][14 datos][suma]`, con `suma = (0x13 + bytes 1…18) & 0xFF`. Es la misma trama que ya usa Tecla para leer (`ReceiverFrame`).
- Tres escrituras de iluminación, todas «leer, modificar y reescribir el bloque entero», en trozos de 14 bytes:

  | Cmd | Qué | Lectura | Trozos | Cabecera de los trozos 0…n−2 | Último trozo |
  |---|---|---|---|---|---|
  | `0x04` | bloque de iluminación (128 B) | `0x44` | **10** | `04 0A ii 0E` | `04 0A 09 02`: datos 126–127 (`5A A5`) y los 12 bytes que trajo el último paquete de la lectura (ceros en el F99 Pro, 4.4) |
  | `0x09` | paletas (490 B leídos, 512 escritos) | `0x49` | **37** | `09 25 ii 0E` | `09 25 24 08`: `00 00 5A A5` y 10 ceros |
  | `0x02` | colores por tecla (378 B, planos R G B) | `0x42` | **37** | `02 25 ii 0E` | `02 25 24 02`: 14 ceros |

- El HUB **no espera ninguna confirmación**: envía un trozo cada 50 ms y descarta lo que contesta el teclado. No hay trama de «empezar» ni de «guardar».
- Lo de que el teclado devuelve cada trozo como confirmación (eco) **no está en el HUB**. Viene de la comunidad (aula-f75-hub y OpenKey), que lo vieron en teclados reales.
- **Tecla envía por radio lo mismo que el HUB, en el mismo orden y al mismo ritmo, y nada más** (§12): no espera el eco ni reenvía ningún trozo. Lo que añade es de su lado: la copia previa y, al final, releer y comparar.
- Confianza en la forma de las tramas: **alta** para las tres. Los detalles están en §11.

## 1. Método

- Es el mismo método que en PCH §1. `DPk7Oogo.js` está desofuscado con `tools/deob2.py` (rotación de la tabla de cadenas, comprobada con su constante). Los extractos «desof.» llevan las llamadas a la tabla ya sustituidas, y los «crudo» son texto literal del archivo.
- **Offsets**: siempre en **bytes del archivo original** `DPk7Oogo.js`. La clase `i3t` ocupa @2034162–2070665. Hay otras dos copias parecidas de estas funciones en el archivo (por ejemplo `[66,0,0,0,0,0,0]` aparece también en @2005338, @2011501 y @2012234). Son las clases muertas de PCH §2.5, y aquí solo se citan offsets que caen dentro de `i3t`.
- Light_Class (`D7lq4Ywq.js`) es la misma para cable y receptor: recibe la clase de protocolo inyectada (PCH 2.8).

## 2. Transporte de `i3t`

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 2.1 | `i3t` es la clase del receptor. Elige la colección con *output* e *input reports*, toma `outputReports[0].reportId` y crea un buffer de **19** bytes. En el FA09, la colección del HUB (`usage 2`, `usagePage 0xFF02`, PCH 2.2) solo tiene el 0x13 de entrada y salida, y la FF04 solo un *feature report* de 7 bytes, sin entrada (es el descriptor que vio el usuario, `compx_3554_protocol.md` §4). Por eso `jpt`, que exige *feature* e *input reports* en la misma colección, no puede abrirlo, e `i3t` es la única clase exportada que puede. El chunk que inyecta la clase no está en las copias (PCH 2.8). | `DPk7Oogo.js` @2034821, crudo: `new Uint8Array(19)`; constructor desof.: `o.outputReports.length>0&&o.inputReports.length>0` … `this.reportId=a.reportId`; PCH 2.6 | alta |
| 2.2 | Envío: `incomingPackets=[]`, `payloadBuffer.fill(0)`, `payloadBuffer.set(cmd,0)` y `device.sendReport(reportId, payloadBuffer)`. En el cable salen 20 bytes: `13` y los 19 del buffer. | @2062487–2062700, desof.: `this.attachInputListener(),this.incomingPackets=[],this.payloadBuffer.fill(0),this.payloadBuffer.set(e,0),await this.device.sendReport(this.reportId,this.payloadBuffer)` | alta |
| 2.3 | Suma de comprobación: `calculateChecksum([reportId, ...cmd18])` = suma & 0xFF, **con el 0x13 incluido**, y se pone en el byte 18 del buffer (byte 19 de la trama). Es exactamente `ReceiverFrame.checksum(bytes[0..<19])`. | @2062775, crudo: `calculateChecksum(e){…for(let i=0;i<e[t(221)];i++)r+=e[i];return r=r&255,r&255}`; en cada trozo: `const S=[this.reportId,...E],D=this.calculateChecksum(S);return new Uint8Array([...E,D])` | alta |
| 2.4 | Cola global: cada envío es una tarea, y después de cada una el HUB espera **`met` = 50 ms** antes de la siguiente. | @2034049, crudo: `const met=50,u8=5e3,vet=2e4,uc=5`; @2062264: `finally{X3[e(211)]()}await this[e(344)](met)` | alta |
| 2.5 | **Sin confirmación.** `sendCommand` termina cuando `sendReport` termina. Ninguna escritura llama a `waitDataPacket`, y cada envío vacía `incomingPackets`, así que el eco de un trozo se descarta antes del siguiente. No hay reintentos de escritura: el único error que se trata es «Transmission stopped». | 2.2; `setKeyboardLight` desof. (@2043873): `const d=async y=>{…try{return await this.sendCommand(y),!0}catch(b){if(b instanceof Error&&b.message==="Transmission stopped")return …,!1;throw b}}` | alta |
| 2.6 | Entrada: el oyente separa el latido `0A 01 00 04 02…` (batería) y entrega lo demás a quien espera o a `incomingPackets`. Las lecturas montan la respuesta por índice (`r[2]`), con `total = r[1]`, y de cada paquete toman `slice(4, len−1)`: los **14 bytes de datos enteros, sin mirar `len`**. | @2062860: `isKeepAlivePacket`; @2064618, desof.: `for(let a=0;a<t;a++){const o=e.get(a);if(!o)break;i.push(...o.slice(4,o.length-1))}` | alta |
| 2.7 | Si la pestaña se oculta (`document.hidden`), el HUB deja de enviar **a mitad de un bloque** (`shouldStopTransmission`). Es un fallo del HUB y Tecla no lo copia. | constructor: `visibilitychange` → `shouldStopTransmission`; 2.5 | alta |

## 3. Forma común de un trozo de escritura

`setKeyboardLight` arma los trozos con dos funciones internas (`A` para el `0x04` y `h` para el `0x09`), y `sendCustomLightPayload` hace lo mismo para el `0x02`. El patrón es siempre:

```
datos = bloque[14·i ..< min(14·i+14, largo)], rellenado con ceros hasta 14
trozo = [cmd, total & 0xFF, i & 0xFF, 14, ...datos]
último: trozo[3] = datos.length % 14 == 0 ? K : datos.length % 14
trama = [0x13, ...trozo, suma]
```

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 3.1 | El byte 4 de la trama (el «len») vale `0x0E` en todos los trozos salvo el último. El nibble alto (`sub`) es 0 en las tres escrituras de iluminación. | `[4,f&255,y&255,14,...m]` @2044775; `[9,C&255,y&255,14,...E]` @2045066; `[2,o&255,s&255,14,...l]` @2066572 | alta |
| 3.2 | **Rareza:** el relleno con ceros va **antes** de la comprobación `length % 14`, así que `datos.length` siempre es 14 y el último trozo lleva siempre `K`: **2** en el `0x04`, **8** en el `0x09` y **2** en el `0x02`. | @2044803, crudo: `I&&(E[3]=m[C(221)]%14==0?2:m[C(221)]%14)`; @2045094: `S&&(D[3]=E[v(221)]%14==0?8:…`; @2066600: `f&&(d[3]=l[t(221)]%14==0?2:…` | alta |
| 3.3 | El índice va en el byte 3, de 0 a `total−1`, en orden y sin saltos. El total va en el byte 2 y es igual en todos los trozos de un bloque. | bucles `for(let y=0;y<f;y++)if(!await d(A(y)))return` y `for(let s=0;s<o;s++){…}` | alta |

## 4. `0x04`: bloque de iluminación

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 4.1 | Leer, modificar y escribir. El bloque es `St.profileData` (de `0x44`, `[68,0,0,0,0,0,0]`). Se cambian `b[9..10]` (modo, big-endian) y, salvo en los modos `277, 0, 19, 275`, `b[c+2m−2]` = brillo y `b[c+2m−1]` = `(velocidad&15)<<4 \| (tipo==1 ? 0 : 7)`, con `c` = marcador `FF FF`/`FF F0` + 2. Es lo mismo que por cable (PCH §6.2–6.3). | @2036210, crudo: `[68,0,0,0,0,0,0]`; @2043873, desof.: `r[9]=(e.mode&65280)>>8,r[10]=e.mode&255…const c=s+e.mode*2-2,u=s+e.mode*2-1;![277,0,19,275].includes(e.mode)&&(r[c]=e.bright,r[u]=o)` | alta |
| 4.2 | El bloque leído por el HUB mide 14 × 10 = **140** bytes, porque toma los 14 datos de cada paquete (2.6). El total es `ceil(140/14)` = **10** (`0x0A`): el mismo que trae la respuesta real (`13 44 0A ii 0E …`). | @2044311, crudo: `const l=14,f=Math[t(167)](r[t(221)]/l)`; 2.6 | alta |
| 4.3 | Trozos 0…8: `13 04 0A ii 0E` + bloque[14i … 14i+13] + suma. | `A(y)` @2044700–2044860 | alta |
| 4.4 | Trozo 9: `13 04 0A 09 02` + bloque[126], bloque[127] + 12 bytes + suma. El HUB reenvía en esos 12 bytes lo que trajo el último paquete de la lectura (relleno; `len` = 2 dice que no cuentan): son los bytes 128–139 del bloque de 140 que montó (4.2). **Tecla hace lo mismo**: guarda los 12 bytes que siguen a `5A A5` en el último paquete del `0x44` leído en ese mismo turno y los devuelve sin tocar en el trozo 9, detrás de `len` = 2. En el F99 Pro real ese paquete es `13 44 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 6B`, así que van 12 ceros; con otro firmware irá lo que él mande. En el bloque real, 126–127 son `5A A5`. | 3.2, 4.2; `docs/datos-reales/f99pro-receptor-lighting.bin`; trama real del F99 Pro (diciembre de 2026) | alta |
| 4.5 | El HUB **no comprueba** `5A A5` antes de escribir, solo que exista el marcador (si no, «Configuration table is incorrect»). Tecla, además, se niega a escribir un bloque sin `5A A5` en 126–127, y la puerta lo vuelve a exigir en el trozo 9 (§12). | @2039108 / @2066972 `findSecond255Index` | alta |

## 5. `0x09`: paletas

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 5.1 | Solo se escribe si `type == 1` (color único), **después** de todos los trozos del `0x04`. La paleta es `St.lightData` (de `0x49`, `[73,0,0,0,0,0,0]`), y el RGB va en `paleta[21·modo + 0..2]` (`updateGroupColor`). | @2045283, crudo: `if(e[t(144)]!=1)return;let g=St[t(168)][t(221)]>100?St[t(168)]:await this.getKeyboardLightColor()`; @2039483: `[73,0,0,0,0,0,0]`; @2067088: `u=t*s` con `s=21` | alta |
| 5.2 | Se escriben **512** bytes, no 490: `total = ceil(512/14)` = **37** (`0x25`). Los trozos 0…34 llevan los 490 bytes leídos (35 × 14), y el 35 va todo a ceros (datos 490–503). | @2045513, crudo: `const x=512,p=Math[t(167)](x/l)`; `h(y,p,g)`: `b.slice(m,min(m+l,b.length))` rellenado con ceros | alta |
| 5.3 | Trozo 36: `13 09 25 24 08 00 00 5A A5` + 10 ceros + suma. Es decir, `len = 8` (datos 504–511), y `D[6]=0x5A`, `D[7]=0xA5` caen en los datos 506–507. **Es la misma página de 512 bytes que el `0x0A` del cable**, con `5A A5` en los datos 506–507 (PCH 6.5, 7.9.3). aula-f75-hub también lee `5a a5` en 506 por cable. | @2045130, crudo: `S&&(D[3]=E[v(221)]%14==0?8:E[v(221)]%14,D[6]=90,D[7]=165)`; PCH 7.9.3; `WIRED_PALETTE_MAGIC = 506` en aula-f75-hub `aula_protocol.py` | alta |
| 5.4 | **Rareza del HUB:** después de escribir guarda `St.lightData = g.slice(0,480)`. La segunda escritura de la misma sesión parte de esos 480 bytes y manda **ceros** en 480–489 (el final del grupo 22 y la cola `03 00 00 00 01 58 01` con el código de modelo). Tecla no lo copia: siempre relee la paleta y reenvía los 490 bytes tal cual, salvo los 3 del color. | @2045496, crudo: `St[t(168)]=g[t(141)](0,480)` | alta (que pasa); desconocido (si al firmware le importa) |
| 5.5 | La lectura `0x49` trae **35** paquetes (490 B). La escritura usa **37**: no son simétricas. | `docs/datos-reales/f99pro-receptor-palettes.bin` (490 B), 5.2 | alta |

## 6. `0x02`: colores por tecla

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 6.1 | Leer, modificar y escribir. Los 378 B (planos `R[126] G[126] B[126]`, tecla `(pos−8)/4`) salen de `0x42` (`[66,0,0,0,0,0,0]`, se exigen ≥ 378). Una tecla o todas: siempre se reenvía el bloque entero. | @2040153, crudo: `[66,0,0,0,0,0,0]`; @2045837: `(e[t(341)]-8)/4`; @2065912: `parseKeyboardCustomLightColor` con `(378)` | alta |
| 6.2 | Se rellena con ceros hasta **512** y se trocea: `total = 37` (`0x25`). Los trozos 0…26 llevan los 378 bytes (27 × 14 = 378), y del 27 al 35 van todos a ceros. | @2066283, crudo: `e.concat(Array(Math[t(195)](0,512-e[t(221)]))[t(308)](0))[t(141)](0,512),a=14,o=Math[t(167)](i.length/a)` | alta |
| 6.3 | Trozo 36: `13 02 25 24 02` + 14 ceros + suma. `len = 2` (la rareza de 3.2: el código es una copia del `0x04`). **Sin `5A A5`.** | @2066600, crudo: `f&&(d[3]=l[t(221)]%14==0?2:l[t(221)]%14)` | alta |
| 6.4 | En `i3t` no se envía nada antes del bloque: no hay equivalente de la lectura `0x86` previa del cable. El cambio a «Personalizado» (277) lo hace Light_Class con `setKeyboardLight` (un `0x04` que solo cambia los bytes 9–10) al elegir el efecto. Después, cada clic en una tecla manda un `0x02` completo y espera 150 ms. | `D7lq4Ywq.js` @22887 (`deviceShowColor=[0x115,0x113].includes(mode)`), @29829 (`setTimeout(…,0x96)`); colores-por-tecla.md §4 | alta |
| 6.5 | La lectura `0x42` trae **27** paquetes y la escritura usa **37**. | `docs/datos-reales/f99pro-receptor-perkey.bin` (378 B), 6.2 | alta |

## 7. Orden, esperas, confirmación y reintentos

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 7.1 | `setKeyboardLight` por el receptor: (lectura `0x44` si no estaba en caché) → 10 trozos `0x04` → si es color único: (lectura `0x49` si no estaba en caché) → 37 trozos `0x09`. Entre envío y envío, 50 ms (2.4). | §4, §5, 2.4 | alta |
| 7.2 | Colores por tecla: (lectura `0x42` si no estaba en caché) → 37 trozos `0x02`, 50 ms entre ellos. | §6 | alta |
| 7.3 | **El HUB no lee después de escribir** ni compara nada. Tampoco reintenta un trozo. | 2.5 | alta |
| 7.4 | **Eco (comunidad, no HUB):** «el teclado devuelve cada paquete como confirmación; la app oficial (Windows) espera unos 15 ms entre paquetes». Una respuesta con el bit 7 del byte de total encendido es un error. | aula-f75-hub `docs/protocol.md` («echoes every packet back as an acknowledgement»); `compx_3554_protocol.md` §4 | media-alta (verificado en un F75 por terceros; no visto en el F99 Pro ni en el HUB) |
| 7.5 | OpenKey espera el eco con el mismo índice y reintenta 5 veces con una espera de `80·intento` ms. Duerme 15 ms entre trozos y deja 250 ms antes de leer después de escribir. aula-f75-hub espera 0,5 s («el teclado está ocupado guardando»). | `compx_3554_protocol.md` §4 (OpenKey `protocol.ts`, aula-f75-hub) | media (fuentes secundarias) |
| 7.6 | **Variante de la comunidad que Tecla no usa:** aula-f75-hub troceaba exactamente los bytes del bloque (paletas en 35 trozos, colores por tecla en 27, con el último `len` real) y no añadía `5A A5`. El HUB usa la página de 512 bytes (§5, §6). Tecla sigue al HUB. | `split_packets` en aula-f75-hub `aula_protocol.py` | alta (que difieren) |

## 8. Antes y después de los datos

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 8.1 | **No hay trama de inicio ni de confirmación** («begin», «commit», «save»). La escritura es solo la serie de trozos. No hay nada parecido al `0x86` previo del cable. | `setKeyboardLight` y `sendCustomLightPayload` completos (@2043873–2045672, @2066168–2066733) | alta |
| 8.2 | Una herramienta de la comunidad (JavaProgswing/aula-f75) dice que hay un «commit RAM → flash» `0xFD` y escrituras de mapa `0x81`. No aparece en el HUB, contradice a las demás fuentes y es justo el tipo de comando peligroso: `0xFC`, `0xFD` y `0xFE` siguen en la lista negra de Tecla. | `TECHNICAL.md` de esa herramienta; `SafetyGate.neverOnReceiver` | alta (que el HUB no lo usa) |
| 8.3 | Otras escrituras de `i3t` que Tecla **nunca** envía: `0x01` mapa de teclas (con `5A A5` tras el último dato, @2042329), `0x03` macros, `0x06` reinicio de fábrica (`[6,1,0,e&255]`, @2036561), `0x12` historial de teclas avanzadas y `0x04` para reposo o rebote (`setKeyboardSleepTime` / `setKeyboardDebouncingCount` reescriben el mismo bloque con otro byte). | @2042329, @2036561, `sendAdvanKeyHistory` | alta |

## 9. Ejemplos trabajados con los bloques reales del F99 Pro

Bloques: [f99pro-receptor-lighting.bin](datos-reales/f99pro-receptor-lighting.bin) (modo 13; marcador `FF FF` en 56–57, `c` = 58; entrada del modo 1 = `09 37`, es decir brillo 9, velocidad 3, multicolor; `5A A5` en 126–127), [f99pro-receptor-palettes.bin](datos-reales/f99pro-receptor-palettes.bin) (ranura 0 del modo 1 = `FF 00 00`; cola `03 00 00 00 01 58 01`) y [f99pro-receptor-perkey.bin](datos-reales/f99pro-receptor-perkey.bin).

### 9.1 «Estático, color único» (brillo y velocidad sin tocar)

`LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false)`: `b[9..10] = 00 01` y `b[59] = 0x37 → 0x30` (se quita el nibble 7 de multicolor).

Lecturas previas: `13 44 01 00 00` + 14×`00` + `58` y, como hay color, `13 49 01 00 00` + 14×`00` + `5D`.

Los 10 trozos `0x04`:

```
13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68   ← primero (b[10] = 01)
13 04 0A 01 0E 01 00 00 00 01 00 02 01 00 FF 02 00 01 01 38
13 04 0A 02 0E 01 00 03 01 00 00 00 00 00 00 00 00 00 00 36
13 04 0A 03 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 32
13 04 0A 04 0E FF FF 09 30 09 37 09 37 09 37 09 37 09 37 AA   ← b[56..57] = FF FF, b[58..59] = 09 30
13 04 0A 05 0E 09 37 09 37 09 37 09 37 09 37 09 37 09 37 F4
13 04 0A 06 0E 09 37 09 37 09 37 09 37 09 37 09 37 09 37 F5
13 04 0A 07 0E 07 47 07 47 07 44 07 44 07 44 07 44 07 44 49
13 04 0A 08 0E 07 44 07 44 04 09 04 04 04 04 04 04 04 04 FA
13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B   ← último (5A A5)
```

- **Rojo `FF 00 00`**: la ranura ya es roja, así que la paleta no cambia y no se escribe. El último trozo del guardado es `13 04 0A 09 02 5A A5 … 2B`.
- **Otro color** (p. ej., azul `00 46 FF`): después de los 10 trozos vienen los 37 del `0x09`, con `paleta[21..23] = 00 46 FF` en el trozo 1. El último trozo del guardado es siempre:

```
13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C
```

Para el rojo tal cual (sin cambiar los 3 bytes), los trozos de la paleta serían:

```
13 09 25 00 0E FF 00 00 00 FF 00 00 00 FF FF FF 00 FF 00 49   (datos 0–13)
13 09 25 01 0E FF 00 FF FF FF FF FF FF 00 00 00 FF 00 00 48   (datos 14–27; el 21–23 es la ranura del modo 1)
…
13 09 25 22 0E FF 00 FF FF FF FF FF 03 00 00 00 01 58 01 C8   (datos 476–489: final del grupo 22 y la cola)
13 09 25 23 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 72   (datos 490–503: ceros)
13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C   (datos 504–511)
```

### 9.2 Colores por tecla: Esc en rojo

Planos reales con `R[0] = FF`:

```
13 02 25 00 0E FF 00 00 00 00 00 00 00 00 00 00 00 00 00 47   ← primero
…  (trozos 1–26: el resto de los 378 bytes)
13 02 25 1B 0E 00 … 00 63                                      (trozo 27: primer relleno)
…
13 02 25 23 0E 00 … 00 6B                                      (trozo 35)
13 02 25 24 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 60   ← último
```

Si el teclado no estaba en 277, antes van los 10 trozos `0x04` con `b[9..10] = 01 15` (y nada más cambiado).

## 10. Contraste con lo que ya tiene Tecla

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 10.1 | `ReceiverFrame` ya construye exactamente esta trama: `[13, cmd, total, índice, (sub<<4)\|len, 14 datos con ceros, suma]`. Un trozo de escritura es `ReceiverFrame(command:, total:, index:, payload:)`, con `payload` de 14 bytes (o 2/8 en el último), y `len` = `payload.count`. El trozo 9 del `0x04` es el único que dice otra cosa (`length: 2` con 14 bytes: `5A A5` y el relleno leído, 4.4). | `Protocol/ReceiverFrame.swift`, `Protocol/ReceiverWrite.swift` | alta |
| 10.2 | La respuesta real a `0x44` es `13 44 0A ii 0E …`, con total 10 y la misma cabecera que los trozos de escritura salvo el comando (escritura = lectura & ~0x40). `BurstAssembler` usa `len` y monta 128 / 490 / 378 bytes, que son los bloques de §9. Guarda además los 14 datos de cada paquete (`raw`, 140 bytes en el `0x44`, como el HUB en 2.6): de ahí sale el relleno de 4.4. | `Protocol/BurstAssembler.swift`, `KeyboardSession.readBlock`, `docs/datos-reales/` | alta |
| 10.3 | El mapa de teclas de la capa 0 por el receptor (`0x41`, sub 0) son 504 bytes = 126 valores big-endian de 32 bits. Es el mismo formato que el `0x83` del cable: el HUB pasa los dos por `Os()`, y `f99pro-receptor-keymap0.bin` (leído por el receptor) ya da un `KeyIndexMap` válido en las pruebas. Sirve para pintar sin cable. | `i3t.parseKeysFromResponse` (@2064618+: valores de 4 bytes → `Os(a,e,t)`); colores-por-tecla.md 2.4; `KeyIndexMapTests` | alta |
| 10.4 | Lista negra de la comunidad para el receptor: `0x01`, `0x03`, `0x06`, `0x07`, `0x8E` (OpenKey) y `0x0B`. Tecla la mantiene entera. | `compx_3554_protocol.md` §5 | alta |

## 11. Confianza y lo que falta

| Escritura | Forma de las tramas (cabecera, total, índices, len, datos, relleno, suma) | Qué no sale del HUB |
|---|---|---|
| `0x04` | **Alta.** Fijada por el código (@2043873–2044860), coincide con la lectura real (total 10) y con el ejemplo del RK («128 bytes = 10 paquetes, 9×14 + 1×2»). | El eco y su forma (7.4). Los 12 bytes de relleno del trozo 9 ya no son una duda: van como se leyeron (4.4). |
| `0x09` | **Alta.** Fijada por el código (@2045066–2045672). La página de 512 con `5A A5` en 506–507 coincide con el `0x0A` del cable, que es otra clase del HUB (PCH 7.9.3), y con aula-f75-hub por cable. | El eco (7.4); si el firmware usa los datos 490–511 (el HUB manda ceros y `5A A5`). |
| `0x02` | **Alta.** Fijada por el código (@2066168–2066733) y ya documentada en colores-por-tecla.md §4.2. | El eco (7.4); el `len = 2` del último trozo es una rareza del HUB (lo que el firmware hace con él solo se sabe porque el HUB lo manda así en cada clic). |

Lo que **no** se puede saber leyendo el HUB:
1. Cómo es exactamente el eco (si repite los datos, si pone el bit 7 en el comando…). Tecla no lo espera ni decide nada con él: cuenta como eco un `0x13` del mismo comando y con el índice de un trozo ya enviado, anota si alguna respuesta de ese comando trae el bit de error (bit 7 del byte de total), y no compara los datos (§12).
2. Si el firmware aplica el bloque trozo a trozo o al final. No hay trama de «guardar».
3. Si a un trozo repetido (reintento) le pasa algo. OpenKey reintenta y lo da por bueno. El HUB no repite nunca, y Tecla tampoco (§12).

## 12. Qué hace Tecla (decisión, no HUB)

Regla: **por radio, Tecla envía exactamente lo que envía el HUB, en el mismo orden y al mismo ritmo. Nada más.** Lo que añade no sale por radio como escritura: la copia previa, las lecturas y la comparación final.

- **Las mismas tramas que el HUB**, byte a byte (§4–§6), incluido el relleno del trozo 9 del `0x04`, que va como se leyó (4.4).
- **El mismo orden** (7.1, 7.2): si cambia la paleta (`0x09`), antes van siempre los 10 trozos del `0x04`, aunque el bloque no cambie (se envía tal como se leyó); nunca un `0x09` suelto. Si solo cambia el bloque, solo el `0x04`. En «Personalizado»: `0x04` para pasar al modo 277 si hace falta, y después el `0x02`.
- **El mismo ritmo** (2.4, 2.5): cada trozo se envía **una vez**, y 50 ms después de cada envío sale el siguiente. **No se espera el eco y no se reenvía ningún trozo, por ningún motivo.**
- **El eco solo se cuenta.** Mientras dura el guardado, Tecla mira lo que llega sin esperarlo: un `0x13` del mismo comando y con el índice de un trozo enviado es su eco; una respuesta de ese comando con el bit 7 en el byte de total es un error del teclado, y se anota. Los avisos que el teclado manda por su cuenta en cualquier momento, también a mitad de un bloque (`13 0A 01 00 04 02 01 00…` en línea, `… 02 00 00…` fuera de línea, `… 05 LL 01…` nivel de batería, `… 07 00 00…`), no son ni eco ni error. «Diagnóstico» y `estado.txt` dicen cuántos ecos se vieron de cada bloque y si hubo algún error («Eco del teclado en el último guardado: 10 de 10 trozos de 0x04 · 37 de 37 trozos de 0x09»). **El eco no decide nada**: si al releer coincide, el guardado es bueno aunque no haya llegado ningún eco; si no coincide, es «no confirmado» aunque hayan llegado todos.
- **Un bloque empezado se envía entero, salvo que falle el propio envío.** Desde que sale su primer trozo, se envían todos: ni una respuesta de error, ni la falta de ecos, ni que se escriba con el teclado, ni que se cancele la tarea lo paran (un bloque a medias es peor que uno entero). Solo lo corta que el transporte no consiga enviar un trozo, sea porque el receptor o el teclado ya no están o por cualquier otro error del sistema al enviar: ahí se para el bloque y el guardado queda «no confirmado: se interrumpió». Es lo mismo que hace el software oficial, cuya cola (`processQueue`) rechaza el envío y con ello para su bucle de escritura. Una cancelación entre dos bloques sí impide empezar el siguiente («no confirmado: se interrumpió»).
- **Salir de Tecla no corta un bloque.** Al salir con un guardado en marcha, por cable o por el receptor, lo primero que hace la app es cancelarlo: desde ese momento no empieza ningún bloque ni ningún otro guardado, y ya no se relee. Si un bloque está saliendo, la app espera a que salga entero (los 37 trozos de un `0x09` o un `0x02` a 50 ms son menos de 2 s) y solo entonces se cierra; el límite de espera nunca corta un bloque que está saliendo. Sin ningún bloque saliendo, espera a que el guardado cancelado termine, que es inmediato, y como mucho 15 s.
- **Puerta (`SafetyGate`, receptor)**: deja pasar `0x04`, `0x09` y `0x02` solo con la forma exacta de §4–§6:
  - total `0A` / `25` / `25`, índice dentro del rango y `sub` 0;
  - `len 0E` en todos los trozos salvo el último, que lleva `02` / `08` / `02`;
  - ceros donde el formato los pone: trozo 35 del `0x09` entero; trozo 36 del `0x09` salvo `5A A5` en los datos 2–3; trozos 27–36 del `0x02`;
  - `5A A5` obligatorio en el trozo 9 del `0x04` (datos 126–127) y en el trozo 36 del `0x09`;
  - **única holgura**: los 12 bytes que siguen a `5A A5` en el trozo 9 del `0x04` (posiciones 7–18 de la trama) pueden llevar cualquier valor, porque ahí va el relleno leído (4.4). En ningún otro sitio; `len` 2 y `5A A5` siguen fijos.

  Y solo cuando `0x05` ha identificado **en esa misma conexión** un modelo de la lista (F75, F87, F87 Pro, F99, F99 Pro). `0x01`, `0x03`, `0x06`, `0x07`, `0x0B`, `0x8E` y el resto siguen rechazados.
- **Un guardado = un turno de la sesión**:
  1. lee `0x44` (guardando los 12 bytes de relleno de su último paquete) (+ `0x49` si hay un color que guardar, + `0x42` en «Personalizado»). Si la respuesta del `0x44` no son 10 paquetes cuyos 140 datos empiezan por el bloque, no escribe nada;
  2. si no cambia nada, no escribe ni copia («Ya estaba así»);
  3. monta todos los trozos que va a enviar, pasa cada uno por la puerta y hace la copia de todo lo que va a escribir;
  4. espera a que no estés escribiendo, solo antes del primer trozo del guardado;
  5. envía los trozos de cada bloque en orden, una vez cada uno, con 50 ms después de cada envío (el `met` del HUB), contando los ecos sin esperarlos;
  6. espera 500 ms, relee y compara byte a byte. Si no coincide: «no confirmado», se queda la copia y el estado se actualiza con lo releído. **Nunca restaura ni reenvía solo.**
- En «Personalizado», entre el `0x04` (a modo 277) y el `0x02` relee el `0x44` (500 ms después); si no coincide, para ahí, antes de enviar ningún color.
- Después de un guardado que no se pudo releer, Tecla espera 500 ms antes de volver a leer el estado del teclado.
- No escribe un bloque de iluminación sin `5A A5` en 126–127, ni una paleta que no mida 490 bytes o que sea todo `00` o todo `FF`.
- Con cable y receptor a la vez, guarda por cable, y mientras dura un guardado por cable el sondeo periódico no pregunta nada por radio.
