extends SceneTree
## Проверка травы и оптимизации под слабые ПК (GrassField + NatureScatter + foliage.gdshader):
## - полное vs «Слабый ПК» качество (число пучков, радиус стриминга, дальность и тени кустов);
## - перестройка травы при смене fx_quality прямо во время паузы (меню настроек);
## - ноль пучков на дорогах (world_roads.json), на брусчатке двора, в таверне и в коллизиях;
## - смена детализации внутри одной 12 м клетки без перескока пучков дальнего слоя;
## - очистка старых участков при переходе и свежие скриншоты в Арт/Скриншоты.

const ROADS_FILE := "res://assets/levels/world_roads.json"
var shot_dir := ProjectSettings.globalize_path("res://").path_join("../../Арт/Скриншоты").simplify_path()

var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("OK   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _count_grass(grass: Node) -> Dictionary:
	var inst := 0
	var nodes := 0
	for c in grass.get_children():
		if c is MultiMeshInstance3D and c.visible and c.multimesh:
			nodes += 1
			inst += c.multimesh.instance_count
	return {"nodes": nodes, "instances": inst}


func _wait_grass_idle(grass: Node, player: Node3D, max_frames := 240) -> bool:
	for i in max_frames:
		await process_frame
		var want_c := Vector2i(floori(player.global_position.x / 12.0), floori(player.global_position.z / 12.0))
		var c_val: Variant = grass.get("_center")
		var pending_val: Variant = grass.get("_pending")
		var extra_val: Variant = grass.get("_extra_pending")
		if not (c_val is Vector2i and pending_val is Array and extra_val is Array):
			return false
		if (c_val as Vector2i) == want_c and (pending_val as Array).is_empty() and (extra_val as Array).is_empty():
			return true
	return false


func _load_roads() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROADS_FILE))
	if not parsed is Array:
		return out
	for item in parsed:
		if not item is Dictionary:
			continue
		var pts_raw: Array = item.get("pts", [])
		if pts_raw.size() < 2:
			continue
		var pts := PackedVector2Array()
		pts.resize(pts_raw.size())
		for i in pts_raw.size():
			pts[i] = Vector2(float(pts_raw[i][0]), -float(pts_raw[i][1]))
		out.append({"kind": String(item.get("kind", "")), "half": float(item.get("half", 1.5)), "pts": pts})
	return out


func _point_in_road(x: float, z: float, roads: Array[Dictionary]) -> bool:
	var p := Vector2(x, z)
	for road in roads:
		var half: float = road["half"]
		var half_sq := half * half
		var pts: PackedVector2Array = road["pts"]
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ab := b - a
			var len_sq := ab.length_squared()
			var closest := a if len_sq <= 1e-6 else a + ab * clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
			if p.distance_squared_to(closest) < half_sq:
				return true
	return false


func _place_player(player: Node3D, cam: Node3D, grass: Node3D, x: float, z: float) -> void:
	var y_val: Variant = grass.call("_height", x, z)
	var y: float = float(y_val) if y_val != null else player.global_position.y
	player.global_position = Vector3(x, y + 0.05, z)
	if cam:
		cam.call("snap_to_target")


func _finish(settings: Node, saved_q: int) -> void:
	paused = false
	if settings:
		settings.set_value("fx_quality", saved_q)
	print("ИТОГ: ", "всё хорошо" if fails == 0 else "ошибок %d" % fails)
	quit(fails)


