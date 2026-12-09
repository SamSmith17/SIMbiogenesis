class_name StormFamous
extends RefCounted
## Well-known real storms (F-048 slice 10). A tornado or a tropical cyclone here is only a POINTER (a
## date and a place, or a name and a year): StormArchive looks the numbers up in the shipped index, so
## nothing in the index is copied by hand. A derecho is in none of the indexes, so those two are written
## out as waypoints; every hand number is an ESTIMATE and says where it is read from.
##
## {key, kind "tornado" | "hurricane" | "derecho", name, blurb} plus
##   tornado:   date "YYYY-MM-DD" (UTC, the index's own day, +-1 day is searched), lat, lon (a point on
##              or near the path, which has to pass within 30 km of it)
##   hurricane: storm (the name in the best-track file), year (the year it formed)
##   derecho:   see DERECHOS

const LIST := [
	# Tornadoes.
	{"key": "joplin_2011", "kind": "tornado", "name": "Joplin, Missouri", "date": "2011-05-22", "lat": 37.05, "lon": -94.59,
		"blurb": "EF5, 22 May 2011. Cut through the middle of a town of 50,000."},
	{"key": "bridge_creek_1999", "kind": "tornado", "name": "Bridge Creek to Moore, Oklahoma", "date": "1999-05-03", "lat": 35.2, "lon": -97.7,
		"blurb": "F5, 3 May 1999. The highest wind ever measured near the ground, by radar."},
	{"key": "moore_2013", "kind": "tornado", "name": "Moore, Oklahoma", "date": "2013-05-20", "lat": 35.33, "lon": -97.48,
		"blurb": "EF5, 20 May 2013."},
	{"key": "el_reno_2013", "kind": "tornado", "name": "El Reno, Oklahoma", "date": "2013-05-31", "lat": 35.6, "lon": -98.0,
		"blurb": "31 May 2013. The widest tornado on record."},
	{"key": "tuscaloosa_2011", "kind": "tornado", "name": "Tuscaloosa and Birmingham, Alabama", "date": "2011-04-27", "lat": 33.2, "lon": -87.6,
		"blurb": "EF4, 27 April 2011, in the biggest outbreak of modern times."},
	{"key": "hackleburg_2011", "kind": "tornado", "name": "Hackleburg and Phil Campbell, Alabama", "date": "2011-04-27", "lat": 34.3, "lon": -87.7,
		"blurb": "EF5, 27 April 2011."},
	{"key": "greensburg_2007", "kind": "tornado", "name": "Greensburg, Kansas", "date": "2007-05-04", "lat": 37.6, "lon": -99.3,
		"blurb": "EF5, 4 May 2007. Destroyed most of a town."},
	{"key": "mayfield_2021", "kind": "tornado", "name": "Mayfield, Kentucky (the Quad-State tornado)", "date": "2021-12-10", "lat": 36.74, "lon": -88.64,
		"blurb": "10 December 2021. Four states, at night, in December."},
	{"key": "rolling_fork_2023", "kind": "tornado", "name": "Rolling Fork, Mississippi", "date": "2023-03-24", "lat": 32.9, "lon": -90.9,
		"blurb": "EF4, 24 March 2023."},
	{"key": "xenia_1974", "kind": "tornado", "name": "Xenia, Ohio", "date": "1974-04-03", "lat": 39.7, "lon": -83.93,
		"blurb": "F5, 3 April 1974, in the Super Outbreak."},
	# Hurricanes and typhoons.
	{"key": "katrina_2005", "kind": "hurricane", "name": "Hurricane Katrina", "storm": "KATRINA", "year": 2005,
		"blurb": "August 2005. Louisiana and Mississippi."},
	{"key": "andrew_1992", "kind": "hurricane", "name": "Hurricane Andrew", "storm": "ANDREW", "year": 1992,
		"blurb": "August 1992. South Florida, then Louisiana."},
	{"key": "camille_1969", "kind": "hurricane", "name": "Hurricane Camille", "storm": "CAMILLE", "year": 1969,
		"blurb": "August 1969. A small, ferocious storm at the Mississippi coast."},
	{"key": "harvey_2017", "kind": "hurricane", "name": "Hurricane Harvey", "storm": "HARVEY", "year": 2017,
		"blurb": "August 2017. Texas, then days of rain over Houston."},
	{"key": "maria_2017", "kind": "hurricane", "name": "Hurricane Maria", "storm": "MARIA", "year": 2017,
		"blurb": "September 2017. Dominica, then Puerto Rico."},
	{"key": "irma_2017", "kind": "hurricane", "name": "Hurricane Irma", "storm": "IRMA", "year": 2017,
		"blurb": "September 2017. The Caribbean and Florida."},
	{"key": "michael_2018", "kind": "hurricane", "name": "Hurricane Michael", "storm": "MICHAEL", "year": 2018,
		"blurb": "October 2018. Mexico Beach, Florida: 140 kt at landfall."},
	{"key": "dorian_2019", "kind": "hurricane", "name": "Hurricane Dorian", "storm": "DORIAN", "year": 2019,
		"blurb": "September 2019. It stalled over the Bahamas."},
	{"key": "ian_2022", "kind": "hurricane", "name": "Hurricane Ian", "storm": "IAN", "year": 2022,
		"blurb": "September 2022. South-west Florida."},
	{"key": "sandy_2012", "kind": "hurricane", "name": "Hurricane Sandy", "storm": "SANDY", "year": 2012,
		"blurb": "October 2012. A huge storm that turned in to New Jersey."},
	{"key": "patricia_2015", "kind": "hurricane", "name": "Hurricane Patricia", "storm": "PATRICIA", "year": 2015,
		"blurb": "October 2015. The strongest ever measured, over open water, then Mexico."},
	{"key": "otis_2023", "kind": "hurricane", "name": "Hurricane Otis", "storm": "OTIS", "year": 2023,
		"blurb": "October 2023. It grew from a storm to a Category 5 in a day, into Acapulco."},
	{"key": "haiyan_2013", "kind": "hurricane", "name": "Typhoon Haiyan", "storm": "HAIYAN", "year": 2013,
		"blurb": "November 2013. The Philippines."},
	{"key": "nargis_2008", "kind": "hurricane", "name": "Cyclone Nargis", "storm": "NARGIS", "year": 2008,
		"blurb": "May 2008. The Irrawaddy delta, Myanmar."},
	{"key": "yasi_2011", "kind": "hurricane", "name": "Cyclone Yasi", "storm": "YASI", "year": 2011,
		"blurb": "February 2011. North Queensland."},
	{"key": "idai_2019", "kind": "hurricane", "name": "Cyclone Idai", "storm": "IDAI", "year": 2019,
		"blurb": "March 2019. Mozambique."},
	# Derechos.
	{"key": "iowa_2020", "kind": "derecho", "name": "The Iowa derecho", "blurb": "10 August 2020. Cedar Rapids, then Chicago."},
	{"key": "midatlantic_2012", "kind": "derecho", "name": "The Ohio Valley to Mid-Atlantic derecho", "blurb": "29 June 2012. Fort Wayne to Washington."},
]

