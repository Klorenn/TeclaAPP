// Exercise the installed core through stdin/stdout independently of the screenshot timing.
// Keep --demo even when testing TECLA_DEMO, so a missing mode never starts real monitors.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { createInterface } from "node:readline";
import { dirname, join, resolve } from "node:path";

const exe = resolve(process.argv[2]);
for (const mode of ["1", "blade", "blade-rgb", "ambos"]) {
  const env = { ...process.env, TECLA_DEMO: mode };
  if (process.platform === "win32") {
    // An installed app must work without the Swift development environment.
    for (const key of Object.keys(env)) if (key.toUpperCase() === "PATH") delete env[key];
    env.PATH = [dirname(exe), join(process.env.SystemRoot, "System32"), process.env.SystemRoot].join(";");
  }
  const child = spawn(exe, ["--demo"], { env, stdio: ["pipe", "pipe", "inherit"] });
  const closed = once(child, "close");
  const lines = createInterface({ input: child.stdout, crlfDelay: Infinity });
  const timeout = setTimeout(() => child.kill(), 30000);
  let id = 0;
  const send = (cmd, params = {}) => child.stdin.write(JSON.stringify({ id: ++id, cmd, ...params }) + "\n");
  let selected = false;
  let done = false;
  try {
    send("hello");
    send("windowFocus", { focused: true });
    for await (const line of lines) {
      const { type, state, ok, error } = JSON.parse(line);
      if (type === "reply") assert.equal(ok, true, error);
      if (done || type !== "state") continue;
      assert.equal(state.app.demo, true);
      if (!state.lighting?.available) continue;
      if (mode === "1" || (mode === "ambos" && !selected)) {
        if (state.connection.kind !== "cable" || state.battery?.level !== 87) continue;
        if (mode === "ambos") {
          if (state.keyboards.length !== 2) continue;
          selected = true;
          send("keyboard.select", { keyboard: "builtIn" });
          continue;
        }
      } else {
        if (state.connection.kind !== "builtIn") continue;
        assert.equal(state.battery, null);
        assert.equal(state.keyboard.hasBattery, false);
        assert.equal(state.keyboard.code, mode === "blade" ? "1532:0252" : "1532:0253");
        assert.equal(state.lighting.draft.perKey?.length ?? 0, mode === "blade" ? 0 : 96);
      }
      done = true;
      send("quit");
    }
    const [code] = await closed;
    assert.equal(code, 0, "Core exited unexpectedly in " + mode);
    assert.ok(done, "No ready keyboard in " + mode);
    console.log("Demo " + mode + " OK");
  } finally {
    clearTimeout(timeout);
    if (child.exitCode === null) child.kill();
  }
}
