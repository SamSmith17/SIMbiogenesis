class_name CultureSurface
extends RefCounted

## F-054 slice 10a: the picture of a floating or panel culture (an Azolla pond, a
## Chlorella photobioreactor panel, a Spirulina raceway). One flat quad whose
## shader mixes water toward the culture's tint by a 0..1 density. Not a plant:
## no fronds, no per-frond mesh, no particles, no instances.
##
## This file does no growth maths. The plant tick (F-053 phase 4) already writes
## established_pct and biomass_kg_h onto the node's specs; this only READS them.
## There is no light-use efficiency, water use, nutrient demand or oxygen here.
##
## Pure enough to load under --script: nothing but apply() touches a node.

## Picture scale only, NOT a yield and NOT a light-use efficiency: the biomass
## rate (kg per hour) at which a culture with no established_pct is drawn fully
## covered. It only fixes how a rate maps to a 0..1 surface cover.
const PICTURE_KG_H := 0.02

const CHLORELLA := "chlorella"
const SPIRULINA := "spirulina"
const AZOLLA := "azolla"
const DUCKWEED := "duckweed"

const WATER_COLOR := Color(0.10, 0.22, 0.28, 0.85)

## Look only (slice 10b). Duckweed stays greener than azolla: higher g, lower r.
## The shader mottles these; density never changes which tint is chosen.
const _TINTS := {
	CHLORELLA: Color(0.24, 0.62, 0.18),
	SPIRULINA: Color(0.14, 0.42, 0.52),
	AZOLLA: Color(0.55, 0.36, 0.18),
	# Duckweed is only a greener tint on the same surface. It has no preset and
	# no growth parameters of its own.
	DUCKWEED: Color(0.30, 0.74, 0.20),
}

## Shader pattern index. 0 chlorella, 1 spirulina, 2 azolla, 3 duckweed.
const _KINDS := {
	CHLORELLA: 0.0,
	SPIRULINA: 1.0,
	AZOLLA: 2.0,
	DUCKWEED: 3.0,
}

const SHADER_PATH := "res://vegetation/culture_surface.gdshader"


## 0..1 cover of the surface from a node's specs. established_pct (when the key
## is present) wins: density = established_pct / 100. Otherwise the picture-scale
## biomass rate. The culture never changes it.
static func density_of(specs: Dictionary) -> float:
	if specs.has("established_pct"):
		return clampf(float(specs["established_pct"]) / 100.0, 0.0, 1.0)
	if specs.has("biomass_kg_h"):
		return clampf(float(specs["biomass_kg_h"]) / PICTURE_KG_H, 0.0, 1.0)
	return 0.0


## chlorella, spirulina, azolla or duckweed. Anything else (missing, clover, a
## typo) is azolla.
static func culture_of(specs: Dictionary) -> String:
	var c := str(specs.get("culture", "")).strip_edges().to_lower()
	if _TINTS.has(c):
		return c
	return AZOLLA


## The culture's tint. An unknown name uses azolla's.
static func tint_of(culture: String) -> Color:
	var c := culture.strip_edges().to_lower()
	return _TINTS[c] if _TINTS.has(c) else _TINTS[AZOLLA]


## 0..3 pattern index for the shader. An unknown name uses azolla's.
static func kind_of(culture: String) -> float:
	var c := culture.strip_edges().to_lower()
	return float(_KINDS[c]) if _KINDS.has(c) else float(_KINDS[AZOLLA])


## One flat quad on y = 0 (the pond, raceway or panel face), `width` along X and
## `depth` along Z, facing up. UV runs 0..1 across it.
static func mesh(width: float = 3.0, depth: float = 2.0) -> ArrayMesh:
	var hx := width * 0.5
	var hz := depth * 0.5
	var v := PackedVector3Array([
		Vector3(-hx, 0.0, hz), Vector3(hx, 0.0, hz),
		Vector3(hx, 0.0, -hz), Vector3(-hx, 0.0, -hz)])
	var n := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	var uv := PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	var idx := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## Write density and culture_color onto a ShaderMaterial (the culture_surface
## shader) on `mi`. Density comes from established_pct / 100, else the
## picture-scale biomass_kg_h. It follows the F-053 presets that set
## culture_surface in their specs. No grams, no oxygen, no diet cap here.
static func apply(mi: MeshInstance3D, specs: Dictionary) -> void:
	if mi == null:
		return
	var mat := mi.material_override as ShaderMaterial
	if mat == null or mat.shader == null or mat.shader.resource_path != SHADER_PATH:
		mat = ShaderMaterial.new()
		mat.shader = load(SHADER_PATH)
		mat.set_shader_parameter("water_color", WATER_COLOR)
		mi.material_override = mat
	var culture := culture_of(specs)
	mat.set_shader_parameter("density", density_of(specs))
	mat.set_shader_parameter("culture_color", tint_of(culture))
	mat.set_shader_parameter("culture_kind", kind_of(culture))
