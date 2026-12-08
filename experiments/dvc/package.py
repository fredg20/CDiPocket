import argparse
from pathlib import Path
import json
import re
from zipfile import ZipFile, ZIP_DEFLATED


parser = argparse.ArgumentParser(description="Package a timed CD-i DVC build for openFPGA.")
parser.add_argument("stage", type=Path)
parser.add_argument("archive", type=Path)
parser.add_argument("--rom-dir", type=Path, help="Include the boot ROMs from this directory")
traces = parser.add_mutually_exclusive_group()
traces.add_argument("--main", action="store_true", help="Package the primary CDi core")
traces.add_argument("--per-disc", action="store_true", help="Package the same core under the CDiPerDisc name for testing")
traces.add_argument("--trace", action="store_true")
traces.add_argument("--trace-buffers", action="store_true")
traces.add_argument("--dual-psram", action="store_true")
traces.add_argument("--worker-cache", action="store_true")
traces.add_argument("--worker-motion", action="store_true")
traces.add_argument("--psram-burst", action="store_true")
traces.add_argument("--worker-idct", action="store_true")
traces.add_argument("--hardware-motion", action="store_true")
traces.add_argument("--read-failure", action="store_true")
traces.add_argument("--hardware-reconstruction", action="store_true")
options = parser.parse_args()
repo = Path(__file__).resolve().parents[2]
output = options.stage / "fpga/output_files"
read_failure = options.read_failure or options.hardware_reconstruction
profile = (options.trace_buffers or options.dual_psram or options.worker_cache or options.worker_motion
           or options.psram_burst or options.worker_idct or options.hardware_motion or read_failure)
trace = options.trace or profile
main_profile = options.main or options.per_disc
if main_profile:
    shortname = "CDiPerDisc" if options.per_disc else "CDi"
else:
    shortname = "CDiDVCCmd" if trace else "CDiDVC"

if "Fitter Status : Successful" not in (output / "ap_core.fit.summary").read_text():
    raise SystemExit("Quartus did not finish place and route.")
timing = (output / "ap_core.sta.summary").read_text()
slacks = [float(number) for number in re.findall(r"^Slack\s*:\s*(-?\d+\.\d+)", timing, re.M)]
if not slacks or min(slacks) < 0:
    raise SystemExit(f"Timing did not close, worst slack {min(slacks, default=float('nan'))} ns.")

manifest = json.loads((repo / "core.json").read_text())
metadata = manifest["core"]["metadata"]
core_dir = f"Cores/{metadata['author']}.{shortname}"
if main_profile:
    description, version = metadata["description"], metadata["version"]
    rbf_name = manifest["core"]["cores"][0]["filename"]
    if options.per_disc:
        description = "Philips CD-i with a separate save for each launch disc"
elif options.hardware_reconstruction:
    description, version, rbf_name = "CD-i DVC reconstruction", "0.3.7", "cdi_rec.rbf_r"
elif options.read_failure:
    description, version, rbf_name = "CD-i DVC read failure trace", "0.3.6", "cdi_read.rbf_r"
elif options.hardware_motion:
    description, version, rbf_name = "CD-i DVC hardware motion", "0.3.5", "cdi_hmc.rbf_r"
elif options.worker_idct:
    description, version, rbf_name = "CD-i DVC hardware IDCT", "0.3.4", "cdi_idct.rbf_r"
elif options.psram_burst:
    description, version, rbf_name = "CD-i DVC burst PSRAM", "0.3.3", "cdi_bst.rbf_r"
elif options.worker_motion:
    description, version, rbf_name = "CD-i DVC motion", "0.3.2", "cdi_mot.rbf_r"
elif options.worker_cache:
    description, version, rbf_name = "CD-i DVC worker cache", "0.3.1", "cdi_cache.rbf_r"
elif options.dual_psram:
    description, version, rbf_name = "CD-i DVC dual PSRAM", "0.3.0", "cdi_dual.rbf_r"
elif options.trace_buffers:
    description, version, rbf_name = "CD-i DVC worker profile", "0.2.9", "cdi_prf.rbf_r"
elif trace:
    description, version, rbf_name = "CD-i DVC status trace", "0.2.5", "cdi_sta2.rbf_r"
else:
    description, version, rbf_name = "CD-i Digital Video Cartridge prototype", "0.1.1", "cdi_fmv.rbf_r"
metadata.update(shortname=shortname, description=description, version=version)
assert len(rbf_name) <= 15
manifest["core"]["cores"][0]["filename"] = rbf_name
data = json.loads((repo / "data.json").read_text())
slots = data["data"]["data_slots"]
if not main_profile:
    dvc_slot = next(slot for slot in slots if slot["id"] == 5)
    # Volatile diagnostics reload the launch disc slot directly.
    slots = sorted((slot for slot in slots if slot["id"] not in (3, 5, 6)), key=lambda slot: slot["id"])
    disc = next(slot for slot in slots if slot["id"] == 2)
    disc["parameters"] |= 1
    slots.insert(2, {**dvc_slot, "required": True})
    data["data"]["data_slots"] = slots
