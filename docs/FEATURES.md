# SIMbiogenesis — feature tour

A short visual tour of what the game can do today, one section per mode or feature, with how to open it. Every image is a screenshot from the automated feature tour (`tools\tour.ps1`), taken on the author's real sites.

**Contents** — [World](#world) · [Build](#build) · [Systems](#systems) · [People](#people) · [Labs](#labs)

<a id="world"></a>

## World

*The real place: terrain, imagery, sky, time and weather.*

<a id="globe_mode"></a>

### Globe mode

![Globe mode](tour/globe_mode.jpg)

*A 3D Earth with live clouds, rain, wind and solar zones — fly out from your site and back down.*

**How to open:** **Press Shift+L**

- Press Shift+L in a world, or Globe on the launch hub
- Drag to turn, wheel to zoom, right-drag to tilt
- Click a place for its solar zone; Create world here or Fly in

The globe draws satellite imagery with the real sun and city lights, NOAA's live infrared clouds, NASA's IMERG rain and NOAA GFS wind streamlines, all at the sim clock's time, over the NASA POWER solar zones. Close to a saved world it drapes that world's own photos, with its Sphere of Influence and map square drawn round it.

<a id="arrival"></a>

### Any place on Earth

![Any place on Earth](tour/arrival.jpg)

*Real terrain, aerial imagery and OpenStreetMap buildings for the site you pick.*

**How to open:** **Click Play → pick a world**

- Pick or create a world in the launch hub
- Walk with WASD, look with the mouse

Every world stands on a real map: an elevation model, aerial imagery draped at up to native county resolution, and the buildings, roads, water and forests from OpenStreetMap. The sun, sky and weather follow the site's real latitude, date and archived weather.

<a id="drone_view"></a>

### Survey drone

![Survey drone](tour/drone_view.jpg)

*Take off from where you stand and fly the site.*

**How to open:** **Press Tab**

- Press Tab to take off from your current view
- WASD to fly, Space / Ctrl to climb and descend, Tab or X to land

The drone lifts off from the player's own camera, so the view starts exactly where you were looking. It is the quickest way to read a site's layout before building on it.

<a id="third_person"></a>

### Third person

![Third person](tour/third_person.jpg)

*A follow camera over the shoulder, with a body that walks, runs and drives.*

**How to open:** **Press F5**

- Press F5 to switch between first and third person
- Settings → Player for distance, shoulder and body

Third person keeps every tool working: the crosshair, interaction and vehicles all read the same camera. The player's figure is posed procedurally for walking, running, jumping, driving and using tools.

<a id="day_night"></a>

### Time, sun and sky

![Time, sun and sky](tour/day_night.jpg)

*Scrub the clock: the real sun path, sunsets and twilight for the site's date.*

**How to open:** **Click the timeline**

- Drag the timeline at the bottom of the screen
- Space plays and pauses; the speed buttons run time faster

The clock is reversible: sun, moon, sky, weather and even the battery scrub backwards along exactly the curve they followed forwards. The sunlight, skylight and colour all come from one daylight model, so a sunrise fades in instead of switching on.

<a id="night_sky"></a>

### The real night sky

![The real night sky](tour/night_sky.jpg)

*Stars, planets and the moon where they really are for this site and date.*

**How to open:** **Press Home**

- Scrub the timeline to night
- Press Home to show the reference-star markers
- The ∞ speed preset turns on analemma mode (stars through daylight)

The star field is a registered Stellarium map turned by the computed sidereal time for the site's latitude, so constellations rise and set where they do outside. Planets, the moon's phase, an optional zodiac overlay and analemma planet paths all come from the same astronomy code.

<a id="planets"></a>

### Planets

![Planets](tour/planets.jpg)

*Mercury to Saturn where they really are tonight, with name tags.*

**How to open:** **Click Settings → Planets**

- Scrub the timeline to night
- Settings → Planets: name tags (off / when you look at one / always), colours, sizes

Each planet's position is solved from its orbital elements (JPL's Keplerian set) for the clock's own instant and drawn into the sky shader as a point of light. Name tags can follow the view or stay on, and the same solve draws the planets' paths in analemma mode.

<a id="moon_phases"></a>

### Moon phases

![Moon phases](tour/moon_phases.jpg)

*The real moon: where it stands and how much of it is lit, for any date.*

**How to open:** **Click the timeline**

- Scrub the timeline across a month
- Video export -> Analemma: moon, for a lunation like this one
- Settings -> Sky: moon size and phase offset

The moon's position comes from Meeus's lunar theory with topocentric parallax, and its lit fraction from the real angle between the sun and the moon. Stepping one lunar day at a time keeps it on the meridian while it waxes and wanes, and the sky behind it turns from day at new moon to deep night at full, exactly as it does outside.

<a id="analemma"></a>

### Analemma mode

![Analemma mode](tour/analemma.jpg)

*A day per frame at solar noon: the sun's figure-eight, a year of leaves, the planets and the moon.*

**How to open:** **Click ∞ on the timeline speed control**

- Click the timeline's faster button past the top speed to the ∞ preset
- Space plays; ∞×2 steps two days a frame
- Settings → Sky: solar or lunar analemma, sun / moon / planet paths, stars through daylight

