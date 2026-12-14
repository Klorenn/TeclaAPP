#!/bin/sh
# After removal (deb and rpm): reload the udev rules so the access the rule gave goes away. Never
# fails the removal.
if command -v udevadm >/dev/null 2>&1; then
  udevadm control --reload-rules >/dev/null 2>&1 || true
  udevadm trigger --subsystem-match=hidraw --action=change >/dev/null 2>&1 || true
fi
exit 0
