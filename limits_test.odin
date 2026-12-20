package nengine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// A limits file reads 4-6, 5-6 and 6-6, with or without a default palette.
@(test)
a_limits_file_reads_the_built_limits :: proc(t: ^testing.T) {
	for bits in ([]int{4, 5, 6}) {
		text := fmt.tprintf("# nengine limits\npixel_limit %v # bits\npalette_limit 6\n\ndefault_palette house\n", bits)
		l, problem, ok := parse_limits_file(text)
		testing.expect(t, ok, problem)
		testing.expect_value(t, l.pixel, bits)
		testing.expect_value(t, l.palette, 6)
		testing.expect_value(t, l.default_palette, "house")
		testing.expect_value(t, limits_slots(l), 1 << uint(bits))
		testing.expect_value(t, limits_text(l), fmt.tprintf("%v-6", bits))
		testing.expect_value(t, l.default_line, 5)
		testing.expect(t, !l.found) // parsed text, not a file read
		limits_destroy(&l)
	}
	none: Limits // no file: 4-6
	testing.expect_value(t, limits_slots(none), 16)
	testing.expect_value(t, limits_text(none), "4-6")
	testing.expect_value(t, assets_slots(nil), 16)
}

// Every limit not built is read, checked and refused, with the line.
@(test)
a_limits_file_refuses_what_is_not_built :: proc(t: ^testing.T) {
	cases := [][2]string {
		{"pixel_limit 3\npalette_limit 6\n", "line 1: pixel_limit 3: a pixel holds 4, 5 or 6 bits (16, 32 or 64 slots)"},
		{"pixel_limit 7\npalette_limit 6\n", "line 1: pixel_limit 7: a pixel holds 4, 5 or 6 bits (16, 32 or 64 slots)"},
		{"pixel_limit 4\npalette_limit 7\n", "line 2: palette_limit 7: not built yet; the engine has only 6 (the EGA card's 64 colours)"},
		{"pixel_limit 4\npalette_limit 5\n", "line 2: palette_limit 5: not built yet; the engine has only 6 (the EGA card's 64 colours)"},
		{"pixel_limit four\npalette_limit 6\n", "line 1: pixel_limit four: not a number of bits"},
		{"pixel_limit 4\npalette_limit 6\npixel_limit 5\n", "line 3: pixel_limit again (first on line 1)"},
		{"pixel_limit 4\npalette_limit 6\ncolours 16\n", "line 3: \"colours\" is not a limits line (pixel_limit, palette_limit, default_palette, kept)"},
		{"pixel_limit 4 6\npalette_limit 6\n", "line 1: a pixel_limit line is `pixel_limit <bits>`"},
		{"palette_limit 6\n", "no `pixel_limit <bits>` line"},
		{"pixel_limit 5\n", "no `palette_limit <bits>` line"},
		{"", "no `pixel_limit <bits>` line"},
		{"# only a comment\n\n", "no `pixel_limit <bits>` line"},
		{"pixel_limit +5\npalette_limit 6\n", "line 1: pixel_limit +5: not a number of bits"},
		{"pixel_limit 5_\npalette_limit 6\n", "line 1: pixel_limit 5_: not a number of bits"},
		{"pixel_limit 5\npalette_limit 0x6\n", "line 2: palette_limit 0x6: not a number of bits"},
		{"pixel_limit 4\npalette_limit 6\ndefault_palette\n", "line 3: a default_palette line is `default_palette <name>`"},
	}
	for c in cases {
		_, problem, ok := parse_limits_file(c[0])
		testing.expect(t, !ok, c[0])
		testing.expect_value(t, problem, c[1])
	}
}

