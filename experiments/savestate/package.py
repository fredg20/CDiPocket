import argparse
from datetime import date
import json
from pathlib import Path
import re
from zipfile import ZIP_DEFLATED, ZipFile


def main():
    parser = argparse.ArgumentParser(description="Package a timed CD-i Save State diagnostic build.")
    parser.add_argument("output", type=Path, help="Quartus output directory containing the reports and bitstream")
    parser.add_argument("archive_dir", type=Path, help="Existing directory for the diagnostic ZIP")
    parser.add_argument("--revision", default="ap_core_savestate")
    parser.add_argument("--date", type=date.fromisoformat, required=True)
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[2]
    fit_summary = (args.output / f"{args.revision}.fit.summary").read_text(encoding="utf-8")
    if "Fitter Status : Successful" not in fit_summary:
        raise SystemExit("Quartus did not finish placement and routing.")
    timing_summary = (args.output / f"{args.revision}.sta.summary").read_text(encoding="utf-8")
    slacks = [float(value) for value in re.findall(r"^Slack\s*:\s*(-?\d+\.\d+)", timing_summary, re.M)]
    if not slacks or min(slacks) < 0:
        raise SystemExit(f"TimeQuest did not meet timing. Worst slack: {min(slacks, default=float('nan'))} ns.")

    core = json.loads((repo / "core.json").read_text(encoding="utf-8"))
    metadata = core["core"]["metadata"]
    metadata.update(shortname="CDiState", description="Philips CD-i Save State diagnostic",
                    version="0.1.3", date_release=args.date.isoformat())
    core["core"]["framework"]["sleep_supported"] = True
    rbf_name = "cdi_state.rbf_r"
    core["core"]["cores"][0]["filename"] = rbf_name
    data = json.loads((repo / "data.json").read_text(encoding="utf-8"))
    slots = [slot for slot in data["data"]["data_slots"] if slot["id"] not in (3, 4, 5)]
    for slot in slots:
        if slot["id"] in (2, 6):
            slot["extensions"] = ["cdip"]
    data["data"]["data_slots"] = slots

    interact = json.loads((repo / "interact.json").read_text(encoding="utf-8"))
    for label, variable_id, address in (
        ("Pause flags", 20, "0x14000014"),
        ("Capture flags", 21, "0x1400004C"),
        ("Capture cycles", 22, "0x14000050"),
        ("APF state bytes", 23, "0xF8000048"),
    ):
        interact["interact"]["variables"].append({
            "name": label, "id": variable_id, "type": "number_u32", "enabled": False, "address": address,
        })

    core_id = f"{metadata['author']}.{metadata['shortname']}"
    core_dir = f"Cores/{core_id}"
    archive = args.archive_dir / f"{core_id}_{metadata['version']}_{args.date.isoformat()}.zip"
    bitstream = (args.output / f"{args.revision}.rbf").read_bytes()
    if not bitstream:
        raise SystemExit("The Quartus bitstream is empty.")
    reverse = bytes(int(f"{byte:08b}"[::-1], 2) for byte in range(256))
    info = ("Philips CD-i Save State diagnostic\n"
            "CD-i base profile for Memories testing. Start with a small CDIP disc.\n"
            "Wait for the disc fingerprint, then save with Menu + Up. Restore from Memories.\n"
            "This diagnostic uses volatile NVRAM.\n")

    with ZipFile(archive, "x", ZIP_DEFLATED) as package:
        package.writestr(f"{core_dir}/core.json", json.dumps(core, indent=4) + "\n")
        package.writestr(f"{core_dir}/data.json", json.dumps(data, indent=4) + "\n")
        package.writestr(f"{core_dir}/{rbf_name}", bitstream.translate(reverse))
        package.writestr(f"{core_dir}/info.txt", info)
        package.writestr(f"{core_dir}/interact.json", json.dumps(interact, indent=4) + "\n")
        for name in ("audio.json", "input.json", "variants.json", "video.json"):
            package.write(repo / name, f"{core_dir}/{name}")
        package.write(repo / "src/fpga/cdi/LICENSE", f"{core_dir}/LICENSE.txt")
    with ZipFile(archive) as package:
        if package.testzip() or package.read(f"{core_dir}/{rbf_name}").translate(reverse) != bitstream:
            raise SystemExit("The diagnostic ZIP failed verification.")
    print(archive)


if __name__ == "__main__":
    main()
