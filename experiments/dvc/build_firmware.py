import argparse
from pathlib import Path
import re
import struct
import subprocess

parser = argparse.ArgumentParser(description="Build the three MPEG firmware images")
parser.add_argument("stage", type=Path)
parser.add_argument("toolchain", type=Path)
parser.add_argument("--worker-no-div", action="store_true")
args = parser.parse_args()
stage = args.stage.resolve()
toolchain = args.toolchain.resolve()
gcc = toolchain / "riscv-none-elf-gcc.exe"
objcopy = toolchain / "riscv-none-elf-objcopy.exe"
objdump = toolchain / "riscv-none-elf-objdump.exe"

for folder, main, linker, options, target, reverse, capacity in (
    ("mpeg_video", "main.c", "sections_decoder.lds", "-O3", "fmv/firmware.mem", True, 11000),
    ("mpeg_video", "main2.c", "sections_worker.lds", "-O3", "fmv/firmware2.mem", True, 2900),
    ("mpeg_audio", "main.c", "sections.lds", "-Os", "fma/firmware.mem", False, 17000),
):
    source = stage / "sw" / folder
    result = source / Path(main).stem
    config = [
        options, "-mabi=ilp32", "-march=rv32imc", "-ffreestanding",
        "-fdata-sections", "-ffunction-sections", "--std=c99", "-nostartfiles",
    ]
    worker_no_div = main == "main2.c" and args.worker_no_div
    if worker_no_div:
        config.append("-mno-div")
    elf = result.with_suffix(".elf")
    binary = result.with_suffix(".bin")
    subprocess.run(
        [gcc, *config, "-o", elf, "start.S", main, "-lgcc",
         f"-Wl,--gc-sections,--build-id=none,-Bstatic,-T,{linker},-Map,{result}.map,--strip-debug"],
        cwd=source, check=True,
    )
    if worker_no_div:
        disassembly = subprocess.check_output([objdump, "-d", elf], text=True)
        if re.search(r"^[ \t]*[0-9a-f]+:[ \t]+[0-9a-f]+[ \t]+(?:divu?|remu?)[ \t]", disassembly, re.M):
            raise ValueError("worker firmware uses division on a processor without a divider")
    subprocess.run([objcopy, "-O", "binary", elf, binary], check=True)
    payload = binary.read_bytes()
    if not payload or len(payload) % 4 or len(payload) > capacity:
        raise ValueError(f"{target}: unexpected firmware size {len(payload)}")
    words = struct.iter_unpack("<I" if reverse else ">I", payload)
    path = stage / "rtl" / "mpeg" / target
    path.write_text("".join(f"{word:08x}\n" for (word,) in words), encoding="ascii")
    with result.with_suffix(".lst").open("wb") as listing:
        subprocess.run([objdump, "--disassemble-all", elf], check=True, stdout=listing)
    print(f"{target}: {len(payload)} bytes, room for {capacity}", flush=True)
