package nengine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// A night palette that changes two slots: blue (1) to EGA 8 and light grey
// (7) to EGA 24, each a colour no other slot shows (no colour twice).
@(private = "file")
night_test :: proc() -> Palette {
	p := PALETTE_DEFAULT
	p[1], p[7] = 8, 24
	return p
}

@(private = "file")
NIGHT_TEST_FILE :: `# nengine palette
palette yard_night
slot 0 0 black
slot 1 8 the sky
slot 2 2
slot 3 3
slot 4 4
slot 5 5
slot 6 20 brown
slot 7 24
slot 8 56
slot 9 57
slot 10 58
slot 11 59
slot 12 60
slot 13 61
slot 14 62
slot 15 63 white   # a comment after a name
`

// The default with one slot moved: slot `slot` shown as EGA `ega`.
@(private = "file")
moved :: proc(slot: int, ega: u8) -> Palette {
	p := PALETTE_DEFAULT
	p[slot] = ega
	return p
}

// A palette put straight into the assets, as if loaded from its file.
@(private = "file")
add_palette :: proc(a: ^Assets, name: string, p: Palette) {
	if a.palettes == nil do a.palettes = make(map[string]Named_Palette)
	a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
}

// Where `!palette` would say the screen's palette came from.
@(private = "file")
said :: proc(w: ^World) -> string {
	b := strings.builder_make(context.temp_allocator)
	screen_palette_now(w, &b)
	return strings.to_string(b)
}

@(test)
the_default_palette_shows_every_slot_as_stored :: proc(t: ^testing.T) {
	def := PALETTE_DEFAULT
	for n, i in BEGA_INDICES do testing.expect_value(t, def[i], n)
	for n in def[PALETTE_SLOTS:] do testing.expect_value(t, n, 0)
	testing.expect_value(t, palette_card(PALETTE_SLOTS), PALETTE_DEFAULT) // a sixteen-slot game's card is the default
	shown := palette_colours(PALETTE_DEFAULT)
	for c, i in BEGA {
		testing.expect_value(t, slot_key(i), c)
		testing.expect_value(t, shown[i], c)
		testing.expect_value(t, palette_map_colour(PALETTE_DEFAULT, c), c)
		s, ok := palette_slot(c)
		testing.expect(t, ok)
		testing.expect_value(t, s, i)
	}
}

@(test)
a_palette_changes_its_slots_and_nothing_else :: proc(t: ^testing.T) {
	testing.expect_value(t, palette_map_colour(night_test(), BEGA[1]), ega_colour(8))
	half := BEGA[7]
	half.a = 128
	want := ega_colour(24)
	want.a = 128
	testing.expect_value(t, palette_map_colour(night_test(), half), want) // alpha kept
	testing.expect_value(t, palette_map_colour(night_test(), BEGA[6]), BEGA[6])
	// A colour that is not a slot passes through, even one a step off a slot.
	for c in ([]rl.Color{{10, 9, 12, 255}, {0, 0, 0xAB, 255}, {200, 168, 90, 255}}) {
		testing.expect_value(t, palette_map_colour(night_test(), c), c)
		_, is_slot := palette_slot(c)
		testing.expect(t, !is_slot)
	}
}

@(test)
the_cpu_twin_maps_a_picture :: proc(t: ^testing.T) {
	img := rl.GenImageColor(4, 2, BEGA[1])
	defer rl.UnloadImage(img)
	px := ([^]rl.Color)(img.data)
	px[1] = BEGA[7]
	px[2] = {10, 9, 12, 255} // not a slot
	px[3] = BEGA[15]
	before: [8]rl.Color
	copy(before[:], px[:8])

	palette_apply(&img, PALETTE_DEFAULT) // the default changes nothing at all
	px = ([^]rl.Color)(img.data)
	for i in 0 ..< 8 do testing.expect_value(t, px[i], before[i])

	palette_apply(&img, night_test())
	px = ([^]rl.Color)(img.data)
	testing.expect_value(t, px[0], ega_colour(8))
	testing.expect_value(t, px[1], ega_colour(24))
	testing.expect_value(t, px[2], rl.Color{10, 9, 12, 255})
	testing.expect_value(t, px[3], BEGA[15])
}

// A palette may show the card's own colour of one slot in another: a picture
// shown in it goes back to its slots, not to the card's.
@(test)
a_shown_picture_goes_back_to_its_slots :: proc(t: ^testing.T) {
	img := rl.GenImageColor(4, 1, BEGA[1])
	defer rl.UnloadImage(img)
	px := ([^]rl.Color)(img.data)
	px[1], px[2], px[3] = BEGA[10], BEGA[13], {10, 9, 12, 255} // the last is not a slot
	before: [4]rl.Color
	copy(before[:], px[:4])
	p := PALETTE_DEFAULT
	p[10], p[13] = 55, 58 // slot 13 shows the card's slot 10
	palette_apply(&img, p)
	palette_unapply(&img, p)
	px = ([^]rl.Color)(img.data)
	for i in 0 ..< 4 do testing.expect_value(t, px[i], before[i])
}

