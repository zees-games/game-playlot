extends Node


const Playlot := preload("playlot.gd")
const PlaylotBindings := preload("playlot_bindings.gd")
const PlaylotProp := preload("playlot_prop.gd")
const PlaylotBrowser := preload("client/playlot_browser.gd")
const PlaylotConfig := preload("playlot_config.gd")
const PlaylotHud := preload("playlot_hud.gd")
const PlaylotNetBridge := preload("net/playlot_net_bridge.gd")
const PlaylotPlayer := preload("playlot_player.gd")
const PlaylotPresentation := preload("playlot_presentation.gd")
const PlaylotIcons := preload("playlot_icons.gd")
const PlaylotViewGrip := preload("playlot_view_grip.gd")
const PlaylotServices := preload("playlot_services.gd")
const PlaylotProfileScreen := preload("playlot_profile_screen.gd")
const PlaylotMapEditView := preload("playlot_map_edit_view.gd")
const PlaylotSpawnMenu := preload("playlot_spawn_menu.gd")
const PlaylotVoice := preload("client/playlot_voice.gd")
const PlaylotWeapon := preload("weapons/playlot_weapon.gd")
const PlaylotWeapons := preload("playlot_weapons.gd")
const PlaylotZee := preload("playlot_zee.gd")
const PlaylotWeaponDef := preload("weapons/playlot_weapon_def.gd")
const PlaylotTouch := preload("client/playlot_touch.gd")
const PlaylotMultitool := preload("playlot_multitool.gd")
const PlaylotMultiDevice := preload("playlot_multi_device.gd")
const PlaylotFigure := preload("playlot_figure.gd")
const PlaylotMultiMount := preload("playlot_multi_mount.gd")
const PlaylotMapDrop := preload("client/playlot_map_drop.gd")
const PlaylotClientPrewarm := preload("client/playlot_client_prewarm.gd")
const PlaylotShotSound := preload("client/playlot_shot_sound.gd")
const PlaylotWorkbenchSets := preload("playlot_workbench_sets.gd")

## Boots a playable playlot: one local player, a camera, a HUD, a spawn menu and the keys
## (listed in docs/client.md). Separate from [Playlot], the simulation: a dedicated server
## never loads this.

const CHANNEL := "playlot.client"

## Where gs-server's client publishes its [GSClientLink] before a game scene loads.
const LINK_SERVICE := &"gs_client_link"

## Ids the tools are addressed by, here and in [PlaylotSpawnMenu].
const TOOL_PHYS := &"phys"
const TOOL_GRAV := &"grav"
const TOOLGUN := &"toolgun"
## The tool gun mode that edits a selected prop (`game/toolgun/tool_edit.gd`).
const EDIT_MODE := &"edit"

## How long Q may be held before releasing it closes the menu: a tap pins it open, a hold is a
## glance. A quarter of a second is longer than a click and shorter than a look.
const MENU_TAP_SECONDS := 0.25

## Where a spawned prop appears, in metres in front of the eye.
const SPAWN_REACH := 3.0

## The map to open on if the configuration names none. A client has to be somewhere.
const FALLBACK_MAP := &"pg_flatgrass"

@export var player_id: StringName = &"local"

## What the last undo cue asked of the audio (tests read it).
var last_undo_cue: Dictionary = {}
@export var display_name: String = "Player"

## Configuration handed to the [Playlot] this builds, or null for the defaults. Forwarded, not
## set afterwards: `Playlot._ready` layers it and loads `initial_map` inside `add_child`.
@export var config: PlaylotConfig = null

## A JSON file to layer over [member config]. Passed straight through.
@export var config_file: String = ""

## The dedicated server's client link, when this client is on a server. Set before this node enters
## the tree; with it the playlot is a mirror (not authoritative, no player of its own, every
## action sent as intent), without it the local sandbox `headless_playlot` drives.
@export var link: Node = null

## The match the workbench's Players and Match pages read (GSGameWorkbench walks up to `game`).
var game: Playlot:
	get: return playlot

var playlot: Playlot = null
## [member playlot] under its name from before the Playlot rename, read only: what a delivered client is looked up by from outside (gs-server-deploy's client check reads it with [code]get[/code]).
var playground: Playlot:
	get:
		return playlot
