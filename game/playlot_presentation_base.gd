extends Node

const PlaylotWeaponIcons := preload("playlot_weapon_icons.gd")
const PlaylotAmbience := preload("playlot_ambience.gd")
const PlaylotBindings := preload("playlot_bindings.gd")
const PlaylotPaths := preload("playlot_paths.gd")
const PlaylotProfiles := preload("playlot_profiles.gd")

const PlaylotServices := preload("playlot_services.gd")
const PlaylotVote := preload("playlot_vote.gd")
const PlaylotUserFiles := preload("playlot_user_files.gd")
const PlaylotProjectiles := preload("playlot_projectiles.gd")

## Settings, randomness, audio, effects and a console. This is the only game that holds gs-randomness as well:
## the generated map, props and wave composition come from one seed. The manager is here rather than in
## `Playlot` because it owns the session's seed, and `Playlot` must run without it.

const CHANNEL := "playlot.presentation"

const SCHEMA_VERSION := 1
## fc_weapons' grenade effects (AwGrenadeFx) as they are from API level 56, the floor in requires.floor.json.
const GRENADE_FX_LEVEL := 56
const SOUND_DIR := "res://audio"

## Where the player's settings document lives. Only a suite or a render tool changes it,
## through [method use_scratch_settings]; see that. A settings folder under the old Playlot name is
## copied here once ([PlaylotUserFiles]).
const PLAYER_SETTINGS := "user://playlot_settings"

## The directory the next [PlaylotPresentation] stores its settings in.
static var settings_directory: String = PLAYER_SETTINGS

## The ping an administrator's beacon makes. See [method sound_catalogue].
const BEACON_SOUND := &"beacon"
## Where the two effect scenes are: `spawn_puff.tscn` and `tool_beam.tscn`. Neither has a
## script or an external resource, so a delivered pack has nothing in them to rewrite.
static var FX_DIR := PlaylotPaths.rebase("res://scenes/fx")

## Where the physics gun's beam starts, from the eye, in the aim's frame: right, down,
## forward. A beam from the eye itself is drawn end-on, as a dot in the crosshair.
const BEAM_OFFSET := Vector3(0.14, -0.16, -0.35)

var settings: GSSettingsManager = null
var rng: GSRandomManager = null
var audio: GSAudioManager = null

## Everybody's footsteps by the box's material and a bed per map: gs-audio's stock (Kenney's
## footsteps and generated beds, CC0; the addon's stock/CREDITS.md). A box's `gs_fps_surface`
## meta, which the movement already reads, is what a step on it sounds like.
var steps: GSAudioFootsteps = null
var ambience: GSAudioAmbience = null

## Quiet moods under the map (gs-audio's stock set); the old bed plays only when none loaded.
var ambient: GSAmbienceDirector = null
const BreakFx := preload("playlot_break_fx.gd")

## Splinters and shards where props and panes break.
var break_fx: Node = null
var fx: GSFxManager = null
## Blood on the surface behind a hit body. Visual only; the player's `gore` setting and `fx_quality` scale it.
var blood: GSFxBlood = null
## [member blood]'s decal pool.
var decals: GSFxDecals = null
## The player's console, built by [method build_console] once the client has a menu.
var console: GSConsoleController = null
#
var profile_link: GSNetProfileLink = null
## True while the profile workbench or its admin probe owns the link's answers (no console lines).
var mute_profile_replies := false
var console_panel: GSConsolePanel = null

## The physics guns' beams while they are drawn, by whose (0 is this client's own offline
## beam). See [method on_tool_beam].
var _beams: Dictionary = {}

## The in-game chat box. See [method _build_chat].
var chat_window: GSChatWindow = null

## The player whose camera the motion settings move. See [method bind_camera_motion].
var _camera_player: Node = null

var client: Node = null

var _chat_layer: CanvasLayer = null

## Whether the server said something else is carrying chat. See [method set_chat_relayed].
var _chat_relayed: bool = false


# --- Settings ---------------------------------------------------------------

