extends SceneTree
# Loads the native extension, compares float32 results with GDScript's exact float32 steps, and times one loop both ways.
func _initialize() -> void:
	var p = ClassDB.instantiate("NativeProbe")
	if p == null:
		print("NATIVE MISSING"); quit(1); return
	var f := PackedFloat32Array([0.0])
	var same := 0
	var rng := RandomNumberGenerator.new(); rng.seed = 7
	for i in 100000:
		var a := rng.randf_range(-1000, 1000); var b := rng.randf_range(-1000, 1000); var c := rng.randf_range(-1000, 1000)
		f[0] = a; a = f[0]; f[0] = b; b = f[0]; f[0] = c; c = f[0]
		f[0] = a * b; var m := f[0]; f[0] = m + c
		if f[0] == p.mul_add_f32(a, b, c): same += 1
	print("float32 same: %d of 100000" % same)
	var n := 2000000
	var t := Time.get_ticks_usec()
	var x := 1.0
	for i in n:
		f[0] = x * 1.0000001; f[0] = f[0] + 0.5; x = f[0]
	var gd := Time.get_ticks_usec() - t
	t = Time.get_ticks_usec(); var y: int = p.loop_cost(n); var nat := Time.get_ticks_usec() - t
	print("same loop: GDScript %.1f ms, native %.2f ms, %dx; results %d %d" % [gd / 1000.0, nat / 1000.0, gd / maxi(nat, 1), int(x), y])
	quit()