@(test)
a_palette_file_is_read_and_written :: proc(t: ^testing.T) {
	p, problem, ok := parse_palette_file(NIGHT_TEST_FILE, "yard_night", PALETTE_SLOTS)
	testing.expect(t, ok, problem)
	defer named_palette_destroy(&p)
	testing.expect_value(t, p.name, "yard_night")
	testing.expect_value(t, p.palette, night_test())
	testing.expect_value(t, p.slots[1], "the sky")
	testing.expect_value(t, p.slots[2], "")
	testing.expect_value(t, p.slots[15], "white")

	text := palette_file_text(p)
	again, problem2, ok2 := parse_palette_file(text, "yard_night", PALETTE_SLOTS)
	testing.expect(t, ok2, problem2)
	defer named_palette_destroy(&again)
	testing.expect_value(t, again.palette, night_test())
	testing.expect_value(t, palette_file_text(again), text)
	testing.expect_value(t, palette_text(night_test()), "0 8 2 3 4 5 20 24 56 57 58 59 60 61 62 63")

	// A tool's save keeps the comments, where they were.
	testing.expect(t, strings.has_prefix(text, "# nengine palette\npalette yard_night\n"), text)
	testing.expect(t, strings.contains(text, "slot 15 63 white # a comment after a name\n"), text)
	notes := "# a header\n\npalette notes # a note after the name\n# the dark ones\nslot 0 0\n" +
		"slot 1 1 # blue\nslot 2 2\nslot 3 3\nslot 4 4\nslot 5 5\nslot 6 20\nslot 7 7\nslot 8 56\n" +
		"slot 9 57\nslot 10 58\nslot 11 59\nslot 12 60\nslot 13 61\nslot 14 62\nslot 15 63\n# the end\n"
	n, problem3, ok3 := parse_palette_file(notes, "notes", PALETTE_SLOTS)
	testing.expect(t, ok3, problem3)
	defer named_palette_destroy(&n)
	testing.expect_value(t, palette_file_text(n), notes)
}

@(test)
a_bad_palette_file_says_which_line :: proc(t: ^testing.T) {
	Bad :: struct {
		text, want: string,
	}
	full := NIGHT_TEST_FILE
	cases := []Bad {
		{strings.concatenate({full, "slot 3 3\n"}, context.temp_allocator), "line 19: slot 3 again (first on line 6)"},
		{strings.concatenate({full, "slot 16 3\n"}, context.temp_allocator), "line 19: slot 16 is past this game's 16 (0-15)"},
		{strings.concatenate({full, "colour 3 3\n"}, context.temp_allocator), "line 19: \"colour\" is not a palette line"},
		{strings.concatenate({full, "palette other\n"}, context.temp_allocator), "line 19: a second `palette` line"},
		{"palette yard_night\nslot 0 64\n", "line 2: \"64\" is not an EGA colour (0-63)"},
		{"palette yard_night\nslot 0 0\nslot 1 1\n", "line 3: slot(s) 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 missing"},
		{"palette porch\n", "line 1: the palette is called porch, and its file yard_night.palette"},
		{"slot 0 0\n", "no `palette <name>` line"},
	}
	for c in cases {
		_, problem, ok := parse_palette_file(c.text, "yard_night", PALETTE_SLOTS)
		testing.expect(t, !ok, c.want)
		testing.expectf(t, strings.has_prefix(problem, c.want) || strings.contains(problem, c.want), "%q: wanted %q", problem, c.want)
	}
}

@(test)
lights_are_written_as_words :: proc(t: ^testing.T) {
	for l in Light {
		back, ok := light_from_word(light_word(l))
		testing.expect(t, ok)
		testing.expect_value(t, back, l)
	}
	n, ok := light_from_word("NIGHT")
	testing.expect(t, ok)
	testing.expect_value(t, n, Light.Night)
	_, dusk := light_from_word("dusk")
	testing.expect(t, !dusk)
}

@(private = "file")
tidy_room :: proc(s: ^Scene) {
	free_scene_strings(s)
	delete(s.objects)
	delete(s.exits)
	delete(s.triggers)
	delete(s.walk_area)
	delete(s.scenery)
	delete(s.said)
}

@(private = "file")
YARD :: "# nengine scene\nscene yard\npalette night yard_night\npalette night yard_lamps when=lamps\n" +
	"walk 0,0 10,0 10,10\npeep gap pos=5,5 into=shed kind=window palette=yard_night\n"

@(private = "file")
SHED :: "# nengine scene\nscene shed\nwalk 0,0 10,0 10,10\n"

@(test)
a_scene_names_a_palette_for_a_light :: proc(t: ^testing.T) {
	s, ok := parse_scene(YARD, nil)
	testing.expect(t, ok)
	defer tidy_room(&s)
	testing.expect_value(t, len(s.palettes), 2)
	testing.expect_value(t, s.palettes[0], Scene_Palette{.Night, "yard_night", ""})
	testing.expect_value(t, s.palettes[1], Scene_Palette{.Night, "yard_lamps", "lamps"})
	testing.expect_value(t, len(s.palette_bad), 0)
	testing.expect_value(t, s.objects[0].peep.palette, "yard_night")

	out := scene_text(&s)
	testing.expect(t, strings.contains(out, "\npalette night yard_night\npalette night yard_lamps when=lamps\n"), out)
	testing.expect(t, strings.contains(out, " palette=yard_night"))
	again, ok2 := parse_scene(out, nil)
	testing.expect(t, ok2)
	defer tidy_room(&again)
	testing.expect_value(t, scene_text(&again), out)
}

