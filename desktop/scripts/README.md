# desktop/scripts

| Archivo | Para qué |
|---|---|
| `fake-core.mjs` | Núcleo falso (node): habla el protocolo de `desktop/PUENTE.md` sin tocar ningún dispositivo. Lo usan las pruebas de la carcasa (`cargo test`) y el desarrollo. |
| `fake-core-launcher/` | El núcleo falso como `.exe` (Windows exige un ejecutable de verdad como sidecar): lleva `fake-core.mjs` dentro y lo ejecuta con el `node` del PATH. |
| `install-fake-core.mjs` | **El único paso que elige el núcleo falso** (`pnpm fake-core`): deja el sidecar en `src-tauri/binaries/`. |
| `ci-screenshot-linux.sh`, `ci-screenshot-windows.ps1` | Solo CI: arrancan la app instalada y hacen la captura cuando ven tres señales: una ventana titulada «Tecla», la línea del `state` en el registro de la carcasa y la pantalla pintada (16 colores o más). No comprueban lo que muestra la ventana (la pantalla de carga o la de error también pasarían): eso se mira en la captura. |
| `LEEME-prueba.txt` | Va como `LEEME.txt` en los artefactos de CI: avisa de que son versiones de prueba con el núcleo falso. |
| `check-strings.mjs` | Comprueba que todos los textos de la ventana tengan traducción. |

## Cambiar al núcleo de verdad

`tauri.conf.json` tiene `bundle.externalBin: ["binaries/tecla-core"]`. Tauri busca el sidecar en
`src-tauri/binaries/` con el triple de destino añadido, y al instalar lo deja junto a `tecla`
(`tecla-core` / `tecla-core.exe`), que es donde la carcasa lo busca. La tarea del núcleo de verdad
escribe su propio paso (por ejemplo `scripts/install-core.mjs`) y en `.github/workflows/desktop.yml`
cambia `pnpm fake-core` por ese paso. Tiene que dejar:

- Linux x86-64: `src-tauri/binaries/tecla-core-x86_64-unknown-linux-gnu` (ejecutable).
- Windows x64: `src-tauri/binaries/tecla-core-x86_64-pc-windows-msvc.exe`.
- (Desarrollo en el Mac: `src-tauri/binaries/tecla-core-aarch64-apple-darwin`.)

En Windows, el `tecla-core.exe` de Swift necesita las DLL del runtime de Swift (`swiftCore.dll`,
`Foundation.dll` y las demás que lista `where.exe swiftCore.dll` en el trabajo `windows`, más las
que use el núcleo) junto al exe. `externalBin` solo copia el exe: las DLL se añaden con
`bundle.resources` en un archivo de configuración solo para Windows,
`src-tauri/tauri.windows.conf.json`, que Tauri combina con `tauri.conf.json` al compilar en Windows:

```json
{ "bundle": { "resources": { "binaries/windows/*.dll": "./" } } }
```

(los recursos con destino `./` quedan en la carpeta de instalación, junto a `tecla.exe` y
`tecla-core.exe`). El paso que instala el núcleo copia esas DLL a `src-tauri/binaries/windows/`.
En Linux el binario de Swift se enlaza con el runtime estático (`-static-stdlib`) o lleva sus `.so`
de la misma forma.