## The two derechos, by hand: none of the indexes has them. `points` = [utc "YYYY-MM-DDTHH:MM", lat, lon]
## of the middle of the line's leading edge, in time order; `anchor` = the point index the "here" mode
## puts over the site (the strongest wind). Every number is an ESTIMATE read off the NWS event summaries
## (Des Moines, Quad Cities, Chicago, Northern Indiana, Wakefield and Sterling offices) and the SPC's
## storm reports: times are good to about 30 minutes and places to a few tens of km, which is plenty
## for a wind that is a hundred km wide. `gust_ms` = the strongest measured gust, `peak_ms` = a sustained
## wind taken as gust / 1.4, `half_len_m` = half the length of the line at its strongest.
const DERECHOS := {
	"iowa_2020": {
		"points": [["2020-08-10T14:30", 42.0, -97.6], ["2020-08-10T15:55", 41.6, -93.7], ["2020-08-10T17:10", 41.98, -91.67],
			["2020-08-10T21:25", 41.88, -87.63], ["2020-08-11T00:30", 40.9, -84.4]],
		"anchor": 2, "gust_ms": 56.0, "peak_ms": 40.0, "half_len_m": 80000.0, "rain_mmh": 45.0,
		"note": "Estimated from the NWS summaries: a 770-mile run in about 14 hours, a gust of 126 mph at Atkins, Iowa."},
	"midatlantic_2012": {
		"points": [["2012-06-29T15:00", 41.6, -87.6], ["2012-06-29T17:00", 41.08, -85.14], ["2012-06-29T19:00", 39.96, -83.0],
			["2012-06-30T01:45", 38.9, -77.0], ["2012-06-30T04:00", 38.0, -75.5]],
		"anchor": 1, "gust_ms": 41.0, "peak_ms": 29.0, "half_len_m": 90000.0, "rain_mmh": 35.0,
		"note": "Estimated from the NWS summaries: about 700 miles in 10 hours, a gust of 91 mph at Fort Wayne, Indiana."},
}
