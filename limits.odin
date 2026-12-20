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
//
// **Kept slots** (optional): the slots every palette of the game keeps for
// its text boxes, so the words read the same on every screen (look.odin,
// comic_kept). One line a role, the slot, and the EGA colour it shows, the
// same in every light or one for each:
//
//     kept ink     0  0                                  # the words, the lines, the shadows
//     kept paper   3  55                                 # the boxes' paper
//     kept quiet   8  56                                 # stage directions, keys, what cannot be picked
//     kept rule    5  day 20 sunset 4 night 1 sunrise 20 # names and the rule inside a box
//     kept caption 14 day 62 sunset 46 night 59 sunrise 62 # narration and what is picked
//
// Every palette the game loads must show them (palette_kept_fault): a slot
// kept the same in every light at its colour, and the slots that change with
// the light as one light's set. A palette a scene names for a light, or a
// host's, a glance's or a peep's for a light, must carry that light's
// (palette_names_check). Which slots a game keeps is its own choice: these
// are an example. A game that keeps none is checked for nothing.
Limits :: struct {
	pixel:           int, // bits a pixel holds; 0 is PIXEL_LIMIT_DEFAULT
	palette:         int, // bits of colour a slot shows; 0 is PALETTE_LIMIT_DEFAULT
	default_palette: string, // a palette's name, owned; "" for the rule
	default_line:    int, // the line default_palette is on, for its fault
	found:           bool, // read from a file (read_game_limits); false is the defaults
	path:            string, // that file, owned; "" for none
	kept:            [Kept_Role]Kept, // the kept slots, by role; only those in kept_named count
	kept_named:      bit_set[Kept_Role],
}

// What a kept slot is for: the boxes draw by these roles (comic_kept).
Kept_Role :: enum u8 {
	Ink,     // the words, every outline and shadow
	Paper,   // the paper of a balloon, a panel, a row
	Quiet,   // the second voice: stage directions, keys, foot lines, what cannot be picked
	Rule,    // a name, the rule inside a box's edge
	Caption, // narration's paper, and whatever is picked
}

KEPT_WORDS := [Kept_Role]string {
	.Ink     = "ink",
	.Paper   = "paper",
	.Quiet   = "quiet",
	.Rule    = "rule",
	.Caption = "caption",
}

// One kept slot: which slot, and the EGA colour it shows in each light.
Kept :: struct {
	slot:   int,
	ega:    [Light]u8,
	varies: bool, // its colour is not the same in every light
	line:   int,  // its line in game.limits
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
	slot_of: [PALETTE_SLOTS_MAX]int // the line a kept slot was given on, for a second role in it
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
		if words[0] == "kept" {
			if why := parse_kept_line(&l, words, n, &slot_of); why != "" do return fail(&l, n, why)
			continue
		}
		which := -1
		for name, i in NAMES do if words[0] == name do which = i
		if which < 0 do return fail(&l, n, fmt.tprintf("%q is not a limits line (pixel_limit, palette_limit, default_palette, kept)", words[0]))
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
	for k, role in l.kept {
		if role not_in l.kept_named || k.slot < limits_slots(l) do continue
		return fail(&l, k.line, fmt.tprintf("kept %v %v: slot %v is past this game's %v (0-%v)", KEPT_WORDS[role], k.slot, k.slot, limits_slots(l), limits_slots(l) - 1))
	}
	return l, "", true
}

// One `kept <role> <slot> <EGA>` or `kept <role> <slot> day <EGA> sunset
// <EGA> night <EGA> sunrise <EGA>` line into `l`; "" when it reads, else
// what is wrong (the caller adds the line).
@(private = "file")
parse_kept_line :: proc(l: ^Limits, words: []string, n: int, slot_of: ^[PALETTE_SLOTS_MAX]int) -> string {
	USAGE :: "a kept line is `kept <role> <slot> <EGA>` or `kept <role> <slot> day <EGA> sunset <EGA> night <EGA> sunrise <EGA>`"
	if len(words) != 4 && len(words) != 11 do return USAGE
	role := Kept_Role.Ink
	known := false
	for word, r in KEPT_WORDS do if words[1] == word do role, known = r, true
	if !known do return fmt.tprintf("kept %v: not a role (ink, paper, quiet, rule, caption)", words[1])
	if role in l.kept_named do return fmt.tprintf("kept %v again (first on line %v)", words[1], l.kept[role].line)
	number :: proc(word: string, top: int) -> (int, bool) {
		if word == "" do return 0, false
		for ch in word do if ch < '0' || ch > '9' do return 0, false
		v, ok := strconv.parse_int(word, 10)
		return v, ok && v <= top
	}
	k := Kept{line = n}
	slot, slot_ok := number(words[2], PALETTE_SLOTS_MAX - 1)
	if !slot_ok do return fmt.tprintf("kept %v %v: not a slot (0-%v)", words[1], words[2], PALETTE_SLOTS_MAX - 1)
	if slot_of[slot] != 0 do return fmt.tprintf("kept %v %v: slot %v is kept already (line %v)", words[1], slot, slot, slot_of[slot])
	k.slot = slot
	if len(words) == 4 {
		ega, ok := number(words[3], 63)
		if !ok do return fmt.tprintf("kept %v: %q is not an EGA colour (0-63)", words[1], words[3])
		for li in Light do k.ega[li] = u8(ega)
	} else {
		seen: bit_set[Light]
		for i := 3; i < 11; i += 2 {
			li, ok := light_from_word(words[i])
			if !ok do return fmt.tprintf("kept %v: %q is not a light (day, sunset, night, sunrise); %v", words[1], words[i], USAGE)
			if li in seen do return fmt.tprintf("kept %v: %v twice", words[1], light_word(li))
			seen += {li}
			ega, ega_ok := number(words[i + 1], 63)
			if !ega_ok do return fmt.tprintf("kept %v: %q is not an EGA colour (0-63)", words[1], words[i + 1])
			k.ega[li] = u8(ega)
		}
		for li in Light do if k.ega[li] != k.ega[.Day] do k.varies = true
	}
	slot_of[slot] = n
	l.kept[role] = k
	l.kept_named += {role}
	return ""
}

