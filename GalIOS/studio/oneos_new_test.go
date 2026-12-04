package main

import "testing"

// OneOS of December 2026 knows the S25 Ultra itself (SM-S938*:pa3q:SM8750): staged as it is.
func TestNewOneOSSupportsS25(t *testing.T) {
	s := []byte("P_MODEL=$(getprop ro.product.model)\n    case \"$P_MODEL:$P_DEVICE:$P_SOC\" in\n" +
		"        SM-S938*:pa3q:SM8750|SM-S936*:pa2q:SM8750|SM-S931*:pa1q:SM8750)\n            S25=1 ;;\n    esac\n")
	got, changed, err := adaptPhoneCheck(s)
	if err != nil || changed || string(got) != string(s) {
		t.Fatalf("changed=%v err=%v", changed, err)
	}
}

// Any phone check Studio does not know is staged unchanged (OneOS's own preflight decides), never an error.
func TestUnknownPhoneCheckPasses(t *testing.T) {
	s := []byte("case \"$(getprop ro.product.model)\" in SM-X*) ;; *) refuse no ;; esac\n")
	got, changed, err := adaptPhoneCheck(s)
	if err != nil || changed || string(got) != string(s) {
		t.Fatalf("changed=%v err=%v", changed, err)
	}
}
