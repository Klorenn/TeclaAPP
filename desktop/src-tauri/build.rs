fn main() {
    // Solo estas órdenes se pueden llamar desde la ventana, y solo con los permisos de
    // capabilities/default.json.
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(
        tauri_build::AppManifest::new().commands(&[
            "core_send",
            "core_snapshot",
            "autostart_get",
            "autostart_set",
            "open_path",
            "open_url",
        ]),
    ))
    .expect("tauri-build");
}