// What a game that keeps some of the five roles but not all is told once at
// load: the comic in the kept slots (comic_kept) needs all five, and the
// boxes stay in their theme. "" when it keeps none or all.
limits_kept_partial :: proc(l: Limits) -> string {
	if l.kept_named == {} || l.kept_named == {.Ink, .Paper, .Quiet, .Rule, .Caption} do return ""
	b := strings.builder_make(context.temp_allocator)
	n := 0
	for role in Kept_Role do if role not_in l.kept_named do n += 1
	i := 0
	for role in Kept_Role {
		if role in l.kept_named do continue
		if i > 0 do strings.write_string(&b, " or " if i == n - 1 else ", ")
		strings.write_string(&b, KEPT_WORDS[role])
		i += 1
	}
	return fmt.tprintf("kept: no %v line; the boxes stay in their theme (the comic in the kept slots needs all five roles)", strings.to_string(b))
}

// Gives `p` the game's kept colours of light `l`, in their slots: a new
// palette starts right (nart palette new), and a host's palette shows the
// hour's pair (host_palette).
palette_set_kept :: proc(p: ^Palette, lim: Limits, l: Light) {
	for k, role in lim.kept do if role in lim.kept_named do p[k.slot] = k.ega[l]
}

// The lights whose kept colours palette `p` shows, every kept slot at once:
// all four for a game that keeps none, and none when a slot kept the same in
// every light is wrong.
kept_lights :: proc(l: Limits, p: Palette) -> (lights: bit_set[Light]) {
	lights = {.Day, .Sunset, .Night, .Sunrise}
	for k, role in l.kept {
		if role not_in l.kept_named do continue
		for li in Light do if p[k.slot] & 63 != k.ega[li] do lights -= {li}
	}
	return
}

// What is wrong with palette `p` against the game's kept slots, or "" (temp
// memory): `slot S is EGA X; game.limits keeps slot S for the boxes' <role>
// as EGA Y (its line M)`. With `light`, the kept colours of that light (a
// room's palette for a light, a host's); without, any one light's. `lines`,
// when given, is the palette file's line for each slot (Named_Palette.lines),
// and the fault starts `line N: `.
palette_kept_fault :: proc(l: Limits, p: Palette, lines: []int = nil, light: Maybe(Light) = nil) -> string {
	if l.kept_named == {} do return ""
	at :: proc(lines: []int, slot: int) -> string {
		if slot < len(lines) && lines[slot] > 0 do return fmt.tprintf("line %v: ", lines[slot])
		return ""
	}
	file := "game.limits"
	// A slot the same in every light, first: it has one answer.
	for k, role in l.kept {
		if role not_in l.kept_named || k.varies || p[k.slot] & 63 == k.ega[.Day] do continue
		return fmt.tprintf("%vslot %v is EGA %v; %v keeps slot %v for the boxes' %v as EGA %v (its line %v)",
			at(lines, k.slot), k.slot, p[k.slot] & 63, file, k.slot, KEPT_WORDS[role], k.ega[.Day], k.line)
	}
	if li, one := light.?; one {
		for k, role in l.kept {
			if role not_in l.kept_named || !k.varies || p[k.slot] & 63 == k.ega[li] do continue
			return fmt.tprintf("%vslot %v is EGA %v; %v keeps slot %v for the boxes' %v as EGA %v at %v (its line %v)",
				at(lines, k.slot), k.slot, p[k.slot] & 63, file, k.slot, KEPT_WORDS[role], k.ega[li], light_word(li), k.line)
		}
		return ""
	}
	if kept_lights(l, p) != {} do return ""
	// The slots that change with the light are no one light's set.
	b := strings.builder_make(context.temp_allocator)
	first := -1
	for k, role in l.kept {
		if role not_in l.kept_named || !k.varies do continue
		if first < 0 do first = k.slot
		else do strings.write_string(&b, ", ")
		fmt.sbprintf(&b, "slot %v (%v) is EGA %v", k.slot, KEPT_WORDS[role], p[k.slot] & 63)
	}
	sets := strings.builder_make(context.temp_allocator)
	for li in Light {
		if li != .Day do strings.write_string(&sets, "; ")
		strings.write_string(&sets, light_word(li))
		for k, role in l.kept do if role in l.kept_named && k.varies do fmt.sbprintf(&sets, " %v", k.ega[li])
	}
	return fmt.tprintf("%v%v: %v keeps them as one light's set (%v)", at(lines, first), strings.to_string(b), file, strings.to_string(sets))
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
