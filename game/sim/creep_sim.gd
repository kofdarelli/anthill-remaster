## imf::CreepSimulator: creep behaviour (the AI machines) and movement. Being ported; see simulator.gd.
class_name CreepSim
extends RefCounted

var sim: Simulator


func _init(simulator: Simulator) -> void:
	sim = simulator


func on_creep_created(_c: Dictionary) -> void:
	pass


func update(_dt: float) -> void:
	pass
