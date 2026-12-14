// Textos de la ventana. La clave es el texto en español; la tabla llega del núcleo en el mensaje
// `strings` (vacía en español). `scripts/check-strings.mjs` comprueba que cada llamada a `t` y cada
// atributo `data-t` de `src/` tenga traducción.

let table = {};

export function setStrings(msg) {
  table = msg && msg.table && typeof msg.table === "object" ? msg.table : {};
}

/** Traduce `key` y rellena `%@`, `%ld`, `%1$@`… con `args`, en orden. `%%` es un `%`. */
export function t(key, ...args) {
  const text = typeof table[key] === "string" ? table[key] : key;
  let next = 0;
  return text.replace(/%(?:(\d+)\$)?(@|ld|d|%)/g, (_, pos, kind) => {
    if (kind === "%") return "%";
    const value = pos ? args[Number(pos) - 1] : args[next++];
    return value == null ? "" : String(value);
  });
}

/** Rellena los textos fijos del HTML: `data-t` (contenido), `data-t-label` (aria-label) y
 *  `data-t-title` (title). */
export function applyStatic(root = document) {
  for (const el of root.querySelectorAll("[data-t]")) el.textContent = t(el.dataset.t);
  for (const el of root.querySelectorAll("[data-t-label]")) el.setAttribute("aria-label", t(el.dataset.tLabel));
  for (const el of root.querySelectorAll("[data-t-title]")) el.setAttribute("title", t(el.dataset.tTitle));
}

/** Etiqueta BCP 47 para `lang` (elige las fuentes CJK correctas). */
export function langTag(id) {
  const v = String(id || "es");
  if (/^zh/i.test(v)) return "zh-Hans";
  return v.split(/[-_]/)[0].toLowerCase();
}
