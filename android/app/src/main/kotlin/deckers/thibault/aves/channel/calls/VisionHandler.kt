package deckers.thibault.aves.channel.calls

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.util.Base64
import android.util.Log
import com.google.android.gms.tasks.Task
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import deckers.thibault.aves.channel.calls.Coresult.Companion.safeSuspend
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

/**
 * Vision en el telefono, sin internet: caras (ML Kit), texto en la foto (ML Kit)
 * y codigos QR (ML Kit). Todo con los modelos incluidos en la app.
 */
class VisionHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "deckers.thibault.aves/vision"
        private const val TAG = "Vision"
        private const val MAX_SIDE = 1600
        private const val FACE_SIZE = 112
        // referencia de SFace para 112x112: ojo izquierdo y ojo derecho
        private const val DST_LE_X = 38.2946
        private const val DST_LE_Y = 51.6963
        private const val DST_RE_X = 73.5318
        private const val DST_RE_Y = 51.5014
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val detectorCaras by lazy {
        FaceDetection.getClient(
            FaceDetectorOptions.Builder()
                .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
                .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
                .setMinFaceSize(0.04f)
                .build()
        )
    }
    private val etiquetador by lazy { ImageLabeling.getClient(ImageLabelerOptions.DEFAULT_OPTIONS) }
    private val lectorTexto by lazy { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }
    private val lectorCodigos by lazy {
        BarcodeScanning.getClient(
            BarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_AZTEC, Barcode.FORMAT_DATA_MATRIX)
                .build()
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "vistazo" -> scope.launch { safeSuspend(call, result, ::vistazo) }
            "caras" -> scope.launch { safeSuspend(call, result, ::caras) }
            "texto" -> scope.launch { safeSuspend(call, result, ::texto) }
            "codigos" -> scope.launch { safeSuspend(call, result, ::codigos) }
            "etiquetas" -> scope.launch { safeSuspend(call, result, ::etiquetas) }
            else -> result.notImplemented()
        }
    }

    private fun ruta(call: MethodCall): String {
        val ruta = call.argument<String>("ruta")
        if (ruta.isNullOrBlank()) throw IllegalArgumentException("falta la ruta de la foto")
        val file = File(ruta)
        if (!file.exists()) throw IllegalArgumentException("no existe la foto: $ruta")
        return ruta
    }

    /** Lee la foto reduciendola como mucho a 1600 px de lado. */
    /** Primer vistazo barato: mira la foto en pequeño y dice si hay algo que leer. */
    private suspend fun vistazo(call: MethodCall, result: MethodChannel.Result) {
        val ruta = ruta(call)
        val bitmap = cargar(ruta, maxSide = 384)
        try {
            val imagen = InputImage.fromBitmap(bitmap, 0)
            val caras = detectorCaras.process(imagen).esperar()
            val texto = lectorTexto.process(imagen).esperar()
            val codigos = lectorCodigos.process(imagen).esperar()
            result.success(
                mapOf(
                    "caras" to caras.size,
                    "hayTexto" to texto.text.isNotBlank(),
                    "codigos" to codigos.count { !it.rawValue.isNullOrBlank() },
                )
            )
        } finally {
            bitmap.recycle()
        }
    }

    /** Que hay en la foto: comida, perro, coche, playa... con su confianza. */
    private suspend fun etiquetas(call: MethodCall, result: MethodChannel.Result) {
        val ruta = ruta(call)
        val bitmap = cargar(ruta, maxSide = 640)
        try {
            val leidas = etiquetador.process(InputImage.fromBitmap(bitmap, 0)).esperar()
            val salida = ArrayList<Map<String, Any?>>(leidas.size)
            for (etiqueta in leidas) {
                salida.add(mapOf("nombre" to etiqueta.text, "confianza" to etiqueta.confidence.toDouble()))
            }
            result.success(salida)
        } finally {
            bitmap.recycle()
        }
    }

    private fun cargar(ruta: String, maxSide: Int = MAX_SIDE): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(ruta, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw IllegalStateException("no se pudo leer la foto")
        var sample = 1
        var lado = max(bounds.outWidth, bounds.outHeight)
        while (lado / 2 >= maxSide) {
            sample *= 2
            lado /= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val bitmap = BitmapFactory.decodeFile(ruta, opts) ?: throw IllegalStateException("no se pudo decodificar la foto")
        return bitmap
    }

    private suspend fun <T> Task<T>.esperar(): T = suspendCancellableCoroutine { cont ->
        addOnSuccessListener { value -> if (cont.isActive) cont.resume(value) }
        addOnFailureListener { e -> if (cont.isActive) cont.resumeWithException(e) }
        addOnCanceledListener { cont.cancel() }
    }

    private suspend fun caras(call: MethodCall, result: MethodChannel.Result) {
        val ruta = ruta(call)
        val bitmap = cargar(ruta)
        val options = FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
            .setMinFaceSize(0.04f)
            .build()
        val detector = FaceDetection.getClient(options)
        try {
            val caras = detector.process(InputImage.fromBitmap(bitmap, 0)).esperar()
            val salida = ArrayList<Map<String, Any?>>(caras.size)
            for (cara in caras) {
                val recorte = recortar(bitmap, cara) ?: continue
                val bytes = ByteArrayOutputStream()
                recorte.compress(Bitmap.CompressFormat.PNG, 100, bytes)
                val box = cara.boundingBox
                val ancho = bitmap.width.toDouble().coerceAtLeast(1.0)
                val alto = bitmap.height.toDouble().coerceAtLeast(1.0)
                salida.add(
                    mapOf(
                        "cara" to Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP),
                        "caja" to listOf(box.left, box.top, box.right, box.bottom),
                        // la misma caja en tanto por uno, para poder recortar la
                        // cara desde la foto original en la lista de personas
                        "cajaN" to listOf(
                            box.left / ancho,
                            box.top / alto,
                            box.right / ancho,
                            box.bottom / alto,
                        ),
                        "giro" to cara.headEulerAngleY,
                    )
                )
            }
            result.success(salida)
        } finally {
            detector.close()
            bitmap.recycle()
        }
    }

    /** Recorta y alinea la cara a 112x112 usando los ojos. */
    private fun recortar(bitmap: Bitmap, cara: com.google.mlkit.vision.face.Face): Bitmap? {
        val le = cara.getLandmark(FaceLandmark.LEFT_EYE)?.position
        val re = cara.getLandmark(FaceLandmark.RIGHT_EYE)?.position
        val box = cara.boundingBox
        val matriz = Matrix()
        if (le != null && re != null) {
            val dx = (re.x - le.x).toDouble()
            val dy = (re.y - le.y).toDouble()
            val largoOrigen = hypot(dx, dy)
            if (largoOrigen < 1.0) return null
            val dstDx = DST_RE_X - DST_LE_X
            val dstDy = DST_RE_Y - DST_LE_Y
            val largoDestino = hypot(dstDx, dstDy)
            val escala = largoDestino / largoOrigen
            val giro = Math.toDegrees(atan2(dy, dx) - atan2(dstDy, dstDx)).toFloat()
            matriz.postRotate(giro)
            matriz.postScale(escala.toFloat(), escala.toFloat())
            val rad = Math.toRadians(giro.toDouble())
            val px = (cos(rad) * le.x - sin(rad) * le.y) * escala
            val py = (sin(rad) * le.x + cos(rad) * le.y) * escala
            matriz.postTranslate((DST_LE_X - px).toFloat(), (DST_LE_Y - py).toFloat())
        } else {
            // sin ojos: encajar la caja de la cara en el cuadro de 112
            val lado = max(box.width(), box.height()).toFloat().coerceAtLeast(1f)
            val escala = FACE_SIZE / lado
            matriz.postScale(escala, escala)
            matriz.postTranslate(-box.left * escala, -box.top * escala)
        }
        val salida = Bitmap.createBitmap(FACE_SIZE, FACE_SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(salida)
        canvas.drawColor(Color.BLACK)
        canvas.drawBitmap(bitmap, matriz, Paint(Paint.FILTER_BITMAP_FLAG))
        return salida
    }

    private suspend fun texto(call: MethodCall, result: MethodChannel.Result) {
        val ruta = ruta(call)
        val bitmap = cargar(ruta)
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        try {
            val texto = recognizer.process(InputImage.fromBitmap(bitmap, 0)).esperar()
            result.success(texto.text)
        } finally {
            recognizer.close()
            bitmap.recycle()
        }
    }

    private suspend fun codigos(call: MethodCall, result: MethodChannel.Result) {
        val ruta = ruta(call)
        val bitmap = cargar(ruta)
        val options = BarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_AZTEC, Barcode.FORMAT_DATA_MATRIX)
            .build()
        val scanner = BarcodeScanning.getClient(options)
        try {
            val codigos = scanner.process(InputImage.fromBitmap(bitmap, 0)).esperar()
            val salida = codigos.mapNotNull { it.rawValue }.filter { it.isNotBlank() }
            result.success(salida)
        } finally {
            scanner.close()
            bitmap.recycle()
        }
    }
}
