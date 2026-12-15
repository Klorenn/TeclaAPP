#!/usr/bin/env node
// Núcleo falso para desarrollar y probar la carcasa sin teclado (sigue desktop/PUENTE.md lo justo).
// Nunca abre ningún dispositivo. Variables:
//   FAKE_CORE_CRASH=1    sale de golpe (código 3) a los 2 s (FAKE_CORE_CRASH_MS cambia la espera)
//   FAKE_CORE_NO_READ=1  nunca lee su entrada (núcleo colgado): manda strings y state al arrancar
//                        y sigue vivo aunque se le cierre la entrada
//   FAKE_CORE_IGNORE_QUIT=1  contesta a `quit` pero no sale (para probar la espera de 20 s)
//   FAKE_CORE_GARBAGE=1  tras el estado escribe una línea que no es JSON
//   FAKE_CORE_BIG=1      el estado lleva un diagnóstico de unos 100 KB (líneas largas)
import { createInterface } from "node:readline";
import { join } from "node:path";
import { tmpdir } from "node:os";

const env = process.env;
const demo = process.argv.includes("--demo") || env.TECLA_DEMO === "1";
const folder = env.FAKE_CORE_BACKUPS || join(tmpdir(), "tecla-fake-core", "Copias");

const out = (obj) => process.stdout.write(JSON.stringify(obj) + "\n");
const log = (text) => process.stderr.write(`fake-core: ${text}\n`);

function state() {
  return {
    app: { version: "1.2.0", build: "4", platform: process.platform === "win32" ? "windows" : process.platform === "darwin" ? "macos" : "linux",
           demo, language: "es", languages: [{ id: "es", name: "Español" }, { id: "en", name: "English" }], appearance: "system", focusNote: null },
    tray: { tooltip: "Tecla · AULA F99 Pro · 87 %", open: "Abrir Tecla", quit: "Salir" },
    keyboards: [{ id: "aula", name: "AULA F99 Pro", detail: "Cable USB", selected: true }],
    connection: { kind: "cable", title: "AULA F99 Pro", detail: "Cable USB", message: null, help: null },
    keyboard: { name: "AULA F99 Pro", code: "0x0158", hasBattery: true, approximate: false,
                layout: { columns: 19.5, rows: 6, keys: [{ id: 0, index: 0, label: "Esc", x: 0, row: 0, width: 1, tall: false }] } },
    battery: { level: 87, charging: false, title: "87 %", detail: "Quedan unas 30 h" },
    lighting: {
      available: true, notes: [],
      effects: [{ id: 277, name: "Personalizado" }, { id: 1, name: "Estático" }],
      maxBrightness: 9, maxSpeed: 4,
      draft: { effect: 1, brightness: 9, speed: 3, color: "#ff0000", multicolor: false, usesBrightness: true, usesSpeed: false,
               showsColor: true, showsMulticolor: true,
               colorNote: "Todo el teclado del color elegido.", custom: false, perKey: Array(126).fill("#000000"), perKeyEditable: true, perKeyNote: null, changed: false },
      saved: "Estático, brillo 9",
      save: { link: "cable", linkText: "Por cable", enabled: false, note: null, busy: false, result: null },
    },
    confirm: null,
    others: [],
    backups: { folder, note: null, canBackupNow: true, busy: false, items: [], result: null },
    diagnostics: "Tecla 1.2.0 (4) · núcleo falso" + (env.FAKE_CORE_BIG === "1" ? "\n" + "x".repeat(100_000) : ""),
  };
}

log(`arrancó (demo=${demo})`);
if (env.FAKE_CORE_CRASH === "1") setTimeout(() => { log("se cae a propósito"); process.exit(3); }, Number(env.FAKE_CORE_CRASH_MS || 2000));

if (env.FAKE_CORE_NO_READ === "1") {
  out({ type: "strings", language: "es", table: {} });
  out({ type: "state", state: state() });
  setInterval(() => {}, 1000);
} else {
  serve();
}

function serve() {
const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on("line", (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { log("línea ilegible"); return; }
  const id = msg.id;
  log(`pedido ${msg.cmd} (id ${id})`);
  switch (msg.cmd) {
    case "hello":
      out({ type: "reply", id, ok: true, result: { version: "1.2.0", protocol: 1 } });
      out({ type: "strings", language: "es", table: {} });
      out({ type: "state", state: state() });
      if (env.FAKE_CORE_GARBAGE === "1") process.stdout.write("esto no es JSON\n");
      break;
    case "quit":
      if (env.FAKE_CORE_IGNORE_QUIT === "1") { out({ type: "reply", id, ok: true, result: null }); break; }
      // Sale cuando la respuesta ya se escribió (en tuberías la escritura puede ser asíncrona).
      process.stdout.write(JSON.stringify({ type: "reply", id, ok: true, result: null }) + "\n", () => process.exit(0));
      break;
    case "notifyTest":
      out({ type: "reply", id, ok: true, result: null });
      out({ type: "notify", title: "Batería baja", body: "AULA F99 Pro: queda un 15 %." });
      break;
    case "keyActivity":
    case "windowFocus":
      // Accepted, and (per PUENTE.md) no state after them.
      out({ type: "reply", id, ok: true, result: null });
      break;
    default:
      // Any other accepted request is followed by a fresh state (PUENTE.md).
      out({ type: "reply", id, ok: true, result: null });
      out({ type: "state", state: state() });
  }
});
rl.on("close", () => {
  if (env.FAKE_CORE_IGNORE_QUIT === "1") return; // sigue vivo (el temporizador de abajo lo mantiene)
  log("entrada cerrada, salgo");
  process.exit(0);
});
if (env.FAKE_CORE_IGNORE_QUIT === "1") setInterval(() => {}, 1000);
}
