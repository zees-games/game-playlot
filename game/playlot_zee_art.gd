extends RefCounted

const PlaylotPaths := preload("playlot_paths.gd")
const PlaylotZee := preload("playlot_zee.gd")
const PlaylotWeaponDef := preload("weapons/playlot_weapon_def.gd")

## Zee's art, models and sounds, when the player has zee: the held gun others see, the first-person hands, the scope, the art table, the ads rules and the shot sounds.
## Reached as `PlaylotZee.Art`; like the rest of [code]playlot_zee.gd[/code] it loads zee by path after the presence check and answers null, empty or nothing without it.

## What everybody else sees in [param player]'s hands: [param def]'s gun, or nothing. Zee's world model on the character's `right_hand` mount, built on a CLIENT from the server's WEAPON event, so a remote player's gun is drawn,
## kicks when [PlaylotPlayerNet]'s fire counter moves, and goes when they put it away. Idempotent: the same weapon twice keeps the model it has. Nothing without zee.
static func show_held(player: Node, def: PlaylotWeaponDef) -> void:
	if player == null:
		return

	var held: Variant = player.get("zee_world")
	var model: Variant = held if PlaylotZee.is_world_model(held) else null

	if not PlaylotZee.is_zee(def) or not PlaylotZee.available():
		if model != null:
			(model as Node).queue_free()
		player.set("zee_world", null)
		return

	var id := PlaylotZee.zee_id(def)
	if model != null and model.equipped() == id:
		return

	var art: Variant = art_for(id)
	if art == null:
		return

	if model == null:
		model = new_world_model()
		if model == null:
			return
		if not model.attach_to(player.get("character")):
			(model as Node).free()
			return
		player.set("zee_world", model)

	var _equipped: Variant = model.equip(art)


## A fresh world model (a [Node3D]), or null.
static func new_world_model() -> Node3D:
	var model := PlaylotZee.make("view/zee_world_model.gd") as Node3D
	if model != null:
		model.name = "ZeeHeld"
	return model


## A fresh first-person view model (a [Node3D]), or null.
static func new_view_model() -> Node3D:
	return PlaylotZee.make("view/zee_view_model.gd") as Node3D


## Starts zee's weapon-view warm under [param camera] for one weapon per slot, so shaders compile under
## [param gate]'s cover and not on the first draw (docs/comment-notes.md). With zee's `start_split` (API 13) only
## [param held_tool]'s view (when it is a zee weapon) holds the gate; the rest load on threads and are built at
## their first equip (`--cl_weapon_views_deferred=0` restores the full build). Older zee: `start_for` (API 8).
## False without zee, with a zee older than the helper, headless, or with no cover to hide it.
static func warm_views(gate: Object, camera: Camera3D, held_tool: StringName = &"") -> bool:
	var warm := PlaylotZee.zee_script("view/zee_weapon_view_warm.gd")
	if warm == null or camera == null:
		return false
	var ids := slot_ids()
	if ids.is_empty():
		return false
	var has_start_for := false
	for method: Dictionary in warm.get_script_method_list():
		var method_name: Variant = method.get("name")  # perf-lint: allow dynamic_call once per session
		if method_name == "start_split":
			var held: Array[StringName] = []  # perf-lint: allow alloc once per session
			var def := PlaylotZee.find_def(held_tool)
			if PlaylotZee.is_zee(def):
				held.append(PlaylotZee.zee_id(def))
			return bool(warm.call(&"start_split", gate, camera, held, ids, null))  # perf-lint: allow dynamic_call once per session, zee is path-loaded
		if method_name == "start_for":
			has_start_for = true
	if has_start_for:
		return bool(warm.call(&"start_for", gate, camera, ids, null))  # perf-lint: allow dynamic_call once per session, zee is path-loaded
	return false


## One zee weapon id per slot, the first [method PlaylotZee.defs] lists in each: what [method warm_views] builds.
static func slot_ids() -> Array[StringName]:
	var out: Array[StringName] = []  # perf-lint: allow alloc once per session
	var slots := {}  # perf-lint: allow alloc once per session
	for def in PlaylotZee.defs():
		if PlaylotZee.is_zee(def):
			var slot: Variant = def.meta.get("slot", &"")  # perf-lint: allow dynamic_call once per session
			if not slots.has(slot):
				slots[slot] = true
				out.append(PlaylotZee.zee_id(def))
	return out


