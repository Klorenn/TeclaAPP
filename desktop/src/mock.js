// Núcleo y carcasa de mentira para ver la ventana en un navegador, sin Tauri ni teclado.
// Cumple `desktop/PUENTE.md` y aplica los pedidos a su propio estado, así que la ventana se puede
// usar de punta a punta. Escena con `?escena=` (ver ESCENAS); idioma inicial con `?idioma=`,
// apariencia con `?apariencia=`, renglón bajo la cabecera (`app.focusNote`) con `?nota`, sistema con `?plataforma=windows|linux`.
//
// Los textos que en la app real traduce el núcleo salen de `mock-textos.js` (generado con
// `node desktop/scripts/check-strings.mjs --maqueta`) y, los pocos que solo existen aquí, de EXTRA.

import { TEXTOS } from "./mock-textos.js";

export const ESCENAS = [
  "cable", "receptor", "sin-teclado", "sin-permiso", "dormido", "guardando", "confirmar", "error",
  "personalizado", "otro-teclado", "desconocido", "conectando", "sin-leer", "nucleo-caido",
  "nucleo-caido-foto",
];

const IDIOMAS = [
  { id: "es", name: "Español" },
  { id: "en", name: "English" },
  { id: "pt-BR", name: "Português" },
  { id: "zh-Hans", name: "简体中文" },
  { id: "ja", name: "日本語" },
];

// Textos del núcleo que solo usa la maqueta (en la app real los escribe el núcleo).
const EXTRA = {
  en: {
    "Teclado integrado": "Built-in keyboard",
    "Razer Blade 15 Base (principios de 2020)": "Razer Blade 15 Base (Early 2020)",
    "Espectro": "Spectrum",
    "Onda hacia la derecha": "Wave to the right",
    "Onda hacia la izquierda": "Wave to the left",
    "Reactivo": "Reactive",
    "Este teclado no deja leer sus luces. Tecla muestra lo último que guardó, que puede ser distinto de lo que ves ahora.":
      "This keyboard cannot report its lighting. Tecla shows its last saved settings, which may differ from what you see now.",
    "Razer Synapse puede cambiar las luces. Ciérralo si los cambios no se mantienen.":
      "Razer Synapse can change the lighting. Close it if your changes do not stick.",
    "El teclado integrado no deja leer lo que tiene, así que no hay nada que copiar.":
      "The built-in keyboard cannot report its settings, so there is nothing to back up.",
    "¿Guardar en el teclado del laptop?": "Save to the laptop keyboard?",
    "Tecla reemplazará las luces del teclado integrado de tu Razer. No se pueden leer ni copiar las luces actuales. Puedes cambiarlas otra vez. Esta función aún no se ha probado en este modelo.":
      "Tecla will replace the lighting on your built-in Razer keyboard. The current lighting cannot be read or backed up. You can change it again. This feature has yet to be tested on this model.",
    "Linux no deja que Tecla abra el teclado. Copia este comando en una terminal, escribe tu contraseña y vuelve a conectar el teclado.":
      "Linux doesn’t let Tecla open the keyboard. Copy this command into a terminal, type your password and plug the keyboard in again.",
    "Por cable": "Over the cable",
    "Por el receptor": "Through the receiver",
    "Copia de seguridad": "Backup",
    "Se cerró sin avisar (código 134).": "It closed without warning (code 134).",
    "Batería baja": "Low battery",
  },
  ja: {
    "Linux no deja que Tecla abra el teclado. Copia este comando en una terminal, escribe tu contraseña y vuelve a conectar el teclado.":
      "Linux の設定で、Tecla がキーボードを開けない状態です。このコマンドをターミナルにコピーして実行し、パスワードを入力したら、キーボードを接続し直してください。",
    "Por cable": "ケーブル経由",
    "Por el receptor": "レシーバー経由",
    "Copia de seguridad": "バックアップ",
    "Se cerró sin avisar (código 134).": "予期せず終了しました（コード 134）。",
  },
};

const EFECTOS = [277, 1, 2, 3, 4, 5, 7, 8, 10, 11, 12, 13, 15, 16, 17, 0];
const NOMBRES = {
  277: "Personalizado", 1: "Estático", 2: "Respiración", 3: "Arcoíris de ensueño", 4: "Disparo instantáneo",
  5: "Lluvia", 7: "Ondas al pulsar", 8: "Cielo estrellado", 10: "Corriente", 11: "A la deriva",
  12: "Sombra que sigue", 13: "Onda brillante", 15: "Molino giratorio", 16: "Cascada de colores",
  17: "Flor que se abre", 0: "Apagado",
};
const SIN_COLOR = new Set([3, 15, 16, 17, 0, 277]);
const SIN_VELOCIDAD = new Set([0, 1, 277]);
const MAX_BRILLO = 9;
const MAX_VELOCIDAD = 4;
const NEGRO = "#000000";

