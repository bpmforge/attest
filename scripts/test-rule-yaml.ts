/**
 * test-rule-yaml.ts — every bundled SAST rule file under .semgrep/ must parse as YAML and have the
 * rule shape the engines require. Three files shipped invalid (unquoted `{key: value}` patterns) and
 * the deep audit failed for every JS/Go/Ruby project until v3.19.0; nothing checked them.
 * Parsing uses python3 + PyYAML (present on GitHub's ubuntu runners); without it the pass reports
 * a visible skip, never a silent green.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import { spawnSync } from "node:child_process";

export function testRuleYaml(
  root: string,
  ok: (label: string) => void,
  fail: (label: string, reason: string) => void,
): void {
  const files: string[] = [];
  const walk = (d: string) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p);
      else if (/\.ya?ml$/.test(e.name)) files.push(p);
    }
  };
  walk(path.join(root, ".semgrep"));
  if (files.length === 0) { fail("rule-yaml: no rule files found under .semgrep/", "expected the bundled custom rules"); return; }
  const probe = spawnSync("python3", ["-c", "import yaml"], { encoding: "utf8" });
  if (probe.status !== 0) { ok(`rule-yaml: SKIPPED — python3 + PyYAML not available (${files.length} files unchecked)`); return; }
  const py = String.raw`
import json, sys, yaml
out = {}
for f in sys.argv[1:]:
    try:
        doc = yaml.safe_load(open(f, encoding="utf-8"))
    except yaml.YAMLError as e:
        out[f] = ["invalid YAML: " + str(e).replace("\n", " ")]; continue
    errs = []
    rules = doc.get("rules") if isinstance(doc, dict) else None
    if not isinstance(rules, list) or not rules:
        errs.append("top-level 'rules' list missing or empty")
    else:
        keys = ("pattern", "patterns", "pattern-either", "pattern-regex", "pattern-sources", "match", "taint")
        for i, r in enumerate(rules):
            rid = r.get("id", "#%d" % i) if isinstance(r, dict) else "#%d" % i
            if not isinstance(r, dict): errs.append("%s: not a mapping" % rid); continue
            for k in ("id", "message", "languages", "severity"):
                if k not in r: errs.append("%s: missing %s" % (rid, k))
            if not any(k in r for k in keys) and r.get("mode") != "taint":
                errs.append("%s: no pattern / patterns / pattern-either / pattern-regex" % rid)
    out[f] = errs
print(json.dumps(out))
`;
  const r = spawnSync("python3", ["-c", py, ...files], { encoding: "utf8" });
  let res: Record<string, string[]> = {};
  try { res = JSON.parse(r.stdout); } catch { fail("rule-yaml: checker crashed", r.stderr || r.stdout); return; }
  for (const f of files) {
    const errs = res[f] ?? ["not checked"];
    const rel = path.relative(root, f);
    errs.length === 0 ? ok(`rule-yaml: ${rel} parses and every rule has id/message/languages/severity/pattern`)
      : fail(`rule-yaml: ${rel}`, errs.slice(0, 5).join(" | "));
  }
}
