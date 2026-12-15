// «Copias»: dónde están, hacer una ahora y la lista, de la más nueva a la más vieja.
import { h, setText, show, attr, replaceKids } from "../dom.js";
import { icono } from "../icons.js";
import { t } from "../i18n.js";

export function crearCopias(raiz, ctx) {
  const titulo = h("h2", { class: "seccion-titulo", id: "titulo-copias" });
  const intro = h("p", { class: "seccion-intro" });

  const carpetaEtiqueta = h("span", { class: "carpeta-etiqueta" });
  const carpetaRuta = h("code", { class: "carpeta-ruta" });
  const abrirCarpeta = h("button", { type: "button", class: "boton" }, icono("carpeta"), h("span"));
  // `aria-disabled` y no `disabled`: el foco se queda en el botón mientras se hace la copia.
  // Se bloquea al pulsar (un Intro doble no pide dos copias) hasta que el núcleo conteste.
  let ultimo = null;
  const ahora = h("button", { type: "button", class: "boton primario", onclick: () => {
    if (ahora.getAttribute("aria-disabled") === "true") return;
    ahora.setAttribute("aria-disabled", "true");
    ctx.pedir("backup.now").catch(() => { if (ultimo) vista.actualizar(ultimo); });
  } });
  const resultado = h("p", { class: "resultado", role: "status", "aria-live": "polite" });
  const tarjetaCarpeta = h("div", { class: "tarjeta" },
    h("div", { class: "carpeta" }, h("div", { class: "carpeta-texto" }, carpetaEtiqueta, carpetaRuta), abrirCarpeta),
    h("div", { class: "acciones" }, ahora, resultado));

  const listaTitulo = h("h3", { class: "subtitulo", id: "titulo-lista-copias" });
  const lista = h("ul", { class: "lista tarjeta", "aria-labelledby": "titulo-lista-copias" });
  const vacioTitulo = h("h3", { class: "vacio-titulo" });
  const vacioTexto = h("p", { class: "vacio-texto" });
  const vacio = h("div", { class: "tarjeta vacio" }, h("div", { class: "vacio-icono" }, icono("copias")), vacioTitulo, vacioTexto);

  raiz.append(titulo, intro, tarjetaCarpeta, listaTitulo, lista, vacio);

  let carpeta = "";
  abrirCarpeta.addEventListener("click", () => {
    ctx.carcasa("open_path", { path: carpeta }).catch(() => ctx.tostada(t("No se pudo abrir la carpeta."), true));
  });

  let firma = "";

  const vista = {
    actualizar(s) {
      ultimo = s;
      const b = s.backups || { items: [] };
      carpeta = b.folder || "";
      setText(titulo, t("Copias"));
      show(intro, !b.note);
      show(vacioTexto, !b.note);
      setText(intro, t("Antes de guardar algo en el teclado, Tecla hace una copia de lo que tiene. Las copias nunca se borran."));
      setText(carpetaEtiqueta, t("Carpeta"));
      setText(carpetaRuta, carpeta);
      setText(abrirCarpeta.lastChild, t("Abrir carpeta"));
      abrirCarpeta.disabled = !carpeta;
      setText(ahora, b.busy ? t("Haciendo la copia…") : t("Hacer copia ahora"));
      attr(ahora, "aria-disabled", String(!b.canBackupNow || Boolean(b.busy)));
      attr(ahora, "aria-busy", b.busy ? "true" : null);
      const r = b.note ? { text: b.note } : b.result;
      setText(resultado, r ? r.text : !b.canBackupNow && !b.busy ? t("Para hacer una copia, conecta un teclado AULA que Tecla conozca.") : "");
      resultado.classList.toggle("error", Boolean(r && r.error));
      resultado.classList.toggle("bien", Boolean(r && !b.note && !r.error));

      const items = b.items || [];
      setText(listaTitulo, t("Copias guardadas"));
      show(listaTitulo, items.length > 0);
      show(lista, items.length > 0);
      show(vacio, items.length === 0);
      setText(vacioTitulo, t("Sin copias"));
      setText(vacioTexto, t("La primera copia se hace sola al conectar el teclado."));

      const nueva = JSON.stringify(items) + s.app?.language;
      if (nueva !== firma) {
        firma = nueva;
        replaceKids(lista, items.map((it) => {
          const abrir = h("button", { type: "button", class: "boton pequeno", "aria-label": `${t("Abrir")}: ${it.title}` }, t("Abrir"));
          abrir.addEventListener("click", () => {
            ctx.carcasa("open_path", { path: it.path }).catch(() => ctx.tostada(t("No se pudo abrir la carpeta."), true));
          });
          return h("li", { class: "lista-fila" },
            h("span", { class: "lista-icono" }, icono("copias")),
            h("span", { class: "lista-texto" }, h("span", { class: "lista-titulo" }, it.title), h("span", { class: "lista-detalle" }, it.detail)),
            abrir);
        }));
      }
    },
  };
  return vista;
}
