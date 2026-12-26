package nengine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// The kept slots of these tests: ink 0 black, paper 15 cream, quiet 8 dark
// grey, and a rule and caption that follow the light (sunrise as day).
@(private = "file")
KEPT_LIMITS :: `# nengine limits
pixel_limit 4
palette_limit 6
kept ink     0  0
kept paper   15 55
kept quiet   8  56
kept rule    6  day 20 sunset 4 night 1 sunrise 20
kept caption 14 day 62 sunset 46 night 59 sunrise 62
`

@(private = "file")
kept_limits :: proc(t: ^testing.T) -> Limits {
	l, problem, ok := parse_limits_file(KEPT_LIMITS)
	testing.expect(t, ok, problem)
	return l
}

// The card's own with the kept colours of light `l`. No colour twice (20
// Dec 2026): a slot that is not kept and shows any light's kept colour
// (blue, night's rule; red, sunset's) takes the first colour nobody uses, so
// the palette is unique whichever light's kept colours are set into it.
@(private = "file")
kept_palette :: proc(lim: Limits, l: Light) -> (p: Palette) {
	p = PALETTE_DEFAULT
	taken: [64]bool
	is_kept: [PALETTE_SLOTS_MAX]bool
	for k, role in lim.kept {
		if role not_in lim.kept_named do continue
		is_kept[k.slot[.Day]] = true
		for li in Light do taken[k.ega[li]] = true
	}
	used: [64]bool
	for i in 0 ..< PALETTE_SLOTS do used[p[i]] = true
	for i in 0 ..< PALETTE_SLOTS {
		if is_kept[i] || !taken[p[i]] do continue
		for e in 0 ..< 64 {
			if taken[e] || used[e] do continue
			p[i], used[e] = u8(e), true
			break
		}
	}
	palette_set_kept(&p, lim, l)
	return
}

@(private = "file")
put_palette :: proc(a: ^Assets, name: string, p: Palette) {
	if a.palettes == nil do a.palettes = make(map[string]Named_Palette)
	a.palettes[strings.clone(name)] = Named_Palette{name = strings.clone(name), palette = p, size = PALETTE_SLOTS}
}

@(test)
a_limits_file_keeps_slots_by_role :: proc(t: ^testing.T) {
	l := kept_limits(t)
	defer limits_destroy(&l)
	testing.expect_value(t, l.kept_named, bit_set[Kept_Role]{.Ink, .Paper, .Quiet, .Rule, .Caption})
	testing.expect_value(t, l.kept[.Paper].slot, [Light]int{.Day = 15, .Sunset = 15, .Night = 15, .Sunrise = 15})
	testing.expect_value(t, l.kept[.Paper].ega[.Night], 55)
	testing.expect(t, !l.kept[.Paper].varies)
	testing.expect(t, l.kept[.Rule].varies)
	testing.expect_value(t, l.kept[.Rule].ega, [Light]u8{.Day = 20, .Sunset = 4, .Night = 1, .Sunrise = 20})
	testing.expect_value(t, l.kept[.Caption].line, 8)

	// A game that keeps none is checked for nothing.
	none, _, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\n")
	testing.expect(t, ok)
	testing.expect_value(t, none.kept_named, bit_set[Kept_Role]{})
	testing.expect_value(t, palette_kept_fault(none, Palette{}), "")
	testing.expect_value(t, kept_lights(none, Palette{}), bit_set[Light]{.Day, .Sunset, .Night, .Sunrise})
}

