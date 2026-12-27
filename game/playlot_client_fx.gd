extends "playlot_client_flash.gd"

const _PropNet := preload("net/playlot_prop_net.gd")
const _NativeTick := preload("playlot_native_tick.gd")
## A game's own splash test keeps the whole check in script.
const _SPLASH_HOOKS: PackedStringArray = ["_splash_check", "_rebuild_wet_boxes"]

var _splash_native: _NativeTick = null
var _splash_stock := -1


## Chat and voice, once the bridge exists.
func _build_client_services() -> void:
	chat = GSChatClient.new()
	chat.name = "Chat"
	# The same channel definitions the server routes with — shared rather than sent, for
	# the reason every constant in this family is shared: a client holding a different set
	# would show a line on a channel it has no colour or prefix for.
	chat.channels = PlaylotServices.chat_channels()
	chat.rules = PlaylotServices.chat_rules()
	chat.history_limit = 400
	# Two clients in one process would otherwise collide on the registry name and one of
	# them would be invisible to whatever asked.
	chat.register_as = &""
	add_child(chat)
	chat.start()
	chat.message_received.connect(_on_chat_message)
	_follow_chat_client()

	if bridge == null:
		return

	voice = PlaylotVoice.new()
	voice.name = "Voice"
	voice.send_fn = func(bytes: PackedByteArray) -> void:
		if bridge != null and bridge.link != null:
			# Passed as 1 rather than 0: the peer is ignored on a client, and in this
			# family zero has meant "everybody" often enough to be worth never writing by
			# accident.
			bridge.link.send_voice(1, bytes)
	add_child(voice)

	voice.setup(not GSPlatform.is_headless())
	bridge.voice_arrived.connect(voice.receive)

	platform.look_voice = voice.manager
	platform.look_chat = chat
	platform.look_position_fn = _look_position
	platform.build_look_mute()


func _build_screens() -> void:
	screens = GSScreenStack.new()
	screens.name = "Screens"
	# Captured whenever nothing is open, which is what puts the mouse back on the
	# view the instant the menu closes. Doing it by hand in the close path means
	# every future screen has to remember to.
	screens.idle_mouse_mode = GSScreen.Mouse.CAPTURED
	add_child(screens)

	var ready := screens.setup()

	if not ready.ok:
		GSLog.error(CHANNEL, "the screen stack could not be set up", {
			"why": ready.error.message
		})
		return

	menu = PlaylotSpawnMenu.new()
	menu.name = "SpawnMenu"
	menu.catalogue = playlot.props.catalogue
	menu.weapons = playlot.weapons
	menu.selected = selected_prop
	menu.tool = tool
	menu.key_fn = key_for
	menu.prop_chosen.connect(_on_prop_chosen)
	menu.weapon_chosen.connect(_on_weapon_chosen)
	menu.tool_chosen.connect(_on_tool_chosen)
	menu.action_requested.connect(_on_menu_action)
	menu.tool_mode_chosen.connect(_on_tool_mode_chosen)
	menu.npc_weapon_chosen.connect(_on_npc_weapon_chosen)
	menu.weapon_spawn_requested.connect(_on_weapon_spawn_requested)
	menu.builds_opened.connect(_on_builds_opened)
	menu.build_chosen.connect(_on_build_chosen)
	menu.addon_item_chosen.connect(_on_addon_item_chosen)
	menu.multi_spawn_chosen.connect(_on_multi_spawn_chosen)
	if playlot.addons != null:
		menu.addon_items = playlot.addons.describe_items()

	# The Workshop, solo only: a connected client's menu is the server's, and its index says online.
	if link == null and bridge == null:
		menu.set_pack_rows(playlot.follow_workshop().rows())
		playlot.workshop_changed.connect(
			func() -> void: menu.set_pack_rows(playlot.workshop.rows())
		)
		menu.trail_chosen.connect(_on_trail_chosen)

	var registered := screens.register(menu)
	GSLog.result(CHANNEL, "registering the spawn menu", registered)

	# The server list. [b]Registered even offline[/b], because a person running this
	# locally is exactly the person who wants to find somewhere to play — and a screen that
	# only existed on a connected client would be one nobody could reach from the menu.
	browser = PlaylotBrowser.new()
	browser.name = "Servers"
	browser.lazy_maps = config == null or config.browser_maps_lazy
	browser.catalogue_fn = func() -> GSMapCatalogue: return playlot.maps.catalogue if playlot.maps != null else null
	browser.joined.connect(_on_server_chosen)
	GSLog.result(
		CHANNEL, "registering the server browser", screens.register(browser)
	)

	profile_screen = PlaylotProfileScreen.new()
	profile_screen.name = "ProfileWorkbench"
	profile_screen.profiles = playlot.profiles
	profile_screen.submit = func(req: Dictionary) -> GSResult:
		return presentation.profile_submit(req) if presentation != null \
			else GSResult.fail(GSError.CODE_STATE, "no presentation")
	profile_screen.target_requested.connect(_on_profile_target)
	profile_screen.pushed.connect(func() -> void: _mute_profile_replies(true))
	profile_screen.popped.connect(func() -> void: _mute_profile_replies(false))
	GSLog.result(CHANNEL, "registering the profile workbench", screens.register(profile_screen))

	_build_pause()


