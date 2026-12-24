---
description: "OpenPencil (.fig) MCP reference: all 129 tools by task, the call order, and the traps to avoid."
---
OpenPencil

<append>
<info>
OpenPencil MCP reference. Designs are OpenPencil documents (.fig, .jam boards, .deck slides). Tools are in the `openpencil` namespace and are called from code mode, for example `tools.openpencil.get_jsx({ id })`. Checked against the live server's 129-tool list.

## 0. Setup and rules
- Get every signature in one call: `search({ namespace: "openpencil", limit: 200 })` with an empty query. Names have no pattern, so do not guess; task words such as "text", "image", "diff", "patch", "jsx" also find tools.
- Documents: call `list_documents` first. It returns IDs (for example tab-b70a13-2), each document's pages and current page, and an `active` flag. A call that names no document uses the one this session last worked on. Pass `document_id` and `page_id` from list_documents. `page_id` alone picks a page of the same document; a page in another document needs both. IDs change when a file is reopened, so do not reuse IDs from an earlier session.
- Agent name: if you were given one, pass `agent_name` with EVERY call, so your work shows under that name in the editor (through call_mcp_tool, put it inside arguments).
- Argument names are not uniform: single-node tools use `id`, `bind_variable` uses `node_id`, `find_nodes` uses `name`, `query_nodes` uses `selector`, `export_component_map` uses `page` (a NAME), `set_status` uses `node`. Check the signature before the first call.
- Before writing JSX for `render` or `replace_node`, call `get_authoring_reference`. Before `export_code`, call `get_codegen_prompt`.
- File paths: the MCP root is the server's `OPENPENCIL_MCP_ROOT` (read it from `/proc/<pid>/environ` of the openpencil-mcp process; it can be `/home/user` or a share dir; relative paths resolve against it). Anything outside it, including `/tmp` and symlinks into it, fails with "Path is outside the allowed roots"; a path inside it but not allowed by the user's permission rules fails with "The person did not allow …". Every file OpenPencil reads or writes must be inside it: exports (`path` on export_* and get_jsx), image files for `set_image_fill`, diff outputs, and the document for `save_document`, `open_document` and `create_document`. Put input files there before the call, and read outputs from there. **Write only into the share dir itself (or a folder the user named): never create new subfolders there** (writes to new paths trigger permission prompts for the user). Keep scratch copies (specs, JSX dumps) in your scratchpad, moving them out of the share dir after the call if a tool had to write them there.
- Saving: edits live in the open document. `save_document({ path? })` writes it (path must be inside the MCP root). `close_document` fails on unsaved changes unless `unsaved` is "save" or "discard"; "discard" loses work. Save before any close, and tell the user if a save did not happen.
- Undo: `undo` and `redo` cover only changes made through MCP or the CLI, never the user's editor work. Verified: undo reverts the last MCP change (label "Agent: set_text"), and redo reapplies it. Undo reverts only the newest MCP change, so check what it is before you call it.
- A failed `execute` script does not undo calls that already completed; `globalThis` is not defined in the sandbox. `render({ replace_id })` can return a NEW id for the replaced node (text, instances): look it up again by name.
- `delete_nodes` is all-or-nothing: one missing ID fails the whole call ("One or more node IDs were not found"). Check IDs before deleting, or delete one at a time.

## 1. Orient
- `get_document_info`: page count, layer counts by type and page, font families used.
- `list_pages`, `get_current_page`, `switch_page({ page })` (name or ID), `create_page({ name })`.
- `get_page_tree({ depth, root_id, node_types })`: lightweight hierarchy with id, type, name, size and TEXT text. Use `node_types: ["FRAME","TEXT"]` and `depth` to keep it small; an unfiltered page can be 7 MB.
- `get_node({ id, depth })`: full properties. Avoid high depth on sets and pages (5 MB responses failed); depth 1 at most on big nodes.
- `export_component_map({ page: "<page name>" })`: components, sets, variants, instance counts, usedOnScreens. About 42 KB per page. Set-level `instanceCount` is 0; sum the variants'. `propCandidates` is a guess, not real property definitions.
- `list_components({ name, source, limit })` lists components from the document and enabled libraries. `list_libraries`, `insert_library_component({ library_id, asset_key, ... })` places one.
- `get_selection` and `set_selection({ ids })`: when the user points at layers, start with get_selection.
- `get_ancestors({ id })`, `get_bounds({ id })` (absolute box; no id gives the whole page).
- `zoom_to_fit({ ids })`, `get_viewport`, `set_viewport({ x, y, zoom })`.