// The canvas keys: slots 0-15 are the card's sixteen exactly (a sixteen-slot
// game's pictures are held as they always were); 16-63 are the rest of the
// card in CARD_ORDER with every channel one step off its level, so no EGA or
// six-bit VGA colour is a key past 15, and every key is its own.
@(test)
the_slot_keys_are_unique_and_off_every_grid :: proc(t: ^testing.T) {
	seen: [64]bool
	for n in CARD_ORDER {
		testing.expect(t, !seen[n], "CARD_ORDER gives an EGA number twice")
		seen[n] = true
	}
	for c, i in BEGA {
		testing.expect_value(t, SLOT_KEYS[i], c)
		testing.expect_value(t, CARD_ORDER[i], BEGA_INDICES[i])
	}
	nudge :: proc(v: u8) -> u8 {return v ~ 1}
	for i in 16 ..< 64 {
		e := ega_colour(CARD_ORDER[i])
		k := SLOT_KEYS[i]
		testing.expect_value(t, k, rl.Color{nudge(e.r), nudge(e.g), nudge(e.b), 255})
		_, is_ega := ega_index(k)
		testing.expect(t, !is_ega, fmt.tprintf("key %v is an EGA colour", i))
		testing.expect(t, vga_quantise(k) != k, fmt.tprintf("key %v is on the VGA grid", i))
		for m in Palette_Mode do if m != .BEGA do testing.expect(t, !palette_mode_allows(m, k, PALETTE_SLOTS), fmt.tprintf("key %v allowed in %v", i, m))
		for j in 0 ..< i do testing.expect(t, SLOT_KEYS[j] != k, fmt.tprintf("keys %v and %v are one colour", j, i))
		s, ok := palette_slot(k)
		testing.expect(t, ok)
		testing.expect_value(t, s, i)
	}
	// The card at each size: its first numbers, every colour once at 64.
	testing.expect_value(t, palette_card(16), PALETTE_DEFAULT)
	c32 := palette_card(32)
	testing.expect_value(t, c32[16], 6)
	testing.expect_value(t, c32[32], 0)
	all := palette_card(64)
	for n, i in all do testing.expect_value(t, n, CARD_ORDER[i])
}

// A key past 15 is drawn through the palette like any slot (the pass maps
// every key), and the default of a game with no default palette shows it as
// the card's colour.
@(test)
a_slot_past_fifteen_is_mapped :: proc(t: ^testing.T) {
	img := rl.GenImageColor(3, 1, SLOT_KEYS[20])
	defer rl.UnloadImage(img)
	px := ([^]rl.Color)(img.data)
	px[1] = SLOT_KEYS[63]
	px[2] = BEGA[6]
	p := palette_card(64)
	p[20] = 4
	palette_apply(&img, p)
	testing.expect_value(t, px[0], ega_colour(4))
	testing.expect_value(t, px[1], ega_colour(CARD_ORDER[63]))
	testing.expect_value(t, px[2], BEGA[6])
	testing.expect_value(t, palette_map_colour(palette_card(32), SLOT_KEYS[31]), ega_colour(CARD_ORDER[31]))

	a: Assets
	a.limits.pixel = 5
	def, name := palette_default(&a)
	testing.expect_value(t, def, palette_card(32))
	testing.expect_value(t, name, "")
}

// The mode helpers in bEGA offer, allow and snap to the game's slots only.
@(test)
bega_is_the_games_slots :: proc(t: ^testing.T) {
	buf: [64]rl.Color
	testing.expect_value(t, len(palette_swatches(.BEGA, &buf, PALETTE_SLOTS)), 16)
	testing.expect_value(t, len(palette_swatches(.BEGA, &buf, 32)), 32)
	testing.expect_value(t, palette_swatches(.BEGA, &buf, 64)[40], SLOT_KEYS[40])
	testing.expect(t, !palette_mode_allows(.BEGA, SLOT_KEYS[20], PALETTE_SLOTS))
	testing.expect(t, palette_mode_allows(.BEGA, SLOT_KEYS[20], 32))
	testing.expect(t, !palette_mode_allows(.BEGA, SLOT_KEYS[40], 32))
	// EGA 38, an orange: no slot of sixteen; a slot of 64 is near it.
	orange := ega_colour(38)
	testing.expect(t, palette_mode_snap(.BEGA, orange, PALETTE_SLOTS) != SLOT_KEYS[46])
	testing.expect_value(t, palette_mode_snap(.BEGA, orange, 64), SLOT_KEYS[46])
	d := sprite_data_new("seed", 1, 1, 1)
	defer sprite_data_destroy(&d)
	sprite_data_set_mode(&d, .BEGA, 32)
	testing.expect_value(t, len(d.palette), 33) // transparent, then the 32
	testing.expect_value(t, d.palette[32].color, SLOT_KEYS[31])
}

