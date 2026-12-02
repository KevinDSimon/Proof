#!/bin/zsh
# Bakes the film tables Proof ships in Sources/ProofKit/Films (decision 0065):
# each film stock printed on its default paper, simulated by spektrafilm at a
# pinned commit, as a 65-point 3D table from ACEScct to sRGB, then stored as
# half floats by scripts/film-table.py. scripts/film-bake.py adds the same
# simulation as three tables, with the stock's halation and grain (decision 0066).
#
# spektrafilm runs only here, in build/film-bake (git-ignored); the app uses
# the tables alone. Needs uv (https://github.com/astral-sh/uv) and network
# access the first time, to fetch spektrafilm and Python 3.13.
#
# Usage: scripts/bake-film-tables.sh

set -euo pipefail

if (( $# > 0 )); then
  echo "Usage: scripts/bake-film-tables.sh" >&2
  exit 64
fi

root=${0:A:h:h}
cd "$root"

# spektrafilm 0.3.4. A newer commit can shift a stock's colors, and saved edits
# render with the version they recorded, so a new commit gets a new version:
# its tables are added beside the old ones, which stay, and Film.currentVersion
# in Sources/ProofKit/FilmStage.swift moves to it (decision 0065).
commit=3bb2c2d
version=0.3.4
# Each stock's own grain comes from a later commit on spektrafilm's experimental
# branch, run for the grain alone (scripts/film-grain.py); the tables stay at $commit.
grain_commit=28bf883
print=kodak_portra_endura
films=(kodak_portra_400 kodak_portra_160 kodak_ektar_100 kodak_gold_200 fujifilm_xtra_400)

work=build/film-bake
out=Sources/ProofKit/Films
uv=${UV:-uv}
command -v "$uv" >/dev/null || { echo "uv not found; install it or set UV" >&2; exit 69; }

mkdir -p "$work"
if [[ ! -d $work/spektrafilm ]]; then
  git clone --quiet https://github.com/andreavolpato/spektrafilm.git "$work/spektrafilm"
fi
git -C "$work/spektrafilm" fetch --quiet origin
git -C "$work/spektrafilm" checkout --quiet "$commit"
if [[ ! -d $work/spektrafilm-grain ]]; then
  git -C "$work/spektrafilm" worktree add --quiet --detach "../spektrafilm-grain" "$grain_commit"
fi
git -C "$work/spektrafilm-grain" checkout --quiet "$grain_commit"

if [[ ! -x $work/venv/bin/spektrafilm-lut ]]; then
  "$uv" venv --quiet -p 3.13 "$work/venv"
  "$uv" pip install --quiet -p "$work/venv/bin/python" "numpy~=2.4" "scipy~=1.17" "colour-science~=0.4.6" \
    "scikit-image~=0.26" "matplotlib~=3.10" "opt-einsum~=3.4.0" "numba~=0.64" "OpenImageIO~=3.1.11" \
    "pyfftw~=0.15.0" "rawpy~=0.26.1" "exiv2~=0.18.1" "lensfunpy~=1.18.0" "Pillow~=12.1" "markdown~=3.7"
  # --no-deps leaves out the Qt and napari interface, which baking doesn't use.
  "$uv" pip install --quiet -p "$work/venv/bin/python" --no-deps -e "$work/spektrafilm"
fi

mkdir -p "$out"
for film in $films; do
  bake=$work/bake/$film
  rm -rf "$bake"
  "$work/venv/bin/spektrafilm-lut" build --film "$film" --print "$print" \
    --input acescct --output srgb --topology 1lut --resolution 65 --out "$bake"
  "$work/venv/bin/python" -I scripts/film-table.py "$bake"/*/lut_*.cube "$out/$film@$version.filmtable"
  # The same simulation split at the film's exposure and density, with the stock's halation
  # and grain, for the film's own halation and grain (decision 0066).
  "$work/venv/bin/python" -I scripts/film-bake.py "$film" "$print" "$version" "$out" "$work/split"
  "$work/venv/bin/python" -I scripts/film-grain.py "$film" "$out/$film@$version.film.json" "$root/$work/spektrafilm-grain/src"
  echo "Baked $film"
done
cp "$work/spektrafilm/SPEKTRAFILM_LICENSE.txt" "$out/SPEKTRAFILM_LICENSE.txt"
# The licence asks for changes to its LUTs to be described in a CHANGELOG.txt beside it.
cat > "$out/CHANGELOG.txt" <<EOF
Derived from spektrafilm by Andrea Volpato
https://github.com/andreavolpato/spektrafilm
Licensed CC BY-SA 4.0 (SPEKTRAFILM_LICENSE.txt)
Modified by the Proof project.

Each <film>@<version>.filmtable is a spektrafilm LUT built with that spektrafilm
version (version $version is commit $commit) using
  spektrafilm-lut build --film <name> --print $print --input acescct --output srgb --topology 1lut --resolution 65
for the film named in its file name. The only change is the file format: the
.cube's values are stored as little-endian half floats after a short header
(see scripts/film-table.py in the Proof repository). Rounding to half floats
changes each value by at most 0.0005.

Each <film>@<version>.<expose|develop|print>.filmtable is one table of the same
simulation built with --topology 3lut (expose at 33 points, the others at 65)
and stored the same way, with one change made by scripts/film-bake.py: the log
exposure wire between the first two tables leaves out zero exposures, so it
spans the exposures the film records. <film>@<version>.film.json holds the
wires between the tables and the stock's halation and grain parameters as
spektrafilm sets them. Its "stockGrain" is the stock's own grain from spektrafilm's
experimental branch, commit $grain_commit: the RMS granularity per stock from its
data/presets/grain.toml, with the grain size and texture its model/grain.py derives
from it, written by scripts/film-grain.py.
EOF
