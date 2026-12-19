## imf::AudioHandler, as the original plays its sound (evidence B: the decompile, and every call recorded in the oracle by
## tools/audio/oracle_sounds.py, build/oracle/sounds/*.jsonl):
##   - effects are "cues" (CUES, read out of the original's cue table, cues.json): each names its samples (a file of
##     Sounds/, its volume, its pitch, its weight) and how one is chosen: mode 0 uniform (Randomizer::Next(n)), mode 1
##     a deck without replacement, reshuffled when empty (RandomDeck, its weights all 1). PlayCue(name, mode) plays one
##     on a free voice of 4 (round robin from the last one used), else on the oldest voice that does not loop (by its
##     start), else on the last; mode 1 (Loop) loops the whole sample until StopCue;
##   - the sample's volume is the voice's volume times the master sound volume (the "Sound" bus here), its pitch the
##     voice's playback rate over the base mix rate (pitch_scale);
##   - music: LoadMusic(file) + PlayMusicLoop (a fade-in of 0.5 s from 0 to the master music volume, the "Music" bus),
##     StopMusic at once (the fade argument is not used), SetMusicPaused;
##   - the master volumes: 0.8 sound, 0.5 music (System::InitializeSystems), set live by the Options sliders
##     (OptionsMenu::OnSoundChanged / OnMusicChanged; Pc.apply_audio sets the buses).
## The original draws its random choices from the shared MathTools randomizer (the game's); this port gives the sound its
## own Randomizer, so that playing a sound never changes the simulation (the oracle's PlayCue does not draw either):
## the samples chosen can differ from the original's, the cues played do not (docs/DECISIONS.md).
##
## A node under the tree's root plays (made on first use); under `-s` scripts (the tests) nothing is played unless
## ANTHILL_SOUND=1, the calls are only logged when `record` is on: [frame, call, name].
class_name Sound
extends Node

const VOICES := 4
const SOUND_BUS := "Sound"
const MUSIC_BUS := "Music"
const MUSIC_FADE := 0.5  # World::Start's PlayMusicLoop(0.5)

## The cue table (AudioHandler+0xd0, from Sounds/sounds.xml as the original loaded it): name: [mode, [[file, volume,
## pitch, weight], ...]]. The files are Sounds/<file>.caf in the table (empty files): the .wav beside each is played.
const CUES := {
	"ambience1": [1, [["ambience1", 0.1, 1.0, 1.0]]],
	"ant_death": [0, [["death3", 0.9, 1.0, 1.0], ["death3", 0.9, 1.1, 1.0], ["death3", 0.9, 0.9, 1.0], ["death4", 0.9, 1.0, 1.0], ["death4", 0.9, 1.1, 1.0], ["death4", 0.9, 0.9, 1.0]]],
	"attack": [1, [["crunch1", 0.05, 1.0, 1.0], ["crunch2", 0.05, 1.0, 1.0], ["crunch3", 0.05, 1.0, 1.0]]],
	"attack_mortar": [1, [["mortarbug_fire", 2.0, 1.0, 1.0]]],
	"bomb": [1, [["bomb1", 0.8, 1.0, 1.0]]],
	"bomber_loop": [1, [["pilotant_loop2", 0.4, 1.0, 1.0]]],
	"bug_death": [0, [["death2", 0.7, 1.0, 1.0], ["death2", 0.7, 1.1, 1.0], ["death2", 0.7, 0.9, 1.0], ["death5", 0.7, 1.0, 1.0], ["death5", 0.7, 1.1, 1.0], ["death5", 0.7, 0.9, 1.0]]],
	"collect_resource": [1, [["collect_resource", 0.1, 1.0, 1.0]]],
	"collect_treasure": [1, [["treasure", 0.7, 1.0, 1.0]]],
	"counter": [1, [["counter", 0.6, 1.0, 1.0]]],
	"hive_warning": [1, [["hive_warning", 1.0, 1.0, 1.0], ["hive_warning", 1.0, 0.9, 1.0], ["hive_warning", 1.0, 0.8, 1.0], ["hive_warning", 1.0, 0.6, 1.0]]],
	"loss": [1, [["loss", 1.0, 1.0, 1.0]]],
	"menu_error": [1, [["menu_error", 1.0, 1.0, 1.0]]],
	"menu_select": [1, [["menu_select", 1.0, 1.0, 1.0]]],
	"mortar_impact": [1, [["mortar_impact", 1.4, 1.0, 1.0]]],
	"new_wave": [1, [["new_wave", 0.8, 1.0, 1.0]]],
	"spit": [0, [["spitt", 0.45, 1.0, 1.0], ["spitt", 0.45, 1.1, 1.0], ["spitt", 0.45, 0.9, 1.0], ["spitt", 0.45, 0.8, 1.0]]],
	"spit_fast": [0, [["spitt", 0.4, 2.0, 1.0], ["spitt", 0.4, 2.1, 1.0], ["spitt", 0.4, 1.8, 1.0]]],
	"text_blip": [1, [["text_blip", 0.2, 1.0, 1.0]]],
	"text_blip_bomber": [1, [["text_blip", 0.3, 1.0, 1.0]]],
	"text_blip_queen": [1, [["text_blip", 0.3, 1.3, 1.0]]],
	"text_blip_soldier": [1, [["text_blip", 0.2, 0.8, 1.0]]],
	"text_blip_spitter": [1, [["text_blip", 0.1, 1.0, 1.0]]],
	"text_blip_worker": [1, [["text_blip", 0.2, 1.5, 1.0]]],
	"victory": [1, [["victory_fanfare", 1.0, 1.0, 1.0]]],
}