// A legend past the game's slots: `pal X 20` reads (a key), and is a fault
// in a sixteen-slot game's check and refused by its load, with the line.
@(test)
a_legend_past_the_games_slots_is_refused :: proc(t: ^testing.T) {
	text := "# nengine sprite\nsprite high\nsize 2 1\nframes 1\nmode bega\npal . 0,0,0,0\npal X 6\npal Y 20\nframe 0\nXY\n"
	words := strings.fields("pal Y 20", context.temp_allocator)
	c, ok := palette_colour(words[1:])
	testing.expect(t, ok)
	testing.expect_value(t, c, SLOT_KEYS[20])
	over := []string{"pal", "Y", "64"}
	_, ok = palette_colour(over[1:])
	testing.expect(t, !ok)

	g16, g32 := Limits{pixel = 4, palette = 6, found = true}, Limits{pixel = 5, palette = 6, found = true}
	r := picture_legends_check(text, .Sprite, nil, g16)
	testing.expect_value(t, len(r.faults), 1)
	if len(r.faults) == 1 do testing.expect_value(t, r.faults[0], "line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4, game.limits)")
	r32 := picture_legends_check(text, .Sprite, nil, g32)
	testing.expect_value(t, len(r32.faults), 0)
	testing.expect_value(t, r32.slots, 2)
	testing.expect_value(t, legend_past_limit(text, .Sprite, g16), "line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4, game.limits)")
	// With no game.limits found, the fault says so (4-6 is assumed).
	testing.expect_value(t, legend_past_limit(text, .Sprite, Limits{}), "line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4: no game.limits)")
	testing.expect_value(t, legend_past_limit(text, .Sprite, g32), "")
	// An RGBA legend that is a key past the game's slots is not one of them.
	rgba := "# nengine sprite\nsprite high\nsize 1 1\nframes 1\nmode bega\npal Y 1,171,254,255\nframe 0\nY\n"
	_, _, faults, converted := picture_legends_to_slots(rgba, .Sprite, g16)
	testing.expect(t, !converted)
	testing.expect_value(t, len(faults), 1)
	out, changed, _, ok32 := picture_legends_to_slots(rgba, .Sprite, g32, context.temp_allocator)
	testing.expect(t, ok32)
	testing.expect_value(t, changed, 1)
	testing.expect(t, strings.contains(out, "pal Y 20\n"), out)

	// The load: a palette problem with the file and the line; none at 5-6.
	dir := limits_folder(t)
	defer os.remove_all(dir)
	path := strings.concatenate({dir, "/high.sprite"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)text) == nil)
	d, read := load_sprite_data(path)
	testing.expect(t, read)
	defer sprite_data_destroy(&d)
	a: Assets
	defer assets_destroy(&a)
	a.limits.found = true // as if read from the game's file
	testing.expect(t, !assets_slots_held(&a, path, .Sprite, d.palette[:]))
	testing.expect_value(t, len(a.palette_problems), 1)
	if len(a.palette_problems) == 1 {
		testing.expect_value(t, a.palette_problems[0], fmt.tprintf("%v: line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4, game.limits)", path))
	}
	w: World
	_, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	b: Assets
	defer assets_destroy(&b)
	b.limits.pixel = 5
	testing.expect(t, assets_slots_held(&b, path, .Sprite, d.palette[:]))
	testing.expect_value(t, len(b.palette_problems), 0)
	// A limits file that did not read: nothing is held to a size nobody set.
	broken: Assets
	defer assets_destroy(&broken)
	broken.limits_broken = true
	testing.expect(t, assets_slots_held(&broken, path, .Sprite, d.palette[:]))
	testing.expect_value(t, len(broken.palette_problems), 0)
	// No game.limits was read: the fault says 4-6 was assumed, not set.
	none: Assets
	defer assets_destroy(&none)
	testing.expect(t, !assets_slots_held(&none, path, .Sprite, d.palette[:]))
	if len(none.palette_problems) == 1 {
		testing.expect_value(t, none.palette_problems[0], fmt.tprintf("%v: line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4: no game.limits)", path))
	}
}

