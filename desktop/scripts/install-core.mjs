// Build the native Swift sidecar for a release bundle. CI may pass a cross-container
// build output directory on Linux to use the same Swift toolchain as the tests.
import { execFileSync } from "node:child_process";
import { chmodSync, copyFileSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const windows = process.platform === "win32";
if (!windows && process.platform !== "linux") throw Error("Solo para Windows o Linux");
const desktop = fileURLToPath(new URL("../", import.meta.url));
const cwd = resolve(desktop, "../Tecla");
const command = (name, ...args) => execFileSync(name, args, { cwd, encoding: "utf8" }).trim();
const triple = command("rustc", "--print", "host-tuple");
const dest = join(desktop, "src-tauri", "binaries");
mkdirSync(dest, { recursive: true });
const extension = windows ? ".exe" : "";
let build = process.argv[2];
if (!build) {
  const args = ["build", "-c", "release", "--product", "TeclaApp"];
  if (!windows) args.push("--static-swift-stdlib");
  execFileSync("swift", args, { cwd, stdio: "inherit" });
  build = command("swift", "build", "-c", "release", "--show-bin-path");
}
const sidecar = join(dest, "tecla-core-" + triple + extension);
copyFileSync(join(build, "TeclaApp" + extension), sidecar);
if (windows) {
  const runtime = dirname(command("where.exe", "swiftCore.dll").split(/\r?\n/)[0]);
  const resources = {};
  mkdirSync(join(dest, "windows"), { recursive: true });
  // Explicit destinations keep every DLL alongside the exe in NSIS, never nested.
  for (const file of readdirSync(runtime).filter(file => /\.dll$/i.test(file))) {
    copyFileSync(join(runtime, file), join(dest, "windows", file));
    resources["binaries/windows/" + file] = file;
  }
  writeFileSync(join(dest, "runtime.json"), JSON.stringify({ bundle: { resources } }));
} else {
  chmodSync(sidecar, 0o755);
  const links = command("ldd", sidecar);
  if (/not found|libswift|libFoundation/.test(links)) throw Error(links);
}
console.log(command(sidecar, "--version"));
