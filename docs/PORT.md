# Simulation port: how it is checked, and what was found

The GDScript port lives in `game/` (Godot 4.7.2, project `game/project.godot`). It reads the converted
data from `data/` (`res://../data`), never the original files. Only the simulation exists so far: no
drawing, no menus.

## How to run the comparison

```
tools/port_replay.sh level11 180 6      # replay 180 s, a row every 6 frames, diff with the oracle
tools/port_replay.sh level11 40 1       # every frame (for compare_trace.py)
```

`game/tests/replay.gd` seeds the randomizer with the state the original has when `Level::Level` starts
(`rand_level_ctor` in `data/levels/<level>.json`, exported by `tools/oracle/export_level.py`), loads
the level, checks the spawn queue against the original's, and writes `build/port/<level>.jsonl` in the
oracle's recording format. `tools/diff_oracle.py` compares that with `build/oracle/<level>.jsonl` and
prints the first frame where anything differs.

When a creep goes wrong, trace it in the oracle and compare frame by frame:

```
.venv/Scripts/python -B tools/oracle/trace_creep.py level11 15 2470 build/oracle/level11.creep15.json
python -I tools/oracle/compare_trace.py build/oracle/level11.creep15.json build/port/level11.jsonl 15
```

The trace holds, per frame: the CreepSimulator / Simulator / PathFinder functions called with that creep,
the events its behaviour machine received, every random draw in the game with its caller, the creep's
raw 0x140 bytes and the shared randomizer's (z, w). The port writes its randomizer state into every row
too, so a draw made in the wrong place shows up on the frame it happens, before any creep moves wrong.

Labels: call label L and state label L + 1 belong to recording row L.

## Level 11 status (no player input)

**Identical to the oracle for the whole 180 s recording**: 1,800 rows, 39,458 creep rows, every id,
type, x, y, rotation, health and radius equal once rounded to the recording's decimals; the hive and
resource lists equal; two port runs give the same file (SHA-256 e600b1c1...). Where traced frame by frame
(creeps 9, 11, 12, 15, 19, 20, 21) the randomizer state is equal on every frame too.

What happens in it: firebeetles (HiveHunter) wobble towards the hive and attack it, ladybugs
(ResourceHunter) eat the aphid pool, the hive is destroyed in the update of row 4537 (75.6 s), the
remaining hive hunters switch to MoveRandomly, and from row 4539 the lost screen holds the game at
dt = 0.

## Findings (each checked against the oracle)

- **Update order.** `Camera::Update` (its shake) runs first, then `Simulator::Update`: the spawn pass,
  then every creep. A creep made in the spawn pass does not run its AI in that update, but it already
  pushes other creeps (creep 10, row 384).
- **One sprite draw per creep.** `Visualizer::EntityAdded` draws `Next(n)` for every new creep, also when
  the creep has a single sprite (`Next(1)`; the ladybug at row 960).
- **Aim does not move the shared randomizer.** `Simulator::Aim` copies the randomizer onto the stack and
  draws from the copy (the global (z, w) is unchanged across its two `NextFp` calls).
- **Camera shake draws from the shared randomizer.** A hit on the hive calls
  `Camera::SetShake(1.25 + 3.75 * clamp((damage - 2.5) / (100 - 2.5), 0, 1))` (fractions of the hive's
  maximum health). Each following frame the shake is multiplied by 0.9 (set to 0 below 1) and two
  `NextFp(-shake, shake)` are drawn. Drawing code that changes the simulation's random stream: the port
  must model it even without drawing.
- **Hives push creeps.** `FindCreepPushingCreep` takes the touching creeps from the cell grid (circles of
  radius x 0.65) and, when `CreepDefinition` byte +0x11 is set, every hive as a circle of radius 35 and
  mass 7. The candidate with the smallest distance / mass wins; a far hive usually wins and cancels the
  push (row 2490: creep 11 is not pushed by creep 9 standing next to it).
- **Behaviour machines.** Instruction functions return 1 to run the new state in the same update. The
  graphs are built in code (`CreepSimulator` constructor), most string literals are not visible to a
  static scan, so transitions are taken from traces (the event log in `trace_creep.py`).
- **The lost screen freezes the game.** From the second update after the hive's destruction the game
  passes dt = 0 (as during the start overlay): positions, timers and the randomizer stand still while
  the AI still runs (TurnLeft with a zero step).
- **MoveRandomly.** `RandomDirector` = `WobblyDirector` without the straight move: movebeat
  NextFp(0.7, 1.2), then Next(0, 2): 0 turnLeft, 1 turnRight. A creep that lost its hive in `Attack`
  runs it twice on entry (its first turn event starts the sub-machine over; creep 9), one that lost it in
  `MoveTarget` once (creep 21). Taken as observed: the cause is probably the machine nesting.
