class_name GridMix
extends RefCounted
## Where a place's grid power comes from, over a year, by source (F-058 slice 6, pure).
## Percent of generation. For looking at and learning from: no simulation reads it.
##
## United States: EPA eGRID2023, summary table 2 (subregion resource mix), rev. 2.
## Other countries: Ember yearly electricity data for 2024, through Our World in Data;
## the world row is 2025. "Oil" holds other fossil fuel too; "other" is biomass,
## geothermal and the rest.

const FUELS: Array[String] = ["coal", "gas", "oil", "nuclear", "hydro", "wind", "solar", "other"]
const LABELS := {"coal": "Coal", "gas": "Gas", "oil": "Oil", "nuclear": "Nuclear", "hydro": "Hydro",
	"wind": "Wind", "solar": "Solar", "other": "Other"}

## EPA's regions: [name, percent of each of FUELS].
const US := {
	"AKGD": ["ASCC Alaska Grid", 14.3, 60.4, 9.0, 0.0, 13.9, 1.6, 0.0, 0.8],
	"AKMS": ["ASCC Miscellaneous", 0.0, 6.5, 24.6, 0.0, 67.2, 1.8, 0.0, 0.0],
	"AZNM": ["WECC Southwest", 11.1, 48.7, 0.0, 18.0, 2.6, 7.7, 8.2, 3.9],
	"CAMX": ["WECC California", 2.1, 42.9, 0.7, 8.0, 14.1, 6.6, 20.1, 5.8],
	"ERCT": ["ERCOT All", 12.7, 49.6, 0.4, 8.5, 0.1, 22.6, 5.9, 0.2],
	"FRCC": ["FRCC All", 4.5, 75.5, 1.1, 12.0, 0.1, 0.0, 5.4, 1.5],
	"HIMS": ["HICC Miscellaneous", 0.0, 0.0, 65.9, 0.0, 3.6, 12.1, 6.4, 12.1],
	"HIOA": ["HICC Oahu", 0.0, 0.0, 85.8, 0.0, 0.0, 4.3, 7.4, 2.5],
	"MROE": ["MRO East", 39.5, 42.9, 0.3, 0.0, 4.3, 5.4, 4.7, 3.0],
	"MROW": ["MRO West", 35.2, 13.1, 0.3, 7.8, 4.1, 37.6, 1.2, 0.8],
	"NEWE": ["NPCC New England", 0.2, 55.9, 2.0, 22.6, 8.0, 3.4, 3.6, 4.4],
	"NWPP": ["WECC Northwest", 16.4, 24.8, 0.5, 3.1, 38.7, 11.6, 3.1, 1.8],
	"NYCW": ["NPCC NYC/Westchester", 0.0, 98.2, 1.2, 0.0, 0.0, 0.0, 0.1, 0.5],
	"NYLI": ["NPCC Long Island", 0.0, 87.2, 6.3, 0.0, 0.0, 0.0, 2.5, 4.0],
	"NYUP": ["NPCC Upstate NY", 0.0, 25.5, 0.4, 32.3, 32.9, 5.6, 2.1, 1.2],
	"PRMS": ["Puerto Rico Miscellaneous", 15.2, 43.6, 39.0, 0.0, 0.2, 0.6, 1.5, 0.0],
	"RFCE": ["RFC East", 4.7, 54.1, 0.8, 36.4, 1.1, 1.0, 1.0, 0.9],
	"RFCM": ["RFC Michigan", 25.7, 49.8, 3.1, 10.2, 0.0, 8.8, 1.3, 1.5],
	"RFCW": ["RFC West", 25.0, 37.8, 1.0, 28.4, 1.0, 5.5, 0.8, 0.4],
	"RMPA": ["WECC Rockies", 31.7, 26.4, 0.1, 0.0, 10.5, 25.8, 5.4, 0.2],
	"SPNO": ["SPP North", 31.6, 14.0, 0.2, 14.0, 0.1, 39.7, 0.2, 0.1],
	"SPSO": ["SPP South", 16.2, 46.1, 0.7, 0.0, 2.5, 32.5, 0.4, 1.4],
	"SRMV": ["SERC Mississippi Valley", 8.2, 65.2, 1.3, 22.1, 1.3, 0.0, 0.7, 1.1],
	"SRMW": ["SERC Midwest", 51.1, 16.9, 0.2, 16.4, 0.9, 12.5, 1.6, 0.4],
	"SRSO": ["SERC South", 14.5, 55.4, 0.1, 20.4, 2.4, 0.0, 3.6, 3.6],
	"SRTV": ["SERC Tennessee Valley", 28.2, 29.8, 0.1, 32.8, 7.6, 0.0, 0.8, 0.7],
	"SRVC": ["SERC Virginia/Carolina", 10.5, 39.3, 0.3, 39.9, 1.4, 0.5, 6.0, 2.2],
	"US": ["U.S.", 16.1, 43.2, 1.0, 18.5, 5.7, 10.0, 3.9, 1.6],
}