static func schema() -> GSSettingsSchema:
	var s := GSSettingsSchema.new()
	s.version = SCHEMA_VERSION

	s.add(GSSettingsDef.number(&"master_volume", 0.8, 0.0, 1.0, &"audio"))
	s.add(GSSettingsDef.number(&"sfx_volume", 1.0, 0.0, 1.0, &"audio"))
	s.add(GSSettingsDef.number(&"voice_volume", 1.0, 0.0, 1.0, &"audio"))
	s.add(GSSettingsDef.boolean(&"ambient", true, &"audio").with_description("Quiet sounds under the map."))
	s.add(GSSettingsDef.number(&"ambient_volume", 1.0, 0.0, 1.0, &"audio"))

	s.add(GSSettingsDef.number(&"sensitivity", 2.5, 0.05, 20.0, &"controls").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))
	s.add(GSSettingsDef.boolean(&"hold_to_open_menu", true, &"controls").with_description(
		"Hold the spawn-menu key for the spawn menu, or press it to pin it open."
	).with_scope(GSSettingsDef.Scope.ACCOUNT))

	s.add(GSSettingsDef.number(&"multitool_hold_seconds", 0.25, 0.0, 2.0, &"controls").with_description(
		"How long to hold R before the multi-tool's mode selector opens. Off (0) opens it at once."
	))

	s.add(GSSettingsDef.integer(&"field_of_view", 100, 70, 130, &"video").with_scope(
		GSSettingsDef.Scope.SERVER_CLAMPED
	))
	s.add(GSSettingsDef.integer(&"fx_quality", 3, 0, 3, &"video"))
	s.add(GSSettingsDef.boolean(&"gore", true, &"video").with_description(
		"Blood splatters on the walls behind a hit player or NPC."
	))

	s.add(GSSettingsDef.number(&"shake_scale", 1.0, 0.0, 2.0, &"accessibility")
		.with_description("Zero turns camera shake off entirely."))
	s.add(GSSettingsDef.boolean(&"allow_flashes", true, &"accessibility"))

	# Camera motion, each 0 (off) to 2, 1 the game's pick (`PlaylotPlayer.camera_motion_picks`).
	# ACCOUNT: motion sickness is about the person; one each, as the lean and the dip differ.
	for key: StringName in CAMERA_MOTION_KEYS:
		s.add(GSSettingsDef.number(key, 1.0, 0.0, 2.0, &"accessibility", 0.05).with_scope(
			GSSettingsDef.Scope.ACCOUNT
		).with_description(CAMERA_MOTION_KEYS[key]))

	# Chat. ACCOUNT scope for all three: which key opens chat and whether a player wants
	# the box at all is about the person, not about this machine.
	s.add(GSSettingsDef.choice(
		&"chat_window",
		&"auto",
		[&"auto", &"on", &"off"] as Array[StringName],
		&"chat"
	).with_scope(GSSettingsDef.Scope.ACCOUNT).with_description(
		"auto hides the box on a server already carrying chat somewhere the player can "
		+ "see it; on always draws it; off never does."
	))
	s.add(GSSettingsDef.binding(&"chat_open_key", "Y", &"chat").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	))
	s.add(GSSettingsDef.binding(&"chat_near_key", "U", &"chat").with_scope(
		GSSettingsDef.Scope.ACCOUNT
	).with_description("Opens chat on the proximity channel rather than on all."))

	# A sandbox's own: how much of somebody else's building you want to be told about.
	s.add(GSSettingsDef.boolean(&"prop_sounds", true, &"sandbox").with_description(
		"Whether other people's props make a noise when they land."
	))
	# The window, the frame rate, the theme and the counter: gs-menu's stock settings, applied by the client's
	# GSMenuApplier and GSMenu. GROUP_CONTROLS adds `invert_mouse` (sensitivity is declared above), which the
	# applier inverts the sampler's look with.
	GSMenuStock.declare(s, [GSMenuStock.GROUP_VIDEO, GSMenuStock.GROUP_INTERFACE, GSMenuStock.GROUP_CONTROLS] as Array[StringName])
	# "Show suggested maps in map chooser" (gs-map's GSMapSuggested reads it): the maps pack's maps are the suggestions.
	GSMenuStock.declare_suggested_maps(s)
	# One binding setting per key the client reads ([PlaylotBindings]), so the Controls page
	# can move every one and the help screen shows where each is now.
	PlaylotBindings.make().add_to_schema(s)
	return s


