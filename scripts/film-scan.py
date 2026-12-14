"""Bakes a negative stock's scan table for Proof (#575, decision 0094).

A scanned negative is developed as any stock and then scanned instead of printed on paper.
The scan table takes the print table's place: from the film's density code, as the develop
table writes it, to sRGB. It is Proof's own inversion, built from the stock's expose and
develop tables as Proof ships them and the spectral dyes in its profile:

1. The negative is read as a lab scanner reads it: its spectral transmittance (dyes and
   base, from the profile) through three narrow bands at the status M peaks, the densities
   a film's data sheet curves are measured in. A black-and-white film's one silver density
   is neutral, so each channel is that density.
2. Each channel's density over mid gray, divided by its contrast, gives the scene's
   exposure back. Each channel's contrast is measured from mid gray to WHITE_STOPS over it,
   so a gray lands neutral at both.
3. The film base, the density of no exposure, is each channel's black: the orange mask is
   removed here.
4. One shoulder, the same in all three channels, rolls the highlights off toward white
   above KNEE, so the scan holds highlights instead of clipping them, as lab scans do.
5. The color is the stock's own print's, the tone the scan's: in Oklab, each density
   keeps the scan's lightness and takes the hue the stock's print table gives that same
   density, with the print's chroma for its lightness (chroma over lightness, the
   lightness held to at least COLOR_FLOOR so the paper's deep shadows don't set it). Read
   alone, the negative gives a camera's colors; the print keeps the stock's own, such as
   Portra's teal skies and warm light. A black-and-white stock has no color to take.

Writes <film>@<version>.scan.filmtable into OUT_DIR, at the print table's resolution.

Usage: python -I scripts/film-scan.py FILM VERSION PROFILE.json OUT_DIR
  PROFILE.json is the stock's spektrafilm profile, as converted for the bake.
"""

import json
import os
import struct
import sys

import colour
import numpy as np
from scipy.interpolate import RegularGridInterpolator

FILMS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Sources", "ProofKit", "Films")
MID_GRAY = 0.184
# Where each channel's contrast is measured to, in stops over mid gray. A gray is neutral
# from the base to here, and close to it above.
WHITE_STOPS = 3.0
# Linear value where the shoulder starts: about 0.7 stops over mid gray. The shoulder
# reaches 254 of 255 about 4 stops over.
KNEE = 0.3
# Oklab lightness below which the print's chroma is taken as at this lightness: mid gray
# is about 0.57.
COLOR_FLOOR = 0.45
# Status M peaks (ISO 5-3) and widths, in nanometres.
BANDS = ((645, 18), (535, 18), (445, 18))
RESOLUTION = 65


def read_table(path):
    """A .filmtable as a function from codes (…, 3) in 0…1 to its outputs, trilinear as
    Core Image's cube is."""
    with open(path, "rb") as f:
        if f.read(4) != b"PFT1":
            sys.exit(f"{path}: not a film table")
        n = struct.unpack("<I", f.read(4))[0]
        values = np.frombuffer(f.read(), dtype="<f2").astype(float).reshape(n, n, n, 3)  # b, g, r
    axis = np.linspace(0, 1, n)
    interp = RegularGridInterpolator((axis, axis, axis), values)
    return lambda rgb: interp(np.clip(rgb, 0, 1)[..., ::-1].reshape(-1, 3)).reshape(np.shape(rgb))


def write_table(path, values):
    """values: (n, n, n, 3) indexed b, g, r, as scripts/film-table.py lays them out."""
    with open(path, "wb") as out:
        out.write(b"PFT1")
        out.write(struct.pack("<I", values.shape[0]))
        out.write(values.reshape(-1, 3).astype("<f2").tobytes())


def to_acescct(linear_srgb):
    """The film stage's input: linear sRGB to ACES AP1, white adapted with CAT02, as ACEScct."""
    return colour.RGB_to_RGB(linear_srgb, "sRGB", "ACEScct", chromatic_adaptation_transform="CAT02",
                             apply_cctf_decoding=False, apply_cctf_encoding=True)


