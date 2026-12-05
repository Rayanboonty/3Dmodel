package main

import "strings"

// preBootScript is what GalaxyIOS (Controller.boot: StageClient.measureBrightnessTop and syncConfig) does before a
// switch, for a switch Studio starts itself:
//
//  1. One UI's manual brightness top on this phone, measured while One UI runs (adaptive brightness off and the slider
//     at its top for a moment, the panel's node read, both put back), kept as galios-bright-max in the stage: a
//     runtime with GalIOS's brightness fix ends iOS's slider there (the S25 Ultra's node goes to 12750, its outdoor
//     high-brightness range, far above One UI's slider).
//  2. GalaxyIOS's block in the stage's config/xnuhost.conf, the user config a runtime from OneiOS main reads: the
//     tuning words (galios-bootargs) as boot-args-add= before the image's own additions, Maximum performance
//     (galios-max) as uclamp-rule=all, iPhone screen features (galios-identity.adt) as identity=. Lines outside the
//     block are kept.
//
// Neither stops the boot: the script always ends with @@OK. backlights are the panel's folders, in the bridge's order.
func preBootScript(stage string, backlights []string) string {
	var b strings.Builder
	b.WriteString("st=" + shq(stage) + "\n")
	b.WriteString("bls=\"" + strings.Join(backlights, " ") + "\"\n")
	b.WriteString(`[ -d "$st" ] || { echo '@@OK no stage'; exit 0; }
# 1. One UI's brightness top
n=""
for d in $bls; do [ -r "$d/brightness" ] && { n="$d/brightness"; break; }; done
if [ -n "$n" ]; then
    mode=$(settings get system screen_brightness_mode 2>/dev/null)
    level=$(settings get system screen_brightness 2>/dev/null)
    settings put system screen_brightness_mode 0 2>/dev/null
    settings put system screen_brightness 255 2>/dev/null
    top=0
    for i in 1 2 3 4 5 6 7 8 9 10; do
        sleep 0.3
        v=$(cat "$n" 2>/dev/null)
        case "$v" in ''|*[!0-9]*) ;; *) [ "$v" -gt "$top" ] && top=$v ;; esac
    done
    case "$level" in ''|null|*[!0-9]*) ;; *) settings put system screen_brightness "$level" 2>/dev/null ;; esac
    case "$mode" in 0|1) settings put system screen_brightness_mode "$mode" 2>/dev/null ;; esac
    max=$(cat "${n%/brightness}/max_brightness" 2>/dev/null)
    if [ "$top" -ge 16 ] 2>/dev/null && { [ -z "$max" ] || [ "$top" -le "$max" ]; }; then
        echo "$top" > "$st/galios-bright-max.tmp" && chmod 0600 "$st/galios-bright-max.tmp" && mv -f "$st/galios-bright-max.tmp" "$st/galios-bright-max"
        echo "brightness top: $top of ${max:-?}"
    else
        echo "brightness top: not measured (read $top)"
    fi
fi
# 2. GalaxyIOS's block in config/xnuhost.conf
c="$st/config/xnuhost.conf"
mkdir -p "$st/config" || { echo '@@OK no config folder'; exit 0; }
rest() { [ -f "$c" ] && sed '/^# GalaxyIOS begin/,/^# GalaxyIOS end/d' "$c"; true; }
words=$(cat "$st/galios-bootargs" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')
base=$(rest | sed -n 's/^boot-args-add=//p' | tail -n 1)
[ -n "$base" ] || base=$(cat "$st/image/xnuhost.conf" "$st/image/overlay/userland/xnuhost.conf" 2>/dev/null | sed -n 's/^boot-args-add=//p' | tail -n 1)
block=""
[ -n "$words" ] && block="$block
boot-args-add=$(echo "$words $base" | sed 's/ *$//')"
[ -e "$st/galios-max" ] && block="$block
uclamp-rule=all"
[ -s "$st/galios-identity.adt" ] && block="$block
identity=/data/galios-identity.adt"
{
    rest
    [ -z "$block" ] || printf '# GalaxyIOS begin (GalaxyIOS writes this block; change its switches in the app)%s\n# GalaxyIOS end\n' "$block"
} > "$c.tmp" || { echo '@@OK config not written'; exit 0; }
if [ -s "$c.tmp" ]; then chmod 0600 "$c.tmp" && mv -f "$c.tmp" "$c"; else rm -f "$c.tmp" "$c"; fi
echo '@@OK preboot'
`)
	return b.String()
}

// The panel's backlight folders, in the brightness bridge's order (Samsung's name, then Qualcomm's).
var phoneBacklights = []string{"/sys/class/backlight/panel", "/sys/class/backlight/panel0-backlight"}