// ---- Dibujo: el 1800 del F99 Pro (ANSI), como `KeyboardLayout.swift`, con leyendas de PC ----

function construirDibujo() {
  const keys = [];
  let row = 0;
  let x = 0;
  const key = (label, width = 1, tall = false, luz = true) => {
    keys.push({ label, x, row, width, tall, luz });
    x += width;
  };
  const fila = (n) => { row = n; x = 0; };
  const salto = (a) => { x = a; };
  const R = 15.25;

  fila(0); key("Esc"); x += 1;
  for (let n = 1; n <= 12; n++) { if (n === 5 || n === 9) x += 0.5; key(`F${n}`); }
  salto(R); key("Supr"); key("Inicio"); key("RePág"); key("AvPág");
  fila(1); key("`"); for (const d of "1234567890") key(d); key("-"); key("="); key("⌫", 2);
  salto(R); key("Bloq Num"); key("/"); key("*"); key("-");
  fila(2); key("Tab", 1.5); for (const c of "QWERTYUIOP") key(c); key("["); key("]"); key("\\", 1.5);
  salto(R); key("7"); key("8"); key("9"); key("+", 1, true);
  fila(3); key("Bloq Mayús", 1.75); for (const c of "ASDFGHJKL") key(c); key(";"); key("'"); key("Intro", 2.25);
  salto(R); key("4"); key("5"); key("6");
  fila(4); key("⇧", 2.25); for (const c of "ZXCVBNM") key(c); key(","); key("."); key("/"); key("⇧", 1.75); key("↑");
  salto(R); key("1"); key("2"); key("3"); key("Intro", 1, true);
  fila(5); key("Ctrl", 1.25); key("Win", 1.25); key("Alt", 1.25); key("Espacio", 6.25); key("Alt");
  key("Fn", 1, false, false); key("Ctrl"); key("←"); key("↓"); key("→"); x += 0.25; key("0"); key(",");

  let index = 0;
  return keys.map((k, id) => ({ ...k, id, index: k.luz ? index++ : null }));
}

const DIBUJO = construirDibujo();
const PALABRAS = new Set(["Supr", "Inicio", "RePág", "AvPág", "Bloq Num", "Tab", "Bloq Mayús", "Intro", "Espacio"]);

function coloresIniciales() {
  const per = new Array(126).fill(NEGRO);
  const azul = "#2050ff";
  const pintar = (labels, color) => {
    for (const k of DIBUJO) if (labels.includes(k.label) && k.index != null) per[k.index] = color;
  };
  pintar(["W", "A", "S", "D", "↑", "←", "↓", "→"], azul);
  pintar(["Esc"], "#ff2a2a");
  pintar(["F1", "F2", "F3", "F4"], "#ff8a00");
  return per;
}

// ---- Estado de la maqueta ----

function estadoInicial(escena, params) {
  const s = {
    escena,
    language: IDIOMAS.some((l) => l.id === params.get("idioma")) ? params.get("idioma") : "es",
    appearance: ["light", "dark", "system"].includes(params.get("apariencia")) ? params.get("apariencia") : "system",
    platform: params.get("plataforma") === "windows" ? "windows" : "linux",
    focusNote: params.has("nota")
      ? "En este sistema Tecla solo le habla al teclado mientras esta ventana está delante. Con la ventana detrás no se actualiza la batería."
      : null,
    kind: "cable",
    battery: { level: 87, charging: false },
    saved: { effect: 11, brightness: 9, speed: 3, multicolor: false, perKey: coloresIniciales() },
    levels: {},
    draft: null,
    perKeyRead: true,
    confirmedOnce: false,
    confirm: null,
    busy: false,
    result: null,
    backups: [
      { fecha: "12 dic 2026, 13:10", via: "Cable USB", carpeta: "2026-12-12 13.10.52" },
      { fecha: "9 dic 2026, 18:42", via: "Receptor 2.4G", carpeta: "2026-12-09 18.42.07" },
    ],
    backupBusy: false,
    backupResult: null,
    message: null,
    others: [],
    autostart: false,
  };
  for (const e of EFECTOS) s.levels[e] = { brightness: 7, speed: 2, color: "#ff0000" };
  s.levels[11] = { brightness: 9, speed: 3, color: "#ff2a2a" };
  s.levels[277] = { brightness: 8, speed: 2, color: "#2050ff" };

  switch (escena) {
    case "receptor": s.kind = "connected"; break;
    case "sin-teclado": s.kind = "noReceiver"; s.battery = null; break;
    case "sin-permiso": s.kind = "noPermission"; s.battery = null; break;
    case "dormido": s.kind = "asleep"; s.battery = null; break;
    case "conectando": s.kind = "connecting"; s.battery = null; break;
    case "desconocido": s.kind = "unknownModel"; break;
    case "otro-teclado":
      s.kind = "recognized"; s.battery = null;
      s.others = [{ name: "Logitech MX Keys", detail: "Cable USB · reconocido · Tecla aún no puede configurarlo" }];
      break;
    case "personalizado": s.saved.effect = 277; break;
    case "sin-leer": s.saved.effect = 277; s.perKeyRead = false; break;
    case "error": s.kind = "connected"; break;
    case "guardando": s.battery = { level: 64, charging: true }; break;
    default: break;
  }
  if (escena === "cable" || escena === "personalizado") {
    s.others = [{ name: "Logitech MX Keys", detail: "Receptor inalámbrico · reconocido · Tecla aún no puede configurarlo" }];
  }
  s.draft = borradorDesde(s, s.saved.effect);
  if (escena === "guardando" || escena === "confirmar" || escena === "error") {
    s.draft.effect = 7; Object.assign(s.draft, s.levels[7]); s.draft.color = "#00d0ff";
  }
  if (escena === "guardando") s.busy = true;
  if (escena === "confirmar") s.confirm = true;
  if (escena === "error") s.result = { key: "El teclado no responde: puede estar dormido o apagado. Pulsa una tecla y vuelve a intentarlo.", error: true };
  return s;
}

