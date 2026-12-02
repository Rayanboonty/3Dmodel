package dev.galios

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.galios.core.OneosEngine
import dev.galios.core.RuntimeRelease
import dev.galios.core.StageClient
import dev.galios.ui.AppActions
import dev.galios.ui.GalIosApp
import dev.galios.ui.SetupActions

class MainActivity : ComponentActivity() {
    private val controller by lazy { (application as GalIosApp).controller }

    private val pickRuntime = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { controller.importFile(StageClient.Kind.RUNTIME, it) } }
    private val pickImage = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { controller.importFile(StageClient.Kind.IMAGE, it) } }
    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }
    // The owner's own picture for the Boot card, chosen on this phone (it stays on this phone).
    private val pickPicture = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { controller.setHeroPicture(it) } }
    // A wallpaper for one iOS card, chosen on this phone (it stays on this phone).
    private var wallpaperFor: String? = null
    private val pickWallpaper = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val v = wallpaperFor
        if (uri != null && v != null) controller.setWallpaper(v, uri)
    }
    // iPhone screen features without a PC: the owner's IPSW, read on this phone for the iPhone's device tree.
    private val pickIpsw = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { controller.identityFromIpsw(it) } }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The canvas is black: light status and navigation icons on transparent bars, whatever the system's theme.
        val bars = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
        notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        val actions = AppActions(
            setup = SetupActions(
                refresh = { controller.refresh() },
                installEngine = { controller.installEngine() },
                getOneos = { open(OneosEngine.RELEASES_URL) },
                findRelease = { controller.findRelease() },
                downloadRuntime = { controller.downloadRuntime() },
                pickRuntime = { pickRuntime.launch(arrayOf("*/*")) },
                pickImage = { pickImage.launch(arrayOf("*/*")) },
                howToBuild = { open("https://github.com/akshaynexus/OneiOS/blob/main/docs/building.md") },
                cancelImport = { controller.cancelImport() },
                importFound = { controller.importFound(it) },
                addRuntime = { controller.addRuntimeToPhone() },
                startPhoneBuild = { controller.startPhoneBuild(it) },
                stopPhoneBuild = { controller.stopPhoneBuild() },
                openPhoneBuildLog = { controller.openPhoneBuildLog() },
                resetIosData = { controller.resetIosData() },
                setMaxPerformance = { controller.setMaxPerformance(it) },
                setIphoneIdentity = { controller.setIphoneIdentity(it) },
                pickIpswForIdentity = { pickIpsw.launch(arrayOf("*/*")) },
                setTuning = { o, on -> controller.setTuning(o, on) },
            ),
            boot = { controller.boot() },
            returnToOneUi = { controller.returnToOneUi() },
            loadLogs = { controller.loadLogs() },
            openLog = { controller.openLog(it.id, it.title) },
            closeLog = { controller.closeLog() },
            // Share sends the saved file (a whole log is megabytes: too big to send as text).
            shareLog = { _, _ -> controller.saveOpenLog { shareFile(it.uri) } },
            saveLog = { controller.saveLog(it.id, it.title) },
            saveOpenLog = { controller.saveOpenLog() },
            dismissMessage = { controller.dismissMessage() },
            startRoot = { controller.startRoot() },
            update = { controller.installUpdate() },
            dismissUpdate = { controller.dismissUpdate() },
            pickPicture = { pickPicture.launch(arrayOf("image/*")) },
            clearPicture = { controller.clearHeroPicture() },
            pickWallpaper = { v -> wallpaperFor = v; pickWallpaper.launch(arrayOf("image/*")) },
            clearWallpaper = { v -> controller.clearWallpaper(v) },
            freeUpSpace = { controller.freeUpSpace() },
            deleteIos = { controller.deleteIos() },
        )
        controller.loadHeroPicture()
        setContent {
            val s by controller.state.collectAsStateWithLifecycle()
            GalIosApp(s, actions)
        }
    }

    override fun onResume() {
        super.onResume()
        controller.refresh()
    }

    private fun open(url: String) = startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))

    private fun shareFile(uri: Uri) = startActivity(
        Intent.createChooser(
            Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
            "Share log",
        ),
    )

    @Suppress("unused")
    private val releasesPage = RuntimeRelease.RELEASES_PAGE
}
