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
// Or a slot for each light as well, each light's slot then its colour, for a
// role that takes the slot which holds its colour anyway in that light:
//
//     kept rule    day 6 20 sunset 4 4 night 1 1 sunrise 6 20
//
// In one light no two roles share a slot; a slot kept in one light is the
// palette's own in another. Every palette the game loads must show them
// (palette_kept_fault): a slot kept the same in every light at its colour,
// and the rest as one light's set. A palette a scene names for a light, or a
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

// One kept slot: which slot and the EGA colour it shows, in each light.
Kept :: struct {
	slot:   [Light]int,
	ega:    [Light]u8,
	varies: bool, // its colour is not the same in every light
	moves:  bool, // its slot is not the same in every light
	line:   int,  // its line in game.limits
}

// The role whose slot `slot` is in light `l`, if one is.
kept_role_at :: proc(lim: Limits, slot: int, l: Light) -> (Kept_Role, bool) {
	for k, role in lim.kept do if role in lim.kept_named && k.slot[l] == slot do return role, true
	return .Ink, false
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
	slot_of: [Light][PALETTE_SLOTS_MAX]int // the line a kept slot was given on in each light, for a second role in it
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
		if role not_in l.kept_named do continue
		for li in Light {
			if k.slot[li] < limits_slots(l) do continue
			return fail(&l, k.line, fmt.tprintf("kept %v %v: slot %v%v is past this game's %v (0-%v)", KEPT_WORDS[role], k.slot[li], k.slot[li], light_at(li) if k.moves else "", limits_slots(l), limits_slots(l) - 1))
		}
	}
	// No colour twice (20 Dec 2026): two kept slots never show one
	// colour in the same light, or every palette of that light repeats it.
	// Said on the later line.
	for a, ra in l.kept {
		if ra not_in l.kept_named do continue
		for b, rb in l.kept {
			if rb not_in l.kept_named || b.line <= a.line do continue
			for li in Light {
				if a.ega[li] != b.ega[li] do continue
				return fail(&l, b.line, fmt.tprintf("kept %v %v: EGA %v%v is the %v's too (line %v): a palette shows each colour once", KEPT_WORDS[rb], b.slot[li], b.ega[li], light_at(li) if a.varies || b.varies || a.moves || b.moves else "", KEPT_WORDS[ra], a.line))
			}
		}
	}
	return l, "", true
}

// " by day", " at night": a light after a colour.
light_at :: proc(l: Light) -> string {
	if l == .Day do return " by day"
	return fmt.tprintf(" at %v", light_word(l))
}

// The name of the game's default palette: the one its limits name
// (`default_palette`), else `default` (palette_default).
limits_default_name :: proc(l: Limits) -> string {
	return l.default_palette if l.default_palette != "" else "default"
}

// `p` (the file `file`, with its `lines`) given light `l`'s kept colours
// (palette_set_kept), and the first colour it then shows twice: "" or
// "<file>, with <l>'s kept slots set in: <fault>" (temp memory). The built
// check's words, and the tools' for a default or a base.
palette_set_in_fault :: proc(lim: Limits, p: Palette, size: int, lines: []int, file: string, l: Light) -> string {
	q := p
	palette_set_kept(&q, lim, l)
	if fault := palette_repeat_fault(lim, q, size, lines, l); fault != "" {
		return fmt.tprintf("%v, with %v's kept slots set in: %v", file, light_word(l), fault)
	}
	return ""
}

// A base palette, which every light's kept colours are set into (the
// default under a close-up, a card or a cut shot; a host's, a glance's or a
// peep's file shown in lights with no file of their own): the first light
// whose kept colours make it show one twice, and the fault
// (palette_set_in_fault); "" when it shows each colour once in all four.
palette_base_fault :: proc(lim: Limits, p: Palette, size: int, lines: []int, file: string) -> (fault: string, at: Light) {
	if lim.kept_named == {} do return "", .Day
	for l in Light {
		if f := palette_set_in_fault(lim, p, size, lines, file, l); f != "" do return f, l
	}
	return "", .Day
}

// A host's or a glance's file `p`, found for light `own`, as a ride's
// handover shows it with her room in light `room` (palette_with_kept): own's
// kept colours set in, then room's over them; the first colour it then
// shows twice, "" or the fault (temp memory). With slots that do not move
// room's set covers own's, and this is palette_set_in_fault for room.
palette_handover_fault :: proc(lim: Limits, p: Palette, size: int, lines: []int, file: string, own, room: Light) -> string {
	if !kept_moves(lim) do return palette_set_in_fault(lim, p, size, lines, file, room)
	q := p
	palette_set_kept(&q, lim, own)
	palette_set_kept(&q, lim, room)
	if fault := palette_repeat_fault(lim, q, size, lines, room); fault != "" {
		return fmt.tprintf("%v, with %v's kept slots set in and %v's over them: %v", file, light_word(own), light_word(room), fault)
	}
	return ""
}

