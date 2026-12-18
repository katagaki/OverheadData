# OverheadData

Timetable and badge data for [Overhead](https://github.com/katagaki/Overhead).

## Editing

Edit `Lines/<Line>/Line.json`, bump `VERSION` to name the release, then:

```sh
./Scripts/format-data.swift    # house style: sorted keys, scalar arrays on one line
./Scripts/make-catalog.swift   # regenerate the catalog
./Scripts/validate.swift       # decode everything against the app's models
```

`validate.swift` compiles the app's real models, so it needs an `Overhead`
checkout beside this one (or `OVERHEAD_REPO` pointing at it). CI runs all three
on every push, so a file the app could not read fails there rather than on a
phone.

## How the app reads it

`catalog.json` is fetched with a conditional GET, so an unchanged check costs a
304 and no body. Lines download individually and are verified against their
`sha256` in the catalog — which is also what decides staleness, not `VERSION`.
The corpus is ~1.2 MB gzipped, the catalog ~86 KB.

## Schema changes

`schemaVersion` in `catalog.json` is the contract between the data and the app.

**Additive changes need no bump** — a new optional key, badge style, or segment
is ignored by older builds. Every field added since v1 is optional for this
reason.

**Breaking changes** — a renamed, removed, or redefined key — bump it, and in
the same release freeze the last compatible generation under `legacy/v<old>/`:
`catalog.json` (with `"dataPath": "legacy/v<old>/"`) plus the `Lines/` and
`BadgeStyles/` trees as they stood.

An old build then sees a schema it cannot read, pins itself to that legacy
catalog, shows 「アプリの更新が必要です」, and goes on working with frozen data
instead of silently rotting. New builds read the root catalog and never look at
`legacy/`.

## Scheduled train lengths

Optional `runCarCounts` keys are `calendar|A-or-D|origin station ID|HH:mm`, using
the first listed stop and service-day clock (including times after 24:00).
A single value like `[15]` applies to the whole run. Otherwise include one
value per segment in travel order, including segments through skipped stations.
For example, `[10,10,15]` means five cars join at the third station.
Omit uncertain runs. The field can also be supplied by a schedule revision.
A new timetable clears previous lengths unless it supplies replacements.

## Search ordering by ridership

`Ridership.json` supplies optional catalog metadata for sorting. These annual
passenger figures and **estimates** are only suitable for ordering. Company
totals cover the whole operator, including routes outside this catalog.
New IDs without entries follow ranked items.

* Source: Japan's Ministry of Land, Infrastructure, Transport and Tourism
  [FY2024 Railway Statistics](https://www.mlit.go.jp/tetudo/tetudo_tk1_000077.html).
  Use operator and individual line totals where reported. Include former
  Shin-Keisei under Keisei. Treat single-line operators as one service.
* Adapted from MLIT [National Land Numerical Information, station passenger
  counts (S12), FY2024](https://nlftp.mlit.go.jp/ksj/gml/datalist/KsjTmplt-S12-2024.html)
  under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  Match nonduplicate station counts by operator and name. Divide shared
  stations by scheduled calls and allocate grouped line totals by these
  weights. For JR services halve daily entries plus exits and multiply by
  365. Unreported stops and shared corridors can bias these estimates.
  For Oga and Kesennuma use annual full-route equivalents from JR passenger
  density. For the Okawa and Umi-Shibaura branches use their fractions of
  Tsurumi scheduled runs times the same measure for the whole Tsurumi line.
* Ropeways use [Hakone town statistics](https://www.town.hakone.kanagawa.jp/www/contents/1775194714602/simple/r7_9.pdf#page=6)
  and an older, rounded estimate from [Tsukuba City](https://www.city.tsukuba.lg.jp/material/files/group/15/barihuri_kaigisiryou2.pdf#page=10).
