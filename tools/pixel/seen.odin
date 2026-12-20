package pixel

import ne "../../"
import ui "../ui"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

// What a picture is seen through while it is drawn: one of the game's
// palettes. The canvas holds slots, as the game's does (nengine palette.odin),
// and the art, the swatches, the dither previews and the little "as the game
// sees it" picture are all drawn through the engine's own pass
// (ne.screen_pass_begin), so a slot looks here as it will on the screen.
//
// What there is to choose from is read from the picture's game, once, when
// it opens: every `.palette`, and every `.scene` with the lights it is
// painted in. The game is found from the picture's path (game_assets), so a
// picture in a review folder beside the game sees the game's rooms too. A
// room's palettes in a light are listed with ne.room_palette_lines (a light
// may have several `when=` lines; each is a choice) and the one it opens in
// is chosen with ne.room_palette, so the tool can never disagree with the
// engine about a borrowed light. A character is offered first the rooms
// that name it (`obj ... char=<name>`). A `.palette` beside the picture
// that the game does not have is offered too, as a draft.
//
// The choice is only a way of looking. Nothing about it is saved in the
// picture: a picture holds slots, and the screen it is on says what they show.
// A person is shown through the room's palette only: the game's people tint
// (the light's palette map, game code) is not applied here.

// --- The game a picture belongs to ---

// `--game <folder>`: the game a picture is seen in, when its path does not
// say (a game's folder, or its `assets`). "" to find it from the path.
game_dir: string

// The assets folder of the game `path` belongs to: --game's, else the
// `assets` folder in the path, else the first folder above it (up to ten)
// that holds one. "" for none. In temp memory.
game_assets :: proc(path: string) -> string {
	if game_dir != "" {
		d := path_from_here(game_dir)
		inner := filepath.join({d, "assets"}, context.temp_allocator) or_else d
		return inner if os.is_dir(inner) else d
	}
	at := path_from_here(path)
	if r := ui.assets_root(at); r != "" do return r
	dir := filepath.dir(at)
	for _ in 0 ..< 10 {
		a := filepath.join({dir, "assets"}, context.temp_allocator) or_else ""
		if a != "" && os.is_dir(a) do return a
		up := filepath.dir(dir)
		if up == dir do break
		dir = up
	}
	return ""
}

// The limits of the game whose assets folder is `root` (its `game.limits`,
// ne.read_game_limits): 4-6 with the default rule when it has none, or when
// `root` is "". `problem` is the file's fault when it does not read (temp
// memory); the limits are then the defaults, and a command that sizes
// anything by them says the problem and stops. The default palette's name
// is in temp memory.
// `l.found` says whether a file was read: false is 4-6 assumed, and a slot
// past sixteen is then refused with a word about `--game`.
game_limits :: proc(root: string) -> (l: ne.Limits, problem: string) {
	if root == "" do return {}, ""
	// Messages name the file as shown_path has it: never a home folder.
	got, why, _, ok := ne.read_game_limits(root)
	if !ok {
		file := fmt.tprintf("%v/%v", root, ne.LIMITS_FILE)
		shown, _ := strings.replace_all(why, file, shown_path(file), context.temp_allocator)
		return {}, shown
	}
	l = got
	l.default_palette = strings.clone(got.default_palette, context.temp_allocator)
	l.path = strings.clone(shown_path(got.path), context.temp_allocator)
	ne.limits_destroy(&got)
	return l, ""
}

// What a tool adds to a slot-past-the-limit fault when no game.limits was
// found for the picture: "" when one was.
NO_LIMITS_HINT :: "no game.limits was found for this picture (4-6 assumed): give `--game <folder>`"
no_limits_hint :: proc(l: ne.Limits) -> string {
	return "" if l.found else NO_LIMITS_HINT
}

// How many slots a palette and a picture of this game have: its pixel limit.
// Every palette a tool reads or writes, and every swatch strip, takes its
// size from here.
game_palette_slots :: proc(root: string) -> int {
	l, _ := game_limits(root)
	return ne.limits_slots(l)
}

// The name of this game's default palette, "" for the engine's rule
// (`default.palette` if there is one, else the card's own colours).
game_palette_default :: proc(root: string) -> string {
	l, _ := game_limits(root)
	return l.default_palette
}

