# Protocolo por cable del AULA HUB para el F99 Pro (lectura estática del JS oficial)

Fecha: 2026-12-12. Fuente: `https://hub.aulacn.com/assets/` (copias locales, no incluidas en el repositorio).
No se ejecutó nada del JS ni se habló con ningún dispositivo HID.

## 0. Resumen

- El driver que habla por **feature reports** (cable) es la clase `jpt` de `DPk7Oogo.js`, exportada como `cz`. La clase del receptor 2,4 GHz es `i3t` (exportada como `cy`) y usa *output reports* de 19 bytes + checksum. Las demás clases de protocolo del archivo (`Xpt`, `e3t`, `n3t`, `u3t`) no se exportan ni se referencian: código muerto.
- Trama por cable: `sendFeatureReport(reportId, payload[519])`, o sea `[reportId][cmd][sub][0][total][index][lenLo][lenHi][datos…]`, 520 bytes con el ID. Los datos empiezan en el byte 8 de la trama (contando el ID).
- **Leer la iluminación** es `0x84` con `len = 0x0080`. **Escribir** es siempre leer, modificar y reescribir con `0x04` el bloque entero, sin ningún comando de «guardar» ni «aplicar» y sin esperar confirmación.
- La tabla de efectos **no tiene un offset fijo**. El HUB busca el primer par `FF FF` o `FF F0` en el bloque, y la tabla empieza 2 bytes después (`c`). El efecto `m` usa `[c+2m−2] = brillo` y `[c+2m−1] = (velocidad<<4) | color`.
- Color: el HUB solo escribe `0` (color único) o `7` (multicolor) en el nibble bajo. El RGB del color único va en otra tabla, la paleta `0x8A`/`0x0A`, en `modo*21 + 0..2`.
- Los números de efecto del firmware son los del UI desplazados en 1: Estático = 1 y `dynamicN` = N+1. Lo confirma la lista del F99 Pro en `D7lq4Ywq.js` (§7).
- **Actualización (`D7lq4Ywq.js`, Light_Class, leído después):** el UI envía `bright = deslizador − 1` y `speed = deslizador − 1`. Por cable, el máximo de ambos deslizadores es 21, así que se envía brillo **0..20** (máximo `0x14`). Por 2,4 GHz el máximo es 6 y el brillo se multiplica ×4. «Personalizado» es 277 (`0x115`), «apagado» es 0, y al elegir un efecto el UI siempre fuerza color único y reescribe la paleta. Esto corrige el brillo 0..4 que había deducido del código de voz.

## 1. Método

- `DPk7Oogo.js` usa arrays de cadenas rotados (`function tx(n){return nk()[n-437]}` más un IIFE que rota con `parseInt`). `index-DMkxgLyk.js`, `9buCg5ET.js` y `BjnuF8TX.js` usan además RC4 y base64 (`_0x2ef3(idx,'clave')`).
- Reimplementé en Python el algoritmo de rotación y el descifrado RC4 (`tools/deob.py`, `rc4deob.py`). La rotación se verifica cuando la expresión de control coincide exactamente con su constante; coincidió en los 25 decodificadores. Comprobé el resultado con llamadas que aparecen en claro junto a las ofuscadas, por ejemplo `this.sendCommandDebounced(f)` junto a `this[t(476)](h)`, donde `t(476)` = `"sendCommandDebounced"`.
- **Offsets**: son siempre offsets en **bytes** del archivo original (con `grep -ob`). Los extractos marcados «desof.» tienen sustituidas las llamadas a la tabla de cadenas (`e[t(626)]` → `e["mode"]`). Los números, la estructura y el orden son literales. Los extractos marcados «crudo» son texto tal cual.
- `9buCg5ET.js` es el archivo de traducciones al español, y sus «0x84» son índices de cadenas. `BjnuF8TX.js` es la página `/checkDevice`. Ninguno de los dos contiene código de protocolo.

