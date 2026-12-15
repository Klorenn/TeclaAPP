// Arranque de la ventana: tema, idioma, navegación, cabecera, diálogo de confirmación, estado de
// error y teclas pulsadas. Cada sección vive en `views/`.
import * as puente from "./bridge.js";
import { t, setStrings, applyStatic, langTag } from "./i18n.js";
import { h, setText, attr, show } from "./dom.js";
import { icono } from "./icons.js";
import { crearCabecera } from "./views/cabecera.js";
import { crearTeclado } from "./views/teclado.js";
import { crearIluminacion } from "./views/iluminacion.js";
import { crearCopias } from "./views/copias.js";
import { crearGeneral } from "./views/general.js";
import { crearDialogo } from "./views/dialogo.js";

const SECCIONES = [
  { id: "teclado", icono: "teclado", texto: () => t("Teclado") },
  { id: "iluminacion", icono: "luz", texto: () => t("Iluminación") },
  { id: "copias", icono: "copias", texto: () => t("Copias") },
  { id: "general", icono: "ajustes", texto: () => t("General") },
];

let estado = null;
let seccionActual = "teclado";
let falloNucleo = false;

const $ = (id) => document.getElementById(id);

// ---- Tostada: avisos breves (respuestas con error, «copiado») ----

let tostadaTimer = null;
function tostada(texto, error = false) {
  const el = $("tostada");
  el.classList.toggle("error", error);
  el.textContent = texto;
  el.classList.add("visible");
  clearTimeout(tostadaTimer);
  tostadaTimer = setTimeout(() => el.classList.remove("visible"), error ? 6000 : 2500);
}

/** Manda un pedido; si el núcleo dice que no, lo cuenta en una tostada. */
function enviar(cmd, data) {
  return pedir(cmd, data).catch(() => null);
}

/** Como `enviar`, pero la promesa falla si el núcleo dijo que no (para quien necesita saberlo). */
let tecladoVisible = null;
function pedir(cmd, data) {
  if (tecladoVisible && (cmd.startsWith("lighting.") || cmd.startsWith("confirm.") || cmd === "backup.now")) {
    data = { ...data, keyboard: tecladoVisible };
  }
  return puente.send(cmd, data).catch((err) => {
    if (!falloNucleo && err && err.message) tostada(err.message, true);
    throw err;
  });
}

// El selector espera la nueva foto antes de dejar editar el otro teclado.
let destino = null;
function terminarCambio() {
  destino = null;
  $("contenido").inert = false;
}
const ctx = {
  cambiarTeclado(keyboard) {
    vistas.iluminacion.vaciar();
    destino = keyboard;
    $("contenido").inert = true;
    return pedir("keyboard.select", { keyboard }).catch(() => {
      terminarCambio();
      dibujar();
    });
  },
  enviar,
  pedir,
  carcasa: (nombre, args) => puente.shellCall(nombre, args),
  ir: (id) => irA(id, true),
  tostada,
};

// ---- Apariencia ----

const oscuroSistema = window.matchMedia("(prefers-color-scheme: dark)");
function aplicarApariencia() {
  const pedido = estado?.app?.appearance ?? "system";
  const tema = pedido === "dark" || (pedido === "system" && oscuroSistema.matches) ? "dark" : "light";
  document.documentElement.dataset.theme = tema;
}
oscuroSistema.addEventListener("change", aplicarApariencia);

// ---- Navegación lateral ----

const botonesLateral = new Map();
function montarLateral() {
  const lista = $("lateral");
  for (const s of SECCIONES) {
    const etiqueta = h("span", { class: "lateral-texto" });
    const boton = h("button", {
      type: "button", class: "lateral-boton", id: `ir-${s.id}`, "aria-controls": `seccion-${s.id}`,
      onclick: () => irA(s.id, true),
    }, icono(s.icono), etiqueta);
    // Flechas arriba/abajo entre secciones, como en una lista de ajustes.
    boton.addEventListener("keydown", (ev) => {
      if (ev.key !== "ArrowDown" && ev.key !== "ArrowUp") return;
      ev.preventDefault();
      const i = SECCIONES.findIndex((x) => x.id === s.id);
      const j = (i + (ev.key === "ArrowDown" ? 1 : SECCIONES.length - 1)) % SECCIONES.length;
      botonesLateral.get(SECCIONES[j].id).boton.focus();
    });
    lista.append(h("li", null, boton));
    botonesLateral.set(s.id, { boton, etiqueta, seccion: s });
  }
}

function textosLateral() {
  for (const { etiqueta, seccion } of botonesLateral.values()) setText(etiqueta, seccion.texto());
}

