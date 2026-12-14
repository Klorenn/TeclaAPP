# Tecla para Windows y Linux: diseño

Fecha: 2026-12-13. Pedido del usuario: «sácate una app para Windows también, para que tenga doble
soporte, y Linux».

## Qué se quiere y por qué

Tecla hoy es solo para Mac. Se quiere la misma app en Windows y en Linux para que quien tenga un
teclado AULA la pueda usar en cualquiera de los tres sistemas. En Linux no existe nada oficial; en
Windows existe el programa del fabricante, y Tecla es la alternativa abierta y liviana.

## Metas

- Un instalador para Windows (`.exe`) y paquetes para Linux (`.deb`, `.rpm`, AppImage), creados
  por GitHub Actions desde este repositorio.
- Lo mismo que hace la versión publicada del Mac (1.1.1): reconocer el teclado por cable y por el
  receptor 2.4G, batería, iluminación, colores por tecla, copias de seguridad, cinco idiomas,
  aviso de batería baja, icono en la bandeja del sistema, arranque con la sesión.
- **Un solo núcleo.** Las tramas, las compuertas de seguridad y la lógica de guardado son las
  mismas del Mac, con las mismas pruebas. No se reescribe el protocolo en otro lenguaje.
- La app del Mac no cambia de comportamiento.

## Lo que no entra en esta primera versión

- Teclas, macros y restaurar (plan 2). Siguen sin probarse en un teclado real ni siquiera en el
  Mac; llegan a Windows y Linux junto con la 1.2, cuando esa prueba exista.
- La batería Logitech HID++ experimental y la batería de otros teclados reconocidos (en el Mac sale
  del registro del sistema). Los demás teclados se reconocen por su nombre, sin abrirlos.
- Vista previa animada de los efectos en pantalla y luz en vivo sobre el teclado mientras se edita.
- Firma de código en Windows (hace falta un certificado de pago): el instalador mostrará el aviso
  de SmartScreen.
- Actualizaciones automáticas.

## Lo que haría de esto un fracaso

- Un comando distinto al del Mac llegando al teclado. Por eso el núcleo es el mismo código.
- Quitarle el teclado al sistema: nunca se abre en modo exclusivo.
- Enviar algo mientras la persona escribe (teclas que se quedan pulsadas).
- Publicarlo como estable sin haberlo probado nadie con un teclado real en esos sistemas.

## Restricción que manda

En este equipo no hay Windows ni Linux con un teclado AULA. Se puede compilar y probar en ambos
(GitHub Actions; Linux además en Docker), ver la app funcionando con un teclado simulado, y probar
el transporte de Linux contra un teclado virtual del kernel (`uhid`) si el ejecutor lo permite. No
se puede probar con el teclado de verdad. Por eso: se entrega como **beta**, las compuertas de
siempre siguen (copia antes de escribir, relectura después, confirmación del primer guardado), y
la publicación la decide el usuario.

## Caminos considerados

1. **Núcleo Swift compartido + ventana web en una carcasa Tauri (elegido).** `TeclaKit` y el
   `AppModel` del Mac se compilan también en Linux y Windows (Swift 6.4 existe para los tres). El
   acceso al teclado usa hidapi, la biblioteca estándar para HID en esos sistemas. La ventana es
   HTML/CSS/JS dentro de Tauri, que da instaladores, bandeja y arranque con la sesión. Costo: dos
   herramientas de compilación en CI (Swift y Rust) y, en Windows, llevar las DLL de Swift (unos
   60 MB más).
2. **Reescribir el núcleo en Rust.** Un solo binario pequeño, pero duplica 8.000 líneas de
   protocolo y 12.000 de pruebas, justo en la parte donde un error llega al teclado, y cada cambio
   futuro habría que hacerlo dos veces. Descartado.
3. **Interfaz nativa por sistema (GTK en Linux, Win32/WinUI en Windows) escrita en Swift.** Tres
   interfaces que mantener, y dos que no se pueden ver desde este equipo. Descartado.