// The light whose kept set palette `p` shows (kept_lights): `prefer` when it
// is one of them, else the first, else `prefer`. What the boxes over a
// screen are drawn for (comic_kept, kept_light_now), and the slots a blend
// copies (palette_with_kept).
kept_light_of :: proc(lim: Limits, p: Palette, prefer: Light) -> Light {
	lights := kept_lights(lim, p)
	if prefer in lights do return prefer
	for l in lights do return l
	return prefer
}

// The colours a base palette may not show outside the kept slots: every
// colour a kept slot shows in some light, in EGA order (temp memory).
kept_colours :: proc(lim: Limits) -> []u8 {
	seen: [64]bool
	for k, role in lim.kept {
		if role not_in lim.kept_named do continue
		for l in Light do seen[k.ega[l] & 63] = true
	}
	out := make([dynamic]u8, context.temp_allocator)
	for on, c in seen do if on do append(&out, u8(c))
	return out[:]
}

// Whether some kept role takes a slot of its own in each light (a game whose
// boxes use the colours its pictures hold anyway: `kept <role> day <slot>
// <EGA> ...`).
kept_moves :: proc(lim: Limits) -> bool {
	for k, role in lim.kept do if role in lim.kept_named && k.moves do return true
	return false
}

// Where a base palette may show each kept colour (kept_colours): in the one
// slot that keeps it, in every light that keeps it, else (-1) in none, since
// the light that keeps it elsewhere would show it twice. In EGA order (temp
// memory).
kept_colour_slots :: proc(lim: Limits) -> [][2]int {
	at: [64]int
	for &v in at do v = -2 // not kept
	for k, role in lim.kept {
		if role not_in lim.kept_named do continue
		for l in Light {
			c := k.ega[l] & 63
			if at[c] == -2 do at[c] = k.slot[l]
			else if at[c] != k.slot[l] do at[c] = -1
		}
	}
	out := make([dynamic][2]int, context.temp_allocator)
	for v, c in at do if v != -2 do append(&out, [2]int{c, v})
	return out[:]
}

// No colour twice in a palette (20 Dec 2026): a palette shows as many
// different colours as it has slots. The first repeat in `p`'s first `size`
// slots, or "" (temp memory): `slot J is EGA X, as slot I is (line A)`; or,
// when one of the two is a kept slot, `slot J is EGA X, which game.limits
// keeps in slot I for the boxes' <role> at <light> (its line M)`; then `: a
// palette shows each colour once`. The slot named first is the one to
// change (the one not kept). `lines`, when given, is the file's line for each
// slot (Named_Palette.lines), and the fault starts `line N: `. `light`: the
// light whose kept colours `p` carries, for a palette built with
// palette_set_kept; without it, the lights the kept colour is shown in.
palette_repeat_fault :: proc(l: Limits, p: Palette, size: int, lines: []int = nil, light: Maybe(Light) = nil) -> string {
	n := clamp(size, 0, PALETTE_SLOTS_MAX)
	// With a light, the role kept in the slot in that light. Without, a role
	// whose slot is the same in every light; or one that moves, where the
	// slot is its own and shows its colour (`x`) in some light.
	kept_role :: proc(l: Limits, slot: int, x: u8, light: Maybe(Light)) -> (Kept_Role, bool) {
		if li, one := light.?; one do return kept_role_at(l, slot, li)
		for k, role in l.kept {
			if role not_in l.kept_named do continue
			if !k.moves && k.slot[.Day] == slot do return role, true
			if !k.moves do continue
			for li in Light do if k.slot[li] == slot && k.ega[li] == x do return role, true
		}
		return .Ink, false
	}
	line_of :: proc(lines: []int, slot: int) -> int {
		return lines[slot] if slot < len(lines) else 0
	}
	for j in 1 ..< n {
		for i in 0 ..< j {
			x := p[j] & 63
			if p[i] & 63 != x do continue
			role_i, kept_i := kept_role(l, i, x, light)
			role_j, kept_j := kept_role(l, j, x, light)
			change, other, role, kept := j, i, role_i, kept_i
			if kept_j && !kept_i do change, other, role, kept = i, j, role_j, true
			at := ""
			if ln := line_of(lines, change); ln > 0 do at = fmt.tprintf("line %v: ", ln)
			if kept {
				k := l.kept[role]
				when_light := ""
				if k.varies || k.moves {
					if li, one := light.?; one {
						when_light = light_at(li)
					} else {
						b := strings.builder_make(context.temp_allocator)
						for each in Light {
							if k.ega[each] != x || k.slot[each] != other do continue
							strings.write_string(&b, " and" if strings.builder_len(b) > 0 else "")
							strings.write_string(&b, light_at(each))
						}
						when_light = strings.to_string(b)
					}
				}
				return fmt.tprintf("%vslot %v is EGA %v, which game.limits keeps in slot %v for the boxes' %v%v (its line %v): a palette shows each colour once",
					at, change, x, other, KEPT_WORDS[role], when_light, k.line)
			}
			first := ""
			if ln := line_of(lines, other); ln > 0 do first = fmt.tprintf(" (line %v)", ln)
			return fmt.tprintf("%vslot %v is EGA %v, as slot %v is%v: a palette shows each colour once", at, change, x, other, first)
		}
	}
	return ""
}

