#!/usr/bin/env bash
# Unit test for scripts/check-skill-categories.sh — the CI gate that enforces
# every skills/*/SKILL.md declares a valid `category:` in its frontmatter.
#
# The script hardcodes SKILLS_DIR from its own location, so each test copies
# the script into a temp dir with a synthetic skills/ tree and runs that copy.
# No network, no GitHub auth required.
set -uo pipefail

fail=0
pass(){ echo "ok   - $1"; }
bad(){ echo "FAIL - $1"; fail=1; }

SCRIPT_SRC="$(cd "$(dirname "$0")/../.." && pwd)/scripts/check-skill-categories.sh"

# ── Helper: create a temp project root with the checker and a skills tree ──
# Usage: mkroot -> echoes the temp dir path (caller must rm -rf)
mkroot() {
  local root
  root=$(mktemp -d)
  mkdir -p "$root/scripts" "$root/skills"
  cp "$SCRIPT_SRC" "$root/scripts/check-skill-categories.sh"
  chmod +x "$root/scripts/check-skill-categories.sh"
  echo "$root"
}

# ── Helper: write a SKILL.md with given frontmatter and optional body ───────
# Usage: write_skill <root> <slug> <frontmatter-lines...>
# Each frontmatter arg is a line written between the --- delimiters.
write_skill() {
  local root="$1" slug="$2"
  shift 2
  local dir="$root/skills/$slug"
  mkdir -p "$dir"
  {
    echo "---"
    for line in "$@"; do
      echo "$line"
    done
    echo "---"
    echo "# $slug"
  } > "$dir/SKILL.md"
}

# Cleanup accumulator
declare -a CLEANUP_DIRS=()
cleanup() {
  for d in "${CLEANUP_DIRS[@]}"; do
    rm -rf "$d"
  done
}
trap cleanup EXIT