// A palette file read on its own (a draft, not one of the game's), at the
// game's size. The problem says why not, when it does not read.
read_palette_file :: proc(path: string, slots: int) -> (p: ne.Palette, problem: string, ok: bool) {
	text, read := ne.read_data_file(path)
	if !read do return {}, fmt.tprintf("%v: could not read it", path), false
	np, why, parsed := ne.parse_palette_file(text, ne.asset_name(ui.file_of(path)), slots)
	if !parsed do return {}, why, false
	defer ne.named_palette_destroy(&np)
	return np.palette, "", true
}

// A path as it may be shown on screen or in a message: from the working
// folder when it lies under it, else only its file's name after `.../`. An
// absolute path would put a home folder, and a user's name, into every shot
// and log a drawer files.
shown_path :: proc(path: string) -> string {
	if !filepath.is_abs(path) do return path
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err == nil {
		clean := filepath.clean(path, context.temp_allocator) or_else path
		if strings.has_prefix(clean, strings.concatenate({cwd, "/"}, context.temp_allocator)) do return clean[len(cwd) + 1:]
	}
	return fmt.tprintf(".../%v", ui.file_of(path))
}

// Whether a word after `palette ` names a file rather than one of the game's palettes.
names_a_file :: proc(word: string) -> bool {
	return strings.has_suffix(word, ".palette") || strings.contains_rune(word, '/')
}

// --- The book: the game, read with no art ---

// The game around a picture: its palettes and its rooms, read with no art.
Book :: struct {
	arena:   virtual.Arena,
	assets:  ne.Assets, // palettes only
	world:   ne.World, // rooms only, no flags: as a room opens
	names:   [dynamic]string, // every palette, sorted
	root:    string, // the assets folder; "" when none was found
	slots:   int, // the game's palette size (game_palette_slots)
	problem: string, // its game.limits' fault, if it does not read; "" for none
}

Seen :: struct {
	loaded:  bool,
	book:    ^Book,
	palette: ne.Palette, // what the picture is drawn through now
	key:     string, // the choice, owned; "" for the picture's own or the default
	label:   string, // what to call it, owned: the palette first, then where it is from
	visits:  string, // a character's name: its rooms come first
	own:     string, // the picture's own `palette <name>`, owned
	dir:     string, // the picture's folder, owned: its drafts
	person:  bool, // a character: the people tint is not applied, and it says so
	choices: [dynamic]ui.Choice,
	chooser: ui.Chooser,
}

// Reads the game around `path` and starts on the picture's own palette (a
// close-up's `palette <name>`), else the game's default. `visits` names a
// character, whose rooms are offered first.
seen_open :: proc(s: ^Seen, path: string, own := "", visits := "") {
	seen_close(s)
	s.loaded = true
	s.own = strings.clone(own)
	s.visits = strings.clone(visits)
	s.person = visits != ""
	s.dir = strings.clone(filepath.dir(path))
	s.book = new(Book)
	book_read(s.book, game_assets(path))
	seen_choices(s)
	seen_pick(s, "")
}

seen_close :: proc(s: ^Seen) {
	if !s.loaded do return
	ui.choose_close(&s.chooser)
	for c in s.choices {
		delete(c.key)
		delete(c.label)
		delete(c.note)
	}
	delete(s.choices)
	delete(s.key)
	delete(s.label)
	delete(s.own)
	delete(s.visits)
	delete(s.dir)
	if s.book != nil {
		book_destroy(s.book)
		free(s.book)
	}
	s^ = {}
}

// The palette the picture is drawn through: the card's own sixteen until a
// picture is opened.
seen_palette :: proc(s: ^Seen) -> ne.Palette {
	return s.palette if s.loaded else ne.PALETTE_DEFAULT
}

// Whether the picture is seen through something other than what it opened
// in, for what the top bar says.
seen_chosen :: proc(s: ^Seen) -> bool {
	return s.loaded && s.key != ""
}

// A path made absolute by the words alone: the working folder joined to it
// and cleaned, links not followed, so a picture in a linked copy of a game
// is read with that copy's palettes and rooms, not the ones its link points
// at.
path_from_here :: proc(path: string, allocator := context.temp_allocator) -> string {
	if filepath.is_abs(path) do return filepath.clean(path, allocator) or_else path
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return path
	return filepath.join({cwd, path}, allocator) or_else path
}