## Asks a server whether this player may edit it (sv_workbench_remote); null offline.
var workbench_remote: GSGameWorkbenchRemoteClient = null
var net: GSNetManager = null
var bridge: PlaylotNetBridge = null
var player: PlaylotPlayer = null
var hud: PlaylotHud = null
## Takes maps dropped on the window or the executable, and chosen from the menu's "Import a map" row (gs-map's GSMapImport); null on a gs-map older than API 52.
var map_import: GSMapImport = null
## [member map_import]'s intake (a GSMapDropIntake).
var map_drop: Node = null

## The client half of chat: the channels, the history, the unread counts and the gap
## detection. It decides nothing — every rule is the server's.
var chat: GSChatClient = null

## The client half of voice. Every call on it is guarded, because "there is no microphone"
## is a legitimate machine rather than an error.
var voice: PlaylotVoice = null

## What this client is on: health, armour, and the match clock. Drawn, never decided.
var health: int = 100
var armour: int = 0
var match_label: String = ""
var match_seconds: float = 0.0
var camera: Camera3D = null
## True once the zee weapon-view warm was asked for (`PlaylotZee.Art.warm_views`), once per client.
var _views_warmed: bool = false
## Keeps the screen covered, and the local body and the input still, until the level, the
## player and the camera are all in. See [method _build_gate].
var gate: GSLoadGate = null

## gs-game's platform layer: builds the gate, answers link and offline, flushes the browser's
## filesystem, and says when input is blocked. Not its settings, console, pointer or board.
var platform: GSGameClient = null
## Whether an offline client fetches the world's art slices and the locked pack; a suite sets it false so it needs no network.
var fetch_content: bool = true

## The player asked to leave from the pause menu. Announced, not acted on: what "leave" means
## belongs to whatever loaded this client (a shell, an embedded page, a development scene).
signal leave_requested()

var screens: GSScreenStack = null

## The escape menu: gs-menu's, with the settings behind it, help, the server list and
## Leave. See [method _build_pause]. Also holds the Tab scoreboard.
var game_menu: GSMenu = null

## What pushes the window, frame-rate and theme settings at the engine. The presentation
## applies its own (volumes, view, effects) as it always did.
var applier: GSMenuApplier = null
## Every key this client reads ([PlaylotBindings]), as the player has it bound.
var keys: GSMenuBindings = null
var menu: PlaylotSpawnMenu = null

## The server list, on the same stack as the spawn menu.
var browser: PlaylotBrowser = null

## The admin workbench (F6): live NPC and weapon profile edits. Only an admin is let in.
var profile_screen: PlaylotProfileScreen = null
## Staff's spawn point markers and form; null until first used.
var map_edit_view: PlaylotMapEditView = null
var _profile_admin := false
var _profile_probing := false

## Settings, randomness, audio, effects and the console.
var presentation: PlaylotPresentation = null

## Somebody picked a server in the browser. What a launcher connects to.
signal server_chosen(address: String)

## Which prop the spawn key places. Armed by the menu.
var selected_prop: StringName = &"crate"

## The tool gun mode and its settings, as last picked on the Q menu's tools tab.
var tool_mode: StringName = &"resize"
var tool_mode_settings: Dictionary = {}

## The prop the tool gun's edit mode has selected — this client's own copy of it, the mirror
## when connected — or null. Highlighted by [member _selection_box].
var edit_target: Node3D = null
var _selection_box: MeshInstance3D = null

## Which tool is in hand: [constant TOOL_PHYS], [constant TOOL_GRAV], or a weapon id.
var tool: StringName = TOOL_PHYS

## The weapon in hand, when [member tool] is neither built-in gun. Instantiated per equip, not
## pooled: a weapon has state (charge, cooldown) a shared instance would carry between hands.
var weapon: PlaylotWeapon = null

## The hands and the gun, under the first-person camera, while a zee weapon is in them.
var zee_view: Node3D = null

## The model of a toy or tool in hand (physics gun, launcher, tool gun, ...); null with a zee gun.
var toy_view: Node3D = null

## Fire, alt and reload for a zee weapon offline, as command bits. A connected client sends
## the same bits in [member _net_buttons] instead, and the server runs the shot.
var _zee_buttons: int = 0
## The Aim key held with a zee gun in hand (`PlaylotBindings.AIM`, right mouse): the hands
## come up and the lens zooms. Presentation only.
var _aiming: bool = false
## The hit flinch the platform drives; `blocked()` refuses the sights for a moment after a hit (sv_unscope_hit).
var _hit_flinch: GSGameHitFlinch = null

## Whether the pointer was a look input at the last frame; see the click branch of
## `_unhandled_input`, and the 'Click to play' notice in `_process`.
var _was_driving: bool = false

