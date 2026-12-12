# Tecla: app nativa de macOS para configurar el teclado AULA — diseño

Fecha: 2026-12-12 · Estado: borrador para aprobación
Referencia técnica: [Protocolo HID teclados Ajazz Compx](investigacion/Protocolo%20HID%20teclados%20Ajazz%20Compx.md) (en adelante, «el informe»). Todos los bytes, tiempos y reglas de seguridad citados aquí salen de ahí.

## 1. Intención y por qué

El usuario tiene un teclado mecánico inalámbrico, muy probablemente un **AULA F99 Pro** (él lo llama «AULA 95 PRO»), conectado a su Mac por un receptor 2.4G Compx (VID `0x3554`, PID `0xFA09`). El software oficial solo existe para Windows o como web en Chrome, y en el Mac no puede ver la batería ni cambiar nada con comodidad.

Quiere **una app nativa de Mac, para él**, que:
- reconozca el teclado **automáticamente** al conectarlo, sin que tenga que elegir el modelo;
- le deje **ver la batería**;
- le deje cambiar **colores, macros, teclas, «todo»** lo que hace el software oficial;
- y lo **mejore** respecto al oficial.

Pidió originalmente que detectara «cualquier Ajazz». La investigación mostró que su receptor es de la familia AULA y que Ajazz usa otros chips y protocolos. Por eso la app se diseña para poder añadir familias de teclados después, pero la v1 solo implementa la de su receptor.

## 2. Objetivos, no objetivos y antiobjetivos

**Objetivos**
1. Detección automática del modelo al conectar el receptor o el cable, usando la pregunta de identidad `0x05` y la tabla de códigos de 6 bytes.
2. Batería siempre visible en la barra de menús, con aviso cuando baje.
3. Edición de iluminación (efecto, brillo, velocidad, color, color por tecla), reposo, modo Mac, mapa de teclas y macros.
4. Copias de seguridad automáticas de toda la configuración del teclado y restauración.
5. Arquitectura con «familias de protocolo» para poder añadir otros teclados (Ajazz u otros) más adelante.

**No objetivos (v1)**
- Configurar por Bluetooth (macOS pierde paquetes y el teclado no se identifica por BT). Por Bluetooth, como mucho, mostrar la batería si macOS la expone.
- Teclados Ajazz u otras marcas (la arquitectura lo permite; no se implementan).
- Actualizar firmware del teclado o del receptor, emparejar receptores.
- App Store, notarización, distribución a terceros.
- El ratón «USB Gaming Mouse» (Holtek `04D9:FC7A`) que también está conectado.

**Antiobjetivos (fracaso aunque «funcione»)**
- **Dejar el teclado inservible.** Ninguna acción de la app puede requerir reinstalar firmware. Esto manda sobre cualquier comodidad.
- **Quitarle el teclado al sistema.** La app nunca abre el dispositivo en modo exclusivo; si la app falla, el teclado debe seguir escribiendo.
- **Teclas que se quedan pulsadas** por enviar comandos mientras el usuario escribe.
- **Gastar la batería del teclado** despertándolo con consultas constantes.
- Borrados de fábrica o escrituras que el usuario no haya pedido explícitamente.

## 3. Restricciones

- Mac del usuario: Apple silicon, **macOS 26.7.3**, **Xcode 27.2**, **Swift 6.4**. No hay certificados de firma instalados («0 valid identities»).
- Sin cuenta de desarrollador de pago; uso personal.
- Permiso de **Monitorización de entrada** casi seguro necesario (la interfaz de configuración comparte colección con el teclado). El permiso va ligado a la firma: con firma ad hoc hay que volver a concederlo tras cada recompilación.
- El protocolo no está probado en la unidad del usuario. Ningún comando se ha enviado todavía. Hay incógnitas abiertas (sección «Nueve incógnitas» del informe).
- Reglas de seguridad del informe (tabla «Leer por radio es seguro…»), que esta app adopta como requisitos, no como sugerencias.

## 4. Enfoques considerados