# ════════════════════════════════════════════════════════════════════════════
# Test 1: all skills valid → exit 0, OK message
# ════════════════════════════════════════════════════════════════════════════
R1=$(mkroot); CLEANUP_DIRS+=("$R1")
write_skill "$R1" "alpha" "name: alpha" "category: dev"
write_skill "$R1" "beta" "name: beta" "category: core"
out=$(bash "$R1/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "all-valid should exit 0 (got $rc): $out"
else
  if echo "$out" | grep -q "skill-categories: OK"; then
    pass "all valid skills → OK"
  else
    bad "all-valid did not print OK: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 2: missing category → exit 1, error mentions the slug
# ════════════════════════════════════════════════════════════════════════════
R2=$(mkroot); CLEANUP_DIRS+=("$R2")
write_skill "$R2" "alpha" "name: alpha" "category: dev"
write_skill "$R2" "beta" "name: beta"
out=$(bash "$R2/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "missing category should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'" && echo "$out" | grep -q "beta"; then
    pass "missing category detected with slug"
  else
    bad "missing category not reported correctly: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 3: unknown category → exit 1, error mentions the slug and value
# ════════════════════════════════════════════════════════════════════════════
R3=$(mkroot); CLEANUP_DIRS+=("$R3")
write_skill "$R3" "alpha" "name: alpha" "category: dev"
write_skill "$R3" "gamma" "name: gamma" "category: nonsense"
out=$(bash "$R3/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "unknown category should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "unknown category" && echo "$out" | grep -q "gamma (nonsense)"; then
    pass "unknown category detected with slug and value"
  else
    bad "unknown category not reported correctly: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 4: both missing and invalid → exit 1, both reported
# ════════════════════════════════════════════════════════════════════════════
R4=$(mkroot); CLEANUP_DIRS+=("$R4")
write_skill "$R4" "nomatch" "name: nomatch"
write_skill "$R4" "badcat" "name: badcat" "category: wat"
out=$(bash "$R4/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "both missing+invalid should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'" && echo "$out" | grep -q "unknown category"; then
    pass "both missing and invalid reported"
  else
    bad "missing+invalid not both reported: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 5: empty skills dir → exit 0, OK (no skills to check)
# ════════════════════════════════════════════════════════════════════════════
R5=$(mkroot); CLEANUP_DIRS+=("$R5")
out=$(bash "$R5/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "empty skills dir should exit 0 (got $rc): $out"
else
  if echo "$out" | grep -q "skill-categories: OK"; then
    pass "empty skills dir → OK"
  else
    bad "empty skills dir did not print OK: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 6: every valid category passes
# ════════════════════════════════════════════════════════════════════════════
R6=$(mkroot); CLEANUP_DIRS+=("$R6")
write_skill "$R6" "s-core"      "name: s-core"      "category: core"
write_skill "$R6" "s-evolution" "name: s-evolution" "category: evolution"
write_skill "$R6" "s-basics"    "name: s-basics"    "category: basics"
write_skill "$R6" "s-dev"       "name: s-dev"       "category: dev"
write_skill "$R6" "s-crypto"    "name: s-crypto"    "category: crypto"
write_skill "$R6" "s-prod"      "name: s-prod"      "category: productivity"
out=$(bash "$R6/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "all valid categories should exit 0 (got $rc): $out"
else
  pass "all six valid categories pass"
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 7: category in body (not frontmatter) → treated as missing
# ════════════════════════════════════════════════════════════════════════════
R7=$(mkroot); CLEANUP_DIRS+=("$R7")
mkdir -p "$R7/skills/foo"
cat > "$R7/skills/foo/SKILL.md" <<'EOF'
---
name: foo
---
# foo
category: dev
EOF
out=$(bash "$R7/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "category in body should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'"; then
    pass "category in body correctly treated as missing"
  else
    bad "category in body not flagged as missing: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 8: quoted category value is unquoted correctly
# ════════════════════════════════════════════════════════════════════════════
R8=$(mkroot); CLEANUP_DIRS+=("$R8")
write_skill "$R8" "alpha" "name: alpha" "category: \"dev\""
out=$(bash "$R8/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "quoted category should exit 0 (got $rc): $out"
else
  pass "quoted category value unquoted and validated"
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 9: category with surrounding whitespace is trimmed
# ════════════════════════════════════════════════════════════════════════════
R9=$(mkroot); CLEANUP_DIRS+=("$R9")
write_skill "$R9" "alpha" "name: alpha" "category:   dev   "
out=$(bash "$R9/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "whitespace-padded category should exit 0 (got $rc): $out"
else
  pass "whitespace-padded category trimmed and validated"
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 10: no frontmatter at all → treated as missing category
# ════════════════════════════════════════════════════════════════════════════
R10=$(mkroot); CLEANUP_DIRS+=("$R10")
mkdir -p "$R10/skills/plain"
cat > "$R10/skills/plain/SKILL.md" <<'EOF'
# plain
No frontmatter here.
EOF
out=$(bash "$R10/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "no-frontmatter should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'" && echo "$out" | grep -q "plain"; then
    pass "no-frontmatter skill flagged as missing category"
  else
    bad "no-frontmatter not reported correctly: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 11: directory with no SKILL.md is skipped (not an error)
# ════════════════════════════════════════════════════════════════════════════
R11=$(mkroot); CLEANUP_DIRS+=("$R11")
write_skill "$R11" "alpha" "name: alpha" "category: dev"
mkdir -p "$R11/skills/orphan"
# orphan dir exists but has no SKILL.md
out=$(bash "$R11/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "dir without SKILL.md should not cause failure (got $rc): $out"
else
  pass "directory without SKILL.md silently skipped"
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 12: case sensitivity — "Dev" (capitalized) is unknown
# ════════════════════════════════════════════════════════════════════════════
R12=$(mkroot); CLEANUP_DIRS+=("$R12")
write_skill "$R12" "alpha" "name: alpha" "category: Dev"
out=$(bash "$R12/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "capitalized category should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "unknown category"; then
    pass "case-sensitive category check rejects 'Dev'"
  else
    bad "capitalized category not flagged: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 13: empty string category → treated as missing
# ════════════════════════════════════════════════════════════════════════════
R13=$(mkroot); CLEANUP_DIRS+=("$R13")
write_skill "$R13" "alpha" "name: alpha" "category: "
out=$(bash "$R13/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "empty category should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'"; then
    pass "empty category value treated as missing"
  else
    bad "empty category not flagged: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 14: category line with leading whitespace before key
# ════════════════════════════════════════════════════════════════════════════
R14=$(mkroot); CLEANUP_DIRS+=("$R14")
mkdir -p "$R14/skills/indented"
cat > "$R14/skills/indented/SKILL.md" <<'EOF'
---
name: indented
  category: dev
---
# indented
EOF
out=$(bash "$R14/scripts/check-skill-categories.sh" 2>&1)
rc=$?
# The awk regex /^category:/ anchors to start of line, so an indented
# "category:" is NOT matched — it's treated as missing. This test pins
# that behavior so a future "fix" that starts matching indented keys is
# a deliberate, visible change.
if [[ "$rc" -ne 1 ]]; then
  bad "indented category: should exit 1 — not matched by anchored awk (got $rc): $out"
else
  if echo "$out" | grep -q "missing a 'category:'"; then
    pass "indented category: correctly not matched (anchored regex)"
  else
    bad "indented category not handled as expected: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 15: multiple missing skills — all listed in the error
# ════════════════════════════════════════════════════════════════════════════
R15=$(mkroot); CLEANUP_DIRS+=("$R15")
write_skill "$R15" "first"  "name: first"
write_skill "$R15" "second" "name: second"
write_skill "$R15" "third"  "name: third" "category: dev"
out=$(bash "$R15/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "multiple missing should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "first" && echo "$out" | grep -q "second" && ! echo "$out" | grep -q "third"; then
    pass "multiple missing skills all listed, valid one excluded"
  else
    bad "multiple missing not all listed correctly: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 16: fix guidance message appears on failure
# ════════════════════════════════════════════════════════════════════════════
R16=$(mkroot); CLEANUP_DIRS+=("$R16")
write_skill "$R16" "broken" "name: broken"
out=$(bash "$R16/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 1 ]]; then
  bad "broken skill should exit 1 (got $rc): $out"
else
  if echo "$out" | grep -q "Fix: set 'category:" && echo "$out" | grep -q "docs/skill-packs.md"; then
    pass "fix guidance message present on failure"
  else
    bad "fix guidance missing from output: $out"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# Test 17: valid category after other frontmatter fields
# ════════════════════════════════════════════════════════════════════════════
R17=$(mkroot); CLEANUP_DIRS+=("$R17")
mkdir -p "$R17/skills/multi"
cat > "$R17/skills/multi/SKILL.md" <<'EOF'
---
name: multi
description: A multi-field skill
tags: [dev, build]
category: dev
---
# multi
EOF
out=$(bash "$R17/scripts/check-skill-categories.sh" 2>&1)
rc=$?
if [[ "$rc" -ne 0 ]]; then
  bad "category after other fields should exit 0 (got $rc): $out"
else
  pass "category found after other frontmatter fields"
fi

# ════════════════════════════════════════════════════════════════════════════
# Summary
# ════════════════════════════════════════════════════════════════════════════
echo ""
if [[ "$fail" -eq 0 ]]; then
  echo "All tests passed."
else
  echo "FAILURES detected."
fi
exit "$fail"