// Every palette, and every room in every light, of the game at `root` (its
// assets folder). Everything it allocates lives in the book's arena.
book_read :: proc(b: ^Book, root: string) {
	context.allocator = virtual.arena_allocator(&b.arena)
	b.root = strings.clone(root)
	b.names = make([dynamic]string)
	limits, problem := game_limits(root)
	b.problem = strings.clone(problem)
	b.assets.limits = limits
	b.assets.limits.default_palette = strings.clone(limits.default_palette)
	b.assets.limits.path = strings.clone(limits.path)
	b.slots = ne.limits_slots(limits)
	// A limits file that does not read is the one thing said: no palette is
	// read at a size nobody set.
	if root == "" || problem != "" do return

	files := make([dynamic]ui.Entry, context.temp_allocator)
	ui.list_tree(&files, root, {".palette", ".scene", ".sprite", ".png"}, limit = 100000, depth = 12)

	// What is painted: every picture by its name (`veranda.night`), as the
	// engine's loader knows them.
	painted := make(map[string]bool, context.temp_allocator)
	for f in files do if f.kind == 2 || f.kind == 3 do painted[ne.asset_name(ui.file_of(f.path))] = true

	for f in files do if f.kind == 0 {
		if ne.assets_load_palette(&b.assets, f.path) do append(&b.names, ne.asset_name(ui.file_of(f.path)))
	}
	slice.sort(b.names[:])
	// A default palette with no file: the game would not load, so nothing is
	// shown through a guess (the engine's words: ne.limits_default_missing).
	has :: proc(name: string, data: rawptr) -> bool {return name in (^ne.Assets)(data).palettes}
	if fault := ne.limits_default_missing(b.assets.limits, has, &b.assets); fault != "" {
		b.problem = strings.clone(fault)
		return
	}

	for f in files do if f.kind == 1 {
		text, ok := ne.read_data_file(f.path)
		if !ok do continue
		sc, read := ne.parse_scene(text, nil)
		if !read || sc.name == "" do continue
		// The lights it is painted in, as the loader finds them (bg plus a
		// light's suffix), so a borrowed light borrows the same palette.
		for l in ne.Light {
			if sc.background_name == "" do break
			if painted[strings.concatenate({sc.background_name, ne.LIGHT_SUFFIX[l]}, context.temp_allocator)] do sc.backdrop_painted += {l}
		}
		append(&b.world.scenes, sc)
	}
	slice.sort_by(b.world.scenes[:], proc(a, b: ne.Scene) -> bool {return a.name < b.name})
	b.world.assets = &b.assets
}

// Lets go of everything the book read.
book_destroy :: proc(b: ^Book) {
	virtual.arena_destroy(&b.arena)
	b^ = {}
}

// The rooms that name a character, by its name: where it is drawn.
book_rooms_of :: proc(b: ^Book, who: string, allocator := context.temp_allocator) -> []string {
	out := make([dynamic]string, allocator)
	if who == "" do return out[:]
	for &sc in b.world.scenes {
		for &o in sc.objects do if o.char_name == who {
			append(&out, sc.name)
			break
		}
	}
	return out[:]
}

// The people a room draws, by their characters' names, once each, in the
// order the room names them.
book_people_of :: proc(b: ^Book, room: string, allocator := context.temp_allocator) -> []string {
	out := make([dynamic]string, allocator)
	sc := book_room(b, room)
	if sc == nil do return out[:]
	outer: for &o in sc.objects {
		if o.char_name == "" do continue
		for have in out do if have == o.char_name do continue outer
		append(&out, o.char_name)
	}
	return out[:]
}

book_room :: proc(b: ^Book, name: string) -> ^ne.Scene {
	for &sc in b.world.scenes do if sc.name == name do return &sc
	return nil
}

// One look at a room: in a light, through one of its lines (`line` counts
// from 1), or as it opens (`line` 0: ne.room_palette, no flags set).
Room_Look :: struct {
	room:  string,
	light: ne.Light,
	line:  int,
}

// The looks a room has: for each light, each of its lines (a light with
// several `when=` lines has several), or, for a light with none, the one
// ne.room_palette gives (its borrowed painting's, or the default). A light
// whose lines all have a `when=` also has its plain look, as it opens before
// any holds (line 0), listed first.
book_looks :: proc(b: ^Book, room: string, allocator := context.temp_allocator) -> []Room_Look {
	out := make([dynamic]Room_Look, allocator)
	sc := book_room(b, room)
	if sc == nil do return out[:]
	for l in ne.Light {
		lines, _ := ne.room_palette_lines(sc, l)
		plain := false
		for sp in lines do if sp.only == "" do plain = true
		if !plain do append(&out, Room_Look{room, l, 0})
		for _, i in lines do append(&out, Room_Look{room, l, i + 1})
	}
	return out[:]
}

