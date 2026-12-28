extends Node3D

const PlaylotAmbience := preload("playlot_ambience.gd")
const PlaylotUserFiles := preload("playlot_user_files.gd")
const PlaylotPaths := preload("playlot_paths.gd")
const PlaylotZee := preload("playlot_zee.gd")

const PlaylotConfig := preload("playlot_config.gd")
const PlaylotFlashlight := preload("playlot_flashlight.gd")
const PlaylotEntity := preload("entities/playlot_entity.gd")
const PlaylotInventory := preload("playlot_inventory.gd")
const PlaylotLimits := preload("playlot_limits.gd")
const PlaylotPickup := preload("playlot_pickup.gd")
const PlaylotConstraints := preload("playlot_constraints.gd")
const PlaylotNpcWorld := preload("playlot_npc_world.gd")
const PlaylotNativeTick := preload("playlot_native_tick.gd")
const PlaylotRows := preload("playlot_rows.gd")
const PlaylotProjectiles := preload("playlot_projectiles.gd")
const PlaylotMap := preload("playlot_map.gd")
const PlaylotPlayer := preload("playlot_player.gd")
const PlaylotPlayerStack := preload("playlot_player_stack.gd")
const PlaylotProp := preload("playlot_prop.gd")
const PlaylotSpawnables := preload("playlot_spawnables.gd")
const PlaylotVehicle := preload("playlot_vehicle.gd")
const PlaylotVehicles := preload("playlot_vehicles.gd")
const PlaylotWeaponDef := preload("weapons/playlot_weapon_def.gd")
const PlaylotWorkshop := preload("playlot_workshop.gd")
const PlaylotWeapons := preload("playlot_weapons.gd")
const ToolPhysprop := preload("toolgun/tool_physprop.gd")
const PlaylotMaterials := preload("playlot_materials.gd")
const PlaylotAddons := preload("playlot_addons.gd")
const PlaylotProfiles := preload("playlot_profiles.gd")
const PlaylotUndo := preload("playlot_undo.gd")

## The playlot: a sandbox on a flat grass plate with spawnable props and a physics gun. Any map a server adds plays here too;
## a run timer comes only from `game/hooks/pg_timer` (see [member run_timer]). Nothing is networked here: the bridge is gs-net's.
## The one place every movement-half addon runs together, and the seams between them are where the bugs are: `examples/headless_playlot.tscn` runs the joins.

const CHANNEL := "playlot"

## The registry name a gs-server module finds this under: a module is loaded by path, and a path cannot carry an instance.
const SERVICE := &"playground"

## The map changed and everything has been rebuilt against it.
signal map_ready(map: GSMapDef)

## The first map, if any, is up. Check [member booted] first: [method change_map] may finish without suspending, so this has
## already fired before a caller reaches its `await` and the `await` never returns. A signal is not a state.
signal ready_for_players()

## A player now exists in [member players]. The net bridge builds the entity that replicates them,
## so a bot or test player replicates like one a peer asked for.
signal player_added(id: StringName)

## A player is about to stop existing. Emitted BEFORE the teardown, so a listener can
## still read what they were.
signal player_removed(id: StringName)

## Somebody switched creative mode on or off. See [method set_creative].
signal creative_changed(id: StringName, on: bool)

## A player's physics gun took hold of [param prop] or let go of it. What the net bridge
## tells everybody, so a connected client can draw somebody else's beam.
signal held_changed(id: StringName, prop: GSPropInstance, held: bool)

## A breakable map box (a pane of glass) broke: its index in the map document, where, and
## what it was made of. Emitted on every end that removes it, so a client plays the sound.
signal pane_broken(index: int, at: Vector3, material: StringName)

## The movement numbers changed (config edit on the authority, or the server's values arriving on a client). A server bridge replicates it.
signal movement_changed()

## A prop broke: where and what it was made of (an index into playlot_break_fx.gd MATERIALS). Every end that draws it.
signal prop_shattered(at: Vector3, material: int)