## By ISO 3166 number, as the country outlines carry it.
const COUNTRIES := {
	276: ["Germany", 21.4, 15.8, 4.1, 0.0, 4.8, 28.5, 14.9, 10.3],
	826: ["United Kingdom", 0.7, 30.4, 4.0, 14.3, 2.0, 29.3, 5.2, 14.1],
	250: ["France", 0.2, 3.2, 1.7, 67.7, 12.7, 8.1, 4.4, 2.0],
	724: ["Spain", 0.9, 18.6, 3.7, 19.4, 12.2, 22.1, 20.7, 2.2],
	380: ["Italy", 1.5, 44.3, 4.0, 0.0, 19.9, 8.3, 13.5, 8.5],
	616: ["Poland", 54.3, 11.9, 2.6, 0.0, 1.2, 15.0, 10.3, 4.6],
	528: ["Netherlands", 6.1, 36.2, 4.0, 2.9, 0.1, 27.4, 17.8, 5.5],
	620: ["Portugal", 0.0, 11.9, 2.9, 0.0, 31.5, 30.3, 15.0, 8.3],
	752: ["Sweden", 0.0, 0.1, 1.1, 29.4, 37.5, 23.5, 2.4, 5.9],
	578: ["Norway", 0.0, 0.9, 0.5, 0.0, 88.8, 9.3, 0.3, 0.2],
	124: ["Canada", 3.9, 17.2, 1.1, 13.4, 53.9, 7.4, 1.5, 1.5],
	484: ["Mexico", 3.5, 62.4, 9.5, 3.5, 6.6, 5.6, 7.2, 1.7],
	76: ["Brazil", 2.2, 6.5, 1.8, 2.1, 55.4, 14.5, 9.6, 7.8],
	356: ["India", 74.5, 2.8, 0.2, 2.7, 7.7, 4.0, 7.0, 1.1],
	156: ["China", 57.8, 3.2, 0.9, 4.5, 13.4, 9.9, 8.3, 2.1],
	392: ["Japan", 32.2, 34.1, 2.5, 8.4, 7.8, 1.1, 9.5, 4.5],
	36: ["Australia", 45.2, 17.4, 2.3, 0.0, 4.6, 11.6, 17.8, 1.1],
	554: ["New Zealand", 2.7, 9.8, 1.5, 0.0, 53.3, 9.8, 0.8, 22.1],
	710: ["South Africa", 83.6, 0.0, 0.8, 3.2, 0.4, 4.5, 7.4, 0.2],
	360: ["Indonesia", 61.5, 18.5, 1.9, 0.0, 7.3, 0.1, 0.4, 10.2],
}
const WORLD := ["the world", 33.0, 21.8, 2.6, 8.8, 14.0, 8.5, 8.7, 2.5]
const ID_US := 840
const ID_PR := 630

