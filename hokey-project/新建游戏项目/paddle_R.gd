extends "res://paddle_physics.gd"

# 移动/球速上限（米/秒），防止一步跨越过大。
@export var max_speed: float = 5.0
# 是否已经按住并抓住红方球拍；拖动途中不再要求鼠标命中。
var clickOn := false
# 抓取时球拍中心减鼠标平面交点；保留抓取偏移，避免跳到鼠标中心。
var drag_offset := Vector3.ZERO

# 节点进入场景树后初始化；节点引用此时可用。
func _ready() -> void:
	red_side = true
	super._ready()

# 将鼠标射线投影到球拍所在水平面；返回世界坐标或 null。
func getPosition() -> Variant:
	# 当前视口正在使用的 3D 摄像机，用于发射鼠标射线。
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return null
	# 鼠标在游戏视口内的像素坐标。
	var mouse := get_viewport().get_mouse_position()
	return Plane(Vector3.UP, start_position.y).intersects_ray(
		camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))

# 向鼠标方向做物理射线检测，返回首次命中是否为当前球拍。
func mouse_hits_paddle() -> bool:
	# 当前视口正在使用的 3D 摄像机，用于发射鼠标射线。
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return false
	# 鼠标在游戏视口内的像素坐标。
	var mouse := get_viewport().get_mouse_position()
	# 摄像机穿过鼠标位置的射线起点。
	var origin := camera.project_ray_origin(mouse)
	# 鼠标射线的物理查询参数。
	var query := PhysicsRayQueryParameters3D.create(origin, origin + camera.project_ray_normal(mouse) * camera.far)
	# 射线命中结果字典；collider 用于判断是否点中当前球拍。
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	return not result.is_empty() and result["collider"] == self

# 逐固定物理帧更新；delta 是物理帧秒数，位移需要乘以它。
func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("mouseClick"):
		clickOn = false
		if mouse_hits_paddle():
			# 鼠标射线与球拍运动平面的交点；无交点时为 null。
			var hit = getPosition()
			if hit != null:
				clickOn = true
				drag_offset = global_position - hit
				drag_offset.y = 0.0
	if Input.is_action_just_released("mouseClick"):
		clickOn = false
	# 当前希望球拍中心到达的全局位置；移动前还会限制边界与速度。
	var target := global_position
	if clickOn:
		# 鼠标射线与球拍运动平面的交点；无交点时为 null。
		var hit = getPosition()
		if hit != null:
			target = hit + drag_offset
	move_paddle(target, delta, max_speed)