## A shot, blast or blow took health off a body, a breakable prop or a pane: the authority's confirmation (never a prediction)
## the shooter's hit marker is drawn from, sent to the shooter alone. [param victim] only groups hits on one thing
## ([method hit_victim_id]); [param point] is where the number goes up. Fed from the four damage sites ([method confirm_hit]).
signal hit_landed(player_id: StringName, victim: int, amount: float, point: Vector3, killed: bool, headshot: bool)

## Somebody walked over a weapon lying in the world. The bridge gives it to them on a
## server; the client equips it offline.
signal weapon_picked_up(player_id: StringName, weapon_id: StringName)

## Somebody finished a timed run of [param time] seconds; [param rank] is 0 when not filed and [param reason] says why.
## Emitted only by a run timer (see [member run_timer]); a time, not gs-timer's run object, so this compiles without it.
signal run_filed(player_id: StringName, time: float, rank: int, reason: String)

@export_group("Content")

## Layered configuration, created with the defaults if left empty. A config rather than exports on this node, because a
## dedicated server is configured by somebody not opening the editor. See [PlaylotConfig].
@export var config: PlaylotConfig = null

## A JSON file to layer over [member config]'s defaults, or empty for none.
@export var config_file: String = ""

@export_group("Role")

## Simulation ticks per second. The engine's rate wins when gs-server has set it from `sv_tickrate`
## (see [method _resolve_tick_rate]); the export is the fallback. It stamps every filed run.
@export_range(1, 240, 1) var tick_rate: int = 128

## Registry scope, so a server game and a client game can share one process (every headless netcode test does). Without it
## both register under one name and a lookup of `playlot` silently reaches whichever booted last.
@export var service_scope: StringName = &""

## Whether this instance is the authority: it times, it ranks, it spawns props. Derived from [member PlaylotConfig.authoritative]
## on ready rather than exported beside it, so the two cannot disagree. A client leaves it false and runs its own copy for its HUD.
var authoritative: bool = true

## What the hooks of the addons folder registered: the Q menu's Addons tab, and where a
## chosen entry runs. Built in [method _ready] after the world exists. See
## [PlaylotAddons].
var addons: PlaylotAddons = null

## The NPC and pack-weapon menu derived from profiles, and their live edit. See [PlaylotProfiles].
var profiles: PlaylotProfiles = null
## Replaces the profile config roots (tests); empty uses `res://cfg`, `user://cfg` and `--config`.
var profile_roots := PackedStringArray()

## An addon's callback has something every client must be told; the net bridge sends it.
signal addon_message(addon: String, body: Dictionary)

## [param who] undid something (a prop, or a disaster an addon registered); [param at] is where it was, or zero. Fires on
## the authority, and on a client when the authority says so, so a client plays its own player's cue from this.
signal undone(who: StringName, at: Vector3)

## What each player may undo, props and addon-made things in spawn order. See [PlaylotUndo].
var undo_stack: PlaylotUndo = null

## Whether [signal ready_for_players] has been emitted. See that signal.
var booted: bool = false

var maps: GSMapSession = null

## Whether the map session's own clock running out changes to the rotation's next map. On for a sandbox with no vote; off once
## [code]PlaylotModule[/code] has a ballot, because both acting ended a map the players had voted to extend on the old clock.
var rotation_ends_maps: bool = true

## The clock that ends a map, as [method GSVoteClockView.state_of] describes it; set by [code]PlaylotModule[/code], unset on a sandbox with no vote.
## A Callable rather than the vote, because the game does not know the vote exists. [method time_left_text] (so `pg_status` and
## [method describe]) reads it: reading the session's clock instead showed a limit an extend had already moved.
var clock_fn: Callable = Callable()

## The run timer, or null: the game ships none. `game/hooks/pg_timer`'s hook attaches a `GSTimerManager` through [method attach_run_timer]
## only when `addons/gs_timer` is present. Untyped and called by name, because every script must compile without gs-timer;
## every call is guarded on null.
var run_timer: Object = null
var props: GSPropSpawner = null

## The vehicles. Every one of them is also a [GSPropInstance] in [member props] — see
## [PlaylotVehicles] for why both, and [PlaylotSpawnables.Kind.VEHICLE] for the
## one field of `meta` that joins them.
var vehicles: GSVehicleSpawner = null
var boards: GSLeaderboardManager = null
## Where the boards live; null builds one layered from [constant BOARDS_CONFIG_PATH].
var boards_config: GSBoardsConfig = null