## 2. Qué clase se usa para el F99 Pro por cable

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 2.1 | El F99 Pro por cable está en la tabla `kw` con `uuid 0x30000000158`, `pId 0x10c`, `vId 0x258a`, `usage 1`, `usagePage 0xff00` y `layoutClass {...Ge}`. Es la misma `Ge` que usan F75, F87, F87 Pro y F99. | `index-DMkxgLyk.js` @458996, crudo: `{'uuid':[0x30000000158],…,'pId':0x10c,'vId':0x258a,'wireless':0x0,'deviceType':0x1,…,'usage':0x1,'usagePage':0xff00,'layoutClass':{...Ge}}` | alta |
| 2.2 | La entrada 2,4 GHz del F99 Pro es `pId 0xfa09`, `vId 0x3554`, `usage 2`, `usagePage 0xff02`. | `index-DMkxgLyk.js` @459318 (misma tabla) | alta |
| 2.3 | En `Ge`, `Light_Class` se carga en diferido desde `./D7lq4Ywq.js` (mapDeps `0x30`, que depende de `DPk7Oogo.js`). Ese archivo **no está** en las copias. | `index-DMkxgLyk.js` @455698, desof.: `Ge={'Info_Class':()=>q(()=>import("./CFqtti8j.js"),…),'Light_Class':()=>q(()=>import("./D7lq4Ywq.js"),__vite__mapDeps([0x30,0x2,0x1,0x3,0x4])),…` | alta |
| 2.4 | No hay tabla por modelo (344, 0x158 ni «F99 Pro») que cambie offsets o rangos en el código disponible. `0x30000000158` solo aparece en las dos entradas de `kw`. | búsqueda en `index` y `DPk7Oogo` desofuscados | alta (para estos archivos); el chunk diferido podría tenerla, sin verificar |
| 2.5 | `DPk7Oogo.js` solo exporta `jpt as cz` e `i3t as cy`. `Xpt`, `e3t`, `n3t` y `u3t` aparecen una sola vez, en su definición, y no se exportan. | `DPk7Oogo.js` @3590965: `i3t as cy,jpt as cz` | alta |
| 2.6 | `jpt` es la clase de cable: elige la colección con feature e input reports y `usagePage>=65280`, toma su **primer** feature report como `reportId` y crea un buffer de 519 bytes. | `DPk7Oogo.js` @1927979–1928260, desof.: `o.featureReports.length>0&&o.inputReports.length>0&&o.usagePage>=65280),a=i.featureReports[0];…this.reportId=a.reportId,this.payloadBuffer=new Uint8Array(519)` | alta |
| 2.7 | `i3t` es la clase del receptor: colección con output e input reports, `outputReports[0]`, buffer de 19 bytes y checksum `sum(bytes)&255`. Se envía con `sendReport`, no con feature reports. | `DPk7Oogo.js` @2034808 (`new Uint8Array(19)`), @2062775 crudo: `calculateChecksum(e){…for(…)r+=e[i];return r=r&255,r&255}` | alta |
| 2.8 | Por tanto, el Light_Class del F99 Pro por cable usa `jpt` (`cz`). `D7lq4Ywq.js` no importa ninguna clase de protocolo: recibe un `ServiceDevice` inyectado y llama exactamente a `getKeyboardLight`, `setKeyboardLight`, `getKeyboardCustomLightColor`, `setKeyboardCustomLightColor` y `setKeyboardCustomLightColorArray`, la API de `jpt` (cable) y de `i3t` (2,4 GHz). Para el cable, `jpt` es la única clase exportada con feature reports. | `D7lq4Ywq.js` @22540, desof.: `const r=await this.ServiceDevice.getKeyboardLight();this.activeData.mode=r.mode,this.activeData.lightly=r.bright+0x1,this.activeData.speed=r.speed+0x1`; @24300: `await this.ServiceDevice.setKeyboardLight(obj)` | media-alta (la inyección se hace en otro chunk que no he visto) |

## 3. Transporte común (cable, clase `jpt`)

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 3.1 | Cada envío pone a cero el buffer de 519, copia el comando (como mucho 519 bytes) y llama a `sendFeatureReport(reportId, buffer)`. WebHID antepone el ID, así que en el cable van 520 bytes: `[ID][cmd][sub][0][total][index][lenLo][lenHi][datos 512]`. | `DPk7Oogo.js` @1952706, desof.: `this.payloadBuffer.fill(0),this.payloadBuffer.set(e.slice(0,519),0),await this.device.sendFeatureReport(this.reportId,this.payloadBuffer)` | alta |
| 3.2 | El ID no está fijado en el código: sale del descriptor (2.6). La comunidad dice 0x06, lo que cuadra con 519 + 1. | 2.6 | media (el valor 6 no aparece en el código) |
| 3.3 | Los envíos pasan por una cola global con **30 ms de espera después de cada envío** antes del siguiente. | `DPk7Oogo.js` @1951066, desof.: `for(iM=!0;Ob.length>0;){const t=Ob[0];try{const r=await t.task();t.resolve(r)}catch(r){t.reject(r)}finally{Ob.shift()}await this.delay(30)}` | alta |
| 3.4 | En una lectura, el GET (`receiveFeatureReport`) se hace **justo después** de que se resuelva el SET, sin espera intermedia, con un **timeout de 3000 ms** y **sin reintentos**. | `DPk7Oogo.js` @1931318: `t=new Uint8Array([132,0,0,1,0,128]);return await this.sendCommand(t),await this.parseKeyboardProfile()`; @1952978: `async receiveFeatureReport(e=3e3){…Promise.race([r,i])…` | alta |
| 3.5 | La respuesta se pasa a un array y se **descarta el primer byte** (el ID). A partir de ahí, `t[0..6]` es la cabecera y los datos son `t.slice(7)`. Es decir: datos = trama[8…] contando el ID. | `DPk7Oogo.js` @1953268, desof.: `for(let s=0;s<a.byteLength;s++)o.push(a.getUint8(s));return o.length>0&&o.shift(),o` | alta |
| 3.6 | Las escrituras «debounced» esperan 100 ms. Si llegan varias en ese intervalo, **solo se envía la última** y las anteriores se descartan sin resolverse. | `DPk7Oogo.js` @1956132, desof.: `this.pendingCommands.push({cmd:e,…}),this.sendCommandTimeout=setTimeout(async()=>{const s=this.pendingCommands[this.pendingCommands.length-1];…await this.sendCommand(s.cmd)…},100)` | alta |
| 3.7 | El HUB no valida el eco del comando ni `5A A5` en ninguna respuesta. Solo comprueba la longitud (`<7` es error) y, para la iluminación, que exista el marcador `FF FF`/`FF F0` (5.4). | `DPk7Oogo.js` @1954006, desof.: `async parseKeyboardProfile(){…if(t.length<7)throw new Error("Server error");return t.slice(7)}` | alta |
| 3.8 | La longitud real de la respuesta parece ser **8 + len** (con el ID), no 520. Hay dos indicios: el per-key exige exactamente `len` bytes de datos (`!==126*3`) y `parseUuid` interpreta como número todo lo que va desde el byte 8 hasta el final, lo que solo da `0x30000000158` si la respuesta tiene 14 bytes. | `DPk7Oogo.js` @1934153: `if(i.length!==r*3)throw…`; `index-DMkxgLyk.js` @568347/@568504, desof.: `Array.from(b).slice(0x8).map(x=>x.toString(16).padStart(2,'0')).join('');return Number(('0x'+h).replace(/^0x0+/,'0x'))` | media |

