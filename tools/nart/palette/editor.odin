package palette

import ne "../../../"
import "../../pixel"
import ui "../../ui"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

// The palette editor: one `.palette` file, the sixteen colours a screen
// shows (nengine's README, "Palettes"). A picture is drawn in slots; this is
// where a slot is told what to look like.
//
//   click a slot         choose it (up and down too)
//   click a colour       the chosen slot shows it: one of the card's 64
//   left, right          the chosen slot's colour, one EGA number down or up
//   the name box         what the slot is for ("the sky", "skin")
//   the pairs            every two slots dithered half and half: the tones
//                        the sixteen make between them. Hover one to read it
//   ^S save   ^Z undo   Esc ^B files
//
// No colour twice (20 Dec 2026): a slot whose colour another slot shows
// is outlined red in the list, and the fault (ne.palette_repeat_fault, the
// load's words) is written under the card; such a palette is never saved.
//
// Saving writes the file through ne.palette_file_text, so its comments stay
// where they were, and only when the text it writes reads back, through
// ne.parse_palette_file, as exactly this palette: a palette the game would
// refuse is never written.

Editor :: struct {
	path:    string,
	doc:     ne.Named_Palette,
	slot:    int, // the chosen slot
	text:    ui.Text_Input,
	history: ui.History,
	dirty:   bool,
	loaded:  bool,
	problem: string, // the file could not be read: why (owned); nothing is editable
	slots:   int, // the game's palette size (pixel.game_palette_slots)
	scroll:  f32, // the slot rows, when more than the window holds
	followed: int, // the slot the rows last scrolled to
	limits:  ne.Limits, // the game's, read at open: only its sizes and kept slots (no strings)
	made:    string, // what a new palette was made as, said once on the first frame (static)
}

// The outline of a slot whose colour another slot shows.
@(private = "file")
REPEAT :: rl.Color{230, 90, 80, 255}

open :: proc(e: ^Editor, path: string) -> bool {
	e^ = {path = strings.clone(path)}
	e.loaded = true
	limits, fault := pixel.game_limits(pixel.game_assets(path))
	e.slots = ne.limits_slots(limits)
	e.limits = limits
	e.limits.default_palette, e.limits.path = "", "" // temp memory: not kept
	e.followed = -1
	if fault != "" {
		// Its game's size is not known: nothing is opened for editing.
		e.problem = strings.clone(fault)
		return true
	}
	text, read := ne.read_data_file(path)
	if !read {
		// A palette that is not there yet: the card's own, at the game's size,
		// with the slots the game keeps for its boxes. A name that ends in a
		// light (`yard.night`) is that light's palette, with its kept colours,
		// a slot that shows one taking its own; any other is a base (a room's
		// day palette, the default, a host's), day's kept colours in it and
		// every light's avoided, as `nart palette new` makes them.
		e.doc = card(ui.base_name(path), e.slots)
		light, lit := ne.Light.Day, false
		if dot := strings.last_index_byte(e.doc.name, '.'); dot >= 0 {
			light, lit = ne.light_from_word(e.doc.name[dot + 1:])
			if !lit do light = .Day
		}
		ne.palette_set_kept(&e.doc.palette, limits, light)
		delete(ne.palette_unrepeat(&e.doc.palette, limits, e.slots, light, {} if lit else ~bit_set[ne.Light]{}))
		if limits.kept_named != {} {
			e.made = "new palette: a base (day's kept slots; every light's kept colours avoided)"
			if lit do e.made = LIT_WORDS[light]
		}
		e.dirty = true
		return true
	}
	np, problem, ok := ne.parse_palette_file(text, ui.base_name(path), e.slots)
	if !ok {
		e.problem = strings.clone(problem)
		return true
	}
	e.doc = np
	return true
}

close :: proc(e: ^Editor) {
	if !e.loaded do return
	ne.named_palette_destroy(&e.doc)
	ui.text_input_destroy(&e.text)
	ui.history_destroy(&e.history)
	delete(e.problem)
	delete(e.path)
	e^ = {}
}

