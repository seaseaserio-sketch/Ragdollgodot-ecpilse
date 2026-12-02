extends CanvasLayer
## Graphics settings menu. Register this script as an AUTOLOAD named "GraphicsMenu"
## (Project > Project Settings > Globals > Autoload) and press F10 (or Start on a
## gamepad) in game. Everything applies live and is saved to user://graphics.cfg.
##
## Only the settings you change are saved, so installing the menu does not override
## what you tuned in the scene (WorldEnvironment, Sun...) until you touch a slider.
## Do NOT give this script a class_name (it would clash with the autoload name).

const CONFIG_PATH := "user://graphics.cfg"
const SHADOW_SIZES: Array[int] = [1024, 2048, 4096, 8192]
const FPS_VALUES: Array[int] = [0, 30, 60, 90, 120, 144, 165, 240]
const CUSTOM_PRESET := 4

## Presets: [Low, Medium, High, Ultra]
const PRESETS := {
	"render_scale": [0.75, 1.0, 1.0, 1.0],
	"scaling_mode": [1, 0, 0, 0],
	"msaa": [0, 0, 2, 2],
	"taa": [false, false, true, true],
	"fxaa": [true, false, false, false],
	"aniso": [1, 2, 3, 4],
	"mesh_lod": [2.0, 1.0, 0.5, 0.0],
	"occlusion": [false, true, true, true],
	"shadows": [true, true, true, true],
	"shadow_res": [0, 1, 2, 3],
	"shadow_soft": [0, 2, 3, 5],
	"shadow_splits": [0, 0, 1, 1],
	"shadow_dist": [40.0, 60.0, 90.0, 120.0],
	"ssao": [false, true, true, true],
	"ssao_q": [0, 1, 2, 4],
	"ssil": [false, false, false, true],
	"ssil_q": [0, 1, 2, 3],
	"ssr": [false, false, true, true],
	"sdfgi": [false, false, false, true],
	"vfog": [false, false, true, true],
	"fog": [false, true, true, true],
	"dof": [false, false, false, true],
}

var s: Dictionary = {} ## Current values
var defaults: Dictionary = {} ## Values found in the project when the game started
var controls: Dictionary = {}
var value_labels: Dictionary = {}
var defs: Array = []
var defs_by_key: Dictionary = {}

var _open: bool = false
var _pending: bool = false
var _defaults_read: bool = false
var _applied_window: int = -1
var _prev_mouse: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
var _we: WorldEnvironment
var _env: Environment
var _suns: Array[DirectionalLight3D] = []
var _root: Control
var _panel: PanelContainer
var _title: Label


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_make_defs()
	_build_ui()
	get_tree().node_added.connect(_on_node_added)


func _process(_delta: float) -> void:
	if _open:
		_title.text = "Graphics Settings        %d FPS" % int(Engine.get_frames_per_second())


func _input(event: InputEvent) -> void:
	var toggle_pressed: bool = false
	if event is InputEventKey:
		var k := event as InputEventKey
		toggle_pressed = k.pressed and not k.echo and k.keycode == KEY_F10
	elif event is InputEventJoypadButton:
		var j := event as InputEventJoypadButton
		toggle_pressed = j.pressed and j.button_index == JOY_BUTTON_START
	if toggle_pressed:
		toggle()
		get_viewport().set_input_as_handled()
	elif _open and event.is_action_pressed("ui_cancel"):
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	if s.is_empty() and not _open:
		return # the game has not finished loading yet
	_open = not _open
	_root.visible = _open
	get_tree().paused = _open
	if _open:
		_prev_mouse = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		Input.mouse_mode = _prev_mouse


# --------------------------------------------------------------------------- #
# Setting definitions
# --------------------------------------------------------------------------- #

func _opt(tab: String, key: String, label: String, options: Array) -> void:
	defs.append({"tab": tab, "key": key, "label": label, "type": "option", "options": options})


func _tog(tab: String, key: String, label: String) -> void:
	defs.append({"tab": tab, "key": key, "label": label, "type": "toggle"})


func _sld(tab: String, key: String, label: String, lo: float, hi: float, step: float, fmt: String) -> void:
	defs.append({"tab": tab, "key": key, "label": label, "type": "slider",
			"min": lo, "max": hi, "step": step, "fmt": fmt})


