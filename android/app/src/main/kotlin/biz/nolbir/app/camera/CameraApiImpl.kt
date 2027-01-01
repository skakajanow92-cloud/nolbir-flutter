package biz.nolbir.app.camera

import android.os.Handler
import android.os.Looper
import kotlin.coroutines.suspendCoroutine

/** Pigeon sözleşmesini kamera motoruna bağlar. */
class CameraApiImpl(private val controller: NolbirCameraController) : CameraHostApi {
    private val mainHandler = Handler(Looper.getMainLooper())

    override suspend fun start(lens: CameraLens): CameraLens =
        onMain { done -> controller.start(lens, done) }

    override suspend fun switchCamera(): CameraLens =
        onMain { done -> controller.switchCamera(done) }

    override fun stop() = controller.stop()

    override fun setWatermark(png: ByteArray?) = controller.setWatermark(png)

    override suspend fun takePhoto(): String =
        onMain { done -> controller.takePhoto(done) }

    override fun startRecording(withAudio: Boolean) =
        controller.startRecording(withAudio)

    override suspend fun stopRecording(): String =
        onMain { done -> controller.stopRecording(done) }

    /** CameraX çağrıları ana thread'de yapılmalı. */
    private suspend fun <T> onMain(
        block: ((Result<T>) -> Unit) -> Unit,
    ): T = suspendCoroutine { continuation ->
        mainHandler.post {
            block { result -> continuation.resumeWith(result) }
        }
    }
}
