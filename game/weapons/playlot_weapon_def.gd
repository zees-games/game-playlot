extends RefCounted

const PlaylotWeaponDef := preload("playlot_weapon_def.gd")

## One thing a player can hold, as a document rather than as a class.
##
## [b]Deliberately not a [GSPropDef].[/b] gs-props' catalogue is "things you spawn
## into the world", and it requires a `scene_path` because that is what a spawn needs.
## A weapon is never spawned — it is held, it has no body, and giving it a scene path
## so it would fit in a catalogue it does not belong in is exactly the sort of lie that
## turns into "why does this crate have no collision".
##
## So weapons have their own small registry, and the spawn menu shows both. The
## division a player sees — props, entities, weapons — is three tabs; the division
## underneath is two systems, and they are different systems for a real reason.
##
## [b]The script is a path, like an entity's.[/b] A mounted gs-cloud pack's
## `class_name` globals are not registered in the host, so a weapon named by class
## could only ever ship inside the build. See [PlaylotSpawnables].

## Stable id. What the menu emits and what a console command names.
var id: StringName = &""

var display_name: String = ""

## One line, shown under the name in the menu. What it does, not how.
var description: String = ""

## The script, by path. Must extend `res://game/weapons/playlot_weapon.gd`.
var script_path: String = ""

## Menu grouping, so a large arsenal is navigable.
var category: StringName = &"tools"

## What its generated icon is tinted. This project ships no art; see [PlaylotIcons].
var colour: Color = Color(0.62, 0.68, 0.78)

## Anything the weapon's own script reads. Tuning lives here, not in the script, so
## one script can serve several entries — the same argument as [GSPropDef.meta].
var meta: Dictionary = {}


# hot-script: rules runs when a weapon, its art or its effects are built, picked or used. Per-tick work here: WRITE IT IN RUST.
static func make(
	p_id: StringName, p_name: String, p_script: String
) -> PlaylotWeaponDef:
	var def := PlaylotWeaponDef.new()
	def.id = p_id
	def.display_name = p_name
	def.script_path = p_script
	return def


func name_or_id() -> String:
	return display_name if display_name != "" else String(id)


func validate() -> GSResult:
	if id == &"":
		return GSResult.fail(GSError.CODE_INVALID, "A weapon needs an id.")

	# A zee-gs-weapons entry has no script: gs-weapon's machinery is behind it, named by
	# `meta.zee` (see PlaylotZee).
	if script_path == "" and not meta.has("zee"):
		return GSResult.fail(
			GSError.CODE_INVALID, "A weapon needs a script.", String(id)
		)

	return GSResult.success(null)


func describe() -> Dictionary:
	return {
		"id": String(id),
		"name": name_or_id(),
		"script": script_path,
		"category": String(category),
	}
