// «Iluminación»: el dibujo del teclado en el centro, el efecto, brillo, velocidad, color, los
// colores por tecla en «Personalizado» y la barra de guardar. Lo que se toca va al borrador del
// núcleo; solo «Guardar en el teclado» escribe en el teclado.
import { h, setText, show, attr, replaceKids, throttle } from "../dom.js";
import { icono } from "../icons.js";
import { t } from "../i18n.js";
import { crearDibujo } from "./dibujo.js";

// Muestras rápidas: nombre (traducido al dibujar) y color.
const MUESTRAS = [
  [() => t("Rojo"), "#ff0000"], [() => t("Naranja"), "#ff6a00"], [() => t("Amarillo"), "#ffd000"],
  [() => t("Verde"), "#00e040"], [() => t("Turquesa"), "#00e0c8"], [() => t("Azul"), "#0050ff"],
  [() => t("Morado"), "#9000ff"], [() => t("Blanco"), "#ffffff"],
];
const NEGRO = "#000000";

/** Qué contar cuando no hay iluminación que editar. */
function vacio(s) {
  const c = s.connection || {};
  switch (c.kind) {
    case "builtIn":
      return { icono: "teclado", titulo: c.title, texto: c.message || c.detail, ir: true };
    case "noPermission":
      return { icono: "candado", titulo: t("Falta un permiso"), texto: t("Antes de cambiar las luces, Tecla necesita permiso para abrir el teclado. En «Teclado» está lo que hay que hacer."), ir: true };
    case "asleep":
      return { icono: "dormido", titulo: t("Teclado dormido o apagado"), texto: t("Pulsa una tecla para despertarlo. Cuando conteste, aquí aparecerán sus luces.") };
    case "noReceiver":
      return { icono: "enchufe", titulo: t("No hay ningún teclado conectado"), texto: t("Conecta un teclado AULA por cable o con su receptor para cambiar sus luces.") };
    case "unknownModel":
      return { icono: "pregunta", titulo: t("Modelo desconocido"), texto: t("Tecla no cambia las luces de un modelo que no conoce, para no enviarle nada que no entienda.") };
    case "recognized":
      return { icono: "teclado", titulo: t("Tecla aún no puede cambiar las luces de este teclado"), texto: t("%@ está conectado y Tecla lo reconoce, pero de momento solo puede cambiar las luces de los teclados AULA compatibles.", c.title || "") };
    case "connecting":
      return { icono: "teclado", titulo: t("Leyendo el teclado…"), texto: t("Tarda unos segundos.") };
    default:
      return { icono: "info", titulo: t("La iluminación no está disponible ahora"), texto: c.message || t("Tecla todavía no ha podido leer las luces del teclado. Vuelve a intentarlo en un momento.") };
  }
}

