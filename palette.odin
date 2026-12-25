package nengine

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"

// Which colours a picture is allowed, and which exact ones they are.
//
// A mode is a constraint on *authoring*, not a rendering mode. The file stores
// its colours through a legend (`pal X 170,85,0,255`, or a slot, `pal X 6`),
// and what it draws is the sixteen bEGA colours, which are also the sixteen
// *slots* of a screen's palette (see "Palettes" below): the screen decides
// what each slot looks like. What a mode does is stop a picture quietly
// acquiring a colour the rest of the game cannot use — which is the failure
// you only notice three rooms later, when one lamp is the wrong yellow and
// you cannot say which afternoon it happened.
//
// The modes, in order of how much they allow:
//
//   bEGA  the sixteen colours an EGA card came up in, and nothing else.
//         Backwards EGA: what you got before anybody reprogrammed the DAC.
//   fEGA  any of the sixty-four an EGA card can be made to produce.
//   VGA   six bits a channel, which is what a VGA DAC takes.
//
// VGA is the zero value, so a file that says nothing about its mode keeps
// working exactly as it did. Every file the tools write from now on says which
// mode it is, on a `mode` line, because the file is the truth.
Palette_Mode :: enum u8 {
	VGA,
	FEGA,
	BEGA,
}

// --- EGA ---

// EGA's DAC takes six bits, two for each channel, and they are not laid out
// the way you would guess: the order is rgbRGB, with the *high* bit of each
// channel in the low half. A channel is 0xAA for its high bit alone, 0x55 for
// its low bit alone, and 0xFF for both — four levels a channel, sixty-four
// colours.
//
// That layout is why EGA brown is index 20 and not 6. Six would be red and
// green both at two thirds, which is a dull olive; brown is red at two thirds
// with green at one third, and somebody had to spend a bit to say so.
ega_colour :: proc(index: u8) -> rl.Color {
	return {ega_channel(index, 2, 5), ega_channel(index, 1, 4), ega_channel(index, 0, 3), 255}
}

@(private = "file")
ega_channel :: proc(index: u8, high, low: u8) -> u8 {
	v := u8(0)
	if index & (1 << high) != 0 do v += 0xAA
	if index & (1 << low) != 0 do v += 0x55
	return v
}

// The DAC index that makes this colour, if any does.
ega_index :: proc(c: rl.Color) -> (u8, bool) {
	for i in u8(0) ..= 63 {
		e := ega_colour(i)
		if e.r == c.r && e.g == c.g && e.b == c.b do return i, true
	}
	return 0, false
}

// The sixteen an EGA card came up in, in colour-number order — so BEGA[6] is
// brown and BEGA[8] is dark grey, whatever the DAC indices underneath them
// say. Written out rather than generated because these are the sixteen the
// whole game is drawn in, and a table you can read is worth more here than
// one you have to run; `ega_colour` agreeing with it is a test.
BEGA := [16]rl.Color {
	{0x00, 0x00, 0x00, 255}, // 0  black
	{0x00, 0x00, 0xAA, 255}, // 1  blue
	{0x00, 0xAA, 0x00, 255}, // 2  green
	{0x00, 0xAA, 0xAA, 255}, // 3  cyan
	{0xAA, 0x00, 0x00, 255}, // 4  red
	{0xAA, 0x00, 0xAA, 255}, // 5  magenta
	{0xAA, 0x55, 0x00, 255}, // 6  brown
	{0xAA, 0xAA, 0xAA, 255}, // 7  light grey
	{0x55, 0x55, 0x55, 255}, // 8  dark grey
	{0x55, 0x55, 0xFF, 255}, // 9  bright blue
	{0x55, 0xFF, 0x55, 255}, // 10 bright green
	{0x55, 0xFF, 0xFF, 255}, // 11 bright cyan
	{0xFF, 0x55, 0x55, 255}, // 12 bright red
	{0xFF, 0x55, 0xFF, 255}, // 13 bright magenta
	{0xFF, 0xFF, 0x55, 255}, // 14 yellow
	{0xFF, 0xFF, 0xFF, 255}, // 15 white
}

// The DAC index of each of the sixteen, in the same order. This is also the
// default palette (PALETTE_DEFAULT), the one every slot looks as stored in.
BEGA_INDICES := [16]u8{0, 1, 2, 3, 4, 5, 20, 7, 56, 57, 58, 59, 60, 61, 62, 63}

// What to call them in a tool, so a status line can say "brown" rather than
// "#AA5500", which is what the person drawing is thinking.
BEGA_NAMES := [16]string {
	"black",
	"blue",
	"green",
	"cyan",
	"red",
	"magenta",
	"brown",
	"light grey",
	"dark grey",
	"bright blue",
	"bright green",
	"bright cyan",
	"bright red",
	"bright magenta",
	"yellow",
	"white",
}

// All sixty-four, by DAC index, which is the order an artist scanning a swatch
// grid wants: the four levels of each channel march in a predictable block.
fega_palette :: proc() -> (all: [64]rl.Color) {
	for i in u8(0) ..= 63 do all[i] = ega_colour(i)
	return
}

// --- VGA ---