## The camera motion settings, in [method PlaylotPlayer.set_camera_motion_scales]' order,
## with what each moves. No wall-run lean: no movement style here runs on walls.
const CAMERA_MOTION_KEYS := {
	&"camera_landing_dip": "How far the view dips when you land from a height. All the way left is off.",
	&"camera_strafe_roll": "How far the view leans into a strafe. All the way left is off.",
	&"camera_speed_fov": "How much the view widens when you go faster than a run. All the way left is off.",
}


## Points every [PlaylotPresentation] made after this at a fresh, empty settings directory named [param tag], and
## returns it. For a suite or a render tool, never a player: a suite once drove the real
## player's own settings volume to 0.15 and left every real session nearly silent.
static func use_scratch_settings(tag: String) -> String:
	# One directory per process: user:// is shared by every run on the machine, and a concurrent run wiping or rewriting
	# a shared directory re-binds keys and resets values under the other run. Directories of dead processes are swept.
	_sweep_dead_scratch()
	var dir := "user://scratch/%s_%d" % [tag, OS.get_process_id()]
	var abs_dir := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(abs_dir):
		for f in DirAccess.get_files_at(abs_dir):
			var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
	else:
		var _made := DirAccess.make_dir_recursive_absolute(abs_dir)
	settings_directory = dir
	return dir


## Removes the scratch settings directories (`<tag>_<pid>`) whose process has exited.
static func _sweep_dead_scratch() -> void:
	var root := ProjectSettings.globalize_path("user://scratch")
	for name in DirAccess.get_directories_at(root):
		var pid_text := name.get_slice("_", name.get_slice_count("_") - 1)
		if not pid_text.is_valid_int() or DirAccess.dir_exists_absolute("/proc/%s" % pid_text):
			continue
		var abs_dir := root.path_join(name)
		for f in DirAccess.get_files_at(abs_dir):
			var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
		var _removed := DirAccess.remove_absolute(abs_dir)


# --- Audio ------------------------------------------------------------------

## What a sandbox makes a noise about, which is mostly other people building.
static func sound_catalogue() -> GSAudioCatalogue:
	var c := GSAudioCatalogue.new()

	var spawn := GSAudioDef.new()
	spawn.id = &"prop_spawn"
	spawn.path = "%s/prop_spawn.ogg" % SOUND_DIR
	spawn.kind = GSAudioDef.Kind.POSITIONAL_3D
	spawn.bus = &"SFX"
	spawn.max_distance = 60.0
	# A player emptying a Q menu spawns several a second, and a sandbox server has a
	# dozen people doing it. Three at once is a building site; twelve is a fault.
	spawn.max_concurrent = 3
	spawn.cooldown_ms = 80
	spawn.priority = 40
	spawn.pitch_min = 0.92
	spawn.pitch_max = 1.08
	c.add(spawn)

	var land := GSAudioDef.new()
	land.id = &"prop_land"
	land.path = "%s/prop_land.ogg" % SOUND_DIR
	land.kind = GSAudioDef.Kind.POSITIONAL_3D
	land.bus = &"SFX"
	land.max_distance = 45.0
	land.max_concurrent = 4
	land.cooldown_ms = 50
	land.priority = 30
	c.add(land)

	# Something going into a liquid: a person jumping in, a crate thrown in.
	var splash := GSAudioDef.new()
	splash.id = &"splash"
	splash.path = "%s/splash.ogg" % SOUND_DIR
	splash.kind = GSAudioDef.Kind.POSITIONAL_3D
	splash.bus = &"SFX"
	splash.max_distance = 50.0
	splash.max_concurrent = 3
	splash.cooldown_ms = 80
	splash.priority = 35
	splash.pitch_min = 0.55
	splash.pitch_max = 0.75
	c.add(splash)

	# A pane of glass going: loud, far, and never more than two at once, because a blast
	# through a greenhouse breaks a dozen panes in one tick.
	var glass := GSAudioDef.new()
	glass.id = &"glass_break"
	glass.path = "%s/glass_break.ogg" % SOUND_DIR
	glass.kind = GSAudioDef.Kind.POSITIONAL_3D
	glass.bus = &"SFX"
	glass.max_distance = 70.0
	glass.max_concurrent = 2
	glass.cooldown_ms = 60
	glass.priority = 50
	glass.pitch_min = 1.3
	glass.pitch_max = 1.7
	c.add(glass)

	_add_tool_cues(c)
	_add_service_cues(c)
	_add_body_sounds(c)
	# Last: the stock skips an id already here, so a sound gs-audio adds later never clashes with one of ours.
	GSAudioStock.add_to(c)
	return c


