extends RefCounted

## fc-weapons' guns in the sandbox are drawn only on zee-gs-weapons' rigs, so a server names just fc-weapons' early group for its clients
## ([method join_groups]) and a player who has zee fetches the rest here, after the game has started. Everybody else was sent 430 MB nothing drew.

const CHANNEL := "playlot.late_art"
const PlaylotZee := preload("playlot_zee.gd")
const DIR := "fc_weapons"
## What a client has to have before it can play: the frag anyone can throw. The same as web_early_groups.json.
const EARLY: Array[String] = ["weapon-frag"]


## The download groups the module tells joining clients about.
static func join_groups() -> Dictionary[String, Array]:
	return {DIR: EARLY}  # perf-lint: allow alloc once, as a server starts


## Whether an overlay built from [param plan] left out art that zee, when [param has_zee], would draw.
static func needed(plan: Dictionary, has_zee: bool) -> bool:  # perf-lint: allow untyped_array the overlay's saved JSON plan
	var held: Variant = plan.get("groups")
	var addons: Variant = plan.get("addons")
	return has_zee and addons is Dictionary and (addons as Dictionary).has(DIR) \
			and held is Array and not (held as Array).is_empty() and not (held as Array).has(GSCloudFile.ALL_GROUPS)


## Fetches and mounts the rest once [param gate] is open. Nothing to do without zee, on a whole overlay, or when the shell is already at it.
static func top_up(gate: GSLoadGate) -> void:
	var plan := GSCloudAddonSet.read_plan()
	if not GSCloudAddonSet.mounted_this_boot(plan) or not needed(plan, PlaylotZee.available()) or GSCloudAddonSet.late_pending():
		return
	var cloud := GSRegistry.get_service(GSCloudClient.SERVICE) as GSCloudClient
	if cloud == null:
		return
	# Said before the first gun is drawn: a view that finds its model missing then tries again when this clears.
	GSCloudAddonSet.mark_late_pending(true)
	if gate != null and not gate.is_open():
		await gate.opened
	var addons := GSCloudAddonSet.new(cloud)
	addons.groups = PackedStringArray(plan["groups"] as Array)
	var got: GSResult = await addons.late_pack({DIR: (plan["addons"] as Dictionary)[DIR]})  # perf-lint: allow alloc once a join
	GSCloudAddonSet.mark_late_pending(false)
	if got.ok:
		GSLog.info(CHANNEL, "the rest of fc-weapons' guns are here", {"bytes": int((got.value as Dictionary).get("bytes", 0))})  # perf-lint: allow all once a join, a log line
	else:
		GSLog.warn(CHANNEL, "fc-weapons' other guns stay undrawn", {"why": str(got.error)})  # perf-lint: allow all once a join, a log line
