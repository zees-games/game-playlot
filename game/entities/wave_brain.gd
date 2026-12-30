extends "res://addons/gs_npc_ai/runtime/gs_npc_ai_brain.gd"

## What a director-released NPC does: come at the players, and back off when it loses them.
##
## [b]Extended by PATH, like every brain.[/b] A brain is named by
## [member GSNpcDef.brain_script_path] and a mounted gs-cloud pack's `class_name` globals
## are not registered in the host — so a brain that named a class could only ever ship
## inside a build.
##
## [b]A tree here, and a machine in `npc_hunter.gd`, and the difference is the point.[/b]
## gs-npc-ai ships both and says which is which: a machine holds what an NPC *is* and a
## tree decides what it *does* within that. A wave NPC has one job — reach the players —
## and what varies is which of three ways it is currently doing it, in priority order. That
## is a selector, and writing it as a machine would be three states whose transitions are
## all "if the higher-priority one is unavailable".
##
## The trap this file exists to stay out of: **a guard behind a plain sequence is asked
## exactly once.** The sequence resumes at the running action and never re-checks the
## condition, so an NPC chases a target it no longer has. `reactive_with` is the idiom and
## it is used here for exactly that reason.

## How fast, in metres a second. From the definition, so a catalogue tunes it.
var speed: float = 4.6


func _build() -> void:
	if npc != null and npc.def != null:
		speed = float(npc.def.meta.get("speed", speed))

	# The leaves run in gs-sim; a subclass that defines a leaf's method has it called instead.
	tree = GSNpcAiSelector.new(&"root", [
		# Reactive: a plain sequence would ask the guard once and chase nobody.
		GSNpcAiSequence.reactive_with(&"chase", [
			# Seen AND reacted to, or no player could ever surprise one.
			_make_leaf(&"sees", &"_sees", GSNpcAiNativeLeaf.Op.SEES),
			GSNpcAiSelector.new(&"engage", [
				# Three on a player at a time; the rest ring round to the side they do not face.
				GSNpcAiSequence.reactive_with(&"attack", [
					_make_leaf(&"has a slot", &"_has_slot", GSNpcAiNativeLeaf.Op.ATTACK_SLOT),
					# Spread, or a converging wave climbs itself and stops dead.
					_make_leaf(&"advance", &"_advance", GSNpcAiNativeLeaf.Op.ADVANCE, 1.0, 0.0, 1.8),
				] as Array[GSNpcAiNode]),
				_make_leaf(&"surround", &"_surround", GSNpcAiNativeLeaf.Op.SURROUND, 0.8, 4.0, 1.8),
			] as Array[GSNpcAiNode]),
		] as Array[GSNpcAiNode]),
		# Go to where they were and look round, then give up.
		GSNpcAiSequence.reactive_with(&"search", [
			_make_leaf(&"remembers", &"_remembers", GSNpcAiNativeLeaf.Op.REMEMBERS),
			_make_leaf(&"look", &"_search", GSNpcAiNativeLeaf.Op.SEARCH, 0.8, 0.0, 1.8),
		] as Array[GSNpcAiNode]),
		# Where players actually go on this map, for the NPCs with the tactics to know it.
		_make_leaf(&"patrol", &"_patrol", GSNpcAiNativeLeaf.Op.PATROL, 0.5, 40.0),
		_make_leaf(&"wander", &"_wander", GSNpcAiNativeLeaf.Op.WANDER, 0.4, 6.0),
	] as Array[GSNpcAiNode])


func _make_leaf(label: StringName, method: StringName, op: GSNpcAiNativeLeaf.Op, scale: float = 1.0, radius: float = 0.0, spacing: float = 0.0) -> GSNpcAiNativeLeaf:
	return GSNpcAiNativeLeaf.new(label, op, scale, radius, spacing, GSNpcAiNativeLeaf.hook_of(self, method))