func _make_defs() -> void:
	_opt("Display", "window_mode", "Window mode", ["Windowed", "Borderless windowed", "Fullscreen", "Exclusive fullscreen"])
	_opt("Display", "vsync", "VSync", ["Disabled", "Enabled", "Adaptive", "Mailbox"])
	_opt("Display", "max_fps", "Max FPS", ["Unlimited", "30", "60", "90", "120", "144", "165", "240"])
	_sld("Display", "render_scale", "3D resolution scale", 0.5, 1.5, 0.05, "%.2fx")
	_opt("Display", "scaling_mode", "Upscaling", ["Bilinear", "FSR 1.0", "FSR 2.2"])
	_sld("Display", "fov", "Field of view", 50.0, 110.0, 1.0, "%.0f deg")

	_opt("Quality", "preset", "Quality preset", ["Low", "Medium", "High", "Ultra", "Custom"])
	_opt("Quality", "msaa", "Anti-aliasing (MSAA)", ["Off", "2x", "4x", "8x"])
	_tog("Quality", "taa", "Temporal anti-aliasing (TAA)")
	_tog("Quality", "fxaa", "FXAA")
	_opt("Quality", "aniso", "Anisotropic filtering", ["Off", "2x", "4x", "8x", "16x"])
	_sld("Quality", "mesh_lod", "Mesh LOD threshold (lower = more detail)", 0.0, 4.0, 0.1, "%.1f")
	_tog("Quality", "occlusion", "Occlusion culling")
	_tog("Quality", "debanding", "Debanding")

	_tog("Shadows", "shadows", "Sun shadows")
	_opt("Shadows", "shadow_res", "Shadow resolution", ["1024", "2048", "4096", "8192"])
	_opt("Shadows", "shadow_soft", "Shadow softness", ["Hard", "Soft very low", "Soft low", "Soft medium", "Soft high", "Soft ultra"])
	_opt("Shadows", "shadow_splits", "Shadow cascades", ["2 splits", "4 splits"])
	_sld("Shadows", "shadow_dist", "Shadow distance", 20.0, 300.0, 5.0, "%.0f m")

	_tog("Effects", "ssao", "Ambient occlusion (SSAO)")
	_opt("Effects", "ssao_q", "SSAO quality", ["Very low", "Low", "Medium", "High", "Ultra"])
	_tog("Effects", "ssil", "Indirect lighting (SSIL)")
	_opt("Effects", "ssil_q", "SSIL quality", ["Very low", "Low", "Medium", "High", "Ultra"])
	_tog("Effects", "ssr", "Screen space reflections")
	_tog("Effects", "sdfgi", "Global illumination (SDFGI)")
	_tog("Effects", "vfog", "Volumetric fog")
	_tog("Effects", "fog", "Fog")
	_tog("Effects", "dof", "Depth of field (far blur)")
	_tog("Effects", "glow", "Glow / bloom")

	_sld("Image", "brightness", "Brightness", 0.5, 1.5, 0.01, "%.2f")
	_sld("Image", "contrast", "Contrast", 0.5, 1.5, 0.01, "%.2f")
	_sld("Image", "saturation", "Saturation", 0.0, 2.0, 0.01, "%.2f")
	_sld("Image", "exposure", "Exposure", 0.3, 2.0, 0.01, "%.2f")

	for d in defs:
		var dd: Dictionary = d
		defs_by_key[dd["key"]] = dd


# --------------------------------------------------------------------------- #
# UI
# --------------------------------------------------------------------------- #