| Enfoque | Ventajas | Inconvenientes | Decisión |
|---|---|---|---|
| **A. App nueva en Swift + CoreHID, barra de menús + ventana de ajustes** | Nativa, ligera, aspecto de macOS; control total sobre las reglas de seguridad; base para mejoras | Hay que escribirla entera (aunque el protocolo ya está descifrado) | **Elegido por el usuario** |
| B. Adaptar aula-f75-hub (Python + hidapi, rama `port-macos`) | Ya funciona con este receptor en macOS (19/21 comprobaciones) | No es nativa; pensada para F75; heredar sus decisiones; más difícil de mejorar | Descartado: no cumple «nativo» |
| C. Tauri/Rust reutilizando lumen75 | Reaprovecha código de protocolo en Rust | Interfaz web dentro de una ventana, no nativa | Descartado por la misma razón |

aula-f75-hub, AULA HUB (hub.aulacn.com) y OpenKey se usan **como referencia del protocolo**, no como base de código.

## 5. Lo que decidió el usuario

- App nueva en Swift (enfoque A).
- Para su uso personal.
- Detección automática del modelo, sin elegirlo a mano.
- Debe permitir cambiar colores, macros y «todo», y mejorar el software oficial.
- **Hará una sesión de captura por cable en AULA HUB**, guiada paso a paso, con un cambio de cada tipo (ver 6.10), para confirmar cómo se guardan los ajustes en su teclado.

## 6. Diseño

### 6.1 Forma de la app

App de **barra de menús** (`MenuBarExtra`, sin icono en el Dock, `LSUIElement`) más una **ventana de ajustes** propia (`NSWindow` gestionada aparte, por las rarezas documentadas de `MenuBarExtra`). Interfaz en **español**. Arranque al iniciar sesión opcional con `SMAppService.mainApp`.

```
Barra de menús:  ⌨ 87%
 ├ AULA F99 Pro · receptor 2.4G · cargando ⚡
 ├ Luz: Ola · Brillo ▮▮▮▯      (solo informativo)
 ├ ─────────────
 ├ Abrir ajustes…
 ├ Abrir al iniciar sesión ✓
 └ Salir

Ventana de ajustes (pestañas):
 [Iluminación] [Teclas] [Macros] [Teclado] [Copias] [Diagnóstico]
```

*Decisión propia:* el menú de la barra solo **muestra** el efecto y el brillo leídos del bloque `0x44`; no los cambia. Todo cambio se hace en la ventana de ajustes, con «Aplicar». Así no hay escrituras desde un menú rápido y se respeta «nada se guarda sin Aplicar».

Estados que la barra debe distinguir: sin receptor · receptor sin teclado (teclado dormido o apagado) · teclado conectado por receptor · por cable · modelo desconocido (solo lectura) · sin permiso de Monitorización de entrada.

### 6.2 Arquitectura

Paquete Swift con tres productos:

- **`TeclaKit`** (biblioteca, sin interfaz):
  - `Transport`: abre el dispositivo **sin exclusividad**, envía informes, entrega informes de entrada. Implementación principal con **CoreHID** (`HIDDeviceManager`, `HIDDeviceClient`); IOKit (`IOHIDDeviceOpen` con `kIOHIDOptionsTypeNone`) solo si CoreHID no funciona en la prueba inicial.
  - `ProtocolFamily`: interfaz común para familias de teclados (cómo se reconoce por USB, cómo se identifica el modelo, qué comandos admite por cada canal). La v1 implementa dos:
    - **`AulaReceiver`**: receptor Compx `3554:FA09` (también acepta la variante en página `0xFF00`/uso 1 que lista AULA HUB). Paquetes de 20 bytes `13 | cmd | total | índice | (sub<<4)|len | datos[14] | suma`.
    - **`AulaWired`**: el mismo teclado por cable `258A:010C`, página `0xFF00`, informe de característica `0x06` de 520 bytes.
  - `ModelCatalog`: tabla de códigos de 6 bytes → modelo (F75, F87, F87 Pro en sus dos códigos, F99, F99 Pro, H108). Se comparan **los seis bytes**. Código desconocido → modo solo lectura.
  - `SafetyGate`: lista blanca de comandos por canal y por modelo. Todo envío pasa por aquí; lo que no está en la lista no sale, sin excepción ni opción para saltárselo.
  - `CommandQueue`: un comando en vuelo cada vez; tiempos del informe (pausas entre paquetes, esperas, reintentos); **antes de enviar, todas las teclas sueltas y ~0,4 s sin actividad** (comprobado con `CGEventSourceKeyState`).
  - Codificadores/decodificadores de cada bloque (batería, identidad, bloque de iluminación 128 B, colores por tecla 378 B, paletas 490 B, mapa de teclas 504 B/capa, macros 512 B).
  - `Backup`: guarda en disco todos los bloques leídos, con fecha, modelo y **canal** (receptor o cable), y además los **ajustes decodificados** (efecto, brillo, velocidad, colores, reposo, modo Mac, mapa de teclas, macros). *Decisión propia:* cuando el cable está conectado, la app hace también una copia por cable automáticamente. Restaurar nunca escribe un bloque bruto por un canal distinto del que se leyó: una copia por cable se puede restaurar tal cual por cable; una copia por receptor se restaura escribiendo solo sus ajustes decodificados sobre un bloque recién leído por cable (fase 3 en adelante).
