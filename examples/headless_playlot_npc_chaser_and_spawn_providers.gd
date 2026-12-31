extends "res://examples/headless_playlot_model_props_and_tool_gun.gd"

## The chaser goes through gs-npc's perception, not "the nearest player this tick".
##
## Every check fails on the old chaser, which called `nearest_player()` every tick and so turned back and forth between two close players and forgot one mid-stride. Driven by hand, because the decision is under test and not the walking.
var _acc_spawned
var _acc_chaser

func _test_a_chaser_commits(playlot: Playlot) -> void:
	var at := Vector3(0.0, 2.0, 0.0)
	_acc_spawned = playlot.props.spawn(&"npc_chaser", &"bot", at)

	if _acc_spawned == null:
		_check(false, "a chaser spawns for the commitment check")
		return

	_acc_chaser = _acc_spawned.node as PlaylotEntity

	_check(_acc_chaser.npc != null, "an entity has a gs-npc row")
	_check(
		_acc_chaser.npc.def.sight_range == 40.0,
		"whose perception comes from the catalogue rather than from the script",
		"%.0f m" % _acc_chaser.npc.def.sight_range
	)

	# Two candidates a fraction of a metre apart, swapping which is marginally nearer
	# every tick. This is the shape the old chaser flickered on.
	var near := GSNpcSenses.Candidate.new(&"one", Vector3(0, 2, -10), &"player")
	var also := GSNpcSenses.Candidate.new(&"two", Vector3(0, 2, -10.4), &"player")

	playlot.npc_candidates = [near, also]

	var first := playlot.npc_senses.update_target(
		_acc_chaser.npc, playlot.npc_candidates, 0.0, 8
	)
	var switches := 0
	var last := first

	for tick in 40:
		near.position = Vector3(0, 2, -10.0 - (0.5 if tick % 2 == 0 else 0.0))
		also.position = Vector3(0, 2, -10.0 - (0.0 if tick % 2 == 0 else 0.5))

		var now := playlot.npc_senses.update_target(
			_acc_chaser.npc, playlot.npc_candidates, float(tick) * 0.1, 8
		)

		if now != last:
			switches += 1

		last = now

	_check(first != &"", "a chaser commits to somebody")
	_check(
		switches == 0,
		"and does not flicker between two players standing together",
		"%d switches in 40 ticks; the old chaser switched on most of them" % switches
	)

	# The target walks out of sight. The chaser must keep going for the grace period
	# rather than turning away mid-stride.
	playlot.npc_candidates = []

	_check(
		playlot.npc_senses.update_target(_acc_chaser.npc, [], 5.0, 8) != &"",
		"and keeps chasing one that stepped out of sight",
		"a doorway would otherwise be a perfect escape"
	)
	_check(
		playlot.npc_senses.update_target(_acc_chaser.npc, [], 20.0, 8) == &"",
		"and gives up once the grace has expired"
	)

	# A target that disconnects. The grace would otherwise walk the NPC to an empty
	# corner for two and a half seconds, steering at a position nobody is at.
	playlot.npc_candidates = [
		GSNpcSenses.Candidate.new(&"ghost", Vector3(0, 2, -6), &"player")
	]
	_test_a_chaser_commits_2(playlot)
	_acc_spawned = null
	_acc_chaser = null

func _test_a_chaser_commits_2(playlot: Playlot) -> void:
	playlot.npc_senses.update_target(_acc_chaser.npc, playlot.npc_candidates, 21.0, 8)

	_check(_acc_chaser.npc.target_id == &"ghost", "a chaser can commit to anybody it sees")
	_check(
		_acc_chaser.target() == null and _acc_chaser.npc.target_id == &"",
		"and drops one that is not a player in this game any more",
		"or it walks to an empty corner for the whole grace period"
	)

	playlot.props.remove(_acc_spawned.instance_id)
	playlot.npc_candidates = []

	_test_a_hunter_decides(playlot)


## The same NPC with a **decision** instead of an `if`: gs-npc-ai's state machine and characteristics table.
##
## `npc_chaser` stays in the catalogue; this one adds a reaction time, a character per NPC and a machine whose transitions are the design.
var _ahd_spawned
var _ahd_hunter
var _ahd_machine: GSNpcAiMachine

