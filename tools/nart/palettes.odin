package main

import ne "../../"
import "../pixel"
import pal_ed "./palette"
import ui "../ui"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

// The palettes, from the command line (nengine's README, "Palettes"):
//
//   nart palette new <file> [from.palette] [--light <light>]
//                                            a palette: the card's own colours, or a copy,
//                                            with the game's kept slots (day's, or the light's)
//   nart palette check [--slots] <file>...   a .palette, a game.limits, or a picture's legends and header
//   nart palette check --kept <file>...      what a picture's kept slots show in each light (a report)
//   nart palette check --base|--host <file>  a palette held as a base, or as a host's or a glance's
//   nart palette sheet <scene> [out.png]     a room in each light, through each palette
//   nart convert [--dry] [--follow] <file>... a picture's RGBA legends to slots
//
// A picture holds slots (`pal X 6`); what a slot looks like is the screen's
// palette. Old pictures name their colours as RGBA (`pal X 170,85,0,255`),
// which the engine reads as the same slot; `convert` writes them as slots,
// changing nothing else in the file.
//
// Every command sizes what it reads and writes by the game's limits (its
// assets folder's `game.limits`: pixel.game_limits): a .palette gives
// exactly the game's slots, and a legend names one of them. A game whose
// limits file does not read is refused, with the file's line.

// The slot count of the game `path` belongs to, or the fault of its limits
// file (said by the caller, which stops).
game_slots_or_fault :: proc(path: string) -> (slots: int, problem: string) {
	l, why := pixel.game_limits(pixel.game_assets(path))
	return ne.limits_slots(l), why
}

// The same, as the limits themselves (`found` false: no file, 4-6 assumed).
game_limits_or_fault :: proc(path: string) -> (l: ne.Limits, problem: string) {
	return pixel.game_limits(pixel.game_assets(path))
}

palette_cmd :: proc(args: []string) -> bool {
	if len(args) < 2 do return ui.fail("palette: need new, check or sheet, and a file or a room")
	switch args[0] {
	case "new":   return palette_new(args[1:])
	case "check": return palette_check(args[1:])
	case "sheet": return palette_sheet(args[1:])
	}
	return ui.fail("palette: don't know %v (new, check, sheet)", args[0])
}

// --- new ---

palette_new :: proc(args_in: []string) -> bool {
	// `--light <light>`: the kept slots of that light (limits.odin, `kept`).
	args := make([dynamic]string, context.temp_allocator)
	light := ne.Light.Day
	lit := false // --light given: else the palette is a base, which any light's kept slots may be set into
	for i := 0; i < len(args_in); i += 1 {
		if args_in[i] == "--light" {
			if i + 1 >= len(args_in) do return ui.fail("palette new: --light needs day, sunset, night or sunrise")
			l, ok := ne.light_from_word(args_in[i + 1])
			if !ok do return ui.fail("palette new: --light %v: not a light (day, sunset, night, sunrise)", args_in[i + 1])
			light, lit = l, true
			i += 1
			continue
		}
		append(&args, args_in[i])
	}
	if len(args) == 0 do return ui.fail("palette new: need a .palette")
	path := args[0]
	if !strings.has_suffix(path, ".palette") do return ui.fail("palette new: %v is not a .palette", path)
	if os.exists(path) do return ui.fail("palette new: %v is there already", path)
	name := ui.base_name(path)
	limits, fault := game_limits_or_fault(path)
	if fault != "" do return ui.fail("palette new: %v", fault)
	slots := ne.limits_slots(limits)
	np: ne.Named_Palette
	defer ne.named_palette_destroy(&np)
	if len(args) > 1 {
		text, read := ne.read_data_file(args[1])
		if !read do return ui.fail("palette new: could not read %v", args[1])
		from, problem, ok := ne.parse_palette_file(text, ui.base_name(args[1]), slots)
		// A palette of a smaller game (game one's sixteen into a game of 32)
		// comes over whole, and the slots past it take the card's own
		// colours (CARD_ORDER). A bigger one into a smaller game is refused.
		carried := 0
		if !ok {
			if own := ne.palette_file_size(text); own < slots {
				small, _, small_ok := ne.parse_palette_file(text, ui.base_name(args[1]), own)
				if small_ok {
					from, ok, carried = small, true, own
					// The card's own in its order, each colour not shown already
					// (no colour twice: the sixteen may have moved one there).
					shown: [64]bool
					for i in 0 ..< own do shown[from.palette[i] & 63] = true
					// From the card's slot `own` on, then round from its start.
					next := 0
					for i in own ..< slots {
						for next < len(ne.CARD_ORDER) && shown[ne.CARD_ORDER[(own + next) % len(ne.CARD_ORDER)]] do next += 1
						if next >= len(ne.CARD_ORDER) do break
						c := ne.CARD_ORDER[(own + next) % len(ne.CARD_ORDER)]
						from.palette[i] = c
						shown[c] = true
					}
					from.size = slots
				}
			}
		}
		if !ok {
			ui.fail("palette new: %v: %v", args[1], problem)
			if hint := pixel.no_limits_hint(limits); hint != "" && strings.contains(problem, "is past this game's") do fmt.eprintfln("palette new: %v", hint)
			return false
		}
		if carried > 0 do fmt.printfln("%v: slots %v-%v from the card's own (%v gives %v)", path, carried, slots - 1, args[1], carried)
		np = from
		delete(np.name)
		np.name = strings.clone(name)
		delete(np.name_after)
		np.name_after = ""
	} else {
		np = pal_ed.card(name, slots)
	}
	// The slots the game keeps for its boxes, at the light's colours.
	if limits.kept_named != {} {
		before := np.palette
		ne.palette_set_kept(&np.palette, limits, light)
		b := strings.builder_make(context.temp_allocator)
		for k, role in limits.kept {
			if role not_in limits.kept_named do continue
			s := k.slot[light]
			fmt.sbprintf(&b, " %v %v=%v", ne.KEPT_WORDS[role], s, k.ega[light])
			if before[s] != np.palette[s] do fmt.sbprintf(&b, " (was %v)", before[s])
		}
		fmt.printfln("%v: kept slots, %v:%v", path, ne.light_word(light), strings.to_string(b))
		// A kept colour another slot shows already (night's rule on the
		// card's blue): that slot takes the unused colour nearest it, said.
		// Without --light every light's kept colours: a base palette (a
		// host's, a peep's, the default) has each light's set in.
		also := bit_set[ne.Light]{} if lit else ~bit_set[ne.Light]{}
		// The move is a choice the tool made: the colours as near as the one
		// it took are said, and so is the other way out (a kept colour that
		// is a person's or a clue's is the one to change, in game.limits).
		moves := ne.palette_unrepeat(&np.palette, limits, np.size, light, also)
		for c in moves do fmt.println(move_words(path, limits, np.palette, np.size, also + {light}, c))
	}
	// No colour twice (20 Dec 2026): a copy that repeats one is refused,
	// in the load's words, with the lines of the file it copies.
	from_lines := np.lines[:] if len(args) > 1 else nil
	if repeat := ne.palette_repeat_fault(limits, np.palette, np.size, from_lines, light if limits.kept_named != {} else nil); repeat != "" {
		return ui.fail("palette new: %v: %v", args[1] if len(args) > 1 else path, repeat)
	}
	if !ne.write_data_file(path, ne.palette_file_text(np)) do return ui.fail("palette new: could not write %v", path)
	fmt.printfln("%v: palette %v, %v slots: %v", path, name, np.size, ne.palette_text(np.palette, size = np.size))
	return true
}

