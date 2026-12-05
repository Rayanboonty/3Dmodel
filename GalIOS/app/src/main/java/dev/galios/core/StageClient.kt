package dev.galios.core

import java.io.ByteArrayInputStream
import java.io.InputStream
import java.security.MessageDigest

/**
 * The OneiOS stage on the phone (/data/local/tmp/oneios), driven through OneOS's own root script
 * (`oneios_root.sh`, read from the installed OneOS app). Every verb answers in `@@OK`, `@@REFUSED`, `@@FAILED`
 * and `@@RESULT` lines; root checks every file's size and SHA-256 and refuses everything during a session.
 */
class StageClient(private val shell: RootShell, val stage: String = DEFAULT_STAGE) {
    val rootScript = "$stage/bin/oneios_root.sh"

    /** One verb of the root script. [args] are words the script accepts (it validates each one again). */
    fun verb(vararg args: String, stdin: InputStream? = null): Reply {
        val command = "sh ${shq(rootScript)} " + args.joinToString(" ") { shq(it) }
        return Reply.parse(shell.exec(command, stdin))
    }

    /**
     * Puts the root script in the stage the way OneOS's launcher does: the stage and its bin/ root's own and 0700,
     * the script written from stdin, checked against its SHA-256, then moved in place. Refuses if something is
     * mounted in the stage (a session that did not end cleanly: restart the phone first).
     */
    fun installRootScript(script: ByteArray): Reply {
        val sha = sha256(script)
        val s = shq(stage)
        val command = """
            umask 077
            S=$s; F="${'$'}S/bin/oneios_root.sh"
            for m in /proc/1/mountinfo /proc/self/mountinfo; do
                awk '${'$'}5 == "/" { f = 1 } END { exit !f }' "${'$'}m" 2>/dev/null || { echo "@@REFUSED could not read ${'$'}m"; exit 2; }
            done
            if awk -v s="${'$'}S" '${'$'}5 == s || index(${'$'}5, s "/") == 1 { f = 1 } END { exit !f }' /proc/1/mountinfo /proc/self/mountinfo; then
                echo "@@REFUSED something is mounted in the stage: restart the phone first"; exit 2
            fi
            if [ -L "${'$'}S" ] || { [ -e "${'$'}S" ] && [ ! -d "${'$'}S" ]; }; then echo "@@REFUSED ${'$'}S is not a folder"; exit 2; fi
            [ -d "${'$'}S" ] || mkdir "${'$'}S" || { echo "@@FAILED could not make the stage"; exit 4; }
            chown 0:0 "${'$'}S" && chmod 0700 "${'$'}S" || { echo "@@FAILED could not make the stage root's"; exit 4; }
            if [ -L "${'$'}S/bin" ] || { [ -e "${'$'}S/bin" ] && [ ! -d "${'$'}S/bin" ]; }; then
                mv "${'$'}S/bin" "${'$'}S/bin.old-${'$'}(date +%s)" || { echo "@@FAILED could not move the old bin aside"; exit 4; }
            fi
            [ -d "${'$'}S/bin" ] || mkdir "${'$'}S/bin" || { echo "@@FAILED could not make bin"; exit 4; }
            chown 0:0 "${'$'}S/bin" && chmod 0700 "${'$'}S/bin" || { echo "@@FAILED could not make bin root's"; exit 4; }
            rm -f "${'$'}F.new"
            head -c ${script.size} > "${'$'}F.new" || { rm -f "${'$'}F.new"; echo "@@FAILED could not write the root script"; exit 4; }
            [ "${'$'}(sha256sum "${'$'}F.new" 2>/dev/null | cut -d' ' -f1)" = $sha ] || { rm -f "${'$'}F.new"; echo "@@REFUSED the root script did not arrive intact"; exit 2; }
            chown 0:0 "${'$'}F.new" && chmod 0700 "${'$'}F.new" && mv -f "${'$'}F.new" "${'$'}F" || { echo "@@FAILED could not install the root script"; exit 4; }
            echo "@@OK install"
        """.trimIndent()
        return Reply.parse(shell.exec(command, ByteArrayInputStream(script)))
    }

