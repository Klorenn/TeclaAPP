# Tecla

App de barra de menús para teclados AULA con receptor 2.4G Compx (3554:FA09). Muestra el modelo y la batería, avisa cuando baja al 20 % y al 10 %, y guarda una copia de la configuración del teclado cuando se conecta, si la última tiene más de 24 h.

## Compilar y abrir

```sh
cd Tecla
swift build            # compila todo (app, CLI `tecla` y TeclaKit)
swift test             # pruebas
./scripts/bundle-app.sh   # crea build/Tecla.app (firma ad hoc)
open build/Tecla.app
```

## Permiso de Monitorización de entrada

El receptor comparte dispositivo con colecciones de teclado, así que macOS exige el permiso **Monitorización de entrada** para abrirlo. Al primer arranque la app lo pide; si no, concédelo en Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada (el menú tiene un botón «Abrir Ajustes de privacidad»). Después, desenchufa y vuelve a enchufar el receptor: la app no reintenta sola.

**Aviso sobre la firma ad hoc:** cada recompilación cambia la firma ad hoc, y macOS pierde el permiso concedido a la versión anterior (hay que quitar la entrada «Tecla» de la lista y volver a concederlo). Para evitarlo, firma con un certificado estable: en Xcode, añade tu Apple ID (Ajustes → Cuentas), crea un certificado «Apple Development» y cambia en `scripts/bundle-app.sh` el `codesign --sign -` por `codesign --sign "Apple Development: tu nombre (ID)"`.

## Lo que la app nunca envía

- Nada mientras estás escribiendo (espera a que el teclado esté en reposo).
- Nada que `SafetyGate` no permita: solo lecturas (0x05, 0x4A y lectura de bloques) y, desde la ventana de ajustes, la vista previa de color 0x88, que nunca se guarda.
- Nunca escribe ajustes: ni teclas, ni luces, ni macros; ningún comando de firmware o de actualización.
- Con modelos desconocidos, solo identificación: no se lee nada más.
- Por el cable USB no abre ni envía nada.
- Nunca registra ni muestra las teclas pulsadas (el transporte las descarta).
- Nada sale del Mac: no hay red.
- Con el teclado dormido no consulta en bucle: reintenta solo cuando llega tráfico espontáneo o cada 10 min.

Las copias se guardan en `~/Library/Application Support/Tecla/Backups/` y nunca se borran.
