package nengine

import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

// The screen's palette: which sixteen the player sees, this frame.
//
// Everything is drawn into the canvas in slots (palette.odin: slot i is held
// as slot_key(i); slots 0-15 as BEGA[i]), and nothing that draws knows a
// palette exists.
// The one last pass, in end_canvas, shows the canvas through the palette of
// what is on the screen: a texel exactly equal to slot i's key becomes
// `ega_colour(palette[i])`, and any other colour passes as it is. So swapping
// a room's light or a close-up's mood is one table of slots, not two
// thousand textures. Nothing may blend in the canvas: a colour made by alpha
// is not a slot, and passes unmapped (dither, never alpha).
//
// One palette a screen, chosen every frame by screen_palette_rule (a game may
// put its own in `World.screen_palette`, as it does `light_tint`):
//
//   - a game's overlay that names one (`Overlay.palette`): that;
//   - an announcement that names one, or whose close-up does: that, over a
//     ride too;
//   - a ride: a host with a palette of its own (Host.palette): her room
//     until the handover is done, the host's view blended in through its
//     own (screen_blend_begin), then the host's palette in the hour's light
//     (host_palette); a host with none: her room until the host's view
//     first shows, then the host's room in its light;
//   - the death box, if its picture has its own (`palette <name>` in the
//     .sprite): that, for the dimmed room behind it too (not in a ride,
//     which draws no box: a game ends the ride before it kills her);
//   - a peep's close-up: its aperture's `palette=<name>`; else its painted
//     far half's own; else the far room's in the far room's light, if that
//     names one; else the room she stands in;
//   - a conversation's card: the default;
//   - a close-up: its picture's own (`palette <name>` in the .sprite), else
//     the default;
//   - a cutscene: its `palette=<name>` (the `cut` line); else, over a painted
//     shot, the shot's own or the default; over the room, the room's;
//   - the room: room_palette, for the light it is drawn in.
//
// Every palette is a `.palette` file, named (palette.odin). The default is
// palette_default: the one the game names, else its `default.palette`, else
// the card's own sixteen.
//
// The title (Menu.palettes) and a logo (the picture's own) pass theirs to
// end_canvas themselves (menu_palette, splash_palette). A screen over the
// room (saves, the menu bar, a death box whose picture names no palette) is
// drawn in the room's.
//
// The ride's host maps and the people's tint (Palette_Map: slots to slots)
// are drawn into the canvas, as they always were, before this pass.

// The palette the screen is shown in now: the game's choice if it makes one,
// else the engine's rule. `say`, when given, is told where it came from
// (`room hall night: yard_night`), for `!palette`; nothing is written when
// it is nil, which is every frame of play.
screen_palette_now :: proc(w: ^World, say: ^strings.Builder = nil) -> Palette {
	p, _ := screen_palette_built(w, say)
	return p
}

// The palette the screen is shown in now and the light it was built for,
// the light the boxes over it are drawn in: the game's rule's, which says
// its light (for the screens it hands on, screen_palette_lit's), else the
// engine's (screen_palette_lit).
screen_palette_built :: proc(w: ^World, say: ^strings.Builder = nil) -> (Palette, Light) {
	if w.screen_palette != nil do return w.screen_palette(w, say)
	return screen_palette_lit(w, say)
}

// The `palette` lines a room has for a light, in file order, and the light
// whose lines they are: `l`, or, when `l` has no line and no painting of its
// own, the light whose painting it borrows (light_fallback), since that
// painting was drawn for that light's palettes. No World: for a tool that
// lists what a room can look like (a sheet, a preview's choices).
room_palette_lines :: proc(sc: ^Scene, l: Light, allocator := context.temp_allocator) -> (lines: []Scene_Palette, of: Light) {
	has :: proc(sc: ^Scene, l: Light) -> bool {
		for sp in sc.palettes do if sp.light == l do return true
		return false
	}
	of = l
	if !has(sc, l) && sc.backdrop_painted != {} && l not_in sc.backdrop_painted {
		at := l
		for _ in Light {
			at = light_fallback(at)
			if at in sc.backdrop_painted {
				of = at
				break
			}
		}
	}
	out := make([dynamic]Scene_Palette, allocator)
	for sp in sc.palettes do if sp.light == of do append(&out, sp)
	return out[:], of
}

// A room's palette in a light now: of its lines for the light
// (room_palette_lines), the last whose `when=` holds. `name` is the
// palette's ("" for the default), `of` the light whose line it is, and
// `found` whether a file of that name is loaded. `p` is what to show: the
// palette, or the game's default (palette_default). Choose with this; list
// with room_palette_lines.
room_palette :: proc(w: ^World, sc: ^Scene, l: Light) -> (p: Palette, name: string, of: Light, found: bool) {
	lines: []Scene_Palette
	lines, of = room_palette_lines(sc, l)
	for sp in lines do if condition_met(w, sp.only) do name = sp.name
	p, found = palette_named(w.assets, name)
	return
}

// The engine's rule (see the top of this file), the palette only. A game's
// own rule handles its case, says the light its palette was built for, and
// hands the rest on to screen_palette_lit, which says theirs:
//
//     w.screen_palette = proc(w: ^ne.World, say: ^strings.Builder) -> (ne.Palette, ne.Light) {
//         if in_the_cellar(w) do return cellar_palette(w, say), .Night
//         return ne.screen_palette_lit(w, say)
//     }
screen_palette_rule :: proc(w: ^World, say: ^strings.Builder = nil) -> Palette {
	p, _ := screen_palette_lit(w, say)
	return p
}

// The engine's rule, and the light the palette it chose was built for: the
// light whose kept slots the boxes over it are drawn in (kept_light_now).
// A host's own palette once the handover is done: the clock's light
// (host_palette was given it); her room, during the handover too: the light
// it is drawn in (latched outdoors); a peep's: the light its palette was
// given; a palette named for a light (`<name>.night`): that light; any other
// named one, and the default under a close-up, a card or a cut shot: the
// room's light, as named_screen sets the default's kept slots.
screen_palette_lit :: proc(w: ^World, say: ^strings.Builder = nil) -> (Palette, Light) {
	if len(w.scenes) == 0 do return named_screen(w, "", say, "no room"), w.light

	if w.overlay.draw != nil && w.overlay.palette != "" {
		return named_screen(w, w.overlay.palette, say, "overlay"), named_light(w, w.overlay.palette)
	}

	if riding(w) {
		// An announcement over the host's view (`in_ride`) that names one.
		if p, l, ok := announcement_screen(w, say); ok do return p, l
		// A host that sees in a palette of its own: hers until the handover
		// is done (the host's view comes in through its own, by the mask),
		// then the host's.
		h := ride_host(w) if w.ride.host >= 0 && w.ride.host < len(w.hosts) else nil
		if p, name, has := host_palette(w.assets, h, ride_seen_glance(w), light_now(w)); has {
			if ride_handover(w) < 1 do return room_screen(w, current_scene(w), w.light, say, fmt.tprintf("ride: host %v blending in; room", h.name) if say != nil else ""), w.light
			if say != nil {
				fmt.sbprint(say, "ride: host ", h.name, sep = "")
				say_name(w, say, name, true)
				// The file's own pair, or the hour's set in (host_palette).
				if file, _ := palette_named(w.assets, name); file != p do fmt.sbprintf(say, " (%v's kept slots)", light_word(light_now(w)))
			}
			return p, light_now(w)
		}
		// Her own room until the host's view first shows: the slots that
		// move then are the few her greyed view still holds.
		sc, l := current_scene(w), w.light
		if ride_shown(ride_handover(w)) > 0 && w.ride.cam_room >= 0 && w.ride.cam_room < len(w.scenes) {
			sc, l = &w.scenes[w.ride.cam_room], light_now(w)
		}
		return room_screen(w, sc, l, say, "ride: room"), l
	}

	// The death box, over whatever else is up but an overlay (above) and an
	// announcement: its picture's own, if it has one. A card draws no box
	// (draw_canvas), so its screen stays the card's.
	_, _, card := conversation_card(w)
	card &&= !peeping(w)
	if own := w.death.portrait.own_palette; w.death_box && !card && own != "" {
		if p, l, ok := announcement_screen(w, say); ok do return p, l
		return named_screen(w, own, say, "death box"), named_light(w, own)
	}

	if peeping(w) {
		if v, ok := peep_view(w); ok {
			here := current_scene(w)
			o := find_object(here, w.peeping.object)
			// The light the far side is shown in (its room's own), or hers.
			pl := v.light if v.far_room >= 0 else room_light(w, here)
			if o != nil && o.peep.palette != "" do return lit_screen(w, o.peep.palette, pl, true, say, "peep ", w.peeping.object), pl
			if v.far_shot.texture.id != 0 && v.far_shot.own_palette != "" {
				return lit_screen(w, v.far_shot.own_palette, pl, false, say, "peep ", w.peeping.object, ": far shot"), pl
			}
			if v.far_room >= 0 {
				far := &w.scenes[v.far_room]
				if _, name, _, _ := room_palette(w, far, v.light); name != "" {
					return room_screen(w, far, v.light, say, fmt.tprintf("peep %v: far room", w.peeping.object) if say != nil else ""), v.light
				}
			}
			return room_screen(w, here, room_light(w, here), say, fmt.tprintf("peep %v: her room", w.peeping.object) if say != nil else ""), room_light(w, here)
		}
	}

	if _, _, ok := conversation_card(w); ok do return named_screen(w, "", say, "card"), named_light(w, "")

	if shot, _, ok := conversation_shot(w); ok do return named_screen(w, shot.own_palette, say, "close-up"), named_light(w, shot.own_palette)

	if cutting(w) {
		name := w.cut.cut.name if w.cut.cut != nil else "?"
		if w.cut.cut != nil && w.cut.cut.palette != "" {
			return named_screen(w, w.cut.cut.palette, say, "cut ", name), named_light(w, w.cut.cut.palette)
		}
		if shot, _, ok := cut_shot_sprite(&w.cut, w); ok {
			return named_screen(w, shot.own_palette, say, "cut ", name, ": shot ", w.cut.shot), named_light(w, shot.own_palette)
		}
	}

	if p, l, ok := announcement_screen(w, say); ok do return p, l

	sc := current_scene(w)
	return room_screen(w, sc, room_light(w, sc), say, "room"), room_light(w, sc)
}