- **`tecla`** (herramienta de línea de órdenes): `tecla detect`, `tecla battery`, `tecla backup`, `tecla dump <bloque>`. Sirve para diagnóstico y para probar cada fase antes de llevarla a la interfaz. Usa exactamente el mismo `SafetyGate`.
- **`Tecla`** (la app SwiftUI).

### 6.3 Detección automática

1. `HIDDeviceManager` vigila conexiones y desconexiones de: `3554:FA09` (receptor) y `258A:010C` (cable). Se queda con la colección de configuración (`0xFF02`/`0x02` en el receptor; `0xFF00` en cable).
2. Envía la pregunta de identidad (receptor: `13 05 01 00 … 19`; cable: `06 82 01 00 01 00 06`). Solo lectura.
3. Compara los 6 bytes con `ModelCatalog`. Si coincide → modelo conocido, se habilita lo que permita `SafetyGate` para ese modelo y canal. Si no hay respuesta → «teclado dormido». Si el código es desconocido → solo lectura y se muestra el código en Diagnóstico.

### 6.4 Batería

- Escuchar los avisos espontáneos `0x0A` (porcentaje en el primer byte de datos tras la cabecera, bit `0x10` del siguiente = cargando).
- Además, preguntar con `0x4A` al detectar el teclado y luego de forma espaciada (propuesta: cada 5 minutos, y nunca con teclas pulsadas). Interpretar `0x4A` como batería solo si el modelo es AULA conocido.
- Mostrar solo porcentaje y «cargando». No usar el nibble bajo («lleno»), que las fuentes no aclaran.
- Notificación del sistema al 20 % y al 10 % (`UNUserNotificationCenter`), una vez por descarga.

### 6.5 Reglas de seguridad (requisitos)

**«Leer por radio, escribir por cable.»**

Cada canal tiene **su propia numeración**: el mismo número significa cosas distintas por receptor y por cable. `SafetyGate` es una **lista blanca exacta** por canal; todo lo que no aparece aquí se rechaza.

**Receptor 2.4G (informe de salida `0x13`)**

| Permitido | Comandos |
|---|---|
| Identidad, batería | `0x05`, `0x4A` |
| Leer bloques (copias) | `0x41` (teclas), `0x42` (colores por tecla), `0x43` (macros), `0x44` (iluminación), `0x49` (paletas) |
| Luz en vivo (no se guarda) | `0x88` (≥ 5 ms entre paquetes) |
| Escrituras | **ninguna en la v1** |

Prohibidos explícitamente por receptor (con prueba automática): `0x01`, `0x02`, `0x03`, `0x04`, `0x06` (borrado de fábrica), `0x07`, `0x08`, `0x09`, `0x0A`, `0x0B`, `0x45`–`0x48`, `0x52`, `0x81`, `0x8E`, `0xFC`–`0xFE`; y cualquier SET_FEATURE en el informe `0x06` de `0xFF04`.

