extends Control
## STUB — replaced by the UI agent. Main menu + skirmish setup + settings.
## Emits Events.start_match_requested(config) (start from Game.default_config()).

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var b := Button.new()
	b.text = "Start Skirmish"
	b.pressed.connect(func(): Events.start_match_requested.emit(Game.default_config()))
	add_child(b)
	b.grab_focus()
