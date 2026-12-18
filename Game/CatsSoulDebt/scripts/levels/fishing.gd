class_name FishingController
extends Node3D
## Рыбалка у пристаней и берегов вокруг Ивового Брода (fishing_rod + DeepWater):
## три фиксированные пристани (Клаус, Ода, мельница) и любой ровный сухой берег у воды.
## Петля: IDLE → WAIT_BITE → BITE → REEL → улов (окунь / карась / щука) + реплики Клауса И-05.

const DATA := preload("res://scripts/data/village_quests.gd")
const FONT := preload("res://assets/fonts/public_pixel/PublicPixel.ttf")
const PAPER := preload("res://assets/ui/panel_torn.png")

const EXCLUDED_SURFACES := ["Bridge_stone", "Bridge_cobble", "Bridge_wood"]
const DOCK_SPECS := [
	{"id": "klaus", "poi": "poi-hermit", "npc_id": "klaus"},
	{"id": "oda", "poi": "poi-pier", "npc_id": "oda"},
	{"id": "mill", "poi": "poi-mill", "npc_id": ""},
]
const DOCK_RADIUS := 2.6
const SHORE_DISTS := [2.8, 3.4, 2.2, 4.0, 4.6]
const DOCK_DISTS := [3.4, 4.0, 2.8, 4.6]
const SHORE_ANGLES := [0.0, 0.45, -0.45, 0.9, -0.9]
const BITE_WINDOW := 2.2
const REEL_TIME_MAX := 7.0
const REEL_START := 0.35
const REEL_TAP := 0.15
const REEL_HOLD_RATE := 0.52
const REEL_DECAY_RATE := 0.16
const KLAUS_CHATTER_RANGE := 18.0

enum State { IDLE, WAIT_BITE, BITE, REEL }

var player: CharacterBody3D
var deep_water: DeepWater
var geometry: Node3D
var world: Node3D

## Хуки для автотестов (значения по умолчанию — обычный игровой режим).
var test_bite_delay: float = -1.0
var test_forced_catch: String = ""

var state: State = State.IDLE
var reel_progress: float = 0.0

var _spots: Dictionary = {}
var _discovered: bool = false
var _discover_frames: int = 2
var _locked_player: bool = false
var _interactables: Array[Node] = []
var _interactables_scanned: bool = false
var _active_spot: Dictionary = {}
var _fishing_spot: Dictionary = {}
var _state_timer: float = 0.0
var _last_catch: String = ""

var _prompt: Label3D
var _rig: Node3D
var _rod: MeshInstance3D
var _line: MeshInstance3D
var _bobber: Node3D

var _ui_layer: CanvasLayer
var _panel: NinePatchRect
var _status_label: Label
var _bar: ProgressBar
var _hint_label: Label


func _ready() -> void:
	add_to_group("fishing_controller")
	if player == null:
		player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	_build_prompt()
	_build_rig()
	_build_ui()


func _exit_tree() -> void:
	_end_fishing()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED:
		if _ui_layer:
			_ui_layer.visible = false
	elif what == NOTIFICATION_UNPAUSED:
		if _ui_layer:
			_ui_layer.visible = state != State.IDLE


