"""Makes a black-and-white film profile from curves digitized from a data sheet (#401).

The method is in docs/adding-film-stocks.md. A stock's folder in scripts/film-sources
holds its recipe.json and two CSVs copied out of the manufacturer's data sheet:

  density_curve.csv     log10 exposure (lux-seconds), total density, base included
  log_sensitivity.csv   wavelength (nm), log10 spectral sensitivity

Each CSV has a header row; only its first two columns are read, so the PDF or pixel
coordinates of each point can be kept beside it. This writes the stock as a profile
in spektrafilm's format, as spektrafilm's experimental branch (28bf883) and Negs read
black-and-white stocks: one channel, the characteristic curve as a sum of normal
CDFs, sampled over log exposure -3 to 4. Exposure zero is where the film reaches the
recipe's midgray density over base, and the sensitivity is scaled so an 18.4% gray
under the reference illuminant exposes the film by 1.

With --compare, it checks the result against another profile of the same stock: the
characteristic curve, the spectral sensitivity, the midgray exposure, and a gray
ramp printed through --paper, as lightness. This is the calibration run.

Needs numpy, scipy and colour-science, and spektrafilm's data folder for the spectral
upsampling table, by default the one scripts/bake-film-tables.sh checks out.

Usage: python -I scripts/film-datasheet.py SOURCE_DIR OUT.json [--data DIR]
           [--compare PROFILE.json --paper PAPER.json]
"""

import argparse
import datetime
import json
import sys
from pathlib import Path

import colour
import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import brentq, least_squares
from scipy.special import ndtr

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DATA = ROOT / "build/film-bake/spektrafilm-grain/src/spektrafilm/data"
WAVELENGTHS = np.arange(380, 781, 5)
LOG_EXPOSURE = np.linspace(-3, 4, 256)
MIDGRAY = 0.184


def read_points(path):
    points = np.loadtxt(path, delimiter=",", skiprows=1, usecols=(0, 1), ndmin=2)
    points = points[np.argsort(points[:, 0])]
    if len(points) < 8 or np.any(np.diff(points[:, 0]) <= 0) or not np.isfinite(points).all():
        sys.exit(f"{path}: needs at least 8 points with distinct, finite x values")
    return points


def extended(points, base, ceiling):
    """The digitized curve, continued past its ends towards the base and the ceiling.

    The continuation keeps the slope at each end and approaches the limit
    exponentially. It is a prior for the fit where the sheet has no data, not a
    measurement, and gets less weight than the digitized points.
    """
    x, y = points[:, 0], points[:, 1]
    curve = PchipInterpolator(x, y)
    low_slope, high_slope = float(curve.derivative()(x[0])), float(curve.derivative()(x[-1]))
    if not (base < y[0] < y[-1] < ceiling and low_slope > 0 and high_slope > 0):
        sys.exit("density_curve.csv must rise, start above base_density and end below max_density")

    def density(at):
        at = np.asarray(at, dtype=float)
        low = base + (y[0] - base) * np.exp(np.minimum(0, at - x[0]) * low_slope / (y[0] - base))
        high = ceiling - (ceiling - y[-1]) * np.exp(-np.maximum(0, at - x[-1]) * high_slope / (ceiling - y[-1]))
        return np.where(at < x[0], low, np.where(at > x[-1], high, curve(np.clip(at, x[0], x[-1]))))
    return density


def fit_cdfs(points, prior, base, ceiling, layers):
    """Fits the net density as a sum of normal CDFs that adds up to max_density.

    The CDFs are a smooth, rising, bounded shape for the curve, not the emulsion's
    real layers. The digitized points carry full weight and the continuation 0.3.
    """
    n = layers
    x = np.linspace(points[0, 0] - 2, points[-1, 0] + 4, 500)
    target = prior(x) - base

    def net(v, at):
        at = np.asarray(at, dtype=float)[..., None]
        return np.sum(ndtr((at - v[:n]) / v[2 * n:]) * v[n:2 * n], axis=-1)

    def residual(v):
        return np.r_[0.3 * (net(v, x) - target),
                     net(v, points[:, 0]) - (points[:, 1] - base),
                     10 * (v[n:2 * n].sum() - (ceiling - base))]

    start = np.r_[np.linspace(points[0, 0] + 1, points[-1, 0] + 2, n),
                  np.full(n, (ceiling - base) / n), np.ones(n)]
    lower = np.r_[np.full(n, x[0] - 1), np.full(n, 0.001), np.full(n, 0.035)]
    upper = np.r_[np.full(n, x[-1] + 5), np.full(n, ceiling), np.full(n, 4)]
    result = least_squares(residual, start, bounds=(lower, upper), max_nfev=4000,
                           ftol=1e-12, xtol=1e-12, gtol=1e-12)
    if not result.success:
        sys.exit(f"The curve fit didn't converge: {result.message}")
    v = result.x
    v[n:2 * n] *= (ceiling - base) / v[n:2 * n].sum()
    order = np.argsort(v[:n])
    return v[:n][order], v[n:2 * n][order], v[2 * n:][order]