@(test)
a_bad_kept_line_says_what :: proc(t: ^testing.T) {
	cases := [][2]string {
		{"kept face 3 60", "line 3: kept face: not a role (ink, paper, quiet, rule, caption)"},
		{"kept ink 0 0\nkept ink 1 0", "line 4: kept ink again (first on line 3)"},
		{"kept ink 0 0\nkept paper 0 55", "line 4: kept paper 0: slot 0 is kept already (line 3)"},
		{"kept paper 16 55", "line 3: kept paper 16: slot 16 is past this game's 16 (0-15)"},
		{"kept paper x 55", "line 3: kept paper x: not a slot (0-63)"},
		{"kept paper 15 64", "line 3: kept paper: \"64\" is not an EGA colour (0-63)"},
		{"kept paper 15", "line 3: a kept line is `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset <EGA> night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>`"},
		{"kept rule 6 day 20 dusk 4 night 1 sunrise 20", "line 3: kept rule: \"dusk\" is not a light (day, sunset, night, sunrise); a kept line is `kept <role> <slot> <EGA>`, `kept <role> <slot> day <EGA> sunset <EGA> night <EGA> sunrise <EGA>` or `kept <role> day <slot> <EGA> sunset <slot> <EGA> night <slot> <EGA> sunrise <slot> <EGA>`"},
		{"kept rule 6 day 20 day 4 night 1 sunrise 20", "line 3: kept rule: day twice"},
		{"colours 16", "line 3: \"colours\" is not a limits line (pixel_limit, palette_limit, default_palette, kept)"},
	}
	for c in cases {
		_, problem, ok := parse_limits_file(fmt.tprintf("pixel_limit 4\npalette_limit 6\n%v\n", c[0]))
		testing.expect(t, !ok, c[0])
		testing.expect_value(t, problem, c[1])
	}
	// In a game of 32, slot 16 may be kept.
	wide, _, ok := parse_limits_file("pixel_limit 5\npalette_limit 6\nkept paper 16 55\n")
	testing.expect(t, ok)
	testing.expect_value(t, wide.kept[.Paper].slot, [Light]int{.Day = 16, .Sunset = 16, .Night = 16, .Sunrise = 16})
}

@(test)
a_palette_must_show_the_kept_slots :: proc(t: ^testing.T) {
	l := kept_limits(t)
	defer limits_destroy(&l)
	for li in Light {
		p := kept_palette(l, li)
		testing.expect_value(t, palette_kept_fault(l, p), "")
		testing.expect_value(t, palette_kept_fault(l, p, nil, li), "")
		testing.expect(t, li in kept_lights(l, p))
	}
	// Day and sunrise keep the same, so one palette serves both.
	testing.expect_value(t, kept_lights(l, kept_palette(l, .Day)), bit_set[Light]{.Day, .Sunrise})

	// A slot kept the same in every light, wrong: said with its line.
	p := kept_palette(l, .Night)
	p[15] = 63
	lines: [PALETTE_SLOTS_MAX]int
	for i in 0 ..< 16 do lines[i] = i + 3
	testing.expect_value(t, palette_kept_fault(l, p, lines[:]), "line 18: slot 15 is EGA 63; game.limits keeps slot 15 for the boxes' paper as EGA 55 (its line 5)")
	testing.expect_value(t, kept_lights(l, p), bit_set[Light]{})

	// The rule of one light and the caption of another: no light's set.
	p = kept_palette(l, .Night)
	p[14] = 62
	testing.expect_value(t, palette_kept_fault(l, p, lines[:]), "line 9: slot 6 (rule) is EGA 1, slot 14 (caption) is EGA 62: game.limits keeps them as one light's set (day 20 62; sunset 4 46; night 1 59; sunrise 20 62)")

	// For a light: that light's.
	p = kept_palette(l, .Day)
	testing.expect_value(t, palette_kept_fault(l, p, nil, .Night), "slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 7)")
	testing.expect_value(t, palette_kept_fault(l, p, nil, .Sunrise), "")
}

// A palette file that breaks the kept slots is refused when it loads, with
// its path and line; one that keeps them loads.
@(test)
a_palette_that_breaks_the_kept_slots_is_refused :: proc(t: ^testing.T) {
	dir := kept_folder(t)
	defer os.remove_all(dir)
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	write :: proc(t: ^testing.T, dir, name: string, p: Palette) -> string {
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "palette %v\n", name)
		for i in 0 ..< 16 do fmt.sbprintf(&b, "slot %v %v\n", i, p[i])
		path := fmt.tprintf("%v/%v.palette", dir, name)
		testing.expect(t, os.write_entire_file(path, transmute([]u8)strings.to_string(b)) == nil)
		return path
	}
	good := write(t, dir, "camp_night", kept_palette(a.limits, .Night))
	testing.expect(t, assets_load_palette(&a, good))
	bad := write(t, dir, "plain", PALETTE_DEFAULT)
	testing.expect(t, !assets_load_palette(&a, bad))
	testing.expect_value(t, len(a.palette_problems), 1)
	if len(a.palette_problems) == 1 {
		testing.expect_value(t, a.palette_problems[0], fmt.tprintf("%v: line 17: slot 15 is EGA 63; game.limits keeps slot 15 for the boxes' paper as EGA 55 (its line 5)", bad))
	}
	testing.expect(t, "plain" not_in a.palettes)
}