const BOARDS_CONFIG_PATH := "user://playlot_boards.json"


## The scripted spawnables in the world, ticked every simulated tick. A list beside the spawner's rather than a walk over it,
## which would ask a thousand props a hundred and twenty-eight times a second whether they are an NPC.
var entities: Array[PlaylotEntity] = []

## What the entities can perceive, shared by all of them: gs-npc's [GSNpcSenses], which acquires at one threshold and drops at a weaker one.
## "Nearest player" recomputed per tick made a chaser turn back and forth between two players and forget one behind a pillar.
## One object for the world because its tuning is the world's; how far a thing can see belongs on its catalogue entry.
var npc_senses: GSNpcSenses = null

## How good every NPC is, server-wide: `npc_skill`, `npc_reaction_scale`, `npc_reaction_min`, bound by the module. On the world because
## both the waves' spawner and a sandbox hunter built by the spawn menu need it, and neither owns the other.
var npc_skill: GSNpcAiSkill = GSNpcAiSkill.new()

## How many props, NPCs, entities, vehicles, balloons, weapons and constraints one player may
## have, and the roles that get more. gs-props asks it through
## [member GSPropSpawner.limit_resolver]; the module binds `pg_max_*` and `pg_limit_roles`.
var spawn_limits: PlaylotLimits = PlaylotLimits.new()

## Welds, ropes and no-collides between props. Built by the tool gun.
var constraints: PlaylotConstraints = null

## Standing on a moving prop carries a player with it (`config.prop_surfing`). gs-props'
## own, under the spawner; each player asks it once a tick after its move
## ([method PlaylotPlayer._on_simulated]).
var carry: GSPropCarry = null

## gs-props' health and breaking, for `config.destruction`. Built on every machine; only the
## authoritative one hurts anything (see [method hurt_prop]).
var prop_damage: GSPropDamage = null

## Props wired to props (gs-props' GSPropIO): buttons, levers and doors. See `_machines`
## in PlaylotSpawnables, [method use_prop] and [method _on_io_input].
var io: GSPropIO = null

## How long a door takes to swing, and how far a player reaches to press something.
const DOOR_SECONDS := 0.6
const USE_REACH := 2.6

## Door instance id -> {"open": bool, "t": float 0..1, "base": Transform3D}. `base` is where
## it stood shut, taken when it starts to open from shut, so a door somebody moved first
## swings from where they put it.
var _doors: Dictionary = {}

## Lever instance id -> on.
var _levers: Dictionary = {}

## Debris instance id -> the game time it goes, in seconds.
var _debris_expiry: Dictionary = {}

## Props breaking right now. A barrel's blast reaches the barrel itself, which is still in the
## spawner while it explodes; hurting it again breaks it again, for ever. Cleared at the end of
## the outermost blast, so a chain of barrels still goes up, once each.
var _breaking: Dictionary = {}
var _blast_depth: int = 0

## Who is holding whom with the physics gun. The module binds `pg_pickup*` to it and hands
## it the same roles [member spawn_limits] uses.
var pickup: PlaylotPickup = PlaylotPickup.new()

## What an armed NPC's brain asks the world, and where its squads and sounds hang.
var npc_world: PlaylotNpcWorld = null

## Grenades and rockets in flight. Built on both ends: the authority detonates, a client
## flies what it is told about so it can draw it.
var projectiles: PlaylotProjectiles = null

## Every armed NPC alive — soldiers and rebels. They are perception candidates for each other.
var armed_npcs: Array = []

## Candidate id -> armed NPC, kept with [member armed_npcs], so asking where one is does not walk them all.
var _armed_by_id: Dictionary[StringName, Node3D] = {}

## Players and armed NPCs, as candidates. See [method _rebuild_npc_candidates]; the older
## entities perceive [member npc_candidates], players only, and are unchanged.
var npc_candidates_all: Array = []

## What each player wants the NPCs they spawn to carry: a weapon id, `none`, or absent for
## the catalogue's own choice. Set from the Q menu's entities tab.
var npc_weapon_choice: Dictionary = {}

