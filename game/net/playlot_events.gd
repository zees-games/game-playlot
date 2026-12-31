extends "playlot_events_base.gd"


# --- Inventory -------------------------------------------------------------

## What an [constant Ask.INVENTORY] carries.
enum InvAsk {
	## An op the client has already applied to its own copy: a sequence number and the op.
	OP,
	## "Send me the whole bag": the newest sequence number this client has used.
	RESYNC,
	## Buy one of this into the bag, through the shop.
	BUY,
}

## What a [constant Kind.INVENTORY] carries.
enum InvTell {
	## The answer to one op: its sequence number, yes or no, and why not.
	ACK,
	## The whole bag, and the newest sequence number it already reflects.
	DOC,
}

const INV_SUB_BITS := 2
const INV_CONTAINER_BYTES := 48
const INV_REASON_BYTES := 120
## A JSON document. A full 10x6 bag of one-cell items is about five kilobytes, inside
## [constant PlaylotEvent.MAX_BODY]; past it nothing is sent.
const INV_DOC_BYTES := 12000
const INV_OP_KIND_BITS := 3
const INV_CELL_MIN := -1
const INV_CELL_MAX := 254


## Whether every sub-kind fits its field: [enum InvAsk] and [enum InvTell] in
## [constant INV_SUB_BITS], gs-inventory's [enum GSInvOp.Kind] (an enum that grows outside
## this game, written clamped) in [constant INV_OP_KIND_BITS], and [enum ProjectileTell] in
## [constant PROJECTILE_SUB_BITS]. What headless_net reads.
static func sub_kinds_fit() -> bool:
	return int(InvAsk.values().max()) < (1 << INV_SUB_BITS) \
		and int(InvTell.values().max()) < (1 << INV_SUB_BITS) \
		and int(GSInvOp.Kind.values().max()) < (1 << INV_OP_KIND_BITS) \
		and int(ProjectileTell.values().max()) < (1 << PROJECTILE_SUB_BITS)


# --- ADDON ---------------------------------------------------------------------

const ADDON_NAME_BYTES := 48
const ADDON_BODY_BYTES := 900


# --- BUILDS --------------------------------------------------------------------

## The most builds one list carries. A player with more sees the first this many by name;
## `pg_builds` in chat still lists all of them.
const BUILDS_MAX := 64
const BUILD_NAME_BYTES := 32


# --- SELECTION -----------------------------------------------------------------

## The settings travel as JSON, for the reason a tool's settings do on the way in: they are
## one mode's schema, and a field-by-field encoding is a second copy of that schema.
const SELECTION_SETTINGS_BYTES := 512


# --- HIT -----------------------------------------------------------------------