@(private = "file")
kept_folder :: proc(t: ^testing.T) -> string {
	tmp, err := os.temp_directory(context.temp_allocator)
	testing.expect(t, err == nil)
	dir, err2 := os.make_directory_temp(tmp, fmt.tprintf("nengine_kept_%v_*", os.get_pid()), context.temp_allocator)
	testing.expect(t, err2 == nil)
	return dir
}

// A room's palette for a light must carry that light's kept colours, a
// borrowed light's included; a host's palette in each light too; a host
// names a palette or a map, and a palette it names must have a file.
@(test)
the_kept_slots_are_held_by_light :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	put_palette(&a, "camp_day", kept_palette(a.limits, .Day))
	put_palette(&a, "camp_night", kept_palette(a.limits, .Night))
	put_palette(&a, "camp_dusk", kept_palette(a.limits, .Sunset))
	put_palette(&a, "default", kept_palette(a.limits, .Day))
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, ok := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\npalette day camp_day\npalette night camp_night\n", nil)
	testing.expect(t, ok)
	append(&w.scenes, s)
	// No line for sunset: the default shows then, and it carries day's pair.
	problem, fine := palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: no palette line at sunset, so the default shows: default.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 4 at sunset (its line 7)")
	// Only a line with a when=: the default shows when it does not hold.
	append(&w.scenes[0].palettes, Scene_Palette{.Sunset, strings.clone("camp_dusk"), strings.clone("lamps")})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: only palette lines with a when= at sunset, so the default shows: default.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 4 at sunset (its line 7)")
	old_only := w.scenes[0].palettes[2].only
	w.scenes[0].palettes[2].only = strings.clone("")
	delete(old_only)
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)

	// The day palette named for the night.
	night_name := w.scenes[0].palettes[1].name
	w.scenes[0].palettes[1].name = "camp_day"
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: palette night camp_day at night: camp_day.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 7)")
	w.scenes[0].palettes[1].name = night_name

	// A sunset painting with no sunrise line: sunrise borrows sunset's line,
	// and sunset's rule is not sunrise's.
	w.scenes[0].backdrop_painted = {.Day, .Sunset}
	append(&w.scenes[0].palettes, Scene_Palette{.Sunset, strings.clone("camp_dusk"), strings.clone("")})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: palette sunset camp_dusk at sunrise: camp_dusk.palette slot 6 is EGA 4; game.limits keeps slot 6 for the boxes' rule as EGA 20 at sunrise (its line 7)")
	append(&w.scenes[0].palettes, Scene_Palette{.Sunrise, strings.clone("camp_day"), strings.clone("")})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)

	// Hosts.
	hosts := []Host{{name = "owl", palette = "owl_eyes"}}
	w.hosts = hosts
	defer w.hosts = nil
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl names palette owl_eyes, and there is no owl_eyes.palette (a light's own is owl_eyes.<light>.palette, beside it)")
	// Its base is any one light's (a night animal needs no day palette); a
	// file for a light is that light's.
	eyes := kept_palette(a.limits, .Night)
	eyes[2] = 40
	put_palette(&a, "owl_eyes", eyes)
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	put_palette(&a, "owl_eyes.sunset", kept_palette(a.limits, .Day))
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl at sunset: owl_eyes.sunset.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 4 at sunset (its line 7)")
	a.palettes["owl_eyes.sunset"] = Named_Palette{name = a.palettes["owl_eyes.sunset"].name, palette = kept_palette(a.limits, .Sunset), size = PALETTE_SLOTS}
	night := kept_palette(a.limits, .Night)
	night[2] = 41
	put_palette(&a, "owl_eyes.night", night)
	// Sunrise borrows sunset's file, as a painting does, and is held to
	// sunrise's pair there (review A, fault 3).
	_, name, _ := host_palette(&a, &hosts[0], nil, .Sunrise)
	testing.expect_value(t, name, "owl_eyes.sunset")
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl at sunrise: owl_eyes.sunset.palette slot 6 is EGA 4; game.limits keeps slot 6 for the boxes' rule as EGA 20 at sunrise (its line 7)")
	put_palette(&a, "owl_eyes.sunrise", kept_palette(a.limits, .Sunrise))
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	// A host may carry a map under its palette.
	hosts[0].colours = palette_map_tones({0, 8, 7, 15})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	hosts[0].colours = {}

	// Found as a painting is: a light's own, the light it borrows, the base.
	p: Palette
	found: bool
	p, name, found = host_palette(&a, &hosts[0], nil, .Night)
	testing.expect(t, found)
	testing.expect_value(t, name, "owl_eyes.night")
	testing.expect_value(t, p, night)
	// The base, a night set, shown by day: day's pair set in (review B, fault 2).
	p, name, _ = host_palette(&a, &hosts[0], nil, .Day)
	testing.expect_value(t, name, "owl_eyes")
	testing.expect_value(t, p[6], 20)
	testing.expect_value(t, p[14], 62)
	testing.expect_value(t, p[2], 40)
	_, name, found = host_palette(&a, nil, nil, .Day)
	testing.expect(t, !found)

	// A glance into another room names its own (review B, fault 1).
	glances := []Glance{{look = "yard"}, {look = "path", palette = "owl_path"}}
	hosts[0].attention = glances
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl, glance path names palette owl_path, and there is no owl_path.palette (a light's own is owl_path.<light>.palette, beside it)")
	path := kept_palette(a.limits, .Day)
	path[3] = 44
	put_palette(&a, "owl_path", path)
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	p, name, _ = host_palette(&a, &hosts[0], &glances[1], .Night)
	testing.expect_value(t, name, "owl_path")
	testing.expect_value(t, p[3], 44)
	testing.expect_value(t, p[6], 1)
	_, name, _ = host_palette(&a, &hosts[0], &glances[0], .Night)
	testing.expect_value(t, name, "owl_eyes.night")
	put_palette(&a, "owl_path.night", kept_palette(a.limits, .Day))
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl, glance path at night: owl_path.night.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 7)")
	a.palettes["owl_path.night"] = Named_Palette{name = a.palettes["owl_path.night"].name, palette = kept_palette(a.limits, .Night), size = PALETTE_SLOTS}
	hosts[0].palette = ""
	hosts[0].colours = palette_map_tones({0, 8})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl, glance path names palette owl_path, and the host sees through a colour map: give the host a palette of its own")
	hosts[0].palette = "owl_eyes"
	hosts[0].colours = {}
	hosts[0].attention = nil

	// A peep's palette, found by light as a host's is (review A, fault 6).
	append(&w.scenes[0].objects, Object{name = strings.clone("gap"), peep = {is = true, palette = strings.clone("camp_day")}})
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem) // its base is any one light's
	put_palette(&a, "camp_day.night", kept_palette(a.limits, .Day))
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "yard: peep gap at night: camp_day.night.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 7)")
	a.palettes["camp_day.night"] = Named_Palette{name = a.palettes["camp_day.night"].name, palette = kept_palette(a.limits, .Night), size = PALETTE_SLOTS}
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)

	// A picture painted for one light, with its own palette, is held to that light.
	a.sprites[strings.clone("closeup.night")] = Sprite{own_palette = strings.clone("camp_day")}
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "sprite closeup.night, painted for night: camp_day.palette slot 6 is EGA 20; game.limits keeps slot 6 for the boxes' rule as EGA 1 at night (its line 7)")
	a.sprites["closeup.night"] = Sprite{own_palette = a.sprites["closeup.night"].own_palette}
	sp := &a.sprites["closeup.night"]
	old_own := sp.own_palette
	sp.own_palette = strings.clone("camp_night")
	delete(old_own)
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	// A host with a palette keeps the map it carries, under the palette.
	hosts[0].colours = palette_map_tones({0, 8})
	testing.expect_value(t, host_map(&hosts[0]), hosts[0].colours)
	hosts[0].colours = {}
}

