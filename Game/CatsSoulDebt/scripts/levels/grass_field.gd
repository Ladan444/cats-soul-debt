class_name GrassField
extends Node3D
## Трава вокруг Рэя в большом мире (сотни тысяч пучков в файл не пишем — PROGRESS, мир вокруг Брода):
## участки CELL × CELL м в радиусе RADIUS вокруг Рэя появляются и исчезают по ходу. Пучки — модели пака
## (меши и материал листвы берутся у NatureScatter), точки — детерминированно по номеру участка,
## высота — из сетки высот рельефа, густота — по билинейной выборке карты смешивания земли и коридорам
## дорог из world_roads.json (на дорогах, брусчатке, гальке, скалах, пашне, под водой и в снегу травы нет;
## на сухой траве и в тени леса — реже). Для каждого прошедшего отбор пучка луч сверху отсекает
## постройки, мосты, причалы, бочки, камни и стволы (для крупных пучков — с запасом по радиусу).
##
## Чтобы трава была живой и густой, но не закрывала Рэя и не грузила слабый ПК:
## - крупные пучки масштабируются в 1,15–1,45 раза (высота ~0,6–0,75 м — по колено/бедро Рэя);
## - дальний план — базовый слой крупной травы (DENSITY_FAR), который не перестраивается при приближении;
## - вблизи (DETAIL_RADIUS) поверх него добавляются дополнительные крупные пучки, мелкая трава и цветы;
## - «Слабый ПК» в настройках уменьшает плотность, радиус и дальность детализации (и перестраивается даже в паузе).

const CELL := 12.0
const RADIUS := 52.0
const DETAIL_RADIUS := 30.0
const DETAIL_DROP := 38.0
const DETAIL_MOVE_STEP := 2.5
## Дальний план (постоянная база участка) и ближняя добавка — пучки на границе не перескакивают.
const DENSITY_FAR := {"Grass_Large_Extruded": 0.25}
const DENSITY_NEAR := {
	"Grass_Large_Extruded": 0.75,
	"Grass_Small": 1.8,
	"Flower_2_Clump": 0.05,
}
## Размер пучка: крупная трава до колена/бедра, мелкая — у земли, цветы — чуть выше.
const SCALE_RANGE := {
	"Grass_Large_Extruded": Vector2(1.25, 1.65),
	"Grass_Small": Vector2(1.2, 1.7),
	"Flower_2_Clump": Vector2(1.5, 2.1),
}
const BUILD_PER_FRAME := 3
const WEAK_DENSITY := 0.55
const WEAK_RADIUS := 42.0
const WEAK_DETAIL_RADIUS := 24.0
const ROAD_MARGIN := 0.35
const BARE_CUTOFF := 0.32
const TALL_BARE_CUTOFF := 0.16
const CLUMP_CLEARANCE := 0.22
const RAY_TOP_OFFSET := 24.0
const RAY_BOTTOM_OFFSET := -0.05

@export var player_path: NodePath
@export var nature_path: NodePath
@export var terrain_shape_path: NodePath
@export_file("*.json") var roads_path := "res://assets/levels/world_roads.json"
## Карта смешивания (те же текстуры, что у шейдера земли) и её привязка.
@export var splat_a: Texture2D
@export var splat_b: Texture2D
@export var splat_c: Texture2D
@export var splat_origin := Vector2.ZERO
@export var splat_step := 2.0

var _first_physics := -1
var _pending: Array[Vector2i] = []
var _extra_pending: Array[Vector2i] = []
var _player: Node3D
var _meshes: Dictionary = {}
## Участок → {nodes, detail, roads, large_far, extra}.
var _cells: Dictionary = {}
var _center := Vector2i(1 << 30, 0)
var _detail_pos := Vector2(1e9, 1e9)
var _heights: PackedFloat32Array
var _hw := 0
var _hd := 0
var _h_origin := Vector2.ZERO
var _h_step := 2.0
var _a: Image
var _b: Image
var _c: Image
var _roads: Array[Dictionary] = []
var _terrain_exclude: Array[RID] = []
var _weak := false
var _radius := RADIUS
var _detail_radius := DETAIL_RADIUS
var _detail_drop := DETAIL_DROP
var _density_scale := 1.0


