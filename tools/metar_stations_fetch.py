#!/usr/bin/env python3
"""Builds assets/weather/metar_stations.dat (F-042 slice 5).

Reads the Iowa Environmental Mesonet's per-network station lists
(https://mesonet.agron.iastate.edu/geojson/network/<NETWORK>.geojson, every
network whose id ends in ASOS) and writes one row per online station:

    icao,lat,lon,elev_m,network,iem_id

`iem_id` is the id the IEM archive wants in its `station=` parameter (the FAA
three-letter id for US stations, the ICAO code elsewhere). `icao` is the ICAO
code: IEM's US ids lose their K, so K (P for Alaska and Hawaii) is put back.

Standard library only. The requests carry nothing about the player: a generic
User-Agent and a public station list.

Run from the repo root:  python tools/metar_stations_fetch.py
"""
import csv
import json
import sys
import time
import urllib.request

BASE = "https://mesonet.agron.iastate.edu/geojson"
UA = {"User-Agent": "SIMbiogenesis-station-table"}
OUT = "assets/weather/metar_stations.dat"


def get(url):
    last = None
    for attempt in range(4):  # the server drops the odd connection
        try:
            req = urllib.request.Request(url, headers=UA)
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read())
        except Exception as e:
            last = e
            time.sleep(1.5 * (attempt + 1))
    raise last


def icao_of(sid, props):
    sid = str(sid).upper()
    if len(sid) == 4:
        return sid
    if str(props.get("country", "")) == "US" and len(sid) == 3 and sid.isalpha():
        return ("P" if str(props.get("state", "")) in ("AK", "HI") else "K") + sid
    return sid


def main():
    nets = [f["id"] for f in get(BASE + "/networks.geojson")["features"] if str(f["id"]).endswith("ASOS")]
    rows = {}
    for n in sorted(nets):
        try:
            d = get("%s/network/%s.geojson" % (BASE, n))
        except Exception as e:  # a network that fails is skipped, the rest still land
            print("skip", n, e, file=sys.stderr)
            continue
        for f in d.get("features", []):
            p = f.get("properties", {})
            if p.get("online") is False or not f.get("geometry"):
                continue
            lon, lat = f["geometry"]["coordinates"][:2]
            sid = str(f.get("id", p.get("sid", ""))).upper()
            if not sid or not (-90 <= lat <= 90):
                continue
            icao = icao_of(sid, p)
            rows[icao] = (icao, "%.5f" % lat, "%.5f" % lon,
                          "%.0f" % float(p.get("elevation") or 0.0), n, sid)
    with open(OUT, "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["icao", "lat", "lon", "elev_m", "network", "iem_id"])
        for k in sorted(rows):
            w.writerow(rows[k])
    print("wrote %d stations to %s" % (len(rows), OUT))


if __name__ == "__main__":
    main()
