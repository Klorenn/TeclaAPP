//! El núcleo como proceso hijo: lo arranca, reenvía líneas en los dos sentidos, recuerda el último
//! `strings` y el último `state`, lo reinicia si se cae y lo cierra al salir.
//!
//! No depende de Tauri: todo lo que sale hacia la ventana, la bandeja o el sistema pasa por el
//! trait [`Host`], así que las pruebas lo usan con un núcleo falso y sin app (ver `desktop/PUENTE.md`).

use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, ExitStatus, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{json, Value};

/// Lo que la carcasa hace con lo que llega del núcleo.
///
/// Nunca se llama con el cerrojo interno tomado: se puede bloquear (p. ej. esperar al hilo
/// principal) sin riesgo de interbloqueo.
pub trait Host: Send + Sync + 'static {
    /// Una línea para la ventana (evento `core-line`): las del núcleo tal cual, o un `core-error`.
    fn line(&self, line: &str);
    /// Un aviso del sistema (`notify`).
    fn notify(&self, title: &str, body: &str);
    /// Textos nuevos para la bandeja (de `state.tray`).
    fn tray_texts(&self, texts: &TrayTexts);
    /// Terminar la app (fin del flujo de salida). Se llama una sola vez.
    fn exit(&self);
}

/// Textos de la bandeja. Antes del primer `state` valen los de [`Default`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayTexts {
    pub tooltip: String,
    pub open: String,
    pub quit: String,
}

impl Default for TrayTexts {
    fn default() -> Self {
        TrayTexts {
            tooltip: "Tecla".into(),
            open: "Abrir Tecla".into(),
            quit: "Salir".into(),
        }
    }
}

/// Cómo arrancar el núcleo.
#[derive(Clone, Debug)]
pub struct CoreConfig {
    pub program: PathBuf,
    pub args: Vec<String>,
    /// Variables de entorno añadidas (las pruebas las usan para el núcleo falso).
    pub env: Vec<(String, String)>,
    /// Cuántas veces se reinicia tras una caída o una línea ilegible antes de rendirse.
    pub max_restarts: u32,
    pub restart_delay: Duration,
    /// Cuánto se espera a que el núcleo termine tras `quit` antes de matarlo.
    pub quit_timeout: Duration,
}

impl CoreConfig {
    pub fn new(program: PathBuf, args: Vec<String>) -> Self {
        CoreConfig {
            program,
            args,
            env: Vec::new(),
            max_restarts: 3,
            restart_delay: Duration::from_secs(1),
            quit_timeout: Duration::from_secs(20),
        }
    }
}

/// Qué es una línea del núcleo (solo lo que la carcasa necesita mirar).
#[derive(Debug, PartialEq)]
pub enum Incoming {
    Strings,
    State {
        tray: Option<TrayTexts>,
        backups_folder: Option<String>,
    },
    Notify {
        title: String,
        body: String,
    },
    /// Respuesta a un pedido; `id` si es un entero.
    Reply {
        id: Option<u64>,
    },
    Other,
}

/// Los `id` de la ventana van de 1 a 999.999.999; los de la carcasa, desde 1.000.000.000.
pub const WINDOW_ID_MAX: u64 = 999_999_999;
pub const SHELL_ID_BASE: u64 = 1_000_000_000;

/// Clasifica una línea. `Err` si no es un objeto JSON.
pub fn classify(line: &str) -> Result<Incoming, String> {
    let value: Value = serde_json::from_str(line).map_err(|e| e.to_string())?;
    let obj = value
        .as_object()
        .ok_or_else(|| "no es un objeto JSON".to_string())?;
    Ok(match obj.get("type").and_then(Value::as_str) {
        Some("strings") => Incoming::Strings,
        Some("state") => {
            let state = obj.get("state");
            let tray = state
                .and_then(|s| s.get("tray"))
                .and_then(Value::as_object)
                .map(|t| {
                    let text = |key: &str, default: String| {
                        t.get(key)
                            .and_then(Value::as_str)
                            .map(str::to_owned)
                            .unwrap_or(default)
                    };
                    let d = TrayTexts::default();
                    TrayTexts {
                        tooltip: text("tooltip", d.tooltip),
                        open: text("open", d.open),
                        quit: text("quit", d.quit),
                    }
                });
            let backups_folder = state
                .and_then(|s| s.get("backups"))
                .and_then(|b| b.get("folder"))
                .and_then(Value::as_str)
                .map(str::to_owned);
            Incoming::State {
                tray,
                backups_folder,
            }
        }
        Some("notify") => Incoming::Notify {
            title: obj
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or("Tecla")
                .to_owned(),
            body: obj
                .get("body")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
        },
        Some("reply") => Incoming::Reply {
            id: obj.get("id").and_then(Value::as_u64),
        },
        _ => Incoming::Other,
    })
}

