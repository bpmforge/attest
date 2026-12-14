#!/usr/bin/env bash
#
# collect.sh — run every DETERMINISTIC scanner once and emit one JSON file.
#
# TOKEN_OPTIMIZATION_PLAN item B3. The security and code-health coordinators
# used to dispatch one LLM micro-agent per CLI tool — semgrep-runner,
# secrets-scanner, dependency-auditor, dead-code-detector, duplication-detector,
# complexity-analyzer — each a session with a ~35k-token baseline whose actual
# work was "invoke the tool, reformat its output". Six sessions, every audit.
#
# This script does that part with no model at all. The judgement work (OWASP
# web/LLM checks, threat/attack chaining, error-handling and type-safety
# review, synthesis) stays with the model specialists, which now READ this
# file instead of re-running the tools (see security-auditor.md and
# code-reviewer.md dispatch tables, and integration-review.mjs).
#
# SAST rule sources: `--config auto` + project `.semgrep/` + `$RULEPACKS_DIR` (in-house packs)
# + attest's bundled `.semgrep/custom-rules` (ATTEST_BUNDLED_RULES=off|<dir>),
# listed in semgrep.rule_sources. With none of the last three the run is
# registry-only and semgrep.coverage_warning is set. `--metrics=off` goes to Semgrep only
# (Opengrep rejects it). A scanner that errored prints ERROR in the totals line, never 0.
#
# Every tool is optional: a missing one is recorded as {"status":"skipped"}
# with the install hint, never a failure. `--base`/`--head` restrict semgrep,
# secrets and complexity to the files changed in that range (the
# per-ticket / per-branch use); without them the whole tree is scanned.
#
# INCREMENTAL MODE (INCREMENTAL_SCAN_PLAN.md WP-A1). Without --base/--head the
# script keeps a ledger (default docs/work/scan/ledger.json, git-ignored) with
# one entry per scanner: {head_sha, tree_hash, tool_version, rules_hash, json,
# scope, date, increments, base_full_sha}. On the next run, per scanner:
#   semgrep / secrets / complexity  (file-level)
#     diff  = files from `git diff --name-only --diff-filter=ACMRD <ledger_sha> HEAD`
#             plus dirty/untracked files (now and at the last run). Only those files
#             are scanned; prior findings for changed-or-deleted paths are dropped,
#             prior findings for every other path are carried forward, new findings
#             are appended. meta.scope="incremental".
#     full  = whole tree, when any of: no ledger entry, tool_version or rules_hash
#             changed (rules_hash = .semgrep/** + $RULEPACKS_DIR content), ledger sha
#             is not an ancestor of HEAD, prior JSON missing, diff > SCAN_DIFF_CAP
#             (default 400), this would be the SCAN_MAX_INCREMENTAL-th (default 20)
#             chained increment (drift guard), trufflehog/radon installed (those
#             always scan the whole tree), or --full / --mode full.
#   deps      skipped as status "cached" (prior findings copied) when the lockfile
#             hash (package-lock.json, pnpm-lock.yaml, yarn.lock, poetry.lock,
#             Cargo.lock, go.sum, requirements*.txt; manifests if no lockfile) is
#             unchanged AND the ledger's deps.audited_on equals today's UTC date, so
#             an unchanged lockfile is re-audited at most once per day (new advisories).
#             JS audit tool follows the lockfile: package-lock -> npm audit, pnpm-lock ->
#             pnpm audit, yarn.lock -> yarn audit (classic) / yarn npm audit (berry);
#             osv-scanner when that manager is missing, else deps=ERROR.
#   deadcode / dup  whole-tree properties: skipped as "cached" only when
#             `git rev-parse HEAD^{tree}` equals the ledger AND the working tree is
#             clean; otherwise run in full.
# Range mode (--base/--head) is unchanged and never reads or writes the ledger.
# The ledger is updated after every successful non-range run.
#
# Usage:
#   scripts/scan/collect.sh --root <project> [--base <ref> --head <ref>] [--out <file.json>]
#                           [--only semgrep,secrets,deps,deadcode,dup,complexity]
#                           [--mode auto|full|diff] [--full] [--ledger <file.json>]
#                           [--expand-importers on|off]
#   --mode auto   (default) diff when safe, else full, per scanner (see above)
#   --mode full   run everything over the whole tree, no caching
#   --mode diff   like auto but ignores the cap and the increment counter; still
#                 falls back to full when no valid ledger entry exists
#   --full        alias for --mode full
#   --ledger F    ledger path (default docs/work/scan/ledger.json, relative to --root)
#   --expand-importers on|off   scan changed files' importers too (INCREMENTAL_SCAN_PLAN
#                 D2). Accepted, default off; "on" is currently a documented NO-OP
#                 (recorded as meta.expand_importers="requested-noop").
# Env: SCAN_DIFF_CAP (400), SCAN_MAX_INCREMENTAL (20).
# Output: the JSON path on stdout (default docs/work/scan/scan_<date>.json), exit 0
#         unless the script itself cannot run (exit 2). Findings never change the exit code —
#         the caller decides what blocks. stderr gets one totals line:
#         `scope=incremental base=<sha7> changed=<n> semgrep=.. secrets=..` (scope=tree / scope=range otherwise).

set -uo pipefail

ROOT="."; BASE=""; HEAD=""; OUT=""; ONLY=""; MODE="auto"; FULL_FLAG=0; LEDGER=""; EXPAND="off"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="$2"; shift 2 ;;
    --base) BASE="$2"; shift 2 ;;
    --head) HEAD="$2"; shift 2 ;;
    --out)  OUT="$2"; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    --mode) MODE="${2:-}"; shift 2 ;;
    --full) FULL_FLAG=1; shift ;;
    --ledger) LEDGER="$2"; shift 2 ;;
    --expand-importers)
      if [[ "${2:-}" == "on" || "${2:-}" == "off" ]]; then EXPAND="$2"; shift 2; else EXPAND="on"; shift; fi ;;
    -h|--help) sed -n '2,/^set -uo pipefail/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "collect.sh: unknown arg $1" >&2; exit 2 ;;
  esac
done
case "$MODE" in auto|full|diff) ;; *) echo "collect.sh: --mode must be auto|full|diff" >&2; exit 2 ;; esac
[[ "$FULL_FLAG" -eq 1 ]] && MODE="full"
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" || { echo "collect.sh: bad --root" >&2; exit 2; }
# attest's bundled gap-filler rules (.semgrep/custom-rules, installed next to scripts/), resolved from
# this script's own location before the cd. ATTEST_BUNDLED_RULES=off disables them; a path overrides.
BUNDLED_RULES=""
case "${ATTEST_BUNDLED_RULES:-}" in
  off|0|false) ;;
  "") _sd="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
      [[ -n "$_sd" && -d "$_sd/../../.semgrep/custom-rules" ]] && BUNDLED_RULES="$(cd "$_sd/../../.semgrep/custom-rules" && pwd)" ;;
  *)  [[ -d "$ATTEST_BUNDLED_RULES" ]] && BUNDLED_RULES="$(cd "$ATTEST_BUNDLED_RULES" && pwd)" ;;
