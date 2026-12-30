extends "res://addons/gs_npc_ai/runtime/gs_npc_ai_brain.gd"

## How an armed sandbox NPC decides: gs-npc-ai's tactical layer, with whatever it is holding.
##
## [codeblock]
## selector (reactive)
##   flee danger
##   sequence (reactive)  has a target?
##     selector
##       sequence (reactive)  melee weapon?          -> the attack slot -> close in, swing
##       sequence (reactive)  badly hurt?            -> cover, still shooting
##       sequence (reactive)  the squad's flank role -> round its side, shooting
##       suppress                                    -> hold the range band, shooting
##   search where it probably went
##   follow the owner (a friendly one)
##   walk the owner's waypoint route
##   patrol where players go
##   hold
## [/codeblock]
##
## [b]The brain decides; the body fires.[/b] Every leaf that may shoot sets [member wants_fire]
## and an aim point; the soldier entity turns that into a held trigger on its zee rig, so
## fire rate, magazine, reload and spread are the weapon's own — a shotgun NPC fires like a
## shotgun because it IS one, and nothing here knows what a shotgun is.
##
## [b]The leaves run in gs-sim.[/b] A subclass that defines a leaf's method (the names in [method _build]) has it
## called instead, with the context.
##
## [b]Extended by PATH.[/b] A brain inside a mounted pack cannot name a `class_name`.

## Set by a leaf when every fire gate is open this tick. Read and cleared by the soldier.
var wants_fire: bool = false

## Where to aim, when [member wants_fire].
var aim_at: Vector3 = Vector3.ZERO

## The entity this brain drives. Set before bind.
var body: Node3D = null

## Whether [member body] has a weapon in its hands, and whether it is a melee one: set by the body before every think.
var armed: bool = false
var melee: bool = false

## Until when a badly hurt NPC stays in cover.
var _cover_until: float = -INF

## The waypoint being walked to, the one before it (so a dead end turns round rather than sticking), and how many have
## been chosen between.
var _wp: Node3D = null
var _wp_prev: Node3D = null
var _visited: int = 0


func _build() -> void:
	tree = GSNpcAiSelector.new(&"root", [
		_make_leaf(&"flee", &"_flee", GSNpcAiNativeLeaf.Op.FLEE, 1.3),
		GSNpcAiSequence.reactive_with(&"fight", [
			_make_leaf(&"has a target", &"_has_target", GSNpcAiNativeLeaf.Op.HAS_TARGET),
			GSNpcAiSelector.new(&"engage", [
				GSNpcAiSequence.reactive_with(&"melee", [
					_make_leaf(&"melee weapon", &"_melee_ready", GSNpcAiNativeLeaf.Op.MELEE_SLOT),
					_make_leaf(&"close in", &"_close_in", GSNpcAiNativeLeaf.Op.CLOSE_IN),
				] as Array[GSNpcAiNode]),
				GSNpcAiSequence.reactive_with(&"break off", [
					_make_leaf(&"badly hurt", &"_should_break_off", GSNpcAiNativeLeaf.Op.BADLY_HURT),
					_make_leaf(&"to cover", &"_to_cover", GSNpcAiNativeLeaf.Op.TO_COVER),
				] as Array[GSNpcAiNode]),
				GSNpcAiSequence.reactive_with(&"flank", [
					_make_leaf(&"flank role", &"_flank_ready", GSNpcAiNativeLeaf.Op.FLANK_ROLE),
					_make_leaf(&"go round", &"_flank", GSNpcAiNativeLeaf.Op.FLANK),
				] as Array[GSNpcAiNode]),
				_make_leaf(&"suppress", &"_suppress", GSNpcAiNativeLeaf.Op.SUPPRESS),
			] as Array[GSNpcAiNode]),
		] as Array[GSNpcAiNode]),
		_make_leaf(&"search", &"_search", GSNpcAiNativeLeaf.Op.SEARCH, 0.7, 0.0, 1.6),
		# A friendly NPC keeps near the player who spawned it when there is nobody to fight.
		_make_leaf(&"follow", &"_follow_owner", GSNpcAiNativeLeaf.Op.FOLLOW),
		# Ahead of the heat-map patrol and behind everything that fights: what an NPC does with nothing to do.
		_make_leaf(&"route", &"_walk_route", GSNpcAiNativeLeaf.Op.ROUTE),
		_make_leaf(&"patrol", &"_patrol", GSNpcAiNativeLeaf.Op.PATROL, 0.5, 40.0),
		_make_leaf(&"hold", &"_hold", GSNpcAiNativeLeaf.Op.HOLD),
	] as Array[GSNpcAiNode])


func _make_leaf(label: StringName, method: StringName, op: GSNpcAiNativeLeaf.Op, scale: float = 1.0, radius: float = 0.0, spacing: float = 0.0) -> GSNpcAiNativeLeaf:
	return GSNpcAiNativeLeaf.new(label, op, scale, radius, spacing, GSNpcAiNativeLeaf.hook_of(self, method))
