# Dispositivos AULA reconocidos por AULA HUB (tabla del HUB)

Lectura estática de `index-DMkxgLyk.js` y `DPk7Oogo.js`. No se ha ejecutado JS ni se ha abierto ningún dispositivo HID. Los offsets son bytes del fichero original, salvo que diga "desof." (posición en la copia desofuscada).
Datos completos: `docs/aula-dispositivos.json`, con 177 objetos, uno por entrada.

## 1. Origen

- La lista maestra es `Ie=[...a7,...n7,...s7,...l7,...kw,...c7,...Fw,...Nw,...d7,...zw,...y7,...DE,...QE,...OE,...Jw,..._w,...tE,...sE,...Ww,...oE,...AE,...dE,...RE,...YE]`. Está en `index` justo antes de `pa()` (desof. ~670978). Son 24 tablas y 177 entradas, con 126 pares VID:PID distintos.
- **Emparejamiento** (`DeviceManager.addDevice`): busca `vId`, `pId` y que el productName HID esté en `pName` (coincidencia exacta). Si algún candidato tiene `uuid`, el HUB lee el uuid del dispositivo y desempata con él (sección 3).
- **Nombre visible**: `customName || pName`. Después, un `customDevice` puede renombrar la entrada. En el JSON, `name` ya aplica los renombrados fijos, `nameSource` dice de dónde viene el nombre, y `pName` conserva los productName originales.
- Las 8 entradas `lightingSync` sin `layoutClass` quedan fuera de `addDevice` por `pa()`. Solo sirven para sincronizar la iluminación.
- Las entradas de auriculares que `BjnuF8TX.js` (/checkDevice) construye en tiempo de ejecución no están en el JSON.

## 2. Recuento por familia

| Familia (`vendor`) | Tabla | Entradas (inal.) | VID:PID distintos | VIDs | usagePage | deviceType | Info_Class |
|---|---|---|---|---|---|---|---|
| HFD mecánico | Fw | 27 (5) | 25 | 38A6×22, 0C45×5 | FF68, FF60, FF80 (+alias FF67) | 1 | CDPwFzpd |
| HX (ratones) | Ww | 25 (6) | 25 | 38A6×23, 384C×2 | FFA8 | 2 | CbMpz2XK |
| SparkLinkV2 | n7 | 23 (0) | 23 | 38A6×22, 1A86×1 | FFB0 | 1 | 4NEvw_nL |
| Vision (ratones) | oE | 20 (8) | 5 | 320F×20 | FF1C | 2 | DWRvFgKL |
| Bytech HE | l7 | 15 (1) | 2 | 372E×15 | FF60 | 1 | B9sZWttt |
| HFD | c7 | 15 (6) | 11 | 0C45×10, 38A6×5 | FF68, FF60, FF80 | 1 | DjDS42rQ |
| Bytech mecánico | kw | 12 (6) | 4 | 258A×7, 3554×5 | FF00, FF02 | 1 | CFqtti8j |
| Accesorios lightingSync | DE QE OE Jw _w tE sE | 8 (1) | 8 | 38A6×6, 248A, 3654 | varios | 2 y 4 | — |
| SparkLinkV1 | a7 | 6 (0) | 4 | 1CA2×4, 1CA5×2 | FFA0 | 1 | DydwsMyA |
| JM (ratones) | AE | 6 (3) | 6 | 3554×6 | FF02 | 2 | BbsQcMq6 |
| Sonix (sin vendor) | Nw | 4 (1) | 2 | 0C45×3, 05AC×1 | FF13, FF60 | 1 | CNo4Vy4f |
| YB | zw | 4 (2) | 4 | 1EA7, 6D67, 6D66×2 | FF60 | 1 | DwVhhb-V |
| JZ (audio) | y7 | 3 (0) | 3 | 5AC1, 3302×2 | 000C | 3 | bJx_FcUI |
| PhotonLink | s7 | 2 (0) | 2 | 38A6×2 | FF00 | 1 | CN1lR2R6 |
| RLW | d7 | 2 (0) | 1 | 2E3C×2 | FF1B | 1 | DA9JzPY2 |
| YXT | dE | 2 (1) | 2 | B6A4×2 | FF01 | 2 | ulpzGVCz |
| XXWD | RE | 2 (1) | 2 | A8A4, A8A5 | FF01 | 2 | dVjL9rl5 |
| ControlHub | YE | 1 (0) | 1 | 1A2C:9902 | FF02 | 5 | BEZrQqLV |

Por tipo de dispositivo: 110 teclados (1), 59 ratones (2), 3 audio (3), 4 accesorios (4) y 1 hub (5).