func _physics_process(delta: float) -> void:
	if get_tree().paused:
		if _ui_layer:
			_ui_layer.visible = false
		return
	if player == null or not is_instance_valid(player):
		player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	if not _discovered:
		if _discover_frames > 0:
			_discover_frames -= 1
		else:
			discover_spots()
	if not _interactables_scanned and _discovered:
		_scan_interactables()

	if state == State.IDLE:
		_active_spot = _active_spot_or_shore()
		_update_prompt()
		return

	_prompt.visible = false
	if player == null or not is_instance_valid(player) or (player.has_method("is_alive") and not player.is_alive()):
		_end_fishing()
		return

	match state:
		State.WAIT_BITE:
			_state_timer -= delta
			_update_rig_bobber(false, false)
			if _state_timer <= 0.0:
				state = State.BITE
				_state_timer = BITE_WINDOW
				var wp: Vector3 = _fishing_spot.get("water_pos", player.global_position)
				CombatFX.burst(wp + Vector3(0, 0.05, 0), DeepWater.SPLASH, Vector3.UP, 14, 3.0, 9.0, 0.07, 0.4)
				Audio.play("drip", wp)
				_update_ui()
		State.BITE:
			_state_timer -= delta
			_update_rig_bobber(true, false)
			_update_ui()
			if _state_timer <= 0.0:
				CombatFX.float_text(player.global_position + Vector3(0, 2.2, 0), "Сорвалась…", Color("c8c0b0"))
				_end_fishing()
		State.REEL:
			_state_timer -= delta
			var holding := Input.is_action_pressed("interact") or Input.is_action_pressed("attack") \
				or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
			reel_progress = clampf(reel_progress + (REEL_HOLD_RATE if holding else -REEL_DECAY_RATE) * delta, 0.0, 1.0)
			_update_rig_bobber(false, true)
			_update_ui()
			if reel_progress >= 1.0:
				_finish_catch()
			elif reel_progress <= 0.0 or _state_timer <= 0.0:
				CombatFX.float_text(player.global_position + Vector3(0, 2.2, 0), "Сорвалась…", Color("c8c0b0"))
				_end_fishing()


func _unhandled_input(event: InputEvent) -> void:
	if state == State.IDLE:
		if event.is_action_pressed("interact"):
			if _has_nearby_interactable():
				return
			_active_spot = _active_spot_or_shore()
			if _active_spot.is_empty():
				return
			if _active_spot.get("kind") == "klaus_no_rod":
				CombatFX.float_text(player.global_position + Vector3(0, 2.2, 0), "Поговори с Клаусом об удочке")
				get_viewport().set_input_as_handled()
				return
			if try_start_fishing():
				get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("dash") \
			or (event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE):
		_end_fishing()
		get_viewport().set_input_as_handled()
		return

	if _is_reel_press(event):
		if state == State.BITE:
			state = State.REEL
			reel_progress = REEL_START
			_state_timer = REEL_TIME_MAX
			Audio.play("drip", _fishing_spot["water_pos"])
			_update_ui()
			get_viewport().set_input_as_handled()
		elif state == State.REEL:
			reel_progress = minf(1.0, reel_progress + REEL_TAP)
			_update_ui()
			get_viewport().set_input_as_handled()
			if reel_progress >= 1.0:
				_finish_catch()


## Находит точки на пристанях и берегах у пустышек (poi-hermit, poi-pier, poi-mill).
func discover_spots() -> void:
	_spots.clear()
	_discovered = true
	if not is_inside_tree() or deep_water == null or geometry == null:
		return
	var space := get_world_3d().direct_space_state
	for spec in DOCK_SPECS:
		var marker := geometry.get_node_or_null(spec["poi"]) as Node3D
		if marker == null:
			continue
		var best := _find_dock_spot(space, marker.global_position, spec)
		if not best.is_empty():
			_spots[spec["id"]] = best


func get_spot(spot_id: String) -> Dictionary:
	return _spots.get(spot_id, {})


func start_fishing_at_current_spot() -> bool:
	return try_start_fishing()


func try_start_fishing() -> bool:
	if state != State.IDLE or player == null or not is_instance_valid(player):
		return false
	if _active_spot.is_empty():
		_active_spot = _active_spot_or_shore()
	if _active_spot.is_empty():
		return false
	if _active_spot.get("kind") == "klaus_no_rod":
		CombatFX.float_text(player.global_position + Vector3(0, 2.2, 0), "Поговори с Клаусом об удочке")
		return false
	var spot: Dictionary = _active_spot.get("spot", _active_spot)
	_fishing_spot = spot.duplicate()
	_lock_player(true)
	var face_dir: Vector3 = _fishing_spot["dir"]
	player.set("_facing", face_dir)
	var spr = player.get("sprite")
	if spr:
		spr.face(face_dir)
		spr.play("idle")
	state = State.WAIT_BITE
	reel_progress = 0.0
	_state_timer = test_bite_delay if test_bite_delay >= 0.0 else randf_range(1.2, 2.5)
	_prompt.visible = false
	_show_rig()
	var wp: Vector3 = _fishing_spot.get("water_pos", player.global_position)
	CombatFX.burst(wp + Vector3(0, 0.05, 0), DeepWater.SPLASH, Vector3.UP, 10, 2.5, 9.0, 0.06, 0.35)
	Audio.play("drip", wp)
	_ui_layer.visible = true
	_update_ui()
	return true