def mitchell(x):
    x = abs(x)
    if x < 1:
        return (7 * x**3 - 12 * x * x + 16 / 3) / 6
    if x < 2:
        return (-7 / 3 * x**3 + 12 * x * x - 20 * x + 32 / 3) / 6
    return 0.0


def midgray_spectrum(data, illuminant):
    """The spectrum spektrafilm reconstructs for an 18.4% gray lit by the illuminant.

    It looks the gray's chromaticity up in the hanatos2025 spectral upsampling
    table with a Mitchell filter, as the experimental branch samples it.
    """
    shape = colour.SpectralShape(380, 780, 5)
    cmfs = colour.MSDS_CMFS["CIE 1931 2 Degree Standard Observer"].copy().align(shape).values
    light = colour.SDS_ILLUMINANTS[illuminant].copy().align(shape).values
    white = np.sum(light[:, None] * cmfs, axis=0)
    xyz = colour.RGB_to_XYZ(np.full(3, MIDGRAY), colourspace="sRGB",
                            illuminant=white[:2] / white.sum(), chromatic_adaptation_transform="CAT16")
    xy = xyz[:2] / xyz.sum()
    tc = np.array([(1 - xy[0])**2, xy[1] / (1 - xy[0])])
    table = np.load(data / "luts/spectral_upsampling/hanatos2025_irradiance_xy_tc.npy").astype(float)
    position = tc * (table.shape[0] - 1)
    corner = np.floor(position).astype(int)
    spectrum, weights = np.zeros(len(WAVELENGTHS)), 0.0
    for i in range(-1, 3):
        for j in range(-1, 3):
            weight = mitchell(position[0] - corner[0] - i) * mitchell(position[1] - corner[1] - j)
            spectrum += weight * table[corner[0] + i, corner[1] + j]
            weights += weight
    return spectrum / weights * xyz.sum()


def make_profile(source, recipe, data):
    if recipe.get("channel_model") != "bw":
        sys.exit("Only black-and-white stocks (channel_model \"bw\") are supported so far")
    base, ceiling = recipe["base_density"], recipe["max_density"]
    curve_points = read_points(source / "density_curve.csv")
    sensitivity_points = read_points(source / "log_sensitivity.csv")

    centers, amplitudes, sigmas = fit_cdfs(curve_points, extended(curve_points, base, ceiling),
                                           base, ceiling, recipe.get("layers", 4))

    def total(at):
        return np.sum(ndtr((np.asarray(at)[..., None] - centers) / sigmas) * amplitudes, axis=-1) + base

    origin = brentq(lambda at: total(at) - base - recipe["midgray_density"], *curve_points[[0, -1], 0])
    error = np.abs(total(curve_points[:, 0]) - curve_points[:, 1])
    centers = centers - origin
    if error.max() > recipe["density_tolerance"]:
        sys.exit(f"The fitted curve is {error.max():.4f} D from a digitized point, "
                 f"over the recipe's density_tolerance of {recipe['density_tolerance']}")

    measured = (WAVELENGTHS >= sensitivity_points[0, 0]) & (WAVELENGTHS <= sensitivity_points[-1, 0])
    measured &= WAVELENGTHS <= recipe.get("sensitivity_last_nm", 780)
    sensitivity = np.zeros(len(WAVELENGTHS))
    sensitivity[measured] = 10**PchipInterpolator(*sensitivity_points.T)(WAVELENGTHS[measured])
    sensitivity /= midgray_spectrum(data, recipe["reference_illuminant"]) @ sensitivity

    layers = ndtr((LOG_EXPOSURE[:, None] - centers) / sigmas) * amplitudes
    info = dict(stock=recipe["stock"], name=recipe["name"], type="negative", support="film",
                stage="filming", use="still", antihalation="strong", target_print=recipe["target_print"],
                channel_model="bw", densitometer="diffuse_visual", log_sensitivity_density_over_min=1.0,
                reference_illuminant=recipe["reference_illuminant"], viewing_illuminant="D50")
    sheet = recipe["source"]
    metadata = dict(
        version="proof-datasheet-1",
        created=recipe.get("created", datetime.date.today().isoformat()),
        copyright="Prepared by the Proof project from the manufacturer's data sheet, whose rights stay with the manufacturer.",
        license="CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/",
        citation="Profile format and method from spektrafilm by Andrea Volpato, https://github.com/andreavolpato/spektrafilm, "
                 "as Negs applies it to black-and-white stocks, https://github.com/noahhaasis/negs.",
        datasource=f"{sheet['document']}; {sheet['url']}; SHA-256 {sheet['sha256']}. "
                   f"Made by scripts/film-datasheet.py from scripts/film-sources/{recipe['stock']} in Proof. "
                   + " ".join(recipe.get("assumptions", [])))
    profile_data = dict(
        wavelengths=WAVELENGTHS.tolist(),
        log_sensitivity=[[round(float(np.log10(s)), 10) if s > 0 else None] for s in sensitivity],
        channel_density=[[1.0]] * len(WAVELENGTHS),
        base_density=[[base]] * len(WAVELENGTHS),
        log_exposure=np.round(LOG_EXPOSURE, 10).tolist(),
        density_curves=np.round(layers.sum(axis=1)[:, None], 10).tolist(),
        development_time=[recipe["development_time"]],
        density_curves_model=dict(model_type="norm_cdfs", centers=[centers.tolist()],
                                  amplitudes=[amplitudes.tolist()], sigmas=[sigmas.tolist()]),
        density_curves_layers=np.round(layers[:, :, None], 10).tolist())
    report = dict(points=len(curve_points), max_point_error=float(error.max()),
                  source_exposure_at_midgray=float(origin),
                  measured_exposures=(curve_points[[0, -1], 0] - origin).tolist())
    return dict(metadata=metadata, info=info, data=profile_data), report