## Towns whose region is known. EPA draws its regions along utilities, not along lines
## the game has: a place takes the region of the nearest town here, so one close to a
## border can get its neighbour's.
const US_TOWNS := {
	"AKGD": [[61.2, -149.9], [64.8, -147.7]],
	"AKMS": [[58.3, -134.4], [64.5, -165.4], [60.8, -161.8], [57.1, -135.3]],
	"AZNM": [[33.45, -112.07], [32.2, -110.9], [35.1, -106.6], [36.17, -115.14], [35.2, -111.65], [31.76, -106.49], [32.8, -115.56], [32.7, -114.6], [35.7, -105.9]],
	"CAMX": [[34.05, -118.24], [37.77, -122.42], [38.58, -121.49], [32.72, -117.16], [36.74, -119.79], [40.8, -124.16], [40.59, -122.39], [33.83, -116.54], [35.37, -119.02]],
	"NWPP": [[47.6, -122.33], [45.5, -122.68], [47.66, -117.43], [43.6, -116.2], [40.76, -111.89], [39.53, -119.8], [46.87, -114.0], [45.78, -108.5], [42.85, -106.3], [44.05, -123.09], [42.33, -122.87], [48.4, -122.3], [37.1, -113.6]],
	"RMPA": [[39.74, -104.99], [39.06, -108.55], [41.14, -104.82], [38.83, -104.82], [37.27, -107.88]],
	"ERCT": [[32.78, -96.8], [29.76, -95.37], [30.27, -97.74], [29.42, -98.49], [27.8, -97.4], [31.99, -102.08], [27.5, -99.5], [32.45, -99.73], [26.2, -98.2]],
	"SPSO": [[35.2, -101.83], [33.58, -101.86], [35.47, -97.52], [36.15, -95.99], [33.39, -104.52], [32.52, -93.75], [36.06, -94.16]],
	"SPNO": [[37.69, -97.34], [39.1, -94.58], [39.05, -95.68], [37.75, -100.02], [37.2, -93.29]],
	"MROW": [[44.98, -93.27], [41.26, -95.93], [41.59, -93.62], [46.88, -96.79], [46.81, -100.78], [43.55, -96.73], [46.79, -92.1], [44.08, -103.23], [41.13, -100.77], [48.23, -101.3]],
	"MROE": [[44.51, -88.01], [43.07, -89.4], [44.96, -89.63]],
	"SRMW": [[38.63, -90.2], [39.78, -89.65], [38.58, -92.17]],
	"RFCW": [[41.88, -87.63], [39.77, -86.16], [39.96, -83.0], [41.5, -81.69], [40.44, -80.0], [39.1, -84.51], [43.04, -87.91], [38.35, -81.63], [37.27, -79.94], [41.08, -85.14]],
	"RFCM": [[42.33, -83.05], [42.73, -84.56], [44.76, -85.62]],
	"RFCE": [[39.95, -75.17], [39.29, -76.61], [40.74, -74.17], [38.9, -77.04], [40.27, -76.88], [41.41, -75.66]],
	"NYCW": [[40.75, -73.98], [41.03, -73.76]],
	"NYLI": [[40.71, -73.62], [40.92, -72.66]],
	"NYUP": [[42.65, -73.76], [42.89, -78.88], [43.05, -76.15], [44.7, -73.45], [43.16, -77.61]],
	"NEWE": [[42.36, -71.06], [41.76, -72.67], [41.82, -71.41], [43.66, -70.26], [44.48, -73.21], [43.21, -71.54], [44.8, -68.77], [42.1, -72.59]],
	"SRTV": [[36.16, -86.78], [35.15, -90.05], [35.96, -83.92], [35.05, -85.31], [38.25, -85.76], [38.04, -84.5], [34.73, -86.59], [34.26, -88.7]],
	"SRVC": [[35.23, -80.84], [35.78, -78.64], [37.54, -77.44], [36.85, -76.29], [34.0, -81.03], [32.78, -79.93], [35.6, -82.55]],
	"SRSO": [[33.75, -84.39], [33.52, -86.81], [32.08, -81.09], [30.69, -88.04], [30.42, -87.22]],
	"SRMV": [[29.95, -90.07], [34.75, -92.29], [32.3, -90.18], [30.45, -91.19], [30.08, -94.13]],
	"FRCC": [[25.76, -80.19], [27.95, -82.46], [28.54, -81.38], [30.33, -81.66], [30.44, -84.28]],
	"HIOA": [[21.31, -157.86]],
	"HIMS": [[19.72, -155.09], [20.89, -156.47], [21.98, -159.37]],
}


static func us_region(lat: float, lon: float) -> String:
	var best := "US"
	var bd := INF
	for r: String in US_TOWNS:
		for t: Array in US_TOWNS[r]:
			var dx := (lon - float(t[1])) * cos(deg_to_rad(lat))
			var dy := lat - float(t[0])
			var d := dx * dx + dy * dy
			if d < bd:
				bd = d
				best = r
	return best


## {name, source, year, near (a guess by the nearest town), mix {fuel: share 0..1}}.
## `country`: the ISO number, -1 when it is not known.
static func mix_for(country: int, lat: float, lon: float) -> Dictionary:
	var row: Array = WORLD
	var out := {"name": "the world's average", "source": "Ember, Our World in Data", "year": 2025, "near": false, "known": false}
	if country == ID_PR:
		row = US["PRMS"]
		out = {"name": "Puerto Rico", "source": "EPA eGRID", "year": 2023, "near": false, "known": true}
	elif country == ID_US:
		var r := us_region(lat, lon)
		row = US[r]
		out = {"name": "%s (%s)" % [row[0], r], "source": "EPA eGRID", "year": 2023, "near": true, "known": true}
	elif COUNTRIES.has(country):
		row = COUNTRIES[country]
		out = {"name": str(row[0]), "source": "Ember, Our World in Data", "year": 2024, "near": false, "known": true}
	var sum := 0.0
	for i in FUELS.size():
		sum += float(row[i + 1])
	var mix := {}
	for i in FUELS.size():
		mix[FUELS[i]] = float(row[i + 1]) / sum
	out["mix"] = mix
	return out
