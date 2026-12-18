# Decisions

When something was unclear, the option closest to the original was taken. Items marked "owner" wait
for the owner (see `PLAN.md`, open questions).

| Date | Topic | Decision |
|---|---|---|
| 2026-12-18 | Source APK | The SK Telecom build supplied by the owner (`original/anthill.apk`, SHA-256 `73591d46...db334611`). Its game data is the same format any store build would have; only the payment parts differ, and those are dropped. |
| 2026-12-18 | Originals | `original/` and `assets_original/` are read-only (files marked read-only by `tools/unpack.py`) and git-ignored with `build/`, so no game file enters the history. |
| 2026-12-18 | Engine | Godot 4.7.2 recommended, as for 9 Heroes (`RECON.md`, section 11). Owner to confirm. |
| 2026-12-18 | XML reading | The level files are not valid XML. The port reads them the way RapidXML (inside boost::property_tree) does: closing-tag names are not checked, missing spaces between attributes are accepted, comments and a BOM before the declaration are skipped, misspelled names (`Inteval`) are ignored just as the original ignores them. |
| 2026-12-18 | Time step | The original advances by the real frame time (`AnthillMainLoop::idle` -> `System::Update(delta)`). The port uses a fixed 1/60 s (the stage rate in every `.bin`), and the oracle is driven with the same step, so both can be compared step by step. |
| 2026-12-18 | Random numbers | The port reimplements `imf::Randomizer` (multiply-with-carry, float32 rounding exactly as the original). Already identical on 9,000 values (`tools/oracle/probe.py`). |
| 2026-12-18 | Oracle Python | Unicorn and Capstone are not installed for this project. Phase 1 runs the 9 Heroes tool environment in place (`9heroes/project/build/tools/venv`, read-only use, `-B` so nothing is written there). An own environment needs the owner's yes (open question 6). |
| 2026-12-18 | Tool code | Copied and adapted, not imported across projects: the oracle loader follows 9 Heroes' `tools/oracle/emu.py` (one library at address 0, VFP enabled, a guard that refuses calls stopped by Unicorn's step limit). |
| 2026-12-18 | Services | AdWhirl, Scoreloop, Localytics, Google Play and SKT billing, Game Center, Facebook, rate and "more games" are removed. The Scoreloop secret and billing key in `engine.cfg` are not copied into any project file. |
| 2026-12-18 | Look of new screens | Any screen the port adds (settings, saves, local scores) is built from the game's own art in `menus.bin`/`loader.bin` and its fonts, so it looks like part of the game. |
| 2026-12-18 | Music | Musepack cannot be played by Godot; convert once to Ogg Vorbis from the original files (owner, open question 7). |