func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.visible = false
	add_child(_root)

	# Docked to the left so the game stays visible while you tweak it.
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	_panel.offset_left = 16.0
	_panel.offset_top = 16.0
	_panel.offset_right = 560.0
	_panel.offset_bottom = -16.0
	_root.add_child(_panel)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 12)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	_title = Label.new()
	_title.text = "Graphics Settings"
	_title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(_title)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(tabs)

	var tab_boxes: Dictionary = {}
	for d in defs:
		var dd: Dictionary = d
		var tab: String = dd["tab"]
		if not tab_boxes.has(tab):
			var scroll := ScrollContainer.new()
			scroll.name = tab
			scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			tabs.add_child(scroll)
			var box := VBoxContainer.new()
			box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			box.add_theme_constant_override("separation", 6)
			scroll.add_child(box)
			tab_boxes[tab] = box
		_add_row(tab_boxes[tab], dd)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	vbox.add_child(buttons)
	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.pressed.connect(_on_reset)
	buttons.add_child(reset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	var close := Button.new()
	close.text = "Close (F10)"
	close.pressed.connect(toggle)
	buttons.add_child(close)

	# Phones have no F10: add a small always-visible button.
	if OS.has_feature("mobile"):
		var open_btn := Button.new()
		open_btn.text = "Graphics"
		open_btn.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		open_btn.pressed.connect(toggle)
		add_child(open_btn)


func _add_row(parent: Control, def: Dictionary) -> void:
	var key: String = def["key"]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)

	var label := Label.new()
	label.text = def["label"]
	label.custom_minimum_size.x = 230.0
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)

	var type: String = def["type"]
	if type == "option":
		var ob := OptionButton.new()
		for o in def["options"]:
			ob.add_item(String(o))
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ob.item_selected.connect(_on_option.bind(key))
		row.add_child(ob)
		controls[key] = ob
	elif type == "toggle":
		var cb := CheckButton.new()
		cb.text = "On"
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.toggled.connect(_on_toggle.bind(key))
		row.add_child(cb)
		controls[key] = cb
	else:
		var hs := HSlider.new()
		hs.min_value = def["min"]
		hs.max_value = def["max"]
		hs.step = def["step"]
		hs.custom_minimum_size.x = 150.0
		hs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hs.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hs.value_changed.connect(_on_slider.bind(key))
		row.add_child(hs)
		controls[key] = hs
		var vl := Label.new()
		vl.custom_minimum_size.x = 64.0
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(vl)
		value_labels[key] = vl


func _refresh_ui() -> void:
	for d in defs:
		var def: Dictionary = d
		var key: String = def["key"]
		if not s.has(key) or not controls.has(key):
			continue
		var type: String = def["type"]
		if type == "option":
			(controls[key] as OptionButton).select(int(s[key]))
		elif type == "toggle":
			(controls[key] as CheckButton).set_pressed_no_signal(bool(s[key]))
		else:
			(controls[key] as HSlider).set_value_no_signal(float(s[key]))
			_update_value_label(key)


func _update_value_label(key: String) -> void:
	var def: Dictionary = defs_by_key[key]
	var fmt: String = def["fmt"]
	(value_labels[key] as Label).text = fmt % float(s[key])


# --------------------------------------------------------------------------- #
# Callbacks
# --------------------------------------------------------------------------- #

func _on_option(index: int, key: String) -> void:
	s[key] = index
	if key == "preset":
		if index < CUSTOM_PRESET:
			_apply_preset(index)
			_refresh_ui()
		_apply_all()
		_save()
		return
	_after_change()


func _on_toggle(pressed: bool, key: String) -> void:
	s[key] = pressed
	_after_change()


func _on_slider(value: float, key: String) -> void:
	s[key] = value
	_update_value_label(key)
	_after_change()


func _after_change() -> void:
	if int(s["preset"]) != CUSTOM_PRESET:
		s["preset"] = CUSTOM_PRESET
		(controls["preset"] as OptionButton).select(CUSTOM_PRESET)
	_apply_all()
	_save()


func _apply_preset(index: int) -> void:
	for key in PRESETS:
		var values: Array = PRESETS[key]
		s[key] = values[index]
	s["preset"] = index


func _on_reset() -> void:
	s = defaults.duplicate()
	if FileAccess.file_exists(CONFIG_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CONFIG_PATH))
	_refresh_ui()
	_apply_all()


# --------------------------------------------------------------------------- #
# Hooking into the running scene
# --------------------------------------------------------------------------- #

func _on_node_added(node: Node) -> void:
	# A new scene root was added (game start or scene reload): re-apply after it settled.
	if node.get_parent() == get_tree().root and node != self and not _pending:
		_pending = true
		_attach_later()