function irA(id, enfocar = false) {
  seccionActual = id;
  for (const s of SECCIONES) {
    const activa = s.id === id;
    show($(`seccion-${s.id}`), activa);
    attr(botonesLateral.get(s.id).boton, "aria-current", activa ? "page" : null);
  }
  $("contenido").scrollTop = 0;
  if (enfocar) $(`seccion-${id}`).focus({ preventScroll: true });
  try {
    history.replaceState(null, "", `${location.pathname}${location.search}#${id}`);
  } catch {
    // Algunas vistas web no dejan tocar el historial; da igual.
  }
}

// ---- Teclas pulsadas: el núcleo no envía nada al teclado mientras se escribe ----

const LATIDO_MS = 2000;
const SILENCIO_TECLA_MS = 20_000; // el núcleo da por caducado lo que lleva 5 s (foco) o 30 s (tecla) sin noticias
const pulsadas = new Set();
let algunaPulsada = false;
let ultimaTecla = 0; // performance.now() del último keydown (con repeticiones) o keyup
function mandarTeclas() {
  puente.send("keyActivity", { down: algunaPulsada }).catch(() => {});
}
function avisarTeclas() {
  const ahora = pulsadas.size > 0;
  if (ahora === algunaPulsada) return;
  algunaPulsada = ahora;
  mandarTeclas();
}
window.addEventListener("keydown", (ev) => { ultimaTecla = performance.now(); pulsadas.add(ev.code || ev.key); avisarTeclas(); }, true);
// Una tecla que ya estaba abajo antes de que la ventana llegara delante no manda `keydown`, pero sí
// deja ver su modificador en los eventos del puntero y su `keyup` al soltarse.
const MODIFICADORES = [["shiftKey", "mod:shift", "Shift"], ["ctrlKey", "mod:ctrl", "Control"],
  ["altKey", "mod:alt", "Alt"], ["metaKey", "mod:meta", "Meta"]];
function verModificadores(ev) {
  if (!delante()) return;
  for (const [marca, entrada] of MODIFICADORES) {
    if (ev[marca]) { pulsadas.add(entrada); ultimaTecla = performance.now(); }
    else pulsadas.delete(entrada);
  }
  avisarTeclas();
}
function soltarTecla(ev) {
  ultimaTecla = performance.now();
  let habia = pulsadas.delete(ev.code || ev.key);
  const mod = MODIFICADORES.find((m) => m[2] === ev.key);
  if (mod && pulsadas.delete(mod[1])) habia = true;
  avisarTeclas();
  // Soltar una tecla que no vimos bajar: el núcleo reinicia su espera con cada aviso, así que se avisa.
  if (!habia && ev.isTrusted !== false && pulsadas.size === 0) mandarTeclas();
}
window.addEventListener("keyup", soltarTecla, true);
for (const tipo of ["pointerdown", "pointermove", "pointerup"]) window.addEventListener(tipo, verModificadores, true);
window.addEventListener("blur", () => { pulsadas.clear(); avisarTeclas(); });
document.addEventListener("visibilitychange", () => {
  if (document.hidden) { pulsadas.clear(); avisarTeclas(); }
});

// ---- Ventana delante: donde el sistema no dice si se escribe en otra aplicación (Wayland), el
// núcleo solo habla con el teclado mientras esta ventana está delante. Falla hacia «no»: el núcleo
// lo da por caducado si deja de oírnos, así que `true` se repite como latido. ----

const delante = () => document.hasFocus() && !document.hidden;
let focoEnviado = null; // último valor mandado; solo evita repetir `false`
let ultimoPuntero = 0;
function mandarFoco(valor) {
  focoEnviado = valor;
  puente.send("windowFocus", { focused: valor }).catch(() => {});
}
function avisarFoco() {
  const ahora = delante();
  if (ahora || focoEnviado !== false) mandarFoco(ahora);
}
function avisarPuntero() {
  const t = performance.now();
  if (!delante() || t - ultimoPuntero < 1000) return;
  ultimoPuntero = t;
  mandarFoco(true);
}
window.addEventListener("focus", avisarFoco);
window.addEventListener("blur", avisarFoco);
window.addEventListener("pagehide", () => { if (focoEnviado !== false) mandarFoco(false); });
document.addEventListener("visibilitychange", avisarFoco);
window.addEventListener("pointermove", avisarPuntero, true);
window.addEventListener("pointerdown", avisarPuntero, true);
// Un solo reloj para toda la página: latido de foco y de tecla pulsada.
setInterval(() => {
  avisarFoco();
  if (!delante()) { pulsadas.clear(); avisarTeclas(); } // por si se perdió un blur
  else if (pulsadas.size > 0) {
    // Una tecla de verdad pulsada repite `keydown`; 20 s sin ningún evento es un `keyup` perdido o
    // un modificador quieto. Si no se suelta, la tecla fantasma taparía las siguientes y el núcleo callaría.
    if (performance.now() - ultimaTecla > SILENCIO_TECLA_MS) { pulsadas.clear(); avisarTeclas(); }
    else mandarTeclas();
  }
}, LATIDO_MS);
/** Con el puente listo, o con el núcleo recién relanzado (que no sabe nada): se cuenta todo de nuevo. */
function reanunciar(relanzado) {
  if (relanzado === true) mandarFoco(delante());
  else avisarFoco();
  if (algunaPulsada) mandarTeclas();
}