## 4. Identidad

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 4.1 | Al conectar, el DeviceManager de `index` envía `[0x82,0x01,0x00,0x01,0x00,0x06,0x00]` a **cada** feature report de la colección que coincide (usage 1 / page 0xFF00). El buffer, rellenado con ceros, tiene la longitud del descriptor, o `0x207` (519) si no la encuentra. Justo después hace un GET, sin espera ni reintento. | `index-DMkxgLyk.js` @566558, crudo: `_0x3f4ea2=[0x82,0x1,0x0,0x1,0x0,0x6,0x0]`; @566803: `Ho(…)||0x207;await lE(…,new Uint8Array(_0x3f4ea2),…);const _0x3b2669=await cE(…)`; `lE` @513101 hace `new Uint8Array(len).fill(0).set(cmd)` y luego `sendFeatureReport` | alta |
| 4.2 | Parseo en `index`: los bytes de la respuesta **desde el 8** (con el ID), en hexadecimal, se convierten en número. Para el F99 Pro, `03 00 00 00 01 58` da `0x30000000158`, que se busca en `kw[].uuid`. | `index-DMkxgLyk.js` @568504 (ver 3.8) y `readDeviceUuids` en @566191 | alta |
| 4.3 | El driver `jpt` tiene otra variante, `getDeviceBasicAttributes`, que envía `[0x82,0x01,0x00,0x01,0x00,0x0A,0x00]` (len 10). Tras quitar el ID: uuid = `t[7..12]` (6 bytes, el código de modelo), versión = `t[13..14]` mostrada como `"0x"+hex(t13)+hex(t14)` y tamaño de pantalla = tabla `h5e[t[15]]`. | `DPk7Oogo.js` @1930127, crudo: `t=new Uint8Array([130,1,0,1,0,10,0])`; @1953393, desof.: `if(t.length<13)throw…;const r=t.slice(7,13)…,i=t.slice(13,15)…,a=t.slice(15,16).map(o=>h5e[Number(o)]);return{uuid:"0x"+r.join(""),version:"0x"+i.join(""),screenSize:a[0]||null}` | alta (formato); media (que la versión de firmware sean los bytes 13–14) |
| 4.4 | Para la trama del cable: modelo en los bytes 8..13 contando el ID, es decir los datos 0..5. Firmware en los datos 6..7, solo si se pide con len ≥ 8. | 4.2 y 4.3 | alta |

## 5. Lectura del bloque de iluminación (`0x84`)

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 5.1 | El comando es `[0x84,0x00,0x00,0x01,0x00,0x80]`, 6 bytes literales. El séptimo (lenHi) queda en 0 por el relleno de ceros. Trama completa: `06 84 00 00 01 00 80 00` + 512×`00` = 520 bytes. No lleva checksum. | `DPk7Oogo.js` @1931348, crudo: `new Uint8Array([132,0,0,1,0,128])` | alta |
| 5.2 | Se intercambian 1 SET_FEATURE y 1 GET_FEATURE, en ese orden y sin espera entre ellos (3.4). Si no hay respuesta en 3 s, salta el error y no se reintenta. | 3.4 | alta |
| 5.3 | La respuesta se valida y se monta así: se quita el ID, se comprueba que la longitud sea ≥7 y se devuelve `slice(7)` como «profile». No hay reensamblado porque es un único paquete (`total=1`, `index=0`). | 3.5 y 3.7 | alta |
| 5.4 | Para localizar la tabla de efectos se recorre el bloque y el primer `i` con `b[i]==0xFF && (b[i+1]==0xFF \|\| b[i+1]==0xF0)` da `c=i+2`. Si no existe, el HUB aborta con «Configuration table is incorrect». | `DPk7Oogo.js` @1952640, crudo: `for(let i=0;i<e[t(530)]-1;i++)if(e[i]===255&&(e[i+1]===255\|\|e[i+1]===240)){r=i+2;break}return r>0?r:-1` | alta |
| 5.5 | Decodificación (`getKeyboardLight`): `modo = b[9]!=0 ? (b[9]<<8)\|b[10] : b[10]`, `brillo = b[c+2·b[10]−2]`, `velocidad = b[c+2·b[10]−1]>>4`, `color = …&0x0F`. El tipo es 2 (multicolor) si el color es 7, y 1 en otro caso. Para los modos `[0,277,275,19]` se fuerzan velocidad 0, brillo 0 y tipo 1, y para el modo 1 se fuerza velocidad 0. | `DPk7Oogo.js` @1940153, desof.: `const i=r+t[10]*2-2,a=r+t[10]*2-1,o=t[a]>>4&15,s=t[i],c=t[a]&15,u=t[9]!=0?t[9]<<8\|t[10]:t[10],l=[0,277,275,19];return{mode:u,speed:l.includes(u)\|\|u==1?0:o,bright:l.includes(u)?0:s,type:l.includes(u)?1:c==7?2:1}` | alta |
| 5.6 | Otros campos del mismo bloque que usa el driver: `b[24]` = tiempo de reposo y `b[3]` = rebote (debounce). | `DPk7Oogo.js` @1930790, desof.: `r[24]=e;let i=new Uint8Array([4,0,0,1,0,128,0,...r])`; @1930971: `r[3]=e` | alta |