// palette new's line for one slot palette_unrepeat moved (`c`: the slot and
// the colour it was), with the colours as near and the other way out
// (temp memory).
@(private)
move_words :: proc(path: string, l: ne.Limits, p: ne.Palette, size: int, lights: bit_set[ne.Light], c: [2]int) -> string {
	return fmt.tprintf("%v: slot %v was EGA %v, a colour %v: now EGA %v%v (no colour twice; or the kept colour is the one to change)",
		path, c[0], c[1], kept_colour_words(l, u8(c[1]), lights), p[c[0]], as_near(l, p, size, lights, u8(c[1]), p[c[0]]))
}

// The other colours as near EGA `was` as `took`, that the palette `p` does
// not show and no kept slot shows in `lights`: "; as near: 28, 48, 52", or
// "" (temp memory). On EGA's four levels a tie is the usual case.
@(private = "file")
as_near :: proc(l: ne.Limits, p: ne.Palette, size: int, lights: bit_set[ne.Light], was, took: u8) -> string {
	dist :: proc(a, b: u8) -> int {
		x, y := ne.ega_colour(a), ne.ega_colour(b)
		dr, dg, db := int(x.r) - int(y.r), int(x.g) - int(y.g), int(x.b) - int(y.b)
		return dr * dr + dg * dg + db * db
	}
	shown: [64]bool
	for i in 0 ..< size do shown[p[i] & 63] = true
	for k, role in l.kept {
		if role not_in l.kept_named do continue
		for li in lights do shown[k.ega[li] & 63] = true
	}
	d := dist(was, took)
	b := strings.builder_make(context.temp_allocator)
	for e in 0 ..< 64 {
		if shown[e] || u8(e) == took || dist(was, u8(e)) != d do continue
		strings.write_string(&b, "; as near: " if strings.builder_len(b) == 0 else ", ")
		fmt.sbprintf(&b, "%v", e)
	}
	return strings.to_string(b)
}

// Whose kept colour EGA `x` is, among the lights `lights`: "the boxes'
// rule keeps at night" (temp memory).
@(private = "file")
kept_colour_words :: proc(l: ne.Limits, x: u8, lights: bit_set[ne.Light]) -> string {
	b := strings.builder_make(context.temp_allocator)
	for k, role in l.kept {
		if role not_in l.kept_named do continue
		shown: bit_set[ne.Light]
		for li in lights do if k.ega[li] & 63 == x do shown += {li}
		if shown == {} do continue
		if strings.builder_len(b) > 0 do strings.write_string(&b, " and")
		fmt.sbprintf(&b, " the boxes' %v keeps", ne.KEPT_WORDS[role])
		if k.varies || k.moves {
			n := 0
			for li in shown {
				if n > 0 do strings.write_string(&b, " and")
				strings.write_string(&b, ne.light_at(li))
				n += 1
			}
		}
	}
	return strings.trim_left_space(strings.to_string(b))
}

// --- check ---

// Each file: a `.palette` read as the engine reads it (every slot of the
// game's, each once, numbers in range, the name its file's), a `game.limits`
// (the limits built: pixel 4, 5 or 6, palette 6), or a picture's legends
// (each one of the game's slots, or transparent) and its `palette` header
// (one name, with a file). A file in a game whose limits do not read fails
// with the limits' fault. Prints a line a file; false if any has a fault.
// With --slots, a legend still written as RGBA is a fault too: once a game's
// pictures are converted, nothing may write RGBA again unseen.
palette_check :: proc(args: []string) -> bool {
	good := true
	strict := false
	paths := make([dynamic]string, context.temp_allocator)
	kept := false
	base, host := false, false
	for a in args {
		if a == "--slots" do strict = true
		else if a == "--kept" do kept = true
		else if a == "--base" do base = true
		else if a == "--host" do host = true
		else do append(&paths, a)
	}
	if len(paths) == 0 do return ui.fail("palette check: need a file")
	names := make(map[string][]string, allocator = context.temp_allocator)
	said := make([dynamic]string, context.temp_allocator)
	for path in paths {
		lines: [dynamic]string
		ok: bool
		if kept do lines, ok = kept_check_file(path)
		else do lines, ok = check_file(path, &names, strict, base, host)
		for l in lines do fmt.println(l)
		if kept do append(&said, ..lines[:])
		if !ok do good = false
	}
	if kept do fmt.println(kept_summary(said[:], len(paths)))
	return good
}

// `--kept`'s last line: its lines counted by what they say, so a run over
// a game's pictures shows at once how many change for certain.
kept_summary :: proc(lines: []string, pictures: int) -> string {
	changes, only, same, none, other := 0, 0, 0, 0, 0
	for l in lines {
		switch {
		case strings.has_suffix(l, ": it changes colour with the light"): changes += 1
		case strings.has_suffix(l, ": kept there only; elsewhere its palette decides"): only += 1
		case strings.has_suffix(l, ": the same wherever it is shown"): same += 1
		case strings.has_suffix(l, ": ok, paints in no kept slot"): none += 1
		case: other += 1
		}
	}
	return fmt.tprintf("kept: %v picture(s): %v slot(s) change colour with the light, %v kept there only, %v the same wherever shown; %v picture(s) paint in no kept slot; %v other line(s)",
		pictures, changes, only, same, none, other)
}