    fun status(): StageStatus = StageStatus.parse(verb("status"))

    /** A session script or a boot screen file (oneios_switch.sh, oneios_return.sh, boot_status.sh, ...). */
    fun stageScript(name: String, bytes: ByteArray): Reply =
        verb("script", name, bytes.size.toString(), sha256(bytes), stdin = ByteArrayInputStream(bytes))

    fun begin(kind: Kind) = verb("begin", kind.word)

    fun receive(kind: Kind, path: String, size: Long, sha256: String, mode: String, data: InputStream) =
        verb("receive", kind.word, path, size.toString(), sha256, mode, stdin = data)

    fun finish(kind: Kind, files: Int, facts: List<String>) = verb("finish", kind.word, files.toString(), *facts.toTypedArray())

    /** Starts iOS: the switch's preflight, then the session, detached. One UI stops about 40 s later. */
    fun switch(versionCode: Long) = verb("switch", versionCode.toString(), "1")

    fun returnToOneUi() = verb("return")

    fun logs(): List<LogInfo> = LogInfo.parse(verb("logs"))

    /** The last [bytes] (1 MiB at most) of log [id], whole lines. */
    fun logTail(id: String, bytes: Int = 1 shl 20): String {
        val r = verb("logfile", id, "0", bytes.coerceIn(1, 1 shl 20).toString())
        return r.lines.filter { it.startsWith("| ") || it == "|" }.joinToString("\n") { it.removePrefix("|").removePrefix(" ") }
    }

    /**
     * The whole of log [id], read 1 MiB at a time from its end backwards (the verb gives whole lines and where each
     * chunk starts). A log longer than [maxBytes] keeps its newest [maxBytes].
     */
    fun logFull(id: String, maxBytes: Long = 64L shl 20): String {
        val parts = ArrayDeque<String>()
        var end = 0L
        var total = 0L
        while (true) {
            val r = verb("logfile", id, end.toString(), (1 shl 20).toString())
            if (!r.ok && parts.isEmpty()) throw IllegalStateException(r.message.ifBlank { "could not read the log" })
            val head = r.lines.firstOrNull { it.startsWith("@@RESULT chunk ") }?.split(' ') ?: break
            val start = head.getOrNull(4)?.toLongOrNull() ?: break
            val chunkEnd = head.getOrNull(5)?.toLongOrNull() ?: break
            val text = r.lines.filter { it.startsWith("| ") || it == "|" }.joinToString("\n") { it.removePrefix("|").removePrefix(" ") }
            parts.addFirst(text)
            total += chunkEnd - start
            if (start <= 0 || total >= maxBytes || (end != 0L && start >= end)) break
            end = start
        }
        return parts.filter { it.isNotEmpty() }.joinToString("\n")
    }

    /**
     * Erases iOS's Data store (`data/data.img`, and a half-made one), so the next boot makes a new store from the
     * image's seed, as the first boot did: what an image's seed brings that an older store lacks (the capture plug-in)
     * comes with it. The guest's chip ID beside it is kept. Never during a session (the caller checks the status).
     */
    fun resetData(): Reply {
        val d = shq("$stage/data")
        val command = """
            d=$d
            [ -d "${'$'}d" ] || { echo "@@OK reset 0"; exit 0; }
            n=0
            for f in "${'$'}d"/data.img "${'$'}d"/data.img.*; do
                [ -e "${'$'}f" ] || continue
                rm -f "${'$'}f" || { echo "@@FAILED could not delete ${'$'}f"; exit 4; }
                n=${'$'}((n + 1))
            done
            echo "@@OK reset ${'$'}n"
        """.trimIndent()
        return Reply.parse(shell.exec(command, null))
    }