func _test_a_hunter_decides(playlot: Playlot) -> void:
	_ahd_spawned = playlot.props.spawn(&"npc_hunter", &"bot", Vector3(0.0, 2.0, 0.0))

	if _ahd_spawned == null:
		_check(false, "a hunter spawns")
		return

	_ahd_hunter = _ahd_spawned.node as PlaylotEntity

	_check(_ahd_hunter.npc != null, "a hunter has a gs-npc row too")
	_check(
		_ahd_hunter.get("machine") != null,
		"and a state machine rather than a hand-written if"
	)
	_check(
		_ahd_hunter.get("character") != null,
		"and a character, which is what a difficulty setting is instead of"
	)

	var character: GSNpcAiCharacter = _ahd_hunter.get("character")

	# [b]Seeded from the instance, and this is the check that matters.[/b] A preset is one
	# resource, and twenty NPCs sharing it share a seed — so every one of them reacts at
	# the same moment, which reads as a firing squad rather than as a fight.
	var second := playlot.props.spawn(&"npc_hunter", &"bot", Vector3(4.0, 2.0, 0.0))

	if second != null:
		var other: GSNpcAiCharacter = (second.node as PlaylotEntity).get("character")
		_check(
			other != null and other.seed_value != character.seed_value,
			"two hunters do not share a seed",
			"%d against %d" % [
				other.seed_value if other != null else -1, character.seed_value
			]
		)
		playlot.props.remove(second.instance_id)

	# It starts patrolling, not chasing. A machine whose initial state was wrong would be
	# an NPC that sprinted at somebody it had not seen.
	_ahd_machine = _ahd_hunter.get("machine")
	_check(
		_ahd_machine.current() == &"patrol",
		"a hunter starts on patrol (%s)" % String(_ahd_machine.current())
	)

	# Somebody walks into view. It must NOT go straight to chasing: the reaction time is spent in ALERT.
	# A REAL player, not incidental: `PlaylotEntity.target` resolves a candidate through
	# `game.players` and clears it when it finds none, so a bare candidate tests that clearing.
	var seen := playlot.add_player(&"seen", "Seen")
	seen.teleport(Vector3(0.0, 2.0, -8.0))

	playlot.npc_candidates = [
		GSNpcSenses.Candidate.new(&"seen", Vector3(0, 2, -8), &"player")
	]
	playlot.npc_senses.update_target(
		_ahd_hunter.npc, playlot.npc_candidates, 0.0, 8
	)
	_ahd_hunter.entity_tick(1.0 / 128.0)

	_check(
		_ahd_machine.current() == &"alert",
		"and turns to look before it commits (%s)" % String(_ahd_machine.current()),
		"reaction time is what makes it an opponent rather than a target"
	)
	_test_a_hunter_decides_2(playlot)
	_ahd_spawned = null
	_ahd_hunter = null
	_ahd_machine = null

func _test_a_hunter_decides_2(playlot: Playlot) -> void:

	# And then it does commit, once the reaction time has passed.
	for _step in range(int(128.0 * 1.5)):
		_ahd_hunter.entity_tick(1.0 / 128.0)

	_check(
		_ahd_machine.current() == &"chase",
		"and chases once its reaction time has passed (%s)" % String(_ahd_machine.current())
	)

	# The target leaves. It searches where they were rather than stopping dead — an NPC
	# you escape by stepping behind a crate is one nobody has to run from.
	playlot.npc_candidates = []
	_ahd_hunter.npc.target_id = &""

	_ahd_hunter.entity_tick(1.0 / 128.0)
	_check(
		_ahd_machine.current() == &"lost",
		"and goes looking when it loses them (%s)" % String(_ahd_machine.current())
	)

	playlot.props.remove(_ahd_spawned.instance_id)
	playlot.npc_candidates = []
	playlot.remove_player(&"seen")


# Limits per kind, the tool gun, armed NPCs

func _write_fake_addon(root: String, name: String, hook_source: String, hook_file: String = PlaylotAddons.HOOK_FILE) -> void:
	DirAccess.make_dir_recursive_absolute("%s/%s" % [root, name])
	if hook_source != "":
		var file := FileAccess.open("%s/%s/%s" % [root, name, hook_file], FileAccess.WRITE)
		file.store_string(hook_source)
		file.close()
	else:
		var file := FileAccess.open("%s/%s/other.gd" % [root, name], FileAccess.WRITE)
		file.store_string("extends Node\nfunc _init() -> void:\n\tprint('SHOULD NOT RUN')\n")
		file.close()