// A palette line that cannot be read is kept, written back as it was, and
// fails the load with the line: a room is never left in the default by a
// typing slip.
@(test)
a_bad_palette_line_fails_the_load :: proc(t: ^testing.T) {
	for line in ([]string{"palette nite yard_night", "palette night", "palette day a b", "palette night yard_night if=lamps"}) {
		w: World
		a: Assets
		add_palette(&a, "yard_night", night_test())
		w.assets = &a
		s, ok := parse_scene(fmt.tprintf("# nengine scene\nscene yard\n%v\nwalk 0,0 10,0 10,10\n", line), nil)
		testing.expect(t, ok)
		append(&w.scenes, s)
		testing.expect_value(t, len(w.scenes[0].palettes), 0)
		testing.expect(t, strings.contains(scene_text(&w.scenes[0]), fmt.tprintf("\n%v\n", line)))
		problem, fine := palette_names_check(&w, &a)
		testing.expect(t, !fine, line)
		testing.expect_value(t, problem, fmt.tprintf("yard: %q is not a palette line: `palette <day|sunset|night|sunrise> <name> [when=<condition>]`", line))
		destroy_world(&w)
		assets_destroy(&a)
	}
}

@(test)
a_cut_and_a_picture_name_their_palette :: proc(t: ^testing.T) {
	c, ok := parse_cutscene("cut dusk scene=yard palette=yard_night\n1.0 end\n")
	testing.expect(t, ok)
	defer cutscene_destroy(&c)
	testing.expect_value(t, c.palette, "yard_night")
	again, good := parse_cutscene(cutscene_text(&c))
	testing.expect(t, good)
	defer cutscene_destroy(&again)
	testing.expect_value(t, again.palette, "yard_night")

	plain, ok3 := parse_cutscene("cut day scene=yard\n1.0 end\n")
	testing.expect(t, ok3)
	defer cutscene_destroy(&plain)
	testing.expect_value(t, plain.palette, "")
	testing.expect(t, !strings.contains(cutscene_text(&plain), "palette"))

	text := "sprite card\nsize 2 1\nframes 1\nmode bega\npalette yard_night\n" +
		"pal . 0,0,0,0\npal b 6\npal c 170,85,0,255\nframe 0\nbc\n"
	d, ok4 := parse_sprite_data(text)
	testing.expect(t, ok4)
	defer sprite_data_destroy(&d)
	testing.expect_value(t, d.own_palette, "yard_night")
	// `pal b 6` is slot 6: the same colour as the RGBA line beside it.
	testing.expect_value(t, d.palette[1].color, BEGA[6])
	testing.expect_value(t, d.palette[2].color, BEGA[6])
	d2, ok5 := parse_sprite_data(sprite_data_text(&d))
	testing.expect(t, ok5)
	defer sprite_data_destroy(&d2)
	testing.expect_value(t, d2.own_palette, "yard_night")

	// A slot legend with a comment after it, or a separator before it, is
	// the slot; one past the canvas's sixty-four, or with no colour at all, fails
	// the file (never a silent transparent).
	Legend :: struct {
		line: string,
		ok:   bool,
	}
	// The slot is the first word after the key; anything after it is a
	// comment, numbers in it too.
	for l in ([]Legend{{"pal b 6 # brown", true}, {"pal b # 6", true}, {"pal b 6 # was 12", true}, {"pal b 6 # brown, dark", true}, {"pal b 6 7", false}, {"pal b 64", false}, {"pal b #", false}, {"pal b # brown", false}, {"pal b", false}, {"pal b 1,2", false}}) {
		sprite, loaded := parse_sprite_data(fmt.tprintf("sprite card\nsize 1 1\n%v\nframe 0\nb\n", l.line))
		testing.expectf(t, loaded == l.ok, "%q: loaded %v", l.line, loaded)
		if loaded do testing.expect_value(t, sprite.palette[0].color, BEGA[6]) // `b`, the file's first
		sprite_data_destroy(&sprite)
		char, char_loaded := parse_character(fmt.tprintf("character x\nsize 1 1\n%v\npart body\nframe 0\nb\n", l.line))
		testing.expectf(t, char_loaded == l.ok, "%q in a character: loaded %v", l.line, char_loaded)
		character_destroy(&char)
	}
	// A misspelt `palette` header fails the picture, not just the line.
	for header in ([]string{"palette test night", "palette", "palette test x=y"}) {
		sprite, loaded := parse_sprite_data(fmt.tprintf("sprite card\nsize 1 1\n%v\npal b 6\nframe 0\nb\n", header))
		testing.expectf(t, !loaded, "%q: loaded", header)
		sprite_data_destroy(&sprite)
	}
}

@(test)
the_audit_finds_colours_that_are_not_slots :: proc(t: ^testing.T) {
	img := rl.GenImageColor(10, 10, BEGA[1])
	defer rl.UnloadImage(img)
	px := ([^]rl.Color)(img.data)
	px[0] = BEGA[7]
	px[2 * 10 + 3] = {10, 9, 12, 255}
	px[5 * 10 + 7] = {10, 9, 12, 128} // alpha is not part of a colour
	px[9 * 10 + 9] = {1, 2, 3, 255}

	r := palette_audit_image(img, PALETTE_DEFAULT, PALETTE_SLOTS)
	defer palette_report_destroy(&r)
	testing.expect_value(t, len(r.strays), 2)
	testing.expect_value(t, r.strays[0].colour, rl.Color{10, 9, 12, 255})
	testing.expect_value(t, r.strays[0].pixels, 2)
	testing.expect_value(t, r.strays[0].lo, [2]i32{3, 2})
	testing.expect_value(t, r.strays[0].hi, [2]i32{7, 5})
	testing.expect_value(t, r.strays[1].pixels, 1)
	testing.expect_value(t, r.shown, 4) // blue, light grey, two strays

	clean := rl.GenImageColor(4, 4, BEGA[2])
	defer rl.UnloadImage(clean)
	c := palette_audit_image(clean, PALETTE_DEFAULT, PALETTE_SLOTS)
	defer palette_report_destroy(&c)
	testing.expect_value(t, len(c.strays), 0)
	testing.expect_value(t, c.shown, 1)
}

