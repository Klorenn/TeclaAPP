# CHidapi

[hidapi](https://github.com/libusb/hidapi) 0.16.0, vendored from the release tarball of
libusb/hidapi, for Tecla on Linux and Windows. On the Mac nothing here is compiled or linked.

hidapi is offered under three licences (`upstream/LICENSE.txt`); Tecla uses it under the
BSD-style licence, `upstream/LICENSE-bsd.txt`.

- `upstream/` holds the upstream files, unchanged: `hidapi/hidapi.h`, `linux/hid.c`, the
  `windows/` sources and private headers that `windows/hid.c` needs, the licences and `VERSION`.
  SwiftPM does not compile that folder directly (`exclude:` in `Package.swift`).
- `hidapi_shim.c` includes the backend for the system being built (`_WIN32` or `__linux__`).
  On Windows it also adds `tecla_hid_interface_list` (Tecla's, declared in `include/CHidapi.h`):
  the present HID interfaces from the configuration manager, with the functions hidapi loaded.
- System libraries: libudev on Linux (`linux/CMakeLists.txt`: `pkg_check_modules(libudev …)`);
  none on Windows (`windows/CMakeLists.txt` links nothing more: `hid.dll` and `cfgmgr32.dll`
  are loaded at run time with `LoadLibraryW`).

To update: replace the files in `upstream/` with the same files of the new release and change
the version above.
