#!/usr/bin/env bash
# Unit test for scripts/check-capabilities-parity.sh
# Verifies parity detection between ALLOWED_CAPABILITIES in install-skill-pack,
# the docs/CAPABILITIES.md taxonomy table, and the header comment.
# No network, no GitHub auth required. Uses throwaway temp dirs.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

SCRIPT="scripts/check-capabilities-parity.sh"
INSTALL_SCRIPT="bin/install-skill-pack"
DOCS="docs/CAPABILITIES.md"
LIB="scripts/lib/capabilities.sh"

fail=0
pass(){ echo "ok   - $1"; }
bad(){ echo "FAIL - $1"; fail=1; }

# ── Helper: create a minimal install-skill-pack with ALLOWED_CAPABILITIES ──
# Takes a list of capability values, writes them into a hermetic install script.
make_install_script() {
  local tmpdir="$1"; shift
  local out="$tmpdir/install-skill-pack"
  local comment=""
  comment="$(printf ' · %s' "$@")"
  comment="${comment# }"
  {
    cat <<HEADER
#!/usr/bin/env bash
# Capabilities taxonomy
# $comment

ALLOWED_CAPABILITIES=(
HEADER
    local cap
    for cap in "$@"; do
      echo "  $cap"
    done
    echo ')'
    cat <<'FOOTER'

is_allowed_capability() {
  local needle="$1" cap
  for cap in "${ALLOWED_CAPABILITIES[@]}"; do
    [[ "$cap" == "$needle" ]] && return 0
  done
  return 1
}
FOOTER
  } > "$out"
  chmod +x "$out"
  echo "$out"
}

# ── Helper: create a minimal CAPABILITIES.md with a taxonomy table ──────────
make_docs() {
  local tmpdir="$1"; shift
  local out="$tmpdir/CAPABILITIES.md"
  {
    cat <<'DOCSHEADER'
---
title: Skill Capabilities Taxonomy
---

# Skill Capabilities Taxonomy

## The taxonomy

| Value | Meaning |
|-------|---------|
DOCSHEADER
    local cap
    for cap in "$@"; do
      echo "| \`$cap\` | Description for $cap |"
    done
    echo ''
    echo '## How to choose'
    echo ''
    echo 'Pick the narrowest set.'
  } > "$out"
  echo "$out"
}

# ── Helper: build a hermetic check script from the real check-capabilities-parity.sh,
# overriding paths to point at temp files.
build_check_script() {
  local tmpdir="$1"
  local check="$tmpdir/check.sh"
  mkdir -p "$tmpdir/scripts/lib"
  cp "$LIB" "$tmpdir/scripts/lib/capabilities.sh"
  sed \
    -e "s|^ROOT_DIR=.*|ROOT_DIR=\"$tmpdir\"|" \
    -e "s|^INSTALL_SCRIPT=.*|INSTALL_SCRIPT=\"$tmpdir/install-skill-pack\"|" \
    -e "s|^DOCS=.*|DOCS=\"$tmpdir/CAPABILITIES.md\"|" \
    "$SCRIPT" > "$check"
  echo "$check"
}

# ── Test 1: Parity OK — all three sources match ─────────────────────────────
t1_parity_ok() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only external_api writes_external_host onchain_writes agent_messaging sends_notifications >/dev/null
  make_docs "$TMP" read_only external_api writes_external_host onchain_writes agent_messaging sends_notifications >/dev/null
  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 0 ] && pass "parity-OK: all three sources aligned" || {
    bad "parity-OK: expected exit 0, got $rc — $result"
  }
  echo "$result" | grep -q "capabilities-parity: OK" && pass "parity-OK: success message present" || {
    bad "parity-OK: expected success message in output: $result"
  }
}

# ── Test 2: Drift detected — script has extra capability not in docs ────────
t2_script_has_extra() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only external_api writes_external_host onchain_writes agent_messaging sends_notifications quantum_computing >/dev/null
  make_docs "$TMP" read_only external_api writes_external_host onchain_writes agent_messaging sends_notifications >/dev/null
  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 1 ] && pass "script-extra: exits 1 on drift" || {
    bad "script-extra: expected exit 1, got $rc — $result"
  }
  echo "$result" | grep -q "quantum_computing" && pass "script-extra: extra cap named in drift report" || {
    bad "script-extra: drift report missing extra cap — $result"
  }
  echo "$result" | grep -q "Only in ALLOWED_CAPABILITIES" && pass "script-extra: report identifies which side has the extra" || {
    bad "script-extra: report missing side label — $result"
  }
}

