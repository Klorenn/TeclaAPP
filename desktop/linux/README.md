# desktop/linux: la regla udev

`70-tecla.rules` deja que la persona sentada ante el equipo (`TAG+="uaccess"`) abra los nodos
hidraw de 258a:010c (el teclado por cable) y 3554:fa09 (el receptor 2.4G).
Para cada Razer Blade del catálogo (1532), la tercera línea identifica el dispositivo USB y la
cuarta comprueba la interfaz. Solo se concede acceso a la interfaz de control (protocolo ratón,
`bInterfaceProtocol` 02), nunca a la interfaz con la que se escribe.
No se usa
`MODE="0666"` ni se necesitan grupos. Lleva el prefijo `70-` porque las reglas con `uaccess` tienen que ir antes
de `73-seat-late.rules`.

- **.deb y .rpm:** instalan la regla en `/usr/lib/udev/rules.d/70-tecla.rules`. Tras instalar
  (`postinst.sh`) y tras desinstalar (`postrm.sh`) recargan las reglas y las vuelven a aplicar a los
  nodos hidraw que ya hay, así que el teclado conectado funciona sin desenchufarlo. Si el sistema no
  tiene udev (un contenedor), no hacen nada y la instalación no falla.
- **AppImage:** no puede instalar la regla (no instala nada en el sistema). Hay que ponerla a mano,
  una vez, con permisos de administrador:

  ```sh
  sudo cp 70-tecla.rules /etc/udev/rules.d/70-tecla.rules
  sudo udevadm control --reload-rules
  sudo udevadm trigger --subsystem-match=hidraw --action=change
  ```

  Para quitarla: borrar `/etc/udev/rules.d/70-tecla.rules` y repetir los dos `udevadm`.
  Si ya tenías la regla para AULA en /etc, vuelve a copiarla porque tiene prioridad sobre la del paquete.

## Nombre del paquete: `tecla-app`

Los paquetes **.deb** y **.rpm** se llaman `tecla-app` y el programa se instala en `/usr/bin/tecla-app`.
No pueden llamarse `tecla`: Ubuntu, Debian y Fedora ya traen un paquete `tecla` (el visor de
distribuciones de teclado de GNOME, con `/usr/bin/tecla`). Un paquete con ese nombre hace que el
instalador degrade el de la distribución y quite `gdm3`, `gnome-shell` y `ubuntu-desktop`. El nombre sale
de `productName` y `mainBinaryName` en `src-tauri/tauri.linux.conf.json`, que Tauri aplica solo en Linux;
en Windows y en el AppImage el nombre visible sigue siendo «Tecla».
