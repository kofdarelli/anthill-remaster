## The credits, imf::CreditsMenu (Menus/menus.bin menu_credits; ctor 0x34fdfc, GotoNextPane 0x34f028, Update
## 0x34fdbc, OnBackPressed 0x34edf4), opened by the main menu's Credits button (Menus::StartCreditsMenu 0x27add8,
## method 1); its Back is Menus::StartMainMenu.
##
## The ctor (evidence B: build/oracle/draws/boot_credits_*.json, tools/pc/credits_dumps.sh; C: the decompile):
##   - label_mainmenu "Back" (menu_credits_back, white_menu_medium, SetText alignment 7), label_title "Credits"
##     (menu_credits_title, map_title, 7), label_credits the pane (map_medium; GotoNextPane's SetText alignment 0);
##     panel_credits with the nine menubg fills (border 36); drawn in the item order label_mainmenu, label_credits,
##     label_title (the oracle's label marks);
##   - the pane index (+0x80) starts at -1 and the timer (+0x84) at 5.0; StartAnimation(intro), then GotoNextPane.
## GotoNextPane: index + 1, the text "menu_credits_pane<index>" (boost::format "menu_credits_pane%1%"); a key the
## localization does not have sets the index to -1 and goes again (pane 0 after the last, pane 10).
## Update: AbstractMenu::Update, then the timer counts down by the frame's time; at 0 or below it is set to 5.0 and
## the next pane shown.
class_name CreditsScreen
extends RefCounted

const ORDER := ["label_mainmenu", "label_credits", "label_title"]
const PANE_TIME := 5.0  # 0x40a00000

var flow: GameFlow
var screen: MenuScreen
var pane := -1  # +0x80
var timer := PANE_TIME  # +0x84


static func make(f: GameFlow, back: Callable) -> CreditsScreen:
	var c := CreditsScreen.new()
	c.flow = f
	var m := MenuScreen.make(f.menus_scene, "menu_credits", ORDER)
	c.screen = m
	m.panel = "panel_credits"
	m.panel_grow = 18.0
	m.label("label_mainmenu", "white_menu_medium", f.t("menu_credits_back"), 7)
	m.label("label_title", "map_title", f.t("menu_credits_title"), 7)
	m.button("button_mainmenu", back)
	m.on_update = c._update
	m.start_intro()
	c.next_pane()
	return c


## CreditsMenu::GotoNextPane
func next_pane() -> void:
	pane += 1
	var key := "menu_credits_pane%d" % pane
	if not flow.text.has(key):
		pane = -1
		next_pane()
		return
	screen.label("label_credits", "map_medium", flow.t(key), 0)


## CreditsMenu::Update after AbstractMenu::Update (MenuScreen.update runs the menu first).
func _update(dt: float) -> void:
	timer = F32.sub(timer, dt)
	if timer > 0.0:
		return
	timer = PANE_TIME
	next_pane()
