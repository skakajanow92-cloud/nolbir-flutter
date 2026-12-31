package biz.nolbir.app.camera

import android.content.Context
import android.view.View
import androidx.camera.view.PreviewView
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class CameraPreviewFactory(private val controller: NolbirCameraController) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val view = PreviewView(context).apply {
            // Flutter içinde düzgün katmanlanması için TextureView kullanılır.
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        controller.attach(view)
        return object : PlatformView {
            override fun getView(): View = view
            override fun dispose() = controller.detach(view)
        }
    }
}