**Límite importante.** Cada familia carga su driver desde su `Info_Class`, un chunk perezoso. De esos chunks solo hemos leído `CFqtti8j` de forma indirecta: el driver `jpt`/`i3t` está en `DPk7Oogo.js`. Por eso, para las familias sin SDK en el chunk compartido, los comandos son **desconocidos**. Las asociaciones parciales están abajo.

## 3. Cómo se identifica el modelo exacto

| Familia | Método | Bytes | Confianza |
|---|---|---|---|
| Bytech mecánico, cable (258A:010C, `jpt`) | Feature report a cada informe de la colección, de 520 B con ID (o la longitud del descriptor) | Envío `82 01 00 01 00 06 00`. Uuid = `Number("0x"+hex(datos[8..]))`, 6 B big-endian con el ID quitado (index @566558, parseUuid @568347) | alta |
| Bytech mecánico, 2.4G (3554:FA09) | `sendAndListenUuid`: output report y escucha del input report, timeout 1500 ms | Envío `05 01 00 00` + 14×`00` + checksum `suma&0xFF`. Uuid = bytes 4..9 del input report (index, desof. ~629515) | alta |
| Bytech HE (l7, SDK `r3e` "BY_KEYBOARD") | `getUuid`: output report de 63 B `[cmd,sub,0,total,idx,len,datos..]` con byte 62 = `255-((reportId+suma)%256)` | Envío `82 01` con 6×00. Uuid = 6 B big-endian. Los primeros 2 B dan el tipo de teclado (`zpe`) (DPk7Oogo @791289, XKe @698833). La entrada inalámbrica (8K) usa `customDevice Iw`: `0x12000000000A` = HERO 68 Air, `…10` = HERO 68 XS, `…15` = AULA HERO 75 HE, `…04` = HERO68 MINI Air, `…40` = AULA HERO75 AIR | media-alta |
| HFD, HFD mecánico, Sonix | Solo por productName. Los dongles se renombran por productName con `customDevice u1`/`T1`, por ejemplo "MINI60HE MAX Dongle" pasa a "MINI60HE MAX" | Sin comando de identificación en lo leído | alta (emparejamiento) |
| HX (ratones) | `customDevice Qn` abre el SDK HX y lee `getMouseExtraInfo().mousePid` (por ejemplo 0x28F7 = AULA-L9 Mouse) | Comandos dentro del SDK HX, no leído | media |
| JM (ratones) | `customDevice Aa`: output report `01 00 00 00 08 D3 31 5E 70` + ceros + `72` (16 B). Identifica por bytes del input report de respuesta | index @~587542 desof. | media |
| XXWD | `customDevice Oo`: consulta un código y lo busca en la tabla `bE` | no detallado | baja |
| SparkLink V1/V2, PhotonLink, RLW, YB, JZ, Vision, YXT, ControlHub | Solo por VID/PID y productName | — | alta (emparejamiento) |

## 4. Batería y carga

| Familia | Petición | Respuesta | Confianza |
|---|---|---|---|
| Bytech mecánico, cable (`jpt`) | `87 00 00 01 00 02` (feature report) | datos `[nivel, flags]`, con `cargando = flags>>4`, `lleno = flags&0x0F` (DPk7Oogo @1932787, @1954247) | alta |
| Bytech mecánico, 2.4G (`i3t`) | `4A 01 00 00 00 00 00` en un output report de 19 B (@2001422) | `r = paquete[4..]`: nivel `r[0]`, `cargando = (r[1]>>4)==1`, `lleno = (r[1]&0x0F)==1`. **Además, sin pedirlo**: un keep-alive `0A 01 00 04 02 …` (≥19 B) que lleva `restante = a[5]`, `lleno = a[6]&0x01`, `cargando = a[6]&0x10` (@2008210) | alta |
| Bytech HE (`r3e`) | `87` (output report de 63 B, @792176) | `[nivel, flags]`, con `cargando = !!(flags>>4 & 0x0F)` y `lleno = (flags&0x0F)!=0` (`Hpe`, @697781). **Evento espontáneo**: input con `byte0 = 0xFE`, `byte1 = 0x05`, nivel en `byte2` y flags en `byte3` (BatteryChange, desof. ~708620) | media-alta |
| HFD mecánico (probable) | SDK `0xAA` (@2102972): output report ID 0, `[AA, cmd, len, addrLo, addrHi, …, último, …, datos@8]`, respuesta con cabecera `55`. Su usagePage por defecto es `0xFF67` (@2104067), que coincide con el `filterAlias` de 26 de las 27 entradas `Fw`. `GET_DEVICE_INFO` = cmd `0x10`, 56 B | `batteryLevel = t[17]`, `chargeStatus = t[18]`, además de vid, pid, manufacturer, product y workMode (@2106395) | media-baja (la asociación con Fw es por usagePage) |
| SDK sin familia asignada | `getBasicInfo` con un report de 64 B | `{mode:e[2], charge:e[3], battery:e[4]}` (@1591094) | baja |
| Ratones (familia sin asignar) | — | `batería = b&0x7F`, `cargando = b>>7` (@971090, @1018101); estructura `mouseBatterylevel/Filled/Charging` (@1083202) | baja |
| SparkLink, PhotonLink (SDK 1.8.1, @1821144), RLW, YB, JZ, Vision, HX, JM, YXT, XXWD | no encontrado (el driver está en el Info_Class no descargado; en el SDK PhotonLink no aparece "battery") | — | — |

