"""Emit a C test oracle using the IDCT from the pinned MiSTer checkout."""

from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text(encoding="utf-8")
start = source.index("void plm_video_idct(int *block) {")
end = source.index("\n// YCbCr conversion", start)
body = source[start:end]
print("#include <stdint.h>\n#include <stdio.h>\n#define DEBUG_STATE state\nstatic volatile int state;")
print(body)
print(r"""
static uint32_t next(uint32_t *state) {
    *state = *state * 1664525u + 1013904223u;
    return *state;
}

int main(void) {
    uint32_t seed = 45885;
    for (int block = 0; block < 128; ++block) {
        int data[64];
        for (int i = 0; i < 64; ++i) {
            int v = (int)(next(&seed) >> 15) - 65536;
            if (block == 0 || (block == 1 && i != 0) || (block == 2 && (i & 7) != 0))
                v = 0;
            data[i] = v;
            printf("%08x\n", (uint32_t)v);
        }
        plm_video_idct(data);
        for (int i = 0; i < 64; ++i) printf("%08x\n", (uint32_t)data[i]);
    }
}
""")

