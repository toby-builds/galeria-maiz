package deckers.thibault.aves.channel.calls

import android.content.Context
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Canal para encender y apagar el aviso de "Indexando". */
class IndexHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "deckers.thibault.aves/index"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "empezar" -> {
                    IndexService.iniciar(context, call.argument<String>("texto") ?: "Indexando fotos")
                    result.success(true)
                }
                "actualizar" -> {
                    IndexService.actualizar(
                        call.argument<String>("texto") ?: "Indexando fotos",
                        call.argument<Number>("hechas")?.toInt() ?: 0,
                        call.argument<Number>("total")?.toInt() ?: 0,
                    )
                    result.success(true)
                }
                "terminar" -> {
                    IndexService.terminar(context)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("index-handler", e.message, e.stackTraceToString())
        }
    }
}
