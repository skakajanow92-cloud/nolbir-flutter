package biz.nolbir.app.camera

/** Pigeon sözleşmesini kamera motoruna bağlar. */
class CameraApiImpl(private val controller: NolbirCameraController) : CameraHostApi {
    override fun start(lens: CameraLens, callback: (Result<CameraLens>) -> Unit) =
        controller.start(lens, callback)

    override fun switchCamera(callback: (Result<CameraLens>) -> Unit) =
        controller.switchCamera(callback)

    override fun stop() = controller.stop()
}
