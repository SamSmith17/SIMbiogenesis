# Credits & Attribution

SIMbiogenesis is an **open-source project built on open tools, open data, and
open hardware**. This document is the running ledger of everything we depend on,
port, bundle, or redistribute — who made it, under what license, and what that
license asks of us in return.

**Why this exists:** giving proper credit is the whole social contract of open
source. As we pull in more open hardware (OpenSCAD parts, GLBs, PBR sets), more
open data (weather, imagery, elevation), and more open code, the attribution
obligations pile up quietly. This ledger keeps them in one place so that (a) we
never ship something without crediting its author, and (b) we can later render a
real in-game **Credits** screen straight from this data.

> **Two artifacts, one system.** This file (`CREDITS.md`) is the human-readable
> ledger you edit as you add things. [`credits/credits.json`](credits/credits.json)
> is the machine-readable mirror that a future in-game credits screen and license
> checks read from. **When you add an entry here, add the matching JSON object**
> (or ask Claude to keep them in sync). Full license texts live in
> [`credits/licenses/`](credits/licenses/).

---

## How to add an entry

When you bring in anything third-party — a `.scad` part, a model, a texture, a
data source, a code snippet, a font, a tool — add a row to the right section
below **and** a matching object in `credits/credits.json`. Copy this template:

```markdown
- **<Name>** — <what it is / how we use it>
  - Author: <name or handle>
  - Source: <URL>
  - License: <SPDX id, e.g. CC-BY-4.0>  ·  Added: <YYYY-MM-DD>
  - Attribution required: <yes/no>  ·  Share-alike: <yes/no>  ·  Commercial OK: <yes/no>
  - Notes: <required attribution string, modifications made, local path, etc.>
  - Status: verified | pending-verification
```

**Rules of thumb**
- **Never invent an author or license.** If you don't know it yet, set
  `Status: pending-verification` and record where to look (e.g. the Thingiverse
  thing URL). An honest "unknown, need to check" beats a wrong credit.
- **Record modifications.** Most copyleft/attribution licenses require noting if
  you changed the work. If we tweak a `.scad` file or retexture a model, say so.
- **Keep the license text.** For anything with real obligations (GPL, CC-BY-SA,
  MPL…), drop the full license file into `credits/licenses/<SPDX-ID>.txt` and
  reference it. Verbatim license text is meant to be redistributed.
- **Attribution strings are provider-specific.** Data providers (imagery,
  elevation, maps) often mandate an exact credit line — capture it verbatim in
  Notes, don't paraphrase.

### License quick reference

| SPDX ID | Attribution? | Share-alike? | Commercial? | Gotcha |
|---|---|---|---|---|
| `MIT` / `BSD` / `Apache-2.0` | yes (keep notice) | no | yes | Keep the copyright + license notice |
| `CC0-1.0` / Public Domain | no (nice to) | no | yes | No obligations, credit is courtesy |
| `CC-BY-4.0` | **yes** | no | yes | Must credit author + indicate changes |
| `CC-BY-SA-4.0` | **yes** | **yes** | yes | Derivatives must share alike |
| `CC-BY-NC-*` | **yes** | varies | **NO** | Non-commercial only — flag for review |
| `CC-BY-ND-*` | **yes** | n/a | yes | **No derivatives** — can't modify/parametrize |
| `GPL-2.0` / `GPL-3.0` | yes | **yes (strong)** | yes | Linking pulls code under GPL; bundling a separate binary = mere aggregation |
| `ODbL-1.0` | **yes** | **yes** | yes | Data (OSM); credit "© OpenStreetMap contributors" |

> ⚠️ **`-NC` (non-commercial) and `-ND` (no-derivatives) are red flags for this
> project.** NC conflicts with anyone selling a fork; ND forbids parametrizing or
> modifying — which is exactly what the OpenSCAD hardware store does. Route those
> through a licensing review before bundling. Record them here regardless so we
> know what to exclude.

---

## Tools & bundled binaries

External executables we ship with or shell out to.