## The escape menu: gs-menu's, with this game's settings on its pages and the server list as a
## sidebar action. Escape keeps its two steps (first releases the pointer, second opens the menu;
## see KEY_ESCAPE in `_unhandled_input`), so the menu does not open on Escape but still closes on it.
func _build_pause() -> void:
	var settings: GSSettingsManager = presentation.settings if presentation != null else null

	# Keys on the InputMap before anything reads them: help key, movement and this client's own.
	keys = PlaylotBindings.make()
	if settings != null:
		keys.apply_all(settings)

	game_menu = GSMenu.new()
	game_menu.name = "GameMenu"
	game_menu.settings = settings
	game_menu.bindings = keys
	var config := GSMenuConfig.new()
	config.brand_name = "Zee's Playlot"
	# By name: an older gs-menu has no such property, and assigning it would stop this function.
	if &"menu_button_corner" in config:
		config.set(&"menu_button_corner", &"top_left")
	var _layered := config.load_layered()
	game_menu.config = config
	game_menu.open_on_escape = false
	game_menu.manage_pointer = false
	# Leave is gs-menu's: off the server when connected, a quit solo on a desktop.
	game_menu.leave_on_its_own = true
	add_child(game_menu)
	var _set := game_menu.setup()
	# The platform takes the menu, then builds the console after it so GSConsoleKit registers
	# it as one of the menu's overlays.
	platform.board_snapshot_fn = board_snapshot
	platform.board_prepare_fn = _prepare_board
	platform.adopt_menu(game_menu)
	var _platform_up := platform.setup()
	if GSAddonApi.build_level("gs_game") >= 38:
		platform.add_store_panel(game_menu, func() -> String:
			var auth: Object = GSRegistry.get_node_service(&"gs_auth_client")
			if auth == null or not is_instance_valid(auth) or not auth.has_method(&"account_key"):
				return ""
			return str(auth.call(&"account_key")))
	_hit_flinch = platform.add_hit_flinch(
		active_sampler,
		func() -> Variant: return camera if view_id() == &"fp" else null,
		func() -> bool: return _aim_wanted() and mouse_drives_view() and not _menu_is_open() and view_id() == &"fp")
	# The signed-in player's equipped emotes and gestures; the starter set for a guest.
	GSLog.result("playlot.client", "avatar actions", platform.add_avatar_actions(net, _avatar_figure))
	_add_noblock_and_workbench()
	if presentation != null:
		presentation.adopt_console(platform.add_console(presentation.settings) as GSConsoleController)

	add_general_rows(game_menu)
	fill_help(game_menu.help)
	_follow_hud()
	game_menu.screen.actions.insert(0, {"id": &"servers", "text": "Servers"})
	game_menu.screen.restyle(game_menu.kit)
	_sync_profiles_entry()

	# M: the maps. Solo a choice changes the map at once; connected the server decides by
	# `sv_map_menu_flag`, and anybody without it gets a vote. By name, so an older shell still runs.
	if game_menu.has_method(&"use_maps"):
		var _maps: Variant = game_menu.call(&"use_maps", map_menu_rows, change_from_menu)
	_use_loadout_menu()
	_use_mods_menu()
	game_menu.action_requested.connect(_on_menu_action_chosen)
	game_menu.overlays_changed.connect(func(_open: bool) -> void:
		# At once, not at the platform's next poll.
		platform.refresh_blocked())

	if settings != null:
		applier = GSMenuApplier.new()
		applier.name = "Applier"
		applier.settings = settings
		applier.bindings = keys
		add_child(applier)
		var _applied := applier.setup()
		_bind_look()