func _attach_later() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	_pending = false
	if get_tree().current_scene == null:
		return
	_find_scene_nodes()
	if not _defaults_read:
		_read_defaults()
		_load_config()
		_defaults_read = true
		_refresh_ui()
	_apply_all()


func _find_scene_nodes() -> void:
	var root: Node = get_tree().root
	var wes: Array[Node] = root.find_children("*", "WorldEnvironment", true, false)
	_we = null
	_env = null
	if not wes.is_empty():
		_we = wes[0] as WorldEnvironment
		_env = _we.environment
	_suns.clear()
	for n in root.find_children("*", "DirectionalLight3D", true, false):
		_suns.append(n as DirectionalLight3D)


func _read_defaults() -> void:
	var vp: Viewport = get_viewport()
	var d: Dictionary = {}

	var wm: int = DisplayServer.window_get_mode()
	if wm == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		d["window_mode"] = 3
	elif wm == DisplayServer.WINDOW_MODE_FULLSCREEN:
		d["window_mode"] = 2
	elif DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS):
		d["window_mode"] = 1
	else:
		d["window_mode"] = 0
	_applied_window = int(d["window_mode"])
	d["vsync"] = int(DisplayServer.window_get_vsync_mode())
	d["max_fps"] = maxi(FPS_VALUES.find(Engine.max_fps), 0)
	d["render_scale"] = vp.scaling_3d_scale
	d["scaling_mode"] = int(vp.scaling_3d_mode)
	var cam: Camera3D = vp.get_camera_3d()
	d["fov"] = cam.fov if cam != null else 72.0

	d["msaa"] = int(vp.msaa_3d)
	d["taa"] = vp.use_taa
	d["fxaa"] = vp.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA
	d["aniso"] = int(vp.anisotropic_filtering_level)
	d["mesh_lod"] = vp.mesh_lod_threshold
	d["occlusion"] = vp.use_occlusion_culling
	d["debanding"] = vp.use_debanding

	var sun: DirectionalLight3D = null
	if not _suns.is_empty():
		sun = _suns[0]
	d["shadows"] = sun.shadow_enabled if sun != null else true
	var size: int = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096))
	d["shadow_res"] = maxi(SHADOW_SIZES.find(size), 0)
	d["shadow_soft"] = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 2))
	d["shadow_splits"] = 1 if (sun != null and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS) else 0
	d["shadow_dist"] = sun.directional_shadow_max_distance if sun != null else 90.0

	d["ssao"] = _env.ssao_enabled if _env != null else false
	d["ssil"] = _env.ssil_enabled if _env != null else false
	d["ssr"] = _env.ssr_enabled if _env != null else false
	d["sdfgi"] = _env.sdfgi_enabled if _env != null else false
	d["vfog"] = _env.volumetric_fog_enabled if _env != null else false
	d["fog"] = _env.fog_enabled if _env != null else false
	d["glow"] = _env.glow_enabled if _env != null else false
	d["ssao_q"] = int(ProjectSettings.get_setting("rendering/environment/ssao/quality", 2))
	d["ssil_q"] = int(ProjectSettings.get_setting("rendering/environment/ssil/quality", 2))
	var attrs: CameraAttributesPractical = null
	if _we != null:
		attrs = _we.camera_attributes as CameraAttributesPractical
	d["dof"] = attrs.dof_blur_far_enabled if attrs != null else false

	d["brightness"] = _env.adjustment_brightness if _env != null else 1.0
	d["contrast"] = _env.adjustment_contrast if _env != null else 1.0
	d["saturation"] = _env.adjustment_saturation if _env != null else 1.0
	d["exposure"] = _env.tonemap_exposure if _env != null else 1.0
	d["preset"] = CUSTOM_PRESET

	defaults = d
	s = d.duplicate()


# --------------------------------------------------------------------------- #
# Save / load
# --------------------------------------------------------------------------- #

func _save() -> void:
	var cfg := ConfigFile.new()
	for key in s:
		if defaults.has(key) and s[key] != defaults[key]:
			cfg.set_value("graphics", key, s[key])
	cfg.save(CONFIG_PATH)


func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	if not cfg.has_section("graphics"):
		return
	for key in cfg.get_section_keys("graphics"):
		if s.has(key):
			s[key] = cfg.get_value("graphics", key)


