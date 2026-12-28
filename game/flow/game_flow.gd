## The game from its start, as imf::System runs it: one step() is one System::Update (1/60 s) and System::Draw, and
## returns the frame's draw list in the oracle's format (tools/oracle/draw_frames.py boot mode is the answer key).
##
## System (decompile 0x1fca70 Update, 0x1fb8dc Draw, 0x1fa8fc UpdateTransition): a screen (StateSurface) gets the
## input, then its Update with a GameTime whose +8 flag says a transition is running; then the transition's black
## (PrimitiveBatch rect -1, -1, 481, 322) over the screen. A transition fades out in 0.25 s (alpha t x 4.2105265),
## switches the screen, and fades in again. Logos::Update and AbstractMenu::Update return while the flag is up
## (oracle: the logos stand on frame 0 through the fade-in, boot frames 2-16; the loading menu's intro starts at 277);
## Menus::Update does not (its own fade counts down from 262).
##
## Screens, with the boot frames the oracle shows them on (build/oracle/draws/boot_log.jsonl):
##   state 5 (frame 1) -> Logos (2: Menus/logos.bin logo_animation, Image & Form then the Nordic Game Program, played
##   once from the end of the fade-in; a tap skips) -> at its end (247) a transition -> state 1, Menus (262):
##   the boot LoadingMenu (menu_loader2) while the menu world (LevelData/menu.xml) loads (274), the main menu (317),
##   the campaign menu (473) with its control menu and the territory's MapMenu (523) -> Menus::StartGame (643) ->
##   a transition -> the level (658: state 4, its own LoadingMenu, then the game).
##
## Menus (0x27a7.. Update, 0x27ac38 StartTransitionTowards, 0x276060 Draw): +0x58 the current menu, +0x60 the next,
## +0x6c the method, +0x68 a fade time. StartTransitionTowards(next, method) exits the current menu (its outro), or
## when there is none calls MenuOutroComplete at once, which sets the fade time to 0.2. Update: method 1 swaps as
## soon as the current menu's outro is over (fade time held at 0); method 0 counts the fade time down, swaps when it
## runs out and counts 0.2 down again. The swapped-in menu gets OnActivate, then the current menu its Update. Draw:
## the menu world (World::Draw), the current menu, and while the fade time runs a black rect over the normalised
## screen, alpha (1 - 5 t) while a next menu waits, 5 t after the swap.
class_name GameFlow
extends RefCounted

const DT := 0.01666666753590107
const T_ALPHA := 4.210526466369629
const NORM_RECT := [-1.0, -1.0, 481.0, 322.0]

var frame := 0  # System::Update calls so far (the oracle's boot frame)
var state := 5  # 5 starting, 0 logos, 1 menus, 4 game
var vis := Visualizer.new()  # the op builder (its ops, batches, labels)
var input := InputHandler.new()
var rng := Randomizer.new()
var text := {}
var save: SaveData

# System transition (System+...: 2 fading out, 1 fading in)
var fade_state := 0
var fade_t := 0.0
var fade_alpha := 0.0
var _on_switch: Callable
var _switched_now := false  # switched to from a level this frame: the fade-in starts counting next frame

# Logos
var logos_scene: SceneFile
var logos: SpriteClock
var _logos_done := false

# Menus
var menus_scene: SceneFile
var loader_scene: SceneFile
var current: MenuScreen = null
var next_menu: MenuScreen = null
var method := 0
var mfade := 0.0
var _activate: Callable  # the next menu's OnActivate
const MENU_MUSIC := "Music/menu.mp3"  # menu.xml's <Music>
var world_on := false  # the menu world (menu.xml) drawn
var world_t := Vector2.ZERO  # its camera translation (zoom 1)
var _world_age := 0
var loading_done := false  # the menu world's InitializationQueue
var _world_load_at := 0
var campaign: CampaignScreens = null
var upgrades: UpgradeScreen = null
var current_territory := -1  # the CurrentTerritory setting: the territory of the level started last

# The level (state 4): started by Menus::StartGame
var level_name := ""
var on_start_level: Callable  # (level name) -> made by the owner (main.gd / tests): the game screen takes over
## Tests: the oracle's shared Randomizer state when a LoadingMenu or Level was made (boot_log.jsonl "rand" rows,
## keyed by the boot frame they were logged on: the step after it); the menu world draws from the same randomizer
## in the original, and the port does not run that world.
var rand_feed := {}


func _init(save_data: SaveData = null) -> void:
	save = save_data if save_data != null else SaveData.new()
	text = Simulator.load_text("en")
	logos_scene = SceneFile.open("Menus/logos.bin")
	menus_scene = SceneFile.open("Menus/menus.bin")
	loader_scene = SceneFile.open("Menus/loader.bin")


