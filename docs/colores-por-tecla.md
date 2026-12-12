# Colores por tecla (modo «Personalizado», 277) en el F99 Pro por cable

Lectura estática de `DPk7Oogo.js` (driver `jpt`/`i3t`), `D7lq4Ywq.js` (Light_Class) e `index-DMkxgLyk.js`. No se ha ejecutado JS ni se ha abierto ningún dispositivo HID.
- Los offsets son bytes del fichero original.
- "desof." indica un extracto con los nombres ya sustituidos.
- La confianza va como en `protocolo-cable-hub.md` (PCH): alta, media o baja.

## 0. Resumen (corrige PCH §7.4d)

**Cada clic en una tecla genera, en el driver `jpt`, estos tres pasos:**
1. Una lectura 0x86 completa: SET más GET inmediato.
2. Una escritura 0x06 completa, con los 378 bytes de las 126 teclas y solo la tecla pulsada cambiada.
3. Una pausa de 150 ms en el UI.

**Lo que no hace:** no hay envío por tecla suelta, ni fragmentación, ni ack, ni ningún 0x04 o cambio de modo. Los 150 ms son una pausa del UI **después de cada tecla escrita**, no entre tramas. Entre dos envíos del driver hay además 30 ms de cola.

## 1. Procedimiento de escritura por cable (`jpt`)

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| 1.1 | **Lectura** (`getKeyboardCustomLightColor`): SET feature `86 00 00 01 00 7A 01` (len 0x017A = 378) y después `receiveFeatureReport`. Devuelve 126 objetos `{r: d[o], g: d[o+126], b: d[o+252], pos: 8+4·o}`, donde `d` son los datos tras la cabecera de 7 bytes. Exige `d.length === 378`; si no, lanza "Server Error". | `DPk7Oogo.js` @1934063, desof.: `new Uint8Array([134,0,0,1,0,122,1]);await this.sendCommand(t);const r=126,…if(i.length!==r*3)throw…pos:8+o*4` (@1934258) | alta |
| 1.2 | **Una tecla** (`setKeyboardCustomLightColor({pos,color})`): (a) SET `86 00 00 01 00 7A 01`; (b) GET inmediato, cuyos datos son `s`; (c) `c=(pos−8)/4` y, si `0≤c<126`, `s[c]=R, s[c+126]=G, s[c+252]=B`; (d) SET `06 00 00 01 00 7A 01` + `s`. **No comprueba la longitud de `s`** en este método. | @1934317 (GET), @1934613: `const u=new Uint8Array([6,0,0,1,0,122,1,...s]);await this.sendCommand(u)` | alta |
| 1.3 | **Todas las teclas** (`setKeyboardCustomLightColorArray([{pos,color}…])`): un solo GET 0x86, aplica todos los cambios sobre la copia y hace **un solo** SET `06 00 00 01 00 7A 01` + 378 bytes. | @1934733 y @1935059: `new Uint8Array([6,0,0,1,0,122,1,...o])` | alta |
| 1.4 | **Trama 0x06 en el cable**, de 520 B, como el resto de PCH: `[ID] 06 00 00 01 00 7A 01 R0…R125 G0…G125 B0…B125`, con ceros hasta 519. Por tanto, R de la tecla *i* está en el byte 8+i, G en 134+i y B en 260+i (contando el ID como byte 0). No lleva `5A A5` ni checksum. | `sendCommand`: `payloadBuffer.fill(0); set(e.slice(0,519))` (PCH §2) | alta |
| 1.5 | Matiz: `s` son **todos** los bytes del GET tras la cabecera. Si el teclado devuelve un informe más largo que 7+378, el HUB reenvía esos bytes extra detrás de los 378. **Tecla debe enviar exactamente 378 + ceros** (PCH §8.2). | `parseKeyboardCustomLightColor` → `t.slice(7)` (desof. ~1990027) | media |
| 1.6 | **Tiempos**: `sendCommand` se resuelve en cuanto se envía. La cola (`processQueue`) espera `delay(30)` **después** de cada SET. El GET se hace en seguida, sin pasar por la cola, con un timeout de 3 s. Así, la secuencia es SET 0x86 → GET → SET 0x06, este último ≥30 ms después del primer SET. **No hay GET ni ack tras el 0x06**, y no hay reintentos. | `processQueue … await this.delay(30)` (@1951066); `receiveFeatureReport(e=3e3)` (@1953268) | alta |
| 1.7 | **150 ms**: en el UI, `changeKeyCustomColor(tecla)` recorre `deviceLayout`. Para cada entrada con el mismo `keyValue` llama a `setKeyboardCustomLightColor`, luego a `updateCustomColor(tecla)` (que solo pinta en pantalla, sin E/S) y espera `setTimeout(…,0x96)`. Es decir: **150 ms tras cada tecla escrita**. Normalmente hay una entrada por `keyValue`, así que es una pausa tras cada clic. | `D7lq4Ywq.js` @29407–29829: `…setKeyboardCustomLightColor(v),await this.updateCustomColor(k),await new Promise(r=>setTimeout(r,0x96))` | alta |
| 1.8 | **Alternar, no solo pintar**: si la tecla ya tiene el color activo (`customBg === activeColor`), el clic envía **negro** `{0,0,0}`. Si no, envía el color activo, con 0 en los canales que falten. | `D7lq4Ywq.js` @29407: `…?{'pos':p,'color':{'r':0x0,'g':0x0,'b':0x0}}:{'pos':p,'color':{'r':c.r\|\|0,…}}` | alta |
| 1.9 | El `pos` que manda el UI es **`entradaLayout.col`** (`col \|\| 0`). En el layout, el campo `col` es la posición en la trama (8+4·índice), no una columna visual. Si falta, `pos=0`, el índice queda en −2 y el driver lanza error. | desof.: `const p=k.col\|\|0x0` y en `updateCustomColor`: `v20.col && v17.pos===v20.col` | alta |
| 1.10 | **Cambio de modo**: pintar **no** envía 0x04. El paso a Custom lo hace `selectMode(277)` (0x84 → 0x04 con bytes 9–10 = `01 15`, y 0x8A/0x0A de paleta, según PCH §7.4d). Después hace `updateCustomColor()` **sin argumento**, que es un GET 0x86 para pintar el teclado en pantalla. Pintar solo está permitido si `deviceShowColor` (modo 275 o 277). | `selectMode`: `deviceShowColor=[0x115,0x113].includes(mode)` (@22887) | alta |
| 1.11 | **«Guardar»**: no existe un guardado aparte. Cada clic escribe en el acto la trama completa. El envío en bloque (`…Array`) solo lo usa «Borrar» (§3). | Light_Class completa (sin otra llamada a `…Array`) | alta |