## The grab, undo, punt, buy and refusal cues, split out of [method sound_catalogue].
static func _add_tool_cues(c: GSAudioCatalogue) -> void:
	var grab := GSAudioDef.new()
	grab.id = &"tool_grab"
	grab.path = "%s/tool_grab.ogg" % SOUND_DIR
	grab.bus = &"UI"
	grab.cooldown_ms = 120
	grab.priority = 60
	c.add(grab)

	_add_undo_cues(c)

	var punt := GSAudioDef.new()
	punt.id = &"tool_punt"
	punt.path = "%s/tool_punt.ogg" % SOUND_DIR
	punt.bus = &"SFX"
	punt.kind = GSAudioDef.Kind.POSITIONAL_3D
	punt.max_distance = 70.0
	punt.priority = 70
	c.add(punt)

	var buy := GSAudioDef.new()
	buy.id = &"buy"
	buy.path = "%s/buy.ogg" % SOUND_DIR
	buy.bus = &"UI"
	buy.priority = 80
	c.add(buy)

	var refused := GSAudioDef.new()
	refused.id = &"refused"
	refused.path = "%s/refused.ogg" % SOUND_DIR
	refused.bus = &"UI"
	refused.cooldown_ms = 200
	# Above a prop landing, because a refusal is the answer to something the player just
	# did and a crate hitting the floor is not.
	refused.priority = 85
	c.add(refused)


## The vote, beacon and wave cues, split out of [method sound_catalogue].
static func _add_service_cues(c: GSAudioCatalogue) -> void:
	# The map vote's cues. Flat, on the interface bus: a ballot is about the server, not
	# about a place in it. The ids are PlaylotVote's, which its rules name too.
	for vote_id in [
		PlaylotVote.CUE_START, PlaylotVote.CUE_END,
		PlaylotVote.CUE_WARNING, PlaylotVote.CUE_COUNT,
	]:
		var cue := GSAudioDef.new()
		cue.id = vote_id
		cue.path = "%s/%s.ogg" % [SOUND_DIR, String(vote_id)]
		cue.bus = &"UI"
		cue.max_concurrent = 1
		cue.priority = 70
		c.add(cue)

	# An administrator's beacon: a ping a second from the beaconed player, heard by everybody and positional, because
	# it says WHERE somebody is. The furthest reach in this table, an octave under the vote's warning, which shares
	# its voice, so a ping is never heard as a ballot closing.
	var ping := GSAudioDef.new()
	ping.id = BEACON_SOUND
	ping.path = "%s/beacon.ogg" % SOUND_DIR
	ping.kind = GSAudioDef.Kind.POSITIONAL_3D
	ping.bus = &"SFX"
	ping.unit_size = 20.0
	ping.max_distance = 160.0
	ping.max_concurrent = 4
	ping.priority = 45
	ping.pitch_min = 0.5
	ping.pitch_max = 0.5
	c.add(ping)

	var wave := GSAudioDef.new()
	wave.id = &"wave_incoming"
	wave.path = "%s/wave.ogg" % SOUND_DIR
	wave.bus = &"UI"
	wave.priority = 100
	c.add(wave)