func t(key: String) -> String:
	return Pc.text(key, String(text.get(key, key)))


func touch(kind: String, pts: Array) -> void:
	match kind:
		"Began": input.began(pts)
		"Moved": input.moved(pts)
		"Ended": input.ended(pts)


## System::StartTransition: fades out, then `on_switch` changes the screen and it fades in.
func start_transition(on_switch: Callable) -> void:
	fade_state = 2
	fade_t = 0.0
	_on_switch = on_switch


func _fade_update() -> void:
	fade_t = F32.add(fade_t, DT)
	if fade_t < 0.25:
		var a := F32.mul(fade_t, T_ALPHA)
		if fade_state == 1:
			a = F32.sub(1.0, a)
		fade_alpha = clampf(a, 0.0, 1.0)
	elif fade_state == 2:
		fade_alpha = 1.0
		fade_state = 1
		fade_t = 0.0
		if _on_switch.is_valid():
			_on_switch.call()
	else:
		fade_state = 0
		fade_alpha = 0.0
		fade_t = 0.0


## One System::Update and System::Draw.
func step() -> Dictionary:
	if rand_feed.has(frame):
		rng.set_state(int(rand_feed[frame][0]), int(rand_feed[frame][1]))
	frame += 1
	vis.ops = []
	vis._batch = 0
	vis.set_meta("pins", {})  # widescreen: the batches pinned to the window's corners this frame (MenuScreen.wide_pin)
	Wide.menu_buttons = []
	if fade_state != 0 and not _switched_now:
		_fade_update()
	_switched_now = false
	var paused := fade_state != 0
	var gi: Dictionary = input.gi
	match state:
		5:
			if frame >= 2:
				# the System's first screen: the logos, under a fade-in that starts black
				logos = SpriteClock.make(logos_scene, "logo_animation")
				logos.playing = true
				logos.once = true
				state = 0
				fade_state = 1
				fade_t = 0.0
				fade_alpha = 1.0
		0:
			# Logos::Input: a finger coming down ends them; Logos::Update: the clip, once; its end ends them
			if gi.began:
				_logos_end()
			if not paused:
				logos.update(DT)
				if logos.done:
					_logos_end()
		1:
			_menus_input(gi)
			_menus_update(paused)
	input.post_update(DT)
	match state:
		0:
			vis._begin(Visualizer.IDENTITY, "_ZN3imf5Logos4DrawEv")
			var q := []
			SpriteDraw.flatten_live(logos_scene, logos, Transform2D(0.0, Vector2(240, 160)), Color.WHITE, q, {"@depth": true})
			vis._quads(q, MenuScreen.SCREEN2)
		1:
			_menus_draw()
	if fade_alpha != 0.0:
		vis.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		vis.ops.append(["prect", NORM_RECT, Visualizer.c32(Color(0, 0, 0, fade_alpha))])
	var out := {"level": "boot", "frame": frame, "screen": [480, 320], "pixels": [960, 640], "statics": vis.statics, "ops": vis.ops}
	if not (vis.get_meta("pins") as Dictionary).is_empty():
		out["pins"] = vis.get_meta("pins")
	return out


## Logos::OnDone (once): System::StartTransition towards the menus (System state 1: Menus::StartLoadingMenu).
func _logos_end() -> void:
	if _logos_done:
		return
	_logos_done = true
	start_transition(_start_menus)


func _start_menus() -> void:
	state = 1
	_world_load_at = frame
	Sound.world_made()  # the menu world's World (oracle, boot: StopMusic at 262)
	transition_to(_loading_menu(true), 0)


# ---- Menus ---------------------------------------------------------------------------------------------------

func transition_to(m: MenuScreen, how: int, on_activate := Callable()) -> void:
	next_menu = m
	method = how
	_activate = on_activate
	if current == null:
		mfade = 0.2  # MenuOutroComplete
	else:
		current.menu.exit()


func _menus_input(gi: Dictionary) -> void:
	if current != null and next_menu == null and fade_state == 0:
		current.input(gi)


