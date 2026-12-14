#!/bin/sh
# Deliberately the same for every invocation mode (install, upgrade, removal, and their rpm
# counterparts): reloading the rules is always right and always harmless.
# After install (deb and rpm): reload the udev rules and re-apply them to the hidraw nodes already
# present, so a plugged-in keyboard works without unplugging it. Never fails the install (e.g. in a
# container without udev).
if command -v udevadm >/dev/null 2>&1; then
  udevadm control --reload-rules >/dev/null 2>&1 || true
  udevadm trigger --subsystem-match=hidraw --action=change >/dev/null 2>&1 || true
fi
exit 0
