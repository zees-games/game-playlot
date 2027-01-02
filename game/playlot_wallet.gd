extends Node
## Keeps a signed-in player's credits as their cloud save, so they carry over to their next visit and to another server of this app. A guest starts afresh, as before.

const PlaylotShop := preload("playlot_shop.gd")
## gs-game's cloud save glue, by path: an older host build has none.
const CLOUD_SAVE_SCRIPT := "res://addons/gs_game/runtime/gs_game_cloud_save.gd"
const KEY := "credits"
const REASON := &"cloud"

var shop: PlaylotShop = null
var saver: Node = null
var _seats: Dictionary[String, GSClientSession] = {}


## Builds the wallet under [param module], or returns null when this build has no cloud saves.
static func attach(module: Node, server: GSServer, p_shop: PlaylotShop) -> Node:
	if not ResourceLoader.exists(CLOUD_SAVE_SCRIPT):
		return null
	var wallet: Node = new()
	wallet.name = "Wallet"
	module.add_child(wallet)
	var made: Node = (load(CLOUD_SAVE_SCRIPT) as GDScript).call(&"attach", wallet, server)
	if made == null:
		wallet.queue_free()
		return null
	wallet.call(&"setup", p_shop, made)
	return wallet


func setup(p_shop: PlaylotShop, p_saver: Node) -> void:
	shop = p_shop
	saver = p_saver
	saver.connect(&"loaded", _on_loaded)
	shop.economy.balance_changed.connect(_on_balance_changed)
	shop.waiting_fn = is_waiting


## Whether this player's save is being read. A guest's never is.
# hot-script: rules runs once per purchase or menu check, never per tick
func is_waiting(player_id: StringName) -> bool:
	var session: GSClientSession = _seats.get(String(player_id))
	if session == null:
		return false
	var reading: Variant = saver.get(&"_keys")  # perf-lint: allow dynamic_call once per purchase
	if not (reading is Dictionary and (reading as Dictionary).has(session.userid)):
		return false
	return not bool(saver.call(&"is_loaded", session))  # perf-lint: allow dynamic_call once per purchase


func join(player_id: StringName, session: GSClientSession) -> void:
	_seats[String(player_id)] = session
	saver.call(&"join", session)  # perf-lint: allow dynamic_call once per join


func leave(player_id: StringName, session: GSClientSession) -> void:
	_seats.erase(String(player_id))
	saver.call(&"leave", session)  # perf-lint: allow dynamic_call once per leave
	shop.on_player_removed(player_id)


## The save arrives after they were seated, so what they earned or spent meanwhile is kept on top of it.
func _on_loaded(session: GSClientSession, payload: Dictionary) -> void:  # perf-lint: allow untyped_array a decoded JSON object is untyped
	var id: Variant = _seats.find_key(session)
	if id == null:
		return
	var saved := int(payload.get(KEY, shop.economy.rules.start_money))
	var _paid := shop.award(StringName(id), saved - shop.economy.rules.start_money, REASON)
	var now := shop.balance(StringName(id))
	if now != saved:
		_store(session, now)


func _on_balance_changed(key: String, balance: int, _delta: int, reason: StringName) -> void:
	if reason != REASON and _seats.has(key):
		_store(_seats[key], balance)


## False for a guest and until the save has been read; [method _on_loaded] catches up then.
func _store(session: GSClientSession, credits: int) -> void:
	var _kept: bool = saver.call(&"save", session, {KEY: credits})  # perf-lint: allow all once per credits change