- **OpenSCAD** — headless CAD kernel; we shell out to it to render parametric
  `.scad` parts into STL in-game (see `PARAMETRIC_STORE_PLAN.md`).
  - Author: The OpenSCAD developers / Marius Kintel et al.
  - Source: https://openscad.org · https://github.com/openscad/openscad
  - License: `GPL-2.0-or-later` · Added: _pending (not yet bundled)_
  - Attribution required: yes · Share-alike: yes (on OpenSCAD's own code) · Commercial OK: yes
  - Notes: We invoke an **unmodified, separately-distributed binary** via CLI
    (`openscad -o out.stl in.scad -D var=val`). This is "mere aggregation," not
    linking, so it does not pull our MIT code under GPL — but we must ship
    OpenSCAD's license text and offer/point to its source. Put the license in
    `credits/licenses/GPL-2.0.txt` when bundled.
  - Status: pending-verification (confirm exact bundled version + license file)

- **FFmpeg** — used for Climelapse MP4 export (invoked from PATH, not bundled).
  - Author: The FFmpeg developers
  - Source: https://ffmpeg.org
  - License: `LGPL-2.1-or-later` / `GPL` depending on build · Added: (already used)
  - Attribution required: yes · Share-alike: on FFmpeg's code · Commercial OK: yes
  - Notes: Currently expected on the user's PATH (not redistributed by us), so no
    bundling obligation today. Revisit if we ever ship an FFmpeg binary.
  - Status: pending-verification

## Engine & addons

- **Godot Engine** (4.7, Forward+) — the game engine.
  - Author: Juan Linietsky, Ariel Manzur, and the Godot community
  - Source: https://godotengine.org
  - License: `MIT` · Added: (project foundation)
  - Attribution required: yes (keep notice) · Share-alike: no · Commercial OK: yes
  - Status: verified

- **CameraServerExtension** (`addons/CameraServerExtension/`) — OBS virtual camera.
  - Author: Jason Kuo (`Copyright (c) 2024-present`)
  - Source: (addon README) · License: `MIT` · Added: (in-tree)
  - Attribution required: yes · Share-alike: no · Commercial OK: yes
  - Status: verified (license file present in addon)

- **SpaceMouse editor addon** (`addons/spacemouse_editor/`) — 3D mouse editor nav.
  - Author: **project author (first-party — own repo)**
  - Source: (own repo) · License: `MIT` · Added: (in-tree)
  - Attribution required: n/a (our own work) · Share-alike: no · Commercial OK: yes
  - Notes: Our own addon; no third-party attribution owed. The `Copyright (c) 2026`
    LICENSE has no holder name — worth adding one for cleanliness, but nothing is
    owed to anyone else.
  - Status: verified

## Ported / adapted code

Code translated or adapted from another project. When the source is third-party,
attribution follows the *source's* license even though the reimplementation is
our own. When the source is our own work, nothing external is owed — recorded here
only for provenance/completeness.

- **LinkageLab** — the scissor-linkage designer (`core/linkage/`) is a native
  Godot port of the LinkageLab three.js web app; solver math is pinned 1:1 to its
  reference.
  - Author: **project author (first-party — both the web app and this port are
    our own repos)**
  - Source: (own repo) · License: same as this project (`MIT`) · Added: (in-tree)
  - Attribution required: n/a (our own work) · Share-alike: no · Commercial OK: yes
  - Notes: The upstream three.js app is also ours, so there is no external
    attribution debt for the port. Kept here for provenance. The part library
    under `core/linkage/hardware/` is the web app's own `hardware/*.json`
    copied verbatim (first-party data).
  - Status: verified

- **`linkage-unistrut-trolley-bracket`** — the U-bracket mesh used by the
  Linkage Lab hardware detail editor (`assets/linkage/unistrut_trolley_bracket.glb`).
  - Author: **project author (first-party)** · Source: (LinkageLab repo root,
    `Unistrut Trolley Bracket.glb`)
  - License: same as this project (`MIT`) · Added: 2026-08-04 · Modifications:
    none (merged/re-oriented at load time only)
  - Attribution required: n/a (our own work) · Share-alike: no · Commercial OK: yes
  - Notes: Modelled first-party by the project author (confirmed 2026-08-04) —
    it depicts a commercial Unistrut trolley, but the mesh itself is original
    work, so no external license attaches. Still optional at runtime:
    `LinkageHwParts.bracket_mesh()` falls back to a parametric U-channel when
    the file is absent.
  - Status: verified

## Inspiration & methods

Ideas, techniques and teaching that shaped a feature, where nothing of the
source's is copied or redistributed. Owed: a thank-you and a pointer back.

- **`inspiration-nighthawkinlight-cpc`** — the compound parabolic trough
  profiles in the solar concentrator designer (`core/csplab/csplab_cpc.gd`):
  the "W"-shaped trough round a pipe and the flat-absorber trough, drawn the
  way his video draws them with a string and a speed square.
  - Author: **Ben, NightHawkInLight** (YouTube)
  - Source: https://www.youtube.com/watch?v=8zlAI32MSsQ
  - License: n/a (inspiration only — no footage, drawings or text are used)  ·  Added: 2026-11-03
  - Attribution required: no (credited as thanks)  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: His string method was turned into its closed forms — the involute
    + parabola round a tube (Rabl 1976) and the tilted-parabola flat CPC
    (Welford & Winston 1989) — and his 20–40° acceptance rule of thumb is the
    designer's guidance. The designer's presets "Compound parabolic trough on
    a pipe (string method)" and "…, flat absorber" follow his builds.
  - Status: informational

- **`inspiration-risaldash-boardlab`** — the ESP board designer
  (`core/esplab/`, `scenes/ui/esplab_modal.gd`): pick an ESPHome board, add
  sensors and actuators, and see the wiring, the pin caveats and live
  readouts. BoardLab showed how much a beginner gets from that loop, and its
  pin-state colours (free / caveat / input only / reserved / power) and its
  "which pins are safe" advice shaped the designer's diagram and checks.
  - Author: **ZiyaraGo Technologies** (RisalDash; BoardLab at
    https://dash.risal.io/boardlab/)
  - Source: https://github.com/ziyarago/RisalDash
  - License: MIT (inspiration only — no code, data, artwork or text is used)  ·  Added: 2026-11-07
  - Attribution required: no (credited as thanks)  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: The board pinouts, chip rules and part data were written from the
    makers' datasheets and ESPHome's component reference, not taken from
    BoardLab; the auto-wiring, YAML writer, simulated twin and comparison are
    our own. If BoardLab data is ever imported, its MIT licence text goes in
    `credits/licenses/` and this entry becomes a code/data entry.
  - Status: informational

## Parametric parts — OpenSCAD hardware store

Every `.scad` generator we bundle. Most come from Thingiverse/Printables and
carry a Creative Commons license chosen by the original designer — **that license
travels with the file** and must be honored per-part. This section will grow as
the store fills.

- **Twisted / perforated Vase generator** (`vase_20160822.scad`) — parametric
  vase/cup/bowl generator; candidate first part for the in-game store.
  - Author: _pending — Thingiverse designer (not in file header)_
  - Source: _pending — original Thingiverse "thing" URL_
  - License: _pending — most Thingiverse things are CC-BY / CC-BY-SA / CC-BY-NC_
  - Attribution required: assume yes until confirmed · Share-alike: TBD · Commercial OK: TBD
  - Notes: Filename date suggests a 2016-08-22 upload. **Do not bundle until the
    thing URL + license are confirmed** — if it's `-NC` or `-ND`, it can't ship
    in a parametrized store without review.
  - Status: pending-verification

> **Bulk-ingest reminder:** when the ingestion tool (Phase 2 of the OpenSCAD plan)
> runs over the library, it should emit one `pending-verification` stub per file
> here so nothing gets bundled uncredited. A `.scad` with no discoverable license
> is **quarantined**, not shipped.

## Data sources & APIs

Live/remote data the running game pulls in. Several mandate an exact on-screen
credit — captured verbatim in Notes. These are **recorded from current project
usage; confirm each provider's live attribution string before release.**

- **OpenStreetMap / Overpass** — buildings, water, vegetation, solar footprints.
  - Source: https://www.openstreetmap.org · https://overpass-api.de
  - License: `ODbL-1.0` (data) · Attribution: **"© OpenStreetMap contributors"**
  - Attribution required: yes · Share-alike: yes · Commercial OK: yes
  - Status: pending-verification

- **EPA eGRID2023** — what makes the power in a US town (`core/city/grid_mix.gd`).
  - Source: https://www.epa.gov/egrid
  - License: `public-domain-us-gov` · Attribution: "Grid mix by region: US EPA eGRID2023"
  - Attribution required: no · Share-alike: no · Commercial OK: yes
  - Status: verified

- **Our World in Data / Ember** — the electricity mix by country (`core/city/grid_mix.gd`).
  - Source: https://ourworldindata.org/grapher/share-elec-by-source
  - License: `CC-BY-4.0` · Attribution: **"Electricity mix by country: Ember and other sources, via Our World in Data (CC BY 4.0)"**
  - Attribution required: yes · Share-alike: no · Commercial OK: yes
  - Status: pending-verification (Ember's own terms)

- **US EIA** — how much homes and businesses use, and what is lost on the way (`core/city/grid_balance.gd`).
  - Source: https://www.eia.gov/tools/faqs/
  - License: `public-domain-us-gov` · Attribution: "Home and building electricity use: US EIA"
  - Attribution required: no · Share-alike: no · Commercial OK: yes
  - Status: verified

- **Esri World Imagery** — aerial drape / ortho roofs / hyper patch / the 3D globe.
  - Source: Esri World Imagery XYZ tiles
  - License: proprietary-but-usable-with-credit · Attribution: use the string from
    `ImageryService.attribution()` (Esri + its data partners) verbatim on screen.
  - Attribution required: **yes (mandatory credit)** · Commercial OK: check ToS
  - Notes: CLAUDE.md already states `attribution()` "must be credited." Verify the
    exact wording + Esri terms before a public release.
  - Status: pending-verification

- **NASA Black Marble (VIIRS night lights), via NASA GIBS** — city lights on the globe's night side.
  - Source: https://gibs.earthdata.nasa.gov (WMTS `VIIRS_Black_Marble`)
  - License: U.S. Government work (public domain) · Attribution: **"Night lights: NASA Earth Observatory Black Marble (GIBS)"** (NASA asks for an acknowledgment)
  - Attribution required: acknowledgment requested · Commercial OK: yes
  - Status: verified

- **NOAA nowCOAST global infrared mosaic** — live cloud tops on the globe.
  - Source: https://nowcoast.noaa.gov/geoserver/satellite/ows (`global_longwave_imagery_mosaic`)
  - License: U.S. Government work (public domain) · Attribution: **"Clouds: NOAA nowCOAST global infrared mosaic"**
  - Status: verified

- **NASA GPM IMERG precipitation (30 min), via NASA GIBS** — rain on the globe.
  - Source: https://gibs.earthdata.nasa.gov (`IMERG_Precipitation_Rate_30min`)
  - License: U.S. Government work (public domain) · Attribution: **"Rain: NASA GPM IMERG (GIBS)"** (acknowledgment requested)
  - Status: verified

- **NASA MODIS Terra true colour, via NASA GIBS** — the globe's satellite image of the day, and the polar caps (geographic tiles, past the Mercator edge).
  - Source: https://gibs.earthdata.nasa.gov (`MODIS_Terra_CorrectedReflectance_TrueColor`, EPSG:4326 for the poles)
  - License: U.S. Government work (public domain) · Attribution: **"Satellite of the day: NASA MODIS Terra (GIBS)"** and **"Poles: NASA MODIS Terra (GIBS)"**
  - Status: verified

- **NASA LRO wide-angle colour mosaic (SVS 4720)** — the Moon's colour map in the globe view, fetched on first use.
  - Source: https://svs.gsfc.nasa.gov/4720
  - License: U.S. Government work (public domain) · Attribution: **"Moon: NASA LRO / SVS"**
  - Status: verified

- **NOAA GFS (Global Forecast System), 1°, via NOAA Open Data on AWS** — wind, temperature and wind power on the globe.
  - Source: https://noaa-gfs-bdp-pds.s3.amazonaws.com (three fields per run by byte range); test fixtures in `core/globe/testdata/`
  - License: U.S. Government work (public domain) · Attribution: **"Wind, temperature: NOAA GFS (AWS Open Data)"**
  - Status: verified

- **Global Solar Atlas 2.0** (Solargis s.r.o. for the World Bank Group, ESMAP) — the globe's solar atlas layer (PV output) and a clicked point's GHI, DNI, PV output and best tilt.
  - Source: https://globalsolaratlas.info (World PVOUT LTAy grid, block-averaged to 0.05° in `core/globe/data/gsa_pvout.png` by `tools/globe/solar_atlas_build.py`; point data from api.globalsolaratlas.info/data/lta)
  - License: `CC-BY-4.0` · Attribution: **"Solar atlas: Global Solar Atlas 2.0 (Solargis, World Bank Group / ESMAP, CC BY 4.0)"**
  - Status: verified

- **MODIS/Terra Snow Cover Monthly L3 Global 0.05Deg CMG (MOD10CM)** (NASA NSIDC DAAC, drawn by NASA GIBS) — the globe's snow on land, monthly since March 2000.
  - Source: https://nsidc.org/data/mod10cm (pictures from the NASA GIBS layer MODIS_Terra_L3_Snow_Cover_Monthly_Average_Pct, averaged to 0.5° in `core/globe/data/snow/` by `tools/globe/snow_build.py`)
  - Citation: Hall, D. K. and G. A. Riggs. *MODIS/Terra Snow Cover Monthly L3 Global 0.05Deg CMG*. Boulder, Colorado USA. NASA National Snow and Ice Data Center Distributed Active Archive Center.
  - License: free to use with citation (NASA data policy) · Attribution: **"Snow: NASA MODIS/Terra MOD10CM (NSIDC DAAC), via NASA GIBS"**
  - Status: pending-verification

- **NOAA / NSIDC Sea Ice Index, Version 4 (G02135)** — the globe's sea ice: monthly concentration at both poles, January 1979 to the newest complete month, plus a typical-month climatology for dates the record lacks. Its south land mask also cuts the Antarctic ice shelves out of the ocean mask (`core/globe/data/ocean_mask.bin`, `tools/globe/ocean_build.py`).
  - Source: https://nsidc.org/data/g02135 (monthly GeoTIFFs at https://noaadata.apps.nsidc.org/NOAA/G02135/, open, no login; kept on NSIDC's own 25 km polar stereographic grids in `core/globe/data/sea_ice/` by `tools/globe/sea_ice_build.py`)
  - Citation (NSIDC asks for it): Fetterer, F., K. Knowles, W. N. Meier, M. Savoie, and A. K. Windnagel. *Sea Ice Index, Version 4*. Boulder, Colorado USA. NSIDC: National Snow and Ice Data Center.
  - License: free to use with citation (NSIDC / NOAA data policy) · Attribution: **"Sea ice: NOAA / NSIDC Sea Ice Index v4 (Fetterer et al.)"**
  - Status: pending-verification

- **NOAA SWPC** (Space Weather Prediction Center) — the planetary Kp index (last week observed + 3-day forecast) and the OVATION aurora nowcast, for the aurora on the globe and in the sky.
  - Source: https://www.swpc.noaa.gov (services.swpc.noaa.gov JSON products; fixtures in `core/globe/testdata/`)
  - License: U.S. Government work (public domain) · Attribution: **"Kp: NOAA SWPC · Aurora: NOAA SWPC OVATION"**
  - Status: verified

- **NOAA CO-OPS (Tides & Currents)** — harmonic constituents and tidal datums for the tide at coastal worlds (`noaa-coops-tides`).
  - Source: https://api.tidesandcurrents.noaa.gov/mdapi/prod/ (stations, harcon, datums; cached under `terrain_cache/tides/`; fixtures in `core/coast/testdata/`, incl. 48 h of NOAA predictions used to check the predictor)
  - License: U.S. Government work (public domain) · Attribution: **"Tides: NOAA CO-OPS (Tides & Currents)"**
  - Status: verified

- **NOAA Storm Prediction Center, tornado database** — every US tornado since 1950, for real tornadoes in a world (`noaa-spc-tornadoes`).
  - Source: https://www.spc.noaa.gov/wcm/#data (read once by `tools/storms/build_storm_index.py` into `core/storms/data/storm_index.dat`)
  - License: U.S. Government work (public domain) · Attribution: **"Tornadoes: NOAA Storm Prediction Center (SPC)"**
  - Status: verified

- **NOAA National Hurricane Center, HURDAT2** — Atlantic and Northeast / Central Pacific hurricane tracks (`noaa-nhc-hurdat2`).
  - Source: https://www.nhc.noaa.gov/data/#hurdat
  - License: U.S. Government work (public domain) · Attribution: **"Hurricanes: NOAA National Hurricane Center HURDAT2"**
  - Status: verified

- **IBTrACS v04r01** — tropical cyclone tracks of the other basins since 1980 (`noaa-ibtracs`).
  - Source: https://www.ncei.noaa.gov/products/international-best-track-archive (Knapp et al. 2010)
  - License: U.S. Government work (public domain) · Attribution: **"Tropical cyclones: IBTrACS v04r01 (Knapp et al. 2010)"**
  - Status: verified

- **NOAA sea-level trends and 2022 Sea Level Rise Technical Report scenarios** — each US gauge's measured trend and its Low … High relative-sea-level scenarios, for sea-level rise at coastal worlds (`noaa-slr`).
  - Source: https://api.tidesandcurrents.noaa.gov/dpapi/prod/webapi/product/ (`sealvltrends`, `slr_projections`; cached under `terrain_cache/tides/`; fixtures in `core/coast/testdata/`)
  - License: U.S. Government work (public domain) · Attribution: **"Sea-level rise: NOAA CO-OPS trends and the 2022 Sea Level Rise Technical Report (Sweet et al. 2022)"**
  - Status: verified

- **IPCC AR6 WG1 global mean sea-level projections** (Fox-Kemper et al. 2021, Chapter 9, Table 9.9) — median and likely range per SSP, baked into `core/coast/sea_level_scenarios.gd` for coasts outside the US and the Globe's sea-level-rise layer (`ipcc-ar6-slr`).
  - Source: IPCC AR6 WG1 Chapter 9 Table 9.9 (values as reproduced by the Hong Kong Observatory, checked against the SPM's 2100 ranges)
  - License: `CC-BY-4.0` · Attribution: **"Sea-level projections: IPCC AR6 WG1 (Fox-Kemper et al. 2021), CC BY 4.0"**
  - Status: pending-verification

- **Open-Meteo Marine** — modelled hourly sea level (`sea_level_height_msl`), fitted to tidal harmonics for coasts with no NOAA station, and the sea state (waves before October 2021 from ECMWF's ERA5) (`open-meteo-marine`).
  - Source: https://open-meteo.com/en/docs/marine-weather-api
  - License: `CC-BY-4.0` · Attribution: **"Sea level: Open-Meteo Marine (Open-Meteo.com)"**
  - Status: pending-verification

- **GFZ Potsdam Kp index** (Matzka et al. 2021, doi:10.5880/Kp.0001) — the Kp archive since 1932, for the aurora at any past time.
  - Source: https://kp.gfz.de (JSON API, one month per request)
  - License: `CC-BY-4.0` · Attribution: **"Kp: GFZ Potsdam (CC BY 4.0)"**
  - Status: verified

- **IEM ASOS / METAR archive** (`data-iem-metar`) — observed cloud layers for the sky (F-042 slice 5):
  `MetarService` fetches one station-month of METARs at a time from the Iowa
  Environmental Mesonet's ASOS archive and `CloudDeck.merge_observed` lays the
  reported layers over the inferred cloud deck. `assets/weather/metar_stations.dat`
  (made by `tools/metar_stations_fetch.py`) is a table of the IEM's station lists.
  The sim never reads it; only the sky does.
  - Source: https://mesonet.agron.iastate.edu/ (cgi-bin/request/asos.py, geojson/network)
  - License: public domain (US federal observations), re-served by Iowa State University · Attribution: **"Observations: NOAA/FAA ASOS via Iowa Environmental Mesonet"**
  - Status: pending-verification

- **Open Food Facts** (`data-openfoodfacts`) — real store-bought food products:
  the shipped catalog `core/food/data/food_catalog.json` (names, net content,
  nutrition per 100 g, structured packaging) is derived from Open Food Facts by
  `tools/food/fetch_products.py` + `tools/food/build_catalog.gd`, and the in-game
  product search / add-by-barcode (`OffService`) reads the same API. Packaging
  masses/volumes and prices are the game's own cited estimates
  (`core/food/packaging_archetypes.gd`, `tools/food/category_prices.json`), kept
  apart from the OFF data.
  - Source: https://world.openfoodfacts.org (API v2; fixtures in `core/food/testdata/`)
  - License: database `ODbL-1.0` (contents DbCL-1.0) · Attribution: **"Data from
    Open Food Facts (openfoodfacts.org), licensed under the Open Database License
    (ODbL). © Open Food Facts contributors"** (carried in the catalog header and
    shown by the shopping UI)
  - Attribution required: yes · Share-alike: yes (for the database; improvements
    should go back via their WRITE API) · Commercial OK: yes
  - Status: verified

- **Open-Meteo** — weather archive/forecast **and** no-key elevation (Copernicus DEM).
  - Source: https://open-meteo.com
  - License: data `CC-BY-4.0`; API `Apache-2.0` · Attribution: credit Open-Meteo;
    elevation is Copernicus DEM (credit © Copernicus).
  - Attribution required: yes · Share-alike: no · Commercial OK: yes (free tier limits)
  - Status: pending-verification

- **CAMS air quality (via Open-Meteo)** — hourly aerosols driving the wildfire-smoke
  and dust-storm hazards (`core/weather/air_quality_service.gd`).
  - Source: https://open-meteo.com/en/docs/air-quality-api · License: `CC-BY-4.0`
  - Attribution required: **yes, and stricter than the weather endpoint** — Open-Meteo
    requires credit to the **CAMS ENSEMBLE data provider** *as well as* a reference to
    Open-Meteo, which is why this is a separate entry rather than folded into the
    Open-Meteo one above. Surfaced in-game at the foot of Settings → Extreme Weather.
  - Fields used: `pm2_5`, `pm10`, `dust`, `aerosol_optical_depth`, `us_aqi`,
    `carbon_monoxide`. Coverage: `past_days` ≤ 92, `forecast_days` ≤ 7; the global
    archive begins Aug 2022, so older sim years fall back to alert history and
    climatology rather than measured aerosol.
  - Commercial OK: yes (free tier limits) · Status: pending-verification

- **NWS alerts + IEM VTEC archive** — extreme-weather triggers and the per-site risk
  profile ("which hazards has this location actually experienced since 1986").
  - Source: https://mesonet.agron.iastate.edu/ · License: public domain (US federal
    government work), re-served by Iowa State University's Environmental Mesonet.
  - Attribution required: not legally, but credited as a courtesy · Commercial OK: yes
  - Notes: US-only. Sites with no UGC zone fall back to climatology derived from
    WeatherService, labelled as an estimate in the UI.
  - Status: pending-verification

- **Terrain Tiles (Mapzen / Tilezen, AWS Open Data)** — the no-key elevation source
  (`ElevationService` "terrarium" rung): 256 px Terrarium-encoded PNG tiles.
  Its heights also give the globe's ocean mask and water depth (`core/globe/data/ocean_mask.bin`, `tools/globe/ocean_build.py`).
  - Source: https://registry.opendata.aws/terrain-tiles/ · Data: 3DEP / NED (USGS, public
    domain), SRTM (NASA), GMTED2010 (USGS), ETOPO1 (NOAA), EU-DEM (Copernicus), and
    others listed at https://github.com/tilezen/joerd/blob/master/docs/attribution.md
  - Attribution required: yes (per that list) · Share-alike: no · Commercial OK: yes
  - Status: pending-verification

- **OpenTopography / SRTM** — optional 30 m elevation upgrade (with API key).
  - Source: https://opentopography.org · License: data varies (SRTM public domain,
    others CC-BY) · Attribution: credit OpenTopography + dataset.
  - Attribution required: yes · Status: pending-verification

- **NASA POWER** — GHI solar-resource grid (`scenes/ui/location_picker/data/ghi-grid.json`, GhiService), and the globe point card's long-term wind, temperature, rain and cloud averages (climatology API, `GlobeClimate`).
  - Source: https://power.larc.nasa.gov · License: free/open, credit requested.
  - Attribution required: courtesy yes · Status: pending-verification

- **Mapillary** — street-level reference photos for facade texturing.
  - Source: https://www.mapillary.com · License: imagery `CC-BY-SA-4.0`
  - Attribution required: **yes** · Share-alike: **yes** · Commercial OK: yes
  - Notes: CLAUDE.md notes CC-BY-SA attribution is shown; Google Street View is
    ToS-forbidden for texturing and is intentionally not used.
  - Status: pending-verification

- **Google Gemini (`gemini-2.5-flash-image`)** — opt-in AI "hero patch" ground
  enhancement (image in/out).
  - Source: Google Gemini API · This is a **paid service**, not a redistributed
    asset — no bundling/attribution obligation, but outputs carry an invisible
    **SynthID** watermark and usage is governed by Google's API terms.
  - Status: informational (not an attribution asset)

## 3D models, art & textures

Bespoke map art (SOAK, Mars, player mesh, Starshade) lives in a gitignored local
asset pack — see [`docs/ASSETS.md`](docs/ASSETS.md). Record each third-party model/texture's
origin + license here as it's added (the PBR set
`Imported Models/Materials/Wood034_1K-JPG/`, imported GLBs, StarShade FBX, etc.).

