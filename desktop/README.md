# Tecla en Windows y Linux

La ventana Tauri arranca el núcleo Swift como proceso aparte. Ambos se comunican por el
[puente](PUENTE.md). Esta beta usa dispositivos simulados en las pruebas. Falta validar las
operaciones con teclados físicos en ambos sistemas.

## Compilar

En el sistema de destino instala Swift 6.4, Rust estable, Node 22, pnpm 12 y los requisitos de
Tauri 2. Windows necesita las herramientas de compilación de Visual Studio con C++ y WebView2.
Linux necesita los paquetes de desarrollo de libudev, WebKitGTK 4.1, OpenSSL, libxdo,
Ayatana AppIndicator y librsvg. [El flujo de compilación](../.github/workflows/desktop.yml)
incluye la lista para Ubuntu 22.04.

Desde esta carpeta ejecuta:

```sh
pnpm install --frozen-lockfile
pnpm core
node scripts/check-strings.mjs
cargo test --locked --manifest-path src-tauri/Cargo.toml
```

En Windows usa PowerShell con las herramientas de Visual Studio y el runtime de Swift en PATH:

```powershell
pnpm tauri build --bundles nsis --config src-tauri/binaries/runtime.json
```

En Linux instala también rpm y ejecuta:

```sh
pnpm tauri build --bundles deb,rpm,appimage
```

Los instaladores quedan en `src-tauri/target/release/bundle`. En Linux el AppImage necesita la
[regla udev](linux/README.md) para guardar cambios. La ventana ofrece el comando para instalarla.

## Probar sin conectar un teclado

Cierra Tecla desde la bandeja antes de cambiar de modo. Para abrir el teclado simulado usa
`TECLA_DEMO=ambos tecla` en Linux. En PowerShell establece `$env:TECLA_DEMO="ambos"` antes de
ejecutar `& "$env:LOCALAPPDATA\Tecla\tecla.exe"`. Las opciones son `1` (AULA), `blade` (una
zona), `blade-rgb` (por tecla) y `ambos` (selector). Sin la variable se usa el teclado real.
Para informar de un problema, en General copia el diagnóstico y revisa su contenido antes de
añadirlo al informe junto con el modelo, la versión de Windows o Linux y los pasos seguidos.
