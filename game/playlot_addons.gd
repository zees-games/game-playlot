extends RefCounted

## The addons folder hook: what an addon dropped into `addons/` does to the Q menu.
##
## [b]A hook is a file, not a convention an addon might half-follow.[/b] Every directory
## under `res://addons/` is looked at for one file, `playlot_hook.gd`. An addon without
## it is never loaded, never instantiated and never called, so dropping a library in costs
## nothing. One with it is a script that defines
##
## [codeblock]
## func playlot_register(menu) -> void
## [/codeblock]
##
## and calls [method add_item] on [param menu] for each thing it offers. Optionally it also
## defines `playlot_receive(msg: Dictionary)`, which gets what the item callbacks sent
## with [method PlaylotAddonContext.send] on a client that did not start the thing.
##
## [b]A hook written before the Playlot rename still works.[/b] A folder with no `playlot_hook.gd`
## is looked at for the former file name ([constant FORMER_HOOK_FILE]), and a hook without the new
## functions is called through the former ones. The new names win when both are there.
##
## [b]The menu never runs an addon.[/b] Choosing an entry emits a request like every other
## menu action; the server (or the game itself, offline) calls [method activate], and the
## callback runs where the authority is. Anything it needs to show everybody goes through
## [code]ctx.send(dict)[/code], carried to the clients as one bounded event.
##
## Both ends scan, so both ends list the same entries without a wire message for the list.

const PlaylotWeaponDefScript := preload("weapons/playlot_weapon_def.gd")
const PlaylotZeeScript := preload("playlot_zee.gd")
const CHANNEL := "pg.addons"
## Metres a second of shove a monster limb is given per point of damage (only a severed limb uses it).
const MONSTER_IMPULSE := 0.05
const HOOK_FILE := "playlot_hook.gd"
const REGISTER := "playlot_register"
const RECEIVE := "playlot_receive"
## The hook contract's names from before the rename. Packs already published use them, so they
## are still found and called; [constant HOOK_FILE], [constant REGISTER] and [constant RECEIVE] come first.
const FORMER_HOOK_FILE := "playground_hook.gd"
const FORMER_REGISTER := "playground_register"
const FORMER_RECEIVE := "playground_receive"
## The "addon" a game-made message carries when the game itself, not a hook, speaks to the clients.
## It keeps the old Playlot name because a deployed client only knows that one; a client also
## accepts [constant NEXT_UNDO_ADDON], so a later release can switch the server to it.
const UNDO_ADDON := "playground.undo"
const NEXT_UNDO_ADDON := "playlot.undo"

## The spawn provider contract: `res://addons/<pack>/spawn_provider.gd`, or any object registered
## in [GSRegistry] under a name starting with [constant REGISTRY_PREFIX]. See docs/spawn-providers.md.
const PROVIDER_FILE := "spawn_provider.gd"
## The host's addons folder: what a build carries and what the shell overlays mount into.
const ADDONS_ROOT := "res://addons"
const PROVIDER_ENTRIES := "spawn_entries"
const REGISTRY_PREFIX := "playlot.spawn_provider"
## The registry prefix from before the rename, still read: a pack already published registers under it.
const FORMER_REGISTRY_PREFIX := "playground.spawn_provider"

## Provider-made scene NPCs one player may have alive at once. A catalogue prop is limited by the
## prop spawner; a scene path is not in the catalogue, so this is its only limit.
const MAX_SCENE_SPAWNS := 16
const MAX_ENTRIES_PER_PROVIDER := 256
const MAX_COUNT := 8

## The most one message may carry once encoded, matched by the event's field.
const MESSAGE_BYTES := 900

## One entry in the menu: who offered it, what it is called and what it does.
class Item:
	extends RefCounted
	var addon: String = ""
	var id: String = ""
	var label: String = ""
	var category: String = ""
	var hint: String = ""
	var callback: Callable = Callable()
	## Set only on a spawn provider's entries: "weapon", "npc", "bot", ... and the optional icon path.
	var kind: String = ""
	var icon: String = ""
	var cfg_hint: Dictionary = {}

	func key() -> String:
		return "%s/%s" % [addon, id]