    /** GalIOS's maximum performance (runtime galios.14 on): the file `galios-max` in the stage, read by xnuhost. */
    /**
     * Deletes iOS from this phone: the whole stage (boot engine, runtime, image, iOS's data, logs, GalaxyIOS's switches),
     * as OneOS's "Remove OneOS data" does. Refused while a session is open or anything under the stage is mounted. Says
     * how many bytes it freed.
     */
    fun deleteAll(): Reply {
        val st = shq(stage)
        val command = """
            st=$st
            [ -d "${'$'}st" ] || { echo "@@OK deleted 0"; exit 0; }
            if grep -q " ${'$'}st" /proc/mounts; then echo "@@FAILED something under the stage is still mounted: return to One UI or restart the phone first"; exit 4; fi
            [ -f "${'$'}st/session/active" ] && { echo "@@FAILED an iOS session is running: return to One UI first"; exit 4; }
            kb=${'$'}(du -sk "${'$'}st" 2>/dev/null | cut -f1)
            rm -rf "${'$'}st" || { echo "@@FAILED could not delete ${'$'}st"; exit 4; }
            echo "@@OK deleted ${'$'}((${'$'}{kb:-0} * 1024))"
        """.trimIndent()
        return Reply.parse(shell.exec(command, null))
    }

    fun maxPerformance(): Boolean = shell.exec("[ -e ${shq("$stage/galios-max")} ] && echo on || echo off", null).lines.any { it.trim() == "on" }

    fun setMaxPerformance(on: Boolean): Reply {
        val f = shq("$stage/galios-max")
        val command = if (on) "[ -d ${shq(stage)} ] || { echo '@@FAILED OneiOS is not set up on this phone'; exit 4; }; : > $f && chmod 0600 $f && echo '@@OK on'"
        else "rm -f $f && echo '@@OK off'"
        return Reply.parse(shell.exec(command, null))
    }

    /** The owner's tuning switches (runtime with GalIOS's 0015): the words in `galios-bootargs` in the stage. */
    fun tuning(): Set<String> =
        shell.exec("cat ${shq("$stage/$TUNING_FILE")} 2>/dev/null; true", null).lines
            .flatMap { it.trim().split(Regex("\\s+")) }.filter { it.isNotBlank() }.toSet()

    /** Writes the tuning words (each one [Tuning.allowed]); no words removes the file. */
    fun setTuning(words: Set<String>): Reply {
        val bad = words.firstOrNull { !Tuning.allowed(it) }
        val text = Tuning.text(words)
        if (bad != null) return Reply(false, "\"$bad\" is not a tuning switch", emptyList(), emptyList(), 4)
        if (text.length > Tuning.MAX_BYTES) return Reply(false, "too many tuning switches at once", emptyList(), emptyList(), 4)
        val f = shq("$stage/$TUNING_FILE")
        val command = if (text.isEmpty()) "rm -f $f && echo '@@OK off'"
        else "[ -d ${shq(stage)} ] || { echo '@@FAILED OneiOS is not set up on this phone'; exit 4; }; " +
            "printf '%s\\n' ${shq(text)} > $f.tmp && chmod 0600 $f.tmp && mv -f $f.tmp $f && echo '@@OK on'"
        return Reply.parse(shell.exec(command, null))
    }

    /**
     * iPhone screen features (runtime with GalIOS's 0013): the iPhone18,2 device tree the image build read from the
     * owner's IPSW, as `galios-identity.adt` in the stage. xnuhost then gives iOS the iPhone's panel values (OLED,
     * Dynamic Island, always-on display, corner radius) instead of three.
     */
    fun iphoneIdentity(): Boolean =
        shell.exec("[ -s ${shq("$stage/$IDENTITY_IN_STAGE")} ] && echo on || echo off", null).lines.any { it.trim() == "on" }

    /** Where the image build's identity file is on the phone (Download, Documents, the top of the storage); null when nowhere. */
    fun findIdentityFile(folders: List<String> = IDENTITY_FOLDERS): String? {
        val list = folders.joinToString(" ") { shq("$it/$IDENTITY_FILE") }
        return shell.exec("for f in $list; do [ -s \"${'$'}f\" ] && { echo \"@@FOUND ${'$'}f\"; break; }; done; true", null)
            .lines.firstOrNull { it.startsWith("@@FOUND ") }?.removePrefix("@@FOUND ")?.trim()
    }