func _process(_delta: float) -> void:
	var driving := mouse_drives_view()
	if _was_driving and not driving:
		# The button's release goes to whatever took the pointer, so the aim is let go.
		_aiming = false
		# Freed with nothing open and Escape held: the platform's first Escape.
		if hud != null and not _menu_is_open() and Input.is_physical_key_pressed(KEY_ESCAPE):
			hud.notice("Click to play. Escape again for the menu.")
	_was_driving = driving
	_multi_tick(_delta)
	_multi_present()
	if _touch != null:
		_touch.sync(_menu_is_open() or _input_busy())
	if presentation != null:
	# Once a frame, with the camera position: gs-audio and gs-fx do not tick themselves,
	# and `_process` does not run while paused.
		var eye := camera.global_position if camera != null and camera.is_inside_tree() \
			else Vector3.ZERO
		var forward := -camera.global_transform.basis.z \
			if camera != null and camera.is_inside_tree() else Vector3.FORWARD
		if platform != null and platform.slide_sounds != null and presentation.steps != null:
			presentation.steps.surf_rules = platform.slide_sounds.get(&"surf_rules")
		presentation.present(_delta, eye, forward)
		presentation.keep_walkers(playlot.players.values())
		var stack_now := playlot.player_stack
		if stack_now != null and stack_now.physics != null and stack_now.physics.layout != null and camera != null:
			presentation.follow_roof(_delta, eye, camera.get_world_3d().direct_space_state, stack_now.physics.layout.mask_of([&"world"]))
			var shot_rig: Object = _zee_rig()
			if shot_rig != null and is_instance_valid(shot_rig) and shot_rig.has_method(&"shot_fx"):
				var shot_fx: Object = shot_rig.call(&"shot_fx")
				if shot_fx != null:
					shot_fx.set(&"roof", presentation.shot_roof)
		_present_tool_beam(eye, forward)

	var _bodies := present_frame(net, playlot, -1.0, player)
	_present_splashes()
	_fit_selection_box()

	# After the interpolation, so a remote player's marker is placed where this frame
	# draws them rather than where the last frame did.
	_present_beacons(_delta)
	_present_flashlights(_delta)

	# `is_inside_tree`, not just null: a camera whose parent was freed is live but out of the
	# scene, and writing its transform errors every frame.
	if player == null or camera == null or not camera.is_inside_tree():
		return

	if not player.is_inside_tree():
		return

	var punch := _present_zee()

	# The camera follows the SIMULATED eye, not a parented node: the sim steps per tick and a
	# parented camera would judder. Shake is added on the drawn camera, never to the aim.
	var shake := presentation.camera_shake() \
		if presentation != null and presentation.fx != null else Vector3.ZERO
	# `render_eye_position` inside, not `eye_position`: the blend of the last two ticks,
	# because the simulation moves once a tick and the screen does not (see PlaylotPlayer).
	# The camera motion, the recoil's punch and the player's field of view on top.
	var fov := float(presentation.settings.get_int(&"field_of_view", 100)) \
		if presentation != null and presentation.settings != null else 100.0
	# The aim's zoom multiplies the lens after the speed widening (`present_camera`), from the
	# player's own field of view, so it never compounds.
	var hands: Variant = zee_view if PlaylotZee.is_view_model(zee_view) and _zee_rig() != null else null
	var zoom: float = hands.aim_fov_scale() if hands != null else 1.0
	# The look slows with the lens, so a zoomed scope is steady to aim (the arena's look_scale).
	for sampler: GSFpsSampler in [_sampler, player.sampler]:
		if sampler != null:
			sampler.look_scale = zoom
	player.present_camera(camera, _delta, fov, shake, punch, zoom)
	_present_view_arms(_delta)
	if hud != null:
		hud.follow_hands(hands)


## Sway, bob and the hands hidden in third person, once a frame. Returns the camera's half of the recoil (degrees, x pitch y yaw), which the camera write adds: presentation only, the command's
## angles and so the shot are untouched. Whether the sights may come up: only first person, with the pointer on the view, no menu up, a zee gun in hand and the player alive.
func _aim_may() -> bool:
	return _zee_rig() != null and mouse_drives_view() and not _menu_is_open() and view_id() == &"fp" and player != null and not player.downed


## What the command says about the sights: the view model's own state (a toggle in the rules reaches the server's spread and pace as it does the
## picture), and nothing when the sights may not come up.
func _aim_sent() -> bool:
	var hands: Variant = zee_view if PlaylotZee.is_view_model(zee_view) else null
	return _aim_may() and (bool(hands.is_aim_held()) if hands != null else _aiming)


func _present_zee() -> Vector2:
	if toy_view != null and is_instance_valid(toy_view):
		toy_view.visible = view_id() == &"fp"

	var rig := _zee_rig()

	if rig == null or zee_view == null:
		return Vector2.ZERO

	zee_view.visible = view_id() == &"fp"
	# Down the sights: only first person, with the pointer on the view and no menu up.
	var hands: Variant = zee_view if PlaylotZee.is_view_model(zee_view) else null
	if hands != null:
		hands.aim_input(_aiming and _aim_may())
	var state := player.controller.state
	rig.call(&"drive_view", Vector2.ZERO, player.speed(), state.is_grounded(), state.is_crouched())
	var punch: Variant = rig.call(&"view_punch")
	return punch if punch is Vector2 else Vector2.ZERO


