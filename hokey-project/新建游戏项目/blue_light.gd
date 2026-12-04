
extends OmniLight3D

# 灯光起始颜色偏移，允许不同灯错开循环。
@export var color_offset: int = 0

# 累计经过的秒数，每 0.3 秒切换一次颜色。
var timer: float = 0.0
# 当前颜色序号，循环到末尾后归零。
var color_index: int = 0

# 按顺序循环的七种灯光颜色。
var colors = [
	Color("#FF365E"), # Red
	Color("#FF9F1C"), # Orange
	Color("#FFE14A"), # Yellow
	Color("#37D67A"), # Green
	Color("#328CFF"), # Blue
	Color("#A855F7"), # Purple
	Color("#FF55C8")  # Pink
]

# 节点进入场景树后初始化；节点引用此时可用。
func _ready() -> void:
	update_color()

# 逐渲染帧回调；delta 是本帧经过的秒数。
func _process(delta: float) -> void:
	timer += delta

	if timer >= 0.3:
		timer -= 0.3
		color_index = (color_index + 1) % colors.size()
		update_color()

# 按颜色序号与偏移更新灯光颜色。
func update_color() -> void:
	# 当前序号加灯光偏移后取模，确保数组访问有效。
	var index = (color_index + color_offset) % colors.size()
	light_color = colors[index]
