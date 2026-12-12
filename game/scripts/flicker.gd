extends OmniLight3D
## Fire light flicker.
var base := 1.0
var t := randf() * 10.0

func _ready() -> void:
	base = light_energy

func _process(dt: float) -> void:
	t += dt
	light_energy = base * (1.0 + 0.12 * sin(t * 13.0) + 0.1 * sin(t * 7.3 + 1.7) + 0.06 * sin(t * 23.0))
