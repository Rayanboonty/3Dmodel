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

// Windows still lists an Ubuntu-24.04 whose ext4.vhdx was deleted: Studio removes that leftover and uses the
// working Ubuntu instead of failing.
func TestEnsureWSLRemovesDistroWithoutDisk(t *testing.T) {
	dir := t.TempDir()
	fake := filepath.Join(dir, "wsl")
	os.WriteFile(fake, []byte(`#!/bin/sh
L=`+dir+`/list; [ -f $L ] || printf 'Ubuntu-24.04\nUbuntu\n' > $L
case "$1" in
  -l) if [ "$2" = -v ]; then echo "  NAME STATE VERSION"; while read d; do echo "  $d Stopped 2"; done < $L; else cat $L; fi ;;
  --status) exit 0 ;;
  --unregister) grep -vx "$2" $L > $L.n; mv $L.n $L; echo "$2" >> `+dir+`/unregistered ;;
  -d) case "$2" in
        Ubuntu-24.04) echo "Failed to attach disk 'C:\\x\\ext4.vhdx' to WSL2: The system cannot find the file specified."
                      echo "Error code: Wsl/Service/CreateInstance/MountDisk/ERROR_FILE_NOT_FOUND"; exit 1 ;;
        Ubuntu) shift 5; exec "$@" ;;
      esac; exit 1 ;;
esac
`), 0o755)
	t.Setenv("STUDIO_WSL", fake)
	s := Settings{Distro: "Ubuntu-24.04"}
	restart, err := ensureWSL(context.Background(), &JobCtx{NewHub()}, &s)
	if err != nil || restart || s.Distro != "Ubuntu" {
		t.Fatalf("restart=%v err=%v distro=%q", restart, err, s.Distro)
	}
	if b, _ := os.ReadFile(filepath.Join(dir, "unregistered")); string(b) != "Ubuntu-24.04\n" {
		t.Fatalf("unregistered %q", b)
	}
}
