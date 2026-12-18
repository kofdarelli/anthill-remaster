## imf::TutorialSystem as the simulation sees it: the current step and its active flags (TutorialSystem+0x4c),
## which freeze the spawn system, block new trails, and so on.
##
## Port status: the step machine itself (steps, transitions on signals and timers, flag start/end times and
## the typed-out message that gates them) is not ported yet; the replay's command layer sets the step and the
## flags from the oracle's log.
class_name Tutorial
extends RefCounted

var step := ""
var flags: Array = []  # names of the active flags, in the original's order
var signals: Array = []  # signals sent this update (for the replay log)


func has_flag(name: String) -> bool:
	return flags.has(name)


func signal_event(s: String) -> void:
	signals.append(s)