- **Health fields.** `+0x48` is the maximum, `+0x4C` the current health (`Simulator::HitTarget` lowers
  `+0x4C`; the hive warning shows `+0x4C / +0x48`). The recording's columns are in that order.
- **Float maths.** `sinf`, `cosf`, `atan2f`, `fmodf` in the original widen to double, call libm and round
  back; `F32.sinf` and so on do the same. Every float operation is rounded to float32 (`F32`), and
  `vmla` / `vmls` are two roundings (multiply, then add), not fused.

## Level 0 status (player ants, fed the oracle's commands)

`tools/oracle/play.py` recorded the touches of a won level 0 game (exact float32 touch points);
`tools/oracle/replay_play.py level0` replays them in the oracle and logs per row the simulation events
(ConstructTrail with the trail's spline dump, TryBuyAnt, CancelCreepTrail / CancelBuildTrail with the drawn
length, SelectTrail, CreateCreep, KillTarget, AddScore, AttachCreep, Signal, every Entity made), the
tutorial's step and flags, and the build / selected trail. `--trace id,id` adds the CreepSimulator calls,
machine inputs and raw bytes of those creeps.

The port does not read touches yet. `game/tests/replay_play.gd` turns the oracle's log into commands
(the tutorial step and flags, trail construction and cancelling, buying, selection, and the ids taken by
interface entities) and runs the simulation with them:

```
.venv/Scripts/python -B tools/oracle/replay_play.py level0            # oracle -> build/oracle/level0.replay.jsonl
Godot --headless --audio-driver Dummy --path game -s res://tests/replay_play.gd -- level0 10680
python -I tools/compare_play.py level0                                 # first divergence, with context
Godot --headless --audio-driver Dummy --path game -s res://tests/spline_check.gd   # splines vs oracle dumps
```

Matches the oracle on all 10,680 frames, through the won level (ids, positions, rotations, health, random state, food,
score). Ported for it, each step checked on the frame where it first mattered:

- Trails: Catmull-Rom `Spline2D` with its arc-length table, the CreepTrail side path (out 8 to the left,
  a 9.6 turn point, back on the right), GetClosestPointOnPath, the hive's spawn loop over its trails in
  boost hash order, the build trail (PostUpdate start, blocked by tutorial flags or a selected trail;
  a drawn one retracts for 0.2 + 0.7 x clamp((len - 100) / 2400) s when cancelled), CancelCreepTrail.
- Workers: FollowPath / SkipPath / ResumePath, FindResource (ResourceDefinition kinds as `Load` decides
  them), GatherResource (bite a pool, walk to a piece's place), AttachCreep and worker_groups carrying
  pieces along their outline (`data/bodies.json` `_outlines`), CarrySpeedMultiplier, ReturnAnt (food,
  score, score floaters), the 0.25 s statebeat and fleeing from any state (FindEnemyToFleeFrom, Flee,
  then back to the interrupted state).
- Soldiers: FindPreferredEnemy (FindPreferredTargetCreep with group masks and preferred types from
  `data/creep_defs.json`, candidates in the cell system's order: 256 x 256 cells, row, column, group bit,
  arrival in the cell), Attack. FindResource walks resources in the same cell order.
- Fights: HitTarget on creeps (evasion, half damage for acid/armoured, bomb/shell, bite/base,
  wasAttacked / hasAttacker, CallForBackup, fightsplat effect), KillTarget (ScoreOnKill, body, death and
  remains effects), HiveHunter's FindAttacker, termites (HiveHunter plus FindPreferredEnemy on each
  heartbeat), food bugs (MoveRandomly).
- Nested machines: HiveHunter's MoveWobbly part (WobblyDirector, MoveTarget, TurnLeft/Right) is a
  sub-machine that keeps its own state. FindClosestHive -foundHive-> resumes it where it was left (termite
  738, row 8377: MoveTarget -targetLost-> FindClosestHive -foundHive-> MoveTarget, no new WobblyDirector
  draw), and it takes its movebeat (back to WobblyDirector) while the creep is in another state (firebeetle
  758 after killing soldier 789, row 9573). Termites: the outer Attack's targetLost goes to
  FindPreferredEnemy and, when it finds nothing, back into the hive-hunting part with the creep's target
  unchanged (+0x78 still the dead enemy, which `FindPreferredTargetCreep` then does not count as a hive
  attacker: soldier 782, row 8543); the hive part's own Attack on the hive takes heartbeats
  (FindPreferredEnemy, row 9333), the outer Attack does not.
