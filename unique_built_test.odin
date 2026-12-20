package nengine

import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// No colour twice in a palette the game builds as it shows it (20 Dec
// 2026): the default under a close-up, a host's base file, a peep's, each
// with the hour's kept colours set in; the words; the tools' unrepeat.

@(test)
a_built_palette_that_shows_a_colour_twice_is_refused :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	a.limits = lim
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	// The built-in default is the card's own: at night slot 6 is set to EGA
	// 1, and slot 1 shows blue too. (The yard has no lines: the room check
	// says the default first, so give it every light's own.)
	for l in Light {
		p := PALETTE_DEFAULT
		palette_set_kept(&p, a.limits, l)
		p[1], p[4] = 9, 12 // blue and red away from night's and sunset's rule
		p[12] = 36
		name := strings.concatenate({"yard_", light_word(l)}, context.temp_allocator)
		if a.palettes == nil do a.palettes = make(map[string]Named_Palette)
		a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
		append(&w.scenes[0].palettes, Scene_Palette{l, strings.clone(name), strings.clone("")})
	}
	problem2, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem2, "the default under a close-up, a card or a cut shot at sunset: the built-in default, with sunset's kept slots set in: slot 4 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once")

	// A default whose other slots keep clear of every light's rule.
	def := PALETTE_DEFAULT
	def[1], def[4] = 9, 12
	def[12] = 36
	a.palettes[strings.clone("default")] = Named_Palette{name = strings.clone("default"), palette = def, size = PALETTE_SLOTS}
	problem2, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem2)

	// A host's base file: a night set, by day given day's rule, which slot 9 shows.
	eyes := def
	eyes[6], eyes[9] = 1, 20
	a.palettes[strings.clone("eyes")] = Named_Palette{name = strings.clone("eyes"), palette = eyes, size = PALETTE_SLOTS}
	hosts := []Host{{name = "owl", palette = "eyes"}}
	w.hosts = hosts
	defer w.hosts = nil
	problem2, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem2, "host owl by day: eyes.palette, with day's kept slots set in: slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day (its line 3): a palette shows each colour once")
	eyes[9] = 33
	a.palettes["eyes"] = Named_Palette{name = a.palettes["eyes"].name, palette = eyes, size = PALETTE_SLOTS}
	problem2, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem2)
}

@(test)
the_repeat_fault_names_both_slots :: proc(t: ^testing.T) {
	none: Limits
	testing.expect_value(t, palette_repeat_fault(none, PALETTE_DEFAULT, 16), "")
	p := PALETTE_DEFAULT
	p[12] = 2
	testing.expect_value(t, palette_repeat_fault(none, p, 16), "slot 12 is EGA 2, as slot 2 is: a palette shows each colour once")
	testing.expect_value(t, palette_repeat_fault(none, p, 12), "") // only the game's slots count
	lines: [PALETTE_SLOTS_MAX]int
	for i in 0 ..< 16 do lines[i] = i + 2
	testing.expect_value(t, palette_repeat_fault(none, p, 16, lines[:]), "line 14: slot 12 is EGA 2, as slot 2 is (line 4): a palette shows each colour once")
	// Kept: the slot not kept is the one to change, whichever comes first.
	lim, _, _ := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	q := PALETTE_DEFAULT
	q[9] = 0
	testing.expect_value(t, palette_repeat_fault(lim, q, 16), "slot 9 is EGA 0, which game.limits keeps in slot 0 for the boxes' ink (its line 3): a palette shows each colour once")
	// The kept slot second (slot 6 after slot 1): the slot not kept is still the one named first.
	q = PALETTE_DEFAULT
	q[1] = 20
	testing.expect_value(t, palette_repeat_fault(lim, q, 16), "slot 1 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 4): a palette shows each colour once")
	q = PALETTE_DEFAULT
	q[13] = 20
	testing.expect_value(t, palette_repeat_fault(lim, q, 16), "slot 13 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 4): a palette shows each colour once")
	testing.expect_value(t, palette_repeat_fault(lim, q, 16, nil, Light.Sunrise), "slot 13 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule at sunrise (its line 4): a palette shows each colour once")
	// The tools' unrepeat: the slot not kept gets the nearest unused colour.
	r := PALETTE_DEFAULT
	palette_set_kept(&r, lim, .Night)
	testing.expect(t, palette_repeat_fault(lim, r, 16) != "")
	changed := palette_unrepeat(&r, lim, 16, .Night)
	testing.expect_value(t, len(changed), 1)
	testing.expect_value(t, changed[0], [2]int{1, 1})
	testing.expect_value(t, r[6], 1)
	testing.expect(t, r[1] != 1)
	testing.expect_value(t, palette_repeat_fault(lim, r, 16), "")
}

