<p align="right"><a href="README.md">← Back to docs</a></p>

# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_mountload.gd`

- A maps pack mounted at runtime (gs-cloud's mounter, client config) is listed by [method PlaylotWorldMaps.add_map_docs]. Mounted through gs-cloud's mounter with the config a client uses (replaced files allowed); its map loads through [GSMapLoader]: the data scene `maps/pg_data.tscn` is a PackedScene before and after the mount, from the game's own root.

## `game/client/playlot_client_prewarm.gd`

- Builds, under the loading cover, what the first spawn, shot and menu would build in play. On the web, WebGL compiles a shader, loads a scene and compiles a script on the frame that first needs it; building those under the cover and handing the gate what they draw moves that cost off the first frame of play.

## `game/playlot_zee_art.gd`

- Starts zee's weapon-view warm (`ZeeWeaponViewWarm.start_for`, zee API 8) under [param camera]. One zee weapon per slot (the first the menu lists; one slot's weapons share their materials): each view is built on a hidden spare under [param gate]'s cover, holding its `weapons` reason, and what it draws goes to the gate's `warm_up`, so its shaders compile there and not on the first draw.

## `game/playlot_box_bodies.gd`

A map document's plain boxes on a few shared static bodies instead of one body each.

[b]Why.[/b] A body per box made pgc_fork 27,000 StaticBody3Ds: each costs a node, a physics object and a free, so building and freeing the map was most of its load. Here the plain boxes of one material in one [constant CELL] cell share a body, spread over parts of at most [constant SHAPES_PER_BODY] shapes by gs-map's [GSMapShapeChunks] (Godot frees a body's shapes in O(n²)), and are drawn, when drawn, as one merged mesh per colour under that body.

[b]Which boxes.[/b] [method batches] says: not a volume or brush (built elsewhere), not of a material that breaks (a pane is hit, broken and hidden on its own: `pg_box` per node, read by gs-props' GSPropPanes), and not see-through (hide_box_meshes keeps those drawn). Everything else in a document is static, never moved, toggled or scripted.

[b]Which box a hit was.[/b] A shared body has no `pg_box`; it has [constant META_BOXES], a PackedInt32Array from shape index to box index, on the root and on each part. [method box_index] answers both kinds from a ray's `collider` and `shape`.

[b]Who uses it.[/b] PgData (a document's boxes), and through [method box] the built-in maps' own boxes: pg_flatgrass and pg_generated (PlaylotWorldGen), whose boxes have no document index (-1 in the table).

[b]Drawn meshes.[/b] A colour with one box in its body is not drawn alone: those boxes fold into one mesh per colour per [constant COARSE] cell, under the first root of that cell (the 256 m singleton fold PlaylotBoxBatch does for unbatched boxes).

`pl_box_batch 0` (PgData.box_batch) builds the old body per box.