## Zee's scope overlay (a [Control]), or null.
static func new_scope_overlay() -> Control:
	return PlaylotZee.make("view/zee_scope_overlay.gd") as Control


## Zee's art for weapon [param id], or null.
static func art_for(id: StringName) -> Resource:
	var table: Variant = PlaylotZee.call_static("art/zee_weapon_art_table.gd", &"table", [], {})
	var art: Variant = (table as Dictionary).get(id) if table is Dictionary else null
	return art as Resource if PlaylotZee.extends_zee(art, "art/zee_weapon_art.gd") else null


## Zee's whole weapon table (id -> art), or {}.
static func weapon_table() -> Dictionary:
	var table: Variant = PlaylotZee.call_static("content/zee_weapon_pack.gd", &"table", [], {})
	return table if table is Dictionary else {}


## The game's ads rules (zee's `load_config()`), or null.
static func load_ads_rules() -> Resource:
	var rules: Variant = PlaylotZee.call_static("content/zee_ads_rules.gd", &"load_config")
	return rules as Resource if rules is Resource else null


## Zee's shot effects to warm under the loading cover, or [].
static func shot_fx_warm() -> Array:
	var warm: Variant = PlaylotZee.call_static("view/zee_shot_fx.gd", &"warm", [], [])
	return warm if warm is Array else []


## Points zee's art at this game's copy of it: `res://assets/` built in, the mount in a pack.
static func use_this_games_art() -> void:
	var _set: Variant = PlaylotZee.call_static("art/zee_model_cache.gd", &"set_asset_root", [art_root()])


## Where zee's models are: this game's vendored copy when it is in the build (a source run, the web build), else the weapons
## pack's own mount, which carries the same `assets/` ([code]res://gs_cloud/gamemann/zee-gs-weapons/<version>/[/code]).
## A native build and the published pack leave the vendored copy out (export_presets.example.cfg, release.yml's
## `pack-exclude-dirs`), so the pack's is the one there.
static func art_root() -> String:
	var own := PlaylotPaths.root()
	if ResourceLoader.exists(own.path_join("assets/low-poly-guns/battle_rifle.glb")):
		return own
	var base := "res://gs_cloud".path_join(PlaylotZee.WEAPONS_ID)
	# Newest by number (0.1.9 is older than 0.1.78), and only one that holds the models.
	var best := ""
	for version in DirAccess.get_directories_at(base):
		if version.naturalcasecmp_to(best) > 0 and ResourceLoader.exists(base.path_join(version).path_join("assets/low-poly-guns/battle_rifle.glb")):
			best = version
	return base.path_join(best) if best != "" else own


## Puts zee's art back where a built-in game keeps it, for whatever the shell loads next.
static func release_art() -> void:
	var _set: Variant = PlaylotZee.call_static("art/zee_model_cache.gd", &"set_asset_root", ["res://"])


# Sound

const SHOT_LAYERS := "view/zee_shot_layers.gd"
const WEAPON_SOUND := "view/zee_weapon_sound.gd"


## Whether zee's layered shot player can run (zee and gs-audio both here).
static func shot_layers_available() -> bool:
	return PlaylotZee.call_static(SHOT_LAYERS, &"available", [], false) == true


## A fresh layered shot player (a [Node]), or null.
static func new_shot_layers() -> Node:
	return PlaylotZee.make(SHOT_LAYERS) as Node


## gs-audio's shot class for zee's sound class [param weapon_class], or empty.
static func layer_shot_class(weapon_class: StringName) -> StringName:
	return StringName(str(PlaylotZee.call_static(SHOT_LAYERS, &"shot_class", [weapon_class], &"")))


## Zee's sound class for [param id] and [param kind], or empty.
static func sound_class_for(id: StringName, kind: Variant) -> StringName:
	return StringName(str(PlaylotZee.call_static(WEAPON_SOUND, &"class_for", [id, kind], &"")))


## Zee's sound for [param id] and [param kind], or null.
static func sound_stream_for(id: StringName, kind: Variant) -> AudioStream:
	var stream: Variant = PlaylotZee.call_static(WEAPON_SOUND, &"stream_for", [id, kind])
	return stream as AudioStream if stream is AudioStream else null