## What an activation callback is handed.
class Context:
	extends RefCounted
	## Whether this process decides. False on a client, where callbacks never run.
	var authoritative: bool = true
	## The node the game's world lives under, for anything the item must spawn.
	var world: Node3D = null
	## The player who asked, or 0 for the host.
	var player_id: int = 0
	## Where they are looking, or the world origin when unknown.
	var at: Vector3 = Vector3.ZERO
	## The simulation (a [Playlot]), for provider entries that give or spawn through it. Typed
	## [Object] because this file is preloaded by Playlot itself.
	var game: Object = null
	## The player's id in the simulation, where [member player_id] is the network session.
	var who: StringName = &""
	var _sender: Callable = Callable()
	var _undo_sink: Callable = Callable()

	## Makes [param undo_fn] what the undo key does next for [member who], in order among their props. Runs on the authority.
	func push_undo(undo_fn: Callable) -> void:
		if _undo_sink.is_valid() and who != &"":
			_undo_sink.call(who, undo_fn, at)

	## Tells every client, as a dictionary. The hook's `playlot_receive` gets it there.
	func send(message: Dictionary) -> void:
		if _sender.is_valid():
			_sender.call(message)


## The object a hook's `playlot_register` is given.
class Menu:
	extends RefCounted
	var _owner: Object = null
	var _addon: String = ""
	## The game's node, so a hook can parent what it creates under it.
	var host: Node = null
	## True where the game decides; a hook builds its server or client half from this.
	var authoritative: bool = true

	func add_item(
		id: String, label: String, callback: Callable, category: String = "", hint: String = ""
	) -> GSResult:
		return _owner._add(_addon, id, label, callback, category, hint)

	## The message a hook sends to clients: set by the game, called with a dictionary.
	var send_fn: Callable = Callable()

	## Convenience for hooks: sends a dictionary to every client.
	func send(message: Dictionary) -> void:
		if send_fn.is_valid():
			send_fn.call(message)


## Fired when something wants every client told: the addon's folder name and the message.
signal message(addon: String, body: Dictionary)

## The authority said [param who] undid something; the game plays the cue for its own player.
signal undo_heard(who: StringName, at: Vector3)

## Set by the game: `(who, undo_fn, at)`, the undo stack's push.
var undo_sink: Callable = Callable()

var _items: Array[Item] = []
var _hooks: Dictionary = {}
var _skipped: PackedStringArray = PackedStringArray()
## pack -> the provider object, kept alive; and who -> the scene NPCs it spawned.
var _providers: Dictionary = {}
## Set by the game before the scan: reshapes a provider's weapon rows by its profiles.
var profiles: Object = null
## Set by the game (cvar `addons_defs_once`): build a provider's weapon definitions once per
## registration instead of once per weapon row. Off rebuilds them for every row, as before.
var defs_once: bool = true
var _scene_spawns: Dictionary = {}


## Lets go of everything. An item's callback is a lambda that captures the item and this object, and a provider entry's `spawn` is a Callable bound to the provider's script: a reference
## cycle the engine reports as leaked at exit, with every linked pack's script in it. Called when the game leaves the tree.
func release() -> void:
	for item in _items:
		item.callback = Callable()
	_items.clear()
	_hooks.clear()
	_providers.clear()
	_scene_spawns.clear()


## Every `res://addons`-shaped folder to scan for hooks and providers: the host's, then the game's own
## when [param game_root] (PlaylotPaths.root()) is elsewhere. A delivered pack mounts at
## res://gs_cloud/<id>/<version>/, so its own adapters (pg_natural_disasters, pg_timer) sit under that
## prefix; scanning res://addons alone left the web-solo Disasters menu empty. Built in, one folder.
static func addon_roots(game_root: String) -> PackedStringArray:
	var out := PackedStringArray([ADDONS_ROOT])
	var own := game_root.path_join("addons")

	if own != ADDONS_ROOT:
		out.append(own)

	return out