// A folder of the test's own for palette files, so two runs at once never
// share one: the process id and a random part in its name.
@(private = "file")
test_folder :: proc(t: ^testing.T) -> string {
	tmp, err := os.temp_directory(context.temp_allocator)
	testing.expect(t, err == nil)
	dir, err2 := os.make_directory_temp(tmp, fmt.tprintf("nengine_palette_%v_*", os.get_pid()), context.temp_allocator)
	testing.expect(t, err2 == nil)
	return dir
}

@(private = "file", thread_local)
yard_now: Light

// The yard and the shed, loaded with `yard_night` from a file as a game's
// is, and `yard_lamps`, `shed_night` and `shot` put in.
@(private = "file")
yard_world :: proc(t: ^testing.T, w: ^World, a: ^Assets) {
	dir := test_folder(t)
	path := strings.concatenate({dir, "/yard_night.palette"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string(NIGHT_TEST_FILE)) == nil)
	testing.expect(t, assets_load_palette(a, path))
	// A second file of the same name, from another folder, is a problem,
	// said with both paths.
	other := strings.concatenate({dir, "/again"}, context.temp_allocator)
	testing.expect(t, os.make_directory(other) == nil)
	path2 := strings.concatenate({other, "/yard_night.palette"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path2, transmute([]u8)string(NIGHT_TEST_FILE)) == nil)
	testing.expect(t, !assets_load_palette(a, path2))
	testing.expect_value(t, len(a.palette_problems), 1)
	testing.expect(t, strings.contains(a.palette_problems[0], "is loaded already"))
	os.remove_all(dir)
	for p in a.palette_problems do delete(p)
	clear(&a.palette_problems)
	add_palette(a, "yard_lamps", moved(4, 36))
	add_palette(a, "shed_night", moved(2, 16))
	add_palette(a, "shot", moved(3, 24))

	w.assets = a
	for text in ([]string{YARD, SHED}) {
		s, ok := parse_scene(text, nil)
		testing.expect(t, ok)
		append(&w.scenes, s)
	}
	_, resolved := resolve_exits(w)
	testing.expect(t, resolved)
	w.on_light_now = proc(w: ^World) -> Light {return yard_now}
}

@(test)
the_screen_takes_the_rooms_palette_for_its_light :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)

	_, fine := palette_names_check(&w, &a)
	testing.expect(t, fine)

	yard_now = .Day
	relight(&w)
	testing.expect_value(t, screen_palette_now(&w), PALETTE_DEFAULT)
	testing.expect_value(t, said(&w), "room yard day (default: built in)")

	yard_now = .Night
	relight(&w)
	testing.expect_value(t, screen_palette_now(&w), night_test())
	testing.expect_value(t, said(&w), "room yard night: yard_night")

	// Two lines for one light: the last whose condition holds.
	set_flag(&w, "lamps", true)
	testing.expect_value(t, screen_palette_now(&w), moved(4, 36))
	testing.expect_value(t, said(&w), "room yard night: yard_lamps")
	set_flag(&w, "lamps", false)
	testing.expect_value(t, said(&w), "room yard night: yard_night")

	// An overlay that names one wins; one that does not leaves the room's.
	w.overlay = {draw = proc(w: ^World) {}}
	testing.expect_value(t, screen_palette_now(&w), night_test())
	w.overlay.palette = "default_nowhere"
	testing.expect_value(t, screen_palette_now(&w), PALETTE_DEFAULT)
	testing.expect(t, strings.contains(said(&w), "NO SUCH PALETTE"))
	w.overlay.palette = "shot"
	testing.expect_value(t, said(&w), "overlay: shot")
	w.overlay = {}
	// A death's picture brings its own while the box is up, not before it, and
	// one that names none leaves the room's.
	rooms := strings.clone(said(&w), context.temp_allocator)
	w.death.portrait.own_palette = "shot"
	testing.expect_value(t, said(&w), rooms)
	w.death_box = true
	testing.expect_value(t, said(&w), "death box: shot")
	w.overlay = {draw = proc(w: ^World) {}, palette = "default_nowhere"} // over the box: its own wins
	testing.expect(t, strings.contains(said(&w), "overlay"))
	w.overlay = {}
	over := Announcement{name = "news", palette = "shot"}
	w.announcing = &over // over it too
	testing.expect_value(t, said(&w), "announcement news: shot")
	w.announcing = nil
	// Not in a ride, nor on a card: neither draws the box.
	owls := []Host{{name = "owl"}}
	w.hosts = owls
	w.ride = {phase = .Riding, cam_room = 0}
	testing.expect(t, strings.has_prefix(said(&w), "ride:"))
	w.ride, w.hosts = {}, nil
	later := []Talk_Line{{text = "Later.", card = true}}
	card := Conversation{lines = later, running = true}
	w.talk = &card
	testing.expect(t, strings.has_prefix(said(&w), "card"))
	w.talk = nil
	testing.expect_value(t, said(&w), "death box: shot")
	w.death.portrait.own_palette = ""
	testing.expect_value(t, said(&w), rooms)
	w.death_box = false

	// The game may choose for itself, and hand the rest to the rule.
	w.screen_palette = proc(w: ^World, say: ^strings.Builder) -> (Palette, Light) {
		if w.light == .Night {
			if say != nil do strings.write_string(say, "game")
			return moved(5, 5), .Night
		}
		return screen_palette_lit(w, say)
	}
	testing.expect_value(t, said(&w), "game")
	yard_now = .Day
	relight(&w)
	testing.expect_value(t, said(&w), "room yard day (default: built in)")
	w.screen_palette = nil

	// A name with no file fails the check, naming the room and the light.
	append(&w.scenes[0].palettes, Scene_Palette{.Sunset, strings.clone("yard_dusk"), strings.clone("")})
	problem, fine2 := palette_names_check(&w, &a)
	testing.expect(t, !fine2)
	testing.expect_value(t, problem, "yard: palette sunset names yard_dusk, and there is no yard_dusk.palette")
}

