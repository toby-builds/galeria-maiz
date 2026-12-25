package deckers.thibault.aves.channel.calls

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import deckers.thibault.aves.MainActivity
import deckers.thibault.aves.R

/**
 * Aviso de "Indexando" mientras se preparan fotos para el buscador.
 * Nace cuando empieza la indexación y muere cuando termina: nunca se queda fijo.
 */
class IndexService : Service() {
    companion object {
        const val CHANNEL = "galeria_indexado"
        const val NOTIFICATION_ID = 7412

        private var viva: IndexService? = null

        fun iniciar(context: Context, texto: String) {
            val intent = Intent(context, IndexService::class.java)
            intent.putExtra("texto", texto)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun actualizar(texto: String, hechas: Int, total: Int) {
            viva?.pintar(texto, hechas, total)
        }

        fun terminar(context: Context) {
            viva?.let {
                it.stopForeground(STOP_FOREGROUND_REMOVE)
                it.stopSelf()
            }
            viva = null
            val manager = context.getSystemService(NotificationManager::class.java)
            manager?.cancel(NOTIFICATION_ID)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        viva = this
        crearCanal()
        val texto = intent?.getStringExtra("texto") ?: "Indexando fotos"
        val aviso = construir(texto, 0, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val tipo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            }
            startForeground(NOTIFICATION_ID, aviso, tipo)
        } else {
            startForeground(NOTIFICATION_ID, aviso)
        }
        return START_NOT_STICKY
    }

    private fun pintar(texto: String, hechas: Int, total: Int) {
        try {
            val manager = getSystemService(NotificationManager::class.java)
            manager?.notify(NOTIFICATION_ID, construir(texto, hechas, total))
        } catch (_: Exception) {
        }
    }

    private fun construir(texto: String, hechas: Int, total: Int): Notification {
        val abrir = Intent(applicationContext, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            applicationContext,
            0,
            abrir,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val conProgreso = total > 0
        val nivel = if (conProgreso) ((hechas.toDouble() / total) * 100).toInt().coerceIn(0, 100) else 0
        return NotificationCompat.Builder(applicationContext, CHANNEL)
            .setContentTitle("Galería Maíz")
            .setContentText(texto)
            .setProgress(if (conProgreso) total else 0, hechas, !conProgreso)
            .setSmallIcon(R.drawable.ic_notification, nivel)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(pending)
            .build()
    }

    private fun crearCanal() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL) == null) {
                val canal = NotificationChannel(CHANNEL, "Indexando fotos", NotificationManager.IMPORTANCE_LOW)
                canal.setShowBadge(false)
                canal.enableVibration(false)
                canal.setSound(null, null)
                manager.createNotificationChannel(canal)
            }
        }
    }

    override fun onDestroy() {
        viva = null
        super.onDestroy()
    }
}
