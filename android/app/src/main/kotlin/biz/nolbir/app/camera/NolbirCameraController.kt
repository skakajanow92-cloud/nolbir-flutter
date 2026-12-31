package biz.nolbir.app.camera

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import java.util.concurrent.Executor

class NolbirCameraController(
    private val context: Context,
    private val lifecycleOwner: LifecycleOwner,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { handler.post(it) }

    private var provider: ProcessCameraProvider? = null
    private var preview: Preview? = null
    private var previewView: PreviewView? = null
    private var lens = CameraLens.BACK

    /** stop() sonrasında geciken açılış isteklerini geçersiz kılar. */
    private var generation = 0

    fun start(requested: CameraLens, callback: (Result<CameraLens>) -> Unit) {
        val myGeneration = ++generation
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            callback(runCatching {
                check(myGeneration == generation) { "Kamera isteği iptal edildi" }
                provider = future.get()
                bind(requested)
            })
        }, mainExecutor)
    }

    fun switchCamera(callback: (Result<CameraLens>) -> Unit) {
        callback(runCatching {
            bind(if (lens == CameraLens.BACK) CameraLens.FRONT else CameraLens.BACK)
        })
    }

    fun stop() {
        generation++
        preview?.let { provider?.unbind(it) }
        preview = null
    }

    fun attach(view: PreviewView) {
        previewView = view
        preview?.setSurfaceProvider(view.surfaceProvider)
    }

    fun detach(view: PreviewView) {
        if (previewView !== view) return
        preview?.setSurfaceProvider(null)
        previewView = null
    }

    private fun bind(requested: CameraLens): CameraLens {
        val cameraProvider = checkNotNull(provider) { "Kamera hazır değil" }
        val target = listOf(requested, CameraLens.BACK, CameraLens.FRONT)
            .firstOrNull { cameraProvider.hasCamera(selector(it)) }
            ?: error("Cihazda kamera bulunamadı")

        preview?.let { cameraProvider.unbind(it) }
        val newPreview = Preview.Builder().build()
        previewView?.let { newPreview.setSurfaceProvider(it.surfaceProvider) }
        cameraProvider.bindToLifecycle(lifecycleOwner, selector(target), newPreview)

        preview = newPreview
        lens = target
        return target
    }

    private fun selector(lens: CameraLens) =
        if (lens == CameraLens.FRONT) CameraSelector.DEFAULT_FRONT_CAMERA
        else CameraSelector.DEFAULT_BACK_CAMERA
}
