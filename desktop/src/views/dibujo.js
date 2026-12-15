// El dibujo del teclado. En «Personalizado» cada tecla es un botón que se elige y se pinta (clic,
// arrastrar, o con el teclado: flechas para moverse, Espacio para elegir, Ctrl+A todas, Esc
// ninguna). En los demás efectos muestra el color de forma tranquila, sin animación.
import { h, attr, setText } from "../dom.js";
import { t } from "../i18n.js";

const TAPA = [42, 44, 58];        // color de la tecla apagada
const LEYENDA = [196, 199, 218];  // color de la leyenda apagada
const MAX_BAJO = 1.25;            // la parte baja de una tecla alta mide como mucho 1,25 u

function hexRgb(hex) {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex || "");
  if (!m) return null;
  const n = parseInt(m[1], 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}
const mezcla = (a, b, k) => a.map((v, i) => Math.round(v * k + b[i] * (1 - k)));
const rgb = (c) => `rgb(${c[0]} ${c[1]} ${c[2]})`;
const rgba = (c, a) => `rgb(${c[0]} ${c[1]} ${c[2]} / ${a.toFixed(3)})`;
const esNegro = (c) => !c || c[0] + c[1] + c[2] < 24;

function hslRgb(hue, s = 0.95, l = 0.55) {
  const k = (n) => (n + hue / 30) % 12;
  const a = s * Math.min(l, 1 - l);
  const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)));
  return [f(0), f(8), f(4)].map((v) => Math.round(v * 255));
}