// A light with no line of its own and no painting of its own shows the
// painting it borrows (light_fallback), in that painting's palette.
// A room's lines for a light, borrowed with its painting, are listed by
// room_palette_lines, with the light whose lines they are.
@(test)
a_rooms_lines_are_listed_with_their_light :: proc(t: ^testing.T) {
	s, ok := parse_scene("# nengine scene\nscene hall\npalette day warm_day\npalette night yard_night\npalette night other when=lamps\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, ok)
	w: World
	defer destroy_world(&w)
	append(&w.scenes, s)
	sc := &w.scenes[0]
	sc.backdrop_painted = {.Day, .Night}
	night, night_of := room_palette_lines(sc, .Night)
	testing.expect_value(t, len(night), 2)
	testing.expect_value(t, night_of, Light.Night)
	if len(night) == 2 {
		testing.expect_value(t, night[0].name, "yard_night")
		testing.expect_value(t, night[1].name, "other")
		testing.expect_value(t, night[1].only, "lamps")
	}
	sunset, sunset_of := room_palette_lines(sc, .Sunset) // no sunset painting: day's
	testing.expect_value(t, sunset_of, Light.Day)
	testing.expect_value(t, len(sunset), 1)
	if len(sunset) == 1 do testing.expect_value(t, sunset[0].name, "warm_day")
}

// The last line that holds wins, so a conditional line before a plain line
// of its light could never show: the load says so.
@(test)
a_shadowed_line_fails_the_load :: proc(t: ^testing.T) {
	w: World
	a: Assets
	defer destroy_world(&w)
	defer assets_destroy(&a)
	add_palette(&a, "yard_night", night_test())
	add_palette(&a, "lamp_night", moved(1, 9))
	w.assets = &a
	s, ok := parse_scene("# nengine scene\nscene yard\npalette night lamp_night when=lamps\npalette night yard_night\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, ok)
	append(&w.scenes, s)
	problem, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: `palette night lamp_night when=lamps` can never show: the plain `palette night yard_night` after it always holds. Put the plain line first.")
	// The plain line first is fine.
	w.scenes[0].palettes[0], w.scenes[0].palettes[1] = w.scenes[0].palettes[1], w.scenes[0].palettes[0]
	_, fine2 := palette_names_check(&w, &a)
	testing.expect(t, fine2)
}

@(test)
a_borrowed_painting_brings_its_palette :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	add_palette(&a, "warm_day", moved(6, 38))
	add_palette(&a, "yard_night", night_test())
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, ok := parse_scene("# nengine scene\nscene hall\npalette day warm_day\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, ok)
	s.backdrop_painted = {.Day, .Night}
	append(&w.scenes, s)
	sc := &w.scenes[0]
	sunset, name, of, found := room_palette(&w, sc, .Sunset)
	testing.expect_value(t, sunset, moved(6, 38))
	testing.expect_value(t, name, "warm_day")
	testing.expect_value(t, of, Light.Day)
	testing.expect(t, found)
	sunrise, _, _, _ := room_palette(&w, sc, .Sunrise) // sunrise borrows sunset, which borrows day
	testing.expect_value(t, sunrise, moved(6, 38))
	// Night has its own painting, and no line: the default, not day's.
	night, night_name, _, _ := room_palette(&w, sc, .Night)
	testing.expect_value(t, night, PALETTE_DEFAULT)
	testing.expect_value(t, night_name, "")

	yard_now = .Sunset
	w.on_light_now = proc(w: ^World) -> Light {return yard_now}
	relight(&w)
	testing.expect_value(t, said(&w), "room hall sunset: warm_day (day's)")
}

// The game names its default, and every screen that names none takes it.
@(test)
the_game_names_its_default :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, ok := parse_scene(SHED, nil)
	testing.expect(t, ok)
	append(&w.scenes, s)

	testing.expect_value(t, screen_palette_now(&w), PALETTE_DEFAULT)
	p, name := palette_default(&a)
	testing.expect_value(t, p, PALETTE_DEFAULT)
	testing.expect_value(t, name, "")

	// A `default.palette` with a slot moved is what an unnamed room shows.
	add_palette(&a, "default", moved(2, 27))
	testing.expect_value(t, screen_palette_now(&w), moved(2, 27))
	testing.expect_value(t, said(&w), "room shed day (default: default)")
	unknown, found := palette_named(&a, "nowhere")
	testing.expect_value(t, unknown, moved(2, 27))
	testing.expect(t, !found)

	// The game may name another, and a name with no file fails the load.
	add_palette(&a, "house", moved(9, 33))
	a.limits.default_palette = "house"
	testing.expect_value(t, screen_palette_now(&w), moved(9, 33))
	testing.expect_value(t, said(&w), "room shed day (default: house)")
	_, fine := palette_names_check(&w, &a)
	testing.expect(t, fine)
	a.limits.default_palette = "hous"
	a.limits.default_line = 3
	problem, fine2 := palette_names_check(&w, &a)
	testing.expect(t, !fine2)
	testing.expect_value(t, problem, "game.limits: line 3: default_palette hous: there is no hous.palette")
	a.limits.default_palette = ""
}

// A peep: the aperture's palette, else its painted far half's own, else the
// far room's in its light, else the room she stands in.
@(test)
a_peep_takes_its_palette_in_order :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)
	yard_now = .Night
	relight(&w)
	shot := Sprite{texture = {id = 1}, own_palette = "shot"}
	windows := []Peep_Window{{peep = "gap", shot = &shot}}
	w.peep_windows = windows
	w.peeping = {active = true, window = 0, object = "gap"}
	defer w.peeping = {}

	testing.expect_value(t, screen_palette_now(&w), night_test())
	testing.expect_value(t, said(&w), "peep gap: yard_night")

	gap := find_object(&w.scenes[0], "gap")
	old := gap.peep.palette
	gap.peep.palette = ""
	defer gap.peep.palette = old
	testing.expect_value(t, screen_palette_now(&w), moved(3, 24))
	testing.expect_value(t, said(&w), "peep gap: far shot: shot")

	windows[0].shot = nil
	testing.expect_value(t, said(&w), "peep gap: her room yard night: yard_night") // the shed names none
	append(&w.scenes[1].palettes, Scene_Palette{.Night, strings.clone("shed_night"), strings.clone("")})
	testing.expect_value(t, screen_palette_now(&w), moved(2, 16))
	testing.expect_value(t, said(&w), "peep gap: far room shed night: shed_night")

	// A game that keeps slots (limits.odin): the aperture's palette found by
	// the far room's light, `<name>.<light>` first, as a host's; and the base
	// given that light's kept colours (review A, fault 6).
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	a.limits = lim
	gap.peep.palette = old
	want := night_test()
	want[6] = 1
	testing.expect_value(t, screen_palette_now(&w), want)
	testing.expect_value(t, said(&w), "peep gap: yard_night (night's kept slots)")
	own := moved(9, 33)
	own[6], own[1] = 1, 9 // night's rule in slot 6, and blue's slot a colour of its own
	add_palette(&a, "yard_night.night", own)
	testing.expect_value(t, screen_palette_now(&w), own)
	testing.expect_value(t, said(&w), "peep gap: yard_night.night")
}

