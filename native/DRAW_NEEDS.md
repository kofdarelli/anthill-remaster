# What the drawing reads of the simulation

The draw list's native part (`native/src/draw_*`, class `DrawCore`) reads the GDScript `Simulator` in one place:
`native/src/draw_sim.cpp` (`draw_sim.h`: `SimKeys`, `EntityView`, `SimLists`, `ResDef`, `CreepDefView`, `TrailView`,
the `sim_*` readers). Moving to the native simulation changes that file only: fill those views from the native
simulation's own data. No other `draw_*` file reads a simulation Dictionary.

Cost today: the reads are `Dictionary.get` calls through the GDExtension interface (about 0.1-0.2 ms per update at
level 1's busiest point, most of `update_objects`). A native simulation handing plain structs to the adapter removes
nearly all of it.

"Every update" means once per 60 Hz update (`Visualizer.build`); "when made" means the update an object is first
drawn (EntityAdded).

## DrawCore.update_objects (draw_sim.cpp)

| Read | Fields | How often |
|---|---|---|
| `Simulator` | `hive`, `resources`, `creeps`, `effects`, `projectiles`, `new_projectiles`, `game.resources` | every update |
| hive (Dictionary) | `alive` (default true), `id`, `pos`, `rot`, `hp`, `maxhp`, `radius` | every update |
| resource | `alive` (default true), `kind`, `id`, `pos`, `rot`, `hp`, `maxhp`, `radius` | every update |
| `game.resources[kind]` | `Sprite` (every update), `SpritePlayOnce`, `SpriteFixedRotation` (when made) | |
| creep | `alive` (default true), `zombie` (default false), `carrying` (default 0), `id`, `pos`, `rot`, `hp`, `maxhp`, `radius`, `def`, `sprite` (default 0), `f20` (default 0), `anim_speed` (default 1), `anim` (default "idle") | every update (`anim` after the "done" trigger) |
| creep | `type` | when made |
| creep `def` | `Sprite`, `Sprites`, `DrawGroup`, `HeightPriority` | when its object is made or its definition / sprite variant changes |
| creep `def` | `HeightPriority` of a creep carrying a resource | every update |
| creep `def` | `SpriteScale` | when the creep's definition changes |
| creep `def` | `Owner` (the player's ants have no health bar) | every update, creeps with `maxhp` > 0 |
| effect | `alive`, `id`, `name`, `pos`, `rot` (default 0), `scale`, `time`, `left` | every update |
| effect | `group`, `behavior` | when made |
| projectile | `zombie`, `id`, `pos`, `rot`, `aim`, `pd` | every update |
| projectile `pd` | `sprite`, `i0c` (every update), `kind` (when made) | |
| `trail_sim.creep_trails` | per trail `main` (its spline: `table`'s last length), `gone`, `retracting`, `shown`, `id`, `kind` | every update |

The spline's points (`Spline2D.get_point`) are read through `Visualizer._nat_trail_parts` when a trail's shown length
changes.

## What the drawing writes back

- an effect whose sprite played out: `finished = true` (`sim_effect_finish`);
- a creep whose clip played out: `CreepSim.trigger_animation(creep, "done")` (through `Visualizer._nat_trigger_done`).

The menus (`DrawMenu`, `native/src/draw_menu.cpp`), labels (`DrawCore.label_at`) and `ui_top`
(`DrawCore.sprite_age`) read no simulation data: GDScript passes them the texts, item states and ages.

## Still read by GDScript (game/draw/visualizer.gd)

`frame_time`, `current_dt`, `all_waves_done()` (the clocks' time, every update); `trail_sim` (`build_trail`,
`bt_state`, `bt_spline`, `bt_reach`, `end_point()`: the build trail, every update); `floaters`, `interfaces`,
`tutorial`, `spawns`, `food`, `score`, `owned`, `events`, `hive_warnings`, `food_generators`, `generator_ticks`,
`unit_enabled()`, `won`, `hive_destroyed_update`, `update_count`, `game.creeps[kind].Cost` (the menus, toolbar and
banners, every update); `creeps` (`alive`, `zombie`, `id`, `pos`, `def.WarningPointer`: the edge pointers, every
update).
