"""Compares a negative's scan with its paper print (#575, decision 0094).

Renders a gray ramp and a ColorChecker through the stock's tables as Proof ships them, once
printed and once scanned (scripts/film-scan.py), prints the grays' balance and each render's
ΔE00 from the digital chart, and writes a sheet: the digital chart, the print and the scan,
over the print's and the scan's ramps from 6 stops under mid gray to 6 over.

Usage: python -I scripts/film-scan-compare.py FILM VERSION PROFILE.json OUT.png
"""

import importlib.util
import os
import sys

import colour
import numpy as np

_spec = importlib.util.spec_from_file_location(
    "film_scan", os.path.join(os.path.dirname(os.path.abspath(__file__)), "film-scan.py"))
scan = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scan)


def colorchecker():
    cc = colour.CCS_COLOURCHECKERS["ColorChecker24 - After November 2014"]
    xyz = colour.xyY_to_XYZ(np.array(list(cc.data.values())))
    rgb = colour.XYZ_to_RGB(xyz, "sRGB", illuminant=cc.illuminant, chromatic_adaptation_transform="Bradford",
                            apply_cctf_encoding=False)
    return list(cc.data.keys()), rgb


def lab(srgb_encoded):
    xyz = colour.sRGB_to_XYZ(srgb_encoded)
    return colour.XYZ_to_Lab(xyz)


def main(film, version, profile, out_png):
    stock = scan.Stock(film, version, profile)
    print("EV    print (0-255)        scan (0-255)")
    stops = np.arange(-7, 7.5, 1.0)
    ramp = scan.MID_GRAY * 2 ** stops[:, None] * np.ones((1, 3))
    printed, scanned = stock.render(ramp, "print"), stock.render(ramp, "scan")
    for ev, p, s in zip(stops, printed, scanned):
        print(f"{ev:+4.0f}  {np.round(p * 255).astype(int)!s:20} {np.round(s * 255).astype(int)!s}")
    names, chart = colorchecker()
    reference = colour.cctf_encoding(np.clip(chart, 0, 1), "sRGB")
    renders = {how: stock.render(chart, how) for how in ("print", "scan")}
    print("Gray patches, a* b* (print | scan):")
    for i in range(18, 24):
        lp, ls = lab(renders["print"][i]), lab(renders["scan"][i])
        print(f"  {names[i]:16} L {lp[0]:5.1f} a {lp[1]:+5.1f} b {lp[2]:+5.1f} | L {ls[0]:5.1f} a {ls[1]:+5.1f} b {ls[2]:+5.1f}")
    for how, rgb in renders.items():
        de = colour.delta_E(lab(reference), lab(rgb), method="CIE 2000")
        print(f"ΔE00 vs the digital chart, {how}: mean {de.mean():.1f}, max {de.max():.1f}")
    write_sheet(out_png, [reference, renders["print"], renders["scan"]], [ramp_image(stock, how) for how in ("print", "scan")])


def ramp_image(stock, how):
    stops = np.linspace(-6, 6, 241)
    return stock.render(scan.MID_GRAY * 2 ** stops[:, None] * np.ones((1, 3)), how)


def write_sheet(path, charts, ramps):
    patch, gap = 60, 8
    width = 3 * (6 * patch + gap) + gap
    height = 4 * patch + 2 * gap + 2 * 40 + gap
    sheet = np.full((height, width, 3), 0.13 ** (1 / 2.2))
    for c, chart in enumerate(charts):
        x0 = gap + c * (6 * patch + gap)
        for i, rgb in enumerate(chart):
            y, x = divmod(i, 6)
            sheet[gap + y * patch: gap + (y + 1) * patch, x0 + x * patch: x0 + (x + 1) * patch] = rgb
    for r, ramp in enumerate(ramps):
        y0 = 4 * patch + 2 * gap + r * (40 + gap // 2)
        xs = np.linspace(0, len(ramp) - 1, width - 2 * gap).astype(int)
        sheet[y0: y0 + 40, gap: width - gap] = ramp[xs][None, :, :]
    colour.write_image(sheet.astype(np.float32), path, bit_depth="uint8")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
