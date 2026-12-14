//! Carcasa de Tecla para Windows y Linux: ventana, bandeja, avisos y el núcleo como proceso hijo.
//! No conoce el protocolo del teclado: reenvía líneas JSON (ver `desktop/PUENTE.md`).

mod core;
mod tray;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use tauri::{AppHandle, Emitter, Manager, RunEvent, State, WindowEvent};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as _};
use tauri_plugin_notification::NotificationExt as _;
use tauri_plugin_opener::OpenerExt as _;

use crate::core::{CoreConfig, Host, Supervisor, TrayTexts};

/// Argumento con el que la sesión arranca la app: sin abrir la ventana (si hay bandeja).
const HIDDEN_ARG: &str = "--hidden";

/// Cuánto se espera al núcleo cuando la app termina sin pasar por «Salir» (el sistema no da más).
const EXIT_GRACE: std::time::Duration = std::time::Duration::from_secs(4);

struct Shell {
    supervisor: Arc<Supervisor>,
}

/// Lo que el núcleo hace llegar a la app.
struct TauriHost {
    app: AppHandle,
    tray: Mutex<Option<tray::Tray>>,
    texts: Mutex<TrayTexts>,
}

impl Host for TauriHost {
    fn line(&self, line: &str) {
        if let Err(e) = self.app.emit("core-line", line) {
            log::warn!("no se pudo pasar una línea a la ventana: {e}");
        }
    }

    fn notify(&self, title: &str, body: &str) {
        if let Err(e) = self
            .app
            .notification()
            .builder()
            .title(title)
            .body(body)
            .show()
        {
            log::warn!("no se pudo mostrar un aviso: {e}");
        }
    }

    fn tray_texts(&self, texts: &TrayTexts) {
        let mut last = self.texts.lock().unwrap_or_else(|e| e.into_inner());
        if *last == *texts {
            return;
        }
        *last = texts.clone();
        drop(last);
        if let Some(tray) = self.tray.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            tray.set_texts(texts);
        }
    }

    fn exit(&self) {
        log::info!("la carcasa termina");
        self.app.exit(0);
    }
}

pub(crate) fn show_main_window(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

/// El núcleo va junto al ejecutable de la carcasa: así lo deja Tauri con `bundle.externalBin`
/// (y `tauri-build` lo copia a `target/<perfil>/` al compilar).
fn core_program() -> PathBuf {
    let name = format!("tecla-core{}", std::env::consts::EXE_SUFFIX);
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|dir| dir.join(&name)))
        .unwrap_or_else(|| PathBuf::from(name))
}

fn core_args() -> Vec<String> {
    let mut args = Vec::new();
    // En el Mac el mismo ejecutable es la app de siempre; el puente se pide aparte.
    if cfg!(target_os = "macos") {
        args.push("--puente".to_owned());
    }
    if std::env::var("TECLA_DEMO").as_deref() == Ok("1") {
        args.push("--demo".to_owned());
    }
    args
}

#[tauri::command]
async fn core_send(line: String, shell: State<'_, Shell>) -> Result<(), String> {
    shell.supervisor.send(&line)
}

#[tauri::command]
async fn core_snapshot(shell: State<'_, Shell>) -> Result<Vec<String>, String> {
    Ok(shell.supervisor.snapshot())
}

#[tauri::command]
async fn autostart_get(app: AppHandle) -> Result<bool, String> {
    app.autolaunch().is_enabled().map_err(|e| e.to_string())
}

#[tauri::command]
async fn autostart_set(app: AppHandle, enabled: bool) -> Result<(), String> {
    let launcher = app.autolaunch();
    let result = if enabled {
        launcher.enable()
    } else {
        launcher.disable()
    };
    result.map_err(|e| e.to_string())
}

#[tauri::command]
async fn open_path(app: AppHandle, path: String, shell: State<'_, Shell>) -> Result<(), String> {
    let folder = shell
        .supervisor
        .backups_folder()
        .ok_or("Aún no se conoce la carpeta de copias.")?;
    let real = core::path_inside(Path::new(&path), Path::new(&folder))
        .ok_or("Solo se pueden abrir la carpeta de copias y lo que hay dentro.")?;
    if !real.is_dir() {
        return Err("Solo se abren carpetas.".into());
    }
    app.opener()
        .open_path(core::path_for_opening(&real), None::<&str>)
        .map_err(|e| e.to_string())
}

#[tauri::command]
async fn open_url(app: AppHandle, url: String) -> Result<(), String> {
    if !core::url_allowed(&url) {
        return Err("Ese enlace no se abre desde Tecla.".into());
    }
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|e| e.to_string())
}

