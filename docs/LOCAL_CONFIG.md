# Local configuration and secrets

This project does **not** use `.env` files in the repository. Sensitive and user-specific values are stored at **runtime** under Godot’s `user://` path (per user, per install), which is **outside** this folder.

## Do not commit

- Real Home Assistant URLs, long-lived tokens, or entity lists.
- UISP base URLs or API tokens.
- OpenTopography, Copernicus CDS, or other API keys copied from your account.
- HA CSV data exports (entity history).
- Any file copied from your machine’s Godot user data folder into the repo.
- A person's email, name or home folder in code. A service that wants a contact
  (the NWS does) gets the project's GitHub page: every player's copy sends it.
- Where somebody lives: exact coordinates, a street address, a Google Earth
  export of a real property, a photo with a GPS position. Test data uses a public
  landmark or made-up numbers.

If you need to share structure with collaborators, use the examples in [`config-templates/`](config-templates/README.md) only (placeholders, safe to commit).

## Before you push

Once per clone, install the check. It then runs by itself on every commit and
every push, and refuses when it finds something or cannot run:

```
python tools/checks/sensitive_data_audit.py --install-hooks
```

| Command (`python tools/checks/sensitive_data_audit.py …`) | What it does |
|---|---|
| *(nothing)* | Checks every file that is or would be tracked, about half a minute |
| `--redact` | Blanks emails and home folders, then checks again. Read the diff afterwards. Keys are never blanked: they have to be revoked |
| `--history` | Checks every version of every file ever committed |
| `--self-check` | Tests the rules themselves (run it after changing one) |

**What it looks for everywhere** (GitHub runs these too, `.github/workflows/sensitive-data.yml`):
emails; AWS, Google, GitHub, AI, Slack, Stripe, npm, Hugging Face, Mapillary and
Discord keys; Home Assistant tokens and cloud addresses; private keys; passwords
in web addresses or in quotes; community files; home folders; files that never
belong here (`.env`, key files, anything in `SECRET_FILES`); photos with a GPS
position; the same in commit messages. A secret added in one commit and removed in
the next is still found, because the push still carries it.

**What it looks for only on your computer:** your real values. It reads the keys
and tokens in the game's settings, environment variables named like a key, your
login name, and the coordinates and street address of each of your worlds that is
at a numbered address or an unnamed spot (towns and landmarks are not private).
They stay in memory and are never printed or saved. The files
themselves must be clean. In an older commit, an email, a name or a place that GitHub
already shows is listed but does not block. A key always blocks.

Test data that needs a position uses `48.4321, -122.1234` or `44.1234, -123.4321`
(counting digits, so anyone can see they are made up), and an address is
"1234 Made Up Road, Faketown". Real weather or map data uses a town or a landmark.

**What it cannot see:** text inside a picture, a place or a name it has no record
of, a secret that looks like an ordinary word, and what a release `.pck` holds that
is not in the repository (the art add-on). `git push --no-verify` skips it, so don't.

A new settings file that holds a secret goes in `SECRET_FILES`
(`core/sharing/asset_pack_format.gd`): asset packs and this check both read that
list. A new service with its own kind of key gets a rule and a planted sample in
the self-check. False alarms: make the value obviously fake, or list it in
`tools/checks/sensitive_data_allow.json` with a reason.

### If something leaked

1. **A key, token, password or webhook: revoke it at the service first.** Deleting
   it from the repository does not help; public repositories are copied within minutes.
2. Take it out of the files and commit.
3. It is still in the history. Not pushed yet: rewrite those commits
   (`git rebase`). Already pushed: the whole history has to be rewritten
   (`git filter-repo`), force-pushed, and GitHub asked to clear its caches. Every
   clone must then be made again, and copies other people took stay out there.

## Where settings are stored (`user://`)