// The rest of what the built check covers: a glance's palette, a peep's
// aperture palette, a peep's painted far half, and the title's dusk (the
// second with the first's kept slots, refused by run_game).
@(test)
every_built_palette_is_checked :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	a.limits = lim
	a.palettes = make(map[string]Named_Palette)
	add :: proc(a: ^Assets, name: string, p: Palette) {
		if old, has := &a.palettes[name]; has {
			old.palette = p
			return
		}
		a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
	}
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	// A default clear of every light's rule, and each light's own for the yard.
	def := PALETTE_DEFAULT
	def[1], def[4], def[12] = 9, 12, 36
	add(&a, "default", def)
	for l in Light {
		p := def
		palette_set_kept(&p, a.limits, l)
		name := strings.concatenate({"yard_", light_word(l)}, context.temp_allocator)
		add(&a, name, p)
		append(&w.scenes[0].palettes, Scene_Palette{l, strings.clone(name), strings.clone("")})
	}
	why, fine := palette_names_check(&w, &a)
	testing.expect(t, fine, why)
	// Slot 9 at sunset's rule: clear by day, a repeat once sunset's is set in.
	bad := def
	bad[9] = 4
	add(&a, "bad", bad)

	// A glance's own palette.
	looks := []Glance{{look = "down", palette = "bad"}}
	hosts := []Host{{name = "owl", attention = looks}}
	w.hosts = hosts
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "host owl, glance down by day, in the handover with the room outside still at sunset (the light outside is latched): bad.palette, with sunset's kept slots set in: slot 9 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once")
	w.hosts = nil

	// A peep's aperture palette.
	append(&w.scenes[0].objects, Object{name = strings.clone("gap"), peep = {is = true, palette = strings.clone("bad")}})
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "yard: peep gap at sunset: bad.palette, with sunset's kept slots set in: slot 9 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once")
	gap := find_object(&w.scenes[0], "gap")
	delete(gap.peep.palette)
	gap.peep.palette = strings.clone("default")
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, why)

	// A peep's painted far half with its own palette.
	shot := Sprite{texture = {id = 1}, own_palette = "bad"}
	windows := []Peep_Window{{peep = "gap", shot = &shot}}
	w.peep_windows = windows
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "peep gap's far half at sunset: bad.palette, with sunset's kept slots set in: slot 9 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once")
	w.peep_windows = nil

	// The title's dusk: title_night carries night's set, and slot 9 shows day's
	// rule, EGA 20: fine alone, a repeat once the blend gives it day's kept slots.
	day := def
	night := def
	palette_set_kept(&night, a.limits, .Night)
	night[9] = 20
	add(&a, "title_day", day)
	add(&a, "title_night", night)
	m: Menu
	m.palettes = {"title_day", "title_night"}
	m.layers = []Layer{{sprite = {texture = {id = 1, width = 8, height = 4}}, night = {texture = {id = 2, width = 8, height = 4}}}}
	testing.expect(t, menu_blends(&m, &a))
	testing.expect_value(t, menu_blend_fault(&m, &a), "the title's dusk: title_night.palette, with title_day.palette's kept slots (the blend): slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day and at sunrise (its line 3): a palette shows each colour once")
	testing.expect(t, strings.contains(menu_palette_words(&m, 0.5, &a), "(REPEAT: the title's dusk: "))
	night[9] = 33
	add(&a, "title_night", night)
	testing.expect_value(t, menu_blend_fault(&m, &a), "")
	testing.expect(t, !strings.contains(menu_palette_words(&m, 0.5, &a), "REPEAT"))
}