// One file's check, as the lines to print, and whether it passed.
// `names` caches each game's palette names by its assets folder.
check_file :: proc(path: string, names: ^map[string][]string, strict := false, base := false, host := false) -> (lines: [dynamic]string, ok: bool) {
	lines = make([dynamic]string, context.temp_allocator)
	text, read := ne.read_data_file(path)
	if !read {
		append(&lines, fmt.tprintf("%v: could not read it", path))
		return lines, false
	}
	if ui.file_of(path) == ne.LIMITS_FILE {
		l, problem, parsed := ne.parse_limits_file(text)
		if !parsed {
			append(&lines, fmt.tprintf("%v: %v", path, problem))
			return lines, false
		}
		defer ne.limits_destroy(&l)
		// Its default palette must be one the game has, as the game's load
		// says (ne.limits_default_missing), with this file and the line.
		l.path = strings.clone(path)
		has :: proc(name: string, data: rawptr) -> bool {return slice.contains((^[]string)(data)^, name)}
		game := palettes_near(path, names)
		if fault := ne.limits_default_missing(l, has, &game); fault != "" {
			append(&lines, fault)
			return lines, false
		}
		line := fmt.tprintf("%v: ok, limits %v: %v slots, EGA's 64 colours", path, ne.limits_text(l), ne.limits_slots(l))
		if l.default_palette != "" do line = fmt.tprintf("%v, default palette %v", line, l.default_palette)
		if l.kept_named != {} {
			line = fmt.tprintf("%v, %v kept slot(s)", line, card_bits(l.kept_named))
			// What a base (the default, a peep's) may show only in its kept
			// slots: every light's kept colours (no colour twice). Where
			// slots move with the light, each colour in its own slot.
			b := strings.builder_make(context.temp_allocator)
			if !ne.kept_moves(l) {
				for c in ne.kept_colours(l) do fmt.sbprintf(&b, " %v", c)
				line = fmt.tprintf("%v; a base palette shows EGA%v only in the kept slots", line, strings.to_string(b))
			} else {
				for cs in ne.kept_colour_slots(l) {
					if strings.builder_len(b) > 0 do strings.write_string(&b, ",")
					if cs[1] >= 0 do fmt.sbprintf(&b, " %v in slot %v", cs[0], cs[1])
					else do fmt.sbprintf(&b, " %v in none", cs[0])
				}
				line = fmt.tprintf("%v, some moving with the light; a base palette shows each kept colour only where it is kept: EGA%v", line, strings.to_string(b))
			}
		}
		append(&lines, line)
		return lines, true
	}
	limits, fault := game_limits_or_fault(path)
	if fault != "" {
		append(&lines, fmt.tprintf("%v: its game's %v", path, fault))
		return lines, false
	}
	slots := ne.limits_slots(limits)
	// Its game's default palette with no file: the game would not load, so no
	// file of it passes (ne.limits_default_missing, the game's words).
	{
		has :: proc(name: string, data: rawptr) -> bool {return slice.contains((^[]string)(data)^, name)}
		game := palettes_near(path, names)
		if missing := ne.limits_default_missing(limits, has, &game); missing != "" {
			append(&lines, fmt.tprintf("%v: its game's %v", path, missing))
			return lines, false
		}
	}
	switch {
	case strings.has_suffix(path, ".palette"):
		np, problem, parsed := ne.parse_palette_file(text, ui.base_name(path), slots)
		if !parsed {
			append(&lines, fmt.tprintf("%v: %v", path, problem))
			if strings.contains(problem, "is past this game's") && !limits.found do append(&lines, fmt.tprintf("%v: %v", path, pixel.NO_LIMITS_HINT))
			return lines, false
		}
		defer ne.named_palette_destroy(&np)
		// The slots its game keeps for the boxes, as the game's load holds them.
		if kept := ne.palette_kept_fault(limits, np.palette, np.lines[:]); kept != "" {
			append(&lines, fmt.tprintf("%v: %v", path, kept))
			return lines, false
		}
		// No colour twice, as the game's load holds it (20 Dec 2026).
		if repeat := ne.palette_repeat_fault(limits, np.palette, np.size, np.lines[:]); repeat != "" {
			append(&lines, fmt.tprintf("%v: %v", path, repeat))
			return lines, false
		}
		// The game's default is a base, every light's kept slots set into it
		// as a close-up, a card or a cut shot shows it: the game's built check
		// in its words. `--base` holds any file so (a host's, a glance's or a
		// peep's base, which only the game's code names).
		is_default := np.name == ne.limits_default_name(limits)
		if is_default || base {
			if f, l := ne.palette_base_fault(limits, np.palette, np.size, np.lines[:], ui.file_of(path)); f != "" {
				who := "the default under a close-up, a card or a cut shot" if is_default else "as a base"
				append(&lines, fmt.tprintf("%v: %v at %v: %v", path, who, ne.light_word(l), f))
				return lines, false
			}
		}
		// `--host`: a host's or a glance's file, as the game holds it: with the
		// kept colours of each light that finds it (by its name and the
		// files beside it, as the game's palette_lit), and as each handover
		// builds it with her room in any other light.
		if host {
			found := host_lights(np.name, palettes_near(path, names))
			// A file named for a light (`<base>.<light>`) carries the kept set
			// of each light that finds it, its own or one that borrows it, as
			// the load holds it (kept_light_fault); the base file is given the
			// hour's set as it is shown.
			named := false
			for l in ne.Light do if l != .Day && strings.has_suffix(np.name, ne.LIGHT_SUFFIX[l]) do named = true
			for own in ne.Light {
				if own not_in found do continue
				if named {
					if f := ne.palette_kept_fault(limits, np.palette, np.lines[:], own); f != "" {
						append(&lines, fmt.tprintf("%v: as a host's%v: %v %v", path, ne.light_at(own), ui.file_of(path), f))
						return lines, false
					}
				}
				if f := ne.palette_set_in_fault(limits, np.palette, np.size, np.lines[:], ui.file_of(path), own); f != "" {
					append(&lines, fmt.tprintf("%v: as a host's%v: %v", path, ne.light_at(own), f))
					return lines, false
				}
				for room in ne.Light {
					if room == own do continue
					if f := ne.palette_handover_fault(limits, np.palette, np.size, np.lines[:], ui.file_of(path), own, room); f != "" {
						append(&lines, fmt.tprintf("%v: as a host's%v, in the handover with the room still%v: %v", path, ne.light_at(own), ne.light_at(room), f))
						return lines, false
					}
				}
			}
		}
		line := fmt.tprintf("%v: ok, palette %v: %v", path, np.name, ne.palette_text(np.palette, size = np.size))
		if limits.kept_named != {} {
			b := strings.builder_make(context.temp_allocator)
			for l in ne.kept_lights(limits, np.palette) {
				if strings.builder_len(b) > 0 do strings.write_string(&b, ", ")
				strings.write_string(&b, ne.light_word(l))
			}
			line = fmt.tprintf("%v; kept slots: %v", line, strings.to_string(b))
			if is_default || base do line = fmt.tprintf("%v; a base: each colour once with every light's kept slots set in", line)
			if host do line = fmt.tprintf("%v; a host's, shown %v: each colour once in its light and in every handover", line, at_lights_words(host_lights(np.name, palettes_near(path, names))))
		}
		append(&lines, line)
		return lines, true
	case strings.has_suffix(path, ".sprite"), strings.has_suffix(path, ".char"):
		kind := ne.Picture_Kind.Character if strings.has_suffix(path, ".char") else .Sprite
		game := palettes_near(path, names)
		drafts := drafts_near(path, game)
		known := make([dynamic]string, context.temp_allocator)
		append(&known, ..game)
		append(&known, ..drafts)
		r := ne.picture_legends_check(text, kind, known[:], limits, strict)
		for f in r.faults do append(&lines, fmt.tprintf("%v: %v", path, f))
		if len(r.faults) > 0 {
			past := false
			for f in r.faults do if strings.contains(f, "no game.limits)") do past = true
			if past do append(&lines, fmt.tprintf("%v: %v", path, pixel.NO_LIMITS_HINT))
			return lines, false
		}
		line := fmt.tprintf("%v: ok, %v slot legend(s), %v transparent", path, r.slots + r.rgba_slots, r.transparent)
		if r.palette != "" do line = fmt.tprintf("%v, palette %v", line, r.palette)
		if r.palette != "" && slice.contains(drafts, r.palette) do line = fmt.tprintf("%v (a draft beside it: the game has no such palette yet)", line)
		if r.rgba_slots > 0 do line = fmt.tprintf("%v (%v written as RGBA: nart convert writes them as slots)", line, r.rgba_slots)
		append(&lines, line)
		return lines, true
	}
	append(&lines, fmt.tprintf("%v: not a .palette, a %v, a .sprite or a .char", path, ne.LIMITS_FILE))
	return lines, false
}

// --- check --kept ---

