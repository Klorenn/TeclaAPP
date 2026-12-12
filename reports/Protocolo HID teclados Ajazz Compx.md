# Tu receptor Compx habla un protocolo ya descifrado

Sí hay documentación pública de sobra para construir la app, aunque Compx no publique ningún manual. El receptor **3554:FA09 es el dongle 2.4G que comparten los AULA F75, F87, F87 Pro, F99, F99 Pro y H108**, y su protocolo aparece completo en dos fuentes independientes que coinciden entre sí. La primera es el **driver web oficial AULA HUB** (hub.aulacn.com): su código lista exactamente tu VID, tu PID y tu página 0xFF02, e incluye las funciones que construyen cada paquete. La segunda es una docena de proyectos libres, con aula-f75-hub a la cabeza; este proyecto extrajo el protocolo del programa oficial de Windows (`OemDrv.exe`, clase `CDev3632`) y lo comprobó en un F75 real. El USB no dice qué modelo tienes: lo dice un comando de solo lectura, el `0x05`, que devuelve un código de 6 bytes. Si tu teclado contesta `03 00 00 00 01 58`, es un **AULA F99 Pro**, el candidato más probable para lo que llamaste «AULA 95 PRO», porque ese nombre no aparece en ningún catálogo. Leer la batería (`0x4A`) y la configuración, o encender luces en vivo (`0x88`), tiene poco riesgo a través del receptor. En cambio, **escribir ajustes permanentes por radio ya dejó al menos un F75 sin poder teclear hasta que se reinstaló su firmware**. Por eso las macros y el mapa de teclas deben guardarse por cable, y comandos como `0x06` (borrado de fábrica) tienen que estar bloqueados en la app. Para macOS se recomienda una app en la barra de menús, escrita en Swift con **CoreHID** (IOKit como alternativa), con el permiso de **Monitorización de entrada** y apertura **no exclusiva** del dispositivo. Bluetooth sirve para escribir con el teclado, pero no para configurarlo desde el Mac. No hay ningún teclado Ajazz documentado con este receptor. Antes de programar nada conviene mirar en Chrome cómo habla AULA HUB con tu teclado: así se confirman el modelo y los bytes sin que tú envíes nada. **Hasta ahora no se ha enviado ningún comando a tu teclado.** Todo lo que sigue sale de fuentes públicas y hay que confirmarlo con tu unidad.

## Tu receptor es el dongle común de los AULA F75, F87 y F99

**En pocas palabras:** el receptor USB que tienes no es exclusivo de tu teclado. AULA mete el mismo en la caja de al menos seis modelos, y otras marcas chinas también lo usan. Por eso, mirando solo el USB no se puede saber qué teclado hay detrás. Todo apunta a un AULA F99 Pro, y no hay indicios sólidos de que sea un Ajazz.

