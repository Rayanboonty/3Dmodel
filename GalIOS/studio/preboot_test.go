package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// The pre-boot script through a plain sh: a stand-in settings command moves a stand-in backlight node; the stage's
// switch files become GalaxyIOS's block in config/xnuhost.conf, other lines kept.
func TestPreBootScript(t *testing.T) {
	root := t.TempDir()
	stage := filepath.Join(root, "stage")
	bin := filepath.Join(root, "bin")
	db := filepath.Join(root, "db")
	panel := filepath.Join(root, "panel0-backlight")
	for _, d := range []string{stage, bin, db, panel, filepath.Join(stage, "config")} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	write := func(p, text string) {
		t.Helper()
		if err := os.WriteFile(p, []byte(text), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	write(filepath.Join(panel, "max_brightness"), "12750\n")
	node := filepath.Join(panel, "brightness")
	write(node, "458\n")
	write(filepath.Join(db, "screen_brightness_mode"), "1\n")
	write(filepath.Join(db, "screen_brightness"), "80\n")
	write(filepath.Join(bin, "settings"), `#!/bin/sh
[ "$2" = system ] || exit 1
case "$1" in
get) cat "`+db+`/$3" ;;
put) echo "$4" > "`+db+`/$3"
     [ "$3" = screen_brightness ] && { [ "$4" = 255 ] && echo 2400 > "`+node+`" || echo 458 > "`+node+`"; } ;;
esac
`)
	write(filepath.Join(stage, "galios-bootargs"), "sheng-vsync=60\n")
	write(filepath.Join(stage, "galios-max"), "")
	write(filepath.Join(stage, "config", "xnuhost.conf"), "pen=auto\nboot-args-add=oneos-arg=2\n")

	run := func() string {
		cmd := exec.Command("sh", "-c", preBootScript(stage, []string{filepath.Join(root, "panel"), panel}))
		cmd.Env = append(os.Environ(), "PATH="+bin+":/usr/bin:/bin")
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("%v: %s", err, out)
		}
		return string(out)
	}
	out := run()
	if !strings.Contains(out, "brightness top: 2400 of 12750") || !strings.Contains(out, "@@OK preboot") {
		t.Fatalf("output: %s", out)
	}
	read := func(p string) string { b, _ := os.ReadFile(p); return string(b) }
	if got := strings.TrimSpace(read(filepath.Join(stage, "galios-bright-max"))); got != "2400" {
		t.Fatalf("galios-bright-max %q", got)
	}
	if read(filepath.Join(db, "screen_brightness")) != "80\n" || read(filepath.Join(db, "screen_brightness_mode")) != "1\n" {
		t.Fatal("One UI's brightness settings were not put back")
	}
	run()
	want := "pen=auto\nboot-args-add=oneos-arg=2\n# GalaxyIOS begin (GalaxyIOS writes this block; change its switches in the app)\n" +
		"boot-args-add=sheng-vsync=60 oneos-arg=2\nuclamp-rule=all\n# GalaxyIOS end\n"
	if got := read(filepath.Join(stage, "config", "xnuhost.conf")); got != want {
		t.Fatalf("config:\n%s\nwant:\n%s", got, want)
	}
}
