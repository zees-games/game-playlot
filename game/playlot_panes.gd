extends "playlot_noclip.gd"

## What the breakable map boxes (panes) look like broken, and the workbench's Match page.
## A layer of the playlot node between the noclip and tick layers.


## What a pane's shards are coloured by. `hurt_pane`, `hurt_panes_in` and `break_pane` are the native base's
## (gs-sim `playlot_port/panes.rs`); a script that extends the game may still have its own for its own calls.
var _material_looks: Dictionary = PlaylotMaterials.LOOKS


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