## The squads armed NPCs fight in, and the sounds they hear.
var npc_squads: GSNpcAiSquads = GSNpcAiSquads.new()
var npc_sounds: GSNpcAiSounds = GSNpcAiSounds.new()

## How far a gunshot is heard by an NPC, in metres.
const GUNFIRE_RADIUS := 30.0

## Push on a prop per point of a shot's damage. The same feel as `PlaylotZee.shove_props`.
const SHOT_IMPULSE := 0.6

## The players as [GSNpcSenses.Candidate]s, rebuilt once per simulated tick and not once per entity: twenty NPCs would each build
## their own identical list.
var npc_candidates: Array = []

## What a player may hold. See [PlaylotWeapons].
var weapons: Array[PlaylotWeaponDef] = []

## What every player is carrying: prepaid props, a grid and a weight (see [PlaylotInventory], [PlaylotInventoryNet]).
## The game's on both ends: a server holds one bag per person and decides, a client holds its OWN bag and predicts.
var inventory: PlaylotInventory = null

## The node loaded maps and spawned props are put under.
var world: Node3D = null

## Who is in the session, which side, what class, where they start, and the physics. See [PlaylotPlayerStack]. Built last and
## binds to everything else; it adds no authority, it keeps one set of records in step so a scoreboard, a spectator seat and a
## start selector read the same thing.
var player_stack: PlaylotPlayerStack = null

## Every world object this game has an id for ([GSEntityTable]), opened on join by the game and not by whichever layer needs an id
## first: otherwise a player had two entity ids depending on which layers were enabled. Named `entity_table` because
## [member Playlot.entities] is the sandbox's own list of spawned `PlaylotEntity`s; the day the two concepts merge this takes the name.
var entity_table := GSEntityTable.new()

## What a dead body does, and which death reactions the server allows: gs-player-char's
## `sv_ragdoll*` cvars, bound by the module (REPLICATED) and followed by a client through its
## link, because the client draws the bodies. Decided with by [method PlaylotArena.decide_death].
var ragdoll_rules: GSPlayerRagdollRules = GSPlayerRagdollRules.new()

## Zee guns lying in the world (`sv_weapon_drop*`); built in `_ready`, on both ends.
var weapon_layer: Node = null

## The current map's toys (gs-props' [GSPropBodyBox]): built from `map_toys()` on both ends, simulated where [member authoritative] and
## posed from snapshots on a client. A child of this node, not of the map, whose tree is classified onto `world` and would take every
## toy with it. Null before a map.
var toys: GSPropBodyBox = null

## gs-props' `sv_toys*` (whether a map's toys are there, how many simulate at once, how hard a
## walk pushes one). Bound by the module (REPLICATED) and followed by a client, which draws them.
var toy_rules: GSPropBodyRules = GSPropBodyRules.new()

## Aim-down-sights numbers (`zee_ads_rules`, REPLICATED): the server's cfg over the shipped defaults, handed to every Zee rig.
## Bound by the module and followed by a client. Null without zee-gs-weapons ([PlaylotZee]).
var ads_rules: Resource = PlaylotZee.Art.load_ads_rules()
## `sv_grenade_*`, kept across maps so a cvar bound once survives the projectile layer's rebuild.
var grenade_rules := GSGrenadeRules.new()

## The map's toys are about to go (a map change), on both ends. What the bridge releases their
## entities on, before the nodes are freed.
signal toys_clearing()

## Pack content ([method follow_workshop]) appeared, went, or was hidden by a session change.
signal workshop_changed()

## The Workshop's adapter, once [method follow_workshop] has been called.
var workshop: PlaylotWorkshop = null

## The map's toys are built, on both ends. What a client's bridge pairs them on.
signal toys_built()

