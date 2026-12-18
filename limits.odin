package nengine

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

// A game's colour limits: how many bits a pixel holds and how many bits of
// colour a slot may show. They are data, in one small file at the root of the
// game's assets folder, so that the engine, the tools (nart) and the drawing
// helpers all read the same numbers. The file holds the game's colour
// settings, the limits first:
//
//     # nengine limits
//     pixel_limit 4              # bits a pixel holds: 4 is 16 slots, 5 is 32, 6 is 64
//     palette_limit 6            # bits of colour a slot shows: 6 is the EGA card's 64
//     default_palette default    # the palette a screen that names none is shown in
//
// The pixel limit is how many slots a picture may use and how many a
// `.palette` gives: 4, 5 or 6 bits, so 16, 32 or 64. The palette limit is the
// colours a slot may be, in bits in all (not a channel): 6 bits is the card's
// sixty-four, two a channel (ega_colour), and the only one built; any other
// is read, checked and refused, so a later game can add one. `default_palette`
// is optional: without it the game's `default.palette` if it has one, else
// the card's own (palette_default); a name with no palette file of the game
// fails the load (palette_names_check).
//
// A game with no file is 4-6 with the default rule, which is how every game
// before the file was drawn. Comments (`#`) and blank lines are free; any
// other line is a load error, with the line.
Limits :: struct {
	pixel:           int, // bits a pixel holds; 0 is PIXEL_LIMIT_DEFAULT
	palette:         int, // bits of colour a slot shows; 0 is PALETTE_LIMIT_DEFAULT
	default_palette: string, // a palette's name, owned; "" for the rule
	default_line:    int, // the line default_palette is on, for its fault
	found:           bool, // read from a file (read_game_limits); false is the defaults
	path:            string, // that file, owned; "" for none
}

// The file's name, in the root of the game's assets folder.
LIMITS_FILE :: "game.limits"

PIXEL_LIMIT_DEFAULT :: 4
PALETTE_LIMIT_DEFAULT :: 6

// The pixel limits a game may have: 4, 5 or 6 bits (16, 32 or 64 slots). The
// canvas tells 64 slots apart (SLOT_KEYS), so more is not possible, and fewer
// than the card's own sixteen is not wanted.
PIXEL_LIMIT_MIN :: 4
PIXEL_LIMIT_MAX :: 6

// The one palette limit built: the EGA card's six bits (ega_colour).
PALETTE_LIMIT_BUILT :: 6

limits_destroy :: proc(l: ^Limits) {
	delete(l.default_palette)
	delete(l.path)
	l^ = {}
}

// The fault of a `default_palette` that names no palette of the game, with
// the file and its line; "" when it names one, or none. `has` says whether
// the game has a palette of a name. The engine (palette_names_check) and the
// tools say the same words.
limits_default_missing :: proc(l: Limits, has: proc(name: string, data: rawptr) -> bool, data: rawptr) -> string {
	if l.default_palette == "" || has(l.default_palette, data) do return ""
	file := l.path if l.path != "" else LIMITS_FILE
	return fmt.tprintf("%v: line %v: default_palette %v: there is no %v.palette", file, l.default_line, l.default_palette, l.default_palette)
}

// How many slots a game's pictures and palettes have: 2 to the pixel limit.
limits_slots :: proc(l: Limits) -> int {
	bits := l.pixel if l.pixel > 0 else PIXEL_LIMIT_DEFAULT
	return 1 << uint(clamp(bits, PIXEL_LIMIT_MIN, PIXEL_LIMIT_MAX))
}

// `4-6`: the pixel limit, then the palette limit, as the game is described.
limits_text :: proc(l: Limits) -> string {
	return fmt.tprintf("%v-%v", l.pixel if l.pixel > 0 else PIXEL_LIMIT_DEFAULT, l.palette if l.palette > 0 else PALETTE_LIMIT_DEFAULT)
}

// A limits file's text. On failure, `problem` (temp memory) is `line N:
// what`, and nothing is left to free.
parse_limits_file :: proc(text: string) -> (l: Limits, problem: string, ok: bool) {
	given: [3]int // the line pixel_limit, palette_limit and default_palette were on
	NAMES :: [3]string{"pixel_limit", "palette_limit", "default_palette"}
	// A line at fault is named; a missing line is no line (0).
	fail :: proc(l: ^Limits, line: int, what: string) -> (Limits, string, bool) {
		limits_destroy(l)
		if line == 0 do return {}, strings.clone(what, context.temp_allocator), false
		return {}, fmt.tprintf("line %v: %v", line, what), false
	}
	rest := text
	n := 0
	for raw in strings.split_lines_iterator(&rest) {
		n += 1
		line := strings.trim_space(raw)
		if hash := strings.index_byte(line, '#'); hash >= 0 do line = strings.trim_space(line[:hash])
		if line == "" do continue
		words := strings.fields(line, context.temp_allocator)
		which := -1
		for name, i in NAMES do if words[0] == name do which = i
		if which < 0 do return fail(&l, n, fmt.tprintf("%q is not a limits line (pixel_limit, palette_limit, default_palette)", words[0]))
		if len(words) != 2 do return fail(&l, n, fmt.tprintf("a %v line is `%v <%v>`", words[0], words[0], "name" if which == 2 else "bits"))
		if given[which] != 0 do return fail(&l, n, fmt.tprintf("%v again (first on line %v)", words[0], given[which]))
		given[which] = n
		if which == 2 {
			l.default_palette = strings.clone(words[1])
			l.default_line = n
			continue
		}
		// Digits only, as the drawing helpers read it: no sign, no `_`.
		digits := len(words[1]) > 0
		for ch in words[1] do if ch < '0' || ch > '9' do digits = false
		bits, read := strconv.parse_int(words[1], 10)
		if !digits || !read do return fail(&l, n, fmt.tprintf("%v %v: not a number of bits", words[0], words[1]))
		if which == 0 {
			if bits < PIXEL_LIMIT_MIN || bits > PIXEL_LIMIT_MAX {
				return fail(&l, n, fmt.tprintf("pixel_limit %v: a pixel holds 4, 5 or 6 bits (16, 32 or 64 slots)", bits))
			}
			l.pixel = bits
		} else {
			if bits != PALETTE_LIMIT_BUILT {
				return fail(&l, n, fmt.tprintf("palette_limit %v: not built yet; the engine has only 6 (the EGA card's 64 colours)", bits))
			}
			l.palette = bits
		}
	}
	if given[0] == 0 do return fail(&l, 0, "no `pixel_limit <bits>` line")
	if given[1] == 0 do return fail(&l, 0, "no `palette_limit <bits>` line")
	return l, "", true
}

// The limits file of the game whose assets folder is `dir`. No file: the
// defaults (4-6, the default rule), `found` false and ok. A file that does not
// read: ok false, and `problem` (temp memory) is `<path>: line N: what`.
read_game_limits :: proc(dir: string) -> (l: Limits, problem: string, found, ok: bool) {
	path := fmt.tprintf("%v/%v", dir, LIMITS_FILE)
	if !os.exists(path) do return {}, "", false, true
	text, read := read_data_file(path)
	if !read do return {}, fmt.tprintf("%v: could not read it", path), true, false
	got, why, parsed := parse_limits_file(text)
	if !parsed do return {}, fmt.tprintf("%v: %v", path, why), true, false
	got.found = true
	got.path = strings.clone(path)
	return got, "", true, true
}