// Each of the rule's other screens that names a palette is shown in it.
@(test)
the_rules_screens_take_their_named_palettes :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)
	yard_now = .Night
	relight(&w)
	a.sprites = make(map[string]Sprite)
	a.sprites["card_shot"] = Sprite{texture = {id = 1}, own_palette = "shot"}
	defer delete_key(&a.sprites, "card_shot") // no texture to unload

	// An announcement that names one; one whose close-up does.
	close := Sprite{texture = {id = 1}, own_palette = "shot"}
	an := Announcement{name = "found", palette = "yard_lamps"}
	w.announcing = &an
	testing.expect_value(t, screen_palette_now(&w), moved(4, 36))
	testing.expect_value(t, said(&w), "announcement found: yard_lamps")
	an.palette, an.shot = "", &close
	testing.expect_value(t, said(&w), "announcement found: close-up: shot")
	an.shot = nil
	testing.expect_value(t, said(&w), "room yard night: yard_night") // names none: the room's
	w.announcing = nil
	// One bound in code that names a palette with no file fails the check
	// (run_game runs it at start, and exits 1).
	bound := []Announcement{{name = "found", palette = "yard_lamp"}}
	w.announcements = bound
	problem, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "announcement found names palette yard_lamp, and there is no yard_lamp.palette")
	w.announcements = nil

	// A cutscene that names one; one whose painted shot does.
	cut := Cutscene{name = "dusk", palette = "yard_lamps"}
	w.cut = {world = true, running = true, cut = &cut}
	testing.expect_value(t, said(&w), "cut dusk: yard_lamps")
	cut.palette = ""
	w.cut.shot = "card_shot"
	testing.expect_value(t, screen_palette_now(&w), moved(3, 24))
	testing.expect_value(t, said(&w), "cut dusk: shot card_shot: shot")
	w.cut = {}

	// A conversation's close-up, its own; a card, the default.
	lines := []Talk_Line{{text = "Hm.", shot = &close}}
	talk := Conversation{lines = lines, running = true}
	w.talk = &talk
	testing.expect_value(t, said(&w), "close-up: shot")
	lines[0].shot, lines[0].card = nil, true
	testing.expect_value(t, screen_palette_now(&w), PALETTE_DEFAULT)
	testing.expect_value(t, said(&w), "card (default: built in)")

	// A game that keeps slots: a close-up or a card with no palette of its
	// own shows the default with the hour's kept colours (review B2).
	lim, problem2, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 36 night 25 sunrise 20\n")
	testing.expect(t, ok, problem2)
	a.limits = lim
	want := PALETTE_DEFAULT
	want[6] = 25 // a colour the default shows nowhere else: no colour twice
	testing.expect_value(t, screen_palette_now(&w), want)
	testing.expect_value(t, said(&w), "card (default: built in) (night's kept slots)")
	bare := Sprite{texture = {id = 1}}
	lines[0].shot, lines[0].card = &bare, false
	testing.expect_value(t, screen_palette_now(&w), want)
	testing.expect_value(t, said(&w), "close-up (default: built in) (night's kept slots)")
	lines[0].shot = &close // its own palette: as it is
	testing.expect_value(t, said(&w), "close-up: shot")
	testing.expect_value(t, screen_palette_now(&w), moved(3, 24))
	yard_now = .Day
	relight(&w)
	lines[0].shot = &bare
	testing.expect_value(t, screen_palette_now(&w), PALETTE_DEFAULT) // day's pair is the default's: nothing set
	testing.expect_value(t, said(&w), "close-up (default: built in)")
	w.talk = nil
}

