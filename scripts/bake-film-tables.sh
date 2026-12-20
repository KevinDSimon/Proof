#!/bin/zsh
# Bakes the film tables Proof ships in Sources/ProofKit/Films (decision 0065):
# each film stock printed on the paper its profile names as target_print (#393),
# simulated by spektrafilm at a pinned commit, as a 65-point 3D table from ACEScct
# to sRGB, then stored as half floats by scripts/film-table.py. scripts/film-bake.py
# adds the same simulation as three tables, with the stock's halation and grain
# (decision 0066).
#
# spektrafilm runs only here, in build/film-bake (git-ignored); the app uses
# the tables alone. Needs uv (https://github.com/astral-sh/uv) and network
# access the first time, to fetch spektrafilm and Python 3.13. Stocks spektrafilm
# doesn't have come from Negs at a pinned commit, converted for spektrafilm 0.3.4
# by scripts/film-negs-profile.py. Black-and-white stocks (#391) are baked with the
# grain commit, since spektrafilm 0.3.4 has no black-and-white pipeline, by
# scripts/film-bake-bw.py, and their tables are named with that commit; that script
# also bakes an expose table per black-and-white stock and color filter (#398). Slide
# films (#394) have no print: scripts/film-bake.py bakes them scanned, as spektrafilm's
# scan_film does, for the single table and the split.
#
# Usage: scripts/bake-film-tables.sh [film ...]
#   With films named, bakes only those; the licence notes are written either way.

set -euo pipefail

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
all_films=(kodak_portra_400 kodak_portra_160 kodak_ektar_100 kodak_gold_200 fujifilm_xtra_400
  kodak_portra_800 kodak_ultramax_400 fujifilm_pro_400h fujifilm_c200
  kodak_vision3_50d kodak_vision3_250d kodak_vision3_500t cinestill_800t
  ilford_hp5_plus ilford_delta_3200 fujifilm_acros_100_ii kodak_trix400_d76_8min ilford_fp4_plus
  kodak_tmax_100 kodak_tmax_400 kodak_tmax_p3200
  fujifilm_velvia_50 fujifilm_provia_100f kodak_ektachrome_100 kodak_kodachrome_64)
films=(${@:-$all_films})
# CineStill 800T, adapted from Fotufilm under CC BY-SA 4.0 (Negs' data/FOTUFILM_LICENSE.txt).
negs_commit=91bf26d
negs_films=(cinestill_800t ilford_hp5_plus ilford_delta_3200 fujifilm_acros_100_ii kodak_trix400_d76_8min
  ilford_fp4_plus kodak_tmax_100 fujifilm_velvia_50)
# Black-and-white, from Negs: Fotufilm's HP5 Plus, Delta 3200, Acros 100 II, FP4 Plus and T-MAX 100,
# and Negs' own Tri-X 400 from Kodak's data sheet; and Proof's own T-MAX 400 and P3200 from
# Kodak's data sheets (#596), made by scripts/film-datasheet.py from scripts/film-sources. All
# print on Negs' Ilford Multigrade RC Deluxe grade 2. Baked with spektrafilm at $grain_commit
# (scripts/film-bake-bw.py).
bw_films=(ilford_hp5_plus ilford_delta_3200 fujifilm_acros_100_ii kodak_trix400_d76_8min ilford_fp4_plus
  kodak_tmax_100 kodak_tmax_400 kodak_tmax_p3200)
datasheet_films=(kodak_tmax_400 kodak_tmax_p3200)
# Slide films, viewed themselves rather than printed (#394): Fujifilm Velvia 50 from Negs,
# adapted from Fotufilm, and spektrafilm's Provia 100F, Ektachrome 100 and Kodachrome 64.
# Negatives with a scan table (#575, decision 0094), which new choices of them take.
scanned_films=(kodak_portra_400 kodak_portra_160 kodak_ektar_100 kodak_gold_200 fujifilm_xtra_400
  kodak_portra_800 kodak_ultramax_400 fujifilm_pro_400h fujifilm_c200
  kodak_vision3_50d kodak_vision3_250d kodak_vision3_500t cinestill_800t
  ilford_hp5_plus ilford_delta_3200 fujifilm_acros_100_ii kodak_trix400_d76_8min ilford_fp4_plus
  kodak_tmax_100 kodak_tmax_400 kodak_tmax_p3200)
slide_films=(fujifilm_velvia_50 fujifilm_provia_100f kodak_ektachrome_100 kodak_kodachrome_64)
# A stock baked again at the same spektrafilm version gets a revision after a hyphen, and saved
# edits keep the tables they recorded. X-TRA 400 was first printed on Kodak Portra Endura; on
# its own paper it is 0.3.4-2 (FilmStock.currentVersion). Its 0.3.4 tables stay in the app as
# that first bake made them.
typeset -A revisions=(fujifilm_xtra_400 $version-2)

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
if [[ ! -d $work/negs ]]; then
  git clone --quiet https://github.com/noahhaasis/negs.git "$work/negs"