The ∞ preset steps the calendar one day per frame to the site's mean solar noon, so the sun traces the analemma for the real latitude while years go by and the forest runs through its seasons — leaf-out, autumn colour and leaf drop — at the same pace. The stars stay visible through daylight, the planets' paths are sampled at the same instants (Mercury and Venus loop round the sun's figure-eight), and the lunar mode catches the moon at each transit to draw its own analemma.

<a id="aurora"></a>

### Aurora from the ground

![Aurora from the ground](tour/aurora.jpg)

*The northern lights where the real auroral oval puts them, for any night and Kp.*

**How to open:** **Click Settings → Stars & Planets → Aurora**

- Scrub the timeline to a night of a geomagnetic storm (May 2024 is one)
- Settings → Stars & Planets → Aurora sets it on or off and its brightness
- The Kp comes from NOAA and GFZ Potsdam for the clock's date

A Kp-driven auroral oval in the geomagnetic frame decides where the light is; from the ground the sky is drawn as folded curtains of green with red above, dimmed through the air near the horizon. The Kp is the real one for the clock's date (NOAA's last week and forecast, GFZ Potsdam's archive), so a historical storm replays as a storm. The tour forces the Kp (demo data).

<a id="weather"></a>

### Weather and extreme events

![Weather and extreme events](tour/weather.jpg)

*Archived and forecast weather drive the sky and its cloud types; smoke, dust and heat can be simulated.*

**How to open:** **Click Settings -> Extreme Weather**

- Weather follows Open-Meteo automatically
- Settings -> Extreme Weather -> Preview a hazard
- Microclimate on the timeline calibrates local fog and wind

Clouds, wind, temperature and rain come from the real hourly record for the site, so solar output and the look of the day match what happened. The cloud types (fair-weather cumulus, thunderstorm towers with their anvils, high ice sheets with a halo) are inferred from that record, not observed. Wildfire smoke, dust storms, damaging wind and heatwaves are resolved from alert and air-quality data — and can be previewed on demand.

<a id="location_picker"></a>

### Choose a location

![Choose a location](tour/location_picker.jpg)

*A world map with solar resource data — click anywhere to build a site there.*

**How to open:** **Press L**

- Press L for the location picker
- Click the map, search an address or type coordinates
- "Create map here" builds a new world on that spot

The picker shows the NASA POWER solar-irradiance grid over a world map. Any coordinate becomes a playable map: elevation, imagery and OSM content are fetched and cached for it, and the world's sun and weather follow it.

<a id="build"></a>

## Build

*Shape the site and put things on it.*

<a id="terrain_sculpt"></a>

### Terrain sculpting

![Terrain sculpting](tour/terrain_sculpt.jpg)

*Raise, lower, smooth, level pads, cut ramps and dig ponds at 1.5 m resolution.*

**How to open:** **Press T**

- Press T for the edit toolbar's terrain tools
- Pick Raise / Lower / Smooth / Level / Ramp / Pond on the left strip
- Each tool keeps its own radius, strength and shape

Edits are sparse height tiles over the real DEM, drawn as their own hi-res meshes with colliders, with region-scoped undo. The toolbar is a tool overlay, not a modal: you keep walking and looking while you sculpt.

<a id="vegetation"></a>

### Forests, seasons and growth

![Forests, seasons and growth](tour/vegetation.jpg)

*OSM forests become real trees that change with the seasons; paint your own.*

**How to open:** **Press V**

- Press V for the vegetation tools (Paint / Place / Clear / Select)
- Tune look… edits a species with a live preview
- Aim at a forest area and Interact to fill it with a chosen species

Mapped woods, tree rows and hedges are scattered with species picked for the site's climate. Trees leaf out, colour and drop their leaves with the real latitude and date, grow on a calendar-driven life cycle, and fade to baked impostors in the distance.

<a id="camps"></a>

### Painted camps

![Painted camps](tour/camps.jpg)

*Paint where people camp and the area fills with tents, shade and vehicles.*

**How to open:** **Press C**

- Press C for the camp tools
- Camp: brush, rectangle, lasso or polygon; Erase; Plots; Edit
- Tune look… authors a camp style and its layouts

Camps are households on a world-anchored lattice — an RV with its awning and car, tents round a canopy — kept clear of buildings, roads, water and steep ground. Painting a camp bigger adds households without moving any already standing.

<a id="water"></a>

### Streams and drainage

![Streams and drainage](tour/water.jpg)

*Mapped streams carved into the land, with real flow, drainage and culverts.*

**How to open:** **Press T** · **Click WATER section**

- Open the edit toolbar (T) and pick the WATER section
- Trace / Draw / Edit / Culvert / View tools
- View → flow shows the water moving at its Manning velocity

OSM waterways and the player's own streams are one network: carved into the terrain, drawn level in their channels, sized by real hydraulics, and fed by rain on their catchments at the clock's time. A stream can feed a turbine's penstock or a pond on the systems graph.

<a id="terraces"></a>

### Terraced fields

![Terraced fields](tour/terraces.jpg)

*Cut a hillside into level steps: rice paddies, reed beds or dry terraces, with water cascading down.*

**How to open:** **Press T** · **Click Terrace**

- Open the edit toolbar (T), pick Terrace
- Hill: click a slope — everything above the click is terraced; or draw an outline
- Click a field to change its steps, water, crop and wiring

The Terrace tool cuts a slope into level steps that follow its contours. Each step is a paddy behind a low bund: water pumped to the top fills it and spills to the next, down to the bottom. Rice, reeds or taro grow in flooded steps, potatoes or sorghum in dry ones, and each field is one node on the systems graph that takes water and gives a harvest.

<a id="prop_editor"></a>

### Placed things and the prop editor

![Placed things and the prop editor](tour/prop_editor.jpg)

*Place real equipment from the library and move it with a gumball.*

**How to open:** **Press U**

- Press U for the library and place a model
- Click a placed thing to open its editor: move / rotate gizmo, fire, model tools
- M toggles placed-props mode

Turbines, shade structures, tanks, vehicles and imported models are placed in the world and bound to their nodes on the systems graph. One editor handles every placed thing: a world/local gumball, duplicate and delete, and the model's own tools.

<a id="building_builder"></a>

### Building builder

![Building builder](tour/building_builder.jpg)

*Restyle an OSM building or design a house: roof, walls, doors, windows and a porch.*

**How to open:** **Press B**

- Aim at a building and press B, or open Building designer…
- Place a door, a window and a porch on the wall
- Place in world drops the house on the map

OSM footprints become buildings with level eaves and real roof geometry (gable, hip, pyramid) from their tags, roofs textured from the aerial photo. Doors and windows cut the wall, a porch runs along a face, and the same designer places a house of its own.

<a id="street_houses"></a>

### Houses that read as houses

![Houses that read as houses](tour/street_houses.jpg)

*Mapped houses stand at storey height with eaves and windows, light up at night, and take one style for the world.*

**How to open:** **Click House style**

- Terrain options → House style
- Or Building Builder → Style → Use for every house here

A house OSM gives no height is one storey under 120 m² and two above, with its roof rising at its real pitch. Walls carry painted windows and a door, the roof runs out past the walls as eaves, and at night some windows glow and the street shows a warm light per house from the air. One style per world (craftsman, ranch, colonial, Victorian, cottage, farmhouse, modern, mission, adobe, industrial, trailer park) sets wall materials (siding, brick, board and batten, cedar shingle, stucco), roof shapes and materials (shingle, metal, clay tile), trim, shutters, chimneys and windows; each house varies inside it and OSM tags still win.

<a id="home_backup"></a>

### Keep the heat on in a power cut

![Keep the heat on in a power cut](tour/home_backup.jpg)

*A house's panel in 3D, a generator, an interlock and the furnace that needs power to heat; then a cold week tried three ways.*

**How to open:** **Press O**

- Home designer → Services: the panel's directory, Its own utility service, the backup gear
- Place for me puts the meter, inlet, pad and generator where the rules allow
- Walk up to the panel and press Interact: the door opens, breakers switch
- Home power card: start the generator, the main breaker off, move to generator
- Outage test…: the same cold week with no backup, a generator or a battery, and a sheet for an electrician

A gas furnace needs electricity for its blower and igniter, so a power cut also stops the heat. The house's panel is drawn as it stands, each circuit's cable on its own breaker and the directory typed from the real label. Outside go the meter, a 240 V inlet, a pad and a generator with its cord, checked against the distance rules. With its own utility service the house runs on the grid or the backup, never both: in an outage someone starts the generator, turns the main off and moves the interlock, and the furnace's circuit comes back. The outage test runs the same cold week three ways and writes a worksheet for an electrician. Every number says whether it was typed, a sample or an estimate.

<a id="light_studio"></a>

### Light Studio

![Light Studio](tour/light_studio.jpg)

*Place lamps, spots, string lights, neon and moving heads; animate them.*

**How to open:** **Press J**

- Press J for the Light Studio dock
- Omni / Spot / String tools; drag the gumball to move
- Linked styles restyle every light that shares them

Lights are placed on surfaces, strung between pins or hung as moving fixtures with programmed sweeps. Strings run LED chases on the GPU in step with real lights, and any light can react to the music at a stage.

<a id="vehicles"></a>

### Vehicles

![Vehicles](tour/vehicles.jpg)

*Place a golf cart, EUC, skid steer, camper van or tool bus — and drive it.*

**How to open:** **Press O** · **Click Library → Vehicles**

- Library (U) → Vehicles tab → place one
- Aim at it and Interact to get in; X to get out
- F5 for the chase camera

Placed vehicles use the same riding code as the scene vehicles, with a real collision footprint, a chase camera in third person, and an electric battery that drains with distance and trickle-charges while parked.

<a id="forklift"></a>

### Forklift

![Forklift](tour/forklift.jpg)

*Drive a forklift, lift pallets and crates; crews use it to unload heavy deliveries.*

**How to open:** **Press O** · **Click Library → Vehicles**

- Library (U) → Vehicles tab → Forklift
- Aim at it and Interact to get in; PgUp / PgDn raise and lower the forks
- Crews unload anything over 60 kg (forklift class) with it

A 2.5 t counterbalance forklift with a working mast. Drive the forks under a pallet and lift it, or let a crew run a delivery: heavy crates come off the container on the forks while the light ones are carried by hand.

<a id="scad_store"></a>

### Parametric hardware store

![Parametric hardware store](tour/scad_store.jpg)

*Customise OpenSCAD parts, render them to STL and place them in the world.*

**How to open:** **Press H**

- Press H for the store
- Pick a part, adjust its parameters, render, place

A catalogue of licence-checked OpenSCAD designs with their Customizer parameters exposed as controls. Parts render through headless OpenSCAD to STL meshes that can be placed like any other model.

<a id="mud_printer"></a>

### Mud printer

![Mud printer](tour/mud_printer.jpg)

*A gantry printer for mud and clay: design a building, slice it, and watch it print.*

**How to open:** **Press U**

- Press U for the library → Tools → Mud Printer, and place it
- Aim at the printer + Interact: the 3D print setup
- Design building… draws rooms, walls and doorways; Print starts the job, Export GRBL writes the G-code

Additive machines are placed in the world and bound to a node on the systems graph. The print setup previews a part on the bed with its toolpath layer by layer; the building designer turns a floor plan into cambered, infilled walls and exports volumetric GRBL G-code. A started print rises bead by bead in the world on the sim clock — scrub the timeline and it builds or un-builds — and dries from wet to dry colour in place.

<a id="pallet_rack"></a>

### Pallet rack builder

![Pallet rack builder](tour/pallet_rack.jpg)

*Design pallet-rack buildings — decks, walls, doors, stairs, railings and solar slopes — and place them.*

**How to open:** **Press P**

- Press the pallet-rack key, or Library → Structures → Pallet Rack
- Change bays, columns, levels and beams; click parts in the preview to edit them
- Add to the structure: pick Door, Window, Stairs, Solar slope, Greenhouse, Railing or Courtyard, then click where it goes
- Load a built-in design or save your own; save single elements as presets
- Place in world; click a placed rack → Edit rack… to change it in place

A parametric racking designer with real upright, beam and decking sizes. Doors and windows cut their own holes in the plywood walls, stairs climb to any deck, railings follow every open deck edge, and a sloped array of solar panels or greenhouse glazing can lean on any face, bay by bay. Designs and single elements save to a library. The finished rack is placed as one prop with collision, and its solar panels join the system graph.

<a id="flatpack"></a>

### Flat-pack furniture

![Flat-pack furniture](tour/flatpack.jpg)

*Design slotted plywood furniture, see it nested on 4×8 sheets, and export DXF / SVG cut files.*

**How to open:** **Click Flat-pack furniture designer…**

- Library → Structures → Flat-pack furniture designer…
- Pick a sofa, bench, stool, table, chair or lounger, or one of the built-in designs
- Change the sizes, the plywood, the bit and the joinery; every slot is worked out from the assembly
- Sheets shows the parts nested as they will be cut; Export DXF + SVG writes the files
- Place in world: people sit on benches and sleep on the daybed

A parametric designer for the slot-together plywood furniture seen all over Burning Man. Each piece is a set of flat parts; the designer intersects them in 3D and cuts the half-lap slots, mortises and wedge holes where they meet, sized to the plywood's real thickness plus clearance, with dogbones for the router bit. The parts nest onto sheets, the cut list gives every size, and one DXF and SVG per sheet goes straight to a CNC. The sample sofa sets up upright, reclined or flat as a daybed from the same twelve parts.

<a id="domelab"></a>

### Dome & zome designer

![Dome & zome designer](tour/domelab.jpg)

*Design geodesic domes, zomes and helical zomes in conduit, hubs, flat bars, rotegrity slats or folded, bolted plates with windows; get the strut schedule, hub templates and cut files.*

**How to open:** **Click Dome & zome designer…**

- Library → Structures → Dome & zome designer…
- Pick Geodesic, Zome or Helical zome, a connector system, or a built-in design
- Plates fold their flanges in to meet the neighbour's back to back; set the bend radius, the openings and their glazing
- Set the class, frequency, truncation, radius, the strut stock, the hubs and the covering
- Parts lists every strut, hub and panel type; the schedule carries chord factors, cut lengths, bends and hub arm angles
- Export writes DXF / SVG per sheet and hub template, the strut and BOM CSVs and the whole design as JSON
- Place in world: a dome people can shelter under, which packs to its strut bundle

A parametric designer for nearly any dome: Class I, II and III geodesic subdivisions of the icosahedron, octahedron and tetrahedron, truncated at any ring and stretched into ellipsoids; polar-zonohedron zomes of any order; the helix zome, the zonohedron's smooth limit built from continuous curved ribs; and helical zomes, the zonohedron swept round a helix like stacked cubes. Five ways to join them — flattened conduit on a bolt, rigid struts into socket or star-plate hubs, flat bars bent to the curve, hubless rotegrity slats, or folded plates with no struts at all — each worked out from the geometry alone: dips, bends, hub arm patterns, arc lengths, flange folds. The chord factors match the published tables, the bill of materials counts stock lengths and bolts, and the files go straight to a saw, a drill press or a CNC.

<a id="gantrylab"></a>

### CNC gantry designer

![CNC gantry designer](tour/gantrylab.jpg)

*Design a 3D printer, router, laser or plotter from V-slot extrusion: seven kinematics, real parts, the motor maths, G-code played at true speed, a priced BOM and a Klipper / Marlin / grbl config.*

**How to open:** **Click CNC gantry designer…**

- Library → Structures → CNC gantry designer…
- Pick what it is for, or a pattern (bed-slinger, Cartesian XY, CoreXY, CoreXZ, H-bot, delta, router) or a built-in machine
- Size the work volume; choose the extrusion, guides, drives, motors, board, tool and bed
- Kinematics: jog the tool and read what each motor does (A = X + Y on a CoreXY)
- Simulate: a sample program or your own .gcode plays through the planner at real speed; send it to the placed machine
- Checks: step rate, torque, belt stretch, gantry sag, screw whip, delta reach; Files: printer.cfg, Configuration.h, grbl $, BOM, cut list

A parametric designer for CNC gantries in the OpenBuilds / RepRap vocabulary: V-slot 2020 to C-Beam, V-wheels or linear rails, GT2 belts, lead and ball screws, NEMA 17 to 34, the boards from RAMPS to Klipper, hotends, pellet and clay extruders, spindles and lasers. Seven kinematic patterns each with their reasons, and the maths behind them made visible: jog the tool and watch the CoreXY motors turn against each other, the delta carriages climb their towers. Real G-code — a calibration cube, a spiral vase, a router pocket, your own file — runs through a trapezoid motion planner at true speed, with every corner slow-down, so the machine's limits can be seen before it is built. The checks are the engineering: step rate against the board, torque against the moving mass, belt stretch, gantry sag, screw whip, delta reach. The bill of materials prices every part and packs the cut list into stock lengths; the exported printer.cfg, Configuration.h and grbl settings carry the same numbers the simulation ran on. Placed in the world, the machine runs the job on the site's clock, drawing filament, flake or clay and power on the systems graph.

<a id="toroidlab"></a>

### Toroid designer

![Toroid designer](tour/toroidlab.jpg)

*Design bent-tube toroids on pipe fittings: size, ribs, rings, bracing and tension lines, a pleated correx canopy and a ring of solar panels; get the cut list with every bend, bend templates and the canopy's cut sheets.*

**How to open:** **Click Toroid designer…**

- Library → Structures → Toroid designer…
- Set the inner and outer radius, the height, the rib count and the tube
- Add rings by their angle on the rib circle, and X, diagonal or zigzag bracing or tension lines between any two
- Shape the origami canopy (edges, peak, pleat depths, flange, bolts) and see its pieces nested on 4' × 8' sheets
- Pick the panels and their wiring (series × parallel); placed in the world they join the graph
- Export writes the canopy sheets as DXF / SVG, a full-size bend template per tube, the CSVs and the cut sheet

A parametric designer for ring-shaped shade structures. Every rib is the same circle swept round the axis and cut by the ground, bent from tube in a few equal arcs and joined with tees, crosses, couplers and crossover clamps; rings run round it at any angle, and braces or tension lines tie any two rings together. Under the ribs hangs an origami canopy: each bay a diamond pleat folded from scored corrugated plastic, flanged and bolted to its neighbours. Over the crown, flexible panels bend to the frame and wire into strings that land on the systems graph. The reference build — 24 ribs of 1" mild steel, 48 sheets of 10 mm correx and 24 × 100 W panels in 6S × 4P — is a built-in design.

<a id="pvlab"></a>

### Solar designer

![Solar designer](tour/pvlab.jpg)

*Build an exact twin of your real solar panels — cells, size in mm, frame, backsheet, junction box, leads and connector — then rack them (2x4s, Unistrut, aluminium rail or a tracker), wire the strings and watch the amps, volts and watts, shade included.*

**How to open:** **Click Solar designer…**

- Library → Structures → Solar designer…
- Cell tab: technology, wafer size, half-cut or full, busbars, colour
- Panel tab: size in mm, frame, backsheet, glass, junction box, leads, the data sheet's numbers
- Array tab: rows, mount, rack material, tilt or tracker; click modules to paint strings
- Pick the controller and each string's cold-morning Voc and hot-noon Vmp are checked against it
- Place it on the ground, a roof or a structure; on the graph each MPPT input is one node with its strings inside

A parametric designer for the solar you actually own. Every cell is drawn to the millimetre by a shader — mono or poly, half-cut or full, busbars and fingers — and the module's electrics come from its cells or from the data sheet you type in. Arrays sit on racks of real members (2x4s, Unistrut, aluminium rail) with a span check, or on single-axis trackers that follow the sun and backtrack. Shade is checked substring by substring and run through a bypass-diode I–V model, so one leaf on one cell costs what it really does. Placed on the ground, a roof or a structure, the array lands on the systems graph as one node per MPPT input with every string of panels inside.

<a id="solar_tracking"></a>

### Trackers vs fixed racks

![Trackers vs fixed racks](tour/solar_tracking.jpg)

*Place a designed array in the world and watch a single-axis tracker follow the sun while a fixed rack stands still.*

**How to open:** **Click Solar designer → Place in world**

- Solar designer → Place in world
- Trackers turn their rows to the sun and back-track so no row shades the next
- The graph's solar numbers follow the real angles through the day

A designed array is a real object in the world. A fixed rack faces one way all day; the tracker turns its rows east to west with the sun and backtracks at the ends of the day so no row shades the next, which is why it makes more power on the same ground.

<a id="peltonlab"></a>

### Pelton wheel designer

![Pelton wheel designer](tour/peltonlab.jpg)

*Design a micro-hydro Pelton turbine round the common cup: how many cups, how big the wheel, the side discs, hub and bolt pattern, the jets, the housing, bearings, drive and generator — with the speed, power and strength worked out as you go.*

**How to open:** **Click Pelton wheel designer…**

- Library → Structures → Pelton wheel designer…, or the Hydro Lab's Design Pelton wheel… on a Pelton turbine
- Wheel: the cup count, the overall diameter and the cup size; Set cups by the 15 + m/2 rule
- Rotor: the side discs that clamp the cup tabs, the shaft, the hub flange and its bolt pattern
- Jets, housing (auto-sized round the wheel), a horizontal or vertical shaft
- Shaft, bearings and drive: pillow blocks or flange units, a coupler, V-belt, timing belt or gears; Match the ratio to the generator
- Performance: power and speed against the wheel's size and its cups; Apply writes the wheel onto the Hydro Lab's turbine

Every wheel here is built from the same cup — the common split bucket with one root tab, scaled whole — so the design is about the wheel round it. The cups' pitch circle and the jet set the speed (rpm = 60·2·0.46·v / π·PCD): a bigger wheel turns slower with more torque, the same water making the same shaft power, and the gearing then decides whether the generator is anywhere near its rated speed. The textbook proportions are checked as you go — jet ratio, cup width against the jet, 15 + m/2 cups, how many fit before their tabs touch — and so is the strength: the pull on the cup bolts at runaway, the tabs, the discs, the hub bolts with the jet stalled, the shaft under bending and torsion, the bearings' life, the coupler, the belt, the generator's speed limit and whether it makes enough volts to charge the bank. Opened from the Hydro Lab it designs that turbine against its real head and penstock, and Apply puts the designed machine on the map with its efficiencies on the graph; the disc and spacer come out as DXF and SVG cut files with every bolt hole.

<a id="windlab"></a>

### Wind turbine designer

![Wind turbine designer](tour/windlab.jpg)

*Design a small wind turbine — Ugrinsky, Savonius, Lenz2, Darrieus, helical, a propeller or a farm windmill — and see its power curve, the wind it starts in, the gearing and generator that suit your site, and the sheets to cut and score or the blades to print.*

**How to open:** **Click Wind turbine designer…**

- Library → Structures → Wind turbine designer…, or Design wind turbine… on a wind node's inspector
- Pick a built-in — the Lawn-sign Ugrinsky comes out of one 18 × 24 in corrugated plastic sign
- Rotor: size it, and its own proportions (the Ugrinsky's semicircle S and tail arc L, a Savonius's overlap, a propeller's tip speed ratio and airfoil)
- Made from, mount, drive: sheet or printed blades, the mast, a timing belt or gears; Match the gearing
- Generator and load: steppers to PMAs into a battery, an MPPT or a dump load; Rank every generator
- Power, Cut & print, Gearing & motors tabs; Export files, Make on a machine…, Apply / Place in world

A rotor turns a fraction Cp of the wind's ½ρAv³ into shaft power at its best tip speed ratio: drag rotors like the Savonius and the Ugrinsky near λ 0.5–1, lift rotors like the Darrieus and the propeller near λ 3–7. The designer works each one out — the Ugrinsky from the published optimisation of its semicircle and tail arc, the propeller's tapered, twisted blades from blade element theory — then finds where the rotor's torque meets the generator's at every wind speed: a stepper's cogging decides the wind it starts in, its inductance caps its current, a battery holds a PMA's speed and can stall a Darrieus, an MPPT holds the rotor at its best. The power curve and the site's wind give the year's energy; Match the gearing and Rank every generator find the drive and motor that make the most there. The lawn-sign build — two scored S-blades and two hub discs clamping a NEMA 17, all from one sign — scales to any size, nested on whatever sheet you have. Out come DXF and SVG cut sheets with the score lines, printable STLs, and a power curve the systems graph runs on.

<a id="vehiclelab"></a>

### Vehicle designer

![Vehicle designer](tour/vehiclelab.jpg)

*Build a twin of your van, skoolie, RV or box truck from its real chassis and body, paint it, bolt fans, AC, Starlink and solar onto it, and park it at camp: people sleep in its beds and cook in its galley.*

**How to open:** **Click Vehicle designer…**

- Library → Vehicles → Vehicle designer…
- Pick a type, then its chassis and its body on their own (an E-450 dually under a fiberglass shuttle box)
- Set the body's length, width, roof height and roof shape, its windows and doors, its paint or a wrap image
- Arm a roof fan, an AC unit, solar panels or an awning and click where it goes; drag it to move it, Del removes it
- Cutaway or Plan shows the inside: arm a bed, galley, fridge, shower or battery and click the floor; drag to move, R turns it
- The checks want a 50 cm way in from a door to every bed and fixture, room to sit up in bed and to stand in the shower
- Its battery, solar, loads and water tanks become one node on the system graph; its shower and galley draw on its own tank
- Type the one-way miles: the round trip in gallons (or kWh) and dollars from a road-load model
- Place in world: drive it, and the camp's people sleep in its beds

Eleven kinds of converted vehicle — camper and cargo vans, shuttle and school buses, step vans, ambulances, Class C and Class A RVs, box trucks, travel trailers and a semi with a container home — each from a real chassis (wheelbase, tyres, duals, tank, weight rating, steering lock) under a body you size yourself. Roof items snap to the crown of the roof or the sides, solar comes as real modules in rows and columns, and a model of your own vehicle can be laid over the parametric one. Fuel use comes from rolling resistance and drag, and lands inside each chassis' real-world mpg.

<a id="walk_in_vehicle"></a>

### Step inside

![Step inside](tour/walk_in_vehicle.jpg)

*Open a van's or a bus's door and walk through the rooms you designed.*

**How to open:** **Press O**

- Library → Vehicles → place a van, bus, RV or trailer
- Aim at one of its doors and press Interact: it opens
- Walk up and in; Interact on a door again shuts it
- Interact anywhere else on the vehicle drives it (the doors shut themselves)

Every living vehicle is a real room. Its doors are leaves that swing, fold or slide open, its windows are glass you can see through from both sides, and the bed, galley and benches from the designer stand where you put them. Open a door, walk in, and look out at the camp from where the people who live there do.

<a id="tclab"></a>

### Tri-clamp designer

![Tri-clamp designer](tour/tclab.jpg)

*Snap standard tri-clamp fittings together into process runs, design vessels with nozzles you drag round the shell, and place the result — like the biochar reactor and its condenser — on the map with its ends as pipe ports.*

**How to open:** **Click Tri-clamp designer…**

- Library → Structures → Tri-clamp designer…, or Edit tri-clamp assembly… on a placed one
- Pick a clamp size and a part, then click an open end: it snaps on with a gasket and a clamp (Tab: which end, R: roll)
- Vessel / tank: shell, heads, lid, jacket, legs and internals; + Clamp nozzle, then drag the nozzle round the shell
- Label an open end and say what it carries; On the graph turns the assembly into a graph node
- Cutaway to see inside; Export files; Place in world

Tri-clamp (sanitary) fittings join on a clamp face: two ferrules, a gasket and a hinged clamp. The designer draws every part from the ASME BPE inch sizes — spools, 90° and 45° elbows, tees, crosses, reducers, adapters, sight glasses, dephlegmators, butterfly and ball valves with their actuators, gauges, strainers and cartridge housings — and snaps them end to end, checking that clamp faces match, that loops close and that nothing runs into anything. Vessels are parts too: a shell, heads and a lid, a jacket, legs and what is inside, with nozzles you drag round the shell. The biochar reactor preset rebuilds a real jacketed boiler with its retort can and its three-column condenser to within a few millimetres of the model it came from. Placed on the map it is one prop: its labelled ends are pipe ports, and it is the graph's Biochar Reactor node, so the woodgas line you draw in 3D starts on the woodgas fitting.

<a id="tc_process"></a>

### TC Process Lab

![TC Process Lab](tour/tc_process.jpg)

*Run what happens inside a tri-clamp assembly: heat a charge, watch it dry, pyrolyse, boil and distil, see the gas and liquids move, and automate it with the same rules as Home Assistant.*

**How to open:** **Click Process**

- In the Tri-clamp designer press Process under the 3D view
- Play, or Run the whole batch and drag the chart to scrub through it
- Section / X-ray show what is inside; click a part to see its contents; Molecules shows them up close
- Control: sensors, switches and automations that run in the model; Copy as Home Assistant YAML
- Use this run on the graph fits the batch onto a placed reactor's node

Every part of a tri-clamp design is also a volume of gas and liquid: the lab joins them into a network and steps it — heat from the elements spreading through the charge, water boiling off ahead of a pyrolysis front, wood breaking into char, tar and gas (Miller & Bellan's kinetics), the pressure pushing the vapour into the condensers, water and tar running down to the traps, burnable gas at the outlet. The energy and mass ledgers close to a fraction of a percent. Cut it open to see the fronts in the charge and the gas in the pipes, look at the molecules reacting, and switch the elements with the same rules the rest of the game uses. The same lab distils a wash in the pot still, boils the kettle, cracks plastic pellets into oil and wax in the retort, and runs a genset from a gas holder.

<a id="esplab"></a>

### ESP board designer

![ESP board designer](tour/esplab.jpg)

*Pick an ESPHome board, add sensors and actuators, and the tool wires them to the right pins, writes the ESPHome YAML and runs a twin that reports what the real board will.*

**How to open:** **Click ESP board designer (ESPHome)…**

- Library → Structures → ESP board designer (ESPHome)…, or Edit board… on a placed one
- Pick a board, click parts to add them: I2C, SPI, UART, 1-Wire and analog pins are chosen for you
- Drag a part's pin onto a board pin to wire it yourself; the checks say what is wrong and why
- ESPHome YAML: copy it or export the files (Wi-Fi and keys stay in secrets.yaml)
- Compare: lay the real board's Home Assistant history over the twin, then calibrate

Eighteen ESPHome boards (ESP32, S2, S3, C3, C6, ESP8266, Pico W and screen boards) and sixty-odd modules, each with its real pinout and its protocol. The tool shares the I2C bus and moves a part to its other address on a clash, gives every SPI device its own chip select, keeps the logger's UART free, puts analog parts on ADC pins that work with Wi-Fi on, and warns about strapping pins and 5 V signals. The YAML it writes passes ESPHome's own validator. A simulated twin names its entities exactly as Home Assistant will and reads the world at its spot with each part's own resolution and accuracy, so the Compare tab can lay the real board's history over it and write a calibration.

<a id="earthship"></a>

### Earthships and rooms in the ground

![Earthships and rooms in the ground](tour/earthship.jpg)

*Design an Earthship, place it, and walk down into it: the ground opens over its rooms, earth is piled against its back to the roof, and the front is dug down to the floor.*

**How to open:** **Click Earthship designer…**

- Library → Designers → Earthship designer…
- Pick a layout, the number of U rooms, their size, how far the floor sits below the ground and the greenhouse's glass angle (Best for this site)
- Place in world: the terrain opens over the rooms, berms rise on the back and ends, a cut and a ramp lead down to the door
- Any placed model can do the same: prop editor → Earthworks (sink, opening, berms per side, a daylight side and a ramp)
- A house from the Building Builder can have a basement with a walkout or an areaway
- Rain runs off the roof (Roof water to the graph fills a cistern); inside stays near the soil's temperature

Earthships are built into the ground: walls of rammed tyres, the back and ends buried to the roof, a sloped wall of glass facing the sun. The designer draws one from a few numbers and works out the earth it needs. Placed, it asks the terrain for an opening over its rooms, berms against its walls and a cut with a ramp down to the door, and the ground follows it when it moves. You walk down the ramp and in; rain runs off the roof into its cisterns, and the rooms sit near the temperature of the soil at that depth. The same earthworks sink any placed model, and give houses their basements.

<a id="greenhouse"></a>

### Greenhouses

![Greenhouses](tour/greenhouse.jpg)

*Design a greenhouse (gable, lean-to, hoop, gothic arch or dome), lay out its beds and crops, add lamps, vents, fans, water barrels and gutters, see a year of the climate inside, and place it: the beds move with the house, and on the graph it is one node that runs its own temperature and humidity.*

**How to open:** **Click Greenhouse designer…**

- Library → Designers → Greenhouse designer…
- Pick a form and its size, the glazing, vents, fans, heater, shade cloth, how deep it is dug in and how many water barrels it holds
- Plan tab: click a bed to set its crops, a FarmBot gantry or grow lamps; drag it to move it, drag on the floor to draw one
- Climate tab: a year at the site hour by hour — inside against outside, vent and heater hours, lamp energy, rain off the roof, the harvest
- Place in world: the house and every bed, gantry and lamp rack in it move, pack and delete as one
- On the graph it is one node (inside °C, RH, light); open it to see its beds, lamps, fans, barrels, roof and tank

A greenhouse is a climate you build. The designer draws gable, lean-to, hoop, gothic and geodesic houses with their beds inside, and runs a year of weather through the design: sun through each pane, heat lost through the skin and to a clear night sky, the earth around a sunk house, water barrels storing the day's warmth, vents and fans under a controller, the crops' transpiration and the water condensing on the glass. Placed, the beds, FarmBot gantries and lamp racks are part of the house; the graph runs the same climate and grows each bed from it.

<a id="farmbot"></a>

### Garden robots (FarmBot)

![Garden robots (FarmBot)](tour/farmbot.jpg)

*Lay out a raised bed of any size with a gantry robot: pick the crops and how they pack, and watch the robot's day: watering, seeding, weeding, photos.*

**How to open:** **Click Garden robots (FarmBot)**

- Library → Structures → Garden robots (FarmBot)
- Pick a design, or change the bed size, the crop mix and the packing
- Play the day: the gantry moves axis by axis like the real firmware
- See hours saved a year and the payback against doing it by hand

A FarmBot-style gantry robot on a raised bed of any size. The designer lays out the crops by their real spacing, in rows, blocks or interleaved, hex or square packed, then plays the robot's day move by move with the real firmware's per-axis motion: watering, seeding, weeding and photo surveys, and tells you the hours saved and the payback against the same work by hand.

<a id="battery_lab"></a>

### Battery Lab

![Battery Lab](tour/battery_lab.jpg)

*Build a solar battery from its cells and a bank from its packs; watch the BMS protect it on a test bench, then place the bank and its limits drive the live sim.*

**How to open:** **Click Solar batteries**

- Library → Designers → Solar batteries, or Design this battery… on a graph battery
- Pack: chemistry, cells in series and parallel, BMS, case; the cutaway shows cells, busbars and balance wires
- BMS & test: charge, discharge, a frozen morning, an overload, a short; every trip in the log
- Bank: packs in a cabinet, on a wall, shelf or cart; cables sized and measured, fuses picked, checks
- Place bank in world: its graph battery carries the BMS limits the live sim honours

Lead-acid (flooded, AGM, gel) and lithium (LFP, NMC) from real cells and blocks, in every form: car batteries, drop-ins, server-rack packs, wall units, rolling units and DIY boxes. The pack is drawn down to its cells, busbars, balance leads and BMS. The bench runs the BMS cell by cell: over- and under-voltage, charge and discharge current, short circuit, temperature, balancing, each with its delay and release. A bank sizes its cables for current and voltage drop, picks fuses that can break its fault current, and checks what a real installer would. Placed in the world, its charge and discharge limits, and its refusal to charge below freezing, are what the live simulation uses.

<a id="controller_lab"></a>

### Controller Lab

![Controller Lab](tour/controller_lab.jpg)

*Design charge controllers, inverters and hybrids down to their wiring bay and terminals, and inspect the solar chain's wiring sheet.*

**How to open:** **Click Solar controllers**

- Library -> Designers -> Solar controllers, or Design this controller... on a graph controller
- Unit: enclosure, heatsinks, wiring bay cover, and connectors placed right on the faces
- Terminals: 2D front and bay terminal drawing with fanned conductor labels, exportable as SVG
- Panels > Controller > Battery bar: hop straight between the linked labs or open the chain's Sheet

Every library MPPT and hybrid inverter has a real 3D enclosure, heatsink, mounting tabs and terminal bay in the Controller Lab. Open the bay cover to see the battery studs, PV MC4s or breaker blocks, place or slide connectors from the shared connector kit, switch to the Terminals tab for an installer-grade wiring drawing, or open the chain's Sheet to place fuses, breakers, shunts and busbars across Panels, Controller and Battery.

<a id="netlab"></a>

### Network Designer

![Network Designer](tour/netlab.jpg)

*Design the camp's network: internet uplink, router, Home Assistant server, switches, PoE and access points, wired up, powered and costed, with checks that explain and fix.*

**How to open:** **Click Network**

- Library → Designers → Network
- Design it for me…: say how the camp gets online and what needs connecting
- Add device, then drag from a port to another port to run a cable
- Checks: Why? explains, Fix lets the designer solve it
- Apply to site: every device becomes a load on the graph, its watts on the battery

A reduced set of the Ubiquiti gear camps actually use (UniFi and UISP), Starlink, LTE and generic routers, switches, servers and boards. The designer works out which port powers what over PoE (and refuses passive 24 V into a plain port), every switch's PoE budget, what each device draws at the wall through its adapter, what reaches the server and the internet, and what one failure takes down. The diagram reads like a maker's wiring sheet; the studio stands the gear on a shelf and a mast; the build list prices it. Applied to the site, the network is a load on the graph like any other.

<a id="displaylab"></a>

### Display Lab

![Display Lab](tour/displaylab.jpg)

*Screens and projectors designed from their spec sheets: what a projector rig lights on a sphere, the picture size a throw gives, a TV glowing in the dark, and its watts on the graph.*

**How to open:** **Click Display Lab**

- Library → Designers → Screens and projectors
- Sphere: add projectors round it; the studio marks the dark spot nothing lights
- Display: pick a screen or projector, set its brightness, see it lit at night
- Place in world: a screen glows and lights the room; a projector throws its picture on the wall
- Its graph node bills the sheet watts at the brightness you set

Numbers come from the spec sheet you type in (the built-ins are estimates and say so): throw ratio, lens shift, lumens, watts. The Sphere tab solves how much of a globe a ring of projectors covers and names the dark spot; the Flat wall tab gives the picture size and light at a distance; the Display tab lights one screen the way the game would. Placed, a screen is an appliance on the graph drawing its watts scaled by brightness, and a projector's picture lands on whatever it faces.

<a id="systems"></a>

## Systems

*The resource-flow graph and the tools that design it.*

<a id="graph_freeform"></a>

### The systems graph

![The systems graph](tour/graph_freeform.jpg)

*Every panel, battery, tank, turbine and habitat as nodes, with power and water flowing.*

**How to open:** **Press G**

- Press G to open the graph
- Drag parts from the library on the left; wire ports together
- Click a node for its inspector; Ctrl+G groups into a super-node

The graph is the core game surface: a schematic of the resource flows on the site. Solar strings are checked against the controller's voltage window, batteries form real series/parallel banks, water moves through tanks, ponds and turbines, and it all keeps simulating with the graph closed.

<a id="graph_tools"></a>

### Graph tools: Tidy and show-only views

![Graph tools: Tidy and show-only views](tour/graph_tools.jpg)

*Lay the graph out in one click, then show only the power, or only the water.*

**How to open:** **Press G**

- Press G, then Layout ▾ → Tidy (Live keeps it laid out as you edit)
- Show ▾ → Power / Water / Food & waste / Fuel & heat, or tick your own
- Library → In the world: what is built but not on the graph yet

Tidy is a force layout whose direction comes from the ports — inputs on top, outputs below — so sources settle above controllers above storage above loads, solar arrays move as one block, and pinned nodes stay put. Show-only views hide every node and wire outside the chosen kinds of flow without removing anything, and the library's In the world drawer lists what is placed on the site but not yet on the graph.

<a id="render_sim"></a>

### Render the simulation ahead

![Render the simulation ahead](tour/render_sim.jpg)

*Pre-compute the next day of the whole site, then play it back from the cache.*

**How to open:** **Click Render**

- Ctrl-drag a range on the timeline (or leave it: the next 24 h)
- Click Render on the timeline bar
- The green strip above the clips is what plays back without computing

The simulation is a deterministic function of sim time, so a stretch of it can be rendered ahead — battery, tanks, hydro, camp power and the people's supplies — and then scrubbed or played back from the cache while you explore in first person. A green strip above the clips marks what is rendered; editing the graph cuts it at the playhead, as Premiere drops a stale preview.

<a id="festival_systems"></a>

### A festival of systems

![A festival of systems](tour/festival_systems.jpg)

*Every camp and vehicle is its own power system: see them all at once, then scroll into one.*

**How to open:** **Press G**

- Press G: each camp is a tile with a status ring
- Scroll into a camp to see its own tanks and power; Esc comes back out
- View ▾ → Festival board lists what is going wrong, worst first

A festival site holds dozens of power systems: the player's own, every camp's and every living vehicle's. Far out each one is a tile whose ring shows power, water, food and people; closer in a card shows its interior live, and one more scroll goes inside with no jump. The dashboard follows the system you are in, and the Festival board ranks every system by what needs attention.

<a id="graph_ring_3d"></a>

### The ring in 3D: a cell, or a torus

![The ring in 3D: a cell, or a torus](tour/graph_ring_3d.jpg)

*See the ring arrangement as nested spheres or a torus and orbit it with Ctrl+drag.*

**How to open:** **Press G**

- Press G, then Layout ▾ → Ring in 3D → nested spheres or torus
- Ctrl+drag to orbit, drag a card to move it over its shell
- Double-click a group to open it; Esc comes back out

The ring arrangement seen in space. As nested spheres the graph reads as a cell: the machines spread evenly over an outer membrane, one band per system, the stores they share on an inner nucleus, each toward the machines it is wired to, the people at the centre and the wires running through the inside. As a torus the machines run round its outer circumference at their ring angles and the stores round its inner edge. Ctrl+drag orbits; nothing about the flat graph changes.

<a id="element_lens"></a>

### Where the nitrogen goes

![Where the nitrogen goes](tour/element_lens.jpg)

*Colour every wire by the element it carries and follow it through the site.*

**How to open:** **Press G**

- Press G, then Show ▾ → Colour by element → Nitrogen (or water, carbon …)
- Show ▾ → Where it goes… follows it from source to sink
- Timeline → Tracks ▾ → Add water & nutrients track

Every kind of resource is made of something: urine of water, urea and salts; food of protein, fat and starch; down to carbon, nitrogen, phosphorus and potassium. Colour the graph by one of them and each wire shows how much of it it carries, with dotted stubs where people breathe it out or plants take it from the air. Where it goes follows it through the site as a Sankey, over the hours the clock has run, and the timeline can track what the stores hold and how much used water comes back clean.

<a id="flow_lens"></a>

### Flows: a Sankey that can loop

![Flows: a Sankey that can loop](tour/flow_lens.jpg)

*Wires as wide as what they carry, and a lens that lays the graph out as a loop Sankey.*

**How to open:** **Press G**

- Press G, then View options ▾ → Flow: Sankey (or Flow style… to tune it)
- Click the Flows lens: sources on top, returns up the sides
- Hover a return to light its loop; pick a resource or a time window at the top

Every wire is drawn as a ribbon as wide as what it carries, measured against the biggest flow of the same resource on screen, so watts and litres each keep their own scale (the legend says what a width means). Streaks move faster where more flows and never strobe at speed. The Flows lens lays the scope out as a Sankey that can loop: the main stream runs down the page, and what cycles back, water reused, nutrients returned to the beds, runs up the sides like field lines, with how much of each resource cycles (Finn's cycling index) in the header.

<a id="circle_pack"></a>

### Circles inside circles

![Circles inside circles](tour/circle_pack.jpg)

*Everything nested on the site (groups, arrays and their strings, stores and what they hold) as zoomable circles.*

**How to open:** **Press G**

- Press G, then View options ▾ → Nesting as circles…
- Click a circle to fly into it; right-click or Backspace to come back out
- Size by one each, rated power or mass; tabs for what the stores hold and what the site is built from
- A group's inspector has See inside as circles; a store's has its make-up

Every group on the graph, the camps and vehicles with their own systems, a solar array's strings of panels, as circles inside circles. Click one to fly into it, right-click to come back out; size them one each, by rated power or by mass. The same view shows what the stores hold, each store split into what it is made of down to the elements, and what the site's structures are built from, down to their parts.

<a id="flow_torus"></a>

### Flows as a torus

![Flows as a torus](tour/flow_torus.jpg)

*Sunlight down the middle, heat out the bottom, and the loops it drives turning either side.*

**How to open:** **Press G**

- Press G and click the Flows lens
- Click Torus in its header (Column goes back)
- Drag a node to move it along its shell; right-click puts it back

A site is a heat engine: sunlight comes in, does work and leaves as heat. The torus shape of the Flows lens draws that. Everything that only handles electricity stands on a central axis, sources at the top, and what is used leaves the bottom as heat. Everything that handles water, food or nutrients sits on one of two lobes. Each closed loop gets its own shell, smaller loops inside bigger ones, and round every shell the flow runs down beside the axis and back up the far side. Wires from the axis out to a machine are the work that keeps its loop turning.

<a id="process_control"></a>

### Process control: valves, loops, alarms

![Process control: valves, loops, alarms](tour/process_control.jpg)

*The graph as a plant picture, with control loops, alarms, gauges and trends.*

**How to open:** **Press G**

- Press G, then the Process lens
- Templates drops in a whole process; Lessons teaches it in five steps
- Logic, Alarms, Widgets, Trends and Hardware are in the bar under the picture

The Process lens draws the piped part of the graph as tanks, pipes, valves and pumps. Click anything for its faceplate. Control blocks (on / off bands, PID loops, interlocks, sequences) run on the site's clock; alarms flash until acknowledged; gauges, buttons and trends can be set down on the picture and on extra screens. Templates drop in a whole process and can be shared as a code. With Home Assistant connected, in Live mode and armed, the same tags can drive real devices.

<a id="inverter_draw"></a>

### What the inverter costs the battery

![What the inverter costs the battery](tour/inverter_draw.jpg)

*The battery pays for AC divided by the inverter's efficiency, plus its idle draw.*

**How to open:** **Click Settings → Solar**

- Settings → Solar → Inverter (this world)
- Tick "Count the inverter's own draw"
- Untick "Inverter on" to save its idle draw when nothing needs AC

An inverter takes more from the battery than it delivers: its idle draw (tens of watts, around the clock while it is on) and a conversion loss that grows with the load, fitted from each preset's data sheet. Solar that charges the battery passes the charge controller, not the inverter. Switching the inverter off at night saves its idle draw; worlds made before this keep the older model until it is switched on.

<a id="dc_loads"></a>

### Loads that run straight off the battery

![Loads that run straight off the battery](tour/dc_loads.jpg)

*Wire a load's DC terminals to the bank and it runs with the inverter off.*

**How to open:** **Click Runs on DC**

- Inspector → Power from DC → tick "Runs on DC"
- Wire its DC + / − to the battery, a DC-DC converter or a charge controller's load output
- Library: 12 V Fridge, 12 V LED Lights, 12 V Router, Victron Orion (DC-DC)

A 12 V fridge or router wired to the bank never passes the inverter: it keeps running with the inverter switched off at night, and costs the battery only its own watts, or its watts ÷ a DC-DC converter's efficiency. On a charge controller's load output it is cut off when the bank runs low and comes back once it has recharged.

<a id="site_plan"></a>

### Site Plan lens

![Site Plan lens](tour/site_plan.jpg)

*The same graph laid out on the real site, seen through a live 3D camera.*

**How to open:** **Press G** · **Click Site Plan lens**

- In the graph (G), click the Site Plan lens chip
- Drag empty canvas to orbit, wheel to zoom; drag a pin to move the thing in 3D

Site Plan puts every placed item where it stands in the world, as pins over a live render of the site within its Sphere of Influence. Moving a pin moves the real object, and wires, streams, tagged spaces and people are drawn on the ground.

<a id="elevation"></a>

### Elevation lens

![Elevation lens](tour/elevation.jpg)

*A cut through the ground: heads, pipes, ponds and the soil profile in section.*

**How to open:** **Press G** · **Click Elevation lens**

- In the graph (G), click the Elevation lens chip
- Hover the cut face to read the soil horizon and the water table

Elevation slices the Sphere of Influence like a cutaway: the terrain profile, buried pipes and every item at its true height, over a solid cut face painted with a Pacific-Northwest soil profile down to the water table. It is where hydro head is read and designed.

<a id="globe"></a>

### Globe lens

![Globe lens](tour/globe.jpg)

*The Sphere of Influence as a snowglobe you orbit inside the graph.*

**How to open:** **Press G** · **Click Globe lens**

- In the graph (G), click the Globe lens chip
- Drag to orbit, wheel to zoom, double-click to re-fit

The Globe lens frames the site's Sphere of Influence — the area the community draws its resources from — as a glass globe with the real sun on its rim and the strata of the ground below. Pins on it are the same items as in every other lens.

<a id="snowglobe"></a>

### Full-screen globe

![Full-screen globe](tour/snowglobe.jpg)

*Step out to the whole site as a globe, full screen, with the clock still running.*

**How to open:** **Click SoI marker / full globe**

- Interact with the SoI marker in the world, or
- the full-globe button on the graph's Globe lens; Esc to return

The full-screen globe renders the real world inside the Sphere of Influence from outside it. No view freezes the clock, so clouds, people and the sun keep moving while you look.

<a id="hydro_lab"></a>

### Hydro Lab

![Hydro Lab](tour/hydro_lab.jpg)

*Design a micro-hydro turbine on its real penstock: head, flow, jet, speed, watts.*

**How to open:** **Click Inspector → Open Hydro Lab**

- In the graph, double-click a hydro turbine (or Inspector → Open Hydro Lab)
- Drag the intake, nozzle and outlet on the cross-section; dial a test flow

The Lab draws the turbine's water path in section over the real ground — pond or stream intake, routed penstock or siphon, the runner and the outlet — and solves it with the same physics the world runs: Darcy–Weisbach losses, Pelton jet and bucket relations, siphon crest limits and cavitation.

<a id="site_report"></a>

### Site Report

![Site Report](tour/site_report.jpg)

*A month-by-month year of sun, wind, rain, temperature and your system's output.*

**How to open:** **Press K** · **Click Site Report**

- Press K, or click Site Report on the timeline

The report runs a representative year of the site's real weather through the current graph: solar resource and PV yield, a windrose, rainfall, temperature bands, hydro potential, and what it would take to pack the site into a truck.

<a id="optimizer"></a>

### Optimizer

![Optimizer](tour/optimizer.jpg)

*Tries changes to your automations over the next days and keeps the ones that beat things as they are.*

**How to open:** **Click Optimizer**

- Click Optimizer on the timeline
- Press Start
- Keep in game, Decline or Test again

The optimizer simulates the next days of the site as it is, finds the weak spots (outages, wasted sun, blocked machines) and tries changed automations against them — retuning your rules and testing new ones — in copies of the world. An idea is kept only if it beats things as they are on average, is no worse in any test, and holds on last week's weather too. Nothing changes in your world until you keep it, and that is one undo step.

<a id="patterns"></a>

### Patterns

![Patterns](tour/patterns.jpg)

*Days side by side: a carpet plot, the battery's orbit and where the energy went.*

**How to open:** **Click 🗓 Patterns**

- Click 🗓 on the timeline (render a few days ahead first, or let them play)
- Carpet: a row a day, a column an hour; pick battery, solar, load, net or any store
- Phase orbit and the energy budget below it

Patterns reads the recorded days and lays them out so a habit shows: a carpet plot of any channel by day and hour, the battery's charge against a store or net power as a phase orbit with its day-to-day drift in words, and the window's energy budget as a waterfall beside the energy Sankey.

<a id="bootcamp"></a>

### Solar Bootcamp

![Solar Bootcamp](tour/bootcamp.jpg)

*Twelve short levels that teach DC electrics by letting you blow things up. Level 1: a short circuit.*

**How to open:** **Click 🎓 Bootcamp**

- In the graph (G), click 🎓 Bootcamp
- Each level runs in a sandbox — your real graph is put back on exit

The tutorial starts with a short circuit and works up through overcharging, PWM vs MPPT limits, series/parallel banks, string sizing and 24-hour runs. Goals are judged on the circuit itself, and run levels on a pre-baked day.

<a id="bootcamp_overcharge"></a>

### Bootcamp 2: Panels Push Too Hard

![Bootcamp 2: Panels Push Too Hard](tour/bootcamp_overcharge.jpg)

*Wire a solar panel straight to a battery and find out why nobody does.*

**How to open:** **Click 🎓 Bootcamp**

- In the graph (G), click 🎓 Bootcamp, then level 2

A 300 W panel's open-circuit voltage is 40 V; a 12 V battery must never see more than about 14.6 V. Wired directly, the panel drives the cells past their ceiling and the battery is ruined, which unlocks the charge controller.

<a id="bootcamp_controller"></a>

### Bootcamp 3: You've Got Power… Some of It

![Bootcamp 3: You've Got Power… Some of It](tour/bootcamp_controller.jpg)

*Do it right through a charge controller, then see how much of the panel it can use.*

**How to open:** **Click 🎓 Bootcamp**

- In the graph (G), click 🎓 Bootcamp, then level 3

Panel into the PWM controller's PV inputs, controller into the battery: it charges. But a controller delivers at the battery's voltage, capped at its rated current — 12 V × 10 A = 120 W of the 300 W panel. The next levels are about getting the rest.

<a id="challenges"></a>

### Challenges

![Challenges](tour/challenges.jpg)

*Keep the lights on through a real day, month or year — computed in seconds.*

**How to open:** **Click 🎯**

- Click 🎯 on the timeline and pick a challenge
- A pre-baked run plays back; retry replays the same days against your edits

Pre-baked challenges simulate the whole span — energy, water and people — before you watch it, then play it back to the moment it failed. Fix the system and retry the same segment to see whether it holds.

<a id="conduit_routing"></a>

### 3D pipe and cable routing

![3D pipe and cable routing](tour/conduit_routing.jpg)

*Join machines with real runs: square, with proper bends, round what is in the way.*

**How to open:** **Press Shift+R**

- Shift+R opens the Route tools: click a port, then a port on the other machine
- Bend: click a run, click it again to add a bend point, drag it
- Runs on the same line lie side by side in lanes; Lane drags one to another
- Open in Process → As built: the system drawn where it really is

Every pipe and cable on the graph can be a real run in the world. The router lays it square, with bends at the real minimum radius of what it is (NEC, PPI, TIA), round machines and buildings and over low things, through any bend points you add. Runs on one line become a bundle of lanes with matched bends. The style window lists the run's size, rating, weight, supports and cost, and the Process lens can draw it all as built.

<a id="food_shopping"></a>

### Shopping for real food

![Shopping for real food](tour/food_shopping.jpg)

*Plan the food for N people for N days: real products, cost, calories and the waste they leave.*

**How to open:** **Click Shopping list…**

- Select a Supply Store on the graph → Shopping list…
- Type the people and days, pick a menu, Plan the list
- Order lands the products in the store; their packaging goes to the typed bins

Store-bought food is real products from Open Food Facts, each with its price estimate, calories, nutrients and packaging. The shopping list plans what to buy for the people and days you type, totals its cost and kcal, and says how much plastic, metal, glass and card it will leave. Ordering puts the products in the store, and people eat them by their calories.

<a id="waste_recycling"></a>

### Waste & recycling

![Waste & recycling](tour/waste_recycling.jpg)

*Real packaging from real food products, sorted into typed bins that visibly fill.*

**How to open:** **Click Library → Waste**

- Library → Waste → a typed bin (PET, cans, glass, card & paper)
- Wire Unpack & Sort Supplies' typed outputs into the bins
- Can Crusher, Glass Crusher and Cardboard Shredder empty them

Store-bought food comes from Open Food Facts products, each with its own packaging. Unpacking a delivery sorts the bottles, cans, jars and boxes into typed bins whose piles are drawn from what the store holds, so scrubbing the timeline back empties them. On-site crushers and shredders turn the bins into scrap, cullet and compost feed.

<a id="wind_turbines"></a>

### Wind turbines

![Wind turbines](tour/wind_turbines.jpg)

*HAWTs and VAWTs that spin and yaw on the site's real wind and feed the graph.*

**How to open:** **Press U**

- Press U for the library → Wind, and place a turbine
- G shows its node: live wind at hub height and output
- Click a placed turbine to move it or swap its model

Turbine output is P = ½ρAC_p·v³ under the Betz limit, with air density from altitude and temperature and the 10 m wind sheared to hub height. The wind is the site's archived or forecast weather for the clock's hour, the same wind the trees and the dust blow in, and the rotors spin and yaw to it.

<a id="csp_heliostats"></a>

### Concentrated solar: troughs and heliostats

![Concentrated solar: troughs and heliostats](tour/csp_heliostats.jpg)

*Mirrors that track the real sun and boil water into steam on the graph.*

**How to open:** **Press U**

- Press U for the library → Solar Concentrators, and place one
- G shows its node: tracking angle, DNI, thermal output, water in → steam out
- Scrub the timeline: the trough tilts and the heliostat turns with the sun

A parabolic trough tilts on a single east–west axis to follow the sun's altitude; a dual-axis heliostat points its whole dish at the sun. Both use the real sun position and the clear-sky or measured direct irradiance, and on the graph they turn water into steam at the rate their optics and receiver allow. The focal line glows with the live concentrated flux.

<a id="home_assistant"></a>

### Home Assistant live links

![Home Assistant live links](tour/home_assistant.jpg)

*Connect your Home Assistant and link any sensor to any value the simulation tracks.*

**How to open:** **Click HA**

- Settings → Home Assistant: address + long-lived token → Connect
- Live links: pick a value, click the sensor that measures it
- Turn on Live mode and linked values follow your real system

Type your Home Assistant's address the way a browser shows it and paste a long-lived token; the status card shows each step as it happens and offers the right address when the port is wrong. Live links ties any HA sensor to any value the simulation tracks — the battery, solar, a load, a tank, the weather — with the units converted. In Live mode the simulation follows your real system; at any speed the readings are recorded beside it on the timeline.

<a id="people"></a>

## People

*The community that lives there, and the crowd simulation.*

<a id="festival_mode"></a>

### Festival mode

![Festival mode](tour/festival_mode.jpg)

*One button: every painted camp gets people, venues are seeded, and the crowd comes alive.*

**How to open:** **Click Festival**

- Click the Festival chip on the timeline
- The settlement view opens over the camps; Evening / Morning jump the clock
- Leave keeps the camps; Clear seeded removes the venues it added

Festival mode runs the crowd simulation on easy supplies: hundreds of people with needs, friend groups and tastes, living a festival day between their camps, kitchens, portapotties, the bass stage and the temple. Nearby people are full agents; the distant crowd is simulated as events and drawn on the GPU.

<a id="arrive_at_camp"></a>

### Arrive at camp

![Arrive at camp](tour/arrive_at_camp.jpg)

*Vehicles drive in through the site gate with their cargo; the camp's crew unloads them.*

**How to open:** **Click Deploy chip → Vehicles drive in from the gate**

- Library → Structures → Site gate (optional: else the far end of a road)
- Deploy chip → Vehicles drive in from the gate
- Packing Lab → pick a vehicle's bay → Load into <vehicle>
- Back up slowly onto a trailer's coupler to hitch it; a fuel tank within 12 m refuels

Living vehicles arrive the way a real camp does: one by one through the site gate, along the festival road, nose first into their spot. Whatever was loaded in the cargo bay rides along, and once the vehicle is parked the camp's crew carries the crates out of its door. After a pack-up they drive out again.

<a id="settlement_view"></a>

### Settlement view

![Settlement view](tour/settlement_view.jpg)

*Watch the community work: one camera from eye level up to the whole site.*

**How to open:** **Click Settlement**

- Click the Settlement chip on the timeline
- Wheel zooms from ground to site, drag pans, click a person to follow them
- The work dock edits priorities and chores without leaving the view

The second play mode: you shape the conditions — spaces, routines, chores, site rules — then watch. There are no orders; people decide for themselves from their needs, morale and the work on the board, and the camera never stops the clock.

<a id="effigy_burn"></a>

### The burn

![The burn](tour/effigy_burn.jpg)

*Light the effigy: the crowd gathers in rings, the fire climbs, it falls, they circle.*

**How to open:** **Click Prop editor → Fire**

- Click a burnable structure → prop editor → Fire → 🔥 Ignite
- Planned climb, bonfire and ember durations can be set before lighting

A fire is a pure function of the clock: it climbs the structure's real surface, collapses into a pile that burns down to embers, and scrubs backwards. At an effigy the crowd forms rings outside a perimeter of height plus ten feet, sandmen hold the line, fire dancers perform, and after the fall everyone circles counter-clockwise.

<a id="npc_anim_editor"></a>

### NPC animation editor

![NPC animation editor](tour/npc_anim_editor.jpg)

*Key-frame how people saw, drill, lift and carry — with the tool in their hands.*

**How to open:** **Click ⚙ → NPC → Animation editor…**

- Settings ⚙ → NPC → Animation editor…
- Click a joint, drag the gizmo ring, K adds a key, Ctrl+S saves

Fabrication clips are authored on the same stick figure the crews use, in the context of the real job — a saw on its bench, a drill at the hole — with the hands held to the tool's grips by IK. Saved clips are picked up by the build crews at once.

<a id="community_schedule"></a>

### Community schedule

![Community schedule](tour/community_schedule.jpg)

*Everyone's day, the week's events and the rota on one calendar, exported as .ics.*

**How to open:** **Click Community schedule**

- Click the people button on the timeline (or Schedule… in Routines)
- Day: a row per person; click one to see their week and edit their profile
- Week: drag a deploy, a burn or a set to move it; Export calendars for any calendar app

Each person lives their own day: their body clock moves their night, the weekly rota names who does which recurring job and when, and nobody is planned to work in their sleep. The week shows every scheduled thing on the site in one place — deploys, arrivals, burns, stage sets, meals — and you can move them there. Export writes a calendar for the group and one per person.

<a id="time_use"></a>

### How their days are spent

![How their days are spent](tour/time_use.jpg)

*Every person's day measured as they live it: sleep, work, meals, queues, idle, beside real survey data.*

**How to open:** **Click Community schedule → Balance**

- Run the clock: the time is measured as people live it
- Community schedule → Balance: tiles, the average day, a bar per person
- Site Report → Time use; the dashboard's work line

Each person's time is counted by what they are doing at every tick: sleeping, at the toilet, washing, eating, working, walking, queueing, at a venue, socialising or standing idle. Whole days are compared with the American Time Use Survey, and the work per person a week is judged sustainable or not, beside what the rota plans.

<a id="labs"></a>

## Labs

*Design studios and multiplayer.*

<a id="linkage_lab"></a>

### Linkage Lab

![Linkage Lab](tour/linkage_lab.jpg)

*Design folding scissor-linkage structures — shade, domes, arches — and fold them.*

**How to open:** **Press N**

- Press N for the Linkage Lab
- Fold / Unfold animates the mechanism; 📋 opens the build guide and BOM
- Place in world puts the live, foldable structure on the site

A native port of the LinkageLab designer: compound scissor mechanisms solved in closed form, with solar panels, hardware assemblies, coverings and a full bill of materials, cut list and drill templates. A placed structure folds and deploys in the world and its panels join the solar graph.

<a id="starshade_crew"></a>

### StarShade: built by the crew

![StarShade: built by the crew](tour/starshade_crew.jpg)

*Twelve people put a StarShade up from its real parts, folded, then open it.*

**How to open:** **Click Rehearse build (prop editor)**

- Place a StarShade (Linkage Lab → Place in world)
- Click it → Crew → Rehearse build, or queue the build for the camp's crew
- Scrub the timeline: the build runs forwards and backwards with the clock

Every structure a crew builds runs on the same site: the kit is laid out in a yard, and each piece of the real structure is carried out and fitted in the Lab's own order — bottom ring, V modules, top ring, supports — with the frame folded, then the StarShade opens about its own middle. The build is a pure function of the clock — scrub it back and it comes apart again. Queued for a camp, the real crew builds it as fast as their credited work allows.

<a id="linkage_hardware"></a>

### Joints and build steps

![Joints and build steps](tour/linkage_hardware.jpg)

*Every joint's real hardware, then the build played step by step: cut, drill, place, fasten.*

**How to open:** **Click Linkage Lab → 🔩 / 🎬 Steps**

- In the Linkage Lab, 🔩 opens Hardware Detail: tabs per joint, explode, click a part
- 🎬 Steps opens the build sequence: play it, or click a step
- Save to design keeps the sequence with the structure

Hardware Detail shows each joint as it is built: the bracket, the bolt, the washers and spacers in their real order, seated on every joint of the frame, exploded to read the stack, each part editable along its own axis. The step player runs the design's build sequence on the structure itself: beams cut at the bench with the saw out, holes drilled where the bolts go, parts brought in and fastened joint by joint.

<a id="packing_lab"></a>

### Packing Lab

![Packing Lab](tour/packing_lab.jpg)

*Will the whole site fit in the truck? Auto-pack it into real vehicle interiors.*

**How to open:** **Press Q**

- Press Q for the Packing Lab (or Site Report → packing card)
- Pick a truck, trailer or container; Auto-pack, or place boxes by hand
- Load: Pallets palletizes the loose gear first; Export lists writes printable packing lists
- 🚚 Deliver kit drops the packed crates on the site

Everything on the site has a packed shipping size and mass. The Lab packs the site's cargo into U-Haul, trailer and ISO container interiors with door apertures and payload limits, and reports the load's centre of mass. It can palletize the small gear first and writes printable packing lists with a label per piece.

<a id="intermodal_units"></a>

### Intermodal units

![Intermodal units](tour/intermodal_units.jpg)

*Shipping containers, pallets and crates at real ISO and GMA sizes, ready to pack or place.*

**How to open:** **Click Library → Structures → Intermodal unit designer…**

- Library → Structures → Intermodal unit designer…
- Pick a container or pallet and adjust it
- Place it on the site, or open it in the Packing Lab

Every unit carries its interior, door opening, tare and payload, so the Packing Lab knows what really fits and what a forklift has to lift.

<a id="multiplayer"></a>

### Play together

![Play together](tour/multiplayer.jpg)

*Host or join a shared world; Discord sign-in, chat and live design sync.*

**How to open:** **Click Multiplayer**

- Click the Multiplayer chip on the timeline
- Host to get a join code, or paste one to join; Enter opens chat

A listen server with no servers of ours: the host's world, clock and simulation are authoritative, guests see the people and the graph streamed live, can possess an NPC, and a Discord community file handles identity, discovery and an optional chat mirror.

<a id="projection_mapping"></a>

### Projection mapping

![Projection mapping](tour/projection_mapping.jpg)

*Throw the world onto a wall: corner-pin each picture onto the surface it lands on.*

**How to open:** **Press I**

- Press I for the projection canvas, F9 to warp it, F10 to calibrate
- Drag each quad's corners onto the wall's corners (Tab picks the next quad)
- Press Z for the POV warp: your own view in four quads

For a projector pointed at a wall, a dome or a stage set: the canvas puts the sim camera beside a live camera feed or a timelapse locked to the sim clock, and each picture gets a true perspective corner pin, so a quad dragged onto a slanted surface stays straight along its diagonals. The POV warp does the same for the player's own view in four quads.

<a id="languages"></a>

### Languages

![Languages](tour/languages.jpg)

*The interface in Spanish, Chinese, Arabic (right to left) or Hindi, switched live.*

**How to open:** **Click Settings → Interface → Language**

- Settings → Interface → Language
- Auto follows the computer's language
- Switching is live: nothing restarts

Every label the game draws goes through one translation layer with English as the key. Spanish, Simplified Chinese, Arabic and Hindi are in, with layouts mirrored for right-to-left; each translation was made by a local open model and checked by translating it back. Switching is live.

---

<sub>Generated by `tools/tour_docs.py` from tour run tour_20261222-051936 (2026-12-22T05:21:35, commit 97b1dd8d; 1/1 stops passed). Regenerate with `tools\tour.ps1 -Mode stills` then `python tools/tour_docs.py`. Add a feature: copy `core/tour/stops/_template.gd`.</sub>