Compx es el fabricante de la radio y del dongle, no del teclado. El VID 0x3554 no tiene propietario registrado en la lista pública usb.ids. La base de datos linux-hardware.org sí recoge exactamente **`3554:fa09 "Compx – 2.4G Wireless Receiver"`**, junto con receptores de ratón de VGN, Lamzu y Ajazz con el mismo VID ([linux-hardware.org](https://linux-hardware.org/?view=search&vendorid=3554)). El microcontrolador del teclado es otro: conectado por cable, el teclado se presenta como **258A:010C** (VID de SinoWealth), y los comandos de cable no documentados devuelven trozos de código de firmware 8051 ([keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)). Los ratones Compx usan un protocolo distinto, el informe 0x08 de 17 bytes ([open-atk](https://github.com/LilRaime/open-atk/blob/main/docs/protocol.md)). Tu receptor no declara ese informe, así que no aplica.

Lo que identifica tu receptor es su descriptor HID. La interfaz 1 que observaste tiene 0x13 de 19 bytes de entrada y salida en 0xFF02, consumo 0x05, sistema 0x03, NKRO 0x04, ratón 0x07 y la característica 0x06 de 7 bytes en 0xFF04. Es **idéntica, byte a byte, a la documentada para el receptor del F99 Pro** ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)) y al descriptor del dongle del F75 ([JavaProgswing](https://github.com/JavaProgswing/aula-f75/blob/HEAD/TECHNICAL.md)). Hay además confirmación oficial por dos vías. Los ficheros `KB.ini` de los instaladores oficiales de AULA declaran `VID_Wireless=0x3554` y `PID_Wireless=0xfa09` para F75, F87, F87 Pro, F99, F99 Pro y H108 ([AulaSofwareLinux](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md)). Y la tabla «BytechMechanical» de AULA HUB asocia el receptor 0x3554:0xFA09, llamado «2.4G Wireless Receiver», a F75, F87, F87Pro, F99 y F99 Pro ([AULA HUB](https://hub.aulacn.com/assets/index-DMkxgLyk.js)).

| Modelo | Por cable | Receptor 2.4G | Bluetooth | Fuente |
|---|---|---|---|---|
| F75 / F75 Pro | 258A:010C | 3554:FA09 | 3554:FA07 (F75) | [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md) |
| F87 / F87 Pro | 258A:010C | 3554:FA09 | sin documentar | [device.ini F87 Pro](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f87-pro-f87pro/device.ini) |
| F99 / F99 Pro | 258A:010C | 3554:FA09 | sin documentar | [device.ini F99 Pro](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f99-pro-f99pro/device.ini) |
| H108 | 258A:010C | 3554:FA09 | sin documentar | [device.ini H108](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/h108-1/device.ini) |
| F108 | 258A:010C | 3554:FA09 (sin verificar) | sin documentar | [AulaBridge](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md) |

El mismo receptor aparece en teclados de otras marcas: MCHOSE, LEOBOG A75, Lingbao K98, 前行者 GS98, KZZI K75 y Portronics Hydra 10. Un proyecto lo resume diciendo que, a nivel HID, **es imposible distinguir la marca; solo el código de modelo lo consigue** ([vigil-watt](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md); [BatteryTray](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs); [plugin Portronics](https://github.com/FahmiMj/portronics-hydra-10-SignalRGB-Plugin/blob/main/zz_Portronics_Hydra10_Dongle.js)).

Varios AULA conocidos **no** usan FA09. Los F75 Max, F99 Max, F108 Pro, F98 Pro y S75 Pro usan chips Sonix (0C45:800A, 05AC:024F), y las series HE usan otros VID ([AulaBridge](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md)). Hay que descartar también la tabla de AulaTray, que asigna PID propios a cada modelo (F87 en FA0A/FA10, F99 en FA11, F68 en FA08): la contradicen los `KB.ini` oficiales y AULA HUB, que coloca el F68 en otro receptor, 258A:0150 ([AulaTray models.json](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/models.json); [AULA HUB](https://hub.aulacn.com/assets/index-DMkxgLyk.js)).

**Sobre el nombre «95 Pro».** Ningún modelo AULA se llama así, ni en las listas de drivers de AULA ni en ninguna tabla de código abierto ([aulastar web-drive](https://www.aulastar.com/web-drive/)). El que mejor encaja es el **F99 Pro**. La mayoría de tiendas lo anuncian como 96 % ([Epomaker x AULA F99 Pro](https://epomaker.com/products/epomaker-x-aula-f99-pro)), aunque se cita un anuncio de Newegg que lo llama 95 % (no comprobado). Hay otros dos «95» que no encajan: el S100 Pro aparece como 95 % en PB Tech ([PB Tech](https://www.pbtech.com/product/KEYAUL1010/Aula-S100-Pro-Tri-mode-Wireless-Mechanical-Gaming)), pero no hay ningún dato público de su USB ni de su protocolo; y el F98 Pro se describe con «95 teclas», pero es Sonix.

**Sobre Ajazz.** El driver web oficial de Ajazz (ajazz.driveall.cn) contiene 482 pares VID/PID y **ninguno usa 0x3554**. Ni siquiera aparece en su código la página 0xFF02 ([bundle de Ajazz](https://ajazz.driveall.cn/assets/layout-classic-7emdNSzZ.js)). Ajazz sí usa 0x3554 en sus ratones AJ199. También distribuye el mismo programa de Windows `OemDrv.exe` para un modelo, el K610T ([Advanced Uninstaller](https://advanceduninstaller.com/K610T-Keyboard-ffc04b7262d9e82382a7180cd7229303-application.htm)), de modo que un «hermano» Ajazz con este receptor es posible. Pero la única mención, un AK820 MAX en FA09, viene de una sola fuente comunitaria ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/docs/protocol/other-families.md)). Si tu teclado lleva el logo de AULA, trátalo como AULA.

## Seis bytes en la respuesta a 0x05 revelan el modelo

**En pocas palabras:** la app hará lo mismo que el software oficial. Primero busca el receptor; después le pregunta «¿quién eres?» con un mensaje que no cambia nada; por último consulta una tabla. Si la respuesta no está en la tabla, la app debe quedarse en modo de solo lectura. Las fuentes discrepan en un único código, el del F87 Pro, y la solución es aceptar los dos.

AULA HUB hace la detección en dos pasos: primero filtra por VID, PID y nombre de producto («2.4G Wireless Receiver»); después envía por el informe de salida 0x13 el mensaje `05 01 00 00 …`, espera hasta **1,5 segundos** la respuesta y toma de ella un identificador de 6 bytes ([AULA HUB index](https://hub.aulacn.com/assets/index-DMkxgLyk.js)). A continuación, otra parte del código convierte ese identificador en un modelo y su disposición de teclas, y pide la batería ([CFqtti8j.js](https://hub.aulacn.com/assets/CFqtti8j.js)). El programa de Windows funciona igual: cada `KB.ini` lleva una línea `Psd=3,0,0,0,0,cd` con el código que debe coincidir ([device.ini F75](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f75-fr/device.ini)).

En bytes, con el 0x13 en la posición 0, la pregunta y una respuesta real capturada de un F99 son estas ([OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166); [vigil-watt](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)):

```
Pregunta: 13 05 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 19
Respuesta (F99): 13 05 01 00 0A 03 00 00 00 00 A4 01 … CB
                             └── bytes 5–10: código de modelo ──┘
```

En la respuesta, el byte 4 (`0A`) indica la longitud de los datos y los bytes 5 a 10 son el código. AULA HUB interpreta los bytes 11 y 12 como versión del firmware y el 13 como tamaño de pantalla. Otras fuentes llaman «estado» al `01` del byte 11 ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)). Para un F99 Pro, el código publicado es `03 00 00 00 01 58` ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)).

| Código (bytes 5–10) | Modelo | Fuentes | Nota |
|---|---|---|---|
| `03 00 00 00 00 CD` | F75 (y F75 Pro, según una fuente) | [AulaSofwareLinux](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md), [AULA HUB](https://hub.aulacn.com/assets/index-DMkxgLyk.js), [hb-109](https://github.com/hb-109/aula-studio/blob/HEAD/README.md) | |
| `03 00 00 00 00 8F` | F87 | AulaSofwareLinux, AULA HUB | |
| `03 00 00 00 01 0B` | F87 Pro (variante A) | AulaSofwareLinux, [OpenRGB](https://github.com/CalcProgrammer1/OpenRGB/blob/HEAD/Controllers/SinowealthController/SinowealthKeyboard10cController/SinowealthKeyboard10cDevices.cpp) | **conflicto** |
| `03 00 00 00 03 E3` | F87 Pro (variante B) | AULA HUB, [X-Battery](https://github.com/youmikk/X-Battery/blob/main/src/backends/keyboard20.rs) | **conflicto** |
| `03 00 00 00 00 A4` | F99 | AulaSofwareLinux, AULA HUB, [OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166), [pradyumnac](https://github.com/pradyumnac/aula-f99-controller/blob/main/docs/reference/f99/protocol.md) | |
| `03 00 00 00 01 58` | **F99 Pro** | AulaSofwareLinux, AULA HUB, [dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md), vigil-watt | candidato principal |
| `03 00 00 00 03 7C` | H108 | AulaSofwareLinux | no está en AULA HUB |
| `03 00 00 00 00 A9` / `…00 9A` | F87 Pro Wired / F99 Wired | AulaSofwareLinux | sin receptor, no saldrán por FA09 |
| `03 00 00 00 00 65` | LEOBOG A75 | [Renly1994](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs) | otra marca |
| `03 00 00 00 01 15` / `0A 00 00 00 00 01` | MCHOSE G75 Pro / Z75 | [BatteryTray](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs), Renly1994 | otra marca |
| `02 00 00 00 00 37` | KZZI K75 | X-Battery | otra marca |

**Cómo resolver el conflicto del F87 Pro.** Cada código tiene respaldo independiente. `01 0B` viene de la tabla derivada de los `KB.ini` del instalador oficial, y lo confirma por separado OpenRGB, que identifica el F87 Pro por cable con el último byte 0x0B. `03 E3` aparece en el AULA HUB actual, la fuente oficial más reciente, y en X-Battery. Que dos fuentes oficiales den códigos distintos apunta a **dos revisiones de hardware o firmware vendidas con el mismo nombre**, aunque ninguna fuente lo confirma. La decisión práctica es asociar ambos códigos a «F87 Pro» y guardar cuál ha contestado. Hay una lección más general: OpenRGB compara solo el último byte, pero tu app debe **comparar los seis**, porque en este espacio compartido entre marcas un solo byte puede coincidir por casualidad. Para el F99 Pro no hay conflicto: todas las fuentes dan `01 58`.

La app dispone de dos comprobaciones secundarias. El bloque de paletas (lectura `0x49`) termina con el código de modelo: en el F75 sus últimos bytes son `03 00 00 00 00 cd 01` ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). Y el informe de característica de 0xFF04 de un F99 Pro terminaba en `58`, igual que su código, aunque esto es solo un indicio ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)). Conviene recordar también que, si el teclado está dormido o apagado, no hay respuesta, porque **el receptor sigue conectado aunque el teclado tenga la radio apagada** ([pradyumnac](https://github.com/pradyumnac/aula-f99-controller/blob/main/docs/reference/f99/protocol.md)). En ese caso la app debe mostrar «teclado dormido», no «no encontrado».

## Cada mensaje es un paquete de 20 bytes con una suma de control

**En pocas palabras:** todos los mensajes tienen la misma forma: 20 bytes, el primero siempre 0x13, el segundo indica qué se pide y el último es una suma de comprobación. Cuando el teclado tiene que devolver algo grande, responde en varios trozos. Cuando la app escribe, trocea los datos y el teclado devuelve cada trozo como acuse de recibo. Hay que ir despacio y no enviar nada mientras se pulsa una tecla.

La estructura sale de la clase `CDev3632` del programa oficial ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). Coincide con la descompilación del software de Royal Kludge, que usa la misma clase ([rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)), y con el código de AULA HUB, que calcula la suma como `(reportId + Σ bytes) & 0xFF` ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)). Un tercer proyecto comprobó la suma en **732 de 732 paquetes** capturados del driver oficial ([keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)).

```
byte 0       0x13  (ID del informe)
byte 1       comando (lectura = número de escritura | 0x40)
byte 2       número total de paquetes (en las respuestas, el bit 7 indica error)
byte 3       índice del paquete (0, 1, 2…)
byte 4       (subcomando << 4) | longitud útil (máx. 14)
bytes 5–18   datos (14 bytes)
byte 19      suma de los bytes 0–18, & 0xFF
```

Una advertencia sobre la numeración. WebHID, AULA HUB y OpenKey **no cuentan el 0x13**, porque el navegador envía el ID del informe por separado. En su código, todas las posiciones son una menos que en la tabla de arriba ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)). En este informe las posiciones cuentan siempre el 0x13 como byte 0.

**Lecturas.** Se envía un solo paquete y el teclado responde con una ráfaga de «total» paquetes, que hay que ordenar por el índice. Si se pierde uno, se repite la petición completa, porque el teclado ignora el índice de las peticiones de lectura ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)).

**Escrituras.** Los datos se trocean en bloques de 14 bytes y el teclado devuelve cada paquete tal cual como acuse de recibo. Hay excepciones que **no reciben respuesta**: los comandos con el bit 7 activo (como `0x88`) y el `0x06`.

**La suma en las peticiones.** El teclado no comprueba la suma de las peticiones de lectura ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md); [OpenKey](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md)). Lo confirma el propio AULA HUB, que coloca la suma de la pregunta de identidad en sitios distintos según la parte del código. Las escrituras, en cambio, deben seguir exactamente el formato oficial, con la suma en el byte 19.

**El byte de recuento.** Tampoco es estricto en las peticiones: AulaTray envía 0 y funciona, el resto envía 1 ([AulaTray](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs)).

| Parámetro de tiempo | Valor | Fuente |
|---|---|---|
| Pausa entre paquetes de una escritura | ~15 ms (app oficial de Windows) | [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md) |
| Pausa entre comandos en cola | 50 ms | [AULA HUB](https://hub.aulacn.com/assets/DPk7Oogo.js) |
| Tiempos de espera | 5 s por respuesta; 20 s para respuestas de varios paquetes; 5 reintentos | [AULA HUB](https://hub.aulacn.com/assets/DPk7Oogo.js) |
| Espera tras una escritura antes de leer | 250 ms (2.4G) a 500 ms | [OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts), aula-f75-hub |
| Hueco entre tramas de luz en vivo | ≥ 5 ms (con 0–1 ms no se ve nada) | aula-f75-hub, [lumen75](https://github.com/whiskey00/lumen75/blob/main/src-tauri/src/protocol.rs) |
| Condición previa a cualquier envío | todas las teclas sueltas y 0,4 s sin actividad | aula-f75-hub |

La última fila es importante para el día a día. **Mientras responde a tráfico de configuración, el teclado puede perder el aviso de «tecla soltada»** de una tecla que estés pulsando en ese momento. El resultado sería una tecla que se queda pulsada sola ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). Por eso los monitores de batería se saltan la consulta si hay alguna tecla pulsada ([Renly1994](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs)). Además, una consulta puede despertar a un teclado que dormitaba ([BatteryTray](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs)).

## Una docena de comandos cubren batería, luces, macros y teclas

**En pocas palabras:** hay un comando para cada cosa que quieres hacer. `0x05` dice qué teclado es; `0x4A` da la batería; `0x88` pinta luces en vivo; `0x44`/`0x04` leen y guardan los ajustes de iluminación, `0x42`/`0x02` los colores por tecla y `0x49`/`0x09` las paletas; y `0x43`/`0x03` y `0x41`/`0x01` hacen lo mismo con las macros y el mapa de teclas. Las lecturas usan el número de la escritura más 0x40. El software oficial ofrece para el F99 Pro iluminación, teclas, rendimiento y versión, así que todo eso está al alcance de tu app.

La tabla siguiente combina la fuente comunitaria más sólida con el código oficial. Cuando ambas describen un comando, coinciden en tamaño y significado ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); [AULA HUB SDK](https://hub.aulacn.com/assets/DPk7Oogo.js)). Para el F99 Pro, AULA HUB habilita las secciones de luz, teclas, rendimiento y versión; la sección de teclas avanzadas solo aparece para el F87 y el F87 Pro ([CFqtti8j.js](https://hub.aulacn.com/assets/CFqtti8j.js)).

| Escritura | Lectura | Tamaño | Contenido |
|---|---|---|---|
| — | `0x05` | 6 B + versión | identidad / código de modelo |
| — | `0x4A` | 2 B | batería (%) y estado de carga |
| `0x04` | `0x44` | 128 B (10 paquetes) | bloque de ajustes e iluminación |
| `0x02` | `0x42` | 378 B (27 paquetes) | color por tecla: R[126], G[126], B[126] |
| `0x09` | `0x49` | 490 B (35 paquetes) | paletas de los efectos |
| `0x03` | `0x43` | 512 B | almacén de macros |
| `0x01` | `0x41` | 504 B por capa (36 paquetes) | mapa de teclas |
| — | `0x52` | 512 B | teclas avanzadas SOCD/MT/TGL (solo F87/F87 Pro en AULA HUB) |
| `0x88` | — | ≤ 200 B | luz en vivo; no se guarda ni recibe respuesta |
| (aviso) `0x0A` | — | — | mensaje espontáneo del teclado: conectado / batería |
| `0x06` | — | — | borrado de fábrica |

### Batería: 0x4A y los avisos espontáneos 0x0A

La petición es `13 4A 01 00 00 … 00 5E`. La respuesta tiene la forma `13 4A 01 00 02 <porcentaje> <estado> … <suma>`. Dos capturas reales lo ilustran: `13 4A 01 00 02 5F 01 … C0` (95 %, sin cargar) y `13 4A 01 00 02 64 10 … D4` (100 %, cargando) ([Renly1994](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs)). AULA HUB lo interpreta así: porcentaje en el primer byte de datos, «cargando» si el nibble alto del segundo vale 1, «lleno» si el nibble bajo vale 1 ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)).

Aquí hay un pequeño conflicto. La captura del 95 % lleva `01` en el byte de estado, así que el nibble bajo no puede significar «lleno» de forma fiable. AulaTray y Renly1994 lo leen como «funcionando con batería» ([AulaTray](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs)). La lectura prudente es usar **solo el bit 0x10 como «cargando»** y mostrar el porcentaje. aula-f75-hub solo pudo confirmar `64 01` con la batería llena.

Quedan dos matices. En teclados Royal Kludge el mismo byte `0x4A` significa «versión de firmware» ([rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)), así que la respuesta solo debe interpretarse como batería si el código de modelo es de AULA. Además, un colaborador de vigil-watt vio que un F99 **no respondía a 0x4A**, pero enviaba la batería por su cuenta en avisos como `13 0A 01 00 04 05 49 01 … 71` (73 %, descargando) o `… 50 10 … 87` (80 %, cargando) ([vigil-watt](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)). AULA HUB procesa esos mismos avisos, con el porcentaje y el bit de carga en las mismas posiciones, y además los usa para saber si el teclado está conectado ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)). La estrategia sólida es **escuchar los avisos 0x0A y, además, preguntar con 0x4A de vez en cuando**.

