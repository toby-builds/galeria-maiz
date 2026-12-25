package deckers.thibault.aves.channel.calls

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.GainProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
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
 * Editor de video dentro de la app, con los codecs del telefono (Media3
 * Transformer). No lleva ffmpeg.
 *
 * Sabe recortar la duracion, encuadrar (proporcion), girar, cambiar la
 * velocidad, cambiar el tamano y el peso, y mezclar una cancion propia con el
 * sonido del video (o quitar el sonido).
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
            "audios" -> scope.launch { safeSuspend(call, result, ::audios) }
            else -> result.notImplemented()
        }
    }

    /** La musica que hay en el telefono, para poder elegir una. */
    private suspend fun audios(call: MethodCall, result: MethodChannel.Result) {
        val salida = ArrayList<Map<String, Any?>>()
        try {
            val proyeccion = arrayOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.ARTIST,
            )
            val cursor = context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                proyeccion,
                "${MediaStore.Audio.Media.IS_MUSIC} != 0",
                null,
                "${MediaStore.Audio.Media.DISPLAY_NAME} ASC",
            )
            cursor?.use { c ->
                val colId = c.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val colNombre = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                val colDur = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val colArtista = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                var n = 0
                while (c.moveToNext() && n < 500) {
                    val id = c.getLong(colId)
                    val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                    salida.add(
                        mapOf(
                            "nombre" to (c.getString(colNombre) ?: "Audio"),
                            "artista" to (c.getString(colArtista) ?: ""),
                            "duracionMs" to c.getLong(colDur),
                            "uri" to uri.toString(),
                        )
                    )
                    n++
                }
            }
            result.success(salida)
        } catch (e: Exception) {
            Log.w(TAG, "no se pudo leer la musica: ${e.message}")
            result.success(salida)
        }
    }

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

    private fun ganancia(factor: Double): GainProcessor {
        val f = factor.coerceIn(0.0, 1.0).toFloat()
        val proveedor = object : GainProcessor.GainProvider {
            override fun getGainFactorAtSamplePosition(samplePosition: Long, sampleRate: Int): Float = f
            override fun isUnityUntil(samplePosition: Long, sampleRate: Int): Long = C.TIME_UNSET
        }
        return GainProcessor(proveedor)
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
        val bitrate = (call.argument<Number>("bitrate") ?: 0).toInt()
        val recorte = (call.argument<List<Number>>("recorte"))?.map { it.toDouble() }
        val musica = call.argument<String>("musica")
        val volumenVideo = (call.argument<Number>("volumenVideo") ?: 1.0).toDouble()
        val volumenMusica = (call.argument<Number>("volumenMusica") ?: 0.35).toDouble()

        val carpetaAlterna = call.argument<String>("carpetaSalida")
        val carpeta = if (carpetaEscribible(entrada.parentFile) || carpetaAlterna.isNullOrBlank()) {
            entrada.parentFile
        } else {
            File(carpetaAlterna).apply { mkdirs() }
        }
        val salida = File(carpeta, nombreLibre(entrada))

        val recorteConfig = MediaItem.ClippingConfiguration.Builder()
            .setStartPositionMs(inicioMs.coerceAtLeast(0))
            .apply { if (finMs > inicioMs) setEndPositionMs(finMs) }
            .build()

        val elemento = MediaItem.Builder()
            .setUri(Uri.fromFile(entrada))
            .setClippingConfiguration(recorteConfig)
            .build()

        val efectosVideo = ArrayList<Effect>()
        if (recorte != null && recorte.size == 4) {
            efectosVideo.add(
                Crop(
                    recorte[0].toFloat(),
                    recorte[1].toFloat(),
                    recorte[2].toFloat(),
                    recorte[3].toFloat(),
                )
            )
        }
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
        if (velocidad != 1.0) {
            efectosVideo.add(SpeedChangeEffect(velocidad.toFloat()))
        }

        val audioVideo = ArrayList<AudioProcessor>()
        if (volumenVideo <= 0.0) {
            // sin sonido del video: se quita la pista entera
        } else {
            if (velocidad != 1.0) {
                val sonic = SonicAudioProcessor()
                sonic.setSpeed(velocidad.toFloat())
                audioVideo.add(sonic)
            }
            if (volumenVideo < 0.99) audioVideo.add(ganancia(volumenVideo))
        }

        val itemVideo = EditedMediaItem.Builder(elemento)
            .setEffects(Effects(audioVideo, efectosVideo))
            .setRemoveAudio(volumenVideo <= 0.0)
            .build()

        val fabrica = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .apply { if (bitrate > 0) setBitrate(bitrate) }
                    .build()
            )
            .build()

        val transformer = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(fabrica)
            .build()

        if (musica.isNullOrBlank()) {
            esperarExportacion(transformer, itemVideo, salida)
        } else {
            val duracionMs = if (finMs > inicioMs) finMs - inicioMs else 0L
            val recorteMusica = MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs(0)
                .apply { if (duracionMs > 0) setEndPositionMs((duracionMs / velocidad).toLong()) }
                .build()
            val itemMusica = EditedMediaItem.Builder(
                MediaItem.Builder()
                    .setUri(Uri.parse(musica))
                    .setClippingConfiguration(recorteMusica)
                    .build()
            )
                .setEffects(Effects(listOf(ganancia(volumenMusica)), emptyList()))
                .setRemoveVideo(true)
                .build()
            val secuenciaVideo = EditedMediaItemSequence.Builder(itemVideo).build()
            val secuenciaMusica = EditedMediaItemSequence.Builder(itemMusica).build()
            val composicion = Composition.Builder(secuenciaVideo, secuenciaMusica).build()
            esperarExportacion(transformer, composicion, salida)
        }

        result.success(
            mapOf(
                "ruta" to salida.absolutePath,
                "bytes" to salida.length(),
                "nombre" to salida.name,
            )
        )
    }

    private suspend fun esperarExportacion(transformer: Transformer, editado: EditedMediaItem, salida: File) =
        esperar(transformer, salida) { transformer.start(editado, salida.absolutePath) }

    private suspend fun esperarExportacion(transformer: Transformer, composicion: Composition, salida: File) =
        esperar(transformer, salida) { transformer.start(composicion, salida.absolutePath) }

    private suspend fun esperar(transformer: Transformer, salida: File, arrancar: () -> Unit) =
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
                arrancar()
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
        return "$base-editado$extension"
    }
}