## 2. Find and read text
- `find_nodes({ name, type, limit })` matches layer names and types on the current page (or the scoped page). No all-pages option, so loop pages in code.
- Text search works: `query_nodes({ selector: "//TEXT", page, limit })` returns id, name, type and `text` for TEXT nodes. Filter the text in code (for example a case-insensitive "unlimit" match). XPath predicates on text were not verified, so do not rely on them.
- `get_page_tree({ node_types: ["TEXT"] })` also returns every text string with its ID.
- `get_jsx({ id })` returns `{ id, name, jsx }`: the cheapest full read of a subtree. A card is about 1 KB. Large nodes are outlined with `keepChildren` comments: call get_jsx again on a child ID to expand. Variables appear by name: `colors["Orange/75"]`, `spacing.l`.
- `get_jsx` writes INSTANCES as plain frames, children included. Do not read its output as instance structure. Use `get_node` or `diff_nodes` to see `of=` and overrides.
- `get_ancestors`, `get_bindings({ id })` (variable bindings on a node), `get_variable_modes({ id })` (the mode a layer shows).

## 3. Small property edits (these do not detach instances)
- `preview_patch({ id, attributes })`: returns the diff and changes nothing. `attributes` is one JSX attribute string, for example `bg={designVar("Orange/75")}`.
- `preview_patch` returns `{ diff }`. Pass that STRING (`p.diff`) to `apply_patch({ patch, dryRun, force })`, not the object. Each node must still have the old values unless `force` is true. All-or-nothing; run `dryRun: true` first. Verified: dry run and real apply both report `applied` per node.
- `update_node({ id, x, y, width, height, rotation, opacity, corner_radius, visible, locked, text, font_size, font_weight, name })`. It has no fills, no line height, letter spacing or padding (change those by re-rendering the node). On an instance's children x/y fail ("relative-transform cannot be overridden"); only text, fills and similar can be overridden, so position-dependent variants need component variants.
- `set_fill({ id, color, color_end, gradient })`: hex or a linear gradient, no variable. Bind a colour variable through a patch or render instead.
- `set_stroke({ id, color, weight, align })`, `set_radius({ id, radius, top_left, top_right, bottom_right, bottom_left })`, `set_effects({ id, type, color, offset_x, offset_y, radius, spread })` (a shadow or blur), `set_blend_mode`, `set_constraints`, `set_size_limits`.
- `set_text({ id, text, markdown })`: works on text nodes, including nested text inside an instance. `set_text_properties` (alignment, auto-resize, case, decoration), `set_text_range({ id, start, end, ... })` (per-character styling), `set_font({ id, family, size, style, variations })`. On text bound to a component TEXT property (e.g. a "Settings row" Subtitle) it now updates the instance's property value, so the file, CLI export and reopened file agree (fixed 2026-12-23; older edits of such text were lost on save: re-set them). Check with `get_node(instance).componentPropertyAssignments`.
- `bind_variable({ node_id, field, variable_id })`: one field per call. Fields include fills/0/color, strokes/0/color, cornerRadius and the corner radii, paddingLeft/Right/Top/Bottom, itemSpacing, fontSize, lineHeight, opacity, text and visible. Pass `variable_id: null` to unbind. For many fields, use a patch or a JSX edit.
- `get_path`, `set_path({ id, path })`, `transform_path({ id, scale, flip, move })` for vectors.

