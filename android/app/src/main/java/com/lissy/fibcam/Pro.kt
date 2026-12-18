package com.lissy.fibcam

import android.app.Activity
import android.content.Context

/*
 * Crooked Light Free and Pro (Lissy, 18 Dec 2026).
 *
 * One place decides what is Pro and whether Pro is active. Everything else (pickers, the camera, the editor,
 * Settings) asks [Pro] and listens for changes; nothing else knows where the entitlement comes from.
 *
 * Where it comes from is an [EntitlementProvider], made per build type by BuildEntitlements (not in this source
 * set): the QA build gets a simulated provider with its QA-only purchase prompt and hidden test controls
 * (src/qa); release builds get a provider with no simulation and no test controls (src/release). Google Play
 * Billing replaces the release provider later; nothing here or in the screens has to change for that.
 */

enum class Entitlement { FREE, PRO }

sealed class PurchaseResult {
    object Success : PurchaseResult()
    object Cancelled : PurchaseResult()
    class Failed(val message: String) : PurchaseResult()
}

enum class RestoreResult { RESTORED, NOTHING_TO_RESTORE, EXPIRED, FAILED }

/** The source of truth for Free or Pro. Google Play Billing implements this later. */
interface EntitlementProvider {
    val entitlement: Entitlement
    /** Shown on the Go Pro button, e.g. "A$14.99/year". Billing supplies the store's own price. */
    val priceLabel: String
    /** The line under the Go Pro button. */
    val renewalLabel: String
    fun purchase(activity: Activity, done: (PurchaseResult) -> Unit)
    fun restore(activity: Activity, done: (RestoreResult) -> Unit)
    fun addListener(l: () -> Unit)
    fun removeListener(l: () -> Unit)
    /** Hidden test controls, QA build only; null everywhere else (the version number then does nothing). */
    val testTools: ((Activity) -> Unit)? get() = null
    /** QA build only: Settings > About > version x7 > "Allow premium preview screenshots" (off by default). Always false in release. */
    val allowPreviewScreenshots: Boolean get() = false
    /** CI only (QA build): `-e fibEntitlement PRO|FREE` sets the simulated entitlement before a test. Ignored elsewhere. */
    fun testHook(value: String) {}
}

/** A Pro feature, named the way the app names it (Look and guide names come from Catalog). */
sealed class ProFeature(val name: String) {
    class Look(val mode: ArtMode, name: String) : ProFeature(name)
    class GuideOf(val guide: Guide, name: String) : ProFeature(name)
    object DoubleExposure : ProFeature("Double Exposure")
    /** Settings' entry: the whole of Pro. */
    object All : ProFeature("Crooked Light Pro")
}

object Pro {
    /** Lissy's QA placeholder price; production reads the price from Google Play Billing. */
    const val PLACEHOLDER_PRICE = "A\$14.99/year"
    const val PLACEHOLDER_RENEWAL = "Renews yearly. Cancel anytime."

    /** Free: Original, Plastic, Grainy Film, Dream Lens, Cyanotype. Every other Look is Pro. */
    val freeLooks: Set<ArtMode> = setOf(ArtMode.OFF, ArtMode.HOLGA, ArtMode.GRAINY_FILM, ArtMode.DREAM_LENS, ArtMode.CYANOTYPE)

    /**
     * Free: Off, Thirds (Rule of Thirds), Grid, Spiral (Fibonacci Spiral), Diagonals, plus Centre and Crop (4:5 · 1:1
     * marks), which are basic framing rather than advanced geometry. Pro: Triangle and Dynamic (Dynamic Symmetry).
     * Centre and Crop are flagged to Lissy as the ambiguous ones; moving them is a one-line change here.
     */
    val proGuides: Set<Guide> = setOf(Guide.TRIANGLES, Guide.DYNAMIC)

    private var provider: EntitlementProvider? = null

    fun init(ctx: Context) { if (provider == null) provider = BuildEntitlements.create(ctx.applicationContext) }

    val source: EntitlementProvider get() = provider ?: error("Pro.init first")
    val isPro: Boolean get() = provider?.entitlement == Entitlement.PRO

    fun isProLook(m: ArtMode) = m !in freeLooks
    fun isProGuide(g: Guide) = g in proGuides
    /** Locked = Pro-only and Pro isn't active. */
    fun locked(m: ArtMode) = !isPro && isProLook(m)
    fun locked(g: Guide) = !isPro && isProGuide(g)
    val doubleLocked: Boolean get() = !isPro

    fun lookFeature(m: ArtMode) = ProFeature.Look(m, Catalog.looks.firstOrNull { it.first == m }?.second ?: m.label)
    fun guideFeature(g: Guide) = ProFeature.GuideOf(g, Catalog.guides.firstOrNull { it.first == g }?.second ?: g.label)

    /**
     * Screenshot and screen-recording protection while a Free user previews a Pro feature (Lissy, 18 Dec):
     * Android's own FLAG_SECURE on [w], so the system shows its native restriction. Off again everywhere else.
     * The QA build's hidden "Allow premium preview screenshots" lets previews be captured.
     */
    fun protect(w: android.view.Window?, on: Boolean) {
        if (w == null) return
        if (on && !source.allowPreviewScreenshots) w.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        else w.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
    }

    /** The sheet's heading: "Unlock Tilt shift", "Unlock Double Exposure", "Unlock Crooked Light Pro". */
    fun heading(f: ProFeature) = "Unlock ${f.name}"
}