## The addons folder hook, then the waypoint and NPC spawner tools. See [PlaylotAddons].
func _test_addon_hook_and_npc_tools() -> void:
	_section("the addons hook, waypoints and the NPC spawner")
	await _sandbox_floor()

	# The hook, against a scratch folder shaped like res://addons
	var root := "user://pg_addon_scratch"
	var hooked := """extends Node
var got: Array = []
func playlot_register(menu) -> void:
	menu.add_item("hello", "Say hello", func(ctx): ctx.send({"hi": 1}), "Greetings", "hint")
	menu.add_item("hello", "again", func(_ctx): pass)
func playlot_receive(msg: Dictionary) -> void:
	got.append(msg)
"""
	_write_fake_addon(root, "fake_with_hook", hooked)
	_write_fake_addon(root, "fake_plain", "")
	_write_fake_addon(root, "fake_broken", "extends Node\nfunc nothing() -> void:\n\tpass\n")
	var broken_file := FileAccess.open("%s/fake_broken/%s" % [root, PlaylotAddons.HOOK_FILE], FileAccess.WRITE)
	broken_file.store_string("extends Node\nfunc nothing() -> void:\n\tpass\n")
	broken_file.close()

	var addons := PlaylotAddons.new()
	var host := Node3D.new()
	add_child(host)
	var mirrored_add := GSLog.mirror_to_engine
	GSLog.mirror_to_engine = false
	var count := addons.scan(host, true, root)
	GSLog.mirror_to_engine = mirrored_add
	_check(count == 1 and addons.hook_count() == 1, "one folder with a hook is loaded", str(count))

	# A hook published before the Playlot rename: the former file and function names still work.
	var former_root := "user://pg_addon_scratch_former"
	var former_source := hooked.replace("func playlot_", "func %s" % PlaylotAddons.FORMER_REGISTER.trim_suffix("register"))
	_write_fake_addon(former_root, "fake_former", former_source, PlaylotAddons.FORMER_HOOK_FILE)
	var former := PlaylotAddons.new()
	GSLog.mirror_to_engine = false
	var former_count := former.scan(host, true, former_root)
	GSLog.mirror_to_engine = mirrored_add
	var former_hook := host.get_node_or_null(^"Addon_fake_former")
	_check(former_count == 1 and former.hook_count() == 1 and former_hook != null,
		"a hook under the former file and register names still loads", str(former_count))
	_check(former.deliver("fake_former", {"hi": 2}) and former_hook != null and (former_hook.get("got") as Array).size() == 1,
		"and its former receive function still gets the messages")
	if former_hook != null:
		former_hook.queue_free()
	DirAccess.remove_absolute("%s/fake_former/%s" % [former_root, PlaylotAddons.FORMER_HOOK_FILE])
	_check(addons.skipped().has("fake_plain") and not addons.skipped().has("fake_with_hook"),
		"a folder without one is passed over, and its scripts never run")
	_check(addons.items().size() == 1 and addons.items()[0].key() == "fake_with_hook/hello",
		"the hook's item is registered, and a duplicate id is refused")
	_check(addons.describe_items()[0]["category"] == "Greetings", "with its category for the menu")

	var told: Array = []
	addons.message.connect(func(addon: String, body: Dictionary) -> void: told.append([addon, body]))
	var ctx := PlaylotAddons.Context.new()
	_check(addons.activate("fake_with_hook/hello", ctx).ok, "choosing the entry runs its callback")
	_check(told.size() == 1 and told[0][0] == "fake_with_hook" and int(told[0][1]["hi"]) == 1,
		"what the callback sends reaches the clients' bridge")
	_check(addons.deliver("fake_with_hook", {"x": 2}) and host.get_child(0).get("got").size() == 1,
		"and on a client the hook's own receive is handed it")
	_check(not addons.activate("nope/nothing", ctx).ok, "an unknown entry is refused")
	_check(not addons.deliver("fake_plain", {}), "and a message for an addon with no hook goes nowhere")

	var wire := GSSimPlaylotEvents.write_addon("fake_with_hook", {"x": 2})
	var back := GSSimPlaylotEvents.read_addon(GSNetReader.new(wire))
	_check(bool(back["ok"]) and back["addon"] == "fake_with_hook" and int(back["body"]["x"]) == 2,
		"an addon message survives the wire")
	_check(preload("../game/net/playlot_event.gd").fits(), "and every event kind still fits its field")
	host.queue_free()

	# A delivered game: its own adapters sit under the mount prefix, not res://addons. Web solo
	# scanned only res://addons, so pg_natural_disasters never registered and the menu had no disasters.
	_check(PlaylotAddons.addon_roots("res://") == PackedStringArray(["res://addons", "res://game/hooks"]),
		"built in, the hooks are looked for in res://addons and the game's own res://game/hooks")
	var mounted_roots := PlaylotAddons.addon_roots("res://gs_cloud/gamemann/game-playlot/0.1.30")
	_check(mounted_roots == PackedStringArray(["res://addons", "res://gs_cloud/gamemann/game-playlot/0.1.30/game/hooks"]),
		"delivered, the game's own hooks folder under its mount is scanned too", str(mounted_roots))
	# gs-ci's package.sh drops every folder named addons from a game pack, so 0.1.46+r2 shipped
	# without pg_natural_disasters and pg_timer and logged "Couldn't open directory .../addons".
	var own_root := mounted_roots[1].trim_prefix("res://gs_cloud/gamemann/game-playlot/0.1.30/")
	_check(not own_root.split("/").has("addons")
			and FileAccess.file_exists("res://%s/pg_natural_disasters/playlot_hook.gd" % own_root)
			and FileAccess.file_exists("res://%s/pg_timer/playlot_hook.gd" % own_root),
		"the game's own adapters live outside any addons folder, so the pack carries them", own_root)
	var bare := Node.new()
	_check(PlaylotAddons.new().scan(bare, true, "res://no_such_hooks") == 0,
		"a missing hooks folder is scanned as empty, not listed")
	bare.free()
	var mounted := "user://pg_addon_scratch_mounted"
	_write_fake_addon(mounted, "fake_with_hook", hooked)
	_write_fake_addon(mounted, "fake_mounted", hooked)
	var both := PlaylotAddons.new()
	var both_host := Node3D.new()
	add_child(both_host)
	GSLog.mirror_to_engine = false
	var both_count := both.scan(both_host, true, root) + both.scan(both_host, true, mounted)
	GSLog.mirror_to_engine = mirrored_add
	_check(both_count == 2 and both.find("fake_mounted/hello") != null,
		"a hook under the second root registers its entries", str(both_count))
	_check(both.hook_count() == 2, "and a folder name already loaded from the first root does not run twice", str(both.hook_count()))
	both.release()
	both_host.queue_free()

	# The site offers addon packs to Playlot by provides.json, and the solo shell fetches
	# natural-disasters only when the derived requires.json names it (requires.uses.json).
	var own_provides: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://provides.json"))
	var own_kinds: Variant = ((own_provides as Dictionary).get("accepts", {}) as Dictionary).get("kinds", []) if own_provides is Dictionary else []
	_check(own_kinds is Array and (own_kinds as Array).has("addon"),
		"Playlot accepts addon packs from other games (provides.json accepts.kinds)", str(own_kinds))
	_check(GSAddonApi.declared_uses("res://").has("natural_disasters"),
		"requires.uses.json names natural_disasters, so web solo fetches its overlay")

	# The real folder: gs_core has no hook, natural-disasters has an adapter
	_check(playlot.addons != null and playlot.addons.skipped().has("gs_core"),
		"the game scanned the real addons folder, and the libraries in it were left alone")
	var tornado: Object = playlot.addons.find("pg_natural_disasters/tornado")

	if tornado == null:
		print("  skip  natural-disasters is not linked in addons/")
	else:
		_check(playlot.addons.find("pg_natural_disasters/earthquake") != null
			and playlot.addons.find("pg_natural_disasters/thunderstorm") != null,
			"the disasters are menu entries")
		var told_everyone: Array = []
		playlot.addon_message.connect(func(a: String, b: Dictionary) -> void: told_everyone.append(a))
		var started := playlot.activate_addon_item("pg_natural_disasters/tornado", 0, Vector3(30, 0, 30))
		_check(started.ok, "choosing Tornado starts one", started.error.message if not started.ok else "")
		var hook: Node = playlot.find_child("Addon_pg_natural_disasters", true, false)
		_check(hook != null and bool(hook.manager.call("is_active", &"tornado")), "and it is running")
		_check(not told_everyone.is_empty(), "and every client is told")
		_check(hook.manager.get("players_fn").is_valid() and hook.manager.get("player_push_fn").is_valid(),
			"and players are wired to be pushed by it")
		var extra := RigidBody3D.new()
		extra.add_to_group(&"disaster_bodies")
		playlot.add_child(extra)
		_check(hook.manager.get("bodies_fn").call().has(extra), "a body in the disaster_bodies group is thrown too")
		extra.queue_free()
		hook.manager.call("stop")

		# Undo takes a disaster away like a prop, in spawn order, with a cue.
		var heard: Array = []
		playlot.undone.connect(func(who: StringName, _at: Vector3) -> void: heard.append(who))
		var announced: Array = []
		playlot.addon_message.connect(func(a: String, b: Dictionary) -> void: announced.append(a))
		playlot.props.spawn(&"barrel", &"bot", Vector3(0, 2, 0))
		for kind in ["tornado", "blizzard"]:
			var begun := playlot.activate_addon_item("pg_natural_disasters/" + kind, 0, Vector3(30, 0, 30), &"bot")
			_check(begun.ok and bool(hook.manager.call("is_active", StringName(kind))), "%s runs" % kind)
			heard.clear()
			announced.clear()
			_check(playlot.undo(&"bot") and not bool(hook.manager.call("is_active", StringName(kind))),
				"undo stops the %s" % kind)
			_check(heard == [&"bot"] and announced.has(PlaylotAddons.UNDO_ADDON),
				"and the cue is asked for and announced to the clients")
		var count_before: int = playlot.props.world_count()
		_check(playlot.undo(&"bot") and playlot.props.world_count() == count_before - 1,
			"and the prop spawned before them is the next to go")
		_check(not playlot.undo(&"bot"), "then nothing is left to undo")
		var told_heard: Array = []
		playlot.undone.connect(func(who: StringName, at: Vector3) -> void: told_heard.append([who, at]))
		_check(playlot.addons.deliver(PlaylotAddons.UNDO_ADDON, {"undo": "me", "at": [1.0, 2.0, 3.0]})
			and playlot.addons.deliver(PlaylotAddons.NEXT_UNDO_ADDON, {"undo": "you", "at": [4.0, 5.0, 6.0]})
			and told_heard == [[&"me", Vector3(1, 2, 3)], [&"you", Vector3(4, 5, 6)]], "a client hears who undid, and where, under either undo id")

	# The waypoint tool
	var def := playlot.weapon_def(&"toolgun")
	var gun := PlaylotWeapons.make(def)
	gun.equip(playlot, def)
	gun.wielder = &"bot"
	var points_before: int = playlot.waypoints.size()
	_check(gun.call("set_mode", &"waypoint", {"chain": true}).ok, "the tool gun takes the waypoint tool")
	var first: GSResult = await _tool_at_ground(gun, 20.0, 20.0, &"primary")
	var second: GSResult = await _tool_at_ground(gun, 28.0, 20.0, &"primary")
	_check(first.ok and second.ok and playlot.waypoints.size() == points_before + 2,
		"two points are laid", str(playlot.waypoints.size()))

	if first.ok and second.ok:
		var a: Node = first.value
		var b: Node = second.value
		_check(a.links.has(b) and b.links.has(a), "and linked, both ways, because the second chained to the last")
		_check(not (a.get("ropes") as Array).is_empty(), "with a rope between them for every client to draw")
		var third: GSResult = await _tool_at_ground(gun, 28.0, 28.0, &"primary")
		_check(third.ok and third.value.links.has(b), "a third chains on from the second")
		playlot.props.remove((a.get("instance") as GSPropInstance).instance_id)
		await get_tree().physics_frame
		await get_tree().physics_frame
		_check(not b.links.has(a), "removing a point unlinks its neighbours")

	var cleared: GSResult = await _tool_at_ground(gun, 0.0, 0.0, &"reload")
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(cleared.ok and playlot.waypoints.size() == points_before, "reload removes my points")

	# A route is walked
	var route: Array = []
	var last: Node = null
	for x in [-10.0, 10.0]:
		var laid: GSResult = await _tool_at_ground(gun, x, -20.0, &"primary")
		if laid.ok:
			route.append(laid.value)
	_check(route.size() == 2 and route[0].links.has(route[1]), "a patrol route of two points")
	var walker := playlot.props.spawn(&"npc_wanderer", &"bot", Vector3(-10, 1.0, -20))
	await get_tree().physics_frame
	var start: Vector3 = (walker.node as Node3D).global_position if walker != null else Vector3.ZERO
	var far := 0.0
	for i in 128 * 12:
		await get_tree().physics_frame
		if walker == null or not is_instance_valid(walker.node):
			break
		far = maxf(far, (walker.node as Node3D).global_position.distance_to(start))
		if far > 8.0:
			break
	_check(far > 8.0, "an NPC with a route walks it", "%.1f m from the start" % far)
	playlot.props.clear_all(GSPropSpawner.REASON_ADMIN)
	await get_tree().physics_frame

	# The NPC spawner tool
	_check(gun.call("set_mode", &"npc_spawn", {"kind": "npc_soldier", "weapon": "zee_shotgun", "count": 2.0}).ok,
		"the tool gun takes the NPC spawner")
	var squad: GSResult = await _tool_at_ground(gun, 40.0, 0.0, &"primary")
	_check(squad.ok and int(squad.value) == 2, "a click spawns two NPCs")
	var armed := 0
	for entity in playlot.armed_npcs:
		if is_instance_valid(entity) and String(entity.get("weapon_id")) == "zee_shotgun":
			armed += 1
	_check(armed == 2, "each carrying the weapon the tool was set to", str(armed))

	# Tool-spawned NPCs shoot: an enemy of theirs a few metres off, and they fire.
	_check(gun.call("set_mode", &"npc_spawn", {"kind": "npc_rebel", "weapon": "default", "count": 1.0}).ok, "and a rebel")
	var _rebel: GSResult = await _tool_at_ground(gun, 40.0, -14.0, &"primary")
	var fired := false
	for i in 128 * 8:
		await get_tree().physics_frame
		for entity in playlot.armed_npcs:
			var rig: Variant = entity.get("zee_rig") if is_instance_valid(entity) else null
			if rig != null and int((rig as ZeeWeaponRig).fire_seq) > 0:
				fired = true
		if fired:
			break
	_check(fired, "NPCs the tool spawned use their weapons")

	# A spawn point
	playlot.props.clear_all(GSPropSpawner.REASON_ADMIN)
	await get_tree().physics_frame
	var _sp: Variant = gun.call("set_mode", &"npc_spawn", {
		"kind": "npc_wanderer", "weapon": "none", "point": true, "interval": 1.0, "limit": 2.0,
	})
	var point_res: GSResult = await _tool_at_ground(gun, -40.0, 30.0, &"primary")
	_check(point_res.ok and point_res.value.has_meta(&"spawn_point"), "a spawn point is laid")
	var made := 0
	for i in 128 * 10:
		await get_tree().physics_frame
		made = 0
		for prop in playlot.props.all_props():
			if prop.def != null and String(prop.def.id) == "npc_wanderer":
				made += 1
		if made >= 2:
			break
	_check(made == 2, "and it keeps making NPCs, up to its limit", str(made))
	for i in 128 * 3:
		await get_tree().physics_frame
	made = 0
	for prop in playlot.props.all_props():
		if prop.def != null and String(prop.def.id) == "npc_wanderer":
			made += 1
	_check(made == 2, "and stops there")

	playlot.props.clear_all(GSPropSpawner.REASON_ADMIN)
	DirAccess.remove_absolute("%s/fake_with_hook/%s" % [root, PlaylotAddons.HOOK_FILE])
	_done()


