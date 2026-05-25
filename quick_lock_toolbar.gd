@tool
extends EditorPlugin

const _META_LOCK := &"_edit_lock_"
const _CONFIG_PATH := "res://addons/quick_lock_toolbar/quick_lock.json"
const _TOOLBAR_META := &"quick_lock_toolbar_control"
const _TOOLBAR_NODE_NAME := "QuickLockToolbarRoot"

static var _known_toolbars: Array[Control] = []

var _toolbar: HBoxContainer
var _fallback_icon: Texture2D
var _rows: Array[Dictionary] = []
var _add_btn: Button
var _manage_btn: Button

var _add_dialog: Window
var _add_name_edit: LineEdit
var _add_icon_edit: LineEdit
var _icon_file_dialog: EditorFileDialog

var _manage_dialog: AcceptDialog
var _manage_list: ItemList
var _move_up_btn: Button
var _move_down_btn: Button
var _remove_btn: Button
var _teardown_done := false


func _enter_tree() -> void:
	_teardown_done = false
	_remove_all_toolbars()

	var theme := get_editor_interface().get_editor_theme()
	if theme:
		_fallback_icon = theme.get_icon("Node3D", "EditorIcons")

	_toolbar = HBoxContainer.new()
	_toolbar.name = _TOOLBAR_NODE_NAME
	_toolbar.set_meta(_TOOLBAR_META, true)
	_register_toolbar(_toolbar)
	_toolbar.add_theme_constant_override("separation", 2)
	add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _toolbar)

	scene_changed.connect(_on_scene_or_undo_changed)
	var ur := get_undo_redo()
	if not ur.version_changed.is_connected(_on_scene_or_undo_changed):
		ur.version_changed.connect(_on_scene_or_undo_changed)

	_setup_add_dialog()
	_setup_manage_dialog()
	_rebuild_toolbar()
	_hide_dialogs.call_deferred()


func _exit_tree() -> void:
	_teardown()


func _disable_plugin() -> void:
	_teardown()


func _hide_dialogs() -> void:
	if is_instance_valid(_add_dialog):
		_add_dialog.hide()
	if is_instance_valid(_manage_dialog):
		_manage_dialog.hide()
	if is_instance_valid(_icon_file_dialog):
		_icon_file_dialog.hide()


func _on_dialog_focus_lost(dialog: Window) -> void:
	if not is_instance_valid(dialog) or not dialog.visible:
		return
	if dialog == _add_dialog and is_instance_valid(_icon_file_dialog) and _icon_file_dialog.visible:
		return
	dialog.grab_focus.call_deferred()


func _teardown() -> void:
	if _teardown_done:
		return
	_teardown_done = true

	var ur := get_undo_redo()
	if ur.version_changed.is_connected(_on_scene_or_undo_changed):
		ur.version_changed.disconnect(_on_scene_or_undo_changed)
	if scene_changed.is_connected(_on_scene_or_undo_changed):
		scene_changed.disconnect(_on_scene_or_undo_changed)

	_remove_all_toolbars()
	_free_window(_icon_file_dialog)
	_free_window(_add_dialog)
	_free_window(_manage_dialog)
	_icon_file_dialog = null
	_add_dialog = null
	_manage_dialog = null
	_add_btn = null
	_manage_btn = null
	_move_up_btn = null
	_move_down_btn = null
	_remove_btn = null
	_manage_list = null
	_rows.clear()


func _free_window(window: Node) -> void:
	if is_instance_valid(window):
		window.hide()
		window.free()


func _register_toolbar(toolbar: Control) -> void:
	_purge_invalid_toolbars()
	if toolbar not in _known_toolbars:
		_known_toolbars.append(toolbar)


func _purge_invalid_toolbars() -> void:
	_known_toolbars = _known_toolbars.filter(func(t): return is_instance_valid(t))


func _destroy_toolbar(toolbar: Control) -> void:
	if not is_instance_valid(toolbar):
		return
	remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, toolbar)
	if is_instance_valid(toolbar):
		var parent := toolbar.get_parent()
		if parent:
			parent.remove_child(toolbar)
		toolbar.free()


func _remove_all_toolbars() -> void:
	_purge_invalid_toolbars()
	for toolbar in _known_toolbars:
		_destroy_toolbar(toolbar)
	_known_toolbars.clear()
	_toolbar = null
	_remove_orphaned_toolbars()