## Whether the physics gun's button is down.
var _holding: bool = false
var _wheel: GSWeaponWheel

## Whether the gravity gun is pulling.
var _pulling: bool = false

## Whether Shift is down, which turns mouse motion into prop rotation.
var _rotating: bool = false

## When Q went down, so a release can tell a tap from a hold.
var _menu_down_at: float = 0.0

## Whether the menu is up because it was tapped rather than because Q is still down.
var _menu_pinned: bool = false

## Input sampling, on a networked client only. A local player samples through their own
## [GSFpsSampler]; a networked one is handed a command by this loop instead, because
## the command has to be stamped for a tick and kept for reconciliation.
var _sampler: GSFpsSampler = null

## The phone's on-screen buttons; null off a touch device.
var _touch: RefCounted = null

## The tool triggers, as command buttons. Held rather than edge-triggered: the server decides what
## a press and a hold each mean (PlaylotNetBridge._drive_tools), and a client sending only
## edges would drop one to packet loss and leave a player holding a crate they let go of.
var _net_buttons: int = 0


## Hands world events to the presentation layer. On a networked client only YOUR props make a noise:
## the join backlog replays every existing prop through the same PROP event.
## The load gate: the screen stays covered, and the body and input stay still, until the level, player and camera are ready.
func _build_gate() -> void:
	platform = GSGameClient.new()
	platform.name = "Platform"
	platform.force_offline = link == null and OS.get_cmdline_user_args().has("--offline")
	platform.link = link
	platform.use_standalone_content = fetch_content
	# GameSpice Game compiles the converted world's shaders (gs-map surfaces and BSP meshes) behind the loading cover;
	# PlaylotClientPrewarm still builds the props, shots and effects.
	platform.use_world_shader_warm = true
	# Not built by the platform: the settings document is PlaylotPresentation's (handed over by `adopt_menu`) and the console follows that menu.
	# The pointer is the platform's except while the Q menu or server browser is up; Tab is the roster's, not the platform's board.
	platform.use_settings = false
	platform.use_console = false
	platform.escape_releases_pointer = true
	platform.pointer_fn = func() -> bool:
		return screens == null or not screens.any_open()
	platform.scoreboard_action = &""
	platform.spawned_fn = func() -> bool:
		return player != null and camera != null and camera.is_inside_tree()
	# The chat box, the console and the menu have the keyboard; polled by the platform each
	# frame, so there is no signal to forward from each of them.
	platform.busy_fn = _input_busy
	add_child(platform)
	gate = platform.gate
	gate.name = "LoadGate"
	# gs-core 55: the batched boxes' hidden originals (kept for picking, one mesh each) are ~48k of the
	# level's warm-up items, of which ~2k draw; effects reach the gate through warm_up, not the tree.
	gate.warm_visible_only = true
	gate.watch_content()  # downloads and quota errors show a bottom-right bar, even with no cover
	gate.hold(&"map", "Loading the map")
	platform.input_blocked_changed.connect(_suspend_input)


## Releases the map hold once the first level is in, and holds again for each map change.
## Connected to `changing` (before the old level goes) and `changed` (the new one is built).
func _wire_gate_to_maps() -> void:
	# Held before the map lets go, so the cover stays up while the first spawn, shot and menu are built.
	_build_prewarm()
	gate.release(&"map")
	playlot.maps.changing.connect(
		# GSMapSession waits a frame after `changing`, so the cover is drawn before the heavy unload.
		func(_from: GSMapDef, _to: GSMapDef) -> void:
			await platform.begin_map_change("Loading the map")
	)
	playlot.maps.changed.connect(
		func(_map: GSMapDef, _loaded: Node) -> void: platform.end_map_change()
	)
	# A change that failed lets go too, loudly. Unhandled, the cover stayed up for the gate's
	# whole timeout ("a load step did not finish ... Loading the map") and the player was left
	# on the old map with no word of why.
	playlot.maps.change_failed.connect(
		func(map: GSMapDef, reason: String) -> void:
			platform.end_map_change()
			var map_name := String(map.id) if map != null else "?"
			GSLog.error(CHANNEL, "the map change failed", {"map": map_name, "why": reason})
			if hud != null:
				hud.notice("Could not load %s: %s Pick it again to retry." % [map_name, reason])
	)


## The warm-up that runs under the cover once the first map is in.
var prewarm: PlaylotClientPrewarm = null

## The layered shot every armed rig plays through, built once rather than per weapon picked.
var shot_sound: PlaylotShotSound = null


