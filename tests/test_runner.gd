extends Node
## Headless test runner:  godot --headless res://tests/test_runner.tscn
## Optional filter:       ... -- --only=world     (matches file name substring)
##
## Every res://tests/test_*.gd must `extends "res://tests/test_case.gd"` and
## define methods named test_*. Async tests may `await`. Exit code = failures.

func _ready() -> void:
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	var files: Array[String] = []
	for f in DirAccess.get_files_at("res://tests"):
		if f.begins_with("test_") and f.ends_with(".gd") and f != "test_runner.gd" and f != "test_case.gd":
			if only == "" or f.contains(only):
				files.append(f)
	files.sort()
	var failures := 0
	var total := 0
	for f in files:
		var script: GDScript = load("res://tests/" + f)
		if script == null:
			printerr("FAIL  %s (could not load)" % f)
			failures += 1
			continue
		for m in script.get_script_method_list():
			var mname: String = m.name
			if not mname.begins_with("test_"):
				continue
			var tc = script.new()
			tc.name = f.get_basename() + "_" + mname
			add_child(tc)
			total += 1
			await tc.call(mname)
			await tc.cleanup()
			if tc.failed.is_empty():
				print("ok    %s :: %s" % [f, mname])
			else:
				failures += 1
				for msg in tc.failed:
					printerr("FAIL  %s :: %s — %s" % [f, mname, msg])
			tc.queue_free()
			await get_tree().process_frame
	print("\n%d tests, %d failed" % [total, failures])
	get_tree().quit(mini(failures, 100))