// A VGA DAC takes six bits a channel, so what looks like 0..255 is really
// 0..63 scaled up. Rounding both ways means a colour already on the grid comes
// back unchanged, which matters: snapping has to be idempotent or a file drifts
// a little every time it is saved.
vga_quantise :: proc(c: rl.Color) -> rl.Color {
	return {vga_level(c.r), vga_level(c.g), vga_level(c.b), c.a}
}

@(private = "file")
vga_level :: proc(v: u8) -> u8 {
	six := (u32(v) * 63 + 127) / 255
	return u8((six * 255 + 31) / 63)
}

// --- Modes ---

palette_mode_name :: proc(m: Palette_Mode) -> string {
	switch m {
	case .BEGA:
		return "bega"
	case .FEGA:
		return "fega"
	case .VGA:
		return "vga"
	}
	return "vga"
}

// Reads a `mode` line's word. Case is ignored and the pretty spellings people
// actually type are accepted, because "bEGA" is how it is written everywhere
// else and a tool that rejects it is being difficult for no reason.
palette_mode_from_name :: proc(s: string) -> (Palette_Mode, bool) {
	switch strings.to_lower(s, context.temp_allocator) {
	case "bega", "b-ega", "ega16":
		return .BEGA, true
	case "fega", "f-ega", "ega", "ega64":
		return .FEGA, true
	case "vga":
		return .VGA, true
	}
	return .VGA, false
}

// The colours a mode offers to paint with. bEGA offers the game's slots
// (`slots`, its pixel limit: the keys, slot_key) and fEGA its whole gamut;
// VGA's gamut is 262144 colours, so what it offers is a starter set and the
// rest is picked by hand.
//
// Fills the caller's buffer rather than allocating, because this is called
// every frame by a palette strip that redraws itself.
palette_swatches :: proc(m: Palette_Mode, buf: ^[64]rl.Color, slots: int) -> []rl.Color {
	switch m {
	case .BEGA:
		n := clamp(slots, 1, CANVAS_SLOTS)
		copy(buf[:n], SLOT_KEYS[:n])
		return buf[:n]
	case .FEGA:
		buf^ = fega_palette()
		return buf[:]
	case .VGA:
		for c, i in VGA_STARTER do buf[i] = vga_quantise(c)
		return buf[:len(VGA_STARTER)]
	}
	return buf[:0]
}

// Where a VGA picture starts from. Not a gamut and not a rule — just somewhere
// to begin, since picking thirty-two useful colours out of a quarter of a
// million by hand is nobody's idea of an afternoon. These are the colours the
// editors used to force into every file whether it wanted them or not.
VGA_STARTER := [32]rl.Color {
	{0, 0, 0, 255},
	{36, 36, 44, 255},
	{84, 84, 96, 255},
	{140, 140, 156, 255},
	{200, 200, 210, 255},
	{255, 255, 255, 255},
	{120, 40, 40, 255},
	{190, 60, 50, 255},
	{232, 110, 70, 255},
	{250, 170, 90, 255},
	{250, 220, 130, 255},
	{160, 120, 60, 255},
	{90, 60, 35, 255},
	{140, 96, 58, 255},
	{40, 90, 50, 255},
	{80, 160, 80, 255},
	{150, 210, 110, 255},
	{40, 80, 110, 255},
	{60, 130, 190, 255},
	{110, 180, 240, 255},
	{180, 220, 250, 255},
	{40, 40, 90, 255},
	{80, 70, 150, 255},
	{140, 110, 210, 255},
	{200, 120, 190, 255},
	{240, 170, 200, 255},
	{232, 140, 44, 255},
	{248, 176, 90, 255},
	{28, 26, 32, 255},
	{150, 30, 40, 255},
	{14, 20, 48, 255},
	{236, 226, 196, 255},
}

// Whether a mode permits this colour. In bEGA, the colour must be one of the
// game's `slots` slots (its pixel limit).
//
// Transparent is permitted everywhere, because slot 0 of every palette is
// transparent and that is the format, not a colour choice. Part-way alpha is
// permitted nowhere: none of these cards had any, and a sprite that half
// dissolves is a thing you did by accident.
palette_mode_allows :: proc(m: Palette_Mode, c: rl.Color, slots: int) -> bool {
	if c.a == 0 do return true
	if c.a != 255 do return false
	switch m {
	case .BEGA:
		s, is_slot := palette_slot(c)
		return is_slot && s < slots
	case .FEGA:
		_, ok := ega_index(c)
		return ok
	case .VGA:
		return vga_quantise(c) == c
	}
	return false
}

// The nearest colour the mode does permit (in bEGA, of the game's `slots`).
// Distance is measured in linear light, because sRGB numbers are perceptual
// and averaging or comparing them arithmetically gets dark tones wrong — and
// dark tones are where all the shading lives.
palette_mode_snap :: proc(m: Palette_Mode, c: rl.Color, slots: int) -> rl.Color {
	if c.a == 0 do return {0, 0, 0, 0}
	if m == .VGA do return vga_quantise({c.r, c.g, c.b, 255})

	buf: [64]rl.Color
	want := linear_of(c)
	best, best_d := rl.Color{}, max(f32)
	for cand in palette_swatches(m, &buf, slots) {
		have := linear_of(cand)
		dr, dg, db := want[0] - have[0], want[1] - have[1], want[2] - have[2]
		if d := dr * dr + dg * dg + db * db; d < best_d do best, best_d = cand, d
	}
	return best
}