## 6. Escritura (`0x04` y paleta `0x8A`/`0x0A`)

`jpt.setKeyboardLight({mode, speed, bright, type, color:{r,g,b}})`, en `DPk7Oogo.js` @1933330–1933960:

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 6.1 | Siempre es **leer, modificar y escribir**. Primero se lee el bloque (`0x84`) y luego, **siempre**, también la paleta: `[0x8A,0x00,0x00,0x01,0x00,0xE3,0x01]` (len 0x01E3 = 483 = 23×21). | @1933330, desof.: `let r=await this.getKeyboardProfile(),i=await this.getKeyboardLightColor()`; @1931462, crudo: `new Uint8Array([138,0,0,1,0,227,1])` | alta |
| 6.2 | `b[9]=(mode>>8)&0xFF`, `b[10]=mode&0xFF` (16 bits, big-endian). Si `speed>20` o `bright>20`, se lanza un error. | @1933385, crudo: `r[9]=(e.mode&65280)>>8,r[10]=e.mode&255,e[t(453)]>20\|\|e[t(664)]>20)throw` | alta |
| 6.3 | `s = ((speed & 0x0F) << 4) \| (type==1 ? 0 : 7)`. Para los modos que **no** son `277, 0, 19, 275`: `b[c+2·mode−2] = bright` (tal cual, sin escalar) y `b[c+2·mode−1] = s`. Para esos cuatro modos solo se escriben los bytes 9 y 10. | @1933484, crudo: `const a=e.speed&15,o=e[t(471)]==1?0:7,s=a<<4\|o`; @1933575: `let u=c+e[t(626)]*2-2;const l=c+e[t(626)]*2-1;![277,0,19,275][t(486)](e[t(626)])&&(r[u]=e[t(664)],r[l]=s)` | alta |
| 6.4 | Trama de escritura: `[0x04,0x00,0x00,0x01,0x00,0x80,0x00, ...bloque]`, con ceros hasta 519. Se reenvía **todo** lo leído tras la cabecera (128 bytes si la respuesta es corta, ver 3.8). | @1933702, crudo: `let f=new Uint8Array([4,0,0,1,0,128,0,...r])` | alta |
| 6.5 | Si `type==1` (color único), el RGB se escribe en la paleta en `modo*21 + {0,1,2}` y se envía `[0x0A,0x00,0x00,**0x00**,0x00,0x00,0x02]` (total=0, len=0x0200) + paleta, en un buffer de 519 con `0x5A` en `h[513]` y `0xA5` en `h[514]`. Eso corresponde a los datos 506–507, o a los bytes 514–515 de la trama contando el ID. | @1933804, crudo: `const d=519,A=[10,0,0,0,0,0,2],h=new Uint8Array(d);h[t(467)](A,0),h[t(467)](i,A[t(530)]);const g=h[t(530)]-1;h[g-5]=90,h[g-4]=165`; `updateGroupColor` @1954693, desof.: `s=21,c=[...e],u=t*s;…(c[u]=r,c[u+1]=i,c[u+2]=a)` | alta |
| 6.6 | Orden y tiempos: SET 0x84 → GET inmediato → SET 0x8A (≥30 ms después del SET anterior) → GET inmediato → ≈100 ms (debounce) → SET 0x04 → ≈100 ms (debounce; los 30 ms de la cola transcurren en paralelo) → SET 0x0A, este último solo si es de color único. Después de escribir **no se espera ninguna confirmación** (ningún GET). | @1933913, crudo: `await this.sendCommandDebounced(f),await this[t(476)](h)}else await this[t(476)](f)`, más 3.3 y 3.6 | alta |
| 6.7 | No hay comandos de abrir, cerrar, guardar ni aplicar. `open()` solo llama a `device.open()` de WebHID. | `jpt.open` (desof.: `!this.device.opened&&await this.device.open()`), sin otras tramas | alta |
| 6.8 | Discrepancia interna: la clase muerta `e3t` (no exportada) es **otra disposición**: modo en `[33]`, `brillo*4` en `[34]`, y el `0x0A` con `total=1` y `5A A5` sobre los dos últimos bytes de la paleta. **No usarla.** | `DPk7Oogo.js` @1982215, crudo: `r[33]=e[t(265)],r[34]=e[t(258)]*4;…r[35]=s`; @1982651: `[10,0,0,1,0,0,2,...i]` | alta (que existe); media (que no se usa) |

