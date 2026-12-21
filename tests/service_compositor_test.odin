package tests

import "core:strings"
import "core:testing"
import health "../src/health"
import service "../src/service"

@(test)
service_compositor_flag_sets_the_plist_env :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	with, err_with := service.configuration("/bin/sh", "/tmp", compositor = true)
	testing.expect_value(t, err_with, "")
	testing.expect(t, strings.contains(with, "EnvironmentVariables"))
	testing.expect(t, strings.contains(with, "SHOJI_COMPOSITOR"))

	without, err_without := service.configuration("/bin/sh", "/tmp", compositor = false)
	testing.expect_value(t, err_without, "")
	testing.expect(t, !strings.contains(without, "SHOJI_COMPOSITOR"))
	testing.expect(t, strings.contains(without, "</array><key>RunAtLoad</key>"))
}

@(test)
service_status_renders_a_compositor_row :: proc(t: ^testing.T) {
	l := service.Launchd_Status{state = "running", pid = "42"}
	h := health.Health_JSON {
		compositor_enabled  = true,
		compositor          = "serving",
		compositor_failures = 0,
	}
	b := strings.builder_make(context.temp_allocator)
	service.status_render(&b, {color = false, home = ""}, l, h, "")
	out := strings.to_string(b)
	testing.expect(t, strings.contains(out, "comp"))
	testing.expect(t, strings.contains(out, "serving"))
}

@(test)
service_status_omits_compositor_row_when_disabled :: proc(t: ^testing.T) {
	l := service.Launchd_Status{state = "running", pid = "42"}
	h := health.Health_JSON{compositor_enabled = false, compositor = "off"}
	b := strings.builder_make(context.temp_allocator)
	service.status_render(&b, {color = false, home = ""}, l, h, "")
	testing.expect(t, !strings.contains(strings.to_string(b), "comp "))
}