## 4. Batched edits
- `batch_update({ operations })`: all-or-nothing across nodes. `operations` is a JSON STRING of `[{ "id": "...", "props": { ... } }]`. Accepted props: spacing, padding, padding_horizontal, padding_vertical, align, counter_align, sizing_horizontal, sizing_vertical, grow, name, visible, corner_radius, opacity, auto_resize, direction. `height` and fills are rejected; no text or variable bindings.
- Silent no-ops exist: a sizing update can report success with no change (for example HUG on a fixed row). Read the node back after any resize.
- Auto-layout children can ignore width or height under hug sizing. Some heights come from text line height.
- Auto-layout itself: `set_layout({ id, direction, spacing, padding, padding_horizontal, padding_vertical, align, counter_align, flow_direction })`; children: `set_layout_child({ id, sizing_horizontal, sizing_vertical, grow, align_self, positioning })` where FILL, HUG and FIXED are the sizing values.

## 5. Structure via JSX
- `get_jsx` → edit the string in code → `render({ replace_id: id, jsx })`. Non-instance layers keep their IDs. About 3 calls for a full restyle. `render` also takes `parent_id`, `insert_index`, `x`, `y`; it returns the new IDs and a `warnings` list.
- `replace_node({ id, jsx })` replaces a node with JSX content (same rules as render with replace_id).
- Component syntax verified: `<ComponentSet name="Switch"><Component name="State=On">…</Component>…</ComponentSet>`, instance `<Instance of="Switch" State="On" x y />`; text properties `text={property("Label","Default")}` on a `<Text>` are set on instances as `Label="…"`. Components can use auto-layout (`flex="row" px={24} w="hug"`), so instance width follows the text. `mode={designMode("Theme","Dark")}` on a root frame pins its mode. `strokeAlign="inside"` strokes, `shadow="0 1 3 #00000055"`, `linearGradient([['#EED49F55',0],['#EED49F00',1]])` on a `<Vector d="…">` fill all work.
- Variables in render: `bg={designVar("Orange/400")}` works. A bare `colors["..."]` fails with "Can't find variable: colors" unless the JSX starts with the `const colors = defineVars(...)` preamble that get_jsx returns. Copy that preamble when you use `colors[...]`.
- Warning: re-rendering a container DETACHES every instance inside it, because get_jsx writes instances as frames. Look for frames named like components before re-rendering. For a property-only change, use section 3.
- Nested instance swap: in the container's JSX, replace the frame with `<Instance componentId="..." />`, then render with replace_id on the container. The container and its instances are detached in the process. `replace_node` and `render({ replace_id })` on a nested instance fail with "Cannot move node... inside of an instance". There is no swap_instance; `expose_instance_swap({ instance_ids, candidate_ids, property_name })` exposes a swap slot on the component instead. Say so to the user.
- New instance: `create_instance({ component_id, x, y })` only works on a plain COMPONENT, not a set (a set ID fails with "can only be called on components"). Use a variant ID. Or `render({ jsx: '<Instance of="State=Upcoming, Bookable slots=No limitation" />', parent_id, x, y })`. Use the FULL variant name in `of`; variant names with spaces cannot be passed as separate props.
- Overrides: `<Instance of="..." overrides={ { "LessonCountText:text": "Unlimited" } } />` sets nested text.
- Wrong-variant fallback: `props=` and `variant=` are ignored with a warning, and the default variant comes back silently. Read the `warnings` list and check the returned variant name.
- Reparent: `reparent_node({ id, parent_id })` keeps the ABSOLUTE position (reset x/y relative to the new parent afterwards). `render({ replace_id })` on an icon applies size/name but keeps its x/y (pass them explicitly or `update_node`). Group and ungroup: `group_nodes({ ids })` (2 or more), `ungroup_nodes({ ids })`. Boolean: `boolean({ op, ids })` with union, subtract, intersect or exclude.