// A ride: her room until the host's view first shows, then the host's room
// in its light; an announcement over the ride that names one, that.
@(test)
a_ride_shows_the_hosts_room_once_its_view_shows :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)
	yard_now = .Night
	relight(&w)
	append(&w.scenes[1].palettes, Scene_Palette{.Night, strings.clone("shed_night"), strings.clone("")})
	w.ride = {phase = .Going, cam_room = 1}
	defer w.ride = {}
	testing.expect_value(t, ride_shown(ride_handover(&w)), 0)
	testing.expect_value(t, said(&w), "ride: room yard night: yard_night")
	for ride_shown(ride_handover(&w)) == 0 && w.ride.t < GOING_SECS do w.ride.t += GOING_SECS / 200
	shown := ride_shown(ride_handover(&w))
	testing.expect(t, shown > 0 && shown < 0.5, "the view shows before it is half up")
	testing.expect_value(t, said(&w), "ride: room shed night: shed_night")
	testing.expect_value(t, screen_palette_now(&w), moved(2, 16))

	an := Announcement{name = "found", palette = "yard_lamps", in_ride = true}
	w.announcing = &an
	defer w.announcing = nil
	testing.expect_value(t, said(&w), "announcement found: yard_lamps")
}

// The title takes its first palette until its dusk is half way, then its
// second; a logo its picture's own.
@(test)
the_title_and_the_logo_take_their_own :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	add_palette(&a, "title_day", moved(1, 9))
	add_palette(&a, "title_night", night_test())
	m: Menu
	m.palettes = {"title_day", "title_night"}
	testing.expect_value(t, menu_palette(&m, 0.2, &a), moved(1, 9))
	testing.expect_value(t, menu_palette(&m, 0.5, &a), night_test())
	testing.expect_value(t, menu_palette_name(&m, 0.7, &a), "title_night")
	testing.expect_value(t, menu_palette(&m, 0.7, nil), PALETTE_DEFAULT) // no assets: the built-in default
	testing.expect(t, strings.has_prefix(menu_palette_words(&m, 0.2, &a), "title_day: 0 9 2"))
	m.palettes = {}
	testing.expect(t, strings.has_prefix(menu_palette_words(&m, 0.2, &a), "(default: built in): 0 1 2"))

	s := Splash{picture = {own_palette = "title_night"}}
	p, own := splash_palette(&s, &a)
	testing.expect(t, own)
	testing.expect_value(t, p, night_test())
	s.picture.own_palette = ""
	p, own = splash_palette(&s, &a)
	testing.expect(t, !own)
	testing.expect_value(t, p, PALETTE_DEFAULT)

	// An unnamed logo fades through the palette under any default but the
	// card's own; under the card's own it fades as painted.
	testing.expect(t, splash_fades_through(true, PALETTE_DEFAULT))
	testing.expect(t, !splash_fades_through(false, PALETTE_DEFAULT))
	testing.expect(t, splash_fades_through(false, moved(6, 38)))
}

// A fade is a palette stepped towards black, in the card's own colours.
@(test)
a_fade_steps_through_the_cards_colours :: proc(t: ^testing.T) {
	testing.expect_value(t, palette_faded(night_test(), 1), night_test())
	testing.expect_value(t, palette_faded(night_test(), 0), Palette{})
	testing.expect_value(t, palette_faded(night_test(), -2), Palette{})
	testing.expect_value(t, palette_faded(night_test(), 3), night_test())
	// White (63) at a third: each channel one level of three, EGA 56 (#555555).
	testing.expect_value(t, ega_colour(palette_faded(PALETTE_DEFAULT, 1.0 / 3)[15]), rl.Color{0x55, 0x55, 0x55, 255})
	// Part way: never past 63, and never brighter than it was.
	def := PALETTE_DEFAULT
	for level in ([]f32{0.1, 0.25, 0.5, 0.75, 0.9}) {
		f := palette_faded(def, level)
		for n, i in f[:CANVAS_SLOTS] {
			testing.expect(t, n <= 63)
			was, now := ega_colour(def[i]), ega_colour(n)
			testing.expect(t, now.r <= was.r && now.g <= was.g && now.b <= was.b)
		}
	}
}

