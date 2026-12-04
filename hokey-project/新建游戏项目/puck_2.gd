extends RigidBody3D

# 移动/球速上限（米/秒），防止一步跨越过大。
@export var max_speed: float = 6.0
# 是否因低速超时而自动发球；默认关闭，避免角落球突然回中。
@export var auto_serve_when_idle: bool = false
# 普通击球的法向反弹系数；擦带时不使用这个弹性加速。
@export var paddle_restitution: float = 0.85
# 冰球低于速度阈值的累计时间。
var stuck_timer: float = 0.0
# 启用低速自动发球时的等待秒数。
var stuck_limit: float = 3.0
# 冰球初始变换，用于进球/越界后的安全复位。
var start_transform: Transform3D
# 上次碰撞声时间戳，用于抑制连续接触时的音效轰鸣。
var last_hit_sound_ms: int = -1000
# 固定运动高度；每次物理积分时锁回此高度。
var _plane_y: float
# 等待下一次物理积分执行复位，避免在碰撞回调里改物理变换。
var _reset_pending := false
# 按球拍实例 ID 合并待处理接触；同帧信号与扫掠不会重复加力。
var _pending_hits: Dictionary = {}
# 球桌全局参考点，用于检测是否已飞出有效区域。
var _table_center := Vector3.ZERO
# 实际施加过切向摩擦的接触次数，供回归测试/远程检查器查看。
var friction_contact_count: int = 0
# 物理积分执行复位的次数，便于确认脱困未依赖传送。
var reset_count: int = 0

# 节点进入场景树后初始化；节点引用此时可用。
func _ready() -> void:
	start_transform = global_transform
	_plane_y = global_position.y
	can_sleep = false
	continuous_cd = true
	gravity_scale = 0.0
	lock_rotation = true
	axis_lock_linear_y = true
	contact_monitor = true
	max_contacts_reported = 16
	# 主场景内的球桌节点；存在时读取其全局位置。
	var table := get_node_or_null("../Air hockey table2") as Node3D
	if table != null:
		_table_center = table.global_position
	else:
		_table_center = global_position

# 逐固定物理帧更新；delta 是物理帧秒数，位移需要乘以它。
func _physics_process(delta: float) -> void:
	# 进球区域在这个更大的越界范围内；只有真正飞出才自动恢复。
	if absf(global_position.x - _table_center.x) > 0.7 or absf(global_position.z - _table_center.z) > 1.1:
		reset_puck()
		return
	if Vector2(linear_velocity.x, linear_velocity.z).length() < 0.2:
		stuck_timer += delta
	else:
		stuck_timer = 0.0
	if auto_serve_when_idle and stuck_timer >= stuck_limit:
		reset_puck()

# 只提交复位请求；实际变换和发球速度在物理积分回调设置。
func reset_puck() -> void:
	_reset_pending = true
	stuck_timer = 0.0
	sleeping = false

# 保留旧代码调用入口，统一转给安全复位函数。
func _safe_reset() -> void:
	reset_puck()

# paddle 为接触球拍，velocity 为其期望速度，normal 为推球方向；校验距离后合并接触。
func receive_paddle_hit(paddle: Node3D, velocity: Vector3, normal: Vector3) -> void:
	if _reset_pending:
		return
	normal.y = 0.0
	velocity.y = 0.0
	if normal.length_squared() < 0.000001:
		return
	# 同一球拍的扫掠和信号按实例 ID 合并，每次积分只响应一次。
	# 这次球拍接触是否属于角落擦带模式。
	var scraping: bool = paddle.get("grip_mode") == true
	# 本次接触使用的摩擦系数；普通击球为零。
	var friction: float = 0.0
	if scraping:
		# 球拍到冰球的水平分离向量，用于防止隔空擦带。
		var separation := global_position - paddle.global_position
		separation.y = 0.0
		# 允许擦带的最大球心间距，包含毫米级接触容差。
		var contact_reach: float = collision_radius() + float(paddle.get("paddle_radius")) + 0.003
		if separation.length_squared() > contact_reach * contact_reach:
			return
		friction = maxf(float(paddle.get("contact_friction")), 0.0)
	_pending_hits[paddle.get_instance_id()] = [velocity.limit_length(5.0), normal.normalized(), scraping, friction]
	_play_hit_sound(velocity.length())