func _remove_orphaned_toolbars() -> void:
	var base := get_editor_interface().get_base_control()
	if not base:
		return
	var found: Array[Control] = []
	_find_toolbars_recursive(base, found)
	for toolbar in found:
		_destroy_toolbar(toolbar)


func _find_toolbars_recursive(node: Node, found: Array[Control]) -> void:
	if node is HBoxContainer and _is_layer_lock_toolbar(node):
		found.append(node)
	for child in node.get_children():
		_find_toolbars_recursive(child, found)


func _is_layer_lock_toolbar(hbox: HBoxContainer) -> bool:
	if hbox.get_meta(_TOOLBAR_META, false) or hbox.name == _TOOLBAR_NODE_NAME:
		return true
	for child in hbox.get_children():
		if child is Button and child.tooltip_text.begins_with("Manage quick lock buttons"):
			return true
	return false


func _on_scene_or_undo_changed(_arg = null) -> void:
	_update_button_states.call_deferred()


func _rebuild_toolbar() -> void:
	if not is_instance_valid(_toolbar):
		return

	for child in _toolbar.get_children():
		child.queue_free()
	_rows.clear()
	_add_btn = null
	_manage_btn = null

	var layers := _load_layers_config()
	if layers.is_empty():
		var hint := Label.new()
		hint.text = "Quick Lock: no groups yet"
		hint.tooltip_text = "Use the + button to add a quick lock button."
		_toolbar.add_child(hint)
	else:
		for layer in layers:
			var node_name: String = layer.get("node_name", "")
			if node_name.is_empty():
				continue

			var btn := Button.new()
			btn.flat = true
			btn.toggle_mode = true
			btn.focus_mode = Control.FOCUS_NONE
			btn.tooltip_text = node_name

			var tex := _load_layer_icon(layer.get("icon", ""))
			btn.icon = tex if tex else _fallback_icon

			btn.pressed.connect(_on_layer_button_pressed.bind(node_name, btn))
			_toolbar.add_child(btn)
			_rows.append({"button": btn, "node_name": node_name})

	_update_button_states()
	_add_toolbar_actions()


func _add_toolbar_actions() -> void:
	if not is_instance_valid(_toolbar):
		return

	var theme := get_editor_interface().get_editor_theme()

	_toolbar.add_child(VSeparator.new())

	_add_btn = Button.new()
	_add_btn.flat = true
	_add_btn.focus_mode = Control.FOCUS_NONE
	_add_btn.tooltip_text = "Add a quick lock button (Node3D name + icon)."
	if theme:
		_add_btn.icon = theme.get_icon("Add", "EditorIcons")
	_add_btn.pressed.connect(_open_add_layer_dialog)
	_toolbar.add_child(_add_btn)

	_manage_btn = Button.new()
	_manage_btn.flat = true
	_manage_btn.focus_mode = Control.FOCUS_NONE
	_manage_btn.set_meta(_TOOLBAR_META, true)
	_manage_btn.tooltip_text = "Manage quick lock buttons."
	if theme:
		_manage_btn.icon = theme.get_icon("Tools", "EditorIcons")
	_manage_btn.pressed.connect(_open_manage_dialog)
	_toolbar.add_child(_manage_btn)


