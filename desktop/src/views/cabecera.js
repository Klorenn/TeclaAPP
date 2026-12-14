// Cabecera: nombre del teclado, cómo está conectado y la batería. Siempre visible.
import { h, setText, show } from "../dom.js";
import { icono, bateria } from "../icons.js";
import { t } from "../i18n.js";

const ICONO_CONEXION = {
  cable: "cable", connected: "receptor", connecting: "teclado", asleep: "dormido",
  noReceiver: "enchufe", noPermission: "candado", unknownModel: "pregunta", recognized: "teclado",
};

export function crearCabecera(raiz) {
  const marco = h("div", { class: "cabecera-icono" });
  const titulo = h("h1", { class: "cabecera-titulo", id: "cabecera-titulo" });
  const demo = h("span", { class: "etiqueta demo" });
  const detalle = h("p", { class: "cabecera-detalle" });

  const batEtiqueta = h("span", { class: "cabecera-bat-etiqueta" });
  const batDibujo = h("span", { class: "cabecera-bat-dibujo" });
  const batTitulo = h("span", { class: "cabecera-bat-titulo" });
  const batDetalle = h("span", { class: "cabecera-bat-detalle" });
  const bat = h("div", { class: "cabecera-bateria", role: "group" },
    batEtiqueta, h("span", { class: "cabecera-bat-fila" }, batDibujo, batTitulo), batDetalle);

  raiz.append(
    marco,
    h("div", { class: "cabecera-texto" }, h("div", { class: "cabecera-fila" }, titulo, demo), detalle),
    bat,
  );

  let ultimoIcono = "";
  let ultimaBat = "";

  return {
    actualizar(s) {
      const c = s.connection || {};
      const nombre = ICONO_CONEXION[c.kind] || "teclado";
      if (nombre !== ultimoIcono) {
        marco.replaceChildren(icono(nombre));
        marco.dataset.kind = c.kind || "";
        ultimoIcono = nombre;
      }
      setText(titulo, c.title || "Tecla");
      setText(detalle, c.detail || "");
      setText(demo, t("Demostración"));
      show(demo, Boolean(s.app?.demo));

      // Como en el Mac: el bloque siempre está; sin lectura dice «—» y, debajo, «Batería sin lectura».
      const b = s.battery;
      setText(batEtiqueta, t("Batería"));
      setText(batTitulo, b ? b.title : "—");
      setText(batDetalle, b ? b.detail || "" : t("Batería sin lectura"));
      show(batDetalle, Boolean(!b || b.detail));
      const etiqueta = b ? [t("Batería"), b.title, b.detail].filter(Boolean).join(", ") : t("Batería sin lectura");
      bat.setAttribute("aria-label", etiqueta);
      const clave = b ? `${b.level}|${b.charging}` : "";
      if (clave !== ultimaBat) {
        batDibujo.replaceChildren(b ? bateria(b.level, b.charging) : "");
        ultimaBat = clave;
      }
    },
  };
}