**Cable (informe de característica `0x06` en `0xFF00`, comando en el segundo byte)**

| Permitido | Comandos |
|---|---|
| Identidad, batería | `0x82`, `0x87` |
| Leer bloques (copias) | `0x83` (teclas), `0x84` (iluminación), `0x85` (macros), `0x86` (colores por tecla), `0x8A` (paletas) |
| Luz en vivo (no se guarda) | `0x08` (`06 08 00 00 01 00 7A 01 …`) |
| Escrituras (fases 3–4, solo si el formato está confirmado, ver 6.6) | `0x04` (iluminación), `0x0A` (paletas), `0x06` (colores por tecla), `0x03` (teclas), `0x05` (macros) |

Prohibidos explícitamente por cable (con prueba automática): `0x11` (borrado de fábrica), `0x81`, `0x88`, `0x89`, `0x8B`, `0x8E`, `0x91`, `0x9D`–`0xA2`. Y en cualquier canal, las secuencias de firmware SinoWealth (informe `0x05`: `05 75`, `05 C9 60`, `05 45 45 45 45 45`).

*Decisión propia:* la lista de prohibidos usa la numeración de cada canal; por eso `0x0A` y `0x08` están prohibidos por receptor pero permitidos por cable, donde significan «escribir paletas» y «luz en vivo».

Además:
- Antes de la **primera escritura** de cualquier tipo: copia de seguridad completa automática.
- Toda escritura parte de un bloque **leído por el mismo canal en la misma sesión**; solo se modifican los bytes necesarios; se comprueba la firma `5A A5`; se espera el acuse de cada paquete; se relee y compara al terminar.
- Nada se guarda en el teclado sin pulsar **«Aplicar»**. Los cambios de luz se previsualizan en vivo con `0x88` antes de aplicar.
- El reposo nunca se puede poner a 0 («nunca dormir»).
- El editor de teclas no permite asignar la función `07 00 00 04` (borrado al mantener pulsada).
- El código de `SafetyGate` tiene pruebas automáticas que demuestran que cada comando prohibido se rechaza.

### 6.6 Fases de entrega

| Fase | Contenido | Comandos nuevos | Requisito previo |
|---|---|---|---|
| 0 | Prueba de transporte: CoreHID abre el receptor sin exclusividad, recibe avisos `0x0A`, envía `0x05` y `0x4A`. Confirma el modelo real y si `data` lleva el `0x13`. Se hace con la CLI `tecla`. | `0x05`, `0x4A` | Aprobación del usuario para enviar esas dos lecturas |
| 1 | App de barra de menús: detección, batería, avisos, copia de seguridad completa, pestaña Diagnóstico | lecturas `0x41`–`0x44`, `0x49` | Fase 0 bien |
| 2 | Vista previa en vivo en la ventana de ajustes: mientras editas colores fijos o por tecla, el teclado los muestra durante unos segundos; al cerrar o parar, vuelve a su efecto guardado | `0x88` (receptor) / `0x08` (cable) | — |
| 3 | Guardar iluminación, colores por tecla, paletas, reposo, modo Mac **por cable**; restaurar copias | escrituras por cable `0x04`/`0x0A`/`0x06` | **Sesión de captura por cable** (6.10) con esas escrituras confirmadas |
| 4 | Mapa de teclas (capas, modo Win/Mac) y macros **por cable** | escrituras por cable `0x03`/`0x05` | Igual, con teclas y macros confirmadas |
| 5 | Perfiles guardados como archivos | — (reutiliza las escrituras de 3–4) | Fases 3–4 probadas |

**Regla de confirmación:** cada tipo de escritura se activa en la app solo si la sesión 6.10 la ha capturado del software oficial en el teclado del usuario y el codificador de `TeclaKit` reproduce **byte a byte** esa captura en sus pruebas. Lo que no esté confirmado queda desactivado (visible, con la explicación «pendiente de confirmar»), nunca se envía en el formato del F75 a ciegas.

