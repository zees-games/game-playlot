extends Node

const Playlot := preload("playlot.gd")
const PlaylotArena := preload("playlot_arena.gd")
const PlaylotPlayer := preload("playlot_player.gd")

## Down rather than dead, and the five seconds somebody spends picking you up.
##
## [b]The wave mode is the only co-operative thing in this family, and this is what makes
## it one.[/b] Until now a player killed by a wave respawned on a timer, which means the
## other players carried on shooting and nothing about the wave was harder for having
## dropped somebody. The co-operative survival shooters' answer is the one every
## co-operative shooter since has copied: at zero health you go **down** rather than
## dying, you bleed out over ninety
## seconds, and picking you up costs somebody five seconds of not shooting.
##
## [b]Only while the waves are on.[/b] A sandbox where nobody dies is a very confusing
## bug, and the arena is a deathmatch where being revived by the person who shot you
## would be nonsense. `pg_waves` is what turns it on, which is the same cvar that put
## something in the map to be killed by.

const CHANNEL := "playlot.downs"

## Somebody went down. The module tells the clients.
signal went_down(player_id: StringName, incaps: int)

## Somebody is being picked up.
signal reviving(player_id: StringName, by: StringName, fraction: float)

## …and is back up.
signal revived(player_id: StringName, by: StringName, health: float)

## …or did not make it.
signal died(player_id: StringName, reason: StringName)

var game: Playlot = null

## The arena, when the module has built one. See [PlaylotSpectate.arena].
var arena: PlaylotArena = null

var effects: GSEffectManager = null

static var _crowd: RefCounted = GSNativeHooks.make(&"GSSimPlaylotCrowd", "nobody is drawn or held downed")

## Whether being downed happens at all.
var enabled: bool = false

var _reviving: Dictionary = {}


func setup(p_game: Playlot) -> GSResult:
	game = p_game

	effects = GSEffectManager.new()
	effects.name = "Effects"
	effects.authoritative = game.authoritative
	effects.rules = _rules()
	effects.position_fn = _position_of
	# No sides in a sandbox, so anybody may pick anybody up — which is what a
	# co-operative mode means and is worth saying rather than leaving to a default.
	effects.allies_fn = func(_a: int, _b: int) -> bool: return true
	add_child(effects)

	var res := effects.setup(table(game.tick_rate))
	if not res.ok:
		return res.wrap("playlot downs")

	effects.downed.connect(func(entity: int, incaps: int) -> void:
		went_down.emit(_player_of(entity), incaps))
	effects.revived.connect(func(entity: int, by: int, health: float) -> void:
		revived.emit(_player_of(entity), _player_of(by), health))
	effects.died.connect(func(entity: int, reason: StringName) -> void:
		died.emit(_player_of(entity), reason))
	effects.damaged.connect(_on_damaged)

	return GSResult.success(null)


func _rules() -> GSEffectRules:
	var rules := GSEffectRules.new()
	rules.downed_enabled = true
	rules.downed_health = 300.0
	# 300 over about ninety seconds at this game's rate, which is the genre's number
	# rather than a round one: it is long enough that a rescue is worth attempting and
	# short enough that it is a decision.
	rules.downed_bleed_per_tick = 300.0 / (90.0 * float(game.tick_rate))
	rules.downed_revive_ticks = 5 * game.tick_rate
	rules.downed_revive_health = 30.0
	rules.downed_revive_radius = 2.0
	rules.downed_revive_scales = false
	rules.downed_max_incaps = 2
	rules.downed_defib_health = 0.0
	return rules


## The effects a downed player carries. One, and it does the whole job.
static func table(rate: int) -> Array[GSEffectDef]:
	var down := GSEffectDef.make(&"pg_downed", 0)
	down.display_name = "Incapacitated"
	down.label = "DOWN"
	down.tags = PackedStringArray(["debuff"])
	down.no_attack = true
	down.no_move = true
	down.no_capture = true
	down.clear_on_death = true
	var _unused := rate
	return [down]


func set_enabled(on: bool) -> void:
	if enabled == on:
		return
	enabled = on
	if not on:
		# Everybody back on their feet. Leaving somebody down while the mode that can
		# revive them is switched off is leaving them down for ever.
		for id: Variant in game.players.keys():
			effects.stand_up(_entity_of(StringName(id)), true)
		_reviving.clear()
	GSLog.info(CHANNEL, "downs are %s" % ("on" if on else "off"))


func is_down(player_id: StringName) -> bool:
	return enabled and effects != null and effects.is_down(_entity_of(player_id))


func state_of(player_id: StringName) -> GSDowned:
	return effects.downed_state(_entity_of(player_id)) if effects != null else null