## 7. Del UI a los bytes del bloque (F99 Pro)

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 7.1 | Números de efecto del firmware, sacados del comando de voz de `jpt`, que llama a `setKeyboardLight` con estos `mode`: 1 常亮 Estático, 2 呼吸 Respiración, 3 梦幻彩虹, 4 一触即发, 5 雨中漫步, 6 七彩轮盘, 7 按键涟漪, 8 繁星点点, 9 踏雪无痕, 10 川流不息, 11 随波逐流, 12 如影随形, 13 正炫光波, 14 横排跑马, 15 旋转风车, 16 七彩瀑布, 17 花开富贵. | `DPk7Oogo.js` @1925716, crudo: `{keyword:"常亮",aliases:["长亮","常量"],patch:{mode:1,speed:9,bright:4,type:2}},{keyword:"呼吸",…patch:{mode:2,…}}` | alta |
| 7.2 | **Lista real del UI para el F99 Pro** (`deviceId "0x030000000158"`, compartida con el F99 `0x0300000000a4`), en el orden del menú y como `etiqueta → mode`: Custom → **277 (0x115)**, Static → **1**, Breathing → 2, Dream Rainbow → 3, Instant Trigger → 4, Rain Walk → 5, Ripple Spread → 7, Starry Sky → 8, Flowing Stream → 10, Drifting → 11, Shadow Follow → 12, Sine Wave → 13, Rotating Windmill → 15, Colorful Waterfall → 16, Flower Bloom → 17. Es decir, `dynamicN` = N+1. **No aparecen** los modos 6 (Rainbow Wheel), 9 (Snow Trail), 14 (Left-Right Scan), 18 (Rotating Storm) ni 19. El F75, el F87 y el F87 Pro usan la misma lista. | `D7lq4Ywq.js` @18499 / @18528, crudo: `case _0x39dd39(0x215,'fld2'):case _0x39dd39(0x1a6,'sVCS'):return[{…'value':0x115},{…'value':0x1},…` (0x1a6 → `"0x030000000158"`) | alta |
| 7.3 | Modos especiales: **0 = luz apagada**, porque el interruptor hace `mode = on ? 1 : 0` y envía. **277 = Custom (por tecla)** en el F99 Pro. 275 (0x113) es el Custom de otro modelo (`0x0600000000b6`). El 19 no lo usa este UI. El driver no escribe brillo ni velocidad para `0, 19, 275, 277` (6.3). | `D7lq4Ywq.js` @25944, desof.: `closeLight(on){this.activeData.mode=on?0x1:0x0;…await this.setEffectInfo()}`; @22132: `'clearCustom':[0x115,0x113].includes(mode)` | alta |
| 7.4 | **Rangos que envía el UI**: `bright = lightly − 1` y `speed = speed − 1`, donde `lightly`/`speed` son los valores del deslizador. Al leer se hace la inversa (`lightly = bright + 1`), así que el mínimo del deslizador es 1. Por **cable**, `maxLightly = maxSpeed = 0x15 (21)`, lo que da brillo **0..20** (máximo `0x14`, el tope del driver es `>20`). Por **2,4 GHz**, `maxLightly = maxSpeed = 6` y `bright = floor((lightly−1)×4)`, así que el brillo también llega a 0..20 y la velocidad a 0..5 sin escalar. Los dos caminos coinciden en brillo máximo = 20. Los rangos de voz de `jpt` (0..4 y 0..9) **no** son los del UI. | `D7lq4Ywq.js` @12851, crudo: `'maxLightly':0x15,'maxSpeed':0x15`; @14128: `…]=0x6,this[…]=0x6` (si `wireless`); @24179, desof.: `{'mode':mode,'speed':speed-0x1,'bright':lightly-0x1,'type':randomColor?0x2:0x1,'color':rgb}`; @24516 / @25724: `bright=Math.floor(bright*0x4)` solo si `wireless` | alta (fórmulas); media-alta (que el máximo del deslizador sea `maxLightly`: el componente del deslizador no está en el chunk) |
| 7.4b | **Velocidad**: por cable el UI permite 0..20, pero el driver hace `speed & 0x0F`, así que 16..20 se convierten en 0..4 (parece un fallo del HUB). Por 2,4 GHz es 0..5. **El sentido (si 0 es lento o rápido) no se puede deducir** del código: no hay etiquetas lento/rápido para este deslizador. En Estático el deslizador de velocidad está desactivado, pero se sigue enviando `speed − 1`. | 6.3; `D7lq4Ywq.js` @21461, desof.: `_0x7513bd=[0x1]…'speedDisabled':activePage===0&&[0x1].includes(mode)` | alta (wrap); desconocido (sentido) |
| 7.4c | Color en el UI: se **oculta** para los modos 3, 15, 16, 17 y 275 y se **desactiva** si es multicolor, si el modo es 0 o si es 15, 16 o 17. Al **elegir un efecto** (`selectMode`) el UI fuerza `randomColor=false`, es decir `type=1`: siempre color único con el RGB activo del UI (por defecto `rgb(144,238,144)`; si no se puede interpretar, rojo `{255,0,0}`). `getEffectInfo` **no** lee el RGB de la paleta, así que cada cambio de brillo o velocidad en color único reescribe la paleta con el color del UI. | `D7lq4Ywq.js` @21461: `colorClosed:[0x3,0xf,0x10,0x11,0x113].includes(mode)`; @22021: `[0xf,0x10,0x11]`; @23791: `randomColor=!0x1;let c=parse(activeColor)??{'r':0xff,'g':0x0,'b':0x0}`; @12381: `'mode':0x1,'lightly':0x2,'speed':0x3,'activeColor':"rgb(144, 238, 144)"` | alta |
| 7.4d | Custom (277) desde `selectMode`: se envían el `0x04` (solo cambian los bytes 9–10) y el `0x0A` con la paleta **sin cambios**, porque `277*21` cae fuera de los 483 bytes y `updateGroupColor` no toca nada. `setEffectInfo` no escribe nada si `deviceShowColor`. Los colores por tecla: cada clic hace 0x86 (lectura) y 0x06 (trama completa de 378 B), y el UI espera 150 ms tras cada tecla escrita. Ver `colores-por-tecla.md`. | `D7lq4Ywq.js` @22886 / @23687; `updateGroupColor` @1954693 (`u+2<c.length`); per-key: `setTimeout(…,0x96)` | alta |
| 7.5 | Color: nibble bajo **0 = color único** (el RGB sale de la paleta, slot 0 del grupo del modo) y **7 = multicolor**. El HUB **nunca escribe 1..6**. La paleta tiene 23 grupos de 21 bytes, que encaja con 7 slots RGB por modo (nibble 0..6 = slot); esto es una inferencia estructural. | 6.3 y 6.5; `getGroupColor` @1954791: `const r=t*21;…{r:e[r],g:e[r+1],b:e[r+2]}` | alta (0 y 7); baja (significado de 1..6) |
| 7.6 | El «flag multicolor» es exactamente `nibble bajo == 7`. Al leer, `type = 2` si `c==7`. | 5.5 | alta |
| 7.7 | La posición de la tabla depende del modelo, porque se busca con el marcador (5.4). En el F75, efecto 1 en el byte 58 implica el marcador en 56–57. En el F99 Pro **no se conoce la posición**: Tecla debe buscarla igual que el HUB. | 5.4 | alta (método); desconocido (valor del F99 Pro) |
| 7.8 | El byte 27 (SO) no aparece ni en `jpt` ni en Light_Class. Estará en Info_Class (`CFqtti8j.js`), que no está disponible. | ausencia en `jpt` y en `D7lq4Ywq.js` | baja |