// --- Colour maths ---

// What a dither of two colours actually looks like from across the room.
//
// `ratio` is how much of `b` there is, 0 to 1. The average is taken in linear
// light, which is the whole reason this proc exists: eight parts black to two
// parts white is not twenty per cent grey in sRGB numbers, and a mixer panel
// that says it is will send somebody chasing a tone that is not there.
palette_blend :: proc(a, b: rl.Color, ratio: f32) -> rl.Color {
	t := clamp(ratio, 0, 1)
	la, lb := linear_of(a), linear_of(b)
	return srgb_of({
		la[0] + (lb[0] - la[0]) * t,
		la[1] + (lb[1] - la[1]) * t,
		la[2] + (lb[2] - la[2]) * t,
	})
}

linear_of :: proc(c: rl.Color) -> [3]f32 {
	return {linear_channel(c.r), linear_channel(c.g), linear_channel(c.b)}
}

srgb_of :: proc(l: [3]f32) -> rl.Color {
	return {srgb_channel(l[0]), srgb_channel(l[1]), srgb_channel(l[2]), 255}
}

@(private = "file")
linear_channel :: proc(v: u8) -> f32 {
	x := f32(v) / 255
	return x / 12.92 if x <= 0.04045 else math.pow((x + 0.055) / 1.055, 2.4)
}

@(private = "file")
srgb_channel :: proc(x: f32) -> u8 {
	y := clamp(x, 0, 1)
	s := y * 12.92 if y <= 0.0031308 else 1.055 * math.pow(y, 1.0 / 2.4) - 0.055
	return u8(clamp(s * 255 + 0.5, 0, 255))
}

// --- Ramps, and what a light level picks out of one ---

// A material: the tones one surface goes through, darkest first.
//
// This is the other half of drawing in sixteen colours. You do not shade by
// choosing a darker colour, because in bEGA there usually isn't one — you
// choose a *ramp*, and a light level picks a place along it. Where that place
// falls between two steps, the two are dithered, and the eye reads the tone in
// between. Sixteen colours and four ramps is a few hundred apparent tones.
//
// Ramps are authoring data. The game never reads them: what it loads is the
// pixels they helped somebody choose. They live in the file anyway, because
// coming back to a picture in six months and knowing which four colours were
// meant to be the same canvas in different light is the difference between
// carrying on and starting again.
Ramp :: struct {
	name:  string,
	steps: [dynamic]rl.Color,
}

ramp_destroy :: proc(r: ^Ramp) {
	delete(r.name)
	delete(r.steps)
	r^ = {}
}

ramps_destroy :: proc(rs: ^[dynamic]Ramp) {
	for &r in rs do ramp_destroy(&r)
	delete(rs^)
	rs^ = nil
}

ramps_clone :: proc(rs: []Ramp) -> (out: [dynamic]Ramp) {
	for r in rs {
		fresh := Ramp{name = strings.clone(r.name)}
		append(&fresh.steps, ..r.steps[:])
		append(&out, fresh)
	}
	return
}

// The two tones a light level falls between, and how much of the brighter one
// there should be. A `ratio` of 0 is the darker step exactly, with nothing to
// dither.
//
// Light is clamped to 1.0, which is the rule that cost an afternoon: above 1.0
// every tone within reach of a bright light lands on the top step, so the form
// does not go dim, it goes *missing*. The clamp lives here so that no tool can
// forget it.
ramp_at :: proc(steps: []rl.Color, light: f32) -> (lo, hi: rl.Color, ratio: f32) {
	if len(steps) == 0 do return {}, {}, 0
	if len(steps) == 1 do return steps[0], steps[0], 0

	p := clamp(light, 0, 1) * f32(len(steps) - 1)
	i := int(p)
	if i >= len(steps) - 1 do return steps[len(steps) - 1], steps[len(steps) - 1], 0
	return steps[i], steps[i + 1], p - f32(i)
}

// What a light level looks like from across the room: the blend of the two
// tones it falls between. For a swatch, a status line, or judging a ramp
// before painting a thousand pixels with it.
ramp_blend :: proc(steps: []rl.Color, light: f32) -> rl.Color {
	lo, hi, ratio := ramp_at(steps, light)
	return palette_blend(lo, hi, ratio)
}

// --- Hex ---

// Ramps name their colours in hex, because a ramp has to survive the palette
// being renumbered — which happens every time a character is saved, since two
// poses can disagree about which character means which colour. A slot number
// would quietly come to mean something else; `AA5500` cannot.
colour_to_hex :: proc(c: rl.Color, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("%02X%02X%02X", c.r, c.g, c.b, allocator = allocator)
}

colour_from_hex :: proc(s: string) -> (rl.Color, bool) {
	if len(s) != 6 do return {}, false
	v, ok := strconv.parse_u64_of_base(s, 16)
	if !ok do return {}, false
	return {u8(v >> 16), u8(v >> 8), u8(v), 255}, true
}

// --- Naming palette slots ---

