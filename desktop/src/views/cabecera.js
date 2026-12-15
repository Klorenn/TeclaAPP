// Cabecera: nombre del teclado, cómo está conectado y la batería. Siempre visible.
import { h, setText, show } from "../dom.js";
import { icono, bateria } from "../icons.js";
import { t } from "../i18n.js";

const ICONO_CONEXION = {
  builtIn: "teclado", cable: "cable", connected: "receptor", connecting: "teclado", asleep: "dormido",
  noReceiver: "enchufe", noPermission: "candado", unknownModel: "pregunta", recognized: "teclado",
};

export function crearCabecera(raiz, ctx) {
  const marco = h("div", { class: "cabecera-icono" });
  const selector = h("select", { id: "selector-teclado", class: "selector", hidden: true });
  let elegido = "";
  let firma = "";
  selector.addEventListener("change", () => {
    const nuevo = selector.value;
    selector.value = elegido;
    if (nuevo !== elegido) ctx.cambiarTeclado(nuevo);
  });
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
    h("div", { class: "cabecera-texto" }, h("div", { class: "cabecera-fila" }, titulo, selector, demo), detalle),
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
        ultimoIcono = nombre;
      }
      marco.dataset.kind = c.kind || "";
      setText(titulo, c.title || "Tecla");
      setText(detalle, c.detail || "");
      setText(demo, t("Demostración"));
      show(demo, Boolean(s.app?.demo));

      const lista = s.keyboards || [];
      const varios = lista.length > 1;
      show(selector, varios);
      titulo.classList.toggle("fuera-de-vista", varios);
      selector.setAttribute("aria-label", t("Teclado"));
      selector.disabled = Boolean(s.confirm || s.lighting?.save?.busy || s.backups?.busy);
      elegido = lista.find(k => k.selected)?.id || "";
      const nueva = JSON.stringify(lista);
      if (firma !== nueva) {
        firma = nueva;
        selector.replaceChildren(...lista.map(k =>
          h("option", { value: k.id }, [k.name, k.detail].filter(Boolean).join(" · "))));
        selector.value = elegido;
      }
      show(bat, s.keyboard?.hasBattery !== false && elegido !== "builtIn" && c.kind !== "builtIn");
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
