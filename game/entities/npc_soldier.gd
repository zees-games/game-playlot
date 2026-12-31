extends "playlot_entity.gd"

## An NPC that carries a weapon and fights with it: gs-npc-ai's tactical brain on a body,
## with a real zee weapon in its hands.
##
## [b]The weapon is a zee rig, the same one a player holds.[/b] Fire rate, magazine,
## reload, spread and damage are the weapon's, not this file's, so an NPC with a shotgun is
## dangerous close and useless far for the same reason a player with one is. The brain
## decides when to pull the trigger — every gate a person has, see `ready_to_fire` — and
## this body holds it down for the rig. Ammunition is topped up from an endless reserve,
## because an NPC that ran dry and stood there would read as broken, not as out of ammo.
##
## [b]Hostile or friendly is a faction, nothing more.[/b] A soldier is on `hostile` and
## fights players and rebels; a rebel is on `player`, so the senses never pick a player and
## it fights soldiers instead, and follows whoever spawned it. Same file, two catalogue rows.
##
## [b]It dies.[/b] Health from the catalogue; shots from players and from other NPCs land
## through [method take_damage]; at zero it drops its weapon as a pickup and is removed.

const PlaylotWeaponDef := preload("../weapons/playlot_weapon_def.gd")
const PlaylotZee := preload("../playlot_zee.gd")
const SoldierBrain := preload("soldier_brain.gd")
const NpcHands := preload("npc_hands.gd")

## Seconds a dropped weapon lies before it is cleaned up.
const DROP_LIFETIME := 45.0

## Set by [PlaylotZee.arm] — the rig in this NPC's hands, or null.
var zee_rig: Node = null

## The hand a world model hangs from on a client. See `npc_hands.gd`.
var zee_world: Node3D = null

## The game's weapon id in its hands (`zee:smg`), or empty.
var weapon_id: StringName = &""

var health: float = 100.0
var max_health: float = 100.0

var brain: SoldierBrain = null

var _hands: Node3D = null
var _held_trigger: bool = false
var _dead: bool = false

## The rig [method _drive_weapon] last resolved (for [member _resolved_for]) and its arsenal, resolved again only when the
## rig in hand changes; the tick calls it through gs-weapon's typed [GSWeaponRig] (API 75), never by name.
## [member _named_rig] is a rig from a zee older than API 18, driven by name through [method PlaylotZee.simulate].
var _drive_rig: GSWeaponRig = null
var _named_rig: Node = null
var _resolved_for: Node = null
var _arsenal: GSWeaponArsenal = null

## The command handed to the rig, reused every tick. The rig keeps its own copy of the last one, never this object.
var _command := GSWeaponCommand.new()
## The weapon context [method _fresh_context] hands out, made on the first armed tick.
var _ctx: GSWeaponContext = null


func _entity_ready() -> void:
	max_health = tune(&"health", 100.0)
	health = max_health

	# Upright, always. A box that a shove tips over lies on its side shooting the floor,
	# and turning is the brain's job through `face`, which writes the basis directly.
	axis_lock_angular_x = true
	axis_lock_angular_z = true

	npc.def.meta = def.meta.duplicate(true) if def != null else {}
	npc.def.max_health = max_health
	npc.health = max_health

	_hands = NpcHands.new()
	_hands.name = "Hands"
	add_child(_hands)
	_hands.position = Vector3(0.35, 0.25, -0.35)

	var chosen: StringName = game.npc_weapon_for(instance.owner_id if instance != null else &"", StringName(tune_string(&"weapon", "")))
	var _armed := arm_with(chosen)

	var made := SoldierBrain.new()
	made.body = self

	var preset := tune_string(&"skill", "normal")
	made.character = GSNpcAiCharacter.preset(preset)
	# One squad per player AND per side. Per player, so two players' armies do not share
	# slots; per side, because a player who spawns soldiers and rebels has spawned two
	# armies, not one — and the first version put both in one squad, so each side's
	# fire-lane check found a squadmate standing in the lane (its own target) and nobody
	# ever fired. Found by a probe printing every gate: seen, reacted, facing, and silent.
	made.squad_name = StringName("npc:%s:%s" % [
		String(instance.owner_id if instance != null else &""), tune_string(&"faction", "hostile"),
	])
	brain = made
	brain.bind(npc, game.npc_world)

	game.register_armed_npc(self)


