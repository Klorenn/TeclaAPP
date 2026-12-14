// El puente con el núcleo (ver `desktop/PUENTE.md`). Dentro de Tauri usa `window.__TAURI__`; en
// un navegador normal, `mock.js` hace de núcleo y de carcasa.

let shellPromise = null;
let nextId = 1;
const pending = new Map();
const handlers = { state: [], strings: [], coreError: [] };

function loadShell() {
  if (!shellPromise) shellPromise = cargar();
  return shellPromise;
}

async function cargar() {
  const tauri = window.__TAURI__;
  if (tauri && tauri.core && tauri.event) {
    return { invoke: tauri.core.invoke, listen: tauri.event.listen };
  }
  const mock = await import("./mock.js");
  return mock.crearCarcasa();
}

function handleLine(raw) {
  let msg = raw;
  if (typeof raw === "string") {
    try {
      msg = JSON.parse(raw);
    } catch {
      return;
    }
  }
  if (!msg || typeof msg !== "object") return;
  switch (msg.type) {
    case "state":
      if (msg.state) handlers.state.forEach((fn) => fn(msg.state));
      break;
    case "strings":
      handlers.strings.forEach((fn) => fn(msg));
      break;
    case "reply": {
      const p = pending.get(msg.id);
      if (p) {
        pending.delete(msg.id);
        if (msg.ok) p.resolve(msg.result ?? null);
        else p.reject(new Error(msg.error || ""));
      }
      break;
    }
    case "core-error":
      handlers.coreError.forEach((fn) => fn(msg.text || ""));
      for (const p of pending.values()) p.reject(new Error(""));
      pending.clear();
      break;
    default:
      // `notify` lo muestra la carcasa; lo demás no es para la ventana.
      break;
  }
}

/** Arranca: escucha al núcleo, dibuja lo último que la carcasa ya tenía y saluda. */
export async function start() {
  const shell = await loadShell();
  await shell.listen("core-line", (event) => handleLine(event.payload));
  try {
    const snapshot = await shell.invoke("core_snapshot");
    if (Array.isArray(snapshot)) snapshot.forEach(handleLine);
  } catch {
    // Sin foto previa: llegará con `hello`.
  }
  return send("hello");
}

/** Manda un pedido al núcleo. Los datos van al mismo nivel que `id` y `cmd`. */
export function send(cmd, data = {}) {
  const id = nextId++;
  const line = JSON.stringify({ id, cmd, ...data });
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    loadShell().then((shell) => shell.invoke("core_send", { line })).catch((err) => {
      pending.delete(id);
      reject(err instanceof Error ? err : new Error(String(err ?? "")));
    });
  });
}

/** Órdenes que hace la carcasa sola (abrir carpeta, arrancar con la sesión…). */
export function shellCall(name, args) {
  return loadShell().then((shell) => shell.invoke(name, args));
}

export const onState = (fn) => handlers.state.push(fn);
export const onStrings = (fn) => handlers.strings.push(fn);
export const onCoreError = (fn) => handlers.coreError.push(fn);
