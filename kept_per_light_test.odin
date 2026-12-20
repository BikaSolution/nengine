package nengine

import "core:fmt"
import "core:strings"
import "core:testing"

// A kept slot per light: each role of the boxes in the slot that holds its
// colour anyway in that light. Ink, quiet and paper keep one slot; the rule
// is brown 20 in slot 6 by day, red 4 in slot 4 at sunset, blue 1 in slot 1
// at night; the caption yellow 62 in slot 14 by day, apricot 46 in slot 14 at
// sunset, light cyan 59 in slot 11 at night. Sunrise as day.
@(private = "file")
MOVING :: `# nengine limits
pixel_limit 4
palette_limit 6
kept ink     0  0
kept quiet   8  56
kept paper   10 55
kept rule    day 6 20 sunset 4 4 night 1 1 sunrise 6 20
kept caption day 14 62 sunset 14 46 night 11 59 sunrise 14 62
`

// The card's own with cream in slot 10: every kept colour is in the slot
// that keeps it, by day and at night, and apricot is nowhere.
@(private = "file")
moving_default :: proc() -> (p: Palette) {
	p = PALETTE_DEFAULT
	p[10] = 55
	return
}

@(private = "file")
moving_limits :: proc(t: ^testing.T) -> Limits {
	l, problem, ok := parse_limits_file(MOVING)
	testing.expect(t, ok, problem)
	return l
}

@(private = "file")
moving_add :: proc(a: ^Assets, name: string, p: Palette) {
	if a.palettes == nil do a.palettes = make(map[string]Named_Palette)
	if old, has := &a.palettes[name]; has {
		old.palette = p
		return
	}
	a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
}

@(test)
a_kept_line_takes_a_slot_for_each_light :: proc(t: ^testing.T) {
	l := moving_limits(t)
	defer limits_destroy(&l)
	testing.expect_value(t, l.kept[.Rule].slot, [Light]int{.Day = 6, .Sunset = 4, .Night = 1, .Sunrise = 6})
	testing.expect_value(t, l.kept[.Rule].ega, [Light]u8{.Day = 20, .Sunset = 4, .Night = 1, .Sunrise = 20})
	testing.expect_value(t, l.kept[.Caption].slot, [Light]int{.Day = 14, .Sunset = 14, .Night = 11, .Sunrise = 14})
	testing.expect(t, l.kept[.Rule].moves && l.kept[.Caption].moves && !l.kept[.Ink].moves && !l.kept[.Paper].moves)
	testing.expect(t, kept_moves(l))
	testing.expect_value(t, l.kept[.Caption].line, 8)

	// The old forms read as they did, and move nothing.
	old, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	testing.expect_value(t, old.kept[.Rule].slot, [Light]int{.Day = 6, .Sunset = 6, .Night = 6, .Sunrise = 6})
	testing.expect(t, !kept_moves(old))

	// One role a slot in each light; across lights two roles may share one.
	shared, why, shared_ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule day 6 20 sunset 14 4 night 1 1 sunrise 6 20\nkept caption day 14 62 sunset 11 46 night 11 59 sunrise 14 62\n")
	testing.expect(t, shared_ok, why)
	testing.expect_value(t, shared.kept[.Rule].slot[.Sunset], 14)

	USAGE :: "a kept line is `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset <EGA> night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>`"
	cases := [][2]string {
		{"kept ink 0 0\nkept rule day 6 20 sunset 4 4 night 0 1 sunrise 6 20", "line 4: kept rule: slot 0 at night is kept already (line 3)"},
		{"kept rule day 6 20 sunset 16 4 night 1 1 sunrise 6 20", "line 3: kept rule 16: slot 16 at sunset is past this game's 16 (0-15)"},
		{"kept rule day 6 20 sunset 4 4 night 1 1 day 6 20", "line 3: kept rule: day twice"},
		{"kept rule day x 20 sunset 4 4 night 1 1 sunrise 6 20", "line 3: kept rule x: not a slot (0-63)"},
		{"kept rule day 6 20 sunset 4 4 night 1 1 sunrise 6 99", "line 3: kept rule: \"99\" is not an EGA colour (0-63)"},
		{"kept rule day 6 20 sunset 4 4 dusk 1 1 sunrise 6 20", fmt.tprintf("line 3: kept rule: \"dusk\" is not a light (day, sunset, night, sunrise); %v", USAGE)},
		{"kept rule day 6 20 sunset 4 4 night 1 1", fmt.tprintf("line 3: %v", USAGE)},
		{"kept rule day 6 20", fmt.tprintf("line 3: %v", USAGE)},
		{"kept rule 6 20 sunset 4 4 night 1 1 sunrise 6 20 x", fmt.tprintf("line 3: %v", USAGE)},
		{"kept rule day 6 20 sunset 4 4 night 1 1 sunrise 6 20\nkept caption day 14 62 sunset 14 46 night 11 1 sunrise 14 62", "line 4: kept caption 11: EGA 1 at night is the rule's too (line 3): a palette shows each colour once"},
	}
	for c in cases {
		_, said, read := parse_limits_file(fmt.tprintf("pixel_limit 4\npalette_limit 6\n%v\n", c[0]))
		testing.expect(t, !read, c[0])
		testing.expect_value(t, said, c[1])
	}
}

