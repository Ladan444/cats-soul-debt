extends SceneTree
## Тест рыбалки (FishingController, Unit 5):
## - обнаружение пристаней (Клаус, Ода, мельница) и проверка сухого настила у Клауса;
## - запрет рыбалки без удочки на пристани Клауса («Удочка у Клауса»);
## - получение квеста «klaus_fishing» (раньше «klaus_net»), выдача удочки и целеуказание Waypoints;
## - полный цикл рыбалки (WAIT_BITE -> BITE -> REEL -> улов), переход квеста на talk:klaus и сдача Клаусу;
## - И-05 «Разговор за удочкой» (5 реплик подряд у пристани Клауса + отсутствие падения на 6-м улове);
## - естественный берег (shore) и отмена заброса по ui_cancel;
## - съедение рыбы (лечение +15 ОЗ) и продажа улова Марте в ShopScreen;
## - скриншоты fishing_dock.png, fishing_reel.png, fishing_catch.png в Арт/Скриншоты/.

var shot_dir := ProjectSettings.globalize_path("res://").path_join("../../Арт/Скриншоты").simplify_path()
const WORLD_SCENE := "res://scenes/levels/world.tscn"

var fails := 0
var player: CharacterBody3D
var cam: Node3D
var box: Node
var fishing: Node3D
var quests: Node
var ps: Node
var cdb: Script
var FC: Script
var DATA: Script
var WaypointsScript: Script


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("OK   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _save_shot(filename: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img:
		DirAccess.make_dir_recursive_absolute(shot_dir)
		var path := shot_dir.path_join(filename)
		img.save_png(path)
		print("сохранено: " + path)


func _place_player(pos: Vector3, face_dir: Vector3 = Vector3.ZERO) -> void:
	player.velocity = Vector3.ZERO
	player.global_position = pos + Vector3(0, 0.08, 0)
	if face_dir.length_squared() > 0.001:
		var flat := Vector3(face_dir.x, 0.0, face_dir.z).normalized()
		player.set("_facing", flat)
		var spr = player.get("sprite")
		if spr:
			spr.face(flat)
			spr.play("idle")
	if cam:
		cam.call("snap_to_target")
	for i in 6:
		await physics_frame
	for i in 3:
		await process_frame


func _tap_action(action_name: String) -> void:
	var ev_down := InputEventAction.new()
	ev_down.action = action_name
	ev_down.pressed = true
	Input.parse_input_event(ev_down)
	await process_frame
	var ev_up := InputEventAction.new()
	ev_up.action = action_name
	ev_up.pressed = false
	Input.parse_input_event(ev_up)
	await physics_frame


func _talk_through(choice := 0) -> void:
	for i in 80:
		if not box.call("is_active"):
			return
		var opts: PackedStringArray = box.get("_options")
		if not opts.is_empty():
			box.call("_choose", choice)
		else:
			box.call("advance")
		await physics_frame
		await process_frame


func _wait_for_bite(max_frames := 120) -> bool:
	for i in max_frames:
		if int(fishing.get("state")) == FC.State.BITE:
			return true
		await physics_frame
	return false


func _find_shore_spot() -> Dictionary:
	var deep: Node = fishing.get("deep_water")
	if deep == null:
		return {}
	var space := player.get_world_3d().direct_space_state
	var dock_positions: Array[Vector2] = []
	for id in ["klaus", "oda", "mill"]:
		var s: Dictionary = fishing.call("get_spot", id)
		if not s.is_empty():
			var p: Vector3 = s["pos"]
			dock_positions.append(Vector2(p.x, p.z))

	var klaus_pos: Vector3 = (fishing.call("get_spot", "klaus") as Dictionary).get("pos", Vector3.ZERO)
	var oda_pos: Vector3 = (fishing.call("get_spot", "oda") as Dictionary).get("pos", Vector3.ZERO)
	var origins: Array[Vector3] = [klaus_pos, oda_pos]
	var radii: Array[float] = [6.0, 9.0, 12.0, 16.0, 20.0, 25.0, 30.0]
	for origin in origins:
		for r in radii:
			for k in 24:
				var ang := TAU * float(k) / 24.0
				var px := origin.x + cos(ang) * r
				var pz := origin.z + sin(ang) * r
				var p2 := Vector2(px, pz)
				var near_dock := false
				for dp in dock_positions:
					if p2.distance_to(dp) <= 3.5:
						near_dock = true
						break
				if near_dock:
					continue
				var q := PhysicsRayQueryParameters3D.create(
					Vector3(px, origin.y + 12.0, pz),
					Vector3(px, origin.y - 12.0, pz),
					1
				)
				var hit := space.intersect_ray(q)
				if hit.is_empty() or hit.normal.y < 0.8:
					continue
				if fishing.call("_is_excluded_collider", hit.collider):
					continue
				var fpos: Vector3 = hit.position
				var surf := float(deep.call("surface_at", p2))
				if not is_nan(surf) and fpos.y < surf + 0.08:
					continue
				if fishing.call("_near_any_npc", fpos, 3.0):
					continue
				var water: Dictionary = fishing.call("_find_adjacent_water", space, fpos, Vector2(0, 1), false)
				if not water.is_empty():
					var wdir: Vector3 = water["dir"]
					var water_strict: Dictionary = fishing.call("_find_adjacent_water", space, fpos, Vector2(wdir.x, wdir.z), true)
					if not water_strict.is_empty():
						return {"pos": fpos, "dir": water_strict["dir"]}
	return {}


func _find_bridge_spot(scene: Node) -> Dictionary:
	var deep: Node = fishing.get("deep_water")
	if deep == null or scene == null:
		return {}
	var space := player.get_world_3d().direct_space_state
	var dock_positions: Array[Vector2] = []
	for id in ["klaus", "oda", "mill"]:
		var s: Dictionary = fishing.call("get_spot", id)
		if not s.is_empty():
			var p: Vector3 = s["pos"]
			dock_positions.append(Vector2(p.x, p.z))

	for node_name in ["Bridge_cobble", "Bridge_stone"]:
		var deck := scene.get_node_or_null("Geometry/" + node_name) as MeshInstance3D
		if deck == null or deck.mesh == null:
			continue
		var faces: PackedVector3Array = deck.mesh.get_faces()
		var step := maxi(1, (faces.size() / 3) / 200)
		for fi in range(0, faces.size() / 3, step):
			var v := deck.global_transform * ((faces[fi * 3] + faces[fi * 3 + 1] + faces[fi * 3 + 2]) / 3.0)
			var p2 := Vector2(v.x, v.z)
			var near_dock := false
			for dp in dock_positions:
				if p2.distance_to(dp) <= 3.5:
					near_dock = true
					break
			if near_dock:
				continue
			var q := PhysicsRayQueryParameters3D.create(Vector3(v.x, v.y + 8.0, v.z), Vector3(v.x, v.y - 8.0, v.z), 1)
			var hit := space.intersect_ray(q)
			if hit.is_empty() or hit.normal.y < 0.95 or not fishing.call("_is_excluded_collider", hit.collider):
				continue
			var fpos: Vector3 = hit.position
			var wy := float(deep.call("surface_at", Vector2(fpos.x, fpos.z)))
			if is_nan(wy) or absf(fpos.y - wy) > 3.2:
				continue
			var flat := true
			for off in [Vector3(0.6, 0, 0), Vector3(-0.6, 0, 0), Vector3(0, 0, 0.6), Vector3(0, 0, -0.6)]:
				var hs := space.intersect_ray(PhysicsRayQueryParameters3D.create(fpos + off + Vector3(0, 2.0, 0), fpos + off - Vector3(0, 2.0, 0), 1))
				if hs.is_empty() or absf(hs.position.y - fpos.y) > 0.2 or not fishing.call("_is_excluded_collider", hs.collider):
					flat = false
					break
			if flat:
				return {"pos": fpos, "dir": Vector3(0, 0, 1), "collider": hit.collider, "name": node_name}
	return {}


func _finish(saved_quests: Dictionary, saved_player: Dictionary) -> void:
	paused = false
	if fishing and is_instance_valid(fishing):
		fishing.set("test_bite_delay", -1.0)
		fishing.set("test_forced_catch", "")
	if quests:
		quests.from_dict(saved_quests)
	if ps:
		ps.from_dict(saved_player)
	print("=== ОШИБОК: %d ===" % fails)
	print("ИТОГ: ", "всё хорошо" if fails == 0 else "ошибок %d" % fails)
	quit(1 if fails > 0 else 0)


func _run() -> void:
	quests = root.get_node("QuestState")
	ps = root.get_node("PlayerState")
	cdb = load("res://scripts/data/content_db.gd")
	FC = load("res://scripts/levels/fishing.gd")
	DATA = load("res://scripts/data/village_quests.gd")
	WaypointsScript = load("res://scripts/ui/waypoints.gd")

	var saved_quests: Dictionary = quests.to_dict()
	var saved_player: Dictionary = ps.to_dict()

	ps.reset()
	quests.reset()
	WaypointsScript.reset()
	var hints_script: GDScript = load("res://scripts/ui/tutorial_hints.gd")
	for hid in hints_script.ORDER:
		ps.take("hint:" + String(hid))
	var tod := root.get_node_or_null("TimeOfDay")
	if tod:
		tod.set_hour(11.0)

	# 1. Загрузка сцены мира и поиск узлов.
	change_scene_to_file(WORLD_SCENE)
	for i in 12:
		await process_frame
	for i in 4:
		await physics_frame

	var scene := current_scene
	var hints_node := scene.find_child("TutorialHints", true, false) as Control if scene else null
	if hints_node:
		hints_node.visible = false
		hints_node.set_process(false)
	fishing = scene.get_node_or_null("FishingController") as Node3D if scene else null
	player = scene.get_node_or_null("Player") as CharacterBody3D if scene else null
	cam = scene.get_node_or_null("Camera3D") as Node3D if scene else null
	box = scene.get_node_or_null("DialogueBox") if scene else null
	var klaus: Node3D = scene.get_node_or_null("Villagers/Villager_klaus") as Node3D if scene else null
	var marta: Node3D = scene.get_node_or_null("Villagers/Villager_marta") as Node3D if scene else null
	check(scene != null and fishing != null and player != null and box != null and klaus != null and marta != null,
		"сцена world.tscn загружена, узлы FishingController/Player/DialogueBox/Клаус/Марта найдены")
	check(DATA.SHOPS.has("marta") and DATA.QUESTS.has("klaus_fishing"), "данные VillageQuests загружены")
	if scene == null or fishing == null or player == null or box == null or klaus == null or marta == null:
		_finish(saved_quests, saved_player)
		return

	# 2. Обнаружение пристаней (klaus, oda, mill).
	for i in 2:
		await physics_frame
	fishing.call("discover_spots")
	var klaus_spot: Dictionary = fishing.call("get_spot", "klaus")
	var oda_spot: Dictionary = fishing.call("get_spot", "oda")
	var mill_spot: Dictionary = fishing.call("get_spot", "mill")
	for pair in [["klaus", klaus_spot], ["oda", oda_spot], ["mill", mill_spot]]:
		var sid: String = pair[0]
		var sp: Dictionary = pair[1]
		var has_fields := not sp.is_empty() and sp.has("water_y") and not is_nan(float(sp["water_y"])) \
			and sp.has("pos") and sp.has("dir") and sp.has("water_pos")
		check(has_fields and bool(sp.get("is_dock", false)),
			"пристань '%s' обнаружена как настил (is_dock == true) с water_y/pos/dir/water_pos" % sid)
	check(not klaus_spot.is_empty() and float((klaus_spot["pos"] as Vector3).y) >= float(klaus_spot["water_y"]),
		"точка Клауса на сухом настиле (pos.y >= water_y)")

	if klaus_spot.is_empty():
		_finish(saved_quests, saved_player)
		return

	# 3. Запрет на пристани Клауса без удочки.
	var rod_item: Resource = cdb.item(&"fishing_rod")
	check(rod_item != null and ps.count_of(rod_item) == 0, "в начале теста удочки в инвентаре нет")
	await _place_player(klaus_spot["pos"], klaus_spot["dir"])
	var active_no_rod: Dictionary = fishing.get("_active_spot")
	var prompt: Label3D = fishing.get("_prompt")
	check(active_no_rod.get("kind", "") == "klaus_no_rod", "без удочки у Клауса kind == klaus_no_rod")
	check(prompt != null and prompt.visible and "Удочка у Клауса" in prompt.text,
		"подсказка у пристани без удочки: '%s'" % (prompt.text if prompt else ""))
	check(not fishing.call("try_start_fishing"), "try_start_fishing() без удочки возвращает false")
	check(int(fishing.get("state")) == FC.State.IDLE and not bool(player.get("input_locked")),
		"состояние осталось IDLE, игрок не заблокирован")

	# 4. Взятие квеста «klaus_fishing» у Клауса, выдача удочки и Waypoints.
	await _place_player(klaus.global_position + Vector3(0, 0, 1.8), Vector3(0, 0, -1))
	check(bool(klaus.call("_available", "klaus_fishing")) and not bool(klaus.call("_available", "klaus_net")),
		"у Клауса доступен 'klaus_fishing', а 'klaus_net' ещё закрыт")
	klaus.call("talk")
	await process_frame
	await _talk_through()
	await physics_frame
	check(quests.active.has("klaus_fishing") and not quests.is_done("klaus_fishing") \
		and quests.step("klaus_fishing") == 0 and quests.waiting_for("klaus_fishing") == "fish",
		"квест 'klaus_fishing' активен на шаге 0 (event == 'fish')")
	check(ps.count_of(rod_item) == 1, "Клаус выдал удочку (fishing_rod == 1)")

	# Отходим чуть дальше ARRIVE_M (6 м), чтобы Waypoints показал цель шага у poi-hermit.
	await _place_player(oda_spot["pos"] if not oda_spot.is_empty() else klaus_spot["pos"] + Vector3(15, 0, 0), Vector3(0, 0, 1))
	var wp_target: Dictionary = WaypointsScript.call("_step_target", self, "klaus_fishing")
	var wp_at: Vector2 = wp_target.get("at", Vector2(INF, INF))
	var klaus_2d := Vector2((klaus_spot["pos"] as Vector3).x, (klaus_spot["pos"] as Vector3).z)
	check(not wp_target.is_empty() and wp_at.distance_to(klaus_2d) < 25.0,
		"Waypoints для 'klaus_fishing' указывает к poi-hermit / пристани Клауса (dist=%.1f)" % wp_at.distance_to(klaus_2d))

	# 5. Скриншот 1: пристань Клауса с подсказкой «E — рыбачить».
	await _place_player(klaus_spot["pos"], klaus_spot["dir"])
	await create_timer(2.8).timeout
	var active_dock: Dictionary = fishing.get("_active_spot")
	check(active_dock.get("kind", "") == "dock", "с удочкой на пристани Клауса kind == dock")
	check(prompt != null and prompt.visible and "рыбачить" in prompt.text.to_lower(),
		"подсказка на пристани с удочкой видна: '%s'" % (prompt.text if prompt else ""))
	await _save_shot("fishing_dock.png")

	# 6. Цикл рыбалки: WAIT_BITE -> BITE -> REEL -> Улов (щука).
	fishing.set("test_bite_delay", 0.05)
	fishing.set("test_forced_catch", "fish_pike")
	var started: bool = fishing.call("try_start_fishing")
	var rig: Node3D = fishing.get("_rig")
	var ui_layer: CanvasLayer = fishing.get("_ui_layer")
	check(started and int(fishing.get("state")) == FC.State.WAIT_BITE and bool(player.get("input_locked")) and rig.visible,
		"заброс: state == WAIT_BITE, input_locked == true, снасть видна")
	check(await _wait_for_bite(), "поклёвка: переход WAIT_BITE -> BITE")

	await _tap_action("interact")
	check(int(fishing.get("state")) == FC.State.REEL and float(fishing.get("reel_progress")) >= 0.34 and ui_layer.visible,
		"подсечка по interact: state == REEL, reel_progress >= 0.34, UI виден")
	# Скриншот 2: фаза вываживания (REEL).
	await _save_shot("fishing_reel.png")

	fishing.call("force_reel_progress", 1.0)
	await physics_frame
	await process_frame
	var pike_item: Resource = cdb.item(&"fish_pike")
	check(int(fishing.get("state")) == FC.State.IDLE and not bool(player.get("input_locked")) \
		and not rig.visible and not ui_layer.visible,
		"после поимки: IDLE, input_locked == false, снасть и UI скрыты")
	check(ps.count_of(pike_item) == 1, "в инвентарь добавлена щука (fish_pike == 1)")
	check(quests.waiting_for("klaus_fishing") == "talk:klaus",
		"квест 'klaus_fishing' перешёл к шагу 'talk:klaus'")

	# 7. Сдача квеста Клаусу, награда +20 гелиосов, сохранение удочки и щуки, открытие klaus_net.
	var helios_before: int = ps.helios
	await _place_player(klaus.global_position + Vector3(0, 0, 1.8), Vector3(0, 0, -1))
	klaus.call("talk")
	await process_frame
	await _talk_through()
	await physics_frame
	check(quests.is_done("klaus_fishing"), "квест 'klaus_fishing' сдан")
	check(ps.helios == helios_before + 20, "награда +20 гелиосов (%d -> %d)" % [helios_before, ps.helios])
	check(ps.count_of(rod_item) == 1 and ps.count_of(pike_item) == 1,
		"удочка и пойманная щука остались у Рэя")
	check(bool(klaus.call("_available", "klaus_net")), "после сдачи открылся квест 'klaus_net'")

	# 7б. Уступка приоритета ближайшему NPC/Interactable (с удочкой рядом с Клаусом).
	await _place_player(klaus.global_position + Vector3(0, 0, 1.5), Vector3(0, 0, -1))
	check(bool(fishing.call("_has_nearby_interactable")), "рядом с Клаусом _has_nearby_interactable() == true")
	check((fishing.get("_active_spot") as Dictionary).is_empty(),
		"рядом с NPC _active_spot пуст (рыбалка уступает место диалогу)")
	await _tap_action("interact")
	await process_frame
	check(int(fishing.get("state")) == FC.State.IDLE and bool(box.call("is_active")),
		"рядом с Клаусом нажатие interact открывает диалог, не запуская рыбалку")
	await _talk_through(1)
	await physics_frame

	# 7в. Проверка дальности KLAUS_CHATTER_RANGE (> 18 м): улов карася у пристани Оды не запускает И-05.
	var crucian_item: Resource = cdb.item(&"fish_crucian")
	if not oda_spot.is_empty():
		await _place_player(oda_spot["pos"], oda_spot["dir"])
		check(player.global_position.distance_to(klaus.global_position) > 18.0,
			"пристань Оды дальше KLAUS_CHATTER_RANGE (> 18 м)")
		fishing.set("test_bite_delay", 0.02)
		fishing.set("test_forced_catch", "fish_crucian")
		var far_ok: bool = fishing.call("try_start_fishing") and await _wait_for_bite()
		if far_ok:
			await _tap_action("interact")
			fishing.call("force_reel_progress", 1.0)
			await process_frame
			await physics_frame
		check(far_ok and ps.count_of(crucian_item) >= 1 and not ps.is_taken("fish_talk:klaus:0") \
			and not bool(box.call("is_active")),
			"улов карася у пристани Оды (> 18 м) не запускает реплики Клауса И-05")

	# 8. И-05 «Разговор за удочкой» (5 реплик при улове рядом с Клаусом + 6-й улов без ошибки).
	await _place_player(klaus_spot["pos"], klaus_spot["dir"])
	check(player.global_position.distance_to(klaus.global_position) <= 18.0,
		"Рэй на пристани Клауса в радиусе разговора И-05 (<= 18 м)")
	fishing.set("test_bite_delay", 0.02)
	fishing.set("test_forced_catch", "fish_perch")
	check(fishing.call("try_start_fishing") and await _wait_for_bite(), "повторный заброс и поклёвка для И-05 #0")
	await _tap_action("interact")
	fishing.call("force_reel_progress", 1.0)
	await process_frame
	await physics_frame
	check(ps.is_taken("fish_talk:klaus:0") and bool(box.call("is_active")),
		"после 1-го постквестового улова сработала реплика Клауса fish_talk:klaus:0")
	# Скриншот 3: дожидаемся исчезновения всплывающего текста улова (~2.15 с) и полной печати первой фразы.
	await create_timer(2.15).timeout
	var dlg_label := box.get("_text") as Label
	if dlg_label and dlg_label.visible_ratio < 1.0:
		box.call("advance")
	for i in 4:
		await process_frame
	await _save_shot("fishing_catch.png")
	await _talk_through()
	await physics_frame

	for idx in [1, 2, 3, 4]:
		for f in 4:
			await physics_frame
		var ok_cast: bool = fishing.call("try_start_fishing")
		var ok_bite: bool = await _wait_for_bite() if ok_cast else false
		if ok_bite:
			await _tap_action("interact")
			fishing.call("force_reel_progress", 1.0)
			await process_frame
			await physics_frame
		check(ok_cast and ok_bite and ps.is_taken("fish_talk:klaus:%d" % idx) and bool(box.call("is_active")),
			"реплика Клауса fish_talk:klaus:%d сработала" % idx)
		await _talk_through()
		await physics_frame

	for f in 4:
		await physics_frame
	var cast6: bool = fishing.call("try_start_fishing")
	var bite6: bool = await _wait_for_bite() if cast6 else false
	if bite6:
		await _tap_action("interact")
		fishing.call("force_reel_progress", 1.0)
		await process_frame
		await physics_frame
	check(cast6 and bite6 and int(fishing.get("state")) == FC.State.IDLE and not bool(box.call("is_active")) \
		and not ps.is_taken("fish_talk:klaus:5"),
		"6-й улов после исчерпания И-05 прошёл чисто без повторов и ошибок")

	# 9. Естественный берег (shore) и отмена по ui_cancel.
	var shore_pt := _find_shore_spot()
	check(not shore_pt.is_empty(), "найдена точка естественного берега у глубокой воды")
	if not shore_pt.is_empty():
		await _place_player(shore_pt["pos"], shore_pt["dir"])
		var shore_active: Dictionary = fishing.get("_active_spot")
		check(shore_active.get("kind", "") == "shore" and prompt.visible and "рыбачить" in prompt.text.to_lower(),
			"на берегу определяется kind == 'shore' и видна подсказка рыбалки")
		fishing.set("test_bite_delay", 5.0)
		var shore_started: bool = fishing.call("try_start_fishing")
		check(shore_started and int(fishing.get("state")) == FC.State.WAIT_BITE,
			"заброс с берега переводит в WAIT_BITE")
		await _tap_action("ui_cancel")
		await physics_frame
		check(int(fishing.get("state")) == FC.State.IDLE and not bool(player.get("input_locked")),
			"ui_cancel отменяет рыбалку: state == IDLE, input_locked == false")

		# Таймаут поклёвки («Сорвалась…»): по истечении BITE_WINDOW state -> IDLE, input_locked -> false.
		fishing.set("test_bite_delay", 0.05)
		var timeout_started: bool = fishing.call("try_start_fishing")
		var timeout_bite: bool = await _wait_for_bite() if timeout_started else false
		if timeout_bite:
			for i in 200:
				if int(fishing.get("state")) == FC.State.IDLE:
					break
				await physics_frame
		check(timeout_started and timeout_bite and int(fishing.get("state")) == FC.State.IDLE \
			and not bool(player.get("input_locked")) and not rig.visible and not ui_layer.visible,
			"истечение окна поклёвки («Сорвалась…») сбрасывает state == IDLE и снимает input_locked")

	# 9б. Запрет рыбалки на исключённых поверхностях (Bridge_cobble / Bridge_stone над водой).
	var bridge_pt := _find_bridge_spot(scene)
	check(not bridge_pt.is_empty(), "найден участок моста (%s) над водой для проверки EXCLUDED_SURFACES" % bridge_pt.get("name", "?"))
	if not bridge_pt.is_empty():
		check(bool(fishing.call("_is_excluded_collider", bridge_pt["collider"])),
			"_is_excluded_collider(Bridge) возвращает true")
		await _place_player(bridge_pt["pos"], bridge_pt["dir"])
		var bspace := player.get_world_3d().direct_space_state
		var bhit := bspace.intersect_ray(PhysicsRayQueryParameters3D.create(
			player.global_position + Vector3(0, 0.5, 0),
			player.global_position - Vector3(0, 1.5, 0),
			1
		))
		check(not bhit.is_empty() and bool(fishing.call("_is_excluded_collider", bhit.collider)),
			"Рэй стоит на исключённом настиле моста над водой")
		check((fishing.get("_active_spot") as Dictionary).is_empty(),
			"на мосту над водой _active_spot пуст")
		check(not fishing.call("try_start_fishing") and int(fishing.get("state")) == FC.State.IDLE,
			"на мосту try_start_fishing() возвращает false")

	# 10. Съедение окуня (+15 ОЗ), карася (+25 ОЗ) и продажа улова Марте.
	var perch_item: Resource = cdb.item(&"fish_perch")
	var perch_before: int = ps.count_of(perch_item)
	ps.hp = maxf(1.0, float(ps.max_hp) - 40.0)
	var hp_before: float = ps.hp
	var eat_started: bool = ps.start_use(perch_item)
	check(eat_started, "PlayerState.start_use(fish_perch) начато")
	for i in 90:
		await physics_frame
		if ps.eating == null:
			break
	check(ps.eating == null and is_equal_approx(float(ps.hp), hp_before + 15.0) and ps.count_of(perch_item) == perch_before - 1,
		"окунь съеден: +15 ОЗ (%.1f -> %.1f), количество %d -> %d" % [hp_before, float(ps.hp), perch_before, ps.count_of(perch_item)])

	if crucian_item != null and ps.count_of(crucian_item) > 0:
		var crucian_before: int = ps.count_of(crucian_item)
		ps.hp = maxf(1.0, float(ps.max_hp) - 40.0)
		var hp_crucian_before: float = ps.hp
		var eat_crucian: bool = ps.start_use(crucian_item)
		for i in 90:
			await physics_frame
			if ps.eating == null:
				break
		check(eat_crucian and ps.eating == null and is_equal_approx(float(ps.hp), hp_crucian_before + 25.0) \
			and ps.count_of(crucian_item) == crucian_before - 1,
			"карась съеден: +25 ОЗ (%.1f -> %.1f), количество %d -> %d" % [
				hp_crucian_before, float(ps.hp), crucian_before, ps.count_of(crucian_item)])

	var marta_buy: Dictionary = DATA.SHOPS["marta"]["buy"]
	check(int(marta_buy.get("fish_perch", 0)) == 8 and int(marta_buy.get("fish_crucian", 0)) == 14 \
		and int(marta_buy.get("fish_pike", 0)) == 20,
		"цены скупки рыбы у Марты верны (8 / 14 / 20)")

	await _place_player(marta.global_position + Vector3(0, 0, 2.0), Vector3(0, 0, -1))
	marta.call("open_shop")
	for i in 3:
		await process_frame
	var shop: Node = scene.get_node_or_null("ShopScreen")
	check(shop != null and bool(shop.call("is_open")), "лавка Марты открылась (ShopScreen)")
	if shop and bool(shop.call("is_open")):
		shop.set("_tab", "buy")
		shop.call("_refresh")
		await process_frame
		var pike_entry := {}
		for e in shop.call("_entries"):
			if e["item"] == pike_item and e["kind"] == "sell":
				pike_entry = e
				break
		check(not pike_entry.is_empty(), "щука (fish_pike) доступна во вкладке продажи у Марты")
		if not pike_entry.is_empty():
			var h_sell_before: int = ps.helios
			var pike_sell_before: int = ps.count_of(pike_item)
			shop.call("_deal", pike_entry)
			check(ps.helios == h_sell_before + 20 and ps.count_of(pike_item) == pike_sell_before - 1,
				"продажа щуки Марте: +20 гелиосов (%d -> %d), fish_pike %d -> %d" % [
					h_sell_before, ps.helios, pike_sell_before, ps.count_of(pike_item)])
		shop.call("close")
		await process_frame

	_finish(saved_quests, saved_player)
