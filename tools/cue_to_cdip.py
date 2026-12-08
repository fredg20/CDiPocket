"""Pack a raw CD-i or audio CUE/BIN image for the Pocket. Uses only Python's stdlib."""

import argparse
from binascii import crc_hqx
from dataclasses import dataclass
from pathlib import Path
import re
from struct import pack


SECTOR = 2352
HEADER = 4096
SIZE_REMAINDER = 1024
LEAD_IN = 150
MAX_SECTORS = 100 * 60 * 75 - LEAD_IN - 1
SILENCE = bytes(SECTOR)
SYNC = b'\x00' + b'\xff' * 10 + b'\x00'
PVD_SECTOR = 16


def sector_scramble_mask():
    # The CD-ROM scrambler starts at byte 12 with the polynomial x^15 + x + 1.
    register = 1
    mask = bytearray(SECTOR - len(SYNC))
    for index in range(len(mask)):
        for bit in range(8):
            mask[index] |= (register & 1) << bit
            feedback = (register ^ (register >> 1)) & 1
            register = (register >> 1) | (feedback << 14)
    return bytes(mask)


SCRAMBLE_MASK = sector_scramble_mask()


@dataclass
class Track:
    number: int
    mode: str
    index0: int | None = None
    index1: int | None = None
    synthetic_gap: int | None = None
    copy_allowed: bool = False

    @property
    def start(self):
        return self.index0 if self.index0 is not None else self.index1

    @property
    def control(self):
        return (0x01 if self.mode == 'AUDIO' else 0x41) | (0x20 if self.copy_allowed else 0)


def cue_time(value):
    match = re.fullmatch(r'(\d{2}):(\d{2}):(\d{2})', value)
    if not match:
        raise ValueError(f'invalid CUE time {value!r}')
    minutes, seconds, frames = map(int, match.groups())
    if seconds >= 60 or frames >= 75:
        raise ValueError(f'invalid CUE time {value!r}')
    return (minutes * 60 + seconds) * 75 + frames


def parse_cue(path):
    files = []
    active = None
    track_count = 0
    raw = path.read_bytes()
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        text = raw.decode('cp1252')
    for line_number, line in enumerate(text.splitlines(), 1):
        parts = line.strip().split(None, 1)
        if not parts:
            continue
        keyword = parts[0].upper()
        arg = parts[1] if len(parts) == 2 else ''
        try:
            if keyword == 'FILE':
                match = re.fullmatch(r'(?:"([^"]+)"|(\S+))\s+(\S+)', arg)
                if not match or match[3].upper() != 'BINARY':
                    raise ValueError('only FILE ... BINARY is supported')
                filename = (match[1] or match[2]).replace('\\', '/')
                files.append((path.parent / filename, []))
                active = None
            elif keyword == 'TRACK':
                number, mode = arg.upper().split()
                track_count += 1
                if not files or not number.isdigit() or int(number) != track_count or track_count > 99:
                    raise ValueError('tracks must be numbered consecutively from 01 to 99')
                if mode not in ('AUDIO', 'CDI/2352', 'MODE2/2352'):
                    raise ValueError(f'unsupported track mode {mode!r}')
                active = Track(track_count, mode)
                files[-1][1].append(active)
            elif keyword in ('INDEX', 'PREGAP', 'FLAGS'):
                if active is None:
                    raise ValueError(f'{keyword} requires a TRACK')
                if keyword == 'INDEX':
                    number, time = arg.split()
                    field = {'0': 'index0', '00': 'index0', '1': 'index1', '01': 'index1'}.get(number)
                    if field is None or getattr(active, field) is not None:
                        raise ValueError('only one INDEX 00 and one INDEX 01 per track are supported')
                    setattr(active, field, cue_time(time))
                elif keyword == 'PREGAP':
                    if active.synthetic_gap is not None:
                        raise ValueError('only one PREGAP per track is supported')
                    active.synthetic_gap = cue_time(arg)
                else:
                    if arg.upper().split() != ['DCP']:
                        raise ValueError(f'unsupported track flags {arg!r}')
                    active.copy_allowed = True
            elif keyword == 'REM' and arg.upper().startswith('SESSION '):
                if arg.split()[1:] not in (['1'], ['01']):
                    raise ValueError('only single-session discs are supported')
            elif keyword not in ('REM', 'TITLE', 'PERFORMER', 'SONGWRITER', 'CATALOG', 'ISRC', 'CDTEXTFILE'):
                raise ValueError(f'unsupported CUE command {keyword}')
        except ValueError as error:
            raise ValueError(f'{path}:{line_number}: {error}') from error
    if not track_count or any(not tracks for _, tracks in files):
        raise ValueError('every FILE must contain at least one TRACK')
    return files


