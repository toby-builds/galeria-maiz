package deckers.thibault.aves.channel.calls

import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import deckers.thibault.aves.channel.calls.Coresult.Companion.safeSuspend
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Editor de video dentro de la app: recorta, gira y ajusta el tamano con los
 * codecs del telefono (Media3 Transformer). No lleva ffmpeg.
 *
 * Nunca toca el archivo original: escribe uno nuevo y devuelve su ruta.
 */
@OptIn(UnstableApi::class)
class EditorVideoHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "deckers.thibault.aves/editor_video"
        private const val TAG = "EditorVideo"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exportar" -> scope.launch { safeSuspend(call, result, ::exportar) }
            else -> result.notImplemented()
        }
    }

    private suspend fun exportar(call: MethodCall, result: MethodChannel.Result) {
        val ruta = call.argument<String>("ruta")
            ?: throw IllegalArgumentException("falta la ruta del video")
        val entrada = File(ruta)
        if (!entrada.exists()) throw IllegalArgumentException("no existe el video: $ruta")

        val inicioMs = (call.argument<Number>("inicioMs") ?: 0).toLong()
        val finMs = (call.argument<Number>("finMs") ?: 0).toLong()
        val giro = (call.argument<Number>("giro") ?: 0).toInt()
        val velocidad = (call.argument<Number>("velocidad") ?: 1.0).toDouble().coerceIn(0.25, 4.0)
        val altoMaximo = (call.argument<Number>("altoMaximo") ?: 0).toInt()

        // si la carpeta del video es de otra app (la de WhatsApp, por ejemplo),
        // Android no deja escribir ahi: se guarda en la carpeta propia
        val carpetaAlterna = call.argument<String>("carpetaSalida")
        val carpeta = if (carpetaEscribible(entrada.parentFile) || carpetaAlterna.isNullOrBlank()) {
            entrada.parentFile
        } else {
            File(carpetaAlterna).apply { mkdirs() }
        }
        val salida = File(carpeta, nombreLibre(entrada))

        val recorte = MediaItem.ClippingConfiguration.Builder()
            .setStartPositionMs(inicioMs.coerceAtLeast(0))
            .apply { if (finMs > inicioMs) setEndPositionMs(finMs) }
            .build()

        val elemento = MediaItem.Builder()
            .setUri(Uri.fromFile(entrada))
            .setClippingConfiguration(recorte)
            .build()

        val efectosVideo = ArrayList<androidx.media3.common.Effect>()
        if (giro % 360 != 0) {
            efectosVideo.add(
                ScaleAndRotateTransformation.Builder()
                    .setRotationDegrees(giro.toFloat())
                    .build()
            )
        }
        if (altoMaximo > 0) {
            efectosVideo.add(Presentation.createForHeight(altoMaximo))
        }

        // La velocidad se hace con dos efectos a la vez, como documenta Media3
        // 1.8.0: SonicAudioProcessor para el sonido (sin cambiar el tono) y
        // SpeedChangeEffect para la imagen (reescala las marcas de tiempo).
        val procesadoresAudio = ArrayList<AudioProcessor>()
        if (velocidad != 1.0) {
            val sonic = SonicAudioProcessor()
            sonic.setSpeed(velocidad.toFloat())
            procesadoresAudio.add(sonic)
            efectosVideo.add(SpeedChangeEffect(velocidad.toFloat()))
        }

        val editado = EditedMediaItem.Builder(elemento)
            .setEffects(Effects(procesadoresAudio, efectosVideo))
            .build()

        val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .build()

        esperarExportacion(transformer, editado, salida)

        result.success(
            mapOf(
                "ruta" to salida.absolutePath,
                "bytes" to salida.length(),
                "nombre" to salida.name,
            )
        )
    }

    private suspend fun esperarExportacion(transformer: Transformer, editado: EditedMediaItem, salida: File) =
        suspendCancellableCoroutine<Unit> { cont ->
            transformer.addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (cont.isActive) cont.resume(Unit)
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    if (cont.isActive) cont.resumeWithException(exportException)
                }
            })
            try {
                transformer.start(editado, salida.absolutePath)
            } catch (e: Exception) {
                if (cont.isActive) cont.resumeWithException(e)
            }
            cont.invokeOnCancellation {
                try {
                    transformer.cancel()
                } catch (e: Exception) {
                    Log.w(TAG, "no se pudo cancelar: ${e.message}")
                }
            }
        }

    /** Se puede escribir una carpeta? Se prueba con un archivo de mentira. */
    private fun carpetaEscribible(dir: File?): Boolean {
        if (dir == null) return false
        return try {
            val prueba = File(dir, ".prueba-galeria-maiz")
            val creado = prueba.createNewFile()
            if (creado) prueba.delete()
            creado || dir.canWrite()
        } catch (e: Exception) {
            false
        }
    }

    /** "video-editado.mp4", "video-editado-2.mp4"… sin pisar nada. */
    private fun nombreLibre(original: File): String {
        val nombre = original.name
        val punto = nombre.lastIndexOf('.')
        val base = if (punto > 0) nombre.substring(0, punto) else nombre
        val extension = if (punto > 0) nombre.substring(punto) else ".mp4"
        for (i in 1 until 1000) {
            val marca = if (i == 1) "-editado" else "-editado-$i"
            val candidato = File(original.parentFile, "$base$marca$extension")
            if (!candidato.exists()) return candidato.name
        }
        throw IllegalStateException("no hay nombre libre para guardar el video")
    }
}
