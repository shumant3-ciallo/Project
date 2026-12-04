extends "res://paddle_physics.gd"

# 在检查器指定的冰球实例，供蓝方观察位置并确认接触。
@export var puck: RigidBody3D
# 蓝方普通追球移动速度上限（米/秒）。
@export var speed: float = 2.0
# 击球前绕到球后方的距离（负 Z 方向）。
@export var prepare_distance: float = 0.18
# 启动击球后，目标越过球心的距离（正 Z 方向）。
@export var attack_distance: float = 0.18
# 角落球位置变化很小时等待多久才启动救球（秒）。
@export var corner_wait: float = 0.25
# 沿边墙朝场内擦带的速度（米/秒）；慢于压靠速度以保持接触。
@export var scrape_speed: float = 0.12
# 朝边墙压靠球侧面的速度（米/秒），为摩擦提供法向压力。
@export var pressure_speed: float = 0.30
# 冰球离开原角落多少 Z 距离后恢复常规追球。
@export var release_distance: float = 0.24
# 当前击球动作还剩多久；避免每帧重新瞄准导致犹豫。
var attack_time := 0.0
# 一次击球开始时锁定的挥拍目标。
var attack_target := Vector3.ZERO
# 当前行为名称，便于在远程检查器观察防守、准备、击球或救球。
var ai_state := "defend"
# 救球阶段：空表示普通行为，approach 表示靠近，scrape 表示擦带。
var rescue_stage := ""
# 本局启动角落救球的次数，用于调试。
var rescue_count: int = 0
# 角落位置稳定持续时间；明显移动后重新计时。
var _corner_timer := 0.0
# 判断角落球是否仍在原处的参考位置。
var _watch_position := Vector3.ZERO
# 指向桌内的 X 方向；左角为 +1，右角为 -1。
var _rescue_side: float = 1.0
# 启动救球时的球心位置，用来判断是否已经离开角落。
var _rescue_origin := Vector3.ZERO
# 当前救球尝试经过的时间；超时只重新靠近，不传送冰球。
var _rescue_age := 0.0

# 逐固定物理帧更新；delta 是物理帧秒数，位移需要乘以它。
func _physics_process(delta: float) -> void:
	grip_mode = false
	grip_target = puck
	if not is_instance_valid(puck):
		move_paddle(global_position, delta, speed)
		return
	# 当前冰球的全局球心位置。
	var ball := puck.global_position
	# 中线的全局 Z；未指定标记时使用球桌中心。
	var middle := table_center.z
	if is_instance_valid(center_line):
		middle = center_line.global_position.z
	# 左侧围栏内表面的全局 X。
	var left := table_center.x - 0.414
	# 右侧围栏内表面的全局 X。
	var right := table_center.x + 0.414
	# 蓝方底部围栏内表面的全局 Z。
	var back := table_center.z - 0.767
	# 从冰球圆柱碰撞形状读取的真实半径。
	var ball_radius: float = puck.collision_radius()
	# 球的边缘距最近侧墙的间隙。
	var side_gap: float = minf(ball.x - left, right - ball.x) - ball_radius
	# 球的边缘距蓝方底墙的间隙。
	var back_gap: float = ball.z - back - ball_radius
	# 同时接近侧墙和底墙，且位于蓝方半场。
	var in_corner := side_gap < 0.055 and back_gap < 0.065 and ball.z < middle
	if in_corner and rescue_stage.is_empty():
		if ball.distance_to(_watch_position) > 0.015:
			_watch_position = ball
			_corner_timer = 0.0
		else:
			_corner_timer += delta
		if _corner_timer >= corner_wait:
			_rescue_side = 1.0 if ball.x < table_center.x else -1.0
			_rescue_origin = ball
			_rescue_age = 0.0
			rescue_stage = "approach"
			rescue_count += 1
			attack_time = 0.0
	else:
		_corner_timer = 0.0
	# 确认角落球期间停住，不让普通追球先把球压向墙角。
	if in_corner and rescue_stage.is_empty():
		move_paddle(global_position, delta, speed)
		return
	if not rescue_stage.is_empty():
		_rescue_age += delta
		if ball.z > _rescue_origin.z + release_distance or ball.z > middle:
			rescue_stage = ""
			ai_state = "released"
			_corner_timer = 0.0
		elif _rescue_age > 6.0:
			# 超时重新寻找靠近位置，不传送球，也不永久沿同一方向硬推。
			rescue_stage = "approach"
			_rescue_age = 0.0
		if not rescue_stage.is_empty():
			_rescue_corner(ball, ball_radius, delta)
			return
	# 当前希望球拍中心到达的全局位置；移动前还会限制边界与速度。
	var target := Vector3(ball.x, start_position.y, start_position.z)
	ai_state = "defend"
	if ball.z > middle:
		attack_time = 0.0
	elif attack_time > 0.0:
		ai_state = "strike"
		attack_time = maxf(attack_time - delta, 0.0)
		target = attack_target
	else:
		# 预备击球的位置，位于球后方并保持球拍高度。
		var prepare := Vector3(ball.x, start_position.y, ball.z - prepare_distance)
		if prepare.z >= back + paddle_radius + 0.002:
			ai_state = "prepare"
			target = prepare
			if global_position.z > prepare.z + 0.025:
				# 绕球时选择朝桌内的一侧，避免把球直接顶向底墙。
				var side := 1.0 if ball.x < table_center.x else -1.0
				# 绕球通道；与球心错开双方半径再留出余量。
				var lane := constrain_target(Vector3(ball.x + side * (paddle_radius + ball_radius + 0.05), start_position.y, prepare.z))
				if absf(global_position.x - lane.x) > 0.015:
					target = Vector3(lane.x, start_position.y, global_position.z)
				else:
					target = lane
			elif global_position.distance_to(prepare) < 0.025:
				attack_time = 0.20
				attack_target = Vector3(ball.x, start_position.y, ball.z + attack_distance)
				target = attack_target
	move_paddle(target, delta, speed)