@(test)
each_light_sets_its_own_slots :: proc(t: ^testing.T) {
	l := moving_limits(t)
	defer limits_destroy(&l)
	def := moving_default()
	p := def
	palette_set_kept(&p, l, .Sunset)
	testing.expect_value(t, p[4], 4)
	testing.expect_value(t, p[14], 46)
	testing.expect_value(t, p[6], 20) // the day's rule slot is the palette's own at sunset
	testing.expect_value(t, p[1], 1)
	p = def
	palette_set_kept(&p, l, .Night)
	testing.expect_value(t, p, def) // night's colours are in their slots already

	// The default shows day's and night's sets, not sunset's (slot 14 is yellow).
	testing.expect_value(t, kept_lights(l, def), bit_set[Light]{.Day, .Night, .Sunrise})
	testing.expect_value(t, kept_light_of(l, def, .Sunset), Light.Day)
	testing.expect_value(t, kept_light_of(l, def, .Night), Light.Night)
	testing.expect_value(t, palette_kept_fault(l, def, nil, Light.Sunset), "slot 14 is EGA 62; game.limits keeps slot 14 for the boxes' caption as EGA 46 at sunset (its line 8)")
	testing.expect_value(t, palette_kept_fault(l, def, nil, Light.Night), "")

	// No light's set: each moving role said in each of its slots.
	q := def
	q[6], q[1] = 28, 9
	testing.expect_value(t, palette_kept_fault(l, q), "slots 6, 4, 1 (rule) are EGA 28, 4, 9, slots 14, 11 (caption) are EGA 62, 59: game.limits keeps them as one light's set (day 6=20 14=62; sunset 4=4 14=46; night 1=1 11=59; sunrise 6=20 14=62)")
	// A slot kept in every light, wrong, is said first, as before.
	q = def
	q[10] = 58
	testing.expect_value(t, palette_kept_fault(l, q), "slot 10 is EGA 58; game.limits keeps slot 10 for the boxes' paper as EGA 55 (its line 6)")
}