## Falling bodies and map toys, split out of [method sound_catalogue].
static func _add_body_sounds(c: GSAudioCatalogue) -> void:
	# A body landing: gs-player-char's stock death sounds (Kenney, CC0), shipped in the addon.
	for row: Dictionary in GSPlayerDeathSounds.rows():
		var fall := GSAudioDef.new()
		fall.id = row["id"]
		fall.path = row["path"]
		fall.variants = row["variants"]
		fall.kind = GSAudioDef.Kind.POSITIONAL_3D
		fall.bus = &"SFX"
		fall.unit_size = 8.0
		fall.max_distance = 45.0
		fall.max_concurrent = 3
		fall.priority = 50
		fall.gain_db = float(row["gain_db"])
		fall.pitch_min = float(row["pitch_min"])
		fall.pitch_max = float(row["pitch_max"])
		fall.cooldown_ms = int(row["cooldown_ms"])
		c.add(fall)

	# The map's toys: gs-props' stock toy sounds (Kenney, CC0, and a horn made for it), shipped
	# in the addon, each carrying as far as its row says.
	for row: Dictionary in GSPropBodySounds.rows():
		var toy := GSAudioDef.new()
		toy.id = row["id"]
		toy.path = row["path"]
		toy.variants = row["variants"]
		toy.kind = GSAudioDef.Kind.POSITIONAL_3D
		toy.bus = &"SFX"
		toy.unit_size = 6.0
		toy.max_distance = float(row["distance"])
		toy.max_concurrent = 4
		toy.priority = 40
		toy.gain_db = float(row["gain_db"])
		toy.pitch_min = float(row["pitch_min"])
		toy.pitch_max = float(row["pitch_max"])
		toy.cooldown_ms = int(row["cooldown_ms"])
		c.add(toy)


## The undo cue and its positional twin, split out of [method sound_catalogue] to keep it short.
static func _add_undo_cues(c: GSAudioCatalogue) -> void:
	var undo := GSAudioDef.new()
	undo.id = &"undo"
	undo.path = "%s/undo.ogg" % SOUND_DIR
	undo.bus = &"UI"
	undo.cooldown_ms = 120
	undo.priority = 60
	undo.pitch_min = 0.7
	undo.pitch_max = 0.8
	c.add(undo)

	var undo_at := GSAudioDef.new()
	undo_at.id = &"undo_at"
	undo_at.path = "%s/undo.ogg" % SOUND_DIR
	undo_at.kind = GSAudioDef.Kind.POSITIONAL_3D
	undo_at.bus = &"SFX"
	undo_at.cooldown_ms = 120
	undo_at.priority = 60
	undo_at.pitch_min = 0.7
	undo_at.pitch_max = 0.8
	c.add(undo_at)