// `palette check --kept`: a report, never a fault, of the slots a picture
// paints that its game keeps for the boxes in some light (game.limits,
// `kept`), and what each shows in the lights the picture is shown in: a
// kept colour, which may change with the light (the caption's yellow by day
// and apricot at sunset), or, where the slot is not kept, its palette's own.
// A kept slot is paint too, so this is what a picture's colours do because
// of the boxes: fair hair in the caption's slot turns apricot at sunset.
// A character is shown in every light; a sprite in its own light and each
// that borrows it. The same words as charfile.py's kept_paint.
kept_check_file :: proc(path: string) -> (lines: [dynamic]string, ok: bool) {
	lines = make([dynamic]string, context.temp_allocator)
	text, read := ne.read_data_file(path)
	if !read {
		append(&lines, fmt.tprintf("%v: could not read it", path))
		return lines, false
	}
	limits, fault := game_limits_or_fault(path)
	if fault != "" {
		append(&lines, fmt.tprintf("%v: its game's %v", path, fault))
		return lines, false
	}
	counts: [ne.PALETTE_SLOTS_MAX]int
	is_char := strings.has_suffix(path, ".char")
	switch {
	case is_char:
		c, parsed := ne.parse_character(text)
		if !parsed {
			append(&lines, fmt.tprintf("%v: does not read as a character", path))
			return lines, false
		}
		defer ne.character_destroy(&c)
		for &part in c.parts do slot_counts(&part.data, &counts)
	case strings.has_suffix(path, ".sprite"):
		d, parsed := ne.parse_sprite_data(text)
		if !parsed {
			append(&lines, fmt.tprintf("%v: does not read as a sprite", path))
			return lines, false
		}
		defer ne.sprite_data_destroy(&d)
		slot_counts(&d, &counts)
	case:
		append(&lines, fmt.tprintf("%v: not a .sprite or a .char", path))
		return lines, false
	}
	// The lights this picture is shown in: a character in all four; a sprite
	// in its own light and in each light that borrows it (ne.light_fallback),
	// as the game's lit_sprite finds its paintings beside it.
	shown := bit_set[ne.Light]{.Day, .Sunset, .Night, .Sunrise}
	if !is_char {
		name := ui.base_name(path)
		own := ne.Light.Day
		for l in ne.Light do if l != .Day && strings.has_suffix(name, ne.LIGHT_SUFFIX[l]) {
			own = l
			name = name[:len(name) - len(ne.LIGHT_SUFFIX[l])]
		}
		dir := filepath.dir(path)
		painted: bit_set[ne.Light]
		for l in ne.Light {
			if os.exists(fmt.tprintf("%v/%v%v.sprite", dir, name, ne.LIGHT_SUFFIX[l])) do painted += {l}
		}
		painted += {own}
		shown = lights_showing(own, painted)
	}
	return kept_paint_lines(path, counts, limits, shown)
}

// Adds a picture's opaque pixels to the count of the slot each paints.
slot_counts :: proc(d: ^ne.Sprite_Data, counts: ^[ne.PALETTE_SLOTS_MAX]int) {
	for idx in d.pixels {
		if int(idx) >= len(d.palette) do continue
		c := d.palette[idx].color
		if c.a == 0 do continue
		if slot, ok := ne.palette_slot(c); ok && slot < len(counts) do counts[slot] += 1
	}
}

// The lights a painting for light `own` is shown in, when the lights in
// `painted` have paintings: its own, and each that borrows it.
lights_showing :: proc(own: ne.Light, painted: bit_set[ne.Light]) -> (shown: bit_set[ne.Light]) {
	for l in ne.Light {
		at := l
		for (at not_in painted) && at != .Day do at = ne.light_fallback(at)
		if at == own do shown += {l}
	}
	return
}

// The lights in which a host's palette `<base>.<light>`, `name`, is the file
// the game finds (ne.palette_lit: the light's own file, then the light it
// borrows from, then the base), among the game's palette names `game`.
host_lights :: proc(name: string, game: []string) -> (found: bit_set[ne.Light]) {
	base := name
	for l in ne.Light do if l != .Day && strings.has_suffix(name, ne.LIGHT_SUFFIX[l]) do base = name[:len(name) - len(ne.LIGHT_SUFFIX[l])]
	for l in ne.Light {
		at := l
		for _ in ne.Light {
			n := strings.concatenate({base, ne.LIGHT_SUFFIX[at]}, context.temp_allocator)
			if n == name || slice.contains(game, n) {
				if n == name do found += {l}
				break
			}
			if at == .Day do break
			at = ne.light_fallback(at)
		}
	}
	return
}

// The lines `kept_check_file` prints, from the pixels a picture paints in
// each slot and the lights it is shown in: for each slot kept in some light,
// what it shows in each of those lights. Always ok: a report.
kept_paint_lines :: proc(path: string, counts: [ne.PALETTE_SLOTS_MAX]int, limits: ne.Limits, shown: bit_set[ne.Light]) -> (lines: [dynamic]string, ok: bool) {
	lines = make([dynamic]string, context.temp_allocator)
	ok = true
	if limits.kept_named == {} {
		append(&lines, fmt.tprintf("%v: ok, its game keeps no slots", path))
		return
	}
	for n, slot in counts {
		if n == 0 || slot >= ne.limits_slots(limits) do continue
		// What the slot shows in each light it is shown in: a role's kept
		// colour, or the palette's own (`own`).
		Shows :: struct {
			own:   bool,
			role:  ne.Kept_Role,
			ega:   u8,
			lights: bit_set[ne.Light],
		}
		groups: [4]Shows
		g := 0
		kept_somewhere := false
		for l in ne.Light {
			role, kept := ne.kept_role_at(limits, slot, l)
			if kept do kept_somewhere = true
			if l not_in shown do continue
			here := Shows{own = !kept, role = role, ega = limits.kept[role].ega[l] if kept else 0}
			found := false
			for &each in groups[:g] {
				if each.own != here.own || (!here.own && (each.role != here.role || each.ega != here.ega)) do continue
				each.lights += {l}
				found = true
			}
			if !found {
				here.lights = {l}
				groups[g] = here
				g += 1
			}
		}
		if !kept_somewhere || g == 0 do continue
		if g == 1 && groups[0].own do continue // the palette's own wherever it is shown
		b := strings.builder_make(context.temp_allocator)
		for each, i in groups[:g] {
			if i > 0 do strings.write_string(&b, "; ")
			if each.own do fmt.sbprintf(&b, "its palette's own colour %v", at_lights_words(each.lights))
			else do fmt.sbprintf(&b, "the %v's EGA %v %v", ne.KEPT_WORDS[each.role], each.ega, at_lights_words(each.lights))
		}
		// Only what game.limits says: two kept colours in the slot change it
		// for certain (each light's is set into every palette it shows);
		// where the slot is the palette's own, the palette decides.
		colours: bit_set[0 ..< 64]
		own := false
		for each in groups[:g] {
			if each.own do own = true
			else do colours += {int(each.ega & 63)}
		}
		tail := "the same wherever it is shown"
		if card(colours) > 1 do tail = "it changes colour with the light"
		else if own do tail = "kept there only; elsewhere its palette decides"
		append(&lines, fmt.tprintf("%v: paints %v px in slot %v: %v: %v", path, n, slot, strings.to_string(b), tail))
	}
	if len(lines) == 0 do append(&lines, fmt.tprintf("%v: ok, paints in no kept slot", path))
	return
}