func _build_prewarm() -> void:
	if shot_sound == null:
		shot_sound = PlaylotShotSound.new()
		shot_sound.name = "ShotSound"
		add_child(shot_sound)
	prewarm = PlaylotClientPrewarm.new()
	prewarm.shot_sound = shot_sound
	prewarm.name = "Prewarm"
	prewarm.gate = gate
	prewarm.config = config
	prewarm.catalogue = playlot.props.catalogue if playlot.props != null else null
	prewarm.fx_catalogue = presentation.fx.catalogue if presentation != null and presentation.fx != null else null
	prewarm.blood = presentation.blood if presentation != null else null
	add_child(prewarm)
	var _started := prewarm.start()


## True while the load gate covers the screen: no input, no tool, no prediction.
func _covered() -> bool:
	return gate != null and not gate.is_open()


const VIEW_NAMES := {&"fp": "first person", &"tp": "third person", &"selfie": "selfie"}

const VIEW_ARMS_SCRIPT := "res://addons/gs_player_char/nodes/gs_player_view_arms.gd"

## The camera of the `selfie` view, left standing where the player was.
var selfie_camera: Camera3D = null
## Yaw-only pivot at the eye; the downed first-person arms hang under it, not the pitching camera.
var arms_pivot: Node3D = null
var view_arms: Node = null
## Where the arms hold the zee weapon in hand (gs-player-char API 8); null with nothing held.
var held_grip: GSViewGrip = null
var _arms_down := false
## Where the avatar's firing hand rests in first person, in the camera's metres. The avatar's, not the
## weapon's: every weapon is moved so its grip sits here, so the arms keep one place, one size and one
## look through every swap, and only their pose (the support hand on the fore-end) changes.
const HAND_SEAT := Vector3(0.16, -0.2, -0.36)
## The view model's move that seats the current weapon's grip at [constant HAND_SEAT] (hip; aiming fades it).
var hand_seat_offset := Vector3.ZERO
## The weapon [member hand_seat_offset] was measured for.
var _seated_for: StringName = &""


## The downed player's own arms (gs-player-char API 7); nothing on an older build.
func _build_view_arms() -> void:
	if GSAddonApi.build_level("gs_player_char") < 7 or not ResourceLoader.exists(VIEW_ARMS_SCRIPT):
		return
	arms_pivot = Node3D.new()
	arms_pivot.name = "ArmsYaw"
	arms_pivot.top_level = true
	player.add_child(arms_pivot)
	view_arms = load(VIEW_ARMS_SCRIPT).new()
	view_arms.name = "ViewArms"
	arms_pivot.add_child(view_arms)
	# The avatar's body never leans toward a weapon: a weapon is moved to the hand instead.
	if "max_lean" in view_arms:
		view_arms.set("max_lean", 0.0)
	# The bracelet's viewmodel_fov lens draws the arms life size at Playlot's defaults (100 degree camera, 54).
	if "lens_neutral" in view_arms:
		view_arms.set("lens_neutral", GSViewLens.lens_scale(100.0, GSViewLens.vertical_from_horizontal_4_3(54.0)))
	_dress_view_arms()


## Dresses the arms as the avatar the player wears (their GameSpice avatar, else TMC's default figure for
## their id), rebuilt only when the skins or id change.
var _arms_dressed_skins := PackedInt32Array([-2])
var _arms_dressed_id: StringName = &""


func _dress_view_arms() -> void:
	if view_arms == null or player == null:
		return
	if player.skins == _arms_dressed_skins and player.player_id == _arms_dressed_id:
		return
	_arms_dressed_skins = player.skins
	_arms_dressed_id = player.player_id
	var key := String(player.player_id)
	var look: GSHumanoidLook = PlaylotFigure.look_of(player.skins, key) if key != "" or not player.skins.is_empty() else null
	view_arms.call("build", look, player.body_height())


## The hit drawn on the body the server says was hit: zee's red burst at [param point], for a body
## the presentation ray never meets (a target hit through the server's hitboxes). The rig skips a
## second drawing of a hit the ray drew. Via `has_method`: an older shell's zee has no `play_body_hit`.
func _draw_body_hit(rig: Object, point: Vector3) -> void:
	if rig == null or not is_instance_valid(rig) or not rig.has_method(&"shot_fx"):
		return
	var fx: Object = rig.call(&"shot_fx")
	if fx == null or not fx.has_method(&"play_body_hit"):
		return
	var from: Vector3 = point + Vector3.UP
	if player != null and is_instance_valid(player):
		from = player.global_position + Vector3(0.0, 1.6, 0.0)
	fx.call(&"play_body_hit", point, point - from)