/// La línea `core-error` que recibe la ventana.
pub fn core_error_line(text: &str) -> String {
    json!({ "type": "core-error", "text": text }).to_string()
}

/// Devuelve la ruta real de `path` si es `folder` o está dentro (siguiendo enlaces y `..`).
/// Las dos tienen que existir.
pub fn path_inside(path: &Path, folder: &Path) -> Option<PathBuf> {
    let folder = folder.canonicalize().ok()?;
    let path = path.canonicalize().ok()?;
    path.starts_with(&folder).then_some(path)
}

/// La ruta como la entiende el explorador de archivos. En Windows `canonicalize` devuelve rutas
/// `\\?\C:\…` y `\\?\UNC\…`, que el explorador no siempre acepta: se quita ese prefijo.
pub fn path_for_opening(path: &Path) -> String {
    let text = path.to_string_lossy().into_owned();
    if let Some(rest) = text.strip_prefix(r"\\?\UNC\") {
        return format!(r"\\{rest}");
    }
    match text.strip_prefix(r"\\?\") {
        Some(rest) if rest.as_bytes().get(1) == Some(&b':') => rest.to_owned(),
        _ => text,
    }
}

/// Solo se abren enlaces al repositorio de Tecla.
pub fn url_allowed(url: &str) -> bool {
    const BASE: &str = "https://github.com/Klorenn/TeclaAPP";
    let Some(rest) = url.strip_prefix(BASE) else {
        return false;
    };
    let boundary = rest.is_empty() || rest.starts_with(['/', '?', '#']);
    boundary
        && !url
            .chars()
            .any(|c| c.is_whitespace() || c.is_control() || c == '\\')
}

/// Comprueba una línea de la ventana antes de mandarla al núcleo: un objeto JSON en una sola
/// línea, con `id` entero de 1 a 999.999.999, y que no sea `quit`.
pub fn check_window_line(line: &str) -> Result<(), String> {
    if line.contains(['\n', '\r']) {
        return Err("la línea no puede llevar saltos de línea".into());
    }
    let value: Value = serde_json::from_str(line).map_err(|e| format!("no es JSON: {e}"))?;
    let obj = value.as_object().ok_or("no es un objeto JSON")?;
    match obj.get("id").and_then(Value::as_u64) {
        Some(1..=WINDOW_ID_MAX) => {}
        _ => {
            return Err(format!(
                "el id tiene que ser un entero de 1 a {WINDOW_ID_MAX}"
            ))
        }
    }
    if obj.get("cmd").and_then(Value::as_str) == Some("quit") {
        return Err("salir lo hace la carcasa".into());
    }
    Ok(())
}

struct Running {
    generation: u64,
    child: Child,
    /// Tubería propia de la carcasa (no la hereda nadie más). `None` cuando ya se cerró.
    stdin: Stdin,
}

type Stdin = Arc<Mutex<Option<ChildStdin>>>;

#[derive(Default)]
struct Inner {
    generation: u64,
    running: Option<Running>,
    restarts: u32,
    quitting: bool,
    next_id: u64,
    last_strings: Option<String>,
    last_state: Option<String>,
    backups_folder: Option<String>,
    /// El `core-error` final cuando el núcleo murió y ya no se relanza (va al final de la foto).
    final_error: Option<String>,
}

pub struct Supervisor {
    cfg: CoreConfig,
    host: Arc<dyn Host>,
    inner: Mutex<Inner>,
    exited: AtomicBool,
}

