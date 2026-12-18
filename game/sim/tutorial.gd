## imf::TutorialSystem: the level's <Tutorial> steps, their flags and the typed-out message (evidence B: the
## step, the active flags with their timers and TutorialSystem+0x8c..+0x9c equal the oracle's on every frame
## of level 0; tools/compare_play.py --tut). Decompiled: TutorialSystem::Update, NewState, ApplyFlag, Signal,
## OnNextPressed (build/decompiled/game.c).
##
## How it runs (TutorialSystem::Update, called by World::Update before the camera and the simulator, with the
## same dt as the simulator; 0 while the level's start overlay holds the game):
##   1. Transitions: while some transition of the current step has its signal in the input set, that signal
##      leaves the set and the step changes (the step's transitions are a boost::unordered_map with 5 buckets,
##      walked in bucket order). Then, if the step changed, NewState.
##   2. The step's waiting flags (TutorialSystem+0x40) count their Start down and are applied at <= 0; a flag
##      with Start exactly 0 waits for the message to be typed out first.
##   3. Active flags (+0x4c) with an End count it down and go at <= 0.
##   4. The message panel slides in (+0xa0, 4 per second; when it arrives the step clock restarts), switches
##      character (slides out, then in) and types the message at 50 characters a second once the step clock
##      is 0.5 s.
##   5. The step clock (+0x8c) advances; a "timerN" transition's timer counts down once the message is typed
##      out and then inputs its signal (taken on the next update).
## Signals (TutorialSystem::Signal, StateMachine::Input) go into a set that NewState clears, so a signal
## that no transition of the step wants stays until the step changes.
class_name Tutorial
extends RefCounted

const NONE := 5  # no message character (TutorialSystem+0xa4/+0xa8)
const CHARACTERS := {"worker": 0, "soldier": 1, "spitter": 2, "bomber": 3, "queen": 4}
const TYPE_RATE := 50.0  # characters per second (the global at DAT_003062ec + 0xc; oracle: 0.8333 per frame)
const FLAG_TYPES := {"Enable": 0, "Disable": 1, "ThisStep": 2, "Trigger": 3}

var steps: Dictionary = {}  # name -> {"text": n bytes, "char": int, "flags": [...], "transitions": [[signal, dest]]}
var initial := ""
var running := false  # TutorialSystem+0x74
var step := ""  # +0x78: the step NewState last set up
var target := ""  # +0x1c: the state machine's current state
var inputs: Array = []  # the StateMachine's input set
var flags: Array = []  # +0x4c active flags: {"name", "t" (End, counting down; < 0 = forever), "type", "data"}
var this_step: Array = []  # +0x58: the active ThisStep flags, removed by the next NewState
var pending: Array = []  # +0x40: the step's flags still waiting for their Start
var clock := 0.0  # +0x8c
var typed := 0.0  # +0x90
var shown := 0  # +0x98
var total := 0  # +0x9c
var slide := 0.0  # +0xa0: the message panel, 0 out .. 1 in
var chr := NONE  # +0xa4
var next_chr := NONE  # +0xa8
var timer: Dictionary = {}  # +0x84: {"signal", "t"}
var menu_shown := false  # TutorialMenu enabled (its animation is not "hidden"); IsActive
var menu_age := 0  # updates since TutorialMenu::Enable (its intro animation runs MENU_INTRO of them)
const MENU_INTRO := 21  # oracle: Enable in update 115, idle at the input of frame 136 (and 4789 / 4810)
var signals: Array = []  # signals sent this update (for the replay log)


