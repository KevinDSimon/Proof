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
    target_print paper, so a mid gray prints neutral. A slide film (#394) has no
    target_print, since it is viewed or scanned itself, and needs none.
  - the grain checkout: the profile as Negs ships it, and its grain section from
    Negs' presets/grain.toml, for scripts/film-grain.py.

A black-and-white profile (channel_model "bw", #391) is baked from the grain checkout
alone, since spektrafilm 0.3.4 has no black-and-white pipeline. Into that checkout go the
profile with its development-time family reduced to the one time Negs names as
"default_development_time" (or its only time), which spektrafilm's commit doesn't read and
would otherwise replace with the middle time, a push for HP5 Plus; the paper it names as
target_print, as Negs ships it; and its grain section. Black-and-white papers need no
neutral print filters.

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
    match = re.search(rf"^\[{re.escape(film)}\]\n(?:(?!\[)\S.*\n?)*", toml, re.MULTILINE)
    if not match:
        sys.exit(f"{film}: no grain section in Negs' presets/grain.toml")
    return match.group(0).rstrip() + "\n"


def one_development_time(profile):
    """The profile with only its default development time, as a one-member family."""
    profile = json.loads(json.dumps(profile))
    data = profile["data"]
    times = data.get("development_time") or []
    default = data.pop("default_development_time", None)
    profile["metadata"].pop("estimated_development_times", None)
    if len(times) > 1:
        if default not in times:
            sys.exit(f"{profile['info']['stock']}: no default development time among {times}")
        i = times.index(default)
        data["density_curves"] = [row[i:i + 1] for row in data["density_curves"]]
        data["density_curves_layers"] = [[layer[i:i + 1] for layer in row] for row in data["density_curves_layers"]]
        data["base_density"] = [row[i:i + 1] for row in data["base_density"]]
        model = data["density_curves_model"]
        for key in ("centers", "amplitudes", "sigmas", "alphas"):
            if model.get(key) is not None:
                model[key] = model[key][i:i + 1]
        data["development_time"] = times[i:i + 1]
    return profile


def add_grain_section(negs, grain_data, film):
    with open(os.path.join(negs, "data", "presets", "grain.toml")) as f:
        section = grain_section(f.read(), film)
    path = os.path.join(grain_data, "presets", "grain.toml")
    with open(path) as f:
        toml = f.read()
    if not re.search(rf"^\[{re.escape(film)}\]$", toml, re.MULTILINE):
        with open(path, "a") as f:
            f.write("\n" + section)


def main(film, negs, spektrafilm, grain):
    with open(os.path.join(negs, "data", "profiles", f"{film}.json")) as f:
        profile = json.load(f)
    paper = profile["info"]["target_print"]
    grain_data = os.path.join(grain, "src", "spektrafilm", "data")
    if profile["info"].get("channel_model") == "bw":
        with open(os.path.join(grain_data, "profiles", f"{film}.json"), "w") as f:
            json.dump(one_development_time(profile), f)
        with open(os.path.join(negs, "data", "profiles", f"{paper}.json")) as f:
            paper_profile = json.load(f)
        with open(os.path.join(grain_data, "profiles", f"{paper}.json"), "w") as f:
            json.dump(one_development_time(paper_profile), f)
        add_grain_section(negs, grain_data, film)
        return

    data = os.path.join(spektrafilm, "src", "spektrafilm", "data")
    with open(os.path.join(data, "profiles", f"{film}.json"), "w") as f:
        json.dump(converted(profile), f)

    if paper is not None:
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

    with open(os.path.join(grain_data, "profiles", f"{film}.json"), "w") as f:
        json.dump(profile, f)
    add_grain_section(negs, grain_data, film)


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