*Decisión propia sobre la fase 2:* la luz en vivo es solo una **vista previa** mientras se edita, no un modo permanente. Mantener un color «en vivo» exigiría enviar tramas sin parar, lo que gasta la batería del teclado y se cortaría cada vez que escribes (la cola espera a que no haya teclas pulsadas). Los efectos animados del firmware (ola, respiración…) no se recrean en software: se eligen por nombre y se ven en el teclado tras «Aplicar» por cable.

### 6.7 Mejoras sobre el software oficial

*Decisiones propias, corregibles por el usuario:*

- Batería siempre visible y avisos de batería baja (el oficial no lo hace en Mac). Fase 1.
- Copias de seguridad automáticas y restauración. Fases 1 (copias) y 3 (restaurar).
- Vista previa en vivo antes de guardar. Fase 2.
- Etiquetas de teclas al estilo Mac (⌘ ⌥ ⌃) en el editor. Fase 4.
- Modo Mac: la opción aparece **preseleccionada** en la ventana, pero la app nunca la escribe sola; solo con «Aplicar».
- Seguridad: imposible enviar comandos peligrosos, cosa que el oficial sí permite.
- **Perfiles guardados como archivos** en el Mac (guardar/cargar una configuración completa): fase 5, después de que las escrituras por cable estén probadas.

### 6.8 Firma y permisos

- Firma ad hoc durante el desarrollo; documentar en el README que hay que volver a conceder Monitorización de entrada tras recompilar.
- Recomendación al usuario: añadir su Apple ID en Xcode (Ajustes → Cuentas) para tener un certificado «Apple Development» gratuito y una firma estable. Es una acción suya.
- Sin sandbox. Petición del permiso con `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)` y pantalla que explica cómo concederlo si falta.

### 6.9 Pruebas

- `TeclaKit` se prueba sin hardware con las tramas públicas del informe: sumas (`0x19`, `0x5E`, `0x58`), respuesta de identidad del F99 (`13 05 01 00 0A 03 00 00 00 00 A4 01 … CB`), batería (`… 02 5F 01 … C0` = 95 %, sin cargar; `… 02 64 10 … D4` = 100 %, cargando), avisos `0x0A`, reensamblado de ráfagas por índice, y todo el `SafetyGate`.
- Cada fase se comprueba en el teclado real con la CLI antes de pasar a la interfaz, con el usuario delante.

### 6.10 Sesión de captura por cable (la hace el usuario, guiado)

Momento: antes de empezar la fase 3. Se puede adelantar si el usuario quiere; no depende del código.

1. Teclado conectado **por cable**. Ninguna otra app usando el teclado (Tecla cerrada).
2. Chrome → `https://hub.aulacn.com/` → consola de DevTools → pegar el registro de solo observación del informe (sección «AULA HUB en Chrome…») **antes** de conectar.
3. Conectar el teclado en AULA HUB. Anotar la identidad y la lectura de bloques que hace el HUB al abrir.
4. Hacer, de uno en uno y apuntando la hora de cada uno, **un cambio de cada tipo**:
   - iluminación: cambiar el efecto y el brillo;
   - color por tecla: pintar una tecla de un color;
   - paleta / color de efecto (si el HUB lo ofrece);
   - reposo y modo Mac (si el HUB los ofrece);
   - mapa de teclas: reasignar una tecla poco usada;
   - macro: crear una macro corta y asignarla.
5. Deshacer cada cambio desde el propio HUB (también queda capturado).
6. Guardar la consola en un archivo y pasárselo a Claude.
7. Prohibido durante la sesión: botones de restablecer/fábrica, sección de firmware o versión.

Opcional, en la misma visita: repetir los pasos 2–3 con el **receptor** (sin hacer cambios) para confirmar el código de modelo y el formato de batería por radio.

## 7. Lo que queda para quien construya

- Estructura exacta de carpetas y si la app se empaqueta con un script desde SwiftPM o con un proyecto de Xcode.
- Elegir CoreHID o IOKit tras la fase 0.
- Diseño visual detallado de cada pestaña.
- Formato de los archivos de copia de seguridad y perfiles.
- Intervalo exacto de consulta de batería, dentro del criterio de no despertar el teclado sin necesidad.