## TutorialSystem::Load from the level's <Tutorial>, with the message lengths from the text table.
func load(node: XmlNode, text: Dictionary) -> void:
	if node == null:
		return
	for s in node.all("TutorialStep"):
		var st := {"text": 0, "char": NONE, "flags": [], "transitions": [], "key": ""}
		var m := s.child("Message")
		if m != null:
			var key := m.attr("Text")
			st.text = String(text.get(key, "")).to_utf8_buffer().size() if key != "" else 0
			st.char = int(CHARACTERS.get(m.attr("Character"), NONE))
			st.key = key  # for the drawing (the message panel's text)
		for f in s.all("Flag"):
			var fl := {"type": -1, "name": "", "start": -1.0, "end": -1.0, "data": {}}
			for k in f.attrs:
				if FLAG_TYPES.has(k):
					fl.type = FLAG_TYPES[k]
					fl.name = f.attrs[k]
				elif k == "Start":
					fl.start = F32.r(float(f.attrs[k]))
				elif k == "End":
					fl.end = F32.r(float(f.attrs[k]))
				else:
					fl.data[k] = f.attrs[k]
			st.flags.append(fl)
		for t in s.all("Transition"):
			st.transitions.append([t.attr("Signal"), t.attr("Destination")])
		steps[s.attr("Name")] = st
		if initial == "":
			initial = s.attr("Name")


## TutorialSystem::Start: the first step.
func start() -> void:
	if steps.is_empty():
		return
	running = true
	target = initial
	step = initial
	_new_state()


func has_flag(name: String) -> bool:
	for w in flags:
		if w.name == name:
			return true
	return false


## TutorialSystem::TakeFlag: a Trigger flag is used up by whoever acts on it (CenterCamera by World::Update,
## EnableUnitType by the toolbar). Returns the flag, or {}.
func take_flag(name: String) -> Dictionary:
	for i in flags.size():
		if flags[i].name == name:
			var w: Dictionary = flags[i]
			flags.remove_at(i)
			_erase_same(this_step, w)
			return w
	return {}


func signal_event(s: String) -> void:
	signals.append(s)
	input(s)


## StateMachine::Input / TutorialSystem::Signal: into the input set (once).
func input(s: String) -> void:
	if running and not inputs.has(s):
		inputs.append(s)


## TutorialSystem::OnNextPressed (the message's "next" button, button_close).
func on_next_pressed() -> void:
	input("done")


## The next button can be pressed: the message panel is up and HideTutorialNextButton is off
## (TutorialMenu::Update enables button_close by that flag).
func next_enabled() -> bool:
	return running and menu_shown and not has_flag("HideTutorialNextButton")


## AbstractMenu::GetCurrentAnimation() == 0: the message panel is in and still (it takes input then).
func menu_idle() -> bool:
	return running and menu_shown and menu_age >= MENU_INTRO


## TutorialMenu::GetLabelBackgroundArea (screen): the message panel's background, which takes the touches on it.
## Constant in level 0's oracle run: (3.0517578125e-05, 0, 515, 72) on every touch it was asked for.
func label_area() -> Rect2:
	return UiLayout.get_layout().label_area  # TutorialMenu::GetLabelBackgroundArea: (3.05e-05, 0, 515, 72)


func update(dt: float) -> void:
	var dt4 := F32.mul(dt, 4.0)
	if not menu_shown:
		var s := F32.sub(slide, dt4)
		slide = s if s >= 0.0 else 0.0
	if not running:
		return
	# 1. transitions
	while not inputs.is_empty():
		var st: Dictionary = steps.get(target, {})
		var keys: Array = []
		var dest := {}
		for tr in st.get("transitions", []):
			if not dest.has(tr[0]):
				keys.append(tr[0])
				dest[tr[0]] = tr[1]
		var taken := false
		for sig in Simulator.boost_order(keys, 5):
			if inputs.has(sig):
				inputs.erase(sig)
				target = dest[sig]
				taken = true
				break
		if not taken:
			break
	if target != step:
		step = target
		_new_state()
	var done := total <= shown
	# 2. waiting flags
	var i := 0
	while i < pending.size():
		var p: Dictionary = pending[i]
		if p.start != 0.0 or done:
			p.start = F32.sub(p.start, dt)
			if p.start > 0.0:
				i += 1
				continue
			_apply_flag(p)
			pending.remove_at(i)
		else:
			i += 1
	# 3. active flags' End
	i = 0
	while i < flags.size():
		var w: Dictionary = flags[i]
		if w.t >= 0.0:
			w.t = F32.sub(w.t, dt)
			if w.t <= 0.0:
				flags.remove_at(i)
				_erase_same(this_step, w)
				continue
		i += 1
	# 4. the message panel
	var type_now := true
	if menu_shown:
		if next_chr == NONE:
			if slide >= 1.0:
				pass
			elif chr == NONE:
				type_now = false
			else:
				_slide_in(dt4)
		elif chr == NONE:
			chr = next_chr
			next_chr = NONE
			_slide_in(dt4)
		else:
			slide = F32.sub(slide, dt4)
			if not (slide > 0.0):
				chr = NONE
				slide = 0.0
				type_now = false
	if type_now and chr != NONE and absf(slide - 1.0) < 0.0001 and not done:
		if clock >= 0.5:
			typed = F32.add(typed, F32.mul(TYPE_RATE, dt))
			var n := int(typed)
			if shown < n:
				shown = mini(n, total)
	# 5. clock and timer
	if menu_shown and dt > 0.0:
		menu_age += 1
	clock = F32.add(clock, dt)
	if timer.is_empty() or not done:
		return
	timer.t = F32.sub(timer.t, dt)
	if timer.t > 0.0:
		return
	input(String(timer.signal))
	timer = {}