| File (under `user://`) | Purpose |
|------------------------|---------|
| `ha_profiles.cfg` | **Saved Home Assistant instances: address + long-lived token each**, the default one and the auto-connect switch (Settings → **Home Assistant**; [`core/ha/ha_profiles.gd`](../core/ha/ha_profiles.gd)). Never put in a world or a shared pack |
| `ha_connection.cfg` | The old single HA connection. Migrated once into `ha_profiles.cfg` and then left alone |
| `uisp_settings.cfg` | UISP URL and API token ([`parked/uisp/uisp_connection_ui.gd`](../parked/uisp/uisp_connection_ui.gd), parked) |
| `terrain_config.cfg` | OpenTopography API key — `[opentopography] api_key=` (or the `OPENTOPOGRAPHY_API_KEY` env var) — for 30 m global DEM, 10 m USGS DEM in the US, and (academic-tier OpenTopography accounts only — see [`core/terrain/elevation_service.gd`](../core/terrain/elevation_service.gd)) 1 m USGS lidar; same key, no separate one needed. Set it from **Settings → Keys** rather than hand-editing this file. Mapillary access token ([`core/terrain/mapillary_service.gd`](../core/terrain/mapillary_service.gd)); Gemini image API key for the AI spawn-area "hero patch" — `[gemini] api_key=` / `ai_hero_enabled` / `ai_hero_half_extent_m` / `ai_image_size` (or the `GEMINI_API_KEY` env var), see [`core/terrain/ai_imagery_service.gd`](../core/terrain/ai_imagery_service.gd) |
| `keys_config.cfg` | Copernicus CDS API key ([`core/climate_projection_service.gd`](../core/climate_projection_service.gd)) |
| `weather_gen_engine.cfg` | Weather generation engine prefs ([`core/weather_service.gd`](../core/weather_service.gd)) |
| `sim_settings.cfg` | Timeline settings panel persistence ([`scenes/ui/sim_settings_controller.gd`](../scenes/ui/sim_settings_controller.gd)) |
| `ui_prefs.cfg` | Timeline UI units / track layout ([`scenes/ui/timeline_ui.gd`](../scenes/ui/timeline_ui.gd)) |
| `solar_ui_ha_entities.cfg` | The old Solar UI HA entity bindings ([`scenes/ui/solar_ui.gd`](../scenes/ui/solar_ui.gd)). Migrated into each world's Live links the first time the world opens; only the solar history-graph sensor is still read from here |
| `solar_panel_config.cfg` | Solar panel / battery config ([`scenes/ui/solar_ui.gd`](../scenes/ui/solar_ui.gd)) |
| `star_calibration.cfg` | Star LOOK prefs (brightness/twinkle/fade/glow/contrast/trails/lock) + uploaded starmap path ([`star_system.gd`](../core/astronomy/star_system.gd)). `calibration_version 2` dropped the old RA/Dec/flip/scale/drift keys: orientation is computed and the map's registration is its sidecar JSON, not a setting |
| `planet_prefs.cfg` | Planet visibility / colors ([`planets.gd`](../core/astronomy/planets.gd)) |
| `location_prefs.cfg` | Location prefs ([`main.gd`](../scenes/maps/main.gd)) |
| `climate_prefs.cfg` | Climate scenario prefs |
| `saves/` | Save index and slots ([`core/save_system.gd`](../core/save_system.gd)) |
| `mp_prefs.cfg` | Multiplayer display name + Discord invite URL ([`core/multiplayer/multiplayer_session.gd`](../core/multiplayer/multiplayer_session.gd)) |
| `mp_telemetry.log` | Local multiplayer event log. Secrets are stripped by `MpHardening.redact` before anything is written — **never bypass `log_event` to write a raw payload** |
| `discord_auth.cfg` | **Real Discord OAuth refresh token** ([`core/discord/discord_identity.gd`](../core/discord/discord_identity.gd)). Delete it to sign out |
| `discord_config.cfg` | Optional dev override: `[discord] client_id=` ([`core/discord/discord_config.gd`](../core/discord/discord_config.gd)) |
| `communities/<guild_id>.json` | Imported community files. **These carry Discord webhook URLs, which are write credentials for that channel — treat one like a server invite** |

## Discord integration — one-time setup

The game talks to Discord with **OAuth2 authorization-code + PKCE and no client
secret**, so nothing confidential ships in the binary. That only works if the
application is configured for it. Two of these steps fail with opaque errors if
missed, so do them in order:

1. <https://discord.com/developers/applications> → **New Application**.
2. **OAuth2** tab → turn **Public Client** ON. *Without this every token
   exchange returns HTTP 401 and Discord's own error text does not mention it.*
   (The game appends a hint to that error for exactly this reason.)
3. Still on **OAuth2**, add all three redirect URIs **verbatim** — the loopback
   port cannot be dynamic because Discord requires an exact registered match,
   and the game binds the first of the three that is free:
   `http://127.0.0.1:34199/cb`, `http://127.0.0.1:34200/cb`, `http://127.0.0.1:34201/cb`
