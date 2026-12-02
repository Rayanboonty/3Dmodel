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

    /** The first installed root tool, or null when none of the known ones is on the phone. */
    fun installed(pm: PackageManager): RootManager? = KNOWN.firstOrNull { isInstalled(pm, it.pkg) }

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