func _setup_add_dialog() -> void:
	if is_instance_valid(_add_dialog):
		_add_dialog.queue_free()
	if is_instance_valid(_icon_file_dialog):
		_icon_file_dialog.queue_free()

	_add_dialog = Window.new()
	_add_dialog.title = "Add Quick Lock Button"
	_add_dialog.unresizable = true
	_add_dialog.size = Vector2i(460, 180)
	_add_dialog.visible = false
	_add_dialog.close_requested.connect(_add_dialog.hide)
	_add_dialog.focus_exited.connect(_on_dialog_focus_lost.bind(_add_dialog))
	add_child(_add_dialog)

	var root := MarginContainer.new()
	root.add_theme_constant_override("margin_left", 8)
	root.add_theme_constant_override("margin_top", 8)
	root.add_theme_constant_override("margin_right", 8)
	root.add_theme_constant_override("margin_bottom", 8)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_add_dialog.add_child(root)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	root.add_child(vbox)

	var name_row := HBoxContainer.new()
	vbox.add_child(name_row)

	var name_label := Label.new()
	name_label.text = "Node3D name"
	name_label.custom_minimum_size.x = 100
	name_row.add_child(name_label)

	_add_name_edit = LineEdit.new()
	_add_name_edit.placeholder_text = "Must match a Node3D in your scene"
	_add_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(_add_name_edit)

	var use_selected_btn := Button.new()
	use_selected_btn.text = "Use Selected"
	use_selected_btn.tooltip_text = "Fill the name from the currently selected Node3D."
	use_selected_btn.pressed.connect(_fill_name_from_selection)
	name_row.add_child(use_selected_btn)

	var icon_row := HBoxContainer.new()
	vbox.add_child(icon_row)

	var icon_label := Label.new()
	icon_label.text = "Icon"
	icon_label.custom_minimum_size.x = 100
	icon_row.add_child(icon_label)

	_add_icon_edit = LineEdit.new()
	_add_icon_edit.placeholder_text = "res://path/to/icon.png"
	_add_icon_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	icon_row.add_child(_add_icon_edit)

	var browse_btn := Button.new()
	browse_btn.text = "Browse\u2026"
	browse_btn.pressed.connect(_open_icon_file_dialog)
	icon_row.add_child(browse_btn)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 6)
	vbox.add_child(actions)

	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.pressed.connect(_add_dialog.hide)
	actions.add_child(cancel_btn)

	var add_btn := Button.new()
	add_btn.text = "Add"
	add_btn.pressed.connect(_on_add_layer_confirmed)
	actions.add_child(add_btn)

	_icon_file_dialog = EditorFileDialog.new()
	_icon_file_dialog.title = "Choose Icon"
	_icon_file_dialog.visible = false
	_icon_file_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_icon_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_icon_file_dialog.filters = PackedStringArray([
		"Images (*.png, *.svg, *.webp, *.jpg, *.jpeg) ; *.png, *.svg, *.webp, *.jpg, *.jpeg",
	])
	_icon_file_dialog.file_selected.connect(_on_icon_file_selected)
	_add_dialog.add_child(_icon_file_dialog)

	_add_dialog.hide()
	_icon_file_dialog.hide()


func _setup_manage_dialog() -> void:
	if is_instance_valid(_manage_dialog):
		_manage_dialog.free()

	_manage_dialog = AcceptDialog.new()
	_manage_dialog.title = "Manage Quick Lock Buttons"
	_manage_dialog.dialog_text = "Select an entry and remove it, or use + on the toolbar to add more."
	_manage_dialog.unresizable = true
	_manage_dialog.exclusive = false
	_manage_dialog.min_size = Vector2i(420, 320)
	_manage_dialog.visible = false
	_manage_dialog.get_ok_button().hide()
	_manage_dialog.focus_exited.connect(_on_dialog_focus_lost.bind(_manage_dialog))
	add_child(_manage_dialog)

	_manage_list = ItemList.new()
	_manage_list.select_mode = ItemList.SELECT_MULTI
	_manage_list.custom_minimum_size = Vector2(400, 220)
	_manage_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_manage_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_manage_list.multi_selected.connect(_on_manage_list_multi_selected)
	_manage_list.empty_clicked.connect(_on_manage_list_empty_clicked)
	_manage_dialog.add_child(_manage_list)

	_move_up_btn = _manage_dialog.add_button("Move Up", true)
	_move_up_btn.pressed.connect(_on_move_layer_up)

	_move_down_btn = _manage_dialog.add_button("Move Down", true)
	_move_down_btn.pressed.connect(_on_move_layer_down)

	_remove_btn = _manage_dialog.add_button("Remove Selected", true)
	_remove_btn.pressed.connect(_on_remove_selected_layer)

	var close_btn := _manage_dialog.add_button("Close", true)
	close_btn.pressed.connect(_manage_dialog.hide)

	_manage_dialog.hide()


func _open_add_layer_dialog() -> void:
	if _add_dialog.visible:
		_add_dialog.grab_focus()
		return
	_add_name_edit.text = ""
	_add_icon_edit.text = ""
	_fill_name_from_selection()
	_add_dialog.popup_centered()


func _open_manage_dialog() -> void:
	if not is_instance_valid(_manage_dialog) or not is_instance_valid(_manage_list):
		_setup_manage_dialog()
	if _manage_dialog.visible:
		_manage_dialog.grab_focus()
		return
	_refresh_manage_list()
	_update_manage_action_states()
	_manage_dialog.reset_size()
	_manage_dialog.popup_centered(Vector2i(420, 320))


func _fill_name_from_selection() -> void:
	var selected := get_editor_interface().get_selection().get_selected_nodes()
	if selected.size() == 1 and selected[0] is Node3D:
		_add_name_edit.text = selected[0].name


