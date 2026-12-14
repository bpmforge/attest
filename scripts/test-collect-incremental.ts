/**
 * test-collect-incremental.ts — WP-A1 (INCREMENTAL_SCAN_PLAN.md) for scripts/test.ts.
 *
 * scripts/scan/collect.sh keeps a ledger and, on the next run, scans only the
 * files changed since the last full result, merging the prior findings for
 * untouched files. Fixtures are tmp git repos (deleted afterwards). semgrep, npm
 * and knip are replaced by tiny stubs on PATH so the merge behaviour is exact and
 * network-free; the secrets grep battery (no external tool) is exercised for real.
 */

import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import { spawnSync } from "child_process";

export async function testCollectIncremental(
  root: string,
  ok: (label: string) => void,
  fail: (label: string, reason: string) => void,
): Promise<void> {
  const collect = path.join(root, "scripts/scan/collect.sh");
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "collect-incr-"));
  const fx = path.join(tmp, "repo");
  const stubs = path.join(tmp, "stubs");
  const log = path.join(tmp, "stub.log");
  fs.mkdirSync(fx, { recursive: true });
  fs.mkdirSync(stubs, { recursive: true });
  fs.writeFileSync(log, "");

  const check = (cond: boolean, label: string, detail = "") =>
    cond ? ok(label) : fail(label, detail || "assertion false");

  try {
    // ---- stubs -----------------------------------------------------------
    const stub = (name: string, body: string) => {
      fs.writeFileSync(path.join(stubs, name), `#!/usr/bin/env bash\n${body}\n`, { mode: 0o755 });
    };
    stub(
      "semgrep",
      `if [[ "$1" == "--version" ]]; then echo "1.0.0-stub"; exit 0; fi
echo semgrep >> "$STUB_LOG"
[[ -n "\${SG_ARGS:-}" ]] && printf '%s\\n' "$*" >> "$SG_ARGS"
shift; targets=()
while [[ $# -gt 0 ]]; do case "$1" in --config) shift 2;; --json|--quiet|--metrics=off) shift;; *) targets+=("$1"); shift;; esac; done
grep -rnH --exclude-dir=.git --exclude-dir=docs --exclude-dir=.semgrep -- "VULN" "\${targets[@]}" 2>/dev/null \\
 | while IFS=: read -r f l rest; do jq -nc --arg p "\${f#./}" --argjson l "$l" '{check_id:"stub.vuln",path:$p,start:{line:$l},extra:{severity:"ERROR",message:"stub"}}'; done \\
 | jq -s '{results:.,errors:[]}'`,
    );
    stub(
      "npm",
      `echo npm >> "$STUB_LOG"; echo '{"metadata":{"vulnerabilities":{}},"vulnerabilities":{}}'`,
    );
    stub(
      "knip",
      `if [[ "$1" == "--version" ]]; then echo "5.0.0-stub"; exit 0; fi
echo knip >> "$STUB_LOG"; echo '{"files":[],"issues":[]}'`,
    );

    const baseEnv = {
      ...process.env,
      PATH: `${stubs}${path.delimiter}${process.env.PATH ?? ""}`,
      STUB_LOG: log,
      GIT_AUTHOR_NAME: "t",
      GIT_AUTHOR_EMAIL: "t@t",
      GIT_COMMITTER_NAME: "t",
      GIT_COMMITTER_EMAIL: "t@t",
    } as NodeJS.ProcessEnv;

    const git = (...args: string[]) => {
      const r = spawnSync("git", ["-c", "commit.gpgsign=false", ...args], {
        cwd: fx, env: baseEnv, encoding: "utf8",
      });
      if (r.status !== 0) throw new Error(`git ${args.join(" ")}: ${r.stderr}`);
      return r.stdout.trim();
    };
    const write = (rel: string, content: string) => {
      const p = path.join(fx, rel);
      fs.mkdirSync(path.dirname(p), { recursive: true });
      fs.writeFileSync(p, content);
    };
    const commit = (msg: string) => { git("add", "-A"); git("commit", "-q", "-m", msg); };

    type Run = { out: any; err: string; status: number | null; rawOut: string };
    const run = (args: string[], env: NodeJS.ProcessEnv = {}, pathOverride?: string): Run => {
      const e = { ...baseEnv, ...env } as NodeJS.ProcessEnv;
      if (pathOverride !== undefined) e.PATH = pathOverride;
      const r = spawnSync("bash", [collect, "--root", fx, ...args], { env: e, encoding: "utf8", timeout: 120_000 });
      let out: any = null;
      try { out = JSON.parse(fs.readFileSync(path.resolve(fx, r.stdout.trim()), "utf8")); } catch { /* reported by caller */ }
      return { out, err: r.stderr || "", status: r.status, rawOut: r.stdout.trim() };
    };
    const stubCalls = (n: string) => fs.readFileSync(log, "utf8").split("\n").filter((l) => l === n).length;
    const sorted = (a: any[]) => a.map((x) => JSON.stringify(x)).sort();
    const byPath = (a: any[], p: string) => sorted((a ?? []).filter((f) => f.path === p));
    const ledgerPath = path.join(fx, "docs/work/scan/ledger.json");
    const readLedger = () => JSON.parse(fs.readFileSync(ledgerPath, "utf8"));

    // ---- fixture ---------------------------------------------------------
    git("init", "-q", "-b", "main");
    write(".gitignore", "docs/work/scan/\nnode_modules/\n");
    write("a.js", "// VULN a\nconst a = 1;\n");
    write("b.js", 'const k = "AKIAABCDEFGHIJKLMNOP";\n// VULN b\n');
    write("c.js", "const c = 3;\n");
    write("d.js", 'const t = "AKIAZZZZZZZZZZZZZZZZ";\n');
    write("package.json", '{"name":"fx","version":"1.0.0"}\n');
    write("package-lock.json", '{"name":"fx","lockfileVersion":3}\n');
    write(".semgrep/r.yml", "rules: []\n");
    commit("init");

    // ---- 1. full run: scope=tree, ledger written --------------------------
    const full1 = run(["--full"]);
    check(full1.status === 0 && full1.out !== null, "collect-incr: --full run succeeds with valid JSON", full1.err);
    check(/scope=tree/.test(full1.err) && full1.out?.meta?.scope === "tree", "collect-incr: --full reports scope=tree", full1.err);
    check(full1.out?.semgrep?.findings?.length === 2, "collect-incr: full semgrep finds both VULN files", JSON.stringify(full1.out?.semgrep));
    check(full1.out?.secrets?.findings?.length === 2, "collect-incr: full secrets battery finds both planted keys", JSON.stringify(full1.out?.secrets));
    const L1 = fs.existsSync(ledgerPath) ? readLedger() : {};
    check(
      !!L1.semgrep?.head_sha && !!L1.semgrep?.tool_version && !!L1.semgrep?.rules_hash && L1.semgrep?.increments === 0 && !!L1.secrets && !!L1.deps?.lockfile_hash,
      "collect-incr: ledger written with head_sha/tool_version/rules_hash/increments",
      JSON.stringify(L1),
    );
    check(
      spawnSync("git", ["check-ignore", "-q", "docs/work/scan/ledger.json"], { cwd: root }).status === 0,
      "collect-incr: docs/work/scan/ledger.json is git-ignored in the repo",
    );

    // ---- 2. touch one file + commit -> incremental ------------------------
    write("b.js", 'const k = "AKIAABCDEFGHIJKLMNOP";\n// padding\n// VULN b moved\n');
    commit("touch b");
    const inc1 = run([]);
    check(/scope=incremental base=[0-9a-f]{7} changed=1\b/.test(inc1.err), "collect-incr: auto run prints scope=incremental base=<sha7> changed=1", inc1.err);
    check(inc1.out?.meta?.scope === "incremental", "collect-incr: meta.scope == incremental", JSON.stringify(inc1.out?.meta));
    check(
      JSON.stringify(inc1.out?.meta?.changed_files) === '["b.js"]' && inc1.out?.meta?.base_full_sha === L1.semgrep.head_sha && inc1.out?.meta?.carried_forward >= 2,
      "collect-incr: meta.changed_files / base_full_sha / carried_forward set",
      JSON.stringify(inc1.out?.meta),
    );
    check(
      JSON.stringify(byPath(inc1.out?.semgrep?.findings, "a.js")) === JSON.stringify(byPath(full1.out?.semgrep?.findings, "a.js")) &&
        byPath(inc1.out?.semgrep?.findings, "a.js").length === 1,
      "collect-incr: semgrep findings for untouched a.js identical to the full run",
    );
    check(
      JSON.stringify(byPath(inc1.out?.secrets?.findings, "d.js")) === JSON.stringify(byPath(full1.out?.secrets?.findings, "d.js")) &&
        byPath(inc1.out?.secrets?.findings, "d.js").length === 1,
      "collect-incr: secrets findings for untouched d.js identical to the full run",
    );
    check(
      (inc1.out?.semgrep?.findings ?? []).some((f: any) => f.path === "b.js" && f.line === 3) &&
        !(inc1.out?.semgrep?.findings ?? []).some((f: any) => f.path === "b.js" && f.line === 2),
      "collect-incr: changed file's stale finding replaced by the new one",
    );
    // Oracle: a from-scratch full run (own ledger/out so the chain above is untouched) must equal the merged result.
    const oracle = run(["--full", "--ledger", path.join(tmp, "oracle-ledger.json"), "--out", path.join(tmp, "oracle.json")]);
    check(
      JSON.stringify(sorted(inc1.out?.semgrep?.findings ?? [])) === JSON.stringify(sorted(oracle.out?.semgrep?.findings ?? [])) &&
        JSON.stringify(sorted(inc1.out?.secrets?.findings ?? [])) === JSON.stringify(sorted(oracle.out?.secrets?.findings ?? [])),
      "collect-incr: incremental semgrep+secrets == fresh full run (whole-tree answer preserved)",
    );
    check(
      inc1.out?.deps?.status === "cached" && inc1.out?.deps?.cached_from && stubCalls("npm") === 2,
      "collect-incr: deps cached when lockfile unchanged (npm audit not re-run)",
      `deps=${inc1.out?.deps?.status} npm calls=${stubCalls("npm")}`,
    );

    // ---- 3. deletion -> prior findings closed -----------------------------
    fs.rmSync(path.join(fx, "d.js"));
    commit("delete d");
    const inc2 = run([]);
    check(
      inc2.out?.meta?.scope === "incremental" && !(inc2.out?.secrets?.findings ?? []).some((f: any) => f.path === "d.js") && inc2.out?.secrets?.findings?.length === 1,
      "collect-incr: deleted file's carried findings are dropped",
      JSON.stringify(inc2.out?.secrets),
    );

    // ---- 4. dirty file is scanned, and re-scanned after it is reverted ----
    write("a.js", "// VULN a\n// VULN a2\n");
    const inc3 = run([]);
    check(
      (inc3.out?.meta?.changed_files ?? []).includes("a.js") && byPath(inc3.out?.semgrep?.findings, "a.js").length === 2,
      "collect-incr: uncommitted edit is picked up (dirty files included)",
      JSON.stringify(inc3.out?.meta?.changed_files),
    );
    git("checkout", "--", "a.js");
    const inc4 = run([]);
    check(
      byPath(inc4.out?.semgrep?.findings, "a.js").length === 1,
      "collect-incr: reverted file is re-scanned (ledger remembers prior dirty files)",
      JSON.stringify(byPath(inc4.out?.semgrep?.findings, "a.js")),
    );

    // ---- 5. whole-tree scanners: cache on tree hash + clean tree ----------
    const kBefore = stubCalls("knip");
    const dc1 = run([]); // tree clean, HEAD unchanged since inc4 (which ran deadcode on a clean tree)
    check(
      dc1.out?.deadcode?.status === "cached" && stubCalls("knip") === kBefore,
      "collect-incr: deadcode cached when tree hash unchanged and tree clean",
      `deadcode=${dc1.out?.deadcode?.status}`,
    );
    write("c.js", "const c = 4;\n");
    const dc2 = run([]);
    check(dc2.out?.deadcode?.status === "ok" && stubCalls("knip") === kBefore + 1, "collect-incr: deadcode re-run on a dirty tree", `deadcode=${dc2.out?.deadcode?.status}`);
    git("checkout", "--", "c.js");
    check(dc2.out?.dup?.status === "skipped" || dc2.out?.dup?.status === "ok" || dc2.out?.dup?.status === "cached", "collect-incr: dup output well-formed");
    const nBefore = stubCalls("npm");
    write("package-lock.json", '{"name":"fx","lockfileVersion":3,"x":1}\n');
    commit("lock change");
    const dp = run([]);
    check(dp.out?.deps?.status === "ok" && stubCalls("npm") === nBefore + 1, "collect-incr: deps re-run when lockfile hash changes", `deps=${dp.out?.deps?.status}`);

    // Daily rule: unchanged lockfile but audited_on of yesterday -> deps re-audited.
    const hit = run([]);
    check(hit.out?.deps?.status === "cached" && stubCalls("npm") === nBefore + 1, "collect-incr: deps cached again on the same day (audited_on == today)", `deps=${hit.out?.deps?.status}`);
    const lg = readLedger();
    const today = lg.deps.audited_on;
    lg.deps.audited_on = new Date(Date.now() - 86_400_000).toISOString().slice(0, 10);
    fs.writeFileSync(ledgerPath, JSON.stringify(lg));
    const stale = run([]);
    check(
      stale.out?.deps?.status === "ok" && stubCalls("npm") === nBefore + 2 && readLedger().deps.audited_on === today,
      "collect-incr: deps re-audited when ledger audited_on is yesterday (unchanged lockfile)",
      `deps=${stale.out?.deps?.status} audited_on=${readLedger().deps.audited_on}`,
    );

    // ---- 6. .semgrep change forces a full semgrep run ----------------------
    write(".semgrep/r.yml", "rules: [] # changed\n");
    commit("rules");
    const sgBefore = stubCalls("semgrep");
    const rc = run([]);
    check(
      /scope=tree/.test(rc.err) && rc.out?.meta?.scope === "tree" && rc.out?.semgrep?.scope === "tree" && /rules-changed/.test(rc.out?.meta?.resolution?.semgrep ?? ""),
      "collect-incr: changing .semgrep/ forces a full run (scope=tree, rules-changed)",
      `${rc.err} ${JSON.stringify(rc.out?.meta?.resolution)}`,
    );
    check(stubCalls("semgrep") === sgBefore + 1, "collect-incr: forced-full semgrep actually ran once");

    // ---- 7. every Nth increment forces full --------------------------------
    run(["--full"]);
    write("c.js", "const c = 5;\n"); commit("c5");
    const n1 = run([], { SCAN_MAX_INCREMENTAL: "2" });
    write("c.js", "const c = 6;\n"); commit("c6");
    const n2 = run([], { SCAN_MAX_INCREMENTAL: "2" });
    check(n1.out?.meta?.scope === "incremental", "collect-incr: first chained increment stays incremental", n1.err);
    check(
      n2.out?.meta?.scope === "tree" && /max-increments/.test(n2.out?.meta?.resolution?.semgrep ?? "") && readLedger().semgrep.increments === 0,
      "collect-incr: SCAN_MAX_INCREMENTAL-th increment forces full and resets the counter",
      JSON.stringify(n2.out?.meta?.resolution),
    );

    // ---- 8. no ledger / non-ancestor / explicit full -----------------------
    const nl = run(["--ledger", path.join(tmp, "fresh-ledger.json")]);
    check(nl.out?.meta?.scope === "tree" && /no-ledger/.test(nl.out?.meta?.resolution?.semgrep ?? ""), "collect-incr: no ledger -> full");
    const firstSha = git("rev-list", "--max-parents=0", "HEAD");
    git("reset", "-q", "--hard", firstSha);
    const na = run([]);
    check(na.out?.meta?.scope === "tree" && /not-ancestor/.test(na.out?.meta?.resolution?.secrets ?? ""), "collect-incr: ledger sha not an ancestor of HEAD -> full", JSON.stringify(na.out?.meta?.resolution));
    const kb = stubCalls("knip"), nb = stubCalls("npm");
    const ff = run(["--mode", "full"]);
    check(stubCalls("knip") === kb + 1 && stubCalls("npm") === nb + 1 && ff.out?.deps?.status === "ok", "collect-incr: --mode full re-runs deps and deadcode");
    const bad = spawnSync("bash", [collect, "--root", fx, "--mode", "bogus"], { env: baseEnv, encoding: "utf8" });
    check(bad.status === 2, "collect-incr: invalid --mode exits 2");
    const ex = run(["--expand-importers", "off"]);
    check(ex.status === 0 && ex.out !== null, "collect-incr: --expand-importers accepted");

    // ---- 9. --base/--head range mode unchanged, ledger untouched -----------
    write("e.js", "// VULN e\n");
    commit("add e");
    const ledgerBefore = fs.readFileSync(ledgerPath, "utf8");
    const rg = run(["--base", firstSha, "--head", "HEAD", "--out", path.join(tmp, "range.json")]);
    check(
      rg.out?.meta?.scope === "range" && /scope=range/.test(rg.err) && rg.out?.semgrep?.scope === "range" &&
        JSON.stringify(rg.out?.meta?.changed_files) === '["e.js"]' && rg.out?.semgrep?.findings?.length === 1 && rg.out?.semgrep?.findings?.[0]?.path === "e.js",
      "collect-incr: --base/--head still scans only the range and reports scope=range",
      `${rg.err} ${JSON.stringify(rg.out?.meta)}`,
    );
    check(fs.readFileSync(ledgerPath, "utf8") === ledgerBefore, "collect-incr: range mode does not touch the ledger");
    check(rg.out?.deps?.status !== "cached" && rg.out?.semgrep?.at_sha === undefined, "collect-incr: range mode output shape has no ledger stamps / caching");

    // ---- 10. missing tools: skipped + valid JSON ---------------------------
    const farm = path.join(tmp, "farm");
    fs.mkdirSync(farm);
    for (const c of ["bash","jq","git","node","grep","sed","awk","cut","sort","tr","find","wc","date","mktemp","mkdir","cp","mv","cat","head","tail","timeout","sha256sum","shasum","dirname","rm","uniq","xargs","tee","env","ls"]) {
      const w = spawnSync("sh", ["-c", `command -v ${c}`], { encoding: "utf8" }).stdout.trim();
      if (w.startsWith("/")) { try { fs.symlinkSync(w, path.join(farm, c)); } catch { /* ignore */ } }
    }
    const bare = run(["--full", "--out", path.join(tmp, "bare.json"), "--ledger", path.join(tmp, "bare-ledger.json")], {}, farm);
    check(
      bare.status === 0 && bare.out?.semgrep?.status === "skipped" && bare.out?.complexity?.status === "skipped" && bare.out?.secrets?.status === "ok" && bare.out?.dup?.status === "skipped" && bare.out?.deadcode?.status === "skipped",
      "collect-incr: scanners that are not installed still emit status skipped",
      `${bare.err} ${bare.status} ${JSON.stringify(Object.entries(bare.out ?? {}).map(([k, v]: any) => [k, v?.status]))}`,
    );
    const jqv = spawnSync("jq", ["-e", "."], { input: fs.readFileSync(path.join(tmp, "bare.json")), encoding: "utf8" });
    check(jqv.status === 0, "collect-incr: output passes jq -e .");
    const bareInc = run(["--ledger", path.join(tmp, "bare-ledger.json"), "--out", path.join(tmp, "bare2.json")], {}, farm);
    check(bareInc.status === 0 && bareInc.out?.semgrep?.status === "skipped" && bareInc.out?.secrets?.status === "ok", "collect-incr: tool-less auto run still valid", bareInc.err);

    // ---- 11. Opengrep engine, rule sources, degraded coverage (#13, #14) ----
    const og = path.join(tmp, "og-stubs");
    fs.mkdirSync(og);
    const argLog = path.join(tmp, "og-args.log");
    // Opengrep rejects --metrics like the real 1.25 CLI; logs every --config it receives.
    fs.writeFileSync(path.join(og, "opengrep"), `#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "1.25.0-stub"; exit 0; fi
printf '%s\n' "$*" >> "${argLog}"
for a in "$@"; do [[ "$a" == --metrics* ]] && { echo "opengrep: unknown option $a" >&2; exit 2; }; done
echo '{"results":[],"errors":[]}'
`, { mode: 0o755 });
    const ogPath = `${og}${path.delimiter}${stubs}${path.delimiter}${process.env.PATH ?? ""}`;
    const packs = path.join(tmp, "packs");
    fs.mkdirSync(packs);
    fs.writeFileSync(path.join(packs, "p.yml"), "rules: []\n");
    fs.writeFileSync(argLog, "");
    const o1 = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "og1.json"), "--ledger", path.join(tmp, "og-ledger.json")], { RULEPACKS_DIR: packs, ATTEST_BUNDLED_RULES: "off" }, ogPath);
    const ogArgs = fs.readFileSync(argLog, "utf8");
    check(o1.out?.semgrep?.status === "ok" && o1.out?.semgrep?.tool === "opengrep", "collect-incr: opengrep engine scans with status ok (no --metrics)", `${o1.err} ${JSON.stringify(o1.out?.semgrep)}`);
    check(!/--metrics/.test(ogArgs), "collect-incr: --metrics=off is not passed to opengrep", ogArgs);
    check(ogArgs.includes(`--config ${packs}`) && ogArgs.includes("--config .semgrep"), "collect-incr: RULEPACKS_DIR and .semgrep are both passed as rule sources", ogArgs);
    check(JSON.stringify(o1.out?.semgrep?.rule_sources) === JSON.stringify(["auto", ".semgrep", packs]) && !o1.out?.semgrep?.coverage_warning && !/DEGRADED/.test(o1.err),
      "collect-incr: rule_sources recorded, no degraded warning with packs present", `${o1.err} ${JSON.stringify(o1.out?.semgrep)}`);
    const relRun = spawnSync("bash", [collect, "--root", fx, "--full", "--only", "semgrep", "--out", path.join(tmp, "og-rel.json"), "--ledger", path.join(tmp, "og-rel-ledger.json")],
      { cwd: tmp, env: { ...baseEnv, PATH: ogPath, RULEPACKS_DIR: "packs", ATTEST_BUNDLED_RULES: "off" }, encoding: "utf8" });
    const rel = JSON.parse(fs.readFileSync(path.join(tmp, "og-rel.json"), "utf8"));
    check(rel.semgrep?.rule_sources?.includes(packs), "collect-incr: a relative RULEPACKS_DIR is resolved against the caller's cwd", `${relRun.stderr} ${JSON.stringify(rel.semgrep)}`);
    // Semgrep still gets --metrics=off; with no .semgrep and no packs the run is flagged registry-only.
    fs.rmSync(path.join(fx, ".semgrep"), { recursive: true, force: true });
    const sgArgs = path.join(tmp, "sg-args.log");
    const sg = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "sg.json"), "--ledger", path.join(tmp, "sg-ledger.json")], { RULEPACKS_DIR: "", SG_ARGS: sgArgs, ATTEST_BUNDLED_RULES: "off" });
    check(/--metrics=off/.test(fs.existsSync(sgArgs) ? fs.readFileSync(sgArgs, "utf8") : "") && sg.out?.semgrep?.status === "ok" && sg.out?.semgrep?.tool === "semgrep",
      "collect-incr: semgrep engine still gets --metrics=off", sg.err);
    check(/registry-only/.test(sg.out?.semgrep?.coverage_warning ?? "") && /semgrep=\d+\(registry-only\)/.test(sg.err) && /DEGRADED:semgrep-registry-only/.test(sg.err) && /WARNING semgrep coverage degraded/.test(sg.err),
      "collect-incr: no RULEPACKS_DIR and no .semgrep -> registry-only coverage warning", sg.err);
    // attest's bundled custom rules are a rule source by default (the tester's #13 follow-up: with
    // RULEPACKS_DIR at bpm-rulepacks the attest-only rules never ran).
    const bundled = path.join(root, ".semgrep/custom-rules");
    fs.writeFileSync(argLog, "");
    const bd = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "bd.json"), "--ledger", path.join(tmp, "bd-l.json")], { RULEPACKS_DIR: packs }, ogPath);
    check(fs.readFileSync(argLog, "utf8").includes(`--config ${bundled}`) && (bd.out?.semgrep?.rule_sources ?? []).includes(bundled) && !bd.out?.semgrep?.coverage_warning,
      "collect-incr: attest's bundled .semgrep/custom-rules are loaded by default", `${bd.err} ${JSON.stringify(bd.out?.semgrep?.rule_sources)}`);
    const bo = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "bo.json"), "--ledger", path.join(tmp, "bo-l.json")], { RULEPACKS_DIR: "", ATTEST_BUNDLED_RULES: "off" }, ogPath);
    check(!(bo.out?.semgrep?.rule_sources ?? []).includes(bundled) && /registry-only/.test(bo.out?.semgrep?.coverage_warning ?? ""),
      "collect-incr: ATTEST_BUNDLED_RULES=off drops them (and with nothing else, the run is registry-only)", `${bo.err} ${JSON.stringify(bo.out?.semgrep)}`);
    // An engine error reads as ERROR, never as 0 findings.
    fs.writeFileSync(path.join(og, "opengrep"), `#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "1.25.0-stub"; exit 0; fi
echo "boom" >&2; exit 2
`, { mode: 0o755 });
    const oe = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "og-err.json"), "--ledger", path.join(tmp, "og-err-ledger.json")], { RULEPACKS_DIR: packs }, ogPath);
    check(oe.out?.semgrep?.status === "error" && /semgrep=ERROR/.test(oe.err) && !/semgrep=0/.test(oe.err) && /DEGRADED:semgrep-error/.test(oe.err),
      "collect-incr: a scanner error prints semgrep=ERROR and DEGRADED, not 0", oe.err);

    // ---- 12. scanner exit codes: findings are not errors, tool errors are not clean ----
    const ex2 = path.join(tmp, "exit-stubs");
    fs.mkdirSync(ex2);
    const mk = (n: string, body: string) => fs.writeFileSync(path.join(ex2, n), `#!/usr/bin/env bash\n${body}\n`, { mode: 0o755 });
    // lizard -w: exit 1 when it prints warnings, 0 (and no output) when none.
    mk("lizard", `if [[ "$1" == "--version" ]]; then echo "1.17.0-stub"; exit 0; fi
if [[ "\${LIZ_MODE:-warn}" == warn ]]; then echo "./a.js:1: warning: big has 90 NLOC, 21 CCN, 300 token, 2 PARAM, 95 length, 0 ND"; exit 1; fi
exit 0`);
    // vulture: exit 3 when it finds dead code.
    mk("vulture", `if [[ "$1" == "--version" ]]; then echo "2.14-stub"; exit 0; fi
echo "./c.py:1: unused import 'os' (90% confidence)"; exit 3`);
    // npm audit without a lockfile prints an error object and exits 0/1.
    mk("npm", `echo '{"error":{"code":"ENOLOCK","summary":"This command requires an existing lockfile."}}'; exit 1`);
    const exPath = `${ex2}${path.delimiter}${process.env.PATH ?? ""}`;
    write("c.py", "import os\n");
    write("requirements.txt", "");
    commit("py files");
    const cw = run(["--full", "--only", "complexity", "--out", path.join(tmp, "cw.json"), "--ledger", path.join(tmp, "cw-l.json")], {}, exPath);
    check(cw.out?.complexity?.status === "ok" && cw.out?.complexity?.findings?.length === 1 && cw.out?.complexity?.findings?.[0]?.ccn === 21,
      "collect-incr: lizard warnings (exit 1) are findings, not an error", `${cw.err} ${JSON.stringify(cw.out?.complexity)}`);
    const cn = run(["--full", "--only", "complexity", "--out", path.join(tmp, "cn.json"), "--ledger", path.join(tmp, "cn-l.json")], { LIZ_MODE: "none" }, exPath);
    check(cn.out?.complexity?.status === "ok" && cn.out?.complexity?.findings?.length === 0, "collect-incr: lizard with no warnings is ok with 0 findings", `${cn.err} ${JSON.stringify(cn.out?.complexity)}`);
    const dpath = `${ex2}${path.delimiter}${farm}`; // no knip on this PATH, so the python branch runs
    const vd = run(["--full", "--only", "deadcode", "--out", path.join(tmp, "vd.json"), "--ledger", path.join(tmp, "vd-l.json")], {}, dpath);
    check(vd.out?.deadcode?.status === "ok" && vd.out?.deadcode?.findings?.[0]?.path === "c.py" && vd.out?.deadcode?.findings?.[0]?.line === 1,
      "collect-incr: vulture dead code (exit 3) is a finding, not an error", `${vd.err} ${JSON.stringify(vd.out?.deadcode)}`);
    const na2 = run(["--full", "--only", "deps", "--out", path.join(tmp, "na2.json"), "--ledger", path.join(tmp, "na2-l.json")], {}, exPath);
    check(na2.out?.deps?.status === "error" && /ENOLOCK/.test(na2.out?.deps?.error ?? "") && /deps=ERROR/.test(na2.err),
      "collect-incr: npm audit ENOLOCK is an error, never 0 vulnerabilities", `${na2.err} ${JSON.stringify(na2.out?.deps)}`);
    const se = run(["--full", "--only", "semgrep", "--out", path.join(tmp, "se.json"), "--ledger", path.join(tmp, "se-l.json")], { SAST_ENGINE: "opengrep" }, `${stubs}${path.delimiter}${farm}`);
    check(se.out?.semgrep?.status === "skipped" && /SAST_ENGINE=opengrep/.test(se.out?.semgrep?.install ?? ""),
      "collect-incr: SAST_ENGINE=opengrep is honoured (not silently swapped for semgrep)", `${se.err} ${JSON.stringify(se.out?.semgrep)}`);

    // ---- 13. dependency audit follows the lockfile (#21): pnpm / yarn classic / yarn berry / osv ----
    const dx = path.join(tmp, "deps-stubs");
    fs.mkdirSync(dx);
    const ds = (n: string, body: string) => fs.writeFileSync(path.join(dx, n), `#!/usr/bin/env bash\n${body}\n`, { mode: 0o755 });
    const adv = (id: number, sev: string, title: string) => ({ id, module_name: "lodash", severity: sev, title, vulnerable_versions: "<4.17.21", patched_versions: ">=4.17.21" });
    // Shapes captured from real pnpm 10.28 / yarn 1.22 / yarn 4.5 audits of lodash@4.17.15.
    ds("pnpm", `echo '${JSON.stringify({ actions: [], advisories: { 1: adv(1, "high", "Command Injection in lodash"), 2: adv(2, "moderate", "ReDoS in lodash") }, muted: [], metadata: { vulnerabilities: { info: 0, low: 0, moderate: 1, high: 1, critical: 0 } } })}'; exit 1`);
    ds("yarn", `if [[ "$1" == npm ]]; then
  printf '%s\n' '${JSON.stringify({ value: "lodash", children: { ID: 1, Issue: "Command Injection in lodash", Severity: "high", "Vulnerable Versions": "<4.17.21" } })}' '${JSON.stringify({ value: "lodash", children: { ID: 2, Issue: "ReDoS in lodash", Severity: "moderate", "Vulnerable Versions": "<4.17.21" } })}'; exit 1
fi
printf '%s\n' '${JSON.stringify({ type: "auditAdvisory", data: { advisory: adv(1, "high", "Command Injection in lodash") } })}' '${JSON.stringify({ type: "auditSummary", data: { vulnerabilities: { info: 0, low: 0, moderate: 0, high: 1, critical: 0 } } })}'; exit 8`);
    ds("osv-scanner", `if [[ "$1" == --version ]]; then echo "osv-scanner version: 2.2.4"; exit 0; fi
echo "$*" > "${path.join(tmp, "osv-args")}"
echo '${JSON.stringify({ results: [{ packages: [{ package: { name: "lodash", version: "4.17.15", ecosystem: "npm" }, vulnerabilities: [{ id: "GHSA-35jh-r3h4-6jhm", summary: "Command Injection in lodash" }], groups: [{ ids: ["GHSA-35jh-r3h4-6jhm"], max_severity: "7.2" }] }] }] })}'; exit 1`);
    const dfx = path.join(tmp, "deps-fx");
    const depsRun = (files: Record<string, string>, pth: string) => {
      fs.rmSync(dfx, { recursive: true, force: true });
      fs.mkdirSync(dfx, { recursive: true });
      fs.writeFileSync(path.join(dfx, "package.json"), '{"name":"d","version":"1.0.0"}\n');
      for (const [f, c] of Object.entries(files)) fs.writeFileSync(path.join(dfx, f), c);
      const r = spawnSync("bash", [collect, "--root", dfx, "--only", "deps", "--full", "--out", path.join(dfx, "o.json"), "--ledger", path.join(dfx, "l.json")],
        { env: { ...baseEnv, PATH: pth }, encoding: "utf8", timeout: 60_000 });
      let out: any = null; try { out = JSON.parse(fs.readFileSync(path.join(dfx, "o.json"), "utf8")); } catch { /* reported */ }
      return { deps: out?.deps, err: r.stderr || "" };
    };
    const withStubs = `${dx}${path.delimiter}${farm}`;
    const pn = depsRun({ "pnpm-lock.yaml": "lockfileVersion: '9.0'\n" }, withStubs);
    check(pn.deps?.status === "ok" && pn.deps?.tool === "pnpm-audit" && pn.deps?.findings?.length === 1 && pn.deps?.findings?.[0]?.severity === "high" && pn.deps?.findings?.[0]?.via?.length === 2 && pn.deps?.summary?.high === 1,
      "collect-incr: pnpm-lock.yaml -> pnpm audit (exit 1 = findings), grouped per package", `${pn.err} ${JSON.stringify(pn.deps)}`);
    const y1 = depsRun({ "yarn.lock": "# yarn lockfile v1\n" }, withStubs);
    check(y1.deps?.status === "ok" && y1.deps?.tool === "yarn-audit" && y1.deps?.findings?.[0]?.name === "lodash" && y1.deps?.summary?.high === 1,
      "collect-incr: yarn.lock (classic) -> yarn audit (severity-bitmask exit) is ok", `${y1.err} ${JSON.stringify(y1.deps)}`);
    const yb = depsRun({ "yarn.lock": "# generated\n\n__metadata:\n  version: 8\n" }, withStubs);
    check(yb.deps?.status === "ok" && yb.deps?.tool === "yarn-npm-audit" && yb.deps?.findings?.length === 1 && yb.deps?.findings?.[0]?.severity === "high",
      "collect-incr: yarn.lock (berry, __metadata) -> yarn npm audit NDJSON", `${yb.err} ${JSON.stringify(yb.deps)}`);
    const osvOnly = path.join(tmp, "osv-only");
    fs.mkdirSync(osvOnly);
    fs.copyFileSync(path.join(dx, "osv-scanner"), path.join(osvOnly, "osv-scanner"));
    const ov = depsRun({ "pnpm-lock.yaml": "lockfileVersion: '9.0'\n" }, `${osvOnly}${path.delimiter}${farm}`);
    check(ov.deps?.status === "ok" && ov.deps?.tool === "osv-scanner" && ov.deps?.findings?.[0]?.ids?.[0] === "GHSA-35jh-r3h4-6jhm" && ov.deps?.findings?.[0]?.severity === 7.2
      && /scan source --lockfile=pnpm-lock.yaml --format json/.test(fs.readFileSync(path.join(tmp, "osv-args"), "utf8")),
      "collect-incr: no pnpm on PATH -> osv-scanner reads the lockfile", `${ov.err} ${JSON.stringify(ov.deps)}`);
    const none = depsRun({ "pnpm-lock.yaml": "lockfileVersion: '9.0'\n" }, farm);
    check(none.deps?.status === "error" && /neither pnpm nor osv-scanner/.test(none.deps?.error ?? "") && /deps=ERROR/.test(none.err),
      "collect-incr: pnpm lockfile with no pnpm and no osv-scanner is an error, not clean", `${none.err} ${JSON.stringify(none.deps)}`);
  } catch (e) {
    fail("collect-incr: test crashed", String((e as Error).message ?? e));
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}