@(test)
a_repeat_names_the_role_kept_in_that_light :: proc(t: ^testing.T) {
	l := moving_limits(t)
	defer limits_destroy(&l)
	def := moving_default()
	testing.expect_value(t, palette_repeat_fault(l, def, 16), "")
	// Day's rule colour in another slot.
	q := def
	q[9] = 20
	testing.expect_value(t, palette_repeat_fault(l, q, 16), "slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 7): a palette shows each colour once")
	// Night's rule colour, slot 1.
	q = def
	q[9] = 1
	testing.expect_value(t, palette_repeat_fault(l, q, 16), "slot 9 is EGA 1, which game.limits keeps in slot 1 for the boxes' rule at night (its line 7): a palette shows each colour once")
	// Slot 4 showing a colour that is not the rule's: the palette's own.
	q = def
	q[4], q[9] = 9, 9
	testing.expect_value(t, palette_repeat_fault(l, q, 16), "slot 9 is EGA 9, as slot 4 is: a palette shows each colour once")
	// Given a light: only that light's slots are kept.
	testing.expect_value(t, palette_repeat_fault(l, q, 16, nil, Light.Sunset), "slot 9 is EGA 9, which game.limits keeps in slot 4 for the boxes' rule at sunset (its line 7): a palette shows each colour once")
	testing.expect_value(t, palette_repeat_fault(l, q, 16, nil, Light.Day), "slot 9 is EGA 9, as slot 4 is: a palette shows each colour once")
}

@(test)
a_base_keeps_each_kept_colour_in_its_own_slot :: proc(t: ^testing.T) {
	l := moving_limits(t)
	defer limits_destroy(&l)
	def := moving_default()
	fault, _ := palette_base_fault(l, def, 16, nil, "default.palette")
	testing.expect_value(t, fault, "")
	// Apricot is sunset's caption, in slot 14: anywhere else it repeats then.
	q := def
	q[9] = 46
	fault, _ = palette_base_fault(l, q, 16, nil, "default.palette")
	testing.expect_value(t, fault, "default.palette, with sunset's kept slots set in: slot 9 is EGA 46, which game.limits keeps in slot 14 for the boxes' caption at sunset (its line 8): a palette shows each colour once")
	// Where each colour may be: its slot, or none when two lights keep it in two.
	testing.expect_value(t, fmt.tprint(kept_colour_slots(l)), "[[0, 0], [1, 1], [4, 4], [20, 6], [46, 14], [55, 10], [56, 8], [59, 11], [62, 14]]")

	// The tools' unrepeat: the card with day's set has nothing to move (each
	// kept colour is where it is kept); apricot in slot 9 moves.
	r := PALETTE_DEFAULT
	palette_set_kept(&r, l, .Day)
	moved := palette_unrepeat(&r, l, 16, .Day, ~bit_set[Light]{})
	testing.expect_value(t, len(moved), 0)
	r[9] = 46
	moved = palette_unrepeat(&r, l, 16, .Day, ~bit_set[Light]{})
	testing.expect_value(t, len(moved), 1)
	if len(moved) == 1 do testing.expect_value(t, moved[0], [2]int{9, 46})
	fault, _ = palette_base_fault(l, r, 16, nil, "new.palette")
	testing.expect_value(t, fault, "")
	// For one light only, the other lights' colours stay.
	r = PALETTE_DEFAULT
	r[9] = 46
	palette_set_kept(&r, l, .Night)
	moved = palette_unrepeat(&r, l, 16, .Night)
	testing.expect_value(t, len(moved), 0)
}

// The handover: the host's file for the clock's light with its set, the
// room's light's set over it, in the room's light's slots.
@(test)
the_handover_takes_the_rooms_slots :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = moving_limits(t)
	def := moving_default()
	room := def
	palette_set_kept(&room, a.limits, .Sunset)
	host := def
	host[6], host[14] = 28, 30 // the host's own colours where day keeps its pair
	palette_set_kept(&host, a.limits, .Night)
	second := palette_with_kept(host, room, &a, .Sunset)
	testing.expect_value(t, second[4], 4) // sunset's rule
	testing.expect_value(t, second[14], 46) // sunset's caption, over the host's own
	testing.expect_value(t, second[6], 28) // the host's own: not kept at sunset
	testing.expect_value(t, second[1], 1) // night's rule stays the host's
	testing.expect_value(t, second[11], 59)
	testing.expect_value(t, palette_repeat_fault(a.limits, second, 16), "")
	// The room's light is the one its palette keeps (kept_light_of).
	testing.expect_value(t, palette_with_kept(host, room, &a, .Day), second)
	testing.expect_value(t, palette_handover_fault(a.limits, host, 16, nil, "eyes.night.palette", .Night, .Sunset), "")

	// The handover words: night's set, sunset's over it.
	bad := host
	bad[6] = 46 // apricot: the host's own at night, sunset's caption in the handover
	testing.expect_value(t, palette_handover_fault(a.limits, bad, 16, nil, "eyes.night.palette", .Night, .Sunset), "eyes.night.palette, with night's kept slots set in and sunset's over them: slot 6 is EGA 46, which game.limits keeps in slot 14 for the boxes' caption at sunset (its line 8): a palette shows each colour once")
}

