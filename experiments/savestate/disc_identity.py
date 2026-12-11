"""Compute the reference disc identity for a CD-i Save State header."""

import argparse
import hashlib
import os
from pathlib import Path


def disc_identity(image: Path, cue: Path | None = None) -> bytes:
    """Hash the exact on-disc contents with explicit boundaries between files."""
    digest = hashlib.sha256(b"CDiPocket disc identity v1\0")
    if cue is None:
        if image.suffix.lower() != ".cdip":
            raise ValueError("une image BIN ou ISO doit être accompagnée de son CUE")
        digest.update(b"\x02")
        files = (image,)
    else:
        if cue.suffix.lower() != ".cue" or image.suffix.lower() not in {".bin", ".iso"}:
            raise ValueError("indiquer un CUE et le fichier BIN ou ISO auquel il fait référence")
        digest.update(b"\x01")
        files = (cue, image)

    for path in files:
        with path.open("rb") as source:
            length = os.fstat(source.fileno()).st_size
            digest.update(length.to_bytes(8, "big"))
            remaining = length
            while remaining:
                block = source.read(min(remaining, 1024 * 1024))
                if not block:
                    raise ValueError(f"le fichier a été raccourci pendant la lecture ({path})")
                digest.update(block)
                remaining -= len(block)
            if source.read(1):
                raise ValueError(f"le fichier a grandi pendant la lecture ({path})")
    return digest.digest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path, help="fichier CDIP ou fichier BIN/ISO associé au CUE")
    parser.add_argument("--cue", type=Path, help="CUE qui référence le fichier BIN ou ISO indiqué")
    args = parser.parse_args()
    try:
        print(disc_identity(args.image, args.cue).hex())
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