// The card's own colours at the game's size (`slots`: ne.palette_card), the
// slots not yet named: a name says what a slot is for in the game, which the
// card's colour does not (and after one edit "light grey" would name a slot
// showing something else).
card :: proc(name: string, slots: int) -> (np: ne.Named_Palette) {
	np.name = strings.clone(name)
	np.size = slots
	np.palette = ne.palette_card(slots)
	return
}

// A slot's name as typed, as the file reads it back: its words joined by
// one space (parse_palette_file), so "the  sky" is saved as "the sky" and
// not refused as a name that would not read back. Temp memory.
slot_name :: proc(typed: string) -> string {
	return strings.join(strings.fields(typed, context.temp_allocator), " ", context.temp_allocator)
}

// The file a palette saves as, and whether it may: the text must read back
// (ne.parse_palette_file, against its file's name and the game's sixteen) as
// this very palette, every number and every slot's name. A name holding `#`
// would turn into a comment; that, a slot out of range or a missing name is
// `problem`, and nothing is written. Temp memory.
doc_text :: proc(np: ne.Named_Palette, file_name: string, slots: int) -> (text, problem: string, ok: bool) {
	text = ne.palette_file_text(np)
	back, why, read := ne.parse_palette_file(text, file_name, slots)
	if !read do return "", why, false
	defer ne.named_palette_destroy(&back)
	if back.size != np.size do return "", fmt.tprintf("it reads back with %v slots, not %v", back.size, np.size), false
	pal, got := np.palette, back.palette
	for i in 0 ..< np.size {
		if got[i] != pal[i] do return "", fmt.tprintf("slot %v reads back as %v, not %v", i, got[i], pal[i]), false
		if back.slots[i] != strings.trim_space(np.slots[i]) {
			return "", fmt.tprintf("slot %v's name reads back as %q, not %q (a # starts a comment)", i, back.slots[i], np.slots[i]), false
		}
	}
	return text, "", true
}

