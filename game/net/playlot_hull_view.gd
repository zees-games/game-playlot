extends GSSimPlaylotHullView

const PlaylotNetCommand := preload("playlot_net_command.gd")
const PlaylotPlayers := preload("../playlot_players_native.gd")

## Where every other player stood on a mover's screen, for lag-compensated hulls (`mp_solidplayers_unlag`): this game's half of [GSPlayerHullView]. The addon owns the ring, the resolve rule and the fill maths; this class only says where Playlot keeps things.
## A command carries `view_lag_q`, `view_back` and `view_span` ([PlaylotNetCommand]), the behaviour keeps the last heard ([PlaylotPlayerNet]), the server records feet after each tick, the client answers from the interpolator. The hulls are the players' own bodies ([GSPlayerBodyRules.apply_hull] adds the capsule), so `game.players` is the body table.

var view := GSPlayerHullView.new()

var _game: Object = null
var _bridge: Object = null
var _wire_var: Object = null


static func session_of(id: Variant) -> int:
	return String(id).trim_prefix("u").to_int()


func _init(game: Object, bridge: Object, is_server: bool) -> void:
	_game = game
	_bridge = bridge
	view.is_server = is_server
	view.snap_fn = _snap
	view.view_fn = _sent
	view.client_fn = _drawn