### 7.9 Paleta de color único (`0x8A` lectura / `0x0A` escritura), por cable

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 7.9.1 | **Es leer, modificar y escribir.** `setKeyboardLight` siempre lee primero `0x84` y luego `0x8A`. Solo modifica la paleta si `type==1`, y entonces envía **1 trama** `0x0A`. | 6.1 y 6.5 | alta |
| 7.9.2 | Lectura: `06 8A 00 00 01 00 E3 01` + 512×`00` (cmd, sub 0, 0, total 1, index 0, len 0x01E3 = 483). La respuesta se lee justo después y los datos son `resp[8 ..< 8+483]` = 23 grupos × 21 bytes. | `DPk7Oogo.js` @1931462 | alta |
| 7.9.3 | Escritura (1 trama, 520 bytes): `06 0A 00 00 00 00 00 02` = ID 06, cmd 0x0A, sub 0, byte 0, **total 0**, index 0, len 0x0200 (LE `00 02`). Después vienen la paleta completa en los bytes 8..490, ceros en 491..513, **`5A` en 514 y `A5` en 515**, y ceros en 516..519. | `DPk7Oogo.js` @1933804 / @1933913 (ver 6.5) | alta |
| 7.9.4 | El RGB del modo `m` está en `paleta[21m]`, `[21m+1]` y `[21m+2]`, que en la trama son los bytes `8+21m`, `9+21m` y `10+21m`. Para Estático (m=1): **bytes 29, 30 y 31**. El resto del grupo (18 bytes) se conserva. | `updateGroupColor` @1954693 | alta |
| 7.9.5 | Tiempos: GET inmediato tras cada SET de lectura y ≥30 ms entre SETs. El `0x04` y el `0x0A` van cada uno tras un debounce de 100 ms, primero el `0x04`. No hay confirmación ni reintento. | 3.3, 3.6 y 6.6 | alta |
| 7.9.6 | **Por 2,4 GHz nunca se envían `0x8A` ni `0x0A`**: `i3t` lee la paleta con `0x49` y la escribe con `0x09` en trozos de 14 bytes (output reports de 20 bytes con checksum, y `5A A5` en el último trozo). `0x8A` y `0x0A` son exclusivos del cable. | `DPk7Oogo.js` @2039468, crudo: `new Uint8Array([73,0,0,0,0,0,0])`; @2045066: `[9,C&255,y&255,14,...E]` | alta |

## 8. Colores por tecla (`0x86`/`0x06`), secundario