func _menus_update(paused: bool) -> void:
	# the menu world: its InitializationQueue finishes 12 updates after the loading menu came (Level made at 274);
	# the camera is centred on the hive one frame later (oracle: view 0,0 at 274, -17,-32 from 275)
	if not world_on and frame - _world_load_at >= 12:
		world_on = true
		loading_done = true
		_world_age = 0
		vis.statics = {}
		vis.build_statics("menu_level")
	elif world_on:
		_world_age += 1
		if _world_age == 1 and world_t == Vector2.ZERO:
			world_t = Vector2(-17, -32)
	var swap := false
	if method == 1:
		mfade = 0.0
		if next_menu != null and (current == null or current.menu.outro_done):
			swap = true
	elif next_menu == null:
		if mfade > 0.0:
			mfade = F32.sub(mfade, DT)
			if mfade <= 0.0:
				mfade = 0.0
	elif mfade > 0.0:
		mfade = F32.sub(mfade, DT)
		if mfade <= 0.0:
			swap = true
	if swap:
		current = next_menu
		next_menu = null
		if _activate.is_valid():
			_activate.call()
		if method != 1:
			mfade = 0.2
	if current == null:
		return
	var was_done := current.menu.outro_done
	if not paused or not current.paused_by_transition:
		current.update(DT)
	if current.menu.outro_done and not was_done:
		# AbstractMenu::OnOutroEnded: the screen's own reaction, and MenuOutroComplete for a waiting transition
		if next_menu != null:
			mfade = 0.2
		elif current.has_meta("on_outro"):
			(current.get_meta("on_outro") as Callable).call()


func _menus_draw() -> void:
	if world_on:
		_menu_world_draw()
	if current != null:
		current.draw(vis)
	if mfade != 0.0:
		var a := F32.mul(F32.mul(mfade, 5.0), 255.0) if next_menu == null else F32.mul(F32.add(1.0, F32.mul(mfade, -5.0)), 255.0)
		a = clampf(a, 0.0, 255.0)
		vis.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		vis.ops.append(["prect", NORM_RECT, int(a) << 24])


## World::Draw of the menu world (LevelData/menu.xml, level art menu_level): the backdrop, the two static batches and
## the batches World::Draw begins, then its TutorialMenu (hidden: only its Begin). Its creeps and ants are not drawn:
## the port does not run that level (bombers, spitterbugs, firebeetles are not ported); in the oracle they walk off
## the right edge of the screen (x 500-580) on the frames compared.
func _menu_world_draw() -> void:
	var view := Visualizer.m16(Transform2D(0.0, world_t))
	vis.ops.append(["fill", "Backdrops/dirt01.png", 0, 0, NORM_RECT, 0.0, 0xFFFFFFFF, view])
	vis.ops.append(["static", "ground", 1, view])
	vis._begin(view, "World::Draw")
	vis._begin(view, "Visualizer::DrawCreepTrailsInternal")
	vis._begin(view, "World::Draw")
	# the parallax view follows the camera's rect, which is on the hive from the first frame (the view a frame later)
	var centre := Visualizer.CENTRE - (Vector2(-17, -32) if world_t == Vector2.ZERO else world_t)
	vis.ops.append(["static", "parallax", 1, [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -centre.x, -centre.y, -Visualizer.FOCAL, 1.0]])
	vis._begin(view, "World::Draw (DrawShadows)")
	vis._begin(Visualizer.IDENTITY, "World::Draw")
	vis._begin(Visualizer.IDENTITY, "World::Draw")
	vis._begin(view, "Visualizer::DrawCreepTrailsInternal")
	vis._begin(view, "Visualizer::DrawBuildTrails")
	vis.ops.append(["pbegin", 1, view])
	vis._begin(view, "Visualizer::DrawInterfaces")
	vis._begin(view, "Visualizer::DrawFloaters")
	vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw (TutorialMenu)")


# ---- the menu screens ------------------------------------------------------------------------------------------

const LOADER_LABELS := ["label_black", "label_loadingtitle", "label_tiptext", "label_title_tiptext",
	"label_character_bomber", "label_character_spitter", "label_character_soldier", "label_character_worker", "label_play"]
const CHARACTERS := ["label_character_worker", "label_character_soldier", "label_character_spitter", "label_character_bomber"]
static var _last_title := ""  # LoadingMenu's static: the title shown last time (its key: oracle, title0_3 at boot,
# then title2_3 on the return from level 0)


## LoadingMenu (ctor 0x293b70): menu_loader2 at boot, menu_loader before a level (title = the level's name, a hint,
## the Play button). One of the four close-ups (Next(4)) stays, the others are hidden; without a given title one of
## menu_loading_title<character>_<n> is drawn (Next(count), not the last one shown). label_black: a PrimitiveBatch rect
## (-11, -11, 491, 332) in its alpha, before the panel (panel_loader: nine fills, border 36). Its Update starts the
## outro once the intro is over and the loading is done (boot: 295); the outro's end calls Menus::LoadingDone.
## InitializationQueue::GetProgress of the loading the loading menu shows: the menu world's (two steps).
func load_progress() -> float:
	if not world_on:
		return 0.0
	return 0.5 if _world_age == 0 else 1.0