// The built check holds a host's file as the handover builds it: stricter
// than a base where one light's colour is another's in another slot, and
// not refusing a file for a light it is never shown with.
@(test)
a_hosts_file_is_held_as_the_handover_builds_it :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = moving_limits(t)
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	def := moving_default()
	moving_add(&a, "default", def)
	for l in Light {
		p := def
		palette_set_kept(&p, a.limits, l)
		name := strings.concatenate({"yard_", light_word(l)}, context.temp_allocator)
		moving_add(&a, name, p)
		append(&w.scenes[0].palettes, Scene_Palette{l, strings.clone(name), strings.clone("")})
	}
	why, fine := palette_names_check(&w, &a)
	testing.expect(t, fine, why)

	// A day file with apricot where day keeps its rule: by day that slot is
	// the rule's, and every handover sets day's first, so apricot never shows.
	// As a base (sunset's set alone) it would repeat.
	eyes := def
	eyes[6] = 46
	moving_add(&a, "eyes", eyes)
	sunset := def
	palette_set_kept(&sunset, a.limits, .Sunset)
	moving_add(&a, "eyes.sunset", sunset)
	moving_add(&a, "eyes.night", def)
	moving_add(&a, "eyes.sunrise", def) // sunrise keeps day's set, so it may not borrow the sunset file
	base, _ := palette_base_fault(a.limits, eyes, 16, nil, "eyes.palette")
	testing.expect(t, base != "")
	hosts := []Host{{name = "owl", palette = "eyes"}}
	w.hosts = hosts
	defer w.hosts = nil
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, why)

	// Shown at night too (no night file), apricot repeats in a handover with
	// the room still at sunset.
	delete_key(&a.palettes, "eyes.night")
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "host owl at night, in the handover with the room outside still at sunset (the light outside is latched): eyes.palette, with night's kept slots set in and sunset's over them: slot 6 is EGA 46, which game.limits keeps in slot 14 for the boxes' caption at sunset (its line 8): a palette shows each colour once")
	moving_add(&a, "eyes.night", def)

	// A glance the same way.
	looks := []Glance{{look = "down", palette = "eyes"}}
	hosts[0].attention = looks
	delete_key(&a.palettes, "eyes.night")
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect(t, strings.has_prefix(why, "host owl at night, in the handover"), why)
	moving_add(&a, "eyes.night", def)
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, why)
}

// Where one light's kept colour is another light's in another slot, the
// handover can show it twice although each light's set alone does not.
@(test)
the_handover_is_held_where_a_base_is_not :: proc(t: ^testing.T) {
	l, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule day 6 20 sunset 4 4 night 1 1 sunrise 6 20\nkept caption day 14 62 sunset 14 46 night 11 20 sunrise 14 62\n")
	testing.expect(t, ok, problem)
	f := PALETTE_DEFAULT
	f[6], f[11] = 28, 9
	base, _ := palette_base_fault(l, f, 16, nil, "eyes.palette")
	testing.expect_value(t, base, "")
	testing.expect_value(t, palette_handover_fault(l, f, 16, nil, "eyes.palette", .Night, .Day), "eyes.palette, with night's kept slots set in and day's over them: slot 11 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day (its line 3): a palette shows each colour once")
}