def printed_lightness(film, paper, stops):
    """Lightness of a gray ramp printed on the paper, from scene exposures in stops.

    The print exposure is set so the film's midgray prints at the paper's exposure
    zero, as spektrafilm's print normalization does, and the film is spectrally
    neutral, so the paper's spectral sensitivity cancels out.
    """
    def net(profile, at):
        d = profile["data"]
        return np.interp(at, d["log_exposure"], np.array(d["density_curves"])[:, 0])
    film_density = net(film, stops * np.log10(2)) - net(film, 0.0)
    reflectance = 10**-(net(paper, -film_density) + paper["data"]["base_density"][0][0])
    return colour.XYZ_to_Lab(np.stack([reflectance] * 3, axis=-1) * colour.xyY_to_XYZ([0.3127, 0.329, 1]))[:, 0]


def compare(made, shipped, paper, data, illuminant, measured):
    """Differences from another profile. Densities are compared over the exposures
    the sheet measured, since past them both profiles are continuations."""
    def log_sensitivity(profile):
        return np.array([np.nan if v[0] is None else v[0] for v in profile["data"]["log_sensitivity"]])

    a, b = log_sensitivity(made), log_sensitivity(shipped)
    both = np.isfinite(a) & np.isfinite(b)
    gray = midgray_spectrum(data, illuminant)
    span = np.linspace(*measured, 200)

    def net(profile):
        d = profile["data"]
        return np.interp(span, d["log_exposure"], np.array(d["density_curves"])[:, 0])
    result = dict(max_density_difference=float(np.abs(net(made) - net(shipped)).max()),
                  max_log_sensitivity_difference=float(np.abs(a[both] - b[both]).max()),
                  wavelengths_measured_in_one_only=int(np.sum(np.isfinite(a) != np.isfinite(b))),
                  midgray_exposure={name: float(gray @ np.nan_to_num(10**s)) for name, s in (("made", a), ("compared", b))})
    if paper:
        stops = np.arange(-5, 5.01, 1 / 3)
        difference = printed_lightness(made, paper, stops) - printed_lightness(shipped, paper, stops)
        result["max_printed_lightness_difference"] = float(np.abs(difference).max())
        result["printed_lightness_difference_by_stop"] = {f"{round(s):+d}": round(float(d), 3)
                                                          for s, d in zip(stops, difference) if abs(s - round(s)) < 1e-9}
    # The gates in docs/adding-film-stocks.md, step 5.
    result["passed"] = bool(result["max_density_difference"] <= 0.02
                            and abs(result["midgray_exposure"]["made"] - 1) <= 0.001
                            and result.get("max_printed_lightness_difference", 0) <= 1)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", type=Path, help="the stock's folder, with recipe.json and the CSVs")
    parser.add_argument("output", type=Path, help="where to write the profile")
    parser.add_argument("--data", type=Path, default=DEFAULT_DATA, help="spektrafilm's data folder")
    parser.add_argument("--compare", type=Path, help="a profile of the same stock to check against")
    parser.add_argument("--paper", type=Path, help="the paper profile to print the gray ramp on")
    args = parser.parse_args()

    recipe = json.loads((args.source / "recipe.json").read_text())
    profile, report = make_profile(args.source, recipe, args.data)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(profile, indent=2, allow_nan=False) + "\n")
    if args.compare:
        shipped = json.loads(args.compare.read_text())
        paper = json.loads(args.paper.read_text()) if args.paper else None
        report["comparison"] = compare(profile, shipped, paper, args.data, recipe["reference_illuminant"],
                                       report["measured_exposures"])
    print(json.dumps(report, indent=2))
    if args.compare and not report["comparison"]["passed"]:
        sys.exit(1)


if __name__ == "__main__":
    main()