## gs-player-controller's `mp_forceview` and `mp_solidplayers`, and the ambience cvars (`pg_ambient*`): bound by the module
## (REPLICATED) and followed by a client through its link.
var ambient_rules: GSAmbienceRules = PlaylotAmbience.make_rules()
var view_rules: GSPlayerViewRules = make_view_rules()
var body_rules: GSPlayerBodyRules = GSPlayerBodyRules.new()
## Lag-compensated hulls (`mp_solidplayers_unlag`): `PlaylotHullView`, set by a netcode bridge on both ends; null in a game with no network, where nothing is lagged.
var hull_view: RefCounted = null
## gs-mobile's touch cvars (`sv_mobile_*`, `sv_aim_assist*`, `sv_autofire*`): bound by the module (REPLICATED), followed
## by the client's overlay. Nothing here has an enemy to shoot at, so the defaults stay (no auto-fire, no aim assist).
var mobile_rules: GSMobileRules = GSMobileRules.new()

## The view rules with this game's extra `selfie` view, cycled last (`mp_viewcycle` reorders or drops it).
static func make_view_rules() -> GSPlayerViewRules:
	var rules := GSPlayerViewRules.new()
	rules.register_mode(&"selfie")
	rules.view_cycle = PackedStringArray(["fp", "tp", "selfie"])
	return rules


## Binds [member config] to cvars, the cfg/ yml layers and the workbench; made by `_ready`.
var config_binder: GSGameConfigBinder = null

## The flashlight's config and binder, made on first use so a suite that builds a game by hand still has one; the map the lights were last set for.
var flashlight_config: GSFlashlightConfig = null
var flashlight_binder: GSGameConfigBinder = null
var _flashlight_map: String = ""

## gs-team's block rules (`!block`, `!noblock`, `mp_teamblock`), set by the server module or
## `GSGameClient.add_noblock`. They feed [member body_rules]'s `pair_fn`.
var block_rules: Object = null:
	set(value):
		if block_rules != null and block_rules.is_connected(&"changed", body_rules.refresh):
			block_rules.disconnect(&"changed", body_rules.refresh)
		block_rules = value
		if block_rules != null and block_rules.has_signal(&"changed"):
			block_rules.connect(&"changed", body_rules.refresh)

var players: Dictionary = {}

## The movement styles, by id: gs-player-controller's own set.
var movement_styles: Dictionary = {}

## The styles' ids in declared order, which is the same on every machine. What a style index
## means on the wire, and what the style key cycles through.
var style_order: Array[StringName] = []

## Simulation ticks run. The tick number every player is stamped with.
var _tick: int = 0

## Frame time not yet spent on a simulation tick.
var _accumulator: float = 0.0

## Whether something else drives the tick — a net bridge, whose tick has to happen
## between gs-net applying inputs and building the snapshot. See [PlaylotNetBridge].
var external_tick: bool = false


## Map box index -> `{node: StaticBody3D, health: float, material: StringName}` for every box
## whose material breaks (gs-physics' `break_health`: glass). Rebuilt per map.
var panes: Dictionary = {}

## Indices of the panes broken on this map, in order. What a joiner is told.
var broken_panes: Array[int] = []

## Whether breakable boxes break at all (`pg_breakable_glass`, on). Independent of
## `destruction`, which is about props: glass in a map is there to be broken.
var panes_break: bool = true

## The movers that were fast as the last tick left them: what a body was doing BEFORE the
## contact that stopped it, which is the speed it hit the pane at. Swept against the panes by
## gs-props (natively through gs-sim when loaded; `props_native_panes`).
var _pane_hits := GSPropPaneImpacts.new()

## Which props, players, debris and doors have work this tick, from GameSpice Sim when it is there.
var _tick_native := PlaylotNativeTick.new()

## The players' movement, everybody in one native loop.
var player_rows := PlaylotRows.new(self)


## Who a map's own props belong to. Not a player id (one is `u<n>`), so no player's limits,
## undo or "remove mine" reach them, and the map change that clears every prop clears them.
const MAP_OWNER := &"map"


## Every waypoint placed, in the order placed. See [method nearest_waypoint].
var waypoints: Array = []


## gs-game's `GSGameMapEdit` (duck-typed) once the server module installs it; the spawn tool sends it the shared commands.
var map_edit: Object = null

## `func(who: StringName) -> bool`: whether `who` may edit the map's data. Unset, nobody may.
var map_edit_allowed_fn: Callable = Callable()