## 6. Create shapes and vectors
- `create_shape({ type, x, y, width, height, name, parent_id })`: FRAME, RECTANGLE, ELLIPSE, TEXT (omit width and height to fit the text), LINE, STAR, POLYGON, SECTION.
- `create_vector({ x, y, path, fill, stroke, stroke_weight, parent_id })` from SVG path data (verified). `set_path({ id, path })` needs VectorNetwork JSON such as `{"vertices":[{"x":0,"y":0}],"segments":[],"regions":[]}`; an SVG path string returns "Invalid VectorNetwork JSON". `transform_path({ id, scale, move })` verified.
- `create_connector` needs live node IDs. An ID changed by convert_to_components fails with "Invalid endpointNodeId", and a connector is deleted with the nodes it joins. `create_slice({ x, y, width, height, name })` makes a slice, but exporting it returned a blank image (verified): to export a region, use a frame with `overflow="hidden"` instead.
- `import_svg({ svg, name, color, parent_id, x, y })`: SVG markup becomes editable layers.
- `import_mermaid({ mermaid, parent_id, x, y })`: Mermaid flowcharts become FigJam layers with connectors.
- `create_connector({ start, end, line_type, start_cap, end_cap, label, name })`: start and end take `id` (with a magnet) or x and y for a free end.
- `create_slot({ id })`: makes a frame inside a main component a slot.
- `create_spec` and the spec tools are covered in section 12.

## 7. Variants and component sets
- Add a property and variant to an existing set: re-render the set with `replace_id` and list every variant, with the new property in each name. Keep the existing variants so their IDs survive. Tested only on a 2-variant scratch set. Do not run it on a large real set without checking first.
- Clone within a set: `clone_nodes({ ids })` puts the copy beside the original, which can overlap in a set. It may not return an ID map, so find the copy again by name. Then move it with x/y.
- Create a set from scratch: `combine_as_variants({ ids })`, on components. Verified: two converted frames "Kind=A" and "Kind=B" made one COMPONENT_SET named after the first child. Components named "State=On, Size=Large" get those properties; "Button/Primary" derives a Variant property from the segments after the first slash. There is no name argument. It cannot extend an existing set, and children are left stacked at (0,0).
- Components: `convert_to_components({ ids })` turns frames or groups into components.
- Behaviours: `set_behaviour({ id, behaviour })` makes a component behave as a Reka UI control (button, switch, select, dialog and so on). `get_behaviour({ id })` reads it; null means no behaviour kind is set. `get_behaviour` with no id lists all kinds. `set_listing_role({ id, role })` marks dropdown items, groups, labels and separators.
- Layout of variants: `arrange({ ids, mode, direction, gap, cols })` with modes spread, compact, pack, grid, row, column, flow, tree, radial, network. Untested on component sets, so verify with get_bounds and export_image.

## 8. Layout and overlaps
- `analyze_overlaps({ scope, category, severity, page, page_id, limit })`: detects sibling overlaps, parent overflow and overlays. Use it instead of computing bounds by hand.
- `get_bounds({ id })` for one box.
- `analyze_spacing({ grid })` checks gaps and padding against a grid. `analyze_typography` and `analyze_colors` report usage.

## 9. Text and fonts
- `list_available_fonts({ family })` lists fonts the host can render. `get_font_status({ family, scope })` reports whether fonts used on the page are really available, which faces are substituted, and which nodes are affected. A status of saved-glyphs means it looks right until the next edit re-lays the text out. Check it after you set a new font.
- `set_font` and `set_text_range` apply family, size, style and variable axes (for example {"wght": 550}).

- The default text font is Inter: a `<Text>` without `font=` renders in Inter even when the rest of the frame is Roboto. Check `get_font_status({ scope: "page" })` after every render.

