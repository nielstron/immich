#!/bin/sh
# Compare two libavformat.so builds: ELF metadata, exported symbols, and per-function disassembly
# with addresses normalised. Usage: compare-libavformat.sh A.so B.so
set -eu
A=$1 B=$2
T=$(mktemp -d)
for x in A B; do
  eval f=\$$x
  readelf -d "$f" | grep -E "NEEDED|SONAME|RPATH|RUNPATH" | awk '{$1="";print}' > "$T/$x.dyn"
  nm -D --defined-only "$f" | awk '{print $2, $3}' | sort > "$T/$x.sym"
  # Function bodies: drop addresses/offsets and symbol+offset annotations, keep opcodes and operands.
  objdump -d --no-show-raw-insn "$f" | awk '
    /^[0-9a-f]+ <.*>:$/ { name=$2; next }
    /^ *[0-9a-f]+:/ { sub(/^ *[0-9a-f]+:\t/, ""); gsub(/0x[0-9a-f]+/, "X"); gsub(/ <[^>]*>/, ""); gsub(/[0-9a-f]{4,}/, "X"); print name "\t" $0 }
  ' > "$T/$x.dis"
  cut -f1 "$T/$x.dis" | sort -u > "$T/$x.funcs"
  size -A "$f" | awk '$1 ~ /^\.(text|rodata|data\.rel\.ro|data)$/ {print $1, $2}' > "$T/$x.size"
done
echo "== dynamic section:  $(cmp -s "$T/A.dyn" "$T/B.dyn" && echo identical || echo DIFFERENT)"
diff "$T/A.dyn" "$T/B.dyn" || true
echo "== exported symbols: $(cmp -s "$T/A.sym" "$T/B.sym" && echo "identical ($(wc -l < "$T/A.sym"))" || echo DIFFERENT)"
diff "$T/A.sym" "$T/B.sym" | head -20 || true
echo "== section sizes"; paste "$T/A.size" "$T/B.size"
echo "== functions: A=$(wc -l < "$T/A.funcs") B=$(wc -l < "$T/B.funcs") only-in-A=$(comm -23 "$T/A.funcs" "$T/B.funcs" | wc -l) only-in-B=$(comm -13 "$T/A.funcs" "$T/B.funcs" | wc -l)"
comm -3 "$T/A.funcs" "$T/B.funcs" | head -20
# Per-function body comparison for functions present in both.
python3 - "$T/A.dis" "$T/B.dis" <<'EOF'
import sys, collections, hashlib
def load(p):
    d = collections.defaultdict(list)
    for line in open(p):
        n, _, ins = line.rstrip('\n').partition('\t')
        d[n].append(ins)
    return {n: hashlib.sha1('\n'.join(v).encode()).hexdigest() for n, v in d.items()}
a, b = load(sys.argv[1]), load(sys.argv[2])
common = sorted(set(a) & set(b))
diff = [n for n in common if a[n] != b[n]]
print(f"== function bodies: {len(common)} common, {len(common)-len(diff)} identical, {len(diff)} different")
for n in diff[:40]: print("   differs:", n)
EOF
rm -rf "$T"
