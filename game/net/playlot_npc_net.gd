extends "playlot_prop_net.gd"

## An armed NPC: everything a prop replicates, and the weapon in its hands.
##
## [b]Which weapon, and a fire counter — the same four fields a player's weapon sends.[/b]
## A watcher's world model kicks once per snapshot in which the counter moved, which is how
## somebody else's gun is seen to fire (`ZeeWeaponNet.apply` says why a counter and not an
## event per shot). An NPC is "somebody else" to every client, so it is drawn exactly as a
## remote player's weapon is, from the same fields.
##
## The weapon is drawn in a hands node this makes on the mirror: a client copy has no
## script — the AI runs on the server only — so nothing else there would make one.

## The game's weapon id in its hands (`zee_smg`), or empty.
var net_weapon: String = ""

var net_fire_seq: int = 0
var net_fire_kind: int = 0
var net_reloading: bool = false
var net_switching: bool = false

var _seen_fire_seq: int = 0
var _shown_weapon: String = ""
## The reloading and switching last shown, as gs-sim packs them.
var _shown_busy: int = 0
var _hands: Node3D = null
var _model: Node3D = null