### Iluminación permanente: el bloque 0x44 de 128 bytes

Las posiciones siguientes cuentan dentro de los 128 bytes ya reconstruidos. Las de aula-f75-hub están verificadas en un F75; las coincidentes con AULA HUB refuerzan que valen para toda la familia.

| Posición | Significado | Fuente |
|---|---|---|
| 3 | número de lecturas antirrebote (debounce) | [AULA HUB](https://hub.aulacn.com/assets/DPk7Oogo.js) |
| 9–10 | modo de luz (16 bits; en el F75 el efecto está en el 10) | AULA HUB, [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md) |
| 15 | bloqueo de la tecla Windows | aula-f75-hub |
| 18 | modo de la luz lateral | aula-f75-hub |
| 24 | tiempo hasta reposo, en unidades de 30 s (0 = nunca) | aula-f75-hub, AULA HUB |
| 26 | modo de la rueda | aula-f75-hub |
| 27 | **sistema: 0 Windows, 1 Android, 2 Mac** | aula-f75-hub |
| 58 + 2·(efecto−1) | `[brillo, (velocidad << 4) \| color]` | aula-f75-hub (F75) |
| 126–127 | firma `5A A5` | aula-f75-hub |

En el firmware del F75, los efectos son 1 estático, 2 respiración, 3 espectro, 4 onda por filas, 5 gotas, 6 onda lenta, 7 ondas, 8 destellos, 10 serpiente, 11 corriente, 12 reactivo, 13 onda central, 15 rueda arcoíris, 16 cascada y 17 parpadeo. El **32 es el modo personalizado por tecla**. Los colores van del 0 al 7: rojo, verde, azul, amarillo, morado, cian, blanco y multicolor. aula-f75-hub avisa de que los nombres y la numeración de la app oficial no coinciden con los del firmware ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)).

