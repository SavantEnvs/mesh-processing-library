// mayhem/psc/fuzz_psc.cpp — file-input (AFL, argv[1]) driver for the progressive simplicial complex
// (.psc) reader. The only upstream consumer is G3dOGL's read_psc() (progs/G3dOGL/G3dOGL.cpp), which
// needs an OpenGL window; this replays exactly its non-GL steps on the same upstream classes:
//   1. SimplicialComplex::read()  — the base complex: [Attributes] block + "Simplex"/"Unify" lines,
//      terminated by a lone "#".
//   2. read_psc()'s own precondition: the base complex is a single point.
//   3. SplitRecord::read() until it reports end of stream — the vertex-split records.
//   4. SplitRecord::applySplit() on every record in order, then SplitRecord::applyUnify() in
//      reverse (G3dOGL's -hpix replay loop, once).
// SimplicialComplex::ok() is not called: no upstream program uses it, and it dereferences the null
// child of every 0-simplex (UBSan null member access on a one-vertex complex).
// It prints the simplex counts at full detail and after coarsening back, which mayhem/test.sh asserts.
// Malformed input ends in upstream's assertx() -> abort(), as in G3dOGL.
#include <cstdio>

#include "libHh/Array.h"
#include "libHh/FileIO.h"
#include "progs/G3dOGL/SimplicialComplex.h"
#include "progs/G3dOGL/SplitRecord.h"

using namespace hh;

int main(int argc, char** argv) {
  if (argc != 2) {
    std::fprintf(stderr, "usage: %s file.psc\n", argv[0]);
    return 2;
  }
  RFile fin(argv[1]);
  SimplicialComplex K;
  K.read(fin());
  assertx(K.num(0) == 1 && K.num(1) == 0 && K.num(2) == 0);  // As read_psc() in G3dOGL.cpp.
  Array<SplitRecord> records;  // Like G3dOGL's psc_lod_list: the last entry is the unread EOF one.
  int last = records.add(1);
  while (!records[last].read(fin())) last = records.add(1);
  const int nsplits = records.num() - 1;
  for_int(i, nsplits) records[i].applySplit(K);
  std::printf("nsplits=%d full: v=%d e=%d f=%d\n", nsplits, K.num(0), K.num(1), K.num(2));
  for (int i = nsplits - 1; i >= 0; --i) records[i].applyUnify(K);
  std::printf("base: v=%d e=%d f=%d\n", K.num(0), K.num(1), K.num(2));
  return 0;
}