static var record := false
static var calls: Array = []  # [frame, call, name] while record is on
static var frame := 0  # the caller's frame, for the log
static var _out: Sound = null
static var _closed := false
static var _rng := Randomizer.new(0x5EED)
static var _decks := {}  # cue -> the sample indices left (mode 1)
static var _music_file := ""
static var _ambience := -1  # the World's ambience loop (its voice), stopped when the next World starts

var _voices: Array[AudioStreamPlayer] = []
var _start: Array[int] = []  # the frame each voice started (the oldest is stolen first)
var _looping: Array[bool] = []
var _ticket: Array[int] = []  # a cue's handle: voice index + 4 x its play count, so a stale StopCue does nothing
var _last := VOICES - 1  # AudioHandler+0x70
var _plays := 0
var _music: AudioStreamPlayer
var _fade := 0.0  # music fade-in time left (+0x88 / +0x8c)
var _streams := {}


static func _playing_on() -> bool:
	if _closed:
		return false
	var e := OS.get_environment("ANTHILL_SOUND")
	if e != "":
		return e != "0"
	var a := OS.get_cmdline_args()
	return not (a.has("-s") or a.has("--script"))


## The player node, made under the tree's root on first use (null when nothing plays).
static func out() -> Sound:
	if _out == null and _playing_on():
		var ml := Engine.get_main_loop()
		if ml is SceneTree and (ml as SceneTree).root != null:
			_out = Sound.new()
			_out.name = "Sound"
			(ml as SceneTree).root.add_child.call_deferred(_out)  # main.gd makes it early: in the tree before a sound
	return _out


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Pc.apply_audio()  # the buses
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = SOUND_BUS
		add_child(p)
		_voices.append(p)
		_start.append(-1)
		_looping.append(false)
		_ticket.append(i)
	_music = AudioStreamPlayer.new()
	_music.bus = MUSIC_BUS
	add_child(_music)


static func _log(call: String, what: String) -> void:
	if record:
		calls.append([frame, call, what])


# ---- effects ------------------------------------------------------------------------------------------------

## AudioHandler::PlayCue(name, mode): mode 1 loops. Returns a handle for stop_cue (-1 when nothing plays).
static func cue(name: String, loop := false) -> int:
	if name == "" or not CUES.has(name):
		return -1
	_log("cue", name)
	var c: Array = CUES[name]
	var samples: Array = c[1]
	var k := 0
	if samples.size() > 1:
		if int(c[0]) == 0:
			k = _rng.next_n(samples.size())
		else:
			var deck: Array = _decks.get(name, [])
			if deck.is_empty():
				deck = range(samples.size())
			var j := _rng.next_n(deck.size())
			k = deck[j]
			deck.remove_at(j)
			_decks[name] = deck
	var o := out()
	if o == null:
		return -1
	return o._play(samples[k], loop)


## AudioHandler::StopCue(handle).
static func stop_cue(handle: int) -> void:
	if handle < 0 or _out == null:
		return
	var v := handle % VOICES
	if _out._ticket[v] == handle:
		_out._voices[v].stop()
		_out._looping[v] = false
		_out._start[v] = -1