// "in every light", or "by day and at sunrise", "at sunset".
at_lights_words :: proc(set: bit_set[ne.Light]) -> string {
	if set == {.Day, .Sunset, .Night, .Sunrise} do return "in every light"
	words := make([dynamic]string, context.temp_allocator)
	for l in ne.Light do if l in set do append(&words, ne.light_at(l)[1:])
	if len(words) <= 1 do return strings.join(words[:], "", context.temp_allocator)
	return fmt.tprintf("%v and %v", strings.join(words[:len(words) - 1], ", ", context.temp_allocator), words[len(words) - 1])
}

// How many roles a set names.
card_bits :: proc(b: bit_set[ne.Kept_Role]) -> int {
	n := 0
	for _ in b do n += 1
	return n
}

// The palettes of the game a file belongs to, by name: every `.palette`
// under its assets folder (pixel.game_assets). Cached by that folder.
palettes_near :: proc(path: string, cache: ^map[string][]string) -> []string {
	root := pixel.game_assets(path)
	if have, ok := cache[root]; ok do return have
	out := make([dynamic]string, context.temp_allocator)
	if root != "" {
		files := make([dynamic]ui.Entry, context.temp_allocator)
		defer ui.entries_destroy(&files)
		ui.list_tree(&files, root, {".palette"}, limit = 100000, depth = 12)
		for f in files do append(&out, strings.clone(ne.asset_name(ui.file_of(f.path)), context.temp_allocator))
	}
	cache[strings.clone(root, context.temp_allocator)] = out[:]
	return out[:]
}

// The drafts beside a picture that lies outside its game's assets: the
// names of the `.palette` files in its own folder the game has not got
// (`game`, its palettes). None for a picture inside the assets.
drafts_near :: proc(path: string, game: []string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	root := pixel.game_assets(path)
	dir := filepath.dir(pixel.path_from_here(path))
	if root != "" && strings.has_prefix(dir, root) do return out[:]
	files := make([dynamic]ui.Entry, context.temp_allocator)
	defer ui.entries_destroy(&files)
	ui.list_tree(&files, dir, {".palette"}, limit = 1000, depth = 1)
	for f in files {
		name := strings.clone(ne.asset_name(ui.file_of(f.path)), context.temp_allocator)
		if !slice.contains(game, name) do append(&out, name)
	}
	return out[:]
}

// --- png ---

// What a picture written out as a png (`sprite png`, `character png`) is seen
// through: `start` (--seen's choice), else its own palette, else the game's
// default. Says why and gives false when `start` names nothing, or when
// there is no `start` and the picture's own palette is found nowhere (not
// the game's, not a draft beside it): a png in the default would pass for it.
png_palette :: proc(path: string, own, visits, start: string) -> (p: ne.Palette, label: string, ok: bool) {
	s: pixel.Seen
	pixel.seen_open(&s, path, own, visits)
	defer pixel.seen_close(&s)
	if s.book.problem != "" {
		fmt.eprintfln("nart: %v", s.book.problem)
		return {}, "", false
	}
	// The game would refuse a picture with a slot past its size, so it is not
	// drawn here either (its pixels in those slots would come out black).
	if text, read := ne.read_data_file(path); read {
		kind := ne.Picture_Kind.Character if strings.has_suffix(path, ".char") else .Sprite
		if past := ne.legend_past_limit(text, kind, s.book.assets.limits); past != "" {
			fmt.eprintfln("nart: %v: %v", path, past)
			if hint := pixel.no_limits_hint(s.book.assets.limits); hint != "" do fmt.eprintfln("nart: %v", hint)
			return {}, "", false
		}
	}
	if start != "" && !pixel.seen_pick(&s, start) {
		fmt.eprintfln("nart: --seen %q: no such palette, palette file, or room and light, for %v", start, path)
		return {}, "", false
	}
	if start == "" && !pixel.seen_own_found(&s) {
		fmt.eprintfln("nart: %v: its palette %v is no palette of the game's and no draft beside it (give --seen)", path, own)
		return {}, "", false
	}
	return s.palette, strings.clone(s.label, context.temp_allocator), true
}

// A sprite's frames side by side, `scale` screen pixels an art pixel, seen
// through `p` as the screen's pass shows it. Painted on the CPU: no window.
sprite_png_image :: proc(d: ^ne.Sprite_Data, scale: i32, p: ne.Palette) -> rl.Image {
	img := rl.GenImageColor(d.w * d.frames * scale, d.h * scale, rl.BLANK)
	for f in 0 ..< d.frames {
		for y in 0 ..< d.h {
			for x in 0 ..< d.w {
				idx := int(ne.sprite_data_at(d, f, x, y)^)
				if idx == 0 || idx >= len(d.palette) do continue
				rl.ImageDrawRectangle(&img, (f * d.w + x) * scale, y * scale, scale, scale, d.palette[idx].color)
			}
		}
	}
	ne.palette_apply(&img, p)
	return img
}

// --- convert ---

convert_cmd :: proc(args: []string) -> bool {
	dry, follow := false, false
	paths := make([dynamic]string, context.temp_allocator)
	for a in args {
		switch a {
		case "--dry":    dry = true
		case "--follow": follow = true
		case:            append(&paths, a)
		}
	}
	if len(paths) == 0 do return ui.fail("convert: need a .sprite or a .char")
	good := true
	for path in paths {
		line, ok := convert_file(path, dry, follow)
		fmt.println(line)
		if !ok do good = false
	}
	return good
}

// One picture's RGBA legends written as slots, in place (or not, `dry`).
// Refused, and the file untouched, when a legend is not a slot (the line,
// its key and its colour are named), or when the rewritten text would not
// load as the same picture, colour for colour and pixel for pixel. A link
// is refused unless `follow`: in a linked copy of a game (the house scratch
// tree) writing through it would convert the live game's file.
convert_file :: proc(path: string, dry: bool, follow := false) -> (said: string, ok: bool) {
	kind: ne.Picture_Kind
	switch {
	case strings.has_suffix(path, ".sprite"): kind = .Sprite
	case strings.has_suffix(path, ".char"):   kind = .Character
	case: return fmt.tprintf("%v: not a .sprite or a .char", path), false
	}
	if !follow {
		if fi, err := os.lstat(path, context.temp_allocator); err == nil && fi.type == .Symlink {
			target, _ := os.read_link(path, context.temp_allocator)
			return fmt.tprintf("%v: refused: a link to %v: convert the file itself, or a real copy (--follow writes through it)", path, pixel.shown_path(target)), false
		}
	}
	limits, fault := game_limits_or_fault(path)
	if fault != "" do return fmt.tprintf("%v: refused: its game's %v", path, fault), false
	text, read := ne.read_data_file(path)
	if !read do return fmt.tprintf("%v: could not read it", path), false
	out, changed, faults, converted := ne.picture_legends_to_slots(text, kind, limits, context.temp_allocator)
	if !converted {
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "%v: refused, not converted:", path)
		for f in faults do fmt.sbprintf(&b, "\n  %v", f)
		return strings.to_string(b), false
	}
	if changed == 0 do return fmt.tprintf("%v: already in slots", path), true
	if !loads_the_same(text, out, kind) do return fmt.tprintf("%v: refused: the slots would not load as the same picture", path), false
	if dry do return fmt.tprintf("%v: %v legend(s) would be slots", path, changed), true
	if !ne.write_data_file(path, out) do return fmt.tprintf("%v: could not write it", path), false
	return fmt.tprintf("%v: %v legend(s) now slots", path, changed), true
}

