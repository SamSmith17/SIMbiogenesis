# Ruins: what the simulation may read (F-045 Phase 7)

Ruins and reclamation (`core/ruins/`) is a LOOK first. Phases 1 to 6 draw ageing,
plants, rubble and disaster marks on the mapped (OSM) houses, and nothing in the
simulation reads any of it. This page is the contract for letting the simulation
read a ruined house's condition. Each such reading is a **consequence**: off by
default, switched on per world by the player, one at a time.

Status: **shelter is built** (below). Sleep spaces, nav and PV are designed here
and not built.

## Rules every consequence follows

1. **One switch per consequence, all off by default.** The ruins file (WorldPaths
   kind `ruins`, one per world) carries a top-level key
   `consequences: {shelter: false, sleep: false, nav: false, pv: false}`. A file
   from before Phase 7 has no key and reads as all off. The key sits beside
   `world`, not inside it, so `RuinModel.clean_world` and the shader globals
   never see it. `RuinLayer.consequence_on(name)` / `set_consequence(name, on)`;
   an unknown name is refused.
2. **All off reproduces every pin exactly.** With every switch off no reader asks
   anything: each reader tests its switch first and returns the old answer. The
   flow-engine hash (`flow_step_bench`), the energy pins (`dc_energy_pin`,
   `fidelity_pin`), the NPC tier-equivalence pins (`crowd_cohort_selftest`) and
   the spacing probe must not move.
3. **One question, on the CPU.** A reader asks
   `RuinLayer.state_at(tag, now_y, centroid, facts)` and nothing else. It works
   the condition out with `RuinModel.effective` + `RuinModel.channels`, never from
   the shader, the mesh or a picture. It sees the world record, painted regions
   (at `centroid`), the house's own record and the disaster fields the clock has
   passed (through `own_for` / `recs_all`). `facts` are the house's street-build
   facts (wall material, wall seed, roof class, wetness) so the answer matches the
   drawn house; missing ones default to wood, 0.5, shingle, 0.5.
   `now_y` is the ruin year (`RuinRuntime.now_y()`, the world's clock as one
   number). The result is cached per tag by record revision and the year to
   `STATE_YEAR_Q` (0.01 year); it is shared, read it and never write it.
4. **No record, world off = intact.** A house with no own record, outside every
   region, with no passed disaster field and the world record off returns
   `{intact: true, roof_loss: 0, ...}`.
5. **The player's own builds are never touched** without their own record. Placed
   props (placed houses, sheds, domes, vehicles) have no ruin record; their
   shelter comes from physics rays, not from `roof_surface_at`, so no consequence
   reaches them. A placed house would only be affected once Phase 8 gives it its
   own `ruin` record, and then only through its own switch.
6. **Deterministic.** `state_at` is a pure function of the records, the facts and
   the quantised year. A scrub back returns the earlier answer.

## The candidates

| Consequence | Single reader | Threshold | Pins it can move (switch ON only) | What the player is told |
|---|---|---|---|---|
| **shelter** (built) | `Shelter.probe` (through `TerrainLoader.ruin_roof_gone(rs)` -> `RuinRuntime.roof_gone`) | `roof_loss > 0.5` (`RuinLayer.ROOF_GONE`) | ShelterFx's covered / enclosed and what follows from it: the ambient bed's rain and wind indoors, the indoor fog clearing, dust grains, the protection class NpcWeatherGate reads for people standing in such a house | Ruins panel: "Ruined roofs let the rain in"; the panel's note says a roof more than half gone lets the rain in |
| sleep spaces | `NpcPopulationBridge` where a `building` space target resolves (`SpaceRegistry` target kind `building`, `_resolve_seat_spots`) | `roof_loss > 0.5` or `wall_loss > 0.5`: the space offers no beds | NPC morale and sleep on sites whose sleep spaces are mapped houses; both tiers' equivalence pins only on such a site | A line in the space's tag row ("This house has fallen in: nobody can sleep here") and the settlement log once |
| nav | `NpcPopulationBridge._collect_nav_obstacles` (the walls handed to `NpcBuildingNav`) | `wall_loss > 0.6`: a wall stretch becomes a gap (walk through); rubble kept as blocked cells | Routes and walking cost (`NpcMetabolism`), the spacing probe on such a site | Nothing new on screen: people walk through the broken walls they can see |
| PV | The mapped roof-solar array (`TerrainLoader.add_solar_array_to_graph` / the graph array's state) | `roof_loss > 0.5`: the array is down (stowed, 0 W) | SolarUI's peak and every energy pin on a site with mapped roof solar | The array window and the graph card say "the roof under it has fallen in" |

## Shelter, as built

- Switch: `consequences.shelter`, the Ruins panel's "Ruined roofs let the rain in"
  (off by default; node `ruins_shelter`).
- Reader: `Shelter.probe`. For an OSM building under the point it now also asks
  `loader.ruin_roof_gone(rs)`. The loader returns false at once while the switch is
  off (no params resolved, nothing computed). On, it resolves the house's params
  the street way (its style and the street style pack) for the facts and asks
  `RuinRuntime.roof_gone(tag, centroid, facts)` -> `state_at(...)["roof_gone"]`.
  A roofless house falls through to the physics rays; a mapped house has no
  collider, so the point reads open (covered 0, enclosed 0) unless something
  else is overhead.
- Cost: ShelterFx probes 5 times a second; with the switch on that is one params
  resolve and a cached `state_at` lookup per probe (500 cached asks under 15 ms
  in the selftest, so well under 0.03 ms each).
- **The falling drops do not follow this switch.** The rain and snow particles
  stop on the GPU roof heightfield (`PrecipitationVfx`'s `RoofField`), which
  renders whatever is drawn. The ruin roof cut is a `discard` in the drawn roof
  shader, so the heightfield most likely sees the holes whether the switch is on
  or off, but this is **not verified**: Godot's heightfield pass may not run the
  material's discard, and the field re-renders only when it moves (4 m snaps),
  so a year change can leave the old roof in it until the camera moves. The
  switch governs the CPU answer only (sound, fog clearing, protection class).
  Making the drops follow the switch exactly is not built; it would need the
  field to re-render on a ruin change and a per-house `ruin_receive` for the
  field pass.
- Threshold vs the picture: the drawn roof falls in gradually from one end; the
  CPU answer flips at half gone. Standing under the still-drawn half of a 60 %
  gone roof reads open.
- Tests: `core/ruins/ruins_selftest.gd` (`_test_consequences`: intact with
  nothing, own / region / field records, the cache, the switch's file round
  trip, the runtime's off / on), `core/shelter_selftest.gd`
  (`_test_ruined_roof`: a stand-in loader, roof standing / fallen in, outside the
  house nothing is asked), `tools/checks/shelter_rain_check.gd` (a mapped house
  on mtvernon ruined to 300 years: off covered, on not covered, off covered).
