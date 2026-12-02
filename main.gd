extends Node3D
## Scene-driven sandbox. The map, player spawn, dummies and props live in
## main.tscn so you can edit them in the Godot editor. This script only wires up
## input, the HUD, explosions and the optional touch controls.

const HELP_TEXT := "WASD move   Shift sprint   Space jump   Mouse look\n" \
		+ "R ragdoll / get up   F launch yourself   LMB throw ball   G explosion\n" \
		+ "V drop a dummy   T restart   Esc free mouse\n" \
		+ "Land from a big height and you'll fall apart too."
const HELP_TOUCH := "Left stick: move   Drag right side: look\nJUMP / RUN / R ragdoll / F launch / BALL / G / V / T"
## Set to true to show the touch controls on desktop (also enable
## Project Settings > Input Devices > Pointing > Emulate Touch From Mouse to test with the mouse).
const FORCE_TOUCH_UI := false
const CREDITS_TEXT := "Character: \"ALS Ragdoll\" (CC-BY-4.0) - see CREDITS.md"

@onready var player: Player = $Player

var state_label: Label
var touch_mode: bool = false
var lite: bool = false ## Lighter settings for phones.
var overlay: TouchOverlay
var dropped: Array[Dummy] = []


func _ready() -> void:
	touch_mode = FORCE_TOUCH_UI or OS.has_feature("mobile") \
			or (OS.has_feature("web") and DisplayServer.is_touchscreen_available())
	lite = touch_mode
	_setup_input()
	if lite:
		_apply_lite_settings()
	else:
		_apply_max_settings()
	_build_hud()
	if touch_mode:
		_build_touch_controls()
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	state_label.text = "%s   %.1f m/s" % [player.get_state_name(), player.get_speed()]


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart"):
		get_tree().reload_current_scene()
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("explode"):
		_explode_at_crosshair()
	elif event.is_action_pressed("spawn_dummy"):
		_drop_dummy()
	elif not touch_mode and event is InputEventMouseButton and event.pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## PC: everything the engine offers (see also project.godot and the Environment in main.tscn).
func _apply_max_settings() -> void:
	var vp := get_viewport()
	vp.msaa_3d = Viewport.MSAA_4X
	vp.use_taa = true
	vp.use_debanding = true
	vp.use_occlusion_culling = true
	vp.mesh_lod_threshold = 0.0 # never reduce mesh detail
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


## Phones: cheaper physics rate and no expensive post-processing.
func _apply_lite_settings() -> void:
	Engine.physics_ticks_per_second = 60
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null and we.environment != null:
		var env: Environment = we.environment
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = false
		env.glow_enabled = false
		env.fog_enabled = false
		env.volumetric_fog_enabled = false
		env.adjustment_enabled = false
	var sun := get_node_or_null("Sun") as DirectionalLight3D
	if sun != null:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 45.0


# --------------------------------------------------------------------------- #
# Input map (registered from code so it works across engine versions)
# --------------------------------------------------------------------------- #

func _setup_input() -> void:
	_action("move_forward", [KEY_W, KEY_UP], [], [[JOY_AXIS_LEFT_Y, -1.0]])
	_action("move_back", [KEY_S, KEY_DOWN], [], [[JOY_AXIS_LEFT_Y, 1.0]])
	_action("move_left", [KEY_A, KEY_LEFT], [], [[JOY_AXIS_LEFT_X, -1.0]])
	_action("move_right", [KEY_D, KEY_RIGHT], [], [[JOY_AXIS_LEFT_X, 1.0]])
	_action("look_up", [], [], [[JOY_AXIS_RIGHT_Y, -1.0]])
	_action("look_down", [], [], [[JOY_AXIS_RIGHT_Y, 1.0]])
	_action("look_left", [], [], [[JOY_AXIS_RIGHT_X, -1.0]])
	_action("look_right", [], [], [[JOY_AXIS_RIGHT_X, 1.0]])
	_action("jump", [KEY_SPACE], [JOY_BUTTON_A])
	_action("sprint", [KEY_SHIFT], [JOY_BUTTON_LEFT_STICK])
	_action("toggle_ragdoll", [KEY_R], [JOY_BUTTON_Y])
	_action("launch", [KEY_F], [JOY_BUTTON_X])
	_action("explode", [KEY_G], [JOY_BUTTON_B])
	_action("shoot", [], [], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]], [MOUSE_BUTTON_LEFT])
	_action("spawn_dummy", [KEY_V], [JOY_BUTTON_RIGHT_SHOULDER])
	_action("restart", [KEY_T], [JOY_BUTTON_BACK])


func _action(action: StringName, keys: Array = [], buttons: Array = [],
		axes: Array = [], mouse_buttons: Array = []) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.25)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	for b in buttons:
		var ev := InputEventJoypadButton.new()
		ev.button_index = b
		InputMap.action_add_event(action, ev)
	for a in axes:
		var ev := InputEventJoypadMotion.new()
		ev.axis = a[0]
		ev.axis_value = a[1]
		InputMap.action_add_event(action, ev)
	for m in mouse_buttons:
		var ev := InputEventMouseButton.new()
		ev.button_index = m
		InputMap.action_add_event(action, ev)


