class_name HUD
extends CanvasLayer
## In-match HUD (controller-first, couch readable). Built entirely in code.
##
## Contract:  setup(player)   — `player` is Game.player (PlayerController).
##
## Extra public API (all safe to call at any time):
##   get_prompt_count() / get_selection_card_count() / get_alert_count()
##   is_radial_visible() / is_pause_open() / is_tactical_map_open() / is_end_screen_visible()
##   open_pause() / close_pause() / toggle_pause()
##   open_tactical_map() / close_tactical_map() / toggle_tactical_map()
##   is_modal_open()  — true while pause, tactical map or end screen own the input
## Widgets (duck-typed, each self-contained and driven by Events):
##   top_bar, selection, prompts, radial, minimap, tactical_map, alerts, overlays,
##   nameplate, placement, pause_menu, end_screen,
##   objectives (tracker: objective, holdings, edict, event), banner (announcements),
##   holdings (world labels over control points)

const TopBar := preload("res://src/ui/hud_top_bar.gd")
const SelectionPanel := preload("res://src/ui/hud_selection.gd")
const Nameplate := preload("res://src/ui/hud_nameplate.gd")
const Radial := preload("res://src/ui/hud_radial.gd")
const Minimap := preload("res://src/ui/hud_minimap.gd")
const TacticalMap := preload("res://src/ui/hud_tactical_map.gd")
const Alerts := preload("res://src/ui/hud_alerts.gd")
const Overlays := preload("res://src/ui/hud_overlays.gd")
const Placement := preload("res://src/ui/hud_placement.gd")
const PauseMenu := preload("res://src/ui/pause_menu.gd")
const EndScreen := preload("res://src/ui/end_screen.gd")
const Objectives := preload("res://src/ui/hud_objectives.gd")
const Banner := preload("res://src/ui/hud_banner.gd")
const Holdings := preload("res://src/ui/hud_holdings.gd")

const MARGIN := 20.0
const MINIMAP_SIZE := 300.0

var player = null
var root: Control = null
var top_bar: Control
var selection: Control
var prompts: UIPromptBar
var radial: Control
var minimap: Control
var tactical_map: Control
var alerts: Control
var overlays: Control
var nameplate: Control
var placement: Control
var pause_menu: Control
var end_screen: Control
var objectives: Control
var banner: Control
var holdings: Control

var _mode_prev: StringName = &"normal"
var _mode_now: StringName = &"normal"


func _init() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	_build()
	Events.settings_changed.connect(_on_settings_changed)
	Events.prompts_changed.connect(_on_prompts_changed)
	_on_settings_changed()


func setup(p_player) -> void:
	player = p_player
	_build()
	for w in [top_bar, selection, radial, minimap, tactical_map, alerts, overlays, nameplate, placement,
			pause_menu, end_screen, objectives, banner, holdings]:
		w.player = p_player


func _build() -> void:
	if root != null:
		return
	root = Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = UITheme.theme()
	add_child(root)

	overlays = Overlays.new()
	_full(overlays)
	holdings = Holdings.new()
	_full(holdings)
	nameplate = Nameplate.new()
	root.add_child(nameplate)

	top_bar = TopBar.new()
	root.add_child(top_bar)
	top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_bottom = TopBar.HEIGHT

	minimap = Minimap.new()
	root.add_child(minimap)
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	minimap.offset_left = MARGIN
	minimap.offset_right = MARGIN + MINIMAP_SIZE
	minimap.offset_bottom = -MARGIN
	minimap.offset_top = -MARGIN - MINIMAP_SIZE

	selection = SelectionPanel.new()
	root.add_child(selection)
	selection.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	selection.offset_left = MARGIN + MINIMAP_SIZE + 16
	selection.offset_right = selection.offset_left + SelectionPanel.WIDTH
	selection.offset_bottom = -MARGIN
	selection.offset_top = -MARGIN - SelectionPanel.HEIGHT

	prompts = UIPromptBar.new(true)
	prompts.name = "Prompts"
	root.add_child(prompts)
	prompts.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	prompts.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	prompts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	prompts.offset_right = -MARGIN
	prompts.offset_bottom = -MARGIN
	prompts.offset_left = -MARGIN - 620
	prompts.offset_top = -MARGIN - 420

	alerts = Alerts.new()
	root.add_child(alerts)
	alerts.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	alerts.offset_left = -Alerts.WIDTH - MARGIN
	alerts.offset_right = -MARGIN
	alerts.offset_top = TopBar.HEIGHT + 14
	alerts.offset_bottom = TopBar.HEIGHT + 14 + 480

	placement = Placement.new()
	root.add_child(placement)
	placement.set_anchors_preset(Control.PRESET_CENTER_TOP)
	placement.offset_left = -Placement.WIDTH * 0.5
	placement.offset_right = Placement.WIDTH * 0.5
	placement.offset_top = TopBar.HEIGHT + 14
	placement.offset_bottom = TopBar.HEIGHT + 14 + Placement.HEIGHT

	objectives = Objectives.new()
	root.add_child(objectives)
	objectives.set_anchors_preset(Control.PRESET_TOP_LEFT)
	objectives.offset_left = MARGIN
	objectives.offset_right = MARGIN + Objectives.WIDTH
	objectives.offset_top = TopBar.HEIGHT + 14
	objectives.offset_bottom = TopBar.HEIGHT + 14 + 320

	# Top centre; drops below the placement panel while that is showing (see _process).
	banner = Banner.new()
	root.add_child(banner)
	banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner.offset_left = -Banner.WIDTH * 0.5
	banner.offset_right = Banner.WIDTH * 0.5
	banner.offset_top = TopBar.HEIGHT + 12
	banner.offset_bottom = banner.offset_top + Banner.HEIGHT

	radial = Radial.new()
	_full(radial)
	tactical_map = TacticalMap.new()
	_full(tactical_map)
	pause_menu = PauseMenu.new()
	_full(pause_menu)
	end_screen = EndScreen.new()
	_full(end_screen)


