//! Pruebas del relevo con el núcleo falso (`desktop/scripts/fake-core.mjs`, con `node`).

use super::*;
use std::sync::Condvar;

#[derive(Default)]
struct Log {
    lines: Vec<String>,
    notifies: Vec<(String, String)>,
    tray: Vec<TrayTexts>,
    exits: u32,
}

#[derive(Default)]
struct TestHost {
    log: Mutex<Log>,
    changed: Condvar,
}

impl TestHost {
    fn wait_for(&self, what: &str, timeout: Duration, pred: impl Fn(&Log) -> bool) {
        let deadline = Instant::now() + timeout;
        let mut log = self.log.lock().unwrap();
        while !pred(&log) {
            let left = deadline.saturating_duration_since(Instant::now());
            assert!(
                !left.is_zero(),
                "esperando {what}; líneas: {:#?}",
                short(&log.lines)
            );
            log = self.changed.wait_timeout(log, left).unwrap().0;
        }
    }

    fn lines(&self) -> Vec<String> {
        self.log.lock().unwrap().lines.clone()
    }
}

fn short(lines: &[String]) -> Vec<String> {
    lines
        .iter()
        .map(|l| l.chars().take(120).collect())
        .collect()
}

impl Host for TestHost {
    fn line(&self, line: &str) {
        self.log.lock().unwrap().lines.push(line.to_owned());
        self.changed.notify_all();
    }
    fn notify(&self, title: &str, body: &str) {
        self.log
            .lock()
            .unwrap()
            .notifies
            .push((title.into(), body.into()));
        self.changed.notify_all();
    }
    fn tray_texts(&self, texts: &TrayTexts) {
        self.log.lock().unwrap().tray.push(texts.clone());
        self.changed.notify_all();
    }
    fn exit(&self) {
        self.log.lock().unwrap().exits += 1;
        self.changed.notify_all();
    }
}

fn fake_core() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../scripts/fake-core.mjs")
}

fn config(env: &[(&str, &str)]) -> CoreConfig {
    let mut cfg = CoreConfig::new(
        "node".into(),
        vec![fake_core().display().to_string(), "--demo".into()],
    );
    cfg.env = env
        .iter()
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect();
    cfg.restart_delay = Duration::from_millis(100);
    cfg.quit_timeout = Duration::from_secs(5);
    cfg
}

fn start(env: &[(&str, &str)]) -> (Arc<Supervisor>, Arc<TestHost>) {
    start_with(config(env))
}

fn start_with(cfg: CoreConfig) -> (Arc<Supervisor>, Arc<TestHost>) {
    let host = Arc::new(TestHost::default());
    let sup = Supervisor::new(cfg, host.clone());
    sup.start();
    (sup, host)
}

const T: Duration = Duration::from_secs(10);

fn kind(line: &str) -> String {
    let v: Value = serde_json::from_str(line).unwrap();
    v["type"].as_str().unwrap_or("").to_owned()
}

fn count(log: &Log, t: &str) -> usize {
    log.lines.iter().filter(|l| kind(l) == t).count()
}

fn has_reply(log: &Log, id: u64) -> bool {
    log.lines.iter().any(|l| {
        let v: Value = serde_json::from_str(l).unwrap();
        v["type"] == "reply" && v["id"] == id
    })
}

#[test]
fn hello_se_contesta_y_se_guarda_la_foto() {
    let (sup, host) = start(&[]);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let lines = host.lines();
    let kinds: Vec<_> = lines.iter().map(|l| kind(l)).collect();
    // La respuesta al hello de la carcasa (id ≥ 1.000.000.000) no llega a la ventana.
    assert_eq!(kinds, ["strings", "state"]);

    let snap = sup.snapshot();
    assert_eq!(snap.len(), 2);
    assert_eq!(kind(&snap[0]), "strings");
    assert_eq!(snap[1], lines[1], "la foto es la línea tal cual");

    let log = host.log.lock().unwrap();
    assert_eq!(
        log.tray.last().unwrap().tooltip,
        "Tecla · AULA F99 Pro · 87 %"
    );
    drop(log);
    assert!(sup.backups_folder().unwrap().ends_with("Copias"));
    sup.shutdown(Duration::ZERO);
}