## Finds and loads every hook under [param root] (a `res://addons`-shaped directory) and
## lets each register. Returns how many hooks ran. A folder name already loaded from an earlier
## root is passed over, so scanning the host's folder and the game's own never runs a hook twice.
func scan(host: Node, authoritative: bool, root: String = ADDONS_ROOT) -> int:
	var found := 0

	for dir_name in DirAccess.get_directories_at(root):
		if _hooks.has(dir_name):
			continue

		var path := _hook_path(root, dir_name)

		if path.is_empty():
			_skipped.append(dir_name)
			continue

		var res := load_hook(host, authoritative, dir_name, path)
		GSLog.result(CHANNEL, "loading the hook of %s" % dir_name, res)

		if res.ok:
			found += 1

	return found


## The hook file of one addon folder: the current name, else the former one, else "".
static func _hook_path(root: String, dir_name: String) -> String:
	for file in [HOOK_FILE, FORMER_HOOK_FILE]:
		var path := "%s/%s/%s" % [root, dir_name, file]

		if FileAccess.file_exists(path) or ResourceLoader.exists(path):
			return path

	return ""


## The name [param hook] answers to out of [param current] and [param former], current first;
## "" when it has neither.
static func _method_of(hook: Variant, current: String, former: String) -> String:
	if hook == null:
		return ""

	if hook.has_method(current):
		return current

	return former if hook.has_method(former) else ""


## Loads one hook script. A hook that does not parse, has no `playlot_register` (or former name) or
## fails inside it is refused and logged; the game carries on without it.
func load_hook(host: Node, authoritative: bool, addon: String, path: String) -> GSResult:
	var script: Variant = load(path)

	if not script is GDScript or not (script as GDScript).can_instantiate():
		return GSResult.fail(GSError.CODE_INVALID, "%s does not compile" % path)

	var hook: Variant = (script as GDScript).new()

	var register := _method_of(hook, REGISTER, FORMER_REGISTER)

	if register.is_empty():
		# A Node that is never added to the tree is never freed by anything else.
		if hook is Node:
			(hook as Node).free()

		return GSResult.fail(GSError.CODE_INVALID, "%s defines no %s(menu)" % [path, REGISTER])

	if hook is Node and host != null:
		(hook as Node).name = "Addon_%s" % addon
		host.add_child(hook as Node)

	var menu := Menu.new()
	menu._owner = self
	menu._addon = addon
	menu.host = host
	menu.authoritative = authoritative
	menu.send_fn = func(body: Dictionary) -> void: message.emit(addon, body)
	_hooks[addon] = hook
	hook.call(register, menu)
	return GSResult.success(addon)


## Finds every spawn provider: `spawn_provider.gd` under each directory of [param root] and every
## object in [GSRegistry] named `playlot.spawn_provider*` (or the former prefix). Returns how many provided entries.
## A pack with neither is not an error: the menu simply has nothing from it.
func scan_providers(host: Node, root: String = ADDONS_ROOT, registry: bool = true) -> int:
	var found := 0

	for dir_name in DirAccess.get_directories_at(root):
		var path := "%s/%s/%s" % [root, dir_name, PROVIDER_FILE]

		if _providers.has(dir_name):
			continue

		if not FileAccess.file_exists(path) and not ResourceLoader.exists(path):
			continue

		var script: Variant = load(path)

		if not script is GDScript or not (script as GDScript).can_instantiate():
			GSLog.warn(CHANNEL, "a spawn provider does not compile", {"path": path})
			continue

		var provider: Variant = (script as GDScript).new()

		if register_provider(dir_name, provider, host).ok:
			found += 1

	if not registry:
		return found

	for reg_name in GSRegistry.names():
		var key := String(reg_name)
		var prefix := REGISTRY_PREFIX if key.begins_with(REGISTRY_PREFIX) else FORMER_REGISTRY_PREFIX

		if not key.begins_with(prefix):
			continue

		var pack := key.trim_prefix(prefix).trim_prefix(".")
		pack = pack if not pack.is_empty() else "registry"

		if _providers.has(pack):
			continue

		if register_provider(pack, GSRegistry.get_service(reg_name), host).ok:
			found += 1

	return found