@(private = "file", thread_local)
kept_now: Light

// A ride on a host with a palette: her room's until the handover is done,
// then the host's in the hour's light.
@(test)
a_ride_shows_the_hosts_own_palette :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	put_palette(&a, "camp_night", kept_palette(a.limits, .Night))
	eyes := kept_palette(a.limits, .Day) // a base file with day's pair, ridden at night
	eyes[2] = 41
	put_palette(&a, "owl_eyes", eyes)
	path := kept_palette(a.limits, .Night)
	path[3] = 44
	put_palette(&a, "owl_path", path)
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, ok := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\npalette night camp_night\n", nil)
	testing.expect(t, ok)
	append(&w.scenes, s)
	w.on_light_now = proc(w: ^World) -> Light {return kept_now}
	kept_now = .Night
	relight(&w)
	hosts := []Host{{name = "owl", palette = "owl_eyes", attention = []Glance{{look = "yard"}, {look = "path", palette = "owl_path"}}}}
	w.hosts = hosts
	defer w.hosts = nil
	w.ride = {phase = .Going, cam_room = 0}
	defer w.ride = {}
	b := strings.builder_make(context.temp_allocator)
	testing.expect_value(t, screen_palette_now(&w, &b), kept_palette(a.limits, .Night))
	testing.expect_value(t, strings.to_string(b), "ride: host owl blending in; room yard night: camp_night")
	w.ride.phase = .Riding
	strings.builder_reset(&b)
	at_night := eyes
	palette_set_kept(&at_night, a.limits, .Night) // the hour's pair, set in (review B, fault 2)
	testing.expect_value(t, screen_palette_now(&w, &b), at_night)
	testing.expect_value(t, strings.to_string(b), "ride: host owl: owl_eyes (night's kept slots)")
	// The second glance, into another room, through its own palette.
	w.ride.glance = 1
	strings.builder_reset(&b)
	testing.expect_value(t, screen_palette_now(&w, &b), path)
	testing.expect_value(t, strings.to_string(b), "ride: host owl: owl_path")
	w.ride.glance = 0
	// Its view is drawn through the map it carries, with a palette or without.
	hosts[0].colours = palette_map_of({0, 8, 8, 8, 8, 8, 8, 7, 8, 8, 8, 8, 8, 8, 15, 15})
	testing.expect_value(t, host_map(&hosts[0]), hosts[0].colours)
	hosts[0].palette = ""
	testing.expect_value(t, host_map(&hosts[0]), hosts[0].colours)
}