    /**
     * Turns the iPhone identity on (copies [source] into the stage after a size check: an iPhone device tree is tens to
     * hundreds of KiB, never empty and never megabytes of something else) or off (removes it).
     */
    fun setIphoneIdentity(on: Boolean, source: String? = null): Reply {
        val f = shq("$stage/$IDENTITY_IN_STAGE")
        val command = if (on) {
            val src = shq(source ?: "")
            """
            [ -d ${shq(stage)} ] || { echo '@@FAILED OneiOS is not set up on this phone'; exit 4; }
            [ -s $src ] || { echo '@@FAILED $IDENTITY_FILE is not on the phone: run Do everything in GalIOS Studio, or copy it to Download'; exit 4; }
            n=${'$'}(wc -c < $src | tr -d ' ')
            [ "${'$'}n" -ge $IDENTITY_MIN_BYTES ] && [ "${'$'}n" -le $IDENTITY_MAX_BYTES ] || { echo "@@FAILED that file is not an iPhone device tree (${'$'}n bytes)"; exit 4; }
            cp $src $f.tmp && chmod 0600 $f.tmp && mv -f $f.tmp $f && echo '@@OK on'
            """.trimIndent()
        } else "rm -f $f && echo '@@OK off'"
        return Reply.parse(shell.exec(command, null))
    }

    /**
     * GalaxyIOS's block in the stage's `config/xnuhost.conf`, the user config a runtime from OneiOS main reads beside the
     * image (lines outside the block, OneOS's own, are kept). It carries the switches above in main's form: the tuning
     * words as `boot-args-add=` (before the image's own additions, which it keeps: XNU takes the first of a key),
     * Maximum performance as `uclamp-rule=all`, iPhone screen features as `identity=`. An older runtime reads the files
     * themselves and ignores this one. Called after each switch and before a switch to iOS.
     */
    fun syncConfig(): Reply {
        val command = """
            st=${shq(stage)}
            [ -d "${'$'}st" ] || { echo '@@OK no stage'; exit 0; }
            c="${'$'}st/config/xnuhost.conf"
            mkdir -p "${'$'}st/config" || { echo '@@FAILED could not make the config folder in the stage'; exit 4; }
            rest() { [ -f "${'$'}c" ] && sed '/^# GalaxyIOS begin/,/^# GalaxyIOS end/d' "${'$'}c"; true; }
            words=${'$'}(cat "${'$'}st/$TUNING_FILE" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ ${'$'}//')
            base=${'$'}(rest | sed -n 's/^boot-args-add=//p' | tail -n 1)
            [ -n "${'$'}base" ] || base=${'$'}(cat "${'$'}st/image/xnuhost.conf" "${'$'}st/image/overlay/userland/xnuhost.conf" 2>/dev/null | sed -n 's/^boot-args-add=//p' | tail -n 1)
            block=""
            [ -n "${'$'}words" ] && block="${'$'}block
            boot-args-add=${'$'}(echo "${'$'}words ${'$'}base" | sed 's/ *${'$'}//')"
            [ -e "${'$'}st/galios-max" ] && block="${'$'}block
            uclamp-rule=all"
            [ -s "${'$'}st/$IDENTITY_IN_STAGE" ] && block="${'$'}block
            identity=/data/$IDENTITY_IN_STAGE"
            {
                rest
                [ -z "${'$'}block" ] || printf '# GalaxyIOS begin (GalaxyIOS writes this block; change its switches in the app)%s\n# GalaxyIOS end\n' "${'$'}block"
            } | sed 's/^ *//' > "${'$'}c.tmp" || { echo '@@FAILED could not write the config'; exit 4; }
            if [ -s "${'$'}c.tmp" ]; then chmod 0600 "${'$'}c.tmp" && mv -f "${'$'}c.tmp" "${'$'}c"; else rm -f "${'$'}c.tmp" "${'$'}c"; fi
            echo '@@OK config'
        """.trimIndent()
        return Reply.parse(shell.exec(command, null))
    }

