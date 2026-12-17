package io.safar.safar

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import java.io.ByteArrayOutputStream
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Receives "Share to Safar" (a payment screenshot, a bill photo or PDF, or copied text).
 * The file is copied into the app's cache, because the sharing app's permission to read it
 * ends with this activity. Dart asks for it with "take" and is told of later shares by "shared".
 */
class MainActivity : FlutterFragmentActivity() { // a FragmentActivity, for the fingerprint prompt
    private var pending: Map<String, String>? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "safar/share").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
        pending = read(intent)
        MethodChannel(engine.dartExecutor.binaryMessenger, "safar/wallet").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // No screenshots, screen recording or recent-apps preview while the wallet is open.
                    "secure" -> {
                        if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    // Android never copies this folder to a cloud backup.
                    "dir" -> result.success(noBackupFilesDir.absolutePath)
                    "pdf" -> result.success(renderPdf(call.argument<String>("path")!!, call.argument<Int>("width")!!))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("wallet", e.message, null)
            }
        }
    }

    /** Each page of a PDF as PNG bytes, [width] pixels wide, at most 30 pages. */
    private fun renderPdf(path: String, width: Int): List<ByteArray> {
        val pages = mutableListOf<ByteArray>()
        ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { pdf ->
                for (i in 0 until minOf(pdf.pageCount, 30)) {
                    pdf.openPage(i).use { page ->
                        val h = (width.toLong() * page.height / page.width).toInt()
                        val bmp = Bitmap.createBitmap(width, h, Bitmap.Config.ARGB_8888)
                        bmp.eraseColor(Color.WHITE)
                        page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val out = ByteArrayOutputStream()
                        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
                        bmp.recycle()
                        pages.add(out.toByteArray())
                    }
                }
            }
        }
        return pages
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val got = read(intent) ?: return
        pending = got
        channel?.invokeMethod("shared", null)
    }

    private fun read(intent: Intent?): Map<String, String>? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val type = intent.type ?: return null
        return try {
            if (type == "text/plain" && !intent.hasExtra(Intent.EXTRA_STREAM)) {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.take(2000)
                if (text.isNullOrEmpty()) null else mapOf("text" to text)
            } else {
                val uri: Uri = (if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }) ?: return null
                val ext = when {
                    type == "application/pdf" -> "pdf"
                    type == "image/png" -> "png"
                    type.startsWith("image/") -> "jpg"
                    else -> return null
                }
                val dir = File(cacheDir, "shared").apply { mkdirs() }
                dir.listFiles()?.forEach { it.delete() } // keep only the latest share
                val out = File(dir, "shared_${System.currentTimeMillis()}.$ext")
                var size = 0L
                contentResolver.openInputStream(uri)?.use { input ->
                    out.outputStream().use { output ->
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            size += n
                            if (size > 8L * 1024 * 1024) throw IllegalStateException("too big")
                            output.write(buf, 0, n)
                        }
                    }
                } ?: return null
                mapOf("file" to out.absolutePath)
            }
        } catch (e: Exception) {
            mapOf("error" to if (e.message == "too big") "That file is over 8 MB." else "Could not open what was shared.")
        }
    }
}