// The boxes are drawn in the slots of the light the screen's palette keeps.
@(test)
the_kept_comic_follows_the_palette_on_screen :: proc(t: ^testing.T) {
	l := moving_limits(t)
	defer limits_destroy(&l)
	day, _ := comic_kept(l, .Day)
	sunset, _ := comic_kept(l, .Sunset)
	night, _ := comic_kept(l, .Night)
	testing.expect_value(t, day.balloon.name, slot_key(6))
	testing.expect_value(t, sunset.balloon.name, slot_key(4))
	testing.expect_value(t, night.balloon.name, slot_key(1))
	testing.expect_value(t, day.caption.paper.a, slot_key(14))
	testing.expect_value(t, night.caption.paper.a, slot_key(11))
	testing.expect_value(t, night.balloon.paper.a, slot_key(10))
	testing.expect_value(t, kept_key(l, .Rule, .Sunset), slot_key(4))
	testing.expect_value(t, kept_key(l, .Rule), slot_key(6))

	old_look, old_comic, old_lit, old_kept := the_look, the_comic, comic_lit, comic_by_kept
	defer {the_look, the_comic, comic_lit, comic_by_kept = old_look, old_comic, old_lit, old_kept}
	a: Assets
	defer assets_destroy(&a)
	a.limits = moving_limits(t)
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	def := moving_default()
	moving_add(&a, "default", def)
	for li in Light {
		p := def
		palette_set_kept(&p, a.limits, li)
		name := strings.concatenate({"yard_", light_word(li)}, context.temp_allocator)
		moving_add(&a, name, p)
		append(&w.scenes[0].palettes, Scene_Palette{li, strings.clone(name), strings.clone("")})
	}
	set_look_kept(a.limits)
	testing.expect(t, comic_by_kept)
	for li in Light {
		w.light = li
		testing.expect_value(t, kept_light_now(&w), li)
		comic_follow_light(&w)
		want, _ := comic_kept(a.limits, li)
		testing.expect(t, the_comic == want, light_word(li))
	}
	// The palette on screen, not the latched light: a sunset that shows
	// night's set is boxed in night's slots.
	lit := def
	lit[6], lit[14] = 28, 30 // day's pair gone: night's set only
	moving_add(&a, "yard_sunset", lit)
	w.light = .Sunset
	testing.expect_value(t, kept_light_now(&w), Light.Night)
	comic_follow_light(&w)
	want, _ := comic_kept(a.limits, .Night)
	testing.expect(t, the_comic == want, "sunset showing night's set")
	// A game that does not keep all five: the theme given, never rebuilt.
	none: Limits
	set_look_kept(none, COMIC_PARCHMENT)
	testing.expect(t, !comic_by_kept && the_comic == COMIC_PARCHMENT)
}

// The title's dusk under moving slots: the second with the first's slots,
// those of the first's light.
@(test)
the_titles_dusk_takes_the_first_lights_slots :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = moving_limits(t)
	def := moving_default()
	night := def
	night[6], night[14] = 28, 30
	moving_add(&a, "title_day", def)
	moving_add(&a, "title_night", night)
	m: Menu
	m.palettes = {"title_day", "title_night"}
	m.lights = {.Day, .Night}
	m.layers = []Layer{{sprite = {texture = {id = 1, width = 8, height = 4}}, night = {texture = {id = 2, width = 8, height = 4}}}}
	testing.expect_value(t, menu_blend_fault(&m, &a), "")
	built := palette_with_kept(night, def, &a, .Day)
	testing.expect_value(t, built[6], 20)
	testing.expect_value(t, built[14], 62)
	// A night that shows day's caption elsewhere repeats once blended.
	night[9] = 62
	moving_add(&a, "title_night", night)
	testing.expect_value(t, menu_blend_fault(&m, &a), "the title's dusk: title_night.palette, with title_day.palette's kept slots (the blend): slot 9 is EGA 62, which game.limits keeps in slot 14 for the boxes' caption by day (its line 8): a palette shows each colour once")
}

