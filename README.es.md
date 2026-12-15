<p align="center">
  <img src="Tecla/Resources/AppIcon-1024.png" width="128" alt="Icono de Tecla">
</p>

<h1 align="center">Tecla</h1>

<p align="center">
  <b>Una app nativa de Mac para tu teclado.</b><br>
  Batería, iluminación y colores por tecla para los teclados AULA, desde la barra de menús.<br>
  También reconoce teclados de Logitech, Razer, Corsair, Redragon y más.
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/Klorenn/TeclaAPP?label=versi%C3%B3n&color=6f42c1" alt="Última versión"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-000000?logo=apple" alt="macOS 15 o superior">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/SwiftUI-nativa-0A84FF" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licencia-MIT-green" alt="Licencia MIT"></a>
</p>

<p align="center">
  <b>Español</b> · <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/capturas/personalizado.png" width="760" alt="Pintar teclas en «Personalizado»">
</p>

Tecla vive en la barra de menús. Reconoce el teclado que conectes. Con los teclados AULA te dice cuánta batería le queda y cuánto le falta para cargarse, y te deja cambiar la iluminación y pintar cada tecla de un color. Los teclados de otras marcas los reconoce por su nombre, y muestra su batería cuando macOS la da.

Para los teclados AULA es una alternativa al software oficial (AULA HUB): sin navegador, sin cuentas y sin red. Está hecha en Swift y SwiftUI.

> [!NOTE]
> **Proyecto no oficial.** No está afiliado a AULA, a Ajazz ni a ningún otro fabricante de teclados, ni cuenta con su apoyo. Las marcas son de sus dueños y aquí se usan solo para decir con qué teclados funciona. Úsala bajo tu responsabilidad.

## Windows y Linux (beta)

La versión de escritorio admite batería, luces, colores por tecla y copias del AULA F99 Pro.
Faltan la reasignación de teclas, las macros y la restauración de copias. **Aún no se ha probado
con teclados físicos en estos sistemas.** El resto de esta guía describe la app de Mac.

En Linux y Windows, Tecla detecta el teclado integrado de los portátiles Razer Blade que OpenRazer
ya trata como teclado del equipo (de 2016 a 2026, no solo los de 2020) y te permite elegirlo junto
al AULA. **Solo se pueden configurar las luces.** La interfaz que se abre es la de control, nunca
la de escritura. Cierra Synapse antes de empezar. Tecla puede leer el brillo, pero el teclado no
permite copiar el efecto y los colores anteriores. El mapa de teclas de los modelos por tecla sigue
siendo el aproximado de 2020.

| Modelo | ID USB | Iluminación |
|---|---|---|
| Blade 15 Advanced | 1532:0253 | Por tecla |
| Blade Pro 17 | 1532:0256 | Por tecla |
| Blade 15 Base (principios) | 1532:0255 | Una zona |
| Blade 15 Base (finales) | 1532:0268 | Una zona |
| Blade Stealth 13 (principios) | 1532:0252 | Una zona |
| Blade Stealth 13 (finales) | 1532:0259 | Una zona |
| Book 13 | 1532:026A | Una zona |

[Compila desde el código](desktop/README.md) o usa el instalador de una ejecución correcta del
flujo desktop. Windows puede mostrar un aviso de SmartScreen porque el instalador no está firmado.
Los paquetes .deb y .rpm instalan la regla de permisos. Para el AppImage usa el comando que
ofrece la ventana o sigue las [instrucciones de udev](desktop/linux/README.md). Para informar de
un problema, copia el diagnóstico en General, revísalo y adjúntalo junto con el modelo, la versión
del sistema y los pasos para reproducirlo.

## Qué hace

- **Reconoce el teclado solo**, por el receptor 2.4G o por el cable USB. Muestra el modelo y cómo está conectado.
  - Reconoce unos 70 modelos del catálogo oficial de AULA (110 identificadores: el cable y el receptor cuentan aparte); los que no puede manejar solo los nombra, sin abrirlos.
  - También nombra 91 modelos de Logitech G, Razer, Corsair, SteelSeries, HyperX, Redragon y Royal Kludge, y los teclados Keychron y Apple por su marca, sin abrirlos.
