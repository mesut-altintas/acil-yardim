package com.MesutAltintas.AcilYardim

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.util.Log
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import androidx.localbroadcastmanager.content.LocalBroadcastManager

class VolumeAccessibilityService : AccessibilityService() {

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {}

    // Aynı basış için hold olayı yalnızca bir kez yayınlansın diye
    private var upHoldFired = false
    private var downHoldFired = false

    override fun onKeyEvent(event: KeyEvent): Boolean {
        val isUp = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> true
            KeyEvent.KEYCODE_VOLUME_DOWN -> false
            else -> return false
        }

        // KeyEvent gerçek basılı tutma süresini taşıyor: downTime basışın
        // başladığı an, eventTime bu olayın anı. Tekrar olayları downTime'ı
        // koruduğu için fark doğrudan hold süresidir. Ses seviyesi değişimine
        // dayanan sayaçtan farklı olarak bu, sesin sonuna gelmiş olmasından
        // veya MIUI'nin tekrar olayı üretip üretmemesinden etkilenmez.
        val heldMs = event.eventTime - event.downTime

        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                val eventName = if (isUp) "volume_up" else "volume_down"
                Log.d("AcilYardim", "AccessibilityService key: $eventName (held=${heldMs}ms)")
                broadcast(eventName)
                maybeFireHold(isUp, heldMs)
            }
            KeyEvent.ACTION_UP -> {
                // Tekrar olayı hiç gelmese bile bırakma anında toplam süre
                // burada kesinleşir — asıl güvence bu dal.
                maybeFireHold(isUp, heldMs)
                if (isUp) upHoldFired = false else downHoldFired = false
            }
        }

        return false // sesi değiştirmeye izin ver (true yaparsak engeller)
    }

    private fun maybeFireHold(isUp: Boolean, heldMs: Long) {
        if (heldMs < HOLD_MS) return
        if (if (isUp) upHoldFired else downHoldFired) return

        if (isUp) upHoldFired = true else downHoldFired = true
        val holdEvent = if (isUp) "volume_up_hold" else "volume_down_hold"
        Log.d("AcilYardim", "Basılı tutma eşiği doldu (${heldMs}ms) → $holdEvent")
        broadcast(holdEvent)
    }

    private fun broadcast(eventName: String) {
        val intent = Intent(VolumeService.ACTION_VOLUME_EVENT)
            .putExtra(VolumeService.EXTRA_EVENT, eventName)
        LocalBroadcastManager.getInstance(this).sendBroadcast(intent)
    }

    companion object {
        // Dart tarafındaki BluetoothTriggerService._holdMs ile aynı olmalı
        private const val HOLD_MS = 3000L

        fun isEnabled(context: android.content.Context): Boolean {
            // ENABLED_ACCESSIBILITY_SERVICES listesine bakmak yetmiyor:
            // APK yeniden kurulduğunda servis listede kalır ama ana anahtar
            // (ACCESSIBILITY_ENABLED) sıfırlanır ve framework servisi bağlamaz.
            // AccessibilityManager gerçekten bağlı servisleri döndürdüğü için
            // "tuş olayı gelecek mi" sorusunun doğru cevabı burada.
            val manager = context.getSystemService(
                android.content.Context.ACCESSIBILITY_SERVICE
            ) as? android.view.accessibility.AccessibilityManager ?: return false

            if (!manager.isEnabled) return false

            val pkg = context.packageName
            // Sistem iki formatı da kullanabilir: pkg/.Class veya pkg/pkg.Class
            return manager.getEnabledAccessibilityServiceList(
                android.accessibilityservice.AccessibilityServiceInfo.FEEDBACK_ALL_MASK
            ).any { info ->
                val id = info.id ?: return@any false
                id.startsWith(pkg, ignoreCase = true) &&
                id.contains("VolumeAccessibilityService", ignoreCase = true)
            }
        }
    }
}