- **Pelton turbine cup (pelton-cup-stl)** — the one cup model every Pelton
  wheel in the wheel designer is built from (`assets/hydro/pelton_cup.stl`,
  binary STL in millimetres: 79 mm wide split bucket with a single root tab).
  - Author: hydro ("Pelton wheel bucket"; supplied by the project owner as
    `pelton_turbine_bucket.stl`)
  - Source: https://www.thingiverse.com/thing:16628
  - License: CC-BY-SA-3.0  ·  Added: 2026-10-28
  - Attribution required: yes  ·  Share-alike: yes  ·  Commercial OK: yes
  - Attribution: "Pelton wheel bucket" by hydro
    (https://www.thingiverse.com/thing:16628), licensed CC BY-SA
  - Notes: used unmodified; scaled uniformly in game for larger or smaller cups.
    The Thingiverse page says CC BY-SA without a version; things of that age
    (2012) carry 3.0. Share-alike covers the STL and any adapted copy of it;
    the designer's cut files (discs, spacer, hub) do not contain the cup.
  - Status: verified

- **Ground088** — tiling ground PBR texture set (`assets/materials/ground088/`:
  colour, normal, roughness, AO + the `Ground088_1K-JPG.tres` material), used by
  the Mars terrain (`scenes/gameplay/Terrain.tscn`) and the gravel road.
  - Author: ambientCG (Lennart Demes)
  - Source: https://ambientcg.com/a/Ground088
  - License: CC0-1.0  ·  Added: (initial commit)
  - Attribution required: no  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: the ambientCG file naming (`Ground088_1K-JPG_*`) identifies the
    source; the original download was not recorded. Credited per ledger policy.
  - Status: pending-verification

- **Mixamo character + animation clips** (Adobe) — `Imported Models/NPC/`
  (`Ch36_nonPBR.fbx` + Walking / Laying Sleeping / Overhead Squat / Sitting Idle /
  Arms Hip Hop Dance) and `Player Character/` (Remy + Breathing Idle / Walking /
  Jogging). Used as the NPC population's rigged silhouette figures and the player
  character. Royalty-free for use **within** a project under the Adobe/Mixamo
  general terms; requires a (free) Adobe account to download. **Gotcha:** the
  characters and clips may not be redistributed as standalone assets — shipping
  them inside a game is fine, re-publishing the FBX files as an asset pack is
  not. No attribution is contractually required; recorded here because the
  ledger tracks every third-party asset.
- **high-res tree textures** — photoreal conifer cutouts used as vegetation
  photocards (`assets/vegetation/photocards/spruce|fir|pine|cedar.png`,
  split/trimmed/downscaled from `trees_1K.zip` via
  `vegetation/tools/photocard_ingest.gd`).
  - Author: rubberduck
  - Source: https://opengameart.org/content/high-res-tree-textures
  - License: CC0-1.0  ·  Added: 2026-08-01
  - Attribution required: no  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: 4 of 7 trees kept (one crop from a touching triple); normal maps
    not used. Attribution voluntary (CC0) — credited anyway per ledger policy.
  - Status: verified
- **Oasis Palm Trees** — rendered palm cutouts used as vegetation photocards
  (`assets/vegetation/photocards/coconut_palm|date_palm|fan_palm.png`, first
  wind frame of each tree extracted from the sprite zip, trimmed/downscaled).
  - Author: City Building Game Art (CityBuildingKit.com)
  - Source: https://opengameart.org/content/oasis-palm-trees
  - License: CC0-1.0  ·  Added: 2026-08-01
  - Attribution required: no  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: Blender source + animation frames discarded; creator suggests
    (optional) credit to CityBuildingKit.com — given here.
  - Status: verified
- **All-sky star map (Stellarium render)** — the night-sky star field
  (`assets/sky/starmap_equirect_8k.png` + `.json` sidecar, plus the optional
  16384×8192 `starmap_equirect_16k.png`, and the Milky Way alone in
  `milkyway_equirect_4k.png`, from the same pipeline), an 8192×4096
  plate-carrée render of the whole celestial sphere at J2000 made with
  `tools/stellarium_starmap_export.ssc` and black-floored/registered by
  `tools/starmap_prepare.py`.
  - Author: Stellarium contributors; star data Hipparcos/Tycho-2 (ESA); Milky
    Way background per the installed Stellarium's own credits
  - Source: https://stellarium.org
  - License: pending (Stellarium is GPL-2.0-or-later; a screenshot is program
    output, but the bundled Milky Way panorama has its own credit)  ·  Added: 2026-09-14
  - Attribution required: unknown  ·  Share-alike: unknown  ·  Commercial OK: unknown
  - Notes: GUI/ground/atmosphere/labels off; luminance floor applied;
    registration (RA at the left edge, RA direction, north-up) MEASURED from the
    bright stars and stored in the sidecar. Check Help > About > Credits in the
    installed Stellarium for the Milky Way texture author/licence before a
    public release.
  - Status: pending-verification
- **Zodiac constellation overlay (Stellarium sky-culture data)** — the 12
  zodiac stick figures + Latin names and Ophiuchus
  (`assets/sky/zodiac_overlay_8k.png` + `.json`), rasterised by
  `tools/zodiac_overlay_export.py` in the star map's own registration.
  - Author: Stellarium contributors (sky culture "modern" figures; star
    positions dumped from Stellarium 26.2); label glyphs set in Noto Sans (Google)
  - Source: https://github.com/Stellarium/stellarium/tree/master/skycultures/modern
  - License: CC BY-SA 4.0 (figure data); Noto Sans SIL OFL 1.1  ·  Added: 2026-09-30
  - Attribution required: yes  ·  Share-alike: **yes**  ·  Commercial OK: yes
  - Notes: the overlay PNG is a derivative of CC BY-SA data and must itself be
    distributed under CC BY-SA 4.0 with this attribution; that does not
    extend to the rest of the project. The font is only used to rasterise
    glyphs — no font file is shipped.
  - Status: verified

## Fonts

- **Inter 4.1** — the UI typeface (Regular, Medium, SemiBold); tabular figures
  for numeric readouts
  - Author: Rasmus Andersson and the Inter Project Authors
  - Source: https://github.com/rsms/inter (release v4.1)
  - License: OFL-1.1  ·  Added: 2026-10-13
  - Attribution required: no (keep the license with the font)  ·  Share-alike: font only  ·  Commercial OK: yes
  - Notes: unmodified `extras/ttf` files in `assets/fonts/inter/`, license in
    `assets/fonts/inter/OFL.txt` and `credits/licenses/OFL-1.1.txt`.
  - Status: verified

## UI icons

- **Lucide icons (lucide-static 0.460.0)** — line icons for buttons and labels,
  replacing emoji used as icons
  - Author: Lucide Contributors (portions Cole Bemis / Feather, MIT)
  - Source: https://lucide.dev — npm `lucide-static@0.460.0`
  - License: ISC  ·  Added: 2026-10-13
  - Attribution required: yes (keep the license notice)  ·  Share-alike: no  ·  Commercial OK: yes
  - Notes: source SVGs in `assets/ui/icons/` (not imported — `.gdignore`),
    compiled to `scenes/ui/ui_icon_data.gd` by `tools/ui_icons_build.py`
    (path data only; strokes recoloured white at load for tinting). License in
    `assets/ui/icons/LICENSE.txt` and `credits/licenses/ISC-lucide.txt`.
  - Status: verified

---

## Maintenance

- Re-read this before any public release; resolve every `pending-verification`.
- Anything still `pending-verification` at release time is **not shipped**.
- Keep `credits/credits.json` in lockstep — it is the source for the future
  in-game credits screen and any automated license audit.
