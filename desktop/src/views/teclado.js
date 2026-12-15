// «Teclado»: qué está conectado, qué puede hacer la persona si algo falta, batería y otros teclados.
import { h, setText, show, replaceKids } from "../dom.js";
import { icono, bateria } from "../icons.js";
import { t } from "../i18n.js";
import { crearDibujo } from "./dibujo.js";
import { copiar } from "./copiar.js";

/** Qué le decimos a la persona en cada estado de la conexión, y qué puede hacer. */
function explicacion(s) {
  const c = s.connection || {};
  switch (c.kind) {
    case "builtIn":
      return !s.lighting?.available && c.message ? { texto: "", buscar: true } : null;
    case "connecting":
      return { texto: t("Tecla está hablando con el teclado. Tarda unos segundos."), buscar: false };
    case "asleep":
      return { texto: t("El receptor está conectado, pero el teclado no contesta. Pulsa una tecla para despertarlo o enciéndelo con su interruptor."), buscar: true };
    case "noReceiver":
      return { texto: t("No hay ningún teclado AULA conectado. Conecta el teclado con el cable USB o enchufa su receptor 2.4G."), buscar: true };
    case "noPermission":
      return { texto: t("El sistema no deja que Tecla abra el teclado."), buscar: true, permiso: true };
    case "unknownModel":
      return { texto: t("Es un teclado AULA, pero Tecla no conoce este modelo. Por seguridad, solo lee lo que tiene y no le guarda nada."), buscar: false };
    case "recognized":
      return { texto: t("%@ está conectado y Tecla lo reconoce, pero de momento solo puede cambiar las luces de los teclados AULA compatibles.", c.title || ""), buscar: false };
    default:
      return null;
  }
}