func _ready() -> void:
	# Перестройка при переключении качества в паузе (SettingsMenu) должна срабатывать сразу за панелью.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = get_node_or_null(player_path) as Node3D
	var nature := get_node_or_null(nature_path)
	if nature:
		for model in DENSITY_NEAR:
			if nature.meshes.has(model):
				_meshes[model] = nature.meshes[model]
		for model in DENSITY_FAR:
			if nature.meshes.has(model):
				_meshes[model] = nature.meshes[model]
	var cs := get_node_or_null(terrain_shape_path) as CollisionShape3D
	if cs:
		if cs.get_parent() is CollisionObject3D:
			_terrain_exclude = [(cs.get_parent() as CollisionObject3D).get_rid()]
		if cs.shape is HeightMapShape3D:
			var hm := cs.shape as HeightMapShape3D
			_heights = hm.map_data
			_hw = hm.map_width
			_hd = hm.map_depth
			_h_step = cs.scale.x
			# Угол сетки (Godot x, z) — центр формы минус половина размера.
			_h_origin = Vector2(cs.global_position.x - (_hw - 1) * _h_step / 2.0,
				cs.global_position.z - (_hd - 1) * _h_step / 2.0)
	_a = _image(splat_a)
	_b = _image(splat_b)
	_c = _image(splat_c)
	_load_roads()
	var settings := get_node_or_null("/root/Settings")
	if settings:
		_weak = int(settings.get_value("fx_quality")) == 1
		settings.changed.connect(_on_setting_changed)
	_apply_quality()


func _image(tex: Texture2D) -> Image:
	if tex == null:
		return null
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	return img


func _load_roads() -> void:
	_roads.clear()
	if roads_path.is_empty() or not FileAccess.file_exists(roads_path):
		return
	var text := FileAccess.get_file_as_string(roads_path)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Array:
		return
	for item in parsed:
		if not item is Dictionary:
			continue
		var pts_raw: Array = item.get("pts", [])
		if pts_raw.size() < 2:
			continue
		var pad := float(item.get("half", 1.5)) + ROAD_MARGIN
		var pts := PackedVector2Array()
		pts.resize(pts_raw.size())
		var min_x := INF
		var max_x := -INF
		var min_z := INF
		var max_z := -INF
		for i in pts_raw.size():
			var pt: Array = pts_raw[i]
			var gx := float(pt[0])
			var gz := -float(pt[1])
			pts[i] = Vector2(gx, gz)
			min_x = minf(min_x, gx)
			max_x = maxf(max_x, gx)
			min_z = minf(min_z, gz)
			max_z = maxf(max_z, gz)
		_roads.append({
			"pts": pts,
			"pad_sq": pad * pad,
			"min_x": min_x - pad,
			"max_x": max_x + pad,
			"min_z": min_z - pad,
			"max_z": max_z + pad,
		})


func _apply_quality() -> void:
	_radius = WEAK_RADIUS if _weak else RADIUS
	_detail_radius = WEAK_DETAIL_RADIUS if _weak else DETAIL_RADIUS
	_detail_drop = _detail_radius + 8.0
	_density_scale = WEAK_DENSITY if _weak else 1.0


func _on_setting_changed(key: String) -> void:
	if key != "fx_quality":
		return
	var settings := get_node_or_null("/root/Settings")
	if settings == null:
		return
	var weak := int(settings.get_value("fx_quality")) == 1
	if weak == _weak:
		return
	_weak = weak
	_apply_quality()
	_clear_cells()
	_center = Vector2i(1 << 30, 0)
	_detail_pos = Vector2(1e9, 1e9)