// Two texts of one picture load as the same picture: the same legends, in
// colour, and the same pixels, frame for frame (a character's every pose).
loads_the_same :: proc(a, b: string, kind: ne.Picture_Kind) -> bool {
	same :: proc(x, y: ^ne.Sprite_Data) -> bool {
		if x.w != y.w || x.h != y.h || x.frames != y.frames || len(x.palette) != len(y.palette) do return false
		for e, i in x.palette do if e != y.palette[i] do return false
		return slice.equal(x.pixels[:], y.pixels[:])
	}
	if kind == .Sprite {
		x, x_ok := ne.parse_sprite_data(a)
		defer ne.sprite_data_destroy(&x)
		y, y_ok := ne.parse_sprite_data(b)
		defer ne.sprite_data_destroy(&y)
		return x_ok && y_ok && same(&x, &y)
	}
	x, x_ok := ne.parse_character(a)
	defer ne.character_destroy(&x)
	y, y_ok := ne.parse_character(b)
	defer ne.character_destroy(&y)
	if !x_ok || !y_ok || len(x.parts) != len(y.parts) do return false
	for &p, i in x.parts do if p.name != y.parts[i].name || !same(&p.data, &y.parts[i].data) do return false
	return true
}

// --- sheet ---

// One row of a sheet: a room in a light, through one of its palettes.
Sheet_Row :: struct {
	look:     pixel.Room_Look,
	label:    string, // temp
	painting: string, // the picture shown: the light's own, or the one it borrows (temp)
	palette:  ne.Palette,
	only:     string, // the row's `when=`: its flags are set while its objects are chosen (temp)
	tried:    bool, // a --try row: its palette is the file's, whatever the flags
}

// The canvas's pixels per art pixel: a room's objects stand at canvas
// positions (1024 wide), its pictures are drawn in art pixels (320).
ART_SCALE :: f32(1024) / 320

// The rows of a room's sheet: each light it has (painted, or given a
// palette line) and in each, every palette line (as ne.room_palette_lines
// lists them), the plain look first when every line has a `when=`, or the
// one ne.room_palette gives when it has none.
sheet_rows :: proc(b: ^pixel.Book, room: string) -> []Sheet_Row {
	out := make([dynamic]Sheet_Row, context.temp_allocator)
	sc := pixel.book_room(b, room)
	if sc == nil do return out[:]
	for look in pixel.book_looks(b, room) {
		lines, of := ne.room_palette_lines(sc, look.light)
		own_lines := len(lines) > 0 && of == look.light
		if look.light not_in sc.backdrop_painted && !own_lines do continue
		p, _, only, _, _ := pixel.book_look(b, look)
		append(&out, Sheet_Row{look, pixel.look_label(b, look), painting_for(sc, look.light), p, only, false})
	}
	return out[:]
}

// The painting a room shows in a light: its own, else the one it borrows.
painting_for :: proc(sc: ^ne.Scene, l: ne.Light) -> string {
	at := l
	for _ in ne.Light {
		if at in sc.backdrop_painted do break
		at = ne.light_fallback(at)
	}
	if at not_in sc.backdrop_painted do return ""
	return strings.concatenate({sc.background_name, ne.LIGHT_SUFFIX[at]}, context.temp_allocator)
}

// A person beside the rows: the front pose's first frame, and its name.
Sheet_Figure :: struct {
	name: string,
	img:  rl.Image,
}

// What a sheet draws its rows from: every picture of the game by its name
// (`lamp.night`, `cook.char`), and the flags every row has set (--flags).
Sheet_Art :: struct {
	file_at: map[string]string,
	flags:   []string,
	cache:   map[string]ne.Sprite_Data,
}

// Every picture under a game's assets folder, by its name (a character's
// with `.char`), its paths in temp memory; and the flags every row sets.
sheet_art_read :: proc(root: string, flags: []string) -> Sheet_Art {
	files := make([dynamic]ui.Entry, context.temp_allocator)
	defer ui.entries_destroy(&files)
	ui.list_tree(&files, root, {".sprite", ".char"}, limit = 100000, depth = 12)
	a := Sheet_Art{flags = flags}
	a.file_at = make(map[string]string, allocator = context.temp_allocator)
	for f in files {
		name := ne.asset_name(ui.file_of(f.path))
		a.file_at[strings.concatenate({name, ".char" if f.kind == 1 else ""}, context.temp_allocator)] = strings.clone(f.path, context.temp_allocator)
	}
	return a
}

sheet_art_destroy :: proc(a: ^Sheet_Art) {
	for _, &d in a.cache do ne.sprite_data_destroy(&d)
	delete(a.cache)
}

// A picture by its name in a light, as the loader borrows: the light's own
// painting, else the one its light borrows, else the plain name.
@(private = "file")
sheet_picture :: proc(a: ^Sheet_Art, name: string, l: ne.Light) -> ^ne.Sprite_Data {
	at := l
	path := ""
	for _ in 0 ..< 4 {
		if p, found := a.file_at[strings.concatenate({name, ne.LIGHT_SUFFIX[at]}, context.temp_allocator)]; found {
			path = p
			break
		}
		at = ne.light_fallback(at)
	}
	if path == "" do path = a.file_at[name] or_else ""
	if path == "" do return nil
	if d, have := &a.cache[path]; have do return d
	d, ok := ne.load_sprite_data(path)
	if !ok do return nil
	a.cache[path] = d
	return &a.cache[path]
}

// One frame of a picture as an image at `scale` (the first frame).
@(private = "file")
frame_image :: proc(d: ^ne.Sprite_Data, scale: i32) -> rl.Image {
	one := d^
	one.frames = 1
	return ne.sprite_data_to_image(&one, f32(scale))
}

// The words a row's `when=` needs set to hold: the names of its first set of
// terms, `!name` left off.
@(private = "file")
row_flags :: proc(only: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	first, _, _ := strings.partition(only, "|")
	rest := first
	for term in strings.split_iterator(&rest, ",") {
		name := strings.trim_space(term)
		if name == "" || strings.has_prefix(name, "!") do continue
		append(&out, name)
	}
	return out[:]
}

