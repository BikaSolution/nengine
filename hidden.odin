package nengine

import "core:fmt"
import "core:os"
import rl "vendor:raylib"

// A hidden window (NENGINE_HIDDEN) is for tests and scripts: nobody can see
// it, so nothing should be left running in one. Two guards make sure:
//
// - It dies with whatever started it. A test runner killed half-way, a
//   timeout, a closed terminal: the hidden game goes too, instead of sitting
//   in memory with a window nobody will ever close.
// - It does not run for ever. Without --shot a scripted run would wait for a
//   player who is not there; hidden, it stops after the frames a shot would
//   take, and nothing hidden outlives HIDDEN_MAX_SECS.

// And it keeps its own time: the frames after a script are a fixed length
// (`frame_length`), so a picture does not depend on how busy the machine is.

// How long a frame of a hidden run is, in seconds, however long it took to
// draw: the step `!frames` takes too (script.odin).
HIDDEN_FRAME :: f32(1.0 / 60)

// The seconds frame `n` (from 0) of the loop moves the world on. For a window
// somebody is looking at, the time that really passed. `steady`, for a hidden
// run: none for the first, which shows the world as the script left it, and
// HIDDEN_FRAME for every one after. So `--at N` is the script's own moment and
// (N - 1)/60 s. By the real clock the second frame carried everything since
// the window opened, seconds of it and more on a busy machine.
frame_length :: proc(steady: bool, n: int, real: f32) -> f32 {
	if !steady do return real
	return 0 if n == 0 else HIDDEN_FRAME
}

// Whether the loop keeps the fixed clock above. Only a hidden run does, and
// not one that plays itself: anybody looking at a window gets the real time,
// or a slow machine would show them a slow game.
steady_clock :: proc(is_hidden, plays_itself: bool) -> bool {
	return is_hidden && !plays_itself
}

// The length of the frame being drawn, for what is drawn by the frame and not
// by the world's clock (the prompt's cursor). Set by run_game; 0 before it,
// so a picture a script draws itself moves nothing on.
@(private) frame_took: f32

// The longest a hidden run may last, whatever it is doing.
HIDDEN_MAX_SECS :: 600

hidden :: proc() -> bool {
	return os.get_env("NENGINE_HIDDEN", context.temp_allocator) != ""
}

// Called as the window opens. Does nothing for a visible window.
hidden_guard :: proc() {
	if !hidden() do return
	if !die_with_parent() {
		fmt.eprintln("nengine: hidden, and whoever started this is gone; stopping")
		os.exit(1)
	}
}

// True when a hidden run has gone on longer than anything hidden should.
hidden_overdue :: proc() -> bool {
	if !hidden() || rl.GetTime() < HIDDEN_MAX_SECS do return false
	fmt.eprintfln("nengine: hidden for %v seconds; stopping", HIDDEN_MAX_SECS)
	return true
}