# --------------------------------------------------------------------------- #
# Applying settings
# --------------------------------------------------------------------------- #

func _apply_all() -> void:
	if s.is_empty():
		return
	_apply_display()
	_apply_quality()
	_apply_shadows()
	_apply_effects()
	_apply_image()


func _apply_display() -> void:
	var vp: Viewport = get_viewport()
	if not OS.has_feature("mobile"):
		_apply_window()
		DisplayServer.window_set_vsync_mode(int(s["vsync"]) as DisplayServer.VSyncMode)
	Engine.max_fps = FPS_VALUES[int(s["max_fps"])]

	var mode: int = int(s["scaling_mode"])
	vp.scaling_3d_mode = mode as Viewport.Scaling3DMode
	var scale_value: float = float(s["render_scale"])
	if mode != 0:
		scale_value = minf(scale_value, 1.0) # FSR only upscales
	vp.scaling_3d_scale = scale_value

	var cam: Camera3D = vp.get_camera_3d()
	if cam != null:
		cam.fov = float(s["fov"])


func _apply_window() -> void:
	var idx: int = int(s["window_mode"])
	if idx == _applied_window:
		return
	_applied_window = idx
	match idx:
		0:
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		1:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
			var screen: int = DisplayServer.window_get_current_screen()
			DisplayServer.window_set_position(DisplayServer.screen_get_position(screen))
			DisplayServer.window_set_size(DisplayServer.screen_get_size(screen))
		2:
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		3:
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)


func _apply_quality() -> void:
	var vp: Viewport = get_viewport()
	vp.msaa_3d = int(s["msaa"]) as Viewport.MSAA
	vp.use_taa = bool(s["taa"])
	if bool(s["fxaa"]):
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	else:
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.anisotropic_filtering_level = int(s["aniso"]) as Viewport.AnisotropicFiltering
	vp.mesh_lod_threshold = float(s["mesh_lod"])
	vp.use_occlusion_culling = bool(s["occlusion"])
	vp.use_debanding = bool(s["debanding"])


func _apply_shadows() -> void:
	RenderingServer.directional_shadow_atlas_set_size(SHADOW_SIZES[int(s["shadow_res"])], true)
	var soft: int = int(s["shadow_soft"])
	RenderingServer.directional_soft_shadow_filter_set_quality(soft as RenderingServer.ShadowQuality)
	RenderingServer.positional_soft_shadow_filter_set_quality(soft as RenderingServer.ShadowQuality)
	for sun in _suns:
		if not is_instance_valid(sun):
			continue
		sun.shadow_enabled = bool(s["shadows"])
		if int(s["shadow_splits"]) == 1:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		else:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = float(s["shadow_dist"])


func _apply_effects() -> void:
	var ssao_q: int = int(s["ssao_q"])
	var ssil_q: int = int(s["ssil_q"])
	RenderingServer.environment_set_ssao_quality(
			ssao_q as RenderingServer.EnvironmentSSAOQuality, ssao_q < 3, 0.5, 2, 50.0, 300.0)
	RenderingServer.environment_set_ssil_quality(
			ssil_q as RenderingServer.EnvironmentSSILQuality, ssil_q < 3, 0.5, 4, 50.0, 300.0)
	if _env != null:
		_env.ssao_enabled = bool(s["ssao"])
		_env.ssil_enabled = bool(s["ssil"])
		_env.ssr_enabled = bool(s["ssr"])
		_env.sdfgi_enabled = bool(s["sdfgi"])
		_env.volumetric_fog_enabled = bool(s["vfog"])
		_env.fog_enabled = bool(s["fog"])
		_env.glow_enabled = bool(s["glow"])
	if _we != null:
		var attrs := _we.camera_attributes as CameraAttributesPractical
		if attrs != null:
			attrs.dof_blur_far_enabled = bool(s["dof"])


func _apply_image() -> void:
	if _env == null:
		return
	_env.adjustment_enabled = true
	_env.adjustment_brightness = float(s["brightness"])
	_env.adjustment_contrast = float(s["contrast"])
	_env.adjustment_saturation = float(s["saturation"])
	_env.tonemap_exposure = float(s["exposure"])