// The light a named palette was built for: the one its name says
// (`<name>.night`), else the room's light (a named palette with no light in
// its name is every light's, and the default under a close-up is given the
// room's light's kept slots: named_screen).
@(private = "file")
named_light :: proc(w: ^World, name: string) -> Light {
	for l in Light do if l != .Day && strings.has_suffix(name, LIGHT_SUFFIX[l]) do return l
	if len(w.scenes) == 0 do return w.light
	return room_light(w, current_scene(w))
}

// What `!palette` calls the default: its name, or "built in".
@(private = "file")
default_word :: proc(a: ^Assets) -> string {
	_, name := palette_default(a)
	return name if name != "" else "built in"
}

// After `<what>`: `: <name>`, or ` (default: <which>)` for none, or the
// name and NO SUCH PALETTE for a name with no file (load_scenes stops a game
// with one).
@(private = "file")
say_name :: proc(w: ^World, say: ^strings.Builder, name: string, found: bool) {
	switch {
	case name == "":
		fmt.sbprintf(say, " (default: %v)", default_word(w.assets))
	case !found:
		fmt.sbprintf(say, ": %v (NO SUCH PALETTE: the default, %v)", name, default_word(w.assets))
	case:
		fmt.sbprintf(say, ": %v", name)
	}
}

// A screen that names its palette, or names none. `what` is only put
// together when somebody asks (`say`). The default, shown for want of a
// name (a close-up, a card or a cut shot with no palette of its own), is
// every light's, as a host's base file is: it takes the hour's kept colours
// (palette_set_kept, the room's light). A game that keeps none is untouched.
@(private = "file")
named_screen :: proc(w: ^World, name: string, say: ^strings.Builder, what: ..any) -> Palette {
	p, found := palette_named(w.assets, name)
	set := false
	l := Light.Day
	if name == "" && w.assets != nil && len(w.scenes) > 0 {
		l = room_light(w, current_scene(w))
		before := p
		palette_set_kept(&p, w.assets.limits, l)
		set = before != p
	}
	if say != nil {
		fmt.sbprint(say, ..what, sep = "")
		say_name(w, say, name, found)
		if set do fmt.sbprintf(say, " (%v's kept slots)", light_word(l))
	}
	return p
}

// A screen whose palette is shown in a known light `l` (a peep's): with
// `by_light`, `<name>.<light>` first, as a host's (palette_lit); and the
// file given the light's kept colours, so the boxes are the hour's whatever
// file is found (limits.odin, palette_set_kept; a light's own file has them
// already, kept_light_fault).
@(private = "file")
lit_screen :: proc(w: ^World, name: string, l: Light, by_light: bool, say: ^strings.Builder, what: ..any) -> Palette {
	p, found := palette_named(w.assets, name)
	shown := name
	if by_light do p, shown, found = palette_lit(w.assets, name, l)
	if !found do shown = name
	if found && w.assets != nil do palette_set_kept(&p, w.assets.limits, l)
	if say != nil {
		fmt.sbprint(say, ..what, sep = "")
		say_name(w, say, shown, found)
		if file, _ := palette_named(w.assets, shown); found && file != p do fmt.sbprintf(say, " (%v's kept slots)", light_word(l))
	}
	return p
}

@(private = "file")
room_screen :: proc(w: ^World, sc: ^Scene, l: Light, say: ^strings.Builder, what: string) -> Palette {
	p, name, of, found := room_palette(w, sc, l)
	if say != nil {
		fmt.sbprintf(say, "%v %v %v", what, sc.name, light_word(l))
		say_name(w, say, name, found)
		if name != "" && of != l do fmt.sbprintf(say, " (%v's)", light_word(of))
	}
	return p
}

// An announcement up that names a palette, or whose close-up does, and the
// light it was built for (named_light).
@(private = "file")
announcement_screen :: proc(w: ^World, say: ^strings.Builder) -> (Palette, Light, bool) {
	a := w.announcing
	if a == nil do return {}, w.light, false
	if a.palette != "" do return named_screen(w, a.palette, say, "announcement ", a.name), named_light(w, a.palette), true
	if a.shot != nil && a.shot.own_palette != "" {
		return named_screen(w, a.shot.own_palette, say, "announcement ", a.name, ": close-up"), named_light(w, a.shot.own_palette), true
	}
	return {}, w.light, false
}

