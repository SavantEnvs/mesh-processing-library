#!/usr/bin/env bash
#
# mayhem/build.sh — build the Mesh-processing-library fuzz targets and the oracle binaries.
#
# Upstream's own make build (make -C libHh; make -C progs/<p>) is driven by many knobs (PCH,
# -march=native, -Weverything); here we compile the same sources directly with the same language
# flags upstream uses (-std=c++23 -fno-rtti, -I<root>) so the sanitizer/coverage/DWARF flags are
# exactly the build contract's.
#
#  1) mayhem/build/afl : libHh + each CLI program, built with afl-clang-fast++ (AFL edge
#     instrumentation) + $SANITIZER_FLAGS (ASan+UBSan, halting) + $DEBUG_FLAGS (DWARF 3).
#     -> /mayhem/mayhem/out/<Prog>  (Mayhemfile targets, `afl: true`, input file as argv[1])
#  2) mayhem/build/test : the same programs with upstream's normal release flags (-O2, no
#     sanitizers) -> /mayhem/mayhem/out/test/<Prog>, which mayhem/test.sh runs on known inputs.
#
# Fatal assertions in the library call abort() by design (hh::details::assertx_aux2); that is
# upstream's error handling for malformed input and is left intact.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
OUT="$SRC/mayhem/out"           # gitignored via mayhem/.gitignore
BUILD="$SRC/mayhem/build"       # gitignored (upstream's `build/` rule and mayhem/.gitignore)
mkdir -p "$OUT/test" "$BUILD"

PROGS="Filtermesh MeshSimplify FilterPM Filtera3d Filterframe MeshToPm Recon Filterimage"
PSC_SRCS="progs/G3dOGL/SimplicialComplex.cpp progs/G3dOGL/SplitRecord.cpp mayhem/psc/fuzz_psc.cpp"
LIBS="-ljpeg -lpng -lz -lstdc++exp -pthread"

# Upstream's sanitize= knob also defines HH_SANITIZE (Hh.h static_asserts on it when ASan is on).
san_def=()
if [ -n "$SANITIZER_FLAGS" ]; then san_def=(-DHH_SANITIZE='"address,undefined"'); fi

# compile_one <src> <obj> : compile one source with $V_CXX/$V_CC and the exported $V_FLAGS array
# (passed as a NUL-free, newline-separated string so quoted -D values survive xargs).
compile_one() {
  local f="$1" o="$2" fl=()
  mapfile -t fl <<< "$V_FLAGS"
  case "$f" in
    *.c) "$V_CC" -std=c11 -pthread -I. "${fl[@]}" -c "$f" -o "$o" ;;
    *)   "$V_CXX" -std=c++23 -fno-rtti -pthread -I. "${fl[@]}" -c "$f" -o "$o" ;;
  esac
}
export -f compile_one

# build_variant <dir> <cxx> <cc> <flags...> : libHh.a + every program's objects under <dir>.
build_variant() {
  local dir="$1"; V_CXX="$2"; V_CC="$3"; shift 3
  V_FLAGS="$(printf '%s\n' "$@")"
  export V_CXX V_CC V_FLAGS
  mkdir -p "$dir/libHh"
  : > "$dir/jobs"
  for f in libHh/*.cpp; do echo "$f $dir/libHh/$(basename "${f%.*}").o" >> "$dir/jobs"; done
  for p in $PROGS; do
    mkdir -p "$dir/$p"; : > "$dir/$p/objs"
    for f in progs/$p/*.cpp progs/$p/*.c; do
      [ -e "$f" ] || continue
      echo "$f $dir/$p/$(basename "${f%.*}").o" >> "$dir/jobs"
      echo "$dir/$p/$(basename "${f%.*}").o" >> "$dir/$p/objs"
    done
  done
  # FuzzPsc: mayhem/psc/fuzz_psc.cpp + the two non-GL G3dOGL sources it needs (.psc reader).
  mkdir -p "$dir/FuzzPsc"; : > "$dir/FuzzPsc/objs"
  for f in $PSC_SRCS; do
    echo "$f $dir/FuzzPsc/$(basename "${f%.*}").o" >> "$dir/jobs"
    echo "$dir/FuzzPsc/$(basename "${f%.*}").o" >> "$dir/FuzzPsc/objs"
  done
  xargs -P "$MAYHEM_JOBS" -L1 bash -c 'compile_one "$@"' _ < "$dir/jobs"
  rm -f "$dir/libHh.a"
  ar rcs "$dir/libHh.a" "$dir"/libHh/*.o
}

# 1) Fuzz build: AFL-instrumented, sanitized, DWARF 3.  -D_GLIBCXX_DEBUG mirrors upstream's
#    release=0 build (checked iterators/bounds in the standard containers).
FUZZ_FLAGS=($SANITIZER_FLAGS $DEBUG_FLAGS -O1 -D_GLIBCXX_DEBUG "${san_def[@]}")
AFL_QUIET=1 build_variant "$BUILD/afl" afl-clang-fast++ afl-clang-fast "${FUZZ_FLAGS[@]}"
AFL_QUIET=1 afl-clang-fast++ $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$BUILD/afl/lsan_off.o"
for p in $PROGS FuzzPsc; do
  # shellcheck disable=SC2046
  AFL_QUIET=1 afl-clang-fast++ $SANITIZER_FLAGS $DEBUG_FLAGS -pthread $(cat "$BUILD/afl/$p/objs") \
    "$BUILD/afl/lsan_off.o" "$BUILD/afl/libHh.a" $LIBS -o "$OUT/$p"
done

# 2) Oracle build: upstream's normal release flags, no sanitizers.
TEST_FLAGS=(-O2 -DNDEBUG -g1 $COVERAGE_FLAGS)
build_variant "$BUILD/test" "$CXX" "$CC" "${TEST_FLAGS[@]}"
for p in Filtermesh MeshSimplify FilterPM Filtera3d Filterframe MeshToPm FuzzPsc; do
  # shellcheck disable=SC2046
  "$CXX" $COVERAGE_FLAGS -pthread $(cat "$BUILD/test/$p/objs") "$BUILD/test/libHh.a" $LIBS -o "$OUT/test/$p"
done

for p in $PROGS FuzzPsc; do [ -x "$OUT/$p" ] || { echo "missing $OUT/$p" >&2; exit 1; }; done
echo "build.sh: built $PROGS FuzzPsc"