4. **Página web con WebHID.** Sin instalar nada, pero no hay bandeja, ni batería en segundo plano,
   ni Firefox. No es «una app». Descartado.

La ventana web además se puede revisar en un navegador de este equipo con un teclado simulado, y
en CI se le sacan capturas en Windows y Linux reales.

## Arquitectura

```
Tecla/                         paquete SwiftPM (macOS, Linux, Windows)
  Sources/TeclaKit/            núcleo compartido
    System/                    IOKit: solo macOS (#if canImport(IOKit))
    Portable/                  hidapi, espera de teclado quieto, carpetas de datos: Linux y Windows
    Simulation/                teclado simulado (modo demostración y pruebas)
  Sources/CHidapi/             hidapi (C), vendorizado; backends windows y linux/hidraw
  Sources/TeclaApp/            app del Mac (SwiftUI) + AppModel compartido + puente
    Bridge/                    puente JSON por entrada/salida estándar alrededor de AppModel
  Sources/tecla-uhid/          (solo Linux) teclado virtual por /dev/uhid para la prueba de CI
desktop/                       app de Windows y Linux
  src/                         ventana: HTML, CSS y JS sin dependencias
  src-tauri/                   carcasa Tauri 2 (Rust): bandeja, proceso del núcleo, instaladores
.github/workflows/desktop.yml  compila, prueba y empaqueta en ubuntu-22.04 y windows-latest
```

- En Linux y Windows el ejecutable del objetivo `TeclaApp` es el **núcleo** (`tecla-core`): no
  tiene ventana; arranca `AppModel` y habla por el puente. En el Mac el mismo ejecutable abre la
  app de siempre, salvo que se lance con `--puente` (para desarrollo y pruebas).
- Las vistas SwiftUI quedan dentro de `#if canImport(SwiftUI)`. `AppModel` no se mueve ni cambia
  de acceso; lo que lo ata al Mac (monitor IOKit, permiso de Monitorización de entrada,
  notificaciones, preferencias) pasa por tipos con el mismo nombre y una implementación por
  sistema.
- La carcasa lanza el núcleo, reenvía mensajes entre la ventana y el núcleo, mantiene la bandeja y
  muestra las notificaciones. No conoce el protocolo del teclado.

### Acceso al teclado (Linux y Windows)

- hidapi 0.15 vendorizado como objetivo C (`windows/hid.c`, `linux/hid.c` sobre hidraw). Nunca
  exclusivo: hidraw no lo es y hidapi en Windows abre compartido.
- `HidapiCableTransport: CableTransport`: `hid_send_feature_report` / `hid_get_feature_report` con
  la trama de 520 bytes, 0x06 primero; pasa antes por `CableSafetyGate.checkShape`; 3 s de espera.
- `HidapiReceiverTransport: HIDTransport`: `hid_write` de 20 bytes con 0x13 primero; un hilo lee
  con `hid_read_timeout` y entrega solo informes 0x13 normalizados a 20 bytes.
- `HidapiDeviceMonitor`: enumera cada 2 s (hidapi no avisa de conexiones), clasifica con los
  mismos `DeviceMatching.criteria` del Mac (VID, PID, página y uso de cada colección) y emite los
  mismos `DeviceEvent`. Solo abre la interfaz del receptor y la 0xFF00/1 del cable.
- Sin permiso (Linux sin la regla udev): `openFailed` con «no permitido», y la ventana explica
  cómo instalar la regla. Los paquetes `.deb` y `.rpm` la instalan solos.

### Teclado quieto

Mismo contrato `KeyIdleProvider`, y la misma regla que en el Mac: no se envía nada con una tecla
pulsada ni antes de 400 ms desde la última tecla. Donde eso no se puede saber, no se envía.

- **Windows:** teclas pulsadas con `GetAsyncKeyState` y tiempo desde la última tecla con Raw Input
  (solo teclado, sin leer qué tecla es; si no se puede registrar, `GetLastInputInfo`, que también
  cuenta el ratón).