impl Supervisor {
    pub fn new(cfg: CoreConfig, host: Arc<dyn Host>) -> Arc<Self> {
        Arc::new(Supervisor {
            cfg,
            host,
            inner: Mutex::new(Inner {
                next_id: SHELL_ID_BASE,
                ..Inner::default()
            }),
            exited: AtomicBool::new(false),
        })
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Arranca el núcleo y le manda `hello` (la ventana puede mandar el suyo: contesta igual).
    pub fn start(self: &Arc<Self>) {
        let mut command = Command::new(&self.cfg.program);
        command
            .args(&self.cfg.args)
            .envs(self.cfg.env.iter().map(|(k, v)| (k, v)))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            command.creation_flags(CREATE_NO_WINDOW);
        }

        let mut inner = self.lock();
        if inner.quitting || inner.running.is_some() {
            return;
        }
        inner.generation += 1;
        let generation = inner.generation;
        match command.spawn() {
            Ok(mut child) => {
                log::info!(
                    "núcleo arrancado (pid {}, intento {})",
                    child.id(),
                    generation
                );
                inner.final_error = None;
                let stdin = child.stdin.take().expect("stdin con tubería");
                let stdout = child.stdout.take().expect("stdout con tubería");
                let stderr = child.stderr.take().expect("stderr con tubería");
                inner.running = Some(Running {
                    generation,
                    child,
                    stdin: Arc::new(Mutex::new(Some(stdin))),
                });
                drop(inner);
                spawn_named("núcleo-stderr", move || forward_stderr(stderr));
                let me = Arc::clone(self);
                spawn_named("núcleo-stdout", move || me.read_stdout(generation, stdout));
                if let Err(e) = self.send_cmd("hello") {
                    log::warn!("no se pudo mandar hello: {e}");
                }
            }
            Err(e) => {
                drop(inner);
                log::error!(
                    "no se pudo arrancar el núcleo {}: {e}",
                    self.cfg.program.display()
                );
                self.failed(generation, format!("No se pudo iniciar el núcleo ({e})."));
            }
        }
    }

    /// Manda a la ventana el error y reinicia si quedan intentos.
    fn failed(self: &Arc<Self>, generation: u64, reason: String) {
        let mut inner = self.lock();
        if inner.quitting || inner.generation != generation {
            return;
        }
        let retry = inner.restarts < self.cfg.max_restarts;
        if retry {
            inner.restarts += 1;
        }
        let attempt = inner.restarts;
        let text = if retry {
            format!(
                "{reason} Reintentando ({attempt} de {}).",
                self.cfg.max_restarts
            )
        } else {
            format!("{reason} No se reintenta más.")
        };
        let line = core_error_line(&text);
        if !retry {
            inner.final_error = Some(line.clone());
        }
        drop(inner);
        log::error!("{text}");
        self.host.line(&line);
        if retry {
            let me = Arc::clone(self);
            let delay = self.cfg.restart_delay;
            spawn_named("núcleo-reinicio", move || {
                thread::sleep(delay);
                me.start();
            });
        }
    }

    fn read_stdout(self: Arc<Self>, generation: u64, stdout: impl Read) {
        let mut reader = BufReader::new(stdout);
        let mut buf = Vec::new();
        loop {
            buf.clear();
            match reader.read_until(b'\n', &mut buf) {
                Ok(0) => break,
                Ok(_) => {}
                Err(e) => {
                    log::warn!("error leyendo del núcleo: {e}");
                    break;
                }
            }
            while matches!(buf.last(), Some(b'\n' | b'\r')) {
                buf.pop();
            }
            if buf.is_empty() {
                continue;
            }
            match String::from_utf8(std::mem::take(&mut buf)) {
                Ok(line) => self.handle_line(generation, line),
                Err(_) => self.garbage(generation, "no es UTF-8"),
            }
        }
        // Fin de la salida: esperar a que el proceso termine de verdad.
        let status = loop {
            {
                let mut inner = self.lock();
                match inner.running.as_mut() {
                    Some(r) if r.generation == generation => match r.child.try_wait() {
                        Ok(Some(status)) => break Some(status),
                        Ok(None) => {}
                        Err(e) => {
                            log::warn!("no se pudo esperar al núcleo: {e}");
                            break None;
                        }
                    },
                    _ => return, // ya lo recogió otro (salida forzada)
                }
            }
            thread::sleep(Duration::from_millis(50));
        };
        self.on_exit(generation, status);
    }

