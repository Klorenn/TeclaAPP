// Sin consola en Windows (en las compilaciones de publicación).
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    tecla_lib::run();
}
