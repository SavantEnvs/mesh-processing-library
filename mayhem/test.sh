#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Known-answer tests over the normal-flags (non-sanitized) programs that build.sh left in
# mayhem/out/test, using the committed seed meshes. Each test asserts a computed value.
T="$SRC/mayhem/out/test"
for p in Filtermesh MeshSimplify FilterPM Filtera3d Filterframe MeshToPm FuzzPsc; do
  [ -x "$T/$p" ] || { echo "missing $T/$p (build.sh did not run?)" >&2; emit_ctrf "mesh-kat" 0 1; exit 1; }
done
M="$SRC/mayhem"
passed=0 failed=0
check() {  # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "PASS $1"; passed=$((passed+1));
  else echo "FAIL $1: expected [$2] got [$3]"; failed=$((failed+1)); fi
}
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
check "Filtermesh -trisubdiv octahedron -> 32 faces" 32 \
  "$("$T/Filtermesh" "$M/filtermesh/testsuite/oct.m" -trisubdiv 2>/dev/null | grep -c '^Face')"
check "Filtermesh -trisubdiv octahedron -> 18 vertices" 18 \
  "$("$T/Filtermesh" "$M/filtermesh/testsuite/oct.m" -trisubdiv 2>/dev/null | grep -c '^Vertex')"
out="$("$T/Filtermesh" "$M/filtermesh_ply/testsuite/oct_ascii.ply" -genus -stat 2>&1)"
check "PLY read: genus line" "# Genus: c=1 b=0  v=6 f=8 e=12  genus=0" "$(grep -m1 'Genus:' <<<"$out")"
check "PLY read: area" "# Area is 6.9282" "$(grep -m1 'Area is' <<<"$out")"
check "PLY read: bbox" "# Bbox -1 -1 -1  1 1 1" "$(grep -m1 'Bbox' <<<"$out")"
check "Filtermesh binary PLY -> 8 faces" 8 \
  "$("$T/Filtermesh" "$M/filtermesh_ply/testsuite/oct.ply" 2>/dev/null | grep -c '^Face')"
check "MeshSimplify -nfaces 8" 8 \
  "$("$T/MeshSimplify" "$M/meshsimplify/testsuite/sub.m" -nfaces 8 -simplify 2>/dev/null | grep -c '^Face')"
check "FilterPM -nfaces 20 -outmesh" 20 \
  "$("$T/FilterPM" "$M/filterpm/testsuite/sub.pm" -nfaces 20 -outmesh 2>/dev/null | grep -c '^Face')"
check "MeshToPm | FilterPM round trip -> 32 faces at full detail" 32 \
  "$("$T/MeshToPm" "$M/meshtopm/testsuite/sub.m" -nfaces 8 -simplify 2>/dev/null \
     | "$T/FilterPM" -nfaces 1000 -outmesh 2>/dev/null | grep -c '^Face')"
check "FilterPM .srm read + selective refinement -> 32 faces" 32 \
  "$("$T/FilterPM" "$M/filterpm_srm/testsuite/sub.srm" -srout 'F 0  1 0 0  0 1 0  0 0 1  -3 0 0  0.5' 0 2>/dev/null | grep -c '^Face')"
check "Filtera3d -triangulate polygon count" 32 \
  "$("$T/Filtera3d" "$M/filtera3d/testsuite/sub.a3d" -triangulate 2>/dev/null | grep -c '^P ')"
check "Filterframe -inverse" \
  "F 0  0.8657591 0.18389265 0.46544126  -0.15804513 0.98293936 -0.09434952  -0.47485206 -3.222536e-08 0.8800573  2284.497 163.96724 406.42456  0.2288884" \
  "$("$T/Filterframe" "$M/filterframe/testsuite/frames.s3d" -inverse 2>/dev/null | grep -v '^#')"
out="$("$T/FuzzPsc" "$M/psc/testsuite/drumset40.psc" 2>/dev/null)"
check ".psc read + 40 vertex splits -> full-detail simplex counts" "nsplits=40 full: v=41 e=73 f=43" \
  "$(grep -m1 '^nsplits=' <<<"$out")"
check ".psc 40 unifies -> back to the base point" "base: v=1 e=0 f=0" "$(grep -m1 '^base:' <<<"$out")"
cd "$SRC"
emit_ctrf "mesh-kat" "$passed" "$failed"
