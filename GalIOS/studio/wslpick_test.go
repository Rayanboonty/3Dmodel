package main

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestPickDistro(t *testing.T) {
	cases := []struct {
		list []string
		want string
		got  string
	}{
		{[]string{"Ubuntu-24.04", "Ubuntu"}, "Ubuntu-24.04", "Ubuntu-24.04"},
		{[]string{"Ubuntu"}, "Ubuntu-24.04", "Ubuntu"}, // the plain Ubuntu `wsl --install` gives
		{[]string{"docker-desktop", "Ubuntu-22.04"}, "Ubuntu-24.04", "Ubuntu-22.04"},
		{[]string{"Ubuntu-22.04", "Ubuntu"}, "Ubuntu-24.04", "Ubuntu"},
		{[]string{"docker-desktop", "Debian"}, "Ubuntu-24.04", ""},
		{nil, "Ubuntu-24.04", ""},
		{[]string{"ubuntu-24.04"}, "Ubuntu-24.04", "ubuntu-24.04"},
	}
	for _, c := range cases {
		if g := pickDistro(c.list, c.want); g != c.got {
			t.Errorf("pickDistro(%v, %q) = %q, want %q", c.list, c.want, g, c.got)
		}
	}
}

// A PC with WSL and a plain "Ubuntu" already installed: no install, no restart, and that Ubuntu is used.
func TestEnsureWSLUsesExistingUbuntu(t *testing.T) {
	dir := t.TempDir()
	fake := filepath.Join(dir, "wsl")
	os.WriteFile(fake, []byte(`#!/bin/sh
case "$1" in
  -l) if [ "$2" = -v ]; then printf '  NAME      STATE   VERSION\n* Ubuntu    Stopped 2\n'; else echo Ubuntu; fi ;;
  --status) exit 0 ;;
  -d) [ "$2" = Ubuntu ] || { echo "no distribution $2"; exit 1; }; shift 5; exec "$@" ;;
  *) exit 1 ;;
esac
`), 0o755)
	t.Setenv("STUDIO_WSL", fake)
	j := &JobCtx{NewHub()}
	s := Settings{Distro: "Ubuntu-24.04"}
	restart, err := ensureWSL(context.Background(), j, &s)
	if err != nil || restart {
		t.Fatalf("restart=%v err=%v", restart, err)
	}
	if s.Distro != "Ubuntu" {
		t.Fatalf("distro %q", s.Distro)
	}
	st := checkPC(context.Background(), Settings{Distro: "Ubuntu-24.04", OutDir: dir})
	if !st.DistroReady || st.Distro != "Ubuntu" {
		t.Fatalf("checkPC: %+v", st)
	}
}