// One row's picture: the painting, and on it every sprite object of the room
// whose `when=` holds with the row's flags (and --flags) set, in the row's
// light, back to front as the room draws them; then, to its right, each
// figure twice, on the sheet's ground and stood on a strip cut from the room
// at its floor. All through the row's palette, as the screen's pass shows it.
// A row of the room as it opens (line 0) takes its palette with the same
// flags set, as ne.room_palette gives it, so one row never shows two states
// of the room: its palette and label are updated. Needs no window. `name_x`
// is where each figure's name goes, under it; `waiting` counts the sprite
// objects left out because their `when=` does not hold.
sheet_tile :: proc(b: ^pixel.Book, row: ^Sheet_Row, figures: []Sheet_Figure, a: ^Sheet_Art, scale: i32) -> (tile: rl.Image, name_x: []i32, objects: int, waiting: int) {
	ROOM_W, ROOM_H :: 320, 200
	GAP :: i32(8)
	sc := pixel.book_room(b, row.look.room)
	fig_w, fig_h := i32(0), i32(0)
	for f in figures {
		fig_w += 2 * f.img.width + 8 + 3 * GAP
		fig_h = max(fig_h, f.img.height + 6)
	}
	tile = rl.GenImageColor(ROOM_W * scale + GAP + fig_w, max(ROOM_H * scale, fig_h), {36, 36, 44, 255})
	room := rl.GenImageColor(ROOM_W * scale, ROOM_H * scale, {0, 0, 0, 255})
	defer rl.UnloadImage(room)
	if row.painting != "" {
		if path, found := a.file_at[row.painting]; found {
			if d := sheet_picture(a, ne.asset_name(ui.file_of(path)), .Day); d != nil {
				img := frame_image(d, scale)
				rl.ImageDraw(&room, img, {0, 0, f32(img.width), f32(img.height)}, {0, 0, f32(img.width), f32(img.height)}, rl.WHITE)
				rl.UnloadImage(img)
			}
		}
	}

	// The objects, as the room draws them: depth, then feet plus base, then
	// the order the room names them.
	if sc != nil {
		ne.clear_flags(&b.world)
		defer ne.clear_flags(&b.world)
		for f in row_flags(row.only) do ne.set_flag(&b.world, f, true)
		for f in a.flags do ne.set_flag(&b.world, f, true)
		// The engine's own light flag (latch_light), as the room is lit.
		ne.set_flag(&b.world, fmt.tprintf("light_%v", ne.light_word(row.look.light)), true)
		if row.look.line == 0 && !row.tried {
			p, name, _, _ := ne.room_palette(&b.world, sc, row.look.light)
			if p != row.palette {
				row.palette = p
				row.label = fmt.tprintf("%v %v: %v  (as it opens, with %v)", row.look.room, ne.light_word(row.look.light),
					name if name != "" else "default", strings.join(a.flags, ",", context.temp_allocator))
			}
		}
		Key :: struct {
			depth: ne.Depth,
			y:     f32,
			i:     int,
		}
		order := make([dynamic]Key, context.temp_allocator)
		for &o, i in sc.objects {
			if o.sprite_name == "" || o.char_name != "" do continue
			if !ne.condition_met(&b.world, o.only) {
				waiting += 1
				continue
			}
			if o.hidden do continue
			append(&order, Key{o.depth, o.pos.y + o.base, i})
		}
		slice.sort_by(order[:], proc(p, q: Key) -> bool {
			if p.depth != q.depth do return p.depth < q.depth
			if p.y != q.y do return p.y < q.y
			return p.i < q.i
		})
		for k in order {
			o := &sc.objects[k.i]
			d := sheet_picture(a, o.sprite_name, row.look.light)
			if d == nil do continue
			img := frame_image(d, scale)
			x := o.pos.x / ART_SCALE * f32(scale) - f32(img.width) / 2
			y := o.pos.y / ART_SCALE * f32(scale) - f32(img.height)
			rl.ImageDraw(&room, img, {0, 0, f32(img.width), f32(img.height)}, {f32(i32(x)), f32(i32(y)), f32(img.width), f32(img.height)}, rl.WHITE)
			rl.UnloadImage(img)
			objects += 1
		}
	}
	rl.ImageDraw(&tile, room, {0, 0, f32(room.width), f32(room.height)}, {0, 0, f32(room.width), f32(room.height)}, rl.WHITE)

	// The floor: where the room's people stand, else three quarters down.
	floor := f32(ROOM_H) * 0.75
	if sc != nil {
		sum, n := f32(0), 0
		for &o in sc.objects do if o.char_name != "" {
			sum += o.pos.y / ART_SCALE
			n += 1
		}
		if n > 0 do floor = sum / f32(n)
	}
	floor_y := i32(floor * f32(scale))
	xs := make([dynamic]i32, context.temp_allocator)
	x := ROOM_W * scale + GAP
	for f in figures {
		fw, fh := f.img.width, f.img.height
		append(&xs, x)
		rl.ImageDraw(&tile, f.img, {0, 0, f32(fw), f32(fh)}, {f32(x), f32(tile.height - fh), f32(fw), f32(fh)}, rl.WHITE)
		x += fw + GAP
		// The strip: the room behind where it would stand, its feet on the floor.
		sw, sh := fw + 8, min(fh + 6, room.height)
		sy := clamp(floor_y + 3 - sh, 0, room.height - sh)
		sx := room.width / 2 - sw / 2
		rl.ImageDraw(&tile, room, {f32(sx), f32(sy), f32(sw), f32(sh)}, {f32(x), f32(tile.height - sh), f32(sw), f32(sh)}, rl.WHITE)
		rl.ImageDraw(&tile, f.img, {0, 0, f32(fw), f32(fh)}, {f32(x + 4), f32(tile.height - 3 - fh), f32(fw), f32(fh)}, rl.WHITE)
		x += sw + 2 * GAP
	}
	ne.palette_apply(&tile, row.palette)
	return tile, xs[:], objects, waiting
}

// The flags a room's sprite objects wait on (the names their `when=` needs
// set), less those any row sets (its own `when=`, --flags) and the engine's
// light flags. People's objects are left out: the sheet stands them apart.
// Sorted, in temp memory.
flags_unset :: proc(sc: ^ne.Scene, rows: []Sheet_Row, flags: []string) -> []string {
	set := make(map[string]bool, allocator = context.temp_allocator)
	for r in rows do for f in row_flags(r.only) do set[f] = true
	for f in flags do set[f] = true
	out := make([dynamic]string, context.temp_allocator)
	for &o in sc.objects {
		if o.sprite_name == "" || o.char_name != "" || o.only == "" do continue
		either, _ := strings.replace_all(o.only, "|", ",", context.temp_allocator)
		for term in strings.split(either, ",", context.temp_allocator) {
			name := strings.trim_space(term)
			if name == "" || strings.has_prefix(name, "!") || strings.has_prefix(name, "light_") || set[name] do continue
			set[name] = true
			append(&out, name)
		}
	}
	slice.sort(out[:])
	return out[:]
}

