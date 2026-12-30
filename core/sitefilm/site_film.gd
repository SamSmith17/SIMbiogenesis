class_name SiteFilm
extends RefCounted
## The site report film: what is in it and when. Pure (no nodes, no autoloads), so any site
## gets the same film from the same options. SiteFilmCapture films it, SiteFilmCanvas draws
## the words and pictures over the world.

const PRESET := "site_film"
const FPS := 30
## Chapter ids in film order: [id, seconds, name, needs a house with a plan].
const CHAPTERS := [
	["space", 14.0, "From space", false],
	["year", 27.0, "One year", false],
	["xray", 23.0, "Inside the walls", true],
	["report", 34.0, "What this site offers", false],
	["solar", 33.0, "Sun and shade", false],
	["outage", 15.0, "When the power goes out", false],
	["battery", 23.0, "A battery alone", false],
	["tandem", 34.0, "Battery and generator together", false],
	["end", 6.0, "The end", false],
]
const REPORT_STEPS := [["ratings", 9.0], ["sun", 9.0], ["climate", 8.0], ["wind", 8.0]]
const SOLAR_MONTH_S := 1.75
const TRAVEL_S := 5.0             ## the camera's way from one chapter's view to the next
const GLIDE_S := 2.5              ## the clock's way from one chapter's hour to the next
const SWAP_S := 1.3               ## the house turning to glass and back
const EPOCH_DAYS := 719162        ## 0001-01-01 to 1970-01-01
const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August",
	"September", "October", "November", "December"]


static func defaults() -> Dictionary:
	return {"preset": PRESET, "film_title": "Site report", "film_subtitle": "", "film_closing": "",
		"film_year": 2026, "film_start_hour": 9.5, "film_skip": []}


## The chapters as filmed: [{id, name, t0, dur}].
static func timeline(opts: Dictionary, has_house: bool) -> Array:
	var out: Array = []
	var t := 0.0
	var skip: Array = opts.get("film_skip", [])
	for c: Array in CHAPTERS:
		if skip.has(c[0]) or (bool(c[3]) and not has_house):
			continue
		out.append({"id": str(c[0]), "name": str(c[2]), "t0": t, "dur": float(c[1])})
		t += float(c[1])
	return out


static func seconds(line: Array) -> float:
	return 0.0 if line.is_empty() else float(line[-1]["t0"]) + float(line[-1]["dur"])


static func year_start_h(year: int) -> float:
	var u := Time.get_unix_time_from_datetime_dict({"year": year, "month": 1, "day": 1, "hour": 0, "minute": 0, "second": 0})
	return float(int(u / 86400) + EPOCH_DAYS) * 24.0


static func days_in(year: int) -> int:
	return int(round((year_start_h(year + 1) - year_start_h(year)) / 24.0))


## The instant shown at `u` (0..1) of the year chapter. Every day is a little later in the day
## than the one before, so the year also shows one whole day and night. The day number moves in
## whole days (the light would jump otherwise only by the drift, a few minutes).
static func year_hour(year: int, start_hour: float, u: float) -> float:
	var n := days_in(year)
	var d := clampf(u, 0.0, 1.0) * float(n - 1)
	return year_start_h(year) + floorf(d) * 24.0 + start_hour + 24.0 * d / float(n - 1)


## Noon-ish sweep of one day for the solar months: `u` 0..1 from hour a to hour b on the 15th.
static func month_hour(year: int, month: int, a: float, b: float, u: float) -> float:
	var u0 := Time.get_unix_time_from_datetime_dict({"year": year, "month": month, "day": 15, "hour": 0, "minute": 0, "second": 0})
	return float(int(u0 / 86400) + EPOCH_DAYS) * 24.0 + lerpf(a, b, u)


## From hour `a` to hour `b` (absolute) at `u`: the day and the hour of the day each move on
## their own, the hour the short way round, so months can go by without day and night flashing.
static func glide_hour(a: float, b: float, u: float) -> float:
	if u <= 0.0:
		return a
	if u >= 1.0:
		return b
	var da := floorf(a / 24.0)
	var db := floorf(b / 24.0)
	var ha := a - da * 24.0
	var turn := fposmod(b - db * 24.0 - ha + 12.0, 24.0) - 12.0
	return roundf(lerpf(da, db, u)) * 24.0 + fposmod(ha + turn * u, 24.0)


## The instant of the sun and shade chapter: `x` = months gone by (0..12). The days run on
## through the year while the sun crosses one way in one month and back in the next.
static func solar_hour(year: int, x: float) -> float:
	var m := clampf(x, 0.0, 11.999)
	var way := m - floorf(m)
	if int(m) % 2 == 1:
		way = 1.0 - way
	return year_start_h(year) + roundf(14.0 + 334.0 * m / 12.0) * 24.0 + lerpf(8.5, 16.5, way)


static func smooth01(x: float) -> float:
	var t := clampf(x, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Starts and ends still, with no kick.
static func ease5(x: float) -> float:
	var t := clampf(x, 0.0, 1.0)
	return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


## 0 before a, 1 after b, smooth between.
static func ramp(t: float, a: float, b: float) -> float:
	return smooth01((t - a) / maxf(b - a, 1e-6))


## Which step of the report chapter `t` is in: {id, t, dur, i}.
static func report_step(t: float) -> Dictionary:
	var a := 0.0
	for i in REPORT_STEPS.size():
		var d := float(REPORT_STEPS[i][1])
		if t < a + d or i == REPORT_STEPS.size() - 1:
			return {"id": str(REPORT_STEPS[i][0]), "t": t - a, "dur": d, "i": i}
		a += d
	return {}