roms = {}
if options.rom_dir is not None:
    for slot in slots:
        if "rom" in slot["extensions"] and "filename" in slot:
            name = slot["filename"]
            payload = (options.rom_dir / name).read_bytes()
            if len(payload) != slot["size_exact"]:
                raise SystemExit(f"{name}: expected {slot['size_exact']} bytes, found {len(payload)}.")
            roms[name] = payload
bitstream = (output / "ap_core.rbf").read_bytes()
assert bitstream
reverse = bytes(int(f"{byte:08b}"[::-1], 2) for byte in range(256))
archive = options.archive
sector_ms, sector_frame = ("SMS", "SFM") if options.hardware_reconstruction else ("SFM", "SMS")
info = (
    f"{description}\n"
    "Latest failed Mode 2 request. STA is its closing status and WRP is the low word of the matching writer PC.\n"
    "LBH:LBL is the requested CDIC sector number, with sector 150 at the start of the image.\n"
    f"{sector_ms} shows the last accepted sector's BCD minute and second.\n"
    f"{sector_frame} holds its BCD frame in the high byte and the submode in the low byte.\n"
    "ELP is elapsed milliseconds since seek and CNT counts failed requests. Values are hexadecimal.\n"
    "A dash means unobserved.\n"
    if read_failure else
    f"{description}\n"
    "VID and STP show the first video underflow and CDIC stop in hexadecimal milliseconds from VMPEG playback start.\n"
    "A dash means unobserved.\n"
    if options.worker_idct or options.hardware_motion else
    f"{description}\n"
    "Counters cover playback start through the last video FIFO full-to-ready transition before E$Read.\n"
    "ELP is elapsed time. WAC covers reconstruction and motion compensation.\n"
    "WMR/WMW count cycles with a worker read/write pending. MBY counts bridge busy cycles.\n"
    "PBY counts cycles with at least one PSRAM port busy.\n"
    "These timers use 4096-cycle units at 60 MHz. PRD/PWR count blocks of 256 PSRAM halfwords.\n"
    "FRM counts committed frames. WST is the worker firmware state at E$Read.\n"
    "Values are hexadecimal. A dash means unobserved.\n"
    if profile else
    "CD-i DVC status trace\n"
    "First events in hexadecimal milliseconds from VMPEG playback start. A dash means unobserved.\n"
    "PIC picture, MIS late disc sector, ERR host read error, AUD audio underflow, VID video underflow,\n"
    "ISO MPEG program end, SEQ sequence end, EOD last picture, STP CD stop, OFF VMPEG playback off.\n"
    "WHY stop path (0023/0024 command or DB14 buffer write), CMD command register, DBF last buffer write,\n"
    "RUN last read command, TMS/TFR requested CD time, SMS/SFM last accepted sector time/submode.\n"
    "PCH/PCL 68070 instruction address responsible for the DBUF write.\n"
    "CLH/CLL driver caller, STA completion status, END previous PC at end-check completion,\n"
    "INI initial request state, CNT low word of the remaining buffer count before the end check.\n"
    "WRP low word of the status writer PC (high word 0042), WRV value written.\n"
    "ARG/AUX are specific to the writer: descriptor flags/address for A60C, DBUF/branch for A64A,\n"
    "DMA status and error bytes/branch for AA46.\n"
    if trace else
    "CD-i DVC prototype\nOn the left edge, amber shows the VMPEG is waiting "
    "for initialization. Green shows the driver configured it.\n"
    "Video FIFO status accounts for a read pointer ahead of the synchronized write pointer.\n"
)
with ZipFile(archive, "x", ZIP_DEFLATED) as package:
    package.writestr(f"{core_dir}/core.json", json.dumps(manifest, indent=4) + "\n")
    package.writestr(f"{core_dir}/data.json", json.dumps(data, indent=4) + "\n")
    package.writestr(f"{core_dir}/{rbf_name}", bitstream.translate(reverse))
    if main_profile:
        main_info = repo / "info.txt"
        if options.per_disc:
            per_disc_info = main_info.read_text(encoding="utf-8").replace(
                "CD-i Pocket\n", "CD-i Pocket - per-disc saves\n", 1
            )
            package.writestr(f"{core_dir}/info.txt", per_disc_info)
        else:
            package.write(main_info, f"{core_dir}/info.txt")
        package.write(repo / "dist/platforms/cdi.json", "Platforms/cdi.json")
        package.write(repo / "src/fpga/cdi/LICENSE", f"{core_dir}/LICENSE.txt")
    else:
        package.writestr(f"{core_dir}/info.txt", info + "This prototype uses volatile NVRAM.\n")
    for name in ("audio.json", "input.json", "interact.json", "variants.json", "video.json"):
        package.write(repo / name, f"{core_dir}/{name}")
    for name, payload in roms.items():
        package.writestr(f"Assets/cdi/common/{name}", payload)
with ZipFile(archive) as package:
    assert package.testzip() is None
    assert package.read(f"{core_dir}/{rbf_name}").translate(reverse) == bitstream
print(archive)
