"""Converts a spektrafilm .cube into the film table file Proof reads (FilmTable.swift).

The layout: the four bytes "PFT1", the number of entries per side as a little-endian
UInt32, then size³ RGB entries as little-endian half floats, red changing fastest as
in a .cube. Half floats keep about three decimal digits, under 0.1 of an 8-bit step
for the table's 0…1 sRGB output, at a sixth of the .cube's size.

Usage: python -I scripts/film-table.py IN.cube OUT.filmtable
"""

import struct
import sys

import numpy as np


def main(source, destination):
    size = None
    values = []
    with open(source) as cube:
        for line in cube:
            fields = line.split()
            if not fields or fields[0].startswith("#"):
                continue
            if fields[0] == "LUT_3D_SIZE":
                size = int(fields[1])
            elif fields[0] in ("DOMAIN_MIN", "DOMAIN_MAX"):
                expected = "0" if fields[0] == "DOMAIN_MIN" else "1"
                if any(float(f) != float(expected) for f in fields[1:]):
                    sys.exit(f"{source}: domain other than 0…1 isn't supported")
            elif fields[0][0].isdigit() or fields[0][0] in "-.":
                values.append([float(f) for f in fields[:3]])
            elif fields[0] != "TITLE":
                sys.exit(f"{source}: unexpected line {line.strip()!r}")
    if size is None or len(values) != size ** 3:
        sys.exit(f"{source}: expected a 3D table with size³ entries")
    table = np.asarray(values, dtype="<f2")
    with open(destination, "wb") as out:
        out.write(b"PFT1")
        out.write(struct.pack("<I", size))
        out.write(table.tobytes())


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