func _play(sample: Array, loop: bool) -> int:
	if not is_inside_tree():
		return -1
	var st := _stream(String(sample[0]))
	if st == null:
		return -1
	var v := _find_voice()
	var p := _voices[v]
	p.stop()
	if loop:
		st = st.duplicate() as AudioStreamWAV
		st.loop_mode = AudioStreamWAV.LOOP_FORWARD
		st.loop_begin = 0
		st.loop_end = int(st.get_length() * st.mix_rate)
	p.stream = st
	p.volume_db = linear_to_db(maxf(float(sample[1]), 0.0001))
	p.pitch_scale = maxf(float(sample[2]), 0.01)
	p.play()
	_plays += 1
	_start[v] = _plays
	_looping[v] = loop
	_ticket[v] = _ticket[v] + VOICES
	_last = v
	return _ticket[v]


## AudioHandler::FindVoice: the next voice after the last one used that is not playing, else the oldest one that
## does not loop (FindOldestVoice), else the last one.
func _find_voice() -> int:
	for i in VOICES:
		var v := (_last + 1 + i) % VOICES
		if not _voices[v].playing:
			return v
	var best := -1
	for v in VOICES:
		if not _looping[v] and (best < 0 or _start[v] < _start[best]):
			best = v
	return best if best >= 0 else _last


func _stream(file: String) -> AudioStream:
	if _streams.has(file):
		return _streams[file]
	var path := GameRoot.path().path_join("data/sound/%s.wav" % file)
	var st: AudioStream = AudioStreamWAV.load_from_file(path) if FileAccess.file_exists(path) else null
	if st == null:
		push_warning("sound missing: " + path)
	_streams[file] = st
	return st


# ---- music --------------------------------------------------------------------------------------------------

## World::Start: the level's (or the menus') music from its start, looped with a fade-in, and the ambience loop
## (World::RunAmbienceLoop). The original never stops an ambience voice, so they pile up from world to world; here the
## previous one stops first (docs/DECISIONS.md).
static func world_start(music_file: String) -> void:
	play_music(music_file)
	stop_cue(_ambience)
	_ambience = cue("ambience1", true)


## The World's constructor: StopMusic (and here the ambience of the world before).
static func world_made() -> void:
	stop_music()
	stop_cue(_ambience)
	_ambience = -1


## AudioHandler::LoadMusic + PlayMusicLoop(0.5): the file as the XML names it ("Music/time_lapse.mp3"), played from
## data/music/<name>.ogg (tools/convert_music.py).
static func play_music(file: String) -> void:
	_log("music", file)
	_music_file = file
	var o := out()
	if o == null:
		return
	var path := GameRoot.path().path_join("data/music/%s.ogg" % file.get_file().get_basename())
	var st: AudioStreamOggVorbis = AudioStreamOggVorbis.load_from_file(path) if FileAccess.file_exists(path) else null
	if st == null:
		push_warning("music missing: " + path)
		return
	st.loop = true
	if not o.is_inside_tree():
		return
	o._music.stop()
	o._music.stream = st
	o._music.volume_db = linear_to_db(0.0001)
	o._fade = MUSIC_FADE
	o._music.play()


## AudioHandler::StopMusic: at once.
static func stop_music() -> void:
	_log("stop_music", "")
	_music_file = ""
	if _out != null:
		_out._music.stop()
		_out._music.stream = null


## AudioHandler::SetMusicPaused, and here every voice with it (the window out of focus, the phone's app paused).
static func set_paused(on: bool) -> void:
	if _out == null:
		return
	_out._music.stream_paused = on
	for p in _out._voices:
		p.stream_paused = on


func _process(dt: float) -> void:
	if _fade > 0.0:
		_fade = maxf(_fade - dt, 0.0)
		_music.volume_db = linear_to_db(maxf(1.0 - _fade / MUSIC_FADE, 0.0001))


# ---- the end ------------------------------------------------------------------------------------------------

## Every player stopped and let go; returns the playbacks still held, to wait for.
static func silence() -> Array:
	_closed = true
	var held: Array = []
	if _out == null:
		return held
	for p: AudioStreamPlayer in _out._voices + [_out._music]:
		if p.has_stream_playback():
			held.append(weakref(p.get_stream_playback()))
		p.stop()
		p.stream = null
	_out._streams.clear()
	return held


## The program's end: the sound stopped and its playbacks freed (at least 250 ms, at most 2 s), then quit, so that no
## playback is left open when the engine closes.
static func end(tree: SceneTree, code := 0) -> void:
	var held := silence()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2000 and (Time.get_ticks_msec() - t0 < 250 \
			or held.any(func(w: WeakRef) -> bool: return w.get_ref() != null)):
		await tree.process_frame
	if held.any(func(w: WeakRef) -> bool: return w.get_ref() != null):
		print("a sound was still held when the program ended")
	if _out != null:
		_out.queue_free()
		_out = null
	tree.quit(code)
