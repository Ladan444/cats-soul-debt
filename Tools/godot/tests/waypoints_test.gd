extends SceneTree
## Тест навигатора (Waypoints): маршрут по дорогам между местами, привязка целей квестов к местам мира,
## своя метка. Запуск (в окне): godot_run.ps1 test Tools/godot/tests/waypoints_test.gd

var fails: Array[String] = []
var W: GDScript


func _initialize() -> void:
	_run.call_deferred()


func ok(cond: bool, what: String) -> void:
	print(("  ok  " if cond else "  FAIL ") + what)
	if not cond:
		fails.append(what)


func wait(s: float) -> void:
	await create_timer(s).timeout


func _run() -> void:
	W = load("res://scripts/ui/waypoints.gd")
	var pois: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world_routes.json"))["pois"]
	var tavern := Vector2(pois["tavern"]["at"][0], pois["tavern"]["at"][1])
	var shrine := Vector2(pois["shrine"]["at"][0], pois["shrine"]["at"][1])
	var rubezh := Vector2(pois["rubezh"]["at"][0], pois["rubezh"]["at"][1])
	var mine := Vector2(pois["mine"]["at"][0], pois["mine"]["at"][1])
	for pair in [["таверна → святилище", tavern, shrine], ["таверна → Рубеж", tavern, rubezh], ["таверна → шахта", tavern, mine]]:
		var r: PackedVector2Array = W.find_route(pair[1], pair[2])
		var straight: float = (pair[1] as Vector2).distance_to(pair[2])
		var len: float = W.length_of(r)
		print("    %s: %d точек, %.0f м (напрямик %.0f)" % [pair[0], r.size(), len, straight])
		ok(r.size() >= 3, "%s — маршрут по дорогам (есть промежуточные точки)" % pair[0])
		ok(len >= straight and len < straight * 2.6 + 400.0, "%s — длина разумная" % pair[0])
		ok(r[0] == pair[1] and r[r.size() - 1] == pair[2], "%s — начинается и кончается в заданных точках" % pair[0])
	# Маршруты не идут сквозь дома деревни (контуры «buildings»): от таверны и от колодца до мест Главы 1.
	var bds: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/world_routes.json"))["buildings"]
	ok(bds.size() >= 10, "в данных есть контуры домов (%d)" % bds.size())
	var well := Vector2(0, 0)
	var goals := {"кузница": pois["smithy"]["at"], "дом Лиары": pois["liara"]["at"], "жилые дома": pois["homes"]["at"], "мельница": pois["mill"]["at"],
		"Лесное святилище": pois["shrine"]["at"], "лагерь охотников": pois["hunters"]["at"], "причал": pois["pier"]["at"]}
	for from in [tavern, well]:
		for gname in goals:
			var to := Vector2(goals[gname][0], goals[gname][1])
			var rr: PackedVector2Array = W.find_route(from, to)
			var bad := ""
			for i in range(rr.size() - 1):
				for b in bds:
					var poly := PackedVector2Array()
					for q in b["poly"]:
						poly.append(Vector2(q[0], q[1]))
					if Geometry2D.is_point_in_polygon(rr[i], poly) or Geometry2D.is_point_in_polygon(rr[i + 1], poly):
						continue
					if W._crosses(rr[i], rr[i + 1], poly):
						bad = String(b["id"])
			ok(bad == "", "маршрут %s → %s не идёт сквозь дом %s" % [("таверна" if from == tavern else "колодец"), gname, bad])
	# Дорога ближе напрямик: первый участок от Рэя ведёт к настоящей дороге, а не к условному соединению.
	var rs: PackedVector2Array = W.find_route(well, shrine)
	ok(W.distance_to_road(rs[1]) < 1.0, "от колодца первый участок упирается в настоящую дорогу (%.1f м)" % W.distance_to_road(rs[1]))
	# Мосты: путь на другой берег реки существует (граф связный между деревней и лагерем у главного моста).
	var camp := Vector2(pois["hunters"]["at"][0], pois["hunters"]["at"][1])
	var rc: PackedVector2Array = W.find_route(tavern, camp)
	ok(W.length_of(rc) < tavern.distance_to(camp) * 2.2, "таверна → лагерь (через главный мост) — не гигантский крюк")
	# Игра: мир, цель шага главного задания, метка.
	root.get_node("SaveGame").new_game(1, "res://scenes/levels/world.tscn")
	await wait(3.0)
	var t: Array = W.targets(self)
	print("    целей: ", t.size(), " ", t)
	ok(W.in_world(self), "в сцене мира")
	var tg: Dictionary = W.main_target(self)
	ok(not tg.is_empty(), "у первого шага «Поговорить с графом» есть цель (граф в таверне)")
	var route: PackedVector2Array = W.route(self)
	ok(route.size() >= 2, "маршрут до цели построен (%d точек)" % route.size())
	W.custom = shrine
	var tg2: Dictionary = W.main_target(self)
	ok(tg2.get("kind", "") == "custom", "своя метка важнее задания")
	W.custom = null
	# В долине входы стоят в других точках, чем подписи зданий на рисованной карте.
	var qs := root.get_node("QuestState")
	var gate: Vector3 = current_scene.get_node("ExitToRubezh").global_position
	var inn: Vector3 = current_scene.get_node("ExitToTavern").global_position
	var gate_at := Vector2(gate.x, gate.z)
	var inn_at := Vector2(inn.x, inn.z)
	for step in 8:
		var event: String = qs.waiting_for("chapter1")
		var expected := inn_at if event == "talk:velmor" else gate_at
		var path: PackedVector2Array = W.route(self)
		ok(not path.is_empty() and path[-1].is_equal_approx(expected),
			"шаг %d (%s): пунктир кончается в зоне перехода" % [step, event])
		qs.complete_step("chapter1")
	ok(W.main_target(self).is_empty(), "во время финала нет лишней метки в долине")
	# Реальная арка предмостной башни: линия в обе стороны проходит между опорами.
	var bridges: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/levels/world_bridges.json"))
	var deck: Array = bridges.filter(func(b): return b["name"] == "Мост к воротам Рубежа")[0]["deck"]
	var arch := Vector2(deck[0][0], deck[0][1])
	var approach := arch + gate_at.direction_to(arch) * 3.0
	# Ось ребра в графе совпадает с X ворот; геометрия арки смещена на 2 см.
	var mid := Vector2(gate_at.x, lerpf(gate_at.y, arch.y, 0.75))
	for ends in [[mid, gate_at], [gate_at, mid]]:
		var segment: PackedVector2Array = W.find_route(ends[0], ends[1])
		ok(segment.size() == 2 and segment[0].is_equal_approx(ends[0]) and segment[1].is_equal_approx(ends[1]),
			"пересчёт на мосту без разворота за решёткой")
	for ends in [[inn_at, gate_at], [gate_at, inn_at]]:
		var path: PackedVector2Array = W.find_route(ends[0], ends[1])
		var distance := INF
		for i in range(1, path.size()):
			var q := Geometry2D.get_closest_point_to_segment(approach, path[i - 1], path[i])
			distance = minf(distance, approach.distance_to(q))
		ok(distance < 1.0, "маршрут через центр арки: отклонение %.2f м" % distance)
	qs.reset_quest("chapter1")
	qs.complete_step("chapter1")
	await RenderingServer.frame_post_draw
	var out := ProjectSettings.globalize_path("res://").path_join("../../Арт/Скриншоты").simplify_path()
	DirAccess.make_dir_recursive_absolute(out)
	root.get_texture().get_image().save_png(out.path_join("waypoints_minimap.png"))
	print("=== ОШИБОК: %d ===" % fails.size())
	quit(1 if fails.size() > 0 else 0)