func _save_shot(filename: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 3:
		await process_frame
	var img := root.get_texture().get_image()
	if img:
		DirAccess.make_dir_recursive_absolute(shot_dir)
		img.save_png(shot_dir.path_join(filename))


func _run() -> void:
	var settings := root.get_node_or_null("Settings")
	var saved_q: int = int(settings.get_value("fx_quality")) if settings else 0
	var tod := root.get_node_or_null("TimeOfDay")
	if tod:
		tod.set_hour(12.0)
	if settings:
		settings.set_value("fx_quality", 0)
	change_scene_to_file("res://scenes/levels/world.tscn")
	for i in 10:
		await process_frame
	var scene := current_scene
	var player: Node3D = scene.get_node_or_null("Player") if scene else null
	var cam: Node3D = scene.get_node_or_null("Camera3D") if scene else null
	var grass: Node3D = scene.get_node_or_null("Grass") if scene else null
	var nature: Node3D = scene.get_node_or_null("Nature") if scene else null
	check(scene != null and player != null and grass != null and nature != null, "узлы Grass и Nature найдены")
	if scene == null or player == null or grass == null or nature == null:
		_finish(settings, saved_q)
		return
	var scripts_ok: bool = grass.get("_cells") is Dictionary and nature.get("_chunks") is Array
	check(scripts_ok, "скрипты Grass и Nature загружены")
	if not scripts_ok:
		_finish(settings, saved_q)
		return

	var roads := _load_roads()
	check(roads.size() > 0, "загружены дороги world_roads.json (%d)" % roads.size())

	# 1. Деревня / таверна / бочки / брусчатка — ноль травы внутри постройки и на мощении.
	var horst: Node3D = scene.get_node_or_null("Villagers/Villager_horst")
	var tavern := scene.find_child("Edit_house_tavern", true, false) as Node3D
	if horst:
		_place_player(player, cam, grass, horst.global_position.x, horst.global_position.z)
		check(await _wait_grass_idle(grass, player), "трава достроилась в деревне")
		await _save_shot("grass_village_yard.png")
	if tavern:
		_place_player(player, cam, grass, tavern.global_position.x, tavern.global_position.z + 8.0)
		await _wait_grass_idle(grass, player)
		var tp := tavern.global_position
		var inside_tavern := 0
		for c in grass.get_children():
			if c is MultiMeshInstance3D and c.visible and c.multimesh:
				var mm: MultiMesh = c.multimesh
				var base := (c as Node3D).global_position
				for k in mm.instance_count:
					var pt := base + mm.get_instance_transform(k).origin
					if Vector2(pt.x - tp.x, pt.z - tp.z).length() < 3.0:
						inside_tavern += 1
		check(inside_tavern == 0, "внутри таверны травы нет (%d)" % inside_tavern)

	# 2. Край грунтовой дороги + проверка всех активных пучков против дорог и коллизий.
	var road_pt := Vector2.ZERO
	for r in roads:
		if r["kind"] == "road" and (r["pts"] as PackedVector2Array).size() >= 6:
			var pts: PackedVector2Array = r["pts"]
			road_pt = pts[pts.size() / 2]
			break
	if road_pt != Vector2.ZERO:
		_place_player(player, cam, grass, road_pt.x + 3.2, road_pt.y)
		check(await _wait_grass_idle(grass, player), "трава достроилась у края дороги")
		await _save_shot("grass_road_edge.png")
		var road_hits := 0
		var col_hits := 0
		var checked_col := 0
		var space := player.get_world_3d().direct_space_state
		var ray := PhysicsRayQueryParameters3D.new()
		ray.collision_mask = 1
		ray.hit_from_inside = true
		var exclude: Array[RID] = []
		var raw_ex: Variant = grass.get("_terrain_exclude")
		if raw_ex is Array:
			for rid in raw_ex:
				if rid is RID:
					exclude.append(rid)
		ray.exclude = exclude
		for c in grass.get_children():
			if c is MultiMeshInstance3D and c.visible and c.multimesh:
				var mm: MultiMesh = c.multimesh
				var base := (c as Node3D).global_position
				for k in mm.instance_count:
					var pt := base + mm.get_instance_transform(k).origin
					if _point_in_road(pt.x, pt.z, roads):
						road_hits += 1
					if k % 8 == 0:
						checked_col += 1
						ray.from = Vector3(pt.x, pt.y + 24.0, pt.z)
						ray.to = Vector3(pt.x, pt.y - 0.05, pt.z)
						if not space.intersect_ray(ray).is_empty():
							col_hits += 1
		check(road_hits == 0, "на дорогах пучков травы нет (%d)" % road_hits)
		check(col_hits == 0, "трава не пробивает постройки и бочки (проверено %d: %d)" % [checked_col, col_hits])

	# 3. Чистый луг (x=-52, z=76): полное vs «Слабый ПК», смена в паузе и LOD без перескока.
	var meadow_x := -52.0
	var meadow_z := 76.0
	# Поставим Рэя в начало 12 м клетки, чтобы иметь свободный сдвиг внутри той же клетки.
	var cell_x := floorf(meadow_x / 12.0) * 12.0 + 0.5
	var cell_z := floorf(meadow_z / 12.0) * 12.0 + 6.0
	_place_player(player, cam, grass, cell_x, cell_z)
	check(await _wait_grass_idle(grass, player), "трава достроилась на лугу (полное качество)")
	await _save_shot("grass_full.png")
	var full := _count_grass(grass)
	check(full.instances > 1800 and full.nodes > 12,
		"полное качество на лугу: %d пучков в %d MultiMesh" % [full.instances, full.nodes])
	check(is_equal_approx(float(nature.get("_stream_radius")), 66.0),
		"NatureScatter полный радиус подлеска: %.1f" % float(nature.get("_stream_radius")))

	# 3a. Проверка внутриклеточного LOD: (2, 1) меняет расстояние 31.85 м -> 23.32 м без выхода из клетки.
	var cells_raw: Variant = grass.get("_cells")
	var cells: Dictionary = cells_raw if cells_raw is Dictionary else {}
	var stay_cell := Vector2i(floori(cell_x / 12.0), floori(cell_z / 12.0))
	var near_key := stay_cell + Vector2i(2, 1)
	var before_far_count := -1
	var before_far_pos := Vector3.ZERO
	if cells.has(near_key) and cells[near_key]["large_far"] != null:
		var mm_far: MultiMesh = (cells[near_key]["large_far"] as MultiMeshInstance3D).multimesh
		before_far_count = mm_far.instance_count
		if before_far_count > 0:
			before_far_pos = mm_far.get_instance_transform(0).origin
	var was_detail: bool = cells.has(near_key) and bool(cells[near_key]["detail"])
	_place_player(player, cam, grass, cell_x + 9.5, cell_z)
	await _wait_grass_idle(grass, player)
	var stay_cell_after := Vector2i(floori(player.global_position.x / 12.0), floori(player.global_position.z / 12.0))
	check(stay_cell_after == stay_cell, "сдвиг 9.5 м остался в той же 12 м клетке")
	if cells.has(near_key):
		var now_detail: bool = bool(cells[near_key]["detail"])
		check(not was_detail and now_detail,
			"детализация обновилась без выхода из 12 м клетки (клетка %s: %s -> %s)" % [near_key, was_detail, now_detail])
		if before_far_count > 0 and cells[near_key]["large_far"] != null:
			var mm_far2: MultiMesh = (cells[near_key]["large_far"] as MultiMeshInstance3D).multimesh
			var same_pos := mm_far2.instance_count == before_far_count and mm_far2.get_instance_transform(0).origin.is_equal_approx(before_far_pos)
			check(same_pos, "дальний слой травы не перескакивает при включении ближней детализации")
	# Переход к клетке с boundary_key не мешает — вернёмся на cell_x перед замером weak.
	_place_player(player, cam, grass, cell_x, cell_z)
	await _wait_grass_idle(grass, player)

	# 4. Переключение на «Слабый ПК» во время паузы (имитация меню настроек).
	paused = true
	if settings:
		settings.set_value("fx_quality", 1)
	check(await _wait_grass_idle(grass, player), "трава перестроилась даже при get_tree().paused = true")
	var weak := _count_grass(grass)
	check(weak.instances > 400 and weak.instances < full.instances,
		"слабый ПК снизил число пучков в паузе: %d -> %d" % [full.instances, weak.instances])
	check(is_equal_approx(float(nature.get("_stream_radius")), 46.0),
		"NatureScatter слабый радиус подлеска: %.1f" % float(nature.get("_stream_radius")))
	var bush_shadow_on := 0
	var grass_range_ok := true
	var chunks_raw: Variant = nature.get("_chunks")
	if chunks_raw is Array:
		for ch in chunks_raw:
			if not ch is Dictionary:
				continue
			var grp: String = str(ch.get("group", ""))
			var mmi: MultiMeshInstance3D = ch.get("node") as MultiMeshInstance3D
			if mmi == null:
				continue
			if grp == "bush" and mmi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				bush_shadow_on += 1
			if grp == "grass" and mmi.visibility_range_end > 30.0:
				grass_range_ok = false
	check(bush_shadow_on == 0 and grass_range_ok,
		"слабый ПК в NatureScatter выключил тени кустов (%d) и укоротил дальность травы" % bush_shadow_on)
	paused = false
	await _save_shot("grass_weak.png")

	# 5. Переход на 60 м — старые участки освобождаются.
	var cells_before_raw: Variant = grass.get("_cells")
	var cells_before: int = (cells_before_raw as Dictionary).size() if cells_before_raw is Dictionary else 0
	_place_player(player, cam, grass, cell_x + 60.0, cell_z)
	await _wait_grass_idle(grass, player)
	var after_move := _count_grass(grass)
	var cells_after_raw: Variant = grass.get("_cells")
	var cells_after: int = (cells_after_raw as Dictionary).size() if cells_after_raw is Dictionary else 0
	check(after_move.instances > 250 and cells_after <= cells_before + 10,
		"после перехода 60 м старые клетки очищены (клеток %d, пучков %d)" % [cells_after, after_move.instances])

	_finish(settings, saved_q)