## Takes one provider (duck-typed: it only needs `spawn_entries()`) and adds its entries. A bad
## entry is skipped and logged; the rest of the pack still shows.
func register_provider(pack: String, provider: Variant, host: Node = null) -> GSResult:
	if not provider is Object or not (provider as Object).has_method(PROVIDER_ENTRIES):
		if provider is Node:
			(provider as Node).free()

		return GSResult.fail(GSError.CODE_INVALID, "%s has no %s()" % [pack, PROVIDER_ENTRIES])

	if provider is Node and host != null and (provider as Node).get_parent() == null:
		(provider as Node).name = "Provider_%s" % pack
		host.add_child(provider as Node)

	var entries: Variant = (provider as Object).call(PROVIDER_ENTRIES)

	if not entries is Array:
		return GSResult.fail(GSError.CODE_INVALID, "%s.%s() did not return an Array" % [pack, PROVIDER_ENTRIES])

	var added := 0
	# The provider's definitions, built at most once for this registration (see [member defs_once]).
	var defs_memo: Dictionary[StringName, Array] = {}

	if profiles != null:
		entries = profiles.refine_weapon_entries(pack, entries as Array)

	for entry: Variant in (entries as Array).slice(0, MAX_ENTRIES_PER_PROVIDER):
		if not entry is Dictionary:
			continue

		var made := _add_entry(pack, entry as Dictionary)

		if made.ok:
			_teach_weapon(pack, provider, entry as Dictionary, host, defs_memo)

		if made.ok:
			added += 1
		else:
			GSLog.warn(CHANNEL, "a spawn entry was refused", {"pack": pack, "why": made.error.message})

	_providers[pack] = provider
	return GSResult.success(added)


func _add_entry(pack: String, entry: Dictionary) -> GSResult:
	var id := str(entry.get("id", ""))
	var kind := str(entry.get("kind", ""))
	var spawn: Variant = entry.get("spawn", "")
	# `spawn_fn` is the action when `spawn` carries data (an npc's stats Dictionary) for other consumers.
	var spawn_fn: Variant = entry.get("spawn_fn")
	if spawn_fn is Callable:
		spawn = spawn_fn

	if id.is_empty() or kind.is_empty():
		return GSResult.fail(GSError.CODE_INVALID, "an entry needs an id and a kind")

	if not spawn is Callable and not spawn is String and not spawn is StringName and not spawn is Dictionary:
		return GSResult.fail(GSError.CODE_INVALID, "%s/%s: spawn is a Callable or a string" % [pack, id])

	var category := str(entry.get("category", ""))
	var hint: Variant = entry.get("cfg_hint", {})
	var item_ref: Array = []
	var made := _add(
		pack, id, str(entry.get("name", "")),
		func(ctx: Context) -> Variant: return _run_entry(item_ref[0], spawn, ctx),
		category if not category.is_empty() else kind.capitalize() + "s", ""
	)

	if not made.ok:
		return made

	var item: Item = made.value
	item_ref.append(item)
	item.kind = kind
	item.icon = str(entry.get("icon", ""))
	item.cfg_hint = (hint as Dictionary) if hint is Dictionary else {}
	item.hint = "%s - %s from %s%s" % [
		item.label, kind, pack, "" if item.cfg_hint.is_empty() else "\n" + str(item.cfg_hint)
	]
	return made