fi
git -C "$work/negs" fetch --quiet origin
git -C "$work/negs" checkout --quiet "$negs_commit"

if [[ ! -x $work/venv/bin/spektrafilm-lut ]]; then
  "$uv" venv --quiet -p 3.13 "$work/venv"
  "$uv" pip install --quiet -p "$work/venv/bin/python" "numpy~=2.4" "scipy~=1.17" "colour-science~=0.4.6" \
    "scikit-image~=0.26" "matplotlib~=3.10" "opt-einsum~=3.4.0" "numba~=0.64" "OpenImageIO~=3.1.11" \
    "pyfftw~=0.15.0" "rawpy~=0.26.1" "exiv2~=0.18.1" "lensfunpy~=1.18.0" "Pillow~=12.1" "markdown~=3.7"
  # --no-deps leaves out the Qt and napari interface, which baking doesn't use.
  "$uv" pip install --quiet -p "$work/venv/bin/python" --no-deps -e "$work/spektrafilm"
fi
# The grain commit in its own environment, for the black-and-white bake.
if [[ ! -x $work/venv-bw/bin/spektrafilm-lut ]]; then
  "$uv" venv --quiet -p 3.13 "$work/venv-bw"
  "$uv" pip install --quiet -p "$work/venv-bw/bin/python" "numpy~=2.4" "scipy~=1.17" "colour-science~=0.4.6" \
    "scikit-image~=0.26" "matplotlib~=3.10" "opt-einsum~=3.4.0" "numba~=0.64" "OpenImageIO~=3.1.11" \
    "pyfftw~=0.15.0" "rawpy~=0.26.1" "exiv2~=0.18.1" "lensfunpy~=1.18.0" "Pillow~=12.1" "markdown~=3.7"
  "$uv" pip install --quiet -p "$work/venv-bw/bin/python" --no-deps -e "$work/spektrafilm-grain"
fi

for film in $negs_films; do
  "$work/venv/bin/python" -I scripts/film-negs-profile.py "$film" "$work/negs" "$work/spektrafilm" "$work/spektrafilm-grain"
done
# Stocks made from data sheets go into the grain checkout as Negs' black-and-white stocks do,
# with the RMS granularity their recipe takes from the sheet. They print on the paper the loop
# above copies there.
grain_data=$work/spektrafilm-grain/src/spektrafilm/data
for film in $datasheet_films; do
  "$work/venv/bin/python" -I scripts/film-datasheet.py "scripts/film-sources/$film" "$work/datasheet/$film.json" \
    --data "$grain_data" >/dev/null
  cp "$work/datasheet/$film.json" "$grain_data/profiles/$film.json"
  if ! grep -qx "\[$film\]" "$grain_data/presets/grain.toml"; then
    rms=$("$work/venv/bin/python" -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["rms_granularity"])' \
      "scripts/film-sources/$film/recipe.json")
    printf '\n[%s]\nrms_granularity = [%s]\n' "$film" "$rms" >> "$grain_data/presets/grain.toml"
  fi
done

mkdir -p "$out"
for film in $films; do
  (( ${all_films[(Ie)$film]} )) || { echo "Unknown film $film" >&2; exit 64; }
  if (( ${bw_films[(Ie)$film]} )); then
    print=$("$work/venv/bin/python" -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["info"]["target_print"])' \
      "$work/spektrafilm-grain/src/spektrafilm/data/profiles/$film.json")
    bake=$work/bake/$film
    rm -rf "$bake"
    "$work/venv-bw/bin/spektrafilm-lut" build --film "$film" --print "$print" \
      --input acescct --output srgb --topology 1lut --resolution 65 --out "$bake"
    "$work/venv/bin/python" -I scripts/film-table.py "$bake"/*/lut_*.cube "$out/$film@$grain_commit.filmtable"
    "$work/venv-bw/bin/python" -I scripts/film-bake-bw.py "$film" "$print" "$grain_commit" "$out" "$work/split"
    if (( ${scanned_films[(Ie)$film]} )); then
      profile=$work/negs/data/profiles/$film.json
      (( ${datasheet_films[(Ie)$film]} )) && profile=$work/datasheet/$film.json
      "$work/venv/bin/python" -I scripts/film-scan.py "$film" "$grain_commit" "$profile" "$out"
    fi
    echo "Baked $film on $print"
    continue
  fi
  tables=${revisions[$film]:-$version}
  if (( ${slide_films[(Ie)$film]} )); then
    "$work/venv/bin/python" -I scripts/film-bake.py "$film" scan "$tables" "$out" "$work/split"
    "$work/venv/bin/python" -I scripts/film-grain.py "$film" "$out/$film@$tables.film.json" "$root/$work/spektrafilm-grain/src"
    echo "Baked $film, scanned"
    continue
  fi
  print=$("$work/venv/bin/python" -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["info"]["target_print"])' \
    "$work/spektrafilm/src/spektrafilm/data/profiles/$film.json")
  bake=$work/bake/$film
  rm -rf "$bake"
  "$work/venv/bin/spektrafilm-lut" build --film "$film" --print "$print" \
    --input acescct --output srgb --topology 1lut --resolution 65 --out "$bake"
  "$work/venv/bin/python" -I scripts/film-table.py "$bake"/*/lut_*.cube "$out/$film@$tables.filmtable"
  # The same simulation split at the film's exposure and density, with the stock's halation
  # and grain, for the film's own halation and grain (decision 0066).
  "$work/venv/bin/python" -I scripts/film-bake.py "$film" "$print" "$tables" "$out" "$work/split"
  "$work/venv/bin/python" -I scripts/film-grain.py "$film" "$out/$film@$tables.film.json" "$root/$work/spektrafilm-grain/src"
  # The scan in place of the print, from the tables just baked (decision 0094).
  if (( ${scanned_films[(Ie)$film]} )); then
    "$work/venv/bin/python" -I scripts/film-scan.py "$film" "$tables" \
      "$work/spektrafilm/src/spektrafilm/data/profiles/$film.json" "$out"
  fi
  echo "Baked $film on $print"
