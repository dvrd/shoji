package shoji

import "base:intrinsics"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import objc "core:sys/darwin/Foundation"
import "core:time"
import ipc "ipc"

// Return only top-level windows that can be restored through Accessibility.
// A minimized window is usually ordered out and absent from the layout tree.
Minimized_Window :: struct {
	id:         u32,
	pid:        i32,
	generation: u64,
	app, title: string,
}

minimized_candidate :: proc(w: ^Window) -> bool {
	return(
		w != nil &&
		w.minimized &&
		!w.scratchpad_hidden &&
		!w.server_held &&
		w.role == "AXWindow" &&
		(w.root_window.? or_else true) \
	)
}

minimized_windows :: proc(m: ^Manager) -> []Minimized_Window {
	rows := make([dynamic]Minimized_Window, 0, 8, context.temp_allocator)
	for _, w in m.windows {
		if minimized_candidate(w) {
			append(&rows, Minimized_Window{w.id, w.pid, w.generation, w.app, w.title})
		}
	}
	sort_menu_rows(rows[:])
	return rows[:]
}

sort_menu_rows :: proc(rows: []Minimized_Window) {
	if len(rows) < 2 {
		return
	}
	pool := pool_push(); defer pool_pop(pool)
	// Prepare the native sort keys once, using the same text the menu displays.
	Entry :: struct {
		row:        Minimized_Window,
		app, title: ^objc.String,
	}
	entries := make([]Entry, len(rows), context.temp_allocator)
	for row, i in rows {
		app, title := menu_label_parts(row)
		entries[i] = {row, menu_text(app), menu_text(title)}
	}
	slice.sort_by(entries, proc(a, b: Entry) -> bool {
		app := intrinsics.objc_send(objc.Integer, a.app, "localizedCaseInsensitiveCompare:", b.app)
		if app != 0 {
			return app < 0
		}
		title := intrinsics.objc_send(objc.Integer, a.title, "localizedStandardCompare:", b.title)
		if title != 0 {
			return title < 0
		}
		return a.row.id < b.row.id
	})
	for entry, i in entries {rows[i] = entry.row}
}

menu_label_parts :: proc(row: Minimized_Window) -> (string, string) {
	app, title := strings.trim_space(row.app), strings.trim_space(row.title)
	if app == "" {
		app = "Window"
	}
	return app, title == app ? "" : title
}

menu_label :: proc(row: Minimized_Window) -> string {
	app, title := menu_label_parts(row)
	if title == "" {
		return app
	}
	return fmt.tprintf("%s — %s", app, title)
}

menu_short_label :: proc(label: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	count := 0
	for ch in label {
		if count == 56 {
			strings.write_string(&b, "…")
			break
		}
		strings.write_rune(&b, ch < ' ' ? ' ' : ch)
		count += 1
	}
	return strings.to_string(b)
}

// The CLI process owns one native menu. No nested AppKit loop or wait for
// input runs on the daemon's event thread.
@(private = "file")
menu_choice: int
@(private = "file")
menu_target_class: objc.Class

@(private = "file")
menu_select :: proc "c" (_: ^objc.Object, _: objc.SEL, item: ^objc.MenuItem) {
	context = runtime.default_context()
	menu_choice = intrinsics.objc_send(int, item, "tag")
}

menu_text :: proc(s: string) -> ^objc.String {
	return intrinsics.objc_send(
		^objc.String,
		objc.String,
		"stringWithUTF8String:",
		strings.clone_to_cstring(s, context.temp_allocator),
	)
}

// A keyboard shortcut has no view to anchor to. Center it on the display
// containing the pointer, in AppKit coordinates (origin at bottom left).
menu_display :: proc() -> objc.Rect {
	cursor := objc.Event_mouseLocation()
	screens := objc.Screen_screens()
	for i in 0 ..< objc.Array_count(screens) {
		screen := objc.Array_objectAs(screens, i, ^objc.Screen)
		r := objc.Screen_frame(screen)
		if cursor.x >= objc.MinX(r) &&
		   cursor.x < objc.MaxX(r) &&
		   cursor.y >= objc.MinY(r) &&
		   cursor.y < objc.MaxY(r) {
			return objc.Screen_visibleFrame(screen)
		}
	}
	return objc.Screen_visibleFrame(objc.Screen_mainScreen())
}

menu_origin :: proc(display: objc.Rect, size: objc.Size) -> objc.Point {
	return {
		objc.MidX(display) - min(size.width, display.size.width) * 0.5,
		objc.MidY(display) + min(size.height, display.size.height) * 0.5,
	}
}

@(objc_class = "NSTextField")
Menu_Label :: struct {
	using _: objc.View,
}
@(objc_class = "NSFont")
Menu_Font :: struct {
	using _: objc.Object,
}