## `func(victim: StringName, amount: float) -> bool`: hurts a player standing in a hazard (lava) and says whether it did. The module sets it to
## the arena's `hurt` while the arena is on; unset or false, a hazard sends the player back to the spawn, so a sandbox where nobody can be hurt still says "not in there".
var hazard_hurt: Callable = Callable()

## The current map's liquid volumes, `[{box: AABB, material, index}]`, from a document map.
var liquids: Array = []


## Seconds a prop lasts in lava before it is gone.
const MELT_SECONDS := 1.0

## `func(attacker: StringName, victim: StringName, amount: float, distance: float)`: how an
## NPC's shot hurts a player. Set by the module to the arena's `hurt` while the arena is
## on; unset, NPCs cannot hurt players — the sandbox's own rule.
var arena_hurt: Callable = Callable()


## The server's maps.yml, or null when there is none (every map rotates, as it always did).
var rotation_file: GSMapRotationFile = null


## Where a checkout links playlot-maps' documents.
const CUSTOM_MAPS_DIR := "res://maps/custom"

## Where internal-use-only originals (`*_orig` ids) are unzipped to: the user folder, never shipped.
const USER_MAPS_DIR := "user://maps"

## The one scene every map document is built by. See `maps/pg_data.gd`.
const DATA_MAP_SCENE := "res://maps/pg_data.tscn"


## match id -> record key, for the players who have one. See [method record_key].
var _record_keys: Dictionary = {}
## record key -> match id, the other way, for what a run timer reports back.
var _match_ids: Dictionary = {}


## How close two players may stand at a spawn, and how far one may be stepped aside.
const SPAWN_SPACING := 1.5
const SPAWN_RINGS := 2

## What a person weighs on a see-saw, kg.
const PERSON_MASS := 70.0

## How far the use key reaches a toy: a ball at your feet, a switch at arm's length.
const TOY_REACH := 2.6

## A grenade's or a barrel's blast at its centre, m/s to a toy of up to 3 kg.
const TOY_BLAST_SPEED := 12.0


## A toy made a sound (a bounce, a knock, a switch, a honk), on whichever end drew it: what the
## presentation plays.
signal toy_sound(id: StringName, at: Vector3, strength: float)


## How many [method next_seed]s have been handed out. Never reset, so a second round does not
## replay the first.
var _seed_serial: int = 0


## Finds the addons folder's hooks. After the world, so a hook may parent nodes under it.
func _build_addons() -> void:
	addons = PlaylotAddons.new()
	addons.message.connect(func(addon: String, body: Dictionary) -> void:
		addon_message.emit(addon, body)
	)
	undo_stack = PlaylotUndo.new()
	undo_stack.attach(props)
	addons.undo_sink = undo_stack.push
	undo_stack.undone.connect(_on_undone)
	addons.undo_heard.connect(func(who: StringName, at: Vector3) -> void: undone.emit(who, at))
	profiles = PlaylotProfiles.new()
	profiles.setup(profile_roots)
	profiles.apply_npcs(props.catalogue)
	profiles.runtime.profile_changed.connect(_on_profile_changed)
	addons.profiles = profiles
	addons.defs_once = config == null or config.addons_defs_once
	var count := 0
	var providers := 0
	var roots := PlaylotAddons.addon_roots(PlaylotPaths.root())
	for i in roots.size():
		count += addons.scan(self, authoritative, roots[i])
		providers += addons.scan_providers(self, roots[i], i == 0)
	GSLog.info(CHANNEL, "addons folder scanned", {"roots": roots, "hooks": count, "providers": providers, "plain": addons.skipped().size()})


## Undoes [param who]'s newest spawn, prop or disaster. False when there is nothing to undo.
func undo(who: StringName) -> bool:
	return undo_stack != null and undo_stack.undo(who)


func _on_undone(who: StringName, at: Vector3) -> void:
	undone.emit(who, at)
	addon_message.emit(PlaylotAddons.UNDO_ADDON, {"undo": String(who), "at": [at.x, at.y, at.z]})