## Runs one provider entry on the authority. A Callable spawn is called with a context dictionary;
## a string spawns by [param item]'s kind through the game's own paths, so limits, charging and
## entitlement checks are the game's, not the pack's.
func _run_entry(item: Item, spawn: Variant, ctx: Context) -> Variant:
	var game := ctx.game

	if not ctx.authoritative or game == null:
		return GSResult.fail(GSError.CODE_STATE, "only the authority gives or spawns")

	if ctx.who == &"" or not (game.get("players") as Dictionary).has(ctx.who):
		return GSResult.fail(GSError.CODE_STATE, "no such player")

	if spawn is Callable:
		var known := _runtime_npcs(ctx.world)
		var out: Variant = (spawn as Callable).call({
			"game": game, "world": ctx.world, "player_id": ctx.who, "at": ctx.at,
			"kind": item.kind, "cfg_hint": item.cfg_hint, "authoritative": true,
		})
		if not out is GSResult or (out as GSResult).ok:
			_adopt_runtime_npcs(game, ctx, known)
		return out if out is GSResult else GSResult.success(item.key())

	if spawn is Dictionary and item.kind != "weapon":
		return GSResult.fail(GSError.CODE_INVALID, "%s has stats but no spawn_fn to run" % item.key())

	var target := item.id if spawn is Dictionary or String(spawn).is_empty() else String(spawn)

	if spawn is Dictionary:
		# A weapon pack's data row ({weapon_id} or {weapon}): the game's id for it is the one
		# [method _teach_weapon] gave it.
		target = pack_weapon_id(item.addon, _weapon_name(spawn as Dictionary, item.id))

	if item.kind == "weapon":
		if game.call("weapon_def", StringName(target)) == null:
			return GSResult.fail(GSError.CODE_INVALID, "the weapon catalogue has no %s" % target)

		# The same event a pickup raises: on a server the bridge charges and arms it, offline the
		# client equips it. Not a second way to hold a weapon.
		game.call("pick_up_weapon", ctx.who, StringName(target))
		return GSResult.success(item.key())

	if item.kind == "npc" or item.kind == "bot":
		return _spawn_body(item, target, ctx)

	return GSResult.fail(GSError.CODE_INVALID, "kind %s needs a Callable spawn" % item.kind)


## Every NPC a pack's self-ticking runtime (a child of [param world] with the `zhm_runtime` meta, as
## zz-historical-monsters makes) holds, as `{instance_id: spawner}`.
func _runtime_npcs(world: Node) -> Dictionary:
	var out := {}

	if world == null:
		return out

	for runtime in world.get_children():
		var spawner: Variant = runtime.get("spawner") if runtime.has_meta(&"zhm_runtime") else null

		if spawner is GSNpcSpawner:
			for npc in (spawner as GSNpcSpawner).all_npcs():
				out[npc.instance_id] = spawner

	return out


## Damage to a pack monster. A monster's body has no `take_damage` (its health is the pack spawner's, gs-npc's), so a shot or blast that asks for that method must not treat it as a wall.
## [param collider] is what the ray or shape hit: the body, or a node under it. Hurts the limb at [param point], then the monster, and tells the shooter ([method confirm_hit]).
## True when [param collider] was a monster, dead or alive: the caller has nothing more to do with it.
func hurt_monster(game: Node, collider: Node, damage: float, by: StringName, point: Vector3, direction: Vector3 = Vector3.ZERO) -> bool:
	var body := collider
	while body != null and not body.has_method(&"zhm_limb_hit"):
		body = body.get_parent()

	if body == null or not body is Node3D:
		return false

	var held := _runtime_npcs(game.get("world"))

	for id: int in held:
		var spawner: GSNpcSpawner = held[id]
		var npc := spawner.get_npc(id)

		if npc == null or npc.node != body:
			continue

		if not npc.is_alive():
			return true

		var limb: Variant = body.call(&"zhm_limb_hit", point, damage, direction * damage * MONSTER_IMPULSE)
		var lost := spawner.damage(id, damage, by)
		game.call("confirm_hit", by, game.call("hit_victim_id", GSEntity.KIND_NPC, id), lost, point, not npc.is_alive(), limb == &"head")
		return true

	return true