## Somebody's health changed, or they died. Drawn, never decided.
func _on_combat(state: Dictionary) -> void:
	# Anybody's body: down the way the server picked, up again with their health.
	var key := PlaylotNetBridge._player_key(int(state["player_id"]))
	if bool(state["died"]):
		var _fell := fall(key, state.get("death"))
	elif int(state["health"]) > 0:
		rise(key)

	if int(state["player_id"]) != bridge.local_player_id:
		return

	if int(state["health"]) < health:
		platform.note_hit(float(health - int(state["health"])))
	health = int(state["health"])
	armour = int(state["armour"])
	if hud != null:
		hud.set_alive(health > 0)

	if bool(state["died"]) and hud != null:
		hud.notice("You were killed.")


## Where the dead lie: gs-player-char's ragdolls under the server's rules. Connected only:
## a solo sandbox has no arena and nobody dies.
var ragdolls: GSPlayerRagdolls = null


func _build_ragdolls() -> void:
	if ragdolls != null:
		return
	ragdolls = GSPlayerRagdolls.new()
	ragdolls.name = "Ragdolls"
	ragdolls.rules = playlot.ragdoll_rules
	ragdolls.sound_fn = func(id: StringName, at: Vector3, volume: float) -> void:
		if presentation != null:
			var _played := presentation.on_body(id, at, volume)
	add_child(ragdolls)
	# A body on the old map's floor would hang in the new one's air.
	playlot.map_ready.connect(func(_map: GSMapDef) -> void:
		ragdolls.clear()
		for id: Variant in playlot.players.keys():
			rise(StringName(id))
	)


## [param id]'s body falls the way the server picked ([param death]; null is a plain drop),
## copied from the body this client draws, which stays hidden until [method rise]. Null when
## the style hides bodies or nobody here draws that body: your own in first person.
func fall(id: StringName, death: GSPlayerDeath) -> GSPlayerRagdoll:
	var who: PlaylotPlayer = playlot.players.get(id, null) if playlot != null else null
	if who == null or ragdolls == null or who.character == null:
		return null
	var body := who.character.body()
	if body == null or not body.is_inside_tree() or not who.body_shown():
		return null
	_land_on_the_world()
	var velocity := who.controller.state.velocity if who.controller != null else Vector3.ZERO
	var fell := ragdolls.spawn(body, death if death != null else GSPlayerDeath.new(), velocity)
	# The gun in the hand falls as a short-lived prop (sv_ragdoll_weapon_drop); the hand's copy hides.
	var held := who.zee_world as Node3D
	if held != null and is_instance_valid(held) and held.is_inside_tree() and held.visible:
		if ragdolls.drop_prop(held, velocity) != null:
			held.visible = false
	return fell


## The level is on `world` and props on their two layers; a body lands on those and on no
## player, so nobody trips on a corpse.
func _land_on_the_world() -> void:
	var stack := playlot.player_stack
	if stack != null and stack.physics != null and stack.physics.layout != null:
		playlot.ragdoll_rules.collision_mask = stack.physics.layout.mask_of(
			[&"world", &"prop", &"frozen_prop"] as Array[StringName])


## [param id] is alive again: the body a fall hid is drawn again where they now stand.
func rise(id: StringName) -> void:
	var who: PlaylotPlayer = playlot.players.get(id, null) if playlot != null else null
	if who != null and who.character != null and who.character.body() != null:
		who.character.body().visible = true


## The match clock, taken from the wire: nothing ticks a mirroring client's [GSMatch], so
## `seconds_remaining()` would derive from a tick still zero.
func _on_match(state: Dictionary) -> void:
	match_label = str(state["label"])
	match_seconds = float(state["seconds_left"])


## Somebody picked a server in the browser. Announced, not acted on: connecting is the host
## application's, since a shell instantiating this scene already knows where a person plays.
func _on_server_chosen(address: String) -> void:
	server_chosen.emit(address)

	if hud != null:
		hud.notice("Chosen: %s" % address)


func _on_progress(state: Dictionary) -> void:
	if hud == null:
		return

	var mine := int(state["player_id"]) == bridge.local_player_id

	hud.notice("%s %s (%d)" % [
		"You earned" if mine else "Somebody earned",
		str(state["title"]),
		int(state["value"]),
	])


