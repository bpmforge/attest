/**
 * test-sast-tools.ts — the semgrep-scan / semgrep-rule tool bodies (plugins/lib/tools/) run the
 * engine as argv, never through a shell: a SAST pattern's $METAVARS reach the engine intact, shell
 * syntax is refused, Opengrep never gets --metrics, and an empty result is not reported as clean.
 * The engine is a stub on PATH that records its argv.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createRequire } from "node:module";

export async function testSastTools(
  root: string,
  ok: (label: string) => void,
  fail: (label: string, reason: string) => void,
): Promise<void> {
  const check = (cond: boolean, label: string, detail = "") => (cond ? ok(label) : fail(label, detail || "assertion false"));
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sast-tools-"));
  const saved = { PATH: process.env.PATH, SAST_ENGINE: process.env.SAST_ENGINE, RULEPACKS_DIR: process.env.RULEPACKS_DIR };
  const g = globalThis as any;
  const hadRequire = "require" in g;
  try {
    const bin = path.join(tmp, "bin");
    const log = path.join(tmp, "argv.json");
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, "opengrep"),
      `#!/usr/bin/env node\nrequire("fs").writeFileSync(${JSON.stringify(log)}, JSON.stringify(process.argv.slice(2)));\nif (process.env.STUB_SILENT) process.exit(0);\nconsole.log("stub-out");\n`,
      { mode: 0o755 });
    process.env.PATH = `${bin}${path.delimiter}${saved.PATH ?? ""}`;
    process.env.SAST_ENGINE = "opengrep";
    delete process.env.RULEPACKS_DIR;
    if (!hadRequire) g.require = createRequire(import.meta.url);
    const rule = (await import(path.join(root, "plugins/lib/tools/semgrep-rule.ts"))).default;
    const scan = (await import(path.join(root, "plugins/lib/tools/semgrep-scan.ts"))).default;
    const ctx = { directory: tmp };
    const argv = () => JSON.parse(fs.readFileSync(log, "utf8")) as string[];
    const marker = path.join(tmp, "pwned");

    await rule.execute({ expression: `$X.query("SELECT " + $Y)`, language: "js", paths: "a.js" }, ctx);
    check(JSON.stringify(argv()) === JSON.stringify(["-e", `$X.query("SELECT " + $Y)`, "--lang=js", "a.js"]),
      "sast-tools: semgrep-rule passes $METAVARS to the engine intact (no shell expansion)", JSON.stringify(argv()));
    await rule.execute({ expression: `x"; touch ${marker}; echo "`, language: "js" }, ctx);
    check(!fs.existsSync(marker), "sast-tools: semgrep-rule cannot run shell commands smuggled in a pattern");

    await scan.execute({ command: `semgrep scan --metrics=off --metrics off --config auto -e '$F($X)' --lang js`, paths: "src" }, ctx);
    check(JSON.stringify(argv()) === JSON.stringify(["scan", "--config", "auto", "-e", "$F($X)", "--lang", "js", "src"]),
      "sast-tools: semgrep-scan rewrites to opengrep, drops --metrics, keeps quoted $METAVARS literal", JSON.stringify(argv()));
    process.env.RULEPACKS_DIR = "/packs";
    await scan.execute({ command: "semgrep scan --config auto --config=p/js", paths: "src" }, ctx);
    check(JSON.stringify(argv()) === JSON.stringify(["scan", "--config", "/packs", "--config=/packs", "src"]),
      "sast-tools: RULEPACKS_DIR replaces registry configs", JSON.stringify(argv()));
    delete process.env.RULEPACKS_DIR;
    const refused = await scan.execute({ command: `semgrep scan . ; touch ${marker}` }, ctx);
    check(/Refusing shell syntax/.test(String(refused)) && !fs.existsSync(marker), "sast-tools: semgrep-scan refuses shell control syntax", String(refused));
    const other = await scan.execute({ command: `rm -rf /tmp/nothing-here` }, ctx);
    check(/must start with semgrep or opengrep/.test(String(other)), "sast-tools: semgrep-scan only runs the SAST engine", String(other));
    process.env.STUB_SILENT = "1";
    const silent = await scan.execute({ command: "semgrep scan --json" }, ctx);
    delete process.env.STUB_SILENT;
    check(/not evidence of a clean scan/.test(String(silent)), "sast-tools: an empty engine run is not reported as a clean scan", String(silent));
  } catch (e) {
    fail("sast-tools: test crashed", String((e as Error)?.stack ?? e));
  } finally {
    process.env.PATH = saved.PATH;
    for (const k of ["SAST_ENGINE", "RULEPACKS_DIR"] as const) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; }
    if (!hadRequire) delete g.require;
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}
