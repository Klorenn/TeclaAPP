#!/usr/bin/env node
// Instala el núcleo falso como sidecar (desarrollo y CI; nunca para publicar):
//   node scripts/install-fake-core.mjs        (o: pnpm fake-core)
// Deja src-tauri/binaries/tecla-core-<triple del host>, que es lo que `bundle.externalBin`
// (binaries/tecla-core) espera. Es el único sitio donde se elige el núcleo falso: la tarea del
// núcleo de verdad cambia este paso por el suyo (ver scripts/README.md).
// - macOS y Linux: una copia ejecutable de scripts/fake-core.mjs (lleva `#!/usr/bin/env node`).
// - Windows: el sidecar tiene que ser un .exe; se compila scripts/fake-core-launcher, que lleva
//   fake-core.mjs dentro y lo ejecuta con el `node` del PATH.
// En los dos casos hace falta `node` en el PATH al ejecutar la app. La carpeta binaries/ no va al
// repositorio.
import { execFileSync } from "node:child_process";
import { copyFileSync, chmodSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const triple = execFileSync("rustc", ["--print", "host-tuple"], { encoding: "utf8" }).trim();
const dir = join(here, "..", "src-tauri", "binaries");
mkdirSync(dir, { recursive: true });

if (process.platform === "win32") {
  const crate = join(here, "fake-core-launcher");
  execFileSync("cargo", ["build", "--release", "--locked", "--manifest-path", join(crate, "Cargo.toml")], { stdio: "inherit" });
  const dest = join(dir, `tecla-core-${triple}.exe`);
  copyFileSync(join(crate, "target", "release", "fake-core-launcher.exe"), dest);
  console.log(`núcleo falso instalado en src-tauri/binaries/tecla-core-${triple}.exe`);
} else {
  const dest = join(dir, `tecla-core-${triple}`);
  copyFileSync(join(here, "fake-core.mjs"), dest);
  chmodSync(dest, 0o755);
  console.log(`núcleo falso instalado en src-tauri/binaries/tecla-core-${triple}`);
}
