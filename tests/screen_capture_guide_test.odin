package tests

import mac "../src"
import "core:testing"

@(test)
screen_capture_guide_waits_for_an_answer_and_opens_settings_once :: proc(t: ^testing.T) {
	@(static) opened: int
	opened = 0
	open := proc() {opened += 1}
	alert := mac.Screen_Capture_Alert {
		notification = mac.cf_string("alert"),
	}
	mac.screen_capture_guide_tick(&alert, open)
	testing.expect(t, alert.notification != nil)
	testing.expect_value(t, opened, 0)
	alert.response = 0
	mac.screen_capture_guide_tick(&alert, open)
	testing.expect(t, alert.notification == nil)
	testing.expect_value(t, opened, 1)
	mac.screen_capture_guide_tick(&alert, open)
	testing.expect_value(t, opened, 1)
}

@(test)
screen_capture_guide_dismissal_leaves_settings_closed :: proc(t: ^testing.T) {
	@(static) opened: int
	opened = 0
	for response in ([]uint{1, 2, 3}) {
		alert := mac.Screen_Capture_Alert {
			notification = mac.cf_string("alert"),
			response     = response,
		}
		mac.screen_capture_guide_tick(&alert, proc() {opened += 1})
		testing.expect(t, alert.notification == nil)
	}
	testing.expect_value(t, opened, 0)
}