// The comic in the kept slots: every surface a kept slot's key.
@(test)
the_comic_draws_in_the_kept_slots :: proc(t: ^testing.T) {
	l := kept_limits(t)
	defer limits_destroy(&l)
	c, ok := comic_kept(l)
	testing.expect(t, ok)
	ink, paper, quiet, rule, caption := slot_key(0), slot_key(15), slot_key(8), slot_key(6), slot_key(14)
	testing.expect_value(t, c.balloon, Surface{paper = {a = paper, b = paper}, ink = ink, name = rule, aside = quiet, faded = quiet, rule = rule})
	testing.expect_value(t, c.caption.paper.a, caption)
	testing.expect_value(t, c.picked.paper.a, caption)
	testing.expect_value(t, c.picked.rule, rl.Color{})
	testing.expect_value(t, c.row.rule, rl.Color{})
	testing.expect_value(t, c.ground, paper)
	testing.expect_value(t, c.line, ink)
	testing.expect_value(t, c.heading, caption)
	testing.expect_value(t, c.subtitle, paper)
	testing.expect(t, c.faded_lines)
	// A greyed row or button is outlined in its faded ink; one that can be picked, in black.
	testing.expect_value(t, box_line(c, c.row, true), quiet)
	testing.expect_value(t, box_line(c, c.row, false), ink)
	testing.expect_value(t, box_line(COMIC_BEGA, COMIC_BEGA.row, true), COMIC_BEGA.line)
	testing.expect_value(t, c.card_ground, ink)
	testing.expect_value(t, kept_key(l, .Quiet), quiet)
	// Every colour in it is a kept slot's key.
	kept := []rl.Color{ink, paper, quiet, rule, caption}
	surfaces := []Surface{c.balloon, c.caption, c.prompt, c.bar, c.panel, c.row, c.picked, c.title, c.tag}
	for s in surfaces {
		for col in ([]rl.Color{s.paper.a, s.paper.b, s.ink, s.name, s.aside, s.faded}) {
			found := false
			for k in kept do if k == col do found = true
			testing.expect(t, found)
		}
	}
	// Not all five kept: no comic.
	l.kept_named -= {.Quiet}
	_, ok = comic_kept(l)
	testing.expect(t, !ok)
	testing.expect_value(t, kept_key(l, .Quiet), slot_key(0))
}

