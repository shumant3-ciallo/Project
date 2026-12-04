extends AnimatableBody3D

# 在检查器拖入的中线标记；用它的全局 Z 限制半场。
@export var center_line: Marker3D
# 底盘碰撞圆半径（米），用于围栏留边和接触距离。
@export var paddle_radius: float = 0.072
# 本物理帧实际位移 / 帧时长；被碰撞挡住时会减小。
var paddle_velocity := Vector3.ZERO
# 本物理帧希望移动的速度；被挡住仍能表示击球意图。
var strike_velocity := Vector3.ZERO
# 进入场景时的全局位置；保留高度和防守基准。
var start_position: Vector3
# 是否属于红方；决定中线限制的方向。
var red_side := false
# 当前是否进行边缘擦带；启用较柔和的法向响应与切向摩擦。
var grip_mode := false
# 擦带目标冰球；仅在双方边缘接触距离内传递摩擦。
var grip_target: RigidBody3D
# 擦带摩擦系数；切向速度改变量不能超过法向改变量乘此系数。
@export var contact_friction: float = 1.3
# 球桌根节点的全局位置；边界尺寸均相对它计算。
var table_center := Vector3(0.22374481, 0.0080657005, 1.1907585)

# 节点进入场景树后初始化；节点引用此时可用。
func _ready() -> void:
	sync_to_physics = false
	start_position = global_position
	# 主场景内的球桌节点；存在时读取其全局位置。
	var table := get_node_or_null("../Air hockey table2") as Node3D
	if table != null:
		table_center = table.global_position

# 将参数 target 限制在己方半场及围栏内，并保持初始高度；返回可用目标。
func constrain_target(target: Vector3) -> Vector3:
	# 底盘半径再加 2 毫米安全间距，防止中心合法但边缘穿墙。
	var clearance := paddle_radius + 0.002
	# 中线的全局 Z；未指定标记时使用球桌中心。
	var middle := table_center.z
	if is_instance_valid(center_line):
		middle = center_line.global_position.z
	target.x = clampf(target.x, table_center.x - 0.414 + clearance, table_center.x + 0.414 - clearance)
	# 允许底盘中心到达的最小 Z。
	var z_min := table_center.z - 0.767 + clearance
	# 允许底盘中心到达的最大 Z。
	var z_max := table_center.z + 0.767 - clearance
	if red_side:
		z_min = middle + clearance
	else:
		z_max = middle - clearance
	target.z = clampf(target.z, z_min, z_max)
	target.y = start_position.y
	return target

# 向 target 扫掠移动；delta 为帧秒数，speed 为米/秒上限。碰撞后沿边滑动并向冰球报告接触。
func move_paddle(target: Vector3, delta: float, speed: float) -> void:
	strike_velocity = Vector3.ZERO
	paddle_velocity = Vector3.ZERO
	if delta <= 0.0:
		return
	target = constrain_target(target)
	# 本物理帧移动前的位置，用于计算实际速度。
	var before := global_position
	# 本帧限速后的水平位移；碰撞后只保留沿表面的剩余位移。
	var motion := (target - before).limit_length(maxf(speed, 0.0) * delta)
	motion.y = 0.0
	strike_velocity = motion / delta
	# 扫掠后沿碰撞面滑动剩余位移；不用直接改位置的方式穿过障碍。
	# iteration 为本帧滑动尝试次数；最多三次，避免贴边时无限迭代。
	for iteration in range(3):
		if motion.length_squared() < 0.0000000001:
			break
		# 扫掠移动得到的首次碰撞信息；为空表示该段已经走完。
		var collision := move_and_collide(motion, false, 0.0001)
		if collision == null:
			break
		# 本次撞到的物体；只有提供击球接口时才发送击球请求。
		var other := collision.get_collider()
		if other != null and other.has_method("receive_paddle_hit"):
			other.receive_paddle_hit(self, strike_velocity, -collision.get_normal())
		motion = collision.get_remainder().slide(collision.get_normal())
		motion.y = 0.0
	paddle_velocity = (global_position - before) / delta
	# 扫掠可能停在物理接触面前的极小距离。
	# 1.5 毫米接触容差用于持续擦带；超出接触距离不产生摩擦。
	if grip_mode and is_instance_valid(grip_target):
		# 从球拍中心指向球心的水平向量。
		var offset := grip_target.global_position - global_position
		offset.y = 0.0
		# 双方半径之和（接触检测时再加小幅容差）。
		var reach: float = paddle_radius + grip_target.collision_radius() + 0.0015
		if offset.length_squared() <= reach * reach:
			grip_target.receive_paddle_hit(self, strike_velocity, offset)


# 兼容场景里已有的信号连接；_body 暂未使用，实际推球由公共移动逻辑处理。
func _on_puck_2_body_entered(_body: Node) -> void:
	pass