    fn handle_line(self: &Arc<Self>, generation: u64, line: String) {
        let kind = match classify(&line) {
            Ok(kind) => kind,
            Err(e) => {
                log::warn!("línea ilegible del núcleo ({e}): {:.200}", line);
                return self.garbage(generation, "no es JSON");
            }
        };
        let mut tray = None;
        {
            let mut inner = self.lock();
            let current = matches!(&inner.running, Some(r) if r.generation == generation);
            if !current {
                return;
            }
            match &kind {
                Incoming::Strings => {
                    log::info!("núcleo → strings ({} bytes)", line.len());
                    inner.last_strings = Some(line.clone());
                }
                Incoming::State {
                    tray: t,
                    backups_folder,
                } => {
                    log::info!("núcleo → state ({} bytes)", line.len());
                    inner.last_state = Some(line.clone());
                    inner.backups_folder = backups_folder.clone();
                    tray = t.clone();
                }
                Incoming::Notify { .. } => log::info!("núcleo → notify"),
                Incoming::Reply { id: Some(id) } if *id >= SHELL_ID_BASE => {
                    // Respuesta a un pedido de la carcasa: no es de la ventana.
                    log::info!("núcleo → {} (para la carcasa)", summary(&line));
                    return;
                }
                Incoming::Reply { .. } | Incoming::Other => {
                    log::info!("núcleo → {}", summary(&line))
                }
            }
        }
        self.host.line(&line);
        if let Some(t) = tray {
            self.host.tray_texts(&t);
        }
        if let Incoming::Notify { title, body } = kind {
            self.host.notify(&title, &body);
        }
    }

    /// Una línea que no se entiende: el núcleo ya no es de fiar. Se lo mata (lo que aún mande se
    /// descarta, y su salida no vuelve a avisar), se avisa a la ventana y se reinicia.
    fn garbage(self: &Arc<Self>, generation: u64, what: &str) {
        {
            let mut inner = self.lock();
            if !matches!(&inner.running, Some(r) if r.generation == generation) {
                return;
            }
            kill(&mut inner);
            if inner.quitting {
                return;
            }
        }
        self.failed(generation, format!("El núcleo mandó una línea que {what}."));
    }

    fn on_exit(self: &Arc<Self>, generation: u64, status: Option<ExitStatus>) {
        let mut inner = self.lock();
        let Some(r) = inner.running.take_if(|r| r.generation == generation) else {
            return;
        };
        drop(r);
        log::info!("el núcleo terminó ({})", describe(status));
        if inner.quitting {
            return;
        }
        drop(inner);
        self.failed(
            generation,
            format!("El núcleo se cerró ({}).", describe(status)),
        );
    }

    /// Manda una línea de la ventana (comprobada antes).
    pub fn send(&self, line: &str) -> Result<(), String> {
        check_window_line(line)?;
        let stdin = self.stdin_of(&self.lock())?;
        write_line(&stdin, line)
    }

    /// Manda un pedido propio de la carcasa (`hello`, `quit`) con un `id` que no choca con los de
    /// la ventana.
    fn send_cmd(&self, cmd: &str) -> Result<(), String> {
        let (stdin, id) = {
            let mut inner = self.lock();
            let id = inner.next_id;
            inner.next_id += 1;
            (self.stdin_of(&inner)?, id)
        };
        log::info!("carcasa → {cmd} (id {id})");
        write_line(&stdin, &json!({ "id": id, "cmd": cmd }).to_string())
    }

    fn stdin_of(&self, inner: &Inner) -> Result<Stdin, String> {
        match &inner.running {
            Some(r) if !inner.quitting => Ok(Arc::clone(&r.stdin)),
            _ => Err("El núcleo no está en marcha.".into()),
        }
    }

    /// El último `strings` y el último `state`, los que haya; si el núcleo murió y ya no se
    /// relanza, además (al final) su `core-error`.
    pub fn snapshot(&self) -> Vec<String> {
        let inner = self.lock();
        inner
            .last_strings
            .iter()
            .chain(inner.last_state.iter())
            .chain(inner.final_error.iter())
            .cloned()
            .collect()
    }

    /// Ya se terminó (o se está terminando) la app por el flujo de salida.
    pub fn finished(&self) -> bool {
        self.exited.load(Ordering::SeqCst)
    }

    pub fn backups_folder(&self) -> Option<String> {
        self.lock().backups_folder.clone()
    }