## A profile edit landed (here, or from the server): new spawns read the new numbers at once; live
## NPCs of that profile take them through [method PlaylotEntity.re_apply].
func _on_profile_changed(kind: String, id: String, _revision: int) -> void:
	if kind == GSWeaponProfiles.KIND and addons != null:
		var _n := addons.reapply_weapons(self, id)
		return
	if kind != GSNpcProfiles.KIND or props == null:
		return
	profiles.apply_npcs(props.catalogue, id)
	for entity in entities:
		if is_instance_valid(entity) and entity.def != null and String(entity.def.id) == id:
			entity.re_apply()


## Stands up the player-facing addons and binds them to this game, after the maps: it reads the start points the map session
## loads, and a stack built before them binds to nothing and reports success.
func _build_player_stack() -> void:
	player_stack = PlaylotPlayerStack.new()
	player_stack.name = "PlayerStack"
	# A client mirrors the server's physics; re-applying a sandbox profile there would
	# have its props settle on a different schedule from the server's, which in a
	# server-authoritative sandbox is visible as props that snap.
	player_stack.apply_physics = authoritative
	add_child(player_stack)

	var res := player_stack.setup(self)

	if not res.ok:
		GSLog.warn(CHANNEL, "the player stack is off", {"why": res.error.message})
		remove_child(player_stack)
		player_stack.queue_free()
		player_stack = null


## The rate everything counts in: the engine's when a server has set it (`sv_tickrate` into `Engine.physics_ticks_per_second`), else the
## export, a rendering default on a client or test. Every record is stamped with it, so a server retuned from 64 to 128 would
## otherwise file times against 64 with no error anywhere.
func _resolve_tick_rate() -> int:
	var engine_rate := Engine.physics_ticks_per_second

	if engine_rate > 0:
		return engine_rate

	return tick_rate


func _build_styles() -> void:
	for style in GSFpsStyle.defaults():
		movement_styles[style.id] = style
		style_order.append(style.id)


func _build_leaderboards() -> void:
	boards = GSLeaderboardManager.new()
	boards.name = "Leaderboards"
	if boards_config == null:
		boards_config = GSBoardsConfig.for_game("playground")
		var layered := boards_config.load_layered(PlaylotUserFiles.resolve(BOARDS_CONFIG_PATH))
		if not layered.ok:
			GSLog.warn(CHANNEL, "the boards configuration is not usable, using memory", {
				"why": str(layered.error),
			})
			boards_config = GSBoardsConfig.for_game("playground")
	boards.backend = boards_config.backend
	# Off by default: publishing sends player names and times off the server, and
	# that is an operator's decision rather than a default.
	boards.report_to_backbone = config.report_to_backbone
	add_child(boards)

	# No boards are defined here: the game ranks nothing by itself. A run timer defines its
	# own (`fastest`, `top_speed`, `points`) when a server adds one.


func _clock_seconds() -> float:
	return float(_tick) / float(maxi(tick_rate, 1))


## The seed a generated map is built from. Zero means "pick one and announce it": a world nobody can name the seed of cannot be
## shared. `pg_seed` is the cvar and the seed used is logged either way. Taken from gs-randomness when a game has one, so a
## generated map and every other random thing in the session come from one seed.
func map_seed() -> int:
	if config != null and config.map_seed != 0:
		return config.map_seed

	var rng: Object = GSRegistry.get_service(&"gs_random_source")
	if rng != null and rng.has_method("seed_for"):
		return int(rng.call("seed_for", &"map"))

	# Nothing configured and no randomness manager: a fixed seed rather than a random
	# one, because a sandbox that is a different shape on every boot and cannot say why
	# is worse than one that is always the same.
	return 1


## A stable seed for the next thing wanting its own randomness (a scripted entity's [member GSNpcInstance.seed], a broken prop's
## debris): the session's [method map_seed] and a count of what has asked, a stream per kind. Never an object id, which moves
## whenever anything earlier allocates and made NPCs and debris move differently build to build. Always above 1: gs-npc-ai reads 0 or 1 as the preset's.
func next_seed(kind: StringName) -> int:
	_seed_serial += 1
	return GSRandomStream.new(map_seed()).stream_for(kind, _seed_serial).range_i_at(0, 2, 0x7FFFFFFF)
