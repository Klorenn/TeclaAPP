# Tecla

App de barra de menús para teclados. Los de otras marcas solo los reconoce (ver `../docs/otras-marcas.md`). Con los AULA, por el receptor 2.4G Compx (3554:FA09) o por el cable USB, muestra el modelo y la batería, avisa cuando baja al 20 % y al 10 % y cuando termina de cargar, y guarda una copia de la configuración del teclado al conectar el receptor, si la última copia del receptor tiene más de 24 h. Por el cable, en los modelos de la lista, cambia la iluminación y pinta los colores de cada tecla.

## Compilar y abrir

```sh
cd Tecla
swift build            # compila todo (app, CLI `tecla` y TeclaKit)
swift test             # pruebas
./scripts/bundle-app.sh   # crea build/Tecla.app (firma con identificador estable, ver abajo)
open build/Tecla.app
```

## Permiso de Monitorización de entrada

El receptor y la interfaz de control del cable comparten dispositivo con colecciones de teclado, así que macOS exige el permiso **Monitorización de entrada** para abrirlos. Al primer arranque la app lo pide; si no, concédelo en Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada (el menú tiene un botón «Abrir Ajustes de privacidad»). La app lo vuelve a comprobar al activarse y al abrir el menú, y entonces abre lo que antes no pudo.

**Firma:** `scripts/bundle-app.sh` firma con el requisito designado estable `designated => identifier "local.tecla.Tecla"`, en vez del hash de cada compilación. Así el permiso sobrevive a las recompilaciones. La contrapartida: cualquier binario firmado con ese identificador hereda el permiso (y con él, la capacidad de leer el teclado), así que no firmes otros programas con `local.tecla.Tecla`.

## Lo que la app envía, y lo que nunca envía

Cada trama pasa por una puerta que solo deja pasar formas exactas, byte a byte: `SafetyGate` en el receptor y `CableSafetyGate` en el cable.

- **Receptor:** solo lecturas (0x05 identificación, 0x4A batería y lectura de bloques) y, desde la ventana de ajustes, la vista previa de color 0x88, que nunca se guarda. Por el receptor no escribe nada.
- **Cable, lecturas:** 0x82 (identificación), 0x87 (batería, solo después de identificar un modelo del catálogo), 0x84 (iluminación), 0x8A (paleta), 0x83 (mapa de teclas, solo la capa 0) y 0x86 (colores por tecla).
- **Cable, escrituras:** solo 0x04 (iluminación), 0x0A (paleta) y 0x06 (colores por tecla); solo para los modelos de la lista (AULA F75, F87, F87 Pro, F99 y F99 Pro); solo al pulsar «Aplicar»; siempre con una copia de lo que había antes y releyendo después para comprobar que quedó lo que se escribió. Si el teclado ya tenía lo pedido, no envía nada ni hace copia.
- Nunca escribe teclas, mapas ni macros, ni ningún comando de firmware o de actualización.
- Nada mientras estás escribiendo: espera a que el teclado esté en reposo antes de empezar. Un guardado ya empezado no se para a medias por escribir.
- Modelos desconocidos (por el receptor o por el cable): solo identificación, no se lee nada más.
- Otros teclados AULA solo se reconocen por sus propiedades de IOKit: nunca se abren.
- Nunca registra ni muestra las teclas pulsadas (el transporte las descarta).
- Nada sale del Mac: no hay red.
- Con el teclado dormido no consulta en bucle: reintenta solo cuando llega tráfico espontáneo o cada 10 min.

Las copias se guardan en `~/Library/Application Support/Tecla/Backups/` (las del receptor y las de antes de cada guardado por cable) y nunca se borran. El historial de batería está en `~/Library/Application Support/Tecla/bateria.json` y el estado actual en `estado.txt`, en la misma carpeta.