esac
# RULEPACKS_DIR may be relative to the caller's cwd; resolve it before we cd into --root.
if [[ -n "${RULEPACKS_DIR:-}" ]]; then
  if [[ -d "$RULEPACKS_DIR" ]]; then RULEPACKS_DIR="$(cd "$RULEPACKS_DIR" && pwd)"
  else echo "collect.sh: WARNING RULEPACKS_DIR=$RULEPACKS_DIR is not a directory; rule packs will not run" >&2; RULEPACKS_DIR=""; fi
fi
command -v jq >/dev/null 2>&1 || { echo "collect.sh: jq is required" >&2; exit 2; }
command -v node >/dev/null 2>&1 || { echo "collect.sh: node is required" >&2; exit 2; }
cd "$ROOT" || exit 2

DATE="$(date -u +%Y-%m-%d)"
[[ -n "$OUT" ]] || OUT="docs/work/scan/scan_${DATE}.json"
mkdir -p "$(dirname "$OUT")"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

want() { [[ -z "$ONLY" ]] || [[ ",$ONLY," == *",$1,"* ]]; }

# Changed-file list (range mode) or empty (whole tree / ledger-driven, resolved per scanner below).
FILES_LIST="$TMP/files.txt"
if [[ -n "$BASE" && -n "$HEAD" ]]; then
  git diff --name-only --diff-filter=ACMR "$BASE...$HEAD" 2>/dev/null > "$FILES_LIST" || : > "$FILES_LIST"
  SCOPE="range"
else
  : > "$FILES_LIST"; SCOPE="tree"
fi