func _loading_menu(boot: bool, title := "", after := Callable()) -> MenuScreen:
	var m := MenuScreen.make(loader_scene, "menu_loader2" if boot else "menu_loader", LOADER_LABELS)
	m.panel = "panel_loader"
	m.panel_grow = 18.0
	var pick := rng.next_n(CHARACTERS.size())
	for i in CHARACTERS.size():
		if i != pick:
			m.hide(CHARACTERS[i])
	if title == "":
		# the title's tier is the close-up's character (worker 0, soldier 1, spitter 2, bomber 3: oracle, the return
		# from level 0 shows the spitter and menu_loading_title2_3)
		var count := 0
		while text.has("menu_loading_title%d_%d" % [pick, count]):
			count += 1
		var key := ""
		for k in 100:
			key = "menu_loading_title%d_%d" % [pick, rng.next_n(count)]
			if key != _last_title:
				break
		_last_title = key
		title = t(key)
	m.label("label_loadingtitle", "map_title", title, 8)
	m.pre_draw = func(v: Visualizer) -> void:
		v.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		v.ops.append(["prect", [-11.0, -11.0, 491.0, 332.0], 0xff000000])  # opaque through intro and outro (274-316)
	# ProgressMenuItem::SetProgress (progress_bar): the bar's clip area, the InitializationQueue's progress (oracle:
	# half the bar on the menu world's first frame, 274, all of it from 275)
	m.quad_filter = func(q: Array) -> void:
		for i in range(q.size() - 1, -1, -1):
			if String(q[i][0]).ends_with("$sym_28[4444].png"):
				var r: Rect2 = q[i][1]
				q[i][1] = Rect2(r.position, Vector2(r.size.x * load_progress(), r.size.y))
				break
	m.on_update = func(_dt: float) -> void:
		if m.menu.anim == GameMenu.IDLE and loading_done and boot:
			m.menu.exit()
	if boot:
		var then := after if after.is_valid() else _start_main_menu
		# the loader's outro ends as the menu world starts (World::Start: menu.xml's music and the ambience; oracle:
		# boot 316, back from level 0 10736)
		m.set_meta("on_outro", func() -> void:
			Sound.frame = frame
			Sound.world_start(MENU_MUSIC)
			then.call())
	m.start_intro()
	return m


const MAIN_LABELS := ["label_play", "label_options", "label_credits", "label_wantmore", "label_gamecenter", "label_exit",
	"label_facebook", "label_lite_badge"]


## Menus::StartPostLoadingMenu -> StartMainMenu: MainMenu (menu_main) with method 1. Its activation moves the menu
## world's camera (oracle: view 1, 0 from 317). The lite badge, "Want more?" and "Return to Games Menu" belong to the
## store builds' other versions and are hidden; Scoreloop (the leaderboard) and Facebook were online services: their
## buttons stay, as drawn by the original; Facebook reaches nothing, Scoreloop opens the local best scores
## (ExtraScreens.best_scores).
func _start_main_menu() -> void:
	var m := MenuScreen.make(menus_scene, "menu_main", MAIN_LABELS)
	m.label("label_play", "white_menu_big", t("menu_main_button_play"), 7)
	m.label("label_options", "white_menu_medium", t("menu_main_button_options"), 7)
	m.label("label_credits", "white_menu_medium", t("menu_main_button_credits"), 7)
	m.label("label_wantmore", "white_menu_medium", t("menu_main_button_wantmore"), 7)
	m.label("label_gamecenter", "white_menu_medium", t("menu_main_button_gamecenter"), 7)
	m.label("label_exit", "white_menu_medium", t("menu_main_button_exit"), 7)
	m.label("label_facebook", "white_menu_medium", t("menu_main_button_facebook"), 3)
	m.button("button_play", _play_pressed)
	m.button("button_options", start_options_menu)
	m.button("button_credits", start_credits_menu)
	for b in ["button_facebook", "button_wantmore"]:
		m.button(b)
	m.button("button_exit", _exit_pressed)
	m.button("button_gamecenter", func() -> void: transition_to(ExtraScreens.best_scores(self, _start_main_menu), 1))
	m.hide("button_wantmore")
	if not Pc.on:
		m.hide("button_exit")  # the store builds' "Return to Games Menu"; on the PC it quits the game
	m.hide("label_lite_badge")
	m.start_intro()
	transition_to(m, 1, func() -> void: world_t = Vector2(1, 0))