func force_reel_progress(val: float) -> void:
	reel_progress = clampf(val, 0.0, 1.0)
	_update_ui()
	if state == State.REEL and reel_progress >= 1.0:
		_finish_catch()


func _find_dock_spot(space: PhysicsDirectSpaceState3D, center: Vector3, spec: Dictionary) -> Dictionary:
	var best := {}
	var best_score := INF
	var step := 0.75
	var x := -15.0
	while x <= 15.01:
		var z := -15.0
		while z <= 15.01:
			if x * x + z * z <= 256.0:
				var p2 := Vector2(center.x + x, center.z + z)
				var q := PhysicsRayQueryParameters3D.create(
					Vector3(p2.x, center.y + 12.0, p2.y),
					Vector3(p2.x, center.y - 12.0, p2.y),
					CombatFX.LAYER_WORLD
				)
				var hit := space.intersect_ray(q)
				if not hit.is_empty() and hit.normal.y >= 0.75 and not _is_excluded_collider(hit.collider):
					var floor_pos: Vector3 = hit.position
					var surf_here := deep_water.surface_at(p2)
					if is_nan(surf_here) or floor_pos.y >= surf_here + 0.05:
						var water := _find_adjacent_water(space, floor_pos, Vector2.ZERO, false)
						if not water.is_empty():
							var is_dock := _is_dock_collider(hit.collider)
							var score := p2.distance_to(Vector2(center.x, center.z))
							if is_dock:
								score -= 100.0
								if not is_nan(surf_here):
									score -= 20.0
							if _near_any_npc(floor_pos, 2.3):
								score += 12.0
							if score < best_score:
								best_score = score
								best = {
									"id": spec["id"],
									"npc_id": spec["npc_id"],
									"pos": floor_pos,
									"water_pos": water["water_pos"],
									"water_y": water["water_y"],
									"dir": water["dir"],
									"is_dock": is_dock,
								}
			z += step
		x += step
	return best


func _find_adjacent_water(space: PhysicsDirectSpaceState3D, from_pos: Vector3, prefer_dir: Vector2, shore_only: bool) -> Dictionary:
	var from2 := Vector2(from_pos.x, from_pos.z)
	var dirs: Array[Vector2] = []
	if shore_only:
		var base := prefer_dir.normalized() if prefer_dir.length_squared() > 0.01 else Vector2(0, 1)
		for a in SHORE_ANGLES:
			dirs.append(base.rotated(a))
	else:
		for k in 12:
			var ang := TAU * float(k) / 12.0
			dirs.append(Vector2(cos(ang), sin(ang)))
	var dists: Array = SHORE_DISTS if shore_only else DOCK_DISTS
	for dist in dists:
		var df := float(dist)
		for d2 in dirs:
			var wp: Vector2 = from2 + d2 * df
			var wy := deep_water.surface_at(wp)
			if is_nan(wy):
				continue
			if absf(from_pos.y - wy) > 3.2:
				continue
			# Точка заброса должна быть над открытой водой, а не над настилом/берегом.
			var wq := PhysicsRayQueryParameters3D.create(
				Vector3(wp.x, wy + 2.5, wp.y),
				Vector3(wp.x, wy - 0.3, wp.y),
				CombatFX.LAYER_WORLD
			)
			var whit := space.intersect_ray(wq)
			if not whit.is_empty() and whit.position.y >= wy - 0.05:
				continue
			# Между рыбаком и поплавком не должно быть стены или перил.
			var water_pos := Vector3(wp.x, wy, wp.y)
			var los := PhysicsRayQueryParameters3D.create(
				from_pos + Vector3(0, 1.0, 0),
				water_pos + Vector3(0, 0.15, 0),
				CombatFX.LAYER_WORLD
			)
			if not space.intersect_ray(los).is_empty():
				continue
			return {"water_pos": water_pos, "water_y": wy, "dir": Vector3(d2.x, 0, d2.y).normalized()}
	return {}