// Blue is the night's rule in slot 1 and, in this game, the day's caption in
// slot 14: a base may show it in neither, since each light sets it in its
// own slot and the other would show it twice.
@(private = "file")
TWO_SLOTS :: `# nengine limits
pixel_limit 4
palette_limit 6
kept ink     0  0
kept quiet   8  56
kept paper   10 55
kept rule    day 6 20 sunset 4 4 night 1 1 sunrise 6 20
kept caption day 14 1 sunset 14 46 night 11 59 sunrise 14 62
`

@(test)
a_colour_kept_in_two_slots_is_shown_by_a_base_in_neither :: proc(t: ^testing.T) {
	l, problem, ok := parse_limits_file(TWO_SLOTS)
	testing.expect(t, ok, problem)
	defer limits_destroy(&l)
	testing.expect_value(t, fmt.tprint(kept_colour_slots(l)), "[[0, 0], [1, -1], [4, 4], [20, 6], [46, 14], [55, 10], [56, 8], [59, 11], [62, 14]]")
	// A sunset palette with the card's blue in slot 1: a day's handover sets
	// blue in slot 14 over it, so the tools move slot 1 for a base.
	r := moving_default()
	palette_set_kept(&r, l, .Sunset)
	moved := palette_unrepeat(&r, l, 16, .Sunset, ~bit_set[Light]{})
	testing.expect_value(t, len(moved), 1)
	if len(moved) == 1 do testing.expect_value(t, moved[0], [2]int{1, 1})
	// A slot kept in the palette's own light never moves, though another
	// light keeps its colour elsewhere: at night slot 1 is the rule's.
	r = moving_default()
	palette_set_kept(&r, l, .Night)
	moved = palette_unrepeat(&r, l, 16, .Night, ~bit_set[Light]{})
	testing.expect_value(t, len(moved), 0)
}

// A role may move without changing colour: brown 20 kept in slot 6 by day
// and sunrise, slot 4 at sunset, slot 1 at night.
@(test)
a_role_that_moves_keeps_its_colour_in_each_lights_slot :: proc(t: ^testing.T) {
	l, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule day 6 20 sunset 4 20 night 1 20 sunrise 6 20\n")
	testing.expect(t, ok, problem)
	defer limits_destroy(&l)
	p := PALETTE_DEFAULT
	testing.expect_value(t, palette_kept_fault(l, p, nil, Light.Day), "")
	testing.expect_value(t, palette_kept_fault(l, p, nil, Light.Sunset), "slot 4 is EGA 4; game.limits keeps slot 4 for the boxes' rule as EGA 20 at sunset (its line 3)")
	q := p
	q[9] = 20
	testing.expect_value(t, palette_repeat_fault(l, q, 16), "slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 3): a palette shows each colour once")
}

@(private = "file", thread_local)
ride_clock: Light

// A yard with a palette for each light (the card's own, which holds day's,
// night's and sunrise's sets; at sunset with sunset's set), and two hosts:
// one whose file is that palette too, one with a night file of its own.
@(private = "file")
ride_world :: proc(t: ^testing.T, w: ^World, a: ^Assets) {
	a.limits = moving_limits(t)
	def := moving_default()
	moving_add(a, "default", def)
	sunset := def
	palette_set_kept(&sunset, a.limits, .Sunset)
	moving_add(a, "yard_sunset", sunset)
	moving_add(a, "hawk_eyes", def)
	own := def
	own[6], own[14] = 28, 30 // its own colours where day keeps its pair
	moving_add(a, "bat_eyes", def)
	moving_add(a, "bat_eyes.night", own)
	w.assets = a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\npalette sunset yard_sunset\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	w.on_light_now = proc(w: ^World) -> Light {return ride_clock}
}