// Every palette the world's files name is one the assets loaded, every
// .palette file loaded cleanly, and every scene's `palette` line could be
// read: the first problem, or ok. load_scenes runs it when it is given the
// assets, and run_game again at start for what the game binds in code (the
// announcements); it reads the game's default, the rooms, their peeps, the
// cuts, the pictures and the announcements.
palette_names_check :: proc(w: ^World, a: ^Assets) -> (problem: string, ok: bool) {
	if len(a.palette_problems) > 0 {
		first := a.palette_problems[0]
		if strings.has_prefix(first, "limits: ") do return first, false
		return fmt.tprintf("palette: %v", first), false
	}
	missing :: proc(a: ^Assets, name: string) -> bool {
		_, found := palette_named(a, name)
		return name != "" && !found
	}
	has :: proc(name: string, data: rawptr) -> bool {
		_, found := palette_named((^Assets)(data), name)
		return found
	}
	if fault := limits_default_missing(a.limits, has, a); fault != "" do return fault, false
	for &sc in w.scenes {
		if len(sc.palette_bad) > 0 {
			return fmt.tprintf("%v: %q is not a palette line: `palette <day|sunset|night|sunrise> <name> [when=<condition>]`", sc.name, sc.palette_bad[0]), false
		}
		// The last line that holds wins, so a plain line after a
		// conditional one of the same light hides it for good.
		for sp, i in sc.palettes {
			if sp.only == "" do continue
			for later in sc.palettes[i + 1:] {
				if later.light != sp.light || later.only != "" do continue
				return fmt.tprintf("%v: `palette %v %v when=%v` can never show: the plain `palette %v %v` after it always holds. Put the plain line first.",
					sc.name, light_word(sp.light), sp.name, sp.only, light_word(later.light), later.name), false
			}
		}
		for sp in sc.palettes {
			if missing(a, sp.name) do return fmt.tprintf("%v: palette %v names %v, and there is no %v.palette", sc.name, light_word(sp.light), sp.name, sp.name), false
		}
		for o in sc.objects {
			if o.peep.is && missing(a, o.peep.palette) {
				return fmt.tprintf("%v: peep %v names palette %v, and there is no %v.palette", sc.name, o.name, o.peep.palette, o.peep.palette), false
			}
		}
	}
	for name, c in a.cuts {
		if missing(a, c.palette) do return fmt.tprintf("cut %v names palette %v, and there is no %v.palette", name, c.palette, c.palette), false
	}
	for name, s in a.sprites {
		if missing(a, s.own_palette) do return fmt.tprintf("sprite %v names palette %v, and there is no %v.palette", name, s.own_palette, s.own_palette), false
	}
	for an in w.announcements {
		if missing(a, an.palette) do return fmt.tprintf("announcement %v names palette %v, and there is no %v.palette", an.name, an.palette, an.palette), false
	}
	for &h in w.hosts {
		if h.palette == "" do continue
		if missing(a, h.palette) {
			return fmt.tprintf("host %v names palette %v, and there is no %v.palette (a light's own is %v.<light>.palette, beside it)", h.name, h.palette, h.palette, h.palette), false
		}
	}
	for &h in w.hosts {
		for g in h.attention {
			if g.palette == "" do continue
			if h.colours != {} && h.palette == "" { // a map under a palette is no bar
				return fmt.tprintf("host %v, glance %v names palette %v, and the host sees through a colour map: give the host a palette of its own", h.name, g.look, g.palette), false
			}
			if missing(a, g.palette) {
				return fmt.tprintf("host %v, glance %v names palette %v, and there is no %v.palette (a light's own is %v.<light>.palette, beside it)", h.name, g.look, g.palette, g.palette, g.palette), false
			}
		}
	}
	if fault := kept_light_fault(w, a); fault != "" do return fault, false
	if fault := built_repeat_fault(w, a); fault != "" do return fault, false
	return "", true
}

// The kept slots by light (limits.odin, `kept`): a palette is held to the
// light it is shown in wherever that light is known.
// - A room: every line it shows in a light (room_palette_lines, a borrowed
//   light's included); and where it has no line for a light, or only lines
//   with a `when=`, the default, which it shows then.
// - A host, and a peep's `palette=`: the file each light finds (palette_lit)
//   when it is a light's own (`<palette>.<light>`, or a borrowed light's),
//   for the host, every glance that names its own, and every peep. The base
//   file is set to the light's kept colours as it is shown (host_palette,
//   lit_screen).
// - A picture painted for one light (`<name>.<light>`, a peep's far half, a
//   close-up, a cut's shot) that names its own palette.
// Every other palette is held to some light's set only, when it loads
// (assets_load_palette): a cut's `palette`, an announcement's, an overlay's,
// the title's, and the own palette of a close-up or cut shot with no light
// in its name. Those show their own pair whatever the hour (a peep's far
// half with no light in its name takes the far room's).
@(private = "file")
kept_light_fault :: proc(w: ^World, a: ^Assets) -> string {
	if a.limits.kept_named == {} || a.limits_broken do return ""
	lines_of :: proc(a: ^Assets, name: string) -> []int {
		if np, has := &a.palettes[name]; has do return np.lines[:]
		return nil
	}
	def, def_name := palette_default(a)
	for &sc in w.scenes {
		for l in Light {
			lines, _ := room_palette_lines(&sc, l)
			always := false
			for sp in lines {
				if sp.only == "" do always = true
				p, found := palette_named(a, sp.name)
				if !found do continue // said by palette_names_check
				if fault := palette_kept_fault(a.limits, p, nil, l); fault != "" {
					return fmt.tprintf("%v: palette %v %v at %v: %v.palette %v", sc.name, light_word(sp.light), sp.name, light_word(l), sp.name, with_line(fault, lines_of(a, sp.name), a.limits, p, l))
				}
			}
			if always do continue
			if fault := palette_kept_fault(a.limits, def, nil, l); fault != "" {
				why := "no palette line" if len(lines) == 0 else "only palette lines with a when="
				return fmt.tprintf("%v: %v at %v, so the default shows: %v.palette %v", sc.name, why, light_word(l), def_name, with_line(fault, lines_of(a, def_name), a.limits, def, l))
			}
		}
	}
	host_fault :: proc(a: ^Assets, who, base: string, lines_of: proc(a: ^Assets, name: string) -> []int) -> string {
		for l in Light {
			p, name, found := palette_lit(a, base, l)
			if !found || name == base do continue
			if fault := palette_kept_fault(a.limits, p, nil, l); fault != "" {
				return fmt.tprintf("%v at %v: %v.palette %v", who, light_word(l), name, with_line(fault, lines_of(a, name), a.limits, p, l))
			}
		}
		return ""
	}
	for &sc in w.scenes {
		for &o in sc.objects {
			if !o.peep.is || o.peep.palette == "" do continue
			if fault := host_fault(a, fmt.tprintf("%v: peep %v", sc.name, o.name), o.peep.palette, lines_of); fault != "" do return fault
		}
	}
	for &h in w.hosts {
		if h.palette != "" {
			if fault := host_fault(a, fmt.tprintf("host %v", h.name), h.palette, lines_of); fault != "" do return fault
		}
		for g in h.attention {
			if g.palette == "" do continue
			if fault := host_fault(a, fmt.tprintf("host %v, glance %v", h.name, g.look), g.palette, lines_of); fault != "" do return fault
		}
	}
	for name, sp in a.sprites {
		if sp.own_palette == "" do continue
		for l in Light {
			if l == .Day || !strings.has_suffix(name, LIGHT_SUFFIX[l]) do continue
			p, found := palette_named(a, sp.own_palette)
			if !found do continue
			if fault := palette_kept_fault(a.limits, p, nil, l); fault != "" {
				return fmt.tprintf("sprite %v, painted for %v: %v.palette %v", name, light_word(l), sp.own_palette, with_line(fault, lines_of(a, sp.own_palette), a.limits, p, l))
			}
		}
	}
	return ""
}