# 在物理引擎提供的 state 中处理复位、击球和接触摩擦，再限速并固定高度。
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _reset_pending:
		reset_count += 1
		state.transform = start_transform
		state.linear_velocity = Vector3(1.5, 0.0, 2.0).limit_length(max_speed)
		state.angular_velocity = Vector3.ZERO
		_pending_hits.clear()
		_reset_pending = false
		return
	# 冰球当前水平速度或收到的球拍速度；用于计算本次碰撞响应。
	var velocity := state.linear_velocity
	velocity.y = 0.0
	# hit 为一个合并后的接触记录：球拍速度、法线、擦带标志、摩擦系数。
	for hit in _pending_hits.values():
		# 本次接触的球拍期望速度。
		var paddle_speed: Vector3 = hit[0]
		# 由球拍指向冰球的单位水平法线，定义推力方向。
		var normal: Vector3 = hit[1]
		# 双方沿法线的接近速度；大于零才表示正在挤压/击打。
		var closing_speed := (paddle_speed - velocity).dot(normal)
		if hit[2]:
			# 用较柔和的法向压靠量计算库仑式切向摩擦上限（游戏近似）。
			# 桌面仍保持低摩擦；只有球拍边缘接触才能擦带冰球。
			# 擦带提供的法向速度增量，不能为负以免吸住冰球。
			var normal_change := maxf(closing_speed, 0.0)
			velocity += normal * normal_change
			# 球拍与冰球之间的相对速度。
			var slip := paddle_speed - velocity
			# 相对速度中沿接触面的分量，即摩擦要减小的滑动。
			var tangent := slip - normal * slip.dot(normal)
			# 允许传递的最大切向速度改变量，随实际法向压靠量变化。
			var friction_budget: float = float(hit[3]) * normal_change
			velocity += tangent.limit_length(friction_budget)
			if friction_budget > 0.000001 and tangent.length_squared() > 0.000001:
				friction_contact_count += 1
		elif closing_speed > 0.02:
			velocity += normal * ((1.0 + paddle_restitution) * closing_speed)
	_pending_hits.clear()
	state.linear_velocity = velocity.limit_length(max_speed)
	state.angular_velocity = Vector3.ZERO
	# 物理状态的变换副本；只校正高度，不修改水平位置。
	var pose := state.transform
	pose.origin.y = _plane_y
	state.transform = pose

# body 是进入接触的物理体；仅从 paddle 组读取击球速度，交给统一接触接口。
func _on_body_entered(body: Node) -> void:
	if body.is_in_group("paddle"):
		# 冰球当前水平速度或收到的球拍速度；用于计算本次碰撞响应。
		var velocity = body.get("strike_velocity")
		if velocity is Vector3:
			receive_paddle_hit(body, velocity, global_position - body.global_position)

# impact_speed 为碰撞速度；小碰撞和 80 毫秒内重复接触不播放声音。
func _play_hit_sound(impact_speed: float) -> void:
	# 当前毫秒时间戳，供声音冷却检查。
	var now := Time.get_ticks_msec()
	if impact_speed < 0.15 or now - last_hit_sound_ms < 80:
		return
	# 可选的 HitSound 音频节点；存在时播放碰撞声。
	var sound := get_node_or_null("HitSound") as AudioStreamPlayer
	if sound != null:
		sound.play()
	last_hit_sound_ms = now

# 形状接触信号提供 body；其余下划线参数暂不使用，只触发碰撞音效。
func _on_body_shape_entered(_body_rid: RID, body: Node, _body_shape_index: int, _local_shape_index: int) -> void:
	if body is PhysicsBody3D:
		_play_hit_sound(linear_velocity.length())

# 返回当前圆柱碰撞形状的半径，避免 AI 和碰撞体尺寸不一致。
func collision_radius() -> float:
	# 冰球的圆柱碰撞资源，读取半径时以它为准。
	var cylinder := $CollisionShape3D.shape as CylinderShape3D
	return cylinder.radius