## A blast that is not a grenade's (a barrel going up): every living pack monster within [param radius] of
## [param at] is hurt, less the further out it stands. How many it hurt.
func blast_monsters(game: Node, at: Vector3, radius: float, damage: float, by: StringName) -> int:
	var hurt := 0
	var held := _runtime_npcs(game.get("world"))

	for id: int in held:
		var npc := (held[id] as GSNpcSpawner).get_npc(id)

		if npc == null or not npc.is_alive() or not npc.node is Node3D:
			continue

		var centre := (npc.node as Node3D).global_position + Vector3.UP
		var distance := centre.distance_to(at)

		if distance <= radius and hurt_monster(game, npc.node, damage * (1.0 - distance / radius), by, centre, (centre - at).normalized()):
			hurt += 1

	return hurt


## Removes every monster a pack's runtime holds, the dead lying about included: a map change takes everything
## spawned on the old map away. Returns how many went.
func despawn_all(world: Node) -> int:
	var all := _runtime_npcs(world)

	for id: int in all:
		(all[id] as GSNpcSpawner).remove(id, GSNpcSpawner.REASON_CLEANUP)

	return all.size()


## Makes the pack's fresh monsters part of this game: they see the players (the runtime's own source is
## the `players` group, which this game does not use, so they stood in an idle pose forever), and
## the player's undo takes them away.
func _adopt_runtime_npcs(game: Object, ctx: Context, known: Dictionary) -> void:
	var now := _runtime_npcs(ctx.world)
	var fresh: Dictionary = {}

	for id: int in now:
		if not known.has(id):
			fresh[id] = now[id]

	for runtime in ctx.world.get_children():
		if runtime.has_meta(&"zhm_runtime") and not (runtime.get("candidates_source") as Callable).is_valid():
			runtime.set("candidates_source", _player_prey.bind(game))

	if fresh.is_empty():
		return

	ctx.push_undo(func() -> void:
		for id: int in fresh:
			if is_instance_valid(fresh[id]):
				(fresh[id] as GSNpcSpawner).remove(id, GSNpcSpawner.REASON_ADMIN)
	)


## The players as the monsters' prey: `{id, position, loudness}` rows.
static func _player_prey(game: Object) -> Array:
	var out: Array = []

	if not is_instance_valid(game):
		return out

	var players: Dictionary = game.get("players")

	for id: StringName in players:
		var player: Node3D = players[id]
		out.append({"id": id, "position": player.global_position, "faction": &"player", "loudness": 12.0})

	return out


## The weapon id a data row names: `weapon_id`, else `weapon`, else the row's own id.
func _weapon_name(spawn: Dictionary, row_id: String) -> String:
	for key in ["weapon_id", "weapon"]:
		if not str(spawn.get(key, "")).is_empty():
			return str(spawn[key])
	return row_id


## The game's id for a provider's weapon. Prefixed with the pack, so a pack can never replace one
## of the game's own and two packs can both have a `pistol`.
static func pack_weapon_id(pack: String, weapon: String) -> StringName:
	return StringName("pk_%s_%s" % [pack, weapon])