Hay dos discrepancias. La primera afecta a los **rangos**: aula-f75-hub usa brillo de 0 a 9 y velocidad de 0 a 4, mientras que AULA HUB admite valores hasta 20 ([D7lq4Ywq.js](https://hub.aulacn.com/assets/D7lq4Ywq.js)); la app debe leer los valores actuales de tu teclado y no salir de lo observado. La segunda afecta a la **distribución del bloque**: dnviti propone otra para el F99 Pro (efecto en la posición 1, brillo en la 3), pero OpenKey la considera no confirmada y contraria a la verificada ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md)). Como AULA HUB coincide con aula-f75-hub, la de dnviti queda descartada. Un detalle útil para ti: la posición 27 guarda el **modo Mac** del teclado.

### Luz en vivo: 0x88

Para pintar todo el teclado de un color se envía `13 88 01 00 23 RR GG BB 00 … <suma>`. El byte 4, `0x23`, significa subcomando 2 con 3 bytes de datos. En rojo, por ejemplo, la trama termina en `BE` ([OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166)).

El subcomando 1 envía grupos `R G B cantidad índice…` para teclas concretas. Por ejemplo, `13 88 01 00 15 00 FF FF 01 37 00 … E7` pone la tecla 0x37 en cian ([keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)). Un plugin de SignalRGB para otro teclado con el mismo receptor usa exactamente este formato ([Portronics](https://github.com/FahmiMj/portronics-hydra-10-SignalRGB-Plugin/blob/main/zz_Portronics_Hydra10_Dongle.js)).

Estos colores **no se guardan**: el teclado vuelve a su efecto en unos 1,5 a 2 segundos si deja de recibir tramas. Para mantenerlos hay que reenviarlos continuamente, con al menos 5 ms entre paquetes ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)).

### Mapa de teclas y macros

**Mapa de teclas.** Cada capa ocupa 504 bytes: 126 posiciones de matriz, a 4 bytes cada una, y el subcomando indica la capa. El receptor del F99 Pro también devuelve el mapa en 36 paquetes, lo que indica que la matriz tiene el mismo tamaño ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)). AULA HUB trata cada entrada como un número de 32 bits y rellena hasta 512 bytes con la firma `5A A5`. Además, lleva un indicador Windows/Mac en el bit 7 del byte de índice: el teclado guarda **mapas separados para modo Windows y modo Mac** ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)).

Cada entrada tiene la forma `[tipo, modificadores, ?, código]` ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). El tipo `00` es una tecla normal con modificadores y el `02` una tecla multimedia (`02 00 00 E9` sube el volumen). El `03` asigna una macro con el formato `[03, modo, repeticiones, índice]`, donde el modo vale 1 para N veces, 2 mientras se mantiene pulsada y 4 hasta pulsar otra tecla. El `07` agrupa funciones especiales (`07 00 00 08` cambia a 2.4G), el `08` funciones de luz y el `0D` es la tecla Fn. Ojo con el tipo `07`: **`07 00 00 04` borra el teclado a valores de fábrica si se mantiene pulsada**, así que tu editor no debe permitir asignarla por accidente.

**Macros.** El almacén ocupa 512 bytes. Empieza con una cabecera `[dirección, tamaño]` (16 bits cada uno) por macro. Cada macro es `[longitud del nombre][nombre][eventos]`, y cada evento ocupa 4 bytes `[(tipo << 4) | retardo[19:16] | 0x80 si es soltar, retardo[15:8], retardo[7:0], código]`. Los tipos son tecla, modificador, botón de ratón, movimiento X/Y y rueda. El firmware sobrescribe los bytes 126 y 127 con `5A A5` ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). El decodificador de AULA HUB es coherente con este formato. dnviti y JavaProgswing etiquetan `0x43` de otra manera, pero el código oficial lo llama «macro» y aula-f75-hub lo verificó en hardware.