step :: proc(e: ^Editor, status: ^ui.Status) -> bool {
	if !e.loaded do return false
	switch ui.leave_answer() {
	case .Save:    if save(e, status) do return false
	case .Discard: return false
	case .None:
	}
	if e.made != "" {
		ui.say(status, "%v", e.made)
		e.made = ""
	}
	screen := [2]f32{f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())}
	rl.ClearBackground(ui.BG)
	ui.panel({0, 0, screen.x, 40})
	leaving := ui.back_button() && ui.leave_request(e.dirty, ui.file_of(e.path))
	ui.title_bar(e.doc.name if e.problem == "" else ui.base_name(e.path), e.path, e.dirty, screen.x - 10, ui.BACK_W)

	if e.problem != "" {
		ui.label(20, 60, fmt.tprintf("%v cannot be read, so it is not opened for editing:", ui.file_of(e.path)), ui.INK)
		ui.label(20, 84, e.problem, ui.GOLD)
		ui.label(20, 108, "nart palette check says the same; fix the line in a text editor.", ui.DIM, ui.SMALL)
		if !ui.typing(&e.text) && (ui.key_pressed(.ESCAPE) || ui.back_pressed()) do leaving = true
		ui.footer(status, "Esc ^B files")
		return !leaving
	}

	size := clamp(e.doc.size, 1, ne.PALETTE_SLOTS_MAX)
	e.slot = clamp(e.slot, 0, size - 1)

	// --- input ---
	if !ui.typing(&e.text) {
		if ui.key_pressed(.ESCAPE) && ui.leave_request(e.dirty, ui.file_of(e.path)) do leaving = true
		if ui.back_pressed() && ui.leave_request(e.dirty, ui.file_of(e.path)) do leaving = true
		if ui.undo_pressed() do step_back(e, status, false)
		if ui.redo_pressed() do step_back(e, status, true)
		if ui.save_pressed() do save(e, status)
		if ui.repeated(.DOWN) do e.slot = (e.slot + 1) % size
		if ui.repeated(.UP) do e.slot = (e.slot + size - 1) % size
		if ui.repeated(.RIGHT) do set_colour(e, (int(e.doc.palette[e.slot]) + 1) % 64)
		if ui.repeated(.LEFT) do set_colour(e, (int(e.doc.palette[e.slot]) + 63) % 64)
	}

	// --- the slots, down the left: scrolled, when more than the window holds ---
	ROW :: f32(30)
	top := f32(52)
	ui.label(12, i32(top), "slot  colour  ega   what it is for", ui.DIM, ui.SMALL)
	top += 18
	slots_w := f32(330)
	avail := max(screen.y - top - 44, ROW)
	content := f32(size) * ROW
	rows_box := rl.Rectangle{0, top, slots_w + 16, avail}
	if content > avail {
		if rl.CheckCollisionPointRec(ui.mouse(), rows_box) do e.scroll -= rl.GetMouseWheelMove() * ROW
		if e.slot != e.followed { // a slot chosen by key: bring it into view
			at := f32(e.slot) * ROW
			if at < e.scroll do e.scroll = at
			if at + ROW > e.scroll + avail do e.scroll = at + ROW - avail
			e.followed = e.slot
		}
		e.scroll = clamp(e.scroll, 0, content - avail)
		ui.scrollbar(rows_box, e.scroll, content)
	} else {
		e.scroll = 0
	}
	shown: [64]int // how many slots show each colour: more than one is a repeat
	for s in e.doc.palette[:size] do shown[s & 63] += 1
	rl.BeginScissorMode(i32(rows_box.x), i32(rows_box.y), i32(rows_box.width), i32(rows_box.height))
	for i in 0 ..< size {
		y := top + f32(i) * ROW - e.scroll
		if y + ROW < top || y > top + avail do continue
		row := rl.Rectangle{8, y, slots_w, ROW - 2}
		chosen := i == e.slot
		rl.DrawRectangleRec(row, {52, 52, 64, 255} if chosen else ui.PANEL)
		if chosen do rl.DrawRectangleLinesEx(row, 1, ui.GOLD)
		ui.label(14, i32(y + 8), fmt.tprintf("%2v", i), ui.INK if chosen else ui.DIM, ui.SMALL)
		sw := rl.Rectangle{40, y + 3, 40, ROW - 8}
		rl.DrawRectangleRec(sw, ne.ega_colour(e.doc.palette[i]))
		if shown[e.doc.palette[i] & 63] > 1 {
			rl.DrawRectangleLinesEx({sw.x - 2, sw.y - 2, sw.width + 4, sw.height + 4}, 2, REPEAT)
		} else {
			rl.DrawRectangleLinesEx(sw, 1, ui.EDGE)
		}
		ui.label(88, i32(y + 8), fmt.tprintf("%2v", e.doc.palette[i]), ui.INK, ui.SMALL)
		name_box := rl.Rectangle{116, y + 3, slots_w - 112, ROW - 8}
		if out, done := ui.text_field(&e.text, name_box, fmt.tprintf("slot.%v", i), e.doc.slots[i]); done {
			name := slot_name(out)
			if name != e.doc.slots[i] {
				mark(e)
				delete(e.doc.slots[i])
				e.doc.slots[i] = strings.clone(name)
				e.dirty = true
			}
		}
		if rl.CheckCollisionPointRec(ui.mouse(), {row.x, row.y, name_box.x - row.x, row.height}) && ui.mouse_pressed(.LEFT) {
			e.slot = i
			e.followed = i // chosen by the mouse: it is in view already
		}
	}
	rl.EndScissorMode()

	// --- the card's sixty-four, to the right: one click sets the chosen slot ---
	x0 := slots_w + 28
	ui.label(i32(x0), 52, fmt.tprintf("the card's 64: slot %v shows ega %v", e.slot, e.doc.palette[e.slot]), ui.DIM, ui.SMALL)
	CELL :: f32(30)
	gy := f32(70)
	pal := e.doc.palette
	for n in 0 ..< 64 {
		r := rl.Rectangle{x0 + f32(n % 8) * (CELL + 2), gy + f32(n / 8) * (CELL + 2), CELL, CELL}
		rl.DrawRectangleRec(r, ne.ega_colour(u8(n)))
		used := false
		for s in pal[:size] do if int(s) == n do used = true
		if int(pal[e.slot]) == n {
			rl.DrawRectangleLinesEx(r, 3, ui.GOLD)
		} else if used {
			rl.DrawRectangleLinesEx(r, 1, ui.INK) // another slot shows it
		}
		if rl.CheckCollisionPointRec(ui.mouse(), r) {
			ui.say(status, "ega %v: %v", n, ne.colour_to_hex(ne.ega_colour(u8(n))))
			if ui.mouse_pressed(.LEFT) do set_colour(e, n)
		}
	}

	// --- a repeat, in the load's words, under the card ---
	if fault := ne.palette_repeat_fault(e.limits, pal, size); fault != "" {
		ui.label(i32(x0), i32(gy + 8 * (CELL + 2) + 6), "will not save:", REPEAT, ui.SMALL)
		ui.label(i32(x0), i32(gy + 8 * (CELL + 2) + 24), fault, REPEAT, ui.SMALL)
	}

	// --- the pairs: every two slots dithered half and half ---
	px0 := x0 + 8 * (CELL + 2) + 24
	ui.label(i32(px0), 52, "the pairs, half and half", ui.DIM, ui.SMALL)
	PAIR := clamp((screen.x - px0 - 12) / f32(size), 4, 22) // 4 a cell fits all 64 in a 1024-wide window
	for i in 0 ..< size {
		for j in 0 ..< size {
			if j < i do continue
			r := rl.Rectangle{px0 + f32(j) * PAIR, 70 + f32(i) * PAIR, PAIR - 1, PAIR - 1}
			a, b := ne.ega_colour(pal[i]), ne.ega_colour(pal[j])
			for py in 0 ..< i32(r.height) {
				for pxl in 0 ..< i32(r.width) {
					rl.DrawPixel(i32(r.x) + pxl, i32(r.y) + py, a if (pxl + py) % 2 == 0 else b)
				}
			}
			if i == e.slot || j == e.slot do rl.DrawRectangleLinesEx(r, 1, ui.GOLD)
			if rl.CheckCollisionPointRec(ui.mouse(), r) {
				seen := ne.palette_blend(a, b, 0.5)
				ui.say(status, "slot %v + slot %v reads as %v", i, j, ne.colour_to_hex(seen))
			}
		}
	}

	ui.footer(status, KEYS)
	return !leaving
}

