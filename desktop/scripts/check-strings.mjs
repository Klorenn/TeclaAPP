#!/usr/bin/env node
// Comprueba que cada texto de la ventana tenga traducción.
//
//   node desktop/scripts/check-strings.mjs            comprueba (sale con 1 si algo falta)
//   node desktop/scripts/check-strings.mjs --maqueta  además reescribe src/mock-textos.js
//
// Saca de `desktop/src` cada literal de `t("…")` y de `data-t="…"` (también `data-t-label` y
// `data-t-title`). Cada uno tiene que estar en las claves de `Strings+en.swift` (textos que ya
// usa la app del Mac) o en `Strings+Desktop.swift` (textos propios de la ventana, con en, pt,
// zhHans y ja; es la única fuente: el núcleo los manda a la ventana). Además: la tabla de la
// ventana no repite claves del Mac, no tiene claves que nadie usa (ni la ventana ni el código de
// Swift bajo `Tecla/Sources`: un texto que solo muestra el núcleo cuenta como usado) y
// `src/mock-textos.js` (la tabla que usa la maqueta del navegador) está al día.
// Sin dependencias: Node 18 o más nuevo.

import { readFileSync, writeFileSync, readdirSync, statSync } from "node:fs";
import { join, dirname, relative } from "node:path";
import { fileURLToPath } from "node:url";

const desktop = join(dirname(fileURLToPath(import.meta.url)), "..");
const raiz = join(desktop, "..");
const src = join(desktop, "src");
const localization = join(raiz, "Tecla/Sources/TeclaKit/Localization");
const desktopSwift = join(localization, "Strings+Desktop.swift");
const fuentesSwift = join(raiz, "Tecla/Sources");
const maquetaPath = join(src, "mock-textos.js");
const LENGUAS = ["en", "pt", "zhHans", "ja"];
// Id de idioma del núcleo (`AppLanguage`) → tabla de Swift / campo del JSON.
const IDS = { en: "en", "pt-BR": "pt", "zh-Hans": "zhHans", ja: "ja" };

// ---- Lectura de las tablas de Swift ----

function desescaparSwift(s) {
  return s.replace(/\\(u\{([0-9a-fA-F]+)\}|.)/g, (_, c, hex) => {
    if (hex) return String.fromCodePoint(parseInt(hex, 16));
    return { n: "\n", t: "\t", r: "\r", 0: "\0", '"': '"', "'": "'", "\\": "\\" }[c] ?? c;
  });
}

function leerTablaSwift(lengua) {
  const texto = readFileSync(join(localization, `Strings+${lengua}.swift`), "utf8");
  const tabla = new Map();
  const re = /^\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)",?\s*$/gm;
  let m;
  while ((m = re.exec(texto))) tabla.set(desescaparSwift(m[1]), desescaparSwift(m[2]));
  if (tabla.size < 100) throw new Error(`Strings+${lengua}.swift: solo se leyeron ${tabla.size} claves`);
  return tabla;
}

// `Strings.desktop`: `.en: [ "clave": "texto", … ], .pt: [ … ], …` → { en: {clave: texto}, … }.
function leerTablaDesktop() {
  const texto = readFileSync(desktopSwift, "utf8");
  const cabezas = [...texto.matchAll(/^\s*\.(\w+):\s*\[\s*$/gm)];
  const res = {};
  cabezas.forEach((c, i) => {
    const cuerpo = texto.slice(c.index + c[0].length, cabezas[i + 1]?.index ?? texto.length);
    const fin = cuerpo.search(/^\s*\],?\s*$/m);
    const tabla = {};
    const re = /^\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)",?\s*$/gm;
    let m;
    while ((m = re.exec(fin < 0 ? cuerpo : cuerpo.slice(0, fin)))) tabla[desescaparSwift(m[1])] = desescaparSwift(m[2]);
    res[c[1]] = tabla;
  });
  return res;
}

// Texto de todos los .swift bajo Tecla/Sources, salvo la propia tabla de la ventana.
function textoSwift(dir = fuentesSwift) {
  let out = "";
  for (const nombre of readdirSync(dir)) {
    const ruta = join(dir, nombre);
    if (statSync(ruta).isDirectory()) out += textoSwift(ruta);
    else if (nombre.endsWith(".swift") && ruta !== desktopSwift) out += readFileSync(ruta, "utf8") + "\n";
  }
  return out;
}

// ---- Literales de la ventana ----

function archivos(dir) {
  const out = [];
  for (const nombre of readdirSync(dir)) {
    const ruta = join(dir, nombre);
    if (statSync(ruta).isDirectory()) out.push(...archivos(ruta));
    else if (/\.(js|html)$/.test(nombre) && ruta !== maquetaPath) out.push(ruta);
  }
  return out.sort();
}

function desescaparJs(s) {
  try {
    return JSON.parse(`"${s}"`);
  } catch {
    return s;
  }
}

function literales(re, grupo = 1) {
  const usados = new Map(); // texto → [archivo:línea]
  for (const ruta of archivos(src)) {
    const texto = readFileSync(ruta, "utf8");
    let m;
    re.lastIndex = 0;
    while ((m = re.exec(texto))) {
      const clave = ruta.endsWith(".html") ? m[grupo].replace(/&amp;/g, "&").replace(/&quot;/g, '"') : desescaparJs(m[grupo]);
      const linea = texto.slice(0, m.index).split("\n").length;
      if (!usados.has(clave)) usados.set(clave, []);
      usados.get(clave).push(`${relative(desktop, ruta)}:${linea}`);
    }
  }
  return usados;
}