### Por cable el protocolo cambia

Con el cable, el teclado se presenta como 258A:010C, en la página 0xFF00, y usa un único **informe de característica 0x06 de 520 bytes** con la forma `[06][comando][sub][0][total][índice][longitud LE][datos…]` ([AulaSofwareLinux](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md); [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). Los comandos son:

| Función | Comandos por cable |
|---|---|
| Identidad | `06 82 01 00 01 00 06` ([hb-109](https://github.com/hb-109/aula-studio/blob/HEAD/README.md)) |
| Batería | `0x87` |
| Iluminación | `0x84` (leer) / `0x04` (escribir) |
| Mapa de teclas | `0x83` / `0x03` |
| Macros | `0x85` / `0x05` |
| Colores por tecla | `0x86` / `0x06` |
| Paletas | `0x8A` / `0x0A` |
| Borrado de fábrica | `0x11` |
| Luz en tiempo real | `06 08 00 00 01 00 7A 01` |

Fíjate en la trampa: **el mismo número significa cosas distintas según el canal.** Por radio, `0x06` es el borrado de fábrica; por cable, `0x06` es el ID del informe y también el comando de colores por tecla, y el borrado es `0x11`.

Además, el bloque de 128 bytes leído por cable y el leído por radio **se diferencian en 8 bytes**; el byte 14, por ejemplo, vale `01` por radio y `00` por cable ([keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)). Un bloque leído por un canal nunca debe escribirse por el otro.

## Leer por radio es seguro; escribir por radio ya ha bloqueado teclados

**En pocas palabras:** leer no tiene riesgo, y las luces en vivo tampoco, porque desaparecen solas. El peligro está en guardar cambios por radio: hay al menos un teclado documentado que se quedó sin poder escribir y necesitó reinstalar el firmware, algo que no hay forma pública de hacer desde un Mac. La regla de tu app debe ser **leer por radio y escribir por cable**, con una lista de comandos que la app sea incapaz de enviar.

Las pruebas son concretas. aula-f75-hub solo escribe ajustes por cable: explica que por radio se pierden paquetes y que se conoce un F75 que, tras una escritura por radio, no pudo volver a teclear hasta reinstalar el firmware ([aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/main/README.md)). Sus pruebas automáticas rechazan `0x06`, `0x07`, `0x0B`, `0x0A`, `0x08` y `0x48` ([test_safety.py](https://github.com/bakiakyol/aula-f75-hub/blob/main/tests/test_safety.py)). keylux describe un caso parecido, quizá el mismo: escribir a través del receptor el bloque de configuración leído por cable dejó el teclado sin escribir, y la recuperación exigió reinstalar el firmware ([keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)). Y OpenKey se niega a enviar `0x01`, `0x03`, `0x06`, `0x07` y `0x8E` por radio ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)).

La postura contraria también tiene argumentos. **AULA HUB, la herramienta oficial, sí escribe todo por el receptor**, borrado de fábrica incluido ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)). OpenKey y lumen75 escriben iluminación, paletas y colores por radio, con acuse por paquete y relectura ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts); [lumen75](https://github.com/whiskey00/lumen75/blob/main/src-tauri/src/protocol.rs)). Además, el incidente de keylux fue escribir un bloque equivocado (el del cable) por el canal equivocado, no un fallo de la radio en sí. Aun así, la asimetría manda: un acierto ahorra conectar un cable, y un error obliga a reinstalar el firmware sin herramienta conocida para Mac ni para el receptor Compx. La primera versión de tu app no debería escribir nada permanente por radio.

| Comando | Por receptor 2.4G | Por cable | Veredicto |
|---|---|---|---|
| `0x05`, `0x4A` (identidad, batería) | sí | `0x82`, `0x87` | seguro |
| `0x41` `0x42` `0x43` `0x44` `0x49` (lecturas) | sí | `0x83`–`0x8A` | seguro; úsalo para copias de seguridad |
| `0x88` (luz en vivo) | sí | `06 08 …` | seguro: no se guarda |
| `0x04`, `0x09`, `0x02` (luces y colores permanentes) | lo hace la app oficial; la comunidad lo evita | `0x04`, `0x0A`, `0x06` | preferible por cable; por radio, solo con las salvaguardas de abajo |
| `0x01`, `0x03` (mapa de teclas, macros) | **no** | `0x03`, `0x05` | **solo por cable** |
| `0x52` (teclas avanzadas) | solo si el modelo es F87/F87 Pro | — | evitar en el F99 Pro |
| `0x06` por radio / `0x11` por cable | — | — | **nunca** (borrado de fábrica) |
| `0x0B` | — | — | **nunca**: en AULA lee la versión, en RK escribe el reloj de pantalla |
| `0x07` | — | — | evitar: es probable que solo consulte el enlace, pero las herramientas AULA lo bloquean |
| `0x0A`, `0x08`, `0x48`, `0x8E`, `0x81`, `0xFC`, `0xFD`, `0xFE` | — | — | **nunca** (desconocidos o contradictorios) |
| SET_FEATURE 0x06 en 0xFF04 | — | — | **nunca**; su significado es desconocido |
| Por cable: `0x81`, `0x88`, `0x89`, `0x8B`, `0x8E`, `0x91`, `0x9D`–`0xA2` | — | — | **nunca**: devuelven código del firmware |
| Informe 0x05 de grabación del firmware (`05 75`, `05 C9 60`, `05 45 45 45 45 45`) | — | — | **nunca**: el último borra el firmware |

Las fuentes de la tabla son: [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md), [OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts), [keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md) y [rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md). La secuencia de grabación procede del software de Royal Kludge, que usa microcontroladores SinoWealth.

El `0x07` merece una explicación. El software oficial lo envía al empezar ([OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166)). Una captura de un 前行者 GS98 lo muestra como consulta «¿está el teclado conectado?», con respuesta `01`/`00` ([Renly1994](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs)). Aun así, tu app no lo necesita: los avisos `0x0A` y la falta de respuesta ya indican si el teclado está despierto.

Una anécdota ilustra por qué **nunca hay que probar comandos a ciegas**. Un programa enviaba `0x09` con tres bytes como simple «ping». Resultó ser el comando de la tabla de colores, y en cada sesión escribía esos bytes en la memoria flash del teclado ([rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)).

Si algún día decides guardar la iluminación por radio, aplica todas las salvaguardas a la vez: lee el bloque por el mismo canal en la misma sesión y modifica solo los bytes necesarios; comprueba que termina en `5A A5`; espera el acuse de cada paquete y relee el bloque al final para compararlo; y no pongas nunca el reposo a 0 («nunca dormir»), que aula-f75-hub rechaza porque el teclado agotaría la batería con las luces encendidas ([aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/main/README.md)).

## Bluetooth sirve para teclear, no para configurar desde el Mac

**En pocas palabras:** con Bluetooth tu teclado escribe bien, pero tu app no podrá identificarlo ni configurarlo de forma fiable desde macOS. La batería quizá la muestre el propio macOS, pero con teclados de terceros no está garantizado. Diseña la app para el receptor y el cable, y trata Bluetooth como «solo batería, si la hay».

Por Bluetooth, el F75 se presenta como 3554:FA07 y lleva el mismo canal 0x13 ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). OpenKey asocia FA07 a Bluetooth 5.0 («AULA-F99 5.0», «AULA-F75 5.0») y FA08 a Bluetooth 3.0 ([OpenKey AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md)). Hay tres problemas documentados. Primero, **se pierden paquetes**: en las respuestas largas, a partir del tercero se pierde aproximadamente uno de cada dos, y hay que repetir y recomponer ([aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)). Segundo, **no hay identificación**: el comando `0x05` solo lo responde el receptor y por Bluetooth no contesta, así que no hay código de modelo ([OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)). Tercero, **en macOS las lecturas fallan del todo**: la versión para macOS de aula-f75-hub advierte de que por Bluetooth no se pueden leer los ajustes y recomienda usar el receptor ([aula-f75-hub macOS](https://github.com/bakiakyol/aula-f75-hub/blob/port-macos/docs/macos.md)). A esto se suma una rareza de macOS con dispositivos Bluetooth LE. En el ratón MX Master 3S, `IOHIDDeviceSetReport` no llegaba a enviar nada, y solo funcionaba `IOHIDDeviceSetValue` sobre el elemento de salida ([Lazy Mouse](https://github.com/RRY/lazy-mouse)). Ese truco existe únicamente en IOKit.

Sobre la batería por Bluetooth: macOS lee el servicio estándar de batería de los teclados BLE y lo registra internamente como «Accessory Source» mediante un marco privado ([Eclectic Light](https://eclecticlight.co/2024/06/21/how-macos-keeps-an-eye-on-ups-and-wireless-devices/)). Con marcas de terceros falla a menudo; hay Keychron que no lo muestran ([Apple Community](https://discussions.apple.com/thread/255905577)). La única vía semipública es la propiedad `BatteryPercent` del registro IOKit, y nadie ha confirmado que exista para teclados AULA. La FA08 es otro punto oscuro: OpenKey y linux-hardware la ven como Bluetooth 3.0, mientras que AulaTray la toma por receptor del F68 (descartado arriba).

## CoreHID, Monitorización de entrada y apertura no exclusiva para macOS

**En pocas palabras:** la app ideal es pequeña, vive en la barra de menús y está escrita en Swift. Usa CoreHID, la interfaz moderna de Apple (disponible desde macOS 15; tu Mac tiene macOS 26), y guarda IOKit como alternativa. La primera vez pedirá el permiso de **Monitorización de entrada**. Nunca debe «secuestrar» el dispositivo, porque se quedaría con tu teclado. Y conviene construirla por fases: primero solo leer, después las luces en vivo, y las escrituras al final y por cable.

**Qué interfaz usar.** El ingeniero de soporte de Apple recomienda CoreHID para dispositivos con páginas de fabricante ([Apple Forums 804793](https://developer.apple.com/forums/thread/804793)). CoreHID detecta la conexión y desconexión del receptor con `HIDDeviceManager.monitorNotifications(matchingCriteria:)`, habla con él a través de `HIDDeviceClient`, envía con `dispatchSetReportRequest(type:id:data:timeout:)` y recibe las respuestas con `monitorNotifications(reportIDsToMonitor:elementsToMonitor:)` ([Apple: HIDDeviceClient](https://developer.apple.com/documentation/corehid/hiddeviceclient.md)). Hay dos trampas documentadas al migrar un dispositivo de fabricante a CoreHID: con `reportIDsToMonitor: []` no llegan informes, así que hay que usar `[HIDReportID.allReports]`; y pedir activamente el informe de entrada con `dispatchGetReportRequest` hizo que el dispositivo bloqueara la conexión con un error de tipo STALL ([Apple Forums 775577](https://developer.apple.com/forums/thread/775577)). Las respuestas deben llegar por la vía de interrupción, nunca pidiéndolas.

La alternativa IOKit sigue el patrón probado de hidapi ([hidapi mac/hid.c](https://cdn.jsdelivr.net/npm/node-hid@3.3.0/hidapi/mac/hid.c)). Se buscan los dispositivos con `IOHIDManagerSetDeviceMatchingMultiple`, filtrando por VID 0x3554, PID 0xFA09 y página 0xFF02, uso 0x02. No se llama a `IOHIDManagerOpen`, que abre también los teclados, sino a `IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone)` solo sobre el dispositivo de fabricante. Se envía con `IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0x13, buf, 20)`, con el 0x13 como primer byte de `buf`, y se recibe con `IOHIDDeviceRegisterInputReportCallback` en un hilo dedicado.

**Detección robusta.** AULA HUB registra en su tabla una variante del mismo receptor en la página 0xFF00, uso 1 ([AULA HUB](https://hub.aulacn.com/assets/index-DMkxgLyk.js)), así que acepta también esa. Al recibir, admite respuestas con o sin el 0x13 inicial, como hace vigil-watt ([vigil-watt](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)).

**Apertura no exclusiva.** En tu receptor, el canal de configuración comparte la interfaz 1 con los informes de teclado NKRO, multimedia y ratón. Secuestrar el dispositivo (`seizeDevice()` en CoreHID, `kIOHIDOptionsTypeSeizeDevice` en IOKit) podría dejarte sin teclado. **hidapi en macOS secuestra por defecto**; si lo usas, hay que llamar a `hid_darwin_set_open_exclusive(0)` antes de abrir ([hidapi mac/hid.c](https://cdn.jsdelivr.net/npm/node-hid@3.3.0/hidapi/mac/hid.c)).

**Permisos y firma.** Apple exige Monitorización de entrada para todo lo que el sistema entiende como teclado o ratón. Según el soporte de Apple, no existe ningún «entitlement» que lo sustituya; el permiso se solicita con `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)` ([Apple Forums 828052](https://developer.apple.com/forums/thread/828052?page=1); [Apple Forums 804793](https://developer.apple.com/forums/thread/804793)). Tu app lo necesitará casi con seguridad, porque la interfaz contiene un teclado. La versión para macOS de aula-f75-hub también lo requiere ([aula-f75-hub macOS](https://github.com/bakiakyol/aula-f75-hub/blob/port-macos/docs/macos.md)).

El permiso queda ligado a la firma de la app. Si firmas sin certificado (firma «ad hoc»), cada compilación cambia la firma y tendrás que volver a concederlo. Lo práctico es firmar con un certificado estable, «Apple Development» o uno autofirmado ([Lazy Mouse](https://github.com/RRY/lazy-mouse)). Para uso personal puedes prescindir del sandbox y de la notarización. Si activas el sandbox, el entitlement vigente es `com.apple.security.device.usb` ([Apple Forums 127670](https://developer.apple.com/forums/thread/127670)).

**Estructura de la app.** Lazy Mouse es la mejor plantilla de app nativa de este tipo: separa una biblioteca de protocolo, una interfaz `MenuBarExtra` en SwiftUI y una herramienta de línea de órdenes, y arranca al iniciar sesión con `SMAppService` ([Lazy Mouse](https://github.com/RRY/lazy-mouse); [Apple: SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice.md)). En tu caso, la biblioteca construiría paquetes, calcularía sumas y recompondría respuestas, y se podría probar con las capturas públicas citadas arriba. Lazy Mouse documenta además dos rarezas de `MenuBarExtra`: la etiqueta no se redibuja si no se fuerza con `.id(valor)`, y la ventana de configuración necesita un `NSWindow` propio.

La capa de protocolo debe incorporar las reglas de seguridad de las secciones anteriores. Necesita una lista blanca de comandos para cada canal, permitir escrituras solo si el código 0x05 es conocido y mantener un solo comando en vuelo cada vez. Antes de enviar, debe esperar a que todas las teclas estén sueltas; aula-f75-hub lo comprueba en macOS con `CGEventSourceKeyState` ([aula-f75-hub macOS](https://github.com/bakiakyol/aula-f75-hub/blob/port-macos/docs/macos.md)). Y antes de la primera escritura debe guardar una copia de seguridad automática de todos los bloques (`0x41`–`0x49`) y exigir un botón «Aplicar» explícito.

Un plan por fases encaja con esa asimetría de riesgos:

| Fase | Qué hace | Comandos | Riesgo |
|---|---|---|---|
| 1 | Detectar el modelo, mostrar la batería en la barra de menús, avisar al 20 % y al 10 %, copia de seguridad | `0x05`, `0x4A`, avisos `0x0A`, lecturas `0x41`–`0x49` | mínimo |
| 2 | Colores y efectos en vivo (por ejemplo, avisos visuales) | `0x88` | bajo: no se guarda |
| 3 | Iluminación permanente, reposo, modo Mac | `0x04`/`0x09`/`0x02` por cable (por radio, con salvaguardas) | medio |
| 4 | Macros y mapa de teclas | escrituras por cable (`0x03`, `0x05` del protocolo de cable) | medio; nunca por radio |

Como referencia, este es un esbozo **propio, no compilado ni probado**, de la fase 1 con CoreHID. No debe ejecutarse antes de hacer la verificación de la sección siguiente. Queda una duda por resolver en Xcode: si `data` debe incluir el 0x13 o no. Por analogía con WebHID, que pasa el ID por separado, lo probable es que no lo incluya.

```swift
import CoreHID

let criteria = HIDDeviceManager.DeviceMatchingCriteria(vendorID: 0x3554, productID: 0xFA09)
let manager = HIDDeviceManager()
for try await note in await manager.monitorNotifications(matchingCriteria: [criteria]) {
    guard case .deviceMatched(let ref) = note,
          let client = HIDDeviceClient(deviceReference: ref) else { continue }
    // Comprobar en client.deviceUsages que es la colección 0xFF02/0x02. Nunca seizeDevice().
    Task {
        for try await n in await client.monitorNotifications(
            reportIDsToMonitor: [HIDReportID.allReports], elementsToMonitor: []) {
            if case .inputReport(let id, let data, _) = n { /* filtrar id 0x13, validar suma, interpretar */ }
        }
    }
    var frame = [UInt8](repeating: 0, count: 19)         // sin el 0x13 inicial (por verificar)
    frame[0] = 0x05; frame[1] = 0x01                      // 0x05 = «¿qué modelo eres?», solo lectura
    frame[18] = UInt8((0x13 + 0x05 + 0x01) & 0xFF)        // suma incluyendo el ID 0x13
    try await client.dispatchSetReportRequest(type: .output, id: HIDReportID(rawValue: 0x13)!,
                                              data: Data(frame), timeout: .seconds(1))
}
```

Para la fase 1 hay además una referencia directa: la rama para macOS de aula-f75-hub ya habla con el receptor desde un Mac con Apple silicon, mediante hidapi y Monitorización de entrada, y supera 19 de 21 comprobaciones ([aula-f75-hub macOS](https://github.com/bakiakyol/aula-f75-hub/blob/port-macos/docs/macos.md)). Para la parte de cable hay una app nativa en Swift, aunque solo para el F75 Pro ([hb-109/aula-studio](https://github.com/hb-109/aula-studio/blob/HEAD/README.md)).

## AULA HUB en Chrome confirma tu modelo sin enviar nada propio

**En pocas palabras:** antes de escribir una línea de código, abre el driver web oficial en Chrome con un pequeño registro activado. Verás en pantalla qué le pregunta el software oficial a tu teclado y qué contesta. Así se confirman el modelo, el formato de la batería y los tiempos sin que tú inventes ningún mensaje. El registro solo observa; las únicas preguntas las hace la herramienta oficial, y son las mismas lecturas que usan todas las demás.

AULA HUB está en https://hub.aulacn.com/, enlazado desde la web de AULA ([AULA HUB](https://www.aulastar.com/aula-hub/)). Usa WebHID, que solo funciona en Chrome o Edge ([hub.aulacn.com](https://hub.aulacn.com/)). WebHID puede acceder a las páginas de fabricante como 0xFF02, pero no a las colecciones protegidas de teclado y ratón ([Chrome for Developers](https://developer.chrome.com/docs/capabilities/hid)).

El procedimiento es sencillo. Cierra cualquier otro programa que pueda estar usando el teclado. Abre la página del HUB, pulsa Cmd+Opción+J para abrir la consola de DevTools y pega el código de abajo **antes** de pulsar «conectar»; si Chrome lo pide, escribe primero `allow pasting`. Si ya habías autorizado el receptor en esa web, quítale antes el permiso desde el candado de la barra de direcciones y recarga la página, para que el HUB no lo abra antes de que pegues el código. Después conecta, elige «2.4G Wireless Receiver» y, al terminar, guarda el contenido de la consola (clic derecho, «Save as…»).

Este código es propio, no procede de ninguna fuente. Solo intercepta las funciones estándar de WebHID para mostrar los bytes; no envía nada por sí mismo.

```js
(() => {
  const hex = (b) => Array.from(new Uint8Array(b.buffer ?? b, b.byteOffset ?? 0, b.byteLength))
    .map((x) => x.toString(16).padStart(2, '0')).join(' ');
  const P = HIDDevice.prototype;
  const sR = P.sendReport, sF = P.sendFeatureReport, rF = P.receiveFeatureReport, op = P.open;
  P.sendReport = function (id, d) { console.log('OUT  0x' + id.toString(16), hex(d)); return sR.call(this, id, d); };
  P.sendFeatureReport = function (id, d) { console.log('FOUT 0x' + id.toString(16), hex(d)); return sF.call(this, id, d); };
  P.receiveFeatureReport = async function (id) { const v = await rF.call(this, id); console.log('FIN  0x' + id.toString(16), hex(v)); return v; };
  P.open = async function () { const r = await op.call(this);
    this.addEventListener('inputreport', (e) => console.log('IN   0x' + e.reportId.toString(16), hex(e.data))); return r; };
  console.log('Registro HID activado (solo observa)');
})();
```

Recuerda que WebHID no incluye el 0x13 dentro de los datos, así que en la consola todo aparece desplazado una posición respecto a las tablas de este informe.

| Lo que verás en la consola | Qué significa |
|---|---|
| `OUT 0x13 05 01 00 00 … 06` | El HUB pregunta el modelo (su pregunta previa coloca la suma al final y sin el 0x13) |
| `IN 0x13 05 01 00 0a 03 00 00 00 01 58 …` | Respuesta de un **F99 Pro**; compárala con la tabla de códigos |
| `OUT 0x13 4a 01 …` e `IN 0x13 4a 01 00 02 <pct> <estado> …` | Batería y estado de carga |
| `IN 0x13 0a 01 00 04 …` | Aviso espontáneo de conexión o batería |
| `OUT 0x13 44 00 …` seguido de diez `IN 0x13 44 …` | Lectura del bloque de iluminación |
| Cualquier `OUT` que empiece por `01`, `02`, `03`, `04`, `06` o `09` | **Escritura.** No debería aparecer si no tocas nada; si ves `06`, cierra la pestaña |

Si el HUB no reconoce tu modelo, su propio código escribe en la consola un aviso `[DeviceManager] Device unknown: uuid=…` ([AULA HUB](https://hub.aulacn.com/assets/index-DMkxgLyk.js)). Ese número es tu código, y sería el primer dato público de ese modelo. Durante esta primera sesión no pulses botones de restablecer, que envían `0x06` ([DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js)), no entres en la sección de versión o firmware, que nadie ha analizado, y no cambies teclas ni macros.

En una segunda sesión puedes repetir todo con el teclado conectado por cable (258A:010C) para capturar el protocolo de cable. Si quieres ver una escritura real, cambia un solo color con el cable conectado, no por radio. Como complemento, la página `about://device-log` registra los eventos HID ([Chromium](https://www.chromium.org/developers/how-tos/file-web-hid-bugs/)). La captura USB nativa en macOS exige desactivar la Protección de Integridad del Sistema y es poco fiable en Apple silicon, así que no compensa ([Wireshark wiki](https://wiki.wireshark.org/CaptureSetup/USB)).

## Nueve incógnitas que solo tu teclado puede resolver

**En pocas palabras:** la documentación es amplia, pero ninguna fuente ha probado nada en tu unidad concreta ni en un F99 Pro desde macOS. La mayoría de las dudas se resuelven con la sesión de observación de la sección anterior.

| Incógnita | Qué dicen las fuentes | Cómo cerrarla |
|---|---|---|
| Qué modelo es exactamente | Por descriptor y por el nombre «95 Pro», casi seguro un F99 Pro, pero nadie ha consultado tu unidad | Sesión de AULA HUB: código 0x05 |
| Código del F87 Pro | `01 0B` (KB.ini, OpenRGB) frente a `03 E3` (AULA HUB, X-Battery) | Aceptar ambos; solo importa si sale alguno de los dos |
| Qué es la característica 0x06 de 7 bytes en 0xFF04 | Tres valores constantes distintos según la fuente ([dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md), [keylux](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md), [JavaProgswing](https://github.com/JavaProgswing/aula-f75/blob/HEAD/protocol.py)); AULA HUB no la usa | Como mucho, leerla; nunca escribirla |
| Si el F99 Pro responde a 0x4A | AULA HUB la usa; un F99 no respondió y enviaba la batería en avisos 0x0A | Ver si aparece en la sesión |
| Significado del nibble bajo del estado de batería y del byte tipo de 0x0A (02, 05, 07) | Interpretaciones distintas en AULA HUB, Renly1994 y JavaProgswing | Registrar valores con el teclado cargando y descargando |
| Distribución exacta del bloque 0x44 y rangos de brillo en el F99 Pro | Verificada solo en el F75; brillo 0–9 frente a ≤ 20 | Leer el bloque y compararlo con el de la tabla |
| Si escribir por radio con el formato oficial es seguro | La app oficial lo hace; dos proyectos describen al menos un teclado que acabó con el firmware reinstalado | Evitarlo; usar el cable |
| Detalles de CoreHID y permisos | No se ha confirmado si `data` lleva el 0x13 ni si una interfaz solo de fabricante exige Monitorización de entrada | Probar en Xcode con la pregunta de identidad |
| Receptor Compx: actualización de firmware, emparejamiento, recuperación | No hay ninguna documentación pública | Fuera de alcance; razón de más para no escribir por radio |

Quedan también dos lagunas sobre marcas. No existe ningún código de modelo público de un Ajazz en FA09, y el driver web de Ajazz no reconoce ese receptor ([bundle de Ajazz](https://ajazz.driveall.cn/assets/layout-classic-7emdNSzZ.js)). Del S100 Pro, el otro AULA que se anuncia como «95 %», no hay ni USB ni protocolo documentados.

## Conclusión

El hallazgo que más cambia el plan es que **la especificación más fiable no está en un repositorio comunitario, sino dentro del driver web oficial de AULA**. AULA HUB contiene tu receptor exacto, la tabla de modelos y los constructores de paquetes. Por eso sirve de árbitro cuando las fuentes comunitarias chocan: confirma la lectura de aula-f75-hub sobre las macros y el bloque de iluminación, descarta la distribución de dnviti y la tabla de PID de AulaTray, y deja en evidencia el doble código del F87 Pro. El límite real del proyecto no es la falta de documentación, sino el riesgo desigual: leer por radio no cuesta nada y equivocarse al escribir obliga a reinstalar el firmware sin herramientas conocidas para Mac. De ahí el principio de diseño «leer por radio, escribir por cable», y que la primera versión útil, con detección y batería en la barra de menús, pueda construirse ya sin tocar la memoria del teclado.

El siguiente paso decisivo es pequeño y no tiene riesgo: una sesión de AULA HUB en Chrome con el registro activado. La respuesta de tu teclado a `0x05` confirmará si es un F99 Pro y cómo informa de la batería. Si el código no estuviera en ninguna tabla, la app quedaría en modo de solo lectura y tú tendrías el primer dato público de ese modelo. Hay además un detalle que favorece tu caso: el firmware ya guarda un modo Mac (byte 27 del bloque de iluminación) y mapas de teclas separados para Windows y Mac, así que una app nativa puede ofrecer de entrada ajustes pensados para macOS.
