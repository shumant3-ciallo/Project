extends Marker3D


# 初始化中线全局 Z 为 1.191588；运行时会覆盖编辑器中手动设置的 Z。
func _ready() -> void:
 global_position.z = 1.191588


# 逐渲染帧回调；delta 是本帧经过的秒数。
func _process(delta: float) -> void:
  pass