func _active_spot_or_shore() -> Dictionary:
	if player == null or not is_instance_valid(player) or deep_water == null:
		return {}
	if player.has_method("is_alive") and not player.is_alive():
		return {}
	if not player.is_on_floor() or player.get("input_locked"):
		return {}
	if _dialogue_active() or _any_screen_open() or _has_nearby_interactable():
		return {}

	var has_rod := _has_rod()
	var ppos := player.global_position
	var p2 := Vector2(ppos.x, ppos.z)

	var best_dock := {}
	var best_dist := DOCK_RADIUS
	for id in _spots:
		var spot: Dictionary = _spots[id]
		var s2 := Vector2(spot["pos"].x, spot["pos"].z)
		var d := p2.distance_to(s2)
		if d <= best_dist and absf(spot["pos"].y - ppos.y) <= 2.0:
			best_dist = d
			best_dock = spot
	if not best_dock.is_empty():
		if not has_rod:
			return {"kind": "klaus_no_rod", "spot": best_dock} if best_dock["id"] == "klaus" else {}
		return {"kind": "dock", "spot": best_dock}

	if not has_rod:
		return {}

	var space := get_world_3d().direct_space_state
	var fq := PhysicsRayQueryParameters3D.create(
		ppos + Vector3(0, 0.5, 0),
		ppos - Vector3(0, 1.5, 0),
		CombatFX.LAYER_WORLD
	)
	var fhit := space.intersect_ray(fq)
	if not fhit.is_empty() and _is_excluded_collider(fhit.collider):
		return {}
	var ps := deep_water.surface_at(p2)
	if not is_nan(ps) and ppos.y < ps - 0.05:
		return {}

	var water := _find_adjacent_water(space, ppos, _player_facing_2d(), true)
	if water.is_empty():
		return {}
	return {
		"kind": "shore",
		"pos": ppos,
		"water_pos": water["water_pos"],
		"water_y": water["water_y"],
		"dir": water["dir"],
	}


func _finish_catch() -> void:
	var catch_id := test_forced_catch
	if catch_id == "":
		var r := randf()
		if r < 0.50:
			catch_id = "fish_perch"
		elif r < 0.85:
			catch_id = "fish_crucian"
		else:
			catch_id = "fish_pike"
	var item := ContentDB.item(StringName(catch_id))
	if item:
		PlayerState.add_item(item, 1)
		CombatFX.float_text(player.global_position + Vector3(0, 2.2, 0), "+1 %s" % item.name, Color("e8c870"))
	QuestState.notify("fish")
	var wp: Vector3 = _fishing_spot.get("water_pos", player.global_position)
	CombatFX.burst(wp + Vector3(0, 0.05, 0), DeepWater.SPLASH, Vector3.UP, 16, 3.2, 9.0, 0.07, 0.45)
	Audio.play("pickup", player.global_position)
	_last_catch = catch_id
	_end_fishing()
	_maybe_klaus_chatter()


func _maybe_klaus_chatter() -> void:
	if not QuestState.is_done("klaus_fishing") or _dialogue_active():
		return
	var root := world if world else get_tree().current_scene
	if root == null:
		return
	var klaus := root.get_node_or_null("Villagers/Villager_klaus") as Node3D
	if klaus == null or not is_instance_valid(klaus):
		return
	if player.global_position.distance_to(klaus.global_position) > KLAUS_CHATTER_RANGE:
		return
	var list: Array = DATA.FISHING_CHATTER.get("klaus", [])
	for i in list.size():
		var key := "fish_talk:klaus:%d" % i
		if not PlayerState.is_taken(key):
			PlayerState.take(key)
			klaus.call("say", PackedStringArray(list[i]))
			return


