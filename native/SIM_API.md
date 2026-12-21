# SimCore: the native simulation, as GDScript sees it

`SimCore` (C++, `native/src/sim_core.*`, `sim_creeps.cpp`, registered by `sim_register.cpp`) runs the hot part of
`Simulator.update`: the hive's ants, the creep simulator (behaviour machines, movement, pushing, attacks, path finder,
spline lookups), the creep trails' retraction, resources, effects, floaters and projectiles. It does them step for
step as the GDScript port did (same float32 roundings, same order of random draws, ids, inputs and list orders), so
every fingerprint, oracle comparison and sound check gives the same result as before.

`Simulator` (`game/sim/simulator.gd`) owns one (`sim.core`) and stays the orchestrator: tutorial, flags, food clock,
camera shake, spawn schedule, build trail, input, interfaces and commands are still GDScript.

## What the rest of the game reads (unchanged)

The entities live in C++ structs. Each also has a Dictionary, its *mirror*, with the keys and value types the
GDScript port had; the mirrors sit in the same places as before:

| GDScript                          | holds                                                        |
|-----------------------------------|--------------------------------------------------------------|
| `sim.creeps`, `sim.creep_by_id`   | creep mirrors (`id type def name pos rot hp maxhp radius home heading target cool68 speedmul machine state anim anim_speed fresh trail carrying f20 cd sprite`, plus `alive zombie killed` once set) |
| `sim.resources`, `sim.res_by_id`  | resource mirrors (`id kind name pos rot radius type cat hp maxhp attached alive`, plus `zombie group`) |
| `sim.effects`                     | effect mirrors (`id name pos rot group behavior left time scale finished alive`) |
| `sim.floaters`                    | floater mirrors (`id text pos scale left time`)              |
| `sim.projectiles`, `sim.new_projectiles` | projectile mirrors (`id pd pos rot target aim zombie`) |
| `sim.hive`                        | the hive mirror (`id pos radius hp maxhp type goal alive trails timers next`) |
| `sim.events`, `sim.hive_warnings`, `sim.projectile_cues`, `sim.score_parts`, `sim.owned`, `sim.out`, `sim.missing_instructions` | appended / updated by the core in the same order as before |
| trail dicts (`trail_sim.creep_trails`) | the core writes `retract_time`, `shown`, `gone` while a trail retracts |

Mirrors are brought up to date when the outermost SimCore call returns (only fields that changed are written), so
anything read between calls is current. Between calls GDScript may write three things back, and the core reads them
at its next call: the hive's `hp` (SetHiveHealth, the tests' immortal hive), an effect's `finished` (the Visualizer)
and a creep's `anim` after `CreepSim.trigger_animation(c, "done")` (the Visualizer, attack_once played). Other
writes into mirrors are not seen by the simulation.

These `Simulator` members are properties that read and write the core: `next_id`, `food`, `score`, `camera_shake`,
`food_per_second`, `food_generators`, `hive_destroyed_update`, `current_dt`, `resources_done`. The randomizer
(`sim.rng`: `z`, `w`, `draws`, `trace`) is read at the start of each outermost core call and written back at its end.

## Methods

| method | returns | cost (this PC, release build) |
|---|---|---|
| `setup(simulator, level, game, rng, refs: Dictionary, signal_tutorial: Callable)` | - | once per level, reads the definitions (after `Upgrades.apply`) |
| `create_hive(pos)` | the hive mirror | once |
| `create_creep(type, pos, name)` | the creep mirror (`{}` for an unknown type) | ~11 µs (measured) |
| `create_resource(type, pos, rot, name)` | the resource mirror | a few µs (like create_effect) |
| `create_effect(name, pos, rot, group, behavior, time, scale)` | the effect mirror | ~6 µs (measured) |
| `create_floater(text, pos, scale)` | - | a few µs |
| `spawn_entry(res, type, x, y, name)` | - | one due spawn-schedule entry (resource with a random whole-radian angle, or creep, plus a bunker under a bunker creep) |
| `new_id()` | the next entity id | < 1 µs |
| `add_trail(trail: Dictionary)` | - | `TrailSim.construct_trail` hands a new creep trail over |
| `set_trail_retracting(id)` | - | `TrailSim.cancel_creep_trail` |
| `update_a(dt, update_count, freeze_spawn)` | - | hive spawning, creeps, creep-trail retraction: 0.05-0.15 ms at 40-50 creeps |
| `update_b(dt)` | - | resources, effects, floaters, projectiles |
| `update_tutorial_effects(on, name, pos)` | - | the tutorial's ShowEffect effect on / off |
| `destroy_zombies()` | - | end of the update |
| `try_order_airstrike(target)` | - | |
| `creep_batch()` | `PackedFloat32Array`, 8 per creep in list order: `id, x, y, rot, anim, anim_speed, f20, flags` (`anim`: 0 idle, 1 walk, 2 attack, 3 attack_once; flags: 1 alive, 2 zombie, 4 fresh) | 0.44 µs for 42 creeps (measured): one call instead of tens of Dictionary reads per creep |
| `resource_batch()` | `PackedFloat32Array`, 5 per resource: `id, x, y, rot, hp` | the same |
| `get_cell_counter()` | the cell system's arrival counter | |

A property read (`sim.food` etc.) costs about 0.2 µs. Each other core call adds the mirror sync of what changed, so
call it per update or per event, not per entity per frame (use the batch methods for that). Measured on this PC
(Windows, release build) with `Time.get_ticks_usec` around 2000 calls.

## Builds

The same sources build for Windows (`tools/native/build.sh windows`, MSVC `/fp:precise`) and Android arm64
(`tools/native/build.sh android`, `-ffp-contract=off -fno-fast-math`): plain C++17 and godot-cpp, no platform code.
Trigonometry goes through `UtilityFunctions::sin/cos/atan2`, the functions GDScript's `sin/cos/atan2` call, so each
platform gives what its GDScript gave.