## Puts [param id] in its hands, or empties them for an empty id. Refuses a weapon an NPC
## cannot use. What the tool gun's NPC-weapon mode calls.
func arm_with(id: StringName) -> GSResult:
	if id == &"" or id == &"none":
		PlaylotZee.disarm(self)
		weapon_id = &""
		return GSResult.success(&"")

	var def: PlaylotWeaponDef = game.weapon_def(id) if game != null else null

	if def == null or not PlaylotZee.npc_can_use(def):
		return GSResult.fail(GSError.CODE_INVALID, "An NPC cannot use that.", String(id))

	var rig := PlaylotZee.arm(self, def, PlaylotZee.ROLE_SERVER, true, game.tick_rate, game.current_tick(), null, game.ads_rules)

	if rig == null:
		return GSResult.fail(GSError.CODE_STATE, "That weapon could not be armed.")

	weapon_id = id
	PlaylotZee.top_up(rig)
	return GSResult.success(id)


func is_armed() -> bool:
	return zee_rig != null and is_instance_valid(zee_rig)


func holds_melee() -> bool:
	return game != null and game.tick_native().soldier_holds_melee(self)


## Where its shots start: the hands, which are where its weapon is drawn.
func muzzle() -> Vector3:
	return _hands.global_position if _hands != null else global_position + Vector3.UP * 0.4


# --- The tick -------------------------------------------------------------------

## gs-sim answers this for every armed NPC at once, and calls it only on a class that overrides it.
func row_to_sense(now: float, at_tick: int) -> GSNpcInstance:
	return game.tick_native().soldier_row(self, now, at_tick) if game != null else null


## The tick and the trigger are gs-sim's: a soldier with the stock one is ticked without this call, which is here for a
## subclass that calls it. gs-sim calls each method of this file that a subclass overrides.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().soldier_tick(self, delta)


## Whether a tick with no button down and nothing under way takes the rig's own idle tick (no
## context, no wall probe) instead of a built context. Off only to compare the two in a test.
static var idle_rig_ticks: bool = true

## Weapon ticks this soldier has handed to the rig's idle tick (a count for tests and `describe`).
var idle_ticks: int = 0


## Resolves [member _drive_rig] and [member _arsenal] again when [member zee_rig] is not the rig they were resolved for.
func _refresh_rig() -> void:
	if zee_rig == _resolved_for and (_resolved_for == null or is_instance_valid(_resolved_for)):
		return
	_resolved_for = zee_rig if is_armed() else null
	var live := _resolved_for if PlaylotZee.is_rig(_resolved_for) else null
	_drive_rig = live as GSWeaponRig
	_named_rig = live if _drive_rig == null else null
	_arsenal = PlaylotZee.arsenal_of(live)


func _drive_weapon() -> void:
	if game != null:
		game.tick_native().drive_weapon(self)


## This soldier's one weapon context, set back to a new one's values: a context per armed tick was an allocation per soldier per
## tick, and no weapon keeps the context past the tick it is handed in.
func _fresh_context() -> GSWeaponContext:
	if _ctx == null:
		_ctx = GSWeaponContext.new()
	return game.tick_native().soldier_context(_ctx) as GSWeaponContext


# --- Being hurt -----------------------------------------------------------------

## Damage from a shot, a blow or anything else. [param by] is a candidate id — a player
## (`u3`) or an armed NPC — and becomes what this NPC is angry with.
func take_damage(amount: float, by: StringName = &"") -> void:
	if _dead or amount <= 0.0:
		return

	var taken := minf(amount, maxf(health, 0.0))
	health -= amount

	# The shooter's hit marker and number, when the shooter is a player (the game decides).
	# Above the middle of the body, where a number reads, rather than wherever the pellet went.
	if game != null and is_inside_tree():
		game.confirm_hit(by, GSSimPlaylotGame.hit_victim_id(GSEntity.KIND_NPC, game.npc_entity_id(self)),
			taken, global_position + Vector3.UP * 1.4, health <= 0.0)

	if brain != null:
		brain.damaged(amount, by)

	if health <= 0.0:
		_die(by)


func _die(by: StringName) -> void:
	_dead = true

	GSLog.debug("playlot.npc", "an armed NPC died", {
		"npc": String(def.id) if def != null else "?", "by": String(by),
	})

	if weapon_id != &"" and game != null:
		game.drop_weapon(weapon_id, global_position + Vector3.UP * 0.5, DROP_LIFETIME)

	if brain != null:
		brain.died(by)

	# How the body falls on every screen; the bridge sends it with the PROP_GONE.
	var _fall: GSPlayerDeath = game.decide_npc_death(self, by)
	game.props.remove(instance.instance_id, &"killed")


func _exit_tree() -> void:
	if game != null:
		game.unregister_armed_npc(self)

	if brain != null:
		brain.unbind()
		brain = null


func describe() -> Dictionary:
	var out := super.describe()
	out["health"] = "%.0f/%.0f" % [health, max_health]
	out["weapon"] = String(weapon_id) if weapon_id != &"" else "-"

	if brain != null:
		out["brain"] = brain.describe()

	return out


func _senses_now() -> float:
	return game.npc_world.now()