// The characters a palette slot can be named with, and the only list of them.
// A row of pixels is a row of these, so they have to be readable, distinct at
// a glance, and never a space. '#' is fine in a row — see load_sprite_data on
// why a `#` there is not a comment.
//
// Past the end this gives '?', deliberately, rather than wrapping round: two
// slots sharing a name is a corrupted picture, and it is not obvious from
// looking at the file which edit did it. Whoever is writing the file has to
// notice and fail loudly. That is also the cap on how many colours a picture
// may have, which is why VGA stops well short of 256.
PALETTE_CHARS :: "#o+*=xX%&$@ABCDEFGHJKLMNPQRSTUVWZabcdefghijkmnpqrstuvwz0123456789<>[]{}()/\\|!?,;:~^"

palette_char :: proc(index: int) -> u8 {
	chars := PALETTE_CHARS
	return chars[index] if index >= 0 && index < len(chars) else u8('?')
}

// How many colours a picture can hold at all: one per naming character, plus
// the transparent slot, which is named but never counted as a colour.
PALETTE_MAX :: len(PALETTE_CHARS)

// --- Ramp lines ---
//
// `ramp canvas 000000 555555 AAAAAA FFFFFF` — a name, then the tones darkest
// first. Written by the tools, ignored by the game.

parse_ramp :: proc(words: []string) -> (r: Ramp, ok: bool) {
	if len(words) < 2 do return {}, false
	r.name = strings.clone(words[0])
	for w in words[1:] {
		if strings.has_prefix(w, "#") do break // a comment: never a tone
		if c, good := colour_from_hex(w); good do append(&r.steps, c)
	}
	if len(r.steps) == 0 {
		ramp_destroy(&r)
		return {}, false
	}
	return r, true
}

write_ramps :: proc(b: ^strings.Builder, ramps: []Ramp) {
	for r in ramps {
		if len(r.steps) == 0 do continue
		fmt.sbprintf(b, "ramp %v", r.name)
		for c in r.steps do fmt.sbprintf(b, " %v", colour_to_hex(c))
		strings.write_byte(b, '\n')
	}
}

// The ramp of this name, or nil.
ramp_named :: proc(ramps: []Ramp, name: string) -> ^Ramp {
	for &r in ramps {
		if r.name == name do return &r
	}
	return nil
}

// --- Palettes: what the slots look like on one screen ---
//
// An EGA card shows sixteen colours at a time, each one of its sixty-four,
// and a game sets the sixteen for each screen: a dusk street, a lamplit room
// and a moonlit yard each get their own.
//
// Here, a picture is drawn in *slots*. A slot is held on the canvas as its
// key (SLOT_KEYS): the first sixteen are the bEGA colours, BEGA[i], which is
// what every picture of a sixteen-slot game already stores. The canvas holds
// slots, and one last pass (screen_palette.odin) shows slot i as
// `ega_colour(palette[i])`. Any other colour on the canvas passes through
// that pass unchanged (`!palette audit` lists them). Under the default
// palette every slot looks as it is stored.
//
// A palette is one EGA number, 0 to 63, a slot, in slot order. How many slots
// a game's palettes have is its pixel limit (Limits, `game.limits`): 4 bits
// is sixteen, as the card had; 5 is 32; 6 is 64. The type holds
// PALETTE_SLOTS_MAX, so the files and the shader never change shape.
Palette :: [PALETTE_SLOTS_MAX]u8

// The most slots any palette may have: every colour the card can make.
PALETTE_SLOTS_MAX :: 64

// How many slots a palette has when a game says nothing: a pixel limit of 4.
PALETTE_SLOTS :: 16

// How many slots the canvas can tell apart: one key each (SLOT_KEYS), for
// every game. A game's own limit is checked where its pictures and palettes
// are read, and by the audit; the pass maps every key.
CANVAS_SLOTS :: len(SLOT_KEYS)

// The colour slot `i` is held as on the canvas: its key. Every reader of the
// canvas (the pass, palette_slot, a `pal X n` legend) goes through this one
// table.
slot_key :: proc(i: int) -> rl.Color {
	return SLOT_KEYS[i]
}