func _process(_delta: float) -> void:
	if _player == null or _meshes.is_empty() or _heights.is_empty():
		return
	# Лучи «нет ли над точкой постройки/бочки» нужны готовой физике: коллизии world_level ставит в _ready,
	# в мир они попадают через такт — первые клетки иначе засевали траву внутри домов.
	if _first_physics < 0:
		_first_physics = Engine.get_physics_frames()
	if Engine.get_physics_frames() - _first_physics < 2:
		return
	var budget := BUILD_PER_FRAME
	while budget > 0 and not _pending.is_empty():
		var key: Vector2i = _pending.pop_front()
		if not _cells.has(key):
			_build_cell(key)
			budget -= 1
	while budget > 0 and not _extra_pending.is_empty():
		var key: Vector2i = _extra_pending.pop_front()
		if _cells.has(key) and not bool(_cells[key]["detail"]) and _want_detail(key):
			_build_extra(key)
			budget -= 1
	var p := _player.global_position
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var moved_cell := c != _center
	if moved_cell:
		_center = c
		var r := int(ceil(_radius / CELL))
		var want := {}
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if Vector2(dx, dz).length() * CELL <= _radius + CELL:
					want[c + Vector2i(dx, dz)] = true
		for key in _cells.keys():
			if not want.has(key):
				_free_cell(key)
		for i in range(_extra_pending.size() - 1, -1, -1):
			if not want.has(_extra_pending[i]):
				_extra_pending.remove_at(i)
		_pending.clear()
		for key in want:
			if not _cells.has(key):
				_pending.append(key)
		_pending.sort_custom(func(a: Vector2i, b: Vector2i): return (a - c).length_squared() < (b - c).length_squared())
	# Детализация пересчитывается каждые 2,5 м пути независимо от границ 12 м клетки: иначе LOD залипал внутри клетки.
	var p2 := Vector2(p.x, p.z)
	if moved_cell or p2.distance_squared_to(_detail_pos) >= DETAIL_MOVE_STEP * DETAIL_MOVE_STEP:
		_detail_pos = p2
		for key in _cells.keys():
			var want_d := _want_detail(key)
			if want_d:
				if not bool(_cells[key]["detail"]) and not _extra_pending.has(key):
					_extra_pending.append(key)
			else:
				_extra_pending.erase(key)
				if bool(_cells[key]["detail"]):
					_drop_extra(key)
		_extra_pending.sort_custom(func(a: Vector2i, b: Vector2i): return _cell_dist_sq(a, p2) < _cell_dist_sq(b, p2))


func _cell_dist_sq(key: Vector2i, p2: Vector2) -> float:
	return Vector2((key.x + 0.5) * CELL, (key.y + 0.5) * CELL).distance_squared_to(p2)