    /// «Salir»: manda `quit`, espera a que el núcleo termine (o `quit_timeout`), lo mata si sigue
    /// vivo y termina la app. Si el núcleo ya no está, termina enseguida. Una segunda llamada
    /// durante la espera fuerza la salida.
    pub fn quit(self: &Arc<Self>) {
        let stdin = {
            let mut inner = self.lock();
            if inner.quitting {
                log::info!("segunda petición de salir: se fuerza");
                kill(&mut inner);
                drop(inner);
                return self.finish();
            }
            inner.quitting = true;
            inner.running.as_ref().map(|r| Arc::clone(&r.stdin))
        };
        let Some(stdin) = stdin else {
            return self.finish();
        };

        let id = {
            let mut inner = self.lock();
            let id = inner.next_id;
            inner.next_id += 1;
            id
        };
        log::info!("carcasa → quit (id {id})");
        let me = Arc::clone(self);
        spawn_named("núcleo-salida", move || {
            if let Err(e) = write_line(&stdin, &json!({ "id": id, "cmd": "quit" }).to_string()) {
                log::warn!("no se pudo mandar quit: {e}");
            }
            let deadline = Instant::now() + me.cfg.quit_timeout;
            loop {
                {
                    let mut inner = me.lock();
                    if inner.running.is_none() {
                        log::info!("el núcleo terminó tras quit");
                        break;
                    }
                    if Instant::now() >= deadline {
                        log::warn!("el núcleo no terminó a tiempo: se lo mata");
                        kill(&mut inner);
                        break;
                    }
                }
                thread::sleep(Duration::from_millis(50));
            }
            me.finish();
        });
    }

    /// La app termina por un camino que no pasa por [`Self::quit`] (fin de sesión en Windows,
    /// `terminate:` en macOS): se cierra la entrada del núcleo, que eso lo trata como `quit`, se le
    /// da hasta `grace` para terminar y, si sigue vivo, se lo mata. Si el núcleo ya terminó por el
    /// flujo de salida, no hace nada.
    pub fn shutdown(&self, grace: Duration) {
        let running = {
            let mut inner = self.lock();
            inner.quitting = true;
            inner.running.take()
        };
        let Some(mut r) = running else { return };
        log::info!("la app termina sin «Salir»: se cierra la entrada del núcleo");
        r.stdin.lock().unwrap_or_else(|e| e.into_inner()).take();
        let deadline = Instant::now() + grace;
        while Instant::now() < deadline {
            if matches!(r.child.try_wait(), Ok(Some(_))) {
                log::info!("el núcleo terminó al cerrarse su entrada");
                return;
            }
            thread::sleep(Duration::from_millis(50));
        }
        let _ = r.child.kill();
        let _ = r.child.wait();
        log::warn!("el núcleo no terminó a tiempo: se lo mató");
    }

    fn finish(&self) {
        if !self.exited.swap(true, Ordering::SeqCst) {
            self.host.exit();
        }
    }
}

fn kill(inner: &mut Inner) {
    if let Some(mut r) = inner.running.take() {
        let _ = r.child.kill();
        let _ = r.child.wait();
        log::info!("núcleo detenido");
    }
}

fn write_line(stdin: &Mutex<Option<ChildStdin>>, line: &str) -> Result<(), String> {
    let mut guard = stdin.lock().unwrap_or_else(|e| e.into_inner());
    let Some(stdin) = guard.as_mut() else {
        return Err("La entrada del núcleo ya está cerrada.".into());
    };
    let mut data = Vec::with_capacity(line.len() + 1);
    data.extend_from_slice(line.as_bytes());
    data.push(b'\n');
    stdin
        .write_all(&data)
        .and_then(|_| stdin.flush())
        .map_err(|e| format!("No se pudo escribir al núcleo: {e}"))
}

/// La salida de error del núcleo es registro para personas: va al registro de la carcasa.
fn forward_stderr(stderr: impl Read) {
    let mut reader = BufReader::new(stderr);
    let mut buf = Vec::new();
    while matches!(reader.read_until(b'\n', &mut buf), Ok(n) if n > 0) {
        let text = String::from_utf8_lossy(&buf);
        log::info!(target: "tecla-core", "{}", text.trim_end());
        buf.clear();
    }
}

fn spawn_named(name: &str, f: impl FnOnce() + Send + 'static) {
    thread::Builder::new()
        .name(name.into())
        .spawn(f)
        .expect("no se pudo crear un hilo");
}

fn describe(status: Option<ExitStatus>) -> String {
    match status.and_then(|s| s.code()) {
        Some(code) => format!("código {code}"),
        None => "sin código de salida".into(),
    }
}

/// Resumen corto de una línea para el registro (tipo e id, nunca el contenido entero).
fn summary(line: &str) -> String {
    let v: Value = serde_json::from_str(line).unwrap_or(Value::Null);
    let kind = v.get("type").and_then(Value::as_str).unwrap_or("?");
    match v.get("id") {
        Some(id) => format!("{kind} id={id} ok={}", v.get("ok").unwrap_or(&Value::Null)),
        None => kind.to_owned(),
    }
}

#[cfg(test)]
mod tests;
