extends GSSimPlaylotShotSoundNode

## One gs-audio layered shot (zee's [ZeeShotLayers]) for every rig this client arms, handed to each rig's
## [ZeeShotFx] as its `shot_sound`. Left to itself every ZeeShotFx builds its own on its first shot: a manager,
## an enclosure, a player and 13 stock shots, ~30 ms and ~30 nodes on the first shot of every weapon picked.

const PlaylotZee := preload("../playlot_zee.gd")

## The bus the room tail is sent to, as [member ZeeShotFx.bus].
var bus: StringName = &"Master"

## Shots this played, for a suite.
var played: int = 0

var _layers: Node = null
## False once the layers could not be built: every rig then plays its own sound, as without this node.
var _usable := true
## The room is measured once a shot has been heard, as ZeeShotFx measured it, so an unarmed client pays nothing.
var _heard := false


## Builds the layers now, under the loading cover; otherwise the first shot does. True when they are ready.
func warm() -> bool:
	if _layers != null:
		return bool(_layers.call(&"is_ready"))
	if not _usable or not PlaylotZee.Art.shot_layers_available():
		_usable = false
		return false
	_layers = PlaylotZee.Art.new_shot_layers()
	if _layers == null:
		_usable = false
		return false
	_layers.name = "ShotLayers"
	add_child(_layers)
	if not bool(_layers.call(&"setup", bus)):
		_usable = false
		return false
	return true


func is_ready() -> bool:
	return _layers != null and bool(_layers.call(&"is_ready"))


## Gives [param fx] (a ZeeShotFx) this node's layered shot in place of one of its own.
func attach(fx: Object) -> void:
	if fx != null and _usable and is_inside_tree():
		fx.set(&"shot_sound", play_shot.bind(fx))