// What a look shows: the palette; its name ("" for the default; a name with
// no file says so, and shows the default, as the game would refuse it); the
// `when=` it is shown under ("" for always, or for as it opens); and whether
// it can never show, since a later line of its light always holds.
book_look :: proc(b: ^Book, look: Room_Look) -> (p: ne.Palette, name: string, only: string, ok: bool, never: bool) {
	sc := book_room(b, look.room)
	fallback, _ := ne.palette_default(&b.assets) // the game's default, at its size
	if sc == nil do return fallback, "", "", false, false
	if look.line == 0 {
		p, name, _, _ = ne.room_palette(&b.world, sc, look.light)
		return p, name, "", true, false
	}
	lines, _ := ne.room_palette_lines(sc, look.light)
	if look.line > len(lines) do return fallback, "", "", false, false
	sp := lines[look.line - 1]
	found: bool
	p, found = ne.palette_named(&b.assets, sp.name)
	name = sp.name if found else fmt.tprintf("%v (no file: the default)", sp.name)
	for later in lines[look.line:] do if later.only == "" do never = true
	return p, name, sp.only, true, never
}

// How a look is called in a list or on a sheet: `veranda night: dusk`, with
// `  when=lamps_lit`, `  (as it opens)` for a light's plain look when its
// every line has a `when=`, and `  (never shown: a later line always holds)`.
look_label :: proc(b: ^Book, look: Room_Look) -> string {
	_, name, only, _, never := book_look(b, look)
	label := fmt.tprintf("%v %v: %v", look.room, ne.light_word(look.light), name if name != "" else "default")
	if only != "" do label = fmt.tprintf("%v  when=%v", label, only)
	if look.line == 0 {
		if sc := book_room(b, look.room); sc != nil {
			if lines, _ := ne.room_palette_lines(sc, look.light); len(lines) > 0 do label = fmt.tprintf("%v  (as it opens)", label)
		}
	}
	if never do label = fmt.tprintf("%v  (never shown: a later line always holds)", label)
	return label
}

// A look as a choice's key: `<room> <light>`, or `<room> <light> <line>`.
look_key :: proc(look: Room_Look, allocator := context.temp_allocator) -> string {
	if look.line == 0 do return fmt.aprintf("%v %v", look.room, ne.light_word(look.light), allocator = allocator)
	return fmt.aprintf("%v %v %v", look.room, ne.light_word(look.light), look.line, allocator = allocator)
}

// The other way: a key a person typed (`--seen "veranda night"`).
look_of_key :: proc(key: string) -> (look: Room_Look, ok: bool) {
	words := strings.fields(key, context.temp_allocator)
	if len(words) < 2 || len(words) > 3 do return
	l, known := ne.light_from_word(words[1])
	if !known do return
	look = {room = words[0], light = l}
	if len(words) == 3 {
		n := ui.to_int(words[2], -1)
		if n < 1 do return
		look.line = n
	}
	return look, true
}

// A room as it opens in a light, as the listed look it is: the light's last
// line with no `when=` (ne.room_palette takes it), so stepping on from it
// goes on down the list. A light with no plain line stays as it opens.
@(private = "file")
look_as_listed :: proc(b: ^Book, look: Room_Look) -> Room_Look {
	if look.line != 0 do return look
	sc := book_room(b, look.room)
	if sc == nil do return look
	lines, _ := ne.room_palette_lines(sc, look.light)
	out := look
	for sp, i in lines do if sp.only == "" do out.line = i + 1
	return out
}