## A weapon row whose `spawn` is data (a Dictionary) is a gs-weapon definition behind the
## provider's static `weapon_defs()`. Adds it to the host's weapon list as a rig-held weapon
## (`meta.zee` + `meta.pack_def`, the shape the Workshop's weapons have), so the pickup path, the
## bridge and the rigs find it the way they find any other. Both ends scan, so both know it.
## [param defs_memo] holds the provider's definitions across one registration's rows when
## [member defs_once] is on: building them reads and tunes every weapon of the pack, so building
## them per row was quadratic (about 1.7 s per weapon pack at boot).
func _teach_weapon(pack: String, provider: Variant, entry: Dictionary, host: Node, defs_memo: Dictionary[StringName, Array] = {}) -> void:
	var spawn: Variant = entry.get("spawn")
	if str(entry.get("kind", "")) != "weapon" or not spawn is Dictionary or host == null:
		return
	if not (provider as Object).has_method("weapon_defs") or host.get("weapons") == null:
		GSLog.warn(CHANNEL, "a weapon row has data and its provider has no weapon_defs()", {"pack": pack, "id": str(entry.get("id", ""))})
		return

	var want := _weapon_name(spawn as Dictionary, str(entry.get("id", "")))
	var game_id := pack_weapon_id(pack, want)
	var weapons: Array = host.get("weapons")
	if weapons.any(func(d: Variant) -> bool: return d.id == game_id):
		return

	var defs: Array[Variant]
	if defs_once and defs_memo.has(&"defs"):
		defs = defs_memo[&"defs"]
	else:
		defs = _defs_of(provider as Object)
		if defs_once:
			defs_memo[&"defs"] = defs

	for each: Variant in defs:
		if not each is GSWeaponDef or String((each as GSWeaponDef).id) != want:
			continue
		var pack_def := each as GSWeaponDef
		var def := PlaylotWeaponDefScript.make(game_id, str(entry.get("name", pack_def.display_name)), "")
		def.description = pack_def.description
		def.category = &"pack"
		def.colour = PlaylotZeeScript.SLOT_COLOURS.get(pack_def.slot, Color(0.62, 0.68, 0.78))
		def.meta = {"zee": want, "slot": pack_def.slot, "provider": pack, "pack_def": pack_def}
		weapons.append(def)
		PlaylotZeeScript.add_provider_def(def, provider as Object)
		return

	GSLog.warn(CHANNEL, "a weapon row names a weapon its provider's weapon_defs() lacks", {"pack": pack, "weapon": want})


## A provider's definitions; over the live profile edits when it offers `weapon_defs_with(layer)`.
func _defs_of(provider: Object) -> Array:
	if profiles != null and provider.has_method("weapon_defs_with"):
		return provider.call("weapon_defs_with", profiles.weapon_layer())
	return provider.call("weapon_defs")


## Rebuilds the taught pack weapons of weapon profile [param profile_id] in place, so a rig that holds
## one reads the new numbers on its next shot. Returns how many it refreshed.
func reapply_weapons(host: Node, profile_id: String) -> int:
	var weapons: Variant = host.get("weapons")
	if profiles == null or weapons == null:
		return 0
	var fresh_by_pack := {}
	var done := 0
	for def: Variant in weapons:
		var pack_def: Variant = def.meta.get("pack_def")
		var pack := str(def.meta.get("provider", ""))
		if not pack_def is GSWeaponDef or not _providers.has(pack):
			continue
		if profiles.weapons.profile_for(String((pack_def as GSWeaponDef).id)) != profile_id:
			continue
		if not fresh_by_pack.has(pack):
			fresh_by_pack[pack] = _defs_of(_providers[pack] as Object)
		for fresh: Variant in fresh_by_pack[pack]:
			if fresh is GSWeaponDef and (fresh as GSWeaponDef).id == (pack_def as GSWeaponDef).id:
				GSWeaponProfiles.refresh_def(pack_def, fresh)
				done += 1
	return done


func _spawn_body(item: Item, target: String, ctx: Context) -> GSResult:
	var game := ctx.game
	var count := clampi(int(item.cfg_hint.get("count", 1)), 1, MAX_COUNT)
	var weapon := StringName(str(item.cfg_hint.get("weapon", "")))
	var spawned := 0
	var catalogue: Object = (game.get("props") as Object).get("catalogue")

	for i in count:
		var angle := TAU * float(i) / float(count)
		var at := ctx.at + Vector3.UP + (Vector3(cos(angle), 0.0, sin(angle)) * 1.2 if count > 1 else Vector3.ZERO)
		var body: Node = null

		if catalogue != null and catalogue.call("get_prop", StringName(target)) != null:
			# Through the prop spawner: the NPC limit, the cost budget and creative mode apply.
			var prop: Variant = (game.get("props") as Object).call("spawn", StringName(target), ctx.who, at)
			body = prop.node if prop != null else null
		elif target.begins_with("res://") and (target.ends_with(".tscn") or target.ends_with(".scn")):
			body = _spawn_scene(target, ctx, at)

		if body == null:
			break

		spawned += 1

		if weapon != &"" and body.has_method("arm_with"):
			body.call("arm_with", weapon)

	if spawned == 0:
		return GSResult.fail(GSError.CODE_QUOTA, "%s could not be spawned (limit, or no such NPC)" % item.label)

	return GSResult.success(spawned)