// Each slot's key. Slots 0-15 are the card's own sixteen exactly (BEGA), so a
// sixteen-slot game's pictures are held as they always were. Slots 16-63 are
// the rest of the card's colours in CARD_ORDER, each channel moved one step
// off its level (0 to 1, 85 to 84, 170 to 171, 255 to 254). No EGA colour has
// such a channel, and neither has any six-bit VGA one (vga_quantise moves all
// four), so no bEGA, fEGA or VGA picture can hold a key by chance: only a
// legend that names the slot can. A key is still close to what the slot shows
// in the card's own order, so one that ever escaped the pass would look nearly
// right rather than random. A test holds the table to that rule.
SLOT_KEYS := [64]rl.Color {
	{0x00, 0x00, 0x00, 255}, // 0  black
	{0x00, 0x00, 0xAA, 255}, // 1  blue
	{0x00, 0xAA, 0x00, 255}, // 2  green
	{0x00, 0xAA, 0xAA, 255}, // 3  cyan
	{0xAA, 0x00, 0x00, 255}, // 4  red
	{0xAA, 0x00, 0xAA, 255}, // 5  magenta
	{0xAA, 0x55, 0x00, 255}, // 6  brown
	{0xAA, 0xAA, 0xAA, 255}, // 7  light grey
	{0x55, 0x55, 0x55, 255}, // 8  dark grey
	{0x55, 0x55, 0xFF, 255}, // 9  bright blue
	{0x55, 0xFF, 0x55, 255}, // 10 bright green
	{0x55, 0xFF, 0xFF, 255}, // 11 bright cyan
	{0xFF, 0x55, 0x55, 255}, // 12 bright red
	{0xFF, 0x55, 0xFF, 255}, // 13 bright magenta
	{0xFF, 0xFF, 0x55, 255}, // 14 yellow
	{0xFF, 0xFF, 0xFF, 255}, // 15 white
	{0xAB, 0xAB, 0x01, 255}, // 16 ega 6
	{0x01, 0x01, 0x54, 255}, // 17 ega 8
	{0x01, 0x01, 0xFE, 255}, // 18 ega 9
	{0x01, 0xAB, 0x54, 255}, // 19 ega 10
	{0x01, 0xAB, 0xFE, 255}, // 20 ega 11
	{0xAB, 0x01, 0x54, 255}, // 21 ega 12
	{0xAB, 0x01, 0xFE, 255}, // 22 ega 13
	{0xAB, 0xAB, 0x54, 255}, // 23 ega 14
	{0xAB, 0xAB, 0xFE, 255}, // 24 ega 15
	{0x01, 0x54, 0x01, 255}, // 25 ega 16
	{0x01, 0x54, 0xAB, 255}, // 26 ega 17
	{0x01, 0xFE, 0x01, 255}, // 27 ega 18
	{0x01, 0xFE, 0xAB, 255}, // 28 ega 19
	{0xAB, 0x54, 0xAB, 255}, // 29 ega 21
	{0xAB, 0xFE, 0x01, 255}, // 30 ega 22
	{0xAB, 0xFE, 0xAB, 255}, // 31 ega 23
	{0x01, 0x54, 0x54, 255}, // 32 ega 24
	{0x01, 0x54, 0xFE, 255}, // 33 ega 25
	{0x01, 0xFE, 0x54, 255}, // 34 ega 26
	{0x01, 0xFE, 0xFE, 255}, // 35 ega 27
	{0xAB, 0x54, 0x54, 255}, // 36 ega 28
	{0xAB, 0x54, 0xFE, 255}, // 37 ega 29
	{0xAB, 0xFE, 0x54, 255}, // 38 ega 30
	{0xAB, 0xFE, 0xFE, 255}, // 39 ega 31
	{0x54, 0x01, 0x01, 255}, // 40 ega 32
	{0x54, 0x01, 0xAB, 255}, // 41 ega 33
	{0x54, 0xAB, 0x01, 255}, // 42 ega 34
	{0x54, 0xAB, 0xAB, 255}, // 43 ega 35
	{0xFE, 0x01, 0x01, 255}, // 44 ega 36
	{0xFE, 0x01, 0xAB, 255}, // 45 ega 37
	{0xFE, 0xAB, 0x01, 255}, // 46 ega 38
	{0xFE, 0xAB, 0xAB, 255}, // 47 ega 39
	{0x54, 0x01, 0x54, 255}, // 48 ega 40
	{0x54, 0x01, 0xFE, 255}, // 49 ega 41
	{0x54, 0xAB, 0x54, 255}, // 50 ega 42
	{0x54, 0xAB, 0xFE, 255}, // 51 ega 43
	{0xFE, 0x01, 0x54, 255}, // 52 ega 44
	{0xFE, 0x01, 0xFE, 255}, // 53 ega 45
	{0xFE, 0xAB, 0x54, 255}, // 54 ega 46
	{0xFE, 0xAB, 0xFE, 255}, // 55 ega 47
	{0x54, 0x54, 0x01, 255}, // 56 ega 48
	{0x54, 0x54, 0xAB, 255}, // 57 ega 49
	{0x54, 0xFE, 0x01, 255}, // 58 ega 50
	{0x54, 0xFE, 0xAB, 255}, // 59 ega 51
	{0xFE, 0x54, 0x01, 255}, // 60 ega 52
	{0xFE, 0x54, 0xAB, 255}, // 61 ega 53
	{0xFE, 0xFE, 0x01, 255}, // 62 ega 54
	{0xFE, 0xFE, 0xAB, 255}, // 63 ega 55
}

// The card's sixty-four in slot order: its own sixteen first (BEGA_INDICES),
// then the other forty-eight by DAC index. A game with more than sixteen
// slots and no default palette of its own shows slot i as CARD_ORDER[i]
// (palette_card), every colour once.
CARD_ORDER := [64]u8 {
	0, 1, 2, 3, 4, 5, 20, 7, 56, 57, 58, 59, 60, 61, 62, 63,
	6, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55,
}

// The card's own sixteen, the palette every slot of a sixteen-slot game looks
// as stored in. The same numbers as BEGA_INDICES, as a constant (a test holds
// them equal); slots past sixteen are 0. palette_card gives the same for any
// size.
PALETTE_DEFAULT :: Palette {
	0 = 0, 1 = 1, 2 = 2, 3 = 3, 4 = 4, 5 = 5, 6 = 20, 7 = 7,
	8 = 56, 9 = 57, 10 = 58, 11 = 59, 12 = 60, 13 = 61, 14 = 62, 15 = 63,
}