// A character is held to the game's slots as a sprite is: a pose drawn at
// 32 slots fails to load into a game of 16, with the file and the line.
@(test)
a_character_past_the_games_slots_is_refused :: proc(t: ^testing.T) {
	dir := limits_folder(t)
	defer os.remove_all(dir)
	c := character_new("diver", 2, 2)
	defer character_destroy(&c)
	c.mode = .BEGA
	c.slot_legends = true
	character_add_part(&c, "front", 32)
	path := strings.concatenate({dir, "/diver.char"}, context.temp_allocator)
	testing.expect(t, save_character(&c, path))
	a: Assets
	defer assets_destroy(&a)
	a.limits.found = true
	testing.expect(t, !assets_load_character(&a, path))
	testing.expect_value(t, len(a.palette_problems), 1)
	if len(a.palette_problems) == 1 {
		testing.expect(t, strings.contains(a.palette_problems[0], ": slot 16 is past this game's 16 slots (pixel limit 4, game.limits)"), a.palette_problems[0])
		testing.expect(t, strings.has_prefix(a.palette_problems[0], fmt.tprintf("%v: line ", path)), a.palette_problems[0])
	}
	b: Assets
	defer assets_destroy(&b)
	b.limits.pixel = 5 // held at 32 (not loaded: a loaded pose is a texture, and a test has no window)
	for &part in c.parts do testing.expect(t, assets_slots_held(&b, path, .Character, part.data.palette[:]))
	testing.expect_value(t, len(b.palette_problems), 0)
}

// The folder's game.limits is read before anything else in it: the
// palettes load at its size, and its default names the fallback. A bad file
// is a palette problem.
@(test)
the_assets_folder_reads_its_limits_first :: proc(t: ^testing.T) {
	dir := limits_folder(t)
	defer os.remove_all(dir)
	write :: proc(t: ^testing.T, dir, file, text: string) {
		path := strings.concatenate({dir, "/", file}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(path, transmute([]u8)text) == nil)
	}
	pal := strings.builder_make(context.temp_allocator)
	strings.write_string(&pal, "palette house\n")
	for i in 0 ..< 32 do fmt.sbprintf(&pal, "slot %v %v\n", i, CARD_ORDER[i])
	write(t, dir, "house.palette", strings.to_string(pal))
	write(t, dir, LIMITS_FILE, "pixel_limit 5\npalette_limit 6\ndefault_palette house\n")
	a: Assets
	testing.expect_value(t, assets_load_folder(&a, dir), 1)
	testing.expect_value(t, len(a.palette_problems), 0)
	testing.expect_value(t, assets_slots(&a), 32)
	testing.expect_value(t, map_slots, 32) // the map shaders' size, known at load (ride.odin)
	def, name := palette_default(&a)
	testing.expect_value(t, name, "house")
	testing.expect_value(t, def, palette_card(32))
	w: World
	_, fine := palette_names_check(&w, &a)
	testing.expect(t, fine)
	assets_destroy(&a)

	// A file that does not read is the one fault, first, as `limits:`: the
	// 32-slot palette is not also blamed on a size nobody set.
	write(t, dir, LIMITS_FILE, "pixel_limit 7\npalette_limit 6\n")
	b: Assets
	defer assets_destroy(&b)
	assets_load_folder(&b, dir)
	testing.expect_value(t, len(b.palette_problems), 1)
	if len(b.palette_problems) >= 1 {
		testing.expect_value(t, b.palette_problems[0], fmt.tprintf("limits: %v/game.limits: line 1: pixel_limit 7: a pixel holds 4, 5 or 6 bits (16, 32 or 64 slots)", dir))
	}
	problem, fine2 := palette_names_check(&w, &b)
	testing.expect(t, !fine2)
	testing.expect(t, strings.has_prefix(problem, "limits: "), problem)

	// A default palette with no file: the file and its line.
	write(t, dir, LIMITS_FILE, "pixel_limit 5\npalette_limit 6\ndefault_palette nosuch\n")
	m: Assets
	defer assets_destroy(&m)
	assets_load_folder(&m, dir)
	testing.expect(t, m.limits.found)
	problem3, fine3 := palette_names_check(&w, &m)
	testing.expect(t, !fine3)
	testing.expect_value(t, problem3, fmt.tprintf("%v/game.limits: line 3: default_palette nosuch: there is no nosuch.palette", dir))
}