# --------------------------------------------------------------------------- #
# HUD
# --------------------------------------------------------------------------- #

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	var help := _hud_label(HELP_TOUCH if touch_mode else HELP_TEXT)
	if touch_mode:
		help.add_theme_font_size_override("font_size", 14)
	help.position = Vector2(16, 12)
	layer.add_child(help)

	state_label = _hud_label("")
	state_label.position = Vector2(16, 120)
	state_label.add_theme_font_size_override("font_size", 24)
	layer.add_child(state_label)

	var credits := _hud_label(CREDITS_TEXT)
	credits.add_theme_font_size_override("font_size", 12)
	credits.position = Vector2(16, get_viewport().get_visible_rect().size.y - 28)
	layer.add_child(credits)

	var cross := _hud_label("+")
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(cross)


func _hud_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	return label


# --------------------------------------------------------------------------- #
# Explosions and dropped dummies
# --------------------------------------------------------------------------- #

func _explode_at_crosshair() -> void:
	var cam: Camera3D = player.camera
	var from: Vector3 = cam.global_position
	var to: Vector3 = from - cam.global_transform.basis.z * 60.0
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	query.exclude = [player.get_rid()]
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	var origin: Vector3 = to
	if not hit.is_empty():
		origin = hit["position"]
	_explosion(origin, 14.0, 260.0)


func _explosion(origin: Vector3, radius: float, strength: float) -> void:
	for n in get_tree().get_nodes_in_group("props"):
		var rb := n as RigidBody3D
		if rb == null:
			continue
		var d: Vector3 = rb.global_position - origin
		var dist: float = d.length()
		if dist > radius:
			continue
		var falloff: float = 1.0 - dist / radius
		var dir: Vector3 = (d.normalized() + Vector3.UP * 0.4).normalized()
		rb.apply_central_impulse(dir * strength * falloff * rb.mass * 0.1)
	player.blast(origin, radius, strength)
	for n in get_tree().get_nodes_in_group("dummies"):
		var dummy := n as Dummy
		if dummy != null:
			dummy.blast(origin, radius, strength)

	# Quick flash.
	var flash := OmniLight3D.new()
	flash.light_energy = 8.0
	flash.omni_range = radius
	flash.light_color = Color(1.0, 0.7, 0.3)
	add_child(flash)
	flash.global_position = origin + Vector3.UP * 0.5
	var tween := create_tween()
	tween.tween_property(flash, "light_energy", 0.0, 0.3)
	tween.tween_callback(flash.queue_free)


func _drop_dummy() -> void:
	var cam: Camera3D = player.camera
	var d := Dummy.new()
	d.snap_to_ground = false
	d.start_ragdolled = true
	d.facing_yaw_degrees = randf_range(-180.0, 180.0)
	d.tint = Color.from_hsv(randf_range(0.0, 0.12), 0.85, 1.0)
	d.position = player.global_position + (-cam.global_transform.basis.z) * 6.0 + Vector3.UP * 10.0
	add_child(d)
	dropped.append(d)
	if dropped.size() > 30:
		var oldest: Dummy = dropped.pop_front()
		if is_instance_valid(oldest):
			oldest.queue_free()


# --------------------------------------------------------------------------- #
# Touch controls (phones / tablets)
# --------------------------------------------------------------------------- #

func _build_touch_controls() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	overlay = TouchOverlay.new()
	overlay.player = player
	layer.add_child(overlay)


