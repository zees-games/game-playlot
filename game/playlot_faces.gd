extends RefCounted
## Every player drawn for a frame, by gs-sim's GSSimPlaylotFaces: facing, motion, the hold, the pose, and the beacons.

const NATIVE := &"GSSimPlaylotFaces"

static var _native: RefCounted = null
static var _missing := false


## Poses [param players] (id to PlaylotPlayer) as they are now. Returns how many bodies are shown. A player whose class
## overrides `face_body` is posed by it, unless [param stock]: the stock method itself is asking.
static func present(players: Dictionary, stock := false) -> int:  # perf-lint: allow untyped_array the game's own table, one a frame
	if not _ready_for():
		return 0
	var posed: Array = _native.call(&"present", players, stock)  # perf-lint: allow dynamic_call one a frame, for every player
	GSHumanoidFigureBatch.animate_all(posed[1], posed[2], posed[3])
	return posed[0]


## Advances every beacon. Returns where a ripple started. [param eyes] is the player whose eyes the camera is behind, or
## null; [param stock] as for [method present], for `present_beacon`.
static func beacons(players: Dictionary, eyes: Node, delta: float, stock := false) -> PackedVector3Array:  # perf-lint: allow untyped_array the game's own table, one a frame
	if not _ready_for():
		return PackedVector3Array()
	return _native.call(&"beacons", players, eyes, delta, stock)  # perf-lint: allow dynamic_call one a frame, for every player


static func _ready_for() -> bool:
	if _native == null and not _missing:
		if ClassDB.class_exists(NATIVE):
			_native = ClassDB.instantiate(NATIVE)
		else:
			_missing = true
			push_error("Playlot draws its players in gs-sim, and this build has no %s." % NATIVE)
	return _native != null