// ---- Pie de la barra lateral: versión y «Demostración» ----

function actualizarPie(s) {
  const pie = $("lateral-pie");
  const clave = `${s.app.version}|${s.app.build}|${s.app.language}`;
  if (pie.dataset.clave === clave) return;
  pie.dataset.clave = clave;
  pie.replaceChildren(
    h("span", { class: "lateral-version" }, `Tecla ${s.app.version} (${s.app.build})`),
    h("span", { class: "etiqueta beta" }, t("Beta")),
  );
}

// ---- Renglón bajo la cabecera (`app.focusNote`): solo se toca si el texto cambia ----

function actualizarNota(s) {
  const texto = s.app.focusNote || "";
  const nota = $("nota-ventana");
  if (nota.textContent === texto) return;
  setText(nota, texto);
  show(nota, Boolean(texto));
}

// ---- Montaje ----

const vistas = {};
let dialogo;
let cabecera;

function montar() {
  montarLateral();
  cabecera = crearCabecera($("cabecera"), ctx);
  vistas.teclado = crearTeclado($("seccion-teclado"), ctx);
  vistas.iluminacion = crearIluminacion($("seccion-iluminacion"), ctx);
  vistas.copias = crearCopias($("seccion-copias"), ctx);
  vistas.general = crearGeneral($("seccion-general"), ctx);
  dialogo = crearDialogo($("dialogo"), ctx);
  const inicial = location.hash.slice(1);
  irA(SECCIONES.some((s) => s.id === inicial) ? inicial : "teclado");
}

function dibujar() {
  // Con la pantalla de fallo puesta no se dibuja nada (ni se abre el diálogo) hasta otro `state`.
  if (!estado || falloNucleo) return;
  const s = estado;
  tecladoVisible = s.keyboards?.find(k => k.selected)?.id ?? null;
  document.documentElement.lang = langTag(s.app.language);
  document.documentElement.dataset.platform = s.app.platform || "linux";
  aplicarApariencia();
  applyStatic();
  textosLateral();
  actualizarPie(s);
  cabecera.actualizar(s);
  actualizarNota(s);
  for (const v of Object.values(vistas)) v.actualizar(s);
  if (destino && (s.keyboards?.some(k => k.selected && k.id === destino)
    || !s.keyboards?.some(k => k.id === destino))) terminarCambio();
  dialogo.actualizar(s);
  const aviso = $("aviso-conexion");
  setText(aviso, s.connection?.message ?? "");
  aviso.classList.toggle("visible", Boolean(s.connection?.message));
}

let pendienteDibujo = null; // { cancelar } del dibujo en cola
function pedirDibujo() {
  if (pendienteDibujo) return;
  const listo = () => {
    pendienteDibujo = null;
    dibujar();
  };
  // Con la ventana oculta (en la bandeja) no hay cuadros de animación: se dibuja igual.
  if (document.hidden) {
    const t = setTimeout(listo, 50);
    pendienteDibujo = { cancelar: () => clearTimeout(t) };
  } else {
    const r = requestAnimationFrame(listo);
    pendienteDibujo = { cancelar: () => cancelAnimationFrame(r) };
  }
}

function mostrarFallo(texto) {
  terminarCambio();
  vistas.iluminacion.cancelar();
  falloNucleo = true;
  if (pendienteDibujo) {
    pendienteDibujo.cancelar();
    pendienteDibujo = null;
  }
  applyStatic($("fallo"));
  $("fallo-texto").textContent = texto || "—";
  show($("fallo"), true);
  show($("app"), false);
  show($("cargando"), false);
  if (dialogo) dialogo.cerrar();
}

window.addEventListener("hashchange", () => {
  const id = location.hash.slice(1);
  if (SECCIONES.some((s) => s.id === id) && id !== seccionActual) irA(id);
});

puente.onStrings((msg) => {
  setStrings(msg);
  pedirDibujo();
});

puente.onState((s) => {
  const cambio = estado?.keyboard?.code !== s.keyboard?.code;
  if (cambio) vistas.iluminacion.cancelar();
  estado = s;
  if (falloNucleo) {
    // La carcasa volvió a arrancar el núcleo.
    falloNucleo = false;
    show($("fallo"), false);
    reanunciar(true);
  }
  show($("cargando"), false);
  show($("app"), true);
  pedirDibujo();
});

puente.onCoreError((texto) => mostrarFallo(texto));

montar();
applyStatic();
puente.start().then(() => reanunciar(false), (err) => mostrarFallo(err && err.message));