// The palette's size is the game's pixel limit: sixteen for a sixteen-slot
// game, 32 or 64 for one whose `game.limits` says.
@(test)
a_palette_file_has_the_games_number_of_slots :: proc(t: ^testing.T) {
	text :: proc(n: int) -> string {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "palette wide\n")
		for i in 0 ..< n do fmt.sbprintf(&b, "slot %v %v\n", i, i % 64)
		return strings.to_string(b)
	}
	for n in ([]int{16, 24, 32, 64}) {
		p, problem, ok := parse_palette_file(text(n), "wide", n)
		testing.expect(t, ok, problem)
		testing.expect_value(t, p.size, n)
		testing.expect_value(t, p.palette[n - 1], u8((n - 1) % 64))
		again, problem2, ok2 := parse_palette_file(palette_file_text(p), "wide", n)
		testing.expect(t, ok2, problem2)
		testing.expect_value(t, again.palette, p.palette)
		named_palette_destroy(&p)
		named_palette_destroy(&again)
	}
	_, past, ok := parse_palette_file(text(24), "wide", PALETTE_SLOTS) // a sixteen-slot game
	testing.expect(t, !ok)
	testing.expect_value(t, past, "line 18: slot 16 is past this game's 16 (0-15)")
	_, short, ok2 := parse_palette_file(text(16), "wide", 24)
	testing.expect(t, !ok2)
	testing.expect(t, strings.contains(short, "slot(s) 16, 17, 18, 19, 20, 21, 22, 23 missing: a palette gives all 24"), short)
	_, over, ok3 := parse_palette_file("palette wide\nslot 64 0\n", "wide", 64)
	testing.expect(t, !ok3)
	testing.expect_value(t, over, "line 2: \"64\" is not a slot (0-63)")

	// A game's palettes load at its pixel limit, and a file of another size
	// is refused with the line.
	for bits in ([]int{4, 5, 6}) {
		slots := 1 << uint(bits)
		a: Assets
		a.limits.pixel = bits
		dir := test_folder(t)
		path := strings.concatenate({dir, "/wide.palette"}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(path, transmute([]u8)string(text(slots))) == nil)
		testing.expect(t, assets_load_palette(&a, path))
		testing.expect_value(t, a.palettes["wide"].size, slots)
		other := 32 if slots != 32 else 16
		path2 := strings.concatenate({dir, "/narrow.palette"}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(path2, transmute([]u8)strings.concatenate({"palette narrow\n", text(other)[len("palette wide\n"):]}, context.temp_allocator)) == nil)
		testing.expect(t, !assets_load_palette(&a, path2))
		testing.expect_value(t, len(a.palette_problems), 1)
		if len(a.palette_problems) == 1 {
			want := "slot 16 is past this game's 16 (0-15; pixel limit 4: no game.limits)" if slots == 16 else fmt.tprintf("missing: a palette gives all %v", slots)
			testing.expect(t, strings.contains(a.palette_problems[0], want), a.palette_problems[0])
		}
		w: World
		_, fine := palette_names_check(&w, &a)
		testing.expect(t, !fine)
		os.remove_all(dir)
		assets_destroy(&a)
	}
}

// The light a screen's palette was built for, which the boxes take
// (kept_light_now): a peep's is the light its palette was given, the far
// room's, not the light latched in hers; the room's is hers.
@(test)
a_peep_says_the_light_its_palette_was_built_for :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)
	yard_now = .Day
	relight(&w)
	yard_now = .Night // the clock moves on; her room's light is latched
	_, l := screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Day)
	shot := Sprite{texture = {id = 1}, own_palette = "shot"}
	windows := []Peep_Window{{peep = "gap", shot = &shot}}
	w.peep_windows = windows
	w.peeping = {active = true, window = 0, object = "gap"}
	defer w.peeping = {}
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	testing.expect_value(t, w.light, Light.Day)
	// Its painted far half's own palette, then the far room's: the far
	// room's light both times, not hers.
	gap := find_object(&w.scenes[0], "gap")
	old := gap.peep.palette
	gap.peep.palette = ""
	defer gap.peep.palette = old
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	windows[0].shot = nil
	append(&w.scenes[1].palettes, Scene_Palette{.Night, strings.clone("shed_night"), strings.clone("")})
	p: Palette
	p, l = screen_palette_lit(&w)
	testing.expect_value(t, p, moved(2, 16))
	testing.expect_value(t, l, Light.Night)
	w.peeping = {}
	// A close-up: the light its own palette's name says, else hers.
	add_palette(&a, "lamp.night", moved(5, 40))
	close := Sprite{texture = {id = 1}, own_palette = "lamp.night"}
	lines := []Talk_Line{{text = "Hm.", shot = &close}}
	talk := Conversation{lines = lines, running = true}
	w.talk = &talk
	defer w.talk = nil
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	close.own_palette = "shot"
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Day)
}

// An overlay, an announcement and a cut whose palette's name says a light:
// that light, though hers is latched in another (fix round 2).
@(test)
a_named_palette_says_its_light_over_any_screen :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	yard_world(t, &w, &a)
	yard_now = .Day
	relight(&w)
	yard_now = .Night
	add_palette(&a, "lamp.night", moved(5, 40))
	w.overlay = {draw = proc(w: ^World) {}, palette = "lamp.night"}
	_, l := screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	w.overlay = {}
	an := Announcement{name = "found", palette = "lamp.night"}
	w.announcing = &an
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	close := Sprite{texture = {id = 1}, own_palette = "lamp.night"}
	an.palette, an.shot = "", &close
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	w.announcing = nil
	cut := Cutscene{name = "dusk", palette = "lamp.night"}
	w.cut = {world = true, running = true, cut = &cut}
	defer w.cut = {}
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	a.sprites["lamp_shot"] = Sprite{texture = {id = 1}, own_palette = "lamp.night"}
	defer delete_key(&a.sprites, "lamp_shot") // no texture to unload
	cut.palette = ""
	w.cut.shot = "lamp_shot"
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Night)
	w.cut = {}
	_, l = screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Day) // her room, latched
}
