// El puente con el núcleo (ver `desktop/PUENTE.md`). Dentro de Tauri usa `window.__TAURI__`; solo
// en desarrollo (página servida desde localhost, o con `?maqueta`) `mock.js` hace de núcleo y de
// carcasa. La aplicación instalada nunca cae en la maqueta: sin Tauri muestra la pantalla de fallo.

let shellPromise = null;
// Los id de la ventana van de 1 a 999 999 999; se empieza en un punto al azar para no repetir los
// de una ventana anterior si el núcleo sigue vivo.
let nextId = 1 + Math.floor(Math.random() * 100_000_000);
let errorPendiente = false; // tras `core-error`, hasta el próximo `state`
const pending = new Map();
const handlers = { state: [], strings: [], coreError: [] };

function loadShell() {
  if (!shellPromise) shellPromise = cargar();
  return shellPromise;
}

function carcasaTauri() {
  const tauri = window.__TAURI__;
  if (tauri && tauri.core && tauri.event) {
    return { invoke: tauri.core.invoke, listen: tauri.event.listen };
  }
  return null;
}

/** Solo un servidor de desarrollo (http/https en localhost o 127.0.0.1) o `?maqueta` usan la maqueta. */
function esDesarrollo() {
  if (new URLSearchParams(location.search).has("maqueta")) return true;
  const { protocol, hostname } = location;
  if (protocol !== "http:" && protocol !== "https:") return false;
  return hostname === "localhost" || hostname === "127.0.0.1";
}

async function cargar() {
  const lista = carcasaTauri();
  if (lista) return lista;
  // Tauri ya está (o va a estar) aunque el objeto global aún no exista: se espera un poco.
  if (window.__TAURI_INTERNALS__ || !esDesarrollo()) {
    for (let i = 0; i < 40; i++) {
      await new Promise((r) => setTimeout(r, 50));
      const tarde = carcasaTauri();
      if (tarde) return tarde;
    }
    throw new Error("No se encontró la carcasa de Tauri.");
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
      errorPendiente = false;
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
      errorPendiente = true;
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
  if (errorPendiente) return null; // la foto acabó en `core-error`: no hay a quién saludar
  return send("hello");
}

/** Manda un pedido al núcleo. Los datos van al mismo nivel que `id` y `cmd`. */
export function send(cmd, data = {}) {
  if (errorPendiente) return Promise.reject(new Error(""));
  const id = nextId++;
  if (nextId > 999_999_999) nextId = 1;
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