// The card's own colours for a game of `slots` slots: CARD_ORDER's first
// `slots`, the rest 0. For sixteen it is PALETTE_DEFAULT.
palette_card :: proc(slots: int) -> (p: Palette) {
	for i in 0 ..< clamp(slots, 0, PALETTE_SLOTS_MAX) do p[i] = CARD_ORDER[i]
	return
}

// The slot a colour is, if it is one: an exact match on red, green and blue
// with one of the sixty-four keys. Alpha is not part of a slot. Whether the
// slot is within a game's limit is the caller's question.
palette_slot :: proc(c: rl.Color) -> (slot: int, ok: bool) {
	for i in 0 ..< CANVAS_SLOTS {
		k := slot_key(i)
		if k.r == c.r && k.g == c.g && k.b == c.b do return i, true
	}
	return 0, false
}

// What each slot looks like under `p`.
palette_colours :: proc(p: Palette) -> (shown: [PALETTE_SLOTS_MAX]rl.Color) {
	for n, i in p do shown[i] = ega_colour(n & 63)
	return
}

// The screen's pass on one colour: a slot becomes what `p` shows it as, any
// other colour stays as it is. Alpha is kept.
palette_map_colour :: proc(p: Palette, c: rl.Color) -> rl.Color {
	i, is_slot := palette_slot(c)
	if !is_slot do return c
	e := ega_colour(p[i] & 63)
	return {e.r, e.g, e.b, c.a}
}

// The same over a whole picture, in place. The CPU twin of the screen's
// shader (screen_palette.odin): the audit and the tests use it, so the rule
// the shader follows is one tested here.
palette_apply :: proc(img: ^rl.Image, p: Palette) {
	if img.data == nil do return
	rl.ImageFormat(img, .UNCOMPRESSED_R8G8B8A8)
	px := ([^]rl.Color)(img.data)
	shown := palette_colours(p)
	for i in 0 ..< int(img.width) * int(img.height) {
		if s, ok := palette_slot(px[i]); ok do px[i] = {shown[s].r, shown[s].g, shown[s].b, px[i].a}
	}
}

// Back again: a picture shown in `p` with every colour turned into its slot's
// own key, in place, so that it can be put through another palette. Where two
// slots show one colour the lower is taken. A colour `p` does not show stays.
palette_unapply :: proc(img: ^rl.Image, p: Palette, slots := PALETTE_SLOTS) {
	if img.data == nil do return
	rl.ImageFormat(img, .UNCOMPRESSED_R8G8B8A8)
	px := ([^]rl.Color)(img.data)
	shown := palette_colours(p)
	each: for i in 0 ..< int(img.width) * int(img.height) {
		for s in 0 ..< min(slots, PALETTE_SLOTS_MAX) {
			if shown[s].r != px[i].r || shown[s].g != px[i].g || shown[s].b != px[i].b do continue
			k := slot_key(s)
			px[i] = {k.r, k.g, k.b, px[i].a}
			continue each
		}
	}
}

// A palette faded towards black: every slot's EGA number with each of its
// three channels (four levels, 0 to 3) scaled by `level` and rounded. Level
// 1 is `p`; 0 is all black. A fade is a palette that changes each frame, so
// what fades stays in the card's colours: nothing blends in the canvas.
palette_faded :: proc(p: Palette, level: f32) -> (out: Palette) {
	k := clamp(level, 0, 1)
	step :: proc(n: u8, high, low: u8, k: f32) -> u8 {
		v := (n >> high & 1) * 2 + (n >> low & 1)
		s := u8(math.round(f32(v) * k))
		return (s >> 1 & 1) << high | (s & 1) << low
	}
	for n, i in p {
		e := n & 63
		out[i] = step(e, 2, 5, k) | step(e, 1, 4, k) | step(e, 0, 3, k)
	}
	return
}

// --- Palette files ---
//
// A palette is a file of its own, `<name>.palette` anywhere under a game's
// assets, and everything that uses one names it: a scene's `palette night
// <name>`, a cut's `palette=<name>`, a peep's `palette=<name>`, a picture's
// `palette <name>`. One file, one truth.
//
//     # nengine palette
//     palette yard_night
//     slot 0 0 black
//     slot 1 8 the sky: blue gone grey
//     slot 2 2
//     ...
//     slot 15 63 white
//
// `palette` names it, and must be the file's own name. Each `slot <n> <EGA
// 0-63> [what it is for]` gives one slot its colour and, after the number, an
// optional name for the tools to show. Every slot of the game's palettes
// (its pixel limit: limits_slots, sixteen unless `game.limits` says), each
// once, and none past them.
//
// Comments (`#`) and blank lines are free, and kept: a tool that saves the
// file (palette_file_text) writes them back where they were, the lines above
// a slot with that slot. Anything else is a load error, with the file and
// the line.
Named_Palette :: struct {
	name:    string,
	path:    string, // where it was loaded from, for the next error
	palette: Palette,
	size:    int,                 // how many slots it gives
	slots:   [PALETTE_SLOTS_MAX]string, // each slot's name; "" for none
	lines:   [PALETTE_SLOTS_MAX]int,    // the line each slot is given on, for a fault (palette_kept_fault)
	// The file's comments and blank lines, as written: before the `palette`
	// line, above each slot's line, at the end of each slot's line, and after
	// the last slot.
	head:    string,
	name_after: string, // the comment after the `palette` line's name
	above:   [PALETTE_SLOTS_MAX]string,
	after:   [PALETTE_SLOTS_MAX]string,
	foot:    string,
}