// Everything to choose from, in the chooser's order: the game's default; the
// picture's own palette, if it names one; the rooms a character visits, each
// light and line; every other room the same; each palette of the game alone;
// then the drafts, the `.palette` files beside the picture that are not the
// game's.
@(private = "file")
seen_choices :: proc(s: ^Seen) {
	b := s.book
	add :: proc(s: ^Seen, key, label, note: string) {
		append(&s.choices, ui.Choice{key = strings.clone(key), label = strings.clone(label), note = strings.clone(note)})
	}
	add(s, "default", "the game's default", "default")
	if s.own != "" do add(s, fmt.tprintf("palette %v", s.own), fmt.tprintf("its own: %v", s.own), "its palette line")
	visited := book_rooms_of(b, s.visits)
	rooms := make([dynamic]string, context.temp_allocator)
	append(&rooms, ..visited)
	outer: for &sc in b.world.scenes {
		for v in visited do if v == sc.name do continue outer
		append(&rooms, sc.name)
	}
	for room, ri in rooms {
		for look in book_looks(b, room) {
			note := fmt.tprintf("%v visits", s.visits) if ri < len(visited) else ""
			add(s, look_key(look), look_label(b, look), note)
		}
	}
	for name in b.names do add(s, fmt.tprintf("palette %v", name), fmt.tprintf("palette %v", name), "a file")
	for draft in drafts_beside(s) {
		// Its key is the path from the working folder, so no home folder is
		// shown; a draft outside the working folder keeps the path it has.
		at := shown_path(path_from_here(draft))
		if strings.has_prefix(at, ".../") do at = draft
		add(s, fmt.tprintf("palette %v", at), fmt.tprintf("palette %v", ui.file_of(draft)), "a draft")
	}
}

// The `.palette` files in the picture's own folder, when that folder is not
// inside the game's assets: drafts, by their paths as the picture's was given.
@(private = "file")
drafts_beside :: proc(s: ^Seen) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if s.book.root != "" && strings.has_prefix(path_from_here(s.dir), s.book.root) do return out[:]
	files := make([dynamic]ui.Entry, context.temp_allocator)
	defer ui.entries_destroy(&files)
	ui.list_tree(&files, s.dir if s.dir != "" else ".", {".palette"}, limit = 1000, depth = 1)
	for f in files do append(&out, strings.clone(f.path, context.temp_allocator))
	slice.sort(out[:])
	return out[:]
}

// The draft beside the picture called `name` (`<name>.palette`), "" for none.
@(private = "file")
draft_named :: proc(s: ^Seen, name: string) -> string {
	for d in drafts_beside(s) do if ne.asset_name(ui.file_of(d)) == name do return d
	return ""
}

// Whether the picture's own palette, if it names one, is one the game has or
// a draft beside it. A picture whose own palette is found nowhere would be
// shown in the default with only its label to say so.
seen_own_found :: proc(s: ^Seen) -> bool {
	if !s.loaded || s.own == "" do return true
	if _, found := ne.palette_named(&s.book.assets, s.own); found do return true
	return draft_named(s, s.own) != ""
}