func _slide_in(dt4: float) -> void:
	slide = F32.add(dt4, slide)
	if slide >= 1.0:
		slide = 1.0
		clock = 0.0


## TutorialSystem::NewState.
func _new_state() -> void:
	if step == "done":
		# TutorialSystem::Clear: back to the first step, nothing active, the tutorial over
		inputs.clear()
		flags.clear()
		this_step.clear()
		pending.clear()
		timer = {}
		target = initial
		step = initial
		running = false
		menu_shown = false
		clock = 0.0
		typed = 0.0
		shown = 0
		total = 0
		return
	timer = {}
	inputs.clear()
	for w in this_step:
		_erase_same(flags, w)
	this_step.clear()
	var st: Dictionary = steps.get(step, {})
	var fresh: Array = []
	for fl in st.get("flags", []):
		fresh.append(fl.duplicate(true))
	pending = fresh + pending
	shown = 0
	total = 0
	typed = 0.0
	clock = 0.0
	if int(st.get("text", 0)) == 0:
		menu_shown = false  # TutorialMenu::Disable
	else:
		var c := int(st.get("char", NONE))
		if c != NONE and c != chr:
			next_chr = c
		total = int(st.text)
		if not menu_shown:
			menu_age = 0  # TutorialMenu::Enable starts the menu's intro
		menu_shown = true  # TutorialMenu::Enable
	for tr in st.get("transitions", []):
		var sig := String(tr[0])
		if sig.begins_with("timer"):
			timer = {"signal": sig, "t": F32.r(float(sig.substr(5)))}
			break


## TutorialSystem::ApplyFlag: Enable (0) replaces the flag; Disable (1) removes it; ThisStep (2) replaces it
## until the next step; Trigger (3) adds it for someone to take.
func _apply_flag(p: Dictionary) -> void:
	if p.type != 3:
		_clear_flags(String(p.name))
	if p.type == 1:
		return
	var w := {"name": p.name, "t": p.end, "type": p.type, "data": p.data}
	flags.append(w)
	if p.type == 2:
		this_step.append(w)


func _clear_flags(name: String) -> void:
	var i := 0
	while i < flags.size():
		if flags[i].name == name:
			_erase_same(this_step, flags[i])
			flags.remove_at(i)
		else:
			i += 1


## The oracle's view of it (replay rows "tut", "flags", "tsys").
func snapshot() -> Dictionary:
	var fl: Array = []
	for w in flags:
		fl.append([w.name, w.t])
	var pend: Array = []
	for p in pending:
		pend.append([p.name, p.start, p.end, p.type])
	return {"tut": step, "flags": fl, "tsys": [clock, typed, shown, total, pend]}


static func _erase_same(arr: Array, w: Dictionary) -> void:
	for i in arr.size():
		if is_same(arr[i], w):
			arr.remove_at(i)
			return
