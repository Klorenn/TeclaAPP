// Pequeñas ayudas para crear y actualizar elementos sin HTML en cadenas (la página corre con una
// CSP estricta: nada de atributos `style` ni manejadores en línea).

const SVG = "http://www.w3.org/2000/svg";

/** Crea un elemento. `props`: `class`, `text`, `style` (objeto de propiedades CSS), `on…`
 *  (escuchadores), o cualquier atributo. `null`/`false` no se ponen. */
export function h(tag, props, ...kids) {
  const el = document.createElement(tag);
  setProps(el, props);
  append(el, kids);
  return el;
}

export function svg(tag, props, ...kids) {
  const el = document.createElementNS(SVG, tag);
  setProps(el, props);
  append(el, kids);
  return el;
}

function setProps(el, props) {
  if (!props) return;
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k === "class") el.setAttribute("class", v);
    else if (k === "text") el.textContent = v;
    else if (k === "style") for (const [p, val] of Object.entries(v)) el.style.setProperty(p, val);
    else if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? "" : String(v));
  }
}

function append(el, kids) {
  for (const c of kids.flat(Infinity)) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : String(c));
  }
}

/** Cambia el texto solo si es distinto (no molesta a los lectores de pantalla). */
export function setText(el, text) {
  const v = text ?? "";
  if (el.textContent !== v) el.textContent = v;
}

/** Pone o quita un atributo. */
export function attr(el, name, value) {
  if (value == null || value === false) el.removeAttribute(name);
  else {
    const v = value === true ? "" : String(value);
    if (el.getAttribute(name) !== v) el.setAttribute(name, v);
  }
}

export function show(el, visible) {
  el.hidden = !visible;
}

/** Reemplaza los hijos de `el`. */
export function replaceKids(el, ...kids) {
  el.replaceChildren();
  append(el, kids);
}

/**
 * Envía como mucho una vez cada `ms`, y siempre el último valor. `.flush()` manda ya lo que esté
 * esperando (antes de otra orden que deba llegar después).
 */
export function throttle(fn, ms = 60) {
  let timer = null;
  let pending = null;
  const tick = () => {
    if (pending) {
      const args = pending;
      pending = null;
      fn(...args);
      timer = setTimeout(tick, ms);
    } else {
      timer = null;
    }
  };
  const llamar = (...args) => {
    if (timer) {
      pending = args;
    } else {
      fn(...args);
      timer = setTimeout(tick, ms);
    }
  };
  llamar.cancelar = () => {
    clearTimeout(timer);
    timer = null;
    pending = null;
  };
  llamar.flush = () => {
    if (!pending) return;
    const args = pending;
    pending = null;
    fn(...args);
  };
  return llamar;
}