    /**
     * One UI's manual brightness top on this phone, measured while One UI runs: adaptive brightness off and the slider
     * at its top for a moment, the panel's node read, then both put back. Kept in the stage as `galios-bright-max`; a
     * runtime with GalIOS's brightness fix makes it the top of iOS's slider (the S25 Ultra's node goes to 12750, its
     * outdoor high-brightness range, while One UI's slider ends far lower). Nothing is written when no backlight node is
     * found or the value read is not a level.
     */
    fun measureBrightnessTop(backlights: List<String> = BACKLIGHTS): Reply {
        val command = """
            st=${shq(stage)}
            [ -d "${'$'}st" ] || { echo '@@OK no stage'; exit 0; }
            n=""
            for d in ${backlights.joinToString(" ") { shq(it) }}; do
                [ -r "${'$'}d/brightness" ] && { n="${'$'}d/brightness"; break; }
            done
            [ -n "${'$'}n" ] || { echo '@@OK no backlight node'; exit 0; }
            mode=${'$'}(settings get system screen_brightness_mode 2>/dev/null)
            level=${'$'}(settings get system screen_brightness 2>/dev/null)
            settings put system screen_brightness_mode 0 2>/dev/null
            settings put system screen_brightness 255 2>/dev/null
            top=0
            for i in 1 2 3 4 5 6 7 8 9 10; do
                sleep 0.3
                v=${'$'}(cat "${'$'}n" 2>/dev/null)
                case "${'$'}v" in ''|*[!0-9]*) ;; *) [ "${'$'}v" -gt "${'$'}top" ] && top=${'$'}v ;; esac
            done
            case "${'$'}level" in ''|null|*[!0-9]*) ;; *) settings put system screen_brightness "${'$'}level" 2>/dev/null ;; esac
            case "${'$'}mode" in 0|1) settings put system screen_brightness_mode "${'$'}mode" 2>/dev/null ;; esac
            max=${'$'}(cat "${'$'}{n%/brightness}/max_brightness" 2>/dev/null)
            if [ "${'$'}top" -ge 16 ] 2>/dev/null && { [ -z "${'$'}max" ] || [ "${'$'}top" -le "${'$'}max" ]; }; then
                echo "${'$'}top" > "${'$'}st/$BRIGHT_TOP_FILE.tmp" && chmod 0600 "${'$'}st/$BRIGHT_TOP_FILE.tmp" && mv -f "${'$'}st/$BRIGHT_TOP_FILE.tmp" "${'$'}st/$BRIGHT_TOP_FILE"
                echo "@@OK ${'$'}top of ${'$'}{max:-?}"
            else
                echo "@@OK not measured (read ${'$'}top)"
            fi
        """.trimIndent()
        return Reply.parse(shell.exec(command, null))
    }

    enum class Kind(val word: String, val manifest: String) { RUNTIME("runtime", "runtime.json"), IMAGE("image", "manifest.json") }

    /** What a verb answered. [ok] when its last @@ line is @@OK. */
    data class Reply(val ok: Boolean, val message: String, val results: List<String>, val lines: List<String>, val exitCode: Int) {
        companion object {
            fun parse(r: RootShell.Result): Reply {
                val tags = r.lines.filter { it.startsWith("@@") }
                val last = tags.lastOrNull { !it.startsWith("@@RESULT") }
                val ok = last != null && last.startsWith("@@OK")
                val message = when {
                    last == null -> r.lines.lastOrNull { it.isNotBlank() }?.trim() ?: "no answer from root (exit ${r.exitCode})"
                    else -> last.substringAfter(' ', "").ifBlank { last }
                }
                return Reply(ok, message, tags.filter { it.startsWith("@@RESULT ") }.map { it.removePrefix("@@RESULT ") }, r.lines, r.exitCode)
            }
        }
    }

