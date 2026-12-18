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
//   - a ride: her room until the host's view first shows, then the host's
//     room in its light;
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
// room (saves, the death box, the menu bar) is drawn in the room's.
//
// The ride's host maps and the people's tint (Palette_Map: slots to slots)
// are drawn into the canvas, as they always were, before this pass.

// The palette the screen is shown in now: the game's choice if it makes one,
// else the engine's rule. `say`, when given, is told where it came from
// (`room hall night: yard_night`), for `!palette`; nothing is written when
// it is nil, which is every frame of play.
screen_palette_now :: proc(w: ^World, say: ^strings.Builder = nil) -> Palette {
	if w.screen_palette != nil do return w.screen_palette(w, say)
	return screen_palette_rule(w, say)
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

// The engine's rule (see the top of this file). A game's own rule handles
// its case and returns this for the rest:
//
//     w.screen_palette = proc(w: ^ne.World, say: ^strings.Builder) -> ne.Palette {
//         if in_the_cellar(w) do return cellar_palette(w, say)
//         return ne.screen_palette_rule(w, say)
//     }
screen_palette_rule :: proc(w: ^World, say: ^strings.Builder = nil) -> Palette {
	if len(w.scenes) == 0 do return named_screen(w, "", say, "no room")

	if w.overlay.draw != nil && w.overlay.palette != "" {
		return named_screen(w, w.overlay.palette, say, "overlay")
	}

	if riding(w) {
		// An announcement over the host's view (`in_ride`) that names one.
		if p, ok := announcement_screen(w, say); ok do return p
		// Her own room until the host's view first shows: the slots that
		// move then are the few her greyed view still holds.
		sc, l := current_scene(w), w.light
		if ride_shown(ride_handover(w)) > 0 && w.ride.cam_room >= 0 && w.ride.cam_room < len(w.scenes) {
			sc, l = &w.scenes[w.ride.cam_room], light_now(w)
		}
		return room_screen(w, sc, l, say, "ride: room")
	}

	if peeping(w) {
		if v, ok := peep_view(w); ok {
			here := current_scene(w)
			o := find_object(here, w.peeping.object)
			if o != nil && o.peep.palette != "" do return named_screen(w, o.peep.palette, say, "peep ", w.peeping.object)
			if v.far_shot.texture.id != 0 && v.far_shot.own_palette != "" {
				return named_screen(w, v.far_shot.own_palette, say, "peep ", w.peeping.object, ": far shot")
			}
			if v.far_room >= 0 {
				far := &w.scenes[v.far_room]
				if _, name, _, _ := room_palette(w, far, v.light); name != "" {
					return room_screen(w, far, v.light, say, fmt.tprintf("peep %v: far room", w.peeping.object) if say != nil else "")
				}
			}
			return room_screen(w, here, room_light(w, here), say, fmt.tprintf("peep %v: her room", w.peeping.object) if say != nil else "")
		}
	}

	if _, _, ok := conversation_card(w); ok do return named_screen(w, "", say, "card")

	if shot, _, ok := conversation_shot(w); ok do return named_screen(w, shot.own_palette, say, "close-up")

	if cutting(w) {
		name := w.cut.cut.name if w.cut.cut != nil else "?"
		if w.cut.cut != nil && w.cut.cut.palette != "" {
			return named_screen(w, w.cut.cut.palette, say, "cut ", name)
		}
		if shot, _, ok := cut_shot_sprite(&w.cut, w); ok {
			return named_screen(w, shot.own_palette, say, "cut ", name, ": shot ", w.cut.shot)
		}
	}

	if p, ok := announcement_screen(w, say); ok do return p

	sc := current_scene(w)
	return room_screen(w, sc, room_light(w, sc), say, "room")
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
// together when somebody asks (`say`).
@(private = "file")
named_screen :: proc(w: ^World, name: string, say: ^strings.Builder, what: ..any) -> Palette {
	p, found := palette_named(w.assets, name)
	if say != nil {
		fmt.sbprint(say, ..what, sep = "")
		say_name(w, say, name, found)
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

// An announcement up that names a palette, or whose close-up does.
@(private = "file")
announcement_screen :: proc(w: ^World, say: ^strings.Builder) -> (Palette, bool) {
	a := w.announcing
	if a == nil do return {}, false
	if a.palette != "" do return named_screen(w, a.palette, say, "announcement ", a.name), true
	if a.shot != nil && a.shot.own_palette != "" {
		return named_screen(w, a.shot.own_palette, say, "announcement ", a.name, ": close-up"), true
	}
	return {}, false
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
	return "", true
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
uniform int count;
out vec4 finalColor;
void main() {
	vec4 c = texture(texture0, fragTexCoord) * colDiffuse * fragColor;
	vec3 rgb = c.rgb;
	for (int i = 0; i < count; i++) {
		if (all(lessThan(abs(c.rgb - slots[i]), vec3(0.5 / 255.0)))) {
			rgb = shown[i];
			break;
		}
	}
	finalColor = vec4(rgb, c.a);
}`

@(private = "file") screen_shader: rl.Shader
@(private = "file") screen_slots_at, screen_shown_at, screen_count_at: i32
// The palette the last screen_pass_begin was handed: what the player saw
// last frame (`!palette` says it).
@(private = "file") screen_shown := PALETTE_DEFAULT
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
screen_pass_begin :: proc(p: Palette) {
	screen_shown = p
	pass_use(p)
}

screen_pass_end :: proc() {
	rl.EndShaderMode()
}

@(private = "file")
pass_use :: proc(p: Palette) {
	if screen_shader.id == 0 {
		screen_shader = rl.LoadShaderFromMemory(nil, SCREEN_SHADER)
		screen_slots_at = rl.GetShaderLocation(screen_shader, "slots")
		screen_shown_at = rl.GetShaderLocation(screen_shader, "shown")
		screen_count_at = rl.GetShaderLocation(screen_shader, "count")
	}
	// Every key the canvas can hold (CANVAS_SLOTS, all sixty-four).
	slots, shown: [PALETTE_SLOTS_MAX][3]f32
	colours := palette_colours(p)
	for i in 0 ..< CANVAS_SLOTS {
		k := slot_key(i)
		slots[i] = {f32(k.r), f32(k.g), f32(k.b)} / 255
		e := colours[i]
		shown[i] = {f32(e.r), f32(e.g), f32(e.b)} / 255
	}
	count := i32(CANVAS_SLOTS)
	rl.SetShaderValueV(screen_shader, screen_slots_at, &slots, .VEC3, PALETTE_SLOTS_MAX)
	rl.SetShaderValueV(screen_shader, screen_shown_at, &shown, .VEC3, PALETTE_SLOTS_MAX)
	rl.SetShaderValue(screen_shader, screen_count_at, &count, .INT)
	rl.BeginShaderMode(screen_shader)
}

@(private)
screen_pass_shutdown :: proc() {
	if pass_target.id != 0 do rl.UnloadRenderTexture(pass_target)
	pass_target = {}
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
pass_read :: proc(p: Palette) -> rl.Image {
	if pass_target.id == 0 do pass_target = rl.LoadRenderTexture(WIDTH, HEIGHT)
	rl.BeginTextureMode(pass_target)
	rl.ClearBackground({0, 0, 0, 0})
	rlgl.SetBlendFactors(rlgl.ONE, rlgl.ZERO, rlgl.FUNC_ADD) // the shader's colour, alpha and all
	rl.BeginBlendMode(.CUSTOM)
	pass_use(p)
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
	old:     proc(w: ^World, say: ^strings.Builder) -> Palette,
}

@(private = "file")
forced_screen :: proc(w: ^World, say: ^strings.Builder) -> Palette {
	if say != nil do fmt.sbprintf(say, "forced %v", string(palette_force.name[:palette_force.name_n]))
	return palette_force.palette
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
palette_drawn :: proc(w: ^World) -> (shown: Palette, window, canvas: rl.Image) {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil do return screen_shown, {}, {}
	defer virtual.arena_destroy(&arena)
	context.temp_allocator = virtual.arena_allocator(&arena)
	screen_grab = &window
	canvas_grab = &canvas
	draw(w)
	screen_grab = nil
	canvas_grab = nil
	return screen_shown, window, canvas
}

// The window as shown against the CPU twin: the canvas the same frame drew
// (`canvas`), through `p` by palette_apply, laid over black as end_canvas
// lays it. The window is
// cropped to the canvas's place in it, and brought to the canvas's size if
// it is scaled. How many pixels differ (a step of one is the blend's
// rounding where the canvas is part transparent); -1 if it could not be read.
@(private = "file")
window_differing :: proc(window, canvas: rl.Image, p: Palette) -> int {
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
	palette_apply(&twin, p)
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
		shown, window, canvas := palette_drawn(w)
		defer rl.UnloadImage(window)
		defer rl.UnloadImage(canvas)
		n := window_differing(window, canvas, shown)
		on_window := fmt.tprintf("%v px differ from the CPU twin", n) if n >= 0 else "could not be read"
		// The frame shown against a second drawing of it: anything drawn the
		// first time and lost (or the other way round) shows here, not as the
		// pass's fault. A frame that animates between the two can differ too.
		again := screen_canvas_image(w)
		defer rl.UnloadImage(again)
		r := pixels_differing(canvas, again)
		redrawn := fmt.tprintf("%v px differ from the frame shown", r) if r >= 0 else "could not be read"
		return fmt.tprintf("%v: %v\n    shown: %v\n    window: %v\n    redrawn: %v", strings.to_string(say), palette_text(p, size = size), palette_text(shown, size = size), on_window, redrawn)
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
	return strings.to_string(b)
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
	palette_apply(&b, p)
	n := pixels_differing(a, b)
	if n < 0 do return fmt.tprintf("compare: %v and %v are not the same size", a_path, b_path)
	return fmt.tprintf("compare: %v px of %v differ from %v through %v", n, a_path, b_path, through)
}