## Высота земли в точке Godot (x, z) — билинейно по сетке коллизии.
func _height(x: float, z: float) -> float:
	var fx := (x - _h_origin.x) / _h_step
	var fz := (z - _h_origin.y) / _h_step
	var i := clampi(int(floor(fx)), 0, _hw - 2)
	var k := clampi(int(floor(fz)), 0, _hd - 2)
	var tx := clampf(fx - i, 0.0, 1.0)
	var tz := clampf(fz - k, 0.0, 1.0)
	var h00 := _heights[k * _hw + i]
	var h10 := _heights[k * _hw + i + 1]
	var h01 := _heights[(k + 1) * _hw + i]
	var h11 := _heights[(k + 1) * _hw + i + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func _roads_for_cell(base_x: float, base_z: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var end_x := base_x + CELL
	var end_z := base_z + CELL
	for road in _roads:
		if float(road["max_x"]) >= base_x and float(road["min_x"]) <= end_x and float(road["max_z"]) >= base_z and float(road["min_z"]) <= end_z:
			out.append(road)
	return out


func _on_road(x: float, z: float, roads: Array[Dictionary]) -> bool:
	var p := Vector2(x, z)
	for road in roads:
		if x < float(road["min_x"]) or x > float(road["max_x"]) or z < float(road["min_z"]) or z > float(road["max_z"]):
			continue
		var pts: PackedVector2Array = road["pts"]
		var pad_sq := float(road["pad_sq"])
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ab := b - a
			var len_sq := ab.length_squared()
			var closest := a
			if len_sq > 1e-6:
				var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
				closest = a + ab * t
			if p.distance_squared_to(closest) <= pad_sq:
				return true
	return false


func _sample(img: Image, px_f: float, py_f: float) -> Color:
	var w := img.get_width()
	var h := img.get_height()
	var fx := clampf(px_f, 0.0, float(w - 1))
	var fy := clampf(py_f, 0.0, float(h - 1))
	var x0 := int(floor(fx))
	var y0 := int(floor(fy))
	var x1 := mini(x0 + 1, w - 1)
	var y1 := mini(y0 + 1, h - 1)
	var tx := fx - x0
	var ty := fy - y0
	var c00 := img.get_pixel(x0, y0)
	var c10 := img.get_pixel(x1, y0)
	var c01 := img.get_pixel(x0, y1)
	var c11 := img.get_pixel(x1, y1)
	return c00.lerp(c10, tx).lerp(c01.lerp(c11, tx), ty)


## Доля травы (0…1) по карте смешивания и дорогам в точке Godot (x, z).
func _grass_weight(x: float, z: float, strict_tall: bool, roads: Array[Dictionary]) -> float:
	if not roads.is_empty() and _on_road(x, z, roads):
		return 0.0
	if _a == null:
		return 1.0
	var px_f := (x - splat_origin.x) / splat_step
	var py_f := (-z - splat_origin.y) / splat_step
	var a := _sample(_a, px_f, py_f)
	var b := _sample(_b, px_f, py_f)
	var c := _sample(_c, px_f, py_f)
	var bare := maxf(maxf(a.r, a.b), maxf(maxf(a.a * 0.9, b.r), maxf(b.g * 0.85, maxf(c.g, c.b))))
	var cutoff := TALL_BARE_CUTOFF if strict_tall else BARE_CUTOFF
	if bare >= cutoff:
		return 0.0
	var edge := bare / cutoff
	var w := 1.0 - edge * edge
	w *= 1.0 - 0.45 * a.g
	w *= 1.0 - 0.4 * b.a
	return clampf(w, 0.0, 1.0)


func _ray_clear(space: PhysicsDirectSpaceState3D, ray: PhysicsRayQueryParameters3D, x: float, y: float, z: float,
		wide: bool) -> bool:
	var top := y + RAY_TOP_OFFSET
	var bottom := y + RAY_BOTTOM_OFFSET
	ray.from = Vector3(x, top, z)
	ray.to = Vector3(x, bottom, z)
	if not space.intersect_ray(ray).is_empty():
		return false
	if not wide:
		return true
	for off in [
		Vector2(-CLUMP_CLEARANCE, -CLUMP_CLEARANCE),
		Vector2(CLUMP_CLEARANCE, -CLUMP_CLEARANCE),
		Vector2(-CLUMP_CLEARANCE, CLUMP_CLEARANCE),
		Vector2(CLUMP_CLEARANCE, CLUMP_CLEARANCE),
	]:
		ray.from = Vector3(x + off.x, top, z + off.y)
		ray.to = Vector3(x + off.x, bottom, z + off.y)
		if not space.intersect_ray(ray).is_empty():
			return false
	return true


## Нужна ли участку полная детализация. Для уже построенного — с запасом на отпускание (DETAIL_DROP).
func _want_detail(key: Vector2i) -> bool:
	var p := _player.global_position
	var was := false
	if _cells.has(key):
		was = bool(_cells[key]["detail"])
	var limit := _detail_drop if was else _detail_radius
	return _cell_dist_sq(key, Vector2(p.x, p.z)) <= limit * limit


func _build_cell(key: Vector2i) -> void:
	var base := Vector3(key.x * CELL, 0.0, key.y * CELL)
	var roads := _roads_for_cell(base.x, base.z)
	var cell := {
		"nodes": [],
		"detail": false,
		"roads": roads,
		"large_far": null,
		"extra": [],
	}
	_cells[key] = cell
	var far := _make_multimesh(key, "Grass_Large_Extruded", DENSITY_FAR["Grass_Large_Extruded"] * _density_scale,
		base, roads, 991, true)
	if far:
		cell["large_far"] = far
		cell["nodes"].append(far)
	if _want_detail(key):
		_build_extra(key)


## Ближняя добавка поверх постоянного базового слоя: добавочная крупная трава, мелкая трава и цветы.
func _build_extra(key: Vector2i) -> void:
	var cell: Dictionary = _cells[key]
	if bool(cell["detail"]):
		return
	cell["detail"] = true
	var base := Vector3(key.x * CELL, 0.0, key.y * CELL)
	var roads: Array[Dictionary] = cell["roads"]
	for model: String in DENSITY_NEAR:
		var wide: bool = model == "Grass_Large_Extruded" or model.begins_with("Flower")
		var salt: int = 0 if model == "Grass_Large_Extruded" else (73 if model.begins_with("Flower") else 37)
		var mmi := _make_multimesh(key, model, float(DENSITY_NEAR[model]) * _density_scale, base, roads, salt, wide)
		if mmi:
			cell["nodes"].append(mmi)
			cell["extra"].append(mmi)


func _drop_extra(key: Vector2i) -> void:
	var cell: Dictionary = _cells[key]
	if not bool(cell["detail"]):
		return
	cell["detail"] = false
	for n in cell["extra"]:
		n.visible = false
		cell["nodes"].erase(n)
		n.queue_free()
	cell["extra"].clear()


func _free_cell(key: Vector2i) -> void:
	var cell: Dictionary = _cells[key]
	for n in cell["nodes"]:
		n.visible = false
		n.queue_free()
	_cells.erase(key)


func _clear_cells() -> void:
	for key in _cells:
		for n in _cells[key]["nodes"]:
			n.visible = false
			n.queue_free()
	_cells.clear()
	_pending.clear()
	_extra_pending.clear()


## Пучки одного участка: точки, поворот, масштаб, оттенок и фаза ветра — детерминированно.
func _make_multimesh(key: Vector2i, model: String, density: float, base: Vector3, roads: Array[Dictionary],
		salt: int, wide: bool) -> MultiMeshInstance3D:
	var mesh: Mesh = _meshes.get(model)
	if mesh == null or density <= 0.0:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(key.x, key.y, hash(model) + salt))
	var space := get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.new()
	ray.collision_mask = 1
	ray.hit_from_inside = true
	ray.exclude = _terrain_exclude
	var xforms: Array[Transform3D] = []
	var tints: PackedFloat32Array = []
	var phases: PackedFloat32Array = []
	var patches: PackedFloat32Array = []
	var n := int(CELL * CELL * density)
	var scale_range: Vector2 = SCALE_RANGE.get(model, Vector2(1.0, 1.0))
	var is_flower := model.begins_with("Flower")
	for i in n:
		var x := base.x + rng.randf() * CELL
		var z := base.z + rng.randf() * CELL
		var keep := rng.randf()
		var yaw := rng.randf() * TAU
		var s := rng.randf_range(scale_range.x, scale_range.y)
		# Травинки уже, чем шире пучок: живые острые кустики, а не лопухи.
		var width := 1.0 if is_flower else rng.randf_range(0.85, 1.0)
		var tint := rng.randf_range(0.82, 1.12)
		var phase := rng.randf()
		if keep > _grass_weight(x, z, wide, roads):
			continue
		var y := _height(x, z)
		if not _ray_clear(space, ray, x, y, z, wide):
			continue
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s * width, s, s * width))
		xforms.append(Transform3D(basis, Vector3(x, y, z) - base))
		tints.append(tint)
		phases.append(phase)
		patches.append(NatureScatter.patch_value(x, z))
	if xforms.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, Color(tints[i], phases[i], patches[i], 0))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	mmi.global_position = base
	return mmi
