# Teclados de otras marcas

Qué hace Tecla hoy con los teclados que no son AULA, qué encontró la investigación para cada marca y por qué no se ha hecho más.
- La investigación fue solo en la web: no se tocó ningún dispositivo. Las fuentes están al final (sección 5).
- El protocolo HID++ de Logitech se comprobó leyendo el código de Solaar.
- La confianza va como en los otros documentos: alta (leído en el código fuente), media (código con huecos o deducido) o baja (foros, memoria o sin comprobar). En el catálogo solo entran datos de confianza alta o media.

## Razer integrado en Windows y Linux

La beta de escritorio separa los [siete modelos de 2020](../README.es.md#windows-y-linux-beta)
del listado de teclados reconocidos. Solo se abre la interfaz USB 2 de control cuando coincide
con la página 1 y uso 2 y es única. Se puede cambiar la iluminación. No se controlan el logo,
la carga, los ventiladores ni la energía. Falta comprobarlo con equipos físicos.
El [diseño](superpowers/specs/2026-12-15-tecla-razer-blade-design.md) detalla el protocolo y los límites.

## 1. Lo que hace ahora en macOS

### 1.1 Reconocer el teclado, sin abrirlo

`IOKitPresenceWatcher` solo lee las propiedades de cada interfaz HID: VendorID, ProductID, Product, Transport, Built-In y los usos. **No abre nada.** El catálogo `KnownKeyboards` (en `Catalog/`) tiene 113 pares VID:PID:

| Marca | VID | Pares | Fuente | Conf. |
|---|---|---|---|---|
| Logitech G | 046D | 7: G213, G813, G815, G915, G915 TKL y 2 receptores LIGHTSPEED (C541, C545) | OpenRGB `LogitechControllerDetect.cpp` | alta |
| Razer | 1532 | 40, con 7 receptores HyperSpeed (cada uno es de un modelo) | OpenRazer `keyboards.py` | alta |
| Corsair | 1B1C | 31 (22 de la familia antigua y 9 Bragi) | OpenRGB y ckb-next | alta/media |
| SteelSeries | 1038 | 19, con 4 receptores | OpenRGB | alta |
| HyperX | 0951, 03F0 | 5 | OpenRGB | media |
| Redragon | 0C45 | 3 (familia EVision) | OpenRGB | alta |
| Royal Kludge | 258A | 2: RK84 (00C8) y RK61 (004A) | keylume, rkcu | media |
| Sin marca (chip compartido) | 258A, 3151 | 6: SinoWealth 258A:0049 y Rongyuan 3151 (5, con su receptor 4011) | OpenRGB #5951, sharkfin | media |

Además:
- **Keychron (3434) y Apple (05AC, 004C)** se reconocen por el VID, sin lista de modelos: «Keychron K2», «Apple Magic Keyboard».
  - 004C es el identificador Bluetooth de Apple. No viene de la investigación.
  - 05AC:024F no cuenta como Apple: Keychron y Akko lo usan en modo Mac.
- **Cualquier otro teclado** se muestra con el nombre que da el sistema.
  - Se descarta el teclado integrado del Mac (Built-In, SPI/FIFO, «Apple Internal Keyboard»).
  - También se descartan los ratones, aunque tengan una colección de teclado para las macros. Se comprueba si hay un ratón en la misma posición USB o si el nombre lo dice.
  - Y los teclados virtuales (Karabiner) y las llaves de seguridad (YubiKey).
- **Los ID compartidos no dan marca.** 258A:0049 y los 3151 los usan muchas marcas con firmwares distintos. Tecla dice «Teclado SinoWealth (nombre del producto)», salvo que el nombre del producto diga la marca (Akko, Epomaker, MonsGeek, Redragon…).
- **Un receptor no es un teclado.** Un receptor LIGHTSPEED se muestra como «Receptor Logitech LIGHTSPEED», porque puede llevar varios dispositivos.
  - 046D:C547 no está en el catálogo: la investigación lo da como receptor compartido, que también puede venir con ratones. Pasa por las comprobaciones genéricas, y su colección de ratón lo deja fuera de la lista. Nunca se le envía HID++.
- **AULA sigue primero.** El receptor 3554:FA09 y el cable 258A:010C siguen siendo de AULA, como antes. Cuando hay un receptor o un cable AULA, la cabecera es suya.

En la app:
- Sin receptor ni cable AULA, la cabecera y el menú muestran el primer teclado reconocido: «Logitech G915 · Bluetooth».
- «Información» tiene la lista «Otros teclados conectados», con marca, conexión y batería si se conoce.
- «Iluminación» explica que Tecla aún no puede cambiar las luces de ese teclado. No muestra el editor.

### 1.2 Batería por el sistema (sin abrir nada)

`RegistryBattery` lee `BatteryPercent` del IORegistry, tal como lo deja macOS. Busca en la entrada de la interfaz HID, en lo que cuelga de ella y en sus padres (`IORegistryEntrySearchCFProperty`).
- Funciona con los teclados Apple y con los teclados Bluetooth que dan su batería a macOS.
- Se lee al conectar y cada 5 minutos.
- Solo vale un número entero entre 1 y 100. Si no está, o es 0, no se muestra nada: nunca «0 %».
- **No dice si está cargando.** Ninguna fuente explica qué propiedad lo lleva (`BatteryStatusFlags` no está documentada), así que no se interpreta.
- No entra en el historial, ni en las estimaciones, ni en los avisos. Son solo de AULA.

### 1.3 Batería de Logitech por HID++ 2.0 (experimental, apagada)

**Está apagada por defecto y no se ha probado con un teclado real.** Envía tramas a un hardware que nadie ha podido probar aquí, y las apps de Logitech usan la misma interfaz. Para encenderla:

```
defaults write local.tecla.Tecla bateriaLogitechExperimental -bool YES
```

Después hay que volver a abrir Tecla: el valor se lee una vez, al arrancar. No hay opción en la interfaz. Apagada, Tecla no prepara ningún destino HID++ y no abre ninguna interfaz. La batería del sistema (1.2) sigue encendida siempre: no abre nada.

Encendida, solo funciona con los Logitech del catálogo que tienen batería: el G915 y el G915 TKL por cable (dispositivo 0xFF) y los receptores LIGHTSPEED C541 y C545 (dispositivo 1), que son de esos teclados.
- **Interfaz:** solo la de vendedor, con la colección larga (página 0xFF00, uso 2, report 0x11). La colección de teclado no se toca.
- **Sin exclusividad:** se abre con `kIOHIDOptionsTypeNone` para una lectura y se cierra al terminar. El teclado, el receptor y G HUB siguen funcionando.
- **Software ID 0x0E.** Ningún cliente conocido lo usa. El `base.py` de Solaar lista 0x01 (kernel de Linux), 0x07 (OpenRGB), 0x0A (LGSTrayEx), 0x0B (Solaar), 0x0D (G HUB) y 0x0F (firmware). logiops usa 0x02 y 0x03, y libratbag 0x08.
- **Al conectar:** se pregunta por 0x1004 (UNIFIED_BATTERY). Si no está (índice 0), por 0x1000 (BATTERY_STATUS) y después por 0x1001 (BATTERY_VOLTAGE). Es el mismo orden que Solaar.
- **El índice es la respuesta del teclado, comprobada dos veces.** Otro cliente HID++ en la misma interfaz puede provocar una respuesta con la misma cabecera, así que:
  - cada getFeature se pregunta dos veces, y Tecla solo sigue si las dos respuestas dan el mismo índice;
  - cada pregunta escucha toda su ventana (2 s): si llega más de una respuesta con la cabecera de getFeature, se para sin enviar la lectura;
  - un índice 0xFF para la lectura. Un 0x00 en las dos preguntas quiere decir «no está»: se pasa a la siguiente función. Nunca se envía nada al índice 0.
- **Cada 5 minutos:** solo la lectura de batería, con el índice ya conocido.
- **Si algo falla, se para.** Un error (0xFF en HID++ 2.0, 0x8F en HID++ 1.0), un tiempo agotado, una trama rechazada, una duda de las de arriba o una interfaz que no se abre paran el HID++ de ese dispositivo hasta que se vuelva a conectar, y la lectura anterior deja de mostrarse. Nunca se reintenta.
- En la app se ve como la del sistema, con «(experimental)» al final: «Receptor Logitech LIGHTSPEED · Receptor 2.4G · 64 % (experimental)».

**Las únicas tramas que pueden salir** (20 bytes, report 0x11, software ID 0x0E, `dd` = 0xFF por cable o 0x01 por receptor, `ii` = el índice que respondió el teclado, igual las dos veces):

| Trama | Qué es |
|---|---|
| `11 dd 00 0E 10 04` + 14 ceros | root getFeature(0x1004), dos veces. Función 0, no 1: Solaar hace `request(0x0000, pack("!H", id))` |
| `11 dd 00 0E 10 00` + 14 ceros | root getFeature(0x1000), dos veces |
| `11 dd 00 0E 10 01` + 14 ceros | root getFeature(0x1001), dos veces |
| `11 dd ii 1E` + 16 ceros | 0x1004, función 1 (get_status), como `feature_request(UNIFIED_BATTERY, 0x10)` en Solaar |
| `11 dd ii 0E` + 16 ceros | 0x1000 o 0x1001, función 0 |

**Qué fija `HIDPPSafetyGate`:** el report ID, la longitud, el dispositivo, el software ID, la función y los parámetros a cero. Las pruebas recorren los 256 valores de función, los 256 índices, los 256 dispositivos y los 65 536 ID de función.
- En la raíz solo deja preguntar por 0x1004, 0x1000 y 0x1001. Nunca por DFU (0x00C0–0x00D0), FIRMWARE_PROPERTIES 0x1F1F, ONBOARD_PROFILES 0x8100, luces (0x1300, 0x8070, 0x8071, 0x8080, 0x8081) ni FORCE_PAIRING 0x1500.
- En un índice, solo deja la lectura de la función de batería que nombra la petición. Rechaza el índice 0xFF siempre y el 0x00 como índice de una función.
- **Lo que no puede comprobar es qué hay de verdad en ese índice:** es la respuesta del propio teclado. Por eso el lector lo pregunta dos veces, como se explica arriba.
- getCapabilities (0x1004, función 0) tampoco se envía: Solaar no lo usa.
- `IOKitHIDPPLink` vuelve a pasar cada trama por la puerta justo antes de `IOHIDDeviceSetReport`. En la entrada, descarta todo lo que no sea report 0x10 o 0x11, como las notificaciones DJ 0x20 y 0x21 del receptor.

**Cómo se lee la respuesta** (como Solaar):
- **0x1004:** porcentaje, nivel (8 llena, 4 media, 2 baja, 1 crítica) y estado. Los estados 1 a 4 son «cargando» y el 3 es «cargado». Si el porcentaje es 0, se usa el nivel.
- **0x1000:** nivel en %, siguiente nivel y estado (los mismos valores). 0 es «desconocido».
- **0x1001:** milivoltios en big-endian y flags. El bit 7 es «cargando» y los bits bajos a 1 son «lleno». El porcentaje sale de la tabla de Solaar (`estimate_battery_level_percentage`, 13 puntos de 4186 mV = 100 % a 3500 mV = 0 %), interpolando entre puntos.

Por qué no hay más:
- **Bluetooth:** por Bluetooth, el HID++ de Logitech va por otra interfaz y con otras reglas de respuesta. Queda fuera.
- **G213, G813 y G815:** son de cable y no tienen batería.

## 2. Lo que encontró la investigación, marca por marca

| Marca | Qué hay público | Por qué no se ha hecho aún | Conf. |
|---|---|---|---|
| Logitech G | HID++ 2.0 bien documentado (Solaar). El receptor C547 es compartido (también ratones). Luces por 0x8071/0x8081 con trama por tecla y commit, pero los índices cambian con el firmware (OpenRGB los fija a mano) | Batería hecha, pero apagada por defecto (1.3). Luces no: el byte de «storage» no está documentado, los efectos nativos pueden quedarse guardados y G HUB reescribe las luces | alta (batería), media (luces) |
| Razer | Feature reports de 90 bytes. Batería: clase 0x07, ID 0x80 (nivel) y 0x84 (cargando), con un ID de transacción y un índice de report que cambian con el modelo | OpenRazer y uchroma no coinciden en el rango del CRC. Falta probar la tabla por modelo con un teclado real. En las luces, el byte «variable storage» no está claro | alta (formato), media (CRC) |
| Corsair | Bragi: propiedades 0x0F (nivel) y 0x10 (estado). El modo software de luces (0x02, volver con 0x01) es el mejor documentado | La escala del nivel y los valores del estado no aparecen en las fuentes. Hay que comprobarlos antes. iCUE pelea por las luces | alta (paquete), baja (escala) |
| SteelSeries | Nada público sobre la batería de los Apex. Luces: OpenRGB, pero no se obtuvieron los ID numéricos de los paquetes | Sin fuente para la batería. Las luces son de confianza baja en los bytes exactos | alta (que no hay fuente) |
| HyperX | Sin protocolo de batería público. Luces de los Alloy Origins con feature reports de 65 bytes y sin comando de guardar | Pocos modelos, y los PID cambian por región y versión | media |
| Keychron | Firmware QMK/VIA (raw HID 0xFF60/0x61) con comandos propios, entre ellos DFU 0xAA y fábrica 0xAB (peligrosos). La batería no sale por VIA. En modo Mac usa 05AC:024F | VIA y los mapas de teclas no entran en esta tarea. Se reconoce por el VID | alta (VIA), baja (batería) |
| Redragon | Tres familias con la misma marca: EVision/Sonix 0C45 (OpenRGB, sin documentar si guarda), SinoWealth 258A:0049 y el receptor Compx 3554:FA09 (la familia de AULA) | El código F11 de OpenRGB **dejó inservibles** el K618 y el K621: mismo ID, distinto firmware. Solo se reconoce | alta (riesgo) |
| Royal Kludge | RK84 (258A:00C8): feature reports de 65 bytes, report 0x0A, de un solo proyecto. RK61 (258A:004A): rkcu | Un modelo por proyecto, PID desconocidos para el resto y advertencias de «brick» de los autores | media |
| Akko, Epomaker, MonsGeek (Rongyuan 3151) | Protocolo «sharkfin»: feature reports de 64 bytes en la página 0xFFFF | Hay códigos que borran la flash o entran en modo de arranque (0x7F, 0xAC, 0xBA). El mismo código es otro registro en otra familia, y el VID:PID no dice ni la familia ni la marca | media |
| Apple | `BatteryPercent` en el IORegistry, fiable para el Magic Keyboard | Hecho (1.2) | media |

Batería por el sistema en teclados Bluetooth de otras marcas: solo aparece si el teclado da su batería a macOS (HID Battery Strength o el servicio GATT 0x180F). Hay que probarlo con cada teclado (confianza baja-media). Los receptores 2.4G (Compx, Rongyuan, Logitech) no dan una batería genérica.

## 3. Lo que no se envía nunca

- **Logitech:** las funciones 0x00C0–0x00C3, 0x00D0, 0x1F1F, 0x1500, las escrituras en 0x8100, las tramas de modo de arranque (`11 ff 0d 5a`, `11 ff 10 5e`, `11 ff 11 1a`) y cualquier función de luces.
- **Resto de marcas:** nada. Ningún teclado que no sea AULA o Logitech se abre, y los Logitech solo si se enciende 1.3.

## 4. Pendiente de comprobar con un teclado real

Nada de 1.3 se ha probado con hardware. Queda por comprobar:

- Si abrir la interfaz de vendedor (0xFF00) pide el permiso de Monitorización de entrada. Si macOS no la deja abrir, Tecla no muestra la batería y no lo vuelve a intentar hasta la próxima conexión.
- Si un receptor LIGHTSPEED con el teclado en la ranura 1 responde como espera Tecla. Si el teclado está en otra ranura, el receptor da error y Tecla se para.
- Qué teclados Bluetooth de otras marcas publican `BatteryPercent`, y si macOS publica en algún sitio si están cargando.
- Los valores reales de estado de 0x1004 en un G915.

## 5. Fuentes

- Solaar (HID++): https://github.com/pwr-Solaar/Solaar. Ficheros leídos: `lib/logitech_receiver/base.py` (tramas, respuestas, errores y los software ID de otros clientes), `hidpp20.py` (batería), `hidpp20_constants.py` (funciones y estados) y `common.py` (niveles).
- OpenRGB: https://gitlab.com/CalcProgrammer1/OpenRGB
  - Logitech: https://gitlab.com/CalcProgrammer1/OpenRGB/-/raw/master/Controllers/LogitechController/LogitechControllerDetect.cpp y https://gitlab.com/CalcProgrammer1/OpenRGB/-/raw/master/Controllers/LogitechController/LogitechG815Controller/LogitechG815Controller.cpp
  - EVision (Redragon): https://gitlab.com/CalcProgrammer1/OpenRGB/-/raw/master/Controllers/EVisionKeyboardController/EVisionKeyboardController/EVisionKeyboardControllerDetect.cpp
  - SinoWealth, y por qué está desactivado: https://gitlab.com/CalcProgrammer1/OpenRGB/-/raw/master/Controllers/SinowealthController/SinowealthControllerDetect.cpp y https://gitlab.com/CalcProgrammer1/OpenRGB/-/work_items/5951
  - Keychron y 05AC:024F: https://gitlab.com/CalcProgrammer1/OpenRGB/-/work_items/1790
- g810-led (Logitech): https://github.com/MatMoul/g810-led
- OpenRazer: https://github.com/openrazer/openrazer. razer-macos: https://github.com/1kc/razer-macos. uchroma: https://hyperb1iss.github.io/uchroma/reference/razer-protocol-reference.html
- ckb-next (Corsair): https://github.com/ckb-next/ckb-next
- Kernel `hid-steelseries.c`: https://sources.debian.org/src/linux/6.18.9-1/drivers/hid/hid-steelseries.c
- VIA/QMK: https://raw.githubusercontent.com/qmk/qmk_firmware/master/quantum/via.h, https://www.caniusevia.com/docs/specification y https://github.com/Keychron/qmk_firmware/blob/wireless_playground/keyboards/keychron/common/keychron_raw_hid.c
- Redragon y SinoWealth: https://github.com/dokutan/rgb_keyboard, https://github.com/carlossless/sinowealth-kb-tool, https://github.com/Cristianperezd/rem83-led y https://github.com/ejrydhfs/k668-re
- Batería en macOS por el IORegistry: https://github.com/enso-works/bluetooth-battery-bar, https://gist.github.com/miyagawa/ed22215692e1937ab4bc y https://community.jamf.com/t5/jamf-pro/extension-attribute-for-bluetooth-mouse-keyboard-levels/m-p/47825
- Permiso de Monitorización de entrada: https://opensource.apple.com/source/IOKitUser/IOKitUser-1726.41.1/hidsystem.subproj/IOHIDLib.c.auto.html