// An empty menu has no selectable action. A passive panel can explain why
// without taking keyboard focus or requiring a click to get back to work.
menu_empty_panel :: proc(display: objc.Rect) -> ^objc.Window {
	size := objc.Size{304, 86}
	top := menu_origin(display, size)
	panel := objc.Window_initWithContentRect(
		intrinsics.objc_send(^objc.Window, objc.Panel, "alloc"),
		{{top.x, top.y - size.height}, size},
		{.Titled, .FullSizeContentView, .NonactivatingPanel},
		.Buffered,
		false,
	)
	if panel == nil {
		return nil
	}
	objc.Window_setReleasedWhenClosed(panel, false)
	objc.Window_setTitleVisibility(panel, .Hidden)
	objc.Window_setTitlebarAppearsTransparent(panel, true)
	objc.Window_setLevel(panel, .PopUpMenu)
	objc.Window_setCollectionBehavior(
		panel,
		{.CanJoinAllSpaces, .FullScreenAuxiliary, .Transient, .IgnoresCycle},
	)
	intrinsics.objc_send(nil, panel, "setHidesOnDeactivate:", bool(false))
	intrinsics.objc_send(nil, panel, "setIgnoresMouseEvents:", bool(true))
	for text, i in ([2]string{"No minimized windows", "Press ⌘M to minimize a window."}) {
		label := intrinsics.objc_send(^objc.View, Menu_Label, "labelWithString:", menu_text(text))
		font :=
			i == 0 \
				? intrinsics.objc_send(^objc.Object, Menu_Font, "boldSystemFontOfSize:", f64(16)) \
				: intrinsics.objc_send(^objc.Object, Menu_Font, "systemFontOfSize:", f64(13))
		intrinsics.objc_send(nil, label, "setFont:", font)
		intrinsics.objc_send(nil, label, "setAlignment:", objc.Integer(1))
		frame := objc.Rect{{12, i == 0 ? 45 : 20}, {size.width - 24, 22}}
		intrinsics.objc_send(nil, label, "setFrame:", frame)
		objc.View_addSubview(objc.Window_contentView(panel), label)
	}
	intrinsics.objc_send(nil, panel, "orderFrontRegardless")
	intrinsics.objc_send(nil, panel, "display")
	return panel
}

menu_present :: proc(app: ^objc.Application, menu: ^objc.Menu) {
	objc.Menu_setMinimumWidth(menu, 320)
	objc.Menu_update(menu)
	size := objc.Menu_size(menu)
	where_ := menu_origin(menu_display(), size)
	// AppKit positions the highlighted row at the supplied point. Allow
	// one row above it for the section header to keep the menu centered.
	where_.y -= size.height / objc.Float(objc.Menu_numberOfItems(menu))
	first := objc.Menu_itemAtIndex(menu, 1)
	objc.Application_activateIgnoringOtherApps(app, true)
	objc.Application_updateWindows(app)
	objc.Menu_popUpMenuPositioningItem(menu, first, where_, nil)
}

@(private = "file")
menu_set_icon :: proc(item: ^objc.MenuItem, pid: i32) {
	icon: ^objc.Image
	if pid > 0 {
		app := intrinsics.objc_send(
			^objc.Object,
			Running_Application,
			"runningApplicationWithProcessIdentifier:",
			pid,
		)
		icon = intrinsics.objc_send(^objc.Image, app, "icon")
		if icon == nil {
			bundle := intrinsics.objc_send(^objc.Object, app, "bundleURL")
			if path := intrinsics.objc_send(^objc.String, bundle, "path"); path != nil {
				icon = intrinsics.objc_send(^objc.Image, workspace(), "iconForFile:", path)
			}
		}
	}
	if icon == nil {
		icon = intrinsics.objc_send(
			^objc.Image,
			objc.Image,
			"imageWithSystemSymbolName:accessibilityDescription:",
			menu_text("macwindow"),
			menu_text("Window"),
		)
	}
	// Resize a private copy because AppKit shares application icons.
	image := intrinsics.objc_send(^objc.Image, icon, "copy")
	defer intrinsics.objc_send(nil, image, "release")
	intrinsics.objc_send(nil, image, "setSize:", objc.Size{20, 20})
	intrinsics.objc_send(nil, item, "setImage:", image)

	// macOS 27 can hide images when the menu item uses automatic visibility.
	if objc.respondsToSelector(item, objc.sel_registerName("setPreferredImageVisibility:")) {
		NSMenuItemImageVisibilityVisible :: objc.Integer(1)
		intrinsics.objc_send(
			nil,
			item,
			"setPreferredImageVisibility:",
			NSMenuItemImageVisibilityVisible,
		)
	}
}