func _open_icon_file_dialog() -> void:
	_icon_file_dialog.popup_centered_ratio(0.6)


func _on_icon_file_selected(path: String) -> void:
	_add_icon_edit.text = path


func _on_add_layer_confirmed() -> void:
	var node_name := _add_name_edit.text.strip_edges()
	var icon_path := _add_icon_edit.text.strip_edges()

	if node_name.is_empty():
		push_warning("Quick Lock Toolbar: enter a Node3D name.")
		return

	if not icon_path.is_empty() and not ResourceLoader.exists(icon_path):
		push_warning("Quick Lock Toolbar: icon not found at %s" % icon_path)
		return

	var layers := _load_layers_config()
	for layer in layers:
		if layer.get("node_name", "") == node_name:
			push_warning("Quick Lock Toolbar: \u201c%s\u201d already exists." % node_name)
			return

	layers.append({"node_name": node_name, "icon": icon_path})
	if _save_layers_config(layers):
		_rebuild_toolbar()
		_add_dialog.hide()


func _get_manageable_layers(layers: Array[Dictionary] = []) -> Array[Dictionary]:
	var source := layers if not layers.is_empty() else _load_layers_config()
	var out: Array[Dictionary] = []
	for layer in source:
		if not layer.get("node_name", "").is_empty():
			out.append(layer)
	return out


func _refresh_manage_list() -> void:
	if not is_instance_valid(_manage_list):
		return
	_manage_list.clear()
	for layer in _get_manageable_layers():
		var node_name: String = layer["node_name"]
		var icon_path: String = layer.get("icon", "")
		var label := node_name if icon_path.is_empty() else "%s  (%s)" % [node_name, icon_path.get_file()]
		_manage_list.add_item(label)


func _get_sorted_selection() -> Array[int]:
	var selected := _manage_list.get_selected_items()
	var out: Array[int] = []
	for idx in selected:
		out.append(idx)
	out.sort()
	return out


func _on_manage_list_multi_selected(_index: int, _selected: bool) -> void:
	_update_manage_action_states()


func _on_manage_list_empty_clicked(_at_position: Vector2, _mouse_button_index: int) -> void:
	_manage_list.deselect_all()
	_update_manage_action_states()


func _update_manage_action_states() -> void:
	if not is_instance_valid(_manage_list):
		return

	var selected := _get_sorted_selection()
	var has_selection := not selected.is_empty()
	var count := _manage_list.item_count

	var can_move_up := has_selection and selected[0] > 0
	var can_move_down := has_selection and selected[-1] < count - 1

	if is_instance_valid(_move_up_btn):
		_move_up_btn.disabled = not can_move_up
	if is_instance_valid(_move_down_btn):
		_move_down_btn.disabled = not can_move_down
	if is_instance_valid(_remove_btn):
		_remove_btn.disabled = not has_selection


func _move_selected_layers(offset: int) -> void:
	var selected := _get_sorted_selection()
	if selected.is_empty():
		return

	var count := _manage_list.item_count
	if offset < 0 and selected[0] <= 0:
		return
	if offset > 0 and selected[-1] >= count - 1:
		return

	var layers := _get_manageable_layers()
	var indices := selected.duplicate()
	if offset > 0:
		indices.reverse()

	for idx in indices:
		var new_idx: int = idx + offset
		var temp: Dictionary = layers[idx]
		layers[idx] = layers[new_idx]
		layers[new_idx] = temp

	if _save_layers_config(layers):
		_refresh_manage_list()
		for idx in selected:
			_manage_list.select(idx + offset, false)
		_update_manage_action_states()
		_rebuild_toolbar()


func _on_move_layer_up() -> void:
	_move_selected_layers(-1)


func _on_move_layer_down() -> void:
	_move_selected_layers(1)


func _on_remove_selected_layer() -> void:
	var selected := _get_sorted_selection()
	if selected.is_empty():
		return

	var layers := _get_manageable_layers()
	for i in range(selected.size() - 1, -1, -1):
		layers.remove_at(selected[i])

	if _save_layers_config(layers):
		_refresh_manage_list()
		_update_manage_action_states()
		_rebuild_toolbar()


func _on_layer_button_pressed(node_name: String, btn: Button) -> void:
	var layer_root := _find_layer_root(node_name)
	if not layer_root:
		push_warning("Quick Lock Toolbar: no Node3D named \u201c%s\u201d under the edited scene root." % node_name)
		btn.set_pressed_no_signal(false)
		return

	_apply_lock_undoable(_collect_subtree_nodes(layer_root), btn.button_pressed)
	get_editor_interface().mark_scene_as_unsaved()
	_update_button_states()