- Body parts get their angle wrapped into [0, 2 pi) (a worker_group copies its piece's angle; row 10129).
- All waves done: `Simulator::Update` starts with `AllWavesDone()` (SpawnSystem::GetTotalTimeLeft <= 0,
  not Infinity mode); then the whole update runs with dt = 0 and ends with the tutorial signal
  "wavesDone" (row 10477, the won screen of level 0).
- Pushing skips ants in groups, pairs that are both out on trails and killed creeps; a mass-less
  worker_group touching a creep cancels its push (CalculatePush gives it ratio 0); creeps made or
  killed in this update are not found by lookups.

## Level 0 from the touches (in progress)

Goal: `tools/play_compare.sh level0 100000 touches` gives MATCH, the recorded touches going through the
port's own input layer. Layers, in the original's frame order (touches are handed to `System::Input*`
between frames; the next `System::Update` runs `World::Input(gi)` before `World::Update`, then
`InputHandler::PostUpdate`):

| layer | port | status |
|---|---|---|
| TutorialSystem (steps, flags, typed message, timers, next button) | `game/sim/tutorial.gd` | matches on all 10,680 frames (step, flags, waiting flags, clock, typed characters) |
| InputHandler (tap, hold, slide, pan, pinch) | `game/sim/input_handler.gd` | camera matches to frame 788 |
| Camera (SetTranslation clamps, fling, pinch zoom, focus glide, matrix and inverse) | `game/sim/camera.gd` | matches to frame 788 |
| World::Input ("scrolled", "zoomed", Freeze* flags) | `game/sim/world.gd` | tutorial matches with these signals made by the port |
| Simulator::Input / TrailSimulator::Input (drawing, edge scroll, selecting) | - | next: frame 789 is the first frame the drawing finger takes the input |
| trail menu, toolbar buy buttons, selected-trail delete button | - | still fed as commands |

Check with the oracle's input log (`replay_play.py level0 --input` writes `build/oracle/level0.replay_in.jsonl`
with the camera floats +0x00..+0x7c as `cam`, the GameInput bytes as `gi` when TrailSimulator::Input runs,
and the drawing calls ActiveTrailInput / AddPoint / AddSubdividedPoints / ReleaseDraw / ResumeDraw /
RemovePoint / ReleaseTrail / CreateTrailMenu / SetFocusTarget): `tools/play_compare.sh level0 100000 touches --cam`.
In touches mode the replay still takes the not-yet-ported layers' results from the oracle log as commands.

Findings:

- TutorialSystem: the transitions map is a boost::unordered_map copied with 5 buckets (iterated with
  `Simulator.boost_order(keys, 5)`); a matched signal is erased and the loop repeats until none matches;
  the signal set is cleared on NewState. Flags: Enable 0, Disable 1, ThisStep 2, Trigger 3, Start/End
  default -1; waiting flags start counting once the message is typed (or at once with a Start), active
  flags count End down. The message is typed at 50 characters/s once the step clock reaches 0.5 (length =
  UTF-8 bytes of `data/text/en.json`, made by `tools/convert_text.py` from the original's Language csv);
  the panel slides 4/s, a character change slides out and in. "done" clears to the initial step. Input
  signals are handled in the same frame, the simulator's in the next. SelectTrail signals
  "trail_selected" after its own ClearSelectedTrail; ClearSelectedTrail signals "trail_deselected" only
  when a trail was selected (this was the divergence at frame 1069).
- InputHandler: the tap movement is the sum over moves of the distance from the touch point; a hold fires
  on every frame from 0.2 s on; PostUpdate clears tap, hold, slide, pan, up and the pinch centre delta.
- Camera: the matrix is zoom and translation (origin - position - origin x zoom, rounded to whole pixels
  when free and not flinging); ToWorldPosition uses its inverse as of the last UpdateTransform (so the
  input of a frame sees the previous frame's camera). SetTranslation keeps the view in the level rect
  (PathFinder::Init's rect) with margins 0.1, but 0.2 at the top edge. A fling decays by 1 - 8.5 dt and
  stops under 0.5. The focus glide (tutorial CenterCamera) zooms first (step (2.2 - 2.2 (1-2|dz|)^2 + 0.2) dt),
  then moves with (620 - 600 (1-k)^2) dt, k = min(dist x 0.005, 1), unclamped (mode 1), and goes free
  when within 1.5 steps. The shake offset (Simulator's camera shake draws) is part of the matrix.
- All float literals must be the float32 values (0.7 is 0.699999988...): a double 0.7 made the fling
  velocity 1 ulp off.

## Not ported yet

The rest of the input layer (trail drawing, trail menu, toolbar, selected-trail buttons: fed as commands,
see above); the spitter and its projectiles; the
remaining bug machines; healing resources, milk larvae, upgrades, DisbandGroup; the won and lost menus
(the simulation side of both is ported: the freeze after the hive's destruction, the wavesDone freeze).
