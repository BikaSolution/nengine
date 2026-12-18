package nengine

import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

// A picture's legends against the palettes: the two checks a tool makes on a
// `.sprite` or a `.char` as text, before anything is loaded (nart's `palette
// check` and `convert`).
//
// They work on the text, line by line, so a fault can be named by its line
// and a conversion touches nothing but the colour on each `pal` line: the
// comments, the ramps and every pixel row stay byte for byte (a save through
// the loader would drop the comments).
//
// A legend is a `pal` line. In a `.sprite` it is one of the header lines,
// before the first `frame`; in a `.char` it may be anywhere, since a row of
// pixels never holds a space. A `.sprite`'s header may also say `palette
// <name>`, the palette it is shown in when it fills the screen.

Picture_Kind :: enum {
	Sprite,
	Character,
}

// What a picture's legends hold, line by line.
Picture_Legends :: struct {
	slots:       int, // legends written as slots (`pal X 6`)
	rgba_slots:  int, // RGBA legends whose colour is a slot, opaque: what convert rewrites
	transparent: int, // alpha 0: transparent, whatever the colour
	palette:     string, // the header's `palette <name>`, "" for none (temp)
	faults:      [dynamic]string, // `line N: ...`, in temp memory
}

// The legend lines of a picture's text, and the 1-based number of each.
@(private = "file")
legend_lines :: proc(text: string, kind: Picture_Kind, allocator := context.temp_allocator) -> (lines: [dynamic]string, at: [dynamic]int) {
	lines = make([dynamic]string, allocator)
	at = make([dynamic]int, allocator)
	rest := text
	n := 0
	for raw in strings.split_lines_iterator(&rest) {
		n += 1
		line := strings.trim_space(raw)
		if kind == .Sprite && starts_frame(line) do break
		// By its first word, split as the engine splits a line (any space).
		words := strings.fields(line, context.temp_allocator)
		if len(words) > 0 && (words[0] == "pal" || words[0] == "palette") {
			append(&lines, line)
			append(&at, n)
		}
	}
	return
}

// Every legend of a picture checked against the palettes: each must read
// (a slot in range, or a colour), and each colour that is not transparent
// must be one of the game's `slots` slots (its pixel limit), opaque: anything
// else would pass the screen's palette unmapped, or fail the game's load. A `palette <name>` header must be one name, and a name in
// `known` (the palettes the game has). With `strict`, an opaque slot colour
// still written as RGBA is a fault too (`nart palette check --slots`). A
// picture with frames and no legend at all is a fault: its pixels have no
// colours. The faults are in temp memory.
picture_legends_check :: proc(text: string, kind: Picture_Kind, known: []string, l: Limits, strict := false) -> (r: Picture_Legends) {
	slots := limits_slots(l)
	r.faults = make([dynamic]string, context.temp_allocator)
	lines, at := legend_lines(text, kind)
	legends, first_rgba := 0, 0
	for line in lines do if !strings.has_prefix(line, "palette") do legends += 1
	if legends == 0 {
		rest := text
		n := 0
		for raw in strings.split_lines_iterator(&rest) {
			n += 1
			if starts_frame(strings.trim_space(raw)) {
				append(&r.faults, fmt.tprintf("line %v: a frame, and no `pal` legend above it: its pixels have no colours", n))
				break
			}
		}
	}
	for line, i in lines {
		words := strings.fields(line, context.temp_allocator)
		if words[0] == "palette" {
			if kind != .Sprite do continue // a character has no palette of its own
			words = strings.fields(line_body(line, 2), context.temp_allocator) // as the loader reads it: no comment
			if len(words) != 2 || strings.contains_rune(words[1], '=') || strings.has_prefix(words[1], "#") {
				append(&r.faults, fmt.tprintf("line %v: a palette line is `palette <name>`: %q", at[i], line))
				continue
			}
			r.palette = words[1]
			found := false
			for k in known do if k == words[1] do found = true
			if !found do append(&r.faults, fmt.tprintf("line %v: palette %v: there is no %v.palette", at[i], words[1], words[1]))
			continue
		}
		legend := words[1:]
		if len(legend) == 0 {
			append(&r.faults, fmt.tprintf("line %v: a legend with no key: %q", at[i], line))
			continue
		}
		colour, reads := palette_colour(legend)
		if !reads {
			append(&r.faults, fmt.tprintf("line %v: pal %v: no colour, or a slot past %v: %q", at[i], legend[0], slots - 1, line))
			continue
		}
		if past, over := slot_past_limit(colour, l); over {
			append(&r.faults, fmt.tprintf("line %v: pal %v: %v", at[i], legend[0], past))
			continue
		}
		if legend_is_slot(legend) {
			r.slots += 1
			continue
		}
		if colour.a == 0 {
			r.transparent += 1
			continue
		}
		if _, is_slot := palette_slot(colour); is_slot && colour.a == 255 {
			r.rgba_slots += 1
			if r.rgba_slots == 1 do first_rgba = at[i]
			continue
		}
		append(&r.faults, fmt.tprintf("line %v: pal %v: %v is not one of the %v slots", at[i], legend[0], colour_words(colour), slots))
	}
	// One line a picture, not one a legend: a picture still in RGBA has dozens.
	if strict && r.rgba_slots > 0 {
		append(&r.faults, fmt.tprintf("%v legend(s) are slots written as RGBA, first at line %v (--slots; nart convert writes them as slots)", r.rgba_slots, first_rgba))
	}
	return
}