## 10. Images, icons and vectors
- Icons: `search_icons({ queries, limit, prefix })`, then `get_icons({ names, size })` to cache them, then `insert_icon({ names, size, color, parent_id, options })`. Names use prefix:name, such as lucide:heart. Cached icons insert at once.
- Photos: `search_stock_photos({ searches: [{ query, orientation }], count })` changes nothing. It needs a stock photo key set by the user. Without one it returns "No stock photo service has a key", so ask the user before you try. Then `place_stock_photos({ placements: [{ id, photo }] })` fills leaf image placeholders or closed shapes, or `set_image_fill({ id, image_path, scale_mode })` with a PNG, JPEG or WEBP file inside the MCP root (verified with a 1080×2400 screenshot on an empty frame of the same aspect, `scale_mode: "FILL"`; `image_data` takes base64 but is too big for a script).
- Generated images: `generate_image({ id, prompt, reference_ids })` fills a placeholder. `generate_vector({ prompt, name, parent_id, x, y, width, height })` draws an illustration as editable vectors. Both cost money and take seconds. Generate only what stock photos or icons cannot give, and describe the subject, style and colours in English.
- Web: `search_web({ query, numResults })` finds current facts or copy. `import_web_page({ url, width, height, name, parent_id, x, y })` places a live page as editable layers, which is useful to compare against a live site.

## 11. Variables, collections and modes
- `list_collections`, `get_collection({ id })`, `create_collection({ name })`, `delete_collection({ id })`.
- `list_variables({ query, collection, type })`: each variable with its default-mode value. `get_variable({ id })`.
- `create_variable({ name, type, collection_id, value })`: type COLOR, FLOAT, STRING, BOOLEAN, EASING or TIMING. It works only in a LOCAL collection. A remote/library collection such as "Colors" fails with "Cannot edit a remote variable collection". Create a collection first with `create_collection({ name })` (verified). `delete_collection({ id })` removes its variables too. `set_variable({ id, mode, value, formula, css })`: give exactly one of value, formula or css. `delete_variable({ id })`.
- `set_variable_mode({ ids, collection, mode })`: shows layers in a mode (for example Dark). Children inherit it. `mode: null` clears it. A new collection starts with a stray "Mode 1" next to the added modes; it is harmless.
- Tokens in: `import_design_tokens({ files: [{ path, text }] })` takes W3C DTCG files or a DESIGN.md. It adds and updates; nothing is deleted. Tokens out: `export_design_tokens({ format: "css" | "tailwind" | "dtcg" | "design-md", collection, type })`.
- `create_spec` and design systems: `create_spec({ markdown, design_system })` makes a DESIGN.md-style spec on the canvas. Pass `design_system: true` to build one from the document.

## 12. Specs, comments and status
- Specs: `create_spec({ parent, x, y, width, markdown })` returns the spec ID. Read with `get_spec({ id })` before `edit_spec({ id, old_string, new_string })`, which needs an exact unique match. `set_spec({ id, markdown })` replaces the whole spec.
- Review loop: `list_comments({ includeResolved, page, author })` shows open threads, oldest first. Act on each, then `reply_to_comment({ id, text })` to say what changed and `resolve_comment({ id, resolved })`. `add_comment({ text, node, page, x, y, author })` leaves a new comment pinned to a layer.
- Status: `list_statuses({ status })` lists Draft, In review, Ready for dev and so on. `set_status({ node, status })` sets one on a section, frame, component or instance; `null` clears it.

## 13. Verify visually (every time)
- `export_image({ ids, format, scale, maxEdge })` returns a PNG, JPG or WEBP you can see. Compare it against the reference. With `path` it writes the file (`written`, `byteLength`) and returns no image; without it the bytes cannot be read from code. `maxEdge` is capped at 4096 and a larger frame is silently DOWNSCALED (a diff against a full-size reference then looks wildly wrong). Export tall frames in pieces: clone the frame into several `overflow="hidden"` frames and shift each clone up by n×height (`clone_nodes`, `reparent_node`, `update_node y`), export each, stack with ImageMagick `-append`. An export at scale 2.625 of a 411.4286 dp frame is 1081 px wide (rounds up): crop to the reference size. Exports take a moment: do not read the file in a parallel tool call.
- `diff_pixels({ from, to, threshold, maxEdge })`: a changed-pixel overlay and ratio. It works only on nodes of the same size; different heights mark everything below as red.
- `diff_nodes({ from, to, depth })`: a JSX attribute patch. Good for same-structure nodes; an instance against its main component lists overrides. Across different structures it is large and mostly whole subtrees.
- `export_svg({ ids })`, `export_pdf({ ids, mode })` (single, frames or pages), `export_code({ ids, framework, styling })` for Vue, React or HTML. Pass `path` to write to a file inside the MCP root.
- `lint({ ids, preset, rules, limit })`: contrast, touch targets, off-scale spacing, unbound colours, detached instances and similar. `lint_fix({ ids, preset, suggestions })` applies the safe fixes; `suggestions: true` also applies the first suggestion of each finding, which changes values.
- `describe({ id })` or `describe({ ids })`: semantic summary. It is noisy, mostly fill and border messages about the design itself.
- Stored sizes can differ from the laid-out size. A freshly rendered instance can be shorter than the stored main component. Judge by export_image of the fresh instance.