4. Copy the **Application ID** (this is the `client_id`; it is *not* a secret —
   it appears in every authorize URL). Never copy the Client Secret; the game
   has no use for one.
5. In your Discord server, with **Developer Mode** on (User Settings →
   Advanced), right-click to copy the **server id**, the **voice channel id**,
   and any **role ids** you want to gate on.
6. Create a channel for session status and give it a **webhook**
   (Channel → Integrations → Webhooks). That webhook URL is how the game
   publishes and reads "who is hosting right now" with no server of ours — see
   `core/discord/directory_record.gd`.

7. In game: **Multiplayer → Security → Create a community file**, paste the ids
   and webhook URLs, press **Create & copy code**. That produces a `SMBC1:…`
   string — post it in your server. Members paste it into
   **Multiplayer → Play → Community → Import**, and from then on **Play
   together** finds whoever is hosting.

Scopes requested are deliberately minimal: `identify` and
`guilds.members.read`. The broad `guilds` scope (which would expose a member's
entire server list to whoever holds their token) is opt-in only.

⚠ **The community file contains webhook URLs, which are write credentials for
those channels.** Anyone holding it can post there and can overwrite the session
status message. Treat it like a server invite, give the status message its own
low-stakes channel, and use a *different* webhook for the chat relay so either
can be revoked without killing the other. Access control is the Discord
membership check, never the webhook.

**In-game entry point:** Timeline bottom bar → **⚙ Settings** (Keys, Home Assistant, Solar, etc.). Token fields use secret `LineEdit` with Show/Hide toggles.

To see the absolute path on your machine, run the project once and use **Project > Open User Data Folder** in the editor, or call `print(OS.get_user_data_dir())` from a temporary script.

## Home Assistant

**Settings → Home Assistant** (also from the launch hub's gear, and the timeline's **HA** chip):

1. Pick a saved instance or **+ Add an instance…**, give it a name.
2. Type the address the way your browser shows Home Assistant — `192.168.1.10:8123`,
   `http://homeassistant.local:8123`, `https://xxxx.ui.nabu.casa`. The page shows the
   WebSocket URL it will use (`…/api/websocket` is added for you).
3. Paste a **long-lived access token** (in Home Assistant: your profile → Security →
   Long-lived access tokens → Create token; it is shown only once).
4. **Connect.** The status card shows each step — address, reached Home Assistant (with
   its version), token accepted, entities. A failure says which step and why. If nothing
   answers on the port you typed, the game looks on the usual ports and offers
   **Use \<address\>** when it finds Home Assistant there. Typical case: HA behind a proxy
   on port 80, while the address still says `:8123`.

A world can use a different saved instance ("This world uses"); otherwise it uses the
default. With **Connect automatically when a world loads** on, an instance that has
connected before is reconnected on every world load.

**Live links** (Settings → Home Assistant → Open Live links…, a node's inspector →
Live twin, or a click on a Solar UI value) link any Home Assistant entity to any value
the simulation tracks:
- the site's battery, solar, load and today's solar;
- the weather station;
- each graph node's fields (power, state of charge, on / off, a tank's level…).

The sensor's unit is converted (W ↔ kW, °F → °C, mph → m/s, in/h → mm/h, gal → L…).
Links are saved **per world** (`ha_links.json` next to the world's graph): entity ids
only, never an address or token. A linked value **follows your real system only in
Live mode at 1×**; at any other speed the readings are recorded and shown as an
**HA:** track on the timeline (Tracks ▾), and the last 72 hours are filled in from
Home Assistant's own history. **Presets…** link a whole EcoWorthy inverter or Shelly
device in one step.

## Code defaults

- No Home Assistant address or token is in the code; [`core/ha/ha_profiles.gd`](../core/ha/ha_profiles.gd) only recognises the old placeholders (`YOUR_LONG_LIVED_TOKEN`) so it never migrates them.
- [`parked/uisp/uisp_api_client.gd`](../parked/uisp/uisp_api_client.gd) (parked) uses placeholder `YOUR_API_TOKEN` for `@export var api_token`. The in-game UI saves real values to `user://uisp_settings.cfg`. The check above also looks for that token in scenes and resources.

## `.gitignore`

Accidental copies of the above `*.cfg` files anywhere under the repo are ignored. Bespoke SOAK/Mars map scenes, local MapDefinition `.tres`, HA CSV exports, and the `build/` folder are also ignored. See [`.gitignore`](../.gitignore).