// One `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset
// <EGA> night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset
// <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>` line into `l`; ""
// when it reads, else what is wrong (the caller adds the line).
@(private = "file")
parse_kept_line :: proc(l: ^Limits, words: []string, n: int, slot_of: ^[Light][PALETTE_SLOTS_MAX]int) -> string {
	USAGE :: "a kept line is `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset <EGA> night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>`"
	by_light := false // the third word a light: a slot for each light
	if len(words) > 2 do _, by_light = light_from_word(words[2])
	if len(words) != 4 && len(words) != 11 && len(words) != 14 do return USAGE
	if (len(words) == 14) != by_light do return USAGE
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
	slot_word :: proc(role, word: string) -> (int, string) {
		slot, slot_ok := number(word, PALETTE_SLOTS_MAX - 1)
		if !slot_ok do return 0, fmt.tprintf("kept %v %v: not a slot (0-%v)", role, word, PALETTE_SLOTS_MAX - 1)
		return slot, ""
	}
	k := Kept{line = n}
	if by_light {
		seen: bit_set[Light]
		for i := 2; i < 14; i += 3 {
			li, ok := light_from_word(words[i])
			if !ok do return fmt.tprintf("kept %v: %q is not a light (day, sunset, night, sunrise); %v", words[1], words[i], USAGE)
			if li in seen do return fmt.tprintf("kept %v: %v twice", words[1], light_word(li))
			seen += {li}
			slot, why := slot_word(words[1], words[i + 1])
			if why != "" do return why
			ega, ega_ok := number(words[i + 2], 63)
			if !ega_ok do return fmt.tprintf("kept %v: %q is not an EGA colour (0-63)", words[1], words[i + 2])
			k.slot[li], k.ega[li] = slot, u8(ega)
		}
	} else {
		slot, why := slot_word(words[1], words[2])
		if why != "" do return why
		for li in Light do k.slot[li] = slot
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
		}
	}
	for li in Light {
		if k.ega[li] != k.ega[.Day] do k.varies = true
		if k.slot[li] != k.slot[.Day] do k.moves = true
	}
	// In one light, one role a slot. Said once for a role whose slot is the
	// same in every light, as it always was.
	for li in Light {
		if at := slot_of[li][k.slot[li]]; at != 0 {
			if !k.moves do return fmt.tprintf("kept %v %v: slot %v is kept already (line %v)", words[1], k.slot[li], k.slot[li], at)
			return fmt.tprintf("kept %v: slot %v%v is kept already (line %v)", words[1], k.slot[li], light_at(li), at)
		}
	}
	for li in Light do slot_of[li][k.slot[li]] = n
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
	for k, role in lim.kept do if role in lim.kept_named do p[k.slot[l]] = k.ega[l]
}