// What a new palette named for a light was made as (Editor.made).
@(private = "file")
LIT_WORDS := [ne.Light]string {
	.Day     = "new palette: day's (its kept slots; a slot showing one moved)",
	.Sunset  = "new palette: sunset's (its kept slots; a slot showing one moved)",
	.Night   = "new palette: night's (its kept slots; a slot showing one moved)",
	.Sunrise = "new palette: sunrise's (its kept slots; a slot showing one moved)",
}

KEYS :: "click slot  up/down slot  click colour  left/right colour  ^S save  ^Z undo  Esc ^B files"

@(private = "file")
set_colour :: proc(e: ^Editor, n: int) {
	if int(e.doc.palette[e.slot]) == n do return
	mark(e)
	e.doc.palette[e.slot] = u8(n)
	e.dirty = true
}

@(private)
save :: proc(e: ^Editor, status: ^ui.Status) -> bool {
	text, problem, ok := doc_text(e.doc, ui.base_name(e.path), e.slots)
	if !ok {
		ui.say(status, "not saved: %v", problem)
		return false
	}
	// The slots the game keeps for its boxes: a palette the game would refuse
	// is never saved (limits.odin, `kept`).
	limits, _ := pixel.game_limits(pixel.game_assets(e.path))
	if fault := ne.palette_kept_fault(limits, e.doc.palette); fault != "" {
		ui.say(status, "not saved: %v", fault)
		return false
	}
	// No colour twice: the load's check, in its words, with the lines the
	// file would have (limits.odin, palette_repeat_fault).
	written, _, _ := ne.parse_palette_file(text, ui.base_name(e.path), e.slots)
	defer ne.named_palette_destroy(&written)
	if fault := ne.palette_repeat_fault(limits, e.doc.palette, e.doc.size, written.lines[:]); fault != "" {
		ui.say(status, "not saved: %v", fault)
		return false
	}
	// The game's default is a base: every light's kept slots are set into it
	// (the game's built check, its words).
	if e.doc.name == ne.limits_default_name(limits) {
		if fault, l := ne.palette_base_fault(limits, e.doc.palette, e.doc.size, written.lines[:], ui.file_of(e.path)); fault != "" {
			ui.say(status, "not saved: the default under a close-up, a card or a cut shot at %v: %v", ne.light_word(l), fault)
			return false
		}
	}
	if !ne.write_data_file(e.path, text) {
		ui.say(status, "could not write %v", e.path)
		return false
	}
	e.dirty = false
	ui.say(status, "saved %v", e.path)
	return true
}