// ---- Comprobación ----

const fallos = [];
const swift = Object.fromEntries(LENGUAS.map((l) => [l, leerTablaSwift(l)]));
const clavesMac = swift.en;
const desktopTablas = leerTablaDesktop();
// Las claves en el orden de `.en`; las demás lenguas tienen que tener las mismas.
const json = {};
for (const [k, v] of Object.entries(desktopTablas.en ?? {})) json[k] = { en: v };
for (const l of LENGUAS) {
  const tabla = desktopTablas[l];
  if (!tabla) { fallos.push(`Strings+Desktop.swift no tiene la lengua «${l}»`); continue; }
  for (const [k, v] of Object.entries(tabla)) {
    if (!(k in json)) fallos.push(`Strings+Desktop.swift: «${k}» está en «${l}» pero no en «en»`);
    else json[k][l] = v;
  }
}
const swiftFuentes = textoSwift();
const enSwift = (clave) => swiftFuentes.includes(`"${clave.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n")}"`);

const ventana = literales(/(?<![\w.$])t\(\s*"((?:[^"\\]|\\.)*)"/g);
for (const [k, v] of literales(/data-t(?:-label|-title)?="([^"]*)"/g)) {
  ventana.set(k, [...(ventana.get(k) ?? []), ...v]);
}

for (const [clave, donde] of ventana) {
  if (!clavesMac.has(clave) && !(clave in json)) {
    fallos.push(`Sin traducción: «${clave}» (${donde.join(", ")})`);
  }
}

for (const [clave, trad] of Object.entries(json)) {
  if (clavesMac.has(clave)) fallos.push(`La tabla de la ventana repite un texto que ya tiene la app del Mac: «${clave}»`);
  if (!ventana.has(clave) && !enSwift(clave)) fallos.push(`Strings+Desktop.swift tiene un texto que nadie usa (ni la ventana ni Swift): «${clave}»`);
  for (const l of LENGUAS) {
    if (typeof trad?.[l] !== "string" || !trad[l].trim()) fallos.push(`Falta «${l}» para «${clave}»`);
  }
  const huecos = (s) => (s.match(/%(?:\d+\$)?(?:@|ld|d)/g) ?? []).length;
  for (const l of LENGUAS) {
    if (typeof trad?.[l] === "string" && huecos(trad[l]) !== huecos(clave)) {
      fallos.push(`«${l}» no tiene los mismos %@/%ld que «${clave}»`);
    }
  }
}

// ---- Tabla de la maqueta: lo que la ventana y mock.js piden, en cada idioma ----

function tablaMaqueta() {
  const claves = new Set(ventana.keys());
  const mock = readFileSync(join(src, "mock.js"), "utf8");
  for (const m of mock.matchAll(/(?<![\w.$])tr\(\s*"((?:[^"\\]|\\.)*)"/g)) claves.add(desescaparJs(m[1]));
  for (const m of mock.matchAll(/\b(?:key|via|detail):\s*"((?:[^"\\]|\\.)*)"/g)) claves.add(desescaparJs(m[1]));
  for (const m of mock.matchAll(/\b\d+: "((?:[^"\\]|\\.)*)"/g)) claves.add(desescaparJs(m[1]));
  for (const p of ["Supr", "Inicio", "RePág", "AvPág", "Bloq Num", "Tab", "Bloq Mayús", "Intro", "Espacio"]) claves.add(p);
  const ordenadas = [...claves].sort((a, b) => a.localeCompare(b, "es"));
  const tablas = {};
  for (const [id, l] of Object.entries(IDS)) {
    const t = {};
    for (const k of ordenadas) {
      const v = swift[l].get(k) ?? json[k]?.[l];
      if (v != null) t[k] = v;
    }
    tablas[id] = t;
  }
  return "// Generado por `node desktop/scripts/check-strings.mjs --maqueta`; no se edita a mano.\n"
    + "// Solo lo usa la maqueta del navegador (`mock.js`): en la app real la tabla llega del núcleo.\n"
    + `export const TEXTOS = ${JSON.stringify(tablas, null, 1)};\n`;
}

const maqueta = tablaMaqueta();
if (process.argv.includes("--maqueta")) {
  writeFileSync(maquetaPath, maqueta);
  console.log(`Escrito ${relative(raiz, maquetaPath)}`);
} else {
  let actual = "";
  try {
    actual = readFileSync(maquetaPath, "utf8");
  } catch {
    // falta
  }
  if (actual !== maqueta) fallos.push("src/mock-textos.js no está al día: ejecuta con --maqueta");
}

const nuevos = [...ventana.keys()].filter((k) => !clavesMac.has(k)).length;
if (fallos.length) {
  console.error(fallos.map((f) => `✗ ${f}`).join("\n"));
  console.error(`\n${fallos.length} problema(s). Textos de la ventana: ${ventana.size} (${nuevos} propios).`);
  process.exit(1);
}
console.log(`✓ ${ventana.size} textos de la ventana: ${ventana.size - nuevos} de la app del Mac, ${nuevos} propios en Strings+Desktop.swift, con en, pt, zhHans y ja.`);