## 14. Safe patterns
- All-or-nothing: `delete_nodes({ ids })` (nothing is deleted unless every node exists), `apply_patch` (nothing changes unless every hunk applies), `batch_update`.
- No all-or-nothing batch mixes tools (render plus set_text plus bind). Keep each step small and verify after it.
- For a test, clone a node or create a scratch frame, run the test, delete it, and check the original is unchanged. Scratch nodes are lost on reopen.
- Selection and zoom are editor state: use `set_selection` and `zoom_to_fit` only when the user needs to see the result.

## 15. Documents and settings
- `list_recent_documents`, `open_document({ path })` (inside the MCP root), `create_document({ path, kind })` (design, board or slides), `activate_document({ document_id, page_id })` brings a tab to the front.
- `close_document({ unsaved })`, `save_document({ path })`.
- Settings: `get_settings`, `update_settings({ settings })` (a partial object). Credentials and connections cannot be changed this way.

## 16. Recipes
- Match a reference card: get_jsx on the reference and the target; edit the target's JSX; `render({ replace_id })`; export_image both; diff_pixels if they are the same size.
- Change a colour to a variable: preview_patch with designVar → apply_patch dryRun → apply → export_image.
- Find a card by its text: query_nodes with "//TEXT" (limit works; it returns every text node, so filter in code), then get_jsx on the parent.
- Diff two same-size nodes: diff_pixels returns an image plus ratio (verified); diff_nodes returns "No differences found" for identical nodes.
- Add a text override to a variant: render an Instance with overrides, parent_id and x/y → export_image.
- Add a variant to a set: clone a sibling → update_node name → move with x/y → analyze_overlaps → export_image the set. The new property exists only on the new variant until the set is re-rendered (section 7).
- Add an icon: search_icons → get_icons → insert_icon with parent_id → export_image.
- Review feedback: list_comments → act → reply_to_comment → resolve_comment.

## 17. Known gaps (do not claim these are possible)
- No way to set instance properties directly: `preview_patch` rejects `Position="Bottom"`-style variant or property attributes. Change TEXT properties via `set_text` on the bound text; a variant switch needs a new instance (loses slot content).
- Deleting or replacing instances with filled slots used to break `save_document` ("nests a component that was deleted after the file opened"); fixed 2026-12-23. If it reappears, undo, do not work around it, report it.
- No copy-style tool (use diff_nodes and apply_patch), no swap_instance (use the JSX container method, with its detaching cost), no add_variant, no set auto-fit (untested whether arrange resizes sets), no all-pages find.
- Icons from `material-symbols:*` render heavier than Android's Material icons (glyph sizes differ by a few px): match by size, not identity. The weather/vector art of a web view has to be redrawn as layers.
- Untested: get_jsx with `path` (needs a path inside the root), non-dry apply_patch, a ComponentSet re-render on a real 24-variant set, XPath predicates on text, arrange on component sets.

## 18. Reporting to the user
- Say so when an edit was silently ignored, when a render detached instances, or when the wrong variant was used.
- Say so when the document is unsaved, and save only when asked or when a save is clearly needed.
</info>
</append>