palette_sheet :: proc(args: []string) -> bool {
	scale := i32(2)
	rest := make([dynamic]string, context.temp_allocator)
	with := make([dynamic]string, context.temp_allocator)
	flags := make([dynamic]string, context.temp_allocator)
	tries := make([dynamic][2]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		more := i + 1 < len(args)
		switch {
		case args[i] == "--scale" && more:
			scale = i32(clamp(ui.to_int(args[i + 1], 2), 1, 4))
		case args[i] == "--with" && more:
			for w in strings.split(args[i + 1], ",", context.temp_allocator) do if w != "" do append(&with, w)
		case args[i] == "--flags" && more:
			for w in strings.split(args[i + 1], ",", context.temp_allocator) do if w != "" do append(&flags, w)
		case args[i] == "--try" && more:
			light, _, file := strings.partition(args[i + 1], "=")
			if file == "" do return ui.fail("palette sheet: --try is <light>=<file.palette>, not %v", args[i + 1])
			append(&tries, [2]string{light, file})
		case:
			append(&rest, args[i])
			continue
		}
		i += 1
	}
	if len(rest) == 0 do return ui.fail("palette sheet: need a room (a .scene, or a room's name)")
	scene_path, problem := scene_file_for(rest[0])
	if scene_path == "" do return ui.fail("palette sheet: %v", problem)
	room := ui.base_name(scene_path)
	out := rest[1] if len(rest) > 1 else fmt.tprintf("%v_palettes.png", room)

	b := new(pixel.Book)
	defer free(b)
	root := pixel.game_assets(scene_path)
	pixel.book_read(b, root)
	defer pixel.book_destroy(b)
	if b.problem != "" do return ui.fail("palette sheet: %v: its game's %v", room, b.problem)
	sc := pixel.book_room(b, room)
	if sc == nil do return ui.fail("palette sheet: could not read %v", scene_path)

	// Every picture of the game by its name, for the paintings, objects and people.
	art := sheet_art_read(root, flags[:])
	defer sheet_art_destroy(&art)
	rows := make([dynamic]Sheet_Row, context.temp_allocator)
	append(&rows, ..sheet_rows(b, room))
	for t in tries {
		l, known := ne.light_from_word(t[0])
		if !known do return ui.fail("palette sheet: --try %v=%v: %v is not a light", t[0], t[1], t[0])
		p, why, read := pixel.read_palette_file(t[1], b.slots)
		if !read do return ui.fail("palette sheet: --try %v: %v", t[1], why)
		look := pixel.Room_Look{room, l, 0}
		label := fmt.tprintf("%v %v: %v  (tried: %v)", room, ne.light_word(l), ne.asset_name(ui.file_of(t[1])), t[1])
		append(&rows, Sheet_Row{look, label, painting_for(sc, l), p, "", true})
	}
	if len(rows) == 0 do return ui.fail("palette sheet: %v has no painting and no palette line", room)
	people := make([dynamic]string, context.temp_allocator)
	append(&people, ..pixel.book_people_of(b, room))
	outer: for w in with {
		for have in people do if have == w do continue outer
		append(&people, w)
	}

	// raylib draws text into an image with the font a window loads: one,
	// never shown.
	rl.SetTraceLogLevel(.WARNING)
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(64, 64, "nart sheet")
	defer rl.CloseWindow()

	figures := make([dynamic]Sheet_Figure, context.temp_allocator)
	defer for f in figures do rl.UnloadImage(f.img)
	for who in people {
		path, found := art.file_at[strings.concatenate({who, ".char"}, context.temp_allocator)]
		if !found {
			for w in with do if w == who do return ui.fail("palette sheet: --with %v: there is no %v.char", who, who)
			continue
		}
		c, ok := ne.load_character(path)
		if !ok do continue
		defer ne.character_destroy(&c)
		part := ne.character_part(&c, "front")
		if part == nil && len(c.parts) > 0 do part = &c.parts[0]
		if part == nil do continue
		append(&figures, Sheet_Figure{who, frame_image(&part.data, scale)})
	}

	LABEL :: i32(22)
	NAME :: i32(14)
	GAP :: i32(8)
	tiles := make([dynamic]rl.Image, context.temp_allocator)
	defer for t in tiles do rl.UnloadImage(t)
	names := make([dynamic][]i32, context.temp_allocator)
	drawn := 0
	for &row in rows {
		tile, xs, objects, waiting := sheet_tile(b, &row, figures[:], &art, scale)
		append(&tiles, tile)
		append(&names, xs)
		drawn = max(drawn, objects)
		fmt.printfln("  %v  (%v, %v object sprite(s), %v waiting on a flag)", row.label, row.painting if row.painting != "" else "no painting", objects, waiting)
	}
	if unset := flags_unset(sc, rows[:], flags[:]); len(unset) > 0 {
		fmt.printfln("  flags this room's objects wait on, set in no row: %v (give --flags)", strings.join(unset, " ", context.temp_allocator))
	}
	width := i32(0)
	for t in tiles do width = max(width, t.width)
	row_h := tiles[0].height + LABEL + NAME + GAP
	sheet := rl.GenImageColor(width + 2 * GAP, row_h * i32(len(rows)) + GAP, {36, 36, 44, 255})
	defer rl.UnloadImage(sheet)
	for row, ri in rows {
		y := GAP + i32(ri) * row_h
		rl.ImageDrawText(&sheet, fmt.ctprintf("%v", row.label), GAP, y + 4, 10, {224, 224, 232, 255})
		t := tiles[ri]
		rl.ImageDraw(&sheet, t, {0, 0, f32(t.width), f32(t.height)}, {f32(GAP), f32(y + LABEL), f32(t.width), f32(t.height)}, rl.WHITE)
		for f, fi in figures {
			rl.ImageDrawText(&sheet, fmt.ctprintf("%v", f.name), GAP + names[ri][fi], y + LABEL + t.height + 2, 10, {200, 200, 210, 255})
		}
	}
	if !rl.ExportImage(sheet, fmt.ctprintf("%v", out)) do return ui.fail("palette sheet: could not write %v", out)
	who := make([dynamic]string, context.temp_allocator)
	for f in figures do append(&who, f.name)
	fmt.printfln("wrote %v: %v row(s), %v people (%v), up to %v object sprite(s) a row; people as drawn, the game's people tint not applied",
		out, len(rows), len(figures), strings.join(who[:], " ", context.temp_allocator), drawn)
	return true
}

// A room's scene file: the path itself if it is one, else `<name>.scene`
// in the game --game names, or under the assets folder of the working
// folder or of a folder in it (a game: `<game>/assets`), or, when none of
// those has it, of the game the working folder is in (pixel.game_assets's
// rule: up to ten folders up). Review copies elsewhere are never taken. A
// name two games have is refused: name the file.
scene_file_for :: proc(what: string) -> (path: string, problem: string) {
	if strings.has_suffix(what, ".scene") {
		if os.exists(what) do return what, ""
		return "", fmt.tprintf("no file %v", what)
	}
	roots := make([dynamic]string, context.temp_allocator)
	if pixel.game_dir != "" {
		append(&roots, pixel.game_assets(""))
	} else {
		if os.is_dir("assets") do append(&roots, "assets")
		if infos, err := os.read_directory_by_path(".", -1, context.temp_allocator); err == nil {
			slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
			for fi in infos {
				dir := ui.path_join(fi.name, "assets")
				if fi.type == .Directory && os.is_dir(dir) do append(&roots, dir)
			}
		}
	}
	want := strings.concatenate({what, ".scene"}, context.temp_allocator)
	found := make([dynamic]string, context.temp_allocator)
	for root in roots {
		files := make([dynamic]ui.Entry, context.temp_allocator)
		defer ui.entries_destroy(&files)
		ui.list_tree(&files, root, {".scene"}, limit = 100000, depth = 8)
		for f in files do if ui.file_of(f.name) == want {
			append(&found, ui.path_join(root, f.name))
			break
		}
	}
	if len(found) == 0 && pixel.game_dir == "" {
		if up := pixel.game_assets("x"); up != "" {
			cwd, _ := os.get_working_directory(context.temp_allocator)
			root := filepath.rel(cwd, up, context.temp_allocator) or_else up
			files := make([dynamic]ui.Entry, context.temp_allocator)
			defer ui.entries_destroy(&files)
			ui.list_tree(&files, root, {".scene"}, limit = 100000, depth = 8)
			for f in files do if ui.file_of(f.name) == want {
				append(&found, ui.path_join(root, f.name))
				break
			}
		}
	}
	switch len(found) {
	case 0: return "", fmt.tprintf("no %v.scene under an assets folder here or in the game above; give --game <folder>", what)
	case 1: return found[0], ""
	}
	return "", fmt.tprintf("%v is a room in more than one game (%v): name its .scene, or give --game", what, strings.join(found[:], ", ", context.temp_allocator))
}