// What a choice shows, by its key, without choosing it: the palette, what to
// call it (the palette first, then where it is from), and the key as the
// list has it. False for a key that names nothing.
seen_resolve :: proc(s: ^Seen, key: string) -> (p: ne.Palette, label: string, listed: string, ok: bool) {
	if !s.loaded do return
	b := s.book
	listed = key
	switch {
	case key == "":
		if s.own != "" {
			found: bool
			p, found = ne.palette_named(&b.assets, s.own)
			label = fmt.tprintf("%v  (its own)", s.own)
			if !found {
				// Drawn together in one review folder: the palette is a draft beside it.
				if draft := draft_named(s, s.own); draft != "" {
					if q, _, read := read_palette_file(draft, b.slots); read {
						return q, fmt.tprintf("%v  (its own, a draft beside it)", s.own), key, true
					}
				}
				label = fmt.tprintf("%v (no file: the default)", s.own)
			}
		} else {
			name: string
			p, name = ne.palette_default(&b.assets)
			label = fmt.tprintf("%v  (the game's default)", name) if name != "" else "the card's own  (built in)"
		}
	case key == "default":
		name: string
		p, name = ne.palette_default(&b.assets)
		label = fmt.tprintf("%v  (the game's default)", name) if name != "" else "the card's own  (built in)"
	case strings.has_prefix(key, "host "):
		// A host's own palette (Host.palette) in a light, found as the game
		// finds it (ne.palette_lit): `<palette>.<light>`, the light it
		// borrows from, then `<palette>`, with the light's kept colours set
		// in. The light is day's if none is said.
		words := strings.fields(key[len("host "):], context.temp_allocator)
		if len(words) < 1 || len(words) > 2 do return {}, "", "", false
		l := ne.Light.Day
		if len(words) == 2 {
			read: bool
			l, read = ne.light_from_word(words[1])
			if !read do return {}, "", "", false
		}
		name: string
		found: bool
		p, name, found = ne.palette_lit(&b.assets, words[0], l)
		if !found do return {}, "", "", false
		ne.palette_set_kept(&p, b.assets.limits, l) // the light's kept colours, as the game shows it (host_palette)
		label = fmt.tprintf("%v  (host %v at %v)", name, words[0], ne.light_word(l))
	case strings.has_prefix(key, "palette "):
		word := strings.trim_space(key[len("palette "):])
		if names_a_file(word) {
			read: bool
			p, _, read = read_palette_file(word, b.slots)
			if !read do return {}, "", "", false
			label = fmt.tprintf("%v  (a file: %v)", ne.asset_name(ui.file_of(word)), shown_path(path_from_here(word)))
		} else {
			found: bool
			p, found = ne.palette_named(&b.assets, word)
			label = word
			if !found {
				draft := draft_named(s, word)
				if draft == "" do return {}, "", "", false
				read: bool
				p, _, read = read_palette_file(draft, b.slots)
				if !read do return {}, "", "", false
				label = fmt.tprintf("%v  (a draft beside it)", word)
			}
		}
	case:
		look, read := look_of_key(key)
		if !read do return {}, "", "", false
		look = look_as_listed(b, look)
		name, only: string
		never, good: bool
		p, name, only, good, never = book_look(b, look)
		if !good do return {}, "", "", false
		from := fmt.tprintf("%v %v", look.room, ne.light_word(look.light))
		if only != "" do from = fmt.tprintf("%v, when=%v", from, only)
		if look.line == 0 {
			if sc := book_room(b, look.room); sc != nil {
				if lines, _ := ne.room_palette_lines(sc, look.light); len(lines) > 0 do from = fmt.tprintf("%v, as it opens", from)
			}
		}
		if never do from = fmt.tprintf("%v, never shown", from)
		label = fmt.tprintf("%v  (%v)", name if name != "" else "default", from)
		if s.person && look.light != .Day do label = fmt.tprintf("%v; people's tint not applied", label)
		listed = look_key(look)
	}
	return p, label, listed, true
}

// Sees the picture through a choice, by its key: "default", `palette
// <name>`, `palette <file.palette>`, `<room> <light> [line]`, or "" for where
// it starts (its own, else the default). False, and nothing changed, for a
// key that names nothing.
seen_pick :: proc(s: ^Seen, key: string) -> bool {
	p, label, listed, ok := seen_resolve(s, key)
	if !ok do return false
	s.palette = p
	ui.reset_string(&s.key, listed)
	ui.reset_string(&s.label, label)
	return true
}

// The next choice after the current one, round the list: a quick way to step
// a character through the rooms it visits.
seen_next :: proc(s: ^Seen) {
	if !s.loaded || len(s.choices) == 0 do return
	at := -1
	for c, i in s.choices do if c.key == s.key do at = i
	seen_pick(s, s.choices[(at + 1) % len(s.choices)].key)
}

seen_ask :: proc(s: ^Seen) {
	if !s.loaded do return
	ui.choose_open(&s.chooser, "seen", "See the picture through", s.choices[:], s.key, seen_detail, s)
}

// The chooser's right pane: the choice's slots (the game's), each with its
// number and the EGA colour it shows.
@(private = "file")
seen_detail :: proc(ctx: rawptr, key: string, area: rl.Rectangle) {
	s := (^Seen)(ctx)
	p, label, _, ok := seen_resolve(s, key)
	if !ok {
		ui.label(i32(area.x), i32(area.y), "names nothing the game has", ui.DIM, ui.SMALL)
		return
	}
	ui.label(i32(area.x), i32(area.y), ui.ellipsize(label, area.width, ui.SMALL), ui.INK, ui.SMALL)
	shown := ne.palette_colours(p)
	// Four a row for sixteen; eight for the game's 32 or 64.
	slots := s.book.slots if s.book != nil else ne.PALETTE_SLOTS
	cols := 4 if slots <= 16 else 8
	cell := min((area.width - 12) / f32(cols), 64)
	for i in 0 ..< slots {
		x := area.x + f32(i % cols) * (cell + 4)
		y := area.y + 24 + f32(i / cols) * (cell + 4)
		rl.DrawRectangleRec({x, y, cell, cell}, shown[i])
		rl.DrawRectangleLinesEx({x, y, cell, cell}, 1, {70, 70, 82, 255})
		lum := int(shown[i].r) * 3 + int(shown[i].g) * 6 + int(shown[i].b)
		ink := rl.Color{0, 0, 0, 255} if lum > 1300 else rl.Color{235, 235, 240, 255}
		ui.label(i32(x) + 4, i32(y) + 3, fmt.tprintf("%v", i), ink, ui.SMALL)
		if cell >= 40 do ui.label(i32(x) + 4, i32(y + cell) - 16, fmt.tprintf("ega %v", p[i]), ink, ui.SMALL)
	}
}