function borradorDesde(s, effect) {
  const lv = s.levels[effect];
  return {
    effect, brightness: lv.brightness, speed: lv.speed, color: lv.color,
    multicolor: effect === s.saved.effect ? s.saved.multicolor : false,
    perKey: [...s.saved.perKey],
  };
}

function hayCambios(s) {
  const d = s.draft;
  const sv = s.saved;
  const lv = s.levels[sv.effect];
  return d.effect !== sv.effect || d.brightness !== lv.brightness || d.speed !== lv.speed
    || d.color !== lv.color || d.multicolor !== sv.multicolor
    || d.perKey.some((c, i) => c !== sv.perKey[i]);
}

function tieneTeclado(s) {
  return ["cable", "connected", "unknownModel"].includes(s.kind);
}

function iluminacionDisponible(s) {
  return s.kind === "cable" || s.kind === "connected";
}

// ---- Construcción del mensaje `state` ----

function crearTraductor(s) {
  return (key, ...args) => {
    const tabla = TEXTOS[s.language] || {};
    const extra = EXTRA[s.language] || {};
    let text = tabla[key] ?? extra[key] ?? key;
    let i = 0;
    return text.replace(/%(?:(\d+)\$)?(@|ld|d|%)/g, (_, pos, kind) =>
      kind === "%" ? "%" : String(pos ? args[pos - 1] : args[i++]));
  };
}

// Teclado integrado de la maqueta. Las coordenadas son de dibujo; el índice de
// luz sigue la matriz 6 × 16, con la primera columna de cada fila apagada.
function dibujoBlade(tr, rgb = true) {
  const keys = [];
  const fila = (row, labels, columns, widths = {}) => {
    let x = 0;
    labels.forEach((label, n) => {
      const col = columns?.[n] ?? n + 1;
      const width = widths[col] ?? 1;
      keys.push({ id: keys.length, label: PALABRAS.has(label) ? tr(label) : label,
        index: rgb ? 16 * row + col : null, row, x, width, tall: false });
      x += width;
    });
  };
  const hasta = (n) => Array.from({ length: n }, (_, i) => i + 1);
  fila(0, ["Esc", ...hasta(12).map(n => `F${n}`), "Ins", "Supr"]);
  fila(1, [..."`1234567890-=", "⌫"], [...hasta(13), 15], { 15: 2 });
  fila(2, ["Tab", ..."QWERTYUIOP[]\\"], [...hasta(13), 15], { 1: 1.5, 15: 1.5 });
  fila(3, ["Bloq Mayús", ..."ASDFGHJKL;'", "Intro"], [...hasta(12), 15], { 1: 1.75, 15: 2.25 });
  fila(4, ["⇧", ..."ZXCVBNM,./", "⇧"], [1, ...hasta(10).map(i => i + 2), 15], { 1: 2.25, 15: 2.75 });
  fila(5, ["Ctrl", "Fn", "Win", "Alt", "Espacio", "Alt", "Fn", "Ctrl", "←", "↑", "→", "↓"],
    [1, 2, 3, 5, 7, 9, 10, 11, 12, 13, 14, 15], { 7: 4 });
  return { columns: 15, rows: 6, keys };
}

function bladeInicial(rgb) {
  const effects = rgb ? [0, 1, 2, 3, 4, 5, 6, 7] : [0, 1, 2, 3, 6];
  const saved = { effect: 1, brightness: 80, speed: 1, color: "#00e040", multicolor: false,
    perKey: rgb ? new Array(96).fill(NEGRO) : null };
  return { effects, saved, draft: structuredClone(saved), busy: false, confirm: false, confirmed: false, result: null };
}

