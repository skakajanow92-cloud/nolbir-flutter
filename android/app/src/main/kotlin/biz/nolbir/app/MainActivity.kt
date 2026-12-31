package biz.nolbir.app

import biz.nolbir.app.camera.CameraApiImpl
import biz.nolbir.app.camera.CameraHostApi
import biz.nolbir.app.camera.CameraPreviewFactory
import biz.nolbir.app.camera.NolbirCameraController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var camera: NolbirCameraController? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val controller = NolbirCameraController(this, this)
        camera = controller
        CameraHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, CameraApiImpl(controller))
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "biz.nolbir.app/camera_preview",
            CameraPreviewFactory(controller),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CameraHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
        camera?.stop()
        camera = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
