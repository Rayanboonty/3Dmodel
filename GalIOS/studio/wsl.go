package main

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// The Ubuntu side of the build runs as root inside WSL: no password prompts, and the script's own steps
// (packages, tools, OneiOS's build) are the same ones a person would run by hand.

const (
	wslScript  = "/root/galios-build.sh"
	wslWork    = "/root/oneios-build"
	wslPidFile = "/root/.galios-build.pid"
	imageName  = "OneiOS_iOS27.0.1_24A446_iPhone18-2.tar.zst"
	// The iPhone18,2 device tree the build reads from your IPSW, beside the image: GalIOS's "iPhone screen features"
	// switch (always-on display, Dynamic Island) puts it in the stage. From Apple's firmware: it stays on your devices.
	identityName = "OneiOS_iPhone18-2_identity.adt"
)

// pushIdentity copies the iPhone identity beside the image to the phone's Download folder, where GalIOS's switch finds
// it. Nothing to do (and no error) when the build has not made one.
func pushIdentity(ctx context.Context, j *JobCtx, s Settings, serial string) {
	local := joinOut(s.OutDir, identityName)
	if !fileExists(local) {
		j.Log("no %s beside the image yet: iPhone screen features need the build to run once more", identityName)
		return
	}
	if err := pushFile(ctx, j, s, serial, local, "/sdcard/Download/"+identityName); err != nil {
		j.Log("could not copy %s to the phone: %v", identityName, err)
		return
	}
	j.Log("%s is in the phone's Download folder", identityName)
}

// identityInStage is where the runtime (GalIOS's 0013) reads the iPhone identity from.
const identityInStage = stageDir + "/galios-identity.adt"

// identityScript turns iPhone screen features on (copies the pushed identity into the stage after a size check: a
// device tree is tens to hundreds of KiB) or off (removes it). The same rules as the app's StageClient.setIphoneIdentity.
func identityScript(on bool) string {
	if !on {
		return "rm -f " + shq(identityInStage) + " && echo '@@OK off'"
	}
	src := shq("/sdcard/Download/" + identityName)
	dst := shq(identityInStage)
	return fmt.Sprintf(`[ -d %[1]s ] || { echo '@@FAILED OneiOS is not set up on this phone'; exit 4; }
[ -s %[2]s ] || { echo '@@FAILED %[4]s is not on the phone'; exit 4; }
n=$(wc -c < %[2]s | tr -d ' ')
[ "$n" -ge 16384 ] && [ "$n" -le 16777216 ] || { echo "@@FAILED that file is not an iPhone device tree ($n bytes)"; exit 4; }
cp %[2]s %[3]s.tmp && chmod 0600 %[3]s.tmp && mv -f %[3]s.tmp %[3]s && echo '@@OK on'`, shq(stageDir), src, dst, identityName)
}

// setIdentity runs identityScript as root and says what happened.
func setIdentity(ctx context.Context, s Settings, serial string, on bool) error {
	lines, code, err := rootRun(ctx, s, serial, identityScript(on))
	if err != nil {
		return err
	}
	for i := len(lines) - 1; i >= 0; i-- {
		l := strings.TrimSpace(lines[i])
		if strings.HasPrefix(l, "@@OK") {
			return nil
		}
		if strings.HasPrefix(l, "@@FAILED ") {
			return fmt.Errorf("%s", strings.TrimPrefix(l, "@@FAILED "))
		}
	}
	return fmt.Errorf("no answer from root (exit %d)", code)
}

// identityOnAfterPush is Do everything's last image step: iPhone screen features turned on with the identity just
// pushed (always-on display, Dynamic Island). Quietly skipped when the build made no identity.
func identityOnAfterPush(ctx context.Context, j *JobCtx, s Settings, serial string) {
	if !fileExists(joinOut(s.OutDir, identityName)) {
		return
	}
	if err := setIdentity(ctx, s, serial, true); err != nil {
		j.Log("iPhone screen features could not be turned on: %v (turn them on in GalaxyIOS, Setup, step 7)", err)
		return
	}
	j.Log("iPhone screen features are on from the next boot (the iPhone's OLED panel, always-on display, Dynamic Island). Turn them off in Studio or in GalaxyIOS, Setup, step 7, if iOS behaves worse.")
}

