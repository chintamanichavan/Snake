package dev.chavan.snake

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The launcher icon, as the system sees it. Layers are 108 units square; launchers show the middle. */
@RunWith(AndroidJUnit4::class)
class IconTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    /** The launcher entry's icon, which an icon on the activity would override. */
    private fun icon(): AdaptiveIconDrawable {
        assertTrue("the app names no icon", context.applicationInfo.icon != 0)
        val entry = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
        val d = context.packageManager.getActivityIcon(entry)
        assertTrue("not adaptive: $d", d is AdaptiveIconDrawable)
        return d as AdaptiveIconDrawable
    }

    private val scale = 4
    private fun render(d: Drawable): Bitmap {
        val bmp = Bitmap.createBitmap(108 * scale, 108 * scale, Bitmap.Config.ARGB_8888)
        d.setBounds(0, 0, bmp.width, bmp.height)
        d.draw(Canvas(bmp))
        return bmp
    }

    /** Drawn pixels inside and outside the 66-unit circle that every launcher mask keeps. */
    private fun inkInAndOut(bmp: Bitmap): Pair<Int, Int> {
        val c = bmp.width / 2f
        val r = 33f * scale
        var inside = 0
        var outside = 0
        for (y in 0 until bmp.height) for (x in 0 until bmp.width) if (Color.alpha(bmp.getPixel(x, y)) > 0) {
            val dx = x + 0.5f - c
            val dy = y + 0.5f - c
            if (dx * dx + dy * dy <= r * r) inside++ else outside++
        }
        return inside to outside
    }

    private fun Bitmap.at(x: Int, y: Int) = getPixel(x * scale, y * scale)

    @Test fun theForegroundStaysInsideTheSafeCircle() {
        val (inside, outside) = inkInAndOut(render(icon().foreground))
        assertTrue("foreground drew only $inside pixels", inside > 5_000)
        assertEquals("pixels a launcher may cut off", 0, outside)
    }

    @Test fun theIconUsesTheGamesColours() {
        val fg = render(icon().foreground)
        assertEquals("head", SnakeView.HEAD, fg.at(58, 39))
        assertEquals("apple", SnakeView.FOOD, fg.at(70, 38))
        assertEquals("tail", SnakeView.TAIL, fg.at(36, 71))
        assertEquals("eye", SnakeView.BACKGROUND, fg.at(61, 36))
        for ((x, y) in listOf(45 to 70, 66 to 62, 52 to 54, 38 to 46, 52 to 38)) assertEquals("S at $x,$y", 255, Color.alpha(fg.at(x, y)))
        for ((x, y) in listOf(54 to 46, 50 to 62)) assertEquals("gap in the S at $x,$y", 0, Color.alpha(fg.at(x, y)))
        val bg = render(icon().background)
        for ((x, y) in listOf(0 to 0, 54 to 54, 107 to 107)) assertEquals("background at $x,$y", SnakeView.BACKGROUND, bg.at(x, y))
    }

    @Test fun theThemedIconIsTheSameShape() {
        assumeTrue("themed icons need Android 13", Build.VERSION.SDK_INT >= 33)
        val mono = icon().monochrome
        assertNotNull(mono)
        val want = render(icon().foreground) // known to draw, and where, from the tests above
        val got = render(mono!!)
        for (y in 0 until want.height) for (x in 0 until want.width) {
            val a = Color.alpha(want.getPixel(x, y))
            val b = Color.alpha(got.getPixel(x, y))
            assertTrue("at $x,$y: themed $b, full colour $a", abs(a - b) <= 2) // 2: edge smoothing
        }
    }
}