// A screen audited at the game's size: a key past it is a stray, named.
@(test)
the_audit_holds_the_games_size :: proc(t: ^testing.T) {
	img := rl.GenImageColor(4, 1, BEGA[2])
	defer rl.UnloadImage(img)
	px := ([^]rl.Color)(img.data)
	px[3] = SLOT_KEYS[20]
	r := palette_audit_image(img, PALETTE_DEFAULT, PALETTE_SLOTS)
	defer palette_report_destroy(&r)
	testing.expect_value(t, len(r.strays), 1)
	if len(r.strays) == 1 {
		testing.expect_value(t, r.strays[0].slot, 20)
		testing.expect_value(t, r.strays[0].pixels, 1)
	}
	r32 := palette_audit_image(img, palette_card(32), 32)
	defer palette_report_destroy(&r32)
	testing.expect_value(t, len(r32.strays), 0)
	testing.expect_value(t, r32.shown, 2)
}

// A palette past sixteen in a folder with no game.limits: the line says no
// game.limits was found, as a picture's does.
@(test)
a_palette_past_sixteen_with_no_limits_says_so :: proc(t: ^testing.T) {
	dir := limits_folder(t)
	defer os.remove_all(dir)
	pal := strings.builder_make(context.temp_allocator)
	strings.write_string(&pal, "palette wide\n")
	for i in 0 ..< 32 do fmt.sbprintf(&pal, "slot %v %v\n", i, CARD_ORDER[i])
	path := fmt.tprintf("%v/wide.palette", dir)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)strings.to_string(pal)) == nil)
	a: Assets
	defer assets_destroy(&a)
	assets_load_folder(&a, dir)
	testing.expect_value(t, len(a.palette_problems), 1)
	if len(a.palette_problems) >= 1 {
		testing.expect_value(t, a.palette_problems[0], fmt.tprintf("%v: line 18: slot 16 is past this game's 16 (0-15; pixel limit 4: no game.limits)", path))
	}
	testing.expect_value(t, map_slots, 16)
}

@(private = "file")
limits_folder :: proc(t: ^testing.T) -> string {
	tmp, err := os.temp_directory(context.temp_allocator)
	testing.expect(t, err == nil)
	dir, err2 := os.make_directory_temp(tmp, fmt.tprintf("nengine_limits_%v_*", os.get_pid()), context.temp_allocator)
	testing.expect(t, err2 == nil)
	return dir
}

// A key of slot 16 or past is a marker, not a colour: a picture is written
// with it as the slot's number even where its other legends stay RGBA.
@(test)
a_high_key_is_written_as_its_slot :: proc(t: ^testing.T) {
	d := sprite_data_new("high", 2, 1, 1)
	defer sprite_data_destroy(&d)
	append(&d.palette, Palette_Entry{'X', BEGA[6]}, Palette_Entry{'Y', SLOT_KEYS[20]})
	text := sprite_data_text(&d)
	testing.expect(t, strings.contains(text, "pal X 170,85,0,255\n"), text) // not in slots: as it was
	testing.expect(t, strings.contains(text, "pal Y 20\n"), text)
}
