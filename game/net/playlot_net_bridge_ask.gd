extends "playlot_net_bridge_mid.gd"


func _connect_projectiles() -> void:
	if game.projectiles == null:
		return
	game.projectiles.launched.connect(_on_projectile_launched)
	game.projectiles.detonated.connect(_on_projectile_detonated)
	game.projectiles.effects.blinded.connect(_on_flash_blinded)


## The ordered style table, for a test that has to check how it was BUILT rather than
## what it contains — see the note in `attach`.
func style_table() -> Array[StringName]:
	return _style_ids.duplicate()


func describe() -> Dictionary:
	return {
		"server": net.is_server if net != null else false,
		"players": _behaviours.size(),
		"props": _prop_nets.size(),
		"ready_peers": _ready_peers.size(),
		"local": local_player_id,
		"tick": _tick,
		"link": link.describe() if link != null else {},
		"inventory": inventory_net.describe() if inventory_net != null else {},
	}


## What the multi-tool's spawn mode puts down, asked for by a client: the kind and the id are checked
## against what this server offers and refused out loud (a NOTICE and a warning) when either is not.
## The spawn mode's toy: what its player picked, the session addon items run for, and where builds go.
func _rig_spawn_toy(session_id: int, toy: PlaylotWeapon) -> void:
	toy.armed = _multi_pick_of.get(session_id, toy.armed)
	toy.set(&"session_id", session_id)
	var peer_id := peer_for_player(session_id)
	toy.set(&"place_build", func(build_name: String, at: Vector3, yaw: float) -> GSResult:
		build_place_requested.emit(peer_id, build_name, at, yaw)
		return GSResult.success(build_name))