# ball 为球心、ball_radius 为碰撞半径、delta 为帧秒数；先从内侧靠近，再压靠球边缘沿墙擦带。
func _rescue_corner(ball: Vector3, ball_radius: float, delta: float) -> void:
	if rescue_stage == "approach":
		ai_state = "corner_approach"
		# 双方半径之和（接触检测时再加小幅容差）。
		var reach := paddle_radius + ball_radius
		# 当前希望球拍中心到达的全局位置；移动前还会限制边界与速度。
		var target := constrain_target(Vector3(ball.x + _rescue_side * (reach + 0.01), start_position.y, ball.z - 0.035))
		move_paddle(target, delta, minf(speed, 0.9))
		if global_position.distance_to(target) < 0.008:
			rescue_stage = "scrape"
	else:
		ai_state = "corner_scrape"
		# 已失去边缘接触就重新贴靠，避免球拍空走到中线。
		if global_position.distance_to(ball) > paddle_radius + ball_radius + 0.015:
			rescue_stage = "approach"
			move_paddle(global_position, delta, speed)
			return
		grip_mode = true
		# 保持在球的内侧、稍靠底墙的位置；跟随球移动，避免滑到球前面反而推回角落。
		var edge_target := constrain_target(Vector3(ball.x + _rescue_side * (paddle_radius + ball_radius), start_position.y, ball.z - 0.035))
		# 跟随误差提供方向修正，再叠加向墙压靠和沿墙前进；通过实际移动形成接触。
		var scrape_velocity := puck.linear_velocity + (edge_target - global_position) * 8.0 + Vector3(-_rescue_side * pressure_speed, 0.0, scrape_speed)
		scrape_velocity.y = 0.0
		# 最紧角落里球拍半径稍大，无法站到球后方；仍保留沿墙擦带，避免位置修正抵消摩擦。
		scrape_velocity.z = maxf(scrape_velocity.z, scrape_speed)
		scrape_velocity = scrape_velocity.limit_length(0.6)
		move_paddle(global_position + scrape_velocity * delta, delta, scrape_velocity.length())
