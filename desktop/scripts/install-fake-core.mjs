#!/usr/bin/env node
// Instala el núcleo falso como sidecar de desarrollo (macOS y Linux):
//   node scripts/install-fake-core.mjs        (o: pnpm fake-core)
// Copia scripts/fake-core.mjs a src-tauri/binaries/tecla-core-<triple del host>, ejecutable.
// Necesita `node` en el PATH al ejecutarse. La carpeta binaries/ no va al repositorio.
import { execFileSync } from "node:child_process";
import { copyFileSync, chmodSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

if (process.platform === "win32") {
  console.error("En Windows el sidecar tiene que ser un .exe: usa el tecla-core de verdad en modo --demo.");
  process.exit(1);
}
const here = dirname(fileURLToPath(import.meta.url));
const triple = execFileSync("rustc", ["--print", "host-tuple"], { encoding: "utf8" }).trim();
const dir = join(here, "..", "src-tauri", "binaries");
const dest = join(dir, `tecla-core-${triple}`);
mkdirSync(dir, { recursive: true });
copyFileSync(join(here, "fake-core.mjs"), dest);
chmodSync(dest, 0o755);
console.log(`núcleo falso instalado en src-tauri/binaries/tecla-core-${triple}`);