// The chooser, while it is up: true while it takes the window.
seen_step :: proc(s: ^Seen, status: ^ui.Status) -> bool {
	if !s.loaded || !ui.choose_active(&s.chooser) do return false
	if a := ui.choose_step(&s.chooser, status); a.done && a.key != "" {
		if seen_pick(s, a.key) do ui.say(status, "seen through %v", s.label)
	}
	return true
}

// --- In an editor ---
//
// Every painting editor opens the picture's game with seen_open, steps the
// chooser first thing in its frame (seen_step), takes the keys
// (canvas_seen_keys) and draws the button in its top bar (canvas_seen_bar).

// `--seen <choice>` on the command line: what the first picture opened is
// seen through. seen_failed is set when it names nothing, or when the
// picture's game has a `game.limits` that does not read, and nart stops.
seen_start: string
seen_failed: bool
// `--shot`: an agent's look, where a picture that cannot be shown right fails
// (seen_failed) rather than being shot with slots in black. Set by nart.
seen_shot: bool

// Opens the game around `path` for the canvas, and takes `--seen` if given.
canvas_seen_open :: proc(c: ^Canvas, path: string, own := "", visits := "") {
	seen_open(&c.seen, path, own, visits)
	if c.seen.book != nil && c.seen.book.problem != "" {
		fmt.eprintfln("nart: %v", c.seen.book.problem)
		seen_failed = true
	} else if text, read := ne.read_data_file(path); read {
		// A legend past the game's slots would show black: said as png says
		// it, and a --shot fails. Opened by hand, it opens, to be mended.
		l := c.seen.book.assets.limits if c.seen.book != nil else ne.Limits{}
		kind := ne.Picture_Kind.Character if strings.has_suffix(path, ".char") else .Sprite
		if past := ne.legend_past_limit(text, kind, l); past != "" {
			fmt.eprintfln("nart: %v: %v", path, past)
			if hint := no_limits_hint(l); hint != "" do fmt.eprintfln("nart: %v", hint)
			if seen_shot do seen_failed = true
		}
	}
	if seen_start == "" do return
	if !seen_pick(&c.seen, seen_start) {
		fmt.eprintfln("nart: --seen %q: no such palette, palette file, or room and light, for %v", seen_start, path)
		seen_failed = true
	}
	seen_start = ""
}

// V asks what to see the picture through; shift+V steps to the next choice
// (a character's rooms come first, so this walks it through them).
canvas_seen_keys :: proc(c: ^Canvas, status: ^ui.Status) {
	if !ui.key_pressed(.V) || ui.ctrl_down() do return
	if ui.shift_down() {
		seen_next(&c.seen)
		ui.say(status, "seen through %v", c.seen.label)
	} else {
		seen_ask(&c.seen)
	}
}

// The width the top bar's button takes, at the right of the bar's left part.
SEEN_W :: f32(220)

// The keys, for the editors' footers.
SEEN_KEYS :: "V seen  shift+V next"

// The button in the top bar, ending at `right`: what the picture is seen
// through, its palette first. Clicking it asks.
// It takes what the bar has free, from `left` (where the bar's own words
// end; 0 for none to spare), so a `when=` and the tint note are not cut off;
// never less than SEEN_W.
canvas_seen_bar :: proc(c: ^Canvas, right: f32, left: f32 = 0) {
	if !c.seen.loaded || right < SEEN_W + 200 do return
	full := fmt.tprintf("seen: %v", c.seen.label)
	w := SEEN_W
	if left > 0 do w = max(SEEN_W, min(f32(ui.measure(full, ui.SMALL)) + 16, right - 16 - left))
	r := rl.Rectangle{right - w - 8, 8, w, 24}
	text := ui.ellipsize(full, r.width - 12, ui.SMALL)
	if ui.button(r, text, seen_chosen(&c.seen)) do seen_ask(&c.seen)
}