## Spawn providers: a pack's `spawn_provider.gd` fills the Addons tab; server-side gives and spawns.
var _sp_fixtures: String
var _sp_pack_script: GDScript
var _sp_none: PlaylotAddons
var _sp_addons: PlaylotAddons
var _sp_pmenu: PlaylotSpawnMenu
var _sp_pstack: GSScreenStack
var _sp_ptabs: TabBar
var _sp_npc_tab
var _sp_via: PlaylotAddons
var _sp_at
var _sp_prior_addons

func _test_spawn_providers() -> void:
	_section("spawn providers")
	await _sandbox_floor()
	_sp_fixtures = "res://examples/fixtures"
	_sp_pack_script = load(_sp_fixtures + "/spawn_pack/spawn_provider.gd")
	_sp_pack_script.set("weapon_id", String(playlot.weapons[0].id))
	_sp_pack_script.set("custom_calls", [])

	# No pack installed: nothing found, nothing breaks.
	_sp_none = PlaylotAddons.new()
	_check(_sp_none.scan_providers(playlot, "res://examples/fixtures/spawn_pack_none") == 0
		and _sp_none.items().is_empty(), "with no provider anywhere the menu is simply empty")

	_sp_addons = PlaylotAddons.new()
	var found := _sp_addons.scan_providers(playlot, _sp_fixtures)
	_check(found == 1 and _sp_addons.provider_count() == 1,
		"one valid provider is found, the one without spawn_entries is refused", str(found))
	_check(_sp_addons.items().size() == 7, "bad entries (no id, bad spawn, not a dictionary) are skipped",
		str(_sp_addons.items().size()))
	var rows := _sp_addons.describe_items()
	var cats := {}
	for row in rows:
		cats[row["category"]] = true
	_check(cats.has("Weapons") and cats.has("NPCs") and cats.has("Bots"),
		"the menu rows carry the pack's categories", str(cats.keys()))
	_check(_sp_addons.find("spawn_pack/test_guard").kind == "npc", "and the kind")

	# The menu: own tabs, shown only while a provider has entries of that kind.
	_sp_pmenu = PlaylotSpawnMenu.new()
	_sp_pmenu.catalogue = playlot.props.catalogue
	_sp_pmenu.weapons = playlot.weapons
	add_child(_sp_pmenu)
	_sp_pstack = GSScreenStack.new()
	add_child(_sp_pstack)
	_sp_pstack.setup()
	_sp_pstack.register(_sp_pmenu)
	_sp_pstack.push(_sp_pmenu.screen_id())
	await get_tree().process_frame
	_sp_ptabs = _sp_pmenu.find_child("Tabs", true, false)
	_sp_npc_tab = int(PlaylotSpawnMenu.Tab.NPCS)
	var gun_tab := int(PlaylotSpawnMenu.Tab.PACK_WEAPONS)
	_check(_sp_ptabs.is_tab_hidden(_sp_npc_tab) and _sp_ptabs.is_tab_hidden(gun_tab),
		"with no provider entries the NPCs and Pack Weapons tabs are hidden")
	_sp_pmenu.addon_items = rows
	_check(not _sp_ptabs.is_tab_hidden(_sp_npc_tab) and not _sp_ptabs.is_tab_hidden(gun_tab),
		"with provider entries both tabs appear")
	_sp_pmenu.show_tab(PlaylotSpawnMenu.Tab.PACK_WEAPONS)
	await get_tree().process_frame
	_check(_sp_pmenu.shown().size() == 2 and _sp_pmenu.card_for(&"spawn_pack/test_gun") != null,
		"Pack Weapons lists the weapon entries only", str(_sp_pmenu.shown()))
	_check(_sp_pmenu.card_for(&"spawn_pack/test_gun").icon != null, "an entry without an icon gets a generated tile")
	var asked: Array = []
	_sp_pmenu.addon_item_chosen.connect(func(key: String) -> void: asked.append(key))
	_sp_pmenu.card_for(&"spawn_pack/test_gun").pressed.emit()
	_check(asked == ["spawn_pack/test_gun"], "clicking a card asks for the entry by key (the authority path)")
	_sp_pmenu.show_tab(PlaylotSpawnMenu.Tab.NPCS)
	await get_tree().process_frame
	_check(_sp_pmenu.shown().size() == 5 and _sp_pmenu.card_for(&"spawn_pack/test_bot") != null,
		"NPCs lists npc and bot entries", str(_sp_pmenu.shown()))
	_sp_pmenu._search = "guard"
	_sp_pmenu._rebuild_grid()
	await get_tree().process_frame
	_check(_sp_pmenu.shown() == [&"spawn_pack/test_guard"], "and the search box filters them", str(_sp_pmenu.shown()))
	_sp_pmenu._search = ""
	_sp_pmenu.show_tab(PlaylotSpawnMenu.Tab.ADDONS)
	await _test_spawn_providers_2()
	_test_spawn_providers_3()
	_sp_pack_script = null
	_sp_none = null
	_sp_addons = null
	_sp_pmenu = null
	_sp_pstack = null
	_sp_ptabs = null
	_sp_npc_tab = null
	_sp_via = null
	_sp_at = null
	_sp_prior_addons = null

