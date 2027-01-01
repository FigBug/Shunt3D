class_name InputManager
extends RefCounted
## Maps player slots onto game controllers (and optionally the keyboard for
## slot 1), and samples them into GameTypes.PlayerInput each frame.
##
## Controller (Xbox naming): left stick / d-pad up-down = throttle,
## Y = throw switch, B = uncouple, X = horn (boost).
## Keyboard (P1): W/S or Up/Down = throttle, Space = throw switch,
## X or Shift = uncouple, H or Enter = horn.

const Types := preload("res://scripts/game_types.gd")

var keyboard_slot: int = -1   # slot driven by the keyboard, -1 = none


## Device id of the joypad assigned to a slot, or -1.
static func joypad_for_slot(slot: int) -> int:
	var pads := Input.get_connected_joypads()
	if slot < pads.size():
		return pads[slot]
	return -1


func slot_is_human(slot: int) -> bool:
	return joypad_for_slot(slot) >= 0 or slot == keyboard_slot


func slot_label(slot: int) -> String:
	var pad := joypad_for_slot(slot) >= 0
	if pad and slot == keyboard_slot:
		return "Pad + Keys"
	if pad:
		return "Pad"
	if slot == keyboard_slot:
		return "Keys"
	return "AI"


func sample(slot: int) -> Types.PlayerInput:
	var inp := Types.PlayerInput.new()
	var dev := joypad_for_slot(slot)
	if dev >= 0:
		var throttle := -Input.get_joy_axis(dev, JOY_AXIS_LEFT_Y)
		if Input.is_joy_button_pressed(dev, JOY_BUTTON_DPAD_UP):
			throttle = 1.0
		if Input.is_joy_button_pressed(dev, JOY_BUTTON_DPAD_DOWN):
			throttle = -1.0
		inp.throttle = clampf(throttle, -1.0, 1.0)
		inp.flip_held = Input.is_joy_button_pressed(dev, JOY_BUTTON_Y)
		inp.uncouple_held = Input.is_joy_button_pressed(dev, JOY_BUTTON_B)
		inp.horn_held = Input.is_joy_button_pressed(dev, JOY_BUTTON_X)
	if slot == keyboard_slot:
		var t := 0.0
		if Input.is_physical_key_pressed(KEY_UP) or Input.is_physical_key_pressed(KEY_W):
			t += 1.0
		if Input.is_physical_key_pressed(KEY_DOWN) or Input.is_physical_key_pressed(KEY_S):
			t -= 1.0
		if t != 0.0:
			inp.throttle = t
		inp.flip_held = inp.flip_held or Input.is_physical_key_pressed(KEY_SPACE)
		inp.uncouple_held = inp.uncouple_held or Input.is_physical_key_pressed(KEY_X) \
			or Input.is_physical_key_pressed(KEY_SHIFT)
		inp.horn_held = inp.horn_held or Input.is_physical_key_pressed(KEY_H) \
			or Input.is_physical_key_pressed(KEY_ENTER)
	return inp


## True when any connected controller has the given button down.
static func any_pad_button(button: int) -> bool:
	for dev in Input.get_connected_joypads():
		if Input.is_joy_button_pressed(dev, button):
			return true
	return false
