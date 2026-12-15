# Compilación y pruebas de escritorio

Sigue [las instrucciones de compilación](../README.md).

- `pnpm core` ejecuta `install-core.mjs`. Compila TeclaApp en modo release y la copia como
  `src-tauri/binaries/tecla-core-<triple>` con la extensión del sistema. En Linux se enlaza
  el runtime de Swift estáticamente. La CI compila en un contenedor y pasa al script la
  carpeta con el ejecutable. En Windows se copian las DLL de la carpeta de swiftCore.dll y se
  genera la lista de recursos que se pasa a Tauri para incluirlas junto al ejecutable.
- `pnpm fake-core` sustituye el núcleo local por `fake-core.mjs` para trabajar en la carcasa.
  En Windows usa `fake-core-launcher`. Requiere Node al ejecutar la app. Vuelve a ejecutar
  `pnpm core` antes de empaquetar.
- `check-strings.mjs` comprueba las traducciones de la ventana.
- `ci-check-demos.mjs` prueba las cuatro demostraciones del núcleo instalado, incluida la
  selección del integrado cuando también hay un AULA. En Windows quita Swift de PATH para
  comprobar que el instalador incluya las DLL necesarias.
- Los scripts `ci-screenshot-*` abren la app instalada en modo simulación y esperan el título,
  un mensaje de estado y una pantalla pintada. Hay que revisar el contenido de las capturas.
  La CI guarda los instaladores y las capturas durante siete días junto a `LEEME-prueba.txt`.
