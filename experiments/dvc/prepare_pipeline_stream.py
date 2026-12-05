"""Extract a short MPEG-1 video stream and its pack timing for the Verilator bench."""

import argparse
from pathlib import Path
import runpy


def read_cd_program(path, start_lba):
    """Read packs from one XA channel in a raw CDI/2352 image."""
    with path.open("rb") as image:
        image.seek(start_lba * 2352)
        first = image.read(2352)
        if len(first) != 2352 or first[15] != 2 or not first[18] & 0x20 or first[24:28] != b"\0\0\1\xba":
            raise ValueError("the starting LBA must point to a Mode 2 Form 2 MPEG pack")
        channel = first[16:18]
        packs = [first[24:2348]]
        for _ in range(767):
            sector = image.read(2352)
            if len(sector) != 2352:
                break
            if (sector[15] == 2 and sector[18] & 0x20 and sector[16:18] == channel
                    and sector[24:28] == b"\0\0\1\xba"):
                packs.append(sector[24:2348])
        return b"".join(packs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("reference", type=Path, help="Path to the CDi_MiSTer checkout")
    parser.add_argument("output", type=Path, help="Directory two levels above the staged Quartus project")
    parser.add_argument("--start-lba", type=int, help="Read an XA channel starting at this LBA in a raw CDI/2352 image")
    parser.add_argument("--duration-ms", type=int, default=3000, help="Limit the captured stream to this duration")
    options = parser.parse_args()
    inspect = runpy.run_path(str(options.reference / "sim2/tools/mpeg1_program_info.py"))["inspect"]
    if options.start_lba is not None and options.start_lba < 0:
        parser.error("the starting LBA must be nonnegative")
    if options.duration_ms <= 0:
        parser.error("the duration must be positive")
    try:
        program = (options.program.read_bytes() if options.start_lba is None
                   else read_cd_program(options.program, options.start_lba))
    except ValueError as exc:
        parser.error(str(exc))
    payload = bytearray()
    packets = []
    clock = None
    first_clock = None
    previous_time = 0

    for record in inspect(program):
        if record["kind"] == "pack":
            clock = None
            if not record["truncated"]:
                # The high three bits precede the marker bit in an MPEG-1 SCR.
                high = (program[record["offset"] + 4] >> 1) & 7
                clock = (high << 30) | (record["scr_90khz"] & ((1 << 30) - 1))
        if record["kind"] != "PES" or record.get("stream_id") != 0xE0:
            continue
        if clock is None or record["truncated"]:
            parser.error("the input must contain complete, timed MPEG-1 video packets")
        if first_clock is None:
            first_clock = clock
        relative_clock = (clock - first_clock) % (1 << 33)
        if relative_clock < previous_time or relative_clock >= (1 << 32):
            parser.error("pack timing restarts inside the clip")
        if relative_clock >= options.duration_ms * 90:
            break
        previous_time = relative_clock
        start = len(payload)
        payload.extend(program[record["payload_offset"]:record["end_offset"]])
        if len(payload) > start:
            packets.append((relative_clock * 1000 // 3, start, len(payload)))

    if not payload.startswith(b"\x00\x00\x01\xb3"):
        parser.error("the extracted video does not start with a sequence header")
    if len(payload) > 1048576 or len(packets) >= 768:
        parser.error("the extracted clip exceeds the bench input arrays")

    stream = (payload[i:i + 16].hex(" ") for i in range(0, len(payload), 16))
    (options.output / "pipeline-video.hex").write_text("\n".join(stream) + "\n", encoding="ascii")
    schedule = "".join(f"{time:08x}{start:08x}{end:08x}\n" for time, start, end in packets)
    (options.output / "pipeline-packets.hex").write_text(f"{len(packets):024x}\n" + schedule, encoding="ascii")
    print(f"{len(packets)} video PES packets, {len(payload)} bytes")


if __name__ == "__main__":
    main()