// A ride's handover: the host's file for the clock's light is shown with the
// room's kept slots, and an outdoor room may still be drawn in any light
// before (the light outside is latched, and in one room it can fall two or
// more lights behind). So a host's and a glance's file, whichever light finds
// it, is held to all four lights' kept colours (palette_base_fault).
@(test)
a_hosts_palette_is_held_to_every_light :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	a.limits = lim
	a.palettes = make(map[string]Named_Palette)
	add :: proc(a: ^Assets, name: string, p: Palette) {
		if old, has := &a.palettes[name]; has {
			old.palette = p
			return
		}
		a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
	}
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, parsed := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\n", nil)
	testing.expect(t, parsed)
	append(&w.scenes, s)
	def := PALETTE_DEFAULT
	def[1], def[4], def[12] = 9, 12, 36
	add(&a, "default", def)
	for l in Light {
		p := def
		palette_set_kept(&p, a.limits, l)
		name := strings.concatenate({"yard_", light_word(l)}, context.temp_allocator)
		add(&a, name, p)
		append(&w.scenes[0].palettes, Scene_Palette{l, strings.clone(name), strings.clone("")})
	}
	add(&a, "eyes", def)
	night := def
	palette_set_kept(&night, a.limits, .Night)
	hosts := []Host{{name = "owl", palette = "eyes"}}
	w.hosts = hosts
	defer w.hosts = nil

	// A step behind: a night file lawful at night that shows sunset's rule.
	night[4] = 4
	add(&a, "eyes.night", night)
	why, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "host owl at night, in the handover with the room outside still at sunset (the light outside is latched): eyes.night.palette, with sunset's kept slots set in: slot 4 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once")
	seen, _, _ := palette_lit(&a, "eyes", .Night)
	palette_set_kept(&seen, a.limits, .Night)
	testing.expect(t, palette_repeat_fault(a.limits, palette_with_kept(seen, a.palettes["yard_sunset"].palette, &a, .Sunset), 16) != "")

	// Two steps behind: the clock at night, the room outside still by day
	// (she has stood in it since the afternoon). Day's rule is EGA 20.
	night[4] = 12
	night[9] = 20
	add(&a, "eyes.night", night)
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "host owl at night, in the handover with the room outside still by day (the light outside is latched): eyes.night.palette, with day's kept slots set in: slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day (its line 3): a palette shows each colour once")
	seen, _, _ = palette_lit(&a, "eyes", .Night)
	palette_set_kept(&seen, a.limits, .Night)
	testing.expect(t, palette_repeat_fault(a.limits, palette_with_kept(seen, a.palettes["yard_day"].palette, &a, .Day), 16) != "")
	night[9] = 33
	add(&a, "eyes.night", night)
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, why)

	// A glance's file is held the same way, two steps behind too.
	add(&a, "peer", def)
	peer := night
	peer[9] = 20
	add(&a, "peer.night", peer)
	looks := []Glance{{look = "down", palette = "peer"}}
	hosts[0].attention = looks
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, why, "host owl, glance down at night, in the handover with the room outside still by day (the light outside is latched): peer.night.palette, with day's kept slots set in: slot 9 is EGA 20, which game.limits keeps in slot 6 for the boxes' rule by day (its line 3): a palette shows each colour once")
	peer[9] = 33
	add(&a, "peer.night", peer)
	why, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, why)
}

// `!palette`'s `repeats:` line (screen_repeats): the screen's palette, then
// a blend's second, but not while a fade is on.
@(test)
the_repeats_line_says_a_repeat :: proc(t: ^testing.T) {
	none: Limits
	clean := PALETTE_DEFAULT
	twice := PALETTE_DEFAULT
	twice[9] = 1
	testing.expect_value(t, screen_repeats(none, clean, clean, clean, false, 16), "none")
	testing.expect_value(t, screen_repeats(none, twice, twice, clean, false, 16), "slot 9 is EGA 1, as slot 1 is: a palette shows each colour once")
	testing.expect_value(t, screen_repeats(none, clean, clean, twice, true, 16), "slot 9 is EGA 1, as slot 1 is: a palette shows each colour once")
	testing.expect_value(t, screen_repeats(none, clean, clean, twice, false, 16), "none") // no blend: no second
	faded := palette_faded(clean, 0.5)
	testing.expect_value(t, screen_repeats(none, clean, faded, twice, true, 16), "none") // a fade on: the second is not read
}

// `!palette` says the repeats it reads (palette_report): the screen's own,
// and a mask's second palette when two are blended.
@(test)
the_palette_bang_says_a_repeat :: proc(t: ^testing.T) {
	w: World
	clean := PALETTE_DEFAULT
	twice := PALETTE_DEFAULT
	twice[9] = 1
	none := rl.Image{}
	report := palette_report(&w, "yard", clean, clean, clean, none, "0 px", "0 px", 16)
	testing.expect(t, strings.contains(report, "\n    repeats: none\n"), report)
	report = palette_report(&w, "yard", twice, twice, clean, none, "0 px", "0 px", 16)
	testing.expect(t, strings.contains(report, "\n    repeats: slot 9 is EGA 1, as slot 1 is: a palette shows each colour once\n"), report)
	// Two palettes by a mask: the second is read.
	mask := rl.GenImageColor(4, 4, BEGA[15])
	defer rl.UnloadImage(mask)
	report = palette_report(&w, "yard", clean, clean, twice, mask, "0 px", "0 px", 16)
	testing.expect(t, strings.contains(report, "\n    repeats: slot 9 is EGA 1, as slot 1 is: a palette shows each colour once\n"), report)
	// No mask: the second is not shown, so not read.
	report = palette_report(&w, "yard", clean, clean, twice, none, "0 px", "0 px", 16)
	testing.expect(t, strings.contains(report, "\n    repeats: none\n"), report)
}

// Two slots moved by palette_unrepeat never take one colour: at night black
// twice (slot 9 and the ink) and blue (the rule's) both move, to 8 and 16.
@(test)
two_moves_take_two_colours :: proc(t: ^testing.T) {
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	p := PALETTE_DEFAULT
	p[9] = 0
	palette_set_kept(&p, lim, .Night)
	moved := palette_unrepeat(&p, lim, 16, .Night)
	testing.expect_value(t, len(moved), 2)
	testing.expect_value(t, p[1], 8) // 8 and 9 are as near blue: the lower
	testing.expect_value(t, p[9], 16) // 8 is taken: 16 and 32 as near black, the lower
	testing.expect_value(t, palette_repeat_fault(lim, p, 16, light = Light.Night), "")
}
