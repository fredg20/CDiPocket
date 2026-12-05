"""Reconstruct the tested DVC prototype from CDiPocket and the matching MiSTer checkout."""

import argparse
from io import BytesIO
from pathlib import Path
import shutil
import subprocess
import sys
from zipfile import ZipFile


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
MISTER_COMMIT = "56857f5a20f3acc73ee18066319fe7ad418f9905"
# The former Mono I sources are the common base for all experimental patches.
POCKET_EXPERIMENT_BASE = "c04ea0ad5101b8a6e60ffa1fc924a026d4035bf4"


def apply_patch(stage, name):
    patch = HERE / name
    for line in patch.read_text(encoding="utf-8").splitlines():
        if not line.startswith("--- a/"):
            continue
        path = (stage / line[6:]).resolve()
        if not path.is_relative_to(stage):
            raise ValueError(f"Patch path escapes the build directory: {path}")
        path.write_text(path.read_text(encoding="utf-8"), encoding="utf-8", newline="\n")
    subprocess.run(["git", "apply", "--whitespace=nowarn", str(patch)], cwd=stage, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path, help="Read-only CDi_MiSTer checkout")
    parser.add_argument("toolchain", type=Path, help="Directory containing riscv-none-elf-gcc.exe")
    parser.add_argument("stage", type=Path, help="New directory for the Quartus project")
    traces = parser.add_mutually_exclusive_group()
    traces.add_argument("--trace", action="store_true", help="Enable the on-screen playback trace")
    traces.add_argument("--trace-buffers", action="store_true", help="Trace CD-RTOS play buffers")
    traces.add_argument("--dual-psram", action="store_true", help="Profile the striped two-port PSRAM bridge")
    traces.add_argument("--worker-cache", action="store_true", help="Profile the persistent macroblock cache")
    traces.add_argument("--worker-motion", action="store_true", help="Profile the optimized diagonal motion worker")
    traces.add_argument("--psram-burst", action="store_true", help="Use synchronous PSRAM read bursts")
    traces.add_argument("--worker-idct", action="store_true", help="Use burst PSRAM and the hardware IDCT")
    traces.add_argument("--hardware-motion", action="store_true", help="Use hardware IDCT and motion compensation")
    traces.add_argument("--read-failure", action="store_true", help="Trace the latest failed Mode 2 read with hardware motion")
    traces.add_argument("--hardware-reconstruction", action="store_true", help="Write reconstructed MPEG blocks in hardware")
    options = parser.parse_args()
    read_failure = options.read_failure or options.hardware_reconstruction
    hardware_motion = options.hardware_motion or read_failure
    hardware_idct = options.worker_idct or hardware_motion
    burst_psram = options.psram_burst or hardware_idct
    dual_psram = options.dual_psram or options.worker_cache or options.worker_motion or burst_psram
    reference, toolchain, stage = (path.resolve() for path in (
        options.reference, options.toolchain, options.stage,
    ))
    found = subprocess.check_output(
        ["git", "-c", f"safe.directory={reference.as_posix()}", "-C", str(reference), "rev-parse", "HEAD"],
        text=True,
    ).strip()
    if found != MISTER_COMMIT:
        parser.error(f"the reference checkout must be at {MISTER_COMMIT}, found {found}")

    stage.mkdir(parents=True)
    baseline = subprocess.check_output([
        "git", "-c", f"safe.directory={REPO.as_posix()}", "-C", str(REPO),
        "archive", "--format=zip", POCKET_EXPERIMENT_BASE, "src/fpga",
    ])
    with ZipFile(BytesIO(baseline)) as archive:
        for entry in archive.infolist():
            if not entry.is_dir():
                destination = stage / Path(entry.filename).relative_to("src")
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(archive.read(entry))
    for relative in (HERE / "mister-files.txt").read_text(encoding="utf-8").splitlines():
        destination = stage / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(reference / relative, destination)
    for folder in ("mpeg_video", "mpeg_audio"):
        shutil.copytree(reference / "sw" / folder, stage / "sw" / folder, copy_function=shutil.copyfile)

    for name in ("pocket.patch", "mister.patch"):
        apply_patch(stage, name)
    for name in ("psram.sv", "cdi_dvc_psram.sv"):
        shutil.copyfile(HERE / name, stage / "fpga/core" / name)
    if options.trace or options.trace_buffers or dual_psram:
        apply_patch(stage, "trace.patch")
        apply_patch(stage, "trace-pc.patch")
        apply_patch(stage, "trace-driver.patch")
        apply_patch(stage, "trace-status.patch")
        if options.trace_buffers or dual_psram:
            apply_patch(stage, "trace-buffers.patch")
            apply_patch(stage, "trace-decoder.patch")
            apply_patch(stage, "trace-resume.patch")
            apply_patch(stage, "trace-timestamps.patch")
            apply_patch(stage, "trace-profile.patch")
        if dual_psram:
            apply_patch(stage, "dual-psram.patch")
        if options.worker_cache:
            apply_patch(stage, "worker-cache.patch")
            name = "cdi_dvc_worker_cache_tags.sv"
            shutil.copyfile(HERE / name, stage / "fpga/core" / name)
        if options.worker_motion:
            apply_patch(stage, "worker-motion.patch")
        if burst_psram:
            apply_patch(stage, "psram-burst.patch")
            name = "cdi_dvc_psram_burst.sv"
            shutil.copyfile(HERE / name, stage / "fpga/core" / name)
        if hardware_idct:
            apply_patch(stage, "worker-idct.patch")
            name = "cdi_dvc_idct.sv"
            shutil.copyfile(HERE / name, stage / "rtl/mpeg/fmv" / name)
        if hardware_motion:
            apply_patch(stage, "hardware-motion.patch")
            name = "cdi_dvc_motion.sv"
            shutil.copyfile(HERE / name, stage / "rtl/mpeg/fmv" / name)
        if read_failure:
            apply_patch(stage, "read-failure.patch")
        if options.hardware_reconstruction:
            apply_patch(stage, "hardware-reconstruction.patch")
            name = "cdi_dvc_reconstruct.sv"
            shutil.copyfile(HERE / name, stage / "rtl/mpeg/fmv" / name)
        shutil.copyfile(HERE / "cdi_dvc_trace.sv", stage / "fpga/core/cdi_dvc_trace.sv")
    firmware_options = ["--worker-no-div"] if hardware_motion else []
    subprocess.run([sys.executable, str(HERE / "build_firmware.py"), str(stage), str(toolchain), *firmware_options],
                   check=True)
    print(stage / "fpga/ap_core.qpf")


if __name__ == "__main__":
    main()
