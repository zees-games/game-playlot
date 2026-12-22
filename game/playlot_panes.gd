extends "playlot_noclip.gd"

## Breakable map boxes (panes): damage, breaking, the shards and the impacts that break them.
## A layer of the playlot node between the noclip and tick layers.


## Damage to [param node] if it is a breakable map box; true when it was one. The one door
## shots, blasts and impacts all come through, as `hurt_prop` is for props.
func hurt_pane(node: Node, amount: float, by: StringName) -> bool:
	if not authoritative or not panes_break or node == null or not node.has_meta(&"pg_box"):
		return false
	var index := int(node.get_meta(&"pg_box"))
	var hit := GSPropPanes.damage(panes, index, amount)
	if hit.is_empty():
		return false
	var before := float(hit["before"])
	var at := GSPropPanes.bounds_of(node).get_center() if node is Node3D else Vector3.ZERO
	var broke: bool = hit["broke"]
	if broke:
		break_pane(index)
	confirm_hit(by, hit_victim_id(GSEntity.KIND_OTHER, index + 1), minf(amount, maxf(before, 0.0)), at, broke)
	return true


## A blast hurts every pane within [param radius] of [param at], less with distance.
func hurt_panes_in(at: Vector3, radius: float, amount: float, by: StringName) -> void:
	for hit: Array in GSPropPanes.blast_hits(panes, at, radius, amount):
		var _hurt := hurt_pane(hit[0], float(hit[1]), by)


## Breaks pane [param index] on this end: the box goes, and on the authority shards fly.
## A client calls it from the server's event and gets the same removal and the sound.
func break_pane(index: int) -> void:
	if not panes.has(index):
		return
	var pane: Dictionary = panes[index]
	panes.erase(index)
	broken_panes.append(index)
	var node := pane["node"] as Node3D
	var bounds := GSPropPanes.bounds_of(node) if node != null and is_instance_valid(node) else AABB()
	var material: StringName = pane["material"]
	if node != null and is_instance_valid(node):
		node.queue_free()
	if authoritative:
		_throw_shards(bounds, material)
	pane_broken.emit(index, bounds.get_center(), material)


## Debris in the pane's colour, flung outward, gone in `debris_seconds` like a broken prop's.
func _throw_shards(bounds: AABB, material: StringName) -> void:
	if props == null or config == null:
		return
	var colour := PlaylotMaterials.look(String(material), Color.WHITE)
	colour.a = 1.0
	var interval := props.limits.spawn_interval if props.limits != null else 0.0
	if props.limits != null:
		props.limits.spawn_interval = 0.0
	for shard: Dictionary in GSPropPanes.shard_plan(bounds):
		var piece := props.spawn(&"debris", &"", shard["at"])
		if piece == null:
			break
		if piece.node is PlaylotProp:
			(piece.node as PlaylotProp).set_tint(colour)
		if piece.node is RigidBody3D:
			(piece.node as RigidBody3D).linear_velocity = shard["velocity"]
		_debris_expiry[piece.instance_id] = _clock_seconds() + config.debris_seconds
	if props.limits != null:
		props.limits.spawn_interval = interval


## Fast things breaking panes: a prop thrown into one, a player running into one. Read off the velocity at the end of the LAST
## tick, because the contact has already stopped them, and only its part along the pane's normal: running ALONG a wall is not into it.
func _pane_impacts() -> void:
	if not authoritative or not panes_break or panes.is_empty():
		_pane_hits.forget()
		return
	if _pane_hits.any_fast():
		for id: StringName in players.keys():
			_pane_hits.place_walker(id, (players[id] as PlaylotPlayer).controller.state.position)
	for i in _pane_hits.sweep(panes):
		var _broke := hurt_pane(_pane_hits.hit_nodes[i], _pane_hits.hit_damage[i], &"")
	_pane_hits.begin()
	for prop: GSPropInstance in props.live_props():
		if prop.node is RigidBody3D:
			_pane_hits.note_body(prop.node as RigidBody3D)
	for id: StringName in players.keys():
		_pane_hits.note_walker(id, (players[id] as PlaylotPlayer).controller.state.velocity)


## The workbench's Match page (GSGameWorkbench), for the solo panel with no `map` command.
func workbench_maps() -> Dictionary:  # perf-lint: allow untyped_array read when the panel opens
	var ids: Array = []  # perf-lint: allow untyped_array read when the panel opens
	if maps != null and maps.catalogue != null:
		ids = maps.catalogue.maps.map(func(m: GSMapDef) -> String: return String(m.id))
	return {"maps": ids, "current": String(maps.current.id) if maps != null and maps.current != null else ""}


## Starts the change; a failed download or load is said by the map session's own signals.
func workbench_change_map(id: String) -> GSResult:
	change_map(StringName(id))
	return GSResult.success("changing to " + id)