def shoulder(x):
    """Linear to KNEE, then an exponential roll-off with the same slope at the knee, which
    meets white only at infinity."""
    over = np.maximum(x - KNEE, 0)
    return np.where(x <= KNEE, x, KNEE + (1 - KNEE) * (1 - np.exp(-over / (1 - KNEE))))


def oklch(srgb):
    return colour.models.Oklab_to_Oklch(colour.XYZ_to_Oklab(colour.sRGB_to_XYZ(np.clip(srgb, 0, 1))))


def from_oklch(lch):
    return colour.XYZ_to_sRGB(colour.Oklab_to_XYZ(colour.models.Oklch_to_Oklab(lch)))


class Stock:
    def __init__(self, film, version, profile_path, films=FILMS):
        base = os.path.join(films, f"{film}@{version}")
        self.expose = read_table(base + ".expose.filmtable")
        self.develop = read_table(base + ".develop.filmtable")
        self.printed = read_table(base + ".print.filmtable")
        with open(base + ".film.json") as f:
            data = json.load(f)
        self.monochrome = data.get("monochrome", False)
        self.d_min = np.asarray(data["density"]["min"])
        self.d_span = np.asarray(data["density"]["max"]) - self.d_min
        with open(profile_path) as f:
            profile = json.load(f)["data"]
        wavelengths = np.asarray(profile["wavelengths"], dtype=float)
        self.channel_density = np.nan_to_num(np.asarray(profile["channel_density"], dtype=float))
        self.base_density = np.nan_to_num(np.asarray(profile["base_density"], dtype=float))
        bands = np.stack([np.exp(-0.5 * ((wavelengths - peak) / width) ** 2) for peak, width in BANDS], axis=1)
        self.bands = bands / bands.sum(axis=0)

        def at(scene):
            return self.scanner_density(self.density_code(np.full((1, 3), scene)))[0]
        self.black, self.mid, self.white = at(1e-6), at(MID_GRAY), at(MID_GRAY * 2 ** WHITE_STOPS)
        self.gamma = (self.white - self.mid) / (WHITE_STOPS * np.log10(2))
        self.floor = 10 ** ((self.black - self.mid) / self.gamma)

    def density_code(self, linear_srgb):
        return self.develop(self.expose(to_acescct(linear_srgb)))

    def scanner_density(self, code):
        """Each channel's status M density of the negative, base included."""
        cmy = self.d_min + np.asarray(code) * self.d_span
        if self.monochrome:
            return cmy
        spectral = cmy @ self.channel_density.T + self.base_density
        return -np.log10((10 ** -spectral) @ self.bands)

    def scan(self, code):
        """sRGB of the scan, from density codes (…, 3): the scan's tone in the print's color."""
        tone = self.tone(code)
        if self.monochrome:
            return tone
        scanned, printed = oklch(tone), oklch(self.printed(code))
        chroma = printed[..., 1] / np.maximum(printed[..., 0], COLOR_FLOOR) * scanned[..., 0]
        return np.clip(from_oklch(np.stack([scanned[..., 0], chroma, printed[..., 2]], axis=-1)), 0, 1)

    def tone(self, code):
        """sRGB of the negative inverted alone, steps 1 to 4."""
        relative = 10 ** ((self.scanner_density(code) - self.mid) / self.gamma)
        linear = MID_GRAY * np.maximum(relative - self.floor, 0) / (1 - self.floor)
        return colour.cctf_encoding(shoulder(linear), "sRGB")

    def render(self, linear_srgb, how="scan"):
        code = self.density_code(linear_srgb)
        return self.printed(code) if how == "print" else self.scan(code)

    def table(self, n=RESOLUTION):
        axis = np.linspace(0, 1, n)
        b, g, r = np.meshgrid(axis, axis, axis, indexing="ij")
        return self.scan(np.stack([r, g, b], axis=-1))


def main(film, version, profile, out_dir):
    stock = Stock(film, version, profile)
    write_table(os.path.join(out_dir, f"{film}@{version}.scan.filmtable"), stock.table())
    gray = stock.render(np.full((1, 3), MID_GRAY))[0]
    print(f"{film}@{version}: mid gray scans at {np.round(gray * 255, 1)}")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
