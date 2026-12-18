package com.lissy.fibcam

import android.app.Activity
import android.content.Context

/*
 * Release builds (src/release): no simulated purchases and no QA test controls, ever.
 *
 * Google Play Billing replaces this provider before any release build ships with Free and Pro (Lissy authorises
 * that build separately). Until then a release build behaves exactly as before freemium: everything unlocked,
 * nothing to buy, so an early release build can never strand a user behind a paywall with no way to pay.
 */
object BuildEntitlements {
    fun create(ctx: Context): EntitlementProvider = UnlockedUntilBilling
}

private object UnlockedUntilBilling : EntitlementProvider {
    override val entitlement get() = Entitlement.PRO
    override val priceLabel get() = Pro.PLACEHOLDER_PRICE
    override val renewalLabel get() = Pro.PLACEHOLDER_RENEWAL
    override fun purchase(activity: Activity, done: (PurchaseResult) -> Unit) = done(PurchaseResult.Failed("Purchases aren’t available in this build."))
    override fun restore(activity: Activity, done: (RestoreResult) -> Unit) = done(RestoreResult.FAILED)
    override fun addListener(l: () -> Unit) {}
    override fun removeListener(l: () -> Unit) {}
}