En el JSON, `hasBattery` es `true` en 47 entradas: las 41 inalámbricas y los 6 Bytech mecánicos con cable que tienen gemela 2.4G (mismo uuid) o son el F68. En el resto es `null`, porque no se puede derivar.

## 5. ¿Tiempo hasta carga completa o corriente de carga?

**No.** Ninguna familia leída lo expone. Los únicos campos que aparecen son:
- nivel (0–100);
- flags `cargando` y `lleno`;
- `chargeStatus` (un byte sin decodificar más);
- `charge` (SDK sin asignar).

No hay en el código leído ningún campo de minutos restantes, mA, voltaje ni tiempo hasta lleno. `remaining` en el keep-alive 2.4G es el nivel, no un tiempo.

## 6. VID:PID compartidos

**Solo se distinguen por uuid.** Todas estas entradas están en `kw`, tienen productName idéntico y llevan `uuid`:

| Modelo | Cable 258A:010C (`Gaming Keyboard`, FF00/01) | 2.4G 3554:FA09 (`2.4G Wireless Receiver`) |
|---|---|---|
| F75 | 0x0300000000CD | 0x0300000000CD (FF02/02) |
| F87 | 0x03000000008F | 0x03000000008F (**FF00/01**, la única 2.4G con ese usagePage) |
| F87Pro | 0x0300000003E3 | 0x0300000003E3 (FF02/02) |
| F99 | 0x0300000000A4 | 0x0300000000A4 (FF02/02) |
| F99 Pro | 0x030000000158 | 0x030000000158 (FF02/02) |

El F68 (`kw`) usa PIDs propios, 258A:019D por cable y 258A:0150 en 2.4G, y no lleva uuid.

**Se distinguen solo por productName** (sin uuid). Mismo VID:PID con varios modelos:

| VID:PID | Familia | Entradas |
|---|---|---|
| 372E:103E | Bytech HE | 14 |
| 320F:22BA | Vision | 7 |
| 0C45:FEFE | HFD | 5 |
| 0C45:FEFC | HFD | 5 |
| 320F:22B6, 320F:22B7, 320F:22B8 | Vision | 4 cada uno |
| 0C45:800A (AULA F75Max, F108Pro, L99) | Sonix | 3 |
| 1CA2:1901, 1CA2:1902 | SparkLinkV1 | 2 cada uno |
| 2E3C:C365 | RLW | 2 |

Para estas, Tecla necesita el productName HID, no solo VID:PID.

## 7. Campos del JSON

| Campo | Contenido |
|---|---|
| `name` | Nombre que muestra el HUB |
| `pName[]` | productName originales |
| `uuid` | Hex de 12 dígitos, o null |
| `vid`, `pid`, `usagePage`, `usage` | Hex |
| `wireless` | 0 o 1 |
| `deviceType` | Tipo de dispositivo |
| `vendor` y `family` | Familia del dispositivo |
| `table` | Array de origen |
| `layoutClass` | Nombre del objeto de clases |
| `infoChunk` | Chunk del driver |
| `protocol` | Clase del driver y formato del informe en una línea |
| `hasBattery` | true, o null si no se puede derivar |
| `customDevice` | Renombrados o identificación dinámica |
| `extra` | `filterAlias`, `supportAcc`, `lightingSync`, etc. |

## 8. Preguntas abiertas

1. Faltan los chunks `Info_Class` de las demás familias (DjDS42rQ, CDPwFzpd, B9sZWttt, 4NEvw_nL, …). Sin ellos no se pueden confirmar los comandos de identificación y batería de HFD, SparkLink, Vision, HX ni el resto.
2. Falta confirmar que `Fw` usa el SDK `0xAA/0x55`. Solo coincide el usagePage `0xFF67`.
3. Falta saber qué familia usa `getBasicInfo` (`mode/charge/battery`) y qué familia de ratones usa `b&0x7F` / `b>>7`.
4. ¿Por qué la entrada 2.4G del F87 declara FF00/01 y las demás FF02/02? Puede ser una errata de la tabla o un receptor distinto.