export function crearTeclado(raiz, ctx) {
  const titulo = h("h2", { class: "seccion-titulo", id: "titulo-teclado" });

  // Estado de la conexión
  const estIcono = h("div", { class: "estado-icono" });
  const estTitulo = h("h3", { class: "estado-titulo" });
  const estDetalle = h("p", { class: "estado-detalle" });
  const estTexto = h("p", { class: "estado-texto" });
  const ayudaTexto = h("p", { class: "ayuda-texto" });
  const ayudaCodigo = h("code", { class: "ayuda-codigo", id: "ayuda-codigo" });
  const ayudaCopiar = h("button", { type: "button", class: "boton" }, icono("copiar"), h("span"));
  ayudaCopiar.addEventListener("click", () => {
    copiar(ayudaCodigo.textContent).then((ok) => ctx.tostada(ok ? t("Comando copiado") : t("No se pudo copiar. Selecciona el texto y cópialo a mano."), !ok));
  });
  const ayudaComando = h("div", { class: "ayuda-comando" }, h("pre", { class: "ayuda-pre", tabindex: "0" }, ayudaCodigo), ayudaCopiar);
  const ayuda = h("div", { class: "ayuda" }, ayudaTexto, ayudaComando);
  const buscar = h("button", { type: "button", class: "boton", onclick: () => ctx.enviar("recheck") });
  const ir = h("button", { type: "button", class: "boton primario", onclick: () => ctx.ir("iluminacion") });
  const acciones = h("div", { class: "acciones" }, buscar, ir);
  const tarjetaEstado = h("div", { class: "tarjeta estado" },
    h("div", { class: "estado-cabeza" }, estIcono, h("div", null, estTitulo, estDetalle)),
    estTexto, ayuda, acciones);

  // Batería
  const batTitulo = h("h3", { class: "tarjeta-titulo" });
  const batDibujo = h("div", { class: "bateria-grande" });
  const batNumero = h("span", { class: "bateria-numero" });
  const batDetalle = h("p", { class: "bateria-detalle" });
  const batBarra = h("div", { class: "barra", role: "meter", "aria-valuemin": "0", "aria-valuemax": "100" }, h("div", { class: "barra-relleno" }));
  const tarjetaBat = h("div", { class: "tarjeta" }, batTitulo,
    h("div", { class: "bateria-fila" }, batDibujo, batNumero), batBarra, batDetalle);

  // Datos del teclado
  const datosTitulo = h("h3", { class: "tarjeta-titulo" });
  const datos = h("dl", { class: "datos" });
  const tarjetaDatos = h("div", { class: "tarjeta" }, datosTitulo, datos);

  // Otros teclados
  const otrosTitulo = h("h3", { class: "tarjeta-titulo" });
  const otrosTexto = h("p", { class: "tarjeta-texto" });
  const otrosLista = h("ul", { class: "lista" });
  const tarjetaOtros = h("div", { class: "tarjeta" }, otrosTitulo, otrosTexto, otrosLista);

  const rejilla = h("div", { class: "rejilla-dos" }, tarjetaBat, tarjetaDatos);
  const dibujo = crearDibujo(() => {}, true);
  const muestra = h("div", { class: "tarjeta dibujo" }, dibujo.el);
  raiz.append(titulo, tarjetaEstado, rejilla, muestra, tarjetaOtros);

  let ultimoIcono = "";
  let ultimosOtros = "";

  return {
    actualizar(s) {
      const c = s.connection || {};
      setText(titulo, t("Teclado"));

      const icon = { cable: "cable", connected: "receptor", asleep: "dormido", noReceiver: "enchufe", noPermission: "candado", unknownModel: "pregunta" }[c.kind] || "teclado";
      if (icon !== ultimoIcono) { estIcono.replaceChildren(icono(icon)); ultimoIcono = icon; }
      estIcono.dataset.kind = c.kind || "";
      setText(estTitulo, c.title || "");
      setText(estDetalle, c.detail || "");

      const ex = explicacion(s);
      setText(estTexto, ex ? ex.texto : "");
      // Si el núcleo trae instrucciones, ellas lo dicen todo; no repetimos la frase general.
      show(estTexto, Boolean(ex?.texto) && !(ex.permiso && c.help && c.help.text));

      const help = c.help;
      show(ayuda, Boolean(help));
      if (help) {
        setText(ayudaTexto, help.text || "");
        show(ayudaComando, Boolean(help.command));
        setText(ayudaCodigo, help.command || "");
        setText(ayudaCopiar.lastChild, t("Copiar comando"));
      }
      show(buscar, Boolean(ex && ex.buscar));
      setText(buscar, ex && ex.permiso ? t("Ya está, volver a buscar") : t("Volver a buscar"));
      const listo = c.kind === "builtIn" || c.kind === "cable" || c.kind === "connected";
      show(ir, listo && Boolean(s.lighting?.available));
      setText(ir, t("Cambiar la iluminación"));
      show(acciones, !buscar.hidden || !ir.hidden);

      // Batería
      const b = s.battery;
      show(tarjetaBat, Boolean(s.keyboard && s.keyboard.hasBattery !== false));
      setText(batTitulo, t("Batería"));
      if (b) {
        batDibujo.replaceChildren(bateria(b.level, b.charging));
        setText(batNumero, b.title);
        setText(batDetalle, b.detail || "");
        batBarra.hidden = false;
        batBarra.setAttribute("aria-valuenow", String(b.level));
        batBarra.setAttribute("aria-label", t("Batería"));
        batBarra.firstChild.style.setProperty("--nivel", `${Math.max(0, Math.min(100, b.level))}%`);
        batBarra.dataset.nivel = b.level <= 15 ? "baja" : b.level <= 30 ? "media" : "bien";
      } else {
        batDibujo.replaceChildren(bateria(null, false));
        setText(batNumero, "");
        setText(batDetalle, t("Batería sin lectura"));
        batBarra.hidden = true;
      }

      // Datos
      const k = s.keyboard;
      show(tarjetaDatos, Boolean(k));
      setText(datosTitulo, t("Teclado"));
      if (k) {
        const filas = [[t("Modelo"), k.name], [t("Código"), k.code], [t("Conexión"), c.detail]];
        if (k.firmware) filas.push([t("Firmware"), k.firmware]);
        if (k.approximate) filas.push([t("Dibujo"), t("Dibujo aproximado")]);
        const clave = JSON.stringify(filas);
        if (datos.dataset.clave !== clave) {
          datos.dataset.clave = clave;
          replaceKids(datos, filas.filter(([, v]) => v).map(([n, v]) => h("div", { class: "dato" }, h("dt", null, n), h("dd", null, v))));
        }
      }

      show(rejilla, Boolean(k));
      show(muestra, c.kind === "builtIn" && Boolean(k?.layout && s.lighting?.draft));
      if (!muestra.hidden) dibujo.actualizar(s);

      // Otros teclados
      const otros = s.others || [];
      setText(otrosTitulo, t("Otros teclados conectados"));
      setText(otrosTexto, otros.length
        ? t("Tecla los reconoce por su nombre, pero no los abre ni les cambia nada.")
        : t("No hay otros teclados conectados."));
      const clave = JSON.stringify(otros);
      if (clave !== ultimosOtros) {
        ultimosOtros = clave;
        replaceKids(otrosLista, otros.map((o) => h("li", { class: "lista-fila" },
          h("span", { class: "lista-icono" }, icono("teclado")),
          h("span", { class: "lista-texto" }, h("span", { class: "lista-titulo" }, o.name), h("span", { class: "lista-detalle" }, o.detail)))));
      }
      show(otrosLista, otros.length > 0);
    },
  };
}