named_palette_destroy :: proc(p: ^Named_Palette) {
	delete(p.name)
	delete(p.path)
	for s in p.slots do delete(s)
	delete(p.head)
	delete(p.name_after)
	for s in p.above do delete(s)
	for s in p.after do delete(s)
	delete(p.foot)
	p^ = {}
}

// A palette file's text. `name` is the file's own name (the file without
// `.palette`); "" accepts any. `size` is how many slots the game's palettes
// have (1 to PALETTE_SLOTS_MAX). On failure, `problem` (temp memory) is `line N:
// what`, and nothing is left to free.
parse_palette_file :: proc(text: string, name: string, slots: int) -> (p: Named_Palette, problem: string, ok: bool) {
	size := clamp(slots, 1, PALETTE_SLOTS_MAX)
	p.size = size
	given: [PALETTE_SLOTS_MAX]int // the line each slot was given on; 0 for not yet
	named := false
	n := 0
	rest := text
	fail :: proc(p: ^Named_Palette, line: int, what: string) -> (Named_Palette, string, bool) {
		named_palette_destroy(p)
		return {}, fmt.tprintf("line %v: %v", line, what), false
	}
	// Comment and blank lines since the last line that said something.
	loose := strings.builder_make(context.temp_allocator)
	for raw in strings.split_lines_iterator(&rest) {
		n += 1
		line := strings.trim_space(raw)
		comment := ""
		if hash := strings.index_byte(line, '#'); hash >= 0 do line, comment = strings.trim_space(line[:hash]), line[hash:]
		if line == "" {
			strings.write_string(&loose, strings.trim_right_space(raw))
			strings.write_byte(&loose, '\n')
			continue
		}
		words := strings.fields(line, context.temp_allocator)
		switch words[0] {
		case "palette":
			if len(words) != 2 do return fail(&p, n, "a name line is `palette <name>`")
			if named do return fail(&p, n, "a second `palette` line")
			if name != "" && words[1] != name {
				return fail(&p, n, fmt.tprintf("the palette is called %v, and its file %v.palette", words[1], name))
			}
			p.name = strings.clone(words[1])
			named = true
			p.head = strings.clone(strings.to_string(loose))
			strings.builder_reset(&loose)
			if comment != "" do p.name_after = strings.clone(comment)
		case "slot":
			if len(words) < 3 do return fail(&p, n, fmt.tprintf("a slot line is `slot <0-%v> <EGA 0-63> [name]`", size - 1))
			slot, slot_ok := strconv.parse_int(words[1], 10)
			if !slot_ok || slot < 0 || slot >= PALETTE_SLOTS_MAX do return fail(&p, n, fmt.tprintf("%q is not a slot (0-%v)", words[1], PALETTE_SLOTS_MAX - 1))
			if slot >= size do return fail(&p, n, fmt.tprintf("slot %v is past this game's %v (0-%v)", slot, size, size - 1))
			ega, ega_ok := strconv.parse_int(words[2], 10)
			if !ega_ok || ega < 0 || ega > 63 do return fail(&p, n, fmt.tprintf("%q is not an EGA colour (0-63)", words[2]))
			if given[slot] != 0 do return fail(&p, n, fmt.tprintf("slot %v again (first on line %v)", slot, given[slot]))
			given[slot] = n
			p.lines[slot] = n
			p.palette[slot] = u8(ega)
			if len(words) > 3 do p.slots[slot] = strings.clone(strings.join(words[3:], " ", context.temp_allocator))
			p.above[slot] = strings.clone(strings.to_string(loose))
			strings.builder_reset(&loose)
			if comment != "" do p.after[slot] = strings.clone(comment)
		case:
			return fail(&p, n, fmt.tprintf("%q is not a palette line (palette, slot)", words[0]))
		}
	}
	if !named do return fail(&p, n, "no `palette <name>` line")
	p.foot = strings.clone(strings.to_string(loose))
	missing := make([dynamic]string, context.temp_allocator)
	for at, slot in given[:size] do if at == 0 do append(&missing, fmt.tprintf("%v", slot))
	if len(missing) > 0 {
		return fail(&p, n, fmt.tprintf("slot(s) %v missing: a palette gives all %v", strings.join(missing[:], ", ", context.temp_allocator), size))
	}
	return p, "", true
}

// A palette file as the tools write it, its comments where they were. A
// palette made in code, with none, gets the `# nengine palette` header.
palette_file_text :: proc(p: Named_Palette, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	if p.head == "" do strings.write_string(&b, "# nengine palette\n")
	strings.write_string(&b, p.head)
	fmt.sbprintf(&b, "palette %v", p.name)
	if p.name_after != "" do fmt.sbprintf(&b, " %v", p.name_after)
	strings.write_byte(&b, '\n')
	pal := p.palette
	for ega, slot in pal[:clamp(p.size, 0, PALETTE_SLOTS_MAX)] {
		strings.write_string(&b, p.above[slot])
		fmt.sbprintf(&b, "slot %v %v", slot, ega)
		if p.slots[slot] != "" do fmt.sbprintf(&b, " %v", p.slots[slot])
		if p.after[slot] != "" do fmt.sbprintf(&b, " %v", p.after[slot])
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, p.foot)
	return strings.to_string(b)
}