@(private = "file")
mark :: proc(e: ^Editor) {
	ui.history_mark(&e.history, ne.palette_file_text(e.doc))
}

@(private = "file")
step_back :: proc(e: ^Editor, status: ^ui.Status, forward: bool) {
	now := ne.palette_file_text(e.doc)
	step: string
	ok: bool
	if forward {
		step, ok = ui.history_redo(&e.history, now)
	} else {
		step, ok = ui.history_undo(&e.history, now)
	}
	if !ok {
		ui.say(status, "nothing to redo" if forward else "nothing to undo")
		return
	}
	defer ui.history_done(step)
	back, _, good := ne.parse_palette_file(step, "", e.slots)
	if !good do return
	ne.named_palette_destroy(&e.doc)
	e.doc = back
	e.dirty = true
	ui.say(status, "redone" if forward else "undone")
}

// Used by the CLI and the browser: a new palette file, the card's own.
write_blank :: proc(path, name: string) -> bool {
	np := card(name, pixel.game_palette_slots(pixel.game_assets(path)))
	defer ne.named_palette_destroy(&np)
	return ne.write_data_file(path, ne.palette_file_text(np))
}

// For the file browser: the slots' numbers.
detail :: proc(path: string) -> string {
	text, read := ne.read_data_file(path)
	if !read do return "unreadable"
	np, _, ok := ne.parse_palette_file(text, ui.base_name(path), pixel.game_palette_slots(pixel.game_assets(path)))
	if !ok do return "does not read"
	defer ne.named_palette_destroy(&np)
	return fmt.aprintf("%v slots", np.size)
}

// The browser's preview pane: the sixteen as swatches, with their names.
preview :: proc(path: string, area: rl.Rectangle) -> bool {
	text, read := ne.read_data_file(path)
	if !read do return false
	np, _, ok := ne.parse_palette_file(text, ui.base_name(path), pixel.game_palette_slots(pixel.game_assets(path)))
	if !ok do return false
	defer ne.named_palette_destroy(&np)
	row := clamp(area.height / f32(max(np.size, 1)), 10, 24)
	for i in 0 ..< np.size {
		y := area.y + f32(i) * row
		if y + row > area.y + area.height do break
		rl.DrawRectangleRec({area.x + 8, y + 1, 30, row - 2}, ne.ega_colour(np.palette[i]))
		ui.label(i32(area.x + 46), i32(y + row / 2) - 5, fmt.tprintf("%2v  ega %2v  %v", i, np.palette[i], np.slots[i]), ui.INK, ui.SMALL)
	}
	return true
}