// No colour twice in a palette built at run time (20 Dec 2026). Every
// file is held to it when it loads (assets_load_palette); a game that keeps
// slots also builds palettes as it shows them, and each is held here, in
// every light it can be built for:
// - the default, given the hour's kept colours under a close-up, a card or a
//   cut shot that names none (named_screen): all four lights;
// - a host's and a glance's palette: each file a light finds, with that
//   light's kept colours, and as a ride's handover builds it with her room
//   in any other light (palette_handover_fault: the file's light's set, then
//   the room's light's over it, palette_with_kept). Outdoors the room may be
//   in any earlier light: the light outside is latched (light.odin) and can
//   fall behind the clock by more than one light in one room. With kept
//   slots that do not move, the room's set covers the file's, and this is
//   the file held as a base (palette_base_fault);
// - a peep's palette, given the far room's kept colours (lit_screen): each
//   light, as the file that light finds;
// - a peep's painted far half's own palette, given the far room's: all four.
// The title's dusk is its own check (menu_blend_fault, run_game), and
// `!palette` says a repeat in what is on screen.
@(private = "file")
built_repeat_fault :: proc(w: ^World, a: ^Assets) -> string {
	if a.limits.kept_named == {} || a.limits_broken do return ""
	size := assets_slots(a)
	lines_of :: proc(a: ^Assets, name: string) -> []int {
		if np, has := &a.palettes[name]; has do return np.lines[:]
		return nil
	}
	built :: proc(a: ^Assets, p: Palette, name: string, l: Light, size: int, lines_of: proc(a: ^Assets, name: string) -> []int) -> string {
		file := fmt.tprintf("%v.palette", name) if name != "" else "the built-in default"
		return palette_set_in_fault(a.limits, p, size, lines_of(a, name), file, l)
	}
	def, def_name := palette_default(a)
	for l in Light {
		if fault := built(a, def, def_name, l, size, lines_of); fault != "" do return fmt.tprintf("the default under a close-up, a card or a cut shot at %v: %v", light_word(l), fault)
	}
	lit :: proc(a: ^Assets, who, base: string, size: int, lines_of: proc(a: ^Assets, name: string) -> []int) -> string {
		for l in Light {
			p, name, found := palette_lit(a, base, l)
			if !found do continue
			if fault := built(a, p, name, l, size, lines_of); fault != "" do return fmt.tprintf("%v%v: %v", who, light_at(l), fault)
		}
		return ""
	}
	// A host's or a glance's: every file a light finds, with its own light's
	// kept colours, then as each handover builds it: the room outside may
	// still be in any other light (the light there is latched).
	host_lit :: proc(a: ^Assets, who, base: string, size: int, lines_of: proc(a: ^Assets, name: string) -> []int) -> string {
		for l in Light {
			p, name, found := palette_lit(a, base, l)
			if !found do continue
			if fault := built(a, p, name, l, size, lines_of); fault != "" do return fmt.tprintf("%v%v: %v", who, light_at(l), fault)
			for at in Light {
				if at == l do continue
				if fault := palette_handover_fault(a.limits, p, size, lines_of(a, name), fmt.tprintf("%v.palette", name), l, at); fault != "" {
					return fmt.tprintf("%v%v, in the handover with the room outside still%v (the light outside is latched): %v", who, light_at(l), light_at(at), fault)
				}
			}
		}
		return ""
	}
	for &h in w.hosts {
		if h.palette != "" {
			if fault := host_lit(a, fmt.tprintf("host %v", h.name), h.palette, size, lines_of); fault != "" do return fault
		}
		for g in h.attention {
			if g.palette == "" do continue
			if fault := host_lit(a, fmt.tprintf("host %v, glance %v", h.name, g.look), g.palette, size, lines_of); fault != "" do return fault
		}
	}
	for &sc in w.scenes {
		for &o in sc.objects {
			if !o.peep.is || o.peep.palette == "" do continue
			if fault := lit(a, fmt.tprintf("%v: peep %v", sc.name, o.name), o.peep.palette, size, lines_of); fault != "" do return fault
		}
	}
	for win in w.peep_windows {
		if win.shot == nil || win.shot.own_palette == "" do continue
		p, found := palette_named(a, win.shot.own_palette)
		if !found do continue
		for l in Light {
			if fault := built(a, p, win.shot.own_palette, l, size, lines_of); fault != "" do return fmt.tprintf("peep %v's far half at %v: %v", win.peep, light_word(l), fault)
		}
	}
	return ""
}

// A kept fault again, with the palette file's line for the slot.
@(private = "file")
with_line :: proc(fault: string, lines: []int, l: Limits, p: Palette, light: Light) -> string {
	if lines == nil do return fault
	return palette_kept_fault(l, p, lines, light)
}

// --- The pass ---

// Each texel that is exactly one of the slots' keys becomes that slot's
// colour in the palette; any other passes unchanged. Exactly: within half a
// step of eight bits, which a texel read back as a float always is. The CPU
// twin is palette_apply (palette.odin); `!palette pass` holds the two equal.
// Every key is mapped for every game (CANVAS_SLOTS, 64): a key past the
// game's pixel limit cannot reach the canvas (its legend fails the load) and
// the audit fails one that does, so the pass need not know the game.
@(private = "file")
SCREEN_SHADER :: `#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform vec3 slots[64];
uniform vec3 shown[64];
uniform vec3 second[64];
uniform int count;
uniform int two;
uniform sampler2D mask;
out vec4 finalColor;
void main() {
	vec4 c = texture(texture0, fragTexCoord) * colDiffuse * fragColor;
	vec3 rgb = c.rgb;
	bool other = two == 1 && texture(mask, fragTexCoord).r > 0.5;
	for (int i = 0; i < count; i++) {
		if (all(lessThan(abs(c.rgb - slots[i]), vec3(0.5 / 255.0)))) {
			rgb = other ? second[i] : shown[i];
			break;
		}
	}
	finalColor = vec4(rgb, c.a);
}`

@(private = "file") screen_shader: rl.Shader
@(private = "file") screen_slots_at, screen_shown_at, screen_count_at: i32
@(private = "file") screen_second_at, screen_two_at, screen_mask_at: i32
// The palette the last screen_pass_begin was handed: what the player saw
// last frame (`!palette` says it).
@(private = "file") screen_shown := PALETTE_DEFAULT
// And whether that pass had a blend up, with its second palette: the window
// check then holds the window against the blended twin.
@(private = "file") screen_shown_blend: struct {
	on:     bool,
	second: Palette,
}
// `!palette pass` draws the canvas through the pass into this, to read back.
@(private = "file") pass_target: rl.RenderTexture2D
// When set, end_canvas reads the window into it once the pass has drawn
// (`!palette`'s window line): what the player is shown.
@(private) screen_grab: ^rl.Image
// With it, the canvas that same frame handed the pass: the window is held
// against its own frame, never a second drawing of it, which need not match.
@(private) canvas_grab: ^rl.Image

// Everything drawn between these two goes through the palette: end_canvas's
// one draw of the canvas to the window. A tool may draw through it too:
// anything drawn in slot colours with no blend (a texture, a rectangle,
// text) shows as the palette says, since the colour matched is the one the
// fragment would have had, its tint included.
// With a blend up (screen_blend_end), the next pass shows the masked pixels
// through the second palette and clears it: a blend is for one frame.
screen_pass_begin :: proc(p: Palette) {
	screen_shown = p
	screen_shown_blend = {screen_blend.on, screen_blend.second}
	pass_use(p, screen_blend.on)
	screen_blend.on = false
}

screen_pass_end :: proc() {
	rl.EndShaderMode()
}

@(private = "file")
pass_use :: proc(p: Palette, two := false) {
	if screen_shader.id == 0 {
		screen_shader = rl.LoadShaderFromMemory(nil, SCREEN_SHADER)
		screen_slots_at = rl.GetShaderLocation(screen_shader, "slots")
		screen_shown_at = rl.GetShaderLocation(screen_shader, "shown")
		screen_count_at = rl.GetShaderLocation(screen_shader, "count")
		screen_second_at = rl.GetShaderLocation(screen_shader, "second")
		screen_two_at = rl.GetShaderLocation(screen_shader, "two")
		screen_mask_at = rl.GetShaderLocation(screen_shader, "mask")
	}
	// Every key the canvas can hold (CANVAS_SLOTS, all sixty-four).
	slots, shown, second: [PALETTE_SLOTS_MAX][3]f32
	colours := palette_colours(p)
	others := palette_colours(screen_blend.second)
	for i in 0 ..< CANVAS_SLOTS {
		k := slot_key(i)
		slots[i] = {f32(k.r), f32(k.g), f32(k.b)} / 255
		e := colours[i]
		shown[i] = {f32(e.r), f32(e.g), f32(e.b)} / 255
		o := others[i]
		second[i] = {f32(o.r), f32(o.g), f32(o.b)} / 255
	}
	count := i32(CANVAS_SLOTS)
	on := i32(1 if two && blend_mask.id != 0 else 0)
	rl.SetShaderValueV(screen_shader, screen_slots_at, &slots, .VEC3, PALETTE_SLOTS_MAX)
	rl.SetShaderValueV(screen_shader, screen_shown_at, &shown, .VEC3, PALETTE_SLOTS_MAX)
	rl.SetShaderValueV(screen_shader, screen_second_at, &second, .VEC3, PALETTE_SLOTS_MAX)
	rl.SetShaderValue(screen_shader, screen_count_at, &count, .INT)
	rl.SetShaderValue(screen_shader, screen_two_at, &on, .INT)
	rl.BeginShaderMode(screen_shader)
	if on == 1 do rl.SetShaderValueTexture(screen_shader, screen_mask_at, blend_mask.texture)
}

