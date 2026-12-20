extends Node
## STUB — replaced by the Input agent. Autoload "InputHub": registers the input
## map in code, tracks the active device (PS5 pad vs keyboard+mouse), exposes
## glyph ids for prompts, settings (deadzones, sensitivity, invert, vibration)
## and rumble.

var device: StringName = &"gamepad"     # &"gamepad" | &"kbm" — last device that produced input
var settings: Dictionary = {}

## Glyph id for the binding of `action` on the active (or given) device:
##   gamepad: &"cross" &"circle" &"square" &"triangle" &"l1" &"r1" &"l2" &"r2" &"l3" &"r3"
##            &"dpad_up" &"dpad_down" &"dpad_left" &"dpad_right" &"dpad" &"options" &"create" &"touchpad"
##            &"lstick" &"rstick"
##   kbm:     &"mouse_left" &"mouse_right" &"mouse_middle" &"mouse_wheel" or &"key:<LABEL>" (e.g. &"key:Q")
func glyph_for(action: StringName, for_device: StringName = &"") -> StringName:
	return &"cross"

func is_gamepad() -> bool:
	return device == &"gamepad"

func rumble(weak: float, strong: float, duration: float) -> void:
	pass

func get_setting(key: String, default = null):
	return settings.get(key, default)

func set_setting(key: String, value) -> void:
	settings[key] = value
	Events.settings_changed.emit()

func save_settings() -> void:
	pass
