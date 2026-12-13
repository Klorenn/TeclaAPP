# Tecla

App de barra de menús para teclados. Los de otras marcas solo los reconoce (ver `../docs/otras-marcas.md`). Con los AULA, por el receptor 2.4G Compx (3554:FA09) o por el cable USB, muestra el modelo y la batería, avisa cuando baja al 20 % y al 10 % y cuando termina de cargar, y guarda una copia de la configuración del teclado al conectar el receptor, si la última copia del receptor tiene más de 24 h. En los modelos de la lista cambia la iluminación y pinta los colores de cada tecla, por el cable o (de forma experimental) por el receptor. Solo por el cable, y también de forma **experimental** (todavía sin probar con un teclado real), cambia teclas de la capa base, edita las macros y restaura unas y otras desde una copia.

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

- **Receptor, lecturas:** 0x05 (identificación), 0x4A (batería) y lectura de bloques (0x41–0x49) y, desde la ventana de ajustes, la vista previa de color 0x88, que nunca se guarda.
- **Receptor, escrituras** (**experimental**, todavía sin probar con un teclado real): solo 0x04 (iluminación), 0x09 (paletas) y 0x02 (colores por tecla), las mismas tramas que envía el software oficial; solo para los modelos de la lista y solo al pulsar «Aplicar», con la misma copia antes y relectura después que por el cable. Por el receptor nunca escribe el mapa de teclas ni las macros.
- **Cable, lecturas:** 0x82 (identificación), 0x87 (batería, solo después de identificar un modelo del catálogo), 0x84 (iluminación), 0x8A (paleta), 0x83 (mapa de teclas, solo la capa 0), 0x86 (colores por tecla) y 0x85 (macros). En los modelos de la lista, 0x85 se lee sola una vez por conexión; si falla 3 veces, no se vuelve a intentar hasta la siguiente conexión, y el error solo se ve en «Macros».
- **Cable, escrituras:** 0x04 (iluminación), 0x0A (paleta) y 0x06 (colores por tecla); y, **experimentales y todavía sin probar con un teclado real**, 0x03 (mapa de teclas, solo la capa 0) y 0x05 (macros), desde «Teclas», «Macros» y «Restaurar…» en «Copias». Solo para los modelos de la lista (AULA F75, F87, F87 Pro, F99 y F99 Pro); solo al pulsar «Aplicar» o «Restaurar» (la primera vez que se guardan teclas, macros o se restaura una copia, Tecla pregunta antes); siempre con una copia de lo que había antes y releyendo después para comprobar que quedó lo que se escribió. Si el teclado ya tenía lo pedido, no envía nada ni hace copia. Al cambiar teclas, la capa 0 se envía entera, con las demás teclas tal como se acaban de leer; Fn y las posiciones vacías del mapa original nunca se cambian.
- Nunca escribe el mapa de teclas ni las macros por el receptor, ni ningún comando de firmware o de actualización.
- Nada mientras estás escribiendo: espera a que el teclado esté en reposo antes de empezar. Un guardado ya empezado no se para a medias por escribir.
- Modelos desconocidos (por el receptor o por el cable): solo identificación, no se lee nada más.
- Otros teclados AULA solo se reconocen por sus propiedades de IOKit: nunca se abren.
- Nunca registra las teclas pulsadas (el transporte las descarta). La única vez que las muestra es con «Grabar» en «Macros»: mientras está activo, la ventana de Tecla muestra las teclas que pulsas, como pasos de la macro. Solo escucha dentro de la propia ventana de Tecla (nunca fuera de ella), se detiene con «Detener» o al dejar la ventana, y lo grabado no se envía a ninguna parte: solo llega al teclado si pulsas «Aplicar».
- Nada sale del Mac: no hay red.
- Con el teclado dormido no consulta en bucle: reintenta solo cuando llega tráfico espontáneo o cada 10 min.

Las copias se guardan en `~/Library/Application Support/Tecla/Backups/` (las del receptor y las de antes de cada guardado por cable) y nunca se borran. El historial de batería está en `~/Library/Application Support/Tecla/bateria.json` y el estado actual en `estado.txt`, en la misma carpeta. En `Referencias/`, también ahí, está el mapa de teclas original de cada modelo (la primera capa 0 que Tecla leyó, por cable o por el receptor; se escribe una vez y nunca se sobrescribe): para reiniciarlo, cierra Tecla, borra el archivo y vuelve a conectar el teclado.