func _test_spawn_providers_2() -> void:
	await get_tree().process_frame
	_check(_sp_pmenu.shown().is_empty(), "the Addons tab no longer repeats them")
	_sp_pmenu.show_tab(PlaylotSpawnMenu.Tab.NPCS)
	await get_tree().process_frame
	_sp_pmenu.addon_items = []
	_check(_sp_ptabs.is_tab_hidden(_sp_npc_tab) and _sp_ptabs.current_tab == int(PlaylotSpawnMenu.Tab.PROPS),
		"losing the entries hides the tab and falls back to Props")
	_sp_pmenu.queue_free()
	_sp_pstack.queue_free()

	# Registry discovery.
	var reg: Object = _sp_pack_script.new()
	var former_reg: Object = _sp_pack_script.new()
	var reg_name := StringName(PlaylotAddons.REGISTRY_PREFIX + ".reg_pack")
	var former_reg_name := StringName(PlaylotAddons.FORMER_REGISTRY_PREFIX + ".old_pack")
	GSRegistry.register(reg_name, reg)
	GSRegistry.register(former_reg_name, former_reg)
	_sp_via = PlaylotAddons.new()
	_sp_via.scan_providers(playlot, _sp_fixtures + "/spawn_pack_none")
	GSRegistry.unregister(reg_name)
	GSRegistry.unregister(former_reg_name)
	_check(_sp_via.find("reg_pack/test_gun") != null, "a provider registered in GSRegistry is found too")
	_check(_sp_via.find("old_pack/test_gun") != null, "and one registered under the former prefix")

	# Activation: server-authoritative.
	var bot: PlaylotPlayer = playlot.players[&"bot"]
	_sp_at = bot.global_position + Vector3(0, 0, -6)
	_sp_prior_addons = playlot.addons
	playlot.addons = _sp_addons
	playlot.props.clear_all(GSPropSpawner.REASON_ADMIN)
	var picked: Array = []
	var on_pick := func(who: StringName, w: StringName) -> void: picked.append([who, w])
	playlot.weapon_picked_up.connect(on_pick)
	var gave := playlot.activate_addon_item("spawn_pack/test_gun", 0, _sp_at, &"bot")
	_check(gave.ok and picked.size() == 1 and picked[0][1] == playlot.weapons[0].id,
		"a weapon entry goes through the pickup path (the bridge charges and arms it)")
	_check(not playlot.activate_addon_item("spawn_pack/unknown_gun", 0, _sp_at, &"bot").ok,
		"a weapon the catalogue does not know is refused")
	_check(not playlot.activate_addon_item("spawn_pack/test_gun", 0, _sp_at, &"nobody").ok
		and picked.size() == 1, "an unknown player is refused")
	playlot.weapon_picked_up.disconnect(on_pick)

	var guards := playlot.activate_addon_item("spawn_pack/test_guard", 0, _sp_at, &"bot")
	var soldiers := 0
	for prop in playlot.props.all_props():
		if prop.def != null and String(prop.def.id) == "npc_soldier":
			soldiers += 1
	_check(guards.ok and soldiers == 2, "an npc entry spawns through the prop spawner, count 2", str(soldiers))

	var called := playlot.activate_addon_item("spawn_pack/test_bot", 0, _sp_at, &"bot")
	var calls: Array = _sp_pack_script.get("custom_calls")
	_check(called.ok and calls.size() == 1 and calls[0]["kind"] == "bot" and calls[0]["player_id"] == &"bot",
		"a Callable entry is called with the context dictionary")

	calls.clear()
	var viafn := playlot.activate_addon_item("spawn_pack/stat_npc", 0, _sp_at, &"bot")
	_check(viafn.ok and calls.size() == 1 and calls[0]["kind"] == "npc",
		"spawn_fn is the action when spawn is a stats Dictionary")
	_check(not playlot.activate_addon_item("spawn_pack/stat_only", 0, _sp_at, &"bot").ok,
		"a Dictionary spawn with no spawn_fn is listed but refused")

	for i in PlaylotAddons.MAX_SCENE_SPAWNS + 2:
		playlot.activate_addon_item("spawn_pack/scene_npc", 0, _sp_at, &"bot")
	var scene_made := 0
	for child in playlot.world.get_children():
		if child.has_meta(&"spawn_provider_owner"):
			scene_made += 1
	_check(scene_made == PlaylotAddons.MAX_SCENE_SPAWNS, "scene spawns are capped per player", str(scene_made))

func _test_spawn_providers_3() -> void:
	for child in playlot.world.get_children():
		if child.has_meta(&"spawn_provider_owner"):
			child.free()

	var client_side := playlot.authoritative
	playlot.authoritative = false
	_check(not playlot.activate_addon_item("spawn_pack/test_guard", 0, _sp_at, &"bot").ok,
		"a client never runs an entry")
	playlot.authoritative = client_side
	playlot.props.clear_all(GSPropSpawner.REASON_ADMIN)
	# A static on the fixture's script outlives the suite; what it recorded points back into the game.
	_sp_pack_script.set("custom_calls", [])
	# Each scan builds lambdas that capture their item and the scanner: release() breaks that cycle.
	playlot.addons = _sp_prior_addons
	for scanner: PlaylotAddons in [_sp_none, _sp_addons, _sp_via]:
		scanner.release()
	_done()


## A zee grenade is thrown, flies, bounces, goes off, and NPCs get out from under it.
##
## Every check goes through the real path: a rig, its outcome, and `player_shots_fired`, which the server's bridge and the offline client both call.