    companion object {
        const val DEFAULT_STAGE = "/data/local/tmp/oneios"

        /** The image build's file beside the image (tools/build-ios-image-wsl.sh), and its name in the stage (0013). */
        const val IDENTITY_FILE = "OneiOS_iPhone18-2_identity.adt"
        const val IDENTITY_IN_STAGE = "galios-identity.adt"
        /** The tuning switches' file in the stage (0015). */
        const val TUNING_FILE = "galios-bootargs"
        /** One UI's measured brightness top in the stage (GalIOS's brightness fix). */
        const val BRIGHT_TOP_FILE = "galios-bright-max"
        /** Samsung's name for the panel's backlight, then Qualcomm's (xnuhost's brightness bridge looks in this order). */
        val BACKLIGHTS = listOf("/sys/class/backlight/panel", "/sys/class/backlight/panel0-backlight")
        const val IDENTITY_MIN_BYTES = 16 * 1024
        const val IDENTITY_MAX_BYTES = 16 * 1024 * 1024
        val IDENTITY_FOLDERS = listOf("/sdcard/Download", "/sdcard/Documents", "/sdcard", "/storage/emulated/0/Download")

        fun sha256(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }
}

/** `status`, read. */
data class StageStatus(
    val stagePresent: Boolean,
    val runtimeVersion: String?,
    val imageVersion: String?,
    val imageBuild: String?,
    val imageBytes: Long?,
    val sessionOpen: Boolean,
    val sessionState: String?,
    val lastOutcome: String?,
    val ready: Boolean,
    val notReadyReason: String?,
    val error: String? = null,
) {
    companion object {
        val UNKNOWN = StageStatus(false, null, null, null, null, false, null, null, false, null)

        fun parse(reply: StageClient.Reply): StageStatus {
            if (!reply.ok && reply.results.isEmpty()) return UNKNOWN.copy(error = reply.message)
            var s = UNKNOWN
            for (r in reply.results) {
                val w = r.split(' ')
                when (w.firstOrNull()) {
                    "stage" -> s = s.copy(stagePresent = w.getOrNull(1) == "present")
                    "runtime" -> s = s.copy(runtimeVersion = w.getOrNull(1)?.takeIf { it != "none" })
                    "image" -> if (w.getOrNull(1) != "none") s = s.copy(
                        imageVersion = w.getOrNull(2), imageBuild = w.getOrNull(3), imageBytes = w.getOrNull(4)?.toLongOrNull(),
                    )
                    "session" -> s = s.copy(sessionOpen = w.getOrNull(1) == "open", sessionState = w.getOrNull(2))
                    "outcome" -> s = s.copy(lastOutcome = r.removePrefix("outcome ").takeIf { it != "none" })
                    "ready" -> s = s.copy(ready = w.getOrNull(1) == "1", notReadyReason = if (w.getOrNull(1) == "1") null else r.removePrefix("ready 0").trim())
                }
            }
            return s
        }
    }
}

/** One row of `logs`: a log's id, size, the time of its last write and its last lines. */
data class LogInfo(val id: String, val size: Long, val modified: Long, val tail: List<String>) {
    val title: String
        get() = when {
            id == "session" -> "This session (xnuhost)"
            id.startsWith("xnuhost-") -> "Earlier session (xnuhost)"
            id == "switch" -> "Switch"
            id == "return" -> "Return to One UI"
            id == "display" -> "Display helper"
            id == "feeder" -> "Boot screen"
            else -> id
        }

    companion object {
        fun parse(reply: StageClient.Reply): List<LogInfo> {
            val out = mutableListOf<LogInfo>()
            for (line in reply.lines) {
                if (line.startsWith("@@RESULT log ")) {
                    val w = line.removePrefix("@@RESULT log ").split(' ')
                    if (w.size >= 3) out += LogInfo(w[0], w[1].toLongOrNull() ?: 0, w[2].toLongOrNull() ?: 0, emptyList())
                } else if (line.startsWith("| ") && out.isNotEmpty()) {
                    val last = out.last()
                    val text = line.removePrefix("| ")
                    if (text.startsWith(last.id + " ") || text == last.id) {
                        out[out.size - 1] = last.copy(tail = last.tail + text.removePrefix(last.id).removePrefix(" "))
                    }
                }
            }
            return out
        }
    }
}