- **Batería, siempre con un tiempo:**
  - **Descargando:** «Quedan unas 53 h (aprox.)» desde el primer momento, con la duración del manual de cada modelo y según cómo tengas las luces. Cuando ve bajar la batería, usa lo que mide.
  - **Cargando:** «Lleno en unos 25 min (aprox.)» desde que enchufas, con una cuenta atrás. Aprende la velocidad de carga de cada modelo.
  - **Avisos:** al 20 % y al 10 %, y «Teclado cargado» cuando se llena.
  - Lleva un historial separado para cada teclado.
- **Iluminación** (por cable o por el receptor):
  - todos los efectos del teclado, con su brillo, velocidad y color, y una animación en pantalla de cómo se verán;
  - en «Personalizado», **pintas cada tecla**: haz clic o arrastra sobre el dibujo, borra, pinta todas o apaga todas;
  - «Aplicar» guarda en el teclado: por cable si está enchufado y, si no, por radio a través del receptor (**experimental**: todavía no se ha probado con un teclado real). La primera vez que se guarda por radio, Tecla lo pregunta antes.
- **Cambiar teclas** (por cable, solo la capa base; **experimental**: todavía no se ha probado con un teclado real):
  - **Todavía no está en la descarga:** cambiar teclas, las macros y restaurar una copia están en el código de `main`, pero **no** en la descarga actual (1.1.1). Llegarán en la 1.2, cuando se hayan probado con un teclado real.
  - haz clic en una tecla del dibujo y elige qué hace: otra tecla, un modificador, una tecla multimedia o un atajo, con los nombres del Mac (⌃ Control, ⌥ Option, ⌘ Command…);
  - las teclas cambiadas se ven en azul; «Restaurar esta tecla» y «Restaurar todas» vuelven a poner lo que hacía cada una al principio;
  - «Aplicar» hace antes una copia, cambia solo las teclas que cambiaste (la capa base se envía entera, con las demás teclas tal como se acaban de leer) y las vuelve a leer para comprobarlo. Fn no se cambia nunca. La primera vez, Tecla lo pregunta antes.
  - una tecla también puede ejecutar una de las macros del teclado, de 1 a 20 veces.
- **Macros** (solo por cable; **experimental**: todavía no se ha probado con un teclado real):
  - hasta 4 macros, cada una con un nombre de 1 a 8 caracteres y sus pasos (pulsar y soltar una tecla, con la espera tras cada uno en ms);
  - añade teclas de una lista o **grábalas** desde el teclado del Mac (Tecla solo escucha mientras «Grabar» está activo, y solo en su propia ventana);
  - por ahora las macros ocupan como mucho **126 bytes** en total, hasta que un teclado real muestre que el resto de su memoria de macros se puede usar sin riesgo;
  - solo se puede quitar la última macro, y no mientras una tecla la use. «Aplicar» hace antes una copia y vuelve a leer las macros para comprobarlo. La primera vez, Tecla lo pregunta antes.
- **Idiomas:** English, Español, Português, 简体中文 y 日本語.
- **Apariencia:** Sistema, Claro u Oscuro.
- El idioma y la apariencia se eligen la primera vez que abres la app, y se pueden cambiar después en Ajustes › General.
- **Copias de seguridad** de la configuración del teclado: automáticas por el receptor, y antes de cada guardado. Nunca se borran.
- **Restaurar** las teclas y las macros de una copia por cable («Restaurar…» en Copias; **experimental**: todavía no se ha probado con un teclado real). Dice cuántas teclas cambiarían, hace antes una copia y enumera las teclas que dejó como estaban. La iluminación no se restaura.
- **Diagnóstico:** muestra cada trama enviada (→) y recibida (←).

## Capturas

<table>
  <tr>
    <td align="center"><img src="docs/capturas/iluminacion-iso.png" width="420" alt="Iluminación, modo claro"><br><sub>Efectos animados en el dibujo del teclado</sub></td>
    <td align="center"><img src="docs/capturas/iluminacion-iso-oscuro.png" width="420" alt="Iluminación, modo oscuro"><br><sub>Modo oscuro</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/iluminacion-cable.png" width="420" alt="Guardar por cable"><br><sub>«Aplicar» guarda por cable, con copia y comprobación</sub></td>
    <td align="center"><img src="docs/capturas/iluminacion-ansi.png" width="420" alt="Distribución ANSI"><br><sub>Dibujo ANSI o ISO, con las letras de tu Mac</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/teclas.png" width="420" alt="Cambiar teclas"><br><sub>Cambiar una tecla por cable (experimental)</sub></td>
    <td align="center"><img src="docs/capturas/macros.png" width="420" alt="Editar una macro"><br><sub>Editar una macro por cable (experimental)</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/bateria-cargando.png" width="240" alt="Batería cargando"><br><sub>Cuenta atrás de la carga</sub></td>
    <td align="center"><img src="docs/capturas/bateria-descargando.png" width="240" alt="Batería descargando"><br><sub>Tiempo que le queda</sub></td>
  </tr>