// The size a palette file gives, by its highest slot: 16, 32 or 64 (a game's
// sizes). For reading a palette with no game to size it: one that comes from
// a smaller game (nart palette new), or one read while the game's limits
// file is broken.
palette_file_size :: proc(text: string) -> int {
	top := 0
	rest := text
	for raw in strings.split_lines_iterator(&rest) {
		words := strings.fields(raw, context.temp_allocator)
		if len(words) < 2 || words[0] != "slot" do continue
		if n, ok := strconv.parse_int(words[1], 10); ok do top = max(top, n)
	}
	for size := PALETTE_SLOTS; size < PALETTE_SLOTS_MAX; size *= 2 do if top < size do return size
	return PALETTE_SLOTS_MAX
}

// Loads one .palette into the assets. A bad file, or a second file of a
// name already loaded, is a problem noted (and said on stderr) for
// load_scenes to fail on; false then.
assets_load_palette :: proc(a: ^Assets, path: string) -> bool {
	slash := strings.last_index_byte(path, '/')
	name := asset_name(path[slash + 1:])
	note :: proc(a: ^Assets, what: string) {
		fmt.eprintfln("palette: %v", what)
		append(&a.palette_problems, strings.clone(what))
	}
	text, read := read_data_file(path)
	if !read {
		note(a, fmt.tprintf("%v: could not read it", path))
		return false
	}
	// With a limits file that did not read, a palette is read at its own size:
	// the limits file's fault is the one said (assets_load_folder).
	size := assets_slots(a)
	if a.limits_broken do size = palette_file_size(text)
	p, problem, ok := parse_palette_file(text, name, size)
	if !ok {
		// A slot past sixteen in a folder with no game.limits: said, as a
		// picture's is (slot_past_limit).
		if !a.limits.found && !a.limits_broken && strings.contains(problem, "is past this game's") && strings.has_suffix(problem, ")") {
			problem = fmt.tprintf("%v; pixel limit %v: no game.limits)", problem[:len(problem) - 1], slot_bits(size))
		}
		note(a, fmt.tprintf("%v: %v", path, problem))
		return false
	}
	// The slots the game keeps for its boxes (limits.odin, `kept`): a
	// palette that does not show them is refused, with its line.
	if !a.limits_broken {
		if fault := palette_kept_fault(a.limits, p.palette, p.lines[:]); fault != "" {
			note(a, fmt.tprintf("%v: %v", path, fault))
			named_palette_destroy(&p)
			return false
		}
	}
	// No colour twice (20 Dec 2026; limits.odin, palette_repeat_fault).
	if fault := palette_repeat_fault(a.limits, p.palette, p.size, p.lines[:]); fault != "" {
		note(a, fmt.tprintf("%v: %v", path, fault))
		named_palette_destroy(&p)
		return false
	}
	if a.palettes == nil do a.palettes = make(map[string]Named_Palette)
	if old, has := a.palettes[name]; has {
		note(a, fmt.tprintf("%v: a palette called %v is loaded already, from %v", path, name, old.path))
		named_palette_destroy(&p)
		return false
	}
	p.path = strings.clone(path)
	a.palettes[strings.clone(name)] = p
	return true
}

// A palette by name, from the assets. "" (no name), no assets, or a name with
// no file: the game's default (palette_default), and false.
palette_named :: proc(a: ^Assets, name: string) -> (Palette, bool) {
	if a != nil && name != "" {
		if p, has := a.palettes[name]; has do return p.palette, true
	}
	p, _ := palette_default(a)
	return p, false
}

// The palette a screen that names none is shown in: the one the game's
// limits name (`default_palette`), else its `default.palette` if it has one,
// else the card's own colours at the game's size (palette_card: for sixteen,
// PALETTE_DEFAULT). `name` is the palette's, or "" for the built-in one.
// Every fallback in the engine comes through here.
palette_default :: proc(a: ^Assets) -> (p: Palette, name: string) {
	if a != nil {
		want := limits_default_name(a.limits)
		if np, has := a.palettes[want]; has do return np.palette, want
	}
	return palette_card(assets_slots(a)), ""
}

// How many slots the game's pictures and palettes have (its pixel limit);
// sixteen with no assets.
assets_slots :: proc(a: ^Assets) -> int {
	return limits_slots(a.limits) if a != nil else PALETTE_SLOTS
}


// A palette's first `size` numbers with `sep` between them, for the harness.
palette_text :: proc(p: Palette, sep := " ", size := PALETTE_SLOTS, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	pal := p
	for n, i in pal[:clamp(size, 0, PALETTE_SLOTS_MAX)] {
		if i > 0 do strings.write_string(&b, sep)
		fmt.sbprintf(&b, "%v", n)
	}
	return strings.to_string(b)
}