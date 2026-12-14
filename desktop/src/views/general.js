// «General»: idioma, apariencia, abrir al iniciar sesión, diagnóstico y versión.
import { h, setText, show, attr } from "../dom.js";
import { icono } from "../icons.js";
import { t } from "../i18n.js";
import { copiar } from "./copiar.js";

export function crearGeneral(raiz, ctx) {
  const titulo = h("h2", { class: "seccion-titulo", id: "titulo-general" });

  // Idioma
  const idiomaEtiqueta = h("label", { for: "idioma", class: "fila-etiqueta" });
  const idioma = h("select", { id: "idioma", class: "selector" });
  idioma.addEventListener("change", () => ctx.enviar("setLanguage", { language: idioma.value }));

  // Apariencia
  const apaEtiqueta = h("span", { class: "fila-etiqueta", id: "apariencia-etiqueta" });
  const apaOpciones = [["system", () => t("Sistema")], ["light", () => t("Claro")], ["dark", () => t("Oscuro")]];
  const apaRadios = apaOpciones.map(([valor, texto]) => {
    const radio = h("input", { type: "radio", name: "apariencia", value: valor });
    radio.addEventListener("change", () => { if (radio.checked) ctx.enviar("setAppearance", { appearance: valor }); });
    const span = h("span");
    return { radio, span, texto, label: h("label", { class: "segmento" }, radio, span) };
  });
  const apariencia = h("div", { class: "segmentos", role: "radiogroup", "aria-labelledby": "apariencia-etiqueta" }, apaRadios.map((r) => r.label));

  // Abrir al iniciar sesión (lo hace la carcasa)
  const autoEtiqueta = h("label", { for: "arranque", class: "fila-etiqueta" });
  const auto = h("input", { type: "checkbox", role: "switch", class: "interruptor", id: "arranque" });
  auto.addEventListener("change", () => {
    const quiere = auto.checked;
    ctx.carcasa("autostart_set", { enabled: quiere }).catch(() => {
      auto.checked = !quiere;
      ctx.tostada(t("No se pudo cambiar. Vuelve a intentarlo."), true);
    });
  });
  ctx.carcasa("autostart_get").then((v) => { auto.checked = Boolean(v); }).catch(() => { auto.disabled = true; });

  const ajustes = h("div", { class: "tarjeta filas" },
    h("div", { class: "fila" }, idiomaEtiqueta, idioma),
    h("div", { class: "fila" }, apaEtiqueta, apariencia),
    h("div", { class: "fila" }, autoEtiqueta, auto));

  // Diagnóstico
  const diagTitulo = h("h3", { class: "subtitulo" });
  const diagTexto = h("p", { class: "tarjeta-texto" });
  const diag = h("pre", { class: "diagnostico", tabindex: "0" });
  const diagCopiar = h("button", { type: "button", class: "boton" }, icono("copiar"), h("span"));
  diagCopiar.addEventListener("click", () => {
    copiar(diag.textContent).then((ok) => ctx.tostada(ok ? t("Diagnóstico copiado") : t("No se pudo copiar. Selecciona el texto y cópialo a mano."), !ok));
  });
  const tarjetaDiag = h("div", { class: "tarjeta" }, diagTexto, diag, h("div", { class: "acciones" }, diagCopiar));

  // Versión
  const verTitulo = h("h3", { class: "subtitulo" });
  const verNumero = h("p", { class: "version-numero" });
  const verBeta = h("p", { class: "tarjeta-texto" });
  const verDemo = h("p", { class: "tarjeta-texto aviso-demo" });
  const tarjetaVer = h("div", { class: "tarjeta acerca" },
    h("img", { src: "icons/tecla-128.png", width: 48, height: 48, alt: "" }),
    h("div", null, verNumero, verBeta, verDemo));

  raiz.append(titulo, ajustes, diagTitulo, tarjetaDiag, verTitulo, tarjetaVer);

  let firmaIdiomas = "";

  return {
    actualizar(s) {
      const app = s.app || {};
      setText(titulo, t("General"));

      setText(idiomaEtiqueta, t("Idioma"));
      const firma = JSON.stringify(app.languages);
      if (firma !== firmaIdiomas) {
        firmaIdiomas = firma;
        idioma.replaceChildren(...(app.languages || []).map((l) => h("option", { value: l.id, lang: l.id }, l.name)));
      }
      if (idioma.value !== app.language) idioma.value = app.language;

      setText(apaEtiqueta, t("Apariencia"));
      for (const r of apaRadios) {
        setText(r.span, r.texto());
        const marcado = r.radio.value === (app.appearance || "system");
        if (r.radio.checked !== marcado) r.radio.checked = marcado;
        r.label.classList.toggle("marcado", marcado);
      }
      setText(autoEtiqueta, t("Abrir al iniciar sesión"));

      setText(diagTitulo, t("Diagnóstico"));
      setText(diagTexto, t("Si algo no funciona, copia esto y mándalo junto con lo que pasó. No incluye nada de lo que escribes."));
      setText(diag, s.diagnostics || "");
      attr(diag, "aria-label", t("Diagnóstico"));
      setText(diagCopiar.lastChild, t("Copiar diagnóstico"));

      setText(verTitulo, t("Versión"));
      setText(verNumero, `Tecla ${app.version} (${app.build})`);
      setText(verBeta, t("Versión de prueba: todavía nadie la ha usado con un teclado real en Windows ni en Linux."));
      setText(verDemo, t("Demostración: el teclado es simulado y no se envía nada a ningún teclado de verdad."));
      show(verDemo, Boolean(app.demo));
    },
  };
}