export function crearIluminacion(raiz, ctx) {
  const titulo = h("h2", { class: "seccion-titulo", id: "titulo-iluminacion" });

  // ---- Sin iluminación ----
  const vacIcono = h("div", { class: "vacio-icono" });
  const vacTitulo = h("h3", { class: "vacio-titulo" });
  const vacTexto = h("p", { class: "vacio-texto" });
  const vacIr = h("button", { type: "button", class: "boton primario", onclick: () => ctx.ir("teclado") });
  const panelVacio = h("div", { class: "tarjeta vacio" }, vacIcono, vacTitulo, vacTexto, vacIr);

  // ---- Dibujo ----
  let seleccion = [];
  const selTexto = h("p", { class: "pintura-estado", "aria-live": "polite" });
  const dibujo = crearDibujo((ids) => { seleccion = ids; actualizarPintura(); });
  const pie = h("p", { class: "kb-pie" });
  const pieSinLuz = h("p", { class: "kb-pie secundario" });
  const tarjetaDibujo = h("div", { class: "tarjeta dibujo" }, dibujo.el, pie, pieSinLuz);

  // ---- Colores por tecla (solo «Personalizado») ----
  const pinTitulo = h("h3", { class: "tarjeta-titulo" });
  const pinMuestras = h("div", { class: "muestras", role: "group" });
  const pinOtro = h("input", { type: "color", class: "color-libre", value: "#ffffff" });
  const pinOtroEtiqueta = h("label", { class: "color-libre-marco" }, pinOtro, h("span", { class: "fuera-de-vista" }));
  const pinApagar = h("button", { type: "button", class: "boton" }, icono("apagar"), h("span"));
  const pinTodas = h("button", { type: "button", class: "boton" });
  const pinNinguna = h("button", { type: "button", class: "boton" });
  const enviarPintura = throttle((ids, color) => ctx.enviar("lighting.paint", { keys: ids, color }), 60);
  const pintar = (color) => {
    if (!seleccion.length) return;
    vaciarAjustes();
    enviarPintura(seleccion, color);
  };
  const botonesMuestraPin = MUESTRAS.map(([nombre, color]) => {
    const b = h("button", { type: "button", class: "muestra", "data-color": color, onclick: () => pintar(color) });
    b.style.setProperty("--muestra", color);
    b.nombre = nombre;
    return b;
  });
  pinMuestras.append(...botonesMuestraPin, h("span", { class: "muestras-separador", "aria-hidden": "true" }), pinOtroEtiqueta);
  pinOtro.addEventListener("input", () => pintar(pinOtro.value));
  pinOtro.addEventListener("change", () => enviarPintura.flush());
  pinApagar.addEventListener("click", () => pintar(NEGRO));
  pinTodas.addEventListener("click", () => dibujo.elegirTodas());
  pinNinguna.addEventListener("click", () => dibujo.quitarSeleccion());
  const tarjetaPintura = h("div", { class: "tarjeta pintura" },
    h("div", { class: "tarjeta-cabeza" }, pinTitulo, selTexto),
    pinMuestras,
    h("div", { class: "acciones" }, pinApagar, h("span", { class: "hueco" }), pinTodas, pinNinguna));

  // ---- Efecto ----
  const efTitulo = h("h3", { class: "subtitulo", id: "titulo-efecto" });
  const efectos = h("div", { class: "efectos", role: "radiogroup", "aria-labelledby": "titulo-efecto" });

  // ---- Brillo y velocidad ----
  function deslizador(id, campo) {
    const etiqueta = h("label", { class: "deslizador-etiqueta", for: id });
    const entrada = h("input", { type: "range", id, min: 0, max: 9, step: 1, class: "deslizador" });
    const valor = h("output", { class: "deslizador-valor", for: id });
    const fila = h("div", { class: "deslizador-fila" }, etiqueta, entrada, valor);
    const mandar = throttle((v) => ctx.enviar("lighting.set", { [campo]: v }), 60);
    let arrastrando = false;
    let tocado = 0;       // última vez que la persona lo movió (ms)
    let delNucleo = null; // último valor que mandó el núcleo
    let reintento = null;
    // Mientras se arrastra, o justo después de moverlo, manda lo que tiene la persona: una foto del
    // núcleo con un valor anterior no debe hacer saltar el control. Cuando la guarda vence, se pone
    // el último valor del núcleo (por si llegó uno nuevo, p. ej. de «Deshacer», mientras tanto).
    const reconciliar = () => {
      clearTimeout(reintento);
      reintento = null;
      if (delNucleo == null) return;
      const falta = 400 - (Date.now() - tocado);
      if (arrastrando) return; // al soltar se vuelve a mirar
      if (falta > 0) { reintento = setTimeout(reconciliar, falta + 10); return; }
      if (entrada.value !== String(delNucleo)) {
        entrada.value = String(delNucleo);
      }
      setText(valor, String(delNucleo));
      attr(entrada, "aria-valuetext", t("%ld de %ld", Number(entrada.value), Number(entrada.max)));
      pintarRelleno(entrada);
    };
    entrada.addEventListener("pointerdown", () => { arrastrando = true; });
    const soltar = () => {
      arrastrando = false;
      mandar.flush();
      reconciliar();
    };
    entrada.addEventListener("pointerup", soltar);
    entrada.addEventListener("pointercancel", soltar);
    entrada.addEventListener("change", soltar);
    entrada.addEventListener("blur", () => { arrastrando = false; reconciliar(); });
    entrada.addEventListener("input", () => {
      tocado = Date.now();
      setText(valor, entrada.value);
      attr(entrada, "aria-valuetext", t("%ld de %ld", Number(entrada.value), Number(entrada.max)));
      pintarRelleno(entrada);
      mandar(Number(entrada.value));
    });
    return {
      fila,
      mandar,
      /** Deja de proteger lo que movió la persona (tras «Deshacer» o al cambiar de efecto). */
      soltarGuardia() { tocado = 0; },
      actualizar(texto, valorActual, max) {
        setText(etiqueta, texto);
        attr(entrada, "max", max);
        delNucleo = valorActual;
        reconciliar();
        attr(entrada, "aria-valuetext", t("%ld de %ld", Number(entrada.value), max));
        pintarRelleno(entrada);
      },
    };
  }
  const pintarRelleno = (entrada) => {
    const max = Number(entrada.max) || 1;
    entrada.style.setProperty("--relleno", `${(Number(entrada.value) / max) * 100}%`);
  };
  const brillo = deslizador("brillo", "brightness");
  const velocidad = deslizador("velocidad", "speed");
  const tarjetaNiveles = h("div", { class: "tarjeta niveles" }, brillo.fila, velocidad.fila);

  // ---- Color (efectos con color) ----
  const colTitulo = h("h3", { class: "subtitulo" });
  const colMuestras = h("div", { class: "muestras", role: "group" });
  const colOtro = h("input", { type: "color", class: "color-libre", value: "#ff0000" });
  const colOtroEtiqueta = h("label", { class: "color-libre-marco" }, colOtro, h("span", { class: "fuera-de-vista" }));
  const mandarColor = throttle((c) => ctx.enviar("lighting.set", { color: c }), 60);
  /** Manda ya los ajustes que esperan en el regulador, para que lleguen antes de otra orden. */
  function vaciarAjustes() {
    brillo.mandar.flush();
    velocidad.mandar.flush();
    mandarColor.flush();
  }
  /** Antes de elegir efecto, guardar o deshacer: primero lo que espera, también la pintura. */
  function antesDeOrden() {
    vaciarAjustes();
    enviarPintura.flush();
  }
  const botonesMuestraCol = MUESTRAS.map(([nombre, color]) => {
    const b = h("button", { type: "button", class: "muestra", "data-color": color, onclick: () => mandarColor(color) });
    b.style.setProperty("--muestra", color);
    b.nombre = nombre;
    return b;
  });
  colMuestras.append(...botonesMuestraCol, h("span", { class: "muestras-separador", "aria-hidden": "true" }), colOtroEtiqueta);
  let colTocado = 0;
  let colNucleo = null;
  let colReintento = null;
  // Igual que los deslizadores: no se pisa el color mientras se elige, y al terminar se pone el
  // último del núcleo.
  const reconciliarColor = () => {
    clearTimeout(colReintento);
    colReintento = null;
    if (!colNucleo) return;
    const falta = 400 - (Date.now() - colTocado);
    if (falta > 0) { colReintento = setTimeout(reconciliarColor, falta + 10); return; }
    if (document.activeElement === colOtro) return; // al salir del selector se vuelve a mirar
    if (colOtro.value !== colNucleo) colOtro.value = colNucleo;
  };
  colOtro.addEventListener("input", () => { colTocado = Date.now(); mandarColor(colOtro.value); });
  colOtro.addEventListener("change", () => { mandarColor.flush(); reconciliarColor(); });
  colOtro.addEventListener("blur", reconciliarColor);
  const multi = h("input", { type: "checkbox", role: "switch", class: "interruptor", id: "multicolor" });
  const multiEtiqueta = h("label", { for: "multicolor", class: "interruptor-etiqueta" });
  multi.addEventListener("change", () => {
    vaciarAjustes();
    ctx.enviar("lighting.set", { multicolor: multi.checked });
  });
  const colTexto = h("p", { class: "tarjeta-texto" });
  const filaMulti = h("div", { class: "interruptor-fila" }, multiEtiqueta, multi);
  const tarjetaColor = h("div", { class: "tarjeta color" }, h("div", { class: "color-fila" }, colMuestras, filaMulti), colTexto);
  const bloqueColor = h("div", { class: "bloque" }, colTitulo, tarjetaColor);

  // ---- Barra de guardar ----
  // «Deshacer» y «Guardar» se desactivan con `aria-disabled` (no con `disabled`) para que el foco
  // no se pierda cuando se desactivan con el foco encima; el clic no hace nada mientras tanto.
  const inactivo = (b) => b.getAttribute("aria-disabled") === "true";
  const deshacer = h("button", { type: "button", class: "boton", onclick: () => {
    if (inactivo(deshacer)) return;
    antesDeOrden();
    brillo.soltarGuardia();
    velocidad.soltarGuardia();
    colTocado = 0;
    ctx.enviar("lighting.revert");
  } });
  const estIcono = h("span", { class: "guardar-icono", "aria-hidden": "true" });
  const estTexto = h("span", { class: "guardar-texto" });
  const estNota = h("span", { class: "guardar-nota" });
  const estado = h("div", { class: "guardar-estado", role: "status", "aria-live": "polite" }, estIcono, estTexto);
  const via = h("span", { class: "guardar-via" });
  const guardar = h("button", { type: "button", class: "boton primario", id: "guardar", onclick: () => {
    if (inactivo(guardar)) return;
    antesDeOrden();
    // Bloqueado al pulsar (un Intro doble no guarda dos veces) hasta que conteste el núcleo.
    guardar.setAttribute("aria-disabled", "true");
    ctx.pedir("lighting.save").catch(() => { if (ultimo) vista.actualizar(ultimo); });
  } });
  const barra = h("div", { class: "guardar-barra" }, estado, h("span", { class: "guardar-acciones" }, deshacer, via, guardar));
  // El aviso de guardado (por qué no se puede, que es experimental…) va encima de la barra.
  const notaGuardar = h("p", { class: "nota-guardar" }, icono("info"), estNota);

  const notas = h("div", { class: "tarjeta notas-luces", role: "note" });
  const editor = h("div", { class: "editor" },
    notas, tarjetaDibujo, tarjetaPintura,
    h("div", { class: "bloque" }, efTitulo, efectos),
    tarjetaNiveles,
    bloqueColor,
    notaGuardar,
  );

  raiz.append(titulo, panelVacio, editor, barra);

  let ultimo = null;

  function actualizarPintura() {
    const s = ultimo;
    const d = s?.lighting?.draft;
    const editable = Boolean(d && d.custom && d.perKey && d.perKeyEditable);
    const n = seleccion.length;
    setText(selTexto, !editable ? "" : n === 0 ? t("Ninguna tecla elegida") : n === 1 ? t("1 tecla elegida") : t("%ld teclas elegidas", n));
    for (const b of [...botonesMuestraPin, pinApagar]) b.disabled = !editable || n === 0;
    pinOtro.disabled = !editable || n === 0;
    pinTodas.disabled = !editable;
    pinNinguna.disabled = !editable || n === 0;
  }

  let firmaEfectos = "";
  function actualizarEfectos(l) {
    const firma = JSON.stringify(l.effects);
    if (firma !== firmaEfectos) {
      firmaEfectos = firma;
      replaceKids(efectos, l.effects.map((e) => {
        const radio = h("input", { type: "radio", name: "efecto", value: e.id, class: "efecto-radio" });
        radio.addEventListener("change", () => {
          if (!radio.checked) return;
          antesDeOrden();
          ctx.enviar("lighting.select", { effect: e.id });
        });
        return h("label", { class: "efecto" }, radio, h("span", { class: "efecto-nombre" }, e.name));
      }));
    }
    for (const radio of efectos.querySelectorAll("input")) {
      const marcado = Number(radio.value) === l.draft.effect;
      if (radio.checked !== marcado) radio.checked = marcado;
      radio.closest(".efecto").classList.toggle("marcado", marcado);
    }
  }

  function actualizarMuestras(botones, colorActual) {
    for (const b of botones) {
      const nombre = b.nombre();
      attr(b, "aria-label", nombre);
      attr(b, "title", nombre);
      if (colorActual !== undefined) attr(b, "aria-pressed", String((colorActual || "").toLowerCase() === b.dataset.color));
    }
  }

  const vista = {
    vaciar: antesDeOrden,
    cancelar() {
      for (const fn of [brillo.mandar, velocidad.mandar, mandarColor, enviarPintura]) fn.cancelar();
      brillo.soltarGuardia();
      velocidad.soltarGuardia();
      colTocado = 0;
      dibujo.quitarSeleccion();
    },
    actualizar(s) {
      ultimo = s;
      setText(titulo, t("Iluminación"));
      const l = s.lighting || {};
      const disponible = Boolean(l.available && l.draft && s.keyboard);
      show(panelVacio, !disponible);
      show(editor, disponible);
      editor.inert = Boolean(l.save?.busy && s.connection?.kind === "builtIn");
      show(barra, disponible);
      if (!disponible) {
        const v = vacio(s);
        vacIcono.replaceChildren(icono(v.icono));
        setText(vacTitulo, v.titulo);
        setText(vacTexto, v.texto);
        show(vacIr, Boolean(v.ir));
        setText(vacIr, t("Ir a «Teclado»"));
        return;
      }
      const d = l.draft;

      const integrado = s.connection?.kind === "builtIn";
      const textos = l.notes || [];
      show(notas, textos.length > 0);
      if (notas.dataset.firma !== JSON.stringify(textos)) {
        notas.dataset.firma = JSON.stringify(textos);
        replaceKids(notas, textos.map(texto => h("p", { class: "tarjeta-texto" }, texto)));
      }

      // Dibujo
      dibujo.actualizar(s);
      const editable = Boolean(d.custom && d.perKey && d.perKeyEditable);
      let textoPie;
      if (editable) {
        textoPie = t("Haz clic en una tecla para elegirla o arrastra sobre varias. Después elige un color.");
      }
      else if (d.custom) textoPie = t("En Personalizado cada tecla guarda su propio color");
      else textoPie = integrado ? l.saved || "" : l.saved ? t("En el teclado: %@", l.saved) : "";
      if (s.keyboard?.approximate) textoPie = `${textoPie} · ${t("Dibujo aproximado")}`.replace(/^ · /, "");
      setText(pie, textoPie);
      show(pie, Boolean(textoPie));
      const sinLuz = editable && s.keyboard.layout.keys.some((k) => k.index == null);
      setText(pieSinLuz, sinLuz ? t("Las teclas atenuadas no tienen luz propia en este teclado") : "");
      show(pieSinLuz, sinLuz);

      // Colores por tecla
      show(tarjetaPintura, Boolean(d.custom));
      setText(pinTitulo, t("Colores por tecla"));
      attr(pinMuestras, "aria-label", t("Pintar las teclas elegidas"));
      actualizarMuestras(botonesMuestraPin);
      setText(pinOtroEtiqueta.lastChild, t("Otro color"));
      attr(pinOtroEtiqueta, "title", t("Otro color"));
      setText(pinApagar.lastChild, t("Apagar"));
      attr(pinApagar, "title", t("Deja las teclas elegidas en negro"));
      setText(pinTodas, t("Elegir todas"));
      setText(pinNinguna, t("Quitar la selección"));
      actualizarPintura();

      // Efecto
      setText(efTitulo, t("Efecto"));
      actualizarEfectos(l);

      // Brillo y velocidad
      show(brillo.fila, Boolean(d.usesBrightness));
      show(velocidad.fila, Boolean(d.usesSpeed));
      show(tarjetaNiveles, Boolean(d.usesBrightness || d.usesSpeed));
      brillo.actualizar(integrado ? t("Brillo") + " (%)" : t("Brillo"), d.brightness, l.maxBrightness);
      velocidad.actualizar(t("Velocidad"), d.speed, l.maxSpeed);

      // Color: las muestras solo si el efecto guarda un color; el interruptor solo si tiene
      // «Multicolor»; la nota la escribe el núcleo.
      const conColor = Boolean((d.showsColor || d.showsMulticolor) && !d.custom);
      show(bloqueColor, conColor);
      if (conColor) {
        setText(colTitulo, t("Color"));
        show(colMuestras, Boolean(d.showsColor));
        attr(colMuestras, "aria-label", t("Color"));
        actualizarMuestras(botonesMuestraCol, d.multicolor ? "" : d.color);
        setText(colOtroEtiqueta.lastChild, t("Otro color"));
        attr(colOtroEtiqueta, "title", t("Otro color"));
        colNucleo = d.color || null;
        reconciliarColor();
        colOtroEtiqueta.classList.toggle("marcado", !d.multicolor && Boolean(d.color) && !MUESTRAS.some(([, c]) => c === (d.color || "").toLowerCase()));
        show(filaMulti, Boolean(d.showsMulticolor));
        setText(multiEtiqueta, t("Multicolor"));
        multi.checked = Boolean(d.multicolor);
        colMuestras.classList.toggle("atenuado", Boolean(d.multicolor));
        setText(colTexto, d.colorNote || "");
        show(colTexto, Boolean(d.colorNote));
      }

      // Guardar
      const sv = l.save || {};
      setText(deshacer, t("Deshacer"));
      attr(deshacer, "aria-disabled", String(!d.changed || Boolean(sv.busy)));
      attr(deshacer, "title", integrado ? null : t("Vuelve los controles a lo leído del teclado; no cambia el teclado"));
      setText(guardar, sv.busy ? t("Guardando…") : t("Guardar en el teclado"));
      attr(guardar, "aria-disabled", String(!sv.enabled || Boolean(sv.busy)));
      attr(guardar, "aria-busy", sv.busy ? "true" : null);
      show(via, Boolean(sv.linkText));
      via.replaceChildren(icono(sv.link === "builtIn" ? "teclado" : sv.link === "receiver" ? "receptor" : "cable"), h("span", null, sv.linkText || ""));

      let texto = "";
      let clase = "";
      let ic = null;
      if (sv.busy) { texto = t("Guardando en el teclado…"); clase = "ocupado"; }
      else if (sv.result) { texto = sv.result.text; clase = sv.result.error ? "error" : "bien"; ic = sv.result.error ? "aviso" : "ok"; }
      else if (d.changed) { texto = t("Hay cambios sin guardar"); clase = "pendiente"; }
      else { texto = t("Sin cambios"); clase = "tranquilo"; }
      estado.className = `guardar-estado ${clase}`;
      estIcono.replaceChildren(sv.busy ? h("span", { class: "girando" }) : ic ? icono(ic) : "");
      setText(estTexto, texto);
      setText(estNota, sv.note || "");
      show(notaGuardar, Boolean(sv.note));
    },
  };
  return vista;
}
