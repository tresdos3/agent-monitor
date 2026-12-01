#!/usr/bin/env bash
# Hybrid LAB verifier: static checks + fixture baseline + API assertions + best-effort TUI harness.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FIXTURE="$ROOT/agent-monitor-fixtures"
SESSION="agent-monitor-lab-$$"
PASS=0
FAIL=0
WARN=0
SKIP=0

ok()   { echo "PASS: $1"; PASS=$((PASS + 1)); }
bad()  { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }
warn() { echo "WARN: $1"; WARN=$((WARN + 1)); }
skip() { echo "SKIP: $1 (environment)"; SKIP=$((SKIP + 1)); }

cleanup() { tmux kill-session -t "$SESSION" 2>/dev/null || true; }
trap cleanup EXIT

echo "=== Agent Monitor LAB verifier ==="
echo "root:    $ROOT"
echo "fixture: $FIXTURE"

# --- toolchain ---
echo
echo "--- toolchain ---"
NODE_VERSION="$(node --version)"
OC_VERSION="$(opencode --version)"
echo "node: $NODE_VERSION"
echo "host: $OC_VERSION"
if node -e 'process.exit(parseInt(process.versions.node) >= 26 ? 0 : 1)'; then ok "node >= 26"; else bad "node >= 26 required"; fi
if [[ "$OC_VERSION" == *"2.4.1"* ]]; then ok "host v2.4.1"; else warn "host version differs: $OC_VERSION"; fi

# --- static config ---
echo
echo "--- static config ---"
if [[ -f "$FIXTURE/.opencode/opencode.json" ]]; then ok "fixture project config exists"; else bad "fixture project config missing"; fi
AGENT_COUNT="$(find "$FIXTURE/.opencode/agents" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$AGENT_COUNT" == "5" ]]; then ok "five agent definitions present"; else bad "expected five agent definitions, found $AGENT_COUNT"; fi
if command -v jq >/dev/null && jq -e . "$FIXTURE/.opencode/opencode.json" >/dev/null 2>&1; then ok "fixture config is valid JSON"; else warn "jq unavailable or config JSON invalid"; fi
if grep -q '"plugins": \["\.\./\.\./"\]' "$FIXTURE/.opencode/opencode.json"; then ok "fixture uses relative plugin path"; else warn "fixture plugin path is not ../../"; fi

# --- fixture baseline ---
echo
echo "--- fixture baseline ---"
FIXTURE_TEST="$(cd "$FIXTURE" && npm test 2>&1)"
if echo "$FIXTURE_TEST" | grep -q "1 failed"; then ok "fixture npm test has intentional failure"; else bad "fixture npm test missing expected failure"; fi
if echo "$FIXTURE_TEST" | grep -q "9 passed"; then ok "fixture npm test has 9 passing tests"; else warn "fixture passing count differs from 9"; fi
MONITOR_TEST="$(cd "$FIXTURE" && npm run test:monitor 2>&1)"
if echo "$MONITOR_TEST" | grep -q "6 passed"; then ok "fixture monitor observation validations pass"; else bad "fixture monitor validations did not pass"; fi
PASS_ONLY="$(cd "$FIXTURE" && npm run test:pass 2>&1)"
if echo "$PASS_ONLY" | grep -q "2 passed"; then ok "fixture test:pass works"; else bad "fixture test:pass did not pass"; fi

# --- monitor observation coverage ---
echo
echo "--- monitor observation coverage ---"
for token in executionOverrides isTransientInterruption inferAgentFromTitle observedSessions; do
  if grep -Rq "$token" "$ROOT/src"; then ok "plugin source covers $token"; else bad "plugin source missing $token"; fi
done
if grep -Rq "statusNoteFromEvent" "$FIXTURE/src" && grep -Rq "observedDefinitionAgents" "$FIXTURE/src"; then
  ok "fixture simulation covers retry notes and observed-only linking"
else
  bad "fixture simulation missing retry/observed rules"
fi
ROOT_TEST="$(cd "$ROOT" && pnpm test 2>&1)"
if echo "$ROOT_TEST" | grep -q "118 passed"; then ok "root suite has 118 passing tests"; else bad "root suite count differs from 118"; fi
if (cd "$ROOT" && pnpm typecheck >/dev/null 2>&1); then ok "root typecheck passes"; else bad "root typecheck failed"; fi

# --- fixture git state ---
echo
echo "--- fixture git state ---"
FIXTURE_GIT_ROOT="$(cd "$FIXTURE" && git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ "$FIXTURE_GIT_ROOT" == "$FIXTURE" ]]; then
  GIT_STATUS="$(cd "$FIXTURE" && git status --short 2>/dev/null || true)"
  for pattern in "^ D docs/old-notes.md" "^ M src/api.ts" "?? src/generated.ts"; do
    if echo "$GIT_STATUS" | grep -q "$pattern"; then ok "fixture git state: $pattern"; else warn "fixture git state missing: $pattern"; fi
  done
else
  skip "fixture git state (fixture has no nested git repository here; top-level is $FIXTURE_GIT_ROOT)"
fi