func _end_fishing() -> void:
	state = State.IDLE
	reel_progress = 0.0
	if _rig:
		_rig.visible = false
	if _ui_layer:
		_ui_layer.visible = false
	_lock_player(false)


func _lock_player(on: bool) -> void:
	if on == _locked_player:
		return
	_locked_player = on
	if player and is_instance_valid(player):
		player.set("input_locked", on)


func _has_rod() -> bool:
	var rod := ContentDB.item(&"fishing_rod")
	return rod != null and PlayerState.count_of(rod) > 0


func _player_facing_2d() -> Vector2:
	var f = player.get("_facing")
	if f is Vector3 and (f as Vector3).length_squared() > 0.01:
		return Vector2((f as Vector3).x, (f as Vector3).z).normalized()
	return Vector2(0, 1)


func _is_excluded_collider(col: Object) -> bool:
	if col == null or not (col is Node):
		return false
	var n := String((col as Node).name)
	var pn := String((col as Node).get_parent().name) if (col as Node).get_parent() else ""
	return n in EXCLUDED_SURFACES or pn in EXCLUDED_SURFACES


func _is_dock_collider(col: Object) -> bool:
	if col == null or not (col is Node):
		return false
	var n := String((col as Node).name)
	var pn := String((col as Node).get_parent().name) if (col as Node).get_parent() else ""
	for p in ["Poi_wood", "BridgesDeck", "BridgesWood", "VillageWood__house_mill"]:
		if n.begins_with(p) or pn.begins_with(p):
			return true
	return false


func _near_any_npc(at: Vector3, radius: float) -> bool:
	for n in get_tree().get_nodes_in_group("npcs"):
		if n is Node3D and is_instance_valid(n):
			var d := (n as Node3D).global_position - at
			d.y = 0.0
			if d.length() < radius:
				return true
	return false


func _scan_interactables() -> void:
	_interactables.clear()
	_interactables_scanned = true
	var root := world if world else get_tree().current_scene
	if root == null:
		return
	var queue: Array[Node] = [root]
	while not queue.is_empty():
		var cur: Node = queue.pop_back()
		for child in cur.get_children():
			var cn := String(child.name)
			if cn in ["Geometry", "Terrain", "LocalNavigation", "Camps"] or cn.begins_with("Grass") or cn.begins_with("Nature"):
				continue
			if child is Interactable:
				_interactables.append(child)
			queue.append(child)


func _has_nearby_interactable() -> bool:
	for n in get_tree().get_nodes_in_group("npcs") + get_tree().get_nodes_in_group("quest_props"):
		if is_instance_valid(n) and _interactable_is_near(n):
			return true
	for l in get_tree().get_nodes_in_group("soul_lanterns"):
		if is_instance_valid(l) and not l.get("lit") and l.get("_near"):
			return true
	for n in _interactables:
		if is_instance_valid(n) and _interactable_is_near(n):
			return true
	return false


func _interactable_is_near(n: Node) -> bool:
	if n.get("_near"):
		return true
	var pr = n.get("prompt")
	return pr != null and pr is Node3D and (pr as Node3D).visible


func _dialogue_active() -> bool:
	var scene := world if world else get_tree().current_scene
	var box := scene.get_node_or_null("DialogueBox") if scene else null
	return box != null and box.has_method("is_active") and box.call("is_active")


func _any_screen_open() -> bool:
	if get_tree().paused:
		return true
	var scene := world if world else get_tree().current_scene
	if scene == null:
		return false
	for name in ["Book", "WorldMap", "ShopScreen", "PauseMenu"]:
		var scr := scene.get_node_or_null(name)
		if scr and scr.has_method("is_open") and scr.call("is_open"):
			return true
	return false


func _is_reel_press(event: InputEvent) -> bool:
	if event.is_action_pressed("interact"):
		return true
	if event.is_action_pressed("attack") and not (event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION):
		return true
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
			and event.device != InputEvent.DEVICE_ID_EMULATION:
		return true
	return false


