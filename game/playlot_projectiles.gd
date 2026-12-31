extends GSSimPlaylotProjectiles

const PlaylotPlayer := preload("playlot_player.gd")
const PlaylotGrenades := preload("playlot_grenades.gd")
const PlaylotZee := preload("playlot_zee.gd")
# The native half makes these by name.
const Grenade := preload("res://addons/gs_weapon/grenade/gs_grenade.gd")
const WeaponSpawn := preload("res://addons/gs_weapon/core/gs_weapon_spawn.gd")
const WeaponDef := preload("res://addons/gs_weapon/core/gs_weapon_def.gd")
const WeaponBallistics := preload("res://addons/gs_weapon/tuning/gs_weapon_ballistics.gd")

## Grenades and rockets in flight in the sandbox, and what happens where they go off.
##
## [b]This exists because the game used to drop them.[/b] A zee weapon's outcome carries
## its shots and its [GSWeaponSpawn]s. The game resolved the shots and ignored the spawns,
## so a thrown frag left the hand, cost a grenade and never existed. gs-weapon returns a
## spawn because a projectile is an entity with a lifetime, and something has to fly it.
## game-fatal-contact's `fc_projectiles.gd` is the same job against that game's analytic map.
## This one is written separately, as the family's rule says, because the sandbox's world
## is Godot physics: crates, welds and whatever somebody built. A grenade has to bounce off
## those as well as the floor.
##
## [b]A fused grenade is fc_weapons' [GSGrenade], and every blast is its [GSGrenadeBlast].[/b]
## This layer only supplies the world: the swept ray, the thrower's grace, what a crate does
## to a stuck grenade, and who stands in the splash. Bounce, stick and fuse are the addon's,
## tuned by `sv_grenade_*`.
##
## [b]It flies on the simulation tick, swept with a ray each tick.[/b] A rocket at 40 m/s
## moves 31 cm a tick at 128 Hz, and a plank is thinner than that. A point test would let
## it through about one time in three.
##
## [b]Only the authority decides anything.[/b] The server (or an offline game) detonates,
## hurts and shoves. A connected client is told about each launch and flies its own copy so
## it can draw the arc, and its copy never goes off on its own: the client's physics world
## holds interpolated mirrors of the props, which are not where the server's are, so a
## client deciding its own detonation would put the blast somewhere the server did not.
## It goes off when the server's DETONATE says where.
##
## [b]NPCs flee it while it is live.[/b] Every few ticks each projectile is a DANGER on
## every sound board it was given, reaching as far as its splash plus a margin. That is
## what gs-npc-ai's `flee_danger` acts on: soldiers and wave NPCs get out from under a
## grenade, and they hear the bang as a COMBAT sound.
##
## [b]Everything a projectile does is native[/b] (`GSSimPlaylotProjectiles`, gs-sim's
## `playlot_port/flight.rs` and `blasts.rs`): the launch, the flight, the blast, who it hurts,
## the flash. This script is the settings, the signals and what a server prints.


## Whether this end decides detonations: the server, or an offline game.
var authority: bool = true

## The game: for players, arena damage and the NPC clock. Set by [Playlot].
var game: Node = null

## The sound boards a live projectile is a danger on and a blast is heard on, each with
## the clock it keeps: `[board, now_fn]`. Each with its own because the armed NPCs' board
## is on the NPC world's clock and the waves' is on their spawner's, and a sound stamped in
## the wrong clock is one that expired before it was made or never does.
var _boards: Array = []

## Where the `sticks` rule is read from, by the spawn's id. Null leaves every fused spawn a
## bouncer.
var catalogue: GSWeaponCatalogue = null

## `sv_grenade_*`: bounce, friction and how long smoke, fire and a flash last.
var rules := GSGrenadeRules.new()

## What a utility grenade leaves behind: smoke, fire and blindness. Built with this layer.
var effects: PlaylotGrenades = null

## A smoke cloud, a fire or a blind to draw, as [method AwGrenadeFx.show] reads it: from this
## end's own blast offline, from the server's word on a client. A dedicated server has no listener.
signal utility(info: Dictionary)

var _gravity: float = 9.8

## `cl_fx_pool`: detonation flashes reuse pooled spheres. False is the old path, a mesh,
## a material and a node built per blast and freed after. Set by [PlaylotPresentation].
static var fx_pool := true

## A projectile left a weapon. What the server tells clients about.
signal launched(flying: GSSimPlaylotFlying)

## One went off at [param at]. On a client, when the server said so.
signal detonated(serial: int, at: Vector3, radius: float)


func _init() -> void:
	name = "Projectiles"
	effects = PlaylotGrenades.new()
	effects.bind(self)
	effects.effect.connect(utility.emit)
	add_child(effects)
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))


## Makes every live projectile a danger on [param board], and every blast heard on it.
## [param now_fn] is `func() -> float`, the clock that board keeps.
func add_board(board: GSNpcAiSounds, now_fn: Callable) -> void:
	if board != null:
		_boards.append([board, now_fn])


## Takes every spawn in [param outcome], thrown by [param owner_id] from [param owner_body].
## Returns how many it launched. Does nothing on a client: a client is told.
func accept(outcome: GSWeaponOutcome, owner_id: StringName, owner_body: Node = null) -> int:
	if not authority or outcome == null:
		return 0

	var rid := RID()

	if owner_body is CollisionObject3D:
		rid = (owner_body as CollisionObject3D).get_rid()

	return launch_all(outcome.spawns, owner_id, rid)


func describe() -> Dictionary:
	return {"live": live_count(), "resting": resting_count(), "authority": authority}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray([
		"projectiles: %d live, %d resting (%s)" % [d["live"], d["resting"], "authority" if authority else "mirror"]
	])