// Two palettes by a mask: the second's kept slots are the first's, and the
// CPU twin shows the masked pixels through the second.
@(test)
two_palettes_share_the_kept_slots :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	first := kept_palette(a.limits, .Day)
	second := kept_palette(a.limits, .Night)
	second[2] = 41
	both := palette_with_kept(second, first, &a, .Day)
	testing.expect_value(t, both[6], first[6])
	testing.expect_value(t, both[14], first[14])
	testing.expect_value(t, both[2], u8(41))
	testing.expect_value(t, palette_with_kept(second, first, nil, .Day), second)

	img := rl.GenImageColor(2, 1, slot_key(2))
	defer rl.UnloadImage(img)
	mask := rl.GenImageColor(2, 1, rl.BLACK)
	defer rl.UnloadImage(mask)
	rl.ImageDrawPixel(&mask, 1, 0, rl.RED)
	palette_apply_blend(&img, first, both, mask)
	px := ([^]rl.Color)(img.data)
	testing.expect_value(t, px[0], ega_colour(first[2]))
	testing.expect_value(t, px[1], ega_colour(41))
}

// A dissolve's mask marks the pixels that have turned, red, with the shown
// pixel's alpha; going back clears them.
@(test)
a_dissolve_marks_what_has_turned :: proc(t: ^testing.T) {
	from := []rl.Color{{1, 1, 1, 255}, {2, 2, 2, 0}, {3, 3, 3, 255}}
	to := []rl.Color{{9, 9, 9, 255}, {8, 8, 8, 255}, {7, 7, 7, 0}}
	mask := []rl.Color{{0, 0, 0, 255}, {0, 0, 0, 0}, {0, 0, 0, 255}}
	order := []i32{2, 0, 1}
	dissolve_mask_step(mask, from, to, order, 0, 2)
	testing.expect_value(t, mask[2], rl.Color{255, 0, 0, 0})
	testing.expect_value(t, mask[0], rl.Color{255, 0, 0, 255})
	testing.expect_value(t, mask[1], rl.Color{0, 0, 0, 0})
	dissolve_mask_step(mask, from, to, order, 2, 1)
	testing.expect_value(t, mask[0], rl.Color{0, 0, 0, 255})
	testing.expect_value(t, mask[2], rl.Color{255, 0, 0, 0})
}

// The title's dusk over dissolving layers, in two palettes that differ: the
// first until every pixel has turned (the turned ones come in by the mask);
// over layers that do not dissolve, the second from half way, as before.
@(test)
the_titles_dusk_blends_its_two_palettes :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	m: Menu
	m.palettes = {"title_day", "title_night"}
	testing.expect_value(t, menu_palette_name(&m, 0.6, &a), "title_night")
	painted := rl.Texture2D{id = 1, width = 8, height = 4}
	m.layers = []Layer{{sprite = {texture = painted}, night = {texture = {id = 2, width = 8, height = 5}}}}
	testing.expect(t, !menu_blends(&m, &a)) // not the same size: it cuts at half way
	m.layers[0].night.texture.height = 4
	testing.expect(t, menu_blends(&m, &a))
	testing.expect_value(t, menu_palette_name(&m, 0.6, &a), "title_day")
	testing.expect_value(t, menu_palette_name(&m, 1, &a), "title_night")
	testing.expect(t, strings.contains(menu_palette_words(&m, 0.6, &a), ", the turned pixels in title_night: "))
	testing.expect(t, !strings.contains(menu_palette_words(&m, 1, &a), "turned"))
	// A game that keeps no slots cuts at half way, as before: nothing to share.
	plain: Assets
	defer assets_destroy(&plain)
	testing.expect(t, !menu_blends(&m, &plain))
	testing.expect(t, !menu_blends(&m, nil))
	testing.expect_value(t, menu_palette_name(&m, 0.6, &plain), "title_night")
	m.palettes = {"title_day", "title_day"}
	testing.expect(t, !menu_blends(&m, &a))
}

// The handover's mask marks every slot of the host's view: each key mapped
// to one whose red is over half (review A, fault 1). A slot's own key would
// leave black, blue, green, cyan and about half of 16-63 unmarked.
@(test)
the_handover_mask_marks_every_slot :: proc(t: ^testing.T) {
	m := ride_mask_map()
	marked, own := 0, 0
	for s in 0 ..< PALETTE_SLOTS_MAX {
		if blend_marked(slot_key(int(m[s]))) do marked += 1
		if blend_marked(slot_key(s)) do own += 1
	}
	testing.expect_value(t, marked, PALETTE_SLOTS_MAX)
	testing.expect(t, own < PALETTE_SLOTS_MAX)
	testing.expect(t, !blend_marked(rl.Color{0x55, 0xFF, 0xFF, 255}))
	testing.expect(t, blend_marked(rl.RED))
}