| # | Afirmación | Fuente | Confianza |
|---|---|---|---|
| 8.1 | Lectura: `[0x86,0x00,0x00,0x01,0x00,0x7A,0x01]` (len 0x017A = 378). Se exige que los datos midan **exactamente** 378 bytes y están en planos: `R[0..125]`, `G[0..125]`, `B[0..125]`. La tecla con `pos` está en el índice `(pos−8)/4`. | `DPk7Oogo.js` @1934048, crudo: `new Uint8Array([134,0,0,1,0,122,1])`; @1934106: `const r=126,…if(i.length!==r*3)throw…;return Array.from({length:r},(a,o)=>({r:i[o],g:i[o+r],b:i[o+r*2],pos:8+o*4}))` | alta |
| 8.2 | Escritura: primero lee 0x86 y después envía `[0x06,0x00,0x00,0x01,0x00,0x7A,0x01, ...378 bytes]` con ceros hasta 519. No lleva `5A A5` ni espera confirmación. | `DPk7Oogo.js` @1934613, crudo: `new Uint8Array([6,0,0,1,0,122,1,...s])` | alta |

## 9. Qué debe y qué no debe hacer Tecla

Debe:
- Enviar 520 bytes `[06][7 de cabecera][datos]` con ceros de relleno y dejar **≥30 ms** entre SETs. El HUB hace el GET inmediatamente después del SET, con un timeout de 3 s.
- Hacer siempre leer, modificar y escribir con `0x04` y conservar **todos** los demás bytes del bloque (reposo, rebote, SO…).
- Buscar el marcador `FF FF`/`FF F0` en vez de usar 58 fijo, y abortar si no aparece, como hace el HUB.
- Agrupar los cambios de los deslizadores: el HUB solo envía el último cambio de cada ventana de 100 ms.
- Validaciones extra, que el HUB no hace pero no lo contradicen: `resp[0]==0x06`, `resp[1]==cmd` y que el marcador y `b[9..10]` tengan sentido antes de escribir.
- Limitar el brillo a 0..20, como el UI por cable, y la velocidad a 0..15 (el nibble). La recomendación prudente es 0..5, el único rango que el HUB usa sin desbordar en los dos caminos.
- Ofrecer solo los modos del F99 Pro de 7.2. Para apagar, usar el modo 0 y, para encender, el 1, igual que el interruptor del HUB.

No debe:
- Usar `0x11` (reset: `[17,0,0,1,0,1,0,e]` @1936690), `0x08` (luz en tiempo real o GIF, @1936291), `0x0B`/`0x0C`/`0x0D` (hora e imágenes de la pantalla). `0x03`/`0x05` (mapa de teclas y macros) solo se usan con la forma exacta del HUB que deja pasar `CableSafetyGate`, únicamente por cable, con copia antes y relectura después (experimental): ver [protocolo-cable-teclas-macros.md](protocolo-cable-teclas-macros.md).
- Hacer un GET sin un SET previo. El HUB lo hace en `readAll(2)` a los 500 ms: es una rareza que no hay que copiar.
- Escribir brillo o velocidad en los modos 0, 19, 275 y 277.
- Usar las disposiciones de `e3t` o `n3t` (modo en `[33]`, brillo×4).

## 10. Comparación con lo que dice la comunidad

| Afirmación de la comunidad | Veredicto | Confianza |
|---|---|---|
| Feature report 0x06 de 520 bytes, cabecera `[06][cmd][sub][0][total][index][len LE]` | Confirmado (buffer de 519 + ID; el ID sale del descriptor) | alta |
| Identidad `06 82 01 00 01 00 06` | Confirmado. `index` usa len 6 y `jpt` len 10. El modelo está en los bytes 8–13 de la trama | alta |
| 0x87 batería | Confirmado: `[0x87,0,0,1,0,2]`, datos `[nivel, (cargando<<4)\|lleno]` (@1932787 y @1954247) | alta |
| 0x84/0x04, bloque de 128 | Confirmado (len 0x80) | alta |
| «El bloque termina en `5A A5`» | **No se puede verificar.** El HUB ni lo comprueba ni lo escribe: lo conserva porque reescribe todo lo leído | baja |
| 0x83/0x03, 0x85/0x05, 0x86/0x06, 0x8A/0x0A, 0x11, `06 08 00 00 01 00 7A 01` | Confirmados. Matiz: el `0x0A` del HUB usa **total=0** y `5A A5` en los datos 506–507 | alta |
| Bytes 9–10: modo | Confirmado: 16 bits big-endian, con el efecto en el byte 10 | alta |
| Byte 24: reposo | Confirmado | alta |
| Byte 27: SO | No aparece en el código disponible | baja |
| `58 + 2·(efecto−1)` | La forma es correcta, pero **58 no es fijo**: se calcula con el marcador `FF FF`/`FF F0` + 2 | alta |
| Brillo 0–9, velocidad 0–4 | **No coincide con el HUB**: por cable el UI envía brillo 0..20 y velocidad 0..20 (con wrap del nibble); por 2,4 GHz, brillo (0..5)×4 y velocidad 0..5. Los rangos de voz 0..4 y 0..9 de `jpt` no son los del UI | alta (fórmulas), media-alta (máximo del deslizador) |
| Colores 0–7 = rojo, verde, azul, amarillo, morado, cian, blanco, multicolor | Parcial: el HUB solo usa 0 (RGB propio en la paleta) y 7 (multicolor). 1–6 no aparecen ni en el driver ni en el UI | media |
| Los números de efecto del firmware difieren del UI | Confirmado con la lista del F99 Pro: Static = 1, `dynamicN` = N+1, Custom = 277, apagado = 0 | alta |