- **Linux con X11** (hay `DISPLAY`, no hay `WAYLAND_DISPLAY` y `XDG_SESSION_TYPE` no es `wayland`):
  teclas pulsadas con `XQueryKeymap` y tiempo sin actividad con XScreenSaver (cuenta también el
  ratón). Las dos bibliotecas se cargan con `dlopen`.
- **Linux con Wayland, o sin nada de lo anterior:** el sistema no deja saber si se escribe en otra
  aplicación. Tecla solo le habla al teclado mientras su ventana está delante (`windowFocus`), que es
  cuando ve ella misma cada tecla (`keyActivity`). Con la ventana detrás u oculta no se envía nada:
  la batería no se refresca en segundo plano y el aviso de batería baja solo puede saltar con la
  ventana delante.

Decisión del 2026-12-13, tras la revisión: se descartan Mutter y `org.freedesktop.ScreenSaver`. El
segundo no es fiable (unas implementaciones responden en segundos y otras en milisegundos, y con
Wayland puede responder siempre 0) y ninguno de los dos ve una tecla mantenida. Cuesta refresco en
segundo plano en Wayland; a cambio, Tecla nunca envía a ciegas. Queda como mejora posible el
protocolo `ext-idle-notify` de Wayland.

### Puente (núcleo ↔ carcasa)

Un objeto JSON por línea. El núcleo escribe en su salida estándar y lee de su entrada.

- Del núcleo: `state` (foto completa del estado, con los textos ya traducidos, cada vez que
  cambia), `reply` (respuesta a un pedido, por `id`), `notify` (título y texto de un aviso).
- Hacia el núcleo: `hello`, `setLanguage`, `setAppearance`, `saveLighting`, `confirmSave`,
  `cancelConfirm`, `backupNow`, `recheck`, `keyActivity`, `quit`.
- La foto incluye: conexión (título, detalle), teclado (modelo, código, distribución con la
  geometría de las teclas), batería (nivel, cargando, textos), iluminación guardada, lista de
  efectos con lo que admite cada uno, colores por tecla, por dónde se guarda y si se puede, si
  hace falta confirmar y con qué texto, resultado del último guardado, otros teclados reconocidos,
  copias, texto de diagnóstico, idioma, apariencia, versión y la tabla de textos del idioma.
- El guardado sigue el mismo camino que el botón del Mac: mismos métodos de `AppModel`, misma
  confirmación del primer guardado por cada vía.

### Ventana

Secciones: Teclado (estado, batería, otros teclados), Iluminación (efecto, brillo, velocidad,
color, colores por tecla sobre el dibujo del teclado, guardar), Copias, General (idioma,
apariencia, arrancar con la sesión, diagnóstico, versión). Claro y oscuro. Textos por la misma
tabla de traducciones del núcleo; una prueba comprueba que cada texto de la ventana existe en las
cinco lenguas.

### Datos en disco

Linux: `$XDG_DATA_HOME/Tecla` (por defecto `~/.local/share/Tecla`). Windows: `%APPDATA%\Tecla`.
Mismo contenido que en el Mac (copias, historial de batería, `estado.txt`), más `ajustes.json`
(idioma, apariencia).

## Pruebas

- Las pruebas actuales de `TeclaKit` y las de lógica de `TeclaApp` corren en Linux (Docker y CI)
  y en Windows (CI), además del Mac.
- Teclado simulado: el puente completo contra él, en los tres sistemas.
- Linux en CI: teclado virtual `uhid` + hidapi + monitor + lectura y guardado de iluminación de
  punta a punta. Si el ejecutor no tiene `uhid`, la prueba se salta y se dice.
- Capturas de la app instalada en Windows y Linux reales (CI), con el teclado simulado.
- Lo que queda sin probar se escribe en el README y en el aviso de la versión: nadie la ha usado
  aún con un teclado real en Windows ni en Linux.

## Decisiones tomadas sin preguntar

El usuario pidió el resultado y que no se le pregunte en el camino. Elegí yo: Tauri con ventana
web, núcleo Swift compartido, alcance igual a la 1.1.1, nombre de carpeta `desktop/`, beta hasta
que haya una prueba con teclado real.
