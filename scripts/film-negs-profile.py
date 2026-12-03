"""Adds a stock from Negs to the spektrafilm checkouts the film bake runs (#393).

Negs (https://github.com/noahhaasis/negs) ships film profiles spektrafilm doesn't
have, such as CineStill 800T, adapted from Fotufilm under CC BY-SA 4.0. They are in
the profile format of spektrafilm's experimental branch, which spektrafilm 0.3.4,
the version the tables are baked with, doesn't read. This writes, into the
checkouts in build/film-bake:

  - the 0.3.4 checkout: the profile in 0.3.4's format, with fields 0.3.4 has no
    place for left out ("approximate", "manufacturer_data", "development_time",
    the curve model's empty "alphas"), its Gaussian curve model named "cdfs" as
    0.3.4 names it, and "midscale_neutral_density", which 0.3.4 requires but reads
    only for its plots, as zeros. The bake reads the profile's sampled curves and
    spectra, which are unchanged.
  - the 0.3.4 checkout: Negs' neutral print filters for the stock on its
    target_print paper, so a mid gray prints neutral.
  - the grain checkout: the profile as Negs ships it, and its grain section from
    Negs' presets/grain.toml, for scripts/film-grain.py.

Usage: python -I scripts/film-negs-profile.py FILM NEGS_DIR SPEKTRAFILM_DIR GRAIN_DIR
"""

import dataclasses
import json
import os
import re
import sys

from spektrafilm.profiles.io import DensityCurvesModel, ProfileData, ProfileMetadata


def fields(cls):
    return {f.name for f in dataclasses.fields(cls)}


def converted(profile):
    profile = json.loads(json.dumps(profile))
    profile["metadata"] = {k: v for k, v in profile["metadata"].items() if k in fields(ProfileMetadata)}
    data = {k: v for k, v in profile["data"].items() if k in fields(ProfileData)}
    model = data["density_curves_model"]
    if model["model_type"] != "norm_cdfs" or model.get("alphas") is not None:
        sys.exit(f"{profile['info']['stock']}: curve model {model['model_type']} has no 0.3.4 equivalent")
    model["model_type"] = "cdfs"
    data["density_curves_model"] = {k: v for k, v in model.items() if k in fields(DensityCurvesModel)}
    data.setdefault("midscale_neutral_density", [0.0] * len(data["wavelengths"]))
    profile["data"] = data
    return profile


def grain_section(toml, film):
    match = re.search(rf"^\[{re.escape(film)}\]\n(?:(?!\[).*\n?)*", toml, re.MULTILINE)
    if not match:
        sys.exit(f"{film}: no grain section in Negs' presets/grain.toml")
    return match.group(0).rstrip() + "\n"


def main(film, negs, spektrafilm, grain):
    with open(os.path.join(negs, "data", "profiles", f"{film}.json")) as f:
        profile = json.load(f)
    paper = profile["info"]["target_print"]
    data = os.path.join(spektrafilm, "src", "spektrafilm", "data")
    with open(os.path.join(data, "profiles", f"{film}.json"), "w") as f:
        json.dump(converted(profile), f)

    with open(os.path.join(negs, "data", "filters", "neutral_print_filters.json")) as f:
        negs_filters = json.load(f)
    path = os.path.join(data, "filters", "neutral_print_filters.json")
    with open(path) as f:
        filters = json.load(f)
    for illuminant, films in negs_filters[paper].items():
        if film in films:
            filters[paper].setdefault(illuminant, {})[film] = films[film]
    with open(path, "w") as f:
        json.dump(filters, f, indent=4)

    grain_data = os.path.join(grain, "src", "spektrafilm", "data")
    with open(os.path.join(grain_data, "profiles", f"{film}.json"), "w") as f:
        json.dump(profile, f)
    with open(os.path.join(negs, "data", "presets", "grain.toml")) as f:
        section = grain_section(f.read(), film)
    path = os.path.join(grain_data, "presets", "grain.toml")
    with open(path) as f:
        toml = f.read()
    if not re.search(rf"^\[{re.escape(film)}\]$", toml, re.MULTILINE):
        with open(path, "a") as f:
            f.write("\n" + section)


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
