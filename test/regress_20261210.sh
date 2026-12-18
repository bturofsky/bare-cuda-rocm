#!/usr/bin/env bash
# Regressions for the 2026-12-10 translator fixes (found by executing translated kernels in bare-cuda-arc):
#   R1 multi-kernel PTX: each kernel's body ends at its matching brace
#   R2 tab-indented .param lines (nvcc 13 output) are parsed
#   R3 ld.param.f32 stores the by-value float argument into its register slot
# Exit 0 only if all hold; IR must also parse (llvm-as).
set -u
cd "$(dirname "$0")/.."
LLVM_BIN=${LLVM_BIN:-/opt/homebrew/opt/llvm/bin}
T=$(mktemp -d); fails=0
printf '.version 8.4\n.target sm_75\n.address_size 64\n\n.visible .entry kadd(\n\t.param .u64 kadd_param_0,\n\t.param .u64 kadd_param_1,\n\t.param .u32 kadd_param_2\n)\n{\n\t.reg .b32 %%r<4>;\n\t.reg .f32 %%f<4>;\n\t.reg .b64 %%rd<6>;\n\tld.param.u64 %%rd1, [kadd_param_0];\n\tld.param.u64 %%rd2, [kadd_param_1];\n\tmov.u32 %%r1, %%tid.x;\n\tcvta.to.global.u64 %%rd3, %%rd1;\n\tmul.wide.s32 %%rd4, %%r1, 4;\n\tadd.s64 %%rd5, %%rd3, %%rd4;\n\tld.global.f32 %%f1, [%%rd5];\n\tadd.f32 %%f2, %%f1, %%f1;\n\tst.global.f32 [%%rd5], %%f2;\n\tret;\n}\n\n.visible .entry kbias(\n\t.param .u64 kbias_param_0,\n\t.param .f32 kbias_param_1\n)\n{\n\t.reg .b32 %%r<3>;\n\t.reg .f32 %%f<4>;\n\t.reg .b64 %%rd<5>;\n\tld.param.u64 %%rd1, [kbias_param_0];\n\tld.param.f32 %%f3, [kbias_param_1];\n\tmov.u32 %%r1, %%tid.x;\n\tcvta.to.global.u64 %%rd2, %%rd1;\n\tmul.wide.s32 %%rd3, %%r1, 4;\n\tadd.s64 %%rd4, %%rd2, %%rd3;\n\tld.global.f32 %%f1, [%%rd4];\n\tadd.f32 %%f2, %%f1, %%f3;\n\tst.global.f32 [%%rd4], %%f2;\n\tret;\n}\n' > "$T/two.ptx"
chk() { if eval "$1"; then echo "  ok   $2"; else echo "  FAIL $2"; fails=$((fails+1)); fi; }
./translator/ptx2llvm.bin "$T/two.ptx" kbias > "$T/kbias.ll" 2> "$T/kbias.err"; rb=$?
./translator/ptx2llvm.bin "$T/two.ptx" kadd > "$T/kadd.ll" 2> "$T/kadd.err"; ra=$?
chk '[ $rb -eq 0 ]' "R1+R2 second kernel of a two-kernel, tab-indented file translates (rc=$rb $(head -c 80 "$T/kbias.err"))"
chk '[ $ra -eq 0 ] && ! grep -q kbias "$T/kadd.ll"' "R1 first kernel's IR contains nothing of the second"
# the argument reaches the slot directly or through one temp (the shared front end adds 0.0 first)
chk 'grep -qE "store float %kbias_param_1, ptr( addrspace\(5\))? %slot\.f3" "$T/kbias.ll" || { t=$(grep -oE "%t[0-9]+ = fadd float %kbias_param_1, 0\.0" "$T/kbias.ll" | cut -d" " -f1) && [ -n "$t" ] && grep -qE "store float $t, ptr( addrspace\(5\))? %slot\.f3" "$T/kbias.ll"; }' "R3 f32 argument stored into its register slot"
chk '! grep -q "param.slot" "$T/kbias.ll"' "R3 no read from an undefined param slot"
chk '"$LLVM_BIN/llvm-as" "$T/kbias.ll" -o /dev/null 2>/dev/null && "$LLVM_BIN/llvm-as" "$T/kadd.ll" -o /dev/null 2>/dev/null' "both IR modules parse (llvm-as)"
rm -rf "$T"; exit $fails
