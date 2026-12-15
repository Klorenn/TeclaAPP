#!/usr/bin/env bash
# CI only: starts the installed app (simulated keyboard) under Xvfb, inside its own
# D-Bus session, waits until a window titled "Tecla" is mapped, the shell's log shows the core's
# state line and the screen is painted (at least 16 colours), and saves a screenshot.
# These are signs, not a check of the content: the loading or the error screen would pass too, so
# look at the screenshot.
#   ci-screenshot-linux.sh <app executable> <screenshot.png> <app log>
# WebKitGTK under Xvfb may need software rendering. The attempts go from no extra variables to
# more of them; the log says which one painted the window (the README passes that on to users).
# Exit codes: 0 = screenshot taken once those signs were there, or the runner cannot take
# screenshots at all (explained in the log); 1 = the signs never all appeared.
set -u

app=$1
out=$2
log=$3
export TECLA_DEMO="${4:-1}"
case "$TECLA_DEMO" in 1|blade-rgb) ;; *) exit 64 ;; esac
export DISPLAY=:99

Xvfb :99 -screen 0 1280x800x24 -nolisten tcp >/dev/null 2>&1 &
xvfb_pid=$!
trap 'kill "$xvfb_pid" 2>/dev/null; wait "$xvfb_pid" || true' EXIT
for _ in $(seq 50); do
  xdpyinfo >/dev/null 2>&1 && break
  sleep 0.2
done
if ! xdpyinfo >/dev/null 2>&1; then
  echo "::warning::Xvfb did not start on this runner: no screenshot can be taken"
  exit 0
fi

# Number of distinct colours on the screen (1 = blank).
colours() {
  import -window root "$1" 2>/dev/null && convert "$1" -format %k info: 2>/dev/null || echo 0
}

attempt() {
  local label=$1
  shift
  echo "--- attempt: $label"
  : >"$log"
  # Own process group, so the app, its D-Bus session and the core all go away together.
  setsid env "$@" dbus-run-session -- "$app" >"$log" 2>&1 &
  local pid=$!
  local ready=0
  for i in $(seq 40); do
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "the app exited after ${i}s"
      break
    fi
    # Lines read `0x… "Tecla": ("tecla" "Tecla") …`: match the title before the colon, not the class.
    xwininfo -root -tree 2>/dev/null | grep -Eq '^ *0x[0-9a-f]+ "Tecla": ' || continue
    grep -q 'núcleo → state' "$log" || continue
    local n
    n=$(colours /tmp/tecla-probe.png)
    echo "after ${i}s: window titled Tecla mapped, state line seen in the log, $n colours on screen"
    if [ "$n" -ge 16 ]; then
      ready=1
      break
    fi
  done
  if [ "$ready" = 1 ]; then
    # Let the first state finish drawing, then take the picture that is kept.
    sleep 2
    import -window root "$out"
    echo "screenshot saved ($(convert "$out" -format %k info:) colours) with: $label"
  fi
  kill -TERM -- "-$pid" 2>/dev/null
  sleep 1
  kill -KILL -- "-$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  echo "--- app log ($label)"
  cat "$log"
  [ "$ready" = 1 ]
}

attempt "no extra variables" && exit 0
attempt "WEBKIT_DISABLE_DMABUF_RENDERER=1" WEBKIT_DISABLE_DMABUF_RENDERER=1 && exit 0
attempt "WEBKIT_DISABLE_DMABUF_RENDERER=1 LIBGL_ALWAYS_SOFTWARE=1" \
  WEBKIT_DISABLE_DMABUF_RENDERER=1 LIBGL_ALWAYS_SOFTWARE=1 && exit 0
echo "::error::never saw all of: a window titled Tecla, the state line in the log, a painted screen"
import -window root "$out" 2>/dev/null
exit 1