// --- Two palettes on one screen (D6) ---
//
// Two views on one screen, each in its own palette: a ride's handover (her
// room in hers, the host's view in its own) and a title's dusk (each layer's
// first painting in the first palette, its turned pixels in the second). The
// canvas still holds slots; a mask the canvas's size says which pixels are
// the second view's, and the pass shows those through the second palette.
// Each pixel is wholly one palette or the other, so the screen is a dither
// of the two, as the dissolve between the views already is.
//
//     screen_blend_begin()              // the mask, cleared: nothing is the second's
//     draw(...)                         // the second view's pixels, in a colour whose red is over half
//     screen_blend_end(first, second, w.assets, light)
//
// A pixel is marked when its red is over half (blend_marked). A slot's key
// is not enough: black's, blue's and green's have little red. Draw a view
// through ride_mask_map, or a picture tinted red through the mark shader
// (blend_mark_begin), which keeps the tint and takes only the texel's alpha.
//
// Outside the canvas (end the canvas's texture mode first). The kept slots
// (limits.odin) of the second are the first's, so the boxes drawn over both
// read as one; for the same light they are the same anyway, and a ride's
// handover can be across an hour's change of light. The pass after it uses
// the blend once (screen_pass_begin).

// Whether a mask pixel gives the second palette: its red over half, as the
// pass reads it (`texture(mask, ...).r > 0.5`).
blend_marked :: proc(c: rl.Color) -> bool {
	return c.r > 127
}

// The mark shader: a picture drawn into the mask in its tint's colour, only
// its texels' alpha taken, so a dark key is marked as a light one is.
@(private = "file")
MARK_SHADER :: `#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
out vec4 finalColor;
void main() {
	finalColor = vec4(fragColor.rgb, texture(texture0, fragTexCoord).a * fragColor.a);
}`
@(private = "file") mark_shader: rl.Shader

// Draw between these into the mask: what is drawn takes the tint's colour.
blend_mark_begin :: proc() {
	if mark_shader.id == 0 do mark_shader = rl.LoadShaderFromMemory(nil, MARK_SHADER)
	rl.BeginShaderMode(mark_shader)
}

blend_mark_end :: proc() {
	rl.EndShaderMode()
}

// The mask: red where a pixel is the second palette's.
@(private) blend_mask: rl.RenderTexture2D
@(private) screen_blend: struct {
	on:     bool,
	second: Palette,
}

screen_blend_begin :: proc() {
	if blend_mask.id == 0 {
		blend_mask = rl.LoadRenderTexture(WIDTH, HEIGHT)
		rl.SetTextureFilter(blend_mask.texture, .POINT)
	}
	rl.BeginTextureMode(blend_mask)
	rl.ClearBackground(rl.BLACK)
}

// Ends the mask, and puts the second palette up for the next pass: `second`
// with `first`'s kept slots, those of `light` (the light `first` was built
// for, which the boxes over it are drawn for: kept_light_of). The one place
// the blend's second takes them.
screen_blend_end :: proc(first, second: Palette, a: ^Assets, light: Light) {
	rl.EndTextureMode()
	screen_blend = {on = true, second = palette_with_kept(second, first, a, light)}
}

// `p` with the kept slots (limits.odin) of `from`: the slots kept in the
// light whose set `from` shows (kept_light_of, `light` first). The boxes are
// drawn in those slots, so over either palette they show one colour. Where
// a slot kept in that light is `p`'s own in its light (a game whose kept
// slots move), `p`'s colour there gives way for the blend.
palette_with_kept :: proc(p, from: Palette, a: ^Assets, light: Light) -> (out: Palette) {
	out = p
	if a == nil do return
	l := kept_light_of(a.limits, from, light)
	for k, role in a.limits.kept do if role in a.limits.kept_named do out[k.slot[l]] = from[k.slot[l]]
	return
}

// `!palette`'s `repeats:` (No colour twice, 20 Dec 2026): the first colour
// the screen's palette `p` shows twice, else a blend's `second` as it was
// built (palette_with_kept), else "none". A fade (palette_faded) folds
// colours towards black on purpose, so the second is read only when none is
// on: when what the pass was handed (`shown`) is the palette itself.
screen_repeats :: proc(lim: Limits, p, shown, second: Palette, blended: bool, size: int) -> string {
	if fault := palette_repeat_fault(lim, p, size); fault != "" do return fault
	if blended && shown == p {
		if fault := palette_repeat_fault(lim, second, size); fault != "" do return fault
	}
	return "none"
}

// The CPU twin of a blended pass: each slot in `img` becomes what `p`
// shows, or `second` where `mask` is red (over half). Alpha is kept.
palette_apply_blend :: proc(img: ^rl.Image, p, second: Palette, mask: rl.Image) {
	if img.data == nil || mask.data == nil do return
	rl.ImageFormat(img, .UNCOMPRESSED_R8G8B8A8)
	m := rl.ImageCopy(mask)
	defer rl.UnloadImage(m)
	rl.ImageFormat(&m, .UNCOMPRESSED_R8G8B8A8)
	px := ([^]rl.Color)(img.data)
	mp := ([^]rl.Color)(m.data)
	a, b := palette_colours(p), palette_colours(second)
	n := min(int(img.width) * int(img.height), int(m.width) * int(m.height))
	for i in 0 ..< n {
		s, ok := palette_slot(px[i])
		if !ok do continue
		e := b[s] if blend_marked(mp[i]) else a[s]
		px[i] = {e.r, e.g, e.b, px[i].a}
	}
}

// How many of the canvas's opaque pixels the mask gives the second palette.
@(private = "file")
mask_count :: proc(mask, canvas: rl.Image) -> int {
	if mask.data == nil || canvas.data == nil do return 0
	m, c := ([^]rl.Color)(mask.data), ([^]rl.Color)(canvas.data)
	n := 0
	for i in 0 ..< min(int(mask.width) * int(mask.height), int(canvas.width) * int(canvas.height)) do if blend_marked(m[i]) && c[i].a > 0 do n += 1
	return n
}

// The mask as it stands, read back the way the canvas is (the caller unloads it).
@(private)
blend_mask_image :: proc() -> rl.Image {
	if blend_mask.id == 0 do return {}
	img := rl.LoadImageFromTexture(blend_mask.texture)
	rl.ImageFlipVertical(&img)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	return img
}

@(private)
screen_pass_shutdown :: proc() {
	if pass_target.id != 0 do rl.UnloadRenderTexture(pass_target)
	pass_target = {}
	if blend_mask.id != 0 do rl.UnloadRenderTexture(blend_mask)
	blend_mask = {}
	screen_blend = {}
	if mark_shader.id != 0 do rl.UnloadShader(mark_shader)
	mark_shader = {}
	if screen_shader.id == 0 do return
	rl.UnloadShader(screen_shader)
	screen_shader = {}
}

// --- The harness: !palette ---

// The canvas as this frame would leave it, before the pass, read back: what
// draw puts there, a ride's frame included. The caller unloads it.
@(private)
screen_canvas_image :: proc(w: ^World) -> rl.Image {
	// The ride's textures and shader are made on first use, and making a
	// render texture inside BeginTextureMode unbinds ours: make them first.
	ride_draw_setup()
	comic_follow_light(w)
	if riding(w) {
		draw_ride_canvas(w)
	} else {
		begin_canvas()
		draw_canvas(w)
	}
	rl.EndTextureMode()
	img := rl.LoadImageFromTexture(target.texture)
	rl.ImageFlipVertical(&img)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	return img
}

// The canvas as it stands, drawn through the pass with `p` and read back:
// the shader's own output, written straight (no blending), to hold against
// palette_apply. The caller unloads it.
@(private = "file")
pass_read :: proc(p: Palette, two := false) -> rl.Image {
	if pass_target.id == 0 do pass_target = rl.LoadRenderTexture(WIDTH, HEIGHT)
	rl.BeginTextureMode(pass_target)
	rl.ClearBackground({0, 0, 0, 0})
	rlgl.SetBlendFactors(rlgl.ONE, rlgl.ZERO, rlgl.FUNC_ADD) // the shader's colour, alpha and all
	rl.BeginBlendMode(.CUSTOM)
	pass_use(p, two)
	src := rl.Rectangle{0, 0, f32(WIDTH), -f32(HEIGHT)}
	rl.DrawTexturePro(target.texture, src, {0, 0, f32(WIDTH), f32(HEIGHT)}, {0, 0}, 0, rl.WHITE)
	rl.EndShaderMode()
	rl.EndBlendMode()
	rl.EndTextureMode()
	img := rl.LoadImageFromTexture(pass_target.texture)
	rl.ImageFlipVertical(&img)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	return img
}