func wslExe() string {
	if p := os.Getenv("STUDIO_WSL"); p != "" {
		return p
	}
	return "wsl.exe"
}

type PCStatus struct {
	OS          string   `json:"os"`
	WSL         bool     `json:"wsl"`
	WSLMessage  string   `json:"wslMessage"`
	Distros     []string `json:"distros"`
	DistroReady bool     `json:"distroReady"`
	Distro      string   `json:"distro"` // the Ubuntu the build uses (one the user already had counts)
	FreeGB      int      `json:"freeGB"`
	MemGB       int      `json:"memGB"`
	WSLMemGB    int      `json:"wslMemGB"`
	GPUPack     string   `json:"gpuPack"` // the GPU pack (Metal plug-in) the image was built with
	CPUs        int      `json:"cpus"`
	BuildState  string   `json:"buildState"` // none, setup, partial, built
	DoneSteps   []string `json:"doneSteps"`
	ImageOnPC   string   `json:"imageOnPC"`
	ImageBytes  int64    `json:"imageBytes"`
	CheckedAt   int64    `json:"checkedAt"`
}

func wslList(ctx context.Context) ([]string, error) {
	lines, code, err := runLines(ctx, nil, wslExe(), "-l", "-q")
	if err != nil && code != 0 {
		return nil, err
	}
	var out []string
	for _, l := range lines {
		if l = strings.TrimSpace(strings.Trim(l, "\x00")); l != "" {
			out = append(out, l)
		}
	}
	return out, nil
}

// inWSL runs a bash command as root in the build's Ubuntu and returns its output lines.
func inWSL(ctx context.Context, distro, script string) ([]string, int, error) {
	return runLines(ctx, nil, wslExe(), "-d", distro, "-u", "root", "--", "bash", "-c", script)
}

func checkPC(ctx context.Context, s Settings) PCStatus {
	st := PCStatus{OS: runtime.GOOS + "/" + runtime.GOARCH, CheckedAt: time.Now().Unix(), BuildState: "none"}
	// Ubuntu's disk grows on the Windows drive, so that drive's free space is what counts (not Ubuntu's df).
	st.FreeGB = int(wslDiskFree() >> 30)
	st.MemGB = hostMemGB()
	imageFile, imageSize := "", int64(0)
	if fi, err := os.Stat(joinOut(s.OutDir, imageName)); err == nil && !fi.IsDir() {
		imageFile, imageSize = joinOut(s.OutDir, imageName), fi.Size()
		if imageSize > 1<<30 { // a finished image is about 11 GB; a smaller file is a copy cut short
			st.ImageOnPC, st.ImageBytes, st.BuildState = imageFile, imageSize, "built"
		}
	}
	ds, err := wslList(ctx)
	if err != nil {
		st.WSLMessage = "WSL is not installed (or not turned on). Use Install Ubuntu."
		return st
	}
	st.WSL, st.Distros = true, ds
	if d := pickDistro(ds, s.Distro); d != "" {
		s.Distro, st.Distro, st.DistroReady = d, d, true
	}
	if !st.DistroReady {
		st.WSLMessage = fmt.Sprintf("%s is not installed in WSL. Use Install Ubuntu.", s.Distro)
		return st
	}
	lines, _, _ := inWSL(ctx, s.Distro, `awk '/MemTotal/{print "mem " int($2/1048576+0.5)}' /proc/meminfo
echo "cpus $(nproc)"
for f in packages references kernel-sources fetch kernel-inputs kernel prelink image; do [ -f `+wslWork+`/.done-$f ] && echo "done $f"; done
[ -d `+wslWork+`/OneiOS/.git ] && echo "setup yes"
[ -f `+wslWork+`/.gpu-pack ] && echo "gpu $(cat `+wslWork+`/.gpu-pack)"`)
	for _, l := range lines {
		f := strings.Fields(l)
		if len(f) < 2 {
			continue
		}
		switch f[0] {
		case "mem":
			if n, _ := strconv.Atoi(f[1]); runtime.GOOS != "windows" || n > 0 {
				st.WSLMemGB = n
			}
		case "cpus":
			st.CPUs, _ = strconv.Atoi(f[1])
		case "done":
			st.DoneSteps = append(st.DoneSteps, f[1])
		case "setup":
			st.BuildState = "setup"
		case "gpu":
			st.GPUPack = f[1]
		}
	}
	for _, d := range st.DoneSteps {
		if d == "image" && imageFile != "" { // the build says it finished and copied it
			st.ImageOnPC, st.ImageBytes, st.BuildState = imageFile, imageSize, "built"
		}
		if st.BuildState == "built" {
			break
		}
		if d == "fetch" || d == "kernel" || d == "kernel-inputs" || d == "prelink" {
			st.BuildState = "partial"
		}
	}
	return st
}