## Something other than the cover has the keyboard or the screen: the chat box, the console,
## or gs-menu's menu.
func _input_busy() -> bool:
	return (presentation != null and presentation.swallows_input()) \
		or (game_menu != null and game_menu.any_open())


## Movement stops while the cover, the chat box, the console or gs-menu's menu is up. Only
## when none is is it given back, so the console closing while the chat box is still open
## does not walk the player. Also called when a sampler is built, which starts unsuspended.
func _suspend_input(blocked: bool) -> void:
	var sampler := active_sampler()
	if sampler != null:
		sampler.suspended = blocked


## gs-team's block rules followed from the server, and the F9 tuning panel where this process hosts the game.
func _add_noblock_and_workbench() -> void:
	if link != null:
		GSLog.result(CHANNEL, "noblock", platform.add_noblock(playlot, Callable(playlot, "team_of_side")))
		_start_remote_workbench()
		return
	var wb := GSGameWorkbench.new()
	wb.name = "Workbench"
	wb.lazy_panel = true
	wb.listen_host_fn = func() -> bool: return true
	# Offline there is no server console: a restart sends everybody to a start. The sandbox's NPCs come from the spawn menu, so no bot rows.
	wb.restart_round_fn = func(_args: Variant) -> GSResult: return PlaylotWorkbenchSets.restart_all(playlot)
	PlaylotWorkbenchSets.add_sets(wb, playlot, func() -> bool: return arena_on)
	add_child(wb)
	var started := wb.start(playlot.profiles.runtime)
	GSLog.result(CHANNEL, "the workbench", started)
	if started.ok and playlot.config_binder != null:
		playlot.config_binder.attach(playlot.profiles.runtime)
	if started.ok and playlot.flashlight_binder != null:
		playlot.flashlight_binder.attach(playlot.profiles.runtime)
	platform.add_workbench(wb)


## Online: no local trust and no panel until the server names this player an admin (sv_workbench_remote).
func _start_remote_workbench() -> void:
	if workbench_remote == null:
		return
	var wb := GSGameWorkbench.new()
	wb.name = "Workbench"
	wb.remote_client = workbench_remote
	wb.remote_fn = func() -> bool: return true
	wb.config = {"enabled": false}
	PlaylotWorkbenchSets.add_sets(wb, playlot, func() -> bool: return arena_on)
	add_child(wb)
	var started := wb.start(playlot.profiles.runtime)
	GSLog.result(CHANNEL, "the remote workbench", started)
	if not started.ok:
		wb.queue_free()
		return
	platform.add_workbench(wb)


## The HUD in the menu's theme and at the player's HUD size, live (gs-menu's `follow_hud`,
## by name for a client shell older than it): Christian's first play test asked for a darker
## HUD a player can restyle in the menu. Whichever of the HUD and the menu comes second calls it.
func _follow_hud() -> void:
	if hud == null or game_menu == null:
		return
	if game_menu.has_method(&"follow_hud"):
		game_menu.call(&"follow_hud", hud, PlaylotHud.piece_theme())
	# gs-timer's block is not a gs-ui piece: it takes the palette on every theme change.
	hud.apply_theme(game_menu.palette())
	if not game_menu.theme_changed.is_connected(hud.apply_theme):
		game_menu.theme_changed.connect(hud.apply_theme)


## This game's rows on gs-menu's General page: the sandbox's own, and the camera motion.
## Static so `tools/screenshot_menus` draws the page the client builds rather than a copy.
static func add_general_rows(game_menu: GSMenu) -> void:
	var settings := game_menu.settings
	var video := game_menu.page(&"video")
	GSMenuStock.add_gore_row(video)
	var general := game_menu.page(&"general")
	GSMenuStock.add_suggested_maps_row(general)
	if general != null:
		general.section("Playlot") \
			.add(GSMenuRow.toggle(&"hold_to_open_menu", "Hold the spawn-menu key", "Off: pressing it opens the spawn menu and pressing it again closes it.")) \
			.add(GSMenuRow.toggle(&"prop_sounds", "Prop sounds", "Crates, barrels and everything else you knock about.")) \
			.add(GSMenuRow.slider(&"multitool_hold_seconds", "Multi-tool hold time", "How long to hold R before the mode selector opens.")
				.formatted(func(v: float) -> String: return "Instant" if v <= 0.0 else "%.2f s" % v))
		# Camera motion beside the sandbox's own rows: the dip, the lean and the widening, each a
		# slider to Off for a player whom motion makes sick. The words are the settings' own.
		var motion := general.section("Camera motion")
		for row: Array in [
			[&"camera_landing_dip", "Landing dip"],
			[&"camera_strafe_roll", "Strafe lean"],
			[&"camera_speed_fov", "Speed widening"],
		]:
			var def: GSSettingsDef = settings.schema.find(row[0]) if settings != null else null
			var _added := motion.add(GSMenuRow.slider(row[0], row[1], def.description if def != null else "")
				.formatted(func(v: float) -> String: return "Off" if v <= 0.0 else "%d%%" % roundi(v * 100.0)))


