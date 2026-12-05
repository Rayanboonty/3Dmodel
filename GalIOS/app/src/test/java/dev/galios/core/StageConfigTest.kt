package dev.galios.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * GalaxyIOS's block in the stage's config/xnuhost.conf (syncConfig) and One UI's brightness top (measureBrightnessTop),
 * through a plain sh on this machine: a stage folder, a stand-in `settings` command and a stand-in backlight node.
 */
class StageConfigTest {
    private val root = Files.createTempDirectory("galios-conf").toFile()
    private val stage = File(root, "stage").apply { mkdirs() }
    private val bin = File(root, "bin").apply { mkdirs() }
    private val shell = ProcessRootShell(listOf("env", "PATH=${bin.path}:/usr/bin:/bin", "sh", "-c"))
    private val client = StageClient(shell, stage.path)
    private val conf = File(stage, "config/xnuhost.conf")

    @Test
    fun theBlockFollowsTheSwitchesAndKeepsOtherLines() {
        assertTrue(client.syncConfig().ok)
        assertFalse("no switch, no file", conf.exists())

        File(stage, "image/overlay/userland").mkdirs()
        File(stage, "image/overlay/userland/xnuhost.conf").writeText("scale=3\nboot-args-add=oneios-image-arg=1\n")
        File(stage, StageClient.TUNING_FILE).writeText("sheng-vsync=60 oneios-hid-queue-kib=256\n")
        File(stage, "galios-max").writeText("")
        File(stage, StageClient.IDENTITY_IN_STAGE).writeText("x")
        assertTrue(client.syncConfig().ok)
        val text = conf.readText()
        assertTrue(text, text.contains("boot-args-add=sheng-vsync=60 oneios-hid-queue-kib=256 oneios-image-arg=1\n"))
        assertTrue(text, text.contains("\nuclamp-rule=all\n"))
        assertTrue(text, text.contains("\nidentity=/data/galios-identity.adt\n"))
        assertTrue(text, text.startsWith("# GalaxyIOS begin") && text.trimEnd().endsWith("# GalaxyIOS end"))

        // Another app's lines stay, and its boot-args-add is the one kept after GalaxyIOS's words; a second sync
        // gives one block, not two.
        conf.writeText("pen=auto\nboot-args-add=oneos-arg=2\n" + conf.readText())
        assertTrue(client.syncConfig().ok)
        assertTrue(client.syncConfig().ok)
        val again = conf.readText()
        assertEquals(1, Regex("# GalaxyIOS begin").findAll(again).count())
        assertTrue(again, again.startsWith("pen=auto\nboot-args-add=oneos-arg=2\n"))
        assertTrue(again, again.contains("boot-args-add=sheng-vsync=60 oneios-hid-queue-kib=256 oneos-arg=2\n"))

        // Every switch off: the block goes, the other lines stay.
        File(stage, StageClient.TUNING_FILE).delete()
        File(stage, "galios-max").delete()
        File(stage, StageClient.IDENTITY_IN_STAGE).delete()
        assertTrue(client.syncConfig().ok)
        assertEquals("pen=auto\nboot-args-add=oneos-arg=2\n", conf.readText())
    }

    /** A stand-in `settings`: get/put of system settings kept in files; a put of screen_brightness 255 moves the node. */
    private fun settings(node: File, top: Int) {
        val db = File(root, "settings").apply { mkdirs() }
        File(db, "screen_brightness_mode").writeText("1\n")
        File(db, "screen_brightness").writeText("80\n")
        File(bin, "settings").apply {
            writeText(
                """
                #!/bin/sh
                [ "${'$'}2" = system ] || exit 1
                case "${'$'}1" in
                get) cat "${db.path}/${'$'}3" ;;
                put) echo "${'$'}4" > "${db.path}/${'$'}3"
                     [ "${'$'}3" = screen_brightness ] && { [ "${'$'}4" = 255 ] && echo $top > "${node.path}" || echo 458 > "${node.path}"; } ;;
                esac
                """.trimIndent() + "\n",
            )
            setExecutable(true)
        }
    }

    @Test
    fun oneUisTopIsMeasuredAndPutBack() {
        val panel = File(root, "panel0-backlight").apply { mkdirs() }
        File(panel, "max_brightness").writeText("12750\n")
        val node = File(panel, "brightness").apply { writeText("458\n") }
        settings(node, 2400)
        val r = client.measureBrightnessTop(listOf(File(root, "panel").path, panel.path))
        assertTrue(r.message, r.ok && r.message == "2400 of 12750")
        assertEquals("2400", File(stage, StageClient.BRIGHT_TOP_FILE).readText().trim())
        assertEquals("80", File(root, "settings/screen_brightness").readText().trim())
        assertEquals("1", File(root, "settings/screen_brightness_mode").readText().trim())
        assertEquals("458", node.readText().trim())
    }

    @Test
    fun noLevelNoFile() {
        val panel = File(root, "panel").apply { mkdirs() }
        File(panel, "max_brightness").writeText("255\n")
        val node = File(panel, "brightness").apply { writeText("0\n") }
        settings(node, 0)
        val r = client.measureBrightnessTop(listOf(panel.path))
        assertTrue(r.message, r.ok && r.message.startsWith("not measured"))
        assertFalse(File(stage, StageClient.BRIGHT_TOP_FILE).exists())
        assertTrue(client.measureBrightnessTop(listOf(File(root, "none").path)).message == "no backlight node")
    }
}