func _apply_lock_undoable(nodes: Array[Node], locking: bool) -> void:
	var ur := get_undo_redo()
	ur.create_action("Lock group" if locking else "Unlock group", UndoRedo.MERGE_DISABLE)

	for n in nodes:
		var was_locked := n.has_meta(_META_LOCK)
		if locking:
			ur.add_do_method(n, "set_meta", _META_LOCK, true)
			if was_locked:
				ur.add_undo_method(n, "set_meta", _META_LOCK, true)
			else:
				ur.add_undo_method(n, "remove_meta", _META_LOCK)
		elif was_locked:
			ur.add_do_method(n, "remove_meta", _META_LOCK)
			ur.add_undo_method(n, "set_meta", _META_LOCK, true)

	ur.commit_action()


func _update_button_states() -> void:
	if not is_instance_valid(_toolbar):
		return

	for row in _rows:
		var btn: Button = row["button"]
		var node_name: String = row["node_name"]
		var layer_root := _find_layer_root(node_name)

		if not layer_root:
			btn.disabled = true
			btn.set_pressed_no_signal(false)
			btn.tooltip_text = "%s (not found in scene)" % node_name
			continue

		btn.disabled = false
		btn.set_pressed_no_signal(layer_root.has_meta(_META_LOCK))
		btn.tooltip_text = "%s (%s)" % [node_name, "locked" if layer_root.has_meta(_META_LOCK) else "unlocked"]


func _find_layer_root(node_name: String) -> Node3D:
	var root := get_editor_interface().get_edited_scene_root()
	if not root:
		return null
	return _find_node3d_by_name(root, node_name)


func _find_node3d_by_name(node: Node, target: String) -> Node3D:
	if node is Node3D and node.name == target:
		return node
	for child in node.get_children():
		var found := _find_node3d_by_name(child, target)
		if found:
			return found
	return null


func _collect_subtree_nodes(root_node: Node) -> Array[Node]:
	var out: Array[Node] = []
	_collect_subtree_recursive(root_node, out)
	return out


func _collect_subtree_recursive(node: Node, acc: Array[Node]) -> void:
	acc.append(node)
	for child in node.get_children():
		_collect_subtree_recursive(child, acc)


func _save_layers_config(layers: Array[Dictionary]) -> bool:
	var json_text := JSON.stringify({"layers": layers}, "\t") + "\n"
	var f := FileAccess.open(_CONFIG_PATH, FileAccess.WRITE)
	if not f:
		push_warning("Quick Lock Toolbar: could not write %s" % _CONFIG_PATH)
		return false
	f.store_string(json_text)
	return true


func _load_layers_config() -> Array[Dictionary]:
	if not FileAccess.file_exists(_CONFIG_PATH):
		return _default_layers()

	var f := FileAccess.open(_CONFIG_PATH, FileAccess.READ)
	if not f:
		push_warning("Quick Lock Toolbar: could not read %s" % _CONFIG_PATH)
		return _default_layers()

	var parsed = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		var arr = parsed.get("layers", [])
		if arr is Array:
			return _typed_layer_array(arr)

	push_warning("Quick Lock Toolbar: %s must be a JSON object with a \"layers\" array." % _CONFIG_PATH)
	return _default_layers()


func _typed_layer_array(arr: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in arr:
		if item is Dictionary:
			out.append(item)
	return out


func _default_layers() -> Array[Dictionary]:
	return [
		{"node_name": "Trees", "icon": "res://addons/quick_lock_toolbar/icons/trees.svg"},
		{"node_name": "Rocks", "icon": "res://addons/quick_lock_toolbar/icons/rocks.svg"},
		{"node_name": "Water", "icon": "res://addons/quick_lock_toolbar/icons/water.svg"},
		{"node_name": "Structures", "icon": "res://addons/quick_lock_toolbar/icons/structures.svg"},
	]


func _load_layer_icon(path: String) -> Texture2D:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var tex := load(path) as Texture2D
	if not tex:
		return null
	if tex.get_width() > 16 or tex.get_height() > 16:
		var img := tex.get_image()
		img.resize(16, 16, Image.INTERPOLATE_LANCZOS)
		tex = ImageTexture.create_from_image(img)
	return tex