// A game that keeps some of the five roles is told which are missing.
@(test)
four_kept_roles_of_five_say_so :: proc(t: ^testing.T) {
	l := kept_limits(t)
	defer limits_destroy(&l)
	testing.expect_value(t, limits_kept_partial(l), "")
	l.kept_named -= {.Caption}
	testing.expect_value(t, limits_kept_partial(l), "kept: no caption line; the boxes stay in their theme (the comic in the kept slots needs all five roles)")
	l.kept_named -= {.Ink, .Quiet}
	testing.expect_value(t, limits_kept_partial(l), "kept: no ink, quiet or caption line; the boxes stay in their theme (the comic in the kept slots needs all five roles)")
	l.kept_named = {}
	testing.expect_value(t, limits_kept_partial(l), "")
}

// A host may fold a few slots under its palette. The map is the view's: which
// slots it cannot tell apart. The palette is still the file's, sixteen colours shown once each.
@(test)
a_host_folds_slots_under_its_palette :: proc(t: ^testing.T) {
	a: Assets
	defer assets_destroy(&a)
	a.limits = kept_limits(t)
	put_palette(&a, "default", kept_palette(a.limits, .Day))
	put_palette(&a, "camp_night", kept_palette(a.limits, .Night))
	put_palette(&a, "camp_dusk", kept_palette(a.limits, .Sunset))
	put_palette(&a, "camp_dawn", kept_palette(a.limits, .Sunrise))
	eyes := kept_palette(a.limits, .Night)
	eyes[2] = 41
	put_palette(&a, "owl_eyes", eyes)
	w: World
	defer destroy_world(&w)
	w.assets = &a
	s, ok := parse_scene("# nengine scene\nscene yard\nwalk 0,0 10,0 10,10\npalette night camp_night\npalette sunset camp_dusk\npalette sunrise camp_dawn\n", nil)
	testing.expect(t, ok)
	append(&w.scenes, s)
	w.on_light_now = proc(w: ^World) -> Light {return kept_now}
	kept_now = .Night
	relight(&w)
	fold := palette_map_same()
	fold[8] = 9 // dark grey to the light blue slot
	hosts := []Host{{name = "owl", palette = "owl_eyes", colours = fold, attention = []Glance{{look = "yard"}}}}
	w.hosts = hosts
	defer w.hosts = nil
	// The loader takes the two together.
	problem, fine := palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	// The view is drawn through the map.
	testing.expect_value(t, host_map(&hosts[0]), fold)
	// A glance at a picture painted as the host sees it goes through none of it.
	painted := Glance{look = "under", unfolded = true}
	testing.expect_value(t, host_map(&hosts[0], &hosts[0].attention[0]), fold)
	testing.expect_value(t, host_map(&hosts[0], &painted), palette_map_same())
	// The palette it is shown in is the file's, whatever the map: no colour twice.
	w.ride = {phase = .Riding, cam_room = 0}
	defer w.ride = {}
	b := strings.builder_make(context.temp_allocator)
	with_map := screen_palette_now(&w, &b)
	testing.expect_value(t, palette_repeat_fault(a.limits, with_map, PALETTE_SLOTS), "")
	hosts[0].colours = {}
	strings.builder_reset(&b)
	testing.expect_value(t, screen_palette_now(&w, &b), with_map)
	// A host that carries no map sees through none.
	testing.expect_value(t, host_map(&hosts[0]), palette_map_same())
	// A glance's own palette still wants a host with a palette: a map alone is the old way.
	glances := []Glance{{look = "yard", palette = "owl_eyes"}}
	hosts[0].attention = glances
	hosts[0].colours = fold
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, fine, problem)
	hosts[0].palette = ""
	problem, fine = palette_names_check(&w, &a)
	testing.expect(t, !fine)
	testing.expect_value(t, problem, "host owl, glance yard names palette owl_eyes, and the host sees through a colour map: give the host a palette of its own")
}