## Play: the campaign menu; on the PC the first time, the controls guide before it.
func _play_pressed() -> void:
	if Pc.on and not Pc.get_s("guide_seen"):
		Pc.set_s("guide_seen", true)
		transition_to(ControlsGuide.make(self, _start_campaign_menu, func() -> void: start_options_menu(2)), 1)
		return
	_start_campaign_menu()


## The main menu's Exit (PC): the game closes, once its sound has stopped (Sound.end).
func _exit_pressed() -> void:
	var ml := Engine.get_main_loop()
	if ml is SceneTree:
		Sound.end(ml as SceneTree)


var options: OptionsScreen = null
var credits: CreditsScreen = null


## Menus::StartCreditsMenu (method 1): the credits; their Back is Menus::StartMainMenu.
func start_credits_menu() -> void:
	credits = CreditsScreen.make(self, _start_main_menu)
	transition_to(credits.screen, 1)


## Menus::StartOptionsMenu (method 1): the original's options menu; on the PC with its Picture and Keys pages (page:
## the one to show). Its Back is Menus::StartMainMenu.
func start_options_menu(page := 0) -> void:
	options = OptionsScreen.make(self, _start_main_menu)
	if page != 0:
		options.show_page(page)
	transition_to(options.screen, 1)


## PC: the controls guide again (Options > Keys); its buttons lead back to the Keys page.
func show_controls_guide() -> void:
	var back := func() -> void: start_options_menu(2)
	transition_to(ControlsGuide.make(self, back, back), 1)


## Menus::StartCampaignMenu: CampaignMenu with its CampaignControlMenu (game/flow/campaign_screens.gd), method 1;
## the territory of the level played last (the CurrentTerritory setting, set by StartGame) opens at once, and the
## setting is cleared.
func _start_campaign_menu() -> void:
	campaign = CampaignScreens.new(self)
	if current_territory >= 0:
		campaign._open_territory(current_territory)
		current_territory = -1
	transition_to(campaign.screen, 1)


## Menus::StartUpgradeMenu: UpgradeMenu (game/flow/upgrade_screen.gd), method 1. Its Back is StartCampaignMenu, its
## Buy stars the shop (Menus::SelectProduct), in the port the cheats, whose Back comes back here.
func start_upgrade_menu() -> void:
	upgrades = UpgradeScreen.new(self, _start_campaign_menu,
		func() -> void: transition_to(ExtraScreens.cheats(self, start_upgrade_menu), 1))
	# its activation moves the menu world's camera as the main menu's does (oracle: view 1, 0 at 10738)
	transition_to(upgrades.screen, 1, func() -> void: world_t = Vector2(1, 0))


## Menus::StartGame (from the MapMenu's level button): a System transition to the level.
func start_game(level: String) -> void:
	level_name = level
	current_territory = _territory_of(level)
	start_transition(func() -> void:
		state = 4
		if on_start_level.is_valid():
			on_start_level.call(level))


## Back from a level (the System's transition has switched to the menus; it fades in): Menus::StartLoadingMenu, the
## boot's LoadingMenu (menu_loader2) while the menu world loads again, drawing from the shared randomizer the level
## left (rng_state: z, w; oracle, level 0 won: loading menu at level frame 10680, the menu world's Level 12 updates
## later, StartPostLoadingMenu at 10734). Then Menus::StartPostLoadingMenu: after a won level (the GotoUpgradeScreen
## setting) the upgrades menu (oracle: made at 10734, drawn from 10735), else the campaign menu with the level's
## territory open (CurrentTerritory).
func return_to_map(level: String, rng_state: Array = [], won := false) -> void:
	state = 1
	_switched_now = true  # System::UpdateTransition switched in this frame: alpha 1 still (oracle 10682)
	fade_state = 1
	fade_t = 0.0
	fade_alpha = 1.0
	current = null
	next_menu = null
	mfade = 0.0
	world_on = false
	loading_done = false
	world_t = Vector2.ZERO
	_world_load_at = frame
	Sound.world_made()  # the menu world's World (oracle, level 0 won: StopMusic at 10682)
	current_territory = _territory_of(level)
	if rng_state.size() == 2:
		rng.set_state(int(rng_state[0]), int(rng_state[1]))
	transition_to(_loading_menu(true, "", start_upgrade_menu if won else _start_campaign_menu), 0)


## The territory whose map opens after `level`; -1 for none (OnMapPressed clears CurrentTerritory for a one-level one).
func _territory_of(level: String) -> int:
	var camp := Campaign.get_campaign()
	for i in camp.territories.size():
		if level in camp.territories[i].levels:
			return -1 if camp.territories[i].one_level else i
	return -1
