package biz.nolbir.app.camera

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import java.io.File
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
    private var imageCapture: ImageCapture? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var recording: Recording? = null
    private var recordingResult: Result<String>? = null
    private var stopCallback: ((Result<String>) -> Unit)? = null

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
            check(recording == null) { "Kayıt sırasında kamera değiştirilemez" }
            bind(if (lens == CameraLens.BACK) CameraLens.FRONT else CameraLens.BACK)
        })
    }

    fun stop() {
        generation++
        recording?.stop() // ekran kapandı: dosya Finalize'da silinir
        recording = null
        recordingResult = null
        unbind()
    }

    fun takePhoto(callback: (Result<String>) -> Unit) {
        val capture = imageCapture
            ?: return callback(Result.failure(IllegalStateException("Kamera hazır değil")))
        previewView?.display?.let { capture.targetRotation = it.rotation }
        val file = newFile("jpg")
        capture.takePicture(
            ImageCapture.OutputFileOptions.Builder(file).build(),
            mainExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                    callback(Result.success(file.absolutePath))
                }

                override fun onError(exception: ImageCaptureException) {
                    callback(Result.failure(exception))
                }
            },
        )
    }

    @SuppressLint("MissingPermission") // izin Dart tarafında kontrol ediliyor
    fun startRecording(withAudio: Boolean) {
        check(recording == null) { "Kayıt zaten sürüyor" }
        val capture = checkNotNull(videoCapture) { "Kamera hazır değil" }
        previewView?.display?.let { capture.targetRotation = it.rotation }
        recordingResult = null
        val file = newFile("mp4")
        val startedIn = generation
        var pending = capture.output
            .prepareRecording(context, FileOutputOptions.Builder(file).build())
        if (withAudio) pending = pending.withAudioEnabled()
        recording = pending.start(mainExecutor) { event ->
            if (event is VideoRecordEvent.Finalize) onFinalize(event, file, startedIn)
        }
    }

    fun stopRecording(callback: (Result<String>) -> Unit) {
        // Kayıt kendiliğinden bitmişse (ör. arka plana geçiş) sonuç hazırdır.
        recordingResult?.let {
            recordingResult = null
            recording = null
            return callback(it)
        }
        val active = recording
            ?: return callback(Result.failure(IllegalStateException("Aktif kayıt yok")))
        stopCallback = callback
        active.stop()
    }

    private fun onFinalize(event: VideoRecordEvent.Finalize, file: File, startedIn: Int) {
        val usable = !event.hasError() ||
            event.error == VideoRecordEvent.Finalize.ERROR_SOURCE_INACTIVE
        val result = if (usable && file.length() > 0) {
            Result.success(file.absolutePath)
        } else {
            file.delete()
            Result.failure(IllegalStateException("Kayıt başarısız (kod ${event.error})"))
        }
        val callback = stopCallback
        stopCallback = null
        if (callback != null) {
            recording = null
            callback(result)
        } else if (startedIn == generation) {
            recordingResult = result
        } else {
            file.delete()
        }
    }

    private fun newFile(extension: String) =
        File(context.cacheDir, "capture_${System.currentTimeMillis()}.$extension")

    private fun unbind() {
        val useCases = listOfNotNull(preview, imageCapture, videoCapture)
        if (useCases.isNotEmpty()) provider?.unbind(*useCases.toTypedArray())
        preview = null
        imageCapture = null
        videoCapture = null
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

        unbind()
        // Önizleme ve çıktı aynı oranda olsun.
        val ratio = ResolutionSelector.Builder()
            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
            .build()
        val newPreview = Preview.Builder().setResolutionSelector(ratio).build()
        previewView?.let { newPreview.setSurfaceProvider(it.surfaceProvider) }
        val newImage = ImageCapture.Builder().setResolutionSelector(ratio).build()
        val recorder = Recorder.Builder()
            .setQualitySelector(
                QualitySelector.from(
                    Quality.FHD,
                    FallbackStrategy.lowerQualityOrHigherThan(Quality.FHD),
                )
            )
            .build()
        val newVideo = VideoCapture.withOutput(recorder)
        cameraProvider.bindToLifecycle(
            lifecycleOwner, selector(target), newPreview, newImage, newVideo,
        )

        preview = newPreview
        imageCapture = newImage
        videoCapture = newVideo
        lens = target
        return target
    }

    private fun selector(lens: CameraLens) =
        if (lens == CameraLens.FRONT) CameraSelector.DEFAULT_FRONT_CAMERA
        else CameraSelector.DEFAULT_BACK_CAMERA
}