function estadoBlade(s, blade) {
  const tr = crearTraductor(s);
  const rgb = Boolean(blade.saved.perKey);
  const name = rgb ? "Razer Blade 15 Advanced (2020)" : tr("Razer Blade 15 Base (principios de 2020)");
  const detail = tr("Teclado integrado");
  const keyboard = { name, hasBattery: false, firmware: "1.00", code: rgb ? "1532:0253" : "1532:0255",
    approximate: true, layout: dibujoBlade(tr, rgb) };
  const names = [tr("Apagado"), tr("Estático"), tr("Respiración"), tr("Espectro"), tr("Onda hacia la derecha"),
    tr("Onda hacia la izquierda"), tr("Reactivo"), tr("Personalizado")];
  const notes = [tr("Este teclado no deja leer sus luces. Tecla muestra lo último que guardó, que puede ser distinto de lo que ves ahora.")];
  if (s.platform === "windows") notes.push(tr("Razer Synapse puede cambiar las luces. Ciérralo si los cambios no se mantienen."));
  const d = blade.draft;
  const lighting = {
    available: true, notes, effects: blade.effects.map(id => ({ id, name: names[id] })),
    maxBrightness: 100, maxSpeed: 2, saved: null,
    draft: { ...d, usesBrightness: true, usesSpeed: d.effect === 6,
      showsColor: [1, 6].includes(d.effect) || (d.effect === 2 && !d.multicolor),
      showsMulticolor: d.effect === 2, colorNote: null, custom: d.effect === 7,
      perKeyEditable: rgb && !blade.busy && !blade.confirm, perKeyNote: null, changed: JSON.stringify(d) !== JSON.stringify(blade.saved) },
    save: { link: "builtIn", linkText: detail, enabled: !blade.busy && !blade.confirm,
      busy: blade.busy, note: null, result: blade.result },
  };
  const confirm = blade.confirm ? {
    title: tr("¿Guardar en el teclado del laptop?"),
    message: tr("Tecla reemplazará las luces del teclado integrado de tu Razer. No se pueden leer ni copiar las luces actuales. Puedes cambiarlas otra vez. Esta función aún no se ha probado en este modelo."),
    accept: tr("Guardar"), cancel: tr("Cancelar"),
  } : null;
  return { keyboard, lighting, confirm, battery: null,
    connection: { title: name, detail, kind: "builtIn", message: null, help: null } };
}

