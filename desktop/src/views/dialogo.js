// `state.confirm` como diálogo modal: el foco no sale de él, Escape es «Cancelar». Se cierra
// cuando el núcleo deja `confirm` en `null`.
import { setText } from "../dom.js";

export function crearDialogo(dlg, ctx) {
  const titulo = dlg.querySelector("#dialogo-titulo");
  const mensaje = dlg.querySelector("#dialogo-mensaje");
  const aceptar = dlg.querySelector("#dialogo-aceptar");
  const cancelar = dlg.querySelector("#dialogo-cancelar");
  let abierto = false;
  let antes = null;     // quién tenía el foco antes de abrir
  let respondido = false;

  // Tras responder, los botones quedan desactivados hasta que el núcleo deja `confirm` en `null`
  // (un Intro doble no manda dos `confirm.accept`). Se usa `aria-disabled` y no `disabled` para que
  // el foco no se pierda; solo si el núcleo rechaza la respuesta se puede volver a responder.
  const bloquear = (si) => {
    respondido = si;
    for (const b of [aceptar, cancelar]) b.setAttribute("aria-disabled", String(si));
  };
  const responder = (cmd) => {
    if (respondido) return;
    bloquear(true);
    ctx.pedir(cmd).catch(() => {
      if (abierto) bloquear(false);
    });
  };
  aceptar.addEventListener("click", () => responder("confirm.accept"));
  cancelar.addEventListener("click", () => responder("confirm.cancel"));

  // Escape: el navegador manda «cancel»; no dejamos que cierre solo, lo decide el núcleo.
  dlg.addEventListener("cancel", (ev) => {
    ev.preventDefault();
    responder("confirm.cancel");
  });

  // Trampa de foco (por si la vista web no la hace con `showModal`).
  dlg.addEventListener("keydown", (ev) => {
    if (ev.key === "Escape") {
      ev.preventDefault();
      responder("confirm.cancel");
      return;
    }
    if (ev.key !== "Tab") return;
    const orden = [cancelar, aceptar];
    const i = orden.indexOf(document.activeElement);
    const j = ev.shiftKey ? (i <= 0 ? orden.length - 1 : i - 1) : (i === orden.length - 1 ? 0 : i + 1);
    orden[j].focus();
    ev.preventDefault();
  });

  function abrir() {
    antes = document.activeElement;
    bloquear(false);
    if (typeof dlg.showModal === "function") dlg.showModal();
    else dlg.setAttribute("open", "");
    abierto = true;
    // El foco empieza en «Cancelar»: guardar en el teclado no debe pasar por un Intro sin mirar.
    cancelar.focus();
  }

  function cerrar() {
    const estaba = abierto;
    abierto = false;
    // Se cierra aunque `abierto` diga que no (un dibujo atrasado pudo abrirlo tras un fallo).
    if (typeof dlg.close === "function" && dlg.open) dlg.close();
    dlg.removeAttribute("open");
    if (!estaba) return;
    if (antes && antes !== document.body && document.contains(antes) && !antes.disabled) antes.focus();
    else document.getElementById("seccion-iluminacion")?.focus();
  }

  return {
    cerrar,
    actualizar(s) {
      const c = s.confirm;
      if (!c) { cerrar(); return; }
      setText(titulo, c.title);
      setText(mensaje, c.message);
      setText(aceptar, c.accept);
      setText(cancelar, c.cancel);
      if (!abierto) abrir();
    },
  };
}