#[test]
fn las_lineas_de_la_ventana_se_comprueban_y_se_reenvian() {
    let (sup, host) = start(&[]);
    host.wait_for("state", T, |l| count(l, "state") == 1);

    assert!(sup.send("no es json").is_err());
    assert!(sup.send("[1,2]").is_err());
    assert!(sup.send("{\"id\":50,\n\"cmd\":\"recheck\"}").is_err());
    assert!(sup.send(r#"{"id":51,"cmd":"quit"}"#).is_err());

    for bad in [
        r#"{"cmd":"recheck"}"#,
        r#"{"id":0,"cmd":"recheck"}"#,
        r#"{"id":-3,"cmd":"recheck"}"#,
        r#"{"id":1.5,"cmd":"recheck"}"#,
        r#"{"id":"7","cmd":"recheck"}"#,
        r#"{"id":1000000000,"cmd":"recheck"}"#,
        r#"{"id":null,"cmd":"recheck"}"#,
    ] {
        assert!(sup.send(bad).is_err(), "{bad}");
    }

    sup.send(r#"{"id":999999999,"cmd":"recheck"}"#).unwrap();
    host.wait_for("reply 999999999", T, |l| has_reply(l, 999_999_999));
    sup.send(r#"{"id":40,"cmd":"recheck"}"#).unwrap();
    host.wait_for("reply 40", T, |l| has_reply(l, 40));
    // Las líneas rechazadas no llegaron al núcleo: solo hay respuestas a 999999999 y 40.
    thread::sleep(Duration::from_millis(200));
    assert_eq!(count(&host.log.lock().unwrap(), "reply"), 2);

    sup.send(r#"{"id":41,"cmd":"notifyTest"}"#).unwrap();
    host.wait_for("notify", T, |l| !l.notifies.is_empty());
    assert_eq!(host.log.lock().unwrap().notifies[0].0, "Batería baja");
    sup.shutdown(Duration::ZERO);
}

#[test]
fn una_linea_larga_llega_entera() {
    let (sup, host) = start(&[("FAKE_CORE_BIG", "1")]);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let state = sup.snapshot().pop().unwrap();
    assert!(state.len() > 100_000, "{} bytes", state.len());
    let v: Value = serde_json::from_str(&state).unwrap();
    assert!(v["state"]["diagnostics"].as_str().unwrap().len() > 100_000);
    sup.shutdown(Duration::ZERO);
}

#[test]
fn si_se_cae_se_avisa_y_se_reinicia_tres_veces() {
    let (sup, host) = start(&[("FAKE_CORE_CRASH", "1"), ("FAKE_CORE_CRASH_MS", "300")]);
    host.wait_for("4 errores", T, |l| count(l, "core-error") == 4);
    // Sin más reinicios: se queda en error.
    thread::sleep(Duration::from_millis(800));
    let log = host.log.lock().unwrap();
    assert_eq!(count(&log, "core-error"), 4);
    assert_eq!(
        count(&log, "state"),
        4,
        "un arranque inicial y tres reinicios"
    );
    let errors: Vec<Value> = log
        .lines
        .iter()
        .filter(|l| kind(l) == "core-error")
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert!(errors[0]["text"].as_str().unwrap().contains("código 3"));
    assert!(errors[0]["text"].as_str().unwrap().contains("1 de 3"));
    assert!(errors[3]["text"]
        .as_str()
        .unwrap()
        .contains("No se reintenta"));
    // Ninguna respuesta a los hello de la carcasa llegó a la ventana.
    assert_eq!(count(&log, "reply"), 0);
    let last_error = log.lines.last().unwrap().clone();
    drop(log);
    // Una ventana recargada ve strings, state y, al final, el error.
    let snap = sup.snapshot();
    let kinds: Vec<_> = snap.iter().map(|l| kind(l)).collect();
    assert_eq!(kinds, ["strings", "state", "core-error"]);
    assert_eq!(snap[2], last_error);
    assert!(sup.send(r#"{"id":9,"cmd":"recheck"}"#).is_err());
    // Salir con el núcleo muerto termina enseguida.
    let t0 = Instant::now();
    sup.quit();
    assert_eq!(host.log.lock().unwrap().exits, 1);
    assert!(t0.elapsed() < Duration::from_secs(1));
}

#[test]
fn una_linea_ilegible_mata_y_reinicia_el_nucleo() {
    let (sup, host) = start(&[("FAKE_CORE_GARBAGE", "1")]);
    host.wait_for("primer error", T, |l| count(l, "core-error") >= 1);
    // Tras el reinicio el núcleo nuevo vuelve a contestar hello y manda su estado.
    host.wait_for("segundo state", T, |l| count(l, "state") >= 2);
    let lines = host.lines();
    let first_error = lines.iter().position(|l| kind(l) == "core-error").unwrap();
    assert!(lines[first_error].contains("no es JSON"));
    // Ninguna línea ilegible llega a la ventana.
    assert!(lines
        .iter()
        .all(|l| serde_json::from_str::<Value>(l).is_ok()));
    sup.shutdown(Duration::ZERO);
}

#[test]
fn salir_manda_quit_y_espera_al_nucleo() {
    let (sup, host) = start(&[]);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let t0 = Instant::now();
    sup.quit();
    host.wait_for("salida", T, |l| l.exits == 1);
    assert!(t0.elapsed() < Duration::from_secs(4), "{:?}", t0.elapsed());
    assert!(sup.lock().running.is_none());
    // Sin core-error, y las respuestas a hello y quit (de la carcasa) no llegan a la ventana.
    let log = host.log.lock().unwrap();
    assert_eq!(count(&log, "core-error"), 0);
    assert_eq!(count(&log, "reply"), 0);
}

#[test]
fn si_el_nucleo_no_sale_se_lo_mata_al_vencer_la_espera() {
    let mut cfg = config(&[("FAKE_CORE_IGNORE_QUIT", "1")]);
    cfg.quit_timeout = Duration::from_millis(700);
    let (sup, host) = start_with(cfg);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let t0 = Instant::now();
    sup.quit();
    host.wait_for("salida", T, |l| l.exits == 1);
    assert!(t0.elapsed() >= Duration::from_millis(650));
    assert!(sup.lock().running.is_none());
    assert_eq!(count(&host.log.lock().unwrap(), "core-error"), 0);
}

#[test]
fn un_segundo_salir_fuerza_la_salida() {
    let mut cfg = config(&[("FAKE_CORE_IGNORE_QUIT", "1")]);
    cfg.quit_timeout = Duration::from_secs(20);
    let (sup, host) = start_with(cfg);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    sup.quit();
    thread::sleep(Duration::from_millis(200));
    assert_eq!(host.log.lock().unwrap().exits, 0);
    sup.quit();
    assert_eq!(host.log.lock().unwrap().exits, 1);
    assert!(sup.lock().running.is_none());
    // El hilo de espera no vuelve a terminar la app.
    thread::sleep(Duration::from_millis(200));
    assert_eq!(host.log.lock().unwrap().exits, 1);
}

#[test]
fn si_no_arranca_se_avisa() {
    let mut cfg = CoreConfig::new("/no/existe/tecla-core".into(), vec![]);
    cfg.max_restarts = 1;
    cfg.restart_delay = Duration::from_millis(50);
    let (_sup, host) = start_with(cfg);
    host.wait_for("2 errores", T, |l| count(l, "core-error") == 2);
    let lines = host.lines();
    assert!(lines[0].contains("No se pudo iniciar el núcleo"));
    assert!(lines[1].contains("No se reintenta"));
}

#[test]
fn clasifica_las_lineas() {
    assert_eq!(
        classify(r#"{"type":"strings","language":"es","table":{}}"#),
        Ok(Incoming::Strings)
    );
    assert!(classify("hola").is_err());
    assert!(classify("42").is_err());
    assert_eq!(
        classify(r#"{"type":"reply","id":1,"ok":true}"#),
        Ok(Incoming::Reply { id: Some(1) })
    );
    assert_eq!(classify(r#"{"type":"battery"}"#), Ok(Incoming::Other));
    assert_eq!(
        classify(r#"{"type":"state","state":{"tray":null,"backups":{"folder":null}}}"#),
        Ok(Incoming::State {
            tray: None,
            backups_folder: None
        })
    );
    let Ok(Incoming::State { tray: Some(t), .. }) = classify(
        r#"{"type":"state","state":{"tray":{"tooltip":"T","open":"Open Tecla","quit":"Quit"}}}"#,
    ) else {
        panic!()
    };
    assert_eq!(
        t,
        TrayTexts {
            tooltip: "T".into(),
            open: "Open Tecla".into(),
            quit: "Quit".into()
        }
    );
    let line = core_error_line("se cayó \"x\"");
    let v: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(v, json!({"type":"core-error","text":"se cayó \"x\""}));
}

#[test]
fn solo_se_abren_rutas_dentro_de_la_carpeta_de_copias() {
    let base = std::env::temp_dir().join(format!("tecla-prueba-rutas-{}", std::process::id()));
    let folder = base.join("Copias");
    let item = folder.join("2026-12-12 13.10.52");
    std::fs::create_dir_all(&item).unwrap();
    std::fs::create_dir_all(base.join("Copias2")).unwrap();
    std::fs::create_dir_all(base.join("otra")).unwrap();

    assert!(path_inside(&folder, &folder).is_some());
    assert!(path_inside(&item, &folder).is_some());
    assert!(path_inside(
        &folder.join("2026-12-12 13.10.52/../2026-12-12 13.10.52"),
        &folder
    )
    .is_some());
    assert!(path_inside(&base, &folder).is_none());
    assert!(path_inside(&base.join("Copias2"), &folder).is_none());
    assert!(path_inside(&folder.join("../otra"), &folder).is_none());
    assert!(path_inside(&folder.join("no-existe"), &folder).is_none());
    assert!(path_inside(Path::new(""), &folder).is_none());
    #[cfg(unix)]
    {
        let link = folder.join("enlace");
        let _ = std::fs::remove_file(&link);
        std::os::unix::fs::symlink(base.join("otra"), &link).unwrap();
        assert!(
            path_inside(&link, &folder).is_none(),
            "un enlace no saca de la carpeta"
        );
    }
    let _ = std::fs::remove_dir_all(&base);
}

#[test]
fn solo_se_abren_enlaces_del_repositorio() {
    assert!(url_allowed("https://github.com/Klorenn/TeclaAPP"));
    assert!(url_allowed("https://github.com/Klorenn/TeclaAPP/releases"));
    assert!(url_allowed("https://github.com/Klorenn/TeclaAPP#readme"));
    assert!(!url_allowed("https://github.com/Klorenn/TeclaAPPotro"));
    assert!(!url_allowed("http://github.com/Klorenn/TeclaAPP"));
    assert!(!url_allowed("https://github.com/Klorenn/TeclaAPP/ x"));
    assert!(!url_allowed(
        "https://example.com/?https://github.com/Klorenn/TeclaAPP"
    ));
    assert!(!url_allowed("file:///etc/passwd"));
}

#[test]
fn las_rutas_de_windows_se_abren_sin_el_prefijo_largo() {
    assert_eq!(
        path_for_opening(Path::new(r"\\?\C:\Users\x\Copias")),
        r"C:\Users\x\Copias"
    );
    assert_eq!(
        path_for_opening(Path::new(r"\\?\UNC\srv\c\Copias")),
        r"\\srv\c\Copias"
    );
    assert_eq!(
        path_for_opening(Path::new("/home/x/Copias")),
        "/home/x/Copias"
    );
}

#[test]
fn el_error_final_se_borra_si_el_nucleo_vuelve_a_arrancar() {
    let mut cfg = config(&[("FAKE_CORE_CRASH", "1"), ("FAKE_CORE_CRASH_MS", "1500")]);
    cfg.max_restarts = 0;
    let (sup, host) = start_with(cfg);
    host.wait_for("error final", T, |l| count(l, "core-error") == 1);
    assert_eq!(kind(sup.snapshot().last().unwrap()), "core-error");
    // Un arranque que sale bien (aquí a mano) quita el error de la foto.
    sup.start();
    host.wait_for("segundo state", T, |l| count(l, "state") == 2);
    let kinds: Vec<_> = sup.snapshot().iter().map(|l| kind(l)).collect();
    assert_eq!(kinds, ["strings", "state"]);
    sup.shutdown(Duration::ZERO);
}

#[test]
fn al_terminar_sin_salir_se_cierra_la_entrada_y_el_nucleo_sale() {
    let (sup, host) = start(&[]);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let t0 = Instant::now();
    sup.shutdown(Duration::from_secs(5));
    assert!(t0.elapsed() < Duration::from_secs(2), "{:?}", t0.elapsed());
    assert!(sup.lock().running.is_none());
    assert_eq!(count(&host.log.lock().unwrap(), "core-error"), 0);
}

#[test]
fn al_terminar_sin_salir_un_nucleo_que_no_sale_se_mata() {
    let (sup, host) = start(&[("FAKE_CORE_IGNORE_QUIT", "1")]);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let pid = sup.lock().running.as_ref().unwrap().child.id();
    let t0 = Instant::now();
    sup.shutdown(Duration::from_millis(500));
    assert!(t0.elapsed() >= Duration::from_millis(450));
    #[cfg(unix)]
    {
        let alive = Command::new("kill")
            .args(["-0", &pid.to_string()])
            .status()
            .unwrap()
            .success();
        assert!(!alive, "el núcleo {pid} sigue vivo");
    }
    let _ = pid;
}

// --- Núcleo que deja de leer su entrada (FAKE_CORE_NO_READ) ---

/// Manda más de 64 KB de líneas a un núcleo que no lee. Ninguna llamada puede quedarse esperando.
/// Devuelve (aceptadas, rechazadas).
fn flood(sup: &Supervisor) -> (usize, usize) {
    let pad = "x".repeat(300);
    let (mut ok, mut err) = (0, 0);
    let t0 = Instant::now();
    for id in 1..=1000u64 {
        let line = format!(r#"{{"id":{id},"cmd":"lighting.paint","pad":"{pad}"}}"#);
        let t = Instant::now();
        match sup.send(&line) {
            Ok(()) => ok += 1,
            Err(_) => err += 1,
        }
        assert!(
            t.elapsed() < Duration::from_millis(200),
            "send tardó {:?}",
            t.elapsed()
        );
    }
    assert!(t0.elapsed() < Duration::from_secs(3), "{:?}", t0.elapsed());
    eprintln!(
        "flood: {ok} aceptadas, {err} rechazadas en {:?}",
        t0.elapsed()
    );
    assert!(ok * 300 > 64 * 1024, "solo {ok} aceptadas");
    (ok, err)
}

fn stuck_core(quit_timeout: Duration) -> (Arc<Supervisor>, Arc<TestHost>, u32) {
    let mut cfg = config(&[("FAKE_CORE_NO_READ", "1")]);
    cfg.quit_timeout = quit_timeout;
    let (sup, host) = start_with(cfg);
    host.wait_for("state", T, |l| count(l, "state") == 1);
    let pid = sup.lock().running.as_ref().unwrap().child.id();
    (sup, host, pid)
}

#[cfg(unix)]
fn alive(pid: u32) -> bool {
    Command::new("kill")
        .args(["-0", &pid.to_string()])
        .stderr(Stdio::null())
        .status()
        .unwrap()
        .success()
}
#[cfg(not(unix))]
fn alive(_pid: u32) -> bool {
    false
}

#[test]
fn con_un_nucleo_que_no_lee_send_no_se_bloquea() {
    let (sup, _host, pid) = stuck_core(Duration::from_secs(1));
    let (_, err) = flood(&sup);
    assert!(err > 0, "la cola llena tiene que contestar con error");
    sup.shutdown(Duration::ZERO);
    assert!(!alive(pid));
}

#[test]
fn con_un_nucleo_que_no_lee_salir_respeta_el_plazo() {
    let (sup, host, pid) = stuck_core(Duration::from_secs(1));
    flood(&sup);
    let t0 = Instant::now();
    sup.quit();
    assert!(t0.elapsed() < Duration::from_millis(200), "quit() bloqueó");
    host.wait_for("salida", T, |l| l.exits == 1);
    let took = t0.elapsed();
    assert!(
        took >= Duration::from_millis(900) && took < Duration::from_secs(2),
        "{took:?}"
    );
    assert!(sup.lock().running.is_none());
    assert!(!alive(pid), "el núcleo {pid} sigue vivo");
}

#[test]
fn con_un_nucleo_que_no_lee_terminar_respeta_la_gracia() {
    let (sup, _host, pid) = stuck_core(Duration::from_secs(20));
    flood(&sup);
    let t0 = Instant::now();
    sup.shutdown(Duration::from_millis(500));
    let took = t0.elapsed();
    assert!(took < Duration::from_millis(1500), "{took:?}");
    assert!(sup.lock().running.is_none());
    assert!(!alive(pid), "el núcleo {pid} sigue vivo");
}

#[test]
fn con_un_nucleo_que_no_lee_un_segundo_salir_fuerza() {
    let (sup, host, pid) = stuck_core(Duration::from_secs(20));
    flood(&sup);
    sup.quit();
    thread::sleep(Duration::from_millis(100));
    assert_eq!(host.log.lock().unwrap().exits, 0);
    let t0 = Instant::now();
    sup.quit();
    assert!(
        t0.elapsed() < Duration::from_millis(500),
        "{:?}",
        t0.elapsed()
    );
    assert_eq!(host.log.lock().unwrap().exits, 1);
    assert!(!alive(pid), "el núcleo {pid} sigue vivo");
}

#[test]
fn se_manda_el_valor_comprobado_no_el_texto_de_la_ventana() {
    // Con claves repetidas, el núcleo podría leer la primera; se manda lo que se comprobó.
    let line = check_window_line(r#"{"id":5,"cmd":"quit","cmd":"recheck"}"#).unwrap();
    let v: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(v, json!({"id":5,"cmd":"recheck"}));
    assert_eq!(line.matches("cmd").count(), 1);
    assert!(check_window_line(r#"{"id":5,"cmd":"recheck","cmd":"quit"}"#).is_err());
    assert!(check_window_line(r#"{"id":5,"id":2000000000,"cmd":"recheck"}"#).is_err());
}