## 11. Ejemplo trabajado (cable, F99 Pro)

### 11.1 Leer el bloque (1 SET y 1 GET)

```
SET_FEATURE, 520 bytes:
06 84 00 00 01 00 80 00  00 00 00 00 00 00 00 00   (bytes 0–15)
00 … 00                                            (bytes 16–519, todo ceros)
GET_FEATURE (ID 06) → resp; bloque = resp[8 ..< 8+128]
```

### 11.2 «Estático, brillo máximo, rojo» = `setKeyboardLight({mode:1, bright:B, speed:S, type:1, color:{r:255,g:0,b:0}})`

Esto es lo que hace el HUB al elegir Static con el deslizador de brillo al máximo (21) y el color `rgb(255, 0, 0)`.

- `B = 0x14` (20). Sale de `lightly − 1` con `maxLightly = 21` (7.4). Por cable **no** se multiplica ×4.
- `S` = deslizador de velocidad − 1. En Estático ese deslizador está desactivado y el valor que queda es el leído: si el teclado ya estaba en Estático, `getKeyboardLight` da 0 y el HUB envía 0. Por eso el byte queda en `0x00`. Si venía de otro efecto, el HUB arrastra la velocidad de ese efecto en el nibble alto.
- `c` = índice del marcador `FF FF`/`FF F0` + 2 (en el F75 sería 58). Para el F99 Pro hay que buscarlo en el bloque leído.

1. SET `06 84 …` (11.1) → GET inmediato → `bloque[0..127]`.
2. Al menos 30 ms después del SET anterior: SET `06 8A 00 00 01 00 E3 01` + 512×`00` → GET inmediato → `paleta[0..482]` = `resp[8 ..< 8+483]`.
3. Modificar el bloque: `bloque[9]=0x00`, `bloque[10]=0x01`, `bloque[c]=0x14`, `bloque[c+1]=0x00` (`(S<<4)|0`, con S=0).
4. Esperar 100 ms. SET `0x04`, 520 bytes:
```
06 04 00 00 01 00 80 00  b0 b1 b2 b3 b4 b5 b6 b7   (bytes 0–15)
bytes 8..135  = bloque[0..127]   (bloque[9]=00 en el byte 17, bloque[10]=01 en el 18,
                                  bloque[c] en el byte 8+c y bloque[c+1] en 9+c; en el F75: 66 y 67)
bytes 136..519 = 00
```
5. Modificar la paleta: `paleta[21]=0xFF, paleta[22]=0x00, paleta[23]=0x00` (grupo del modo 1 = 1×21). En la trama son los bytes 29, 30 y 31.
6. Esperar ≈100 ms (≥30 ms en cualquier caso). SET `0x0A`, 520 bytes:
```
06 0A 00 00 00 00 00 02  p0 p1 p2 p3 p4 p5 p6 p7   (bytes 0–15)
bytes 8..490   = paleta[0..482]   (bytes 29..31 = FF 00 00)
bytes 491..513 = 00
byte 514 = 5A, byte 515 = A5
bytes 516..519 = 00
```
7. No hay GET de confirmación ni comando de guardar.

Opción de menor riesgo, que no es lo que hace el HUB: omitir los pasos 2, 5 y 6. El nibble 0 mostrará el RGB que ya tenga el slot 0 del modo 1. Según la comunidad, de fábrica es rojo; si el usuario cambió el color con el HUB, será ese color.

## 12. Preguntas abiertas

1. `D7lq4Ywq.js` ya está leído (§7). Siguen faltando el componente del deslizador (para confirmar que su máximo es `maxLightly`/`maxSpeed`), el chunk que inyecta `ServiceDevice` (para confirmar que es `jpt`) y `CFqtti8j.js` (Info_Class, para el byte 27 del SO).
2. Sentido de la velocidad (¿0 es lento o rápido?) y si el firmware acepta velocidades de más de 5. El HUB por cable puede enviar hasta 20, que con el `&15` se desborda. Hay que verificarlo con una captura del HUB real.
3. Posición del marcador `FF FF`/`FF F0` en el bloque del F99 Pro y si tiene `5A A5` en 126–127.
4. Longitud de la respuesta GET en macOS: ¿8+len o 520? (3.8). No cambia los offsets, pero sí cuántos bytes reenvía el HUB en el `0x04`.
5. Significado de los nibbles de color 1..6 (¿slots de la paleta?) y para qué sirve el modo 19, que ni el F99 Pro ni este UI usan. El 0 (apagado) y el 277 (Custom) ya están resueltos.
6. ¿El firmware guarda en flash cada `0x04` sin más? No se ve ningún comando de guardar.
7. El `0x0A` lleva `total=0` y `5A A5` en los datos 506–507 (variante `jpt`), mientras que `e3t` usa otra cosa. Habría que confirmarlo con una captura antes de que Tecla escriba la paleta.
8. El report ID 6 del F99 Pro solo se deduce del descriptor y de la comunidad; el código no lo fija.