func _build_prompt() -> void:
	_prompt = Label3D.new()
	_prompt.font = FONT
	_prompt.font_size = 16
	_prompt.pixel_size = 0.011
	_prompt.outline_size = 4
	_prompt.outline_modulate = Color("1e1614")
	_prompt.modulate = Color("e6d6b0")
	_prompt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_prompt.no_depth_test = true
	_prompt.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_prompt.visible = false
	add_child(_prompt)


func _update_prompt() -> void:
	if _active_spot.is_empty():
		_prompt.visible = false
		return
	var k := InputGlyphs.label(&"interact")
	var kind := String(_active_spot.get("kind", ""))
	if kind == "klaus_no_rod":
		_prompt.text = ("%s — Удочка у Клауса" % k) if k != "" else "Удочка у Клауса"
		var spos: Vector3 = _active_spot["spot"]["pos"]
		_prompt.global_position = spos + Vector3(0, 1.55, 0)
	else:
		_prompt.text = ("%s — рыбачить" % k) if k != "" else "Рыбачить"
		var pos: Vector3 = _active_spot["spot"]["pos"] if kind == "dock" else player.global_position
		_prompt.global_position = pos + Vector3(0, 1.55, 0)
	_prompt.visible = true


func _build_rig() -> void:
	_rig = Node3D.new()
	_rig.visible = false
	add_child(_rig)

	var rod_mat := StandardMaterial3D.new()
	rod_mat.albedo_color = Color("6b492c")
	rod_mat.roughness = 0.85
	_rod = MeshInstance3D.new()
	var rod_mesh := BoxMesh.new()
	rod_mesh.size = Vector3(0.045, 0.045, 1.65)
	rod_mesh.material = rod_mat
	_rod.mesh = rod_mesh
	_rig.add_child(_rod)

	var line_mat := StandardMaterial3D.new()
	line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_mat.albedo_color = Color("d8d4c8")
	_line = MeshInstance3D.new()
	var line_mesh := BoxMesh.new()
	line_mesh.size = Vector3(0.01, 0.01, 1.0)
	line_mesh.material = line_mat
	_line.mesh = line_mesh
	_rig.add_child(_line)

	_bobber = Node3D.new()
	_rig.add_child(_bobber)
	var top := MeshInstance3D.new()
	var top_mesh := CylinderMesh.new()
	top_mesh.top_radius = 0.035
	top_mesh.bottom_radius = 0.08
	top_mesh.height = 0.12
	var top_mat := StandardMaterial3D.new()
	top_mat.albedo_color = Color("d84032")
	top_mesh.material = top_mat
	top.mesh = top_mesh
	top.position.y = 0.06
	_bobber.add_child(top)
	var bot := MeshInstance3D.new()
	var bot_mesh := CylinderMesh.new()
	bot_mesh.top_radius = 0.08
	bot_mesh.bottom_radius = 0.035
	bot_mesh.height = 0.10
	var bot_mat := StandardMaterial3D.new()
	bot_mat.albedo_color = Color("f2ead6")
	bot_mesh.material = bot_mat
	bot.mesh = bot_mesh
	bot.position.y = -0.05
	_bobber.add_child(bot)


func _rod_pose() -> Array[Vector3]:
	var dir: Vector3 = _fishing_spot["dir"]
	var right := Vector3(-dir.z, 0.0, dir.x).normalized()
	var hand := player.global_position + Vector3(0, 0.92, 0) + dir * 0.25 + right * 0.24
	var tip := hand + dir * 1.45 + right * 0.16 + Vector3(0, 0.72, 0)
	return [hand, tip]


func _show_rig() -> void:
	_rig.visible = true
	var pose := _rod_pose()
	var hand := pose[0]
	var tip := pose[1]
	_rod.global_position = (hand + tip) * 0.5
	_rod.look_at(tip, Vector3.UP)
	_update_rig_bobber(false, false)


