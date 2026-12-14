//! Icono de la bandeja: «Abrir Tecla» y «Salir», con los textos que manda el núcleo.

use std::sync::Arc;

use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Wry};

use crate::core::{Supervisor, TrayTexts};

pub struct Tray {
    icon: TrayIcon,
    open: MenuItem<Wry>,
    quit: MenuItem<Wry>,
}

impl Tray {
    pub fn set_texts(&self, texts: &TrayTexts) {
        if let Err(e) = self.icon.set_tooltip(Some(&texts.tooltip)) {
            log::warn!("bandeja: no se pudo cambiar el texto de ayuda: {e}");
        }
        for (item, text) in [(&self.open, &texts.open), (&self.quit, &texts.quit)] {
            if let Err(e) = item.set_text(text) {
                log::warn!("bandeja: no se pudo cambiar un texto del menú: {e}");
            }
        }
    }
}

/// Crea la bandeja. `None` si el sistema no tiene dónde mostrarla: entonces cerrar la ventana
/// sale de la app (si no, no habría forma de volver a abrirla).
pub fn create(app: &AppHandle, supervisor: Arc<Supervisor>) -> Option<Tray> {
    #[cfg(target_os = "linux")]
    if !linux::status_notifier_available() {
        log::warn!("bandeja: no hay StatusNotifierWatcher en la sesión (¿GNOME sin la extensión?); sin bandeja");
        return None;
    }
    // En Linux, si falta libayatana-appindicator la biblioteca entra en pánico al cargarla.
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| build(app, supervisor))) {
        Ok(Ok(tray)) => Some(tray),
        Ok(Err(e)) => {
            log::warn!("bandeja: no se pudo crear: {e}");
            None
        }
        Err(_) => {
            log::warn!("bandeja: la biblioteca del sistema falló al crearla");
            None
        }
    }
}

fn build(app: &AppHandle, supervisor: Arc<Supervisor>) -> tauri::Result<Tray> {
    let texts = TrayTexts::default();
    let open = MenuItem::with_id(app, "open", &texts.open, true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", &texts.quit, true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &quit])?;
    let mut builder = TrayIconBuilder::with_id("tecla")
        .tooltip(&texts.tooltip)
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(move |app, event| match event.id().as_ref() {
            "open" => crate::show_main_window(app),
            "quit" => supervisor.quit(),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            // En Linux (appindicator) no llegan clics: ahí se usa «Abrir Tecla» del menú.
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                crate::show_main_window(tray.app_handle());
            }
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    let icon = builder.build(app)?;
    Ok(Tray { icon, open, quit })
}

#[cfg(target_os = "linux")]
mod linux {
    /// Hay una bandeja moderna (StatusNotifierItem) en la sesión. GNOME sin la extensión
    /// AppIndicator no la tiene: appindicator «crea» el icono pero nadie lo muestra.
    pub fn status_notifier_available() -> bool {
        let check = || -> zbus::Result<bool> {
            let conn = zbus::blocking::Connection::session()?;
            let proxy = zbus::blocking::fdo::DBusProxy::new(&conn)?;
            let name = zbus::names::BusName::try_from("org.kde.StatusNotifierWatcher")?;
            Ok(proxy.name_has_owner(name)?)
        };
        match check() {
            Ok(found) => found,
            Err(e) => {
                log::warn!("bandeja: no se pudo consultar D-Bus: {e}");
                false
            }
        }
    }
}