// How many pixels of two pictures differ (red, green, blue or alpha); -1 if
// they are not the same size.
@(private = "file")
pixels_differing :: proc(a, b: rl.Image) -> int {
	if a.width != b.width || a.height != b.height || a.data == nil || b.data == nil do return -1
	pa, pb := ([^]rl.Color)(a.data), ([^]rl.Color)(b.data)
	n := 0
	for i in 0 ..< int(a.width) * int(a.height) do if pa[i] != pb[i] do n += 1
	return n
}

// Every slot moved one on (slot i shown as slot i+1's colour in the card's
// order, CARD_ORDER), within the game's `size` and, past it, within the rest
// of the sixty-four: a palette no identity can pass for, whose first `size`
// numbers are the game's own colours.
@(private = "file")
palette_rotated :: proc(size: int) -> (p: Palette) {
	n := clamp(size, 1, CANVAS_SLOTS)
	for i in 0 ..< n do p[i] = CARD_ORDER[(i + 1) % n]
	for i in n ..< CANVAS_SLOTS do p[i] = CARD_ORDER[n + (i - n + 1) % (CANVAS_SLOTS - n)]
	return
}

// `!palette force`: a palette the harness puts on every screen, through
// `World.screen_palette`, and on every picture the harness writes.
@(private = "file")
palette_force: struct {
	on:      bool,
	palette: Palette,
	name:    [64]u8, // what it was forced to, for `!palette`
	name_n:  int,
	old:     proc(w: ^World, say: ^strings.Builder) -> (Palette, Light),
}

// A forced palette is taken as built for the light she sees.
@(private = "file")
forced_screen :: proc(w: ^World, say: ^strings.Builder) -> (Palette, Light) {
	if say != nil do fmt.sbprintf(say, "forced %v", string(palette_force.name[:palette_force.name_n]))
	return palette_force.palette, w.light
}

// The palette a picture the harness writes of room `sc` goes through (a
// snap, a crowd, a strip, a depth case): the one forced, else the room's in
// the light it is drawn in. Applied when the file is written, after every
// pixel comparison: two slots may look alike.
@(private)
picture_palette :: proc(w: ^World, sc: ^Scene) -> Palette {
	if palette_force.on do return palette_force.palette
	p, _, _, _ := room_palette(w, sc, room_light(w, sc))
	return p
}

// One frame drawn as play draws it: the palette the pass was handed, and the
// window as it was shown (the caller unloads it). Its temporary memory is its
// own: end_canvas frees the frame's, and the script that asked is still
// using its.
@(private = "file")
palette_drawn :: proc(w: ^World) -> (shown: Palette, window, canvas, mask: rl.Image, second: Palette) {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil do return screen_shown, {}, {}, {}, {}
	defer virtual.arena_destroy(&arena)
	context.temp_allocator = virtual.arena_allocator(&arena)
	screen_grab = &window
	canvas_grab = &canvas
	draw(w)
	screen_grab = nil
	canvas_grab = nil
	if screen_shown_blend.on do mask = blend_mask_image()
	return screen_shown, window, canvas, mask, screen_shown_blend.second
}

// The window as shown against the CPU twin: the canvas the same frame drew
// (`canvas`), through `p` by palette_apply, laid over black as end_canvas
// lays it. The window is
// cropped to the canvas's place in it, and brought to the canvas's size if
// it is scaled. How many pixels differ (a step of one is the blend's
// rounding where the canvas is part transparent); -1 if it could not be read.
// A frame drawn with a blend up is held against palette_apply_blend with
// its mask and second palette.
@(private = "file")
window_differing :: proc(window, canvas: rl.Image, p: Palette, mask: rl.Image = {}, second: Palette = {}) -> int {
	if window.data == nil || canvas.data == nil do return -1
	win := rl.ImageCopy(window)
	defer rl.UnloadImage(win)
	rl.ImageFormat(&win, .UNCOMPRESSED_R8G8B8A8)
	v := viewport()
	k := f32(win.width) / f32(max(rl.GetScreenWidth(), 1))
	rl.ImageCrop(&win, {v.at.x * k, v.at.y * k, v.size.x * k, v.size.y * k})
	if win.width != WIDTH || win.height != HEIGHT do rl.ImageResizeNN(&win, WIDTH, HEIGHT)
	twin := rl.ImageCopy(canvas)
	defer rl.UnloadImage(twin)
	if mask.data != nil do palette_apply_blend(&twin, p, second, mask)
	else do palette_apply(&twin, p)
	if win.width != twin.width || win.height != twin.height do return -1
	a, b := ([^]rl.Color)(win.data), ([^]rl.Color)(twin.data)
	n := 0
	for i in 0 ..< int(twin.width) * int(twin.height) {
		t := b[i]
		if t.a == 255 {
			if a[i].r != t.r || a[i].g != t.g || a[i].b != t.b do n += 1
			continue
		}
		over := [3]int{int(t.r) * int(t.a) / 255, int(t.g) * int(t.a) / 255, int(t.b) * int(t.a) / 255}
		got := [3]int{int(a[i].r), int(a[i].g), int(a[i].b)}
		for c in 0 ..< 3 {
			if abs(got[c] - over[c]) > 1 {
				n += 1
				break
			}
		}
	}
	return n
}

// Every slot's key, all sixty-four, drawn as a rectangle through the pass
// with `p`, and how many of their pixels are not the colour `p` shows that
// slot as: a shape is mapped as a texture is.
@(private = "file")
pass_shapes_differing :: proc(p: Palette) -> int {
	if pass_target.id == 0 do pass_target = rl.LoadRenderTexture(WIDTH, HEIGHT)
	w := i32(WIDTH / CANVAS_SLOTS)
	rl.BeginTextureMode(pass_target)
	rl.ClearBackground({0, 0, 0, 0})
	rlgl.SetBlendFactors(rlgl.ONE, rlgl.ZERO, rlgl.FUNC_ADD)
	rl.BeginBlendMode(.CUSTOM)
	pass_use(p)
	for i in 0 ..< CANVAS_SLOTS do rl.DrawRectangle(i32(i) * w, 0, w, 16, slot_key(i))
	rl.EndShaderMode()
	rl.EndBlendMode()
	rl.EndTextureMode()
	img := rl.LoadImageFromTexture(pass_target.texture)
	defer rl.UnloadImage(img)
	rl.ImageFlipVertical(&img)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	px := ([^]rl.Color)(img.data)
	shown := palette_colours(p)
	n := 0
	for i in 0 ..< CANVAS_SLOTS {
		want := shown[i]
		for y in 0 ..< i32(16) {
			for x in i32(i) * w ..< i32(i + 1) * w {
				c := px[y * img.width + x]
				if c.r != want.r || c.g != want.g || c.b != want.b do n += 1
			}
		}
	}
	return n
}

// One colour on a screen that is not a slot of the game: how much of it, and
// where. A slot's key past the game's pixel limit is one too.
Palette_Stray :: struct {
	colour:     rl.Color, // alpha 255: colours are counted by red, green and blue
	pixels:     int,
	lo, hi:     [2]i32,   // the box it lies in, inclusive
	slot:       int,      // the slot whose key it is, past the game's; -1 for none
}

// What one screen's canvas holds: its strays (most pixels first), and how
// many distinct colours the player sees once the palette has passed over it.
Palette_Report :: struct {
	strays: [dynamic]Palette_Stray,
	shown:  int,
}

palette_report_destroy :: proc(r: ^Palette_Report) {
	delete(r.strays)
	r^ = {}
}