menu_popup :: proc(
	rows: []Minimized_Window,
	present: proc(app: ^objc.Application, menu: ^objc.Menu) = menu_present,
) -> (
	index: int,
	err: string,
) {
	pool := pool_push(); defer pool_pop(pool)
	app := objc.Application_sharedApplication()
	objc.Application_setActivationPolicy(app, .Accessory)
	objc.Application_finishLaunching(app)
	if len(rows) == 0 {
		panel := menu_empty_panel(menu_display())
		if panel == nil {
			return -1, "could not display the empty window list"
		}
		defer intrinsics.objc_send(nil, panel, "release")
		defer objc.Window_orderOut(panel, nil)
		start := time.tick_now()
		for time.tick_since(start) < 1800 * time.Millisecond {
			CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false)
		}
		return -1, ""
	}
	action := objc.sel_registerName("restoreWindow:")
	if menu_target_class == nil {
		class := objc.objc_allocateClassPair(
			objc.objc_lookUpClass("NSObject"),
			"ShojiMenuTarget",
			0,
		)
		if class == nil ||
		   !objc.class_addMethod(class, action, cast(objc.IMP)menu_select, "v@:@") {
			return -1, "could not create the window menu"
		}
		objc.objc_registerClassPair(class)
		menu_target_class = class
	}
	target := intrinsics.objc_send(^objc.Object, (^objc.Object)(menu_target_class), "new")
	defer intrinsics.objc_send(nil, target, "release")
	menu := intrinsics.objc_send(^objc.Menu, objc.Menu, "new")
	defer intrinsics.objc_send(nil, menu, "release")
	objc.Menu_setAutoenablesItems(menu, false)
	empty := menu_text("")
	header := intrinsics.objc_send(
		^objc.MenuItem,
		objc.MenuItem,
		"sectionHeaderWithTitle:",
		menu_text("Minimized Windows"),
	)
	objc.Menu_addItem(menu, header)
	labels := make([]string, len(rows), context.temp_allocator)
	counts := make(map[string]int, context.temp_allocator)
	for row, i in rows {
		labels[i] = menu_short_label(menu_label(row))
		counts[labels[i]] += 1
	}
	for row, i in rows {
		label := labels[i]
		if counts[label] > 1 {
			label = fmt.tprintf("%s  ·  #%d", label, row.id)
		}
		item := objc.Menu_addItemWithTitle(menu, menu_text(label), action, empty)
		objc.MenuItem_setTag(item, objc.Integer(i))
		objc.MenuItem_setTarget(item, target)
		if full := menu_label(row); full != label {
			objc.MenuItem_setToolTip(item, menu_text(full))
		}
		menu_set_icon(item, row.pid)
	}
	menu_choice = -1
	present(app, menu)
	return menu_choice, ""
}

Menu_Request :: proc(args: []string) -> Response

menu_request :: proc(args: []string) -> Response {
	out := strings.builder_make(context.temp_allocator)
	failed, err := ipc.client_exchange(args, &out)
	if err != "" {
		return failure(err)
	}
	return {strings.trim_space(strings.to_string(out)), failed}
}

// A running daemon may predate the menu command. That protocol has no
// generation, so recheck the PID, title and minimized state on selection.
MENU_FIELDS :: "id,pid,app,title,role,root-window,is-minimized,scratchpad"

legacy_menu_candidate :: proc(w: Window_JSON) -> bool {
	return w.is_minimized && w.root_window && w.role == "AXWindow" && w.scratchpad == ""
}

menu_rows :: proc(request: Menu_Request) -> (rows: []Minimized_Window, err: string) {
	reply := request({"query", "--minimized"})
	if reply.failed && reply.text == "unknown query '--minimized'" {
		reply = request({"query", "--windows", MENU_FIELDS})
		if reply.failed {
			return nil, reply.text
		}
		windows: []Window_JSON
		if json.unmarshal(
			   transmute([]u8)reply.text,
			   &windows,
			   allocator = context.temp_allocator,
		   ) !=
		   nil {
			return nil, "invalid window list"
		}
		items := make([dynamic]Minimized_Window, context.temp_allocator)
		for w in windows {
			if legacy_menu_candidate(w) {
				append(&items, Minimized_Window{w.id, w.pid, 0, w.app, w.title})
			}
		}
		rows = items[:]
	} else {
		if reply.failed {
			return nil, reply.text
		}
		if json.unmarshal(transmute([]u8)reply.text, &rows, allocator = context.temp_allocator) !=
		   nil {
			return nil, "invalid minimized window list"
		}
	}
	// A running daemon can predate the menu's display ordering.
	sort_menu_rows(rows)
	return rows, ""
}

menu_restore :: proc(row: Minimized_Window, request: Menu_Request) -> Response {
	id := fmt.tprintf("%d", row.id)
	if row.generation != 0 {
		return request({"window", id, "--restore", fmt.tprintf("%d", row.generation)})
	}
	reply := request({"query", "--windows", MENU_FIELDS, "--window", id})
	if reply.failed {
		return reply
	}
	w: Window_JSON
	if json.unmarshal(transmute([]u8)reply.text, &w, allocator = context.temp_allocator) != nil ||
	   !legacy_menu_candidate(w) ||
	   w.id != row.id ||
	   w.pid != row.pid ||
	   w.app != row.app ||
	   w.title != row.title {
		return failure("the selected window has changed")
	}
	return request({"window", id, "--deminimize", "--focus"})
}

menu_cli :: proc() -> int {
	rows, err := menu_rows(menu_request)
	if err != "" {
		fmt.eprintln("shoji:", err); return 1
	}
	index, popup_err := menu_popup(rows)
	if popup_err != "" {
		fmt.eprintln("shoji:", popup_err); return 1
	}
	if index < 0 || index >= len(rows) {
		return 0
	}
	if reply := menu_restore(rows[index], menu_request); reply.failed {
		fmt.eprintln("shoji:", reply.text); return 1
	}
	return 0
}