func _full(c: Control) -> void:
	root.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _exit_tree() -> void:
	# Never leave the tree paused or the player's input disabled behind us.
	if pause_menu != null and pause_menu.is_open() and get_tree() != null:
		Game.set_paused(false)


func _on_settings_changed() -> void:
	UITheme.apply_settings(get_tree())


func _on_prompts_changed(items: Array) -> void:
	prompts.set_prompts(items)


func _process(_delta: float) -> void:
	_mode_prev = _mode_now
	_mode_now = _player_mode()
	# Context prompts would overlap full-screen UI.
	prompts.visible = not is_modal_open()
	# The orders / build wheel is drawn over the middle of the screen and its lower
	# half used to sit on top of the selection panel: the wheel owns the screen while open.
	var wheel := is_radial_visible()
	selection.modulate.a = 0.0 if wheel else 1.0      # it manages its own `visible`
	banner.visible = not wheel and not is_modal_open()
	holdings.visible = not wheel and not is_modal_open()
	objectives.visible = not is_modal_open()
	var top := TopBar.HEIGHT + 12 + (Placement.HEIGHT + 12 if placement.visible else 0.0)
	if banner.offset_top != top:
		banner.offset_top = top
		banner.offset_bottom = top + Banner.HEIGHT
	# World labels never sit under the banner.
	holdings.avoid = banner.get_global_rect() if banner.visible and banner.is_showing() else Rect2()


func _player_mode() -> StringName:
	if player == null or not is_instance_valid(player):
		return &"normal"
	var m = player.get("mode")
	return m if m != null else &"normal"


func _unhandled_input(event: InputEvent) -> void:
	if is_modal_open():
		return
	if _is_pause_event(event):
		# Only from the normal mode, and only if it was normal last frame too: the same
		# press may have just cancelled a placement / radial in the PlayerController.
		if _mode_now == &"normal" and _mode_prev == &"normal" and not is_radial_visible():
			open_pause()
			get_viewport().set_input_as_handled()
	elif UITheme.pressed(event, &"tactical_map"):
		if _mode_now == &"normal" and not is_radial_visible():
			open_tactical_map()
			get_viewport().set_input_as_handled()


func _is_pause_event(event: InputEvent) -> bool:
	if InputMap.has_action(&"pause"):
		return event.is_action_pressed(&"pause")
	# Input system not present (stub): Start / Escape still pause.
	if event is InputEventJoypadButton:
		return event.pressed and event.button_index == JOY_BUTTON_START
	if event is InputEventKey:
		return event.pressed and not event.echo and event.keycode == KEY_ESCAPE
	return false


# --- public API ---------------------------------------------------------
func get_prompt_count() -> int:
	return prompts.get_count() if prompts else 0


func get_selection_card_count() -> int:
	return selection.get_card_count() if selection else 0


func get_alert_count() -> int:
	return alerts.get_count() if alerts else 0


func is_radial_visible() -> bool:
	return radial != null and radial.is_open()


func is_pause_open() -> bool:
	return pause_menu != null and pause_menu.is_open()


func is_tactical_map_open() -> bool:
	return tactical_map != null and tactical_map.is_open()


func is_end_screen_visible() -> bool:
	return end_screen != null and end_screen.is_open()


func is_modal_open() -> bool:
	return is_pause_open() or is_tactical_map_open() or is_end_screen_visible()


func open_pause() -> void:
	if pause_menu == null or is_end_screen_visible():
		return
	close_tactical_map()
	pause_menu.open()


func close_pause() -> void:
	if pause_menu:
		pause_menu.close()


func toggle_pause() -> void:
	if is_pause_open():
		close_pause()
	else:
		open_pause()


func open_tactical_map() -> void:
	if tactical_map and not is_pause_open() and not is_end_screen_visible():
		tactical_map.open()


func close_tactical_map() -> void:
	if tactical_map and tactical_map.is_open():
		tactical_map.close()


func toggle_tactical_map() -> void:
	if is_tactical_map_open():
		close_tactical_map()
	else:
		open_tactical_map()