// Whether a legend's colour is a slot past the game's `slots` (its pixel
// limit), and the words that say so. Transparent is never past it.
slot_past_limit :: proc(colour: rl.Color, l: Limits) -> (what: string, over: bool) {
	if colour.a == 0 do return "", false
	slots := limits_slots(l)
	s, is_slot := palette_slot(colour)
	if !is_slot || s < slots do return "", false
	if !l.found do return fmt.tprintf("slot %v is past this game's %v slots (pixel limit %v: no game.limits)", s, slots, slot_bits(slots)), true
	return fmt.tprintf("slot %v is past this game's %v slots (pixel limit %v, game.limits)", s, slots, slot_bits(slots)), true
}

// The bits that hold `slots` slots: 4 for 16, 5 for 32, 6 for 64.
slot_bits :: proc(slots: int) -> int {
	b := 0
	for 1 << uint(b) < slots do b += 1
	return b
}

// The first legend of a picture's text whose colour is a slot past the
// game's `slots`, as `line N: pal X: slot S is past ...`; "" for none. What
// the loader says when it refuses the picture.
legend_past_limit :: proc(text: string, kind: Picture_Kind, l: Limits) -> string {
	lines, at := legend_lines(text, kind)
	for line, i in lines {
		words := strings.fields(line, context.temp_allocator)
		if words[0] != "pal" || len(words) < 2 do continue
		colour, reads := palette_colour(words[1:])
		if !reads do continue
		if past, over := slot_past_limit(colour, l); over do return fmt.tprintf("line %v: pal %v: %v", at[i], words[1], past)
	}
	return ""
}

// The line that ends a sprite's header: `frame N` (not `frames N`).
@(private = "file")
starts_frame :: proc(line: string) -> bool {
	return line == "frame" || strings.has_prefix(line, "frame ")
}

// `r,g,b,a`, as a legend writes it.
colour_words :: proc(c: rl.Color, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("%v,%v,%v,%v", c.r, c.g, c.b, c.a, allocator = allocator)
}

// A picture's text with every RGBA legend that is a slot, opaque, written as
// the slot's number (`pal X 170,85,0,255` -> `pal X 6`), and every other line
// as it was. Transparent legends stay RGBA. A legend that does not read, or
// a colour that is not one of the slots (or is a slot's colour, translucent),
// refuses the whole picture: `ok` is false, `out` is "", and `faults` names
// each such legend, its key and its colour. `changed` counts the legends
// rewritten. `out` is in `allocator`; the faults in temp memory.
picture_legends_to_slots :: proc(text: string, kind: Picture_Kind, l: Limits, allocator := context.allocator) -> (out: string, changed: int, faults: [dynamic]string, ok: bool) {
	slots := limits_slots(l)
	faults = make([dynamic]string, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	rest := text
	n := 0
	header := true
	for raw in strings.split_after_iterator(&rest, "\n") {
		n += 1
		body := strings.trim_right(raw, "\r\n")
		line := strings.trim_space(body)
		if kind == .Sprite && starts_frame(line) do header = false
		first := strings.fields(line, context.temp_allocator)
		if !header || len(first) == 0 || first[0] != "pal" {
			strings.write_string(&b, raw)
			continue
		}
		words := strings.fields(line, context.temp_allocator)
		legend := words[1:]
		colour, reads := palette_colour(legend)
		switch {
		case !reads:
			append(&faults, fmt.tprintf("line %v: pal %v: no colour on %q", n, legend[0], line))
		case legend_is_slot(legend), colour.a == 0:
			strings.write_string(&b, raw)
			continue
		}
		if !reads do continue
		slot, is_slot := palette_slot(colour)
		if !is_slot || colour.a != 255 || slot >= slots {
			append(&faults, fmt.tprintf("line %v: pal %v: %v is not one of the %v slots", n, legend[0], colour_words(colour), slots))
			continue
		}
		// The colour word, the first with commas, becomes the slot's number;
		// whatever stood around it (indent, a `#`, a comment) stays.
		word := ""
		for w in legend[1:] do if strings.contains_rune(w, ',') {word = w; break}
		at := strings.index(body, word)
		strings.write_string(&b, body[:at])
		fmt.sbprintf(&b, "%v", slot)
		strings.write_string(&b, raw[at + len(word):])
		changed += 1
	}
	if len(faults) > 0 do return "", 0, faults, false
	return strings.clone(strings.to_string(b), allocator), changed, faults, true
}
