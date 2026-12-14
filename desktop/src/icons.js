// Iconos de trazo, dibujados a mano en una cuadrícula de 20 × 20. Heredan el color del texto.
import { svg } from "./dom.js";

const PATHS = {
  teclado: ["M3 5.5h14a1.5 1.5 0 0 1 1.5 1.5v6a1.5 1.5 0 0 1-1.5 1.5H3A1.5 1.5 0 0 1 1.5 13V7A1.5 1.5 0 0 1 3 5.5Z",
    "M5 8.5h.01M8 8.5h.01M11 8.5h.01M14 8.5h1.01M5 11.5h.01M7.5 11.5h5M15 11.5h.01"],
  luz: ["M10 2.5a5 5 0 0 0-3 9v2h6v-2a5 5 0 0 0-3-9Z", "M7.5 16h5M8.5 18h3"],
  copias: ["M3 4.5h14v3H3z", "M4 7.5v8a1 1 0 0 0 1 1h10a1 1 0 0 0 1-1v-8", "M8 10.5h4"],
  ajustes: ["M10 12.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5Z",
    "M10 2v2M10 16v2M4.3 4.3l1.4 1.4M14.3 14.3l1.4 1.4M2 10h2M16 10h2M4.3 15.7l1.4-1.4M14.3 5.7l1.4-1.4"],
  cable: ["M10 18v-4", "M7 14h6v-3.5a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1Z", "M8.5 9.5V6M11.5 9.5V6", "M7.5 6h5V3h-5z"],
  receptor: ["M7.5 10.5h5v7h-5z", "M5.2 6.2a6.5 6.5 0 0 1 9.6 0", "M7.4 8.4a3.4 3.4 0 0 1 5.2 0"],
  dormido: ["M15.5 12.5A6.5 6.5 0 0 1 7.5 4.5a6.5 6.5 0 1 0 8 8Z"],
  candado: ["M5.5 9h9v8h-9z", "M7.5 9V6.5a2.5 2.5 0 0 1 5 0V9", "M10 12v2"],
  pregunta: ["M10 18a8 8 0 1 0 0-16 8 8 0 0 0 0 16Z", "M7.8 7.6a2.3 2.3 0 1 1 3 2.2c-.5.2-.8.7-.8 1.2v.5", "M10 14.2h.01"],
  enchufe: ["M7 2.5v4M13 2.5v4", "M5 6.5h10v3a5 5 0 0 1-10 0Z", "M10 14.5v3"],
  carpeta: ["M2.5 5.5a1 1 0 0 1 1-1h4l1.5 2h7.5a1 1 0 0 1 1 1v7.5a1 1 0 0 1-1 1h-13a1 1 0 0 1-1-1Z"],
  copiar: ["M7 7h9v10H7z", "M4 13V3h9"],
  ok: ["M4 10.5l4 4 8-9"],
  aviso: ["M10 3l8 14H2Z", "M10 8.5v3.5M10 14.5h.01"],
  info: ["M10 18a8 8 0 1 0 0-16 8 8 0 0 0 0 16Z", "M10 9v5M10 6.2h.01"],
  rayo: ["M11 2 5 11h4.5L9 18l6-9h-4.5Z"],
  pincel: ["M13 3l4 4-7.5 7.5-4-4Z", "M5.5 10.5 3 17l6.5-2.5"],
  apagar: ["M10 2.5v6", "M5.5 5.5a6 6 0 1 0 9 0"],
};

export function icono(nombre, extra = "") {
  const el = svg("svg", {
    class: `icono ${extra}`.trim(), viewBox: "0 0 20 20", width: 20, height: 20,
    "aria-hidden": "true", focusable: "false",
  });
  for (const d of PATHS[nombre] ?? PATHS.info) el.append(svg("path", { d }));
  return el;
}

/** Pila de batería con el nivel relleno. `nivel` 0–100 o `null`. */
export function bateria(nivel, cargando) {
  const n = Math.max(0, Math.min(100, nivel ?? 0));
  const ancho = (n / 100) * 19;
  const clase = nivel == null ? "vacia" : n <= 15 ? "baja" : n <= 30 ? "media" : "bien";
  const el = svg("svg", { class: `bateria ${clase}`, viewBox: "0 0 30 14", width: 30, height: 14, "aria-hidden": "true", focusable: "false" });
  el.append(
    svg("rect", { class: "bateria-caja", x: 0.75, y: 0.75, width: 25, height: 12.5, rx: 3.5 }),
    svg("rect", { class: "bateria-polo", x: 27, y: 4.5, width: 2.2, height: 5, rx: 1 }),
    svg("rect", { class: "bateria-nivel", x: 3.75, y: 3.75, width: ancho, height: 6.5, rx: 1.5 }),
  );
  if (cargando) el.append(svg("path", { class: "bateria-rayo", d: "M14.5 2.5 10.5 7.6h3.2L12 11.5l4.2-5.3h-3.2Z" }));
  return el;
}
