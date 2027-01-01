package biz.nolbir.app.camera

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.ExifInterface
import java.io.File

/** Filigranı verilen boyuttaki dik (düz duran) görüntünün sağ altına çizer. */
fun drawWatermark(canvas: Canvas, mark: Bitmap, width: Float, height: Float) {
    val shortSide = minOf(width, height)
    val markWidth = shortSide * 0.30f
    val markHeight = markWidth * mark.height / mark.width
    val margin = shortSide * 0.04f
    val target = RectF(
        width - margin - markWidth, height - margin - markHeight,
        width - margin, height - margin,
    )
    canvas.drawBitmap(mark, null, target, Paint(Paint.FILTER_BITMAP_FLAG))
}

/** Çekilen JPEG'i düzeltip filigranı işler. Ana thread dışında çağrılmalı. */
fun stampPhoto(file: File, mark: Bitmap) {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(file.path, bounds)
    var sample = 1
    // Bellek taşmasın diye uzun kenar 4096 pikselle sınırlanır.
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 4096) sample *= 2

    val decoded = checkNotNull(
        BitmapFactory.decodeFile(
            file.path,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inMutable = true
            },
        )
    ) { "Fotoğraf okunamadı" }

    val degrees = when (
        ExifInterface(file.path).getAttributeInt(
            ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL,
        )
    ) {
        ExifInterface.ORIENTATION_ROTATE_90 -> 90f
        ExifInterface.ORIENTATION_ROTATE_180 -> 180f
        ExifInterface.ORIENTATION_ROTATE_270 -> 270f
        else -> 0f
    }
    val upright = if (degrees == 0f) decoded else {
        val rotation = Matrix().apply { postRotate(degrees) }
        Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, rotation, true)
            .also { decoded.recycle() }
    }

    drawWatermark(Canvas(upright), mark, upright.width.toFloat(), upright.height.toFloat())
    file.outputStream().use { upright.compress(Bitmap.CompressFormat.JPEG, 92, it) }
    upright.recycle()
}