# ── Test 3: Drift detected — docs has extra capability not in script ────────
t3_docs_have_extra() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only external_api >/dev/null
  make_docs "$TMP" read_only external_api time_travel >/dev/null
  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 1 ] && pass "docs-extra: exits 1 on drift" || {
    bad "docs-extra: expected exit 1, got $rc — $result"
  }
  echo "$result" | grep -q "time_travel" && pass "docs-extra: extra cap named in drift report" || {
    bad "docs-extra: drift report missing extra cap — $result"
  }
  echo "$result" | grep -q "Only in docs" && pass "docs-extra: report identifies docs as the extra side" || {
    bad "docs-extra: report missing side label — $result"
  }
}

# ── Test 4: Comment drift — header comment differs from ALLOWED_CAPABILITIES ─
t4_comment_drift() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only external_api writes_external_host >/dev/null
  make_docs "$TMP" read_only external_api writes_external_host >/dev/null

  # Overwrite install script with a mismatched header comment (extra value)
  sed -i 's/^# ·.*$/# · read_only · external_api · writes_external_host · quantum_computing/' "$TMP/install-skill-pack"

  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 1 ] && pass "comment-drift: exits 1 when comment diverges" || {
    bad "comment-drift: expected exit 1, got $rc — $result"
  }
  echo "$result" | grep -q "taxonomy comment drift" && pass "comment-drift: identifies comment drift specifically" || {
    bad "comment-drift: missing comment drift label — $result"
  }
}

# ── Test 5: Missing install script → exit 2 ────────────────────────────────
t5_missing_install_script() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_docs "$TMP" read_only >/dev/null
  # Intentionally do NOT create install-skill-pack

  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 2 ] && pass "missing-script: exits 2 when install-skill-pack absent" || {
    bad "missing-script: expected exit 2, got $rc — $result"
  }
  echo "$result" | grep -q "install-skill-pack not found" && pass "missing-script: error message names the missing file" || {
    bad "missing-script: error message missing file name — $result"
  }
}

# ── Test 6: Missing docs file → exit 2 ─────────────────────────────────────
t6_missing_docs() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only >/dev/null
  # Intentionally do NOT create CAPABILITIES.md

  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 2 ] && pass "missing-docs: exits 2 when CAPABILITIES.md absent" || {
    bad "missing-docs: expected exit 2, got $rc — $result"
  }
  echo "$result" | grep -q "docs/CAPABILITIES.md not found" && pass "missing-docs: error message names the missing file" || {
    bad "missing-docs: error message missing file name — $result"
  }
}

# ── Test 7: Both sources drift (script AND docs diverge from each other) ────
t7_both_sides_drift() {
  local TMP
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' RETURN

  make_install_script "$TMP" read_only external_api onchain_writes >/dev/null
  make_docs "$TMP" read_only external_api quantum_computing >/dev/null
  local check
  check=$(build_check_script "$TMP")

  local result rc
  result=$(bash "$check" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 1 ] && pass "both-drift: exits 1 on bidirectional drift" || {
    bad "both-drift: expected exit 1, got $rc — $result"
  }
  echo "$result" | grep -q "onchain_writes" && pass "both-drift: script-only cap named" || {
    bad "both-drift: script-only cap missing — $result"
  }
  echo "$result" | grep -q "quantum_computing" && pass "both-drift: docs-only cap named" || {
    bad "both-drift: docs-only cap missing — $result"
  }
}

# ── Test 8: Parity OK — matches real repo files (integration check) ─────────
t8_real_repo_parity() {
  local result rc
  result=$(bash "$SCRIPT" 2>&1) && rc=$? || rc=$?
  [ "$rc" -eq 0 ] && pass "real-repo: check passes against actual repo files" || {
    bad "real-repo: expected exit 0 on current repo, got $rc — $result"
  }
  echo "$result" | grep -q "capabilities-parity: OK" && pass "real-repo: success message present" || {
    bad "real-repo: expected success message — $result"
  }
}

# ── Run ──────────────────────────────────────────────────────────────────────
echo "=== test_check_capabilities_parity ==="
t1_parity_ok
t2_script_has_extra
t3_docs_have_extra
t4_comment_drift
t5_missing_install_script
t6_missing_docs
t7_both_sides_drift
t8_real_repo_parity
echo "---"
[ "$fail" -eq 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"