func _spawn_scene(path: String, ctx: Context, at: Vector3) -> Node:
	var alive: Array = _scene_spawns.get(ctx.who, [])
	alive = alive.filter(func(n: Variant) -> bool: return is_instance_valid(n))
	_scene_spawns[ctx.who] = alive

	if alive.size() >= MAX_SCENE_SPAWNS or ctx.world == null:
		return null

	var scene: Variant = load(path)

	if not scene is PackedScene:
		return null

	var node: Node = (scene as PackedScene).instantiate()
	node.set_meta(&"spawn_provider_owner", ctx.who)
	ctx.world.add_child(node)

	if node is Node3D:
		(node as Node3D).global_position = at

	alive.append(node)
	return node


func provider_count() -> int:
	return _providers.size()


func _add(
	addon: String, id: String, label: String, callback: Callable, category: String, hint: String
) -> GSResult:
	if id.is_empty() or not callback.is_valid():
		return GSResult.fail(GSError.CODE_INVALID, "an item needs an id and a callback")

	for existing in _items:
		if existing.addon == addon and existing.id == id:
			return GSResult.fail(GSError.CODE_CONFLICT, "%s/%s is registered" % [addon, id])

	var item := Item.new()
	item.addon = addon
	item.id = id
	item.label = label if not label.is_empty() else id.capitalize()
	item.category = category if not category.is_empty() else addon.capitalize()
	item.hint = hint
	item.callback = callback
	_items.append(item)
	return GSResult.success(item)


func items() -> Array[Item]:
	return _items


func hook_count() -> int:
	return _hooks.size()


func skipped() -> PackedStringArray:
	return _skipped


func find(key: String) -> Item:
	for item in _items:
		if item.key() == key:
			return item

	return null


## The menu's rows: plain dictionaries, so the menu never holds an addon's objects.
func describe_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []

	for item in _items:
		out.append({
			"key": item.key(), "label": item.label, "category": item.category, "hint": item.hint,
			"kind": item.kind, "icon": item.icon,
		})

	return out


## Runs one entry. Server side, or offline.
func activate(key: String, ctx: Context) -> GSResult:
	var item := find(key)

	if item == null:
		return GSResult.fail(GSError.CODE_INVALID, "no addon item %s" % key)

	ctx._sender = func(body: Dictionary) -> void: message.emit(item.addon, body)
	ctx._undo_sink = undo_sink
	var out: Variant = item.callback.call(ctx)

	if out is GSResult:
		return out as GSResult

	return GSResult.success(key)


## A message the authority sent, on a client: handed to the hook that sent it.
func deliver(addon: String, body: Dictionary) -> bool:
	if addon == UNDO_ADDON or addon == NEXT_UNDO_ADDON:
		var at: Variant = body.get("at", [])
		var point := Vector3(float(at[0]), float(at[1]), float(at[2])) if at is Array and (at as Array).size() == 3 else Vector3.ZERO
		undo_heard.emit(StringName(str(body.get("undo", ""))), point)
		return true

	var hook: Variant = _hooks.get(addon)

	var receive := _method_of(hook, RECEIVE, FORMER_RECEIVE)

	if receive.is_empty():
		return false

	hook.call(receive, body)
	return true


func describe() -> String:
	return "addons: %d hooks, %d items, %d without a hook" % [
		_hooks.size(), _items.size(), _skipped.size()
	]