done
cp "$work/spektrafilm/SPEKTRAFILM_LICENSE.txt" "$out/SPEKTRAFILM_LICENSE.txt"
cp "$work/negs/data/FOTUFILM_LICENSE.txt" "$out/FOTUFILM_LICENSE.txt"
# The licences ask for changes to their LUTs and profiles to be described in a CHANGELOG.txt beside them.
cat > "$out/CHANGELOG.txt" <<EOF
Derived from spektrafilm by Andrea Volpato
https://github.com/andreavolpato/spektrafilm
Licensed CC BY-SA 4.0 (SPEKTRAFILM_LICENSE.txt)
Modified by the Proof project.

Each <film>@<version>.filmtable is a spektrafilm LUT built with that spektrafilm
version (version $version is commit $commit) using
  spektrafilm-lut build --film <name> --print <paper> --input acescct --output srgb --topology 1lut --resolution 65
for the film named in its file name, printed on the paper its profile names as
target_print: Kodak Portra Endura (kodak_portra_endura) for the Kodak still stocks
and CineStill 800T, Fujifilm Crystal Archive Type II (fujifilm_crystal_archive_typeii)
for the Fujifilm stocks, and Kodak 2383 print film (kodak_2383) for Kodak Vision3.
A version with a revision after a hyphen, as $version-2, is the same spektrafilm
version baked again: fujifilm_xtra_400@$version was printed on Kodak Portra Endura,
and fujifilm_xtra_400@$version-2 on its target_print paper. The only change is the
file format: the .cube's values are stored as little-endian half floats after a
short header (see scripts/film-table.py in the Proof repository). Rounding to half
floats changes each value by at most 0.0005.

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

