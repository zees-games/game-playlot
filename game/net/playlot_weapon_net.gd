extends GSSimPlaylotWeaponNet

## Carries the weapon layer over the link: drop events out, a joiner's snapshot, a client's events
## into the mirror, and the server's hand-over of a gun. Lives beside the bridge to keep it under
## its size gate; it reaches the bridge's send and tool calls by name.

const PlaylotEvents := preload("playlot_events.gd")
const PlaylotZee := preload("../playlot_zee.gd")
const EXTENT := PlaylotEvents.WORLD_EXTENT
const POS_BITS := 20

var _bridge: Object = null
var _watched: GSWeaponDrops = null


func attach(bridge: Object) -> void:
	_bridge = bridge


## Server, every tick: follows whichever layer the game has now.
func watch(layer: Node) -> void:
	var drops: GSWeaponDrops = layer.drops if layer != null else null
	if drops == _watched:
		return
	_watched = drops
	if drops != null:
		drops.dropped.connect(_on_dropped)
		drops.settled.connect(_on_settled)
		drops.removed.connect(_on_removed)
		layer.thrown.connect(_on_thrown)
		layer.picked.connect(_on_picked)


## Every gun lying about, at rest where it lies, for a joiner.
func send_snapshot(peer_id: int, layer: Node) -> void:
	if layer == null or layer.drops == null:
		return
	for entry: Dictionary in layer.drops.snapshot():
		_bridge._tell(peer_id, PlaylotEvents.Kind.WEAPON_DROP,
			_drop_body(entry["state"], int(entry["id"]), entry["at"], Vector3.ZERO, float(entry["life"]), bool(entry["rest"])))


## The gun left the hands: the player is on the physics gun again, as on any unequip.
func _on_thrown(player_id: StringName) -> void:
	_bridge._select_tool(_bridge.session_of(player_id), player_id, &"phys")


## Arms [param player_id] with the gun picked up, ammunition as it lay. No charge: it was free on the floor.
func _on_picked(player_id: StringName, state: Dictionary) -> void:
	var game: Object = _bridge.game
	var player: Node = game.players.get(player_id)
	var def = game.weapon_def(StringName(PlaylotZee.ID_PREFIX + String(state["id"])))
	if player == null or def == null:
		return
	var session: int = _bridge.session_of(player_id)
	_bridge._drop_toy(session)
	game.phys_gun_release(player)
	player.grav_gun.drop()
	var rig: Variant = PlaylotZee.arm(player, def, PlaylotZee.ROLE_SERVER, true, game.tick_rate, game.current_tick(), null, game.ads_rules)
	if rig == null:
		return
	rig.arsenal.apply_dropped(state)
	_bridge._tool_of[session] = def.id
	_bridge._broadcast(PlaylotEvents.Kind.WEAPON, PlaylotEvents.write_weapon(session, def.id))


static func write_settled(id: int, at: Transform3D) -> PackedByteArray:
	var w := GSNetWriter.new()
	w.write_varint(id)
	_write_pose(w, at)
	return w.to_bytes()


static func read_drop(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint(), "weapon": reader.read_string(PlaylotEvents.ID_BYTES),
		"magazine": reader.read_varint(), "reserve": reader.read_varint()}
	out["at"] = _read_pose(reader)
	out["velocity"] = reader.read_vector3_range(-64.0, 64.0, 12)
	out["seconds"] = reader.read_varint()
	out["rest"] = reader.read_bool()
	out["ok"] = reader.ok()
	return out


static func read_settled(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint(), "at": _read_pose(reader)}
	out["ok"] = reader.ok()
	return out


static func read_gone(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint()}
	out["ok"] = reader.ok()
	return out


static func _write_pose(w: GSNetWriter, at: Transform3D) -> void:
	w.write_vector3_range(at.origin, -EXTENT, EXTENT, POS_BITS)
	w.write_quaternion(at.basis.get_rotation_quaternion(), 9)


static func _read_pose(reader: GSNetReader) -> Transform3D:
	var origin := reader.read_vector3_range(-EXTENT, EXTENT, POS_BITS)
	return Transform3D(Basis(reader.read_quaternion(9)), origin)