// After a ride whose room's light is latched behind the clock, the boxes are
// in the clock's light: the light the host's palette was built for, though
// that palette holds day's set as well (review A and B, fault 1).
@(test)
the_boxes_follow_the_light_the_hosts_palette_was_built_for :: proc(t: ^testing.T) {
	old_look, old_comic, old_lit, old_kept := the_look, the_comic, comic_lit, comic_by_kept
	defer {the_look, the_comic, comic_lit, comic_by_kept = old_look, old_comic, old_lit, old_kept}
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	ride_world(t, &w, &a)
	set_look_kept(a.limits)
	hosts := []Host{{name = "hawk", palette = "hawk_eyes", attention = []Glance{{look = "yard"}}}, {name = "bat", palette = "bat_eyes", attention = []Glance{{look = "yard"}}}}
	w.hosts = hosts
	defer w.hosts = nil

	// Her room at sunset, the clock at night: during the handover the boxes
	// are her room's, sunset's; once it is done, night's.
	ride_clock = .Sunset
	relight(&w)
	ride_clock = .Night
	w.ride = {phase = .Going, host = 0, cam_room = 0, t = GOING_SECS * 0.7}
	defer w.ride = {}
	testing.expect_value(t, kept_light_now(&w), Light.Sunset)
	w.ride.phase = .Riding
	testing.expect_value(t, kept_light_now(&w), Light.Night)
	comic_follow_light(&w)
	night, _ := comic_kept(a.limits, .Night)
	testing.expect(t, the_comic == night, "the comic in night's slots")
	testing.expect_value(t, the_comic.balloon.name, slot_key(1))
	// Her room by day, the clock at night: the same.
	ride_clock = .Day
	relight(&w)
	ride_clock = .Night
	testing.expect_value(t, kept_light_now(&w), Light.Night)
	w.ride.phase = .Going
	testing.expect_value(t, kept_light_now(&w), Light.Day)
}

// The pair a ride's frame blends: her room's palette, latched by day, and
// the host's night file with the room's kept slots, those of day, the light
// the room's palette was built for, though it holds night's set too
// (review B, fault 3).
@(test)
a_rides_blend_takes_the_rooms_slots_for_the_light_it_was_built_for :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	ride_world(t, &w, &a)
	hosts := []Host{{name = "bat", palette = "bat_eyes", attention = []Glance{{look = "yard"}}}}
	w.hosts = hosts
	defer w.hosts = nil
	ride_clock = .Day
	relight(&w)
	ride_clock = .Night
	w.ride = {phase = .Going, host = 0, cam_room = 0, t = GOING_SECS * 0.7}
	defer w.ride = {}
	first, second, light, blend := ride_blend_pair(&w)
	testing.expect(t, blend)
	testing.expect_value(t, light, Light.Day)
	testing.expect_value(t, first, moving_default())
	testing.expect_value(t, second[6], 28) // the host's night file, as found
	// As screen_blend_end shows it: the room's kept slots of that light.
	shown := palette_with_kept(second, first, &a, light)
	testing.expect_value(t, shown[6], 20) // day's rule over the host's 28
	testing.expect_value(t, shown[14], 62) // day's caption over the host's 30
	testing.expect_value(t, shown[1], 1)
	testing.expect_value(t, palette_repeat_fault(a.limits, shown, 16), "")
	// No blend before the host shows, nor once the handover is done.
	w.ride.t = GOING_SECS * 0.3
	_, _, _, blend = ride_blend_pair(&w)
	testing.expect(t, !blend)
	w.ride.phase = .Riding
	_, _, _, blend = ride_blend_pair(&w)
	testing.expect(t, !blend)
}

// A host with no palette of its own: once its view shows, its room in the
// clock's light, and the boxes in that light's slots though the room's
// palette holds day's set too and her light is latched by day (fix round 2).
@(test)
a_ride_without_a_host_palette_boxes_in_the_clocks_light :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	ride_world(t, &w, &a)
	hosts := []Host{{name = "hawk", attention = []Glance{{look = "yard"}}}}
	w.hosts = hosts
	defer w.hosts = nil
	ride_clock = .Day
	relight(&w)
	ride_clock = .Night
	w.ride = {phase = .Going, host = 0, cam_room = 0, t = GOING_SECS * 0.2}
	defer w.ride = {}
	_, l := screen_palette_lit(&w)
	testing.expect_value(t, l, Light.Day) // her own room until the view shows
	w.ride.phase = .Riding
	p: Palette
	p, l = screen_palette_lit(&w)
	testing.expect_value(t, p, moving_default())
	testing.expect_value(t, l, Light.Night)
	testing.expect_value(t, kept_light_now(&w), Light.Night)
}

