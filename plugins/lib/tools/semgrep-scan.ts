// plugins/lib/tools/semgrep-scan.ts — the body of tools/semgrep-scan.ts, framework-neutral (WP-V1).
// NO opencode imports: tools/semgrep-scan.ts (v1) re-wraps this with tool() + zod; the v2 shell registers it
// through ctx.tool.transform. Edit behaviour HERE.
// Prefer Opengrep (LGPL fork): the Semgrep-maintained registry rules are licensed
// for internal use only, so client-facing scans must use Opengrep + in-house
// bpm-rulepacks. Opengrep is CLI/rule-format compatible; Semgrep is the fallback.
function resolveEngine(): "opengrep" | "semgrep" | null {
  const { execSync } = require("child_process");
  const has = (b: string) => {
    try {
      execSync(`command -v ${b}`, { stdio: "ignore" });
      return true;
    } catch {
      return false;
    }
  };
  const forced = process.env.SAST_ENGINE;
  if (forced === "opengrep" || forced === "semgrep")
    return has(forced) ? forced : null;
  if (has("opengrep")) return "opengrep";
  if (has("semgrep")) return "semgrep";
  return null;
}

// Split a command string into argv the way a shell would for plain words and quotes, but with NO
// expansion: $VARS, globs, ~ stay literal (SAST patterns and configs are full of `$`). Shell control
// syntax is refused rather than run — this tool executes argv, never a shell.
function splitCommand(raw: string): { argv: string[] } | { error: string } {
  const argv: string[] = [];
  let cur = "", inWord = false, quote: '"' | "'" | null = null;
  for (let i = 0; i < raw.length; i++) {
    const c = raw[i];
    if (quote) {
      if (c === quote) quote = null;
      else if (c === "\\" && quote === '"' && i + 1 < raw.length && '"\\'.includes(raw[i + 1])) cur += raw[++i];
      else cur += c;
      continue;
    }
    if (c === "'" || c === '"') { quote = c; inWord = true; continue; }
    if (c === "\\" && i + 1 < raw.length) { cur += raw[++i]; inWord = true; continue; }
    if (/\s/.test(c)) { if (inWord) { argv.push(cur); cur = ""; inWord = false; } continue; }
    if (";&|<>`".includes(c) || (c === "$" && raw[i + 1] === "(")) {
      return { error: `Refusing shell syntax '${c}' in the scan command: pass one semgrep/opengrep invocation; it runs without a shell.` };
    }
    cur += c; inWord = true;
  }
  if (quote) return { error: "Unbalanced quote in the scan command." };
  if (inWord) argv.push(cur);
  return { argv };
}

// Rewrites a legacy `semgrep …` command to the resolved engine and, when
// RULEPACKS_DIR is set, swaps license-restricted registry configs for our packs.
// Opengrep rejects --metrics (and sends no metrics), so the flag is dropped for it.
function buildSastArgv(
  argv: string[],
  engine: "opengrep" | "semgrep",
  rulepacks = process.env.RULEPACKS_DIR,
): string[] {
  const out = [...argv];
  if (out[0] === "semgrep" || out[0] === "opengrep") out[0] = engine;
  const res: string[] = [];
  for (let i = 0; i < out.length; i++) {
    const a = out[i];
    if (engine === "opengrep") {
      if (/^--metrics=/.test(a)) continue;
      if (a === "--metrics") { i++; continue; }
    }
    if (rulepacks && (a === "--config" || a === "-c") && i + 1 < out.length && (out[i + 1] === "auto" || out[i + 1].startsWith("p/"))) {
      res.push(a, rulepacks); i++; continue;
    }
    if (rulepacks && /^--config=(auto|p\/.+)$/.test(a)) { res.push(`--config=${rulepacks}`); continue; }
    res.push(a);
  }
  return res;
}

const def = {
  description:
    "Run a SAST scan (Opengrep preferred, Semgrep fallback) on the codebase",

  async execute(args: any, context: any) {
    const paths: string[] = args.paths
      ? String(args.paths).split(",").map((p: string) => p.trim()).filter(Boolean)
      : [context.directory];
    const split = splitCommand(String(args.command ?? "semgrep scan"));
    if ("error" in split) return split.error;
    const engine = resolveEngine();
    if (!engine) {
      return "No SAST engine found. Install Opengrep (preferred): see references/semgrep-guide.md.";
    }
    const raw = [...split.argv];
    if (args.config) raw.push("--config", String(args.config));
    raw.push(...paths);
    const [bin, ...argv] = buildSastArgv(raw, engine);
    if (bin !== engine) {
      return `The scan command must start with semgrep or opengrep (got '${bin}').`;
    }

    return new Promise<string>((resolve, reject) => {
      const { spawn } = require("child_process");
      const proc = spawn(bin, argv, {
        cwd: context.directory,
        shell: false,
      });

      let output = "";
      let errorOutput = "";

      proc.stdout.on("data", (data: Buffer | string) => {
        output += data.toString();
      });

      proc.stderr.on("data", (data: Buffer | string) => {
        errorOutput += data.toString();
      });

      const timer = setTimeout(() => {
        proc.kill("SIGTERM");
        reject(new Error(`Command timed out after ${args.timeout ?? 120}s`));
      }, (args.timeout ?? 120) * 1000);

      proc.on("close", (code: number | null) => {
        clearTimeout(timer);
        if (code === 0 || code === 1) {
          // Semgrep returns 1 when findings found
          // An exit 0/1 with nothing on stdout is not a clean scan: say so, with whatever stderr had.
          resolve(output || (errorOutput ? `No results on stdout (exit ${code}). stderr:\n${errorOutput}` : `Scan produced no output (exit ${code}) — not evidence of a clean scan.`));
        } else {
          reject(
            new Error(`Command failed with exit code ${code}: ${errorOutput}`),
          );
        }
      });

      proc.on("error", (err: Error) => {
        clearTimeout(timer);
        reject(err);
      });
    });
  },
};

export const name = "semgrep-scan";
export const description: string = def.description;
export const inputSchema: Record<string, any> = {
  "type": "object",
  "properties": {
    "command": {
      "description": "Scan command; the `semgrep` prefix is rewritten to the resolved engine",
      "default": "semgrep scan",
      "type": "string"
    },
    "config": {
      "description": "Config to use (prefer in-house rulepacks; registry packs are license-restricted for service use)",
      "type": "string"
    },
    "paths": {
      "description": "Paths to scan (comma-separated)",
      "type": "string"
    },
    "timeout": {
      "description": "Timeout in seconds",
      "default": 120,
      "type": "number"
    }
  }
};
export const execute: (args: any, ctx: any) => Promise<any> = def.execute;
export default { name, description, inputSchema, execute };
