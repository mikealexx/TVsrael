package com.mikealexx.tvsrael.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import io.flutter.FlutterInjector

/** Channel picker. Picking a channel tunes to it and goes back. */
class ChannelListScreen(
    carContext: CarContext,
    private val title: String,
    private val channels: List<CarChannel>,
    private val onPick: (Int) -> Unit,
) : Screen(carContext) {

    @Suppress("DEPRECATION") // setTitle/setHeaderAction work on every host version
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        channels.forEachIndexed { i, channel ->
            val row = Row.Builder()
                .setTitle(channel.title)
                .setOnClickListener {
                    onPick(i)
                    screenManager.pop()
                }
            CarLogos.icon(carContext, channel.logo)?.let { row.setImage(it, Row.IMAGE_TYPE_LARGE) }
            list.addItem(row.build())
        }
        return ListTemplate.Builder()
            .setSingleList(list.build())
            .setTitle(title)
            .setHeaderAction(Action.BACK)
            .build()
    }
}

/** Channel logos from the app's bundled Flutter assets, on a white tile. */
private object CarLogos {
    private const val SIZE = 128
    private val cache = mutableMapOf<String, CarIcon?>()

    fun icon(context: Context, asset: String?): CarIcon? {
        if (asset == null) return null
        return cache.getOrPut(asset) { load(context, asset) }
    }

    private fun load(context: Context, asset: String): CarIcon? = try {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val logo = context.assets.open(key).use(BitmapFactory::decodeStream)
        logo?.let { CarIcon.Builder(IconCompat.createWithBitmap(tile(it))).build() }
    } catch (_: Exception) {
        null
    }

    private fun tile(logo: Bitmap): Bitmap {
        val out = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        paint.color = Color.WHITE
        canvas.drawRoundRect(RectF(0f, 0f, SIZE.toFloat(), SIZE.toFloat()), 20f, 20f, paint)
        val pad = 14
        val box = SIZE - 2 * pad
        val scale = minOf(box.toFloat() / logo.width, box.toFloat() / logo.height)
        val w = (logo.width * scale).toInt()
        val h = (logo.height * scale).toInt()
        val left = (SIZE - w) / 2
        val top = (SIZE - h) / 2
        canvas.drawBitmap(logo, null, Rect(left, top, left + w, top + h), paint)
        return out
    }
}
