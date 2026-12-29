P=$PWD/install/share/yosys/plugins
mkdir -p /tmp/d && cp ci/smoke_lec.sv ci/smoke_refactored.eqy /tmp/d && cd /tmp/d
eqy -f smoke_refactored.eqy > /dev/null 2>&1; cd smoke_refactored
try() { echo "=== $1"; lldb --batch -o run -k "bt 30" -k "register read" -k "disassemble -c 12" -k quit -- $(command -v yosys) -ql p.log partition.ys 2>&1 | tail -110; }
echo "== undefined symbols the yosys binary lacks"
nm -u $P/eqy_partition.so | sed 's/ .*//' | sort -u > /tmp/need; nm -gU $(command -v yosys) | awk '{print $3}' | sort -u > /tmp/have
comm -23 /tmp/need /tmp/have | c++filt | head -60
try "as built"
SRC=$OLDPWD; cd "$GITHUB_WORKSPACE/work/eqy/src" || exit
yosys-config --build src/eqy_partition.so src/eqy_partition.cc -g -O0 && cp src/eqy_partition.so $P/
cd /tmp/d/smoke_refactored; try "-g -O0"
