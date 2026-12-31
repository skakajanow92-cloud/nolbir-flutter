package biz.nolbir.app.camera

import android.os.Handler
import android.os.Looper
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine

/** Pigeon sözleşmesini kamera motoruna bağlar. */
class CameraApiImpl(private val controller: NolbirCameraController) : CameraHostApi {
    private val mainHandler = Handler(Looper.getMainLooper())

    override suspend fun start(lens: CameraLens): CameraLens =
        onMain { done -> controller.start(lens, done) }

    override suspend fun switchCamera(): CameraLens =
        onMain { done -> controller.switchCamera(done) }

    override fun stop() = controller.stop()

    /** CameraX çağrıları ana thread'de yapılmalı. */
    private suspend fun onMain(
        block: ((Result<CameraLens>) -> Unit) -> Unit,
    ): CameraLens = suspendCoroutine { continuation ->
        mainHandler.post {
            block { result -> continuation.resumeWith(result) }
        }
    }
}