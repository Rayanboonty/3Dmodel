package dev.galios.core

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager

/**
 * The temporary-root tools GalaxyIOS can open for you. GalaxyIOS cannot root the phone itself: temporary root is a
 * kernel exploit, and only a root tool you installed carries one. "Start root" opens that tool so you can grant
 * GalaxyIOS root (or start its temporary root), then GalaxyIOS waits until root answers. The tool is whatever you
 * already use; GalaxyIOS only launches it and detects when uid 0 is available.
 */
data class RootManager(val pkg: String, val label: String)

object RootManagers {
    // Order is the order GalaxyIOS prefers when more than one is installed.
    val KNOWN = listOf(
        RootManager("me.weishu.kernelsu", "KernelSU"),
        RootManager("com.rifsxd.ksunext", "KernelSU Next"),
        RootManager("me.bmax.apatch", "APatch"),
        RootManager("com.topjohnwu.magisk", "Magisk"),
    )

    // Package-name fragments of temp-root / root managers whose exact package GalaxyIOS does not know (forks, device
    // temp-root tools). Used only when none of KNOWN is installed.
    private val HINTS = listOf("kernelsu", "ksun", "apatch", "magisk", "sukisu", "temproot", "ghostsam", "ghostlock")

    /** The first installed root tool: a known one, else any installed app whose package looks like a root tool. */
    fun installed(pm: PackageManager): RootManager? =
        KNOWN.firstOrNull { isInstalled(pm, it.pkg) } ?: scanned(pm)

    /** An installed app (with a launcher) whose package name looks like a root tool, labelled by its app name. */
    private fun scanned(pm: PackageManager): RootManager? {
        val apps = try { pm.getInstalledPackages(0) } catch (_: Exception) { return null }
        for (pi in apps) {
            val pkg = pi.packageName ?: continue
            val low = pkg.lowercase()
            if (HINTS.none { low.contains(it) }) continue
            if (pm.getLaunchIntentForPackage(pkg) == null) continue       // can't open it anyway
            val label = try { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() } catch (_: Exception) { pkg }
            return RootManager(pkg, label)
        }
        return null
    }

    fun isInstalled(pm: PackageManager, pkg: String): Boolean = try {
        pm.getPackageInfo(pkg, 0); true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    /** Opens [m]'s main screen (NEW_TASK so it works from a non-activity context). True when it launched. */
    fun open(context: Context, m: RootManager): Boolean {
        val intent = context.packageManager.getLaunchIntentForPackage(m.pkg) ?: return false
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent); true
        } catch (_: Exception) {
            false
        }
    }
}
