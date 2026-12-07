class_name WeatherProvenance
extends RefCounted

## Where a weather value comes from, in words. One set of words for the weather
## card, its hover and the source chip. `info` is WeatherService.sample_info()'s
## dictionary: {source, data_year, fetched_unix, ahead_h}. Pure.


## No weather data behind it: the numbers are an estimate.
static func is_estimate(info: Dictionary) -> bool:
	return str(info.get("source", "none")) == "none"


## `year` is the year on the game's clock, `now_unix` the real time.
static func describe(info: Dictionary, year: int, now_unix: int) -> String:
	var fetched := int(info.get("fetched_unix", 0))
	var ahead := float(info.get("ahead_h", 0.0))
	match str(info.get("source", "none")):
		"ha":
			return I18n.t("Your own sensor, through Home Assistant")
		"forecast":
			if ahead > 0.0:
				return I18n.f("Open-Meteo forecast, updated {ago}", {"ago": ago(fetched, now_unix)})
			return I18n.f("Open-Meteo weather model, updated {ago}. The archive replaces it about 6 days after.",
				{"ago": ago(fetched, now_unix)})
		"generated":
			return I18n.t("Generated weather: made up, in the style of this place's real years")
		"archive", "archive_current":
			if is_settled(info, now_unix):
				return I18n.t("Open-Meteo archive of this date (ERA5 reanalysis)")
			return I18n.t("Open-Meteo archive of this date, still preliminary")
		"archive_substitute":
			return I18n.f("No data for {year} yet: the weather of the same date in {data_year} stands in",
				{"year": str(year), "data_year": str(int(info.get("data_year", 0)))})
	return I18n.t("An estimate from the latitude and the season: no weather data for this place yet")


## The archive's last days are model output; they are replaced by the
## reanalysis about five days later.
static func is_settled(info: Dictionary, now_unix: int) -> bool:
	var fetched := int(info.get("fetched_unix", 0))
	if fetched <= 0:
		return true
	var hour_unix := float(now_unix) + float(info.get("ahead_h", 0.0)) * 3600.0
	return float(fetched) - hour_unix >= 6.0 * 86400.0


static func ago(fetched_unix: int, now_unix: int) -> String:
	if fetched_unix <= 0:
		return I18n.t("at an unknown time")
	var m := maxi(now_unix - fetched_unix, 0) / 60
	if m < 2:
		return I18n.t("just now")
	if m < 60:
		return I18n.tn("{n} minute ago", "{n} minutes ago", m)
	if m < 48 * 60:
		return I18n.tn("{n} hour ago", "{n} hours ago", m / 60)
	return I18n.tn("{n} day ago", "{n} days ago", m / 1440)