## The help screen's goal and modes; the keys come from [PlaylotBindings]. Static so
## `tools/screenshot_menus` draws what the client builds.
static func fill_help(help: GSMenuHelp) -> void:
	if help == null:
		return
	help.about = "A sandbox: hold Q, pick a prop, an NPC, a vehicle or a weapon, and click it into the world. Pick things up with the physics gun, freeze them, throw them, weld and wire them, and undo what you made."
	help.add_text("Building", "With the physics gun, hold the left mouse button on a prop to carry it, roll the wheel to push it away or pull it close (with nothing in hand the wheel changes tool), and press the right button to freeze it where it is. Hold the rotate key to turn what you carry with the mouse. The tool gun's tools are on the spawn menu's Tools tab.")
	help.add_text("Modes", "A server may turn on the arena (players can hurt each other), waves of NPCs with downs and revives, and a shop where everything has a price. Each is a server setting, so the menu tells you what this one has on.")


## The Tab board: everybody in the sandbox, their score, how long they have been on and their
## ping. Online the server's roster; offline, this world's players.
func _prepare_board(made: Object) -> void:
	# Typed: `columns` is a typed array, which an untyped Object will not assign to.
	var board := made as GSMenuScoreboard
	board.title_text = "Zee's Playlot"
	board.columns = [
		{"key": &"name", "title": "Player", "width": 3.0},
		{"key": &"score", "title": "Score", "kind": GSMenuScoreboard.KIND_NUMBER},
		{"key": &"seconds", "title": "Time", "kind": GSMenuScoreboard.KIND_DURATION},
		{"key": &"ping", "title": "Ping", "kind": GSMenuScoreboard.KIND_PING},
	]
	# Online the server's roster carries its own stat columns; offline the local tally does.
	if bridge == null:
		for stat: StringName in OFFLINE_STATS:
			board.columns.append({"key": stat, "title": String(stat).capitalize(), "kind": GSMenuScoreboard.KIND_NUMBER})


## The board offline. Public so a suite can read it.
func board_snapshot() -> Dictionary:
	var rows: Array = []
	if playlot != null:
		for id in playlot.players:
			var who: Object = playlot.players[id]
			rows.append({"id": str(id), "name": str(who.get("display_name")) if who.get("display_name") != null else str(id),
				"seconds": int((Time.get_ticks_msec() - _started_msec) / 1000) if who == player else -1,
				"ping": -1, "you": who == player,
				"props": int(offline_stats.get(&"props", 0)) if who == player else 0,
				"undos": int(offline_stats.get(&"undos", 0)) if who == player else 0,
				"kills": int(offline_stats.get(&"kills", 0)) if who == player else 0})
	return {"server": {"name": "Playlot", "game": "offline"}, "players": rows}


## The stats an offline Tab board shows: this client's own count, since no server tracker runs.
const OFFLINE_STATS: Array[StringName] = [&"props", &"undos", &"kills"]

## Your own offline tallies, keyed by [constant OFFLINE_STATS]. Fed by the world's signals.
var offline_stats: Dictionary = {}


## Adds [param n] to one of your offline tallies.
func note_offline(stat: StringName, n: int = 1) -> void:
	offline_stats[stat] = int(offline_stats.get(stat, 0)) + n


## When this client started, for an offline board's "time".
var _started_msec: int = Time.get_ticks_msec()


## Everybody's figure of one frame, posed in one native call at the end of [method present_frame].
static var _figures := GSHumanoidFigureBatch.new()