## Which synthesised voice stands in for each id until real audio is dropped into [constant SOUND_DIR].
## Almost nothing here is information to act on, only confirmation, so `refused` gets a voice of its own; `wave_incoming`
## is the only ominous one, because it arrives whether the player asked or not.
static func sound_recipes() -> Dictionary:
	return {
		&"prop_spawn": GSAudioSynth.Voice.SPAWN,
		&"prop_land": GSAudioSynth.Voice.IMPACT,
		&"glass_break": GSAudioSynth.Voice.SHOT_TIGHT,
		&"splash": GSAudioSynth.Voice.SHOT_HEAVY,
		&"tool_grab": GSAudioSynth.Voice.CLICK,
		&"undo": GSAudioSynth.Voice.SPAWN,
		&"undo_at": GSAudioSynth.Voice.SPAWN,
		&"tool_punt": GSAudioSynth.Voice.SHOT,
		&"buy": GSAudioSynth.Voice.PICKUP,
		&"refused": GSAudioSynth.Voice.DENY,
		&"wave_incoming": GSAudioSynth.Voice.BOOM,
		# Voices nothing else in the table uses, so a ballot opening is never heard as a
		# prop arriving or a refusal.
		PlaylotVote.CUE_START: GSAudioSynth.Voice.SHOT_TIGHT,
		PlaylotVote.CUE_END: GSAudioSynth.Voice.DIE,
		PlaylotVote.CUE_WARNING: GSAudioSynth.Voice.BLIP,
		PlaylotVote.CUE_COUNT: GSAudioSynth.Voice.STEP,
		BEACON_SOUND: GSAudioSynth.Voice.BLIP,
		# Stand-ins only for a build without gs-props' toy files.
		GSPropBodySounds.BOUNCE: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.THUMP: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.KNOCK: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PIN: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WOOD: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.RUBBER: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PUNCH: GSAudioSynth.Voice.HURT,
		GSPropBodySounds.METAL: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.BELL: GSAudioSynth.Voice.PICKUP,
		GSPropBodySounds.CLICK: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WATER: GSAudioSynth.Voice.STEP,
		GSPropBodySounds.BOING: GSAudioSynth.Voice.SPAWN,
		GSPropBodySounds.HORN: GSAudioSynth.Voice.BLIP,
		# Stand-ins only for a build without gs-player-char's files.
		GSPlayerDeathReactions.SOUND_THUD: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_FACE_PLANT: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_SLUMP: GSAudioSynth.Voice.STEP,
		GSPlayerDeathReactions.SOUND_WHOOSH: GSAudioSynth.Voice.SPAWN,
	}

# --- Effects ----------------------------------------------------------------

## The effects reused instead of built and freed per event, while `cl_fx_pool` is 1.
const POOLED_FX: Array[StringName] = [&"prop_spawn"]
const FX_POOL_CVAR := &"cl_fx_pool"


## Sets [param def]'s gs-fx scene pooling when the shell's gs-fx has it (level 13); an older one builds each as before.
static func configure_pooled(def: GSFxDef, on: bool) -> void:
	if def != null and &"pooled" in def:
		def.set(&"pooled", on)


static func fx_catalogue() -> GSFxCatalogue:
	var c := GSFxCatalogue.new()

	var puff := GSFxDef.new()
	puff.id = &"prop_spawn"
	puff.scene_path = "%s/spawn_puff.tscn" % FX_DIR
	puff.lifetime_ms = 450
	puff.cost = 2
	puff.priority = 40
	puff.max_distance = 60.0
	puff.max_concurrent = 8
	puff.min_quality = 1
	# Reused from gs-fx's scene pool (level 13): no script, and nobody keeps the node.
	# tool_beam is never pooled: the presentation holds its beam and checks it is still valid.
	configure_pooled(puff, PlaylotProjectiles.fx_pool)
	c.add(puff)

	var beam := GSFxDef.new()
	beam.id = &"tool_beam"
	beam.kind = GSFxDef.Kind.BEAM
	beam.scene_path = "%s/tool_beam.tscn" % FX_DIR
	beam.lifetime_ms = 100
	beam.cost = 1
	beam.priority = 75
	beam.max_distance = 0.0
	c.add(beam)

	var punt := GSFxDef.new()
	punt.id = &"punt_shake"
	punt.kind = GSFxDef.Kind.SHAKE
	punt.shake_trauma = 0.22
	c.add(punt)

	var wave := GSFxDef.new()
	wave.id = &"wave_flash"
	wave.kind = GSFxDef.Kind.SCREEN
	wave.flash_peak = 0.2
	wave.flash_colour = Color(0.95, 0.55, 0.2)
	wave.flash_decay_ms = 450
	c.add(wave)

	if GSAddonApi.build_level("fc_weapons") >= GRENADE_FX_LEVEL:
		AwGrenadeFx.add_defs(c)

	return c


## Pushes the player's `gore` and `fx_quality` into the decals; env and command line
## (`GS_FX_DECAL_*`, `--decal-*`) layer under them through the config's own loader.