## Floating move stick on the left, camera drag on the right, round buttons.
## Everything is sent through the normal input actions, so player.gd needs no changes.
class TouchOverlay extends Control:
	var player: Player
	var look_sensitivity: float = 0.005
	var stick_radius: float = 80.0
	var joy_touch: int = -1
	var joy_center: Vector2 = Vector2.ZERO
	var joy_pos: Vector2 = Vector2.ZERO
	var look_touch: int = -1
	var held: Dictionary = {} ## touch index -> button index
	var last_strength: Dictionary = {}
	var buttons: Array = []

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(_layout)
		_layout()

	func _layout() -> void:
		var u: float = minf(size.x, size.y) / 100.0
		var w: float = size.x
		var h: float = size.y
		stick_radius = 12.0 * u
		buttons.clear()
		buttons.append({"label": "JUMP", "pos": Vector2(w - 14.0 * u, h - 18.0 * u), "r": 9.0 * u, "action": &"jump"})
		buttons.append({"label": "RUN", "pos": Vector2(w - 32.0 * u, h - 10.0 * u), "r": 6.5 * u, "action": &"sprint"})
		buttons.append({"label": "R", "pos": Vector2(w - 32.0 * u, h - 28.0 * u), "r": 6.0 * u, "action": &"toggle_ragdoll"})
		buttons.append({"label": "F", "pos": Vector2(w - 14.0 * u, h - 40.0 * u), "r": 5.5 * u, "action": &"launch"})
		buttons.append({"label": "BALL", "pos": Vector2(w - 50.0 * u, h - 17.0 * u), "r": 6.0 * u, "action": &"throw"})
		buttons.append({"label": "G", "pos": Vector2(w - 48.0 * u, h - 34.0 * u), "r": 5.5 * u, "action": &"explode"})
		buttons.append({"label": "V", "pos": Vector2(w - 12.0 * u, 10.0 * u), "r": 5.0 * u, "action": &"spawn_dummy"})
		buttons.append({"label": "T", "pos": Vector2(w - 26.0 * u, 10.0 * u), "r": 4.5 * u, "action": &"restart"})
		queue_redraw()

	func _input(event: InputEvent) -> void:
		if not visible:
			return
		if event is InputEventScreenTouch:
			var t := event as InputEventScreenTouch
			if t.pressed:
				_touch_down(t.index, t.position)
			else:
				_touch_up(t.index)
		elif event is InputEventScreenDrag:
			var d := event as InputEventScreenDrag
			_touch_move(d.index, d.position, d.relative)

	func _button_at(pos: Vector2) -> int:
		for i in buttons.size():
			var b: Dictionary = buttons[i]
			var c: Vector2 = b["pos"]
			var r: float = b["r"]
			if pos.distance_to(c) <= r * 1.25:
				return i
		return -1

	func _touch_down(index: int, pos: Vector2) -> void:
		var b: int = _button_at(pos)
		if b >= 0:
			held[index] = b
			_press_button(b, true)
		elif joy_touch == -1 and pos.x < size.x * 0.42 and pos.y > size.y * 0.25:
			joy_touch = index
			joy_center = pos
			joy_pos = pos
		elif look_touch == -1 and pos.x >= size.x * 0.35:
			look_touch = index
		queue_redraw()

	func _touch_up(index: int) -> void:
		if held.has(index):
			_press_button(held[index], false)
			held.erase(index)
		if index == joy_touch:
			joy_touch = -1
			_apply_stick(Vector2.ZERO)
		if index == look_touch:
			look_touch = -1
		queue_redraw()

	func _touch_move(index: int, pos: Vector2, rel: Vector2) -> void:
		if index == joy_touch:
			var v: Vector2 = pos - joy_center
			if v.length() > stick_radius:
				v = v.normalized() * stick_radius
				joy_center = pos - v # the base follows the thumb
			joy_pos = joy_center + v
			_apply_stick(v / stick_radius)
			queue_redraw()
		elif index == look_touch and player != null:
			player.cam_yaw -= rel.x * look_sensitivity
			player.cam_pitch = clampf(player.cam_pitch - rel.y * look_sensitivity, -1.25, 0.9)

	func _apply_stick(vec: Vector2) -> void:
		var v: Vector2 = vec
		if v.length() < 0.15:
			v = Vector2.ZERO
		_set_action(&"move_left", maxf(-v.x, 0.0))
		_set_action(&"move_right", maxf(v.x, 0.0))
		_set_action(&"move_forward", maxf(-v.y, 0.0))
		_set_action(&"move_back", maxf(v.y, 0.0))

	func _press_button(i: int, pressed: bool) -> void:
		var b: Dictionary = buttons[i]
		var action: StringName = b["action"]
		if action == &"throw":
			if pressed and player != null:
				player._throw_ball()
		else:
			_set_action(action, 1.0 if pressed else 0.0)

	func _set_action(action: StringName, strength: float) -> void:
		var prev: float = last_strength.get(action, 0.0)
		if is_equal_approx(prev, strength):
			return
		last_strength[action] = strength
		var ev := InputEventAction.new()
		ev.action = action
		ev.pressed = strength > 0.0
		ev.strength = strength
		Input.parse_input_event(ev)

	func _draw() -> void:
		var font: Font = ThemeDB.fallback_font
		var fs: int = maxi(int(minf(size.x, size.y) * 0.04), 12)
		var base: Vector2 = joy_center
		var knob: Vector2 = joy_pos
		if joy_touch == -1:
			base = Vector2(stick_radius * 1.8, size.y - stick_radius * 1.8)
			knob = base
		draw_circle(base, stick_radius, Color(1, 1, 1, 0.10))
		draw_arc(base, stick_radius, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0)
		draw_circle(knob, stick_radius * 0.45, Color(1, 1, 1, 0.30))
		var down_buttons: Array = held.values()
		for i in buttons.size():
			var b: Dictionary = buttons[i]
			var c: Vector2 = b["pos"]
			var r: float = b["r"]
			var label: String = b["label"]
			var down: bool = down_buttons.has(i)
			draw_circle(c, r, Color(1, 1, 1, 0.32 if down else 0.14))
			draw_arc(c, r, 0.0, TAU, 32, Color(1, 1, 1, 0.5), 2.5)
			draw_string(font, c + Vector2(-r, fs * 0.35), label,
					HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, Color(1, 1, 1, 0.9))
