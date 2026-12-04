extends Node3D


# 节点进入场景时打印桌子全局位置，帮助校准边界。
func _ready() -> void:
	print(global_position) 


# 逐渲染帧回调；delta 是本帧经过的秒数。
func _process(delta: float) -> void:
	pass