// Every colour in `img` that is not one of the game's `slots` slots (a key
// past them included), and the colours left once `p` has passed over it
// (palette_apply, the pass's CPU twin).
palette_audit_image :: proc(img: rl.Image, p: Palette, slots: int, allocator := context.allocator) -> (r: Palette_Report) {
	r.strays = make([dynamic]Palette_Stray, allocator)
	px := ([^]rl.Color)(img.data)
	if px == nil do return
	key :: proc(c: rl.Color) -> u32 {return u32(c.r) << 16 | u32(c.g) << 8 | u32(c.b)}
	stray_at := make(map[u32]int, 16, context.temp_allocator)
	for y in 0 ..< img.height {
		for x in 0 ..< img.width {
			c := px[y * img.width + x]
			c.a = 255
			s, is_slot := palette_slot(c)
			if is_slot && s < slots do continue
			k := key(c)
			i, known := stray_at[k]
			if !known {
				i = len(r.strays)
				stray_at[k] = i
				append(&r.strays, Palette_Stray{colour = c, lo = {x, y}, hi = {x, y}, slot = s if is_slot else -1})
			}
			st := &r.strays[i]
			st.pixels += 1
			st.lo = {min(st.lo.x, x), min(st.lo.y, y)}
			st.hi = {max(st.hi.x, x), max(st.hi.y, y)}
		}
	}
	mapped := rl.ImageCopy(img)
	defer rl.UnloadImage(mapped)
	palette_apply(&mapped, p)
	seen := make(map[u32]bool, 32, context.temp_allocator)
	mp := ([^]rl.Color)(mapped.data)
	for i in 0 ..< int(mapped.width) * int(mapped.height) do seen[key(mp[i])] = true
	r.shown = len(seen)
	slice.sort_by(r.strays[:], proc(a, b: Palette_Stray) -> bool {
		if a.pixels != b.pixels do return a.pixels > b.pixels
		return u32(a.colour.r) << 16 | u32(a.colour.g) << 8 | u32(a.colour.b) < u32(b.colour.r) << 16 | u32(b.colour.g) << 8 | u32(b.colour.b)
	})
	return
}

// How many strays a report lists by name; the rest are counted.
PALETTE_STRAYS_LISTED :: 12

// One screen's lines: `<what>: N colour(s) shown, K not a slot`, then a
// `NONSLOT` line for each stray (colour, pixels, box).
@(private = "file")
palette_report_text :: proc(b: ^strings.Builder, what: string, r: Palette_Report) {
	fmt.sbprintf(b, "\n    %v: %v colour(s) shown, %v not a slot", what, r.shown, len(r.strays))
	rest, rest_px := 0, 0
	for st, i in r.strays {
		if i >= PALETTE_STRAYS_LISTED {
			rest += 1
			rest_px += st.pixels
			continue
		}
		fmt.sbprintf(b, "\n    NONSLOT %v #%v %v px at %v,%v %vx%v", what, colour_to_hex(st.colour), st.pixels,
			st.lo.x, st.lo.y, st.hi.x - st.lo.x + 1, st.hi.y - st.lo.y + 1)
		if st.slot >= 0 do fmt.sbprintf(b, " (slot %v's key: past this game's pixel limit)", st.slot)
	}
	if rest > 0 do fmt.sbprintf(b, "\n    NONSLOT %v and %v more colour(s), %v px", what, rest, rest_px)
}

@(private = "file")
PALETTE_BANG_USAGE :: "!palette [audit [screen] | pass | force <name|rotate|off> | compare <a.png> <b.png> <name|rotate|default>]"

// !palette                 the screen's palette now and where it came from,
//                          and the palette a frame drawn as play draws it
//                          handed the pass (`shown`); the window against
//                          that frame's canvas by palette_apply (`window`),
//                          and that canvas against a second drawing of the
//                          frame (`redrawn`)
// !palette audit           the room she is in, drawn as play draws it in
//                          every light it has a painting or a palette line
//                          for, each audited
// !palette audit screen    the screen as it stands (a peep, a close-up, a
//                          cut, a ride), audited
// !palette pass            the canvas drawn through the pass and read back,
//                          held against palette_apply: with the screen's
//                          palette, and with every slot moved
// !palette force <name|rotate|off>
//                          every screen and harness picture in one palette
// !palette compare <a.png> <b.png> <name|rotate|default>
//                          how many pixels of a differ from b put through
//                          the palette (two snaps, one forced)
// An audit lists, per screen, every colour on the canvas that is not one of
// the game's slots (NONSLOT: colour, pixels, the box it lies in; a key past
// the game's pixel limit is one) and how many colours are shown after the
// pass, and ends `(FAIL)` if there were any.
// `!palette`'s lines for the screen: what it shows, against the window, its
// repeats (screen_repeats: the second palette is read when a mask blends
// two) and the frame drawn again.
palette_report :: proc(w: ^World, say: string, p, shown, second: Palette, mask: rl.Image, on_window, redrawn: string, size: int) -> string {
	limits := w.assets.limits if w.assets != nil else Limits{}
	repeats := screen_repeats(limits, p, shown, second, mask.data != nil, size)
	// The light whose kept slots the boxes are drawn in, where the comic is
	// in the kept slots (set_look_kept).
	boxes := fmt.tprintf("\n    boxes: %v's slots", light_word(kept_light_now(w))) if comic_by_kept else ""
	return fmt.tprintf("%v: %v\n    shown: %v\n    window: %v\n    repeats: %v%v\n    redrawn: %v", say, palette_text(p, size = size), palette_text(shown, size = size), on_window, repeats, boxes, redrawn)
}

palette_bang :: proc(w: ^World, arg: string) -> string {
	if len(w.scenes) == 0 do return "no rooms"
	args := strings.fields(arg, context.temp_allocator)
	size := assets_slots(w.assets)
	// The title is drawn by run_game after the script, with its own palette
	// (menu_palette): it says it there, on its `[title: ...; palette ...]` line.
	if title_harness.on && (len(args) == 0 || args[0] == "audit") {
		return "the title: its palette is said on its [title: ...; palette ...] line when it is up; the title is not audited"
	}
	if len(args) == 0 {
		say := strings.builder_make(context.temp_allocator)
		p := screen_palette_now(w, &say)
		shown, window, canvas, mask, second := palette_drawn(w)
		defer rl.UnloadImage(window)
		defer rl.UnloadImage(canvas)
		defer if mask.data != nil do rl.UnloadImage(mask)
		n := window_differing(window, canvas, shown, mask, second)
		on_window := fmt.tprintf("%v px differ from the CPU twin", n) if n >= 0 else "could not be read"
		if n >= 0 && mask.data != nil do on_window = fmt.tprintf("%v (two palettes by a mask: %v px in the second, %v)", on_window, mask_count(mask, canvas), palette_text(second, size = size))
		// The frame shown against a second drawing of it: anything drawn the
		// first time and lost (or the other way round) shows here, not as the
		// pass's fault. A frame that animates between the two can differ too.
		again := screen_canvas_image(w)
		defer rl.UnloadImage(again)
		r := pixels_differing(canvas, again)
		redrawn := fmt.tprintf("%v px differ from the frame shown", r) if r >= 0 else "could not be read"
		return palette_report(w, strings.to_string(say), p, shown, second, mask, on_window, redrawn, size)
	}
	switch args[0] {
	case "audit":
	case "pass":
		return palette_pass_bang(w)
	case "force":
		if len(args) != 2 do return PALETTE_BANG_USAGE
		return palette_force_bang(w, args[1])
	case "compare":
		if len(args) != 4 do return PALETTE_BANG_USAGE
		return palette_compare_bang(w, args[1], args[2], args[3])
	case:
		return PALETTE_BANG_USAGE
	}

	b := strings.builder_make(context.temp_allocator)
	screens, failed := 0, 0
	audit_one :: proc(w: ^World, b: ^strings.Builder, screens, failed: ^int) {
		say := strings.builder_make(context.temp_allocator)
		p := screen_palette_now(w, &say)
		img := screen_canvas_image(w)
		defer rl.UnloadImage(img)
		r := palette_audit_image(img, p, assets_slots(w.assets), context.temp_allocator)
		palette_report_text(b, strings.to_string(say), r)
		screens^ += 1
		if len(r.strays) > 0 do failed^ += 1
	}
	if len(args) > 1 && args[1] == "screen" {
		audit_one(w, &b, &screens, &failed)
	} else {
		// Every light the room has a painting for, or a palette line for
		// (one painting shown in four palettes is four screens).
		sc := current_scene(w)
		lights := sc.backdrop_painted if sc.backdrop_painted != {} else {.Day}
		for sp in sc.palettes do lights += {sp.light}
		saved := w.light
		for l in Light {
			if l not_in lights do continue
			latch_light(w, l)
			audit_one(w, &b, &screens, &failed)
		}
		latch_light(w, saved)
	}
	verdict := " (FAIL)" if failed > 0 else ""
	return fmt.tprintf("%v screen(s), %v with colours not a slot%v; the %v look%v", screens, failed, verdict, the_look, strings.to_string(b))
}