</table>

## Instalar

> [!IMPORTANT]
> La descarga es la versión **1.1.1**. **No** incluye cambiar teclas, las macros ni restaurar una copia: eso solo está en el código de `main` (ver [Compilar](#compilar)) y llegará en la **1.2**, cuando se haya probado con un teclado real.

1. Descarga `Tecla.zip` de la [última versión](../../releases/latest), descomprímelo y arrastra **Tecla.app** a **Aplicaciones**.
2. La primera vez, abre la app con **clic derecho → Abrir**, porque no está notarizada por Apple. Si macOS no te deja, ejecuta:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Tecla.app
   ```
3. Concede **Monitorización de entrada** a Tecla en Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada. El menú tiene un botón que te lleva ahí.

Necesita **macOS 15** o superior.

## Teclados

Con los teclados AULA, Tecla hace todo. Los de otras marcas los reconoce y muestra su batería cuando macOS la da; su iluminación todavía no está.

### AULA

| Qué | Modelos |
|---|---|
| Reconoce el nombre (por IOKit, sin abrirlo) | Unos 70 modelos del catálogo de AULA (110 identificadores) |
| Lee modelo, batería e iluminación (receptor 2.4G y cable) | AULA F75, F87, F87 Pro, F99, F99 Pro, H108 |
| Guarda iluminación y pinta teclas (por cable; por el receptor, **experimental**) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Cambia teclas, solo la capa base (solo por cable; **experimental**, todavía sin probar con un teclado real) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Macros: hasta 4, 126 bytes por ahora (solo por cable; **experimental**, todavía sin probar con un teclado real) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Restaura teclas y macros de una copia (solo por cable; **experimental**, todavía sin probar con un teclado real) | AULA F75, F87, F87 Pro, F99, F99 Pro |

Está probada con un **AULA F99 Pro** y un **AULA F75** reales, salvo las filas marcadas como experimentales.

### Otras marcas

Tecla también reconoce teclados de otras marcas, sin abrirlos: Logitech G, Razer, Corsair, SteelSeries, HyperX, Keychron, Redragon, Royal Kludge, Apple, y Akko, Epomaker o MonsGeek cuando lo dice el nombre del producto. Cualquier otro teclado se ve con el nombre que le da macOS. Sin receptor ni cable AULA, la cabecera muestra el primero («Logitech G915 · Bluetooth»), e Información los lista todos.

| Qué | Teclados |
|---|---|
| Batería que da macOS (IORegistry, sin abrir nada) | Teclados Apple, y teclados Bluetooth que dan su batería a macOS |
| Batería por HID++ 2.0 de Logitech (solo lectura, experimental, **apagada por defecto**) | G915 y G915 TKL por cable y por su receptor LIGHTSPEED |
| Iluminación | Solo AULA, de momento |

La batería que da macOS no abre nada y está siempre encendida. La lectura HID++ de Logitech envía tramas al teclado, no se ha probado con hardware real y está apagada por defecto. Para encenderla, ejecuta esto y vuelve a abrir Tecla:

```
defaults write local.tecla.Tecla bateriaLogitechExperimental -bool YES
```

Detalles, las tramas HID++ que Tecla puede enviar y lo que encontró la investigación para cada marca: [`docs/otras-marcas.md`](docs/otras-marcas.md).

## Cómo funciona

### Partes

```mermaid
flowchart LR
    App["TeclaApp<br/>barra de menús y ventana"] --> Kit["TeclaKit<br/>lógica y pruebas"]
    CLI["tecla<br/>terminal"] --> Kit
    Kit --> Gate{"Puertas<br/>byte a byte"}
    Gate -- "informe 0x13 · 20 bytes" --> Rx["Receptor 2.4G<br/>3554:FA09"]
    Gate -- "feature 0x06 · 520 bytes" --> USB["Cable USB<br/>258A:010C"]
    Rx -.-> Kb[("Teclado AULA")]
    USB -.-> Kb
```

```
Tecla/
  Sources/TeclaKit/   la lógica, sin interfaz y probada
    Protocol/         tramas del receptor (informe 0x13 de 20 bytes)
    Cable/            tramas del cable (informe 0x06 de 520 bytes), escritura con comprobación
    Safety/           las puertas: solo pasan tramas con forma exacta
    Session/          conversación con el teclado (cola FIFO, tiempos, reintentos)
    Battery/          historial por teclado, estimaciones de carga y descarga, avisos
    Backup/           copias en ~/Library/Application Support/Tecla/Backups
    Catalog/          catálogo de modelos AULA y de teclados de otras marcas
    HIDPP/            batería HID++ 2.0 de Logitech, solo lectura, con su propia puerta
    Presentation/     textos, dibujo del teclado, simulador de efectos
    System/           IOKit: dispositivos HID, permiso, teclado en reposo
  Sources/TeclaApp/   la app SwiftUI (barra de menús y ventana de ajustes)
  Sources/tecla/      herramienta de terminal para pruebas
docs/                 protocolo, diseño, catálogo y capturas
```

### Cómo habla con el teclado

Tecla usa IOKit HID. Nunca abre un dispositivo en modo exclusivo, así que el teclado sigue escribiendo normal.

**Receptor 2.4G** (Compx, `3554:FA09`, interfaz de fabricante FF02/2): informes de salida y entrada 0x13 de 20 bytes con suma de comprobación.
- `0x05`: identidad (código de modelo y firmware).
- `0x4A`: batería.
- `0x41`–`0x49`: lectura de bloques (mapa de teclas, colores, macros, iluminación, paletas), para las copias y para guardar.
- `0x88`: vista previa de color en vivo, que nunca se guarda.
- El teclado también manda avisos `0x0A`; uno de ellos lleva la batería.
- Escrituras: `0x04` iluminación (10 trozos), `0x09` paletas (37 trozos) y `0x02` colores por tecla (37 trozos), las mismas tramas que envía el HUB oficial, en el mismo orden y al mismo ritmo (**experimental**); después Tecla vuelve a leer los bloques y los compara. **Nada más:** ni mapa de teclas (`0x01`) ni macros (`0x03`). El mapa de teclas solo se lee (`0x41`, capa 0) para saber qué tecla enciende cada color.

**Cable USB** (`258A:010C`, interfaz de fabricante FF00/1): *feature reports* 0x06 de 520 bytes. Cada orden es un SET seguido de un GET.
- Lecturas: `0x82` identidad, `0x87` batería, `0x84` iluminación, `0x8A` paleta, `0x83` mapa de teclas, `0x86` colores por tecla y `0x85` macros.
- Escrituras: `0x04` iluminación, `0x0A` paleta, `0x06` colores por tecla, `0x03` mapa de teclas, solo la capa base, y `0x05` macros (los dos **experimentales**; ver [docs/protocolo-cable-teclas-macros.md](docs/protocolo-cable-teclas-macros.md)). **Nada más.**

El protocolo está documentado en [docs/protocolo-cable-hub.md](docs/protocolo-cable-hub.md), [docs/protocolo-receptor-escritura.md](docs/protocolo-receptor-escritura.md) y [docs/colores-por-tecla.md](docs/colores-por-tecla.md). Se dedujo leyendo el software oficial y comprobándolo con teclados reales.

### Seguridad: cómo evita estropear el teclado

- **Puertas byte a byte:** `SafetyGate` (receptor) y `CableSafetyGate` (cable) solo dejan pasar tramas con una forma exacta y conocida. Cualquier otra se rechaza antes de llegar al teclado. No existe ninguna forma de escribir firmware, ni el mapa de teclas o las macros por el receptor.
- **Solo modelos identificados:** por cable o por el receptor, solo escribe en los modelos de la lista y solo después de identificarlos en esa misma conexión. Con los dos conectados, guarda por cable.
- **Copia, escritura y relectura.** Así es un guardado con «Aplicar»:

```mermaid
sequenceDiagram
    participant U as Tú
    participant T as Tecla
    participant K as Teclado
    U->>T: Aplicar
    T->>T: ¿estás escribiendo? Espera a que el teclado esté en reposo
    T->>K: lee la iluminación, la paleta y los colores
    K-->>T: bloques actuales
    T->>T: guarda una copia en Backups/
    T->>K: escribe solo lo que cambia
    T->>K: vuelve a leer
    K-->>T: bloques nuevos
    T->>T: compara byte a byte
    T-->>U: «Guardado y comprobado»
```

  Si algo no coincide, lo avisa y deja la copia; no restaura nada solo. Si no hay nada que cambiar, no envía nada.
- **Por radio (experimental, todavía sin probar con un teclado real), igual que el software oficial:** por el receptor, Tecla envía lo que envía el software oficial: los mismos trozos de 14 bytes, en el mismo orden, uno cada 50 ms y cada uno una sola vez. No espera las respuestas del teclado y nunca reenvía un trozo. Un bloque empezado se envía entero, salvo que falle el propio envío de un trozo (porque el receptor o el teclado ya no están, por ejemplo), que es también lo que para al software oficial. Después espera medio segundo, vuelve a leer y compara; si no coincide, avisa «no confirmado». Mientras guarda, la vista previa se para y no se envía nada más por el receptor; no escribas con el teclado durante esos segundos. Si sales de Tecla durante un guardado, no empieza ningún bloque nuevo y espera al que está saliendo antes de cerrarse.
- **Nunca mientras escribes:** espera a que el teclado esté en reposo antes de empezar un guardado. Bloq Mayús no cuenta como tecla pulsada.
- **Sin red:** nada sale del Mac.

### Batería

- Con el **receptor**, el % llega en vivo.
- Por **cable**, el firmware deja el % y el estado de carga congelados en el valor del momento en que lo enchufas. Solo vuelve a medir si lo desenchufas y lo enchufas otra vez. Por eso:
  - el tiempo de carga es una **cuenta atrás desde que enchufas**, con la velocidad de cada modelo: unos 4 min por cada 1 % en el F75 y unos 6 min en el F99 Pro;
  - cada vez que lo vuelves a enchufar, Tecla aprende la velocidad real.
- **El tiempo que queda** sale desde el principio con la duración del manual, ajustada a tus luces:
  - F99 Pro: unas 53 h con luces y 400 h sin luces;
  - F75: unas 17,5 h con luces y 266 h sin luces.

  Cuando la batería baja al menos un 5 % en seis horas, usa lo medido.

### Pintar teclas

El teclado guarda 126 colores, uno por **índice**, en tres planos (R, G y B, 378 bytes). Qué tecla es cada índice lo dice el propio teclado: Tecla lee su mapa de teclas (`0x83`) y traduce cada código HID a la tecla del dibujo.

- La fila de abajo se asigna **por posición**, porque el teclado tiene el orden de PC (Ctrl, Win, Alt) y el dibujo el de Mac (⌃ ⌥ ⌘).
- La barra invertida se resuelve según la distribución, ANSI o ISO.
- La distribución y las letras del dibujo salen de la configuración de teclado del Mac, y se pueden elegir a mano.

## Compilar

```sh
cd Tecla
swift build                 # app, TeclaKit y la herramienta `tecla`
swift test                  # pruebas
./scripts/bundle-app.sh     # crea build/Tecla.app
open build/Tecla.app
```

Lo que se compila desde `main` se llama **1.2.0**, para no confundirlo con la 1.1.1 publicada.

`bundle-app.sh` firma con el requisito estable `designated => identifier "local.tecla.Tecla"`, así el permiso de Monitorización de entrada sobrevive a las recompilaciones. No firmes otros programas con ese identificador: heredarían el permiso.

La herramienta de terminal:

```
tecla list               receptores y cables conectados (no abre nada)
tecla listen [segundos]  imprime cada trama 0x13 que llega; no envía nada
tecla detect             código de modelo y firmware
tecla battery            batería
tecla dump <bloque>      vuelca keymap, perKeyRGB, macros, lighting o palettes
tecla backup             copia todos los bloques
```

## Archivos que usa

Todo está en `~/Library/Application Support/Tecla/`:

| Archivo | Qué es |
|---|---|
| `Backups/` | Copias de la configuración; nunca se borran. |
| `Referencias/` | El mapa de teclas original de cada modelo de teclado (`keymap-0-<código del modelo>.bin`): la capa base tal como Tecla la leyó por primera vez, por cable o por el receptor; se escribe una vez y nunca se sobrescribe. Es el «Original» de cada tecla en Teclas, lo que vuelven a poner «Restaurar esta tecla» y «Restaurar todas», y qué tecla enciende cada color. Para reiniciarlo: cierra Tecla, borra el archivo y vuelve a conectar el teclado. |
| `bateria.json` | Historial de batería por teclado y velocidades de carga aprendidas. |
| `estado.txt` | Estado actual en texto, útil para diagnosticar. |

Más detalles técnicos en [Tecla/README.md](Tecla/README.md).

## Licencia

[MIT](LICENSE).