func _update_rig_bobber(dip: bool, jitter: bool) -> void:
	var wp: Vector3 = _fishing_spot.get("water_pos", player.global_position)
	var t := Time.get_ticks_msec() * 0.004
	var y_off := -0.14 if dip else 0.03 + sin(t) * 0.025
	var x_off := sin(t * 5.0) * 0.07 if jitter else 0.0
	var z_off := cos(t * 4.3) * 0.07 if jitter else 0.0
	_bobber.global_position = wp + Vector3(x_off, y_off, z_off)

	var tip := _rod_pose()[1]
	var bpos := _bobber.global_position
	var delta := bpos - tip
	var dist := delta.length()
	if dist > 0.02:
		_line.global_position = (tip + bpos) * 0.5
		var up := Vector3.UP if absf(delta.normalized().dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
		_line.look_at(bpos, up)
		_line.scale = Vector3(1.0, 1.0, dist)


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	_ui_layer.layer = 14
	_ui_layer.visible = false
	add_child(_ui_layer)

	var scaler := UIScaler.new()
	scaler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui_layer.add_child(scaler)

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scaler.add_child(root)

	_panel = NinePatchRect.new()
	_panel.texture = PAPER
	for side in ["patch_margin_left", "patch_margin_right", "patch_margin_top", "patch_margin_bottom"]:
		_panel.set(side, 14)
	_panel.axis_stretch_horizontal = NinePatchRect.AXIS_STRETCH_MODE_TILE
	_panel.axis_stretch_vertical = NinePatchRect.AXIS_STRETCH_MODE_TILE
	_panel.size = Vector2(276, 78)
	_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_panel.position = Vector2(-138, -154)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_panel)

	_status_label = Label.new()
	_status_label.position = Vector2(18, 19)
	_status_label.size = Vector2(240, 12)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_override("font", FONT)
	_status_label.add_theme_font_size_override("font_size", 8)
	_status_label.add_theme_color_override("font_color", Color("2a1e18"))
	_status_label.add_theme_constant_override("outline_size", 0)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_status_label)

	_bar = ProgressBar.new()
	_bar.position = Vector2(26, 35)
	_bar.size = Vector2(224, 8)
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.step = 0.001
	_bar.show_percentage = false
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("3a2a20")
	bg.border_color = Color("2a1e18")
	bg.set_border_width_all(1)
	var fg := StyleBoxFlat.new()
	fg.bg_color = Color("4f9c82")
	_bar.add_theme_stylebox_override("background", bg)
	_bar.add_theme_stylebox_override("fill", fg)
	_panel.add_child(_bar)

	_hint_label = Label.new()
	_hint_label.position = Vector2(18, 47)
	_hint_label.size = Vector2(240, 12)
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_override("font", FONT)
	_hint_label.add_theme_font_size_override("font_size", 8)
	_hint_label.add_theme_color_override("font_color", Color("6b5642"))
	_hint_label.add_theme_constant_override("outline_size", 0)
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_hint_label)


func _update_ui() -> void:
	if not _ui_layer.visible:
		return
	var k := InputGlyphs.label(&"interact")
	var esc := InputGlyphs.label(&"ui_cancel")
	_hint_label.text = ("%s — убрать удочку" % esc) if esc != "" else "Отмена — рывок"
	match state:
		State.WAIT_BITE:
			_status_label.text = "Ждём поклёвки…"
			_status_label.modulate = Color.WHITE
			_bar.visible = false
		State.BITE:
			_status_label.text = ("Клюёт! Жми [%s]!" % k) if k != "" else "Клюёт! Нажми!"
			var pulse := 0.55 + 0.45 * absf(sin(Time.get_ticks_msec() * 0.012))
			_status_label.modulate = Color(1.0, 0.35 + 0.5 * pulse, 0.25, 1.0)
			_bar.visible = false
		State.REEL:
			_status_label.text = ("Тяни! [%s]" % k) if k != "" else "Тяни!"
			_status_label.modulate = Color.WHITE
			_bar.visible = true
			_bar.value = reel_progress