# --- API assertions ---
echo
echo "--- API assertions ---"
SESSION_JSON="$(cd "$FIXTURE" && opencode api get "/api/session?directory=$FIXTURE&limit=100" 2>/dev/null || true)"
if [[ -z "$SESSION_JSON" ]] || ! command -v jq >/dev/null; then
  warn "could not query API or jq unavailable"
else
  ROOTS="$(echo "$SESSION_JSON" | jq -r '[.data[] | select(has("parentID") | not)] | length' 2>/dev/null || echo 0)"
  CHILDREN="$(echo "$SESSION_JSON" | jq -r '[.data[] | select(has("parentID"))] | length' 2>/dev/null || echo 0)"
  if [[ "$ROOTS" -eq 0 && "$CHILDREN" -eq 0 ]]; then
    skip "API session assertions (no sessions in the fixture location)"
  else
    if [[ "$CHILDREN" -gt 0 ]]; then ok "API reports child sessions ($CHILDREN)"; else warn "no child sessions in API yet"; fi
    if [[ "$ROOTS" -gt 0 ]]; then ok "API reports root sessions ($ROOTS)"; else warn "no sessions in API yet"; fi
    OUTCOMES="$(echo "$SESSION_JSON" | jq -r '[.data[] | .outcome] | unique | join(",")' 2>/dev/null || echo '')"
    echo "observed outcomes: ${OUTCOMES:-none}"
  fi
fi

# --- TUI harness (best effort) ---
echo
echo "--- TUI harness ---"
if command -v tmux >/dev/null; then
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  tmux new-session -d -s "$SESSION" -x 140 -y 44 "cd '$FIXTURE' && opencode"
  sleep 8
  CAP="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
  if echo "$CAP" | grep -qiE "agent monitor|MONITOR [0-9]"; then ok "TUI status/sidebar rendered"; else warn "TUI status/sidebar not detected in pane capture"; fi

  tmux send-keys -t "$SESSION" C-g
  sleep 2
  CAP="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
  if echo "$CAP" | grep -q "AGENT MONITOR"; then ok "TUI panel opened with Ctrl+G"; else warn "TUI panel not detected after Ctrl+G"; fi

  TAB1=""; TAB2=""; TAB3=""; TAB4=""
  for key in 1 2 3 4; do
    tmux send-keys -t "$SESSION" "$key"
    sleep 2
    CAP="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
    case "$key" in
      1) NEEDLE="AGENTS"; TAB1="$CAP" ;;
      2) NEEDLE="TIMELINE"; TAB2="$CAP" ;;
      3) NEEDLE="VERIFICATION SUMMARY"; TAB3="$CAP" ;;
      4) NEEDLE="TOKEN METRICS"; TAB4="$CAP" ;;
    esac
    if echo "$CAP" | grep -qi "$NEEDLE"; then ok "TUI tab $key shows $NEEDLE"; else warn "TUI tab $key did not show $NEEDLE"; fi
  done

  # Harness evidence groups.
  for label in VERIFIED OBSERVED MISSING FAILED; do
    if echo "$TAB3" | grep -qi "$label"; then ok "harness summary shows $label"; else warn "harness summary missing $label"; fi
  done

  # Changed files: only the first row is guaranteed to be in the scroll viewport.
  if echo "$TAB4" | grep -q "src/api.ts"; then ok "usage tab shows changed file src/api.ts"; else warn "usage tab missing changed file"; fi

  # Cost/provenance rows are below the scroll fold; verify visually via TEST_LAB.

  # Narrow terminal pass.
  tmux resize-window -t "$SESSION" -x 60 -y 30 2>/dev/null || true
  sleep 2
  tmux send-keys -t "$SESSION" 1
  sleep 2
  NARROW="$(tmux capture-pane -p -t "$SESSION" 2>/dev/null || true)"
  if tmux has-session -t "$SESSION" 2>/dev/null; then
    ok "narrow layout resize did not crash the TUI"
  else
    warn "TUI session died during narrow resize"
  fi
  tmux resize-window -t "$SESSION" -x 140 -y 44 2>/dev/null || true
  sleep 1

  tmux send-keys -t "$SESSION" Escape
  sleep 1
  echo
  echo "TUI PANE SNAPSHOT (last captured view):"
  echo "----------------------------------------"
  tmux capture-pane -p -t "$SESSION" 2>/dev/null | tail -30 || true
  echo "----------------------------------------"
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  ok "TUI harness completed (text-level only)"
else
  skip "TUI harness (tmux unavailable)"
fi

echo
echo "--- MANUAL STEPS REQUIRED ---"
echo "1. cd '$FIXTURE' && opencode"
echo "2. Run delegation prompt from agent-monitor-fixtures/TEST_LAB.md scenario 1."
echo "3. Ctrl+G and visually verify colors and state transitions."
echo "4. Run scenario 2 and decide the permission prompt yourself (no auto-approve)."
echo "5. If completed agents stay green, record it in docs/BUG-agent-state-stale.md."

echo
echo "=== SUMMARY: $PASS passed, $FAIL failed, $WARN warnings, $SKIP skipped ==="
[[ "$FAIL" -gt 0 ]] && exit 1
exit 0