@(private = "file", thread_local)
rule_own: bool

// A game's own rule that hands the rest on to the engine's: the light the
// engine's palette was built for, so after a ride latched by day with the
// clock at night the boxes are night's; its own screen, the light it says
// (fix round 2).
@(test)
a_games_own_rule_keeps_the_light_its_palette_was_built_for :: proc(t: ^testing.T) {
	old_look, old_comic, old_lit, old_kept := the_look, the_comic, comic_lit, comic_by_kept
	defer {the_look, the_comic, comic_lit, comic_by_kept = old_look, old_comic, old_lit, old_kept}
	a: Assets
	defer assets_destroy(&a)
	w: World
	defer destroy_world(&w)
	ride_world(t, &w, &a)
	set_look_kept(a.limits)
	w.screen_palette = proc(w: ^World, say: ^strings.Builder) -> (Palette, Light) {
		if rule_own {
			if say != nil do strings.write_string(say, "the game's")
			p, _ := palette_named(w.assets, "yard_sunset")
			return p, .Sunset
		}
		return screen_palette_lit(w, say)
	}
	// The host's file holds day's set as well as night's.
	hosts := []Host{{name = "hawk", palette = "hawk_eyes", attention = []Glance{{look = "yard"}}}}
	w.hosts = hosts
	defer w.hosts = nil
	ride_clock = .Day
	relight(&w)
	ride_clock = .Night
	w.ride = {phase = .Riding, host = 0, cam_room = 0}
	defer w.ride = {}
	_, l := screen_palette_built(&w)
	testing.expect_value(t, l, Light.Night)
	testing.expect_value(t, kept_light_now(&w), Light.Night)
	comic_follow_light(&w)
	night, _ := comic_kept(a.limits, .Night)
	testing.expect(t, the_comic == night, "the comic in night's slots")
	rule_own = true
	defer rule_own = false
	testing.expect_value(t, kept_light_now(&w), Light.Sunset)
}

// The title's boxes in the light its palette was built for: the first's, then
// the second's once it is shown, though both palettes hold day's set.
@(test)
the_titles_boxes_follow_the_light_its_palette_was_built_for :: proc(t: ^testing.T) {
	old_look, old_comic, old_lit, old_kept := the_look, the_comic, comic_lit, comic_by_kept
	defer {the_look, the_comic, comic_lit, comic_by_kept = old_look, old_comic, old_lit, old_kept}
	a: Assets
	defer assets_destroy(&a)
	a.limits = moving_limits(t)
	def := moving_default()
	moving_add(&a, "title_day", def)
	night := def
	night[2] = 16 // another file, still holding day's and night's sets
	moving_add(&a, "title_night", night)
	m: Menu
	m.palettes = {"title_day", "title_night"}
	m.lights = {.Day, .Night}
	m.layers = []Layer{{sprite = {texture = {id = 1, width = 8, height = 4}}, night = {texture = {id = 2, width = 8, height = 4}}}}
	testing.expect_value(t, menu_kept_light(&m, 0, &a), Light.Day)
	testing.expect_value(t, menu_kept_light(&m, 0.6, &a), Light.Day) // it blends: the first until every pixel has turned
	testing.expect_value(t, menu_kept_light(&m, 1, &a), Light.Night)
	set_look_kept(a.limits)
	menu_follow_light(&m, 1, &a)
	want, _ := comic_kept(a.limits, .Night)
	testing.expect(t, the_comic == want, "the title's comic at night")
	menu_follow_light(&m, 0, &a)
	want, _ = comic_kept(a.limits, .Day)
	testing.expect(t, the_comic == want, "the title's comic by day")
	testing.expect(t, strings.has_suffix(menu_palette_words(&m, 1, &a), "; boxes: night's slots"), menu_palette_words(&m, 1, &a))
}