func _exit_tree() -> void:
	if presentation != null and presentation.profile_link != null:
		presentation.profile_link.release()
		presentation.profile_link = null
	# A static outlives the game: the next one the shell loads must not look for its art here.
	PlaylotZee.Art.release_art()


## Where a roster row's player stands, for gs-game's look-to-gag key (J, L).
func _look_position(row: Dictionary) -> Variant:
	if playlot == null:
		return null
	for who: PlaylotPlayer in playlot.players.values():
		if who != player and who.display_name == row["name"]:
			return who.global_position + Vector3.UP * 1.5
	return null


## A splash where a player or a prop crosses into a liquid, from this end's own copy of the
## map's liquids (both ends build them from the document): nothing on the wire, and a mirror's
## drawn position is what is checked, so a connected client hears what it sees.
# native-twin: GSSimPlaylot.splashes
func _present_splashes() -> void:
	if presentation == null or playlot == null or playlot.liquids.is_empty():
		_wet.clear()
		if _splash_native != null:
			_splash_native.forget_liquids()
		return
	# Two dictionaries swapped each frame and no list of bodies: this ran every frame and its allocations were half its cost.
	if _wet_index == null or not _wet_index.is_for(playlot.liquids):
		_rebuild_wet_boxes()
		if _splash_native != null:
			_splash_native.forget_liquids()
	if _splash_in_library():
		return
	var now := _wet_next
	now.clear()
	for id: Variant in playlot.players:
		_splash_check(playlot.players[id] as Node3D, now)
	for prop: GSPropInstance in playlot.props.live_props():
		_splash_check(prop.node as Node3D, now)
	if bridge != null:
		var nets := bridge._prop_nets
		for key: Variant in nets:
			var net := nets[key] as _PropNet
			if net != null and is_instance_valid(net.prop):
				_splash_check(net.prop, now)
	_wet_next = _wet
	_wet = now


## The splash check in one library call. False when the script has to make it.
# native-twin: GSSimPlaylot.splashes
func _splash_in_library() -> bool:
	if _splash_stock < 0:
		var base: Script = get_script()
		while base.get_base_script() != null and not base.resource_path.ends_with("playlot_client_fx.gd"):
			base = base.get_base_script()
		_splash_stock = 0 if GSNativeHooks.overridden(self, base, _SPLASH_HOOKS, "playlot splashes") else 1
	if _splash_stock == 0:
		return false
	if _splash_native == null:
		_splash_native = _NativeTick.new()
	var nets := bridge._prop_nets if bridge != null else {}
	var found: Variant = _splash_native.splashes(_wet_boxes, _wet_tops, playlot.players, playlot.props.live_props(), nets)
	if found == null:
		return false
	for at: Vector3 in found:
		presentation.on_splash(at)
	return true


## Whether [param body] is in a liquid now, into [param now]; a splash where it was dry last frame.
func _splash_check(body: Node3D, now: Dictionary[int, bool]) -> void:
	if body == null or not is_instance_valid(body) or not body.is_inside_tree():
		return
	var key := body.get_instance_id()
	# A sleeping body the physics moves (not a frozen mirror placed by the net) has not moved since it was last asked: its answer stands.
	var rigid := body as RigidBody3D
	if rigid != null and rigid.sleeping and not rigid.freeze and _wet.has(key):
		now[key] = _wet[key]
		return
	var at := body.global_position
	var surface := NAN
	# Half a metre over the surface counts (boxes are grown once in _rebuild_wet_boxes): a crate floats with its centre above the
	# water, and asked of the box itself it never went in, so nothing ever splashed. Only the boxes near it on the grid are asked,
	# in list order, so the first box found is the one the whole walk found.
	for i: int in _wet_index.candidates(at):
		if _wet_boxes[i].has_point(at):
			surface = _wet_tops[i]
			break
	now[key] = not is_nan(surface)
	if not is_nan(surface) and _wet.has(key) and not bool(_wet[key]):
		presentation.on_splash(Vector3(at.x, surface, at.z))


## The liquids' boxes grown half a metre upward for the splash test, and their surface heights, so the per-body check builds nothing.
func _rebuild_wet_boxes() -> void:
	_wet_boxes.clear()
	_wet_tops.clear()
	for liquid: Dictionary in playlot.liquids:
		var box: AABB = liquid["box"]
		_wet_boxes.append(AABB(box.position, box.size + Vector3(0.0, 0.5, 0.0)))
		_wet_tops.append(box.end.y)
	# The grid's margin covers the half metre the boxes were grown (upward only, so it does not widen them on the grid).
	_wet_index = GSLiquidIndex.new(playlot.liquids, 0.5)