export function crearDibujo(alCambiarSeleccion, soloVista = false) {
  const kb = h("div", { class: "kb" });
  const nota = h("div", { class: "kb-nota", hidden: true });
  const marco = h("div", { class: "kb-marco" }, kb, nota);

  let teclas = [];          // [{k, el, tapa}]
  let porId = new Map();
  let firma = "";
  let interactivo = false;
  let columnas = 1;
  let filas = 1;
  const seleccion = new Set();
  let foco = null;          // id con tabindex 0

  // Unidad de tecla en píxeles, según el ancho disponible.
  const medir = () => {
    const ancho = marco.clientWidth - 2 * parseFloat(getComputedStyle(marco).paddingLeft || "0");
    if (ancho <= 0) return;
    const u = ancho / columnas;
    kb.style.setProperty("--u", `${u}px`);
    kb.style.setProperty("height", `${u * filas}px`);
    if (u !== ultimaU) {
      ultimaU = u;
      ajustarLeyendas();
    }
  };
  let ultimaU = 0;

  // Las leyendas largas («Inicio», «Bloq Num»…) no bajan de 9 px (lo pone la hoja de estilos); si
  // así no caben, se abrevian: primero sin las vocales de dentro de cada palabra («RePág» → «RPg»),
  // y si aún no, se corta. El nombre entero queda en `title` (y en `aria-label` al editar).
  const VOCAL = /[aeiouáéíóúàèìòùâêîôûäëïöüãõ]/;
  function abreviar(texto) {
    return texto.split(" ").map((p) => [...p].filter((c, i) => i === 0 || !VOCAL.test(c)).join("")).join(" ");
  }
  const cabe = (tapa) => tapa.scrollWidth <= tapa.clientWidth + 0.5 && tapa.scrollHeight <= tapa.clientHeight + 0.5;
  function ajustarLeyendas() {
    for (const t2 of teclas) {
      if (!t2.el.classList.contains("palabra")) continue;
      const leyenda = t2.tapa.firstChild;
      const entero = t2.k.label;
      leyenda.textContent = entero;
      if (cabe(t2.tapa)) { attr(t2.el, "title", t2.el.disabled ? t("Esta tecla no tiene luz propia") : null); continue; }
      const corto = abreviar(entero);
      const letras = [...(corto.length < entero.length ? corto : entero)];
      let n = letras.length;
      leyenda.textContent = letras.join("");
      while (n > 1 && !cabe(t2.tapa)) leyenda.textContent = letras.slice(0, --n).join("").trimEnd();
      if (!t2.el.disabled) attr(t2.el, "title", entero);
    }
  }
  new ResizeObserver(medir).observe(marco);

  // ---- Selección ----
  const avisar = () => alCambiarSeleccion([...seleccion]);
  const marcar = (id, elegida) => {
    const t2 = porId.get(id);
    if (!t2 || t2.k.index == null) return;
    if (elegida) seleccion.add(id); else seleccion.delete(id);
    attr(t2.el, "aria-pressed", elegida ? "true" : "false");
    t2.el.classList.toggle("elegida", elegida);
  };

  let arrastre = null;      // {modo: true=elegir|false=quitar, vistos:Set}
  kb.addEventListener("pointerdown", (ev) => {
    if (!interactivo || ev.button !== 0) return;
    const el = ev.target.closest(".key");
    if (!el || el.disabled) return;
    const id = Number(el.dataset.id);
    ev.preventDefault();
    el.focus({ preventScroll: true });
    moverFoco(id, false);
    arrastre = { modo: !seleccion.has(id), vistos: new Set([id]), ultimo: [ev.clientX, ev.clientY] };
    marcar(id, arrastre.modo);
    kb.setPointerCapture(ev.pointerId);
  });
  const tocar = (x, y) => {
    const el = document.elementFromPoint(x, y)?.closest?.(".key");
    if (!el || !kb.contains(el) || el.disabled) return;
    const id = Number(el.dataset.id);
    if (arrastre.vistos.has(id)) return;
    arrastre.vistos.add(id);
    marcar(id, arrastre.modo);
  };
  kb.addEventListener("pointermove", (ev) => {
    if (!arrastre) return;
    // Un arrastre rápido salta teclas entre dos eventos: se recorre el tramo en pasos cortos.
    const [x0, y0] = arrastre.ultimo;
    const paso = Math.max(4, (parseFloat(kb.style.getPropertyValue("--u")) || 28) / 3);
    const n = Math.min(200, Math.ceil(Math.hypot(ev.clientX - x0, ev.clientY - y0) / paso));
    for (let i = 1; i <= n; i++) tocar(x0 + ((ev.clientX - x0) * i) / n, y0 + ((ev.clientY - y0) * i) / n);
    arrastre.ultimo = [ev.clientX, ev.clientY];
  });
  const fin = () => {
    if (!arrastre) return;
    arrastre = null;
    avisar();
  };
  kb.addEventListener("pointerup", fin);
  kb.addEventListener("pointercancel", fin);
  kb.addEventListener("lostpointercapture", fin);

  // Teclado: Enter/Espacio llegan como «click» con detail 0.
  kb.addEventListener("click", (ev) => {
    if (!interactivo || ev.detail !== 0) return;
    const el = ev.target.closest(".key");
    if (!el || el.disabled) return;
    const id = Number(el.dataset.id);
    marcar(id, !seleccion.has(id));
    avisar();
  });

  const centro = (k) => ({ x: k.x + k.width / 2, y: k.row + (k.tall ? 1 : 0.5) });
  function vecina(id, dir) {
    const actual = porId.get(id);
    if (!actual) return null;
    const a = centro(actual.k);
    let mejor = null;
    let puntos = Infinity;
    for (const t2 of teclas) {
      if (t2.k.id === id) continue;
      const b = centro(t2.k);
      const dx = b.x - a.x;
      const dy = b.y - a.y;
      let principal;
      let lateral;
      if (dir === "ArrowRight") { principal = dx; lateral = dy; }
      else if (dir === "ArrowLeft") { principal = -dx; lateral = dy; }
      else if (dir === "ArrowDown") { principal = dy; lateral = dx; }
      else { principal = -dy; lateral = dx; }
      if (principal < 0.3) continue;
      const p = principal + Math.abs(lateral) * (dir === "ArrowRight" || dir === "ArrowLeft" ? 6 : 1.5);
      if (p < puntos) { puntos = p; mejor = t2.k.id; }
    }
    return mejor;
  }

  function moverFoco(id, enfocar = true) {
    if (foco != null && porId.get(foco)) porId.get(foco).el.tabIndex = -1;
    foco = id;
    const t2 = porId.get(id);
    if (!t2) return;
    t2.el.tabIndex = 0;
    if (enfocar) t2.el.focus();
  }

  kb.addEventListener("keydown", (ev) => {
    if (!interactivo) return;
    const el = ev.target.closest(".key");
    if (!el) return;
    const id = Number(el.dataset.id);
    if (ev.key.startsWith("Arrow")) {
      const n = vecina(id, ev.key);
      if (n != null) moverFoco(n);
      ev.preventDefault();
    } else if (ev.key === "Home" || ev.key === "End") {
      const fila = teclas.filter((x) => x.k.row === porId.get(id).k.row);
      const destino = ev.key === "Home" ? fila[0] : fila[fila.length - 1];
      if (destino) moverFoco(destino.k.id);
      ev.preventDefault();
    } else if ((ev.ctrlKey || ev.metaKey) && ev.key.toLowerCase() === "a") {
      for (const x of teclas) marcar(x.k.id, true);
      avisar();
      ev.preventDefault();
    } else if (ev.key === "Escape" && seleccion.size) {
      for (const x of [...seleccion]) marcar(x, false);
      avisar();
      ev.preventDefault();
      ev.stopPropagation();
    }
  });

  // ---- Construcción ----
  function construir(layout, modoInteractivo, unaZona) {
    columnas = layout.columns || 1;
    filas = layout.rows || 1;
    interactivo = modoInteractivo;
    teclas = [];
    porId = new Map();
    kb.replaceChildren();
    if (interactivo) {
      kb.setAttribute("role", "group");
      kb.setAttribute("aria-label", t("Dibujo del teclado"));
      kb.removeAttribute("aria-hidden");
    } else {
      kb.removeAttribute("role");
      kb.removeAttribute("aria-label");
      kb.setAttribute("aria-hidden", "true");
    }
    for (const k of layout.keys || []) {
      const tapa = h("span", { class: "key-tapa" }, h("span", { class: "key-leyenda" }, k.label));
      const el = h(interactivo ? "button" : "span", {
        class: `key${k.tall ? " alta" : ""}${k.index == null && !unaZona ? " sin-luz" : ""}`,
        "data-id": k.id,
      }, tapa);
      el.style.setProperty("--x", k.x);
      el.style.setProperty("--r", k.row);
      el.style.setProperty("--w", k.width);
      el.style.setProperty("--h", k.tall ? 2 : 1);
      if (k.label.length > 3) el.classList.add("palabra");
      if (k.tall && k.width > MAX_BAJO) {
        // Intro ISO: una L. Arriba todo el ancho; abajo 1,25 u pegado a la derecha.
        const corte = ((k.width - MAX_BAJO) / k.width) * 100;
        tapa.style.setProperty("clip-path", `polygon(0 0, 100% 0, 100% 100%, ${corte}% 100%, ${corte}% 50%, 0 50%)`);
      }
      if (interactivo) {
        el.type = "button";
        el.tabIndex = -1;
        el.setAttribute("aria-pressed", "false");
        if (k.index == null) {
          el.disabled = true;
          el.title = t("Esta tecla no tiene luz propia");
        }
      }
      kb.append(el);
      teclas.push({ k, el, tapa });
      porId.set(k.id, { k, el, tapa });
    }
    // Quita de la selección lo que ya no existe y elige quién recibe el foco con Tab.
    for (const id of [...seleccion]) if (!porId.has(id) || porId.get(id).k.index == null) seleccion.delete(id);
    for (const id of seleccion) marcar(id, true);
    if (interactivo) {
      const primera = teclas.find((x) => x.k.index != null);
      foco = null;
      if (primera) moverFoco(primera.k.id, false);
    }
    ultimaU = 0; // teclas nuevas: hay que volver a ajustar las leyendas
    medir();
  }

  function pintarTecla(t2, color, fuerza) {
    const c = hexRgb(color);
    const { tapa, el } = t2;
    if (esNegro(c) || fuerza <= 0) {
      tapa.style.setProperty("background-color", rgb(TAPA));
      tapa.style.setProperty("color", rgb(LEYENDA));
      tapa.style.setProperty("box-shadow", "none");
      el.classList.add("apagada");
      return;
    }
    el.classList.remove("apagada");
    tapa.style.setProperty("background-color", rgb(mezcla(c, TAPA, 0.34 * fuerza)));
    tapa.style.setProperty("color", rgb(mezcla(mezcla(c, [255, 255, 255], 0.55), LEYENDA, Math.min(1, 0.35 + fuerza))));
    tapa.style.setProperty("box-shadow", `0 0 calc(var(--u) * 0.32) ${rgba(c, 0.55 * fuerza)}`);
  }

  return {
    el: marco,
    seleccion: () => [...seleccion],
    elegirTodas() {
      for (const x of teclas) marcar(x.k.id, true);
      avisar();
    },
    quitarSeleccion() {
      for (const x of [...seleccion]) marcar(x, false);
      avisar();
    },
    actualizar(s) {
      const layout = s.keyboard?.layout;
      const d = s.lighting?.draft;
      if (!layout || !d) return;
      const editable = Boolean(!soloVista && d.custom && d.perKey && d.perKeyEditable);
      const unaZona = s.connection?.kind === "builtIn" && !d.perKey;
      const nueva = `${JSON.stringify(layout)}|${unaZona}|${editable}|${s.app?.language}`;
      if (nueva !== firma) {
        if (!firma.startsWith(JSON.stringify(layout))) seleccion.clear();
        firma = nueva;
        construir(layout, editable, unaZona);
        avisar();
      }
      marco.classList.toggle("editable", editable);

      // Nota sobre el dibujo (colores sin leer, aproximado…)
      let textoNota = "";
      if (d.custom && !d.perKey) textoNota = d.perKeyNote || t("Los colores de las teclas todavía no se han leído.");
      else if (d.custom && !d.perKeyEditable && !soloVista) textoNota = d.perKeyNote || "";
      nota.hidden = !textoNota;
      setText(nota, textoNota);
      marco.classList.toggle("con-nota", Boolean(textoNota) && !d.perKey);

      const max = s.lighting.maxBrightness || 1;
      const fuerza = d.usesBrightness ? Math.max(0, Math.min(1, 0.25 + 0.75 * (d.brightness / max))) : 1;
      const apagado = !d.custom && d.effect === 0;  // «Apagado» es el efecto 0 en todos los modelos
      for (const t2 of teclas) {
        const k = t2.k;
        let color = null;
        if (k.index == null && !unaZona) color = null;
        else if (d.custom) color = d.perKey ? d.perKey[k.index] : null;
        else if (apagado || (d.usesBrightness && d.brightness === 0)) color = null;
        else if (d.showsColor && d.color && !d.multicolor) color = d.color;
        else {
          // Arcoíris: con «Multicolor», o si el efecto no guarda un color propio.
          const tono = unaZona ? 150 : (k.x + k.width / 2) / columnas * 300;
          const c = hslRgb(tono);
          color = `#${c.map((v) => v.toString(16).padStart(2, "0")).join("")}`;
        }
        pintarTecla(t2, color, d.custom ? 1 : fuerza);
        if (interactivo) {
          const nombre = k.label;
          const estado = k.index == null ? "" : esNegro(hexRgb(color)) ? t("apagada") : t("encendida");
          attr(t2.el, "aria-label", estado ? `${nombre}, ${estado}` : nombre);
        }
      }
    },
  };
}