// `!palette pass`: the shader against its CPU twin, on this frame's canvas.
@(private = "file")
palette_pass_bang :: proc(w: ^World) -> string {
	p := screen_palette_now(w)
	canvas := screen_canvas_image(w)
	defer rl.UnloadImage(canvas)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "the pass against palette_apply")
	size := assets_slots(w.assets)
	tries := [2]Palette{p, palette_rotated(size)}
	for q, k in tries {
		got := pass_read(q)
		defer rl.UnloadImage(got)
		want := rl.ImageCopy(canvas)
		defer rl.UnloadImage(want)
		palette_apply(&want, q)
		which := "the screen's palette" if k == 0 else "every slot moved"
		n := pixels_differing(got, want)
		if n < 0 do fmt.sbprintf(&b, "\n    pass, %v: could not read the screen back", which)
		else do fmt.sbprintf(&b, "\n    pass, %v: %v px differ from the CPU twin", which, n)
	}
	fmt.sbprintf(&b, "\n    pass, shapes in every slot, every slot moved: %v px differ", pass_shapes_differing(palette_rotated(size)))
	// Two palettes by a mask (a ride's handover, a title's dusk): the
	// screen's where the mask is clear, every slot moved where it is drawn,
	// against palette_apply_blend. The mask is a checker of art pixels.
	{
		screen_blend_begin()
		grid_dither(rl.RED)
		screen_blend_end(p, palette_rotated(size), nil, .Day)
		second := screen_blend.second
		got := pass_read(p, true)
		screen_blend.on = false
		defer rl.UnloadImage(got)
		mask := blend_mask_image()
		defer rl.UnloadImage(mask)
		want := rl.ImageCopy(canvas)
		defer rl.UnloadImage(want)
		palette_apply_blend(&want, p, second, mask)
		moved := 0
		plain := rl.ImageCopy(canvas)
		defer rl.UnloadImage(plain)
		palette_apply(&plain, p)
		moved = pixels_differing(want, plain)
		n := pixels_differing(got, want)
		if n < 0 do fmt.sbprintf(&b, "\n    pass, two palettes by a mask: could not read the screen back")
		else do fmt.sbprintf(&b, "\n    pass, two palettes by a mask: %v px differ from the CPU twin (%v px in the second)", n, moved)
	}
	ride, title := mask_marks_every_key()
	fmt.sbprintf(&b, "\n    pass, the mask's marks, every slot key: the ride's %v of %v, the title's %v of %v", ride, PALETTE_SLOTS_MAX, title, PALETTE_SLOTS_MAX)
	return strings.to_string(b)
}

// The mask's marks for every slot key, drawn as the ride and the title draw
// them: a strip of the sixty-four keys, a column each, drawn into the mask
// through ride_mask_map (a host's view) and as a title layer cut at half
// way (draw_layer_mark, red). How many columns are marked all through.
@(private = "file")
mask_marks_every_key :: proc() -> (ride, title: int) {
	ROWS :: 40 // the strip is 64 x 40 art pixels, 16 canvas pixels each
	img := rl.GenImageColor(PALETTE_SLOTS_MAX, ROWS, rl.BLANK)
	defer rl.UnloadImage(img)
	for i in 0 ..< PALETTE_SLOTS_MAX do rl.ImageDrawRectangle(&img, i32(i), 0, 1, ROWS, slot_key(i))
	tex := rl.LoadTextureFromImage(img)
	defer rl.UnloadTexture(tex)
	rl.SetTextureFilter(tex, .POINT)
	strip := rl.LoadRenderTexture(WIDTH, HEIGHT)
	defer rl.UnloadRenderTexture(strip)
	rl.SetTextureFilter(strip.texture, .POINT)
	rl.BeginTextureMode(strip)
	rl.ClearBackground(rl.BLANK)
	rl.DrawTexturePro(tex, {0, 0, f32(PALETTE_SLOTS_MAX), ROWS}, {0, 0, f32(WIDTH), f32(HEIGHT)}, {}, 0, rl.WHITE)
	rl.EndTextureMode()
	columns :: proc() -> int {
		mask := blend_mask_image()
		defer rl.UnloadImage(mask)
		if mask.data == nil do return -1
		px := ([^]rl.Color)(mask.data)
		n := 0
		for i in 0 ..< PALETTE_SLOTS_MAX {
			x0, x1 := i * int(WIDTH) / PALETTE_SLOTS_MAX, (i + 1) * int(WIDTH) / PALETTE_SLOTS_MAX
			all := true
			for y in 0 ..< int(HEIGHT) {
				for x in x0 ..< x1 do if !blend_marked(px[y * int(WIDTH) + x]) do all = false
				if !all do break
			}
			if all do n += 1
		}
		return n
	}
	ride_draw_setup()
	screen_blend_begin()
	draw_mapped(strip, ride_mask_map(), 1)
	rl.EndTextureMode()
	ride = columns()
	screen_blend_begin()
	layer := Layer{sprite = {texture = tex, frame_w = WIDTH, frame_h = HEIGHT, frames = 1, w = PALETTE_SLOTS_MAX, h = ROWS, scale = f32(WIDTH) / PALETTE_SLOTS_MAX}}
	draw_layer_mark(layer, 0, rl.RED)
	rl.EndTextureMode()
	title = columns()
	return
}

// `!palette force <name|rotate|off>`.
@(private = "file")
palette_force_bang :: proc(w: ^World, what: string) -> string {
	if what == "off" {
		if palette_force.on do w.screen_palette = palette_force.old
		palette_force = {}
		return "the palette is the screen's own again"
	}
	p: Palette
	switch what {
	case "rotate":
		p = palette_rotated(assets_slots(w.assets))
	case "default":
		p, _ = palette_default(w.assets)
	case:
		found: bool
		p, found = palette_named(w.assets, what)
		if !found do return fmt.tprintf("no palette called %v", what)
	}
	if !palette_force.on do palette_force.old = w.screen_palette
	palette_force.on, palette_force.palette = true, p
	palette_force.name_n = copy(palette_force.name[:], what)
	w.screen_palette = forced_screen
	size := assets_slots(w.assets)
	return fmt.tprintf("forced %v: %v", what, palette_text(p, size = size))
}

// `!palette compare <a.png> <b.png> <name|rotate|default>`.
@(private = "file")
palette_compare_bang :: proc(w: ^World, a_path, b_path, through: string) -> string {
	p: Palette
	switch through {
	case "rotate":
		p = palette_rotated(assets_slots(w.assets))
	case "default":
		p, _ = palette_default(w.assets)
	case:
		found: bool
		p, found = palette_named(w.assets, through)
		if !found do return fmt.tprintf("no palette called %v", through)
	}
	a := rl.LoadImage(strings.clone_to_cstring(a_path, context.temp_allocator))
	defer rl.UnloadImage(a)
	b := rl.LoadImage(strings.clone_to_cstring(b_path, context.temp_allocator))
	defer rl.UnloadImage(b)
	if a.data == nil do return fmt.tprintf("compare: could not read %v", a_path)
	if b.data == nil do return fmt.tprintf("compare: could not read %v", b_path)
	rl.ImageFormat(&a, .UNCOMPRESSED_R8G8B8A8)
	// The second picture is shown in the screen's own palette, whose colours
	// need not be the card's: back to its slots first.
	palette_unapply(&b, screen_palette_now(w), assets_slots(w.assets))
	palette_apply(&b, p)
	n := pixels_differing(a, b)
	if n < 0 do return fmt.tprintf("compare: %v and %v are not the same size", a_path, b_path)
	return fmt.tprintf("compare: %v px of %v differ from %v through %v", n, a_path, b_path, through)
}