## Somebody reached zero health. Answers "down" or "dead".
##
## [b]One place decides, and that is the point of routing through here.[/b] A game that
## asks "are we in a mode with incapacitation" at every damage site has as many copies of
## the rule as it has damage sites, and the copies drift.
func report_zero_health(player_id: StringName) -> StringName:
	if not enabled or effects == null:
		return &"dead"
	var res := effects.report_zero_health(_entity_of(player_id), game.current_tick())
	return StringName(str(res.value_or("dead")))


## Start picking somebody up. What holding the use key on a downed player does.
func begin_revive(player_id: StringName, by: StringName) -> GSResult:
	if not enabled or effects == null:
		return GSResult.fail(GSError.CODE_STATE, "Nobody goes down here.")

	# **Both have to be real players.** gs-effects tests the distance between two
	# positions, and `_position_of` answers with a sentinel far away for somebody it
	# does not know — so two unknown ids are at the SAME sentinel, zero apart, and
	# every distance check between them passes. A rescuer who does not exist then
	# revives a casualty who does not exist, and the only symptom is that a player who
	# should have bled out is standing up.
	if not game.players.has(player_id):
		return GSResult.fail(
			GSError.CODE_INVALID, "There is no player '%s' here." % player_id
		)
	if not game.players.has(by):
		return GSResult.fail(
			GSError.CODE_INVALID, "There is no player '%s' here." % by
		)

	return effects.begin_revive(_entity_of(player_id), _entity_of(by))


func cancel_revive(player_id: StringName) -> void:
	if effects != null:
		effects.cancel_revive(_entity_of(player_id))


func stand_up(player_id: StringName, reset_incaps: bool = false) -> void:
	if effects != null:
		effects.stand_up(_entity_of(player_id), reset_incaps)


func tick(_delta: float) -> void:
	if effects == null:
		return

	effects.advance(game.current_tick())

	# Who is down, on every player, so it reaches the drawing: `PlaylotPlayerNet`
	# replicates it and the figure crawls. Every tick rather than at each transition, so a
	# revive, a bleed-out, a stand-up and the mode switched off all clear it the same way.
	# One native call for the whole table; it names the ones on the ground.
	if _crowd == null:
		return
	var on_the_ground: Array[StringName] = _crowd.mark_downed(
		game.players, effects if enabled else null, game.entity_table
	)

	# A downed player cannot move, and the enforcement is here rather than in the
	# controller because the controller is predicted on a client and this is not:
	# a client that decided for itself when it was incapacitated is a client that
	# decided it was not.
	for player_id in on_the_ground:
		var player: PlaylotPlayer = game.players[player_id]
		if player == null or player.controller == null:
			continue
		player.controller.state.velocity = Vector3.ZERO

		var state := state_of(player_id)
		if state != null and state.state == GSDowned.State.REVIVING:
			reviving.emit(
				player_id, _player_of(state.reviver), state.revive_fraction(effects.rules)
			)


func _position_of(entity: int) -> Vector3:
	var player: PlaylotPlayer = game.players.get(_player_of(entity), null)
	if player == null or player.controller == null:
		return Vector3(1e9, 1e9, 1e9)
	return player.controller.state.position


func _on_damaged(entity: int, amount: float, _type: StringName, _source: int) -> void:
	if arena == null:
		return
	var health := arena.health_of(_player_of(entity))
	if health == null:
		return
	var _took := health.heal(-amount)


## A player's entity id. One answer, whatever else is switched on.
##
## [b]This used to have two answers and knew it.[/b] The arena layer minted the ids,
## the waves mode can be on without it, so the fallback here was
## `abs(String(player_id).hash())` — and the comment that stood in this spot said
## exactly what that costs: "answering differently in the two is how a player who is
## down in one system is up in the other." It was worse than a second spelling, because
## a hash is not an allocation: two names can collide, and the number it produces is
## stable, plausible, and not the one the health and the kill feed use.
##
## [member Playlot.entities] opens a player's entity when they JOIN, before any
## layer exists to want one, so there is nothing left to fall back to.
func _entity_of(player_id: StringName) -> int:
	return game.entity_table.id_for_key(player_id) if game != null else 0


## The other direction, and it used to be a scan that re-hashed every player.
func _player_of(entity: int) -> StringName:
	return game.entity_table.key_for_id(entity) if game != null else &""


func on_player_removed(player_id: StringName) -> void:
	if effects != null:
		effects.forget(_entity_of(player_id))


func describe() -> Dictionary:
	return {"enabled": enabled, "effects": effects.describe() if effects != null else {}}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("downs        %s" % ("on" if enabled else "off"))
	if effects != null and enabled:
		out.append_array(effects.describe_lines())
	return out