**Receta para Tecla (una tecla):** SET 0x86 → GET (valida 7+378) → modifica R/G/B del índice → SET 0x06 con 378 B + ceros → espera ≥30 ms antes del siguiente SET. Para pintar muchas teclas, es mejor una sola lectura y una sola escritura (como hace `…Array`) que N ciclos: el firmware lo admite, porque así trabaja «Borrar».

## 2. Mapa de teclas del F99 Pro (índice 0…125)

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| 2.1 | Las entradas `kw` del F99 Pro (uuid 0x030000000158) **no** llevan `defaultLayout`. El layout lo pone `Info_Class.initModule()` (`CFqtti8j.js`), que **no tenemos**. | index `Ir()` (desof. ~612016): `new Info_Class(store); await …initModule(deviceInfo)`; tabla `kw` @459318 | alta |
| 2.2 | `CFqtti8j.js` (Info_Class) y `Bd0l4rHf.js` (Key_Class) de la familia `Ge` dependen de **`DhYlHwi2.js`** (mapDeps 0x26). Ese chunk exporta `Device_Pos_68/84/87/99/108`. En la tabla, `Device_Pos_99` se usa para "HERO 99 HE" (Bytech HE), así que **es probable, pero no seguro**, que el F99 Pro use ese mismo layout. | index: `Ge={'Info_Class':…import("./CFqtti8j.js"),__vite__mapDeps([0x2f,0x2,0x26,…])`; `Ai=()=>import("./DhYlHwi2.js")…Rw=L0(Ai,"Device_Pos_99")`; lista mapDeps[0x26] = `assets/DhYlHwi2.js` | media |
| 2.3 | **No se ha escrito `f99pro-teclas.json`**: sin `DhYlHwi2.js` y `CFqtti8j.js` no hay datos de etiqueta, fila ni columna por índice, y no quiero inventarlos. Para hacerlo hacen falta esos dos ficheros del mismo origen que `index` (`assets/DhYlHwi2.js`, `assets/CFqtti8j.js`; `Bd0l4rHf.js` es opcional). | — | — |
| 2.4 | **Alternativa sin el layout del HUB: leer el mapa del propio teclado** (es una lectura). SET `83 LL 00 01 00 F8 01`, con `LL = capa&3 \| (sistema&1)<<2`; usar `00` para la capa 0. Le sigue un GET con 504 B = 126 valores **big-endian de 32 bits**. El valor *i* está en `pos = 8+4·i`, **el mismo índice *i* que el color** (`light_pos`/`pos` comparten *i*). | `getKeyboardKeys` @1931158: `[131,a&3\|((e.system??0)&1)<<2,0,1,0,248,1]`; `parseKeysFromResponse` → `Os()` (@1915559): `{value:i,pos:8+a*4,effect_pos:8+a*3,light_pos:8+a*1,…}` | alta |
| 2.5 | **Cómo decodificar el valor** (tabla `UV`, inglés): tecla normal = uso HID en el byte bajo (Esc `0x29`, A `0x04`, Intro `0x28`, flechas `0x4F–0x52`, numérico `0x53–0x63`). Modificadores como bits del byte 2: LCtrl `0x00010000`, LShift `0x00020000`, LAlt `0x00040000`, LWin `0x00080000`, RCtrl `0x00100000`, RShift `0x00200000`, RAlt `0x00400000`, RWin `0x00800000`. Fn = `0x0D000000`. Byte 3 = tipo: 3 macro, 32 SOCD, 33 MT, 34 TGL. Las ranuras sin tecla deberían ser 0 (no verificado). | `const UV=[{value:41,name:"ESC"},…{value:131072,name:"L_shift"},…{value:218103808,name:"Fn"}…]` (@1891389); `oet()` (desof. ~1944582) | alta (codificación) / baja (ranuras vacías) |
| 2.6 | **Teclas ISO**: el HUB tiene tablas por idioma (`iet` alemán, `ret` francés, `aet` japonés). La tecla extra junto a Shift izquierdo es el uso HID `0x64` («><\|» en DE, «><» en FR). La tecla junto a Intro en ISO (uso HID estándar `0x32`) el HUB la nombra con `0x31` («'#» en DE, «*µ» en FR). Intro ISO es la misma `0x28`. En la lectura 2.4, la ranura que contenga `0x64` es la tecla ISO. **No sé si el F99 Pro ANSI tiene esa ranura vacía o con un valor**: depende del firmware o del layout que no tenemos. | tablas `iet` (@~1932772 desof.), `ret` (@~1926848 desof.) | media |
| 2.7 | Advertencia sobre 2.4: si el usuario ha reasignado teclas en la capa 0, el mapa reflejará la reasignación. Lo seguro es usar 2.4 como mapa **físico** solo si coincide con el layout de fábrica, o combinarlo con el layout del HUB cuando lo tengamos. | inferencia | media |

## 3. Herramientas del UI en Custom

| Herramienta | Resultado | Fuente | Conf. |
|---|---|---|---|
| Pintar | **Sí.** Clic en una tecla: alterna entre el color activo y negro, con escritura inmediata (§1.7–1.8). No hay pintar arrastrando ni selección múltiple en la clase. `activeKey` y `chooseLength` existen pero no se usan. | `changeKeyCustomColor` @~29400 | alta |
| Rellenar todo | **No** hay método en la Light_Class. La página Vue que la usa no está descargada. | Light_Class completa | media |
| Presets | **No** hay presets de Custom. Solo existe la página `type1` (`lightSupportPage`). | `D7lq4Ywq.js` @12885 | media |
| Borrar | **Sí.** El flag `clearCustom` (modos 275/277) muestra el botón (texto `kLight.customRe`, «重置»). Hace `resetCustomLight`: GET 0x86, toma las teclas con color distinto de 0 y llama a `…Array` con todas a negro (otro GET y **un** SET 0x06). | `clearCustom` @22119; `{'r':0x0,'g':0x0,'b':0x0}` @30242 | alta |
| Brillo en Custom | El deslizador **se muestra y está habilitado** (`lightlyDisabled: false` siempre). Pero `setEffectInfo` sale sin enviar nada si `deviceShowColor && activeColor`, y el driver tampoco escribe brillo para 277. **En Custom el brillo del HUB no tiene efecto**, y la velocidad tampoco. El color activo solo sirve para pintar. | `lightlyDisabled` @21596; `setEffectInfo` `)return;let` @25032 | alta |

## 4. Receptor 2,4 GHz (`i3t`): **sí** tiene escritura por tecla

| # | Afirmación | Fuente | Conf. |
|---|---|---|---|
| 4.1 | **Lectura**: output report `42 00 00 00 00 00 00`, con caché `St.customLight` y reintentos. Formato de datos igual: planos R/G/B de 126. | `DPk7Oogo.js` @2040153: `new Uint8Array([66,0,0,0,0,0,0])` | alta |
| 4.2 | **Escritura**: comando **0x02**. Los 378 B se rellenan hasta 512 y se trocean en 37 paquetes de 14: `02 25 idx 0E d0…d13 chk` (0x25 = 37 paquetes), con `chk = (reportId + suma) & 0xFF`. En el último paquete, el byte 3 vale 2. Tanto una tecla como todas reenvían el bloque completo. | @2066572: `let d=[2,o&255,s&255,14,...l];f&&(d[3]=l.length%14==0?2:…)` | alta |

## 5. Preguntas abiertas

1. Falta el layout exacto del F99 Pro (etiqueta, fila y columna por índice). Hace falta `DhYlHwi2.js` y `CFqtti8j.js`.
2. ¿Responde el teclado al 0x86 con exactamente 7+378 bytes de datos, o con el informe completo? Si responde con el completo, `getKeyboardCustomLightColor` del HUB fallaría siempre (es el rompecabezas de PCH §2). Se puede comprobar con una captura.
3. ¿Muestra el firmware los colores del 0x06 si el modo activo no es 277? El HUB solo pinta estando en 275 o 277.