func joinOut(dir, name string) string {
	if strings.Contains(dir, `\`) {
		return strings.TrimRight(dir, `\`) + `\` + name
	}
	return strings.TrimRight(dir, "/") + "/" + name
}

var drivePath = regexp.MustCompile(`^([A-Za-z]):[\\/](.*)$`)

// toWSLPath turns C:\Users\x\Downloads into /mnt/c/Users/x/Downloads (WSL's default mount); other paths pass.
func toWSLPath(p string) string {
	if m := drivePath.FindStringSubmatch(p); m != nil {
		return "/mnt/" + strings.ToLower(m[1]) + "/" + strings.ReplaceAll(m[2], `\`, "/")
	}
	return p
}

// pickDistro chooses the Ubuntu to build in from WSL's list: the one in Settings when it is there, else an Ubuntu the
// user already has (a plain "Ubuntu" from `wsl --install` is just as good), newest first. "" when there is none.
func pickDistro(ds []string, want string) string {
	for _, d := range ds {
		if strings.EqualFold(d, want) {
			return d
		}
	}
	best, bestRank := "", 0
	for _, d := range ds {
		l := strings.ToLower(d)
		rank := 0
		switch {
		case l == "ubuntu-24.04":
			rank = 50
		case l == "ubuntu":
			rank = 40
		case strings.HasPrefix(l, "ubuntu-2") && l > "ubuntu-24.04":
			rank = 45
		case l == "ubuntu-22.04":
			rank = 30
		case strings.HasPrefix(l, "ubuntu") && !strings.Contains(l, "preview"):
			rank = 10
		}
		if rank > bestRank {
			best, bestRank = d, rank
		}
	}
	return best
}

// orderedDistros lists the Ubuntus in ds, best first (see pickDistro).
func orderedDistros(ds []string, want string) []string {
	var out []string
	rest := append([]string(nil), ds...)
	for {
		d := pickDistro(rest, want)
		if d == "" {
			return out
		}
		out = append(out, d)
		for i, x := range rest {
			if x == d {
				rest = append(rest[:i], rest[i+1:]...)
				break
			}
		}
	}
}

// diskGone is true for WSL's "the distro's virtual disk file does not exist" failure.
func diskGone(why string) bool {
	return strings.Contains(why, "MountDisk") && (strings.Contains(why, "ERROR_FILE_NOT_FOUND") || strings.Contains(why, "ERROR_PATH_NOT_FOUND"))
}

// wslOn is true when WSL itself is turned on in Windows (its features are enabled, nothing waits for a restart).
func wslOn(ctx context.Context) bool {
	_, code, err := runLines(ctx, nil, wslExe(), "--status")
	return err == nil && code == 0
}

// distroWorks runs a command as root in d; "" when it works, else what went wrong.
func distroWorks(ctx context.Context, d string) string {
	cctx, cancel := context.WithTimeout(ctx, 3*time.Minute) // the first start after Windows boots can be slow
	defer cancel()
	l, code, _ := inWSL(cctx, d, "echo galios-ok")
	if code == 0 && strings.Contains(strings.Join(l, " "), "galios-ok") {
		return ""
	}
	msg := strings.TrimSpace(strings.Join(l, " "))
	if msg == "" {
		msg = fmt.Sprintf("exit %d", code)
	}
	return msg
}

// wslVersion is the WSL version (1 or 2) WSL lists for d, 0 when unknown.
func wslVersion(ctx context.Context, d string) int {
	lines, _, _ := runLines(ctx, nil, wslExe(), "-l", "-v")
	for _, l := range lines {
		f := strings.Fields(strings.TrimPrefix(strings.TrimSpace(l), "*"))
		if len(f) >= 3 && strings.EqualFold(f[0], d) {
			n, _ := strconv.Atoi(f[len(f)-1])
			return n
		}
	}
	return 0
}

// ensureWSL makes sure WSL and an Ubuntu are installed and working, installing them only when needed. An Ubuntu the
// user already has is used (s.Distro is changed to it). Ubuntu is registered with root as its user, so there is no
// username or password to choose. restart is true only when Windows really must restart first: WSL itself was off
// and has just been turned on. When WSL was already on, nothing needs a restart, and a failure says what failed.
func ensureWSL(ctx context.Context, j *JobCtx, s *Settings) (restart bool, err error) {
	ready := func() (bool, string) {
		ds, err := wslList(ctx)
		if err != nil {
			return false, ""
		}
		lastWhy := ""
		for _, d := range orderedDistros(ds, s.Distro) {
			if v := wslVersion(ctx, d); v == 1 {
				j.Log("%s runs on WSL 1; moving it to WSL 2 (the build needs it; a few minutes, nothing is lost)", d)
				stream(ctx, nil, j.Line, wslExe(), "--set-version", d, "2")
			}
			why := distroWorks(ctx, d)
			if why == "" {
				if !strings.EqualFold(d, s.Distro) {
					j.Log("using the %s you already have", d)
					s.Distro = d
				}
				return true, ""
			}
			if diskGone(why) {
				// Windows still lists it, but its disk file was deleted: an empty leftover that can never start.
				// Removing the entry loses nothing (there is no disk) and lets it be installed again.
				j.Log("%s's disk is gone (%s): removing the leftover entry so it can be installed fresh", d, why)
				runLines(ctx, nil, wslExe(), "--unregister", d)
				continue
			}
			j.Log("%s does not start: %s", d, why)
			lastWhy = d + ": " + why
		}
		return false, lastWhy
	}
	if ok, _ := ready(); ok {
		return false, nil
	}
	if runtime.GOOS != "windows" {
		return false, fmt.Errorf("WSL is for Windows")
	}
	wasOn := wslOn(ctx)
	if !wasOn {
		// WSL is listed by Windows but its service may still be starting after a restart: give it a moment.
		for i := 0; i < 6 && !wasOn; i++ {
			select {
			case <-ctx.Done():
				return false, ctx.Err()
			case <-time.After(5 * time.Second):
			}
			wasOn = wslOn(ctx)
		}
		if ok, _ := ready(); ok {
			return false, nil
		}
	}
	want := s.Distro
	if want == "" || !strings.HasPrefix(strings.ToLower(want), "ubuntu") {
		want = "Ubuntu-24.04"
	}
	j.Step("Installing WSL and " + want + " (Windows asks for permission once)")
	j.Log("Windows downloads Ubuntu (about 500 MB). This window may look still for a few minutes.")
	ps := fmt.Sprintf(`$p = Start-Process wsl.exe -ArgumentList '--install','-d','%s','--no-launch','--web-download' -Verb RunAs -Wait -PassThru -WindowStyle Hidden; exit $p.ExitCode`, want)
	code, err := stream(ctx, nil, j.Line, "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", ps)
	if err != nil && code != 0 && code != 1 && code != 3010 {
		if strings.Contains(err.Error(), "canceled") || code == -1 {
			return false, fmt.Errorf("Windows' permission prompt was declined: press Do everything again and choose Yes")
		}
	}
	j.Log("wsl --install finished (exit %d)", code)
	s.Distro = want
	// An Ubuntu from the Store is registered by its own launcher; --root makes root its user (no questions).
	if ok, _ := ready(); !ok && wslOn(ctx) {
		launcher := strings.ToLower(strings.ReplaceAll(strings.ReplaceAll(want, "-", ""), ".", "")) + ".exe" // ubuntu2404.exe
		j.Log("registering %s", want)
		cctx, cancel := context.WithTimeout(ctx, 15*time.Minute)
		stream(cctx, nil, j.Line, launcher, "install", "--root")
		cancel()
	}
	ok, why := ready()
	if ok {
		return false, nil
	}
	if !wasOn {
		// WSL itself was just turned on: Windows must restart before Ubuntu can run.
		return true, nil
	}
	// WSL was on before: a restart would not help, so say what is wrong instead of asking for one.
	if why == "" {
		why = "WSL lists no Ubuntu after the install"
	}
	return false, fmt.Errorf("WSL is on but Ubuntu does not start (%s). Open Ubuntu once from the Start menu "+
		"(or run `wsl --update` in a terminal), then press Do everything again: no restart is needed", why)
}

// ensureWSL is ensureWSL that remembers the Ubuntu it chose, so the next steps and the next run use it.
func (a *App) ensureWSL(ctx context.Context, j *JobCtx, s *Settings) (bool, error) {
	before := s.Distro
	restart, err := ensureWSL(ctx, j, s)
	if s.Distro != before {
		cur := a.store.Get()
		cur.Distro = s.Distro
		a.store.Set(cur)
	}
	return restart, err
}

// ensureWSLConfig gives Ubuntu enough memory for the kernel build (only when the user has no .wslconfig yet).
func ensureWSLConfig(ctx context.Context, j *JobCtx) {
	if runtime.GOOS != "windows" {
		return
	}
	home, _ := os.UserHomeDir()
	p := filepath.Join(home, ".wslconfig")
	if fileExists(p) {
		return
	}
	ram := hostMemGB()
	mem := ram * 3 / 4
	if mem < 4 {
		mem = 4
	}
	text := fmt.Sprintf("# Written by GalaxyIOS Studio for the iOS image build: more memory and swap for Ubuntu.\r\n[wsl2]\r\nmemory=%dGB\r\nswap=16GB\r\n", mem)
	if os.WriteFile(p, []byte(text), 0o644) == nil {
		j.Log("gave Ubuntu %d GB of memory and 16 GB of swap (%s)", mem, p)
		runLines(ctx, nil, wslExe(), "--shutdown")
	}
}

func openTerminal(s Settings) error {
	if runtime.GOOS != "windows" {
		return fmt.Errorf("opening a terminal is for Windows")
	}
	c := exec.Command("cmd.exe", "/c", "start", "", wslExe(), "-d", s.Distro, "--cd", "~")
	return c.Start()
}

// putBuildScript writes Studio's copy of the build script into WSL.
func putBuildScript(ctx context.Context, s Settings, script []byte) error {
	_, code, err := runLines(ctx, bytes.NewReader(script), wslExe(), "-d", s.Distro, "-u", "root", "--",
		"bash", "-c", "cat > "+wslScript+".new && chmod 755 "+wslScript+".new && mv -f "+wslScript+".new "+wslScript)
	if err != nil || code != 0 {
		return fmt.Errorf("could not copy the build script into %s (exit %d): %v", s.Distro, code, err)
	}
	return nil
}

// buildImage runs the build in WSL: mode is "setup" (tools only), "ipsw" (from s.IPSW) or "download" (from Apple).
func buildImage(ctx context.Context, j *JobCtx, s Settings, mode string, script []byte) (string, error) {
	j.Step("Preparing " + s.Distro)
	stopBuild(ctx, s) // a build left running by an earlier Studio window: this one resumes it instead
	if err := putBuildScript(ctx, s, script); err != nil {
		return "", err
	}
	var arg string
	switch mode {
	case "setup":
		arg = "--setup-only"
	case "download":
		arg = "--download"
	default:
		if strings.TrimSpace(s.IPSW) == "" {
			return "", fmt.Errorf("choose your .ipsw first, or use Download from Apple")
		}
		arg = s.IPSW
	}
	env := []string{"GALIOS_WORK=" + wslWork, "GALIOS_OUT_DIR=" + toWSLPath(s.OutDir), "GALIOS_PROGRESS=/root/.galios-progress"}
	if s.GitHubToken != "" {
		env = append(env, "GITHUB_TOKEN="+s.GitHubToken)
	}
	// setsid: the build gets its own process group, whose id is written down so Stop can end all of it.
	// (quoted as one word, so folders with spaces or quotes in their names pass through intact)
	// setsid --wait: without it setsid may fork and return 0 at once, and the build's exit code is lost.
	inner := fmt.Sprintf("cd /root && rm -f /root/.galios-progress && setsid --wait bash -c %s & wait $!", shq(fmt.Sprintf("echo $$ > %s; exec env %s bash %s %s",
		wslPidFile, strings.Join(quoteAll(env), " "), wslScript, shq(arg))))
	steps := []string{}
	code, err := stream(ctx, nil, func(l string) {
		j.Line(l)
		if strings.HasPrefix(l, "==> ") {
			step := strings.TrimPrefix(l, "==> ")
			steps = append(steps, step)
			j.Progress(-1, "")
			jh := j.h
			jh.update(func(x *Job) { x.Step = step })
		}
	}, wslExe(), "-d", s.Distro, "-u", "root", "--", "bash", "-c", inner)
	if ctx.Err() != nil {
		stopBuild(context.Background(), s)
		return "", ctx.Err()
	}
	// The script writes "done" or "failed: <step>" to its progress file: that, not only the exit code, is the result.
	pl, _, _ := inWSL(context.Background(), s.Distro, "cat /root/.galios-progress 2>/dev/null")
	progress := strings.TrimSpace(strings.Join(pl, " "))
	if err != nil || code != 0 || progress != "done" {
		if strings.HasPrefix(progress, "failed") {
			return "", fmt.Errorf("the build stopped (%s). Press the button again to continue from that step; if it stops at the same place, send the Logs page", strings.TrimSpace(strings.TrimPrefix(progress, "failed:")))
		}
		return "", fmt.Errorf("the build stopped (exit %d). Press the button again to continue from the step that stopped", code)
	}
	if mode != "setup" && !fileExists(joinOut(s.OutDir, imageName)) {
		return "", fmt.Errorf("the build says it finished, but %s is not in %s", imageName, s.OutDir)
	}
	switch mode {
	case "setup":
		return "The build tools are ready.", nil
	default:
		return "Your iOS 27 image is built: " + joinOut(s.OutDir, imageName), nil
	}
}

func quoteAll(xs []string) []string {
	out := make([]string, len(xs))
	for i, x := range xs {
		out[i] = shq(x)
	}
	return out
}

// stopBuild ends the build's whole process group in WSL.
func stopBuild(ctx context.Context, s Settings) {
	_, _, _ = inWSL(ctx, s.Distro, fmt.Sprintf(`p=$(cat %[1]s 2>/dev/null); [ -n "$p" ] || exit 0
kill -TERM -"$p" 2>/dev/null; for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 -"$p" 2>/dev/null || break; sleep 1; done
kill -KILL -"$p" 2>/dev/null; rm -f %[1]s`, wslPidFile))
}

func verifyImage(ctx context.Context, j *JobCtx, s Settings) (string, error) {
	j.Step("Checking the image set (every file's SHA-256)")
	code, err := stream(ctx, nil, j.Line, wslExe(), "-d", s.Distro, "-u", "root", "--", "bash", "-c",
		"cd "+wslWork+"/OneiOS && scripts/image/verify.sh out/image/"+imageName)
	if err != nil || code != 0 {
		return "", fmt.Errorf("the check failed (exit %d)", code)
	}
	return "The image checks out.", nil
}

// cleanBuild removes the large intermediate files (the IPSW's decrypted parts and the image folder); the finished
// archive in the output folder is kept. The next build downloads or reads the IPSW again.
func cleanBuild(ctx context.Context, j *JobCtx, s Settings) (string, error) {
	j.Step("Removing the build's large files from " + s.Distro)
	lines, code, err := inWSL(ctx, s.Distro, `cd `+wslWork+` 2>/dev/null || exit 0
before=$(du -sk . 2>/dev/null | cut -f1)
rm -rf OneiOS/inputs OneiOS/out/image *.ipsw .done-fetch .done-image
after=$(du -sk . 2>/dev/null | cut -f1)
echo "freed $(( (before - after) / 1048576 )) GB"`)
	for _, l := range lines {
		j.Line(l)
	}
	if err != nil || code != 0 {
		return "", fmt.Errorf("could not clean (exit %d)", code)
	}
	return "Build files removed. Tools and the kernel are kept.", nil
}

func openFolder(p string) error {
	switch runtime.GOOS {
	case "windows":
		return exec.Command("explorer.exe", p).Start()
	case "darwin":
		return exec.Command("open", p).Start()
	default:
		return exec.Command("xdg-open", p).Start()
	}
}