function pedidoBlade(blade, m, emitirEstado) {
  const d = blade.draft;
  if (blade.busy) throw new Error("Guardando…");
  blade.result = null;
  switch (m.cmd) {
    case "lighting.select":
      if (!blade.effects.includes(m.effect)) throw new Error("Efecto desconocido");
      d.effect = m.effect;
      d.multicolor = false;
      break;
    case "lighting.set":
      if (Number.isInteger(m.brightness)) d.brightness = Math.max(0, Math.min(100, m.brightness));
      if (Number.isInteger(m.speed)) d.speed = Math.max(0, Math.min(2, m.speed));
      if (/^#[0-9a-f]{6}$/i.test(m.color)) d.color = m.color;
      if (typeof m.multicolor === "boolean" && d.effect === 2) d.multicolor = m.multicolor;
      break;
    case "lighting.paint": {
      if (d.effect !== 7 || !d.perKey) throw new Error("No se pueden pintar las teclas ahora.");
      const { keys } = dibujoBlade(x => x);
      for (const id of m.keys) {
        const key = keys[id];
        if (!key) throw new Error("Datos mal formados");
        d.perKey[key.index] = m.color;
        if (key.label === "Espacio") d.perKey[86] = d.perKey[88] = m.color;
      }
      break;
    }
    case "lighting.revert":
      blade.draft = structuredClone(blade.saved);
      break;
    case "confirm.cancel":
      blade.confirm = false;
      break;
    case "confirm.accept":
    case "lighting.save": {
      if (m.cmd === "confirm.accept" && !blade.confirm) throw new Error("Datos mal formados");
      if (m.cmd === "lighting.save" && !blade.confirmed) {
        blade.confirm = true;
        break;
      }
      blade.confirm = false;
      blade.confirmed = true;
      blade.busy = true;
      const saved = structuredClone(d);
      setTimeout(() => {
        blade.saved = saved;
        blade.busy = false;
        blade.result = { text: "✓ " + saved.brightness + " %", error: false };
        emitirEstado();
      }, 700);
      break;
    }
    default: throw new Error("Orden desconocida");
  }
}


function construirEstado(s) {
  const state = estadoAula(s);
  const aula = s.modo === "ambos" || !s.blade;
  const elegido = s.elegido;
  state.keyboards = [];
  if (aula && !["recognized", "noReceiver"].includes(s.kind)) {
    state.keyboards.push({ id: "aula", name: state.connection.title, detail: state.connection.detail, selected: elegido === "aula" });
  }
  if (s.blade) {
    const b = estadoBlade(s, s.blade);
    state.keyboards.push({ id: "builtIn", name: b.keyboard.name, detail: b.connection.detail, selected: elegido === "builtIn" });
    state.diagnostics = (aula ? state.diagnostics + "\n" : "") + b.keyboard.name + " · " + b.keyboard.code;
    if (elegido === "builtIn") {
      Object.assign(state, b);
      state.tray.tooltip = "Tecla · " + b.keyboard.name;
      state.backups.canBackupNow = false;
      const tr = crearTraductor(s);
      state.backups.note = tr("El teclado integrado no deja leer lo que tiene, así que no hay nada que copiar.");
    }
  }
  return state;
}

function estadoAula(s) {
  const tr = crearTraductor(s);
  const nombre = "AULA F99 Pro";
  const porReceptor = s.kind === "connected";

  let connection;
  switch (s.kind) {
    case "cable":
      connection = { title: nombre, detail: tr("Cable USB") }; break;
    case "connected":
      connection = { title: nombre, detail: tr("Receptor 2.4G") }; break;
    case "connecting":
      connection = { title: tr("Buscando el teclado…"), detail: tr("Cable USB · identificando el teclado…") }; break;
    case "asleep":
      connection = { title: tr("Teclado dormido o apagado"), detail: tr("Receptor 2.4G · teclado dormido o apagado") }; break;
    case "noReceiver":
      connection = { title: tr("Conecta el receptor 2.4G del teclado"), detail: tr("Sin receptor") }; break;
    case "noPermission":
      connection = { title: tr("Teclado AULA (%@:%@)", "258A", "010C"), detail: tr("Cable USB") }; break;
    case "unknownModel":
      connection = { title: tr("Modelo desconocido"), detail: tr("Modelo desconocido por cable · código %@", "0x01A7") }; break;
    case "recognized":
      connection = { title: "Logitech MX Keys", detail: tr("Cable USB · reconocido · Tecla aún no puede configurarlo") }; break;
    default:
      connection = { title: nombre, detail: "" };
  }
  connection.kind = s.kind;
  connection.message = s.message ? tr(s.message) : null;
  connection.help = s.kind === "noPermission"
    ? {
      text: tr("Linux no deja que Tecla abra el teclado. Copia este comando en una terminal, escribe tu contraseña y vuelve a conectar el teclado."),
      command: "sudo cp /usr/share/tecla/70-tecla.rules /etc/udev/rules.d/ && sudo udevadm control --reload && sudo udevadm trigger",
    }
    : null;

  const keyboard = tieneTeclado(s)
    ? {
      name: s.kind === "unknownModel" ? tr("Modelo desconocido") : nombre,
      code: s.kind === "unknownModel" ? "0x01A7" : "0x0158",
      hasBattery: true, approximate: s.kind === "unknownModel",
      layout: {
        columns: 19.5, rows: 6,
        keys: DIBUJO.map((k) => ({
          id: k.id, index: k.index, label: PALABRAS.has(k.label) ? tr(k.label) : k.label,
          x: k.x, row: k.row, width: k.width, tall: k.tall,
        })),
      },
    }
    : null;

  let battery = null;
  if (s.battery && tieneTeclado(s)) {
    const b = s.battery;
    battery = {
      level: b.level, charging: b.charging, title: tr("%ld %%", b.level),
      detail: b.charging ? tr("Cargando · lleno en %@ (aprox.)", tr("%ld h %ld min", 1, 14))
        : tr("Quedan %@ (aprox.)", tr("unas %ld h", 46)),
    };
  }

  let lighting = { available: false, effects: [], maxBrightness: MAX_BRILLO, maxSpeed: MAX_VELOCIDAD, draft: null, saved: null, save: null };
  if (iluminacionDisponible(s)) {
    const d = s.draft;
    const custom = d.effect === 277;
    const changed = hayCambios(s);
    const sv = s.saved;
    const lv = s.levels[sv.effect];
    let perKeyNote = null;
    if (!s.perKeyRead) perKeyNote = tr(porReceptor ? "Leyendo los colores de las teclas por el receptor…" : "Leyendo los colores de las teclas por el cable…");
    let note = null;
    if (porReceptor) note = tr("Guardar por radio es experimental: todavía no se ha probado con un teclado real.");
    if (s.busy) note = null;
    lighting = {
      available: true,
      effects: EFECTOS.map((id) => ({ id, name: tr(NOMBRES[id]) })),
      maxBrightness: MAX_BRILLO,
      maxSpeed: MAX_VELOCIDAD,
      draft: {
        effect: d.effect, brightness: d.brightness, speed: d.speed,
        color: SIN_COLOR.has(d.effect) ? null : d.color,
        multicolor: d.multicolor,
        usesBrightness: d.effect !== 0,
        usesSpeed: !SIN_VELOCIDAD.has(d.effect),
        showsColor: !SIN_COLOR.has(d.effect),
        showsMulticolor: !SIN_COLOR.has(d.effect),
        colorNote: custom ? null
          : SIN_COLOR.has(d.effect) ? tr("Este efecto no guarda un color propio; el color elegido se usa en la vista previa.")
          : d.multicolor ? tr("Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa.")
          : tr("Todo el teclado del color elegido."),
        custom,
        perKey: s.perKeyRead ? [...d.perKey] : null,
        perKeyEditable: s.perKeyRead,
        perKeyNote,
        changed,
      },
      saved: tr("%@ · brillo %ld · velocidad %ld", tr(NOMBRES[sv.effect]), lv.brightness, lv.speed),
      save: {
        link: porReceptor ? "receiver" : "cable",
        linkText: tr(porReceptor ? "Por el receptor" : "Por cable"),
        enabled: changed && !s.busy && !s.confirm,
        note,
        busy: s.busy,
        result: s.result ? { text: tr(s.result.key), error: s.result.error } : null,
      },
    };
  }

  lighting.notes = [];
  const confirm = s.confirm
    ? {
      title: tr(porReceptor ? "¿Guardar en el teclado por radio?" : "¿Guardar en el teclado?"),
      message: s.draft.effect === 277
        ? tr("Se guardarán en el teclado «Personalizado» y el color de cada tecla. Antes se hace una copia de lo que tiene ahora.")
        : tr("Se guardará en el teclado el efecto, el brillo, la velocidad y el color. Antes se hace una copia de lo que tiene ahora."),
      accept: tr("Guardar"),
      cancel: tr("Cancelar"),
    }
    : null;

  const folder = "/home/demo/.local/share/Tecla/Copias";
  const backups = {
    folder, note: null,
    canBackupNow: tieneTeclado(s) && s.kind !== "unknownModel" && !s.backupBusy,
    busy: s.backupBusy,
    items: s.backups.map((b) => ({
      title: b.fecha, detail: `${nombre} · ${tr(b.via)}`, path: `${folder}/${b.carpeta}`,
    })),
    result: s.backupResult ? { text: tr(s.backupResult.key, s.backupResult.arg), error: false } : null,
  };

  const pct = battery ? ` · ${battery.title}` : "";
  return {
    app: {
      version: "1.2.0", build: "4", platform: s.platform, demo: true,
      language: s.language, languages: IDIOMAS, appearance: s.appearance, focusNote: s.focusNote,
    },
    tray: { tooltip: `Tecla · ${connection.title}${pct}`, open: tr("Abrir ajustes…"), quit: tr("Salir") },
    connection,
    keyboard,
    battery,
    lighting,
    confirm,
    others: s.others.map((o) => ({ name: o.name, detail: tr(o.detail) })),
    backups,
    diagnostics: [
      "Tecla 1.2.0 (4) · demo",
      `${tr("Estado: %@", connection.title)} · ${connection.detail}`,
      battery ? tr("Batería: %@", battery.title) : tr("Batería sin lectura"),
      keyboard ? tr("Modelo: %@", `${keyboard.name} (${keyboard.code})`) : tr("Todavía no se ha identificado el teclado."),
      lighting.available ? tr("Luces: %@", lighting.saved) : "",
    ].filter(Boolean).join("\n"),
  };
}

// ---- Carcasa de mentira: la misma forma que `window.__TAURI__.core.invoke` / `event.listen` ----

export function crearCarcasa() {
  const params = new URLSearchParams(location.search);
  const escena = ESCENAS.includes(params.get("escena")) ? params.get("escena") : "cable";
  const s = estadoInicial(escena, params);
  s.modo = params.get("teclado");
  if (["blade", "blade-rgb", "ambos"].includes(s.modo)) s.blade = bladeInicial(s.modo !== "blade");
  s.elegido = s.blade && s.modo !== "ambos" ? "builtIn" : "aula";
  if (s.elegido === "builtIn") {
    s.backups = [];
    s.others = [];
  }
  const oyentes = [];
  let ultimoEstado = 0;
  let estadoPendiente = null;

  const emitir = (obj) => {
    const line = JSON.stringify(obj);
    setTimeout(() => oyentes.forEach((fn) => fn({ payload: line })), 0);
  };
  const emitirTextos = () => {
    const tabla = s.language === "es" ? {} : { ...(EXTRA[s.language] || {}), ...(TEXTOS[s.language] || {}) };
    emitir({ type: "strings", language: s.language, table: tabla });
  };
  // Como el núcleo: como mucho una foto cada 50 ms.
  const emitirEstado = () => {
    const ahora = Date.now();
    const espera = Math.max(0, 50 - (ahora - ultimoEstado));
    if (estadoPendiente) return;
    estadoPendiente = setTimeout(() => {
      estadoPendiente = null;
      ultimoEstado = Date.now();
      emitir({ type: "state", state: construirEstado(s) });
    }, espera);
  };
  const responder = (id, ok, extra) => emitir({ type: "reply", id, ok, ...(ok ? { result: extra ?? null } : { error: extra }) });

  const guardar = () => {
    s.busy = true;
    s.result = null;
    emitirEstado();
    setTimeout(() => {
      s.busy = false;
      if (escena === "error") {
        s.result = { key: "El teclado no responde: puede estar dormido o apagado. Pulsa una tecla y vuelve a intentarlo.", error: true };
      } else {
        const d = s.draft;
        s.saved = { effect: d.effect, brightness: d.brightness, speed: d.speed, multicolor: d.multicolor, perKey: [...d.perKey] };
        s.levels[d.effect] = { brightness: d.brightness, speed: d.speed, color: d.color };
        s.result = { key: s.kind === "connected" ? "Guardado por el receptor y comprobado" : "Guardado y comprobado", error: false };
        s.backups.unshift({ fecha: "13 dic 2026, 22:40", via: s.kind === "connected" ? "Receptor 2.4G" : "Cable USB", carpeta: "2026-12-13 22.40.11" });
      }
      emitirEstado();
    }, 1400);
  };

  const comandos = {
    "keyboard.select": ({ keyboard }) => {
      if (s.modo !== "ambos" || !["aula", "builtIn"].includes(keyboard) ||
          s.busy || s.confirm || s.backupBusy || s.blade.busy || s.blade.confirm) throw new Error("No disponible");
      s.elegido = keyboard;
    },
    hello: () => ({ version: "1.2.0", protocol: 1 }),
    setLanguage: (m) => {
      if (!IDIOMAS.some((l) => l.id === m.language)) throw new Error("Idioma desconocido");
      s.language = m.language;
      emitirTextos();
    },
    setAppearance: (m) => {
      if (!["system", "light", "dark"].includes(m.appearance)) throw new Error("Apariencia desconocida");
      s.appearance = m.appearance;
    },
    "lighting.select": (m) => {
      if (!iluminacionDisponible(s) || !EFECTOS.includes(m.effect)) throw new Error("Efecto desconocido");
      const per = s.draft.perKey;
      s.draft = borradorDesde(s, m.effect);
      s.draft.perKey = per;
      s.result = null;
    },
    "lighting.set": (m) => {
      if (!iluminacionDisponible(s)) throw new Error("No hay ningún teclado conectado.");
      const d = s.draft;
      if (Number.isInteger(m.brightness)) d.brightness = Math.max(0, Math.min(MAX_BRILLO, m.brightness));
      if (Number.isInteger(m.speed)) d.speed = Math.max(0, Math.min(MAX_VELOCIDAD, m.speed));
      if (typeof m.color === "string" && /^#[0-9a-f]{6}$/i.test(m.color)) d.color = m.color.toLowerCase();
      if (typeof m.multicolor === "boolean") d.multicolor = m.multicolor;
      s.result = null;
    },
    "lighting.paint": (m) => {
      if (!iluminacionDisponible(s) || !s.perKeyRead) throw new Error("No se pueden pintar las teclas ahora.");
      if (!Array.isArray(m.keys) || !/^#[0-9a-f]{6}$/i.test(m.color || "")) throw new Error("Datos mal formados");
      for (const id of m.keys) {
        const k = DIBUJO[id];
        if (k && k.index != null) s.draft.perKey[k.index] = m.color.toLowerCase();
      }
      s.result = null;
    },
    "lighting.revert": () => {
      if (!iluminacionDisponible(s)) return;
      s.draft = borradorDesde(s, s.saved.effect);
      s.result = null;
    },
    "lighting.save": () => {
      if (!iluminacionDisponible(s) || !hayCambios(s) || s.busy) throw new Error("No hay nada que guardar.");
      if (!s.confirmedOnce) s.confirm = true;
      else guardar();
    },
    "confirm.accept": () => {
      if (!s.confirm) return;
      s.confirm = null;
      s.confirmedOnce = true;
      guardar();
    },
    "confirm.cancel": () => { s.confirm = null; },
    "backup.now": () => {
      if (!tieneTeclado(s) || s.backupBusy) throw new Error("Todavía no se ha identificado el teclado.");
      s.backupBusy = true;
      s.backupResult = null;
      setTimeout(() => {
        s.backupBusy = false;
        s.backups.unshift({ fecha: "13 dic 2026, 22:41", via: s.kind === "connected" ? "Receptor 2.4G" : "Cable USB", carpeta: "2026-12-13 22.41.30" });
        s.backupResult = { key: "Copia guardada: %@", arg: "2026-12-13 22.41.30" };
        emitirEstado();
      }, 900);
    },
    recheck: () => {
      if (s.kind === "noPermission" || s.kind === "noReceiver" || s.kind === "asleep" || s.kind === "connecting") {
        setTimeout(() => {
          s.kind = "cable";
          s.battery = { level: 87, charging: false };
          s.message = "Conectado por cable";
          emitirEstado();
          setTimeout(() => { s.message = null; emitirEstado(); }, 4000);
        }, 700);
      }
    },
    keyActivity: (m) => {
      if (typeof m.down !== "boolean") throw new Error("Datos mal formados");
      window.__teclaMaqueta.keyActivity.push(m.down);
    },
    windowFocus: (m) => {
      if (typeof m.focused !== "boolean") throw new Error("Datos mal formados");
      window.__teclaMaqueta.windowFocus.push(m.focused);
    },
  };

  window.__teclaMaqueta = {
    estado: s, keyActivity: [], windowFocus: [], pedidos: [],
    /** Como si la carcasa volviera a arrancar el núcleo: manda un `state` nuevo. */
    reiniciar: () => { s.confirm = null; emitirTextos(); emitir({ type: "state", state: construirEstado(s) }); },
  };

  // Lo que la carcasa rechaza antes de pasárselo al núcleo (ver «Órdenes de la carcasa»).
  const coreSend = (line) => {
    let m;
    try {
      m = JSON.parse(line);
    } catch {
      throw new Error("El pedido no es JSON.");
    }
    if (!m || typeof m !== "object" || Array.isArray(m)) throw new Error("El pedido no es un objeto JSON.");
    if (!Number.isInteger(m.id) || m.id < 1 || m.id > 999_999_999) throw new Error("El id del pedido está fuera de 1…999.999.999.");
    if (m.cmd === "quit") throw new Error("«quit» solo lo manda la carcasa.");
    window.__teclaMaqueta.pedidos.push(m);
    const fn = comandos[m.cmd];
    if (!fn) {
      responder(m.id, false, "Orden desconocida");
      return;
    }
    try {
      const integrado = s.elegido === "builtIn";
      if (integrado && m.cmd === "backup.now") throw new Error("No disponible");
      const result = integrado && /^(lighting|confirm)\./.test(m.cmd) ? pedidoBlade(s.blade, m, emitirEstado) : fn(m);
      responder(m.id, true, result);
      if (m.cmd === "hello") {
        emitirTextos();
        if (escena === "nucleo-caido") {
          setTimeout(() => emitir({ type: "core-error", text: crearTraductor(s)("Se cerró sin avisar (código 134).") }), 600);
        }
      }
      if (m.cmd !== "keyActivity" && m.cmd !== "windowFocus") emitirEstado();
    } catch (err) {
      responder(m.id, false, crearTraductor(s)(err.message));
    }
  };

  return {
    async invoke(name, args = {}) {
      switch (name) {
        case "core_send": coreSend(args.line); return null;
        case "core_snapshot":
          // El núcleo se cayó antes de que la ventana abriera: la foto acaba en `core-error` (y la
          // última foto tenía un diálogo abierto, que la ventana no debe mostrar).
          if (escena === "nucleo-caido-foto") {
            const tr = crearTraductor(s);
            const tabla = s.language === "es" ? {} : { ...(EXTRA[s.language] || {}), ...(TEXTOS[s.language] || {}) };
            s.confirm = true;
            const foto = [
              JSON.stringify({ type: "strings", language: s.language, table: tabla }),
              JSON.stringify({ type: "state", state: construirEstado(s) }),
              JSON.stringify({ type: "core-error", text: tr("Se cerró sin avisar (código 134).") }),
            ];
            return foto;
          }
          return [];
        case "autostart_get": return s.autostart;
        case "autostart_set": s.autostart = Boolean(args.enabled); return null;
        case "open_path": console.info("[maqueta] abrir carpeta:", args.path); return null;
        case "open_url":
          if (typeof args.url !== "string" || !args.url.startsWith("https://github.com/Klorenn/TeclaAPP")) {
            throw new Error("Enlace no permitido.");
          }
          console.info("[maqueta] abrir enlace:", args.url);
          return null;
        default: throw new Error(`Orden de la carcasa desconocida: ${name}`);
      }
    },
    async listen(evento, fn) {
      if (evento === "core-line") oyentes.push(fn);
      return () => {};
    },
  };
}