/// En el Mac (solo desarrollo): el menú de la app con un «Salir» (Cmd+Q) que pasa por el flujo de
/// salida; el predefinido de macOS termina la app sin avisar.
#[cfg(target_os = "macos")]
fn mac_menu(app: &tauri::App, supervisor: Arc<Supervisor>) -> tauri::Result<()> {
    use tauri::menu::{Menu, MenuItem, PredefinedMenuItem, Submenu};
    let quit = MenuItem::with_id(app, "app-quit", "Salir de Tecla", true, Some("CmdOrCtrl+Q"))?;
    let app_menu = Submenu::with_items(
        app,
        "Tecla",
        true,
        &[
            &PredefinedMenuItem::hide(app, None)?,
            &PredefinedMenuItem::separator(app)?,
            &quit,
        ],
    )?;
    let edit = Submenu::with_items(
        app,
        "Edición",
        true,
        &[
            &PredefinedMenuItem::undo(app, None)?,
            &PredefinedMenuItem::redo(app, None)?,
            &PredefinedMenuItem::separator(app)?,
            &PredefinedMenuItem::cut(app, None)?,
            &PredefinedMenuItem::copy(app, None)?,
            &PredefinedMenuItem::paste(app, None)?,
            &PredefinedMenuItem::select_all(app, None)?,
        ],
    )?;
    app.set_menu(Menu::with_items(app, &[&app_menu, &edit])?)?;
    app.on_menu_event(move |_, event| {
        if event.id().as_ref() == "app-quit" {
            supervisor.quit();
        }
    });
    Ok(())
}

pub fn run() {
    let app = tauri::Builder::default()
        // Primero: una segunda instancia solo muestra la ventana de la primera.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_main_window(app)
        }))
        .plugin(
            tauri_plugin_log::Builder::new()
                .level(log::LevelFilter::Info)
                .build(),
        )
        .plugin(tauri_plugin_autostart::init(
            MacosLauncher::LaunchAgent,
            Some(vec![HIDDEN_ARG]),
        ))
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![
            core_send,
            core_snapshot,
            autostart_get,
            autostart_set,
            open_path,
            open_url
        ])
        .setup(|app| {
            let handle = app.handle().clone();
            let host = Arc::new(TauriHost {
                app: handle.clone(),
                tray: Mutex::new(None),
                texts: Mutex::new(TrayTexts::default()),
            });
            let program = core_program();
            let args = core_args();
            log::info!("núcleo: {} {:?}", program.display(), args);
            let supervisor = Supervisor::new(CoreConfig::new(program, args), host.clone());

            let tray = tray::create(&handle, supervisor.clone());
            let has_tray = tray.is_some();
            *host.tray.lock().unwrap_or_else(|e| e.into_inner()) = tray;
            log::info!(
                "bandeja: {}",
                if has_tray {
                    "sí"
                } else {
                    "no (cerrar la ventana sale)"
                }
            );

            let window = app
                .get_webview_window("main")
                .expect("ventana main en tauri.conf.json");
            let sup = supervisor.clone();
            let win = window.clone();
            window.on_window_event(move |event| {
                if let WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    if has_tray {
                        let _ = win.hide();
                    } else {
                        sup.quit();
                    }
                }
            });

            let hidden = has_tray && std::env::args().any(|a| a == HIDDEN_ARG);
            if !hidden {
                show_main_window(&handle);
            }

            #[cfg(target_os = "macos")]
            mac_menu(app, supervisor.clone())?;

            app.manage(Shell {
                supervisor: supervisor.clone(),
            });
            supervisor.start();

            // Solo en desarrollo: recorre el flujo de «Salir» sin tocar la bandeja.
            #[cfg(debug_assertions)]
            if let Some(ms) = std::env::var("TECLA_DEV_QUIT_AFTER_MS")
                .ok()
                .and_then(|v| v.parse().ok())
            {
                std::thread::spawn(move || {
                    std::thread::sleep(std::time::Duration::from_millis(ms));
                    log::info!("TECLA_DEV_QUIT_AFTER_MS: «Salir»");
                    supervisor.quit();
                });
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("no se pudo iniciar Tecla");

    app.run(|app, event| {
        let Some(shell) = app.try_state::<Shell>() else {
            return;
        };
        match event {
            // Cualquier petición de salir de la app pasa por el mismo flujo que «Salir». La que
            // hace el propio flujo al final (`app.exit`) ya llega con `finished()`.
            RunEvent::ExitRequested { api, .. } if !shell.supervisor.finished() => {
                api.prevent_exit();
                shell.supervisor.quit();
            }
            // Caminos que no se pueden detener (fin de sesión en Windows, `terminate:` en macOS).
            RunEvent::Exit => shell.supervisor.shutdown(EXIT_GRACE),
            _ => {}
        }
    });
}