## What a frame draws that a tick does not: the netcode's interpolation, then every player's body
## turned the way they look. Per frame, not per tick, or remote players step at the snapshot rate.
## [param alpha] is how far through the tick the frame is (-1 asks the engine). Returns the body count.
static func present_frame(
	p_net: GSNetManager, p_game: Playlot, alpha: float = -1.0, own: PlaylotPlayer = null
) -> int:
	var networked := p_net != null and p_net.is_running()

	if networked:
		p_net.interpolate_frame(alpha)

	# Your own player is drawn at the clock's render alpha, not the engine's fraction: the clock
	# stretches its ticks while it settles on the server, so at the engine's fraction the eye stood
	# still then moved double. By name both ways, so an older shell draws as before; null offline.
	if own != null and is_instance_valid(own) and own.controller != null:
		own.controller.set(&"render_clock", p_net.clock if networked else null)

	if p_game == null:
		return 0

	var shown := 0

	for id: Variant in p_game.players:
		var body: PlaylotPlayer = p_game.players[id]

		if body == null or not is_instance_valid(body) or not body.is_inside_tree():
			continue

		body.face_body(_figures)

		if body.character != null and body.character.is_body_visible():
			shown += 1

	var _posed := _figures.flush()
	return shown


## Draws every beaconed player's marker for one frame, and plays each ripple's ping, this client's
## own included. Here, not in the game's tick: a dedicated server would build meshes for nobody.
func _present_beacons(delta: float) -> void:
	if playlot == null:
		return

	for id: Variant in playlot.players:
		var body: PlaylotPlayer = playlot.players[id]

		if body == null or not body.is_inside_tree():
			continue

		# The column is hidden for the one player the camera is behind, and only in first
		# person: from behind a third-person rig the column is a mark over your own head
		# like anybody else's, and a camera outside it sees no smear.
		var own_eyes := body == player and body.view_mode() != &"tp"

		if body.present_beacon(delta, own_eyes) and presentation != null:
			var _voice := presentation.on_beacon(body.controller.state.position)


## Whether a menu is up, in which case the mouse belongs to it.
func _menu_is_open() -> bool:
	return (screens != null and screens.any_open()) or (game_menu != null and game_menu.any_open()) \
		or (map_edit_view != null and map_edit_view.panel_open())


## The sampler the next simulated tick will actually read. A networked player has no sampler of its
## own, so mouse events must feed this one. Left null in play, where the real mouse mode is the answer.
var mouse_capture_override: Variant = null


## Whether the pointer is currently a look input rather than a pointer.
## An override rather than a read of `Input.mouse_mode` at the call site, because the dummy display server
## pins the mode to VISIBLE and a suite could not put a client into the state a player plays in.
func mouse_drives_view() -> bool:
	if mouse_capture_override != null:
		return bool(mouse_capture_override)

	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


## Points the applier's look settings (`sensitivity`) at the tunables every sampler reads, and
## applies them now. Called again in [method _adopt]. Only look fields are written, which
## `GSFpsTunables.fingerprint` leaves out, so a client cannot disagree with its server.
func _bind_look() -> void:
	if applier == null:
		return
	for sampler: GSFpsSampler in [_sampler, player.sampler if player != null else null]:
		if sampler != null and sampler.tunables != null:
			applier.bind_look(sampler.tunables)


## The Aim key counts unless a hit has just knocked the sights down.
func _aim_wanted() -> bool:
	return _aiming and not (_hit_flinch != null and _hit_flinch.blocked())


func active_sampler() -> GSFpsSampler:
	if link != null:
		return _sampler

	return player.sampler if player != null else null


## The key [param action] is on, as the player has it bound: for a sentence on the HUD.
func key_for(action: StringName) -> String:
	if keys != null:
		return keys.key_for(action)
	return str(PlaylotBindings.make().row_for_action(action).get("default", action))


## Puts a refusal on the HUD, and says nothing about a success. An empty message is a refusal
## already told through `GSPropSpawner.refused`; printing it again would show the line twice.
var _wet: Dictionary[int, bool] = {}
## Last frame's [member _wet], cleared and refilled as the next one (no dictionary per frame).
var _wet_next: Dictionary[int, bool] = {}
## The map liquids' splash boxes (grown half a metre) and surface heights, rebuilt when the liquids array changes.
var _wet_boxes: Array[AABB] = []
var _wet_tops: PackedFloat32Array = PackedFloat32Array()
## [member _wet_boxes] on a grid, so a body asks only the boxes near it (a converted map can carry thousands).
var _wet_index: GSLiquidIndex = null


## What B says outside the arena (the server's `closed_fn` says the same).
const LOADOUT_ARENA_ONLY := "Loadouts are in the arena."

## gs-menu's loadout menu, or null on a host whose gs-menu predates it (API 6).
var loadout_menu: Object = null

## Whether the server's arena is on (`pg_arena_on`, replicated). Never offline: the arena is a
## server's mode, and the loadout manager lives in it.
var arena_on: bool = false
