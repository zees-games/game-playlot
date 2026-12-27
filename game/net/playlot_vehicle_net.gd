extends "playlot_prop_net.gd"

## What a vehicle replicates, through [GSVehicleNetSync].
##
## [b]The first time that class has ever crossed a wire.[/b] gs-vehicle's own suite
## round-trips its quantisers in one process, which proves the encoders are inverses and
## proves nothing about whether the properties it names can be declared to gs-net at
## all — the family's own "produced correctly and consumed by nothing", one layer down.
##
## [b]It extends [PlaylotPropNet] rather than sitting beside it.[/b] A vehicle IS a
## prop here, so the bridge keeps one table of replicated bodies and one `pull` loop; a
## second parallel table is a second thing that can disagree about which of them exists.
## What is overridden is all three halves that differ: what is declared, what is copied
## out of the authority, and what is drawn on the mirror.
##
## [b]Nothing here is predicted, and that is gs-vehicle's decision rather than this
## game's shortcut.[/b] A vehicle is a rigid body with a contact solver under it, so two
## machines diverge in a second or two; a predicted vehicle is a corrected vehicle, and a
## correction on something a player is steering reads far worse than latency does. The
## driver's own throttle therefore goes round trip. What is honest is interpolation, and
## every positional spec asks for it.

## The instance, on the authority only. Null on a client, where a vehicle is a body being
## drawn where the server says it is and nothing more.
var vehicle: GSVehicleInstance = null

# The replicated properties, named by GSVehicleNetSync. Declared here because GDScript
# has no dynamic properties: `specs()` says what to send, and these are what it sends.
var net_x: float = 0.0
var net_y: float = 0.0
var net_z: float = 0.0
var net_orientation: Quaternion = Quaternion.IDENTITY
var net_speed: int = 0
var net_steering: int = 0
var net_health: int = 100
var net_occupancy: int = 0


## Declared from the addon's own table, exactly as [PlaylotPlayerNet] is.
##
## [b]The type is resolved from a STRING, and that is the whole reason the table is
## written the way it is.[/b] `GSVehicleNetSync` never mentions a gs-net `class_name`,
## because a script naming a class the project does not have fails to parse and takes
## every script that references it down with it — so a game without gs-net could still
## use gs-vehicle. Resolving `GSNetVar.Type[spec.type]` is the game's half of that
## bargain and it can only be done here.
func _register_net_vars() -> void:
	_mirrored_as(&"wheeled", "playlot_vehicle_net.gd")

	for spec in GSVehicleNetSync.specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()


## `GSSimBodyMirror`: reads every body into its behaviour before a snapshot and draws a client's from it. Null
## without a gs-sim that has it.
static var _mirror: Object = null


static func mirror() -> Object:
	if _mirror == null and ClassDB.class_exists(&"GSSimBodyMirror"):
		_mirror = ClassDB.instantiate(&"GSSimBodyMirror")

	return _mirror


## Names what gs-sim does for this script: where the body is and how it is drawn. A script that extends it keeps its own `pull` and `_draw`.
func _mirrored_as(shape: StringName, stock: String) -> void:
	var native := mirror()

	if native != null:
		native.call(&"bind", self, stock, shape)  # perf-lint: allow dynamic_call once per body


## Reads one body now, for its announcement; the bridge reads all of them every tick.
static func pull_now(behaviour: GSNetBehaviour) -> void:
	var native := mirror()

	if native != null:
		native.call(&"pull", behaviour)  # perf-lint: allow dynamic_call once per spawn