def plan_tracks(files):
    ranges = []
    sectors = 0
    for source, tracks in files:
        total, remainder = divmod(source.stat().st_size, SECTOR)
        if remainder or not total:
            raise ValueError(f'{source} must contain whole 2352-byte sectors')
        if tracks[0].start != 0:
            raise ValueError(f'{source}: first track must start at file sector zero')
        for offset, track in enumerate(tracks):
            end = tracks[offset + 1].start if offset + 1 < len(tracks) else total
            if track.index1 is None or end is None or not 0 <= track.start <= track.index1 < end <= total:
                raise ValueError(f'track {track.number:02}: invalid or missing indexes')
            gap = track.synthetic_gap or 0
            if track.number == 1:
                if gap not in (0, LEAD_IN) or (track.mode != 'AUDIO' and track.index1 != 0):
                    raise ValueError('track 01 requires the standard lead-in and any stored pregap must be on an AUDIO track')
                gap = 0
            elif gap and track.mode != 'AUDIO':
                raise ValueError(f'track {track.number:02}: a data pregap must be stored as INDEX 00 sectors')
            first_index1 = sectors + gap + track.index1 - track.start
            ranges.append((source, track, end, gap, first_index1))
            sectors += gap + end - track.start
    if sectors > MAX_SECTORS:
        raise ValueError('image exceeds the CD-i MSF address range')
    return ranges, sectors


def bcd(value):
    return (value // 10 << 4) | value % 10


def msf(frames):
    minutes, remainder = divmod(frames, 4500)
    seconds, frames = divmod(remainder, 75)
    return bytes((bcd(minutes), bcd(seconds), bcd(frames)))


def decode_ready_sector(payload, absolute):
    if not payload.startswith(SYNC):
        return payload
    expected = absolute + b'\x02'
    header = payload[12:16]
    if header != expected and bytes(a ^ b for a, b in zip(header, SCRAMBLE_MASK[:4])) == expected:
        return SYNC + bytes(a ^ b for a, b in zip(payload[12:], SCRAMBLE_MASK))
    return payload


def is_cdi_ready(first_range):
    source, track, _, _, index1 = first_range
    if track.mode != 'AUDIO' or index1 <= PVD_SECTOR:
        return False
    absolute = msf(PVD_SECTOR + LEAD_IN)
    with source.open('rb') as stream:
        stream.seek(PVD_SECTOR * SECTOR)
        sector = decode_ready_sector(stream.read(SECTOR), absolute)
    return (sector.startswith(SYNC + absolute + b'\x02') and not sector[18] & 0x20 and
            sector[24:31] == b'\x01CD-I \x01' and sector[32:40] == b'CD-RTOS ')


def subchannel(control, track, point, relative, absolute):
    payload = bytes((control, track, point)) + msf(relative) + b'\0' + absolute
    return payload + pack('>H', crc_hqx(payload, 0) ^ 0xFFFF)


def toc_header(ranges, sectors, cdi_ready):
    audio_toc = all(track.mode == 'AUDIO' for _, track, _, _, _ in ranges)
    points = [(track.control, bcd(track.number), msf(start + LEAD_IN))
              for _, track, _, _, start in ranges]
    points += [(0x01, 0xA0, bytes((1, 0 if audio_toc else 0x20, 0))),
               (0x01, 0xA1, bytes((bcd(len(ranges)), 0, 0))),
               (0x01, 0xA2, msf(sectors + LEAD_IN))]
    # CD-i Ready has an audio TOC, while its first pregap contains a bootable volume.
    header = bytearray(pack('>4sIII', b'CDI1', sectors, 3 * len(points), int(audio_toc and not cdi_ready)))
    for index, (control, point, absolute) in enumerate(points):
        for repeat in range(3):
            header.extend(subchannel(control, 0, point, index * 3 + repeat, absolute))
    return header.ljust(HEADER, b'\0')


def pack_image(cue, output, *, progress=None):
    ranges, sectors = plan_tracks(parse_cue(cue))
    cdi_ready = is_cdi_ready(ranges[0])
    # Exclusive creation protects both source images and a prior conversion.
    target = output.open('xb')
    try:
        with target:
            target.write(toc_header(ranges, sectors, cdi_ready))
            if progress is not None:
                progress(0, sectors)
            position = 0
            q_words = bytearray(24)
            for source, track, end, gap, index1 in ranges:
                with source.open('rb') as stream:
                    stream.seek(track.start * SECTOR)
                    for offset in range(gap + end - track.start):
                        payload = SILENCE if offset < gap else stream.read(SECTOR)
                        if len(payload) != SECTOR:
                            raise ValueError(f'{source} was truncated during conversion')
                        index = int(position >= index1)
                        absolute = msf(position + LEAD_IN)
                        if cdi_ready and track.number == 1 and index == 0:
                            payload = decode_ready_sector(payload, absolute)
                        q_words[1::2] = subchannel(track.control, bcd(track.number), index,
                                                    abs(position - index1), absolute)
                        target.write(payload)
                        target.write(q_words)
                        position += 1
                        if progress is not None and position % 1024 == 0 and position < sectors:
                            progress(position, sectors)
            target.write(bytes((SIZE_REMAINDER - target.tell()) % SECTOR))
    except (Exception, KeyboardInterrupt):
        output.unlink(missing_ok=True)
        raise
    return len(ranges), sectors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cue', type=Path)
    parser.add_argument('-o', '--output', type=Path, help='output .cdip path (default: next to the CUE)')
    args = parser.parse_args()
    output = args.output or args.cue.with_suffix('.cdip')
    if output.suffix.lower() != '.cdip':
        parser.error('the output filename must end in .cdip')
    try:
        tracks, sectors = pack_image(args.cue, output)
    except (OSError, ValueError) as error:
        parser.exit(1, f'{error}\n')
    print(f'{output} ({tracks} tracks, {sectors} sectors)')


if __name__ == '__main__':
    main()