# ---- incremental plumbing (ledger, hashes, per-scanner resolution) ----------
DIFF_CAP="${SCAN_DIFF_CAP:-400}"; MAX_INC="${SCAN_MAX_INCREMENTAL:-20}"
relpath() { case "$1" in "$ROOT"/*) printf '%s' "${1#"$ROOT"/}" ;; *) printf '%s' "$1" ;; esac; }
[[ -n "$LEDGER" ]] || LEDGER="docs/work/scan/ledger.json"
OUT_REL="$(relpath "$OUT")"; LEDGER_REL="$(relpath "$LEDGER")"
HEAD_FULL="$(git rev-parse HEAD 2>/dev/null || true)"
# Paths from git are repo-root relative: only trust the ledger when --root IS the repo root.
[[ -z "$(git rev-parse --show-prefix 2>/dev/null)" ]] || HEAD_FULL=""
TREE_HASH=""; [[ -n "$HEAD_FULL" ]] && TREE_HASH="$(git rev-parse 'HEAD^{tree}' 2>/dev/null || true)"

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
ver() { timeout 20 "$@" --version 2>&1 | head -n1 | tr -d '\r'; }

# Dirty + untracked paths (scan output and the ledger itself excluded).
DIRTY="$TMP/dirty.txt"; : > "$DIRTY"
if [[ -n "$HEAD_FULL" ]]; then
  {
    skip=0
    git status --porcelain -z -uall 2>/dev/null | while IFS= read -r -d '' rec; do
      if [[ $skip -eq 1 ]]; then printf '%s\n' "$rec"; skip=0; continue; fi
      st="${rec:0:2}"; printf '%s\n' "${rec:3}"
      [[ "$st" == *R* || "$st" == *C* ]] && skip=1
    done
  } | grep -v '^docs/work/scan/' | grep -vxF -e "$OUT_REL" -e "$LEDGER_REL" | LC_ALL=C sort -u > "$DIRTY" || true
fi

rules_hash_semgrep() {
  { for d in .semgrep "${RULEPACKS_DIR:-}" "${BUNDLED_RULES:-}"; do
      [[ -n "$d" && -d "$d" ]] || continue
      find "$d" -type f -not -path '*/.git/*' | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(sha < "$f")"; done
    done; printf 'cfg:auto\n'; } | sha
}
lock_hash() {
  local f any=0; local list=()
  for f in package-lock.json pnpm-lock.yaml yarn.lock poetry.lock Cargo.lock go.sum requirements*.txt; do [[ -f "$f" ]] && list+=("$f"); done
  if [[ ${#list[@]} -eq 0 ]]; then
    for f in package.json pyproject.toml Cargo.toml go.mod; do [[ -f "$f" ]] && list+=("$f"); done
  fi
  [[ ${#list[@]} -gt 0 ]] || { printf ''; return; }
  for f in "${list[@]}"; do printf '%s %s\n' "$f" "$(sha < "$f")"; done | sha
}

# Secrets grep battery (values are never copied into the JSON, only path:line and the pattern name).
PATTERNS=(
  'aws-access-key|AKIA[0-9A-Z]{16}'
  'private-key|BEGIN (RSA |EC |DSA |OPENSSH )?PRIVATE KEY'
  'db-url-with-creds|(mongodb(\+srv)?|postgres(ql)?|mysql|redis|amqp)://[^:/ ]+:[^@/ ]+@'
  'github-token|ghp_[A-Za-z0-9]{36}'
  'openai-key|sk-[A-Za-z0-9]{48}'
  'slack-token|xox[bap]-[0-9]{10,}'
  'hardcoded-api-key|(api[_-]?key|apikey|api[_-]?secret)[[:space:]]*[:=][[:space:]]*["'"'"'][A-Za-z0-9_-]{16,}["'"'"']'
  'hardcoded-password|(password|passwd|pwd)[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"']{4,}["'"'"']'
)

# Tool identity (tool_version) and rule identity (rules_hash) per scanner, only for wanted scanners.
ENGINE=""; TRUFFLE=""
TV_semgrep=""; RH_semgrep=""; TV_secrets=""; RH_secrets=""; TV_complexity=""; RH_complexity=""
TV_deps="-"; RH_deps=""; TV_deadcode="none"; RH_deadcode=""; TV_dup="none"; RH_dup=""
if want semgrep; then
  # SAST_ENGINE=opengrep|semgrep forces the engine (same contract as semgrep-full-audit.sh and the SAST tools);
  # a forced engine that is not installed is reported as skipped, never silently swapped.
  case "${SAST_ENGINE:-}" in
    opengrep|semgrep) command -v "$SAST_ENGINE" >/dev/null 2>&1 && ENGINE="$SAST_ENGINE" ;;
    *) command -v opengrep >/dev/null 2>&1 && ENGINE=opengrep; [[ -n "$ENGINE" ]] || { command -v semgrep >/dev/null 2>&1 && ENGINE=semgrep; } ;;
  esac
  if [[ -n "$ENGINE" ]]; then TV_semgrep="$ENGINE $(ver "$ENGINE")"; RH_semgrep="$(rules_hash_semgrep)"; fi
fi
if want secrets; then
  command -v trufflehog >/dev/null 2>&1 && TRUFFLE=1
  if [[ -n "$TRUFFLE" ]]; then TV_secrets="trufflehog $(ver trufflehog)"; else TV_secrets="grep-battery"; fi
  RH_secrets="$(printf '%s\n' "${PATTERNS[@]}" | sha)"
fi
if want complexity; then
  if command -v lizard >/dev/null 2>&1; then TV_complexity="lizard $(ver lizard)"; RH_complexity="ccn15-nloc80"
  elif command -v radon >/dev/null 2>&1 && [[ -f pyproject.toml || -f requirements.txt ]]; then TV_complexity="radon $(ver radon)"; fi
fi
DEPS_KEY=""; want deps && DEPS_KEY="$(lock_hash)"
if want deadcode; then
  if [[ -f package.json ]] && (command -v knip >/dev/null 2>&1 || [[ -x node_modules/.bin/knip ]]); then
    K=knip; [[ -x node_modules/.bin/knip ]] && K=node_modules/.bin/knip; TV_deadcode="knip $(ver "$K")"
  elif { [[ -f pyproject.toml || -f requirements.txt ]]; } && command -v vulture >/dev/null 2>&1; then TV_deadcode="vulture $(ver vulture)"; fi
fi
if want dup; then
  if command -v jscpd >/dev/null 2>&1 || [[ -x node_modules/.bin/jscpd ]]; then
    J=jscpd; [[ -x node_modules/.bin/jscpd ]] && J=node_modules/.bin/jscpd; TV_dup="jscpd $(ver "$J")"
  fi
fi

LEDGER_OK=0
[[ -f "$LEDGER" ]] && jq -e 'type=="object"' "$LEDGER" >/dev/null 2>&1 && LEDGER_OK=1
led() { jq -r --arg s "$1" --arg k "$2" '.[$s][$k] // empty' "$LEDGER" 2>/dev/null; }
led_has() { [[ $LEDGER_OK -eq 1 ]] && [[ "$(jq -r --arg s "$1" '.[$s]|type' "$LEDGER" 2>/dev/null)" == "object" ]]; }
prior_ok() { # json-path scanner head_sha  -> 0 when that JSON still holds this scanner's result for that sha
  [[ -n "$1" && -f "$1" ]] && [[ "$(jq -r --arg s "$2" --arg a "$3" 'if ((.[$s].status=="ok" or .[$s].status=="cached") and .[$s].at_sha==$a) then "y" else "n" end' "$1" 2>/dev/null)" == "y" ]]
}

# Resolve one FILE-LEVEL scanner: sets R_MODE (tree|range|diff), R_REASON, R_BASE, R_INC and
# writes $TMP/changed_<s>.txt (+ $TMP/prior_<s>.json when diff).
resolve_fl() { # name tool_version rules_hash [force-tree-reason]
  local s="$1" tv="$2" rh="$3" force="${4:-}" lsha pj inc n
  R_MODE=tree; R_REASON=""; R_BASE="$HEAD_FULL"; R_INC=0
  : > "$TMP/changed_$s.txt"
  if [[ "$SCOPE" == "range" ]]; then R_MODE=range; R_REASON=range; cp "$FILES_LIST" "$TMP/changed_$s.txt"
  elif [[ "$MODE" == "full" ]]; then R_REASON=forced-full
  elif [[ -z "$HEAD_FULL" ]]; then R_REASON=no-git
  elif [[ -n "$force" ]]; then R_REASON="$force"
  elif ! led_has "$s"; then R_REASON=no-ledger
  else
    lsha="$(led "$s" head_sha)"; pj="$(led "$s" json)"
    if   [[ "$(led "$s" tool_version)" != "$tv" ]]; then R_REASON=tool-changed
    elif [[ "$(led "$s" rules_hash)" != "$rh" ]]; then R_REASON=rules-changed
    elif [[ -z "$lsha" ]] || ! git merge-base --is-ancestor "$lsha" HEAD 2>/dev/null; then R_REASON=not-ancestor
    elif ! prior_ok "$pj" "$s" "$lsha"; then R_REASON=prior-missing
    else
      inc="$(led "$s" increments)"; inc="${inc:-0}"
      if [[ "$MODE" == "auto" && $((inc+1)) -ge $MAX_INC ]]; then R_REASON=max-increments
      else
        { git -c core.quotepath=off diff -z --no-renames --name-only --diff-filter=ACMRD "$lsha" HEAD 2>/dev/null | tr '\0' '\n'
          cat "$DIRTY"
          jq -r --arg s "$s" '.[$s].dirty_files[]?' "$LEDGER" 2>/dev/null; } \
          | grep -v '^$' | grep -v '^docs/work/scan/' | LC_ALL=C sort -u > "$TMP/changed_$s.txt" || true
        n="$(wc -l < "$TMP/changed_$s.txt" | tr -d ' ')"
        if [[ "$MODE" == "auto" && "$n" -gt "$DIFF_CAP" ]]; then R_REASON=cap-exceeded; : > "$TMP/changed_$s.txt"
        else
          R_MODE=diff; R_REASON=diff; R_BASE="$(led "$s" base_full_sha)"; R_BASE="${R_BASE:-$lsha}"; R_INC=$((inc+1))
          cp "$pj" "$TMP/prior_$s.json"
        fi
      fi
    fi
  fi
  printf -v "RES_$s" '%s' "$R_MODE|$R_REASON"; printf -v "BASE_$s" '%s' "$R_BASE"; printf -v "INC_$s" '%s' "$R_INC"
}
load_existing() { # name -> EXISTING[] (changed paths that still exist)
  EXISTING=(); local f
  while IFS= read -r f; do [[ -n "$f" && -f "$f" ]] && EXISTING+=("$f"); done < "$TMP/changed_$1.txt"
  return 0
}
# Diff mode: fold the prior result into the new (changed-files-only) result.
merge_fl() { # name
  local s="$1" f="$TMP/$1.json"
  [[ "$R_MODE" == "diff" ]] || return 0
  [[ "$(jq -r .status "$f" 2>/dev/null)" == "ok" ]] || return 0
  jq --arg s "$s" --arg base "$R_BASE" --slurpfile p "$TMP/prior_$s.json" --rawfile ch "$TMP/changed_$s.txt" '
    ($ch | split("\n") | map(select(length>0)) | map({key:., value:true}) | from_entries) as $set
    | [($p[0][$s].findings // [])[] | select(($set[(.path // "") | ltrimstr("./")]) | not)] as $keep
    | .findings = ($keep + (.findings // []))
    | .scope = "incremental" | .carried_forward = ($keep | length)
    | .base_full_sha = $base | .changed = ($set | length)' "$f" > "$f.m" && mv "$f.m" "$f"
}
# Whole-tree scanner: reuse the prior result when its input hash is unchanged.
cache_hit() { # name input-key tool_version   (returns 0 and writes $TMP/<name>.json on a hit)
  local s="$1" key="$2" tv="$3" field=tree_hash lsha pj
  [[ "$s" == "deps" ]] && field=lockfile_hash
  printf -v "RES_$s" '%s' "tree|run"
  if [[ "$SCOPE" == "range" ]]; then printf -v "RES_$s" '%s' "range|range"; return 1; fi
  if [[ "$MODE" == "full" ]]; then printf -v "RES_$s" '%s' "tree|forced-full"; return 1; fi
  if [[ -z "$HEAD_FULL" || -z "$key" ]]; then printf -v "RES_$s" '%s' "tree|no-git"; return 1; fi
  if ! led_has "$s"; then printf -v "RES_$s" '%s' "tree|no-ledger"; return 1; fi
  [[ "$(led "$s" "$field")" == "$key" ]] || { printf -v "RES_$s" '%s' "tree|inputs-changed"; return 1; }
  [[ "$(led "$s" tool_version)" == "$tv" ]] || { printf -v "RES_$s" '%s' "tree|tool-changed"; return 1; }
  if [[ "$s" == "deps" && "$(led deps audited_on)" != "$DATE" ]]; then printf -v "RES_$s" '%s' "tree|stale-audit"; return 1; fi
  if [[ "$s" != "deps" && -s "$DIRTY" ]]; then printf -v "RES_$s" '%s' "tree|dirty-tree"; return 1; fi
  lsha="$(led "$s" head_sha)"; pj="$(led "$s" json)"
  prior_ok "$pj" "$s" "$lsha" || { printf -v "RES_$s" '%s' "tree|prior-missing"; return 1; }
  jq --arg s "$s" --arg d "$(led "$s" date)" '.[$s] | .status="cached" | .cached_from=(.cached_from // $d)' "$pj" > "$TMP/$s.json" || return 1
  printf -v "RES_$s" '%s' "cache|cached"
  return 0
}

if [[ "$EXPAND" == "on" ]]; then echo "collect.sh: --expand-importers on is accepted but not implemented yet (no-op)" >&2; fi

# Each scanner writes $TMP/<name>.json as {"status": "ok|skipped|error", ...}.
skipped() { jq -n --arg t "$1" --arg hint "$2" '{status:"skipped",tool:$t,install:$hint,findings:[]}' > "$TMP/$3.json"; }

# ---- semgrep / opengrep ------------------------------------------------------
if want semgrep; then
  if [[ -z "$ENGINE" ]]; then
    if [[ "${SAST_ENGINE:-}" == opengrep || "${SAST_ENGINE:-}" == semgrep ]]; then skipped "$SAST_ENGINE" "SAST_ENGINE=$SAST_ENGINE is not installed" semgrep
    else skipped semgrep "install opengrep (preferred, see references/semgrep-guide.md) or pipx install semgrep" semgrep; fi
  else
    resolve_fl semgrep "$TV_semgrep" "$RH_semgrep"; SC="$R_MODE"; load_existing semgrep
    # Rule sources: registry (auto) + project .semgrep/ + in-house packs ($RULEPACKS_DIR).
    CFG=(--config auto); SRC=(auto); COV=""
    [[ -d .semgrep ]] && { CFG+=(--config .semgrep); SRC+=(.semgrep); }
    [[ -n "${RULEPACKS_DIR:-}" ]] && { CFG+=(--config "$RULEPACKS_DIR"); SRC+=("$RULEPACKS_DIR"); }
    [[ -n "$BUNDLED_RULES" ]] && { CFG+=(--config "$BUNDLED_RULES"); SRC+=("$BUNDLED_RULES"); }
    if [[ ${#SRC[@]} -eq 1 ]]; then
      COV="registry-only: no RULEPACKS_DIR, no project .semgrep/ folder and no attest bundled rules are available"
      echo "collect.sh: WARNING semgrep coverage degraded ($COV)" >&2
    fi
    SRCJ="$(printf '%s\n' "${SRC[@]}" | jq -R . | jq -sc .)"
    # Opengrep rejects --metrics (and sends no metrics); only Semgrep gets the flag.
    # ${MF[@]+...} keeps an empty array safe under `set -u` on bash 3.2.
    MF=(); [[ "${ENGINE##*/}" == semgrep* ]] && MF=(--metrics=off)
    if [[ "$SC" != "tree" && ${#EXISTING[@]} -eq 0 ]]; then
      jq -n --arg sc "$SC" '{status:"ok",tool:"semgrep",scope:$sc,note:"no scannable changed files",findings:[]}' > "$TMP/semgrep.json"
    else
      TARGETS=(.); [[ "$SC" != "tree" ]] && TARGETS=("${EXISTING[@]}")
      SG_RC=0
      timeout 900 "$ENGINE" scan "${CFG[@]}" --json --quiet ${MF[@]+"${MF[@]}"} "${TARGETS[@]}" > "$TMP/semgrep.raw" 2> "$TMP/semgrep.err" || SG_RC=$?
      if jq -e . "$TMP/semgrep.raw" >/dev/null 2>&1; then
        jq --arg t "$ENGINE" --arg s "$SC" '{status:"ok",tool:$t,scope:$s,
          findings:[.results[]? | {rule:.check_id, severity:(.extra.severity//"UNKNOWN"), path:.path, line:.start.line,
                                   message:(.extra.message//""), cwe:(.extra.metadata.cwe//null), owasp:(.extra.metadata.owasp//null)}],
          errors:[.errors[]? | .message] }' "$TMP/semgrep.raw" > "$TMP/semgrep.json"
      else
        jq -n --arg t "$ENGINE" --arg e "$(tail -c 2000 "$TMP/semgrep.err")" --argjson rc "$SG_RC" \
          '{status:"error",tool:$t,exit_code:$rc,error:(if $e == "" then "\($t) exited \($rc) with no JSON output" else $e end),findings:[]}' > "$TMP/semgrep.json"
      fi
    fi
    jq --argjson src "$SRCJ" --arg cov "$COV" '.rule_sources = $src | if $cov != "" then .coverage_warning = $cov else . end' \
      "$TMP/semgrep.json" > "$TMP/semgrep.json.a" && mv "$TMP/semgrep.json.a" "$TMP/semgrep.json"
    merge_fl semgrep
  fi
fi

# ---- secrets (trufflehog, else the same grep battery secrets-scanner.md used) ----
if want secrets; then
  FT=""; [[ -n "$TRUFFLE" ]] && FT="trufflehog-tree-only"
  resolve_fl secrets "$TV_secrets" "$RH_secrets" "$FT"; SC="$R_MODE"; load_existing secrets
  if [[ -n "$TRUFFLE" && "$SC" == "tree" ]]; then
    timeout 900 trufflehog filesystem . --json --no-update 2>/dev/null \
      | jq -s '{status:"ok",tool:"trufflehog",scope:"tree",
               findings:[.[] | {detector:.DetectorName, path:(.SourceMetadata.Data.Filesystem.file//""), line:(.SourceMetadata.Data.Filesystem.line//null), verified:.Verified}]}' \
      > "$TMP/secrets.json" 2>/dev/null || jq -n '{status:"error",tool:"trufflehog",findings:[]}' > "$TMP/secrets.json"
  else
    # grep battery (PATTERNS defined above) — values are never copied into the JSON.
    : > "$TMP/secrets.rows"
    if [[ "$SC" != "tree" ]]; then TARGETS=(${EXISTING[@]+"${EXISTING[@]}"}); else TARGETS=(.); fi
    if [[ ${#TARGETS[@]} -gt 0 ]]; then
      for p in "${PATTERNS[@]}"; do
        name="${p%%|*}"; re="${p#*|}"
        grep -rnHE --binary-files=without-match --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=.venv \
             --exclude='*.lock' --exclude='*.min.js' --exclude='telemetry.jsonl' -- "$re" "${TARGETS[@]}" 2>/dev/null \
          | grep -vE 'process\.env|os\.environ|example|dummy|placeholder|\.md:' \
          | cut -d: -f1,2 | sed "s/^\.\///" | awk -v n="$name" -F: '{printf "{\"pattern\":\"%s\",\"path\":\"%s\",\"line\":%s}\n", n, $1, $2}' >> "$TMP/secrets.rows" || true
      done
    fi
    jq -s --arg s "$SC" '{status:"ok",tool:"grep-battery",scope:$s,findings:.}' "$TMP/secrets.rows" > "$TMP/secrets.json"
  fi
  merge_fl secrets
fi

# ---- dependency audit (stack-detected; same commands validate-deps.sh uses) ----
if want deps && ! cache_hit deps "$DEPS_KEY" "$TV_deps"; then
  if   [[ -f package.json ]]; then
    # The audit tool follows the lockfile (#21): npm audit only reads package-lock.json, so a
    # pnpm/yarn project got ENOLOCK every run. When the matching package manager is missing,
    # osv-scanner (if installed) reads all three lockfile formats. A tool that cannot run is an
    # error, never "0 vulnerabilities". All tools are normalised to npm's per-package shape.
    SEVJ='def rank: {"info":0,"low":1,"moderate":2,"high":3,"critical":4}[.] // 0;'
    npm_like() { # tool  — npm-v6/pnpm advisories JSON in deps.raw
      jq --arg t "$1" "$SEVJ"'{status:"ok",tool:$t,
          summary:(.metadata.vulnerabilities//{}),
          findings:([(.advisories//{})[]?] | group_by(.module_name) | map({name:.[0].module_name,
            severity:(map(.severity) | max_by(rank)), range:(map(.vulnerable_versions) | unique | join(" || ")),
            fixAvailable:(all(.patched_versions != "<0.0.0")), via:(map(.title) | unique)}))}' \
        "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || jq -n --arg t "$1" '{status:"error",tool:$t,error:"could not parse audit output",findings:[]}' > "$TMP/deps.json"
    }
    deps_err() { jq -n --arg t "$1" --arg e "$2" '{status:"error",tool:$t,error:$e,findings:[]}' > "$TMP/deps.json"; }
    run_osv() { # lockfile
      local v rc=0
      v="$(osv-scanner --version 2>/dev/null | sed -n 's/.*version: *\([0-9][0-9]*\).*/\1/p' | head -1)"
      if [[ "${v:-1}" -ge 2 ]]; then timeout 600 osv-scanner scan source --lockfile="$1" --format json > "$TMP/deps.raw" 2> "$TMP/deps.err" || rc=$?
      else timeout 600 osv-scanner --lockfile="$1" --format json > "$TMP/deps.raw" 2> "$TMP/deps.err" || rc=$?; fi
      # osv-scanner: 0 = clean, 1 = vulnerabilities found; anything else (127 general, 128 no packages) failed.
      if [[ $rc -le 1 ]] && jq -e '.results' "$TMP/deps.raw" >/dev/null 2>&1; then
        jq "$SEVJ"'{status:"ok",tool:"osv-scanner",
            findings:[.results[]?.packages[]? | select((.vulnerabilities//[])|length>0) | {name:.package.name, version:.package.version,
              severity:([.groups[]?.max_severity // empty | tonumber? // empty] | max // null), via:[.vulnerabilities[] | (.summary // .id)],
              ids:[.vulnerabilities[].id]}]}' "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || deps_err osv-scanner "could not parse osv-scanner output"
      else deps_err osv-scanner "osv-scanner exited $rc: $(tail -c 600 "$TMP/deps.err")"; fi
    }
    if [[ -f package-lock.json || -f npm-shrinkwrap.json || ( ! -f pnpm-lock.yaml && ! -f yarn.lock ) ]]; then
    timeout 600 npm audit --audit-level=high --json > "$TMP/deps.raw" 2>/dev/null || true
    # npm reports its own failures (ENOLOCK with no lockfile, registry/network errors) as
    # {"error":{...}} JSON; that is an error, never "0 vulnerabilities".
    if jq -e 'type=="object" and has("error")' "$TMP/deps.raw" >/dev/null 2>&1; then
      jq '{status:"error",tool:"npm-audit",error:("\(.error.code // "npm-error"): \(.error.summary // "npm audit failed")"),findings:[]}' "$TMP/deps.raw" > "$TMP/deps.json"
    else
    jq '{status:"ok",tool:"npm-audit",
         summary:(.metadata.vulnerabilities//{}),
         findings:[(.vulnerabilities//{})[]? | {name:.name, severity:.severity, range:.range, fixAvailable:(.fixAvailable!=false), via:[.via[]? | (if type=="object" then .title else . end)]}]}' \
      "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || jq -n '{status:"error",tool:"npm-audit",findings:[]}' > "$TMP/deps.json"
    fi
    elif [[ -f pnpm-lock.yaml ]]; then
      if command -v pnpm >/dev/null 2>&1; then
        # pnpm audit exits 1 when it finds vulnerabilities; judge by the JSON, not the exit code.
        rc=0; timeout 600 pnpm audit --json > "$TMP/deps.raw" 2> "$TMP/deps.err" || rc=$?
        if jq -e 'type=="object" and has("advisories")' "$TMP/deps.raw" >/dev/null 2>&1; then npm_like pnpm-audit
        else deps_err pnpm-audit "pnpm audit exited $rc without a report: $(tail -c 600 "$TMP/deps.err") $(head -c 300 "$TMP/deps.raw")"; fi
      elif command -v osv-scanner >/dev/null 2>&1; then run_osv pnpm-lock.yaml
      else deps_err pnpm-audit "pnpm-lock.yaml found but neither pnpm nor osv-scanner is installed"; fi
    else # yarn.lock
      if command -v yarn >/dev/null 2>&1 && grep -q '^__metadata:' yarn.lock; then
        # Yarn Berry (2+): one NDJSON advisory per line; exit 1 = findings; clean = exit 0, no output.
        rc=0; timeout 600 yarn npm audit --all --recursive --json > "$TMP/deps.raw" 2> "$TMP/deps.err" || rc=$?
        if [[ $rc -le 1 ]] && { [[ ! -s "$TMP/deps.raw" && $rc -eq 0 ]] || jq -se 'length>0 and all(.[]; has("children"))' "$TMP/deps.raw" >/dev/null 2>&1; }; then
          jq -s "$SEVJ"'{status:"ok",tool:"yarn-npm-audit",
              findings:(group_by(.value) | map({name:.[0].value, severity:(map(.children.Severity) | max_by(rank)),
                range:(map(.children["Vulnerable Versions"]) | unique | join(" || ")), via:(map(.children.Issue) | unique)}))}' \
            "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || deps_err yarn-npm-audit "could not parse yarn npm audit output"
        else deps_err yarn-npm-audit "yarn npm audit exited $rc: $(tail -c 600 "$TMP/deps.err") $(head -c 300 "$TMP/deps.raw")"; fi
      elif command -v yarn >/dev/null 2>&1; then
        # Yarn classic (1.x): NDJSON with auditAdvisory lines and one auditSummary; the exit code is a
        # severity bitmask, so only a missing auditSummary means the audit did not run.
        rc=0; timeout 600 yarn audit --json > "$TMP/deps.raw" 2> "$TMP/deps.err" || rc=$?
        if jq -se 'any(.[]; .type=="auditSummary")' "$TMP/deps.raw" >/dev/null 2>&1; then
          jq -s "$SEVJ"'{status:"ok",tool:"yarn-audit",
              summary:(map(select(.type=="auditSummary"))[0].data.vulnerabilities // {}),
              findings:([.[] | select(.type=="auditAdvisory") | .data.advisory] | unique_by(.id) | group_by(.module_name) | map({name:.[0].module_name,
                severity:(map(.severity) | max_by(rank)), range:(map(.vulnerable_versions) | unique | join(" || ")),
                fixAvailable:(all(.patched_versions != "<0.0.0")), via:(map(.title) | unique)}))}' \
            "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || deps_err yarn-audit "could not parse yarn audit output"
        else deps_err yarn-audit "yarn audit exited $rc without a summary: $(tail -c 600 "$TMP/deps.err")"; fi
      elif command -v osv-scanner >/dev/null 2>&1; then run_osv yarn.lock
      else deps_err yarn-audit "yarn.lock found but neither yarn nor osv-scanner is installed"; fi
    fi
  elif [[ -f pyproject.toml || -f requirements.txt ]]; then
    if command -v pip-audit >/dev/null 2>&1; then
      timeout 600 pip-audit -f json > "$TMP/deps.raw" 2>/dev/null || true
      jq '{status:"ok",tool:"pip-audit",findings:[.dependencies[]? | select(.vulns|length>0) | {name:.name, version:.version, vulns:[.vulns[] | {id:.id, fix:.fix_versions}]}]}' \
        "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || jq -n '{status:"error",tool:"pip-audit",findings:[]}' > "$TMP/deps.json"
    else skipped pip-audit "pipx install pip-audit" deps; fi
  elif [[ -f Cargo.toml ]]; then
    if command -v cargo-audit >/dev/null 2>&1 || cargo audit --version >/dev/null 2>&1; then
      timeout 600 cargo audit --json > "$TMP/deps.raw" 2>/dev/null || true
      jq '{status:"ok",tool:"cargo-audit",findings:[.vulnerabilities.list[]? | {id:.advisory.id, package:.package.name, title:.advisory.title}]}' \
        "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || jq -n '{status:"error",tool:"cargo-audit",findings:[]}' > "$TMP/deps.json"
    else skipped cargo-audit "cargo install cargo-audit" deps; fi
  elif [[ -f go.mod ]]; then
    if command -v govulncheck >/dev/null 2>&1; then
      timeout 600 govulncheck -json ./... > "$TMP/deps.raw" 2>/dev/null || true
      jq -s '{status:"ok",tool:"govulncheck",findings:[.[] | select(.finding) | .finding | {osv:.osv, trace:(.trace[0].function//null)}]}' \
        "$TMP/deps.raw" > "$TMP/deps.json" 2>/dev/null || jq -n '{status:"error",tool:"govulncheck",findings:[]}' > "$TMP/deps.json"
    else skipped govulncheck "go install golang.org/x/vuln/cmd/govulncheck@latest" deps; fi
  else
    jq -n '{status:"skipped",tool:"deps",reason:"no recognised manifest",findings:[]}' > "$TMP/deps.json"
  fi
fi

# ---- dead code (knip for TS/JS, vulture for Python) -------------------------
if want deadcode && ! cache_hit deadcode "$TREE_HASH" "$TV_deadcode"; then
  if [[ -f package.json ]] && (command -v knip >/dev/null 2>&1 || [[ -x node_modules/.bin/knip ]]); then
    KNIP=knip; [[ -x node_modules/.bin/knip ]] && KNIP=node_modules/.bin/knip
    timeout 600 "$KNIP" --reporter json --no-progress > "$TMP/knip.raw" 2>/dev/null || true
    jq '{status:"ok",tool:"knip",
         findings:{files:(.files//[]), exports:[(.issues//[])[]? | {file:.file, exports:[.exports[]?.name], types:[.types[]?.name], unlisted:[.unlisted[]?.name]}]}}' \
      "$TMP/knip.raw" > "$TMP/deadcode.json" 2>/dev/null || jq -n '{status:"error",tool:"knip",findings:[]}' > "$TMP/deadcode.json"
  elif { [[ -f pyproject.toml || -f requirements.txt ]]; } && command -v vulture >/dev/null 2>&1; then
    # vulture exits 3 when it FINDS dead code (0 = none); only other codes are failures.
    VRC=0; timeout 600 vulture . --min-confidence 80 > "$TMP/vulture.raw" 2> "$TMP/vulture.err" || VRC=$?
    if [[ $VRC -eq 0 || $VRC -eq 3 ]]; then
      sed 's/^\.\///' "$TMP/vulture.raw" \
        | jq -R 'capture("^(?<path>[^:]+):(?<line>[0-9]+): (?<message>.*)$") | .line |= tonumber' \
        | jq -s '{status:"ok",tool:"vulture",findings:.}' > "$TMP/deadcode.json" 2>/dev/null \
        || jq -n '{status:"error",tool:"vulture",error:"could not parse vulture output",findings:[]}' > "$TMP/deadcode.json"
    else
      jq -n --argjson rc "$VRC" --arg e "$(tail -c 1000 "$TMP/vulture.err")" '{status:"error",tool:"vulture",exit_code:$rc,error:$e,findings:[]}' > "$TMP/deadcode.json"
    fi
  else
    skipped "knip|vulture" "npm i -g knip  /  pipx install vulture" deadcode
  fi
fi

# ---- duplication (jscpd) -----------------------------------------------------
if want dup && ! cache_hit dup "$TREE_HASH" "$TV_dup"; then
  if command -v jscpd >/dev/null 2>&1 || [[ -x node_modules/.bin/jscpd ]]; then
    JSCPD=jscpd; [[ -x node_modules/.bin/jscpd ]] && JSCPD=node_modules/.bin/jscpd
    timeout 600 "$JSCPD" . --min-tokens 50 --reporters json --output "$TMP/jscpd" --silent \
      --ignore '**/node_modules/**,**/dist/**,**/.git/**,**/*.min.js,**/docs/**' >/dev/null 2>&1 || true
    if [[ -f "$TMP/jscpd/jscpd-report.json" ]]; then
      jq '{status:"ok",tool:"jscpd",summary:(.statistics.total//{}),
           findings:[.duplicates[]? | {lines:.lines, tokens:.tokens, a:{path:.firstFile.name,start:.firstFile.start}, b:{path:.secondFile.name,start:.secondFile.start}}]}' \
        "$TMP/jscpd/jscpd-report.json" > "$TMP/dup.json" 2>/dev/null || jq -n '{status:"error",tool:"jscpd",findings:[]}' > "$TMP/dup.json"
    else jq -n '{status:"error",tool:"jscpd",error:"no report produced",findings:[]}' > "$TMP/dup.json"; fi
  else skipped jscpd "npm i -g jscpd" dup; fi
fi

# ---- complexity (lizard, multi-language; radon for python) -------------------
if want complexity; then
  if command -v lizard >/dev/null 2>&1; then
    resolve_fl complexity "$TV_complexity" "$RH_complexity"; SC="$R_MODE"; load_existing complexity
    if [[ "$SC" != "tree" ]]; then TARGETS=(${EXISTING[@]+"${EXISTING[@]}"}); else TARGETS=(.); fi
    if [[ ${#TARGETS[@]} -gt 0 ]]; then
      # lizard -w exits 1 when it PRINTS warnings (0 = none), and grep exits 1 on no match; under
      # pipefail either made every run an "error". Capture first, then judge lizard's own exit code.
      LRC=0; timeout 600 lizard -C 15 -L 80 -w "${TARGETS[@]}" > "$TMP/lizard.raw" 2> "$TMP/lizard.err" || LRC=$?
      if [[ $LRC -gt 1 ]]; then
        jq -n --argjson rc "$LRC" --arg e "$(tail -c 1000 "$TMP/lizard.err")" '{status:"error",tool:"lizard",exit_code:$rc,error:$e,findings:[]}' > "$TMP/complexity.json"
      else
      { grep -E '^[^ ].*: warning:' "$TMP/lizard.raw" || true; } \
        | sed -E 's/^(.*):([0-9]+): warning: ([^ ]+) has ([0-9]+) NLOC, ([0-9]+) CCN, [0-9]+ token, ([0-9]+) PARAM.*/{"path":"\1","line":\2,"function":"\3","nloc":\4,"ccn":\5,"params":\6}/' \
        | { grep '^{' || true; } | jq -s --arg s "$SC" '{status:"ok",tool:"lizard",scope:$s,thresholds:{ccn:15,nloc:80},findings:.}' > "$TMP/complexity.json" 2>/dev/null \
        || jq -n '{status:"error",tool:"lizard",error:"could not parse lizard output",findings:[]}' > "$TMP/complexity.json"
      fi
    else jq -n --arg sc "$SC" '{status:"ok",tool:"lizard",scope:$sc,note:"no changed files",findings:[]}' > "$TMP/complexity.json"; fi
    merge_fl complexity
  elif command -v radon >/dev/null 2>&1 && [[ -f pyproject.toml || -f requirements.txt ]]; then
    resolve_fl complexity "$TV_complexity" "" "radon-tree-only"
    timeout 600 radon cc . -j -n C 2>/dev/null \
      | jq '{status:"ok",tool:"radon",findings:[to_entries[] | .key as $p | .value[]? | {path:$p,line:.lineno,function:.name,ccn:.complexity,rank:.rank}]}' \
      > "$TMP/complexity.json" 2>/dev/null || jq -n '{status:"error",tool:"radon",findings:[]}' > "$TMP/complexity.json"
  else skipped "lizard|radon" "pipx install lizard  /  pipx install radon" complexity; fi
fi

# ---- assemble ----------------------------------------------------------------
GIT_HEAD="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
SCANNERS="semgrep secrets deps deadcode dup complexity"
INC_N=0; TREE_N=0; CARRIED=0; BASE_FULL=""; : > "$TMP/inc_changed.txt"
RESJ='{}'
for s in $SCANNERS; do
  [[ -f "$TMP/$s.json" ]] || continue
  # A tool that exits 0 with no output (e.g. npm missing) leaves an empty file; keep the JSON valid and the slurp indices aligned.
  { [[ -s "$TMP/$s.json" ]] && jq -e . "$TMP/$s.json" >/dev/null 2>&1; } || jq -n --arg t "$s" '{status:"error",tool:$t,error:"scanner produced no JSON",findings:[]}' > "$TMP/$s.json"
  rv="RES_$s"; res="${!rv:-}"; mode="${res%%|*}"
  [[ -n "$res" ]] && RESJ="$(jq -c --arg s "$s" --arg r "$res" '.[$s]=$r' <<<"$RESJ")"
  st="$(jq -r '.status' "$TMP/$s.json")"
  # Stamp the sha the findings are valid for (lets the next run verify the ledger's JSON is still this result).
  if [[ "$st" == "ok" && "$SCOPE" != "range" && -n "$HEAD_FULL" ]]; then
    jq --arg a "$HEAD_FULL" '.at_sha=$a' "$TMP/$s.json" > "$TMP/$s.json.m" && mv "$TMP/$s.json.m" "$TMP/$s.json"
  fi
  case "$s" in semgrep|secrets|complexity)
    if [[ "$st" == "ok" ]]; then
      if [[ "$mode" == "diff" ]]; then
        INC_N=$((INC_N+1)); CARRIED=$((CARRIED + $(jq -r '.carried_forward // 0' "$TMP/$s.json")))
        cat "$TMP/changed_$s.txt" >> "$TMP/inc_changed.txt"
        bv="BASE_$s"; [[ -n "$BASE_FULL" ]] || BASE_FULL="${!bv:-}"
      elif [[ "$mode" == "tree" ]]; then TREE_N=$((TREE_N+1)); fi
    fi ;;
  esac
done
OVERALL="$SCOPE"; METAMODE="$MODE"; [[ "$SCOPE" == "range" ]] && METAMODE="range"
if [[ "$SCOPE" != "range" && $INC_N -gt 0 && $TREE_N -eq 0 ]]; then OVERALL="incremental"; fi
if [[ "$OVERALL" == "incremental" ]]; then
  META_FILES="$(LC_ALL=C sort -u "$TMP/inc_changed.txt" | grep -v '^$' | jq -R . | jq -s .)"
else
  META_FILES="$(jq -R . "$FILES_LIST" | jq -s .)"
fi
jq -n --arg root "$ROOT" --arg date "$DATE" --arg scope "$OVERALL" --arg base "$BASE" --arg head "$HEAD" --arg sha "$GIT_HEAD" \
   --argjson files "$META_FILES" --argjson res "$RESJ" --arg mode "$METAMODE" --arg bfs "$BASE_FULL" --argjson carried "$CARRIED" --arg expand "$EXPAND" \
   '{meta:({root:$root,date:$date,scope:$scope,base:$base,head:$head,head_sha:$sha,changed_files:$files,generator:"scripts/scan/collect.sh",mode:$mode,resolution:$res}
          + (if $scope=="incremental" then {base_full_sha:$bfs,carried_forward:$carried} else {} end)
          + (if $expand=="on" then {expand_importers:"requested-noop"} else {} end))}' > "$TMP/meta.json"
ASSEMBLE='{"meta": .[0].meta}'
INPUTS=("$TMP/meta.json")
for s in $SCANNERS; do
  if [[ -f "$TMP/$s.json" ]]; then
    INPUTS+=("$TMP/$s.json"); ASSEMBLE="$ASSEMBLE + {\"$s\": .[${#INPUTS[@]}-1]}"
  fi
done
jq -s "$ASSEMBLE" "${INPUTS[@]}" > "$OUT"

# ---- ledger: updated after every successful (ok / cached) non-range run -------
if [[ "$SCOPE" != "range" && -n "$HEAD_FULL" ]]; then
  mkdir -p "$(dirname "$LEDGER")"
  if [[ $LEDGER_OK -eq 1 ]]; then cp "$LEDGER" "$TMP/ledger.new"; else echo '{}' > "$TMP/ledger.new"; fi
  for s in $SCANNERS; do
    [[ -f "$TMP/$s.json" ]] || continue
    st="$(jq -r '.status' "$TMP/$s.json")"
    if [[ "$st" == "cached" ]]; then
      jq --arg s "$s" --arg o "$OUT_REL" '.[$s].json=$o' "$TMP/ledger.new" > "$TMP/ledger.m" && mv "$TMP/ledger.m" "$TMP/ledger.new"
    elif [[ "$st" == "ok" ]]; then
      tvn="TV_$s"; rhn="RH_$s"; rv="RES_$s"; bv="BASE_$s"; iv="INC_$s"
      mode="${!rv%%|*}"; esc=tree; [[ "$mode" == "diff" ]] && esc=incremental
      th="$TREE_HASH"; if [[ ( "$s" == "deadcode" || "$s" == "dup" ) && -s "$DIRTY" ]]; then th=""; fi
      jq --arg s "$s" --arg sha "$HEAD_FULL" --arg tree "$th" --arg tv "${!tvn:-}" --arg rh "${!rhn:-}" --arg out "$OUT_REL" \
         --arg sc "$esc" --arg date "$DATE" --argjson inc "${!iv:-0}" --arg base "${!bv:-$HEAD_FULL}" --arg lock "$DEPS_KEY" --rawfile dirty "$DIRTY" '
         .[$s] = ({head_sha:$sha,tree_hash:$tree,tool_version:$tv,rules_hash:$rh,json:$out,scope:$sc,date:$date,increments:$inc,base_full_sha:$base}
                  + (if $s=="deps" then {lockfile_hash:$lock,audited_on:$date} else {} end)
                  + (if ($s=="semgrep" or $s=="secrets" or $s=="complexity") then {dirty_files:($dirty|split("\n")|map(select(length>0)))} else {} end))' \
         "$TMP/ledger.new" > "$TMP/ledger.m" && mv "$TMP/ledger.m" "$TMP/ledger.new"
    fi
  done
  cp "$TMP/ledger.new" "$LEDGER" 2>/dev/null || echo "collect.sh: could not write ledger $LEDGER" >&2
fi

# Totals line for humans and for the caller's log.
# A scanner that errored prints ERROR (never 0, which would read as a clean scan); semgrep
# running on registry rules only is marked "(registry-only)"; any of these adds a DEGRADED: token.
jq -r 'def n(s): if s == null then "skipped" elif s.status == "error" then "ERROR" elif s.status == "skipped" then "skipped"
                 else (s.findings|length? // "skipped") end;
       [ "scope=\(.meta.scope)",
         (if .meta.scope=="incremental" then "base=\(.meta.base_full_sha[0:7]) changed=\(.meta.changed_files|length)" else empty end),
         "semgrep=\(n(.semgrep))\(if .semgrep.coverage_warning then "(registry-only)" else "" end)",
         "secrets=\(n(.secrets))",
         "deps=\(n(.deps))",
         "deadcode=\(if .deadcode.status == "error" then "ERROR" elif .deadcode.findings|type=="object" then (.deadcode.findings.files|length) + (.deadcode.findings.exports|length) else n(.deadcode) end)",
         "dup=\(n(.dup))",
         "complexity=\(n(.complexity))",
         ([ to_entries[] | select(.key != "meta") | select(.value.status == "error") | .key ] as $err
          | (if .semgrep.coverage_warning then ["semgrep-registry-only"] else [] end) as $cov
          | if ($err + $cov | length) > 0 then "DEGRADED:\(($err | map(. + "-error")) + $cov | join(","))" else empty end) ] | join(" ")' "$OUT" >&2
echo "$OUT"