// The lights whose kept colours palette `p` shows, every kept slot at once:
// all four for a game that keeps none, and none when a slot kept the same in
// every light is wrong.
kept_lights :: proc(l: Limits, p: Palette) -> (lights: bit_set[Light]) {
	lights = {.Day, .Sunset, .Night, .Sunrise}
	for k, role in l.kept {
		if role not_in l.kept_named do continue
		for li in Light do if p[k.slot[li]] & 63 != k.ega[li] do lights -= {li}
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
		s := k.slot[.Day]
		if role not_in l.kept_named || k.varies || k.moves || p[s] & 63 == k.ega[.Day] do continue
		return fmt.tprintf("%vslot %v is EGA %v; %v keeps slot %v for the boxes' %v as EGA %v (its line %v)",
			at(lines, s), s, p[s] & 63, file, s, KEPT_WORDS[role], k.ega[.Day], k.line)
	}
	if li, one := light.?; one {
		for k, role in l.kept {
			s := k.slot[li]
			if role not_in l.kept_named || !(k.varies || k.moves) || p[s] & 63 == k.ega[li] do continue
			return fmt.tprintf("%vslot %v is EGA %v; %v keeps slot %v for the boxes' %v as EGA %v at %v (its line %v)",
				at(lines, s), s, p[s] & 63, file, s, KEPT_WORDS[role], k.ega[li], light_word(li), k.line)
		}
		return ""
	}
	if kept_lights(l, p) != {} do return ""
	// The slots that change with the light are no one light's set. A role
	// whose slot moves is said in each of its slots.
	b := strings.builder_make(context.temp_allocator)
	first := -1
	for k, role in l.kept {
		if role not_in l.kept_named || !(k.varies || k.moves) do continue
		if first < 0 do first = k.slot[.Day]
		else do strings.write_string(&b, ", ")
		if !k.moves {
			fmt.sbprintf(&b, "slot %v (%v) is EGA %v", k.slot[.Day], KEPT_WORDS[role], p[k.slot[.Day]] & 63)
			continue
		}
		slots, egas := strings.builder_make(context.temp_allocator), strings.builder_make(context.temp_allocator)
		said: [PALETTE_SLOTS_MAX]bool
		for li in Light {
			if said[k.slot[li]] do continue
			said[k.slot[li]] = true
			if strings.builder_len(slots) > 0 {
				strings.write_string(&slots, ", ")
				strings.write_string(&egas, ", ")
			}
			fmt.sbprintf(&slots, "%v", k.slot[li])
			fmt.sbprintf(&egas, "%v", p[k.slot[li]] & 63)
		}
		fmt.sbprintf(&b, "slots %v (%v) are EGA %v", strings.to_string(slots), KEPT_WORDS[role], strings.to_string(egas))
	}
	sets := strings.builder_make(context.temp_allocator)
	for li in Light {
		if li != .Day do strings.write_string(&sets, "; ")
		strings.write_string(&sets, light_word(li))
		for k, role in l.kept {
			if role not_in l.kept_named || !(k.varies || k.moves) do continue
			if k.moves do fmt.sbprintf(&sets, " %v=%v", k.slot[li], k.ega[li])
			else do fmt.sbprintf(&sets, " %v", k.ega[li])
		}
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

// Gives every slot of `p` (its first `size`) that is not kept and shows a
// kept slot's colour a colour of its own: the unused EGA colour nearest it
// (by red, green and blue, the lowest number on a tie). Returns the slots
// changed, each with the colour it had (temp memory). For a tool that seeds
// a palette with the kept colours of `light` (`nart palette new --light`),
// where a light's rule or caption lands on a colour another slot already
// shows (night's rule, EGA 1, on the card's blue). `also`: lights whose kept
// colours the slots avoid too, outside the slot each keeps it in, for a
// palette any light's kept slots may be set into (a host's, a peep's, the
// default: palette_set_kept). The slots kept in `light` never move. A
// repeat between two slots that are not kept is left for
// palette_repeat_fault.
palette_unrepeat :: proc(p: ^Palette, l: Limits, size: int, light: Light, also: bit_set[Light] = {}) -> (changed: [dynamic][2]int) {
	changed = make([dynamic][2]int, context.temp_allocator)
	n := clamp(size, 0, PALETTE_SLOTS_MAX)
	kept: [PALETTE_SLOTS_MAX]bool
	by_kept, used: [64]bool
	// elsewhere[c]: the slot a light in `also` keeps colour c in, which is
	// the only slot that may show it (-1: two lights keep it in two slots).
	elsewhere: [64]int
	for &v in elsewhere do v = -2
	for k, role in l.kept {
		if role not_in l.kept_named do continue
		if k.slot[light] < n do kept[k.slot[light]] = true
		for li in also {
			c := k.ega[li] & 63
			used[c] = true
			if elsewhere[c] == -2 do elsewhere[c] = k.slot[li]
			else if elsewhere[c] != k.slot[li] do elsewhere[c] = -1
		}
	}
	for i in 0 ..< n {
		used[p[i] & 63] = true
		if kept[i] do by_kept[p[i] & 63] = true
	}
	for i in 0 ..< n {
		c := p[i] & 63
		if kept[i] || !(by_kept[c] || (elsewhere[c] != -2 && elsewhere[c] != i)) do continue
		want := ega_colour(c)
		best, best_d := -1, max(int)
		for e in 0 ..< 64 {
			if used[e] do continue
			got := ega_colour(u8(e))
			dr, dg, db := int(want.r) - int(got.r), int(want.g) - int(got.g), int(want.b) - int(got.b)
			if d := dr * dr + dg * dg + db * db; d < best_d do best, best_d = e, d
		}
		if best < 0 do continue // every colour in use: cannot happen with 64 colours and at most 64 slots
		append(&changed, [2]int{i, int(c)})
		p[i] = u8(best)
		used[best] = true
	}
	return
}