cinestill_800t@<version>.* are baked the same way from the CineStill 800T profile
in Negs (https://github.com/noahhaasis/negs, commit $negs_commit,
data/profiles/cinestill_800t.json), adapted by Noah Haasis from the Fotufilm film
profiles by MUAStudio Inc. (Fotufilm, https://fotufilm.com) and licensed CC BY-SA
4.0 (FOTUFILM_LICENSE.txt). Modified by the Proof project: scripts/film-negs-profile.py
converts the profile to spektrafilm $version's format, leaving out the fields that
version has no place for, naming its Gaussian curve model "cdfs" as that version
does, and adding "midscale_neutral_density" as zeros, which spektrafilm $version
reads only for its plots. Its neutral print filters and its grain come from Negs'
data/filters/neutral_print_filters.json and data/presets/grain.toml at the same
commit.

fujifilm_velvia_50, fujifilm_provia_100f, kodak_ektachrome_100 and kodak_kodachrome_64
are slide films, which have no print: each is baked with spektrafilm's scan_film setting,
which scans the film's own densities under its viewing illuminant, set on each pipeline
by scripts/film-bake.py since spektrafilm-lut has no option for it. Their third split
table runs from the film's density to sRGB; the paper the command names is unused. Their
single table is that scanned simulation at 65 points, stored as half floats.
fujifilm_velvia_50 is from Negs at the same commit (data/profiles/fujifilm_velvia_50.json),
adapted by Noah Haasis from the Fotufilm film profiles by MUAStudio Inc. (CC BY-SA 4.0,
FOTUFILM_LICENSE.txt), converted by scripts/film-negs-profile.py as CineStill 800T's is,
with no print filters, and with its grain from Negs' data/presets/grain.toml.

<film>@<version>.scan.filmtable, for every negative (each film but the slides), takes
the print table's place for a scanned negative. It is not spektrafilm's output: the Proof
project's scripts/film-scan.py computes it from the stock's expose and develop tables and
the dye and base spectra in its profile, reading the negative through three status M
bands, removing the film base and inverting each channel so a mid gray is neutral, with
a highlight shoulder of its own, then giving each density the hue and relative chroma
that the stock's print table gives it (docs/decisions/0094-scanned-negatives.md).

The black-and-white stocks are from the same Negs commit: ilford_hp5_plus,
ilford_delta_3200, fujifilm_acros_100_ii, ilford_fp4_plus and kodak_tmax_100, adapted by
Noah Haasis from the Fotufilm film profiles by MUAStudio Inc. (CC BY-SA 4.0, FOTUFILM_LICENSE.txt), and
kodak_trix400_d76_8min, Tri-X 400 developed in D-76 for 8 minutes, made for Negs from
Kodak's data sheet F-4017 and marked experimental there. Each prints on Negs'
ilford_mgrc_deluxe_grade2, Ilford Multigrade RC Deluxe grade 2, the paper its profile
names as target_print, made for Negs from Ilford's data sheet. Negs licenses its
Tri-X 400 and Multigrade profiles CC BY-SA 4.0 (data/CHANGELOG.txt and
data/profile-sources/bw-expansion/README.md at that commit). kodak_tmax_400 and
kodak_tmax_p3200 are the Proof project's own, made by scripts/film-datasheet.py in the
Proof repository from Kodak Alaris's data sheets, F-4043 (revised February 2016) for
T-MAX 400 and F-4001 (revised July 2018) for T-MAX P3200, whose URLs and SHA-256 are in
each profile's metadata and scripts/film-sources/<film>/recipe.json; they are licensed
CC BY-SA 4.0 and print on the same paper. spektrafilm $version has no black-and-white pipeline, so they are
baked with spektrafilm at commit $grain_commit, and their tables are named
<film>@$grain_commit. Each <film>@$grain_commit.filmtable is
  spektrafilm-lut build --film <name> --print ilford_mgrc_deluxe_grade2 --input acescct --output srgb --topology 1lut --resolution 65
stored as half floats. That commit's 3-table bake can't carry the film's one channel, so
scripts/film-bake-bw.py runs the same simulation at the same points and writes each
split table with that channel in all three, the develop and print tables acting on each
channel alone; the log exposure wire leaves out zero exposures as above.
<film>@$grain_commit.film.json holds the wires, and the halation and grain spektrafilm
sets at that commit, each first-channel value repeated in all three, as spektrafilm
reads one channel's settings for a black-and-white film. Modified by the Proof project:
scripts/film-negs-profile.py keeps only the development time each profile names as
default_development_time (HP5 Plus 6.5 minutes in Ilfotec HC 1+31, Delta 3200 9
minutes in DD-X 1+4, Acros 100 II 7 minutes in D-76, FP4 Plus 8 minutes in Ilfotec HC
1+31, T-MAX 100 6 minutes in D-76), since spektrafilm at that commit
doesn't read that field and would take the middle time; the profiles have four grain
sublayers where spektrafilm's grain settings give three sizes, and as in Negs' engine
the fourth takes the finest. Their grain is Negs' data/presets/grain.toml at the same
commit: the RMS granularity per stock, with spektrafilm's black-and-white defaults for
the rest. Ilford publishes no RMS granularity for FP4 Plus; Negs' figure for it, 10,
is that of Kodak Plus-X 125, the nearest Kodak film that publishes one. T-MAX 400 (8
minutes in D-76) and T-MAX P3200 (12 minutes in T-MAX Developer, its time for EI 3200)
each have one development time, and their grain is the RMS granularity their data sheet
gives, 10 and 18, which scripts/bake-film-tables.sh adds to the grain settings.

Each <film>@$grain_commit.<filter>.expose.filmtable is the expose table of the same
black-and-white simulation with a color taking filter on the lens, spektrafilm's
camera.color_filter at that commit, for its five Hoya filters: hoya_x1 (X1, green),
hoya_x0 (X0, yellow-green), hoya_y2 (Y2, yellow), hoya_ya3 (YA3, orange) and hoya_r1
(R1, red), whose transmittances are spektrafilm's data/filters/colored/hoya/*.csv.
Modified by the Proof project: scripts/film-bake-bw.py sets the exposure compensation
that brings middle gray to the log exposure it has without the filter, since the LUT
bake turns auto exposure off, and codes the table on the unfiltered film's log exposure
wire, so it shares that film's develop and print tables.
EOF
